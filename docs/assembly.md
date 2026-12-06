# Linux assembly runtime

The assembly runtime builds ztty's Linux x86_64 terminal path with ASMR and GNU
binutils. Its executable contains handwritten assembly and uses Linux system
calls directly. It links no libraries, including libc, Xlib or ASMR packages.
An X server still supplies the display and core fonts; XWayland can supply that
server on a Wayland desktop.

This is a **source preview**. The existing Rust/native runtime remains the
default Cargo build and release. The assembly path has its own compatibility
scope below; it is not yet a replacement for every existing ztty feature.

## Build and test

Install [ASMR](https://github.com/asmrsh/asmr) and GNU binutils on Linux x86_64.
The tested ASMR tool version is `0.10.15`. Then, from the repository root:

```sh
asmr build --release
asmr test
./build/ztty --geometry 100x28 -e /bin/bash
```

The manifest has an empty dependency table. The build script performs five
assembly steps and one static link; it does not download code. ASMR's custom
build hook selects `asm/build.sh`, so both `asmr build` and `asmr test` produce
`build/ztty`. Builds are stripped by default; `asmr build --debug` retains
symbols and debug information. `make asm` and `make check-asm` expose the same
operations. The build tools and Python test runner are development requirements,
not executable runtime dependencies.

For a real window test, install `Xvfb`, `xauth`, X11 core fonts, Python 3,
Vim or `vim-tiny`, and the test driver's `libX11`. Pillow is used only for
the screenshot evidence.

```sh
python3 tools/test_asm_gui.py --require-unix
```

The driver starts its own authenticated test display and cleans up its own
processes. It does not use a running desktop. GitHub's **Assembly terminal**
workflow runs the same tests and stores binaries/screenshots as CI artifacts.
The full protocol suite connects over authenticated loopback TCP, and a
separate startup check exercises the normal Unix socket path. A sandbox that
denies Unix sockets can omit `--require-unix`; the skipped path is then reported
explicitly and does not count as passing desktop acceptance.

## Use

```sh
# Local X11 or XWayland window; DISPLAY and XAUTHORITY are respected.
./build/ztty --backend x11 --title 'work' --cwd /path/to/project -e /bin/bash

# Use an existing outer terminal.
./build/ztty --backend terminal -e /bin/bash

# Give a program a real PTY and preserve its output and exit status.
./build/ztty --headless -e /bin/sh -c 'printf "hello\\n"; exit 7'

# Inspect the terminal state without creating a child or opening a display.
printf '\033[31mred\033[0m\r\n' | ./build/ztty --dump-json --geometry 20x4
```

`--backend auto` uses a window when `DISPLAY` is set and otherwise uses the
current terminal. Local display forms `:N`, `unix:N`, `localhost:N` and
`127.0.0.1:N` are accepted; TCP connections are restricted to loopback. The
normal desktop path uses a Unix socket and MIT-MAGIC-COOKIE-1 authentication.
`--font` accepts an X core font name or XLFD, not a fontconfig pattern.

The child receives `TERM=xterm-256color` and `COLORTERM=truecolor`. `-e` consumes
all remaining arguments. Relative commands use `PATH`; an empty path component
uses the selected working directory. The child owns a new session and
controlling PTY, and its normal exit status or `128 + signal` is returned.

In the current-terminal path, the outer terminal handles rendering and VT
queries. In a window, or with piped headless output, the assembly model answers
queries. This prevents duplicate cursor-position replies. A canonical PTY
receives its configured EOF character when piped input ends, including a final
line without LF. Raw-mode programs retain their own input and shutdown semantics.

Drag with the left mouse button to select text and own PRIMARY. Use
Ctrl+Shift+C for CLIPBOARD, Ctrl+Shift+V to paste CLIPBOARD, and the middle
button to paste PRIMARY. Shift permits selection when an application captures
the mouse. The wheel scrolls retained history when it is not routed to the
application. Clipboard transfer supports UTF-8 and incremental X11 transfers,
with a 2 MiB limit and a 5-second idle timeout. Paste normalizes line endings,
filters unsafe control bytes and uses bracketed paste when requested by the
child. An interrupted or unsupported transfer reports a diagnostic and permits
the next paste attempt.

## Architecture

| Module | Responsibility |
| --- | --- |
| `asm/main.s` | CLI, environment selection, text/JSON snapshots |
| `asm/pty.s` | Child lifecycle, PTY, signals, bounded I/O and frame scheduling |
| `asm/terminal.s` | VT/UTF-8 state machine, cells, modes, screens and history |
| `asm/x11.s` | X11 wire protocol, input events and retained-pixmap rendering |
| `asm/common.s` | Small string, output, JSON and monotonic-clock helpers |

Terminal state belongs to the model. Window resources belong to the frontend.
The PTY loop feeds bytes into the model and delivers keyboard input and protocol
replies through one ordered queue. The same model supplies JSON inspection and
the window renderer, so automation does not need to infer text from pixels.
This boundary borrows from [Rex's server/client separation](https://www.superlogical.com/rex/docs/what-is-rex);
this preview does not implement a persistent server or Rex's multiplexer.

The parser batches ordinary ASCII into row writes and moves invariant style and
mode checks outside the character loop. Full-screen scrolling rotates a row
origin and clears the new row. Contiguous partial regions use one overlapping
move. Erasing and editing repair affected wide-cell boundaries. These choices
follow the work-reduction principles described in
[Ghostty's VT optimizations](https://github.com/ghostty-org/ghostty/pull/13220);
the implementation is original assembly.

The renderer paints dirty rows into a retained server pixmap and presents the
completed frame. It includes old and new cursor rows in damage. Mode 2026 calls
the presentation boundary while parsing, so release/hold transitions within one
read do not discard the completed intermediate frame. A held update has a
150 ms recovery timeout. Normal painting is scheduled at up to approximately
60 updates per second, with no redraw loop when idle.

The event loop processes at most 256 KiB of PTY output before returning to
keyboard, window and signal events. Input is bounded at 128 KiB; piped output
is bounded at 256 KiB and uses writable readiness. A slow consumer therefore
does not block SIGTERM handling. The loop restores the outer terminal's saved
termios and descriptor flags during cleanup.

The X11 writer still has a bounded synchronous wait: if the X server stops
consuming requests, it can wait up to 5 seconds before returning failure.
Signals are serviced again after that wait. PTY/stdout backpressure tests do
not establish immediate shutdown during an unresponsive X server.

## Compatibility scope

| Area | Assembly source preview |
| --- | --- |
| Platform | Linux x86_64; X11/XWayland window or headless/outer-terminal PTY |
| VT model | Cursor addressing, delayed wrap, erase, insert/delete, margins, alternate screen, DSR/DA, DEC line drawing |
| Color and style | ANSI, 256-color and RGB; standard bold/dim/italic/underline/blink/inverse/invisible/strike state |
| Unicode model | Streaming UTF-8, replacement for invalid sequences, common CJK widths, two combining scalar slots |
| History | Lazy allocation bounded by an 8 MiB cell budget, scrollable view |
| Resize | Preserves the intersecting cells and resets history; no history reflow |
| Input | X server keymap, Shift/Ctrl/Alt, navigation/function keys, application cursor and mouse modes |
| Clipboard | Drag selection, PRIMARY/CLIPBOARD, UTF-8, STRING receive fallback, bounded INCR send/receive and bracketed paste |
| Rendering | X core fonts, fixed cell geometry and dirty rows; glyph coverage depends on installed server fonts |
| Synchronization | DEC mode 2026 with immediate complete-frame boundaries and a recovery timeout |
| Inspection | Text/JSON screen snapshots, bounded titles and simple OSC 7501 state extraction |

The assembly path has no native Wayland backend, shaping engine, desktop IME,
full Unicode grapheme implementation, Kitty extended keyboard protocol or
Kitty/Sixel image renderer, SSH/shared
session broker, MCP server, tabs, splits, plugin host or live executable reload.
These remain available in the existing runtime. Complete feature migration and
physical desktop validation are required before changing the default release.
In particular, UTF-8 model tests do not establish that an installed core font
contains every Chinese or emoji glyph.

## Verification and performance

`tools/test_asm.py` drives the actual executable. It checks VT behavior, varying
read boundaries, invalid input, a separate text-scrolling oracle, real child
PTYs, exit/signal handling, output backpressure, CLI validation and ELF
properties. The ELF checks require no interpreter, no `DT_NEEDED`, a
non-executable stack and separate writable/executable load segments.
The GUI driver verifies real pixels, keyboard delivery, scrolling, resizing,
large paste under PTY backpressure, clipboard cancellation/retry, child cleanup
and an actual Vim edit/save session.

`tools/benchmark_asm.py` compares the full model with the unmodified `zterm`
revision in `Cargo.lock`. `tools/asm_reference.rs` is a measurement adapter, not
a dependency of the assembly executable. Each corpus first requires matching
visible cells and cursor before timing. The paired rounds include process
startup, input, VT processing, history updates and a final screen checksum.
The benchmark driver requires Python 3.11 or newer for standard-library TOML
parsing, and the reference build uses the repository's Rust toolchain.

```sh
python3 tools/benchmark_asm.py --prepare-reference
python3 tools/benchmark_asm.py --mib 16 --rounds 7 \
  --json artifacts/asm/core-benchmark.json
```

Both models use an 80x24 grid, 64 KiB input reads and an 8 MiB history-cell
budget. Their cell layouts differ: assembly uses 24 bytes and the tested Rust
layout uses 32 bytes, so retained history row counts differ. The benchmark is
limited to their common supported input and does not measure GUI/GPU performance,
physical key-to-display latency or a Ghostty/Rex ranking.

The measured report and its raw samples are linked from the
[benchmark index](benchmarks/README.md). Build and size measurements distinguish
the standalone assembly preview from the more feature-complete existing binary.
