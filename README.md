# ztty

<!-- readmeter:views -->
![README](https://github.com/LIghtJUNction/gh-readmeter/releases/download/portfolio-readmeters/repo-1461427790.gif)![README views (estimated)](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fapi.github.com%2Frepos%2FLIghtJUNction%2Fgh-readmeter%2Freleases%2Fassets%2F872076430&query=%24.download_count&label=README%20%E6%9F%A5%E7%9C%8B%E6%AC%A1%E6%95%B0%EF%BC%88%E4%BC%B0%E7%AE%97%EF%BC%89&style=flat-square&labelColor=24292f&color=087f70)
<!-- /readmeter:views -->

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

The default Ink palette uses a warm dark background, light text and amber
accents. Missing Han glyphs prefer an installed Regular CJK face; the selected
primary font keeps priority. Scaled images use bilinear filtering with
premultiplied alpha. See [fonts](docs/assembly.md#text-fonts-and-input) and
[images](docs/assembly.md#images-clipboard-and-local-ui) for the supported paths.

## Remote sessions

With compatible ztty builds installed on both hosts and OpenSSH on the client:

```sh
ztty ssh user@host work
ztty ssh --terminal user@host work
ztty ssh --terminal --observe user@host work
```

Automatic recovery keeps the resolved remote session identity and never replays
the creation command. It makes at most eight delayed retries per outage;
`--no-reconnect` disables recovery. Ctrl+] detaches, or cancels a retry wait.
Recovery respects input ownership: an owner that is still alive can cause a
conflict and exit. This uses SSH/TCP; local input prediction is not implemented.
See [remote sessions](docs/remote-sessions.md) for setup, delays and failure cases.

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
| [mcp-wire](https://github.com/asmrsh/mcp-wire) | Bounded JSON, exact JSON-RPC IDs and response encoding |

These are pinned build-time static dependencies, not dynamically linked
runtime requirements. Tests use independent reference libraries and C/Python
fixtures; the production terminal does not.

## Measured memory and performance

The measured 0.7.1 build uses **534 / 1922 / 906 KiB** in the fixed 80×24 X11 idle tests for ASCII, CJK and emoji: **9.84% / 5.63% / 5.69%** of the original baseline. These are three-round medians of the four terminal roles using PSS + SwapPSS, sampled before pixel readback.

With the actual desktop font list, Hyprland mapped-window startup medians changed from **3659 to 54 ms** with a cold broker and **1245 to 76 ms** with a warm broker. Each condition has three samples; automatic backend selection used XWayland in 0.7.0 and native Wayland in 0.7.1. This measures window mapping, not interactive shell initialization or display scanout.

The [measurement report](docs/benchmarks/assembly-startup-20261207/README.zh-CN.md) records complete samples, CPU and visible latency, retained slow responses, functional checks, and reproduction commands.

## Compatibility

Version 0.7.0 replaces the Rust implementation. The old source and build
history are archived at [rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206).
The earlier cross-platform releases are historical, not supported by the new
runtime. Existing Rust sessions are not migrated into the new broker; the new
default abstract socket is @ztty-asm-UID.

See the [runtime guide](docs/assembly.md) for sessions, tabs, splits, MCP, SSH,
reload, keyboard handling and testing.

MIT license. ztty remains maintained under LIghtJUNction.
