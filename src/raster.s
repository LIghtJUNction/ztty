.include "theme.inc"
# Shared font selection, cluster painting, and framebuffer composition.
.include "sfnt/font.inc"
.include "raster.inc"
.include "frontend_rows.inc"
.section .text
.globl frontend_font_config,frontend_init,frontend_paint,frontend_paint_model,frontend_resolve
.globl frontend_resolve_text
.extern font_open,font_open_mapped,font_close,font_glyph,font_metrics,font_raster
.weak env_get
.extern term_cols,term_rows,term_view_row,term_cell_utf8,term_dirty
.extern term_cursor_visible,term_cursor_x,term_cursor_y,term_view_offset
.extern term_cursor_shape,term_set_cell_metrics,gfx_paint

# Family comparison ignores ASCII spacing and punctuation used in file names.
.Lr_fold:
    cmp $65,%eax
    jb 1f
    cmp $90,%eax
    ja 1f
    add $32,%eax
1:  ret

# Apply a configuration change atomically. The parser updates the family
# and both sizes in place. frontend_font_reload already retains the previous
# face and cell metrics on failure, so rollback needs no filesystem access.
.equ R_DEFAULT_FONT_PIXELS,15
.globl frontend_font_apply
frontend_font_apply:
    sub $264,%rsp
    mov %rdi,%rdx
    lea .Lr_family(%rip),%rsi
    mov %rsp,%rdi
    mov $32,%ecx
    rep movsq
    mov frontend_font_pixels(%rip),%eax
    mov %eax,256(%rsp)
    mov frontend_font_base_pixels(%rip),%eax
    mov %eax,260(%rsp)
    # A family-only setting uses the same size as a fresh process.
    movl $R_DEFAULT_FONT_PIXELS,frontend_font_pixels(%rip)
    movl $R_DEFAULT_FONT_PIXELS,frontend_font_base_pixels(%rip)
    mov %rdx,%rdi
    call frontend_font_config
    test %eax,%eax
    js 1f
    call frontend_font_reload
    test %eax,%eax
    jns 2f
1:  mov %rsp,%rsi
    lea .Lr_family(%rip),%rdi
    mov $32,%ecx
    rep movsq
    mov 256(%rsp),%edx
    mov %edx,frontend_font_pixels(%rip)
    mov 260(%rsp),%edx
    mov %edx,frontend_font_base_pixels(%rip)
2:  add $264,%rsp
    ret

frontend_font_config:
    push %rbx
    push %r12
    test %rdi,%rdi
    jz 7f
    mov %rdi,%rsi
    lea .Lr_config_copy(%rip),%rdi
    xor %ecx,%ecx
101: movzbl (%rsi,%rcx),%eax
    cmp $4095,%ecx
    jae 8f
    mov %al,(%rdi,%rcx)
    inc %ecx
    test %eax,%eax
    jnz 101b
    movq $0,(%rdi,%rcx)
    movq $0,8(%rdi,%rcx)
    mov %rdi,%r12
    lea .Lr_family(%rip),%rbx
    xor %ecx,%ecx
1:  movzbl (%r12),%eax
    inc %r12
    test %eax,%eax
    jz 2f
    cmp $58,%eax
    je 3f
    cmp $255,%ecx
    jae 8f
    mov %al,(%rbx,%rcx)
    inc %ecx
    jmp 1b
2:  movb $0,(%rbx,%rcx)
    jmp 7f
3:  movb $0,(%rbx,%rcx)
4:  cmpb $0,(%r12)
    je 7f
    movl $0,.Lr_points(%rip)
    cmpl $0x657a6973,(%r12) # size
    jne 41f
    cmpb $61,4(%r12)
    jne 6f
    add $5,%r12
    movl $1,.Lr_points(%rip)
    jmp 42f
41: movabs $0x7a69736c65786970,%rax # pixelsiz
    cmp (%r12),%rax
    jne 6f
    cmpw $0x3d65,8(%r12)
    jne 6f
    add $10,%r12
42: xor %eax,%eax
    xor %ecx,%ecx
43: movzbl (%r12),%edx
    sub $48,%edx
    cmp $9,%edx
    ja 44f
    imul $10,%eax
    add %edx,%eax
    cmp $512,%eax
    ja 8f
    inc %r12
    inc %ecx
    jmp 43b
44: test %ecx,%ecx
    jz 8f
    # The renderer uses integral sizes. Keep accepting numeric fractional
    # suffixes with the existing truncation, but reject mixed tokens.
    cmpb $'.',(%r12)
    jne .Lr_size_end
    inc %r12
    mov %r12,%rcx
.Lr_fraction:
    movzbl (%r12),%edx
    sub $48,%edx
    cmp $9,%edx
    ja .Lr_fraction_end
    inc %r12
    jmp .Lr_fraction
.Lr_fraction_end:
    cmp %r12,%rcx
    je 8f
.Lr_size_end:
    cmpb $0,(%r12)
    je .Lr_size_valid
    cmpb $58,(%r12)
    jne 8f
.Lr_size_valid:
    cmpl $0,.Lr_points(%rip)
    je 45f
    shl $2,%eax
    add $1,%eax
    xor %edx,%edx
    mov $3,%ecx
    div %ecx
45: cmp $4,%eax
    jb 8f
    cmp $256,%eax
    ja 8f
    mov %eax,frontend_font_pixels(%rip)
    mov %eax,frontend_font_base_pixels(%rip)
6:  cmpb $0,(%r12)
    je 7f
    cmpb $58,(%r12)
    je 61f
    inc %r12
    jmp 6b
61: inc %r12
    jmp 4b
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r12
    pop %rbx
    ret

# Bounded directory discovery. Fonts remain ordinary external data files.
.Lr_scan_dir:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $9248,%rsp
    mov %esi,9216(%rsp)
    cmp $8,%esi
    jae 9f
    mov %rdi,%r12
    xor %r13d,%r13d
1:  cmpb $0,(%r12,%r13)
    je 2f
    inc %r13d
    cmp $768,%r13d
    jb 1b
    jmp 9f
2:  mov %r13d,9220(%rsp)
    mov $257,%eax
    mov $-100,%edi
    mov %r12,%rsi
    mov $0x90000,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    js 9f
    mov %eax,%ebx
3:  cmpl $2048,.Lr_catalog_count(%rip)
    jae 8f
    mov $217,%eax
    mov %ebx,%edi
    mov %rsp,%rsi
    mov $8192,%edx
    syscall
    test %rax,%rax
    jle 8f
    mov %eax,%r14d
    xor %r15d,%r15d
4:  cmp %r14d,%r15d
    jae 3b
    lea 19(%r15),%eax
    cmp %r14d,%eax
    jae 8f
    lea (%rsp,%r15),%rdi
    movzwl 16(%rdi),%r13d
    cmp $20,%r13d
    jb 8f
    lea (%r15,%r13),%eax
    cmp %r14d,%eax
    ja 8f
    cmpb $46,19(%rdi)
    je 7f
    lea 19(%rdi),%rsi
    mov %r13d,%ecx
    sub $19,%ecx
    xor %edx,%edx
41: cmpb $0,(%rsi,%rdx)
    je 42f
    inc %edx
    cmp %ecx,%edx
    jb 41b
    jmp 8f
42: cmp $255,%edx
    ja 7f
    mov %edx,9224(%rsp)
    mov %rsi,9232(%rsp)
    lea 8192(%rsp),%rdi
    mov %r12,%rsi
    mov 9220(%rsp),%ecx
    rep movsb
    movb $47,(%rdi)
    inc %rdi
    mov 9232(%rsp),%rsi
    mov 9224(%rsp),%ecx
    inc %ecx
    rep movsb
    mov 9224(%rsp),%eax
    cmp $4,%eax
    jb 6f
    mov 9232(%rsp),%rsi
    mov -4(%rsi,%rax),%eax
    or $0x20202000,%eax
    cmp $0x6674742e,%eax # .ttf
    je 5f
    cmp $0x66746f2e,%eax # .otf
    je 5f
    cmp $0x6374742e,%eax # .ttc
    jne 6f
5:  mov .Lr_catalog_count(%rip),%eax
    cmp $2048,%eax
    jae 8f
    mov 9220(%rsp),%ecx
    add 9224(%rsp),%ecx
    add $2,%ecx
    mov .Lr_catalog_bytes(%rip),%edx
    lea (%rdx,%rcx),%r8d
    cmp $2048*1024,%r8d
    ja 8f
    lea .Lr_catalog_offsets(%rip),%rdi
    mov %edx,(%rdi,%rax,4)
    mov %r8d,.Lr_catalog_bytes(%rip)
    lea .Lr_catalog(%rip),%rdi
    add %rdx,%rdi
    lea 8192(%rsp),%rsi
    rep movsb
    incl .Lr_catalog_count(%rip)
    jmp 7f
6:  lea (%rsp,%r15),%rdi
    movzbl 18(%rdi),%eax
    cmp $4,%eax
    je 61f
    test %eax,%eax
    jne 7f
61: lea 8192(%rsp),%rdi
    mov 9216(%rsp),%esi
    inc %esi
    call .Lr_scan_dir
7:  add %r13d,%r15d
    jmp 4b
8:  mov $3,%eax
    mov %ebx,%edi
    syscall
9:  add $9248,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lr_catalog_init:
    cmpl $0,.Lr_catalog_ready(%rip)
    jne 1f
    lea .Lr_system_fonts(%rip),%rdi
    xor %esi,%esi
    call .Lr_scan_dir
    lea .Lr_local_fonts(%rip),%rdi
    xor %esi,%esi
    call .Lr_scan_dir
    call .Lr_scan_user_fonts
    movl $1,.Lr_catalog_ready(%rip)
1:  ret

# name table family records1/16, UTF16BE or byte-string, compared case/space-free.
.Lr_family_match:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rsi,(%rsp)
    mov F_NAME(%rdi),%rbx
    mov F_NAME+8(%rdi),%r12
    cmp $6,%r12
    jb 8f
    movzwl 2(%rbx),%r13d
    rol $8,%r13w
    imul $12,%r13,%rax
    add $6,%rax
    cmp %r12,%rax
    ja 8f
    movzwl 4(%rbx),%r14d
    rol $8,%r14w
    lea 6(%rbx),%r15
1:  test %r13d,%r13d
    jz 8f
    movzwl 6(%r15),%eax
    rol $8,%ax
    cmp $1,%eax
    je 2f
    cmp $16,%eax
    jne 7f
2:  movzwl 8(%r15),%ecx
    rol $8,%cx
    movzwl 10(%r15),%edx
    rol $8,%dx
    add %r14d,%edx
    lea (%rdx,%rcx),%rax
    cmp %r12,%rax
    ja 7f
    lea (%rbx,%rdx),%rsi
    lea (%rsi,%rcx),%r8
    movzwl (%r15),%eax
    rol $8,%ax
    mov $1,%r9d
    cmp $1,%eax
    je 3f
    mov $2,%r9d
    test $1,%ecx
    jnz 7f
3:  mov (%rsp),%rdi
4:  cmp %r8,%rsi
    jae 6f
    movzbl (%rsi),%eax
    cmp $1,%r9d
    je 41f
    movzwl (%rsi),%eax
    rol $8,%ax
41: add %r9,%rsi
    cmp $32,%eax
    je 4b
    cmp $45,%eax
    je 4b
    cmp $95,%eax
    je 4b
    call .Lr_fold
    mov %eax,%edx
5:  movzbl (%rdi),%eax
    inc %rdi
    test %eax,%eax
    jz 7f
    cmp $32,%eax
    je 5b
    cmp $45,%eax
    je 5b
    cmp $95,%eax
    je 5b
    call .Lr_fold
    cmp %edx,%eax
    jne 7f
    jmp 4b
6:  cmpb $0,(%rdi)
    jne 7f
    mov $1,%eax
    jmp 9f
7:  add $12,%r15
    dec %r13d
    jmp 1b
8:  xor %eax,%eax
9:  add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_init:
    push %rbx
    push %r12
    cmpq $0,frontend_font_face(%rip)
    jne 6f
    cmpb $47,.Lr_family(%rip)
    jne 1f
    lea .Lr_family(%rip),%rdi
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    js 9f
    jmp 5f
1:  cmpb $0,.Lr_family(%rip)
    je 3f
    lea .Lr_family(%rip),%rdi
    lea .Lr_monospace(%rip),%rsi
    mov $10,%ecx
    repe cmpsb
    je 3f
    call .Lr_select_family
    test %rax,%rax
    js 3f
    jmp 5f
3:  lea .Lr_default_paths(%rip),%r12
4:  mov (%r12),%rdi
    test %rdi,%rdi
    jz 8f
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    jns 5f
    add $8,%r12
    jmp 4b
5:  mov %rax,frontend_font_face(%rip)
    mov %rax,%rdi
    mov frontend_font_pixels(%rip),%esi
    lea .Lr_metrics(%rip),%rdx
    call font_metrics
    test %rax,%rax
    js 9f
    mov .Lr_metrics(%rip),%eax
    test %eax,%eax
    jz 8f
    mov %eax,frontend_cell_width(%rip)
    mov .Lr_metrics+4(%rip),%eax
    test %eax,%eax
    jz 8f
    mov %eax,frontend_cell_height(%rip)
    mov .Lr_metrics+8(%rip),%eax
    mov %eax,frontend_ascent(%rip)
6:  movl $1,frontend_font_ready(%rip)
    mov frontend_cell_width(%rip),%edi
    mov frontend_cell_height(%rip),%esi
    call term_set_cell_metrics
    xor %eax,%eax
    jmp 9f
8:  mov $-2,%rax
9:  pop %r12
    pop %rbx
    ret

# Scalar lookup cache keeps directory scans outside steady-state rendering.
frontend_resolve:
    xor %esi,%esi
    jmp .Lr_resolve_mode
frontend_resolve_text:
    mov $1,%esi
.Lr_resolve_mode:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %edi,%r12d
    mov %esi,.Lr_plain(%rip)
    test %esi,%esi
    jnz 1002f
    call term_unicode_properties
    and $0x310,%eax
    cmp $0x210,%eax
    je 1001f
    cmp $0x1f1e6,%r12d
    jb 1002f
    cmp $0x1f1ff,%r12d
    ja 1002f
1001: mov %r12d,%edi
    call frontend_emoji_resolve
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz 9f
    test %rax,%rax
    jnz 9f
1002: mov %r12d,%eax
    and $4095,%eax
    shl $4,%eax
    lea .Lr_resolved(%rip),%r13
    add %rax,%r13
    cmp (%r13),%r12d
    jne 1f
    mov 8(%r13),%rax
    test %rax,%rax
    jz 1f
    cmpl $0,.Lr_plain(%rip)
    je 1003f
    cmpq $0,F_CBDT(%rax)
    jne 1f
    cmpq $0,F_SBIX(%rax)
    jne 1f
    cmpq $0,F_COLR(%rax)
    jne 1f
1003:
    mov 4(%r13),%edx
    jmp 9f
1:  FRONTEND_ROWS_MISS
    mov frontend_font_face(%rip),%rdi
    cmpl $0,.Lr_plain(%rip)
    je 101f
    cmpq $0,F_CBDT(%rdi)
    jne 2f
    cmpq $0,F_SBIX(%rdi)
    jne 2f
    cmpq $0,F_COLR(%rdi)
    jne 2f
101:
    mov %r12d,%esi
    call font_glyph
    test %eax,%eax
    jz 2f
    mov frontend_font_face(%rip),%r14
    jmp 7f
2:  mov %r12d,%edi
    call .Lr_cjk_resolve
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz 9f
    test %rax,%rax
    jz 20f
    mov %rax,%r14
    mov %edx,%eax
    jmp 7f
20: xor %ebx,%ebx
21: cmp .Lr_fallback_count(%rip),%ebx
    jae 3f
    lea .Lr_fallbacks(%rip),%rax
    mov (%rax,%rbx,8),%r14
    cmpl $0,.Lr_plain(%rip)
    je 211f
    cmpq $0,F_CBDT(%r14)
    jne 212f
    cmpq $0,F_SBIX(%r14)
    jne 212f
    cmpq $0,F_COLR(%r14)
    jne 212f
211:
    mov %r14,%rdi
    mov %r12d,%esi
    call font_glyph
    test %eax,%eax
    jnz 7f
212:
    inc %ebx
    jmp 21b
3:  testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lr_prefetch_unavailable
    cmpl $62,.Lr_fallback_count(%rip)
    jae 6f
    call .Lr_catalog_init
    xor %ebx,%ebx
5:  cmp .Lr_catalog_count(%rip),%ebx
    jae 6f
    lea .Lr_catalog_offsets(%rip),%rdi
    mov (%rdi,%rbx,4),%eax
    lea .Lr_catalog(%rip),%rdi
    add %rax,%rdi
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    js 51f
    mov %rax,%r14
    cmpl $0,.Lr_plain(%rip)
    je 501f
    cmpq $0,F_CBDT(%r14)
    jne 502f
    cmpq $0,F_SBIX(%r14)
    jne 502f
    cmpq $0,F_COLR(%r14)
    jne 502f
501:
    mov %r14,%rdi
    mov %r12d,%esi
    call font_glyph
    test %eax,%eax
    jnz 52f
502:
    mov %r14,%rdi
    call font_close
51: inc %ebx
    jmp 5b
52: mov .Lr_fallback_count(%rip),%edx
    lea .Lr_fallbacks(%rip),%rdi
    mov %r14,(%rdi,%rdx,8)
    incl .Lr_fallback_count(%rip)
    FRONTEND_ROWS_FONT_CHANGED
    jmp 7f
6:  xor %eax,%eax
    mov frontend_font_face(%rip),%r14
7:  testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lr_prefetch_selected
    mov %r12d,(%r13)
    mov %eax,4(%r13)
    mov %r14,8(%r13)
.Lr_prefetch_selected:
    mov %eax,%edx
    mov %r14,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lr_prefetch_unavailable:
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    xor %eax,%eax
    xor %edx,%edx
    jmp 9b

# Fill clipped rectangle: edi=x,esi=y,edx=w,ecx=h,r8d=0xRRGGBB.
.Lr_rect:
    mov .Lr_surface(%rip),%r9
    cmpl $120,.Lrd_scale(%rip)
    je .Lrd_rect_pixels
    mov %edi,.Lrd_rect(%rip)
    mov %esi,.Lrd_rect+4(%rip)
    mov %edx,.Lrd_rect+8(%rip)
    mov %ecx,.Lrd_rect+12(%rip)
    push %r8
    mov %r9,%rdi
    lea .Lrd_rect(%rip),%rsi
    call frontend_device_rect
    mov .Lr_surface(%rip),%rdi
    lea .Lrd_surface(%rip),%rsi
    call frontend_device_surface
    mov %rax,%r9
    mov .Lrd_rect(%rip),%edi
    mov .Lrd_rect+4(%rip),%esi
    mov .Lrd_rect+8(%rip),%edx
    mov .Lrd_rect+12(%rip),%ecx
    pop %r8
.Lrd_rect_pixels:
    test %edx,%edx
    jle 9f
    test %ecx,%ecx
    jle 9f
    test %edi,%edi
    jns 1f
    add %edi,%edx
    xor %edi,%edi
1:  test %esi,%esi
    jns 2f
    add %esi,%ecx
    xor %esi,%esi
2:  mov R_WIDTH(%r9),%eax
    sub %edi,%eax
    cmp %eax,%edx
    cmovg %eax,%edx
    mov R_HEIGHT(%r9),%eax
    sub %esi,%eax
    cmp %eax,%ecx
    cmovg %eax,%ecx
    test %edx,%edx
    jle 9f
    test %ecx,%ecx
    jle 9f
    FRONTEND_ROWS_RECT
    mov R_STRIDE(%r9),%r10d
    imul %r10d,%esi
    lea (%rsi,%rdi,4),%rdi
    add R_PIXELS(%r9),%rdi
    mov %ecx,%r11d
    mov %r8d,%eax
    or $0xff000000,%eax
    cmpl $255,.Lr_rect_alpha(%rip)
    je 3f
    push %rdi
    push %rdx
    push %r10
    push %r11
    mov .Lr_rect_alpha(%rip),%ecx
    call frontend_premultiply
    pop %r11
    pop %r10
    pop %rdx
    pop %rdi
3:  mov %rdi,%r9
    mov %edx,%ecx
    rep stosl
    lea (%r9,%r10),%rdi
    dec %r11d
    jnz 3b
9:  ret

# Cell colors and flags; rdi cell, esi linear index -> eax fg,edx bg,ecx attr.
.Lr_colors:
    mov 12(%rdi),%eax
    mov 16(%rdi),%edx
    movzwl 20(%rdi),%ecx
    and $0x1ff,%ecx
    test $32,%ecx
    jz 1f
    xchg %eax,%edx
1:  test $2,%ecx
    jz 2f
    and $0xfefefe,%eax
    shr $1,%eax
2:  test $64,%ecx
    jz 3f
    mov %edx,%eax
3:  cmpl $0,frontend_paint_active(%rip)
    je 4f
    push %rax
    push %rdx
    push %rcx
    push %rsi
    push %rdi
    mov frontend_search_cell@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 31f
    mov %esi,%edi
    call *%rax
31: mov %eax,%r8d
    pop %rdi
    pop %rsi
    pop %rcx
    pop %rdx
    pop %rax
    test %r8d,%r8d
    jz 32f
    mov $ZTTY_THEME_BG,%eax
    mov $0xe8c36a,%edx
32:
    cmpl $0,frontend_selection_valid(%rip)
    je 4f
    cmp frontend_selection_lo(%rip),%esi
    jb 4f
    cmp frontend_selection_hi(%rip),%esi
    ja 4f
    mov frontend_selection_fg(%rip),%eax
    mov frontend_selection_bg(%rip),%edx
4:  ret

# Alpha blend a bitmap, preserving existing graphics beneath transparent pixels.
# rdi descriptor,esi x-origin,edx baseline,ecx foreground.
.Lr_blit:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov %rdi,%rbx
    or $0xff000000,%ecx
    mov %ecx,0(%rsp)
    mov .Lr_surface(%rip),%r12
    cmpl $120,.Lrd_scale(%rip)
    je .Lrd_blit_pixels
    mov %r12,%rdi
    call frontend_device_point
    mov %eax,4(%rsp)
    mov %edx,8(%rsp)
    mov %r12,%rdi
    lea .Lrd_surface(%rip),%rsi
    call frontend_device_surface
    mov %rax,%r12
    mov 4(%rsp),%esi
    mov 8(%rsp),%edx
.Lrd_blit_pixels:
    # Caller-saved lanes are initialized after the device-scale helpers.
    pxor %xmm4,%xmm4
    pcmpeqw %xmm5,%xmm5
    psrlw $15,%xmm5
    psllw $7,%xmm5 # 128 for exact divide-by-255 rounding.
    pcmpeqw %xmm6,%xmm6
    psrlw $8,%xmm6 # 255 in each unsigned word.
    add 20(%rbx),%esi
    sub 24(%rbx),%edx
    mov %esi,4(%rsp)
    mov %edx,8(%rsp)
    movl $0,12(%rsp)
    FRONTEND_ROWS_BITMAP %esi,%edx,8(%rbx),12(%rbx),%r12
    mov (%rbx),%r13
    xor %r14d,%r14d
1:  cmp 12(%rbx),%r14d
    jae 9f
    mov 8(%rsp),%eax
    add %r14d,%eax
    js 7f
    cmp R_HEIGHT(%r12),%eax
    jae 7f
    imul R_STRIDE(%r12),%eax
    mov R_PIXELS(%r12),%r15
    add %rax,%r15
    xor %r10d,%r10d
2:  cmp 8(%rbx),%r10d
    jae 7f
    mov 4(%rsp),%eax
    add %r10d,%eax
    js 6f
    cmp R_WIDTH(%r12),%eax
    jae 6f
    lea (%r15,%rax,4),%rdi
    cmpl $1,32(%rbx)
    je 201f
    movzbl (%r13,%r10),%r8d
    mov 0(%rsp),%r9d
    jmp 202f
201: mov (%r13,%r10,4),%r9d
    mov %r9d,%r8d
    shr $24,%r8d
202: test %r8d,%r8d
    jz 6f
    cmp $255,%r8d
    je 5f
    mov (%rdi),%r11d
    jmp .Lr_blend
5:
.Lr_blit_store:
    mov %r9d,(%rdi)
6:  inc %r10d
    jmp 2b
7:  mov 16(%rbx),%eax
    add %rax,%r13
    incl 12(%rsp)
    mov 12(%rsp),%r14d
    jmp 1b
9:  add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Keep transparent/opaque scanlines in a compact pixel loop.
.Lr_blend:
    # Blend all four channels in parallel; keep malformed premultiplied
    # inputs on the scalar path, preserving its wider intermediate/OR behavior.
    movd %r9d,%xmm0
    movd %r11d,%xmm1
    punpcklbw %xmm4,%xmm0
    punpcklbw %xmm4,%xmm1
    movd %r8d,%xmm2
    pshuflw $0,%xmm2,%xmm2
    cmpl $1,32(%rbx)
    jne .Lr_blend_gray
    movdqa %xmm0,%xmm3
    psubusw %xmm2,%xmm3
    movq %xmm3,%rax
    test %rax,%rax
    jnz .Lr_blend_scalar
    pmullw %xmm6,%xmm0
    jmp .Lr_blend_channels
.Lr_blend_gray:
    pmullw %xmm2,%xmm0
.Lr_blend_channels:
    movdqa %xmm6,%xmm3
    psubw %xmm2,%xmm3
    pmullw %xmm3,%xmm1
    paddw %xmm1,%xmm0
    paddw %xmm5,%xmm0
    movdqa %xmm0,%xmm1
    psrlw $8,%xmm1
    paddw %xmm1,%xmm0
    psrlw $8,%xmm0
    packuswb %xmm4,%xmm0
    movd %xmm0,%r9d
    jmp .Lr_blit_store
.Lr_blend_scalar:
    xor %esi,%esi
    xor %ecx,%ecx
3:  mov %r9d,%eax
    and $255,%eax
    cmpl $1,32(%rbx)
    jne 301f
    imul $255,%eax,%eax
    jmp 302f
301: imul %r8d,%eax
302: mov %r11d,%edx
    and $255,%edx
    mov $255,%r14d
    sub %r8d,%r14d
    imul %r14d,%edx
    add %edx,%eax
    add $128,%eax
    mov %eax,%edx
    shr $8,%edx
    add %edx,%eax
    shr $8,%eax
    shl %cl,%eax
    or %eax,%esi
    shr $8,%r9d
    shr $8,%r11d
    add $8,%ecx
    cmp $32,%ecx
    jb 3b
    mov %esi,%r9d
    jmp .Lr_blit_store

# Decode a validated terminal cluster to scalars, drawing each base/mark. GSUB/
# GPOS shaping supplies positioned runs through this same bitmap path.
.Lr_cluster:
    jmp .Lrs_cluster
.Lr_cluster_fallback:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    movl $0,.Lr_draw_mode(%rip)
    cmpl $0x10eeee,(%rbx)
    je 9f
    lea .Lr_cluster_bytes(%rip),%rsi
    mov $256,%edx
    call term_cell_utf8
    test %rax,%rax
    jle 9f
    lea .Lr_cluster_bytes(%rip),%r12
    lea (%r12,%rax),%r13
.Lr_decode:
1:  cmp %r13,%r12
    jae 9f
    movzbl (%r12),%eax
    inc %r12
    cmp $128,%eax
    jb 4f
    mov $1,%ecx
    mov %eax,%edx
    and $31,%eax
    cmp $224,%edx
    jb 2f
    and $15,%eax
    inc %ecx
    cmp $240,%edx
    jb 2f
    and $7,%eax
    inc %ecx
2:  lea (%r12,%rcx),%rdx
    cmp %r13,%rdx
    ja 9f
3:  shl $6,%eax
    movzbl (%r12),%edx
    inc %r12
    and $63,%edx
    or %edx,%eax
    loop 3b
4:  cmp $32,%eax
    jne 41f
    cmpl $0,.Lr_draw_mode(%rip)
    je 1b
    mov frontend_cell_width(%rip),%eax
    add %eax,.Lr_draw_x(%rip)
    jmp 1b
41:
    cmp $0x200d,%eax
    je 1b
    cmp $0xfe00,%eax
    jb 5f
    cmp $0xfe0f,%eax
    jbe 1b
5:  mov %eax,%edi
    call frontend_resolve
    mov %rax,%rdi
    mov %edx,%esi
    mov frontend_font_pixels(%rip),%edx
    mov .Lr_draw_attr(%rip),%ecx
    mov .Lr_draw_fg(%rip),%r8d
    call frontend_raster_color
    test %rax,%rax
    jns .Lrows_fallback_raster_ok
    FRONTEND_ROWS_ERROR
    jmp 1b
.Lrows_fallback_raster_ok:
    mov %rax,%rdi
    mov 28(%rax),%eax
    imul frontend_font_pixels(%rip),%eax
    xor %edx,%edx
    divl frontend_raster_pixels(%rip)
    mov %eax,.Lr_advance(%rip)
    mov .Lr_draw_x(%rip),%esi
    mov .Lr_draw_y(%rip),%edx
    add frontend_ascent(%rip),%edx
    mov .Lr_draw_fg(%rip),%ecx
    call .Lr_blit
    cmpl $0,.Lr_draw_mode(%rip)
    je 1b
    mov .Lr_advance(%rip),%eax
    add %eax,.Lr_draw_x(%rip)
    jmp 1b
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lr_span: # rdi bytes,esi length; uses draw position/color/style globals
    jmp .Lrs_span
.Lr_span_fallback:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    movl $1,.Lr_draw_mode(%rip)
    jmp .Lr_decode

 .weak frontend_ui_paint,frontend_search_prepare,frontend_search_cell,frontend_scene_paint
frontend_paint:
    push %rbx
    mov %rdi,%rbx
    mov R_WIDTH(%rdi),%eax
    mov %eax,frontend_surface_width(%rip)
    mov R_HEIGHT(%rdi),%eax
    mov %eax,frontend_surface_height(%rip)
    mov frontend_paint_hook(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
    jmp 2f
1:  call frontend_paint_model
2:  test %rax,%rax
    js 3f
    mov frontend_ui_paint@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 3f
    mov %rbx,%rdi
    call *%rax
3:  pop %rbx
    ret

frontend_paint_model:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,.Lr_surface(%rip)
    mov %rdi,%r15
    call frontend_rows_begin
    mov %r15,%rdi
    mov frontend_search_prepare@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 100f
    call *%rax
100:
    mov R_WIDTH(%r15),%edx
    mov R_HEIGHT(%r15),%ecx
    xor %edi,%edi
    xor %esi,%esi
    mov frontend_background(%rip),%r8d
    mov frontend_opacity(%rip),%eax
    mov %eax,.Lr_rect_alpha(%rip)
    call .Lr_rect
    movl $255,.Lr_rect_alpha(%rip)
    mov %r15,%rdi
    mov $-2,%esi
    call gfx_paint
    movl $0,.Lr_phase(%rip)
.Lr_rows:
    xor %r12d,%r12d
1:  cmp term_rows(%rip),%r12d
    jae 6f
    mov %r12d,%edi
    call term_view_row
    mov %rax,%rbx
    cmpl $0,.Lr_phase(%rip)
    je 1001f
    mov %rbx,%rdi
    mov %r12d,%esi
    call .Lrs_row
    jmp 5f
1001:
    xor %r13d,%r13d
2:  cmp term_cols(%rip),%r13d
    jae 5f
    movzbl 22(%rbx),%r14d
    test %r14d,%r14d
    jz 4f
    cmp $2,%r14d
    jbe 21f
    mov $1,%r14d
21: mov %r12d,%esi
    imul term_cols(%rip),%esi
    add %r13d,%esi
    mov %rbx,%rdi
    call .Lr_colors
    mov %eax,.Lr_draw_fg(%rip)
    mov %edx,.Lr_draw_bg(%rip)
    mov %ecx,.Lr_draw_attr(%rip)
    mov %r13d,%eax
    imul R_CELL_W(%r15),%eax
    add R_PAD_X(%r15),%eax
    mov %eax,.Lr_draw_x(%rip)
    mov %r12d,%eax
    imul R_CELL_H(%r15),%eax
    add R_PAD_Y(%r15),%eax
    mov %eax,.Lr_draw_y(%rip)
    cmpl $0,.Lr_phase(%rip)
    jne 3f
    # Only a provenance-tagged default background remains transparent. An
    # explicit RGB matching the theme still paints an opaque rectangle.
    # SGR7 uses the foreground as its background. Its default source code is
    # also 1, but it must paint the exchanged foreground color opaquely.
    testl $32,.Lr_draw_attr(%rip)
    jnz 212f
    mov %rbx,%rdi
    call term_cell_color_sources
    xor %edx,%edx
    mov $18,%ecx
    div %ecx
    cmp $1,%edx
    jne 212f
    cmpl $0,frontend_paint_active(%rip)
    je 4f
    mov frontend_search_cell@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 213f
    mov %r12d,%edi
    imul term_cols(%rip),%edi
    add %r13d,%edi
    call *%rax
    test %eax,%eax
    jnz 212f
213:
    cmpl $0,frontend_selection_valid(%rip)
    je 4f
    mov %r12d,%eax
    imul term_cols(%rip),%eax
    add %r13d,%eax
    cmp frontend_selection_lo(%rip),%eax
    jb 4f
    cmp frontend_selection_hi(%rip),%eax
    ja 4f
212: mov .Lr_draw_bg(%rip),%edx
    mov %edx,%r8d
    mov .Lr_draw_x(%rip),%edi
    mov .Lr_draw_y(%rip),%esi
    mov R_CELL_W(%r15),%edx
    imul %r14d,%edx
    mov R_CELL_H(%r15),%ecx
    call .Lr_rect
    jmp 4f
3:  mov %rbx,%rdi
    call .Lr_cluster
    testl $8,.Lr_draw_attr(%rip)
    jz 31f
    mov .Lr_draw_x(%rip),%edi
    mov .Lr_draw_y(%rip),%esi
    add frontend_ascent(%rip),%esi
    inc %esi
    mov R_CELL_W(%r15),%edx
    imul %r14d,%edx
    mov $1,%ecx
    mov .Lr_draw_fg(%rip),%r8d
    call .Lr_rect
31: testl $128,.Lr_draw_attr(%rip)
    jz 4f
    mov .Lr_draw_x(%rip),%edi
    mov R_CELL_H(%r15),%esi
    shr $1,%esi
    add .Lr_draw_y(%rip),%esi
    mov R_CELL_W(%r15),%edx
    imul %r14d,%edx
    mov $1,%ecx
    mov .Lr_draw_fg(%rip),%r8d
    call .Lr_rect
4:  add $24,%rbx
    inc %r13d
    jmp 2b
5:  inc %r12d
    jmp 1b
6:  cmpl $0,.Lr_phase(%rip)
    jne 7f
    mov %r15,%rdi
    mov $-1,%esi
    call gfx_paint
    movl $1,.Lr_phase(%rip)
    jmp .Lr_rows
7:  call .Lrl_paint
    call frontend_rows_end
    mov %r15,%rdi
    xor %esi,%esi
    call gfx_paint
    call frontend_rows_cursor
    cmpl $0,frontend_paint_active(%rip)
    je 91f
    cmpl $0,frontend_blink_visible(%rip)
    je 9f
    cmpl $0,term_cursor_visible(%rip)
    je 9f
    cmpl $0,term_view_offset(%rip)
    jne 9f
    mov term_cursor_x(%rip),%edi
    imul R_CELL_W(%r15),%edi
    add R_PAD_X(%r15),%edi
    mov term_cursor_y(%rip),%esi
    imul R_CELL_H(%r15),%esi
    add R_PAD_Y(%r15),%esi
    mov R_CELL_W(%r15),%edx
    mov R_CELL_H(%r15),%ecx
    mov R_WIDTH(%r15),%eax
    sub %edi,%eax
    cmp %eax,%edx
    cmovg %eax,%edx
    mov R_HEIGHT(%r15),%eax
    sub %esi,%eax
    cmp %eax,%ecx
    cmovg %eax,%ecx
    test %edx,%edx
    jle 9f
    test %ecx,%ecx
    jle 9f
    mov term_cursor_shape(%rip),%eax
    test %eax,%eax
    jnz 701f
    mov frontend_cursor_shape(%rip),%eax
701: cmp $3,%eax
    jne 71f
    mov $2,%edx
    jmp 72f
71: cmp $2,%eax
    jne 73f
    add %ecx,%esi
    sub $2,%esi
    mov $2,%ecx
72: mov frontend_cursor_color(%rip),%r8d
    call .Lr_rect
    jmp 9f
73: # An opaque configured block keeps premultiplied pixels valid. Repaint its
    # complete cluster in the default background color for a readable caret.
    mov %edi,.Lr_draw_x(%rip)
    mov %esi,.Lr_draw_y(%rip)
    mov frontend_cursor_color(%rip),%r8d
    call .Lr_rect
    mov term_cursor_y(%rip),%edi
    call term_view_row
    mov term_cursor_x(%rip),%edx
    imul $24,%rdx,%rdx
    lea (%rax,%rdx),%rdi
    mov frontend_background(%rip),%eax
    mov %eax,.Lr_draw_fg(%rip)
    movzwl 20(%rdi),%eax
    and $0x1ff,%eax
    mov %eax,.Lr_draw_attr(%rip)
    call .Lr_cluster
9:  call frontend_rows_end
    mov frontend_ui_mode@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 90f
    cmpl $0,(%rax)
    jne 91f
90: cmpl $0,frontend_preedit_len(%rip)
    je 91f
    cmpl $0,term_view_offset(%rip)
    jne 91f
    # Shape first so the composition background only covers the preedit.
    lea frontend_preedit(%rip),%rdi
    mov frontend_preedit_len(%rip),%esi
    call frontend_measure_text
    mov %eax,%edx
    mov term_cursor_x(%rip),%edi
    imul R_CELL_W(%r15),%edi
    add R_PAD_X(%r15),%edi
    mov %edi,.Lr_draw_x(%rip)
    mov term_cursor_y(%rip),%esi
    imul R_CELL_H(%r15),%esi
    add R_PAD_Y(%r15),%esi
    mov %esi,.Lr_draw_y(%rip)
    mov R_CELL_H(%r15),%ecx
    mov $ZTTY_THEME_BUTTON,%r8d
    call .Lr_rect
    mov frontend_foreground(%rip),%eax
    mov %eax,.Lr_draw_fg(%rip)
    movl $0,.Lr_draw_attr(%rip)
    mov .Lr_draw_x(%rip),%ebx
    lea frontend_preedit(%rip),%rdi
    mov frontend_preedit_len(%rip),%esi
    call .Lr_span
    mov %ebx,%edi
    mov .Lr_draw_y(%rip),%esi
    add frontend_ascent(%rip),%esi
    inc %esi
    mov .Lr_draw_x(%rip),%edx
    sub %ebx,%edx
    mov $1,%ecx
    mov frontend_foreground(%rip),%r8d
    call .Lr_rect
91: mov frontend_scene_paint@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 92f
    mov %r15,%rdi
    call *%rax
92: lea term_dirty(%rip),%rdi
    mov $256,%ecx
    xor %eax,%eax
    rep stosb
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lr_system_fonts: .asciz "/usr/share/fonts"
.Lr_local_fonts: .asciz "/usr/local/share/fonts"
.Lr_monospace: .asciz "monospace"
.Lr_dejavu: .asciz "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
.Lr_dejavu_ttf: .asciz "/usr/share/fonts/TTF/DejaVuSansMono.ttf"
.Lr_noto: .asciz "/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf"
.Lr_noto_ttf: .asciz "/usr/share/fonts/noto/NotoSansMono-Regular.ttf"
.Lr_liberation: .asciz "/usr/share/fonts/truetype/liberation2/LiberationMono-Regular.ttf"
.Lr_liberation_ttf: .asciz "/usr/share/fonts/liberation/LiberationMono-Regular.ttf"
.balign 8
.Lr_default_paths: .quad .Lr_dejavu,.Lr_dejavu_ttf,.Lr_noto,.Lr_noto_ttf,.Lr_liberation,.Lr_liberation_ttf,0
.section .data
.globl frontend_font_pixels,frontend_font_face,frontend_cell_width,frontend_cell_height
.globl frontend_font_base_pixels
.weak frontend_ui_mode
.globl frontend_ascent,frontend_foreground,frontend_background,frontend_padding
.globl frontend_selection_valid,frontend_selection_lo,frontend_selection_hi
frontend_font_pixels: .long R_DEFAULT_FONT_PIXELS
frontend_font_base_pixels: .long R_DEFAULT_FONT_PIXELS
frontend_cell_width: .long 9
frontend_cell_height: .long 18
frontend_ascent: .long 14
frontend_foreground: .long ZTTY_THEME_FG
frontend_background: .long ZTTY_THEME_BG
frontend_padding: .long 12
frontend_selection_valid: .long 0
frontend_selection_lo: .long 0
frontend_selection_hi: .long 0
.balign 8
frontend_font_face: .quad 0
.globl frontend_paint_hook,frontend_surface_width,frontend_surface_height,frontend_paint_active
frontend_paint_hook: .quad 0
frontend_surface_width: .long 0
frontend_surface_height: .long 0
frontend_paint_active: .long 1
.section .bss
.balign 16
# Configuration parsing retains only family/pixel values before returning.
# It cannot overlap shaping; keep the old reservation to preserve other offsets.
.set .Lr_config_copy,.Lrs_uncached
.pushsection .data.hot_zero,"aw",@progbits
.balign 16
FRONTEND_ROWS_STORAGE
.popsection
# URL ownership is frontend-only. Reuse the old configuration reservation
# instead of growing the broker/worker hot BSS across a page boundary.
.Lrl_rows: .skip 32
.skip 4080 # Keep every following raster offset unchanged.
.Lr_family: .skip 256
.Lr_points: .skip 4
.Lr_catalog_ready: .skip 4
.Lr_catalog_count: .skip 4
.Lr_catalog_bytes: .skip 4
.Lr_fallback_count: .skip 4
.Lr_cjk_tried: .skip 4
.Lr_plain: .skip 4
.Lr_metrics: .skip 16
.Lr_phase: .skip 4
.Lr_draw_x: .skip 4
.Lr_draw_y: .skip 4
.Lr_draw_fg: .skip 4
.Lr_draw_bg: .skip 4
.Lr_draw_attr: .skip 4
.Lr_draw_mode: .skip 4
.Lr_advance: .skip 4
.globl frontend_preedit,frontend_preedit_len,frontend_preedit_begin,frontend_preedit_end
frontend_preedit_len: .skip 4
frontend_preedit_begin: .skip 4
frontend_preedit_end: .skip 4
frontend_preedit: .skip 4096
.balign 8
.Lr_surface: .skip 8
.Lr_fallbacks: .skip 64*8
.Lr_resolved: .skip 4096*16
# Paths keep discovery order; only their packed bytes become resident.
.Lr_catalog_offsets: .skip 2048*4
.Lr_catalog: .skip 2048*1024
.Lr_cluster_bytes: .skip 256
.section .note.GNU-stack,"",@progbits

.include "frontend_damage.inc"
.include "raster_services.inc"
.include "font_select.inc"
.include "font_fallback.inc"

.section .text
.globl frontend_draw_rect,frontend_draw_text
# draw_rect(surface,x,y,w,h,RGB), clipped to the supplied surface rectangle.
frontend_draw_rect:
    mov %rdi,.Lr_surface(%rip)
    mov %esi,%edi
    mov %edx,%esi
    mov %ecx,%edx
    mov %r8d,%ecx
    mov %r9d,%r8d
    movl $255,.Lr_rect_alpha(%rip)
    jmp .Lr_rect
# draw_text(surface,x,y,UTF8,len,RGB); y is top, baseline follows font ascent.
frontend_draw_text:
    mov %rdi,.Lr_surface(%rip)
    mov %esi,.Lr_draw_x(%rip)
    mov %edx,.Lr_draw_y(%rip)
    mov %r9d,.Lr_draw_fg(%rip)
    movl $0,.Lr_draw_attr(%rip)
    mov %rcx,%rdi
    mov %r8d,%esi
    jmp .Lr_span

.include "raster_shaping.inc"

.section .data
.balign 8
.globl frontend_wake_hook
frontend_wake_hook: .quad 0

.include "raster_scale.inc"

.section .text
.globl frontend_trim_scratch
.hidden frontend_trim_scratch
# Between complete paints only. These row maps and aliased work buffers never
# own a cached glyph or shape result; all returned shape records are in arena.
frontend_trim_scratch:
    sub $8,%rsp
    lea .Lrs_run_text(%rip),%rdi
    lea .Lrs_next+16384*2(%rip),%rsi
    call .Lr_trim_pages
    lea .Lrs_uncached(%rip),%rdi
    lea .Lrs_uncached+16384*24(%rip),%rsi
    call .Lr_trim_pages
    call font_shape_trim_scratch
    call font_trim_scratch
    add $8,%rsp
    xor %eax,%eax
    ret
.Lr_trim_pages: # rdi inclusive start, rsi exclusive end; only owned full pages
    add $4095,%rdi
    and $-4096,%rdi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx # MADV_DONTNEED; a failure only misses a memory saving.
    mov $28,%eax
    syscall
1:  xor %eax,%eax
    ret

FRONTEND_ROWS_IMPLEMENTATION
.include "frontend_prefetch.inc"

.include "frontend_links.inc"
