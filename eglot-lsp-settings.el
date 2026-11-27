;;; eglot-lsp-settings.el --- Install language servers for Eglot  -*- lexical-binding: t; -*-

;; Copyright (C) 2024-2026  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.1.1
;; Keywords: tools languages
;; Package-Requires: ((emacs "29.1"))
;; URL: https://github.com/conao3/eglot-lsp-settings.el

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

;; Install language servers with the installers of vim-lsp-settings
;; (https://github.com/mattn/vim-lsp-settings) and register them in
;; Eglot together with the server settings vim-lsp-settings ships.
;;
;; Add this to your init file:
;;
;;   (require 'eglot-lsp-settings)
;;   (eglot-lsp-settings-setup)
;;
;; Then run `M-x eglot-lsp-settings-install-server', choose a server,
;; and start Eglot with `M-x eglot' in a buffer of that language.
;; `M-x eglot-lsp-settings-list-servers' shows the servers,
;; `M-x eglot-lsp-settings-uninstall-server' removes one, and
;; `M-x eglot-lsp-settings-update-registry' updates vim-lsp-settings.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ansi-color)
(require 'comint)
(require 'tabulated-list)
(require 'eglot-lsp-settings-data)

(defvar eglot-server-programs)
(defvar eglot-workspace-configuration)
(declare-function eglot-alternatives "eglot" (alternatives))
(declare-function jsonrpc--process "jsonrpc" (conn))

(defgroup eglot-lsp-settings nil
  "Install language servers for Eglot."
  :group 'eglot
  :prefix "eglot-lsp-settings-"
  :link '(url-link :tag "GitHub" "https://github.com/conao3/eglot-lsp-settings.el"))

(defcustom eglot-lsp-settings-dir (locate-user-emacs-file "eglot-lsp-settings")
  "Directory that holds vim-lsp-settings and the installed servers."
  :type 'directory)

(defcustom eglot-lsp-settings-repository-url "https://github.com/mattn/vim-lsp-settings.git"
  "Git URL of vim-lsp-settings."
  :type 'string)

(defcustom eglot-lsp-settings-buffer-name "*eglot-lsp-settings*"
  "Name of the buffer that shows installer output."
  :type 'string)

(defcustom eglot-lsp-settings-register-servers t
  "Non-nil means `eglot-lsp-settings-setup' adds installed servers to Eglot.
The entries are added to the front of `eglot-server-programs'."
  :type 'boolean)

(defcustom eglot-lsp-settings-supply-workspace-configuration t
  "Non-nil means `eglot-lsp-settings-setup' supplies workspace settings.
The default value of `eglot-workspace-configuration' is set to
`eglot-lsp-settings-workspace-configuration' when it is nil.  A
buffer-local value, such as one from `.dir-locals.el', takes
precedence."
  :type 'boolean)

(defcustom eglot-lsp-settings-filetype-modes
  '(("bash" sh-mode bash-ts-mode)
    ("bzl" bazel-mode bazel-starlark-mode)
    ("c" c-mode c-ts-mode)
    ("clojure" clojure-mode clojure-ts-mode clojurescript-mode clojurec-mode)
    ("cpp" c++-mode c++-ts-mode)
    ("cs" csharp-mode csharp-ts-mode)
    ("css" css-mode css-ts-mode)
    ("dot" graphviz-dot-mode)
    ("gdscript3" gdscript-mode gdscript-ts-mode)
    ("gomod" go-dot-mod-mode go-mod-ts-mode)
    ("gowork" go-dot-work-mode go-work-ts-mode)
    ("html" html-mode mhtml-mode html-ts-mode)
    ("javascript" js-mode js-ts-mode javascript-mode)
    ("javascript.jsx" js-jsx-mode rjsx-mode)
    ("javascriptreact" js-jsx-mode rjsx-mode)
    ("json" json-mode json-ts-mode js-json-mode)
    ("jsonc" jsonc-mode json-ts-mode)
    ("lean" lean4-mode lean-mode)
    ("less" less-css-mode)
    ("lhaskell" haskell-literate-mode)
    ("make" makefile-mode makefile-gmake-mode makefile-bsdmake-mode)
    ("markdown" markdown-mode gfm-mode markdown-ts-mode)
    ("objc" objc-mode)
    ("objcpp" objc-mode)
    ("ocaml" tuareg-mode caml-mode)
    ("perl" perl-mode cperl-mode)
    ("plaintex" plain-tex-mode)
    ("proto" protobuf-mode protobuf-ts-mode)
    ("ps1" powershell-mode powershell-ts-mode)
    ("r" ess-r-mode r-mode)
    ("ruby" ruby-mode ruby-ts-mode enh-ruby-mode)
    ("sh" sh-mode bash-ts-mode)
    ("starlark" bazel-starlark-mode)
    ("systemverilog" verilog-mode verilog-ts-mode)
    ("terraform" terraform-mode hcl-mode)
    ("tex" tex-mode latex-mode LaTeX-mode plain-tex-mode)
    ("toml" toml-mode toml-ts-mode conf-toml-mode)
    ("typ" typst-ts-mode typst-mode)
    ("typescript" typescript-mode typescript-ts-mode)
    ("typescript.tsx" tsx-ts-mode typescript-tsx-mode)
    ("typescriptreact" tsx-ts-mode typescript-tsx-mode)
    ("typst" typst-ts-mode typst-mode)
    ("verilog" verilog-mode verilog-ts-mode)
    ("vim" vimrc-mode)
    ("yaml" yaml-mode yaml-ts-mode))
  "Alist of a Vim filetype and the major modes it corresponds to.
For a filetype FT, the modes `FT-mode' and `FT-ts-mode' are used in
addition to the modes listed here."
  :type '(alist :key-type string :value-type (repeat symbol)))

(defconst eglot-lsp-settings--installed-marker ".eglot-lsp-settings-installed"
  "File name written into a server directory after a successful install.")

(defvar eglot-lsp-settings--process nil
  "The running installer process.")

(defvar eglot-lsp-settings--registry-cache nil
  "Cached result of `eglot-lsp-settings--registry'.")

(defvar eglot-lsp-settings--added-paths nil
  "Directories `eglot-lsp-settings-setup' added to variable `exec-path'.")

(defvar eglot-lsp-settings--added-programs nil
  "Entries `eglot-lsp-settings-setup' added to `eglot-server-programs'.")


;;; Paths

(defun eglot-lsp-settings--repository-dir ()
  "Return the directory of the vim-lsp-settings clone."
  (expand-file-name "vim-lsp-settings" eglot-lsp-settings-dir))

(defun eglot-lsp-settings--servers-dir ()
  "Return the directory of the installed servers."
  (expand-file-name "servers" eglot-lsp-settings-dir))

(defun eglot-lsp-settings--server-dir (name)
  "Return the install directory of server NAME."
  (expand-file-name name (eglot-lsp-settings--servers-dir)))

(defun eglot-lsp-settings--installer (name)
  "Return the installer script of server NAME, or nil if there is none."
  (let ((file (expand-file-name
               (format "installer/install-%s.%s" name
                       (if (eq system-type 'windows-nt) "cmd" "sh"))
               (eglot-lsp-settings--repository-dir))))
    (and (file-exists-p file) file)))


;;; Registry

(defun eglot-lsp-settings--read-json (file)
  "Read the JSON FILE into plists with keyword keys and lists."
  (with-temp-buffer
    (insert-file-contents file)
    (json-parse-buffer :object-type 'plist :array-type 'list
                       :null-object nil :false-object nil)))

(defun eglot-lsp-settings--registry ()
  "Return the servers listed in the vim-lsp-settings settings.json.
The value is a list of (NAME . PLIST).  PLIST has :filetypes,
:requires, :description and :url.  A server listed under several
filetypes appears once."
  (or eglot-lsp-settings--registry-cache
      (setq eglot-lsp-settings--registry-cache
            (eglot-lsp-settings--parse-registry
             (eglot-lsp-settings--read-json
              (expand-file-name "settings.json" (eglot-lsp-settings--repository-dir)))))))

(defun eglot-lsp-settings--parse-registry (settings)
  "Convert the parsed settings.json SETTINGS into a server list.
See `eglot-lsp-settings--registry' for the format."
  (let (servers)
    (cl-loop for (key value) on settings by #'cddr
             when (listp value)
             do (let ((filetype (substring (symbol-name key) 1)))
                  (dolist (spec value)
                    (let* ((name (plist-get spec :command))
                           (cell (assoc name servers)))
                      (if cell
                          (unless (member filetype (plist-get (cdr cell) :filetypes))
                            (setcdr cell (plist-put (cdr cell) :filetypes
                                                    (append (plist-get (cdr cell) :filetypes)
                                                            (list filetype)))))
                        (push (cons name (list :filetypes (list filetype)
                                               :requires (plist-get spec :requires)
                                               :description (plist-get spec :description)
                                               :url (plist-get spec :url)))
                              servers))))))
    (sort servers (lambda (a b) (string< (car a) (car b))))))

(defun eglot-lsp-settings--installable-servers ()
  "Return the names of servers that have an installer."
  (cl-loop for (name . _) in (eglot-lsp-settings--registry)
           when (eglot-lsp-settings--installer name)
           collect name))

(defun eglot-lsp-settings--installed-p (name)
  "Return non-nil if server NAME is installed."
  (file-exists-p (expand-file-name eglot-lsp-settings--installed-marker
                                   (eglot-lsp-settings--server-dir name))))

(defun eglot-lsp-settings--installed-servers ()
  "Return the names of the installed servers."
  (let ((dir (eglot-lsp-settings--servers-dir)))
    (when (file-directory-p dir)
      (cl-loop for name in (directory-files dir nil "\\`[^.]")
               when (eglot-lsp-settings--installed-p name)
               collect name))))

(defun eglot-lsp-settings--ensure-repository ()
  "Clone vim-lsp-settings after asking the user, unless it is present."
  (let ((dir (eglot-lsp-settings--repository-dir)))
    (unless (file-exists-p (expand-file-name "settings.json" dir))
      (unless (y-or-n-p (format "Clone %s into %s? "
                                eglot-lsp-settings-repository-url dir))
        (user-error "Cloning vim-lsp-settings was declined"))
      (eglot-lsp-settings--clone-repository))))

(defun eglot-lsp-settings--clone-repository ()
  "Clone vim-lsp-settings into a temporary directory and move it in place."
  (unless (executable-find "git")
    (user-error "The `git' executable is required"))
  (let* ((dir (eglot-lsp-settings--repository-dir))
         (tmp (make-temp-name (concat dir "-tmp-"))))
    (make-directory eglot-lsp-settings-dir t)
    (unwind-protect
        (with-temp-buffer
          (unless (zerop (call-process "git" nil t nil "clone" "--depth" "1"
                                       eglot-lsp-settings-repository-url tmp))
            (error "Failed to clone %s: %s" eglot-lsp-settings-repository-url
                   (string-trim (buffer-string))))
          (when (file-exists-p dir)
            (delete-directory dir t))
          (rename-file tmp dir))
      (when (file-exists-p tmp)
        (delete-directory tmp t)))
    (setq eglot-lsp-settings--registry-cache nil)))

(defun eglot-lsp-settings--repository-commit ()
  "Return the commit hash of the vim-lsp-settings clone."
  (let ((default-directory (file-name-as-directory (eglot-lsp-settings--repository-dir))))
    (with-temp-buffer
      (when (zerop (call-process "git" nil t nil "rev-parse" "HEAD"))
        (string-trim (buffer-string))))))

;;;###autoload
(defun eglot-lsp-settings-update-registry ()
  "Update the vim-lsp-settings clone, cloning it if it is missing."
  (interactive)
  (let ((dir (eglot-lsp-settings--repository-dir)))
    (if (not (file-directory-p dir))
        (eglot-lsp-settings--ensure-repository)
      (let ((default-directory (file-name-as-directory dir)))
        (with-temp-buffer
          (unless (zerop (call-process "git" nil t nil "pull" "--ff-only"))
            (error "Failed to update vim-lsp-settings: %s" (string-trim (buffer-string)))))))
    (setq eglot-lsp-settings--registry-cache nil)
    (message "vim-lsp-settings is at %s (server settings are from %s)"
             (substring (or (eglot-lsp-settings--repository-commit) "unknown") 0 7)
             (substring eglot-lsp-settings-data-source-commit 0 7))))


;;; Installer output

(define-derived-mode eglot-lsp-settings-log-mode special-mode "LSP-Install"
  "Major mode for the output of language server installers.")

(defun eglot-lsp-settings--log-buffer ()
  "Return the buffer for installer output."
  (or (get-buffer eglot-lsp-settings-buffer-name)
      (with-current-buffer (get-buffer-create eglot-lsp-settings-buffer-name)
        (eglot-lsp-settings-log-mode)
        (current-buffer))))

(defun eglot-lsp-settings--log-insert (string)
  "Insert STRING at the end of the installer output buffer."
  (with-current-buffer (eglot-lsp-settings--log-buffer)
    (let ((inhibit-read-only t)
          (follow (= (point) (point-max))))
      (save-excursion
        (goto-char (point-max))
        (let ((start (point)))
          (insert string)
          (comint-carriage-motion (save-excursion (goto-char start) (line-beginning-position))
                                  (point))
          (ansi-color-apply-on-region start (point))))
      (when follow (goto-char (point-max)))
      (dolist (win (get-buffer-window-list (current-buffer) nil t))
        (set-window-point win (point-max))))))

(defun eglot-lsp-settings--filter (_proc string)
  "Insert installer output STRING."
  (eglot-lsp-settings--log-insert string))


;;; Install and uninstall

(defun eglot-lsp-settings--installer-command (script)
  "Return the command line to run installer SCRIPT.
On systems other than Windows, the interpreter is the program named on
the shebang line of SCRIPT, or sh when there is none."
  (if (eq system-type 'windows-nt)
      (list "cmd.exe" "/c" script)
    (let* ((line (with-temp-buffer
                   (insert-file-contents script nil 0 256)
                   (buffer-substring (point-min) (line-end-position))))
           (words (and (string-prefix-p "#!" line)
                       (split-string (substring line 2) "[ \t]+" t)))
           (words (if (equal (and words (file-name-nondirectory (car words))) "env")
                      (cdr words)
                    words)))
      (append (list (if words (file-name-nondirectory (car words)) "sh"))
              (cdr words)
              (list script)))))

(defun eglot-lsp-settings--read-server (prompt servers)
  "Read a server name with PROMPT from SERVERS."
  (unless servers
    (user-error "No servers to choose from"))
  (completing-read prompt servers nil t))

(defun eglot-lsp-settings--sentinel (name dir callback)
  "Return a process sentinel for installing NAME into DIR.
CALLBACK is called with non-nil on success."
  (lambda (proc _event)
    (unless (process-live-p proc)
      (let ((ok (and (eq (process-status proc) 'exit)
                     (zerop (process-exit-status proc)))))
        (if ok
            (progn
              (with-temp-file (expand-file-name eglot-lsp-settings--installed-marker dir)
                (insert (or (eglot-lsp-settings--repository-commit) "") "\n"))
              (eglot-lsp-settings--log-insert (format "\n%s is installed.\n" name))
              (eglot-lsp-settings-setup)
              (message "%s is installed" name))
          (when (file-exists-p dir)
            (delete-directory dir t))
          (eglot-lsp-settings--log-insert
           (format "\nFailed to install %s (%s).\n" name
                   (string-trim (format "%s %s" (process-status proc) (process-exit-status proc)))))
          (message "Failed to install %s; see %s" name eglot-lsp-settings-buffer-name))
        (when callback (funcall callback ok))))))

;;;###autoload
(defun eglot-lsp-settings-install-server (name &optional callback)
  "Install the language server NAME with its vim-lsp-settings installer.
The installer runs asynchronously and writes to the buffer named by
`eglot-lsp-settings-buffer-name'.  CALLBACK, if non-nil, is called with
non-nil when the installation succeeded and nil when it failed."
  (interactive
   (progn
     (eglot-lsp-settings--ensure-repository)
     (list (eglot-lsp-settings--read-server
            "Install server: "
            (cl-remove-if #'eglot-lsp-settings--installed-p
                          (eglot-lsp-settings--installable-servers))))))
  (eglot-lsp-settings--ensure-repository)
  (when (process-live-p eglot-lsp-settings--process)
    (user-error "Another installer is running"))
  (let* ((spec (or (cdr (assoc name (eglot-lsp-settings--registry)))
                   (user-error "Unknown server: %s" name)))
         (script (or (eglot-lsp-settings--installer name)
                     (user-error "No installer for %s" name)))
         (dir (eglot-lsp-settings--server-dir name)))
    (when (eglot-lsp-settings--installed-p name)
      (user-error "%s is already installed" name))
    (dolist (cmd (plist-get spec :requires))
      (unless (executable-find cmd)
        (user-error "%s needs the `%s' executable" name cmd)))
    (when (file-exists-p dir)
      (delete-directory dir t))
    (make-directory dir t)
    (let ((default-directory (file-name-as-directory dir)))
      (eglot-lsp-settings--log-insert
       (format "\nInstalling %s\n  installer: %s\n  directory: %s\n\n" name script dir))
      (when (called-interactively-p 'interactive)
        (display-buffer (eglot-lsp-settings--log-buffer)))
      (setq eglot-lsp-settings--process
            (make-process
             :name (format "eglot-lsp-settings-%s" name)
             :buffer nil
             :command (eglot-lsp-settings--installer-command script)
             :connection-type 'pipe
             :noquery t
             :filter #'eglot-lsp-settings--filter
             :sentinel (eglot-lsp-settings--sentinel name dir callback))))))

;;;###autoload
(defun eglot-lsp-settings-uninstall-server (name)
  "Delete the installed language server NAME."
  (interactive
   (list (eglot-lsp-settings--read-server
          "Uninstall server: " (eglot-lsp-settings--installed-servers))))
  (let ((dir (eglot-lsp-settings--server-dir name)))
    (unless (file-exists-p dir)
      (user-error "%s is not installed" name))
    (delete-directory dir t)
    (eglot-lsp-settings-setup)
    (message "%s is uninstalled" name)))


;;; Server list

(defun eglot-lsp-settings--list-entries ()
  "Return the `tabulated-list-entries' of the server list."
  (let ((installed (eglot-lsp-settings--installed-servers)))
    (cl-loop for (name . spec) in (eglot-lsp-settings--registry)
             for data = (cdr (assoc name eglot-lsp-settings-data))
             collect (list name
                           (vector name
                                   (cond ((member name installed) "installed")
                                         ((eglot-lsp-settings--installer name) "")
                                         (t "no installer"))
                                   (if (or (plist-get data :initialization-options)
                                           (plist-get data :workspace-configuration))
                                       "yes" "")
                                   (string-join (plist-get spec :filetypes) " ")
                                   (or (plist-get spec :description) ""))))))

(define-derived-mode eglot-lsp-settings-list-mode tabulated-list-mode "LSP-Servers"
  "Major mode for the list of language servers."
  (setq tabulated-list-format [("Server" 32 t)
                               ("Status" 12 t)
                               ("Settings" 8 t)
                               ("Filetypes" 30 t)
                               ("Description" 0 nil)])
  (setq tabulated-list-sort-key '("Server"))
  (add-hook 'tabulated-list-revert-hook
            (lambda () (setq tabulated-list-entries (eglot-lsp-settings--list-entries)))
            nil t)
  (tabulated-list-init-header))

;;;###autoload
(defun eglot-lsp-settings-list-servers ()
  "Show the language servers of vim-lsp-settings and their status."
  (interactive)
  (eglot-lsp-settings--ensure-repository)
  (with-current-buffer (get-buffer-create "*eglot-lsp-settings servers*")
    (eglot-lsp-settings-list-mode)
    (setq tabulated-list-entries (eglot-lsp-settings--list-entries))
    (tabulated-list-print)
    (pop-to-buffer (current-buffer))))


;;; Eglot integration

(defun eglot-lsp-settings--filetype-modes (filetype)
  "Return the major modes for the Vim FILETYPE.
The filetypes \"*\" and \"_\", which stand for any file, have none."
  (unless (member filetype '("*" "_"))
    (delete-dups
     (append (cdr (assoc filetype eglot-lsp-settings-filetype-modes))
             (list (intern (concat filetype "-mode"))
                   (intern (concat filetype "-ts-mode")))))))

(defun eglot-lsp-settings--executable (name)
  "Return the absolute path of the executable of installed server NAME."
  (let* ((data (cdr (assoc name eglot-lsp-settings-data)))
         (exe (or (plist-get data :executable) name))
         (dir (eglot-lsp-settings--server-dir name)))
    (cl-loop for file in (list exe (concat exe ".cmd") (concat exe ".exe"))
             for path = (expand-file-name file dir)
             when (file-executable-p path) return path)))

(defun eglot-lsp-settings--contact (name)
  "Return the Eglot contact of installed server NAME, or nil."
  (when-let* ((path (eglot-lsp-settings--executable name)))
    (let* ((data (cdr (assoc name eglot-lsp-settings-data)))
           (init (plist-get data :initialization-options)))
      (append (list path)
              (plist-get data :args)
              (when init (list :initializationOptions init))))))

(defun eglot-lsp-settings--filetypes (name)
  "Return the Vim filetypes server NAME handles."
  (or (plist-get (cdr (assoc name eglot-lsp-settings-data)) :allowlist)
      (and (file-exists-p (expand-file-name "settings.json" (eglot-lsp-settings--repository-dir)))
           (plist-get (cdr (assoc name (eglot-lsp-settings--registry))) :filetypes))))

(defun eglot-lsp-settings--server-programs (servers)
  "Return `eglot-server-programs' entries for the installed SERVERS.
Modes served by several servers get an `eglot-alternatives' contact."
  (let (by-mode)
    (dolist (name servers)
      (when-let* ((contact (eglot-lsp-settings--contact name)))
        (dolist (ft (eglot-lsp-settings--filetypes name))
          (dolist (mode (eglot-lsp-settings--filetype-modes ft))
            (let ((cell (assq mode by-mode)))
              (if cell
                  (unless (member contact (cddr cell))
                    (setcdr (cdr cell) (append (cddr cell) (list contact))))
                (push (cons mode (cons ft (list contact))) by-mode)))))))
    (let (groups)
      (dolist (cell (nreverse by-mode))
        (let* ((contacts (cddr cell))
               (group (assoc contacts groups)))
          (if group
              (setcdr group (append (cdr group) (list (list (car cell) :language-id (cadr cell)))))
            (push (list contacts (list (car cell) :language-id (cadr cell))) groups))))
      (mapcar (lambda (group)
                (let ((contacts (car group)))
                  (cons (cdr group)
                        (if (cdr contacts)
                            (eglot-alternatives contacts)
                          (car contacts)))))
              (nreverse groups)))))

(defun eglot-lsp-settings--server-name (server)
  "Return the name of the installed server run by SERVER, or nil."
  (when-let* ((proc (ignore-errors (jsonrpc--process server)))
              (program (car (process-command proc)))
              (dir (file-name-directory (expand-file-name program))))
    (let ((servers-dir (file-name-as-directory (eglot-lsp-settings--servers-dir))))
      (when (string-prefix-p servers-dir dir)
        (car (split-string (substring dir (length servers-dir)) "/"))))))

(defun eglot-lsp-settings-workspace-configuration (server)
  "Return the workspace settings vim-lsp-settings has for SERVER.
This is meant as the default value of `eglot-workspace-configuration'."
  (when-let* ((name (eglot-lsp-settings--server-name server)))
    (plist-get (cdr (assoc name eglot-lsp-settings-data)) :workspace-configuration)))

;;;###autoload
(defun eglot-lsp-settings-setup ()
  "Make the installed language servers available to Eglot.
Add the server directories to variable `exec-path' and PATH, and, unless
`eglot-lsp-settings-register-servers' is nil, add entries for the
installed servers to the front of `eglot-server-programs'.  Calling
this again replaces the entries it added before."
  (interactive)
  (require 'eglot)
  (let* ((servers (eglot-lsp-settings--installed-servers))
         (dirs (mapcar #'eglot-lsp-settings--server-dir servers)))
    (setq exec-path (cl-set-difference exec-path eglot-lsp-settings--added-paths :test #'equal))
    (let ((path (cl-set-difference (split-string (or (getenv "PATH") "") path-separator t)
                                   eglot-lsp-settings--added-paths :test #'equal)))
      (setenv "PATH" (string-join (append dirs path) path-separator)))
    (setq exec-path (append dirs exec-path))
    (setq eglot-lsp-settings--added-paths dirs)
    (setq eglot-server-programs
          (cl-remove-if (lambda (e) (memq e eglot-lsp-settings--added-programs))
                        eglot-server-programs))
    (setq eglot-lsp-settings--added-programs
          (and eglot-lsp-settings-register-servers
               (eglot-lsp-settings--server-programs servers)))
    (setq eglot-server-programs (append eglot-lsp-settings--added-programs eglot-server-programs))
    (when (and eglot-lsp-settings-supply-workspace-configuration
               (null (default-value 'eglot-workspace-configuration)))
      (setq-default eglot-workspace-configuration
                    #'eglot-lsp-settings-workspace-configuration))
    servers))

(provide 'eglot-lsp-settings)

;;; eglot-lsp-settings.el ends here
