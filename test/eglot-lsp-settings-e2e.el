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

;; Clone vim-lsp-settings, install typos-lsp and gopls with their
;; installers, and start gopls with Eglot.  These tests use the
;; network, and the gopls test needs the `go' executable.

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

(defun eglot-lsp-settings-e2e--install (name)
  "Install server NAME and return non-nil on success."
  (unless (file-exists-p (expand-file-name "settings.json" (eglot-lsp-settings--repository-dir)))
    (eglot-lsp-settings--clone-repository))
  (let ((result 'pending))
    (eglot-lsp-settings-install-server name (lambda (ok) (setq result ok)))
    (with-timeout (600 (setq result 'timeout))
      (while (eq result 'pending)
        (accept-process-output nil 0.5)))
    (unless (eq result t)
      (with-current-buffer (eglot-lsp-settings--log-buffer)
        (princ (buffer-string))))
    result))

(defun eglot-lsp-settings-e2e--typos-lsp ()
  "Install typos-lsp and return facts about it."
  (list (eglot-lsp-settings-e2e--install "typos-lsp")
        (equal (executable-find "typos-lsp")
               (expand-file-name "typos-lsp" (eglot-lsp-settings--server-dir "typos-lsp")))
        (file-executable-p (executable-find "typos-lsp"))))

(defun eglot-lsp-settings-e2e--gopls ()
  "Install gopls, start it with Eglot and return its initialization options."
  (if (not (executable-find "go"))
      'skipped
    (eglot-lsp-settings-e2e--install "gopls")
    (let* ((project (make-temp-file "eglot-lsp-settings-go-" t))
           (default-directory (file-name-as-directory project))
           (eglot-sync-connect t))
      (call-process "go" nil nil nil "mod" "init" "example.com/t")
      (with-temp-file "main.go" (insert "package main\n\nfunc main() {}\n"))
      (unwind-protect
          (with-current-buffer (find-file-noselect (expand-file-name "main.go" project))
            (go-mode)
            (apply #'eglot (eglot--guess-contact))
            (let* ((server (eglot-current-server))
                   (result (list (plist-get (plist-get (eglot--saved-initargs server)
                                                       :initializationOptions)
                                            :matcher)
                                 (eglot-lsp-settings--server-name server))))
              (ignore-errors (eglot-shutdown server nil 5))
              (ignore-errors (delete-process (jsonrpc--process server)))
              result))
        (delete-directory project t)))))

(cort-deftest eglot-lsp-settings-e2e/install
  '((:equal (eglot-lsp-settings-e2e--typos-lsp) '(t t t))
    (:member (eglot-lsp-settings-e2e--gopls) '(("fuzzy" "gopls") skipped))))

;;; eglot-lsp-settings-e2e.el ends here
