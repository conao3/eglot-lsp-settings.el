;;; eglot-lsp-settings-tests.el --- Test definitions for eglot-lsp-settings  -*- lexical-binding: t; -*-

;; Copyright (C) 2024-2026  Naoya Yamashita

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

;; Test definitions for `eglot-lsp-settings'.  The files under
;; test/fixtures/ are copied from vim-lsp-settings (MIT License, see
;; LICENSE.vim-lsp-settings).

;;; Code:

(require 'cort)
(require 'eglot)
(require 'eglot-lsp-settings)
(require 'extract-settings (expand-file-name "../tools/extract-settings.el"
                                             (file-name-directory
                                              (or load-file-name buffer-file-name))))

(defconst eglot-lsp-settings-tests--fixtures
  (expand-file-name "fixtures" (file-name-directory (or load-file-name buffer-file-name)))
  "Directory of the test fixtures.")

(defmacro eglot-lsp-settings-tests--with-dir (&rest body)
  "Run BODY with `eglot-lsp-settings-dir' set to a fresh temporary directory.
The directory has vim-lsp-settings/settings.json from the fixtures."
  (declare (indent 0))
  `(let* ((eglot-lsp-settings-dir (make-temp-file "eglot-lsp-settings-" t))
          (eglot-lsp-settings--registry-cache nil)
          (eglot-lsp-settings--added-paths nil)
          (eglot-lsp-settings--added-programs nil)
          (eglot-server-programs eglot-server-programs)
          (exec-path exec-path)
          (process-environment (copy-sequence process-environment))
          (repo (expand-file-name "vim-lsp-settings" eglot-lsp-settings-dir)))
     (ignore repo)
     (make-directory (expand-file-name "installer" repo) t)
     (copy-file (expand-file-name "settings.json" eglot-lsp-settings-tests--fixtures)
                (expand-file-name "settings.json" repo))
     (unwind-protect
         (progn ,@body)
       (delete-directory eglot-lsp-settings-dir t))))

(defun eglot-lsp-settings-tests--fake-server (name &optional executable)
  "Create an installed server NAME whose program is EXECUTABLE."
  (let ((dir (eglot-lsp-settings--server-dir name)))
    (make-directory dir t)
    (let ((file (expand-file-name (or executable name) dir)))
      (with-temp-file file (insert "#!/bin/sh\n"))
      (set-file-modes file #o755))
    (with-temp-file (expand-file-name eglot-lsp-settings--installed-marker dir))
    dir))

(defun eglot-lsp-settings-tests--install (name script)
  "Install NAME with the installer SCRIPT text and return the result."
  (with-temp-file (expand-file-name (format "installer/install-%s.sh" name)
                                    (eglot-lsp-settings--repository-dir))
    (insert script))
  (let ((result 'pending))
    (eglot-lsp-settings-install-server name (lambda (ok) (setq result ok)))
    (with-timeout (30 (setq result 'timeout))
      (while (eq result 'pending)
        (accept-process-output nil 0.1)))
    result))


;;; Registry

(defun eglot-lsp-settings-tests--registry ()
  "Return facts about the registry parsed from the fixture."
  (eglot-lsp-settings-tests--with-dir
    (let ((reg (eglot-lsp-settings--registry)))
      (list (length reg)
            (cl-count "biome" reg :key #'car :test #'equal)
            (length (plist-get (cdr (assoc "biome" reg)) :filetypes))
            (plist-get (cdr (assoc "gopls" reg)) :requires)
            (cl-every (lambda (e) (not (string-search "/" (car e)))) reg)))))

(cort-deftest eglot-lsp-settings/registry
  '((:equal (eglot-lsp-settings-tests--registry) '(159 1 9 ("go") t))))


;;; Extraction

(defun eglot-lsp-settings-tests--extract (file name key)
  "Return KEY of server NAME extracted from fixture FILE."
  (let ((entries (eglot-lsp-settings-extract-file
                  (expand-file-name (concat "settings/" file) eglot-lsp-settings-tests--fixtures))))
    (plist-get (cdr (car (cl-find name entries :key #'caar :test #'equal))) key)))

(defun eglot-lsp-settings-tests--extract-failures (file)
  "Return the keys that fail to extract from fixture FILE."
  (mapcar #'car (cl-mapcan #'cdr (eglot-lsp-settings-extract-file
                                  (expand-file-name (concat "settings/" file)
                                                    eglot-lsp-settings-tests--fixtures)))))

(cort-deftest eglot-lsp-settings/extract
  '((:equal (eglot-lsp-settings-tests--extract "gopls.vim" "gopls" :initialization-options)
            '(:completeUnimported t :matcher "fuzzy"
              :ui.inlayhint.hints (:assignVariableTypes t :compositeLiteralFields t
                                   :compositeLiteralTypes t :constantValues t
                                   :functionTypeParameters t :parameterNames t
                                   :rangeVariableTypes t)
              :codelenses (:generate t :test t :run_vulncheck_exp t)))
    (:equal (eglot-lsp-settings-tests--extract "gopls.vim" "gopls" :allowlist)
            '("go" "gomod" "gohtmltmpl" "gotexttmpl"))
    (:equal (eglot-lsp-settings-tests--extract "gopls.vim" "gopls" :args) nil)
    (:equal (eglot-lsp-settings-tests--extract "rust-analyzer.vim" "rust-analyzer" :initialization-options)
            '(:completion (:autoimport (:enable t))))
    (:equal (eglot-lsp-settings-tests--extract "typescript-language-server.vim"
                                               "typescript-language-server" :args)
            '("--stdio"))
    (:equal (eglot-lsp-settings-tests--extract "pyright-langserver.vim"
                                               "pyright-langserver" :initialization-options)
            nil)
    (:equal (eglot-lsp-settings-tests--extract "pyright-langserver.vim"
                                               "pyright-langserver" :workspace-configuration)
            '(:python (:analysis (:useLibraryCodeForTypes t))))
    (:equal (eglot-lsp-settings-tests--extract "texlab.vim" "texlab" :workspace-configuration)
            `(:texlab (:build (:executable "latexmk" :args []))))
    (:equal (eglot-lsp-settings-tests--extract "haskell-language-server-wrapper.vim"
                                               "haskell-language-server" :allowlist)
            '("haskell" "lhaskell"))
    (:equal (eglot-lsp-settings-tests--extract-failures "yaml-language-server.vim")
            '("workspace_config"))))


;;; Eglot integration

(defun eglot-lsp-settings-tests--entry (mode)
  "Return the first `eglot-server-programs' entry that lists MODE."
  (cl-find-if (lambda (entry)
                (let ((modes (car entry)))
                  (cl-some (lambda (m) (eq mode (if (consp m) (car m) m)))
                           (if (listp modes) modes (list modes)))))
              eglot-server-programs))

(defun eglot-lsp-settings-tests--setup ()
  "Return facts about `eglot-lsp-settings-setup' with gopls installed."
  (eglot-lsp-settings-tests--with-dir
    (let* ((dir (eglot-lsp-settings-tests--fake-server "gopls"))
           (servers (eglot-lsp-settings-setup))
           (_again (eglot-lsp-settings-setup))
           (entry (eglot-lsp-settings-tests--entry 'go-mode)))
      (list servers
            (equal (car exec-path) dir)
            (cl-count dir exec-path :test #'equal)
            (cl-count dir (split-string (getenv "PATH") path-separator) :test #'equal)
            (equal (cadr entry) (expand-file-name "gopls" dir))
            (assq 'go-mode (car entry))
            (plist-get (plist-get (cddr entry) :initializationOptions) :matcher)
            (length eglot-lsp-settings--added-programs)))))

(defun eglot-lsp-settings-tests--alternatives ()
  "Return the contact type when two installed servers share a mode."
  (eglot-lsp-settings-tests--with-dir
    (eglot-lsp-settings-tests--fake-server "gopls")
    (eglot-lsp-settings-tests--fake-server "golangci-lint-langserver")
    (eglot-lsp-settings-setup)
    (functionp (cdr (eglot-lsp-settings-tests--entry 'go-mode)))))

(defun eglot-lsp-settings-tests--uninstall ()
  "Return facts after uninstalling a server."
  (eglot-lsp-settings-tests--with-dir
    (let ((dir (eglot-lsp-settings-tests--fake-server "gopls")))
      (eglot-lsp-settings-setup)
      (eglot-lsp-settings-uninstall-server "gopls")
      (list (file-exists-p dir)
            (member dir exec-path)
            eglot-lsp-settings--added-programs))))

(defun eglot-lsp-settings-tests--disabled ()
  "Return the go entry when registering servers is disabled."
  (eglot-lsp-settings-tests--with-dir
    (let ((eglot-lsp-settings-register-servers nil))
      (eglot-lsp-settings-tests--fake-server "gopls")
      (eglot-lsp-settings-setup)
      (cdr (eglot-lsp-settings-tests--entry 'go-mode)))))

(defun eglot-lsp-settings-tests--workspace-configuration ()
  "Return the workspace settings for a pyright process."
  (eglot-lsp-settings-tests--with-dir
    (let* ((dir (eglot-lsp-settings-tests--fake-server "pyright-langserver"))
           (program (expand-file-name "pyright-langserver" dir)))
      (cl-letf (((symbol-function 'jsonrpc--process) (lambda (_) 'proc))
                ((symbol-function 'process-command) (lambda (_) (list program "--stdio"))))
        (eglot-lsp-settings-workspace-configuration 'server)))))

(cort-deftest eglot-lsp-settings/setup
  '((:equal (eglot-lsp-settings-tests--setup)
            '(("gopls") t 1 1 t (go-mode :language-id "go") "fuzzy" 1))
    (:eq (eglot-lsp-settings-tests--alternatives) t)
    (:equal (eglot-lsp-settings-tests--uninstall) '(nil nil nil))
    (:equal (eglot-lsp-settings-tests--disabled) '("gopls"))
    (:equal (eglot-lsp-settings-tests--workspace-configuration)
            '(:python (:analysis (:useLibraryCodeForTypes t))))))


;;; Install

(defun eglot-lsp-settings-tests--failed-then-ok ()
  "Install a server whose installer fails, then succeeds."
  (eglot-lsp-settings-tests--with-dir
    (let ((first (eglot-lsp-settings-tests--install "gopls" "echo broken\nexit 1\n"))
          (after-fail (list (eglot-lsp-settings--installed-p "gopls")
                            (file-exists-p (eglot-lsp-settings--server-dir "gopls")))))
      (let ((second (eglot-lsp-settings-tests--install
                     "gopls" "printf '#!/bin/sh\\n' > gopls\nchmod +x gopls\n")))
        (list first after-fail second
              (eglot-lsp-settings--installed-p "gopls")
              (eglot-lsp-settings--installed-servers)
              (and (eglot-lsp-settings--executable "gopls") t))))))

(defun eglot-lsp-settings-tests--installer-command (text)
  "Return the installer command line for a script whose content is TEXT."
  (let ((file (make-temp-file "eglot-lsp-settings-installer-")))
    (unwind-protect
        (progn
          (with-temp-file file (insert text))
          (cl-substitute 'script file (eglot-lsp-settings--installer-command file)
                         :test #'equal))
      (delete-file file))))

(cort-deftest eglot-lsp-settings/installer-command
  '((:equal (eglot-lsp-settings-tests--installer-command "#!/bin/sh\nset -e\n") '("sh" script))
    (:equal (eglot-lsp-settings-tests--installer-command "#!/usr/bin/env bash\n") '("bash" script))
    (:equal (eglot-lsp-settings-tests--installer-command "#!/bin/bash -e\n") '("bash" "-e" script))
    (:equal (eglot-lsp-settings-tests--installer-command "set -e\n") '("sh" script))))

(cort-deftest eglot-lsp-settings/install
  '((:equal (eglot-lsp-settings-tests--failed-then-ok)
            '(nil (nil nil) t t ("gopls") t))))

;;; eglot-lsp-settings-tests.el ends here
