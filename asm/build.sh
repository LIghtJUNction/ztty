#!/bin/sh
# Build with GNU binutils only. Each object is independently reusable, and
# explicit link inputs exclude stale objects from renamed/removed modules.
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
build_dir=${ZTTY_BUILD_DIR:-build}
mkdir -p "$build_dir/asm"
build_mode="$release:${AS:-as}:${LD:-ld}"
previous_mode=
if [ -f "$build_dir/asm/mode" ]; then previous_mode=$(cat "$build_dir/asm/mode"); fi
relink=false
if [ ! -f "$build_dir/ztty" ] || [ asm/build.sh -nt "$build_dir/ztty" ]; then relink=true; fi
# The optional library worker is also assembly and needs only binutils to build.
# Its ELF interpreter loads the explicitly selected plugin, not terminal libraries.
if [ "$build_mode" != "$previous_mode" ] || [ ! -f "$build_dir/asm/plugin-worker" ] || [ asm/plugin/worker.s -nt "$build_dir/asm/plugin-worker" ] || [ asm/build.sh -nt "$build_dir/asm/plugin-worker" ]; then
    "${AS:-as}" --64 --fatal-warnings -o "$build_dir/asm/plugin-worker.o.tmp" asm/plugin/worker.s
    "${LD:-ld}" -pie -s --build-id=none --hash-style=gnu -e plugin_worker_start \
        --dynamic-linker /lib64/ld-linux-x86-64.so.2 -z noexecstack -z separate-code \
        "$build_dir/asm/plugin-worker.o.tmp" -o "$build_dir/asm/plugin-worker.tmp"
    mv "$build_dir/asm/plugin-worker.tmp" "$build_dir/asm/plugin-worker"
    mv "$build_dir/asm/plugin-worker.o.tmp" "$build_dir/asm/plugin-worker.o"
fi
# Compute the conservative include dependency once, not once per object.
newest_include=
for include in asm/*.inc; do
    if [ -z "$newest_include" ] || [ "$include" -nt "$newest_include" ]; then newest_include=$include; fi
done
set -- -nostdlib -static --build-id=none --gc-sections -z noexecstack -z separate-code
if "$release"; then set -- "$@" -s; fi
for source in asm/*.s; do
    module=${source##*/}
    module=${module%.s}
    object="$build_dir/asm/$module.o"
    rebuild=false
    if [ "$build_mode" != "$previous_mode" ] || [ ! -f "$object" ] || [ "$source" -nt "$object" ] || [ asm/build.sh -nt "$object" ]; then
        rebuild=true
    elif [ "$module" = plugin_blob ] && [ "$build_dir/asm/plugin-worker" -nt "$object" ]; then
        rebuild=true
    elif [ "$module" = shell_cli ]; then
        for script in shell/ztty.bash shell/ztty.zsh shell/ztty.fish shell/ztty.nu; do
            if [ "$script" -nt "$object" ]; then rebuild=true; break; fi
        done
    else
        if [ "$newest_include" -nt "$object" ]; then rebuild=true; fi
    fi
    if "$rebuild"; then
        if "$release"; then
            "${AS:-as}" --64 --fatal-warnings -I asm -I "$build_dir/asm" -o "$object.tmp" "$source"
        else
            "${AS:-as}" --64 --fatal-warnings -g -I asm -I "$build_dir/asm" -o "$object.tmp" "$source"
        fi
        mv "$object.tmp" "$object"
        relink=true
    fi
    set -- "$@" "$object"
done
# A source-list change must also relink even when all remaining objects exist.
source_list=$(printf '%s\n' asm/*.s)
previous_sources=
if [ -f "$build_dir/asm/sources" ]; then previous_sources=$(cat "$build_dir/asm/sources"); fi
if [ "$source_list" != "$previous_sources" ]; then relink=true; fi
if "$relink"; then
    "${LD:-ld}" "$@" -o "$build_dir/ztty.tmp"
    mv "$build_dir/ztty.tmp" "$build_dir/ztty"
    printf '%s\n' "$build_mode" > "$build_dir/asm/mode"
    printf '%s\n' "$source_list" > "$build_dir/asm/sources"
fi
printf 'Built %s/ztty (%s bytes)\n' "$build_dir" "$(wc -c < "$build_dir/ztty" | tr -d ' ')"
