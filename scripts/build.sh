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
deps_dir=${ZTTY_DEPS_DIR:-.asmr}
linker_script=scripts/ztty.ld
for dep in imagecodecs compound-text xkb-lite sfnt unicode; do
    if [ ! -f "$deps_dir/lib/lib$dep.a" ]; then
        printf 'Missing ASMR dependency %s; run asmr sync first\n' "$dep" >&2
        exit 2
    fi
done
dependency_hash=$(sha256sum asmr.lock "$linker_script" "$deps_dir/lib/libimagecodecs.a" "$deps_dir/lib/libcompound-text.a" "$deps_dir/lib/libxkb-lite.a" "$deps_dir/lib/libsfnt.a" "$deps_dir/lib/libunicode.a")
dependency_header_hash=
if [ -d "$deps_dir/include" ]; then
    dependency_header_hash=$(find -L "$deps_dir/include" -type f -exec sha256sum {} +)
    dependency_header_hash=$(printf '%s\n' "$dependency_header_hash" | LC_ALL=C sort)
fi
mkdir -p "$build_dir/obj"
build_mode="$release:${AS:-as}:${LD:-ld}"
build_mode="$build_mode:$dependency_hash:$dependency_header_hash"
previous_mode=
if [ -f "$build_dir/obj/mode" ]; then previous_mode=$(cat "$build_dir/obj/mode"); fi
relink=false
if [ ! -f "$build_dir/ztty" ] || [ scripts/build.sh -nt "$build_dir/ztty" ]; then relink=true; fi
# The optional library worker is also assembly and needs only binutils to build.
# Its ELF interpreter loads the explicitly selected plugin, not terminal libraries.
if [ "$build_mode" != "$previous_mode" ] || [ ! -f "$build_dir/obj/plugin-worker" ] || [ src/plugin/worker.s -nt "$build_dir/obj/plugin-worker" ] || [ scripts/build.sh -nt "$build_dir/obj/plugin-worker" ]; then
    "${AS:-as}" --64 --fatal-warnings -o "$build_dir/obj/plugin-worker.o.tmp" src/plugin/worker.s
    "${LD:-ld}" -pie -s --build-id=none --hash-style=gnu -e plugin_worker_start \
        --dynamic-linker /lib64/ld-linux-x86-64.so.2 -z noexecstack -z separate-code \
        "$build_dir/obj/plugin-worker.o.tmp" -o "$build_dir/obj/plugin-worker.tmp"
    mv "$build_dir/obj/plugin-worker.tmp" "$build_dir/obj/plugin-worker"
    mv "$build_dir/obj/plugin-worker.o.tmp" "$build_dir/obj/plugin-worker.o"
fi
# Compute the conservative include dependency once, not once per object.
newest_include=
for include in include/*.inc; do
    if [ -z "$newest_include" ] || [ "$include" -nt "$newest_include" ]; then newest_include=$include; fi
done
set -- -nostdlib -static --build-id=none --gc-sections -z noexecstack -z separate-code -T "$linker_script" -z max-page-size=0x1000
if "$release"; then set -- "$@" -s; fi
for source in src/*.s; do
    module=${source##*/}
    module=${module%.s}
    object="$build_dir/obj/$module.o"
    rebuild=false
    if [ "$build_mode" != "$previous_mode" ] || [ ! -f "$object" ] || [ "$source" -nt "$object" ] || [ scripts/build.sh -nt "$object" ]; then
        rebuild=true
    elif [ "$module" = plugin_blob ] && [ "$build_dir/obj/plugin-worker" -nt "$object" ]; then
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
            "${AS:-as}" --64 --fatal-warnings -I include -I "$deps_dir/include" -I "$build_dir/obj" -o "$object.tmp" "$source"
        else
            "${AS:-as}" --64 --fatal-warnings -g -I include -I "$deps_dir/include" -I "$build_dir/obj" -o "$object.tmp" "$source"
        fi
        mv "$object.tmp" "$object"
        relink=true
    fi
    set -- "$@" "$object"
done
# A source-list change must also relink even when all remaining objects exist.
source_list=$(printf '%s\n' src/*.s)
previous_sources=
if [ -f "$build_dir/obj/sources" ]; then previous_sources=$(cat "$build_dir/obj/sources"); fi
if [ "$source_list" != "$previous_sources" ]; then relink=true; fi
if "$relink"; then
    "${LD:-ld}" "$@" --whole-archive "$deps_dir/lib/libimagecodecs.a" "$deps_dir/lib/libcompound-text.a" "$deps_dir/lib/libxkb-lite.a" "$deps_dir/lib/libsfnt.a" "$deps_dir/lib/libunicode.a" --no-whole-archive -o "$build_dir/ztty.tmp"
    if "$release" && [ "$(wc -c < "$build_dir/ztty.tmp")" -ge 1048576 ]; then
        printf 'Release ELF must be smaller than 1 MiB\n' >&2
        rm -f "$build_dir/ztty.tmp"
        exit 1
    fi
    mv "$build_dir/ztty.tmp" "$build_dir/ztty"
    printf '%s\n' "$build_mode" > "$build_dir/obj/mode"
    printf '%s\n' "$source_list" > "$build_dir/obj/sources"
fi
printf 'Built %s/ztty (%s bytes)\n' "$build_dir" "$(wc -c < "$build_dir/ztty" | tr -d ' ')"
