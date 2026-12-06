# Pixel surface used by both native frontends: little-endian 0xAARRGGBB.
.equ GS_PIXELS,0
.equ GS_WIDTH,8
.equ GS_HEIGHT,12
.equ GS_STRIDE,16
.equ GS_CELL_WIDTH,20
.equ GS_CELL_HEIGHT,24
.equ GS_PAD_X,28
.equ GS_PAD_Y,32
.equ GS_SIZE,40
# gfx_paint(surface*,layer), layer -2 below explicit backgrounds, -1 below
# glyphs, 0 above glyphs. Images are straight-alpha RGBA8 internally.
.equ GI_PIXELS,0
.equ GI_BYTES,8
.equ GI_ID,16
.equ GI_NUMBER,20
.equ GI_WIDTH,24
.equ GI_HEIGHT,28
.equ GI_GENERATION,32
.equ GI_SCENE,36
.equ GI_USED,40
.equ GI_FRAME_COUNT,44
.equ GI_FIRST_FRAME,48
.equ GI_CURRENT_FRAME,52
.equ GI_ANIMATION,56
.equ GI_LOOP_LIMIT,60
.equ GI_LOOPS,64
.equ GI_DEADLINE,72
.equ GI_SIZE,80
.equ GP_USED,0
.equ GP_IMAGE,4
.equ GP_ID,8
.equ GP_SCENE,12
.equ GP_COL,16
.equ GP_ROW,20
.equ GP_SX,24
.equ GP_SY,28
.equ GP_SW,32
.equ GP_SH,36
.equ GP_WIDTH,40
.equ GP_HEIGHT,44
.equ GP_COLS,48
.equ GP_ROWS,52
.equ GP_XOFF,56
.equ GP_YOFF,60
.equ GP_Z,64
.equ GP_FLAGS,68
.equ GP_PARENT_IMAGE,72
.equ GP_PARENT_PLACEMENT,76
.equ GP_HORIZONTAL,80
.equ GP_VERTICAL,84
.equ GP_SCALE_Y,88
.equ GP_SIZE,96
.equ G_SCENE_PENDING,0
.equ G_SCENE_PENDING_LEN,8
.equ G_SCENE_BYTES,16
.equ G_SCENE_COUNT,24
.equ G_SCENE_SIXELS,28
.equ G_SCENE_COMMAND,32
.equ G_SCENE_SIZE,544
.equ G_MAX_TRANSFER,16777216
.equ G_MAX_IMAGE,33554432
.equ G_MAX_CONTROL,25165824

# Kitty command slots indexed by ASCII key.
.equ GC_a, 388
.equ GC_b, 392
.equ GC_c, 396
.equ GC_d, 400
.equ GC_e, 404
.equ GC_f, 408
.equ GC_g, 412
.equ GC_h, 416
.equ GC_i, 420
.equ GC_j, 424
.equ GC_k, 428
.equ GC_l, 432
.equ GC_m, 436
.equ GC_n, 440
.equ GC_o, 444
.equ GC_p, 448
.equ GC_q, 452
.equ GC_r, 456
.equ GC_s, 460
.equ GC_t, 464
.equ GC_u, 468
.equ GC_v, 472
.equ GC_w, 476
.equ GC_x, 480
.equ GC_y, 484
.equ GC_z, 488
.equ GC_A, 260
.equ GC_B, 264
.equ GC_C, 268
.equ GC_D, 272
.equ GC_E, 276
.equ GC_F, 280
.equ GC_G, 284
.equ GC_H, 288
.equ GC_I, 292
.equ GC_J, 296
.equ GC_K, 300
.equ GC_L, 304
.equ GC_M, 308
.equ GC_N, 312
.equ GC_O, 316
.equ GC_P, 320
.equ GC_Q, 324
.equ GC_R, 328
.equ GC_S, 332
.equ GC_T, 336
.equ GC_U, 340
.equ GC_V, 344
.equ GC_W, 348
.equ GC_X, 352
.equ GC_Y, 356
.equ GC_Z, 360
.equ GI_ANONYMOUS,68
.equ GF_PIXELS,0
.equ GF_IMAGE,8
.equ GF_ORDER,12
.equ GF_GAP,16
.equ GF_USED,20
.equ GF_SIZE,32
