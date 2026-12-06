PREFIX ?= $(HOME)/.local
BINARY ?=
ASMR ?= asmr
export PREFIX DESTDIR BINARY

.PHONY: sync build check asm check-asm install uninstall
sync:
	"$(ASMR)" sync
build asm:
	"$(ASMR)" build --release
check check-asm:
	"$(ASMR)" test
install:
	@set -eu; \
	ztty_binary="$$BINARY"; \
	if [ -z "$$ztty_binary" ]; then \
	  "$(ASMR)" build --release; ztty_binary="$${ZTTY_BUILD_DIR:-build}/ztty"; \
	fi; \
	ZTTY_INSTALL_DIR="$$PREFIX/bin" ZTTY_DESKTOP_DIR="$$PREFIX/share/applications" \
		sh install.sh --from-binary "$$ztty_binary"
uninstall:
	rm -f -- "$$DESTDIR$$PREFIX/bin/ztty" "$$DESTDIR$$PREFIX/bin/ztty.previous" \
		"$$DESTDIR$$PREFIX/bin/ztty.previous.sha256" "$$DESTDIR$$PREFIX/share/applications/ztty.desktop"
