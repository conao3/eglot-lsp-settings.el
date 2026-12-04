;;; eglot-lsp-settings-e2e.el --- End-to-end tests for eglot-lsp-settings  -*- lexical-binding: t; -*-

;; Copyright (C) 2026  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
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

;; Fetch vim-lsp-settings and mason-registry, install typos-lsp and
;; gopls with the installers of vim-lsp-settings and pyright from
;; mason-registry, and start gopls and pyright with Eglot.  These tests
;; use the network; the gopls test needs `go' and the pyright test
;; needs `npm'.

;;; Code:

(require 'cort)
(require 'eglot)
(require 'eglot-lsp-settings)

(defvar eglot-lsp-settings-e2e--dir (make-temp-file "eglot-lsp-settings-e2e-" t)
  "Directory used as `eglot-lsp-settings-dir' for the tests.")

(setq eglot-lsp-settings-dir eglot-lsp-settings-e2e--dir)
(add-hook 'kill-emacs-hook (lambda () (delete-directory eglot-lsp-settings-e2e--dir t)))

(unless (fboundp 'go-mode)
  (define-derived-mode go-mode prog-mode "Go"
    "Stand-in major mode for Go."))

(unless (fboundp 'python-mode)
  (require 'python))

(defun eglot-lsp-settings-e2e--install (spec)
  "Install server SPEC and return non-nil on success."
  (vow-wait (eglot-lsp-settings--prepare (car (eglot-lsp-settings--parse-spec spec)) t) 300)
  (let ((result 'pending))
    (eglot-lsp-settings-install-server spec (lambda (ok) (setq result ok)))
    (with-timeout (900 (setq result 'timeout))
      (while (eq result 'pending)
        (accept-process-output nil 0.5)))
    (unless (eq result t)
      (with-current-buffer (eglot-lsp-settings--log-buffer)
        (princ (buffer-string))))
    result))

(defun eglot-lsp-settings-e2e--start (file mode)
  "Visit FILE in MODE, start Eglot, and return facts about the server.
The facts are the initialization options, the installed server name
and the workspace settings sent to the server."
  (with-current-buffer (find-file-noselect file)
    (funcall mode)
    (let ((eglot-sync-connect t))
      (apply #'eglot (eglot--guess-contact)))
    (let* ((server (eglot-current-server))
           (result (list (plist-get (eglot--saved-initargs server) :initializationOptions)
                         (eglot-lsp-settings--server-name server)
                         (eglot--workspace-configuration-plist server))))
      (ignore-errors (eglot-shutdown server nil 5))
      (ignore-errors (delete-process (jsonrpc--process server)))
      result)))

(defun eglot-lsp-settings-e2e--typos-lsp ()
  "Install typos-lsp from vim-lsp-settings and return facts about it."
  (list (eglot-lsp-settings-e2e--install "typos-lsp")
        (equal (executable-find "typos-lsp")
               (expand-file-name "typos-lsp"
                                 (eglot-lsp-settings--server-dir 'vim-lsp-settings "typos-lsp")))
        (zerop (call-process (executable-find "typos-lsp") nil nil nil "--version"))))

(defun eglot-lsp-settings-e2e--gopls ()
  "Install gopls from vim-lsp-settings, start it, and return facts about it."
  (if (not (executable-find "go"))
      'skipped
    (unless (eq t (eglot-lsp-settings-e2e--install "gopls"))
      (error "gopls installation failed"))
    (let* ((project (make-temp-file "eglot-lsp-settings-go-" t))
           (default-directory (file-name-as-directory project)))
      (call-process "go" nil nil nil "mod" "init" "example.com/t")
      (with-temp-file "main.go" (insert "package main\n\nfunc main() {}\n"))
      (unwind-protect
          (let ((facts (eglot-lsp-settings-e2e--start (expand-file-name "main.go" project) 'go-mode)))
            (list (plist-get (nth 0 facts) :matcher) (nth 1 facts)))
        (delete-directory project t)))))

(defun eglot-lsp-settings-e2e--pyright ()
  "Install pyright from mason-registry, start it, and return facts about it."
  (if (not (executable-find "npm"))
      'skipped
    (unless (eq t (eglot-lsp-settings-e2e--install "mason:pyright"))
      (error "pyright installation failed"))
    (let* ((project (make-temp-file "eglot-lsp-settings-py-" t))
           (default-directory (file-name-as-directory project)))
      (with-temp-file "main.py" (insert "print(1)\n"))
      (with-temp-file "pyproject.toml" (insert "[project]\nname = \"t\"\n"))
      (unwind-protect
          (let ((facts (eglot-lsp-settings-e2e--start (expand-file-name "main.py" project) 'python-mode)))
            (list (nth 1 facts) (nth 2 facts)))
        (delete-directory project t)))))

(cort-deftest eglot-lsp-settings-e2e/install
  '((:equal (eglot-lsp-settings-e2e--typos-lsp) '(t t t))
    (:member (eglot-lsp-settings-e2e--gopls) '(("fuzzy" (vim-lsp-settings . "gopls")) skipped))
    (:member (eglot-lsp-settings-e2e--pyright)
             '(((mason . "pyright") (:python (:analysis (:useLibraryCodeForTypes t))))
               skipped))))

;;; eglot-lsp-settings-e2e.el ends here
