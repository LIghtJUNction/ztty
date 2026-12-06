# Standalone OpenType reader and grayscale rasterizer; SysV x86-64 ABI.
# font_open(path, collection_index) -> face pointer or -errno.
# font_close(face) unmaps that face and invalidates its glyph cache.
# font_glyph(face, Unicode scalar) -> glyph index (zero means .notdef).
# font_metrics(face, pixels, out[16]) -> 0/error; width,height,ascent,descent.
# font_raster(face,glyph,pixels,style) -> bitmap descriptor or -errno.
# Descriptor40: data ptr0,width8,height12,stride16,left20,top24,advance28,
# format32 (0 A8 coverage, 1 premultiplied native 0xAARRGGBB),reserved36.
# left/top are signed distances from baseline; top is positive upwards.
# Returned cache pointers remain valid until the next font_raster/font_close.
# Raster alpha is 0..255. style bits: synthetic bold1, italic4.
.equ FONT_FACE_SIZE, 512
.equ FONT_MAX_FACES, 64
.equ FONT_MAX_FILE, 134217728
.equ FONT_MAX_POINTS, 32768
.equ FONT_MAX_CONTOURS, 4096
.equ FONT_MAX_EDGES, 65536
.equ FONT_CACHE_SIZE, 16777216
.equ FONT_CACHE_ENTRIES, 2048
.equ F_DATA, 0
.equ F_SIZE, 8
.equ F_HEAD, 16
.equ F_MAXP, 32
.equ F_HHEA, 48
.equ F_HMTX, 64
.equ F_CMAP, 80
.equ F_LOCA, 96
.equ F_GLYF, 112
.equ F_GSUB, 128
.equ F_GPOS, 144
.equ F_CFF, 160
.equ F_GDEF, 176
.equ F_KERN, 192
.equ F_COLR, 208
.equ F_CPAL, 224
.equ F_CBDT, 240
.equ F_CBLC, 256
.equ F_SBIX, 272
.equ F_NAME, 288
.equ F_UPM, 320
.equ F_GLYPHS, 324
.equ F_HMETRICS, 328
.equ F_LOCAFMT, 332
.equ F_ASCENT, 336
.equ F_DESCENT, 340
.equ F_LINEGAP, 344
.equ F_CMAP4, 352
.equ F_CMAP12, 360
.equ F_CMAP14, 368
.equ F_CMAP4_END, 376
.equ F_CMAP12_END, 384
.equ F_CMAP14_END, 392
.equ F_CHARSTRINGS, 400
.equ F_GSUBRS, 408
.equ F_FDARRAY, 416
.equ F_FDSELECT, 424
.equ F_PRIVATE, 432
.equ F_SUBRS, 440
.equ F_CFF_READY, 448
