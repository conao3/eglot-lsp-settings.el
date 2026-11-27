## Makefile

all:

REPO_USER    := conao3
PACKAGE_NAME := eglot-lsp-settings
REPO_NAME    := eglot-lsp-settings.el
VIM_LSP_SETTINGS ?= $(HOME)/ghq/github.com/mattn/vim-lsp-settings
NVIM_LSPCONFIG   ?= $(HOME)/ghq/github.com/neovim/nvim-lspconfig

EMACS        ?= emacs
VOW_URL      := https://github.com/conao3/vow.el

##################################################

.PHONY: all help deps build test e2e lint check data clean

all: help

help:
	$(info )
	$(info Commands)
	$(info ========)
	$(info   - make          # Show this help)
	$(info   - make deps     # Install vow from GitHub into .keg)
	$(info   - make build    # Compile Elisp files)
	$(info   - make test     # Compile Elisp files and run the unit tests)
	$(info   - make e2e      # Install typos-lsp, gopls and pyright and start them)
	$(info   - make lint     # Lint Elisp files)
	$(info   - make check    # Run lint and test)
	$(info   - make data     # Regenerate the data files from VIM_LSP_SETTINGS and NVIM_LSPCONFIG)
	$(info )
	$(info Cleaning)
	$(info ========)
	$(info   - make clean    # Clean compiled files)
	$(info )
	$(info This Makefile required `keg`)
	$(info See https://github.com/$(REPO_USER)/$(REPO_NAME)#contribution)
	$(info )

##############################

deps:
	$(EMACS) -Q --batch --eval "(progn (setq user-emacs-directory (expand-file-name (format \".keg/%s/\" emacs-version)) package-user-dir (expand-file-name \"elpa\" user-emacs-directory)) (make-directory user-emacs-directory t) (package-initialize) (unless (package-installed-p (quote vow)) (package-vc-install \"$(VOW_URL)\")))"

build: deps
	keg build

lint: deps
	keg lint

test: build
	keg exec $(EMACS) --batch -L . -l test/$(PACKAGE_NAME)-tests.el -f cort-test-run

e2e: build
	keg exec $(EMACS) --batch -L . -l test/$(PACKAGE_NAME)-e2e.el -f cort-test-run

check: lint test

data:
	$(EMACS) -Q --batch -l tools/extract-settings.el -f eglot-lsp-settings-extract-batch $(VIM_LSP_SETTINGS) $(PACKAGE_NAME)-data.el
	$(EMACS) -Q --batch -l tools/extract-lspconfig.el -f eglot-lsp-settings-lua-extract-batch $(NVIM_LSPCONFIG) $(PACKAGE_NAME)-lspconfig-data.el

clean:
	keg clean
