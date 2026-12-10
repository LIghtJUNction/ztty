# Changelog

## 0.8.2 — 2026-12-10

- Advertise Kitty graphics to applications such as Codex to enable image previews.
- Limit the Wayland input-method background to the composing text so it no
  longer darkens the rest of the terminal row.

## 0.7.1 — 2026-12-07

- Honor ordered font-family lists and resolve all candidates in one directory pass.
  Read font names before loading glyph data; share bounded scratch storage for
  headers and names, and snapshot only a matching face.
- Find fonts in `$XDG_DATA_HOME/fonts` (or `$HOME/.local/share/fonts`) and
  `$HOME/.fonts`, including non-first faces in TrueType collections.
- Preserve the monospace startup fast path, fixed three-scene memory targets and
  a standalone Linux x86-64 executable smaller than 1 MiB.
- Add real-desktop startup measurements and native font-selection regressions.

- Restore Shift+Enter multiline input in the shared X11/Wayland keyboard encoder.
  Send a line feed, wrapped in bracketed-paste markers when the application enables
  that mode; preserve Kitty report-all events and legacy keypad conditions.
- Cover keyboard modes, key releases, read-only views and output capacity, with
  native X11 and Wayland regressions that check the bytes received by the child.
- Make HTTP wait-limit regressions independent of concurrent request ordering,
  including full-capacity reuse after clients disconnect.

## 0.7.0

- Replace the active Rust runtime with the assembly terminal on Linux x86-64.
- Adopt ASMR package layout and locked static imagecodecs, compound-text and xkb-lite dependencies.
- Enforce a release executable smaller than 1 MiB; no linked runtime libraries.
- Publish Linux x86-64 release archives with SHA-256 verification.
- Keep the old Rust implementation under the rust-archive-20261206 tag.
- Separate the new default broker socket from the legacy broker.
- Remove Rust builds and use independent C ABI test fixtures.

More operating systems and CPU architectures are planned. Earlier changelog
entries are preserved at the archive tag.
