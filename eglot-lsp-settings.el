;;; eglot-lsp-settings.el --- Install language servers for Eglot  -*- lexical-binding: t; -*-

;; Copyright (C) 2024-2026  Naoya Yamashita

;; Author: Naoya Yamashita <conao3@gmail.com>
;; Version: 0.3.2
;; Keywords: tools languages
;; Package-Requires: ((emacs "31.1") (vow "0.0.1"))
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
;; (https://github.com/mattn/vim-lsp-settings) or the package
;; definitions of mason-registry
;; (https://github.com/mason-org/mason-registry), and register them in
;; Eglot together with the server settings of vim-lsp-settings and
;; nvim-lspconfig (https://github.com/neovim/nvim-lspconfig).
;;
;; Add this to your init file:
;;
;;   (require 'eglot-lsp-settings)
;;   (setq eglot-lsp-settings-ensure-servers '("gopls" "mason:pyright"))
;;   (eglot-lsp-settings-setup)
;;
;; Then start Eglot with `M-x eglot' in a buffer of that language.
;; `M-x eglot-lsp-settings-install-server' installs one more server,
;; `M-x eglot-lsp-settings-list-servers' shows the servers,
;; `M-x eglot-lsp-settings-uninstall-server' removes one,
;; `M-x eglot-lsp-settings-update-all-servers' reinstalls the servers
;; whose version or installer changed, and
;; `M-x eglot-lsp-settings-update-registry' updates vim-lsp-settings and
;; mason-registry.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'ansi-color)
(require 'comint)
(require 'json)
(require 'tabulated-list)
(require 'url-util)
(require 'vow)
(require 'eglot-lsp-settings-data)
(require 'eglot-lsp-settings-lspconfig-data)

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
  "Directory that holds the registries and the installed servers."
  :type 'directory)

(defcustom eglot-lsp-settings-repository-url "https://github.com/mattn/vim-lsp-settings.git"
  "Git URL of vim-lsp-settings."
  :type 'string)

(defcustom eglot-lsp-settings-mason-registry-url
  "https://github.com/mason-org/mason-registry/releases/latest/download/registry.json.zip"
  "URL of the zipped registry.json of mason-registry."
  :type 'string)

(defcustom eglot-lsp-settings-mason-checksums-url
  "https://github.com/mason-org/mason-registry/releases/latest/download/checksums.txt"
  "URL of the SHA-256 checksums of the mason-registry release."
  :type 'string)

(defcustom eglot-lsp-settings-default-source 'vim-lsp-settings
  "Install source used for a server name without a source prefix.
The value is `vim-lsp-settings' or `mason'.  A name that only the
other source has uses the other source."
  :type '(choice (const vim-lsp-settings) (const mason)))

(defcustom eglot-lsp-settings-ensure-servers nil
  "Servers that `eglot-lsp-settings-setup' installs when they are missing.
Each element is a server name such as \"gopls\", or a name with a
source prefix such as \"mason:pyright\" or \"vim-lsp-settings:gopls\".
A name without a prefix uses `eglot-lsp-settings-default-source'."
  :type '(repeat string))

(defcustom eglot-lsp-settings-buffer-name "*eglot-lsp-settings*"
  "Name of the buffer that shows installer output."
  :type 'string)

(defcustom eglot-lsp-settings-register-servers t
  "Non-nil means `eglot-lsp-settings-setup' adds installed servers to Eglot.
The entries are added to the front of `eglot-server-programs'."
  :type 'boolean)

(defcustom eglot-lsp-settings-patch-elf 'auto
  "Whether to patch the ELF executables of installed servers for NixOS.
When non-nil, executables that use an interpreter outside /nix/store
get the Nix dynamic linker and library directories with patchelf
after an install, and each patched file is shown in the installer
output.  The value `auto' patches on NixOS only."
  :type '(choice (const :tag "On NixOS" auto) (const :tag "Always" t) (const :tag "Never" nil)))

(defcustom eglot-lsp-settings-patch-elf-libraries '("stdenv.cc.cc.lib" "zlib")
  "Nixpkgs attributes whose lib directories patched executables search.
The lib directory of glibc is always added."
  :type '(repeat string))

(defcustom eglot-lsp-settings-supply-workspace-configuration t
  "Non-nil means `eglot-lsp-settings-setup' supplies workspace settings.
The default value of `eglot-workspace-configuration' is set to
`eglot-lsp-settings-workspace-configuration' when it is nil.  A
plist set by local variables, such as one from `.dir-locals.el', is
merged on top of the supplied settings."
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

(defconst eglot-lsp-settings--sources '(vim-lsp-settings mason)
  "The install sources.")

(defconst eglot-lsp-settings--bin-kinds
  '("npm" "pypi" "cargo" "golang" "gem" "node" "python" "java-jar" "exec")
  "Kinds of mason-registry binaries that `eglot-lsp-settings--link-bins' links.")

(defconst eglot-lsp-settings--installed-marker ".eglot-lsp-settings-installed"
  "File name written into a server directory after a successful install.
It holds a plist with :source, :name and, depending on the source,
:version, :installer-sha256 and :lspconfig.")

(defvar eglot-lsp-settings--process nil
  "The running installer process.")

(defvar eglot-lsp-settings--queue nil
  "Installs waiting for the running one, as a list of plists.")

(defvar eglot-lsp-settings--current nil
  "The install that is running, as a plist.")

(defvar eglot-lsp-settings--registry-cache nil
  "Cached result of `eglot-lsp-settings--registry'.")

(defvar eglot-lsp-settings--mason-cache nil
  "Cached result of `eglot-lsp-settings--mason-registry'.")

(defvar eglot-lsp-settings--added-paths nil
  "Directories `eglot-lsp-settings-setup' added to variable `exec-path'.")

(defvar eglot-lsp-settings--added-programs nil
  "Entries `eglot-lsp-settings-setup' added to `eglot-server-programs'.")


;;; Paths

(defun eglot-lsp-settings--repository-dir ()
  "Return the directory of the vim-lsp-settings clone."
  (expand-file-name "vim-lsp-settings" eglot-lsp-settings-dir))

(defun eglot-lsp-settings--mason-file ()
  "Return the path of the extracted mason-registry registry.json."
  (expand-file-name "mason-registry/registry.json" eglot-lsp-settings-dir))

(defun eglot-lsp-settings--servers-dir ()
  "Return the directory of the installed servers."
  (expand-file-name "servers" eglot-lsp-settings-dir))

(defun eglot-lsp-settings--valid-name-p (name)
  "Return non-nil if NAME is a valid server or executable name."
  (and (stringp name)
       (string-match-p "\\`[[:alnum:]_+-][[:alnum:]_.+-]*\\'" name)))

(defun eglot-lsp-settings--server-dir (source name)
  "Return the install directory of server NAME from SOURCE."
  (unless (and (memq source eglot-lsp-settings--sources)
               (eglot-lsp-settings--valid-name-p name))
    (user-error "Invalid server: %s:%s" source name))
  (expand-file-name name (expand-file-name (symbol-name source)
                                           (eglot-lsp-settings--servers-dir))))

(defun eglot-lsp-settings--linked-install-p (dir)
  "Return non-nil if DIR or either managed parent is a symbolic link."
  (let ((dir (directory-file-name dir)))
    (or (file-symlink-p dir)
        (file-symlink-p (directory-file-name (file-name-directory dir)))
        (file-symlink-p (eglot-lsp-settings--servers-dir)))))

(defun eglot-lsp-settings--installer (name)
  "Return the vim-lsp-settings installer script of NAME, or nil."
  (let ((file (expand-file-name
               (format "installer/install-%s.%s" name
                       (if (eq system-type 'windows-nt) "cmd" "sh"))
               (eglot-lsp-settings--repository-dir))))
    (and (file-regular-p file) file)))


;;; Server names

(defun eglot-lsp-settings--format-spec (source name)
  "Return the server name string for NAME from SOURCE.
The source prefix is left out when SOURCE is the default source."
  (if (eq source eglot-lsp-settings-default-source)
      name
    (format "%s:%s" source name)))

(defconst eglot-lsp-settings--source-prefix "\\`\\(vim-lsp-settings\\|mason\\):"
  "Pattern for a source prefix in a server spec.")

(defun eglot-lsp-settings--split-spec (spec)
  "Return (SOURCE . NAME) for SPEC without consulting any registry.
SOURCE is nil if SPEC does not have an explicit source prefix."
  (let* ((case-fold-search nil)
         (explicit (and (stringp spec)
                        (string-match eglot-lsp-settings--source-prefix spec)))
         (source (and explicit (intern (match-string 1 spec))))
         (name (if explicit (substring spec (match-end 0)) spec)))
    (unless (eglot-lsp-settings--valid-name-p name)
      (user-error "Invalid server name: %s" spec))
    (cons source name)))

(defun eglot-lsp-settings--parse-spec (spec &optional installed)
  "Return (SOURCE . NAME) for the server name string SPEC.
An unqualified name uses the default source before the other source.
When INSTALLED is non-nil, look for an installed server.  Otherwise,
look in the loaded registries."
  (pcase-let* ((`(,source . ,name) (eglot-lsp-settings--split-spec spec))
               (default eglot-lsp-settings-default-source)
               (other (car (remq default eglot-lsp-settings--sources)))
               (known (if installed #'eglot-lsp-settings--installed-p
                        #'eglot-lsp-settings--known-p)))
    (cons (or source (if (and (not (funcall known default name))
                             (funcall known other name))
                         other default))
          name)))

(defun eglot-lsp-settings--registry-file (source)
  "Return the path of the cached registry for SOURCE."
  (pcase source
    ('vim-lsp-settings
     (expand-file-name "settings.json" (eglot-lsp-settings--repository-dir)))
    ('mason (eglot-lsp-settings--mason-file))))

(defun eglot-lsp-settings--available-registry (source)
  "Return the registry of SOURCE if it is present and readable.
Report a broken cache without preventing use of the other source."
  (when (file-exists-p (eglot-lsp-settings--registry-file source))
    (condition-case err
        (pcase source
          ('vim-lsp-settings (eglot-lsp-settings--registry))
          ('mason (eglot-lsp-settings--mason-registry)))
      ((file-error user-error)
       (message "eglot-lsp-settings: %s" (error-message-string err))
       nil))))

(defun eglot-lsp-settings--known-p (source name)
  "Return non-nil if SOURCE has a server NAME in its loaded registry."
  (assoc name (eglot-lsp-settings--available-registry source)))


;;; vim-lsp-settings registry

(defun eglot-lsp-settings--read-json (file opening)
  "Read registry FILE into plists and lists, checking its OPENING character."
  (condition-case err
      (with-temp-buffer
        (insert-file-contents file)
        (skip-chars-forward " \t\n\r")
        (unless (eq (char-after) opening)
          (user-error "Invalid registry in %s: expected %c" file opening))
        (prog1 (json-parse-buffer :object-type 'plist :array-type 'list
                                 :null-object nil :false-object nil)
          (skip-chars-forward " \t\n\r")
          (unless (eobp)
            (user-error "Invalid registry in %s: unexpected trailing data" file))))
    (json-error
     (user-error "Invalid registry in %s: %s" file (error-message-string err)))))

(defun eglot-lsp-settings--cached-registry (file opening parser cache)
  "Read FILE with OPENING and PARSER, saving the result in variable CACHE."
  (let* ((attrs (file-attributes file))
         (key (list file (file-attribute-modification-time attrs)
                    (file-attribute-size attrs) (file-attribute-inode-number attrs)))
         (cached (symbol-value cache)))
    (if (and attrs (equal key (car cached)))
        (cdr cached)
      (let ((registry (funcall parser (eglot-lsp-settings--read-json file opening))))
        (set cache (cons key registry))
        registry))))

(defun eglot-lsp-settings--strings (value)
  "Return the nonempty strings in VALUE, if it is a list."
  (when (proper-list-p value)
    (cl-remove-if-not (lambda (item) (and (stringp item) (not (string-empty-p item)))) value)))

(defun eglot-lsp-settings--registry ()
  "Return the servers listed in the vim-lsp-settings settings.json.
The value is a list of (NAME . PLIST).  PLIST has :filetypes,
:requires, :description and :url.  A server listed under several
filetypes appears once."
  (eglot-lsp-settings--cached-registry
   (eglot-lsp-settings--registry-file 'vim-lsp-settings) ?{
   #'eglot-lsp-settings--parse-registry 'eglot-lsp-settings--registry-cache))

(defun eglot-lsp-settings--parse-registry (settings)
  "Convert parsed vim-lsp-settings SETTINGS into a sorted server list.
See `eglot-lsp-settings--registry' for the format."
  (let ((servers (make-hash-table :test #'equal))
        entries)
    (cl-loop for (key specs) on settings by #'cddr
             for filetype = (substring (symbol-name key) 1)
             when (and (not (string-empty-p filetype)) (listp specs))
             do (dolist (spec specs)
                  (when-let* (((eglot-lsp-settings--plist-p spec))
                              (name (plist-get spec :command))
                              ((eglot-lsp-settings--valid-name-p name)))
                    (let ((data (gethash name servers))
                          (requires (eglot-lsp-settings--strings (plist-get spec :requires))))
                      (setq data (plist-put data :filetypes
                                           (delete-dups (append (plist-get data :filetypes)
                                                                (list filetype)))))
                      (setq data (plist-put data :requires
                                           (delete-dups (append (plist-get data :requires) requires))))
                      (dolist (key '(:description :url))
                        (when (and (null (plist-get data key)) (stringp (plist-get spec key)))
                          (setq data (plist-put data key (plist-get spec key)))))
                      (puthash name data servers)))))
    (maphash (lambda (name data) (push (cons name data) entries)) servers)
    (sort entries (lambda (a b) (string< (car a) (car b))))))

(defun eglot-lsp-settings--ensure-repository (&optional noconfirm)
  "Return a vow that is fulfilled when vim-lsp-settings is present.
Clone it when it is missing, asking the user first unless NOCONFIRM is
non-nil."
  (let ((dir (eglot-lsp-settings--repository-dir)))
    (if (file-exists-p (eglot-lsp-settings--registry-file 'vim-lsp-settings))
        (vow-resolved t)
      (unless (or noconfirm
                  (y-or-n-p (format "Clone %s into %s? "
                                    eglot-lsp-settings-repository-url dir)))
        (user-error "Cloning vim-lsp-settings was declined"))
      (eglot-lsp-settings--clone-repository))))

(vow-defun eglot-lsp-settings--clone-repository ()
  "Clone vim-lsp-settings into a temporary directory and move it in place.
Return a vow that is fulfilled when the clone is in place."
  (eglot-lsp-settings--require '("git"))
  (let* ((dir (eglot-lsp-settings--repository-dir))
         (tmp (make-temp-name (concat dir "-tmp-"))))
    (make-directory eglot-lsp-settings-dir t)
    (unwind-protect
        (progn
          (vow-await (vow-process "git" "clone" "--depth" "1" "--"
                                  eglot-lsp-settings-repository-url tmp))
          (when (file-exists-p dir)
            (delete-directory dir t))
          (rename-file tmp dir))
      (when (file-exists-p tmp)
        (delete-directory tmp t)))
    (setq eglot-lsp-settings--registry-cache nil)
    t))

(defun eglot-lsp-settings--repository-commit ()
  "Return the commit hash of the vim-lsp-settings clone."
  (let ((default-directory (file-name-as-directory (eglot-lsp-settings--repository-dir))))
    (with-temp-buffer
      (when (zerop (call-process "git" nil t nil "rev-parse" "HEAD"))
        (string-trim (buffer-string))))))


;;; mason-registry

(defun eglot-lsp-settings--mason-registry ()
  "Return the LSP packages of mason-registry as a list of (NAME . PLIST)."
  (eglot-lsp-settings--cached-registry
   (eglot-lsp-settings--mason-file) ?\[
   #'eglot-lsp-settings--parse-mason-registry 'eglot-lsp-settings--mason-cache))

(defun eglot-lsp-settings--parse-mason-registry (packages)
  "Return the first valid LSP record for each name in PACKAGES."
  (let ((seen (make-hash-table :test #'equal)))
    (cl-loop for pkg in packages
             for name = (and (eglot-lsp-settings--plist-p pkg) (plist-get pkg :name))
             for source = (and name (plist-get pkg :source))
             when (and (eglot-lsp-settings--valid-name-p name)
                       (member "LSP" (eglot-lsp-settings--strings (plist-get pkg :categories)))
                       (eglot-lsp-settings--plist-p source)
                       (stringp (plist-get source :id))
                       (not (string-empty-p (plist-get source :id)))
                       (not (gethash name seen)))
             collect (prog1 (cons name pkg)
                       (puthash name t seen)))))

(defun eglot-lsp-settings--ensure-mason-registry (&optional noconfirm)
  "Return a vow that is fulfilled when mason-registry is present.
Download it when it is missing, asking the user first unless NOCONFIRM
is non-nil."
  (if (file-exists-p (eglot-lsp-settings--mason-file))
      (vow-resolved t)
    (unless (or noconfirm
                (y-or-n-p (format "Download %s? " eglot-lsp-settings-mason-registry-url)))
      (user-error "Downloading mason-registry was declined"))
    (eglot-lsp-settings--fetch-mason-registry)))

(defun eglot-lsp-settings--file-sha256 (file)
  "Return the SHA-256 of the bytes of FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha256 (current-buffer))))

(vow-defun eglot-lsp-settings--fetch-mason-registry ()
  "Download registry.json of mason-registry and check its checksum.
Return a vow that is fulfilled when the file is in place."
  (eglot-lsp-settings--require '("curl" "unzip"))
  (let* ((file (eglot-lsp-settings--mason-file))
         (dir (file-name-directory file))
         (tmp (make-temp-file "eglot-lsp-settings-mason-" t))
         (zip (expand-file-name "registry.json.zip" tmp))
         (sums (expand-file-name "checksums.txt" tmp)))
    (unwind-protect
        (progn
          (vow-await (vow-all (list (vow-process "curl" "-fsSL" "-o" zip "--"
                                                 eglot-lsp-settings-mason-registry-url)
                                    (vow-process "curl" "-fsSL" "-o" sums "--"
                                                 eglot-lsp-settings-mason-checksums-url))))
          (let ((expected (with-temp-buffer
                            (insert-file-contents sums)
                            (when (re-search-forward "^\\([0-9a-f]\\{64\\}\\)[ \t]+registry\\.json\\.zip$" nil t)
                              (match-string 1)))))
            (unless (equal expected (eglot-lsp-settings--file-sha256 zip))
              (error "Checksum of %s does not match" eglot-lsp-settings-mason-registry-url)))
          (vow-await (vow-process "unzip" "-o" "-q" zip "registry.json" "-d" tmp))
          (let ((downloaded (expand-file-name "registry.json" tmp)))
            (eglot-lsp-settings--read-json downloaded ?\[)
            (make-directory dir t)
            (rename-file downloaded file t)))
      (delete-directory tmp t))
    (setq eglot-lsp-settings--mason-cache nil)
    t))

(defun eglot-lsp-settings--purl (id)
  "Parse the package URL ID into a plist.
The plist has :type, :namespace, :name, :version, :qualifiers (an
alist) and :subpath."
  (unless (string-match "\\`pkg:\\([^/]+\\)/\\([^?#]+\\)\\(?:\\?\\([^#]*\\)\\)?\\(?:#\\(.*\\)\\)?\\'" id)
    (error "Malformed package URL: %s" id))
  (let* ((type (match-string 1 id))
         (path (match-string 2 id))
         (query (match-string 3 id))
         (subpath (match-string 4 id))
         (at (let ((i (string-search "@" path (or (string-match-p "/[^/]*\\'" path) 0))))
               (and i (> i 0) i)))
         (version (and at (url-unhex-string (substring path (1+ at)))))
         (path (if at (substring path 0 at) path))
         (slash (string-match-p "/[^/]*\\'" path)))
    (list :type type
          :namespace (and slash (url-unhex-string (substring path 0 slash)))
          :name (url-unhex-string (if slash (substring path (1+ slash)) path))
          :version version
          :qualifiers (and query
                           (mapcar (lambda (kv)
                                     (if-let* ((equals (string-search "=" kv)))
                                         (cons (substring kv 0 equals)
                                               (url-unhex-string (substring kv (1+ equals))))
                                       (cons kv "")))
                                   (split-string query "&" t)))
          :subpath subpath)))

(defun eglot-lsp-settings--mason-targets ()
  "Return the mason-registry platform targets of this system, best first."
  (let* ((arch (car (split-string system-configuration "-")))
         (arch (pcase arch
                 ((or "x86_64" "amd64") "x64")
                 ((or "aarch64" "arm64") "arm64")
                 ((or "i386" "i686") "x86")
                 (_ arch))))
    (pcase system-type
      ('gnu/linux (list (concat "linux_" arch "_gnu") (concat "linux_" arch) "linux" "unix"))
      ('darwin (list (concat "darwin_" arch) "darwin" "unix"))
      ('windows-nt (list (concat "win_" arch) "win"))
      (_ (list "unix")))))

(defun eglot-lsp-settings--select-target (items)
  "Return the element of ITEMS whose :target matches this system."
  (let ((targets (eglot-lsp-settings--mason-targets)))
    (cl-loop for target in targets
             thereis (cl-find-if (lambda (item)
                                   (let ((tg (plist-get item :target)))
                                     (if (listp tg) (member target tg) (equal target tg))))
                                 items))))

(defun eglot-lsp-settings--template (string context)
  "Expand the {{ ... }} expressions of mason-registry in STRING with CONTEXT.
CONTEXT is a plist with :version and :source.  An expression whose last
key is missing expands to the empty string, as in mason.nvim."
  (let ((expanded (eglot-lsp-settings--expand-expressions string context)))
    (when (string-search "{{" expanded)
      (error "Unsupported expression in %s" string))
    expanded))

(defun eglot-lsp-settings--expand-expressions (string context)
  "Replace the supported expressions in STRING with values from CONTEXT.
See `eglot-lsp-settings--template'."
  (replace-regexp-in-string
   "{{{?[ \t]*\\([^}|]+?\\)[ \t]*\\(?:|[ \t]*strip_prefix[ \t]+\"\\([^\"]*\\)\"[ \t]*\\)?}}}?"
   (lambda (m)
     (save-match-data
       (let* ((expr (match-string 1 m))
              (prefix (match-string 2 m))
              (value (let ((v context))
                       (dolist (key (split-string expr "\\." t) (or v ""))
                         (unless (eglot-lsp-settings--plist-p v)
                           (error "Cannot expand {{%s}}" expr))
                         (setq v (plist-get v (intern (concat ":" key))))))))
         (unless (stringp value)
           (error "Cannot expand {{%s}}" expr))
         (when (string-search "{{" value)
           (setq value (eglot-lsp-settings--template value context)))
         (if (and prefix (string-prefix-p prefix value))
             (substring value (length prefix))
           value))))
   string t t))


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
          (follow (eobp)))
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


;;; Install steps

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

(defun eglot-lsp-settings--require (programs)
  "Signal a `user-error' unless every executable in PROGRAMS exists."
  (dolist (program programs)
    (unless (executable-find program)
      (user-error "The `%s' executable is required" program))))

(defun eglot-lsp-settings--vim-plan (name)
  "Return the install plan of server NAME from vim-lsp-settings.
A plan is a plist with :steps, :describe and :marker.  Each step is a
list of strings to run, where {dir} stands for the install directory,
or a function to call with the install directory."
  (let ((spec (or (cdr (assoc name (eglot-lsp-settings--registry)))
                  (user-error "Unknown vim-lsp-settings server: %s" name)))
        (script (or (eglot-lsp-settings--installer name)
                    (user-error "No vim-lsp-settings installer for %s" name))))
    (eglot-lsp-settings--require (plist-get spec :requires))
    (list :steps (list (eglot-lsp-settings--installer-command script))
          :describe (format "installer: %s" script)
          :marker (list :installer-sha256 (eglot-lsp-settings--file-sha256 script)))))

(defun eglot-lsp-settings--mason-plan (name)
  "Return the install plan of mason-registry package NAME.
See `eglot-lsp-settings--vim-plan' for the format."
  (let* ((pkg (or (cdr (assoc name (eglot-lsp-settings--mason-registry)))
                  (user-error "Unknown mason-registry package: %s" name)))
         (source (plist-get pkg :source))
         (purl (eglot-lsp-settings--purl (plist-get source :id)))
         (version (or (plist-get purl :version)
                      (user-error "%s has no version in %s" name (plist-get source :id))))
         (asset (plist-get source :asset))
         (asset (and asset (or (if (eglot-lsp-settings--plist-p asset)
                                   asset
                                 (eglot-lsp-settings--select-target asset))
                               (user-error "%s has no release asset for %s" name
                                           (car (eglot-lsp-settings--mason-targets))))))
         (context (list :version version :source (list :asset asset)))
         (steps (eglot-lsp-settings--mason-steps name purl asset context
                                                 (plist-get source :extra_packages)))
         (bins (cl-loop for (key value) on (plist-get pkg :bin) by #'cddr
                        collect (cons (substring (symbol-name key) 1)
                                      (eglot-lsp-settings--template value context)))))
    (pcase-dolist (`(,bin . ,spec) bins)
      (unless (and (eglot-lsp-settings--valid-name-p bin)
                   (eglot-lsp-settings--inside-p
                    (replace-regexp-in-string "\\`[a-z-]+:" "" spec)))
        (user-error "%s has an invalid binary: %s (%s)" name bin spec))
      (when (and (string-match "\\`\\([a-z-]+\\):" spec)
                 (not (member (match-string 1 spec) eglot-lsp-settings--bin-kinds)))
        (user-error "%s needs `%s' binaries, which are not supported (%s)"
                    name (match-string 1 spec) bin)))
    (list :steps (append steps (list (lambda (dir) (eglot-lsp-settings--link-bins dir purl bins))))
          :describe (format "package: %s" (plist-get source :id))
          :marker (list :version version
                        :lspconfig (plist-get (plist-get pkg :neovim) :lspconfig)
                        :bins (mapcar #'car bins)))))

(defun eglot-lsp-settings--inside-p (path)
  "Return non-nil if PATH is relative and stays inside its base directory."
  (not (or (string-empty-p path)
           (file-name-absolute-p path)
           (member ".." (split-string path "[/\\]")))))

(defun eglot-lsp-settings--purl-qualifier (purl key)
  "Return the qualifier KEY of the parsed PURL."
  (cdr (assoc key (plist-get purl :qualifiers))))

(defun eglot-lsp-settings--mason-steps (name purl asset context extra)
  "Return the commands that install mason-registry package NAME.
PURL is its parsed package URL, ASSET the selected release asset,
CONTEXT the template context and EXTRA the extra packages."
  (let* ((type (plist-get purl :type))
         (ns (plist-get purl :namespace))
         (pname (plist-get purl :name))
         (version (plist-get purl :version))
         (full (if ns (concat ns "/" pname) pname)))
    (pcase type
      ("npm"
       (eglot-lsp-settings--require '("npm"))
       (list (append (list "npm" "install" "--no-save" "--no-fund" "--no-audit" "--prefix" "{dir}")
                     (list (format "%s@%s" full version))
                     extra)))
      ("pypi"
       (eglot-lsp-settings--require '("python3"))
       (let ((extra-q (eglot-lsp-settings--purl-qualifier purl "extra")))
         (list (list "python3" "-m" "venv" "venv")
               (append (list "{dir}/venv/bin/python" "-m" "pip" "install" "--disable-pip-version-check")
                       (list (format "%s%s==%s" pname (if extra-q (format "[%s]" extra-q) "") version))
                       extra))))
      ("cargo"
       (eglot-lsp-settings--require '("cargo"))
       (let ((repo (eglot-lsp-settings--purl-qualifier purl "repository_url"))
             (features (eglot-lsp-settings--purl-qualifier purl "features"))
             (locked (eglot-lsp-settings--purl-qualifier purl "locked")))
         (list (append (list "cargo" "install" "--root" "{dir}")
                       (if repo
                           (list "--git" repo
                                 (if (equal (eglot-lsp-settings--purl-qualifier purl "rev") "true")
                                     "--rev" "--tag")
                                 version)
                         (list "--version" version))
                       (and features (list "--features" features))
                       (and (equal locked "true") (list "--locked"))
                       (list pname)))))
      ("golang"
       (eglot-lsp-settings--require '("go"))
       (list (list "env" "GOBIN={dir}/bin" "go" "install"
                   (format "%s%s@%s" full
                           (if (plist-get purl :subpath) (concat "/" (plist-get purl :subpath)) "")
                           version))))
      ("gem"
       (eglot-lsp-settings--require '("gem"))
       (list (append (list "gem" "install" "--no-document" "--install-dir" "gems"
                           "--bindir" "gem-bin" pname "--version" version)
                     extra)))
      ("github"
       (unless asset
         (user-error "%s is built from source, which is not supported" name))
       (eglot-lsp-settings--require '("curl"))
       (let ((files (let ((f (plist-get asset :file))) (if (listp f) f (list f)))))
         (cl-loop for file in files
                  append (let* ((expanded (eglot-lsp-settings--template file context))
                                (parts (split-string expanded ":"))
                                (remote (car parts))
                                (out (or (cadr parts) remote))
                                (out (if (directory-name-p out)
                                         (concat out (file-name-nondirectory remote))
                                       out))
                                (url (format "https://github.com/%s/releases/download/%s/%s"
                                             full version remote))
                                (local (file-name-nondirectory out))
                                (dest (or (and (cdr parts) (file-name-directory out)) "")))
                           (unless (eglot-lsp-settings--inside-p out)
                             (user-error "%s has an invalid release asset: %s" name expanded))
                           (cons (list "curl" "-fL" "-o" local url)
                                 (eglot-lsp-settings--extract-steps local dest))))))
      (_ (user-error "%s uses `pkg:%s', which is not supported" name type)))))

(defun eglot-lsp-settings--extract-steps (file dest)
  "Return the commands that unpack the downloaded FILE into directory DEST."
  (let ((into (if (string-empty-p dest) "." dest)))
    (append
     (unless (string-empty-p dest) (list (list "mkdir" "-p" into)))
     (cond
      ((string-match-p "\\.\\(?:tar\\.gz\\|tgz\\|tar\\.xz\\|txz\\|tar\\.bz2\\|tar\\)\\'" file)
       (list (list "tar" "-xf" file "-C" into) (list "rm" "-f" file)))
      ((string-match-p "\\.\\(?:zip\\|vsix\\)\\'" file)
       (list (list "unzip" "-o" "-q" file "-d" into) (list "rm" "-f" file)))
      ((string-match-p "\\.gz\\'" file)
       (cons (list "gzip" "-d" "-f" file)
             (unless (string-empty-p dest)
               (list (list "mv" (file-name-sans-extension file) into)))))
      ((not (string-empty-p dest))
       (list (list "mv" file into)))))))

(defun eglot-lsp-settings--write-wrapper (file lines)
  "Write the shell script FILE with LINES and make it executable."
  (with-temp-file file
    (insert "#!/bin/sh\n" (string-join lines "\n") "\n"))
  (set-file-modes file #o755))

(defun eglot-lsp-settings--link-bins (dir purl bins)
  "Create DIR/bin/NAME for each (NAME . SPEC) in BINS.
PURL is the parsed package URL of the package installed into DIR."
  (let ((bin-dir (expand-file-name "bin" dir)))
    (make-directory bin-dir t)
    (pcase-dolist (`(,name . ,spec) bins)
      (let* ((link (expand-file-name name bin-dir))
             (kind (and (string-match "\\`\\([a-z-]+\\):\\(.*\\)\\'" spec) (match-string 1 spec)))
             (arg (if kind (match-string 2 spec) spec))
             (target
              (pcase kind
                ("npm" (expand-file-name (concat "node_modules/.bin/" arg) dir))
                ("pypi" (expand-file-name (concat "venv/bin/" arg) dir))
                ((or "cargo" "golang") (expand-file-name arg bin-dir))
                ("gem" (eglot-lsp-settings--write-wrapper
                        link (list (format "GEM_PATH=%s${GEM_PATH:+:$GEM_PATH}"
                                           (shell-quote-argument (expand-file-name "gems" dir)))
                                   "export GEM_PATH"
                                   (format "exec %s \"$@\""
                                           (shell-quote-argument
                                            (expand-file-name (concat "gem-bin/" arg) dir)))))
                 nil)
                ((or "node" "python" "java-jar")
                 (eglot-lsp-settings--write-wrapper
                  link (list (format "exec %s %s \"$@\""
                                     (pcase kind ("node" "node") ("python" "python3") (_ "java -jar"))
                                     (shell-quote-argument (expand-file-name arg dir)))))
                 nil)
                ((or "exec" 'nil) (expand-file-name arg dir))
                (_ (error "Binary `%s' of kind `%s' is not supported" name kind)))))
        (ignore purl)
        (when target
          (unless (file-exists-p target)
            (error "Binary `%s' was not installed: %s" name target))
          (set-file-modes target (logior (file-modes target) #o111))
          (unless (equal (expand-file-name target) link)
            (when (file-symlink-p link) (delete-file link))
            (make-symbolic-link target link t)))))))


;;; Install queue

(defun eglot-lsp-settings--read-marker (source name)
  "Return the marker plist of installed server NAME from SOURCE, or nil."
  (let ((file (expand-file-name eglot-lsp-settings--installed-marker
                                (eglot-lsp-settings--server-dir source name))))
    (when (and (not (eglot-lsp-settings--linked-install-p (file-name-directory file)))
               (not (file-symlink-p file))
               (file-regular-p file))
      (or (condition-case nil
              (with-temp-buffer
                (insert-file-contents file)
                (let ((v (read (current-buffer)))) (and (eglot-lsp-settings--plist-p v) v)))
            ((end-of-file invalid-read-syntax) nil))
          (list :source source :name name)))))

(defun eglot-lsp-settings--installed-p (source name)
  "Return non-nil if server NAME from SOURCE is installed."
  (and (eglot-lsp-settings--read-marker source name) t))

(defun eglot-lsp-settings--installed-servers ()
  "Return the installed servers as a list of (SOURCE . NAME)."
  (cl-loop for source in eglot-lsp-settings--sources
           for dir = (expand-file-name (symbol-name source) (eglot-lsp-settings--servers-dir))
           when (and (file-directory-p dir) (not (file-symlink-p dir))
                     (not (file-symlink-p (eglot-lsp-settings--servers-dir))))
           append (cl-loop for name in (directory-files dir nil "\\`[^.]")
                           when (and (eglot-lsp-settings--valid-name-p name)
                                     (eglot-lsp-settings--installed-p source name))
                           collect (cons source name))))

(defun eglot-lsp-settings--plan (source name)
  "Return the install plan of server NAME from SOURCE."
  (let ((plan (pcase source
                ('vim-lsp-settings (eglot-lsp-settings--vim-plan name))
                ('mason (eglot-lsp-settings--mason-plan name)))))
    (if (eglot-lsp-settings--patch-elf-p)
        (plist-put plan :steps (append (plist-get plan :steps) (list #'eglot-lsp-settings--patch-elf)))
      plan)))


;;; Patching executables for NixOS

(defvar eglot-lsp-settings--nix-toolchain nil
  "Cached result of `eglot-lsp-settings--nix-toolchain'.")

(defun eglot-lsp-settings--patch-elf-p ()
  "Return non-nil if installed executables are patched for NixOS."
  (if (eq eglot-lsp-settings-patch-elf 'auto)
      (file-exists-p "/etc/NIXOS")
    eglot-lsp-settings-patch-elf))

(defun eglot-lsp-settings--nix-output (&rest args)
  "Run nix with ARGS and return its standard output, trimmed."
  (eglot-lsp-settings--require '("nix"))
  (with-temp-buffer
    (unless (zerop (apply #'call-process "nix" nil (list t nil) nil args))
      (error "Command failed: nix %s" (string-join args " ")))
    (string-trim (buffer-string))))

(defun eglot-lsp-settings--nix-toolchain ()
  "Return (PATCHELF INTERPRETER LIBRARY-DIRS) from nixpkgs."
  (or eglot-lsp-settings--nix-toolchain
      (setq eglot-lsp-settings--nix-toolchain
            (let* ((interp (eglot-lsp-settings--nix-output
                            "eval" "--raw" "nixpkgs#stdenv.cc.bintools.dynamicLinker"))
                   (outs (split-string
                          (apply #'eglot-lsp-settings--nix-output
                                 "build" "--no-link" "--print-out-paths" "nixpkgs#patchelf"
                                 (mapcar (lambda (attr) (concat "nixpkgs#" attr))
                                         eglot-lsp-settings-patch-elf-libraries))
                          "\n" t)))
              (list (expand-file-name "bin/patchelf" (car outs))
                    interp
                    (cons (directory-file-name (file-name-directory interp))
                          (mapcar (lambda (out) (expand-file-name "lib" out)) (cdr outs))))))))

(defun eglot-lsp-settings--elf-p (file)
  "Return non-nil if FILE is a regular file beginning with the ELF magic."
  (and (file-regular-p file)
       (not (file-symlink-p file))
       (with-temp-buffer
         (set-buffer-multibyte nil)
         (insert-file-contents-literally file nil 0 4)
         (equal (buffer-string) "\177ELF"))))

(defun eglot-lsp-settings--patchelf (patchelf &rest args)
  "Run PATCHELF with ARGS and return (EXIT-CODE . OUTPUT)."
  (with-temp-buffer
    (let ((code (apply #'call-process patchelf nil (list t nil) nil args)))
      (cons code (string-trim (buffer-string))))))

(defun eglot-lsp-settings--patch-elf (dir)
  "Patch the ELF executables under DIR to use the Nix dynamic linker.
Each patched file is written to the installer output."
  (pcase-let* ((`(,patchelf ,interp ,dirs) (eglot-lsp-settings--nix-toolchain))
               (rpath (string-join dirs ":"))
               (count 0))
    (dolist (file (directory-files-recursively dir "" nil))
      (when (eglot-lsp-settings--elf-p file)
        (pcase-let ((`(,code . ,current) (eglot-lsp-settings--patchelf patchelf "--print-interpreter" file)))
          (when (and (zerop code) (not (string-prefix-p "/nix/store/" current)))
            (set-file-modes file (logior (file-modes file) #o200))
            (pcase-let ((`(,status . ,out) (eglot-lsp-settings--patchelf
                                            patchelf "--set-interpreter" interp "--add-rpath" rpath file)))
              (unless (zerop status)
                (error "Failed to patch %s: %s" file out)))
            (cl-incf count)
            (eglot-lsp-settings--log-insert
             (format "patched %s: interpreter %s -> %s\n" (file-relative-name file dir) current interp))))))
    (eglot-lsp-settings--log-insert (format "patched %d executables for NixOS\n" count))))

(define-error 'eglot-lsp-settings-step-failed "Install step failed")

(defvar eglot-lsp-settings--worker nil
  "The vow of the loop that runs queued installs, while it runs.")

(defun eglot-lsp-settings--enqueue (source name callback)
  "Queue the install of NAME from SOURCE and start it if the queue is idle.
CALLBACK is called with non-nil on success and nil on failure."
  (let* ((key (cons source name))
         (job (or (and (equal key (plist-get eglot-lsp-settings--current :key))
                       eglot-lsp-settings--current)
                  (cl-find key eglot-lsp-settings--queue
                           :key (lambda (job) (plist-get job :key)) :test #'equal))))
    (if job
        (when callback
          (plist-put job :callbacks (cons callback (plist-get job :callbacks))))
      (setq eglot-lsp-settings--queue
            (append eglot-lsp-settings--queue
                    (list (list :key key :callbacks (and callback (list callback))))))))
  (eglot-lsp-settings--start-worker))

(defun eglot-lsp-settings--start-worker ()
  "Start processing the installation queue if it has no worker."
  (when (and eglot-lsp-settings--queue (not eglot-lsp-settings--worker))
    (let ((buffer (generate-new-buffer " *eglot-lsp-settings worker*")))
      (setq eglot-lsp-settings--worker
            (vow-finally
             (vow-then (vow-resolved nil)
                       (lambda (_)
                         (with-current-buffer buffer
                           (eglot-lsp-settings--drain))))
             (lambda ()
               (kill-buffer buffer)
               (setq eglot-lsp-settings--worker nil)
               (eglot-lsp-settings--start-worker)))))))

(vow-defun eglot-lsp-settings--drain ()
  "Run the queued installs one at a time until the queue is empty."
  (while eglot-lsp-settings--queue
    (let* ((job (pop eglot-lsp-settings--queue))
           (source (car (plist-get job :key)))
           (name (cdr (plist-get job :key)))
           (spec (eglot-lsp-settings--format-spec source name))
           (ok (unwind-protect
                   (progn
                     (setq eglot-lsp-settings--current job)
                     (condition-case err
                         (vow-await (eglot-lsp-settings--install
                                     job (eglot-lsp-settings--plan source name)))
                       (error
                        (eglot-lsp-settings--log-insert
                         (format "\nCannot install %s: %s\n" spec (error-message-string err)))
                        (message "Cannot install %s: %s" spec (error-message-string err))
                        nil)))
                 (setq eglot-lsp-settings--current nil))))
      (dolist (callback (reverse (plist-get job :callbacks)))
        (condition-case err
            (funcall callback ok)
          (error
           (message "eglot-lsp-settings: callback for %s failed: %s"
                    spec (error-message-string err))))))))

(defun eglot-lsp-settings--run-command (command dir)
  "Run COMMAND in DIR, writing its output to the installer output.
{dir} in COMMAND stands for DIR.  Return a vow that is fulfilled when
COMMAND exits with code 0 and rejected with
`eglot-lsp-settings-step-failed' otherwise."
  (let ((command (mapcar (lambda (arg) (string-replace "{dir}" (directory-file-name dir) arg))
                         command))
        (default-directory (file-name-as-directory dir)))
    (eglot-lsp-settings--log-insert (format "$ %s\n" (mapconcat #'shell-quote-argument command " ")))
    (vow-new
     (lambda (resolve reject)
       (setq eglot-lsp-settings--process
             (make-process
              :name "eglot-lsp-settings-install"
              :buffer nil
              :command command
              :connection-type 'pipe
              :noquery t
              :filter (lambda (_proc string) (eglot-lsp-settings--log-insert string))
              :sentinel (lambda (proc _event)
                          (unless (process-live-p proc)
                            (setq eglot-lsp-settings--process nil)
                            (if (and (eq (process-status proc) 'exit)
                                     (zerop (process-exit-status proc)))
                                (funcall resolve t)
                              (funcall reject (list 'eglot-lsp-settings-step-failed
                                                    (format "%s exited with %s" (car command)
                                                            (process-exit-status proc)))))))))))))

(defun eglot-lsp-settings--make-directories-writable (dir)
  "Give the owner access to DIR and its real subdirectories."
  (unless (file-symlink-p dir)
    (set-file-modes dir (logior (file-modes dir) #o700))
    (dolist (file (directory-files dir t directory-files-no-dot-files-regexp))
      (when (and (not (file-symlink-p file)) (file-directory-p file))
        (eglot-lsp-settings--make-directories-writable file)))))

(defun eglot-lsp-settings--delete-install-directory (dir)
  "Delete a server install DIR, including any read-only directories."
  (condition-case nil
      (delete-directory dir t)
    (permission-denied
     (eglot-lsp-settings--make-directories-writable dir)
     (delete-directory dir t))))

(vow-defun eglot-lsp-settings--install (job plan)
  "Install JOB with install PLAN.
Return a vow for non-nil on success and nil on failure."
  (let* ((source (car (plist-get job :key)))
         (name (cdr (plist-get job :key)))
         (spec (eglot-lsp-settings--format-spec source name))
         (dir (eglot-lsp-settings--server-dir source name))
         backup replacing ok)
    (condition-case err
        (progn
          (when (eglot-lsp-settings--linked-install-p dir)
            (user-error "Install directory for %s uses a symbolic link" spec))
          (if (eglot-lsp-settings--installed-p source name)
              (let ((path (make-temp-name
                           (expand-file-name ".previous-" (file-name-directory dir)))))
                (rename-file dir path)
                (setq backup path))
            (when (file-exists-p dir)
              (eglot-lsp-settings--delete-install-directory dir)))
          (setq replacing t)
          (make-directory dir t)
          (eglot-lsp-settings--log-insert
           (format "\nInstalling %s\n  %s\n  directory: %s\n\n" spec
                   (plist-get plan :describe) dir))
          (dolist (step (plist-get plan :steps))
            (if (functionp step)
                (funcall step dir)
              (vow-await (eglot-lsp-settings--run-command step dir))))
          (with-temp-file (expand-file-name eglot-lsp-settings--installed-marker dir)
            (let ((print-length nil) (print-level nil))
              (prin1 (append (list :source source :name name) (plist-get plan :marker))
                     (current-buffer)))
            (insert "\n"))
          (setq ok t))
      (error
       (when (and replacing (file-exists-p dir))
         (eglot-lsp-settings--delete-install-directory dir))
       (when backup
         (rename-file backup dir)
         (eglot-lsp-settings--register))
       (eglot-lsp-settings--log-insert
        (format "\nFailed to install %s (%s).%s\n" spec
                (if (eq (car err) 'eglot-lsp-settings-step-failed) (cadr err) (error-message-string err))
                (if backup "  The previous install is kept." "")))
       (message "Failed to install %s; see %s" spec eglot-lsp-settings-buffer-name)))
    (when ok
      (when backup
        (condition-case err
            (eglot-lsp-settings--delete-install-directory backup)
          (file-error
           (eglot-lsp-settings--log-insert
            (format "\nCannot remove previous install: %s\n" (error-message-string err))))))
      (eglot-lsp-settings--log-insert (format "\n%s is installed.\n" spec))
      (eglot-lsp-settings--register)
      (message "%s is installed" spec))
    ok))


;;; Commands

(defun eglot-lsp-settings--prepare (source &optional noconfirm)
  "Return a vow that is fulfilled when the registry of SOURCE is present.
Fetch it when it is missing, asking first unless NOCONFIRM is non-nil."
  (pcase source
    ('vim-lsp-settings (eglot-lsp-settings--ensure-repository noconfirm))
    ('mason (eglot-lsp-settings--ensure-mason-registry noconfirm))))

(defun eglot-lsp-settings--prepare-all ()
  "Fetch the missing registries after asking and wait for the fetches.
When both registries are unavailable, report why."
  (let (failures)
    (dolist (source eglot-lsp-settings--sources)
      (condition-case err
          (progn
            (vow-wait (eglot-lsp-settings--prepare source))
            (pcase source
              ('vim-lsp-settings (eglot-lsp-settings--registry))
              ('mason (eglot-lsp-settings--mason-registry))))
        (error (push (error-message-string err) failures))))
    (when failures
      (let ((details (string-join (reverse failures) "; ")))
        (if (= (length failures) (length eglot-lsp-settings--sources))
            (user-error "No registry is available: %s" details)
          (message "eglot-lsp-settings: %s" details))))))

(defun eglot-lsp-settings--candidates ()
  "Return the installable server names of the fetched registries."
  (append
   (cl-loop for (name . _) in (eglot-lsp-settings--available-registry 'vim-lsp-settings)
            when (eglot-lsp-settings--installer name)
            collect (eglot-lsp-settings--format-spec 'vim-lsp-settings name))
   (cl-loop for (name . _) in (eglot-lsp-settings--available-registry 'mason)
            collect (eglot-lsp-settings--format-spec 'mason name))))

(defun eglot-lsp-settings--read-server (prompt servers)
  "Read a server name with PROMPT from SERVERS."
  (unless servers
    (user-error "No servers to choose from"))
  (completing-read prompt servers nil t))

(defun eglot-lsp-settings--prepare-install (spec)
  "Resolve SPEC to a source and name, fetching the registries as needed."
  (pcase-let* ((`(,source . ,name) (eglot-lsp-settings--parse-spec spec)))
    (vow-wait (eglot-lsp-settings--prepare source))
    (if (or (car (eglot-lsp-settings--split-spec spec))
            (eglot-lsp-settings--known-p source name))
        (cons source name)
      (let ((other (car (remq source eglot-lsp-settings--sources))))
        (vow-wait (eglot-lsp-settings--prepare other))
        (eglot-lsp-settings--parse-spec spec)))))

;;;###autoload
(defun eglot-lsp-settings-install-server (spec &optional callback)
  "Install the language server SPEC.
SPEC is a server name, optionally with a source prefix such as
\"mason:pyright\".  The install runs asynchronously, after any install
that is already running, and writes to the buffer named by
`eglot-lsp-settings-buffer-name'.  CALLBACK, if non-nil, is called with
non-nil when the installation succeeded and nil when it failed."
  (interactive
   (progn
     (eglot-lsp-settings--prepare-all)
     (list (eglot-lsp-settings--read-server
            "Install server: "
            (cl-remove-if (lambda (s)
                            (let ((p (eglot-lsp-settings--parse-spec s)))
                              (eglot-lsp-settings--installed-p (car p) (cdr p))))
                          (eglot-lsp-settings--candidates))))))
  (pcase-let* ((`(,source . ,name) (eglot-lsp-settings--prepare-install spec)))
    (when (eglot-lsp-settings--installed-p source name)
      (user-error "%s is already installed" spec))
    (when (called-interactively-p 'interactive)
      (display-buffer (eglot-lsp-settings--log-buffer)))
    (eglot-lsp-settings--enqueue source name callback)))

;;;###autoload
(defun eglot-lsp-settings-uninstall-server (spec)
  "Delete the installed language server SPEC."
  (interactive
   (list (eglot-lsp-settings--read-server
          "Uninstall server: "
          (mapcar (lambda (s) (eglot-lsp-settings--format-spec (car s) (cdr s)))
                  (eglot-lsp-settings--installed-servers)))))
  (let* ((parsed (eglot-lsp-settings--parse-spec spec t))
         (dir (eglot-lsp-settings--server-dir (car parsed) (cdr parsed))))
    (when (equal parsed (plist-get eglot-lsp-settings--current :key))
      (user-error "%s is being installed" spec))
    (unless (eglot-lsp-settings--installed-p (car parsed) (cdr parsed))
      (user-error "%s is not installed" spec))
    (eglot-lsp-settings--delete-install-directory dir)
    (eglot-lsp-settings--register)
    (message "%s is uninstalled" spec)))

(defun eglot-lsp-settings--update-status (source name)
  "Return the update status of installed server NAME from SOURCE.
Return `outdated' if its registry version or installer hash differs,
`current' if it matches, or `unavailable' if it cannot be checked."
  (let* ((marker (eglot-lsp-settings--read-marker source name))
         (key (if (eq source 'mason) :version :installer-sha256))
         (latest
          (pcase source
            ('mason
             (when-let* (((file-exists-p (eglot-lsp-settings--mason-file)))
                         (pkg (cdr (assoc name (eglot-lsp-settings--available-registry 'mason))))
                         (id (plist-get (plist-get pkg :source) :id)))
               (condition-case nil
                   (plist-get (eglot-lsp-settings--purl id) :version)
                 (error nil))))
            ('vim-lsp-settings
             (when-let* ((script (eglot-lsp-settings--installer name)))
               (eglot-lsp-settings--file-sha256 script))))))
    (cond ((null latest) 'unavailable)
          ((equal (plist-get marker key) latest) 'current)
          (t 'outdated))))

;;;###autoload
(defun eglot-lsp-settings-update-server (spec &optional force)
  "Reinstall the installed server SPEC if a newer install is available.
With FORCE (interactively, a prefix argument), reinstall it anyway."
  (interactive
   (list (eglot-lsp-settings--read-server
          "Update server: "
          (mapcar (lambda (s) (eglot-lsp-settings--format-spec (car s) (cdr s)))
                  (eglot-lsp-settings--installed-servers)))
         current-prefix-arg))
  (let* ((parsed (eglot-lsp-settings--parse-spec spec t))
         (source (car parsed))
         (name (cdr parsed)))
    (unless (eglot-lsp-settings--installed-p source name)
      (user-error "%s is not installed" spec))
    (pcase (if force 'outdated (eglot-lsp-settings--update-status source name))
      ('outdated (eglot-lsp-settings--enqueue source name nil))
      ('current (message "%s is up to date" spec))
      ('unavailable (message "Cannot check updates for %s. Run M-x eglot-lsp-settings-update-registry."
                             spec)))))

;;;###autoload
(defun eglot-lsp-settings-update-all-servers ()
  "Reinstall every installed server for which a newer install is available."
  (interactive)
  (let (outdated unavailable)
    (pcase-dolist (`(,source . ,name) (eglot-lsp-settings--installed-servers))
      (pcase (eglot-lsp-settings--update-status source name)
        ('outdated
         (eglot-lsp-settings--enqueue source name nil)
         (push (eglot-lsp-settings--format-spec source name) outdated))
        ('unavailable
         (push (eglot-lsp-settings--format-spec source name) unavailable))))
    (if (or outdated unavailable)
        (message "%s"
                 (string-join
                  (delq nil
                        (list (when outdated
                                (format "Updating %s." (string-join (nreverse outdated) ", ")))
                              (when unavailable
                                (format "Cannot check updates for %s. Run M-x eglot-lsp-settings-update-registry."
                                        (string-join (nreverse unavailable) ", ")))))
                  " "))
      (message "All servers are up to date"))))

;;;###autoload (autoload 'eglot-lsp-settings-update-registry "eglot-lsp-settings" "Update vim-lsp-settings and mason-registry, fetching them if missing." t)
(vow-defun eglot-lsp-settings-update-registry ()
  "Update vim-lsp-settings and mason-registry, fetching them if missing.
The update runs in the background; the return value is a vow."
  (interactive)
  (let ((dir (eglot-lsp-settings--repository-dir)))
    (if (not (file-directory-p dir))
        (vow-await (eglot-lsp-settings--ensure-repository))
      (let ((default-directory (file-name-as-directory dir)))
        (vow-await (vow-process "git" "pull" "--ff-only"))
        (setq eglot-lsp-settings--registry-cache nil))))
  (eglot-lsp-settings--refresh-list)
  (vow-await (eglot-lsp-settings--fetch-mason-registry))
  (eglot-lsp-settings--refresh-list)
  (message "vim-lsp-settings is at %s and mason-registry is updated"
           (substring (or (eglot-lsp-settings--repository-commit) "unknown") 0 7)))

;;;###autoload (autoload 'eglot-lsp-settings-ensure "eglot-lsp-settings" "Install the servers in `eglot-lsp-settings-ensure-servers' that are missing." t)
(vow-defun eglot-lsp-settings-ensure ()
  "Install the servers in `eglot-lsp-settings-ensure-servers' that are missing.
The registries are fetched in the background without asking when they
are needed, and the installs are queued after that.  An error is shown
as a message, so this is safe to call from an init file.  The return
value is a vow that is fulfilled when the installs are queued."
  (interactive)
  (let (missing)
    (dolist (spec eglot-lsp-settings-ensure-servers)
      (condition-case err
          (pcase-let ((`(,source . ,name) (eglot-lsp-settings--split-spec spec)))
            (unless (if source (eglot-lsp-settings--installed-p source name)
                      (cl-some (lambda (source) (eglot-lsp-settings--installed-p source name))
                               eglot-lsp-settings--sources))
              (push spec missing)))
        (user-error
         (message "eglot-lsp-settings: %s" (error-message-string err)))))
    (when missing
      (vow-await (eglot-lsp-settings--ensure-missing (nreverse missing))))))

(vow-defun eglot-lsp-settings--ensure-missing (specs)
  "Fetch the needed registries and queue the missing servers in SPECS."
  (let ((sources (delete-dups
                  (mapcar (lambda (spec)
                            (or (car (eglot-lsp-settings--split-spec spec)) 'all))
                          specs))))
    (when (memq 'all sources)
      (setq sources eglot-lsp-settings--sources))
    (dolist (source sources)
      (condition-case err
          (vow-await (eglot-lsp-settings--prepare source t))
        (error
         (message "eglot-lsp-settings: cannot fetch the registry of %s: %s"
                  source (error-message-string err))))))
  (dolist (spec specs)
    (condition-case err
        (pcase-let ((`(,source . ,name) (eglot-lsp-settings--parse-spec spec)))
          (unless (eglot-lsp-settings--installed-p source name)
            (eglot-lsp-settings--enqueue source name nil)))
      (error
       (message "eglot-lsp-settings: cannot install %s: %s" spec (error-message-string err))))))

;;; Server list

(defconst eglot-lsp-settings--list-buffer-name "*eglot-lsp-settings servers*"
  "Name of the buffer that lists language servers.")

(defconst eglot-lsp-settings--installed-list-buffer-name "*eglot-lsp-settings installed*"
  "Name of the buffer that lists installed language servers.")

(defun eglot-lsp-settings--refresh-list ()
  "Refresh any open language server lists."
  (when-let* ((buffer (get-buffer eglot-lsp-settings--list-buffer-name)))
    (with-current-buffer buffer
      (when (derived-mode-p 'eglot-lsp-settings-list-mode)
        (tabulated-list-print t))))
  (when-let* ((buffer (get-buffer eglot-lsp-settings--installed-list-buffer-name)))
    (with-current-buffer buffer
      (when (derived-mode-p 'eglot-lsp-settings-installed-list-mode)
        (tabulated-list-print t)))))

(defun eglot-lsp-settings--list-entries ()
  "Return the `tabulated-list-entries' of the server list."
  (let ((installed (eglot-lsp-settings--installed-servers))
        entries)
    (pcase-dolist (`(,name . ,spec) (eglot-lsp-settings--available-registry 'vim-lsp-settings))
      (let ((settings (eglot-lsp-settings--settings 'vim-lsp-settings name nil)))
        (push (list (cons 'vim-lsp-settings name)
                    (vector (eglot-lsp-settings--format-spec 'vim-lsp-settings name)
                            (cond ((member (cons 'vim-lsp-settings name) installed) "installed")
                                  ((eglot-lsp-settings--installer name) "")
                                  (t "no installer"))
                            (if (or (plist-get settings :initialization-options)
                                    (plist-get settings :workspace-configuration))
                                "yes" "")
                            (string-join (plist-get spec :filetypes) " ")
                            (or (plist-get spec :description) "")))
              entries)))
    (pcase-dolist (`(,name . ,pkg) (eglot-lsp-settings--available-registry 'mason))
      (let* ((neovim (plist-get pkg :neovim))
             (settings (eglot-lsp-settings--settings
                        'mason name (and (eglot-lsp-settings--plist-p neovim)
                                         (plist-get neovim :lspconfig))
                        (cl-loop for (key) on (plist-get pkg :bin) by #'cddr
                                 collect (substring (symbol-name key) 1))))
             (description (plist-get pkg :description)))
        (push (list (cons 'mason name)
                    (vector (eglot-lsp-settings--format-spec 'mason name)
                            (if (member (cons 'mason name) installed) "installed" "")
                            (if (or (plist-get settings :initialization-options)
                                    (plist-get settings :workspace-configuration))
                                "yes" "")
                            (string-join (eglot-lsp-settings--strings (plist-get pkg :languages)) " ")
                            (if (stringp description) (car (split-string description "\n")) "")))
              entries)))
    (pcase-dolist (`(,source . ,name) installed)
      (unless (assoc (cons source name) entries)
        (let ((settings (eglot-lsp-settings--installed-settings source name)))
          (push (list (cons source name)
                      (vector (eglot-lsp-settings--format-spec source name)
                              "installed"
                              (if (or (plist-get settings :initialization-options)
                                      (plist-get settings :workspace-configuration))
                                  "yes" "")
                              (string-join (plist-get settings :filetypes) " ") ""))
                entries))))
    (nreverse entries)))

(define-derived-mode eglot-lsp-settings-list-mode tabulated-list-mode "LSP-Servers"
  "Major mode for the list of language servers."
  (setq tabulated-list-format [("Server" 36 t)
                               ("Status" 12 t)
                               ("Settings" 8 t)
                               ("Languages" 30 t)
                               ("Description" 0 nil)])
  (setq tabulated-list-sort-key '("Server"))
  (setq tabulated-list-entries #'eglot-lsp-settings--list-entries)
  (tabulated-list-init-header))

;;;###autoload
(defun eglot-lsp-settings-list-servers ()
  "Show the language servers of both install sources and their status."
  (interactive)
  (condition-case err
      (eglot-lsp-settings--prepare-all)
    (user-error
     (unless (eglot-lsp-settings--installed-servers)
       (signal (car err) (cdr err)))
     (message "%s" (error-message-string err))))
  (with-current-buffer (get-buffer-create eglot-lsp-settings--list-buffer-name)
    (eglot-lsp-settings-list-mode)
    (tabulated-list-print)
    (pop-to-buffer (current-buffer))))


(defun eglot-lsp-settings--installed-list-entries ()
  "Return the installed server rows without reading any registries."
  (cl-loop for (source . name) in (eglot-lsp-settings--installed-servers)
           for marker = (eglot-lsp-settings--read-marker source name)
           for version = (plist-get marker :version)
           for executable = (eglot-lsp-settings--executable source name)
           collect (list (cons source name)
                         (vector (format "%s:%s" source name)
                                 (if (stringp version) version "")
                                 (or executable "")))))

(define-derived-mode eglot-lsp-settings-installed-list-mode tabulated-list-mode "Installed-LSP-Servers"
  "Major mode for the list of installed language servers."
  (setq tabulated-list-format [("Server" 38 t)
                               ("Version" 18 t)
                               ("Executable" 0 t)])
  (setq tabulated-list-sort-key '("Server"))
  (setq tabulated-list-entries #'eglot-lsp-settings--installed-list-entries)
  (tabulated-list-init-header))

;;;###autoload
(defun eglot-lsp-settings-list-installed-servers ()
  "Show installed language servers, their recorded versions and executable paths.
This command does not read, download or update any registry."
  (interactive)
  (with-current-buffer (get-buffer-create eglot-lsp-settings--installed-list-buffer-name)
    (eglot-lsp-settings-installed-list-mode)
    (tabulated-list-print)
    (pop-to-buffer (current-buffer))))


;;; Settings

(defun eglot-lsp-settings--lspconfig-by-command (executable)
  "Return the nvim-lspconfig entry whose command is EXECUTABLE."
  (cl-find-if (lambda (e) (equal (car (plist-get (cdr e) :cmd)) executable))
              eglot-lsp-settings-lspconfig-data))

(defun eglot-lsp-settings--settings (source name lspconfig &optional bins)
  "Return the settings of server NAME from SOURCE.
LSPCONFIG is the nvim-lspconfig name of a mason-registry package and
BINS the names of its executables, which select the vim-lsp-settings
entry when nvim-lspconfig has no start command.  The value is a plist
with :executable, :args, :filetypes,
:initialization-options and :workspace-configuration.  Each value comes
from vim-lsp-settings when it has one and from nvim-lspconfig otherwise."
  (let* ((lsp (if lspconfig
                  (cdr (assoc lspconfig eglot-lsp-settings-lspconfig-data))
                (cdr (eglot-lsp-settings--lspconfig-by-command
                      (or (plist-get (cdr (assoc name eglot-lsp-settings-data)) :executable) name)))))
         (lsp-exe (car (plist-get lsp :cmd)))
         (vim (if (eq source 'vim-lsp-settings)
                  (cdr (assoc name eglot-lsp-settings-data))
                (if lsp-exe
                    (cdr (cl-find-if (lambda (e) (equal (or (plist-get (cdr e) :executable) (car e))
                                                        lsp-exe))
                                     eglot-lsp-settings-data))
                  (cdr (cl-find-if (lambda (e) (member (plist-get (cdr e) :executable) bins))
                                   eglot-lsp-settings-data))))))
    (list :executable (or (and (eq source 'vim-lsp-settings) (or (plist-get vim :executable) name))
                          lsp-exe
                          (plist-get vim :executable))
          :args (if (and (or (eq source 'vim-lsp-settings) (not lsp-exe))
                         (plist-member vim :executable))
                    (plist-get vim :args)
                  (cdr (plist-get lsp :cmd)))
          :filetypes (or (plist-get vim :allowlist) (plist-get lsp :filetypes))
          :initialization-options (or (plist-get vim :initialization-options)
                                      (plist-get lsp :initialization-options))
          :workspace-configuration (or (plist-get vim :workspace-configuration)
                                       (plist-get lsp :workspace-configuration)))))

(defun eglot-lsp-settings--installed-settings (source name)
  "Return the settings of installed server NAME from SOURCE.
See `eglot-lsp-settings--settings'."
  (let ((marker (eglot-lsp-settings--read-marker source name)))
    (eglot-lsp-settings--settings source name (plist-get marker :lspconfig)
                                  (eglot-lsp-settings--strings (plist-get marker :bins)))))


;;; Eglot integration

(defun eglot-lsp-settings--filetype-modes (filetype)
  "Return the major modes for the Vim FILETYPE.
The filetypes \"*\" and \"_\", which stand for any file, have none."
  (unless (member filetype '("*" "_"))
    (delete-dups
     (append (cdr (assoc filetype eglot-lsp-settings-filetype-modes))
             (list (intern (concat filetype "-mode"))
                   (intern (concat filetype "-ts-mode")))))))

(defun eglot-lsp-settings--bin-dir (source name)
  "Return the directory of the executables of server NAME from SOURCE."
  (let ((dir (eglot-lsp-settings--server-dir source name)))
    (if (eq source 'mason) (expand-file-name "bin" dir) dir)))

(defun eglot-lsp-settings--executable (source name)
  "Return the absolute path of the program of installed server NAME from SOURCE."
  (let* ((settings (eglot-lsp-settings--installed-settings source name))
         (marker (eglot-lsp-settings--read-marker source name))
         (bins (eglot-lsp-settings--strings (plist-get marker :bins)))
         (names (delete-dups (list (plist-get settings :executable)
                                  (and (length= bins 1) (car bins))
                                  name)))
         (dir (eglot-lsp-settings--bin-dir source name)))
    (cl-loop for exe in names
             when (eglot-lsp-settings--valid-name-p exe)
             thereis (cl-loop for suffix in '("" ".cmd" ".exe")
                              for path = (expand-file-name (concat exe suffix) dir)
                              when (and (file-regular-p path) (file-executable-p path))
                              return path))))

(defun eglot-lsp-settings--contact (source name)
  "Return the local Eglot command of installed server NAME from SOURCE.
Return nil if its start command is unknown.  When the installed program
is not the one of the start command, the arguments are used only if all
of them are options, since others belong to that other program."
  (when-let* ((settings (eglot-lsp-settings--installed-settings source name))
              (executable (plist-get settings :executable))
              (path (eglot-lsp-settings--executable source name)))
    (let* ((args (plist-get settings :args))
           (same (member (file-name-nondirectory path)
                         (list executable (concat executable ".cmd") (concat executable ".exe"))))
           (init (plist-get settings :initialization-options)))
      (cons path (append (and (or same (cl-every (lambda (arg) (string-prefix-p "-" arg)) args))
                              args)
                         (when init (list :initializationOptions init)))))))

(defun eglot-lsp-settings--remote-command (command)
  "Return COMMAND with its program name resolved on the remote host."
  (cons (file-name-nondirectory (car command)) (cdr command)))

(defun eglot-lsp-settings--filetypes (source name)
  "Return the Vim filetypes installed server NAME from SOURCE handles."
  (or (plist-get (eglot-lsp-settings--installed-settings source name) :filetypes)
      (and (eq source 'vim-lsp-settings)
           (plist-get (cdr (assoc name (eglot-lsp-settings--available-registry source)))
                      :filetypes))))

(defun eglot-lsp-settings--server-programs (servers)
  "Return `eglot-server-programs' entries for the installed SERVERS.
SERVERS is a list of (SOURCE . NAME).  Modes served by several servers
get an `eglot-alternatives' contact."
  (let (by-mode)
    (pcase-dolist (`(,source . ,name) servers)
      (when-let* ((contact (eglot-lsp-settings--contact source name)))
        (dolist (ft (eglot-lsp-settings--filetypes source name))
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
                        (let ((choose (and (cdr contacts) (eglot-alternatives contacts))))
                          (lambda (&rest args)
                            (cond ((file-remote-p default-directory)
                                   (eglot-lsp-settings--remote-command (car contacts)))
                                  (choose (apply choose args))
                                  (t (car contacts))))))))
              (nreverse groups)))))

(defun eglot-lsp-settings--server-name (server)
  "Return (SOURCE . NAME) of the installed server run by SERVER, or nil.
Every element of the process command is examined, so a wrapper such as
emacs-lsp-booster in front of the program is skipped."
  (when-let* ((proc (jsonrpc--process server)))
    (let ((servers-dir (file-name-as-directory (eglot-lsp-settings--servers-dir))))
      (cl-loop for arg in (process-command proc)
               for path = (and (stringp arg) (file-name-absolute-p arg) (expand-file-name arg))
               for parts = (and path (string-prefix-p servers-dir path)
                                (split-string (substring path (length servers-dir)) "/" t))
               for source = (cl-find (car parts) eglot-lsp-settings--sources
                                     :key #'symbol-name :test #'equal)
               when (and source (cddr parts)
                         (eglot-lsp-settings--valid-name-p (cadr parts))
                         (eglot-lsp-settings--installed-p source (cadr parts)))
               return (cons source (cadr parts))))))

(defun eglot-lsp-settings-workspace-configuration (server)
  "Return the workspace settings this package has for SERVER.
This is meant as the default value of `eglot-workspace-configuration'."
  (when-let* ((key (eglot-lsp-settings--server-name server)))
    (plist-get (eglot-lsp-settings--installed-settings (car key) (cdr key))
               :workspace-configuration)))

(defun eglot-lsp-settings--plist-p (value)
  "Return non-nil if VALUE is a non-empty plist with keyword keys."
  (and (consp value) (proper-list-p value)
       (cl-evenp (length value))
       (cl-loop for (key) on value by #'cddr always (keywordp key))))

(defun eglot-lsp-settings--merge-plist (base over)
  "Return BASE with the keys of OVER put on top, merging nested plists."
  (let ((result (copy-sequence base)))
    (cl-loop for (key value) on over by #'cddr
             do (setq result
                      (plist-put result key
                                 (if (and (eglot-lsp-settings--plist-p value)
                                          (eglot-lsp-settings--plist-p (plist-get result key)))
                                     (eglot-lsp-settings--merge-plist (plist-get result key) value)
                                   value))))
    result))

(defun eglot-lsp-settings--merge-local-configuration ()
  "Merge a plist `eglot-workspace-configuration' set by local variables.
The local value is put on top of the workspace settings this package
has for the server, so keys missing from the local value keep the
supplied value.  This runs from `hack-local-variables-hook'."
  (when (and eglot-lsp-settings-supply-workspace-configuration
             (local-variable-p 'eglot-workspace-configuration)
             (eglot-lsp-settings--plist-p eglot-workspace-configuration))
    (let ((local eglot-workspace-configuration))
      (setq-local eglot-workspace-configuration
                  (lambda (server)
                    (eglot-lsp-settings--merge-plist
                     (eglot-lsp-settings-workspace-configuration server) local))))))

(defun eglot-lsp-settings--register ()
  "Add the installed servers to variable `exec-path', PATH and Eglot.
Return the installed servers as a list of (SOURCE . NAME)."
  (require 'eglot)
  (let* ((servers (eglot-lsp-settings--installed-servers))
         (dirs (mapcar (lambda (s) (eglot-lsp-settings--bin-dir (car s) (cdr s))) servers)))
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
    (when eglot-lsp-settings-supply-workspace-configuration
      (when (null (default-value 'eglot-workspace-configuration))
        (setq-default eglot-workspace-configuration
                      #'eglot-lsp-settings-workspace-configuration))
      (add-hook 'hack-local-variables-hook #'eglot-lsp-settings--merge-local-configuration))
    (eglot-lsp-settings--refresh-list)
    servers))

;;;###autoload
(defun eglot-lsp-settings-setup ()
  "Make the installed language servers available to Eglot.
Add the server directories to variable `exec-path' and PATH, and,
unless `eglot-lsp-settings-register-servers' is nil, add entries for
the installed servers to the front of `eglot-server-programs'.  Then
install the missing servers of `eglot-lsp-settings-ensure-servers' in
the background.  Calling this again replaces the entries it added
before.  Return the installed servers as a list of (SOURCE . NAME)."
  (interactive)
  (prog1 (eglot-lsp-settings--register)
    (when eglot-lsp-settings-ensure-servers
      (eglot-lsp-settings-ensure))))

(provide 'eglot-lsp-settings)

;;; eglot-lsp-settings.el ends here
