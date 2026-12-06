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
# font_bidi(cps,count,base_dir,levels,order) -> count excluding X9, edx base.
# base_dir: -1 auto,0 LTR,1 RTL. Removed X9 characters receive level255.
.equ BD_L,0
.equ BD_R,1
.equ BD_AL,2
.equ BD_EN,3
.equ BD_ES,4
.equ BD_ET,5
.equ BD_AN,6
.equ BD_CS,7
.equ BD_NSM,8
.equ BD_BN,9
.equ BD_B,10
.equ BD_S,11
.equ BD_WS,12
.equ BD_ON,13
.equ BD_LRE,14
.equ BD_LRO,15
.equ BD_RLE,16
.equ BD_RLO,17
.equ BD_PDF,18
.equ BD_LRI,19
.equ BD_RLI,20
.equ BD_FSI,21
.equ BD_PDI,22
