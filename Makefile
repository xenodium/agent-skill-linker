PREFIX ?= /usr/local
BINDIR = $(DESTDIR)$(PREFIX)/bin
SCRIPTS = skld test.sh
SHFMT = shfmt -i 2 -ci -bn

.PHONY: check lint format test install uninstall link unlink

check: lint test

# Google's style guide caps lines at 80 columns, exempting URLs.
lint:
	shellcheck $(SCRIPTS)
	$(SHFMT) -d $(SCRIPTS)
	@awk 'length > 80 && !/https?:\/\// { \
	  printf "%s:%d: over 80 columns\n", FILENAME, FNR; bad = 1 } \
	  END { exit bad }' $(SCRIPTS)

format:
	$(SHFMT) -w $(SCRIPTS)

# Run with macOS's stock bash to catch bash 4+ features.
test:
	/bin/bash ./test.sh

# Copy skld into $(PREFIX)/bin.
install:
	install -d "$(BINDIR)"
	install -m 755 skld "$(BINDIR)/skld"

uninstall:
	rm -f "$(BINDIR)/skld"

# For development: symlink skld into $(PREFIX)/bin so edits are live.
link:
	install -d "$(BINDIR)"
	ln -sfn "$(CURDIR)/skld" "$(BINDIR)/skld"

unlink:
	@if [ -L "$(BINDIR)/skld" ]; then \
	  rm "$(BINDIR)/skld"; \
	elif [ -e "$(BINDIR)/skld" ]; then \
	  echo "$(BINDIR)/skld is not a symlink (use make uninstall)" >&2; exit 1; \
	fi
