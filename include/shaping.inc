# Bounded standalone OpenType layout ABI. All positions are signed 26.6 pixels.
# font_shape(face,utf8,len,pixels,out,capacity) -> glyph count or negative errno.
# Output is unchanged on failure. Input <=16384 bytes, output <=16384 glyphs.
# Script is derived from Unicode; each script uses its default OpenType
# language system, independent of the process locale (oracle language "und").
.equ SHAPE_MAX_GLYPHS, 16384
.equ SHAPE_GLYPH_SIZE, 24
.equ SH_GID, 0
.equ SH_CLUSTER, 4
.equ SH_X_ADVANCE, 8
.equ SH_Y_ADVANCE, 12
.equ SH_X_OFFSET, 16
.equ SH_Y_OFFSET, 20
.include "unicode/unicode.inc"
