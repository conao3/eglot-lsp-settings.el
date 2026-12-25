;;; extract-lspconfig.el --- Read server settings from nvim-lspconfig  -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Naoya Yamashita

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

;;; Commentary:

;; Read the table that each lsp/<name>.lua of nvim-lspconfig returns,
;; and take the fields `cmd', `filetypes', `init_options' and
;; `settings' when they are plain Lua literals.

;;; Code:

(require 'cl-lib)

(define-error 'eglot-lsp-settings-lua-error "Not a Lua literal")

(defvar eglot-lsp-settings-lua--src nil)
(defvar eglot-lsp-settings-lua--pos nil)

(defun eglot-lsp-settings-lua--fail (message)
  "Signal a parse error with MESSAGE and the text at point."
  (let ((src eglot-lsp-settings-lua--src) (pos eglot-lsp-settings-lua--pos))
    (signal 'eglot-lsp-settings-lua-error
            (list (format "%s: %s" message
                          (replace-regexp-in-string
                           "[\n ]+" " "
                           (substring src pos (min (length src) (+ pos 50)))))))))

(defun eglot-lsp-settings-lua--skip ()
  "Skip whitespace and comments at point."
  (let ((src eglot-lsp-settings-lua--src) (continue t))
    (while continue
      (setq continue nil)
      (while (and (< eglot-lsp-settings-lua--pos (length src))
                  (memq (aref src eglot-lsp-settings-lua--pos) '(?\s ?\t ?\n ?\r)))
        (cl-incf eglot-lsp-settings-lua--pos))
      (when (eq (string-match "--\\(\\[\\(=*\\)\\[\\)?" src eglot-lsp-settings-lua--pos)
                eglot-lsp-settings-lua--pos)
        (setq continue t)
        (if (match-beginning 1)
            (let ((close (concat "]" (match-string 2 src) "]")))
              (setq eglot-lsp-settings-lua--pos
                    (let ((i (string-search close src (match-end 0))))
                      (if i (+ i (length close)) (length src)))))
          (setq eglot-lsp-settings-lua--pos
                (or (string-search "\n" src eglot-lsp-settings-lua--pos) (length src))))))))

(defun eglot-lsp-settings-lua--peek ()
  "Return the next significant character."
  (eglot-lsp-settings-lua--skip)
  (and (< eglot-lsp-settings-lua--pos (length eglot-lsp-settings-lua--src))
       (aref eglot-lsp-settings-lua--src eglot-lsp-settings-lua--pos)))

(defun eglot-lsp-settings-lua--looking-at (regexp)
  "Return non-nil if REGEXP matches at the next significant point."
  (eglot-lsp-settings-lua--skip)
  (eq (string-match regexp eglot-lsp-settings-lua--src eglot-lsp-settings-lua--pos)
      eglot-lsp-settings-lua--pos))

(defun eglot-lsp-settings-lua--expect (char)
  "Consume CHAR or signal an error."
  (unless (eq (eglot-lsp-settings-lua--peek) char)
    (eglot-lsp-settings-lua--fail (format "expected %c" char)))
  (cl-incf eglot-lsp-settings-lua--pos))

(defun eglot-lsp-settings-lua--string ()
  "Parse a Lua string at point."
  (cond
   ((eglot-lsp-settings-lua--looking-at "\\[\\(=*\\)\\[\n?")
    (let* ((close (concat "]" (match-string 1 eglot-lsp-settings-lua--src) "]"))
           (start (match-end 0))
           (end (or (string-search close eglot-lsp-settings-lua--src start)
                    (eglot-lsp-settings-lua--fail "unterminated string"))))
      (setq eglot-lsp-settings-lua--pos (+ end (length close)))
      (substring eglot-lsp-settings-lua--src start end)))
   ((eglot-lsp-settings-lua--looking-at "\\(['\"]\\)\\(\\(?:\\\\.\\|[^\\\\\n]\\)*?\\)\\1")
    (setq eglot-lsp-settings-lua--pos (match-end 0))
    (replace-regexp-in-string
     "\\\\\\(.\\)"
     (lambda (m) (pcase (aref m 1) (?n "\n") (?t "\t") (?r "\r") (c (string c))))
     (match-string 2 eglot-lsp-settings-lua--src) t t))
   (t (eglot-lsp-settings-lua--fail "bad string"))))

(defun eglot-lsp-settings-lua--value ()
  "Parse a Lua literal at point.
Tables with only keys become hash tables, tables with only positional
values become vectors, an empty table becomes :empty, true is t, false
is :false and nil is :null.  A key set to nil is left out of its table."
  (let ((c (eglot-lsp-settings-lua--peek)))
    (cond
     ((null c) (eglot-lsp-settings-lua--fail "unexpected end"))
     ((eq c ?{) (eglot-lsp-settings-lua--table))
     ((or (memq c '(?' ?\"))
          (eglot-lsp-settings-lua--looking-at "\\[=*\\["))
      (eglot-lsp-settings-lua--string))
     ((eglot-lsp-settings-lua--looking-at "\\(true\\|false\\|nil\\)\\_>")
      (setq eglot-lsp-settings-lua--pos (match-end 0))
      (pcase (match-string 1 eglot-lsp-settings-lua--src)
        ("true" t) ("false" :false) (_ :null)))
     ((eglot-lsp-settings-lua--looking-at "-?[0-9]+\\(?:\\.[0-9]+\\)?\\(?:[eE][-+]?[0-9]+\\)?\\_>")
      (setq eglot-lsp-settings-lua--pos (match-end 0))
      (string-to-number (match-string 0 eglot-lsp-settings-lua--src)))
     (t (eglot-lsp-settings-lua--fail "non-literal")))))

(defun eglot-lsp-settings-lua--put (key value table)
  "Set KEY to VALUE in TABLE, or remove KEY when VALUE is a Lua nil."
  (if (eq value :null) (remhash key table) (puthash key value table)))

(defun eglot-lsp-settings-lua--table ()
  "Parse a Lua table constructor at point."
  (eglot-lsp-settings-lua--expect ?{)
  (let ((keys (make-hash-table :test #'equal)) items)
    (while (not (eq (eglot-lsp-settings-lua--peek) ?}))
      (cond
       ((eglot-lsp-settings-lua--looking-at "\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t\n]*=[^=]")
        (let ((key (match-string 1 eglot-lsp-settings-lua--src)))
          (setq eglot-lsp-settings-lua--pos (1- (match-end 0)))
          (eglot-lsp-settings-lua--put key (eglot-lsp-settings-lua--value) keys)))
       ((and (eq (eglot-lsp-settings-lua--peek) ?\[)
             (not (eglot-lsp-settings-lua--looking-at "\\[=*\\[")))
        (cl-incf eglot-lsp-settings-lua--pos)
        (let ((key (eglot-lsp-settings-lua--value)))
          (unless (stringp key) (eglot-lsp-settings-lua--fail "non-string key"))
          (eglot-lsp-settings-lua--expect ?\])
          (eglot-lsp-settings-lua--expect ?=)
          (eglot-lsp-settings-lua--put key (eglot-lsp-settings-lua--value) keys)))
       (t (push (eglot-lsp-settings-lua--value) items)))
      (if (memq (eglot-lsp-settings-lua--peek) '(?, ?\;))
          (cl-incf eglot-lsp-settings-lua--pos)
        (unless (eq (eglot-lsp-settings-lua--peek) ?})
          (eglot-lsp-settings-lua--fail "expected , or }"))))
    (eglot-lsp-settings-lua--expect ?})
    (cond
     ((and items (> (hash-table-count keys) 0))
      (eglot-lsp-settings-lua--fail "mixed table"))
     (items (vconcat (nreverse items)))
     ((> (hash-table-count keys) 0) keys)
     (t :empty))))

(defun eglot-lsp-settings-lua--skip-value ()
  "Skip any Lua expression at point up to the next field separator."
  (let ((depth 0) (src eglot-lsp-settings-lua--src) done)
    (while (not done)
      (let ((c (eglot-lsp-settings-lua--peek)))
        (cond
         ((null c) (setq done t))
         ((or (memq c '(?' ?\")) (eglot-lsp-settings-lua--looking-at "\\[=*\\["))
          (condition-case nil (eglot-lsp-settings-lua--string)
            (eglot-lsp-settings-lua-error (cl-incf eglot-lsp-settings-lua--pos))))
         ((eglot-lsp-settings-lua--looking-at "\\_<\\(function\\|do\\|then\\)\\_>")
          (setq eglot-lsp-settings-lua--pos (match-end 0)) (cl-incf depth))
         ((eglot-lsp-settings-lua--looking-at "\\_<\\(?:end\\|elseif\\)\\_>")
          (setq eglot-lsp-settings-lua--pos (match-end 0)) (cl-decf depth))
         ((memq c '(?{ ?\( ?\[)) (cl-incf eglot-lsp-settings-lua--pos) (cl-incf depth))
         ((memq c '(?} ?\) ?\]))
          (if (= depth 0) (setq done t)
            (cl-incf eglot-lsp-settings-lua--pos) (cl-decf depth)))
         ((and (memq c '(?, ?\;)) (= depth 0)) (setq done t))
         ((eglot-lsp-settings-lua--looking-at "[A-Za-z_][A-Za-z0-9_]*")
          (setq eglot-lsp-settings-lua--pos (match-end 0)))
         (t (cl-incf eglot-lsp-settings-lua--pos)))))
    (ignore src)))

(defun eglot-lsp-settings-lua--function-command (text)
  "Return the command that the Lua function TEXT starts, or nil.
TEXT has to call `vim.lsp.rpc.start' once with a table of literal
strings.  The first item may be the variable `cmd' when its only values
are a literal string and `local_cmd', the same program in a project."
  (let ((start "vim\\.lsp\\.rpc\\.start([ \t\n]*{[ \t\n]*")
        (cmd "local cmd = \\(['\"][^'\"\\\n]+['\"]\\)[ \t]*\n"))
    (when (and (string-match-p "\\`[ \t\n]*function[ \t]*(" text)
               (string-match start text))
      (let ((table (substring text (match-end 0))))
        (unless (string-match-p start table)
          (when (string-match "\\`cmd[ \t\n]*[,}]" table)
            (setq table
                  (and (string-match cmd text)
                       (let ((program (match-string 1 text)))
                         (and (not (string-match-p
                                    "\\_<cmd[ \t\n]*=[^=]"
                                    (replace-regexp-in-string
                                     "\\_<cmd = local_cmd\\_>" ""
                                     (string-replace (match-string 0 text) "" text))))
                              (concat program (substring table 3)))))))
          (when table
            (let ((eglot-lsp-settings-lua--src (concat "{" table))
                  (eglot-lsp-settings-lua--pos 0))
              (condition-case nil
                  (let ((value (eglot-lsp-settings-lua--value)))
                    (and (eglot-lsp-settings-lua--strings value) value))
                (eglot-lsp-settings-lua-error nil)))))))))

(defun eglot-lsp-settings-lua-config-fields (text)
  "Return the fields of the table that TEXT returns at the end.
The value is an alist of (FIELD . (ok . VALUE)) or (FIELD . (error . MESSAGE))."
  (let* ((case-fold-search nil)
         (start (let (pos (from 0))
                 (while (string-match "^return[ \t\n]*{" text from)
                   (setq pos (1- (match-end 0)) from (match-end 0)))
                 pos)))
    (when start
      (let ((eglot-lsp-settings-lua--src text)
            (eglot-lsp-settings-lua--pos start)
            fields)
        (eglot-lsp-settings-lua--expect ?{)
        (while (and (eglot-lsp-settings-lua--peek)
                    (not (eq (eglot-lsp-settings-lua--peek) ?})))
          (if (eglot-lsp-settings-lua--looking-at "\\([A-Za-z_][A-Za-z0-9_]*\\)[ \t\n]*=[^=]")
              (let ((key (match-string 1 eglot-lsp-settings-lua--src))
                    (value-start (1- (match-end 0))))
                (setq eglot-lsp-settings-lua--pos value-start)
                (push (cons key
                            (condition-case err
                                (let ((v (eglot-lsp-settings-lua--value)))
                                  (if (memq (eglot-lsp-settings-lua--peek) '(?, ?\; ?}))
                                      (cons 'ok v)
                                    (eglot-lsp-settings-lua--fail "expression")))
                              (eglot-lsp-settings-lua-error
                               (setq eglot-lsp-settings-lua--pos value-start)
                               (eglot-lsp-settings-lua--skip-value)
                               (if-let* (((equal key "cmd"))
                                         (command (eglot-lsp-settings-lua--function-command
                                                   (substring text value-start
                                                              eglot-lsp-settings-lua--pos))))
                                   (cons 'ok command)
                                 (cons 'error (cadr err))))))
                      fields))
            (eglot-lsp-settings-lua--skip-value))
          (when (memq (eglot-lsp-settings-lua--peek) '(?, ?\;))
            (cl-incf eglot-lsp-settings-lua--pos)))
        (nreverse fields)))))

;;; Data file

(defun eglot-lsp-settings-lua--to-lisp (value)
  "Convert the parsed Lua VALUE to the form `jsonrpc' serializes.
Keyed tables become plists, an empty table becomes an empty hash
table (a JSON object), positional tables become vectors, false becomes
:json-false and nil becomes nil."
  (cond
   ((hash-table-p value)
    (let (plist)
      (maphash (lambda (k v)
                 (setq plist (nconc plist (list (intern (concat ":" k))
                                                (eglot-lsp-settings-lua--to-lisp v)))))
               value)
      plist))
   ((eq value :empty) (make-hash-table :test #'equal))
   ((vectorp value) (vconcat (mapcar #'eglot-lsp-settings-lua--to-lisp value)))
   ((eq value :false) :json-false)
   ((eq value :null) nil)
   (t value)))

(defun eglot-lsp-settings-lua--strings (value)
  "Return VALUE as a list of strings, or nil if it is not one."
  (when (and (vectorp value) (> (length value) 0) (cl-every #'stringp value))
    (append value nil)))

(defun eglot-lsp-settings-lua-extract-file (file)
  "Return (PLIST . FAILURES) for the nvim-lspconfig FILE."
  (let ((fields (eglot-lsp-settings-lua-config-fields
                 (with-temp-buffer (insert-file-contents file) (buffer-string))))
        plist failures)
    (unless fields
      (push (cons "config" "the returned value is not a table constructor") failures))
    (dolist (spec '(("cmd" . :cmd) ("filetypes" . :filetypes)
                    ("init_options" . :initialization-options)
                    ("settings" . :workspace-configuration)))
      (pcase (cdr (assoc (car spec) fields))
        (`(ok . ,value)
         (let ((v (pcase (cdr spec)
                    ((or :cmd :filetypes) (eglot-lsp-settings-lua--strings value))
                    (_ (unless (or (memq value '(:empty :null))
                                   (and (hash-table-p value) (= 0 (hash-table-count value))))
                         (eglot-lsp-settings-lua--to-lisp value))))))
           (when v (setq plist (plist-put plist (cdr spec) v)))))
        (`(error . ,msg) (push (cons (car spec) msg) failures))))
    (cons plist (nreverse failures))))

(defun eglot-lsp-settings-lua-extract-batch ()
  "Generate the nvim-lspconfig data file from the command line arguments."
  (let* ((dir (expand-file-name (pop command-line-args-left)))
         (out (expand-file-name (pop command-line-args-left)))
         (commit (let ((default-directory (file-name-as-directory dir)))
                   (string-trim (shell-command-to-string "git rev-parse HEAD"))))
         (files (directory-files (expand-file-name "lsp" dir) t "\\.lua\\'"))
         (counts (make-hash-table))
         entries failures)
    (dolist (file files)
      (let* ((res (eglot-lsp-settings-lua-extract-file file))
             (name (file-name-base file)))
        (when (car res)
          (push (cons name (car res)) entries)
          (cl-loop for (key _) on (car res) by #'cddr do (cl-incf (gethash key counts 0))))
        (dolist (f (cdr res))
          (push (list (file-name-nondirectory file) (car f) (cdr f)) failures))))
    (setq entries (sort entries (lambda (a b) (string< (car a) (car b)))))
    (with-temp-file out
      (let ((print-length nil) (print-level nil) (print-escape-newlines t))
        (insert ";;; eglot-lsp-settings-lspconfig-data.el --- Server settings from nvim-lspconfig  -*- lexical-binding: t; -*-\n\n"
                ";; This file is generated by tools/extract-lspconfig.el.  Do not edit.\n\n"
                ";; The data below is derived from nvim-lspconfig\n"
                ";; (https://github.com/neovim/nvim-lspconfig) at commit\n"
                ";; " commit ".\n"
                ";; nvim-lspconfig is licensed under the Apache License 2.0;\n"
                ";; see LICENSE.nvim-lspconfig.\n\n"
                ";; This program is free software: you can redistribute it and/or modify\n"
                ";; it under the terms of the GNU General Public License as published by\n"
                ";; the Free Software Foundation, either version 3 of the License, or\n"
                ";; (at your option) any later version.\n\n"
                ";; This program is distributed in the hope that it will be useful,\n"
                ";; but WITHOUT ANY WARRANTY; without even the implied warranty of\n"
                ";; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the\n"
                ";; GNU General Public License for more details.\n\n"
                ";; You should have received a copy of the GNU General Public License\n"
                ";; along with this program.  If not, see <http://www.gnu.org/licenses/>.\n\n"
                ";;; Commentary:\n\n"
                ";; Each entry is (NAME . PLIST).  NAME is the file name of\n"
                ";; lsp/NAME.lua.  PLIST may have :cmd, :filetypes,\n"
                ";; :initialization-options and :workspace-configuration.\n\n"
                ";;; Code:\n\n"
                "(defconst eglot-lsp-settings-lspconfig-data-source-commit " (prin1-to-string commit) "\n"
                "  \"Commit of nvim-lspconfig this data is generated from.\")\n\n"
                "(defconst eglot-lsp-settings-lspconfig-data\n  '(")
        (let ((first t))
          (dolist (e entries)
            (unless first (insert "\n    "))
            (setq first nil)
            (insert (prin1-to-string e))))
        (insert ")\n  \"Server settings extracted from nvim-lspconfig.\")\n\n"
                "(provide 'eglot-lsp-settings-lspconfig-data)\n\n"
                ";;; eglot-lsp-settings-lspconfig-data.el ends here\n")))
    (princ (format "source commit: %s\nfiles: %d\nentries: %d\n" commit (length files) (length entries)))
    (dolist (key '(:cmd :filetypes :initialization-options :workspace-configuration))
      (princ (format "%s: %d\n" key (gethash key counts 0))))
    (princ (format "not extracted (%d):\n" (length failures)))
    (dolist (f (nreverse failures))
      (princ (format "  %s %s: %s\n" (nth 0 f) (nth 1 f) (nth 2 f))))))

(provide 'extract-lspconfig)

;;; extract-lspconfig.el ends here
