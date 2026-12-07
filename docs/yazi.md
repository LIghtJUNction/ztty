# Yazi image previews

This compatibility patch targets [Yazi v26.9.1](https://github.com/sxyazi/yazi/tree/8dd895c695a5950330c2623eb43debf323b60654).
It recognizes ztty's own identity and chooses Yazi's `Kgp` driver for a direct
ztty connection. ztty continues to report `TERM_PROGRAM=ztty` and retains
Sixel support. The patch does not change Yazi's existing multiplexer overrides.

## Why protocol selection matters

In the unpatched version, an unknown terminal advertising both Kitty graphics
and Sixel gets the driver order `[Sixel, KgpOld]`. Its
[Sixel encoder](https://github.com/sxyazi/yazi/blob/8dd895c695a5950330c2623eb43debf323b60654/yazi-adapter/src/drivers/sixel.rs)
quantizes an image to at most 256 colors. For alpha images, it uses up to 255
colors plus a transparent index and distinguishes only zero alpha from visible
pixels. Partial transparency and color detail are lost before the terminal
receives the image. ztty's RGBA renderer and bilinear resampling cannot recover
that discarded information. This is a property of this Yazi encoding path,
not a claim that every Sixel implementation has the same palette limit.

The [source patch](patches/yazi-v26.9.1-ztty.patch) adds `Brand::Ztty`, recognizes
it from the terminal version response or `TERM_PROGRAM=ztty`, and maps it to
`Kgp`. Yazi's
[Kgp encoder](https://github.com/sxyazi/yazi/blob/8dd895c695a5950330c2623eb43debf323b60654/yazi-adapter/src/drivers/kgp.rs)
sends RGB8 and RGBA8 images as 24-bit and 32-bit data respectively. The patch
includes tests for ztty version recognition and Kgp selection when both image
protocols are available. The
[upstream driver selection](https://github.com/sxyazi/yazi/blob/8dd895c695a5950330c2623eb43debf323b60654/yazi-adapter/src/drivers/drivers.rs)
provides the version-specific context.

## Build and validation record

The local build reports **26.9.1 (`8dd895c6-ztty-thin`)** and includes both
`yazi` and `ya`. It used Rust **1.95.0**, thin LTO, one build job and the locked
dependencies. The prepared Linux x86-64 GNU artifact requires **GLIBC 2.39 or
newer**. Its archive is **17,298,236 bytes** and contains the patch, build
manifest, licenses and shell completions; no executable is stored in this
repository.

The two patch-specific unit tests passed in a separate release test build
using the upstream fat-LTO profile. The final thin-LTO artifact was then run
inside an owned ztty 0.8.0 native Wayland window on Hyprland at 125% scale,
with an empty Yazi configuration and both candidate executables on the PATH.
`ya env` reported `TERM_PROGRAM=ztty`, `TERM_PROGRAM_VERSION=0.8.0`,
`Brand.from_env: Some(Ztty)` and `Drivers.matches: Kgp`. Both executables
reported the `8dd895c6-ztty-thin` build marker.

The real preview of a 640-by-440 RGBA gradient was captured and inspected.
Its partially transparent edge blended into the terminal background, and the
Chinese filenames used the sans fallback. The [evidence record](benchmarks/assembly-0.8.0-20261208.json)
contains the tested binary and image-fixture hashes. This check covers that
controlled PNG preview; the protocol and resampling tests cover additional
pixel and clipping cases.

Apply this patch only to the pinned Yazi version. A later upstream release
with equivalent ztty recognition can replace it after checking driver selection
and previews again. The source patch is kept as text so the change can be
reviewed or rebuilt for a different host.
