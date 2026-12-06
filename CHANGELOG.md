# Changelog

## Unreleased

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
