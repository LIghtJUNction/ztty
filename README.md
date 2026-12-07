# ztty

A native terminal written in assembly, built with [ASMR](https://github.com/asmrsh/asmr).

**Linux x86-64 only today. More operating systems and CPU architectures are planned. The release executable is smaller than 1 MiB.**

[中文](README.zh-CN.md) · [Releases](https://github.com/LIghtJUNction/ztty/releases) · [Runtime guide](docs/assembly.md)

## Install

Download and verify the official release:

    curl -fsSL https://raw.githubusercontent.com/LIghtJUNction/ztty/main/install.sh -o /tmp/ztty-install.sh
    sh /tmp/ztty-install.sh

Or build from source on Linux x86-64 using ASMR 0.10.15 or a compatible newer release and GNU binutils:

    asmr sync
    asmr build --release
    sh install.sh --from-binary build/ztty

Start with `ztty`. In a Wayland session, the default `auto` backend uses native
Wayland even when XWayland also provides `DISPLAY`. Use `--backend x11` or
`--backend wayland` to select a backend explicitly.

Right-click opens a compact menu beside the pointer: Copy, Paste, Find and
Command palette, followed by registered plugin actions. The menu shows shortcut
hints and supports arrow keys, Enter and Esc. Paste is disabled in read-only sessions.

## Architecture

The terminal uses Linux system calls and implements X11 and Wayland directly.
The release ELF has no linked runtime libraries. Fonts, the compositor/display
server and shell are supplied by the operating system. Optional native plugins
run in isolated workers. Rendering currently uses the CPU.

Wayland fractional scaling uses `fractional-scale-v1` together with `viewporter`.
The framebuffer and glyph rasterization use the requested pixel density; window
layout, pointer coordinates and input-method rectangles remain logical. If either
protocol is absent, ztty uses a 1× framebuffer. The [runtime guide](docs/assembly.md#wayland-coordinates-and-scaling)
describes the coordinate rules and current verification limits.

The active project follows the ASMR layout:

| Path | Purpose |
| --- | --- |
| asmr.toml / asmr.lock | Package manifest and pinned dependencies |
| src/ | Assembly implementation |
| include/ | Assembly definitions and generated tables |
| scripts/ | Build hook |
| tests/ | Regression and protocol fixtures |
| tools/ | Test drivers and measurements |

Reusable assembly code is published separately:

| Library | Responsibility |
| --- | --- |
| [imagecodecs](https://github.com/asmrsh/imagecodecs) | DEFLATE, PNG and Sixel decoding |
| [compound-text](https://github.com/asmrsh/compound-text) | X11 COMPOUND_TEXT to UTF-8 |
| [xkb-lite](https://github.com/asmrsh/xkb-lite) | XKB keymaps and keysyms |
| [sfnt](https://github.com/asmrsh/sfnt) | OpenType font loading and rasterization |
| [unicode](https://github.com/asmrsh/unicode) | Unicode 17 layout properties, normalization queries and bidi ordering |

These are pinned build-time static dependencies, not dynamically linked
runtime requirements. Tests use independent reference libraries and C/Python
fixtures; the production terminal does not.

## Measured memory and performance

The measured main-branch build uses **534 / 1854 / 902 KiB** in the fixed 80×24 X11 idle tests for ASCII, CJK and emoji: **9.84% / 5.43% / 5.66%** of the original baseline. These are three-round medians of the four terminal roles using PSS + SwapPSS, sampled before pixel readback.

The [measurement report](docs/benchmarks/assembly-memory-20261207/stage18.zh-CN.md) records complete samples, CPU and visible latency, retained slow responses, functional checks, and reproduction commands.

## Compatibility

Version 0.7.0 replaces the Rust implementation. The old source and build
history are archived at [rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206).
The earlier cross-platform releases are historical, not supported by the new
runtime. Existing Rust sessions are not migrated into the new broker; the new
default abstract socket is @ztty-asm-UID.

See the [runtime guide](docs/assembly.md) for sessions, tabs, splits, MCP, SSH,
reload, keyboard handling and testing.

MIT license. ztty remains maintained under LIghtJUNction.
