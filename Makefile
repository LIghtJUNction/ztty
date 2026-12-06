PREFIX ?= $(HOME)/.local
BINARY ?=
ASMR ?= asmr
export PREFIX DESTDIR BINARY

.PHONY: build check build-rust check-rust bench benchmark-terminals asm check-asm install uninstall

build:
	@if [ "$$(uname -sm)" = 'Linux x86_64' ]; then "$(ASMR)" build --release; else cargo build --locked --release; fi

build-rust:
	cargo build --locked --release

asm:
	"$(ASMR)" build --release

check-asm:
	"$(ASMR)" test

check:
	@if [ "$$(uname -sm)" = 'Linux x86_64' ]; then "$(ASMR)" test; else sh tools/check.sh; fi

check-rust:
	sh tools/check.sh

bench:
	cargo run --locked --release --manifest-path crates/zterm/Cargo.toml --example benchmark

benchmark-terminals: build-rust
	python3 tools/benchmark_terminals.py

install:
	@set -eu; \
	ztty_binary="$$BINARY"; \
	if [ -z "$$ztty_binary" ]; then \
	  if [ "$$(uname -sm)" = 'Linux x86_64' ]; then \
		"$(ASMR)" build --release; ztty_binary="$${ZTTY_BUILD_DIR:-build}/ztty"; \
	  else \
		ztty_build_json=$$(cargo build --locked --release --message-format=json-render-diagnostics); \
		ztty_binary=$$(printf '%s\n' "$$ztty_build_json" | python3 -c 'import json,sys; paths={m["executable"] for m in map(json.loads,sys.stdin) if m.get("reason")=="compiler-artifact" and m.get("executable") and m["target"]["name"]=="ztty" and "bin" in m["target"]["kind"]}; len(paths)==1 or sys.exit("Cargo did not report exactly one ztty executable"); print(paths.pop())'); \
	  fi; \
	fi; \
	ZTTY_INSTALL_DIR="$$PREFIX/bin" ZTTY_DESKTOP_DIR="$$PREFIX/share/applications" \
		sh install.sh --from-binary "$$ztty_binary"

uninstall:
	rm -f -- "$$DESTDIR$$PREFIX/bin/ztty" "$$DESTDIR$$PREFIX/bin/ztty.previous" \
		"$$DESTDIR$$PREFIX/bin/ztty.previous.sha256" "$$DESTDIR$$PREFIX/share/applications/ztty.desktop"
