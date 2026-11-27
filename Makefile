## Makefile

all:

REPO_USER    := conao3
PACKAGE_NAME := eglot-lsp-settings
REPO_NAME    := eglot-lsp-settings.el
VIM_LSP_SETTINGS ?= $(HOME)/ghq/github.com/mattn/vim-lsp-settings

EMACS        ?= emacs

##################################################

.PHONY: all help build test e2e lint check data clean

all: help

help:
	$(info )
	$(info Commands)
	$(info ========)
	$(info   - make          # Show this help)
	$(info   - make build    # Compile Elisp files)
	$(info   - make test     # Compile Elisp files and run the unit tests)
	$(info   - make e2e      # Install typos-lsp from vim-lsp-settings and check it)
	$(info   - make lint     # Lint Elisp files)
	$(info   - make check    # Run lint and test)
	$(info   - make data     # Regenerate $(PACKAGE_NAME)-data.el from VIM_LSP_SETTINGS)
	$(info )
	$(info Cleaning)
	$(info ========)
	$(info   - make clean    # Clean compiled files)
	$(info )
	$(info This Makefile required `keg`)
	$(info See https://github.com/$(REPO_USER)/$(REPO_NAME)#contribution)
	$(info )

##############################

build:
	keg build

lint:
	keg lint

test: build
	keg exec $(EMACS) --batch -L . -l test/$(PACKAGE_NAME)-tests.el -f cort-test-run

e2e: build
	keg exec $(EMACS) --batch -L . -l test/$(PACKAGE_NAME)-e2e.el -f cort-test-run

check: lint test

data:
	$(EMACS) -Q --batch -l tools/extract-settings.el -f eglot-lsp-settings-extract-batch $(VIM_LSP_SETTINGS) $(PACKAGE_NAME)-data.el

clean:
	keg clean
