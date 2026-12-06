# Linux assembly runtime

Current Linux x86_64 source builds a native terminal in handwritten assembly.
ASMR invokes GNU `as` and `ld`; `asmr.toml` has no dependencies. The resulting
`build/ztty` has neither `PT_INTERP` nor `DT_NEEDED`: it does not link libc,
Xlib, libwayland, FreeType, HarfBuzz, Fontconfig, libpng, zlib or a Rust runtime.
`make build` and `make install` select this implementation on Linux x86_64.

The operating system still supplies a kernel, display server, font files and
the program running inside the PTY. Optional SSH uses the system OpenSSH
executable. An explicitly selected native text plugin runs in a separate
assembly worker; the system ELF interpreter loads that plugin and any libraries
it requires. None of those plugin libraries enter the terminal process.

The source version is `0.7.0-asm`. The Rust sources remain available through
Cargo for other platforms and earlier packages. Published `0.6.6` archives are
historical Rust binaries, not the output of this assembly build.

## Build and test

On Linux x86_64, install [ASMR](https://github.com/asmrsh/asmr), GNU binutils and
font files. Verification uses ASMR `0.10.15`. No submodules, package resolution,
C compiler or network download are required to build the terminal.

```sh
asmr build --release
sh install.sh --from-binary ./build/ztty
./build/ztty --geometry 100x28 -e /bin/bash
```

Run the default regression gates after preparing the independent test tools:

```sh
asmr test
./tests/run_test.sh --help
```

The build assembles modules independently, tracks includes, selected tool paths and build modes,
links only the current source list and atomically replaces successful outputs.
An unchanged build reuses its objects. `asmr build --debug` retains symbols.
`make ASMR=/absolute/path/to/asmr build` selects a particular installed tool.
`ZTTY_BUILD_DIR=artifacts/asm/debug sh asm/build.sh --debug` gives a separate
output directory inside the same checkout, without another branch or worktree.

The test runner is Python. Some independent oracles use a C compiler, Pillow,
FontTools, HarfBuzz and libxkbcommon; GUI drivers use libX11, Xvfb and Weston.
These dependencies belong to tests. The executable under test still has zero
linked libraries. The original Rust text-plugin fixtures are optional and
require Cargo only to build those fixtures.

Exact keyboard comparisons use the released libxkbcommon **1.13.2** mappings.
On systems with an older library, `--xkbcommon-library /path/to/libxkbcommon.so`
selects a test-only build without changing the system library or terminal.
`ZTTY_TEST_XKBCOMMON` selects the same oracle for `asmr test` and direct test
invocations.
The [manual workflow](../.github/workflows/assembly.yml) records the official
source archive, hashes and isolated build commands. Font fixtures must retain
their original filenames; `ZTTY_TEST_FONT_DIR` can point to additional fixture
directories. A missing fixture is a test error, not a substituted font.

For full acceptance, prepare Fcitx5 with the pinyin engine, `fcitx5-remote` and
`dbus-daemon`. Set `ZTTY_TEST_UCD17` to a directory containing Unicode 17
`BidiTest.txt` and `BidiCharacterTest.txt`. The runner verifies both files against
fixed SHA256 values; the manual workflow contains their download commands.
The complete native run is:

```sh
./tests/run_test.sh --binary build/ztty --strict --unix --native \
  --wayland-native --ssh --build-plugin-fixtures \
  --fcitx /usr/bin/fcitx5 --unicode-dir "$ZTTY_TEST_UCD17" \
  --output artifacts/asm/acceptance
```

The Fcitx5 gate uses a private X server and session bus. It types `nihao`, checks the actual
`你好` commit, then verifies ordinary input after deactivation. It does not use
the desktop's running input method or configuration.

`--unicode-dir` enables both complete Unicode 17 bidi conformance files. The
default run also uses the checked-in grapheme vectors and smaller bidi fixture.
Every suite has a timeout, log and explicit status.

With `--unix`, a missing required native transport fails acceptance. A restricted
cloud run without that flag may run the X11 suite over authenticated TCP and
record one Unix-startup omission in `expected_skip_details`. That exception
requires an independent Unix-socket probe returning `EPERM` or `EACCES` and
exactly one matching denial message from `tools/test_asm_gui.py`. All TCP checks
must still pass; other explicit skips remain strict failures. The omitted Unix
check stays visible in the report and is covered by the native `--unix` run.

The assembly workflow is manual (`workflow_dispatch`). Routine development
acceptance runs locally.

## Launch and sessions

Choose the native backend available in the current desktop session. For X11,
`DISPLAY` and `XAUTHORITY` select the server and authorization:

```sh
./build/ztty --backend x11 --name work -e /bin/bash &
```

For native Wayland, use `--backend wayland` in that command;
`WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR` select the compositor connection.
Wait for the window and shell to be ready. Grouping requires an existing
attached native target, so execute each command independently after its target
pane appears:

| Ready target | Command |
| --- | --- |
| `work` | `./build/ztty --tab work --name logs -e /bin/bash &` |
| `work` | `./build/ztty --split-right work --name build -e /bin/bash &` |
| Newly opened `build` pane | `./build/ztty --split-down build --name tests -e /bin/bash &` |

List sessions from another shell:

```sh
./build/ztty list
```

Choose one attachment mode at a time. An attachment inside an existing terminal
uses Ctrl+] to detach before returning to that shell:

```sh
./build/ztty attach work
```

Use `./build/ztty attach --observe work` for an observing view, or
`./build/ztty mux attach work` for an attachment inside the current terminal.
These commands reconnect to existing workers.

The following are separate launch modes. To open a new child in the existing
outer terminal:

```sh
./build/ztty --backend terminal -e /bin/bash
```

To connect a child PTY to pipes, this example prints one line and exits with 7:

```sh
./build/ztty --headless -e /bin/sh -c 'printf "hello\n"; exit 7'
```

To inspect semantic terminal state without opening a window:

```sh
printf '\033[31mred\033[0m\r\n' | ./build/ztty --dump-json --geometry 20x4
```

When an earlier Rust broker is still running, use a separate socket name for
the new runtime, for example
`ZTTY_SOCKET="@ztty-asm-$(id -u)" ./build/ztty --backend x11 -e /bin/bash`.
Use that same variable for its `list`, `attach` and MCP clients. The two runtimes
do not share an internal mapped-state ABI, and this build does not convert
live Rust sessions into assembly workers. Existing Rust sessions can continue
under their original broker while the assembly runtime is evaluated separately.

A PTY worker owns its child, parser, screen, history, image scenes and ordered
input queue. A view owns display resources and an attachment token identifying
that particular connection to the session. Session identity includes an immutable
ID and creation value, so reusing a registry slot cannot make an old view refer
to a new child. CLI, MCP, TTY and native views access the same workers.

Input belongs to an explicit owner. Changing that owner increments a control
epoch, which acts as a generation number for pending input and asynchronous
actions. A native view rechecks the epoch while holding the session lock before
submitting bytes; bytes gathered under an earlier owner are discarded. An
observer can search, select and copy without acquiring input. See the
[view input path](../asm/session_view.s) and
[ownership regressions](../tools/test_asm_workspace_native.py).

Raw output and semantic screen reads serve different consumers. Raw reads
preserve bytes; screen reads provide a bounded UTF-8 view. Waiting clients sleep
on revision changes and can cancel without killing a session. Input queues have
fixed capacities, so backpressure does not cause unbounded memory growth.

### Close, detach and process exit

Persistence depends on how the session was created or detached. MCP-created
and explicitly detached sessions survive view disconnection. A writable native
view closes the nonpersistent children it launched when that view is closed;
closing an observer does not grant it authority to terminate another owner's
child. A display connection failure is reported as an error and uses the same
per-session close policy.

| Event | Result |
| --- | --- |
| Explicit detach | The view releases its attachment; the existing PTY and child remain available. |
| Explicit session close | The worker closes its PTY and terminates its child; successful completion waits for the child to be reaped. |
| Output EOF while the child is still running | The session continues waiting for the actual child status. Closing stdout/stderr alone is not treated as process exit. |
| Child exit and output EOF | A finished pane can be removed while other panes keep running. The child's status remains available to its waiting launcher. |

The close path has a bounded wait and reports a failure if reaping does not
complete. Each view reaps only its own watch helper and recorded child windows;
plugin workers keep their separate supervision. The
[lifecycle helper](../asm/session_lifecycle.s),
[child-window reaper](../asm/session_workspace_children.s) and
[native regressions](../tools/test_asm_workspace_native.py) define these cases.

### Related shells and workspace state

Native new-tab and split actions start the shell named by the source session's saved
`SHELL`, falling back to `/bin/sh`. They inherit that session's launch environment;
later `export` commands inside the running shell are not sampled. The latest
accepted local OSC 7 directory is used if it still names an accessible directory,
otherwise the original launch directory is used. This creates an independent
shell without replaying the source's original command.

CLI grouping options follow the normal launch arguments and the invoking
process's environment. For example, `--tab work -e COMMAND` runs that supplied
command, and `--cwd` selects its starting directory.

The saved environment is bounded to 1,020 entries and 128 KiB including string
terminators. A larger launch request fails instead of truncating variables.
The environment stays with the session across detach, transfer and compatible
reload. A session from an older format without this saved field falls back to
the current view's environment. The
[environment module](../asm/session_environment.s) and
[related-shell regression](../tools/test_asm_workspace_native.py) cover this
contract.

The native workspace is a forest of tabs and split nodes, with a maximum of
64 panes, 32 tabs and 127 nodes. Each pane has its own worker, geometry and
input lease. Hidden panes continue draining PTY output. The compositor retains
pane frames and clips drawing to each pane's rectangle. Saved layout JSON uses
the existing version-2 schema and validates complete topology and identities
before adoption. Restore transfers existing attachments and keeps their PTYs;
unselected panes retain their remaining layout in a separate window. Invalid
snapshots are rejected before changes. A concurrent session closure or display
failure during transfer can leave a partially rearranged workspace and returns
an error. Layout JSON references live sessions and cannot recreate them after
the broker or machine has stopped. See the
[restore coordinator](../asm/session_workspace_restore.s) and
[real-window restore cases](../tools/test_asm_workspace_native.py).

### Grouped launcher lifetime

`--tab`, `--split-right` and `--split-down` create a child in an existing native
workspace, then wait for that original attachment without acquiring another
input lease or opening another window. A completed child returns its exit
status only after output EOF is also known. Explicit detach or transfer to a
different attachment ends the wait with status 0. Compatible executable reload
keeps the attachment token, so it does not end the wait.

An independent completion page preserves the exit result if a finished session's
registry slot is reused before its launcher runs again. The worker creates this
page only when requested; the launcher maps it read-only and sleeps on shared
change notifications. The page remains readable after the original worker exits.
The [launcher regressions](../tools/test_asm_launch_wait.py) cover delayed exit
after EOF, detach, actual slot reuse and executable reload. The internal record
layout is listed [below](#launcher-completion-abi).

## Text, fonts and input

The terminal model accepts streaming UTF-8 across arbitrary read boundaries,
tracks extended grapheme clusters and repairs wide-cell boundaries. Resizing
reflows soft-wrapped logical lines on the primary screen and in retained
history, preserving explicit line breaks. The alternate screen keeps a
rectangular layout, copying the retained cells and clipping to its new size.

The inline cell is 24 bytes. Complete clusters of up to 256 UTF-8 bytes use
bounded owned storage when they outgrow the inline representation; an oversized
cluster becomes a replacement character. The intern pool has 16,384 record
slots and a 1 MiB accounting budget for UTF-8 data plus 16 bytes per record.
History is separately capped by the requested row count and an 8 MiB cell/wrap
storage budget. These are storage limits, not a process-memory measurement.

Style and color provenance are separate: reloading a theme updates default and
palette colors while preserving literal RGB cells.

Unicode 17 bidi ordering is implemented in assembly. OpenType shaping covers
GSUB lookup types 1–8, GPOS lookup types 1–9, contextual lookups, legacy kerning,
Arabic joining and the tested Indic, Southeast Asian and Hangul shaping paths.
The independent tests compare actual glyph IDs, clusters, advances and offsets
with HarfBuzz. Matching those tests does not establish support for every font,
script-specific shaping policy or variable-font instance.

Shaping selects each script's default OpenType language system. Process locale
does not select language-specific `locl` behavior; the HarfBuzz comparison sets
language `und` explicitly to match this contract.

The font reader supports TrueType outlines, TTC collections, CFF/Type2,
COLR v0/CPAL and supported bitmap color-font formats, including CBDT/CBLC and
sbix. Font files are read into owned snapshots, so an external truncation does
not invalidate a live mapped font. Glyph caches are keyed by the relevant
font, generation, size and cluster state. The renderer uses premultiplied
ARGB pixel surfaces and preserves full emoji clusters within their cell span.

`--font 'monospace:size=12'` selects a family and point size;
`pixelsize=16` selects pixels. Font files must be installed on the host.
The terminal does not use an X server core font as its glyph renderer.

Input includes application cursor/keypad modes, Kitty keyboard flags and
modifier reporting, pointer modes, bracketed paste and selection overrides.
The assembly XKB reader is checked against an independent reference over
multiple layouts and modifier combinations. Its case tables come from the
hash-pinned libxkbcommon 1.13.2 data, including Unicode 17 and XKB exceptions.
The generated tables are part of the executable; loading that library is not
part of the runtime input path.

X11 input supports XIM negotiation, focus, synchronous key forwarding, dynamic
triggers and bounded commits. UTF8_STRING and COMPOUND_TEXT are decoded in
assembly, including the legacy Chinese and Japanese encodings used by the
protocol. Malformed replacement data is rejected atomically, and a stalled
input method has a bounded timeout. A forwarded key preserves its original
press/repeat/release action. Wayland text-input-v3 commits and preedit share
the same native input path as local search and command overlays. Native tests
exercise both an independent XIM protocol peer and an actual Fcitx5 service.
XIM currently uses the input method's root-style window; inline XIM preedit
callbacks are not implemented. This is separate from Wayland preedit support.

Configuration accepts the existing bounded key/value appearance and binding
syntax. File changes, including atomic replacement, are observed through
inotify. Parsing is staged, invalid files retain the prior state, and CLI
font/plugin overrides are applied after each valid reload. `renderer=auto`
and `renderer=software` select the assembly software renderer;
`renderer=gpu` is rejected instead of silently selecting another path.

## Images, clipboard and local UI

Kitty graphics and Sixel are implemented directly. The image path includes
bounded raw/PNG/zlib decoding, PNG filters and Adam7, chunked transmissions,
file and shared-memory transports, crop/layer/relative placement, Unicode
placeholders, animation and transactional scene checkpoints. Input file
identity and ownership are checked before an external transport is consumed.
Malformed or oversized replacement data does not partially replace a live
image. Encoded control data and decoded pixels have separate budgets.

The native UI provides history search, command/session palettes, zoom,
selection, shell-marker navigation, explicit link opening and context actions.
ZUI/1 APC scenes support rows, columns, text, progress, buttons and image
references. The parser validates the entire bounded tree before publishing a
revision. A button action includes scene/revision identity and is checked
again by the worker against the current attachment, input owner and epoch.
Read-only views do not gain write permission by clicking a local control.

OSC 52 has a 4 MiB decoded text limit and strict base64/UTF-8 checks. Clipboard
operations are asynchronous and tied to the current attachment. X11 supports
PRIMARY/CLIPBOARD and bounded incremental transfers; Wayland transfers use
owned pipes and descriptor passing. A delayed reply cannot be redirected to
a different pane after focus or owner changes.

A text plugin must be explicitly registered or invoked. The optional worker
checks the zplugin v1 interface, input/output bounds and UTF-8, and owns the
plugin's create/call/destroy lifecycle. It has process-group cleanup, a wall
clock deadline and resource limits. RUNPATH/RPATH `$ORIGIN` dependencies resolve
through a pinned directory descriptor, including source paths containing spaces
or colons. This is process containment for trusted extensions, not a general
sandbox for arbitrary hostile native code.

## MCP, SSH and executable reload

```sh
./build/ztty mcp
./build/ztty mcp --transport http --host 127.0.0.1 --port 8732
./build/ztty ssh user@host work
./build/ztty ssh --terminal user@host work
./build/ztty reload --binary /absolute/path/to/new/ztty
./build/ztty shell bash
```

MCP exposes the existing structured terminal tools over stdio or HTTP/SSE.
HTTP authentication, session IDs, cancellation, raw reads and idle streams
are exercised by the original protocol tests. Remote SSH launches use literal
OpenSSH argument vectors and explicit remote-shell quoting. A private
ControlMaster directory permits connection reuse; authentication and host-key
verification remain OpenSSH's responsibility. Related remote panes preserve
the connection profile without replaying a one-shot command.

Executable reload first pins and seals the selected ELF image. A separate
new-image validator must return the expected nonce receipt and successfully
read the complete checkpoint. An unrelated executable returning exit status
zero cannot satisfy that validation. Workers pause before taking their final
PTY/input/model snapshot. The broker, PTY workers and native views replace
their process images with `execveat`, keeping their kernel process identities.

The checkpoint includes partial UTF-8/control sequences, screen/history,
graphics/animation/ZUI state, queued input, workspace topology, attachment
identities, configuration and zoom. The shared registry retains saved launch
environments, while an existing completion-page descriptor is inherited and
validated in the new worker. The child, PTY and process identities remain the
same; the shell command is not executed again.

OSC 52 clipboard transactions have a separate lifetime. Reload is rejected
while an authorized clipboard transaction is pending, so that transaction can
finish first. On successful checkpoint import, an incomplete OSC 52 string is
discarded through its terminator and any previous receiver state is cancelled.

Native views recreate their display connections and windows, then fetch pane
frames from the existing workers. X11 waits for the requested outer size before
painting the restored workspace; Wayland uses the compositor's actual configure
dimensions. A recreated window can have a different X11 ID. Backend protocol
state and in-progress native clipboard transfers are not serialized. Invalid
targets are rejected before handoff; a failure to reopen a display is reported
while preserving the underlying sessions. The
[worker reload tests](../tools/test_asm_reload.py) and
[workspace reload tests](../tools/test_asm_workspace_native.py) exercise the
process, PTY, queued-input and window boundaries separately.

## Architecture

| Boundary | Main assembly modules | Owned state |
| --- | --- | --- |
| Terminal semantics | `terminal`, `text_protocol`, `grapheme`, `reflow`, `bidi` | Cells, logical lines, modes, Unicode and shell markers |
| Font/layout | `font`, `shaping`, `raster`, `input`, `xkb` | Font snapshots, glyph runs, caches and input state |
| Images and ZUI | `graphics*`, `png`, `inflate`, `sixel`, `ui` | Bounded scenes, image buffers and transactional revisions |
| Persistent execution | `pty`, `session_worker`, `session_broker`, `session_*` | Children, PTYs, registry, leases and ordered queues |
| Native view | `x11`, `wayland`, `frontend_*`, `session_workspace*` | Display connection, panes, surfaces and local overlays |
| Automation/transport | `mcp_*`, `ssh_*`, `session_cli` | Framing, authentication, remote profiles and requests |
| Handoff/extensions | `reload*`, `config_state`, `checkpoint`, `plugin_*` | Validated checkpoints and isolated optional workers |

The separation between persistent execution and detachable views follows the
same useful principle described in [Rex's architecture](https://www.superlogical.com/rex/docs/what-is-rex):
a terminal session should continue when its presentation client disconnects.
The implementation here is native assembly and has its own bounded protocols.

[Ghostty's VT optimization work](https://github.com/ghostty-org/ghostty/pull/13220)
informs the batching of ordinary text, moving invariant checks out of inner
loops and dispatching CSI sequences through fast paths. This implementation
also rotates full-screen rows and tracks dirty regions. Correctness-gated
measurements compare the actual processing paths; source language alone does
not determine their speed.

### Launcher completion ABI

This internal ABI is versioned with the assembly runtime. An internal `__view`
request with `_completion:true` asks worker command 20 to create the completion
record if needed. The reply includes `worker_pid` and `completion_fd`. Ordinary
view queries do not allocate a page. The launcher opens the worker's descriptor
through `/proc`, checks the size, seals and immutable identity, then retains its
own read-only mapping. Grow and shrink seals fix the file size while allowing
the worker to update status.

The file is 4,096 bytes, with a 64-byte little-endian record defined in
[`session_completion.inc`](../asm/session_completion.inc):

| Offset | Field | Type and meaning |
| --- | --- | --- |
| 0 | Magic | 8 bytes: `ZTTYCP01` |
| 8 | Version | `u32`, currently 1 |
| 12 | Record size | `u32`, 64 |
| 16 | Session ID | `u64`, immutable worker identity |
| 24 | Creation value | `u64`, copied from the session registry |
| 32 | Exit status | `i32`; -1 until known, otherwise the child status, including `128 + signal` for signal termination |
| 36 | Output EOF | `u32` boolean, independent of child exit |
| 40 | Change counter | `u32`, updated after state publication |
| 44 | Reserved | `u32` |
| 48 | Child PID | `u32` |
| 52 | Running | `u32` boolean |
| 56 | Reserved | `u64` |

`S_COMPLETION_FD` is registry offset 5328; values below 3 mean no record exists.
`session_completion_ensure(slot)` creates or restores it,
`session_completion_restore(slot)` validates and maps an inherited descriptor,
and `session_completion_publish()` copies the worker's current state before
waking waiters. Restore performs no publication, so the reload validator can
inspect the page without changing the live result. These routines are in
[`session_completion.s`](../asm/session_completion.s); launcher cleanup releases
its mapping independently of registry-slot reuse.

## Compatibility and limits

| Area | Current assembly boundary |
| --- | --- |
| Platform | Linux x86_64, SysV ABI; no ARM64/macOS/Windows assembly port |
| Native display | Direct X11/XWayland and Wayland, software pixel rendering |
| GPU | No EGL/OpenGL/Vulkan renderer in this implementation |
| Fonts | TrueType, CFF1/CID, COLRv0/CPAL, CBDT PNG and sbix PNG/dupe; no CFF2, variation axes, COLRv1, TrueType hinting or sbix JPEG/TIFF |
| X11 input method | Root-style XIM, tested with Fcitx5; no inline XIM preedit callbacks |
| Wayland activation | Cross-window activation needs a usable compositor token; absence returns unsupported |
| Model | At most 512 columns × 256 rows; bounded history and cluster storage |
| History | 0–100,000 requested rows, capped by 8 MiB of cell and wrap storage |
| Graphemes | 256 UTF-8 bytes per cluster; 16,384 interned-record slots; 1 MiB UTF-8/header accounting budget |
| Workspaces | 64 panes, 32 tabs, 127 topology nodes |
| Saved launch environment | 1,020 entries, 128 KiB including string terminators; oversized launches fail |
| Graphics | 16 MiB transfer payload, 32 MiB per decoded image, separate scene/frame budgets |
| ZUI/1 | 64 KiB JSON, 256 nodes, depth 8, 32 KiB total text |
| OSC 52 | 4 MiB decoded text, bounded queued transactions |
| Native plugin | 1 MiB input/output, explicit opt-in, disposable ELF worker |
| Reload | Compatible validated assembly checkpoint versions; no arbitrary Rust/assembly live-state conversion |

Resource limits are part of the protocol contracts and are tested at boundaries.
They are not promises that every bound can be simultaneously filled under the
same memory budget. Optional helpers and system services remain distinct from
linked library dependencies.

## Verification and performance

The [2026-12-06 runtime report](benchmarks/assembly-runtime-20261206/README.zh-CN.md)
records the final native acceptance, executable identities, measured throughput,
build times and memory scope. It includes the raw text evidence for each result.

`tools/test_asm_all.py` groups independent model, protocol, image/font, native
UI, session, reload, plugin and SSH tests. Its report records the executable
hash and source identities and detects an executable changing during a suite.
The GUI tests create their own authenticated displays and children rather than
using unrelated user sessions. Native tests cover pixels and actual input,
including large clipboard transfers and a real Vim edit/save cycle.

`tools/benchmark_asm.py` uses the unmodified zterm revision from `Cargo.lock`
through a measurement-only Rust adapter. Both sides read the same corpus in
64 KiB chunks on an 80×24 grid. Before timing each corpus, the runner compares
all 1,920 visible cells and the cursor. Each timed run then verifies consumed
bytes and a checksum over 46,080 bytes of normalized visible-cell data. That
checksum covers cell contents; the cursor and complete history are outside it.
Theme colors are aligned explicitly. Both histories have an 8 MiB cell budget;
the assembly budget also includes two bytes of wrap metadata per retained row.
Their different cell layouts result in different maximum history row counts.

Preparing the independent Rust reference requires Rust 1.100.0 and Cargo and
may fetch locked dependencies. Its actual Cargo-produced executable is checked
and recorded even when Cargo uses a shared target directory. For timing, select
an available CPU with `--cpu`; the recorded runs used CPU 0:

```sh
python3 tools/benchmark_asm.py --prepare-reference
python3 tools/benchmark_asm.py --mib 16 --rounds 7 --cpu 0 \
  --json artifacts/asm/core-benchmark.json
python3 tools/benchmark_asm_build.py --rounds 11 \
  --json artifacts/asm/build-benchmark.json
```

Those measurements include startup, stdin, VT/screen/history work and the final
checksum. They do not measure GPU speed, physical input latency, all Unicode
scripts, or establish a ranking against Ghostty and Rex. Build measurements
state whether objects and filesystem caches were warm; binary-size comparisons
identify the exact earlier executable and its different renderer/platform scope.
Historical preview measurements in `benchmarks/assembly-20261206/` apply only
to that older preview. The current runtime's report carries its own executable
and source identities.
