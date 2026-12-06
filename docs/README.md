# Documentation

The READMEs cover installation and common controls:
[English](../README.md) · [中文](../README.zh-CN.md).

The [assembly runtime guide](assembly.md) describes current Linux x86_64 main.
Older guides retain the Rust runtime's platform-specific options, including
EGL/Xft. Dated reports retain the exact source and executable they tested;
release notes identify published packages separately from source changes.

## Use ztty

| Guide | Contents |
| --- | --- |
| [Configuration](configuration.md) | Fonts, colors, X11 renderer, Wayland setup, keys and text actions |
| [Native Wayland](native-wayland.zh-CN.md) | Explicit experimental single window and current platform limits |
| [Daily workflow](daily-workflow.md) | Search, command palette, live configuration and shell commands |
| [Workspaces](workspaces.md) | Tabs, splits, pane movement and saved layouts |
| [Sessions and MCP](sessions.md) | Shared sessions, attach, input ownership and MCP clients |
| [SSH sessions](ssh-sessions.md) | Remote persistent PTYs, connection reuse, native tabs/splits and reconnect |
| [Runtime reload](sessions.md#reload-the-running-broker) | Executable handover, retained sessions, refusal conditions and migration from 0.5.0 |
| [Observer mode](ssmcp-observer.md) | Read-only windows and ssmcp integration |
| [Shell integration](../shell/README.md) | Bash, Zsh, Fish and Nushell setup |
| [Startup directory](startup-directory.md) | Shell selection and working-directory rules |
| [Input compatibility](input-compatibility.md) | Keypad, keyboard protocols and mouse behavior |
| [Text extensions](text-plugins.zh-CN.md) | Trusted native actions and worker lifecycle |
| [Dedent example](../examples/dedent-plugin/README.md) | Build a text action independently |

## Implementation and measurement

| Reference | Contents |
| --- | --- |
| [Architecture](architecture.md) | Terminal model, libraries and resource ownership |
| [Linux assembly runtime](assembly.md) | ASMR build, direct X11/Wayland, persistent PTYs, Unicode, graphics, reload and bounded resources |
| [Dependency propagation](dependency-propagation.md) | Consumer ownership, source pins and open integration handoffs |
| [Default-branch source validation](reports/default-branch-sources-20261121/README.zh-CN.md) | Git dependency sources, shared Cargo outputs, plugins and runtime reload |
| [Bounded search navigation](reports/search-navigation-20261121/README.zh-CN.md) | Search cache limits, paired navigation measurements and exact-pixel input checks |
| [Existing Rust components](../README.md#existing-rust-runtime-and-packages) | Independent repositories and the preserved cross-platform implementation |
| [Protocols](protocols.md) | Implemented sequences, graphics and platform acceptance |
| [Session core](session-core.md) | PTY reads, input queues, sizing and ownership |
| [Native output bytes](native-output-bytes.zh-CN.md) | Lossless MCP output and readable text |
| [Darwin PTY helper](darwin-threaded-pty.md) | Native macOS process creation |
| [Performance and reload report](benchmarks/performance-reload-2026-11-20.md) | Fixed sources, raw measurements, distinct-ELF handover, sampled tab/synchronized frames and validation limits |
| [Benchmark instructions](benchmarks/README.md) | Workloads, accounting and reproduction |
| [Performance](performance.md) | Design and dated measurements |
| [Releasing](releasing.md) | Native builds, packages and published versions |

## Dated verification records

These reports retain the source, executable and environment used for each run.

| Area | Record |
| --- | --- |
| Assembly runtime | [2026-12-06 complete Linux runtime, native acceptance and measurements](benchmarks/assembly-runtime-20261206/README.zh-CN.md) |
| Assembly preview | [2026-12-06 build, VT throughput and GUI acceptance](benchmarks/assembly-20261206/report.zh-CN.md) |
| SSH multiplexing | [Persistent sessions and frame measurements](reports/ssh-mux-20261121/README.zh-CN.md) |
| X11 rendering | [GPU text and complete frames](reports/x11-gpu-20261119/report.zh-CN.md) |
| Native Wayland | [Single-window acceptance](measurements/native-wayland-2026-11-19/README.md) |
| Kitty and OSC 52 | [Linux GPU/software integration](reports/graphics-extensions-20261120/report.zh-CN.md) |
| Input method | [XIM lifecycle and recovery](xim-recovery-2026-11-19.zh-CN.md) |
| Input and controls | [Keypad routing](keypad-input-2026-11-19.zh-CN.md), [shortcut verification](shortcuts-validation-2026-11-19.zh-CN.md) |
| Clipboard | [Copy/paste behavior](copy-paste-2026-11-19.zh-CN.md) |
| Terminal output | [2026-11-19 throughput](output-throughput-2026-11-19.zh-CN.md), [native raw output](native-output-bytes.zh-CN.md) |
| History and scrolling | [Performance and function checks](performance-function-2026-11-19.zh-CN.md) |
| Shell and sessions | [Shell resume](shell-resume-2026-11-18.md), [Unicode integration](integration-unicode-2026-11-18.md) |
| Daily workflow | [Experience verification](experience-release-2026-11-18.md) |
| Platform coverage | [Native candidates](native-candidates-2026-11-18.md), [native UI](native-ui-progress-2026-11-19.zh-CN.md) |
| Images | [Sixel GUI acceptance](sixel-gui-acceptance.md) |
| Release 0.4.1 | [Keypad release and installation](numpad-release-0.4.1-2026-11-19.zh-CN.md) |
| Earlier comparison | [Shared idle windows](benchmarks/guarded-idle-1-10-2026-11-18.md), [raw JSON](benchmarks/guarded-idle-1-10-2026-11-18.json), [chart](benchmarks/guarded-idle-1-10-2026-11-18.svg) |
| Earlier output tests | [Throughput](benchmarks/throughput-2026-11-18.md), [redraw batching](benchmarks/repaint-ab-2026-11-18.md) |

Reports describe their own revisions. Their results stay separate from a later
source checkout or release package.
