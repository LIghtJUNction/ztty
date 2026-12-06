# Bounded Unicode variation lookup and embedded color-glyph decoding.
# Included by font.s; all table offsets are checked against the owning span.
.section .text
.globl font_glyph_variant
.Lb_u24:
    movzbl (%rdi),%eax
    shl $16,%eax
    movzbl 1(%rdi),%edx
    shl $8,%edx
    or %edx,%eax
    movzbl 2(%rdi),%edx
    or %edx,%eax
    ret
font_glyph_variant:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    cmp $0x10ffff,%esi
    ja .Lb_uvs_zero
    mov F_CMAP14(%rbx),%r15
    test %r15,%r15
    jz .Lb_uvs_zero
    mov F_CMAP14_END(%rbx),%r14
    lea 6(%r15),%rdi
    call .Lf_u32
    cmp $512,%eax
    ja .Lb_uvs_zero
    mov %eax,%r8d
    imul $11,%rax,%rax
    lea 10(%r15,%rax),%rax
    cmp %r14,%rax
    ja .Lb_uvs_zero
    lea 10(%r15),%r9
1:  test %r8d,%r8d
    jz .Lb_uvs_zero
    mov %r9,%rdi
    call .Lb_u24
    cmp %r13d,%eax
    je 2f
    add $11,%r9
    dec %r8d
    jmp 1b
2:  lea 7(%r9),%rdi
    call .Lf_u32
    test %eax,%eax
    jz 5f
    lea (%r15,%rax),%r10
    lea 4(%r10),%rax
    cmp %r14,%rax
    ja .Lb_uvs_zero
    mov %r10,%rdi
    call .Lf_u32
    mov %eax,%r11d
    lea (%rax,%rax,4),%rax
    lea 4(%r10,%rax),%rax
    cmp %r14,%rax
    ja .Lb_uvs_zero
    xor %r8d,%r8d
3:  cmp %r11d,%r8d
    jae 5f
    lea (%r8,%r11),%ecx
    shr $1,%ecx
    lea (%rcx,%rcx,4),%rax
    lea 4(%r10,%rax),%rdi
    call .Lb_u24
    cmp %eax,%r12d
    jb 31f
    ja 32f
    add $3,%rdi
    call .Lf_u16
    cmp F_GLYPHS(%rbx),%eax
    jae .Lb_uvs_zero
    jmp .Lb_uvs_done
31: mov %ecx,%r11d
    jmp 3b
32: lea 1(%rcx),%r8d
    jmp 3b
5:  lea 3(%r9),%rdi
    call .Lf_u32
    test %eax,%eax
    jz .Lb_uvs_zero
    lea (%r15,%rax),%r10
    lea 4(%r10),%rax
    cmp %r14,%rax
    ja .Lb_uvs_zero
    mov %r10,%rdi
    call .Lf_u32
    mov %eax,%r11d
    lea 4(%r10,%rax,4),%rax
    cmp %r14,%rax
    ja .Lb_uvs_zero
    xor %r8d,%r8d
6:  cmp %r11d,%r8d
    jae .Lb_uvs_zero
    lea (%r8,%r11),%ecx
    shr $1,%ecx
    lea 4(%r10,%rcx,4),%rdi
    call .Lb_u24
    cmp %eax,%r12d
    jb 61f
    movzbl 3(%rdi),%edx
    add %edx,%eax
    cmp %eax,%r12d
    ja 62f
    mov %rbx,%rdi
    mov %r12d,%esi
    call font_glyph
    jmp .Lb_uvs_done
61: mov %ecx,%r11d
    jmp 6b
62: lea 1(%rcx),%r8d
    jmp 6b
.Lb_uvs_zero:
    xor %eax,%eax
.Lb_uvs_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# rbx face,r12d gid,r13d pixels,r14d style inherited from font_raster.
# Color bitmaps never receive synthetic bold or italic transformations.
.Lb_color_raster:
    mov F_CBLC(%rbx),%rax
    or F_SBIX(%rbx),%rax
    or F_COLR(%rbx),%rax
    jz .Lb_missing
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    movl $0,.Lb_cache_color(%rip)
    cmpq $0,F_COLR(%rbx)
    je 1001f
    mov .Lb_foreground(%rip),%eax
    mov %eax,.Lb_cache_color(%rip)
1001: lea .Lb_cache(%rip),%r15
    mov .Lb_cache_count(%rip),%ecx
1:  test %ecx,%ecx
    jz 2f
    cmp (%r15),%rbx
    jne 11f
    cmp 8(%r15),%r12d
    jne 11f
    cmp 12(%r15),%r13d
    jne 11f
    mov .Lb_cache_color(%rip),%eax
    cmp 16(%r15),%eax
    je .Lb_cached
11: add $64,%r15
    dec %ecx
    jmp 1b
2:  mov %rbx,.Lb_face(%rip)
    mov %r12d,.Lb_gid(%rip)
    mov %r13d,.Lb_pixels(%rip)
    movq $0,.Lb_png(%rip)
    call .Lb_cbdt
    cmp $-2,%rax
    jne 3f
    call .Lb_sbix
3:  cmp $-2,%rax
    jne 31f
    call .Lb_colr
    jmp .Lb_color_done
31: test %rax,%rax
    js .Lb_color_done
    call .Lb_decode
    test %rax,%rax
    js .Lb_color_done
    call .Lb_resample
    test %rax,%rax
    js .Lb_free_error
    mov %rax,%r15
    mov .Lb_decoded(%rip),%rdi
    mov .Lb_decoded+8(%rip),%rsi
    mov $11,%eax
    syscall
    mov %r15,%rax
    jmp .Lb_color_done
.Lb_free_error:
    mov %rax,%r15
    mov .Lb_decoded(%rip),%rdi
    mov .Lb_decoded+8(%rip),%rsi
    mov $11,%eax
    syscall
    mov %r15,%rax
    jmp .Lb_color_done
.Lb_cached:
    lea 24(%r15),%rax
.Lb_color_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lb_missing:
    mov $-2,%rax
    ret
.Lb_invalid:
    mov $-22,%rax
    ret

# Select the nearest strike at or above the requested pixels, otherwise largest.
.Lb_cbdt:
    mov F_CBLC(%rbx),%r8
    test %r8,%r8
    jz .Lb_missing
    mov F_CBLC+8(%rbx),%r9
    cmp $8,%r9
    jb .Lb_invalid
    cmpl $0x00000300,(%r8)
    jne .Lb_invalid
    lea 4(%r8),%rdi
    call .Lf_u32
    test %eax,%eax
    jz .Lb_missing
    cmp $256,%eax
    ja .Lb_invalid
    mov %eax,%r10d
    imul $48,%rax,%rax
    add $8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    movq $0,.Lb_strike(%rip)
    movl $0x7fffffff,.Lb_score(%rip)
    lea 8(%r8),%r11
1:  lea 40(%r11),%rdi
    call .Lf_u16
    cmp %eax,%r12d
    jb 3f
    lea 42(%r11),%rdi
    call .Lf_u16
    cmp %eax,%r12d
    ja 3f
    movzbl 45(%r11),%eax
    test %eax,%eax
    jz 3f
    mov %eax,%edx
    sub %r13d,%eax
    jns 2f
    neg %eax
    add $65536,%eax
2:  cmp .Lb_score(%rip),%eax
    jae 3f
    mov %eax,.Lb_score(%rip)
    mov %r11,.Lb_strike(%rip)
    mov %edx,.Lb_ppem(%rip)
3:  add $48,%r11
    dec %r10d
    jnz 1b
    mov .Lb_strike(%rip),%r11
    test %r11,%r11
    jz .Lb_missing
    mov %r11,%rdi
    call .Lf_u32
    mov %eax,.Lb_list_offset(%rip)
    mov %eax,%r10d
    lea 8(%r11),%rdi
    call .Lf_u32
    cmp $65536,%eax
    ja .Lb_invalid
    mov %eax,%r11d
    lea (%r10,%rax,8),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    add %r8,%r10
4:  test %r11d,%r11d
    jz .Lb_missing
    mov %r10,%rdi
    call .Lf_u16
    mov %eax,.Lb_first(%rip)
    cmp %eax,%r12d
    jb 5f
    lea 2(%r10),%rdi
    call .Lf_u16
    mov %eax,.Lb_last(%rip)
    cmp %eax,%r12d
    jbe 6f
5:  add $8,%r10
    dec %r11d
    jmp 4b
6:  lea 4(%r10),%rdi
    call .Lf_u32
    add .Lb_list_offset(%rip),%eax
    jc .Lb_invalid
    mov %eax,%r10d
    lea 8(%rax),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    add %r8,%r10
    mov %r10,%rdi
    call .Lf_u16
    mov %eax,.Lb_index_format(%rip)
    lea 2(%r10),%rdi
    call .Lf_u16
    mov %eax,.Lb_image_format(%rip)
    lea 4(%r10),%rdi
    call .Lf_u32
    mov %eax,.Lb_image_base(%rip)
    mov .Lb_index_format(%rip),%eax
    cmp $1,%eax
    je .Lb_index_long
    cmp $3,%eax
    je .Lb_index_short
    cmp $2,%eax
    je .Lb_index_fixed
    cmp $4,%eax
    je .Lb_index_sparse
    cmp $5,%eax
    je .Lb_index_fixed_sparse
    jmp .Lb_invalid
.Lb_index_long:
    mov .Lb_last(%rip),%eax
    sub .Lb_first(%rip),%eax
    lea 16(%r10,%rax,4),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %r12d,%eax
    sub .Lb_first(%rip),%eax
    lea 8(%r10,%rax,4),%rdi
    call .Lf_u32
    mov %eax,.Lb_image_start(%rip)
    add $4,%rdi
    call .Lf_u32
    jmp .Lb_cbdt_span
.Lb_index_short:
    mov .Lb_last(%rip),%eax
    sub .Lb_first(%rip),%eax
    lea 12(%r10,%rax,2),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %r12d,%eax
    sub .Lb_first(%rip),%eax
    lea 8(%r10,%rax,2),%rdi
    call .Lf_u16
    mov %eax,.Lb_image_start(%rip)
    add $2,%rdi
    call .Lf_u16
    jmp .Lb_cbdt_span
.Lb_index_fixed:
    lea 20(%r10),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    lea 8(%r10),%rdi
    call .Lf_u32
    mov %eax,.Lb_image_size(%rip)
    lea 12(%r10),%rax
    mov %rax,.Lb_metrics(%rip)
    mov %r12d,%eax
    sub .Lb_first(%rip),%eax
    mov .Lb_image_size(%rip),%edx
    imul %rdx,%rax
    mov %rax,%rdx
    shr $32,%rdx
    jnz .Lb_invalid
    mov %eax,.Lb_image_start(%rip)
    add .Lb_image_size(%rip),%eax
    jc .Lb_invalid
    jmp .Lb_cbdt_span
.Lb_index_sparse:
    lea 12(%r10),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    lea 8(%r10),%rdi
    call .Lf_u32
    cmp $65536,%eax
    ja .Lb_invalid
    mov %eax,%r11d
    lea 16(%r10,%rax,4),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    lea 12(%r10),%rdi
1:  test %r11d,%r11d
    jz .Lb_missing
    call .Lf_u16
    cmp %r12d,%eax
    je 2f
    add $4,%rdi
    dec %r11d
    jmp 1b
2:  add $2,%rdi
    call .Lf_u16
    mov %eax,.Lb_image_start(%rip)
    add $4,%rdi
    call .Lf_u16
    jmp .Lb_cbdt_span
.Lb_index_fixed_sparse:
    lea 24(%r10),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    lea 8(%r10),%rdi
    call .Lf_u32
    mov %eax,.Lb_image_size(%rip)
    lea 12(%r10),%rax
    mov %rax,.Lb_metrics(%rip)
    lea 20(%r10),%rdi
    call .Lf_u32
    cmp $65536,%eax
    ja .Lb_invalid
    mov %eax,%r11d
    lea 24(%r10,%rax,2),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    xor %ecx,%ecx
1:  cmp %r11d,%ecx
    jae .Lb_missing
    lea 24(%r10,%rcx,2),%rdi
    call .Lf_u16
    cmp %r12d,%eax
    je 2f
    inc %ecx
    jmp 1b
2:  mov %ecx,%eax
    mov .Lb_image_size(%rip),%edx
    imul %rdx,%rax
    mov %eax,.Lb_image_start(%rip)
    shr $32,%rax
    jnz .Lb_invalid
    mov .Lb_image_start(%rip),%eax
    add .Lb_image_size(%rip),%eax
    jc .Lb_invalid
.Lb_cbdt_span:
    mov .Lb_image_start(%rip),%edx
    cmp %edx,%eax
    jb .Lb_invalid
    je .Lb_missing
    mov .Lb_image_base(%rip),%ecx
    add %rcx,%rax
    cmp F_CBDT+8(%rbx),%rax
    ja .Lb_invalid
    add %rcx,%rdx
    add F_CBDT(%rbx),%rdx
    add F_CBDT(%rbx),%rax
    mov %rax,%r9
    mov .Lb_image_format(%rip),%eax
    cmp $17,%eax
    je 1f
    cmp $18,%eax
    je 2f
    cmp $19,%eax
    jne .Lb_invalid
    mov .Lb_index_format(%rip),%eax
    cmp $2,%eax
    je 3f
    cmp $5,%eax
    jne .Lb_invalid
    jmp 3f
1:  lea 9(%rdx),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %rdx,.Lb_metrics(%rip)
    add $5,%rdx
    jmp 3f
2:  lea 12(%rdx),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %rdx,.Lb_metrics(%rip)
    add $8,%rdx
3:  lea 4(%rdx),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %rdx,%rdi
    call .Lf_u32
    lea 4(%rdx,%rax),%rcx
    cmp %r9,%rcx
    ja .Lb_invalid
    mov %eax,.Lb_png_length(%rip)
    lea 4(%rdx),%rax
    mov %rax,.Lb_png(%rip)
    mov .Lb_metrics(%rip),%rdi
    movsbl 2(%rdi),%eax
    mov %eax,.Lb_left(%rip)
    movsbl 3(%rdi),%eax
    mov %eax,.Lb_top(%rip)
    movl $0,.Lb_sbix_mode(%rip)
    xor %eax,%eax
    ret

.Lb_sbix:
    mov F_SBIX(%rbx),%r8
    test %r8,%r8
    jz .Lb_missing
    mov F_SBIX+8(%rbx),%r9
    cmp $8,%r9
    jb .Lb_invalid
    cmpw $0x0100,(%r8)
    jne .Lb_invalid
    lea 4(%r8),%rdi
    call .Lf_u32
    test %eax,%eax
    jz .Lb_missing
    cmp $256,%eax
    ja .Lb_invalid
    mov %eax,%r10d
    lea 8(,%rax,4),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    movq $0,.Lb_strike(%rip)
    movl $0x7fffffff,.Lb_score(%rip)
    xor %r11d,%r11d
1:  lea 8(%r8,%r11,4),%rdi
    call .Lf_u32
    mov %eax,%esi
    lea 4(%rax),%rax
    cmp %r9,%rax
    ja .Lb_invalid
    lea (%r8,%rsi),%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lb_invalid
    mov %eax,%edx
    sub %r13d,%eax
    jns 2f
    neg %eax
    add $65536,%eax
2:  cmp .Lb_score(%rip),%eax
    jae 3f
    mov %eax,.Lb_score(%rip)
    mov %rdi,.Lb_strike(%rip)
    mov %edx,.Lb_ppem(%rip)
3:  inc %r11d
    cmp %r10d,%r11d
    jb 1b
    mov .Lb_strike(%rip),%r10
    mov F_GLYPHS(%rbx),%eax
    lea 8(%r10,%rax,4),%rax
    sub %r8,%rax
    cmp %r9,%rax
    ja .Lb_invalid
    mov %r12d,%r11d
    mov $16,%ecx
4:  lea 4(%r10,%r11,4),%rdi
    call .Lf_u32
    mov %eax,%esi
    add $4,%rdi
    call .Lf_u32
    cmp %esi,%eax
    jb .Lb_invalid
    je .Lb_missing
    lea (%r10,%rax),%rdx
    sub %r8,%rdx
    cmp %r9,%rdx
    ja .Lb_invalid
    sub %esi,%eax
    cmp $8,%eax
    jb .Lb_invalid
    mov %eax,%r9d
    lea (%r10,%rsi),%rdi
    mov %rdi,%r15
    call .Lf_s16
    mov %eax,.Lb_left(%rip)
    add $2,%rdi
    call .Lf_s16
    mov %eax,.Lb_top(%rip)
    cmpl $0x20676e70,4(%r15)
    je 5f
    cmpl $0x65707564,4(%r15)
    jne .Lb_missing
    cmp $10,%r9d
    jb .Lb_invalid
    lea 8(%r15),%rdi
    call .Lf_u16
    cmp F_GLYPHS(%rbx),%eax
    jae .Lb_invalid
    mov %eax,%r11d
    mov F_SBIX+8(%rbx),%r9
    dec %ecx
    jnz 4b
    jmp .Lb_invalid
5:  sub $8,%r9d
    mov %r9d,.Lb_png_length(%rip)
    lea 8(%r15),%rax
    mov %rax,.Lb_png(%rip)
    movl $1,.Lb_sbix_mode(%rip)
    xor %eax,%eax
    ret

.Lb_decode:
    mov .Lb_png(%rip),%rdi
    mov .Lb_png_length(%rip),%esi
    cmp $33,%esi
    jb .Lb_invalid
    # Reject oversized embedded images before allocating the PNG output.
    mov 16(%rdi),%eax
    bswap %eax
    cmp $1024,%eax
    ja .Lb_invalid
    mov 20(%rdi),%eax
    bswap %eax
    cmp $1024,%eax
    ja .Lb_invalid
    lea .Lb_decoded(%rip),%rdx
    call z_png_decode
    test %rax,%rax
    js 9f
    cmpl $0,.Lb_sbix_mode(%rip)
    je 1f
    mov .Lb_decoded+20(%rip),%eax
    add %eax,.Lb_top(%rip)
    jmp 9f
1:  mov .Lb_metrics(%rip),%rdi
    movzbl (%rdi),%eax
    cmp .Lb_decoded+20(%rip),%eax
    jne 8f
    movzbl 1(%rdi),%eax
    cmp .Lb_decoded+16(%rip),%eax
    jne 8f
    xor %eax,%eax
    ret
8:  mov .Lb_decoded(%rip),%rdi
    mov .Lb_decoded+8(%rip),%rsi
    mov $11,%eax
    syscall
    mov $-22,%rax
9:  ret

# Area resampling in 24.8 source coordinates. RGB is weighted by source alpha;
# output is premultiplied native ARGB, matching the frontend surface contract.
.Lb_allocate:
    mov .Lb_height(%rip),%eax
    imul .Lb_width(%rip),%eax
    shl $2,%eax
    mov %eax,.Lb_output_bytes(%rip)
    cmpq $0,.Lb_cache_data(%rip)
    jne 3f
    mov $9,%eax
    xor %edi,%edi
    mov $8388608,%esi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js 9f
    mov %rax,.Lb_cache_data(%rip)
3:  mov .Lb_cache_used(%rip),%eax
    add .Lb_output_bytes(%rip),%eax
    cmp $8388608,%eax
    ja 31f
    cmpl $1024,.Lb_cache_count(%rip)
    jb 32f
31: movl $0,.Lb_cache_count(%rip)
    movl $0,.Lb_cache_used(%rip)
32: mov .Lb_cache_data(%rip),%rax
    mov .Lb_cache_used(%rip),%edx
    add %rdx,%rax
    mov %rax,.Lb_output(%rip)
    xor %eax,%eax
9:  ret

.Lb_resample:
    mov .Lb_decoded+16(%rip),%eax
    imul .Lb_pixels(%rip),%eax
    mov .Lb_ppem(%rip),%ecx
    mov %ecx,%edx
    shr $1,%edx
    add %edx,%eax
    xor %edx,%edx
    div %ecx
    test %eax,%eax
    jnz 1f
    inc %eax
1:  cmp $512,%eax
    ja .Lb_invalid
    mov %eax,.Lb_width(%rip)
    mov .Lb_decoded+20(%rip),%eax
    imul .Lb_pixels(%rip),%eax
    mov %ecx,%edx
    shr $1,%edx
    add %edx,%eax
    xor %edx,%edx
    div %ecx
    test %eax,%eax
    jnz 2f
    inc %eax
2:  cmp $512,%eax
    ja .Lb_invalid
    mov %eax,.Lb_height(%rip)
    call .Lb_allocate
    test %rax,%rax
    js 9f
    movl $0,.Lb_y(%rip)
.Lb_y_loop:
    mov .Lb_y(%rip),%eax
    cmp .Lb_height(%rip),%eax
    jae .Lb_finish_bitmap
    imul .Lb_decoded+20(%rip),%eax
    shl $8,%eax
    xor %edx,%edx
    divl .Lb_height(%rip)
    mov %eax,.Lb_y0(%rip)
    mov .Lb_y(%rip),%eax
    inc %eax
    imul .Lb_decoded+20(%rip),%eax
    shl $8,%eax
    xor %edx,%edx
    divl .Lb_height(%rip)
    mov %eax,.Lb_y1(%rip)
    movl $0,.Lb_x(%rip)
.Lb_x_loop:
    mov .Lb_x(%rip),%eax
    cmp .Lb_width(%rip),%eax
    jae .Lb_next_y
    imul .Lb_decoded+16(%rip),%eax
    shl $8,%eax
    xor %edx,%edx
    divl .Lb_width(%rip)
    mov %eax,.Lb_x0(%rip)
    mov .Lb_x(%rip),%eax
    inc %eax
    imul .Lb_decoded+16(%rip),%eax
    shl $8,%eax
    xor %edx,%edx
    divl .Lb_width(%rip)
    mov %eax,.Lb_x1(%rip)
    lea .Lb_sums(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    mov .Lb_y0(%rip),%r14d
    shr $8,%r14d
.Lb_sample_y:
    mov %r14d,%eax
    shl $8,%eax
    cmp .Lb_y1(%rip),%eax
    jae .Lb_sample_finish
    mov %eax,%edx
    cmp .Lb_y0(%rip),%eax
    cmovb .Lb_y0(%rip),%eax
    add $256,%edx
    cmp .Lb_y1(%rip),%edx
    cmova .Lb_y1(%rip),%edx
    sub %eax,%edx
    mov %edx,.Lb_weight_y(%rip)
    mov .Lb_x0(%rip),%r15d
    shr $8,%r15d
.Lb_sample_x:
    mov %r15d,%eax
    shl $8,%eax
    cmp .Lb_x1(%rip),%eax
    jae .Lb_sample_next_y
    mov %eax,%edx
    cmp .Lb_x0(%rip),%eax
    cmovb .Lb_x0(%rip),%eax
    add $256,%edx
    cmp .Lb_x1(%rip),%edx
    cmova .Lb_x1(%rip),%edx
    sub %eax,%edx
    imul .Lb_weight_y(%rip),%edx
    mov %edx,%r10d
    mov %r14d,%eax
    imul .Lb_decoded+16(%rip),%eax
    add %r15d,%eax
    mov .Lb_decoded(%rip),%rdi
    lea (%rdi,%rax,4),%rdi
    movzbl 3(%rdi),%eax
    imul %rax,%r10
    add %r10,.Lb_sums+24(%rip)
    movzbl (%rdi),%eax
    imul %r10,%rax
    add %rax,.Lb_sums(%rip)
    movzbl 1(%rdi),%eax
    imul %r10,%rax
    add %rax,.Lb_sums+8(%rip)
    movzbl 2(%rdi),%eax
    imul %r10,%rax
    add %rax,.Lb_sums+16(%rip)
    inc %r15d
    jmp .Lb_sample_x
.Lb_sample_next_y:
    inc %r14d
    jmp .Lb_sample_y
.Lb_sample_finish:
    mov .Lb_x1(%rip),%ecx
    sub .Lb_x0(%rip),%ecx
    mov .Lb_y1(%rip),%eax
    sub .Lb_y0(%rip),%eax
    imul %rax,%rcx
    mov %rcx,%r10
    shr $1,%r10
    mov .Lb_sums+24(%rip),%rax
    add %r10,%rax
    xor %edx,%edx
    div %rcx
    shl $24,%eax
    mov %eax,%r11d
    imul $255,%rcx,%rcx
    mov %rcx,%r10
    shr $1,%r10
    mov .Lb_sums(%rip),%rax
    add %r10,%rax
    xor %edx,%edx
    div %rcx
    shl $16,%eax
    or %eax,%r11d
    mov .Lb_sums+8(%rip),%rax
    add %r10,%rax
    xor %edx,%edx
    div %rcx
    shl $8,%eax
    or %eax,%r11d
    mov .Lb_sums+16(%rip),%rax
    add %r10,%rax
    xor %edx,%edx
    div %rcx
    or %eax,%r11d
    mov .Lb_y(%rip),%eax
    imul .Lb_width(%rip),%eax
    add .Lb_x(%rip),%eax
    mov .Lb_output(%rip),%rdi
    mov %r11d,(%rdi,%rax,4)
    incl .Lb_x(%rip)
    jmp .Lb_x_loop
.Lb_next_y:
    incl .Lb_y(%rip)
    jmp .Lb_y_loop
.Lb_finish_bitmap:
    mov .Lb_cache_count(%rip),%eax
    shl $6,%eax
    lea .Lb_cache(%rip),%r15
    add %rax,%r15
    mov .Lb_face(%rip),%rax
    mov %rax,(%r15)
    mov .Lb_gid(%rip),%eax
    mov %eax,8(%r15)
    mov .Lb_pixels(%rip),%eax
    mov %eax,12(%r15)
    mov .Lb_cache_color(%rip),%eax
    mov %eax,16(%r15)
    mov .Lb_output(%rip),%rax
    mov %rax,24(%r15)
    mov .Lb_width(%rip),%eax
    mov %eax,32(%r15)
    shl $2,%eax
    mov %eax,40(%r15)
    mov .Lb_height(%rip),%eax
    mov %eax,36(%r15)
    mov .Lb_left(%rip),%eax
    imull .Lb_pixels(%rip),%eax
    cltd
    idivl .Lb_ppem(%rip)
    mov %eax,44(%r15)
    mov .Lb_top(%rip),%eax
    imull .Lb_pixels(%rip),%eax
    cltd
    idivl .Lb_ppem(%rip)
    mov %eax,48(%r15)
    mov .Lb_face(%rip),%rdi
    mov .Lb_gid(%rip),%esi
    call font_advance
    mov .Lb_face(%rip),%rdi
    mov .Lb_pixels(%rip),%esi
    call .Lf_scale_ceil
    mov %eax,52(%r15)
    movl $1,56(%r15)
    mov .Lb_output_bytes(%rip),%eax
    add %eax,.Lb_cache_used(%rip)
    incl .Lb_cache_count(%rip)
    lea 24(%r15),%rax
9:  ret
.section .bss
.balign 16
.Lb_cache: .skip 1024*64
.Lb_cache_data: .skip 8
.Lb_cache_count: .skip 4
.Lb_cache_used: .skip 4
.Lb_rendering: .skip 4
.balign 8
.Lb_face: .skip 8
.Lb_gid: .skip 4
.Lb_pixels: .skip 4
.Lb_png: .skip 8
.Lb_png_length: .skip 4
.Lb_ppem: .skip 4
.Lb_strike: .skip 8
.Lb_score: .skip 4
.Lb_list_offset: .skip 4
.Lb_first: .skip 4
.Lb_last: .skip 4
.Lb_index_format: .skip 4
.Lb_image_format: .skip 4
.Lb_image_base: .skip 4
.Lb_image_start: .skip 4
.Lb_image_size: .skip 4
.Lb_left: .skip 4
.Lb_top: .skip 4
.Lb_sbix_mode: .skip 4
.balign 8
.Lb_metrics: .skip 8
.Lb_decoded: .skip 24
.Lb_output: .skip 8
.Lb_width: .skip 4
.Lb_height: .skip 4
.Lb_output_bytes: .skip 4
.Lb_x: .skip 4
.Lb_y: .skip 4
.Lb_x0: .skip 4
.Lb_x1: .skip 4
.Lb_y0: .skip 4
.Lb_y1: .skip 4
.Lb_weight_y: .skip 4
.balign 8
.Lb_sums: .skip 32

.section .bss
.Lb_foreground: .skip 4
.Lb_cache_color: .skip 4

.section .text
# COLR version0 base/layer records (also retained in version1 fonts) and CPAL
# palette0. Each layer uses the same outline rasterizer, bounded to256 layers.
.Lb_colr:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov .Lb_face(%rip),%rdi
    mov F_COLR(%rdi),%rbx
    test %rbx,%rbx
    jz .Lb_colr_missing
    mov F_COLR+8(%rdi),%r12
    cmp $14,%r12
    jb .Lb_colr_invalid
    mov %rbx,%rdi
    call .Lf_u16
    cmp $1,%eax
    ja .Lb_colr_missing
    lea 2(%rbx),%rdi
    call .Lf_u16
    mov %eax,%r13d
    lea 4(%rbx),%rdi
    call .Lf_u32
    mov %eax,%r14d
    imul $6,%r13,%rdx
    add %rax,%rdx
    cmp %r12,%rdx
    ja .Lb_colr_invalid
    add %rbx,%r14
    lea 8(%rbx),%rdi
    call .Lf_u32
    mov %eax,%r15d
    lea 12(%rbx),%rdi
    call .Lf_u16
    mov %eax,.Lb_colr_total(%rip)
    lea (%r15,%rax,4),%rax
    cmp %r12,%rax
    ja .Lb_colr_invalid
    add %rbx,%r15
1:  test %r13d,%r13d
    jz .Lb_colr_missing
    mov %r14,%rdi
    call .Lf_u16
    cmp .Lb_gid(%rip),%eax
    je 2f
    add $6,%r14
    dec %r13d
    jmp 1b
2:  lea 2(%r14),%rdi
    call .Lf_u16
    mov %eax,%r12d
    lea 4(%r14),%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lb_colr_missing
    cmp $256,%eax
    ja .Lb_colr_invalid
    mov %eax,.Lb_layer_count(%rip)
    add %r12d,%eax
    cmp .Lb_colr_total(%rip),%eax
    ja .Lb_colr_invalid
    lea (%r15,%r12,4),%r15
    mov .Lb_face(%rip),%rdi
    mov F_CPAL(%rdi),%rbx
    test %rbx,%rbx
    jz .Lb_colr_invalid
    mov F_CPAL+8(%rdi),%r12
    cmp $14,%r12
    jb .Lb_colr_invalid
    mov %rbx,%rdi
    call .Lf_u16
    cmp $1,%eax
    ja .Lb_colr_invalid
    lea 2(%rbx),%rdi
    call .Lf_u16
    mov %eax,.Lb_palette_entries(%rip)
    lea 4(%rbx),%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lb_colr_invalid
    lea 12(,%rax,2),%rax
    cmp %r12,%rax
    ja .Lb_colr_invalid
    lea 6(%rbx),%rdi
    call .Lf_u16
    mov %eax,.Lb_palette_total(%rip)
    lea 8(%rbx),%rdi
    call .Lf_u32
    mov %eax,%r13d
    mov .Lb_palette_total(%rip),%edx
    lea (%r13,%rdx,4),%rdx
    cmp %r12,%rdx
    ja .Lb_colr_invalid
    add %rbx,%r13
    lea 12(%rbx),%rdi
    call .Lf_u16
    mov %eax,.Lb_palette_first(%rip)
    xor %r14d,%r14d
3:  cmp .Lb_layer_count(%rip),%r14d
    jae 5f
    lea (%r15,%r14,4),%rdi
    call .Lf_u16
    mov .Lb_face(%rip),%rdx
    cmp F_GLYPHS(%rdx),%eax
    jae .Lb_colr_invalid
    lea .Lb_layers(%rip),%rdx
    mov %eax,(%rdx,%r14,8)
    add $2,%rdi
    call .Lf_u16
    cmp $65535,%eax
    jne 4f
    mov .Lb_foreground(%rip),%eax
    jmp 41f
4:  cmp .Lb_palette_entries(%rip),%eax
    jae .Lb_colr_invalid
    add .Lb_palette_first(%rip),%eax
    cmp .Lb_palette_total(%rip),%eax
    jae .Lb_colr_invalid
    mov (%r13,%rax,4),%eax # CPAL stores straight BGRA, native ARGB on x86.
41: lea .Lb_layers(%rip),%rdx
    mov %eax,4(%rdx,%r14,8)
    inc %r14d
    jmp 3b
5:  movl $1,.Lb_rendering(%rip)
    movl $0x7fffffff,.Lb_bound_left(%rip)
    movl $0x7fffffff,.Lb_bound_top(%rip)
    movl $0x80000000,.Lb_bound_right(%rip)
    movl $0x80000000,.Lb_bound_bottom(%rip)
    xor %r14d,%r14d
.Lb_layer_bounds:
    cmp .Lb_layer_count(%rip),%r14d
    jae .Lb_layer_allocate
    mov .Lb_face(%rip),%rdi
    lea .Lb_layers(%rip),%rax
    mov (%rax,%r14,8),%esi
    mov .Lb_pixels(%rip),%edx
    xor %ecx,%ecx
    call font_raster
    test %rax,%rax
    js .Lb_colr_done
    cmpl $0,8(%rax)
    je .Lb_layer_bound_next
    cmpl $0,12(%rax)
    je .Lb_layer_bound_next
    mov 20(%rax),%ecx
    cmp .Lb_bound_left(%rip),%ecx
    jge 1f
    mov %ecx,.Lb_bound_left(%rip)
1:  add 8(%rax),%ecx
    cmp .Lb_bound_right(%rip),%ecx
    jle 2f
    mov %ecx,.Lb_bound_right(%rip)
2:  mov 24(%rax),%ecx
    neg %ecx
    cmp .Lb_bound_top(%rip),%ecx
    jge 3f
    mov %ecx,.Lb_bound_top(%rip)
3:  add 12(%rax),%ecx
    cmp .Lb_bound_bottom(%rip),%ecx
    jle .Lb_layer_bound_next
    mov %ecx,.Lb_bound_bottom(%rip)
.Lb_layer_bound_next:
    inc %r14d
    jmp .Lb_layer_bounds
.Lb_layer_allocate:
    cmpl $0x7fffffff,.Lb_bound_left(%rip)
    jne 1f
    movl $0,.Lb_bound_left(%rip)
    movl $0,.Lb_bound_right(%rip)
    movl $0,.Lb_bound_top(%rip)
    movl $0,.Lb_bound_bottom(%rip)
1:  mov .Lb_bound_left(%rip),%eax
    mov %eax,.Lb_left(%rip)
    mov .Lb_bound_right(%rip),%edx
    sub %eax,%edx
    cmp $512,%edx
    ja .Lb_colr_invalid
    mov %edx,.Lb_width(%rip)
    mov .Lb_bound_top(%rip),%eax
    mov %eax,%ecx
    neg %ecx
    mov %ecx,.Lb_top(%rip)
    mov .Lb_bound_bottom(%rip),%edx
    sub %eax,%edx
    cmp $512,%edx
    ja .Lb_colr_invalid
    mov %edx,.Lb_height(%rip)
    mov .Lb_pixels(%rip),%eax
    mov %eax,.Lb_ppem(%rip)
    call .Lb_allocate
    test %rax,%rax
    js .Lb_colr_done
    mov .Lb_output(%rip),%rdi
    mov .Lb_output_bytes(%rip),%ecx
    xor %eax,%eax
    rep stosb
    xor %r14d,%r14d
.Lb_layer_paint:
    cmp .Lb_layer_count(%rip),%r14d
    jae .Lb_colr_finish
    mov .Lb_face(%rip),%rdi
    lea .Lb_layers(%rip),%rax
    mov (%rax,%r14,8),%esi
    mov .Lb_pixels(%rip),%edx
    xor %ecx,%ecx
    call font_raster
    test %rax,%rax
    js .Lb_colr_done
    mov %rax,%r15
    mov (%r15),%rbx
    mov 20(%r15),%eax
    sub .Lb_left(%rip),%eax
    mov %eax,.Lb_layer_offset_x(%rip)
    mov .Lb_top(%rip),%eax
    sub 24(%r15),%eax
    mov %eax,.Lb_layer_offset_y(%rip)
    lea .Lb_layers(%rip),%rax
    mov 4(%rax,%r14,8),%eax
    mov %eax,.Lb_layer_color(%rip)
    xor %r12d,%r12d
.Lb_layer_y:
    cmp 12(%r15),%r12d
    jae .Lb_layer_next
    mov .Lb_layer_offset_y(%rip),%eax
    add %r12d,%eax
    imul .Lb_width(%rip),%eax
    add .Lb_layer_offset_x(%rip),%eax
    mov .Lb_output(%rip),%r13
    lea (%r13,%rax,4),%r13
    xor %r10d,%r10d
.Lb_layer_x:
    cmp 8(%r15),%r10d
    jae .Lb_layer_next_y
    movzbl (%rbx,%r10),%eax
    mov .Lb_layer_color(%rip),%edx
    shr $24,%edx
    imul %edx,%eax
    add $128,%eax
    mov %eax,%edx
    shr $8,%edx
    add %edx,%eax
    shr $8,%eax
    test %eax,%eax
    jz .Lb_layer_next_x
    mov %eax,%r8d
    mov $255,%r9d
    sub %eax,%r9d
    mov .Lb_layer_color(%rip),%esi
    or $0xff000000,%esi
    mov (%r13,%r10,4),%edi
    xor %ecx,%ecx
    xor %r11d,%r11d
1:  mov %esi,%eax
    and $255,%eax
    imul %r8d,%eax
    mov %edi,%edx
    and $255,%edx
    imul %r9d,%edx
    add %edx,%eax
    add $128,%eax
    mov %eax,%edx
    shr $8,%edx
    add %edx,%eax
    shr $8,%eax
    shl %cl,%eax
    or %eax,%r11d
    shr $8,%esi
    shr $8,%edi
    add $8,%ecx
    cmp $32,%ecx
    jb 1b
    mov %r11d,(%r13,%r10,4)
.Lb_layer_next_x:
    inc %r10d
    jmp .Lb_layer_x
.Lb_layer_next_y:
    mov 16(%r15),%eax
    add %rax,%rbx
    inc %r12d
    jmp .Lb_layer_y
.Lb_layer_next:
    inc %r14d
    jmp .Lb_layer_paint
.Lb_colr_finish:
    call .Lb_finish_bitmap
    jmp .Lb_colr_done
.Lb_colr_missing:
    mov $-2,%rax
    jmp .Lb_colr_done
.Lb_colr_invalid:
    mov $-22,%rax
.Lb_colr_done:
    movl $0,.Lb_rendering(%rip)
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .bss
.Lb_colr_total: .skip 4
.Lb_layer_count: .skip 4
.Lb_palette_entries: .skip 4
.Lb_palette_total: .skip 4
.Lb_palette_first: .skip 4
.Lb_bound_left: .skip 4
.Lb_bound_top: .skip 4
.Lb_bound_right: .skip 4
.Lb_bound_bottom: .skip 4
.Lb_layer_offset_x: .skip 4
.Lb_layer_offset_y: .skip 4
.Lb_layer_color: .skip 4
.Lb_layers: .skip 256*8
