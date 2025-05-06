# Makefile for latexdiff.el
#
# This Makefile supports both standard compilation and Cask-based testing

# Variables
EMACS ?= emacs
CASK ?= cask
BATCH = $(EMACS) -batch -Q

# Files
EL_FILES = latexdiff.el
ELC_FILES = $(EL_FILES:.el=.elc)
AUTOLOAD_FILE = latexdiff-autoloads.el

# Main targets
.PHONY: all compile autoloads test clean install cask-test help

# Default target: compile and generate autoloads
all: compile autoloads

# Byte-compile .el files to .elc files
compile: $(ELC_FILES)

%.elc: %.el
	@echo "Byte-compiling $<..."
	@$(BATCH) -L . -f batch-byte-compile $<

# Generate autoloads file
autoloads: $(AUTOLOAD_FILE)

$(AUTOLOAD_FILE): $(EL_FILES)
	@echo "Generating autoloads..."
	@$(BATCH) -L . --eval "(progn \
	(require 'package) \
	(package-generate-autoloads \"latexdiff\" \".\") \
	)" || (echo "Failed to generate autoloads"; exit 1)
	@echo "Byte-compiling autoloads..."
	@$(BATCH) -L . -f batch-byte-compile $(AUTOLOAD_FILE)

# Run tests (using Cask if available)
test:
	@if command -v $(CASK) > /dev/null 2>&1; then \
		echo "Running tests with Cask..."; \
		$(CASK) install && $(CASK) exec ert-runner; \
	else \
		echo "Cask not found. Install Cask or run make compile instead."; \
		exit 1; \
	fi

# Run a specific test
test-%:
	@if command -v $(CASK) > /dev/null 2>&1; then \
		echo "Running test $*..."; \
		$(CASK) install && $(CASK) exec ert-runner -p $*; \
	else \
		echo "Cask not found. Install Cask or run make compile instead."; \
		exit 1; \
	fi

# Clean up compiled and generated files
clean:
	@echo "Cleaning compiled files..."
	@rm -f $(ELC_FILES) $(AUTOLOAD_FILE) $(AUTOLOAD_FILE:.el=.elc)

# Install to a custom directory (useful for testing)
# Usage: make install DESTDIR=~/.emacs.d/site-lisp/latexdiff
install: all
	@echo "Installing to $(DESTDIR)..."
	@mkdir -p $(DESTDIR)
	@cp $(EL_FILES) $(ELC_FILES) $(AUTOLOAD_FILE) $(DESTDIR)/

# Display help information
help:
	@echo "Available targets:"
	@echo "  all            - Compile and generate autoloads (default)"
	@echo "  compile        - Compile .el files to .elc files"
	@echo "  autoloads      - Generate autoloads file"
	@echo "  test           - Run tests (requires Cask)"
	@echo "  test-NAME      - Run a specific test"
	@echo "  clean          - Remove compiled files"
	@echo "  install        - Install to a custom directory (DESTDIR)"
	@echo "  help           - Display this help message"
	@echo ""
	@echo "Variables:"
	@echo "  EMACS          - Emacs binary (default: emacs)"
	@echo "  CASK           - Cask binary (default: cask)"
	@echo "  DESTDIR        - Installation directory for 'install' target"
