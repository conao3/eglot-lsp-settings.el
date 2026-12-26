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

;; Test definitions for `eglot-lsp-settings'.  Under test/fixtures/,
;; settings.json and settings/ are copied from vim-lsp-settings (MIT
;; License, see LICENSE.vim-lsp-settings), mason-registry.json is a part
;; of the registry.json of mason-registry (Apache License 2.0, see
;; LICENSE.mason-registry), and lspconfig/ is copied from nvim-lspconfig
;; (Apache License 2.0, see LICENSE.nvim-lspconfig).

;;; Code:

(require 'cort)
(require 'eglot)
(require 'eglot-lsp-settings)
(require 'extract-settings (expand-file-name "../tools/extract-settings.el"
                                             (file-name-directory
                                              (or load-file-name buffer-file-name))))
(require 'extract-lspconfig (expand-file-name "../tools/extract-lspconfig.el"
                                              (file-name-directory
                                               (or load-file-name buffer-file-name))))

(defconst eglot-lsp-settings-tests--fixtures
  (expand-file-name "fixtures" (file-name-directory (or load-file-name buffer-file-name)))
  "Directory of the test fixtures.")

(defmacro eglot-lsp-settings-tests--with-dir (&rest body)
  "Run BODY with `eglot-lsp-settings-dir' set to a fresh temporary directory.
The directory has vim-lsp-settings/settings.json and
mason-registry/registry.json from the fixtures."
  (declare (indent 0))
  `(let* ((eglot-lsp-settings-dir (make-temp-file "eglot-lsp-settings-" t))
          (eglot-lsp-settings--registry-cache nil)
          (eglot-lsp-settings--mason-cache nil)
          (eglot-lsp-settings--added-paths nil)
          (eglot-lsp-settings--added-programs nil)
          (eglot-lsp-settings--queue nil)
          (eglot-lsp-settings--current nil)
          (eglot-lsp-settings--worker nil)
          (eglot-lsp-settings--process nil)
          (eglot-lsp-settings-buffer-name (generate-new-buffer-name " *installer log*"))
          (eglot-lsp-settings-default-source 'vim-lsp-settings)
          (eglot-lsp-settings-ensure-servers nil)
          (eglot-lsp-settings-patch-elf nil)
          (eglot-server-programs eglot-server-programs)
          (eglot-workspace-configuration nil)
          (exec-path exec-path)
          (process-environment (copy-sequence process-environment))
          (repo (expand-file-name "vim-lsp-settings" eglot-lsp-settings-dir)))
     (ignore repo)
     (make-directory (expand-file-name "installer" repo) t)
     (copy-file (expand-file-name "settings.json" eglot-lsp-settings-tests--fixtures)
                (expand-file-name "settings.json" repo))
     (make-directory (file-name-directory (eglot-lsp-settings--mason-file)) t)
     (copy-file (expand-file-name "mason-registry.json" eglot-lsp-settings-tests--fixtures)
                (eglot-lsp-settings--mason-file))
     (unwind-protect
         (progn ,@body)
       (when (process-live-p eglot-lsp-settings--process)
         (delete-process eglot-lsp-settings--process))
       (when (get-buffer eglot-lsp-settings-buffer-name)
         (kill-buffer eglot-lsp-settings-buffer-name))
       (delete-directory eglot-lsp-settings-dir t))))

(defun eglot-lsp-settings-tests--fake-server (source name &optional executable marker)
  "Create an installed server NAME from SOURCE whose program is EXECUTABLE.
MARKER is added to the marker plist."
  (let* ((dir (eglot-lsp-settings--server-dir source name))
         (bin (eglot-lsp-settings--bin-dir source name)))
    (make-directory bin t)
    (let ((file (expand-file-name (or executable name) bin)))
      (with-temp-file file (insert "#!/bin/sh\n"))
      (set-file-modes file #o755))
    (with-temp-file (expand-file-name eglot-lsp-settings--installed-marker dir)
      (prin1 (append (list :source source :name name) marker) (current-buffer)))
    dir))

(defun eglot-lsp-settings-tests--wait (thunk)
  "Call THUNK with a callback and wait until the callback runs.
Return the value the callback received."
  (let ((result 'pending))
    (funcall thunk (lambda (ok) (setq result ok)))
    (with-timeout (60 (setq result 'timeout))
      (while (eq result 'pending)
        (accept-process-output nil 0.1)))
    result))

(defun eglot-lsp-settings-tests--install (name script)
  "Install vim-lsp-settings server NAME with the installer SCRIPT text."
  (with-temp-file (expand-file-name (format "installer/install-%s.sh" name)
                                    (eglot-lsp-settings--repository-dir))
    (insert script))
  (eglot-lsp-settings-tests--wait
   (lambda (cb) (eglot-lsp-settings-install-server name cb))))


;;; Registries

(defun eglot-lsp-settings-tests--registry ()
  "Return facts about the registries parsed from the fixtures."
  (eglot-lsp-settings-tests--with-dir
   (let ((reg (eglot-lsp-settings--registry))
         (mason (eglot-lsp-settings--mason-registry)))
     (list (length reg)
           (cl-count "biome" reg :key #'car :test #'equal)
           (length (plist-get (cdr (assoc "biome" reg)) :filetypes))
           (plist-get (cdr (assoc "gopls" reg)) :requires)
           (cl-every (lambda (e) (not (string-search "/" (car e)))) reg)
           (sort (mapcar #'car mason) #'string<)))))

(defun eglot-lsp-settings-tests--specs ()
  "Return how server names resolve to install sources."
  (eglot-lsp-settings-tests--with-dir
   (list (eglot-lsp-settings--parse-spec "gopls")
         (eglot-lsp-settings--parse-spec "mason:gopls")
         (eglot-lsp-settings--parse-spec "pyright")
         (eglot-lsp-settings--parse-spec "vim-lsp-settings:rubocop")
         (let ((eglot-lsp-settings-default-source 'mason))
           (list (eglot-lsp-settings--parse-spec "gopls")
                 (eglot-lsp-settings--parse-spec "pyright-langserver")
                 (eglot-lsp-settings--format-spec 'vim-lsp-settings "gopls")
                 (eglot-lsp-settings--format-spec 'mason "gopls"))))))

(cort-deftest eglot-lsp-settings/registry
              '((:equal (eglot-lsp-settings-tests--registry)
                        '(159 1 9 ("go") t ("gopls" "lua-language-server" "pyright" "rubocop"
                                            "rust-analyzer" "solargraph")))
                (:equal (eglot-lsp-settings-tests--specs)
                        '((vim-lsp-settings . "gopls")
                          (mason . "gopls")
                          (mason . "pyright")
                          (vim-lsp-settings . "rubocop")
                          ((mason . "gopls")
                           (vim-lsp-settings . "pyright-langserver")
                           "vim-lsp-settings:gopls"
                           "gopls")))))


;;; mason-registry plans

(defun eglot-lsp-settings-tests--plan (name)
  "Return the commands and marker of the mason-registry plan for NAME."
  (eglot-lsp-settings-tests--with-dir
   (cl-letf (((symbol-function 'eglot-lsp-settings--require) #'ignore)
             ((symbol-function 'eglot-lsp-settings--mason-targets)
              (lambda () '("linux_x64_gnu" "linux_x64" "linux" "unix"))))
     (let ((plan (eglot-lsp-settings--mason-plan name)))
       (list (cl-remove-if #'functionp (plist-get plan :steps))
             (plist-get plan :marker))))))

(cort-deftest eglot-lsp-settings/mason-plan
              '((:equal (eglot-lsp-settings-tests--plan "pyright")
                        '((("npm" "install" "--no-save" "--no-fund" "--no-audit" "--prefix" "{dir}"
                            "pyright@1.1.414"))
                          (:version "1.1.414" :lspconfig "pyright" :bins ("pyright" "pyright-langserver"))))
                (:equal (eglot-lsp-settings-tests--plan "gopls")
                        '((("env" "GOBIN={dir}/bin" "go" "install" "golang.org/x/tools/gopls@v0.24.0"))
                          (:version "v0.24.0" :lspconfig "gopls" :bins ("gopls"))))
                (:equal (eglot-lsp-settings-tests--plan "rust-analyzer")
                        '((("curl" "-fL" "-o" "rust-analyzer-x86_64-unknown-linux-gnu.gz"
                            "https://github.com/rust-lang/rust-analyzer/releases/download/2026-11-23/rust-analyzer-x86_64-unknown-linux-gnu.gz")
                           ("gzip" "-d" "-f" "rust-analyzer-x86_64-unknown-linux-gnu.gz"))
                          (:version "2026-11-23" :lspconfig "rust_analyzer" :bins ("rust-analyzer"))))
                (:equal (car (eglot-lsp-settings-tests--plan "lua-language-server"))
                        '(("curl" "-fL" "-o" "lua-language-server-3.19.2-linux-x64.tar.gz"
                           "https://github.com/LuaLS/lua-language-server/releases/download/3.19.2/lua-language-server-3.19.2-linux-x64.tar.gz")
                          ("mkdir" "-p" "libexec/")
                          ("tar" "-xf" "lua-language-server-3.19.2-linux-x64.tar.gz" "-C" "libexec/")
                          ("rm" "-f" "lua-language-server-3.19.2-linux-x64.tar.gz")))
                (:equal (car (eglot-lsp-settings-tests--plan "rubocop"))
                        '(("gem" "install" "--no-document" "--install-dir" "gems" "--bindir" "gem-bin"
                           "rubocop" "--version" "1.93.0")))))

(cort-deftest eglot-lsp-settings/mason-helpers
              '((:equal (eglot-lsp-settings--purl "pkg:golang/golang.org/x/tools/gopls@v0.24.0#cmd/x")
                        '(:type "golang" :namespace "golang.org/x/tools" :name "gopls" :version "v0.24.0"
                                :qualifiers nil :subpath "cmd/x"))
                (:equal (eglot-lsp-settings--purl "pkg:npm/@biomejs/biome@2.6.9")
                        '(:type "npm" :namespace "@biomejs" :name "biome" :version "2.6.9"
                                :qualifiers nil :subpath nil))
                (:equal (plist-get (eglot-lsp-settings--purl "pkg:cargo/foo@1.0?repository_url=https%3A%2F%2Fgithub.com%2Fa%2Fb&rev=true")
                                   :qualifiers)
                        '(("repository_url" . "https://github.com/a/b") ("rev" . "true")))
                (:equal (eglot-lsp-settings--template
                         "x-{{ version | strip_prefix \"v\" }}-{{source.asset.bin}}"
                         '(:version "v1.2" :source (:asset (:bin "b"))))
                        "x-1.2-b")
                (:equal (eglot-lsp-settings--template
                         "{{source.asset.bin}}"
                         '(:version "23.1" :source (:asset (:bin "clangd_{{version}}/bin/clangd"))))
                        "clangd_23.1/bin/clangd")))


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

(defun eglot-lsp-settings-tests--lspconfig (file key)
  "Return KEY extracted from the nvim-lspconfig fixture FILE."
  (plist-get (car (eglot-lsp-settings-lua-extract-file
                   (expand-file-name (concat "lspconfig/" file) eglot-lsp-settings-tests--fixtures)))
             key))

(cort-deftest eglot-lsp-settings/extract-lspconfig
              '((:equal (eglot-lsp-settings-tests--lspconfig "pyright.lua" :cmd)
                        '("pyright-langserver" "--stdio"))
                (:equal (eglot-lsp-settings-tests--lspconfig "pyright.lua" :filetypes) '("python"))
                (:equal (eglot-lsp-settings-tests--lspconfig "pyright.lua" :workspace-configuration)
                        '(:pyright (:disableTaggedHints t)
                                   :python (:analysis (:autoSearchPaths t :useLibraryCodeForTypes t
                                                                        :diagnosticMode "openFilesOnly"))))
                (:equal (eglot-lsp-settings-tests--lspconfig "gopls.lua" :cmd) '("gopls"))
                (:equal (eglot-lsp-settings-tests--lspconfig "gopls.lua" :filetypes)
                        '("go" "gomod" "gowork" "gotmpl"))
                (:equal (eglot-lsp-settings-tests--lspconfig "gopls.lua" :workspace-configuration)
                        '(:gopls (:semanticTokens t)))
                (:equal (eglot-lsp-settings-tests--lspconfig "lua_ls.lua" :workspace-configuration)
                        '(:Lua (:codeLens (:enable t) :hint (:enable t :semicolon "Disable"))))
                (:equal (eglot-lsp-settings-tests--lspconfig "rust_analyzer.lua" :cmd) '("rust-analyzer"))))


;;; Settings

(defun eglot-lsp-settings-tests--settings ()
  "Return the merged settings of a few servers."
  (list (plist-get (eglot-lsp-settings--settings 'vim-lsp-settings "gopls" nil)
                   :initialization-options)
        (eglot-lsp-settings--settings 'mason "pyright" "pyright")
        (plist-get (eglot-lsp-settings--settings 'vim-lsp-settings "pyright-langserver" nil)
                   :workspace-configuration)
        (plist-get (eglot-lsp-settings--settings 'mason "lua-language-server" "lua_ls")
                   :workspace-configuration)))

(cort-deftest eglot-lsp-settings/settings
              '((:equal (eglot-lsp-settings-tests--settings)
                        '((:completeUnimported t :matcher "fuzzy"
                                               :ui.inlayhint.hints (:assignVariableTypes t :compositeLiteralFields t
                                                                                         :compositeLiteralTypes t :constantValues t
                                                                                         :functionTypeParameters t :parameterNames t
                                                                                         :rangeVariableTypes t)
                                               :codelenses (:generate t :test t :run_vulncheck_exp t))
                          (:executable "pyright-langserver" :args ("--stdio") :filetypes ("python")
                                       :initialization-options nil
                                       :workspace-configuration (:python (:analysis (:useLibraryCodeForTypes t))))
                          (:python (:analysis (:useLibraryCodeForTypes t)))
                          (:Lua (:codeLens (:enable t) :hint (:enable t :semicolon "Disable")))))))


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
   (let* ((dir (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls"))
          (servers (eglot-lsp-settings-setup))
          (_again (eglot-lsp-settings-setup))
          (entry (eglot-lsp-settings-tests--entry 'go-mode))
          (contact (funcall (cdr entry))))
     (list servers
           (equal (car exec-path) dir)
           (cl-count dir exec-path :test #'equal)
           (cl-count dir (split-string (getenv "PATH") path-separator) :test #'equal)
           (equal (car contact) (expand-file-name "gopls" dir))
           (assq 'go-mode (car entry))
           (plist-get (plist-get (cdr contact) :initializationOptions) :matcher)
           (length eglot-lsp-settings--added-programs)))))

(defun eglot-lsp-settings-tests--mason-setup ()
  "Return the Eglot entry of pyright installed from mason-registry."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (eglot-lsp-settings-tests--fake-server
               'mason "pyright" "pyright-langserver"
               '(:version "1.1.414" :lspconfig "pyright" :bins ("pyright" "pyright-langserver")))))
     (eglot-lsp-settings-setup)
     (let* ((entry (eglot-lsp-settings-tests--entry 'python-mode))
            (contact (funcall (cdr entry))))
       (list (equal (car contact) (expand-file-name "bin/pyright-langserver" dir))
             (cdr contact)
             (and (member (expand-file-name "bin" dir) exec-path) t))))))

(defun eglot-lsp-settings-tests--alternatives ()
  "Check both local Go contacts and delegation to the chooser."
  (eglot-lsp-settings-tests--with-dir
   (let ((vim (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls"))
         (mason (eglot-lsp-settings-tests--fake-server 'mason "gopls" nil '(:lspconfig "gopls"))))
     (cl-letf (((symbol-function 'eglot-alternatives)
                (lambda (contacts)
                  (lambda (arg) (cons arg (mapcar #'car contacts))))))
       (eglot-lsp-settings-setup)
       (equal (funcall (cdr (eglot-lsp-settings-tests--entry 'go-mode)) 'local)
              (list 'local (expand-file-name "gopls" vim)
                    (expand-file-name "bin/gopls" mason)))))))

(defun eglot-lsp-settings-tests--uninstall ()
  "Return facts after uninstalling a server."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls")))
     (eglot-lsp-settings-setup)
     (eglot-lsp-settings-uninstall-server "gopls")
     (list (file-exists-p dir)
           (member dir exec-path)
           eglot-lsp-settings--added-programs))))

(defun eglot-lsp-settings-tests--disabled ()
  "Return the go entry when registering servers is disabled."
  (eglot-lsp-settings-tests--with-dir
   (let ((eglot-lsp-settings-register-servers nil))
     (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls")
     (eglot-lsp-settings-setup)
     (cdr (eglot-lsp-settings-tests--entry 'go-mode)))))

(defun eglot-lsp-settings-tests--workspace-configuration ()
  "Return the workspace settings for a mason-registry pyright process."
  (eglot-lsp-settings-tests--with-dir
   (let* ((dir (eglot-lsp-settings-tests--fake-server
                'mason "pyright" "pyright-langserver" '(:lspconfig "pyright")))
          (program (expand-file-name "bin/pyright-langserver" dir)))
     (cl-letf (((symbol-function 'jsonrpc--process) (lambda (_) 'proc))
               ((symbol-function 'process-command) (lambda (_) (list "emacs-lsp-booster" "--" program "--stdio"))))
       (list (eglot-lsp-settings--server-name 'server)
             (eglot-lsp-settings-workspace-configuration 'server))))))

(defun eglot-lsp-settings-tests--remote-contact ()
  "Return the gopls contact for a local and a remote directory."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls")
   (eglot-lsp-settings-setup)
   (let ((fn (cdr (eglot-lsp-settings-tests--entry 'go-mode))))
     (list (let ((default-directory "/tmp/")) (file-name-absolute-p (car (funcall fn))))
           (let ((default-directory "/ssh:host:/tmp/")) (car (funcall fn)))))))

(defun eglot-lsp-settings-tests--merge ()
  "Return the merged workspace settings for a local plist."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'mason "pyright" "pyright-langserver" '(:lspconfig "pyright"))
   (eglot-lsp-settings-setup)
   (with-temp-buffer
     (setq-local eglot-workspace-configuration '(:python (:analysis (:typeCheckingMode "strict"))))
     (eglot-lsp-settings--merge-local-configuration)
     (cl-letf (((symbol-function 'eglot-lsp-settings--server-name)
                (lambda (_) '(mason . "pyright"))))
       (list (functionp eglot-workspace-configuration)
             (funcall eglot-workspace-configuration 'server))))))

(cort-deftest eglot-lsp-settings/remote-and-merge
              '((:equal (eglot-lsp-settings-tests--remote-contact) '(t "gopls"))
                (:equal (eglot-lsp-settings--merge-plist '(:a (:b 1 :c 2) :d 3) '(:a (:c 9) :e 4))
                        '(:a (:b 1 :c 9) :d 3 :e 4))
                (:equal (eglot-lsp-settings-tests--merge)
                        '(t (:python (:analysis (:useLibraryCodeForTypes t :typeCheckingMode "strict")))))))

(cort-deftest eglot-lsp-settings/setup
              '((:equal (eglot-lsp-settings-tests--setup)
                        '(((vim-lsp-settings . "gopls")) t 1 1 t (go-mode :language-id "go") "fuzzy" 1))
                (:equal (eglot-lsp-settings-tests--mason-setup) '(t ("--stdio") t))
                (:eq (eglot-lsp-settings-tests--alternatives) t)
                (:equal (eglot-lsp-settings-tests--uninstall) '(nil nil nil))
                (:equal (eglot-lsp-settings-tests--disabled) '("gopls"))
                (:equal (eglot-lsp-settings-tests--workspace-configuration)
                        '((mason . "pyright") (:python (:analysis (:useLibraryCodeForTypes t)))))))


(defun eglot-lsp-settings-tests--remote-setup ()
  "Resolve two Go servers locally after setup in a remote buffer."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls")))
     (eglot-lsp-settings-tests--fake-server 'mason "gopls" nil '(:lspconfig "gopls"))
     (let ((default-directory "/ssh:host:/tmp/"))
       (eglot-lsp-settings-setup))
     (let ((default-directory temporary-file-directory)
           (exec-path nil)
           (contact (cdr (eglot-lsp-settings-tests--entry 'go-mode))))
       (list (equal (car (funcall contact)) (expand-file-name "gopls" dir))
             (let ((default-directory "/ssh:host:/tmp/"))
               (car (funcall contact))))))))

(cort-deftest eglot-lsp-settings/remote-setup
  '((:equal (eglot-lsp-settings-tests--remote-setup) '(t "gopls"))))


;;; Install

(defun eglot-lsp-settings-tests--failed-then-ok ()
  "Install a server whose installer fails, then succeeds."
  (eglot-lsp-settings-tests--with-dir
   (let ((first (eglot-lsp-settings-tests--install "gopls" "echo broken\nexit 1\n"))
         (after-fail (list (eglot-lsp-settings--installed-p 'vim-lsp-settings "gopls")
                           (file-exists-p (eglot-lsp-settings--server-dir 'vim-lsp-settings "gopls")))))
     (let ((second (eglot-lsp-settings-tests--install
                    "gopls" "printf '#!/bin/sh\\n' > gopls\nchmod +x gopls\n")))
       (list first after-fail second
             (eglot-lsp-settings--installed-servers)
             (and (eglot-lsp-settings--executable 'vim-lsp-settings "gopls") t)
             (eglot-lsp-settings--update-status 'vim-lsp-settings "gopls")
             (progn
               (with-temp-file (eglot-lsp-settings--installer "gopls") (insert "exit 0\n"))
               (eglot-lsp-settings--update-status 'vim-lsp-settings "gopls")))))))

(defun eglot-lsp-settings-tests--installer-command (text)
  "Return the installer command line for a script whose content is TEXT."
  (let ((file (make-temp-file "eglot-lsp-settings-installer-")))
    (unwind-protect
        (progn
          (with-temp-file file (insert text))
          (cl-substitute 'script file (eglot-lsp-settings--installer-command file)
                         :test #'equal))
      (delete-file file))))

(defun eglot-lsp-settings-tests--release-installer (&optional before)
  "Wait for the installer, run BEFORE if provided, then unblock its shell read."
  (with-timeout (5 (error "Installer did not start"))
    (while (not eglot-lsp-settings--process)
      (accept-process-output nil 0.01)))
  (when before (funcall before))
  (process-send-string eglot-lsp-settings--process "\n"))

(defun eglot-lsp-settings-tests--ensure ()
  "Run ensure for two vim-lsp-settings servers and return the order of installs."
  (eglot-lsp-settings-tests--with-dir
   (let ((order nil))
     (dolist (name '("gopls" "texlab"))
       (with-temp-file (expand-file-name (format "installer/install-%s.sh" name)
                                         (eglot-lsp-settings--repository-dir))
         (when (equal name "gopls") (insert "read -r ready\n"))
         (insert (format "printf '#!/bin/sh\\n' > %s\nchmod +x %s\n" name name))))
     (let ((eglot-lsp-settings-ensure-servers '("gopls" "texlab")))
       (eglot-lsp-settings--register)
       (vow-wait (eglot-lsp-settings-ensure) 10)
       (eglot-lsp-settings-tests--release-installer
        (lambda () (push (length eglot-lsp-settings--queue) order)))
       (with-timeout (30 nil)
         (while (or eglot-lsp-settings--current eglot-lsp-settings--queue)
           (accept-process-output nil 0.1)))
       (push (eglot-lsp-settings--installed-servers) order)
       (vow-wait (eglot-lsp-settings-ensure) 10)
       (push (list eglot-lsp-settings--current eglot-lsp-settings--queue) order))
     (nreverse order))))

(defun eglot-lsp-settings-tests--mason-mock-install ()
  "Install the mason-registry pyright with npm replaced by a stub."
  (eglot-lsp-settings-tests--with-dir
   (let ((stub (make-temp-file "eglot-lsp-settings-stub-" t)))
     (unwind-protect
         (progn
           (eglot-lsp-settings--write-wrapper
            (expand-file-name "npm" stub)
            '("dir=\"\""
              "while [ $# -gt 0 ]; do [ \"$1\" = --prefix ] && dir=\"$2\"; shift; done"
              "mkdir -p \"$dir/node_modules/.bin\""
              "for b in pyright pyright-langserver; do printf '#!/bin/sh\\n' > \"$dir/node_modules/.bin/$b\"; chmod +x \"$dir/node_modules/.bin/$b\"; done"))
           (let* ((exec-path (cons stub exec-path))
                  (process-environment (cons (concat "PATH=" stub path-separator (getenv "PATH"))
                                             process-environment))
                  (ok (eglot-lsp-settings-tests--wait
                       (lambda (cb) (eglot-lsp-settings-install-server "mason:pyright" cb)))))
             (list ok
                   (eglot-lsp-settings--read-marker 'mason "pyright")
                   (and (file-symlink-p (expand-file-name "bin/pyright-langserver"
                                                          (eglot-lsp-settings--server-dir 'mason "pyright")))
                        t)
                   (eglot-lsp-settings--update-status 'mason "pyright"))))
       (delete-directory stub t)))))

(defun eglot-lsp-settings-tests--ensure-fresh ()
  "Run ensure with an empty directory and a mason-only name without prefix.
The registries are fetched by copying the fixtures, and installs are
recorded instead of run."
  (let* ((eglot-lsp-settings-dir (make-temp-file "eglot-lsp-settings-" t))
         (eglot-lsp-settings--registry-cache nil)
         (eglot-lsp-settings--mason-cache nil)
         (eglot-lsp-settings-default-source 'vim-lsp-settings)
         (eglot-lsp-settings-ensure-servers '("pyright" "gopls"))
         (events nil)
         (ready (lambda (source)
                  (vow-then (vow-delay 0)
                            (lambda (_)
                              (push source events)
                              t)))))
    (unwind-protect
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked")))
                  ((symbol-function 'eglot-lsp-settings--clone-repository)
                   (lambda ()
                     (make-directory (expand-file-name "installer" (eglot-lsp-settings--repository-dir)) t)
                     (copy-file (expand-file-name "settings.json" eglot-lsp-settings-tests--fixtures)
                                (expand-file-name "settings.json" (eglot-lsp-settings--repository-dir)))
                     (funcall ready 'vim-lsp-settings)))
                  ((symbol-function 'eglot-lsp-settings--fetch-mason-registry)
                   (lambda ()
                     (make-directory (file-name-directory (eglot-lsp-settings--mason-file)) t)
                     (copy-file (expand-file-name "mason-registry.json" eglot-lsp-settings-tests--fixtures)
                                (eglot-lsp-settings--mason-file))
                     (funcall ready 'mason)))
                  ((symbol-function 'eglot-lsp-settings--enqueue)
                   (lambda (source name _cb) (push (cons source name) events))))
          (vow-wait (eglot-lsp-settings-ensure) 10)
          (nreverse events))
      (delete-directory eglot-lsp-settings-dir t))))

(defun eglot-lsp-settings-tests--failed-update ()
  "Reinstall gopls with a failing installer and return what is left."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--install "gopls" "printf '#!/bin/sh\\n' > gopls\nchmod +x gopls\n")
   (with-temp-file (eglot-lsp-settings--installer "gopls") (insert "read -r ready\nexit 1\n"))
   (let ((ok (eglot-lsp-settings-tests--wait
              (lambda (cb)
                (eglot-lsp-settings--enqueue 'vim-lsp-settings "gopls" cb)
                (eglot-lsp-settings-tests--release-installer #'eglot-lsp-settings-setup)))))
     (list ok
           (eglot-lsp-settings--installed-p 'vim-lsp-settings "gopls")
           (and (eglot-lsp-settings--executable 'vim-lsp-settings "gopls") t)
           (directory-files (expand-file-name "vim-lsp-settings" (eglot-lsp-settings--servers-dir))
                            nil "\\`[^.]")
           (and (eglot-lsp-settings-tests--entry 'go-mode)
                (functionp (cdr (eglot-lsp-settings-tests--entry 'go-mode))))))))

(cort-deftest eglot-lsp-settings/installer-command
              '((:equal (eglot-lsp-settings-tests--installer-command "#!/bin/sh\nset -e\n") '("sh" script))
                (:equal (eglot-lsp-settings-tests--installer-command "#!/usr/bin/env bash\n") '("bash" script))
                (:equal (eglot-lsp-settings-tests--installer-command "#!/bin/bash -e\n") '("bash" "-e" script))
                (:equal (eglot-lsp-settings-tests--installer-command "set -e\n") '("sh" script))))

(cort-deftest eglot-lsp-settings/install
              '((:equal (eglot-lsp-settings-tests--failed-then-ok)
                        '(nil (nil nil) t ((vim-lsp-settings . "gopls")) t current outdated))
                (:equal (eglot-lsp-settings-tests--ensure)
                        '(1 ((vim-lsp-settings . "gopls") (vim-lsp-settings . "texlab")) (nil nil)))
                (:equal (eglot-lsp-settings-tests--mason-mock-install)
                        '(t (:source mason :name "pyright" :version "1.1.414" :lspconfig "pyright"
                                     :bins ("pyright" "pyright-langserver"))
                            t current))
                (:equal (eglot-lsp-settings-tests--ensure-fresh)
                        '(vim-lsp-settings mason (mason . "pyright") (vim-lsp-settings . "gopls")))
                (:equal (eglot-lsp-settings-tests--failed-update) '(nil t t ("gopls") t))))


(defun eglot-lsp-settings-tests--queue-callbacks ()
  "Return the callbacks delivered by an install started from a killed buffer."
  (eglot-lsp-settings-tests--with-dir
   (with-temp-file (expand-file-name "installer/install-gopls.sh"
                                    (eglot-lsp-settings--repository-dir))
     (insert "read -r ready\nprintf '#!/bin/sh\\n' > gopls\nchmod +x gopls\n"))
   (let (results)
     (with-temp-buffer
       (eglot-lsp-settings-install-server
        "gopls" (lambda (ok) (push (list 'first ok) results)
                  (error "Callback failed"))))
     (eglot-lsp-settings-install-server "gopls" (lambda (ok) (push (list 'second ok) results)))
     (eglot-lsp-settings-tests--release-installer)
     (vow-wait eglot-lsp-settings--worker 5)
     (nreverse results))))

(defun eglot-lsp-settings-tests--list-status (name)
  "Return the visible Status cell for server NAME in the server list."
  (with-current-buffer eglot-lsp-settings--list-buffer-name
    (save-excursion
      (goto-char (point-min))
      (when (re-search-forward (concat "^" (regexp-quote name) "[[:blank:]]") nil t)
        (aref (tabulated-list-get-entry) 1)))))

(defun eglot-lsp-settings-tests--live-list ()
  "Return the list status before install, after install and after uninstall."
  (eglot-lsp-settings-tests--with-dir
   (let ((eglot-lsp-settings--list-buffer-name " *test server list*"))
     (save-window-excursion
       (unwind-protect
           (progn
             (eglot-lsp-settings-list-servers)
             (let ((before (eglot-lsp-settings-tests--list-status "gopls")))
               (eglot-lsp-settings-tests--install "gopls" "printf '#!/bin/sh\\n' > gopls\nchmod +x gopls\n")
               (let ((after (eglot-lsp-settings-tests--list-status "gopls")))
                 (eglot-lsp-settings-uninstall-server "gopls")
                 (list before after (eglot-lsp-settings-tests--list-status "gopls")))))
         (kill-buffer eglot-lsp-settings--list-buffer-name))))))

(defun eglot-lsp-settings-tests--install-resolution (spec)
  "Return the registry preparations and install queued for SPEC."
  (eglot-lsp-settings-tests--with-dir
   (delete-file (eglot-lsp-settings--mason-file))
   (let (preparations queued)
     (cl-letf (((symbol-function 'eglot-lsp-settings--prepare)
                (lambda (source &optional _)
                  (push source preparations)
                  (when (eq source 'mason)
                    (copy-file (expand-file-name "mason-registry.json"
                                                 eglot-lsp-settings-tests--fixtures)
                               (eglot-lsp-settings--mason-file)))
                  (vow-resolved t)))
               ((symbol-function 'eglot-lsp-settings--enqueue)
                (lambda (source name _) (setq queued (cons source name)))))
       (eglot-lsp-settings-install-server spec))
     (list (nreverse preparations) queued))))

(defun eglot-lsp-settings-tests--update-reports ()
  "Return update messages and queued updates for a partial registry."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'mason "pyright" "pyright-langserver")
   (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls")
   (with-temp-file (expand-file-name "installer/install-gopls.sh"
                                    (eglot-lsp-settings--repository-dir))
     (insert "exit 0\n"))
   (delete-file (eglot-lsp-settings--mason-file))
   (let (messages queued)
     (cl-letf (((symbol-function 'message)
                (lambda (fmt &rest args) (push (apply #'format fmt args) messages)))
               ((symbol-function 'eglot-lsp-settings--enqueue)
                (lambda (source name _) (push (cons source name) queued))))
       (eglot-lsp-settings-update-server "mason:pyright")
       (eglot-lsp-settings-update-all-servers)
       (eglot-lsp-settings-update-server "mason:pyright" t))
     (list (nreverse messages) (nreverse queued)))))

(cort-deftest eglot-lsp-settings/registry-resolution
  '((:equal (eglot-lsp-settings-tests--install-resolution "pyright")
            '((vim-lsp-settings mason) (mason . "pyright")))
    (:equal (eglot-lsp-settings-tests--install-resolution "mason:pyright")
            '((mason) (mason . "pyright")))
    (:equal (eglot-lsp-settings-tests--install-resolution "gopls")
            '((vim-lsp-settings) (vim-lsp-settings . "gopls")))
    (:equal (eglot-lsp-settings-tests--update-reports)
            '(("Cannot check updates for mason:pyright. Run M-x eglot-lsp-settings-update-registry."
               "Updating gopls. Cannot check updates for mason:pyright. Run M-x eglot-lsp-settings-update-registry.")
              ((vim-lsp-settings . "gopls") (mason . "pyright"))))))

(defun eglot-lsp-settings-tests--offline-mason ()
  "Return the status of an installed Mason server with its registry unavailable."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'mason "pyright" "pyright-langserver"
                                         '(:lspconfig "pyright"))
   (delete-file (eglot-lsp-settings--mason-file))
   (let ((row (cadr (assoc '(mason . "pyright") (eglot-lsp-settings--list-entries)))))
     (eglot-lsp-settings-update-all-servers)
     (eglot-lsp-settings-uninstall-server "pyright")
     (list (and row (aref row 1)) (eglot-lsp-settings--installed-servers)))))

(defun eglot-lsp-settings-tests--partial-registry ()
  "Return whether the list opens when one registry cannot be downloaded."
  (eglot-lsp-settings-tests--with-dir
   (let ((eglot-lsp-settings--list-buffer-name " *test server list*"))
     (delete-file (eglot-lsp-settings--mason-file))
     (save-window-excursion
       (unwind-protect
           (cl-letf (((symbol-function 'eglot-lsp-settings--ensure-mason-registry)
                      (lambda (&optional _) (vow-rejected '(file-error "Download failed")))))
             (eglot-lsp-settings-list-servers)
             (equal (eglot-lsp-settings-tests--list-status "gopls") "no installer"))
         (when-let* ((buffer (get-buffer eglot-lsp-settings--list-buffer-name)))
           (kill-buffer buffer)))))))

(defun eglot-lsp-settings-tests--read-only-install ()
  "Return whether a failed install removes a read-only module directory."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (eglot-lsp-settings--server-dir 'vim-lsp-settings "gopls")))
     (unwind-protect
         (list (eglot-lsp-settings-tests--install
                "gopls" "mkdir -p pkg/mod\ntouch pkg/mod/file\nchmod 500 pkg/mod\nexit 1\n")
               (file-exists-p dir)
               (with-current-buffer (eglot-lsp-settings--log-buffer)
                 (save-excursion
                   (goto-char (point-max))
                   (and (search-backward "Failed to install gopls (sh exited with 1)." nil t) t))))
       (when (file-exists-p (expand-file-name "pkg/mod" dir))
         (set-file-modes (expand-file-name "pkg/mod" dir) #o700))))))

(defun eglot-lsp-settings-tests--invalid-specs ()
  "Return the malformed server specs rejected by the uninstall command."
  (eglot-lsp-settings-tests--with-dir
   (cl-loop for spec in '("mason:.." "mason:name/subdir" "mason:" "missing:server")
            when (condition-case err
                     (progn (eglot-lsp-settings-uninstall-server spec) nil)
                   (user-error (string-prefix-p "Invalid server name:" (cadr err))))
            collect spec)))

(cort-deftest eglot-lsp-settings/install-state
  '((:equal (eglot-lsp-settings-tests--queue-callbacks) '((first t) (second t)))
    (:equal (eglot-lsp-settings-tests--live-list) '("no installer" "installed" ""))
    (:equal (eglot-lsp-settings-tests--offline-mason) '("installed" nil))
    (:eq (eglot-lsp-settings-tests--partial-registry) t)
    (:equal (eglot-lsp-settings-tests--read-only-install) '(nil nil t))
    (:equal (eglot-lsp-settings-tests--invalid-specs)
            '("mason:.." "mason:name/subdir" "mason:" "missing:server"))))


;;; Offline inspection and registry recovery

(defun eglot-lsp-settings-tests--registry-shapes ()
  "Return the well-formed entries among malformed and duplicate records."
  (eglot-lsp-settings-tests--with-dir
   (with-temp-file (eglot-lsp-settings--registry-file 'vim-lsp-settings)
     (insert "{\"go\":[null,42,{\"command\":\"invalid name\"},"
             "{\"command\":\"demo\",\"requires\":[\"go\",false]}],"
             "\"gomod\":[{\"command\":\"demo\",\"requires\":[\"go\",\"git\"],"
             "\"description\":\"A server\"}],\"ignored\":true}"))
   (with-temp-file (eglot-lsp-settings--mason-file)
     (insert "[null,\"ignored\",{\"name\":\"other\",\"categories\":[\"LSP\"]},"
             "{\"name\":\"demo\",\"categories\":[\"LSP\"],\"source\":{\"id\":\"pkg:npm/demo@1\"}},"
             "{\"name\":\"demo\",\"categories\":[\"LSP\"],\"source\":{\"id\":\"pkg:npm/demo@2\"}}]"))
   (list (eglot-lsp-settings--registry)
         (mapcar (lambda (entry) (list (car entry) (plist-get (plist-get (cdr entry) :source) :id)))
                 (eglot-lsp-settings--mason-registry)))))

(defun eglot-lsp-settings-tests--registry-recovery ()
  "Return results of replacing a populated registry with broken and valid data."
  (eglot-lsp-settings-tests--with-dir
   (let ((file (eglot-lsp-settings--mason-file))
         (before (assoc "pyright" (eglot-lsp-settings--mason-registry)))
         (eglot-lsp-settings--list-buffer-name " *test damaged registry*"))
     (with-temp-file file (insert "["))
     (let ((bad (condition-case nil
                    (progn (eglot-lsp-settings--mason-registry) nil)
                  (user-error t)))
           (status
            (save-window-excursion
              (unwind-protect
                  (progn (eglot-lsp-settings-list-servers)
                         (eglot-lsp-settings-tests--list-status "gopls"))
                (when-let* ((buffer (get-buffer eglot-lsp-settings--list-buffer-name)))
                  (kill-buffer buffer))))))
       (with-temp-file file (insert "[{\"name\":\"example\",\"categories\":[\"LSP\"],"
                                    "\"source\":{\"id\":\"pkg:npm/example@1\"}}]"))
       (list (and before t) bad status (mapcar #'car (eglot-lsp-settings--mason-registry)))))))

(defun eglot-lsp-settings-tests--registry-root-errors ()
  "Return whether invalid registry roots or extra content are rejected."
  (eglot-lsp-settings-tests--with-dir
   (cl-loop for text in '("{}" "[] false" "null")
            collect (progn
                      (with-temp-file (eglot-lsp-settings--mason-file) (insert text))
                      (condition-case nil
                          (progn (eglot-lsp-settings--mason-registry) nil)
                        (user-error t))))))

(defun eglot-lsp-settings-tests--ensure-with-other-source ()
  "Return preparation and queue calls for a partially satisfied ensure list."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'mason "gopls")
   (let ((eglot-lsp-settings-ensure-servers '("gopls" "mason:pyright" "bad name"))
         preparations queued)
     (cl-letf (((symbol-function 'eglot-lsp-settings--prepare)
                (lambda (source &optional _)
                  (push source preparations)
                  (vow-resolved t)))
               ((symbol-function 'eglot-lsp-settings--enqueue)
                (lambda (source name _) (push (cons source name) queued))))
       (vow-wait (eglot-lsp-settings-ensure) 5))
     (list preparations queued))))

(defun eglot-lsp-settings-tests--installed-list ()
  "Open the offline inventory and return its row before and after uninstalling."
  (eglot-lsp-settings-tests--with-dir
   (let* ((eglot-lsp-settings--installed-list-buffer-name " *test local inventory*")
          (key '(mason . "pyright"))
          (dir (eglot-lsp-settings-tests--fake-server 'mason "pyright" "pyright-server"
                                                     '(:version "1.2" :lspconfig "pyright"
                                                       :bins ("pyright-server")))))
     (cl-letf (((symbol-function 'eglot-lsp-settings--registry)
                (lambda () (error "Unexpected vim-lsp-settings registry read")))
               ((symbol-function 'eglot-lsp-settings--mason-registry)
                (lambda () (error "Unexpected Mason registry read")))
               ((symbol-function 'eglot-lsp-settings--prepare-all)
                (lambda () (error "Unexpected registry preparation"))))
       (save-window-excursion
         (unwind-protect
             (progn
               (call-interactively #'eglot-lsp-settings-list-installed-servers)
               (with-current-buffer eglot-lsp-settings--installed-list-buffer-name
                 (goto-char (point-min))
                 (search-forward "mason:pyright")
                 (let ((row (tabulated-list-get-entry)))
                   (eglot-lsp-settings-uninstall-server "mason:pyright")
                   (list (equal row (vector "mason:pyright" "1.2"
                                            (expand-file-name "bin/pyright-server" dir)))
                         (not (assoc key (eglot-lsp-settings--installed-list-entries)))
                         (string-empty-p (buffer-string))))))
           (when-let* ((buffer (get-buffer eglot-lsp-settings--installed-list-buffer-name)))
             (kill-buffer buffer))))))))

(defun eglot-lsp-settings-tests--linked-install ()
  "Return whether discovery and uninstall ignore a linked server directory."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (eglot-lsp-settings-tests--fake-server 'vim-lsp-settings "gopls"))
         (moved (expand-file-name "moved-server" eglot-lsp-settings-dir)))
     (rename-file dir moved)
     (make-symbolic-link moved dir)
     (list (eglot-lsp-settings-setup)
           (condition-case nil
               (progn (eglot-lsp-settings-uninstall-server "gopls") nil)
             (user-error t))
           (file-regular-p (expand-file-name eglot-lsp-settings--installed-marker moved))))))

(cort-deftest eglot-lsp-settings/offline-inspection
  '((:equal (eglot-lsp-settings-tests--registry-shapes)
            '((("demo" :filetypes ("go" "gomod") :requires ("go" "git")
                       :description "A server"))
              (("demo" "pkg:npm/demo@1"))))
    (:equal (eglot-lsp-settings-tests--registry-recovery) '(t t "no installer" ("example")))
    (:equal (eglot-lsp-settings-tests--registry-root-errors) '(t t t))
    (:equal (eglot-lsp-settings-tests--ensure-with-other-source) '((mason) ((mason . "pyright"))))
    (:equal (eglot-lsp-settings-tests--installed-list) '(t t t))
    (:equal (eglot-lsp-settings-tests--linked-install) '(nil t t))
    (:equal (eglot-lsp-settings--purl-qualifier
             (eglot-lsp-settings--purl "pkg:npm/demo@1?extra=a=b") "extra")
            "a=b")))


;;; Plans, start commands and extraction of upstream forms

(defun eglot-lsp-settings-tests--package-plan (source &optional bin)
  "Return the commands planned for a package with SOURCE and BIN.
Return the error symbol when there is no plan."
  (cl-letf (((symbol-function 'eglot-lsp-settings--require) #'ignore)
            ((symbol-function 'eglot-lsp-settings--mason-targets)
             (lambda () '("linux_x64_gnu" "linux_x64" "linux" "unix")))
            ((symbol-function 'eglot-lsp-settings--mason-registry)
             (lambda () `(("demo" :source ,source :bin ,bin)))))
    (condition-case err
        (cl-remove-if #'functionp
                      (plist-get (eglot-lsp-settings--mason-plan "demo") :steps))
      (error (car err)))))

(defun eglot-lsp-settings-tests--asset-plan (file &optional target)
  "Return the commands planned for the release asset FILE for TARGET."
  (eglot-lsp-settings-tests--package-plan
   `(:id "pkg:github/a/b@v1"
     :asset ,(if target `((:target ,target :file ,file)) `(:file ,file)))))

(cort-deftest eglot-lsp-settings/mason-assets
  '((:equal (eglot-lsp-settings-tests--asset-plan "demo-{{ version | strip_prefix \"v\" }}.jar")
            '(("curl" "-fL" "-o" "demo-1.jar"
               "https://github.com/a/b/releases/download/v1/demo-1.jar")))
    (:equal (eglot-lsp-settings-tests--asset-plan "demo" "win_x64") 'user-error)
    (:equal (eglot-lsp-settings-tests--asset-plan "demo.gz:libexec/" "linux")
            '(("curl" "-fL" "-o" "demo.gz" "https://github.com/a/b/releases/download/v1/demo.gz")
              ("mkdir" "-p" "libexec/")
              ("gzip" "-d" "-f" "demo.gz")
              ("mv" "demo" "libexec/")))
    (:equal (eglot-lsp-settings-tests--asset-plan "demo-linux:demo" "linux")
            '(("curl" "-fL" "-o" "demo" "https://github.com/a/b/releases/download/v1/demo-linux")))
    (:equal (eglot-lsp-settings-tests--asset-plan "demo.zip:../../" "linux") 'user-error)
    (:equal (eglot-lsp-settings-tests--asset-plan "demo-{{ version | unknown }}" "linux") 'error)
    (:equal (eglot-lsp-settings--template "sg{{source.asset.ext}}" '(:source (:asset (:file "a"))))
            "sg")
    (:equal (condition-case nil
                (eglot-lsp-settings--template "{{source.asset.ext}}" '(:source (:asset nil)))
              (error 'error))
            'error)))

(cort-deftest eglot-lsp-settings/mason-validation
  '((:equal (eglot-lsp-settings-tests--package-plan '(:id "pkg:npm/demo")) 'user-error)
    (:equal (eglot-lsp-settings-tests--package-plan '(:id "pkg:npm/demo@1") '(:../demo "npm:demo"))
            'user-error)
    (:equal (eglot-lsp-settings-tests--package-plan '(:id "pkg:npm/demo@1") '(:demo "exec:../../demo"))
            'user-error)
    (:equal (eglot-lsp-settings-tests--package-plan '(:id "pkg:npm/demo@1") '(:demo "npm:demo"))
            '(("npm" "install" "--no-save" "--no-fund" "--no-audit" "--prefix" "{dir}" "demo@1")))))

(defun eglot-lsp-settings-tests--command (source name bin cmd vim)
  "Return the arguments that start BIN of installed server NAME from SOURCE.
CMD is the start command in nvim-lspconfig and VIM the plist of an entry
in vim-lsp-settings.  Return `none' when the server has no contact."
  (eglot-lsp-settings-tests--with-dir
   (let ((eglot-lsp-settings-lspconfig-data `(("conf" :cmd ,cmd :filetypes ("demo"))))
         (eglot-lsp-settings-data (and vim `(("entry" ,@vim)))))
     (eglot-lsp-settings-tests--fake-server source name bin `(:lspconfig "conf" :bins (,bin)))
     (let ((contact (eglot-lsp-settings--contact source name)))
       (if contact (cdr contact) 'none)))))

(defun eglot-lsp-settings-tests--shipped-command (name bin lspconfig)
  "Return the arguments of Mason server NAME with program BIN and LSPCONFIG."
  (eglot-lsp-settings-tests--with-dir
   (eglot-lsp-settings-tests--fake-server 'mason name bin `(:lspconfig ,lspconfig :bins (,bin)))
   (cl-loop for arg in (cdr (eglot-lsp-settings--contact 'mason name))
            while (stringp arg) collect arg)))

(cort-deftest eglot-lsp-settings/start-command
  '((:equal (eglot-lsp-settings-tests--command 'mason "demo" "demo" '("demo" "serve") nil) '("serve"))
    (:equal (eglot-lsp-settings-tests--command 'mason "demo-ls" "demo-ls" '("demo" "serve" "--x") nil) nil)
    (:equal (eglot-lsp-settings-tests--command 'mason "demo" "demo" '("java" "-jar" "demo.jar") nil) nil)
    (:equal (eglot-lsp-settings-tests--command 'mason "demo-lsp" "demo-lsp" '("demo-ls" "--stdio") nil)
            '("--stdio"))
    (:equal (eglot-lsp-settings-tests--command 'mason "demo" "demo-ls" nil
                                               '(:executable "demo-ls" :args ("--stdio")))
            '("--stdio"))
    (:equal (eglot-lsp-settings-tests--command 'mason "demo" "demo-ls" nil nil) 'none)
    (:equal (eglot-lsp-settings-tests--shipped-command
             "typescript-language-server" "typescript-language-server" "ts_ls")
            '("--stdio"))
    (:equal (eglot-lsp-settings-tests--shipped-command "svelte-language-server" "svelteserver" "svelte")
            '("--stdio"))
    (:equal (plist-get (eglot-lsp-settings--settings 'vim-lsp-settings "tsc" nil) :args)
            '("--lsp" "--stdio"))))

(defun eglot-lsp-settings-tests--with-text (function text)
  "Return the result of FUNCTION on a temporary file that contains TEXT."
  (let ((file (make-temp-file "eglot-lsp-settings-source-")))
    (unwind-protect
        (progn (with-temp-file file (insert text))
               (funcall function file))
      (delete-file file))))

(defun eglot-lsp-settings-tests--lua (&rest lines)
  "Return the settings and failed keys of a Lua table with body LINES."
  (let ((result (eglot-lsp-settings-tests--with-text
                 #'eglot-lsp-settings-lua-extract-file
                 (concat "return {\n" (string-join lines "\n") "\n}\n"))))
    (cons (car result) (mapcar #'car (cdr result)))))

(cort-deftest eglot-lsp-settings/extract-forms
  '((:equal (eglot-lsp-settings-tests--with-text
             #'eglot-lsp-settings-extract-file
             (concat "augroup demo\n  au!\n  LspRegisterServer {\n"
                     "    \\ 'name': 'demo',\n"
                     "    \\ 'cmd': {server_info->lsp_settings#get('demo', 'cmd', [lsp_settings#exec_path('demo')]"
                     "+lsp_settings#get('demo', 'args', ['--lsp']))},\n"
                     "    \\ 'allowlist': lsp_settings#get('demo', 'allowlist', ['x']),\n"
                     "    \\ }\naugroup END\n"))
            '((("demo" :executable "demo" :args ("--lsp") :allowlist ("x")))))
    (:equal (mapcar #'car
                    (eglot-lsp-settings-tests--with-text
                     #'eglot-lsp-settings-extract-file
                     (concat "LspRegisterServer {'name':'x','note':\"\\\"}\",'allowlist':['go']}\n"
                             "LspRegisterServer {'name':'y','note':\"{\"}\n"
                             "LspRegisterServer {'name':'z'}\n")))
            '(("x" :allowlist ("go")) ("y") ("z")))
    (:equal (mapcar (lambda (res) (list (caar res) (mapcar #'car (cdr res))))
                    (eglot-lsp-settings-tests--with-text
                     #'eglot-lsp-settings-extract-file
                     (concat "LspRegisterServer {'name':get_name()}\n"
                             "LspRegisterServer {}\n"
                             "LspRegisterServer {'name':42}\n"
                             "LspRegisterServer {'name':''}\n")))
            '((nil ("name" "cmd")) (nil ("name" "cmd"))
              (nil ("name" "cmd")) (nil ("name" "cmd"))))
    (:equal (eglot-lsp-settings-tests--lua
             "cmd = function() if a then b() elseif c then d() else e() end end,"
             "filetypes = { 'x' },")
            '((:filetypes ("x")) "cmd"))
    (:equal (eglot-lsp-settings-tests--lua "cmd = function() local End = 1 return End end,"
                                           "filetypes = { 'x' },")
            '((:filetypes ("x")) "cmd"))
    (:equal (eglot-lsp-settings-tests--lua "settings = { a = nil, ['b'] = nil, c = false },")
            '((:workspace-configuration (:c :json-false))))
    (:equal (eglot-lsp-settings-tests--lua
             "cmd = function(dispatchers, config)"
             "  local cmd = 'demo'"
             "  if (config or {}).root_dir then"
             "    local local_cmd = vim.fs.joinpath(config.root_dir, 'node_modules/.bin', cmd)"
             "    if vim.fn.executable(local_cmd) == 1 then"
             "      cmd = local_cmd"
             "    end"
             "  end"
             "  return vim.lsp.rpc.start({ cmd, '--stdio' }, dispatchers)"
             "end,")
            '((:cmd ("demo" "--stdio"))))
    (:equal (eglot-lsp-settings-tests--lua
             "cmd = function(d)" "  local cmd = 'demo'" "  cmd = other()"
             "  return vim.lsp.rpc.start({ cmd, '--stdio' }, d)" "end,")
            '(nil "cmd"))
    (:equal (eglot-lsp-settings-tests--lua
             "cmd = function(d)" "  return vim.lsp.rpc.start({ 'demo', port() }, d)" "end,")
            '(nil "cmd"))
    (:equal (mapcar #'car (cdr (eglot-lsp-settings-tests--with-text
                                #'eglot-lsp-settings-lua-extract-file
                                "return vim.tbl_extend('force', vim.lsp.config.a, {\n})\n")))
            '("config"))))


;;; Patching executables for NixOS

(defun eglot-lsp-settings-tests--patch-elf ()
  "Patch a directory with a foreign ELF, a Nix ELF and a script.
Return the patchelf calls that change files and the files the log names."
  (eglot-lsp-settings-tests--with-dir
   (let ((dir (make-temp-file "eglot-lsp-settings-elf-" t))
         (calls nil))
     (unwind-protect
         (progn
           (dolist (f '("foreign" "nix" "lib/libfoo.so"))
             (make-directory (file-name-directory (expand-file-name f dir)) t)
             (with-temp-file (expand-file-name f dir)
               (set-buffer-multibyte nil)
               (insert "\177ELF rest")))
           (with-temp-file (expand-file-name "script" dir) (insert "#!/bin/sh\n"))
           (cl-letf (((symbol-function 'eglot-lsp-settings--nix-toolchain)
                      (lambda () '("patchelf" "/nix/store/g/lib/ld.so" ("/nix/store/g/lib" "/nix/store/z/lib"))))
                     ((symbol-function 'eglot-lsp-settings--patchelf)
                      (lambda (_bin &rest args)
                        (let ((file (file-name-nondirectory (car (last args)))))
                          (if (equal (car args) "--print-interpreter")
                              (pcase file
                                ("foreign" '(0 . "/lib64/ld-linux-x86-64.so.2"))
                                ("nix" '(0 . "/nix/store/x/lib/ld.so"))
                                (_ '(1 . "cannot find section")))
                            (push (cons file (butlast args)) calls)
                            '(0 . ""))))))
             (eglot-lsp-settings--patch-elf dir))
           (list calls
                 (with-current-buffer (eglot-lsp-settings--log-buffer)
                   (let (names)
                     (save-excursion
                       (goto-char (point-min))
                       (while (re-search-forward "^patched \\([^ :]+\\):" nil t)
                         (push (match-string 1) names)))
                     (nreverse names)))))
       (delete-directory dir t)
       (kill-buffer (eglot-lsp-settings--log-buffer))))))

(defun eglot-lsp-settings-tests--patch-step ()
  "Return whether install plans end with the patch step."
  (eglot-lsp-settings-tests--with-dir
   (with-temp-file (expand-file-name "installer/install-gopls.sh" (eglot-lsp-settings--repository-dir))
     (insert "exit 0\n"))
   (cl-letf (((symbol-function 'eglot-lsp-settings--require) #'ignore))
     (list (let ((eglot-lsp-settings-patch-elf t))
             (eq (car (last (plist-get (eglot-lsp-settings--plan 'vim-lsp-settings "gopls") :steps)))
                 #'eglot-lsp-settings--patch-elf))
           (let ((eglot-lsp-settings-patch-elf nil))
             (length (plist-get (eglot-lsp-settings--plan 'vim-lsp-settings "gopls") :steps)))))))

(cort-deftest eglot-lsp-settings/patch-elf
              '((:equal (eglot-lsp-settings-tests--patch-elf)
                        '((("foreign" "--set-interpreter" "/nix/store/g/lib/ld.so"
                            "--add-rpath" "/nix/store/g/lib:/nix/store/z/lib"))
                          ("foreign")))
                (:equal (eglot-lsp-settings-tests--patch-step) '(t 1))))

(defun eglot-lsp-settings-tests--autoloads ()
  "Return facts about the autoloads generated from the package file."
  (let ((dir (make-temp-file "eglot-lsp-settings-autoloads-" t))
        (src (expand-file-name "../eglot-lsp-settings.el" (file-name-directory eglot-lsp-settings-tests--fixtures))))
    (unwind-protect
        (let ((file (expand-file-name "autoloads.el" dir)))
          (copy-file src (expand-file-name "eglot-lsp-settings.el" dir))
          (loaddefs-generate dir file)
          (with-temp-buffer
            (insert-file-contents file)
            (list (and (string-search "vow-defun" (buffer-string)) t)
                  (and (string-search "(autoload 'eglot-lsp-settings-ensure " (buffer-string)) t)
                  (and (string-search "(autoload 'eglot-lsp-settings-setup " (buffer-string)) t)
                  (and (string-search "(autoload 'eglot-lsp-settings-list-installed-servers " (buffer-string)) t))))
      (delete-directory dir t))))

(cort-deftest eglot-lsp-settings/autoloads
  '((:equal (eglot-lsp-settings-tests--autoloads) '(nil t t t))))

;;; eglot-lsp-settings-tests.el ends here
