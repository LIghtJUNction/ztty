# Shared CPU framebuffer renderer used by native X11 and Wayland frontends.
# frontend_font_config(NUL name/path) -> 0/-errno; copies the bounded setting.
# frontend_init() -> 0/-errno; opens primary/fallback fonts and sets metrics.
# frontend_paint(surface*) -> 0/-errno. Surface matches graphics.inc layout.
# frontend_resolve(codepoint) -> face in rax, glyph in edx; missing uses .notdef.
# frontend_selection_{valid,lo,hi} are visible linear cell indices, inclusive.
.equ R_PIXELS, 0
.equ R_WIDTH, 8
.equ R_HEIGHT, 12
.equ R_STRIDE, 16
.equ R_CELL_W, 20
.equ R_CELL_H, 24
.equ R_PAD_X, 28
.equ R_PAD_Y, 32
