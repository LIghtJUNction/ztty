#!/bin/sh
# Build the Linux assembly terminal without a C or Rust runtime.
set -eu
cd "$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
release=true
for arg do
    case "$arg" in
        --release) release=true ;;
        --debug) release=false ;;
        --no-check) ;;
        *) printf 'ztty: unknown build option: %s\n' "$arg" >&2; exit 2 ;;
    esac
done
case "$(uname -sm)" in
    'Linux x86_64') ;;
    *) printf 'ztty assembly currently requires Linux x86_64\n' >&2; exit 2 ;;
esac
mkdir -p build/asm
for module in main common pty terminal x11; do
    if "$release"; then
        "${AS:-as}" --64 --fatal-warnings -I asm \
            -o "build/asm/$module.o" "asm/$module.s"
    else
        "${AS:-as}" --64 --fatal-warnings -g -I asm \
            -o "build/asm/$module.o" "asm/$module.s"
    fi
done
set -- -nostdlib -static --build-id=none --gc-sections -z noexecstack -z separate-code
if "$release"; then set -- "$@" -s; fi
"${LD:-ld}" "$@" -o build/ztty.tmp build/asm/*.o
mv build/ztty.tmp build/ztty
printf 'Built build/ztty (%s bytes)\n' "$(wc -c < build/ztty | tr -d ' ')"
