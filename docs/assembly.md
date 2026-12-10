# Linux assembly runtime

Current Linux x86_64 source builds a native terminal in handwritten assembly.
ASMR invokes GNU as and ld and resolves five statically linked assembly libraries
from `asmr.lock`. The resulting
`build/ztty` has neither `PT_INTERP` nor `DT_NEEDED`: it does not link libc,
Xlib, libwayland, FreeType, HarfBuzz, Fontconfig, libpng, zlib or a Rust runtime.
`make build` and `make install` select this implementation on Linux x86_64.

The operating system still supplies a kernel, display server, font files and
the program running inside the PTY. Optional SSH uses the system OpenSSH
executable. An explicitly selected native text plugin runs in a separate
assembly worker; the system ELF interpreter loads that plugin and any libraries
it requires. None of those plugin libraries enter the terminal process.

Starting with 0.7.0, Linux x86-64 is the only supported platform. More operating systems and architectures are planned. The earlier Rust sources and release workflows are preserved at [rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206), not in the active source tree.

## Build and test

On Linux x86_64, install [ASMR](https://github.com/asmrsh/asmr), GNU binutils and
font files. Verification uses ASMR `0.10.15`. No submodules, Rust toolchain or C compiler are required for the terminal build. Run asmr sync to fetch the pinned static archives; subsequent builds reuse the local dependency cache.

```sh
asmr sync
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
`ZTTY_BUILD_DIR=artifacts/asm/debug sh scripts/build.sh --debug` gives a separate
output directory inside the same checkout, without another branch or worktree.

The test runner is Python. Some independent oracles use a C compiler, Pillow,
FontTools, HarfBuzz and libxkbcommon; GUI drivers use libX11, Xvfb and Weston.
These dependencies belong to tests. The executable under test still has zero
linked libraries. Optional native plugin fixtures use a test-only C compiler, with no Rust toolchain.

Exact keyboard comparisons use the released libxkbcommon **1.13.2** mappings.
On systems with an older library, `--xkbcommon-library /path/to/libxkbcommon.so`
selects a test-only build without changing the system library or terminal.
`ZTTY_TEST_XKBCOMMON` selects the same oracle for `asmr test` and direct test
invocations.
The [assembly CI workflow](../.github/workflows/assembly.yml) records the official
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

Assembly CI runs on main pushes, pull requests and manual dispatch.

## Launch and sessions

The default `auto` backend selects native Wayland when a nonempty
`WAYLAND_DISPLAY` or `WAYLAND_SOCKET` identifies a Wayland connection, including
sessions that also export XWayland's `DISPLAY`. Use `--backend x11` or
`--backend wayland` to select a backend explicitly. For X11, `DISPLAY` and
`XAUTHORITY` select the server and authorization:

```sh
./build/ztty --backend x11 --name work -e /bin/bash &
```

For native Wayland, use `--backend wayland` in that command;
`WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR` select the compositor socket, or
`WAYLAND_SOCKET` supplies an inherited connection descriptor.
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
the new runtime. The default is now @ztty-asm-UID, for example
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
[view input path](../src/session_view.s) and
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
[lifecycle helper](../src/session_lifecycle.s),
[child-window reaper](../src/session_workspace_children.s) and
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
[environment module](../src/session_environment.s) and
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
[restore coordinator](../src/session_workspace_restore.s) and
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

## Wayland coordinates and scaling

Wayland window geometry and input stay in logical coordinates. When the
compositor advertises both `wp_fractional_scale_manager_v1` and `wp_viewporter`,
ztty uses the preferred scale in units of 1/120. Each framebuffer dimension is
`round(logical_dimension * scale120 / 120)`: at 125% (`scale120 = 150`), a width of
800 logical pixels uses 1,000 physical pixels. Glyphs are rasterized at the
physical pixel size. Pane layout, terminal cell geometry, pointer hit testing
and input-method rectangles remain in logical coordinates.

The viewport maps that physical buffer onto the logical window. If either
protocol is absent, ztty keeps a 1× framebuffer. The implementation is in
[the Wayland scale adapter](../include/wayland_scale.inc) and
[the raster scale adapter](../include/raster_scale.inc).

The [wire-protocol tests](../tools/test_asm_wayland.py) check 125% negotiation,
physical buffer dimensions, logical pointer/input-method coordinates, resizing
and the 1× fallback. The [raster tests](../tools/test_asm_raster.py) compare exact
pixels at the physical glyph size. The [native scale fixture](../tools/test_asm_wayland_scale_native.py)
also passed against the running Hyprland compositor at 125%: a 979 × 1,221
logical surface used a 1,224 × 1,526 physical buffer and 19-pixel glyphs for the
15-pixel logical font. This fixture verifies the compositor process and reads
its actual preferred-scale events. Weston 15.0.1 in the test environment does
not advertise the fractional scale manager; its [native acceptance run](../tools/test_asm_wayland_native.py)
covers the 1× fallback, clipboard, input and persistent workspaces.

The aggregate runner registers this external-compositor fixture as
`wayland-scale-native`. Enable it from a Wayland session whose compositor
advertises the expected density, using 150 for 125%:

```sh
./tests/run_test.sh --strict --suite wayland-scale-native --wayland-scale120 150
```

The runner forwards the session's `WAYLAND_DISPLAY` and `XDG_RUNTIME_DIR`
explicitly before isolating test runtime files. This fixture opens one temporary
window on that compositor and writes `wayland-scale-native.json` in the output
directory. Without `--wayland-scale120`, the aggregate report marks it as
skipped with an enablement reason. Standard CI still runs the wire-protocol,
raster and isolated Weston checks; it does not require an existing desktop.

A resized buffer can receive an already queued release after the client sends
its destroy request. ztty retains the retired object ID until the compositor's
delete acknowledgement, accepts only a valid late release, and keeps replacement
buffer state separate. The wire regression reproduces this ordering before
rendering another frame.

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

The default Ink theme uses background `#161412`, foreground `#e8ded2` and
accent `#d4a373`, shared by the terminal model and native controls. Appearance
settings can override these defaults. Style and color provenance are separate:
reloading a theme updates default and palette colors while preserving literal
RGB cells. The shared values are defined in [theme.inc](../include/theme.inc).

The `unicode` library provides Unicode 17 layout properties and bidi ordering;
`sfnt` owns font reading and rasterization. ztty keeps grapheme segmentation,
terminal cell widths and shaping policy. OpenType shaping covers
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

The primary face always gets the first glyph lookup. For missing Han and
related East Asian glyphs, the [fallback selector](../include/font_fallback.inc)
tries `SourceHanSansCN-Regular.otf`, then `NotoSansCJK-Regular.ttc` in the common
Arch and Debian font directories, before generic fallback. For a Noto collection,
it selects `Noto Sans CJK SC` by the font's name table, independent of face order.
Missing or unusable candidates leave generic fallback available. This is font
selection; it does not add TrueType hinting or change the configured primary face.

Input includes application cursor/keypad modes, Kitty keyboard flags and
modifier reporting, pointer modes, bracketed paste and selection overrides.

Shift+Enter sends a line feed. When the application enables bracketed paste,
the line feed is wrapped in paste markers so a paste-aware prompt can insert a
new line into its current input. CapsLock and NumLock do not change this shortcut;
other modifiers retain their existing bindings. Press and repeat insert a line,
while release sends no text. Kitty report-all mode keeps the original key event.
Shift+keypad Enter follows the same rule when Kitty keypad event flags are off
and application keypad mode is off or NumLock is on. The shared encoder applies
this behavior to both X11 and Wayland, after local shortcuts and read-only checks.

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

Scaled terminal placements and native UI images use center-aligned bilinear
filtering. Samples are premultiplied by alpha before interpolation and blended
over the destination, so transparent RGB does not bleed into visible edges.
Unscaled images retain the direct pixel path. The shared
[filter](../src/graphics_filter.s) uses bounded row maps without allocating a
resized copy; it does not implement area filtering for large reductions.
[Yazi compatibility](yazi.md) describes its separate protocol-selection path;
terminal resampling cannot restore colors or alpha discarded by an application.

The native UI provides history search, command/session palettes, zoom,
selection, shell-marker navigation and link opening. Selection includes the
complete wide character when either of its cells is selected, keeping its
highlight and copied text aligned.
Application reverse-video text paints the exchanged foreground as an opaque
background, including theme-default colors.

Visible ASCII URLs beginning with lowercase `http://` or `https://` are
underlined automatically. Ctrl+left-click opens the detected URL; ordinary
left clicks keep text selection. Detection joins soft-wrapped rows and stops
at a hard newline. An explicit OSC8 target takes precedence over the visible
URL, and automatic lines preserve existing OSC8 and SGR decorations.

Automatic detection accepts at most 8192 bytes. Unicode paths and queries need
an explicit OSC8 link or an ASCII URL with percent-encoded UTF-8. Balanced
brackets remain part of the URL; outer brackets, quotes and whitespace end it.
Trailing periods and commas are treated as prose punctuation, including after
a query or fragment. Use OSC8 or percent encoding when those final characters
belong to the URL. Query and fragment values retain `!`, `?`, `:`, and `;`.

Right-click opens a compact menu beside the pointer, clamped to the window.
Its common actions are Copy, Paste, Find and Command palette, followed by
registered plugin items. Shortcut hints appear when their default bindings are active. Arrow keys and
Enter select an action; Esc or a click outside closes the menu. Paste is disabled
in read-only views. Menu keys and complete pointer gestures stay local, including
the final button release after dismissal.

The [native UI tests](../tools/test_asm_native_ui.py) cover menu pixels, hover and
selection, window edges, small windows, read-only actions and gesture ownership.
The [GUI fixture](../tools/test_asm_frontend_gui.py) exercises the menu in an actual
X11 window, including complete pointer gestures and registered plugin actions.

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
are exercised by the original protocol tests.

New PTYs advertise Kitty graphics with `TERM_PROGRAM=ztty-kitty-graphics` and
set `TERM_PROGRAM_VERSION` from the build version. This lets clients such as
Codex that select image protocols from the program name enable previews.
`TERM=xterm-256color` supplies the terminal capability name. Inherited copies
of these variables are replaced. Applications can also query Kitty graphics or
Sixel support over the terminal connection.

Remote SSH launches use literal OpenSSH argument vectors and explicit
remote-shell quoting. Native windows, related remote panes and `--terminal`
clients share a bounded recovery supervisor. It pins the remote session's
identity, preserves observation mode and never replays the creation command.
A private ControlMaster directory permits connection reuse; authentication
and host-key verification remain OpenSSH's responsibility. See
[remote sessions](remote-sessions.md) for usage, retry limits and ownership
conflicts. SSH recovery does not provide Mosh-style local input prediction.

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

| Boundary | Main assembly modules or static libraries | Owned state |
| --- | --- | --- |
| Terminal semantics | `terminal`, `text_protocol`, `grapheme`, `reflow` | Cells, logical lines, modes, grapheme/width rules and shell markers |
| Font/layout | `shaping`, `raster`, `sfnt`, `unicode` | Font snapshots, glyph runs, caches and layout properties |
| Keyboard | `input`, `xkb-lite` | Keymaps, keysyms and input state |
| Images and ZUI | `graphics*`, `ui`, `imagecodecs` | Bounded scenes, image buffers and transactional revisions |
| Persistent execution | `pty`, `session_worker`, `session_broker`, `session_*` | Children, PTYs, registry, leases and ordered queues |
| Native view | `x11`, `wayland`, `frontend_*`, `session_workspace*`, `compound-text` | Display connection, panes, surfaces, clipboard text and local overlays |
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
[`session_completion.inc`](../include/session_completion.inc):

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
[`session_completion.s`](../src/session_completion.s); launcher cleanup releases
its mapping independently of registry-slot reuse.

## Compatibility and limits

| Area | Current assembly boundary |
| --- | --- |
| Platform | Linux x86_64, SysV ABI; no ARM64/macOS/Windows assembly port |
| Native display | Direct X11/XWayland and Wayland, software pixel rendering |
| Wayland scaling | Fractional framebuffer density requires fractional-scale-v1 and viewporter together; otherwise 1× |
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

### 0.8.1 release verification

The [official 0.8.1 artifact](benchmarks/assembly-0.8.1-release-20261208.json)
is **668,616 bytes**. Its fixed 80×24 X11 acceptance keeps the original 750 ms
idle interval and sums PSS+SwapPSS for broker, worker, native view and watcher.
Child applications and Xvfb are excluded. Values below are medians of three runs.

| Scenario | 0.7.1 reference | 0.8.1 release | Fixed limit | Result |
| --- | ---: | ---: | ---: | --- |
| ASCII | 534 KiB | 541 KiB | 542.9 KiB | Pass |
| CJK | 1922 KiB | 1249 KiB | 3416.5 KiB | Pass |
| Emoji | 906 KiB | 973 KiB | 1592.9 KiB | Pass |

The exact published ELF passed 62 CLI/PTY/ELF checks, 5 plugin checks,
28 real SSH checks and 6 broker/worker upgrade checks from 0.7.0. Its 21 native
window checks also upgraded an actual 0.7.0 frontend, preserving process and
PTY identities before checking selection, reverse-video pixels, URL underlines
and the complete Ctrl-click opener argument. The source link suite adds
17 cases for wrapping, punctuation, bounds, decoration ownership and row damage.

### 0.8.0 reference measurements

The 0.8.0 release ELF is **660,424 bytes**. Fixed 80×24 X11 memory measurements
sample PSS + SwapPSS 750 ms after the colored marker and sum the broker, view,
PTY worker and watcher. The child program and Xvfb are excluded. The results
below are three-round medians in KiB; the original limits are unchanged.

| Scenario | 0.7.1 reference | 0.8.0 measured | Fixed limit | Result |
| --- | ---: | ---: | ---: | --- |
| ASCII | 534 | 534 | 542.9 | Pass |
| CJK | 1922 | 1210 | 3416.5 | Pass |
| Emoji | 906 | 946 | 1592.9 | Pass |

The [published artifact evidence](benchmarks/assembly-0.8.0-release-20261208.json)
records these samples, its SHA-256 and the final-artifact checks. The Ubuntu
release build differs from the local GNU binutils 2.47 build in GNU property
metadata and the embedded plugin worker ELF length. The main terminal code,
image code, data and BSS layout match; the official candidate was separately
validated with 62 release checks, 5 plugin checks, 18 GUI checks, 28 real SSH
checks and 6 actual 0.7.1-to-0.8.0 reload checks before publication.

The [local development evidence](benchmarks/assembly-0.8.0-20261208.json) retains
its separate executable hash, paired VT measurements and native Wayland startup
observations. Results vary by workload and run length. Startup measures
compositor window mapping, including polling and scheduling, rather than shell
readiness or physical input latency.

CJK memory decreased in this comparison; ASCII matched the reference and emoji
increased by 40 KiB. These fixed idle scenarios do not establish lower memory
use or faster interaction for every workload. The
[0.7.1 measurement report](benchmarks/assembly-startup-20261207/README.zh-CN.md)
records the reference conditions. The earlier
[memory checkpoint](benchmarks/assembly-memory-20261207/README.zh-CN.md) and
[runtime report](benchmarks/assembly-runtime-20261206/README.zh-CN.md) retain
historical stages and their evidence.

Separate integration validation passed the native GUI checks, 12 workspace
checks and 6 reload checks. The private localhost SSH suite passed 28 checks,
including same-session recovery, identity rejection, normal exit status 255
and cleanup. One controlled disconnect recovered in **1251.057 ms**, retaining
the same remote child PID and executing the creation command once. This timing
is limited to the localhost fixture; it does not measure public-network latency.
See [remote sessions](remote-sessions.md) for the recovery contract and limits.

`tools/test_asm_all.py` groups independent model, protocol, image/font, native
UI, session, reload, plugin and SSH tests. Its report records the executable
hash and source identities and detects an executable changing during a suite.
The GUI tests create their own authenticated displays and children rather than
using unrelated user sessions. Native tests cover pixels and actual input,
including large clipboard transfers and a real Vim edit/save cycle.

The earlier Rust-comparison methodology and its tools remain in the archive
tag. The dated runtime report describes the pre-layout-migration executable;
those measurements are historical rather than a benchmark of every new build.
For current build performance, run:

    python3 tools/benchmark_asm_build.py --rounds 11 --json artifacts/asm/build-benchmark.json

The release build checks the strict 1 MiB executable budget. The measurements
do not establish a ranking against other terminal emulators or measure physical
input latency.


## Shared font and Unicode libraries

The ASMR dependencies `sfnt` and `unicode` own font parsing/rasterization,
Unicode layout property queries and bidi ordering. Their source, headers, data generation and library
tests live in the [asmrsh organization](https://github.com/asmrsh).
ztty consumes namespaced headers from `.asmr/include` and static archives from
`.asmr/lib`, pinned by `asmr.lock`. It retains terminal cells, grapheme and
cell-width rules, shaping policy, display protocols and session ownership.

`sfnt` depends on `imagecodecs` for PNG-backed color glyphs. ASMR resolves this
edge together with ztty's direct decoder dependency, and the terminal links one
`imagecodecs` archive. These dependencies remain static and add no runtime
library.

`tests/core/test_bidi.py`, `tests/core/test_shaping.py` and the frontend tests
exercise the same archives used by the executable. To regenerate layout data,
use `unicode/tools/generate_unicode.py` in the Unicode library repository.
Source extraction reduces code maintained in ztty; it does not claim a smaller
executable from unchanged algorithms.
