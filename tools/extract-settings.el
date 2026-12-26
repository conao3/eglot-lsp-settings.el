;;; extract-settings.el --- Generate eglot-lsp-settings-data.el from vim-lsp-settings  -*- lexical-binding: t; -*-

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

;; Read settings/*.vim of vim-lsp-settings and write the server
;; settings that are plain Vim literals into an Emacs Lisp data file.
;;
;;   emacs -Q --batch -l tools/extract-settings.el \
;;     -f eglot-lsp-settings-extract-batch VIM-LSP-SETTINGS-DIR OUTPUT-FILE
;;
;; The command prints the number of extracted values and every
;; setting that is not a plain literal.

;;; Code:

(require 'cl-lib)

(define-error 'eglot-lsp-settings-extract-error "Not a Vim literal")

(defvar eglot-lsp-settings-extract--src nil)
(defvar eglot-lsp-settings-extract--pos nil)

(defconst eglot-lsp-settings-extract--end-of-token "\\(?:[^[:alnum:]_]\\|\\'\\)"
  "Regexp that matches the character after a Vim keyword.")

(defun eglot-lsp-settings-extract--join-continuations (text)
  "Join Vim continuation lines in TEXT and drop continuation comments."
  (let (out)
    (dolist (line (split-string text "\n"))
      (cond
       ((string-match "\\`[ \t]*\"\\\\ " line))
       ((string-match "\\`[ \t]*\\\\\\(.*\\)\\'" line)
        (if out
            (setcar out (concat (car out) " " (match-string 1 line)))
          (push (match-string 1 line) out)))
       (t (push line out))))
    (string-join (nreverse out) "\n")))

(defun eglot-lsp-settings-extract--fail (message)
  "Signal a parse error with MESSAGE and the text at point."
  (let ((src eglot-lsp-settings-extract--src)
        (pos eglot-lsp-settings-extract--pos))
    (signal 'eglot-lsp-settings-extract-error
            (list (format "%s: %s" message
                          (substring src pos (min (length src) (+ pos 60))))))))

(defun eglot-lsp-settings-extract--skip-ws ()
  "Skip whitespace at point."
  (let ((src eglot-lsp-settings-extract--src))
    (while (and (< eglot-lsp-settings-extract--pos (length src))
                (memq (aref src eglot-lsp-settings-extract--pos) '(?\s ?\t ?\n ?\r)))
      (cl-incf eglot-lsp-settings-extract--pos))))

(defun eglot-lsp-settings-extract--peek ()
  "Return the next non-whitespace character."
  (eglot-lsp-settings-extract--skip-ws)
  (let ((src eglot-lsp-settings-extract--src))
    (and (< eglot-lsp-settings-extract--pos (length src))
         (aref src eglot-lsp-settings-extract--pos))))

(defun eglot-lsp-settings-extract--expect (char)
  "Consume CHAR or signal an error."
  (unless (eq (eglot-lsp-settings-extract--peek) char)
    (eglot-lsp-settings-extract--fail (format "expected %c" char)))
  (cl-incf eglot-lsp-settings-extract--pos))

(defun eglot-lsp-settings-extract--looking-at (regexp)
  "Return non-nil if REGEXP matches at the next non-whitespace point."
  (eglot-lsp-settings-extract--skip-ws)
  (eq (string-match regexp eglot-lsp-settings-extract--src
                    eglot-lsp-settings-extract--pos)
      eglot-lsp-settings-extract--pos))

(defun eglot-lsp-settings-extract--keyword (word value)
  "Consume Vim keyword WORD and return VALUE if it is at point."
  (when (eglot-lsp-settings-extract--looking-at
         (concat (regexp-quote word) eglot-lsp-settings-extract--end-of-token))
    (cl-incf eglot-lsp-settings-extract--pos (length word))
    (list value)))

(defun eglot-lsp-settings-extract--parse-sq-string ()
  "Parse a single-quoted Vim string at point."
  (cl-incf eglot-lsp-settings-extract--pos)
  (let ((src eglot-lsp-settings-extract--src) parts done)
    (while (not done)
      (let ((i (string-search "'" src eglot-lsp-settings-extract--pos)))
        (unless i (eglot-lsp-settings-extract--fail "unterminated string"))
        (push (substring src eglot-lsp-settings-extract--pos i) parts)
        (setq eglot-lsp-settings-extract--pos (1+ i))
        (if (and (< eglot-lsp-settings-extract--pos (length src))
                 (eq (aref src eglot-lsp-settings-extract--pos) ?'))
            (progn (push "'" parts) (cl-incf eglot-lsp-settings-extract--pos))
          (setq done t))))
    (apply #'concat (nreverse parts))))

(defun eglot-lsp-settings-extract--parse-dq-string ()
  "Parse a double-quoted Vim string at point."
  (unless (eglot-lsp-settings-extract--looking-at "\"\\(\\(?:[^\"\\\\]\\|\\\\.\\)*\\)\"")
    (eglot-lsp-settings-extract--fail "bad string"))
  (setq eglot-lsp-settings-extract--pos (match-end 0))
  (replace-regexp-in-string
   "\\\\\\(.\\)"
   (lambda (m) (pcase (aref m 1) (?n "\n") (?t "\t") (?r "\r") (c (string c))))
   (match-string 1 eglot-lsp-settings-extract--src) t t))

(defun eglot-lsp-settings-extract--parse-value ()
  "Parse a Vim literal at point and return it as JSON-like Lisp data.
Dictionaries become hash tables, lists become vectors, `v:true' is t,
`v:false' is :false and `v:null' is :null."
  (let ((c (eglot-lsp-settings-extract--peek)) kw)
    (cond
     ((null c) (eglot-lsp-settings-extract--fail "unexpected end"))
     ((eglot-lsp-settings-extract--looking-at "lsp_settings#get(")
      (eglot-lsp-settings-extract--parse-setting-expr))
     ((eq c ?{) (eglot-lsp-settings-extract--parse-dict))
     ((eq c ?\[) (eglot-lsp-settings-extract--parse-list))
     ((eq c ?') (eglot-lsp-settings-extract--parse-sq-string))
     ((eq c ?\") (eglot-lsp-settings-extract--parse-dq-string))
     ((setq kw (or (eglot-lsp-settings-extract--keyword "v:true" t)
                   (eglot-lsp-settings-extract--keyword "v:false" :false)
                   (eglot-lsp-settings-extract--keyword "v:null" :null)
                   (eglot-lsp-settings-extract--keyword "v:none" :null)))
      (car kw))
     ((eglot-lsp-settings-extract--looking-at "-?[0-9]+\\(?:\\.[0-9]+\\)?")
      (setq eglot-lsp-settings-extract--pos (match-end 0))
      (string-to-number (match-string 0 eglot-lsp-settings-extract--src)))
     (t (eglot-lsp-settings-extract--fail "non-literal")))))

(defun eglot-lsp-settings-extract--parse-dict ()
  "Parse a Vim dictionary at point."
  (eglot-lsp-settings-extract--expect ?{)
  (let ((table (make-hash-table :test #'equal)))
    (while (not (eq (eglot-lsp-settings-extract--peek) ?}))
      (let ((key (eglot-lsp-settings-extract--parse-value)))
        (unless (stringp key) (eglot-lsp-settings-extract--fail "non-string key"))
        (eglot-lsp-settings-extract--expect ?:)
        (puthash key (eglot-lsp-settings-extract--parse-value) table))
      (if (eq (eglot-lsp-settings-extract--peek) ?,)
          (cl-incf eglot-lsp-settings-extract--pos)
        (unless (eq (eglot-lsp-settings-extract--peek) ?})
          (eglot-lsp-settings-extract--fail "expected , or }"))))
    (eglot-lsp-settings-extract--expect ?})
    table))

(defun eglot-lsp-settings-extract--parse-list ()
  "Parse a Vim list at point."
  (eglot-lsp-settings-extract--expect ?\[)
  (let (items)
    (while (not (eq (eglot-lsp-settings-extract--peek) ?\]))
      (push (eglot-lsp-settings-extract--parse-value) items)
      (if (eq (eglot-lsp-settings-extract--peek) ?,)
          (cl-incf eglot-lsp-settings-extract--pos)
        (unless (eq (eglot-lsp-settings-extract--peek) ?\])
          (eglot-lsp-settings-extract--fail "expected , or ]"))))
    (eglot-lsp-settings-extract--expect ?\])
    (vconcat (nreverse items))))

(defun eglot-lsp-settings-extract--parse-setting-expr ()
  "Parse `lsp_settings#get(NAME, KEY, DEFAULT)' or a literal at point.
Return the default value."
  (if (eglot-lsp-settings-extract--looking-at "lsp_settings#\\(?:get\\|merge\\)(")
      (progn
        (setq eglot-lsp-settings-extract--pos (match-end 0))
        (eglot-lsp-settings-extract--parse-value)
        (eglot-lsp-settings-extract--expect ?,)
        (eglot-lsp-settings-extract--parse-value)
        (eglot-lsp-settings-extract--expect ?,)
        (prog1 (eglot-lsp-settings-extract--parse-value)
          (eglot-lsp-settings-extract--expect ?\))))
    (eglot-lsp-settings-extract--parse-value)))

(defun eglot-lsp-settings-extract--block-end (text start)
  "Return the index after the brace that matches the one at START in TEXT."
  (let ((depth 0) (i start) (n (length text)))
    (catch 'done
      (while (< i n)
        (let ((c (aref text i)))
          (cond
           ((eq c ?') (setq i (or (string-search "'" text (1+ i)) n)))
           ((eq c ?\")
            (cl-incf i)
            (while (and (< i n) (not (eq (aref text i) ?\")))
              (cl-incf i (if (eq (aref text i) ?\\) 2 1))))
           ((eq c ?{) (cl-incf depth))
           ((eq c ?}) (cl-decf depth) (when (= depth 0) (throw 'done (1+ i))))))
        (cl-incf i))
      n)))

(defun eglot-lsp-settings-extract--server-blocks (text)
  "Return the dictionary text of each server registration in TEXT.
A registration is a call of `lsp_settings#register_server' or a
`LspRegisterServer' command."
  (let ((start 0) blocks)
    (while (string-match (concat "\\(?:lsp_settings#register_server(\\|"
                                 "^[ \t]*LspRegisterServer[ \t]\\)[ \t\n]*")
                         text start)
      (let* ((beg (match-end 0))
             (end (eglot-lsp-settings-extract--block-end text beg)))
        (push (substring text beg end) blocks)
        (setq start end)))
    (nreverse blocks)))

(defun eglot-lsp-settings-extract--key (block key)
  "Extract KEY from BLOCK.
Return (ok . VALUE), (error . MESSAGE), or nil when KEY is absent."
  (when (string-match (format "'%s'[ \t\n]*:" (regexp-quote key)) block)
    (let ((eglot-lsp-settings-extract--src block)
          (eglot-lsp-settings-extract--pos (match-end 0)))
      (condition-case err
          (cons 'ok (eglot-lsp-settings-extract--parse-setting-expr))
        (eglot-lsp-settings-extract-error (cons 'error (cadr err)))))))

(defun eglot-lsp-settings-extract--command (block)
  "Extract (EXECUTABLE . ARGS) from the `cmd' of BLOCK.
Return (ok . (EXECUTABLE . ARGS)) or (error . MESSAGE)."
  (cond
   ((string-match
     (concat "'cmd'[ \t\n]*:[ \t\n]*{[^>]*->[ \t\n]*lsp_settings#get([^,]*,[^,]*,[ \t\n]*"
             "\\[lsp_settings#exec_path('\\([^']+\\)')\\]\\(?:)\\)?[ \t\n]*\\+[ \t\n]*"
             "lsp_settings#get([^,]*,[ \t\n]*'args',[ \t\n]*")
     block)
    (let ((exe (match-string 1 block))
          (eglot-lsp-settings-extract--src block)
          (eglot-lsp-settings-extract--pos (match-end 0)))
      (condition-case err
          (cons 'ok (cons exe (append (eglot-lsp-settings-extract--parse-value) nil)))
        (eglot-lsp-settings-extract-error (cons 'error (cadr err))))))
   ((string-match
     "'cmd'[ \t\n]*:[ \t\n]*{[^>]*->[ \t\n]*lsp_settings#get([^,]*,[^,]*,[ \t\n]*lsp_settings#exec_path('\\([^']+\\)'))"
     block)
    (cons 'ok (list (match-string 1 block))))
   (t (cons 'error "cmd is not `exec_path' followed by literal args"))))

(defun eglot-lsp-settings-extract--to-lisp (value)
  "Convert extracted VALUE to the form `jsonrpc' serializes.
Non-empty objects become plists with keyword keys, empty objects stay
hash tables, arrays stay vectors, false becomes :json-false and null
becomes nil."
  (cond
   ((hash-table-p value)
    (if (= 0 (hash-table-count value))
        (make-hash-table :test #'equal)
      (let (plist)
        (maphash (lambda (k v)
                   (setq plist (nconc plist (list (intern (concat ":" k))
                                                  (eglot-lsp-settings-extract--to-lisp v)))))
                 value)
        plist)))
   ((vectorp value) (vconcat (mapcar #'eglot-lsp-settings-extract--to-lisp value)))
   ((eq value :false) :json-false)
   ((eq value :null) nil)
   (t value)))

(defun eglot-lsp-settings-extract--meaningful (value)
  "Return VALUE unless it is null or an empty object."
  (unless (or (eq value :null)
              (and (hash-table-p value) (= 0 (hash-table-count value))))
    value))

(defun eglot-lsp-settings-extract-file (file)
  "Extract server entries from FILE.
Return a list of (ENTRY . FAILURES) where ENTRY is (NAME . PLIST)
and FAILURES is a list of (KEY . MESSAGE).  Invalid names yield nil
for NAME and a failure for the name key."
  (let ((text (eglot-lsp-settings-extract--join-continuations
               (with-temp-buffer (insert-file-contents file) (buffer-string))))
        result)
    (dolist (block (eglot-lsp-settings-extract--server-blocks text))
      (let (name entry failures)
        (pcase (eglot-lsp-settings-extract--key block "name")
          ((and `(ok . ,value) (guard (and (stringp value) (not (string-blank-p value)))))
           (setq name value))
          (`(error . ,msg) (push (cons "name" msg) failures))
          (_ (push '("name" . "expected a nonempty string") failures)))
        (pcase (eglot-lsp-settings-extract--command block)
          (`(ok . ,cmd) (setq entry (list :executable (car cmd) :args (cdr cmd))))
          (`(error . ,msg) (push (cons "cmd" msg) failures)))
        (dolist (spec '(("allowlist" . :allowlist)
                        ("initialization_options" . :initialization-options)
                        ("workspace_config" . :workspace-configuration)))
          (pcase (eglot-lsp-settings-extract--key block (car spec))
            (`(ok . ,value)
             (let ((value (eglot-lsp-settings-extract--meaningful value)))
               (when value
                 (setq entry
                       (plist-put entry (cdr spec)
                                  (if (eq (cdr spec) :allowlist)
                                      (append value nil)
                                    (eglot-lsp-settings-extract--to-lisp value)))))))
            (`(error . ,msg) (push (cons (car spec) msg) failures))))
        (push (cons (cons name entry) (nreverse failures)) result)))
    (nreverse result)))

(defun eglot-lsp-settings-extract--git-head (dir)
  "Return the commit hash of the git checkout DIR."
  (let ((default-directory (file-name-as-directory dir)))
    (string-trim (shell-command-to-string "git rev-parse HEAD"))))

(defun eglot-lsp-settings-extract-batch ()
  "Generate the data file from the command line arguments."
  (let* ((dir (expand-file-name (pop command-line-args-left)))
         (out (expand-file-name (pop command-line-args-left)))
         (files (directory-files (expand-file-name "settings" dir) t "\\.vim\\'"))
         (commit (eglot-lsp-settings-extract--git-head dir))
         (entries nil)
         (failures nil)
         (counts (make-hash-table :test #'equal)))
    (dolist (file files)
      (dolist (res (eglot-lsp-settings-extract-file file))
        (let ((entry (car res)))
          (when (car entry)
            (push entry entries)
            (dolist (key '(:executable :initialization-options :workspace-configuration :allowlist))
              (when (plist-member (cdr entry) key)
                (cl-incf (gethash key counts 0)))))
          (dolist (f (cdr res))
            (push (list (file-name-nondirectory file) (car f) (cdr f)) failures)))))
    (setq entries (sort entries (lambda (a b) (string< (car a) (car b)))))
    (with-temp-file out
      (let ((print-length nil) (print-level nil) (print-escape-newlines t))
        (insert ";;; eglot-lsp-settings-data.el --- Server settings from vim-lsp-settings  -*- lexical-binding: t; -*-\n\n"
                ";; This file is generated by tools/extract-settings.el.  Do not edit.\n\n"
                ";; The data below is derived from vim-lsp-settings\n"
                ";; (https://github.com/mattn/vim-lsp-settings) at commit\n"
                ";; " commit ".\n"
                ";; vim-lsp-settings is Copyright (c) 2019 Yasuhiro Matsumoto and is\n"
                ";; released under the MIT License; see LICENSE.vim-lsp-settings.\n\n"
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
                ";; Each entry is (NAME . PLIST).  PLIST may have :executable, :args,\n"
                ";; :allowlist, :initialization-options and :workspace-configuration.\n\n"
                ";;; Code:\n\n"
                "(defconst eglot-lsp-settings-data-source-commit " (prin1-to-string commit) "\n"
                "  \"Commit of vim-lsp-settings this data is generated from.\")\n\n"
                "(defconst eglot-lsp-settings-data\n  '(")
        (let ((first t))
          (dolist (e entries)
            (unless first (insert "\n    "))
            (setq first nil)
            (insert (prin1-to-string e))))
        (insert ")\n  \"Server settings extracted from vim-lsp-settings.\")\n\n"
                "(provide 'eglot-lsp-settings-data)\n\n"
                ";;; eglot-lsp-settings-data.el ends here\n")))
    (princ (format "source commit: %s\nservers: %d\n" commit (length entries)))
    (dolist (key '(:executable :allowlist :initialization-options :workspace-configuration))
      (princ (format "%s: %d\n" key (gethash key counts 0))))
    (princ (format "not extracted (%d):\n" (length failures)))
    (dolist (f (nreverse failures))
      (princ (format "  %s %s: %s\n" (nth 0 f) (nth 1 f) (nth 2 f))))))

(provide 'extract-settings)

;;; extract-settings.el ends here
