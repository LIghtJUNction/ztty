# ztty

[中文](README.zh-CN.md) · [Documentation](docs/README.md) · [Releases](https://github.com/LIghtJUNction/ztty/releases)

ztty is a native terminal with persistent sessions, tabs, splits and MCP access.
The current **Linux x86_64 runtime is handwritten assembly**, built with ASMR
and GNU binutils. It talks directly to the kernel, X11 and Wayland. The terminal
executable has no linked libraries.

Source builds identify themselves as **0.7.0-asm**. The existing Rust runtime
remains available for macOS, Windows and older packages. Published **0.6.6**
archives contain that earlier implementation.

## Build and run

Install [ASMR](https://github.com/asmrsh/asmr), GNU binutils and system fonts.
ASMR **0.10.15** is the pinned tool used for verification. Building the assembly
terminal needs no Cargo packages, C compiler, submodules or network access.

```sh
git clone https://github.com/LIghtJUNction/ztty.git
cd ztty
asmr build --release
sh install.sh --from-binary ./build/ztty
./build/ztty --geometry 100x28 -e /bin/bash
```

`make build` and `make install` select assembly on Linux x86_64. The installer
places the selected executable in `~/.local/bin`. The kernel, display server,
font files and child shell remain operating-system resources. Optional SSH uses
the installed OpenSSH executable. Optional native plugins run in a separate
worker and may have their own dependencies.

If an earlier Rust broker is still running, launch this binary with a separate
socket, for example `ZTTY_SOCKET="@ztty-asm-$(id -u)" ./build/ztty -e /bin/bash`.
Use the same variable for its CLI and MCP clients. See
[session compatibility](docs/assembly.md#launch-and-sessions).

## Capabilities

- Streaming UTF-8, VT state, true color, extended graphemes and primary-screen/history reflow.
- Unicode 17 bidirectional layout, OpenType shaping, outline fonts and color emoji.
- Direct X11/XWayland and Wayland clients with a shared software renderer.
- Independent PTYs in tabs and split panes, detachable views and explicit input ownership.
- Kitty keyboard input, mouse reports, bracketed paste, selection and asynchronous clipboard transfers.
- X11 XIM input, UTF-8/COMPOUND_TEXT commits and Wayland text-input-v3.
- Kitty graphics, Sixel, PNG/zlib decoding, animation and bounded image scenes.
- History search, command/session palettes, shell markers, zoom and live configuration.
- ZUI/1 native scenes and explicitly selected [text plugins](docs/text-plugins.zh-CN.md).
- MCP over stdio or HTTP/SSE, persistent SSH sessions and validated executable reload.

[Assembly usage and architecture](docs/assembly.md) describe the implementation,
resource bounds and test coverage. Rendering uses the CPU and retained pixel
surfaces. `renderer=auto` and `renderer=software` select it; `renderer=gpu` is
rejected. There is no ARM64, macOS or Windows assembly port in this revision.

## Sessions and workspaces

Start one native window with the backend available in your desktop session:

```sh
ztty --backend x11 --name work -e /bin/bash &
```

For a native Wayland window, use `--backend wayland` in that command. Wait until
the window and shell are ready before grouping more sessions. Run each command
below independently, after its target pane is visible:

| Ready target | Command |
| --- | --- |
| `work` | `ztty --tab work --name logs -e /bin/bash &` |
| `work` | `ztty --split-right work --name build -e /bin/bash &` |
| Newly opened `build` pane | `ztty --split-down build --name tests -e /bin/bash &` |

List sessions from another shell:

```sh
ztty list
```

Choose one attachment command at a time. Ctrl+] leaves an attachment running
inside an existing terminal before another command is started.

```sh
ztty attach work
```

Use `ztty attach --observe work` for an observing view, or `ztty mux attach work`
for an attachment inside the current terminal.

Each worker owns a real PTY, child, terminal model and ordered input queue.
Views use immutable session identities and attachment tokens. Panes in one
native window share its display connection, font cache and retained framebuffer.
Hidden panes keep draining output.

MCP-created and explicitly detached sessions survive view disconnection.
Ordinary nonpersistent children retain their window-close policy. An observing
view can search and copy without acquiring input. Closing a session waits for
its child to be reaped. Ctrl+] detaches an attachment running inside an existing
terminal.

The native new-tab and split actions start a fresh shell using the source
session's saved launch environment and latest reported working directory,
with its launch directory as fallback. The `--tab` and `--split-*` launchers
wait for their original attachment and return the completed child's exit
status; an explicit detach or transfer ends that wait with status 0. The exit result survives
registry-slot reuse and compatible runtime reload.

| Action | Default shortcut |
| --- | --- |
| Copy / paste | Ctrl+Shift+C / V |
| Select within a mouse-reporting application | Shift+drag |
| Search / command palette / sessions | Ctrl+Shift+F / P / S |
| New tab / split right / split down | Ctrl+Shift+T / E / O |
| Next / previous tab | Ctrl+Tab / Ctrl+Shift+Tab |
| Increase / decrease / reset font | Ctrl+Plus / Minus / 0 |
| Scroll history | Shift+PageUp / PageDown or mouse wheel |
| Detach / explicitly take input control | Ctrl+Shift+D / G |
| Reload configuration | Ctrl+Shift+R |

## MCP and SSH

```sh
ztty mcp
ztty mcp --transport http --host 127.0.0.1 --port 8732

# Install ztty on both Linux machines for persistent remote sessions.
ztty ssh dev main
ztty ssh ssh://alice@host:2222 build
ztty ssh --list dev
ztty ssh --observe dev build
ztty ssh --terminal dev main
ztty ssh --close dev build
```

MCP exposes creation, reads, input, resize, close and input ownership. Raw byte
reads and semantic screen reads are separate interfaces. HTTP outside loopback
requires a token. [Session protocol documentation](docs/sessions.md) describes
the public tool shapes.

SSH uses literal argument vectors and OpenSSH host-key/authentication checks.
A private ControlMaster directory permits connection reuse. Reconnection
attaches the original remote worker instead of replaying its command. Related
remote panes reuse the connection profile and create independent sessions.
See [SSH usage](docs/ssh-sessions.md).

## Configuration and reload

The default file is `~/.config/ztty/ztty.conf`, or its `$XDG_CONFIG_HOME`
equivalent. `--config PATH` selects another file.

```ini
font = monospace:size=11
window-padding = 16
background = #161a23
foreground = #e1e7f0
background-opacity = 92
renderer = software
```

Valid changes are applied atomically; invalid files retain the current state.
CLI font/plugin overrides remain in effect. Shell integration is opt-in:
`ztty shell bash`, `ztty shell zsh`, `ztty shell fish` or `ztty shell nu`
prints the corresponding script. See [shell integration](shell/README.md).

```sh
ztty reload --binary /absolute/path/to/new/ztty
```

Compatible assembly runtimes can replace the broker, workers and native views
while preserving PIDs, children, PTYs, queues, terminal state, workspace and
configuration. Display connections and windows are recreated. The target ELF
and complete checkpoint are validated before handoff. Layout snapshots refer
to existing sessions; they do not recreate processes after a reboot. This is
not a live conversion of a running Rust broker; keep existing Rust sessions
until their work finishes. [Reload details](docs/assembly.md#mcp-ssh-and-executable-reload)
describe the boundaries.

Active OSC 52 clipboard transactions must finish before reload. A partially
received OSC 52 string is discarded during a successful handoff.

## Verification and performance

```sh
asmr test
./tests/run_test.sh --help
```

Prepare the [development fixtures](docs/assembly.md#build-and-test), including
Fcitx5 with its pinyin engine. Set `ZTTY_TEST_UCD17` to the directory containing
the pinned Unicode 17 `BidiTest.txt` and `BidiCharacterTest.txt` files, then run
the full native acceptance command:

```sh
./tests/run_test.sh --binary build/ztty --strict --unix --native \
  --wayland-native --ssh --build-plugin-fixtures \
  --fcitx /usr/bin/fcitx5 --unicode-dir "$ZTTY_TEST_UCD17" \
  --output artifacts/asm/acceptance
```

Tests use independent Unicode, font, shaping and image oracles, private Xvfb
and Weston servers, real PTYs, an owned SSH server and executable reloads.
Test dependencies are not linked into the production terminal.

The [2026-12-06 acceptance and performance report](docs/benchmarks/assembly-runtime-20261206/README.zh-CN.md)
contains the final native tests, binary identities and measured results.

`tools/benchmark_asm.py` compares six correctness-checked VT workloads against
the unmodified zterm revision in `Cargo.lock`. It compares visible cells and
cursor before timing, then checks consumed bytes and a normalized visible-cell
checksum in every timed run. `tools/benchmark_asm_build.py`
records complete, one-object and unchanged builds. Reports include exact
source/binary identities and state their cache and feature scope.

Earlier [Rust performance reports](docs/benchmarks/performance-reload-2026-11-20.md)
and the [initial assembly preview](docs/benchmarks/assembly-20261206/) remain
historical evidence. Their binary sizes, renderer comparisons and timings
apply to those earlier revisions only.

## Existing Rust runtime and packages

For the existing cross-platform implementation, use Rust **1.100.0**, its
platform libraries and the saved dependency lock:

```sh
cargo run --locked --release --bin ztty -- --font 'monospace:size=12'
```

The Rust implementation uses Project Z libraries including
[zterm](https://github.com/LIghtJUNction/zterm),
[zgraphics](https://github.com/LIghtJUNction/zgraphics),
[zinput](https://github.com/LIghtJUNction/zinput),
[zpty](https://github.com/LIghtJUNction/zpty) and
[zgpui](https://github.com/LIghtJUNction/zgpui).
These are not dependencies of the assembly target. The older
[configuration](docs/configuration.md), [architecture](docs/architecture.md)
and [packaging](docs/releasing.md) guides retain their Rust-platform context.

Published release installers and Arch packages may still select the earlier
Rust release. To install this assembly revision, build source and pass its
binary explicitly to `install.sh` as shown above.

MIT © LIghtJUNction
