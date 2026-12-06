# Bounds-checked OpenType/TrueType reader, outline decomposer and A8 rasterizer.
# All I/O is via Linux syscalls. No FreeType, fontconfig, libc, or linked library.
.include "asm/font.inc"
.section .text
.globl font_open, font_close, font_glyph, font_metrics, font_raster, font_raster_color

# u16/s16/u32 font fields are big endian. Helpers take rdi; callers bounds-check.
.Lf_u16:
    movzwl (%rdi),%eax
    rol $8,%ax
    ret
.Lf_s16:
    call .Lf_u16
    movswl %ax,%eax
    ret
.Lf_u32:
    mov (%rdi),%eax
    bswap %eax
    ret

font_open:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $160,%rsp
    mov %esi,%r15d
    mov %rdi,%r12
    lea .Lf_faces(%rip),%rbx
    mov $FONT_MAX_FACES,%ecx
1:  cmpq $0,F_DATA(%rbx)
    je 2f
    add $FONT_FACE_SIZE,%rbx
    loop 1b
    mov $-24,%rax
    jmp .Lf_open_done
2:  mov $257,%eax
    mov $-100,%edi
    mov %r12,%rsi
    mov $0x80000,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    js .Lf_open_done
    mov %eax,%r12d
    mov $5,%eax
    mov %r12d,%edi
    mov %rsp,%rsi
    syscall
    test %rax,%rax
    js .Lf_open_fd_fail
    mov 48(%rsp),%r13
    cmp $12,%r13
    jb .Lf_open_fd_invalid
    cmp $FONT_MAX_FILE,%r13
    ja .Lf_open_fd_invalid
    mov $9,%eax
    xor %edi,%edi
    mov %r13,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    mov %rax,%r14
    test %r14,%r14
    js .Lf_snapshot_close
    movq $0,144(%rsp)
.Lf_snapshot_read:
    mov $17,%eax
    mov %r12d,%edi
    mov 144(%rsp),%r10
    lea (%r14,%r10),%rsi
    mov %r13,%rdx
    sub %r10,%rdx
    syscall
    cmp $-4,%rax
    je .Lf_snapshot_read
    test %rax,%rax
    jle .Lf_snapshot_fail
    add %rax,144(%rsp)
    cmp 144(%rsp),%r13
    jne .Lf_snapshot_read
    mov $10,%eax
    mov %r14,%rdi
    mov %r13,%rsi
    mov $1,%edx
    syscall
    test %rax,%rax
    jns .Lf_snapshot_close
.Lf_snapshot_fail:
    mov $11,%eax
    mov %r14,%rdi
    mov %r13,%rsi
    syscall
    mov $-22,%r14
.Lf_snapshot_close:
    mov $3,%eax
    mov %r12d,%edi
    syscall
    test %r14,%r14
    js .Lf_open_map_fail
    mov %rbx,%rdi
    xor %eax,%eax
    mov $FONT_FACE_SIZE/8,%ecx
    rep stosq
    mov %r14,F_DATA(%rbx)
    mov %r13,F_SIZE(%rbx)
    mov %r14,%r12
    cmpl $0x66637474,(%r14) # ttcf
    jne 4f
    lea 8(%r14),%rdi
    call .Lf_u32
    cmp %eax,%r15d
    jae .Lf_open_invalid
    cmp $4096,%eax
    ja .Lf_open_invalid
    lea 12(,%rax,4),%rdx
    cmp %r13,%rdx
    ja .Lf_open_invalid
    lea 12(%r14,%r15,4),%rdi
    call .Lf_u32
    lea 12(%rax),%rdx
    cmp %r13,%rdx
    ja .Lf_open_invalid
    lea (%r14,%rax),%r12
    jmp 5f
4:  test %r15d,%r15d
    jnz .Lf_open_invalid
5:  cmpl $0x00000100,(%r12)
    je 6f
    cmpl $0x4f54544f,(%r12) # OTTO
    je 6f
    cmpl $0x65757274,(%r12) # true
    jne .Lf_open_invalid
6:  lea 4(%r12),%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lf_open_invalid
    cmp $1024,%eax
    ja .Lf_open_invalid
    mov %eax,%r15d
    shl $4,%eax
    lea 12(%r12,%rax),%rax
    sub %r14,%rax
    cmp %r13,%rax
    ja .Lf_open_invalid
    add $12,%r12
7:  lea 8(%r12),%rdi
    call .Lf_u32
    mov %eax,%r8d
    lea 12(%r12),%rdi
    call .Lf_u32
    mov %eax,%r9d
    add %r8,%rax
    cmp %r13,%rax
    ja .Lf_open_invalid
    mov (%r12),%eax
    lea .Lf_tags(%rip),%rdi
    mov $18,%ecx
    mov $16,%edx
8:  cmp (%rdi),%eax
    je 9f
    add $4,%rdi
    add $16,%edx
    loop 8b
    jmp 10f
9:  cmpq $0,(%rbx,%rdx)
    jne .Lf_open_invalid
    add %r14,%r8
    mov %r8,(%rbx,%rdx)
    mov %r9,8(%rbx,%rdx)
10: add $16,%r12
    dec %r15d
    jnz 7b
    cmpq $54,F_HEAD+8(%rbx)
    jb .Lf_open_invalid
    cmpq $6,F_MAXP+8(%rbx)
    jb .Lf_open_invalid
    cmpq $36,F_HHEA+8(%rbx)
    jb .Lf_open_invalid
    cmpq $4,F_CMAP+8(%rbx)
    jb .Lf_open_invalid
    mov F_HEAD(%rbx),%rdi
    cmpl $0xf53c0f5f,12(%rdi)
    jne .Lf_open_invalid
    add $18,%rdi
    call .Lf_u16
    cmp $16,%eax
    jb .Lf_open_invalid
    cmp $16384,%eax
    ja .Lf_open_invalid
    mov %eax,F_UPM(%rbx)
    mov F_HEAD(%rbx),%rdi
    add $50,%rdi
    call .Lf_u16
    cmp $1,%eax
    ja .Lf_open_invalid
    mov %eax,F_LOCAFMT(%rbx)
    mov F_MAXP(%rbx),%rdi
    add $4,%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lf_open_invalid
    mov %eax,F_GLYPHS(%rbx)
    mov F_HHEA(%rbx),%rdi
    add $34,%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lf_open_invalid
    cmp F_GLYPHS(%rbx),%eax
    ja .Lf_open_invalid
    mov %eax,F_HMETRICS(%rbx)
    mov F_GLYPHS(%rbx),%edx
    add %eax,%edx
    shl $1,%edx
    cmp F_HMTX+8(%rbx),%rdx
    ja .Lf_open_invalid
    mov F_HHEA(%rbx),%r12
    lea 4(%r12),%rdi
    call .Lf_s16
    mov %eax,F_ASCENT(%rbx)
    lea 6(%r12),%rdi
    call .Lf_s16
    mov %eax,F_DESCENT(%rbx)
    lea 8(%r12),%rdi
    call .Lf_s16
    mov %eax,F_LINEGAP(%rbx)
    cmpq $0,F_GLYF(%rbx)
    je 11f
    mov F_GLYPHS(%rbx),%eax
    inc %eax
    mov F_LOCAFMT(%rbx),%ecx
    inc %ecx
    shl %cl,%eax
    cmp F_LOCA+8(%rbx),%rax
    ja .Lf_open_invalid
    jmp 12f
11: cmpq $0,F_CFF(%rbx)
    jne 12f
    cmpq $0,F_SBIX(%rbx)
    jne 12f
    cmpq $0,F_CBLC(%rbx)
    je .Lf_open_invalid
    cmpq $0,F_CBDT(%rbx)
    je .Lf_open_invalid
12: mov %rbx,%rdi
    call .Lf_cmaps
    test %rax,%rax
    js .Lf_open_invalid
    mov %rbx,%rax
    jmp .Lf_open_done
.Lf_open_fd_invalid:
    mov $-22,%rax
.Lf_open_fd_fail:
    mov %rax,%r14
    mov $3,%eax
    mov %r12d,%edi
    syscall
.Lf_open_map_fail:
    mov %r14,%rax
    jmp .Lf_open_done
.Lf_open_invalid:
    mov %rbx,%rdi
    call font_close
    mov $-22,%rax
.Lf_open_done:
    add $160,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

font_close:
    test %rdi,%rdi
    jz 2f
    push %rbx
    mov %rdi,%rbx
    mov F_SIZE(%rbx),%rsi
    mov F_DATA(%rbx),%rdi
    test %rdi,%rdi
    jz 1f
    mov $11,%eax
    syscall
1:  mov %rbx,%rdi
    xor %eax,%eax
    mov $FONT_FACE_SIZE/8,%ecx
    rep stosq
    movl $0,.Lf_cache_count(%rip)
    movl $0,.Lf_cache_used(%rip)
    movl $0,.Lb_cache_count(%rip)
    movl $0,.Lb_cache_used(%rip)
    pop %rbx
2:  ret

# Locate Unicode cmap subtables. Reject malformed lengths before any lookup.
.Lf_cmaps:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%rbx
    mov F_CMAP(%rbx),%r12
    mov F_CMAP+8(%rbx),%r13
    lea 2(%r12),%rdi
    call .Lf_u16
    mov %eax,%r14d
    lea 4(,%rax,8),%rax
    cmp %r13,%rax
    ja 8f
    lea 4(%r12),%r10
1:  test %r14d,%r14d
    jz 7f
    mov %r10,%rdi
    call .Lf_u16
    test %eax,%eax
    jz 2f
    cmp $3,%eax
    jne 6f
    lea 2(%r10),%rdi
    call .Lf_u16
    cmp $1,%eax
    je 2f
    cmp $10,%eax
    jne 6f
2:  lea 4(%r10),%rdi
    call .Lf_u32
    lea 4(%rax),%rdx
    cmp %r13,%rdx
    ja 8f
    lea (%r12,%rax),%r8
    mov %r8,%rdi
    call .Lf_u16
    cmp $4,%eax
    je 3f
    cmp $12,%eax
    je 4f
    cmp $14,%eax
    je 5f
    jmp 6f
3:  lea 2(%r8),%rdi
    call .Lf_u16
    cmp $16,%eax
    jb 8f
    lea (%r8,%rax),%r9
    mov %r9,%rdx
    sub %r12,%rdx
    cmp %r13,%rdx
    ja 8f
    lea 6(%r8),%rdi
    call .Lf_u16
    test $1,%eax
    jnz 8f
    test %eax,%eax
    jz 8f
    lea 16(,%rax,4),%rax
    add %r8,%rax
    cmp %r9,%rax
    ja 8f
    mov %r8,F_CMAP4(%rbx)
    mov %r9,F_CMAP4_END(%rbx)
    jmp 6f
4:  mov %r8,%rdx
    sub %r12,%rdx
    add $16,%rdx
    cmp %r13,%rdx
    ja 8f
    lea 4(%r8),%rdi
    call .Lf_u32
    cmp $16,%eax
    jb 8f
    lea (%r8,%rax),%r9
    mov %r9,%rdx
    sub %r12,%rdx
    cmp %r13,%rdx
    ja 8f
    lea 12(%r8),%rdi
    call .Lf_u32
    imul $12,%rax,%rax
    lea 16(%r8,%rax),%rax
    cmp %r9,%rax
    ja 8f
    mov %r8,F_CMAP12(%rbx)
    mov %r9,F_CMAP12_END(%rbx)
    jmp 6f
5:  mov %r8,%rdx
    sub %r12,%rdx
    add $10,%rdx
    cmp %r13,%rdx
    ja 8f
    lea 2(%r8),%rdi
    call .Lf_u32
    cmp $10,%eax
    jb 8f
    lea (%r8,%rax),%r9
    mov %r9,%rdx
    sub %r12,%rdx
    cmp %r13,%rdx
    ja 8f
    mov %r8,F_CMAP14(%rbx)
    mov %r9,F_CMAP14_END(%rbx)
6:  add $8,%r10
    dec %r14d
    jmp 1b
7:  mov F_CMAP4(%rbx),%rax
    or F_CMAP12(%rbx),%rax
    jz 8f
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

font_glyph:
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %esi,%r12d
    cmp $0x10ffff,%esi
    ja .Lf_glyph_zero
    mov F_CMAP12(%rbx),%r8
    test %r8,%r8
    jz .Lf_glyph4
    lea 12(%r8),%rdi
    call .Lf_u32
    mov %eax,%r10d
    xor %r9d,%r9d
1:  cmp %r10d,%r9d
    jae .Lf_glyph4
    lea (%r9,%r10),%r11d
    shr $1,%r11d
    imul $12,%r11,%rdx
    lea 16(%r8,%rdx),%rdx
    mov %rdx,%rdi
    call .Lf_u32
    cmp %eax,%r12d
    jb 2f
    mov %eax,%ecx
    lea 4(%rdx),%rdi
    call .Lf_u32
    cmp %eax,%r12d
    ja 3f
    lea 8(%rdx),%rdi
    call .Lf_u32
    add %r12d,%eax
    sub %ecx,%eax
    jmp .Lf_glyph_check
2:  mov %r11d,%r10d
    jmp 1b
3:  lea 1(%r11),%r9d
    jmp 1b
.Lf_glyph4:
    cmp $65535,%r12d
    ja .Lf_glyph_zero
    mov F_CMAP4(%rbx),%r8
    test %r8,%r8
    jz .Lf_glyph_zero
    lea 6(%r8),%rdi
    call .Lf_u16
    shr $1,%eax
    mov %eax,%r10d
    mov %eax,%edx
    xor %r9d,%r9d
4:  cmp %r10d,%r9d
    jae .Lf_glyph_zero
    lea (%r9,%r10),%r11d
    shr $1,%r11d
    lea 14(%r8,%r11,2),%rdi
    call .Lf_u16
    cmp %eax,%r12d
    ja 5f
    mov %r11d,%r10d
    jmp 6f
5:  lea 1(%r11),%r9d
6:  cmp %r10d,%r9d
    jb 4b
    cmp %edx,%r9d
    jae .Lf_glyph_zero
    lea 16(%r8,%rdx,2),%r11
    lea (%r11,%r9,2),%rdi
    call .Lf_u16
    cmp %eax,%r12d
    jb .Lf_glyph_zero
    sub %eax,%r12d
    lea (%r11,%rdx,2),%r11
    lea (%r11,%r9,2),%rdi
    call .Lf_u16
    mov %eax,%ecx
    lea (%r11,%rdx,2),%r11
    lea (%r11,%r9,2),%rdi
    call .Lf_u16
    test %eax,%eax
    jz 7f
    lea (%rdi,%rax),%rdi
    lea 2(%rdi,%r12,2),%rax
    cmp F_CMAP4_END(%rbx),%rax
    ja .Lf_glyph_zero
    lea (%rdi,%r12,2),%rdi
    call .Lf_u16
    test %eax,%eax
    jz .Lf_glyph_zero
    add %ecx,%eax
    movzwl %ax,%eax
    jmp .Lf_glyph_check
7:  # idDelta applies to the original scalar, not scalar-startCode.
    mov %esi,%eax
    add %ecx,%eax
    movzwl %ax,%eax
.Lf_glyph_check:
    cmp F_GLYPHS(%rbx),%eax
    jb .Lf_glyph_done
.Lf_glyph_zero:
    xor %eax,%eax
.Lf_glyph_done:
    pop %r12
    pop %rbx
    ret

# Integer ceil scaling for nonnegative font units.
.Lf_scale_ceil:
    imul %esi,%eax
    mov F_UPM(%rdi),%ecx
    lea -1(%rax,%rcx),%eax
    xor %edx,%edx
    div %ecx
    ret
font_metrics:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %rdx,%r13
    cmp $4,%esi
    jb 8f
    cmp $256,%esi
    ja 8f
    mov $77,%esi
    call font_glyph
    mov %eax,%esi
    mov %rbx,%rdi
    call .Lf_advance
    mov %r12d,%esi
    mov %rbx,%rdi
    call .Lf_scale_ceil
    mov %eax,(%r13)
    mov F_ASCENT(%rbx),%eax
    test %eax,%eax
    jle 8f
    call .Lf_scale_ceil
    mov %eax,8(%r13)
    mov F_DESCENT(%rbx),%eax
    neg %eax
    test %eax,%eax
    jns 1f
    xor %eax,%eax
1:  call .Lf_scale_ceil
    mov %eax,12(%r13)
    add 8(%r13),%eax
    mov %eax,4(%r13)
    mov F_LINEGAP(%rbx),%eax
    test %eax,%eax
    jle 2f
    call .Lf_scale_ceil
    add %eax,4(%r13)
2:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret
.globl font_advance
font_advance:
.Lf_advance:
    mov F_HMETRICS(%rdi),%eax
    dec %eax
    cmp %eax,%esi
    cmova %eax,%esi
    mov F_HMTX(%rdi),%rdi
    lea (%rdi,%rsi,4),%rdi
    jmp .Lf_u16

# Locate one glyf object using a validated loca array.
.Lf_glyph_span:
    cmp F_GLYPHS(%rdi),%esi
    jae 8f
    mov F_LOCA(%rdi),%r8
    test %r8,%r8
    jz 8f
    cmpl $0,F_LOCAFMT(%rdi)
    jne 1f
    movzwl (%r8,%rsi,2),%eax
    rol $8,%ax
    movzwl 2(%r8,%rsi,2),%edx
    rol $8,%dx
    shl $1,%eax
    shl $1,%edx
    jmp 2f
1:  mov (%r8,%rsi,4),%eax
    bswap %eax
    mov 4(%r8,%rsi,4),%edx
    bswap %edx
2:  cmp %eax,%edx
    jb 8f
    cmp F_GLYF+8(%rdi),%rdx
    ja 8f
    sub %eax,%edx
    add F_GLYF(%rdi),%rax
    ret
8:  mov $-22,%rax
    ret

# Append transformed outlines to the shared bounded work arrays.
# edi=glyph id, esi=depth. Matrix[depth] maps font units to pixel coordinates.
.Lf_outline:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $176,%rsp
    mov %esi,0(%rsp)
    cmp $16,%esi
    jae .Lf_outline_invalid
    decl .Lf_outline_budget(%rip)
    js .Lf_outline_invalid
    mov %edi,%esi
    mov .Lf_current_face(%rip),%rdi
    call .Lf_glyph_span
    test %rax,%rax
    js .Lf_outline_done
    test %edx,%edx
    jz .Lf_outline_ok
    cmp $10,%edx
    jb .Lf_outline_invalid
    mov %rax,%r12
    lea (%rax,%rdx),%r13
    mov %r12,%rdi
    call .Lf_s16
    mov %eax,4(%rsp)
    add $10,%r12
    test %eax,%eax
    js .Lf_compound
    jz .Lf_outline_ok
    mov %eax,%r15d
    add .Lf_contour_count(%rip),%eax
    cmp $FONT_MAX_CONTOURS,%eax
    ja .Lf_outline_invalid
    lea 2(%r12,%r15,2),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov .Lf_point_count(%rip),%r14d
    mov %r14d,8(%rsp)
    lea .Lf_contours(%rip),%rbx
    mov .Lf_contour_count(%rip),%eax
    lea (%rbx,%rax,4),%rbx
    xor %r10d,%r10d
1:  mov %r12,%rdi
    call .Lf_u16
    inc %eax
    cmp %r10d,%eax
    jbe .Lf_outline_invalid
    mov %eax,%r10d
    add %r14d,%eax
    cmp $FONT_MAX_POINTS,%eax
    ja .Lf_outline_invalid
    dec %eax
    mov %eax,(%rbx)
    add $4,%rbx
    add $2,%r12
    dec %r15d
    jnz 1b
    mov %r10d,12(%rsp)
    add %r14d,%r10d
    mov %r10d,.Lf_point_count(%rip)
    mov 4(%rsp),%eax
    add %eax,.Lf_contour_count(%rip)
    mov %r12,%rdi
    call .Lf_u16
    lea 2(%r12,%rax),%r12
    cmp %r13,%r12
    ja .Lf_outline_invalid
    imul $24,%r14,%rax
    lea .Lf_points(%rip),%r14
    add %rax,%r14
    mov %r14,%rbx
    mov 12(%rsp),%r15d
2:  cmp %r13,%r12
    jae .Lf_outline_invalid
    movzbl (%r12),%eax
    inc %r12
    mov $1,%ecx
    test $8,%eax
    jz 3f
    cmp %r13,%r12
    jae .Lf_outline_invalid
    movzbl (%r12),%ecx
    inc %ecx
    inc %r12
3:  cmp %r15d,%ecx
    ja .Lf_outline_invalid
    sub %ecx,%r15d
4:  mov %eax,16(%rbx)
    add $24,%rbx
    loop 4b
    test %r15d,%r15d
    jnz 2b
    mov %r14,%rbx
    mov 12(%rsp),%r15d
    xor %r10d,%r10d
5:  mov 16(%rbx),%ecx
    test $2,%ecx
    jz 6f
    cmp %r13,%r12
    jae .Lf_outline_invalid
    movzbl (%r12),%eax
    inc %r12
    test $16,%ecx
    jnz 7f
    neg %eax
    jmp 7f
6:  xor %eax,%eax
    test $16,%ecx
    jnz 7f
    lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_s16
    add $2,%r12
7:  add %eax,%r10d
    cvtsi2sd %r10d,%xmm0
    movsd %xmm0,(%rbx)
    add $24,%rbx
    dec %r15d
    jnz 5b
    mov %r14,%rbx
    mov 12(%rsp),%r15d
    xor %r10d,%r10d
8:  mov 16(%rbx),%ecx
    test $4,%ecx
    jz 9f
    cmp %r13,%r12
    jae .Lf_outline_invalid
    movzbl (%r12),%eax
    inc %r12
    test $32,%ecx
    jnz 10f
    neg %eax
    jmp 10f
9:  xor %eax,%eax
    test $32,%ecx
    jnz 10f
    lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_s16
    add $2,%r12
10: add %eax,%r10d
    cvtsi2sd %r10d,%xmm0
    movsd %xmm0,8(%rbx)
    add $24,%rbx
    dec %r15d
    jnz 8b
    mov 0(%rsp),%eax
    shl $6,%eax
    lea .Lf_matrices(%rip),%rdi
    add %rax,%rdi
    mov 12(%rsp),%r15d
11: movsd (%r14),%xmm0
    movsd 8(%r14),%xmm1
    andl $1,16(%r14)
    movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
    mulsd (%rdi),%xmm0
    mulsd 8(%rdi),%xmm1
    addsd %xmm1,%xmm0
    addsd 32(%rdi),%xmm0
    mulsd 16(%rdi),%xmm2
    mulsd 24(%rdi),%xmm3
    addsd %xmm3,%xmm2
    addsd 40(%rdi),%xmm2
    movsd %xmm0,(%r14)
    movsd %xmm2,8(%r14)
    add $24,%r14
    dec %r15d
    jnz 11b
    jmp .Lf_outline_ok
.Lf_compound:
    cmpl $-1,4(%rsp)
    jne .Lf_outline_invalid
    mov .Lf_point_count(%rip),%eax
    mov %eax,20(%rsp)
.Lf_component:
    lea 4(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_u16
    mov %eax,24(%rsp) # component flags
    lea 2(%r12),%rdi
    call .Lf_u16
    mov %eax,28(%rsp) # component glyph
    add $4,%r12
    testl $1,24(%rsp)
    jz 12f
    lea 4(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_u16
    mov %eax,%r14d
    lea 2(%r12),%rdi
    call .Lf_u16
    add $4,%r12
    testl $2,24(%rsp)
    jz 14f
    movswl %r14w,%r14d
    movswl %ax,%eax
    jmp 14f
12: lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    movzbl (%r12),%r14d
    movzbl 1(%r12),%eax
    add $2,%r12
    testl $2,24(%rsp)
    jz 14f
    movsbl %r14b,%r14d
    movsbl %al,%eax
14: mov %r14d,32(%rsp)
    mov %eax,36(%rsp)
    movsd .Lf_one(%rip),%xmm0
    movsd %xmm0,48(%rsp)
    movsd %xmm0,72(%rsp)
    pxor %xmm0,%xmm0
    movsd %xmm0,56(%rsp)
    movsd %xmm0,64(%rsp)
    testl $8,24(%rsp)
    jz 15f
    lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_s16
    cvtsi2sd %eax,%xmm0
    mulsd .Lf_f2scale(%rip),%xmm0
    movsd %xmm0,48(%rsp)
    movsd %xmm0,72(%rsp)
    add $2,%r12
    jmp 17f
15: testl $64,24(%rsp)
    jz 16f
    lea 4(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_s16
    cvtsi2sd %eax,%xmm0
    mulsd .Lf_f2scale(%rip),%xmm0
    movsd %xmm0,48(%rsp)
    lea 2(%r12),%rdi
    call .Lf_s16
    cvtsi2sd %eax,%xmm0
    mulsd .Lf_f2scale(%rip),%xmm0
    movsd %xmm0,72(%rsp)
    add $4,%r12
    jmp 17f
16: testl $128,24(%rsp)
    jz 17f
    lea 8(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    xor %r14d,%r14d
161: mov %r12,%rdi
    call .Lf_s16
    cvtsi2sd %eax,%xmm0
    mulsd .Lf_f2scale(%rip),%xmm0
    # Font wire order is a,c,b,d; our matrix order is a,b,c,d.
    mov %r14d,%eax
    cmp $1,%eax
    jne 162f
    mov $2,%eax
    jmp 163f
162: cmp $2,%eax
    jne 163f
    mov $1,%eax
163: movsd %xmm0,48(%rsp,%rax,8)
    add $2,%r12
    inc %r14d
    cmp $4,%r14d
    jb 161b
17: mov 0(%rsp),%eax
    shl $6,%eax
    lea .Lf_matrices(%rip),%rbx
    add %rax,%rbx
    # Product of parent and component 2x2 transforms.
    movsd (%rbx),%xmm0
    movapd %xmm0,%xmm1
    mulsd 48(%rsp),%xmm0
    mulsd 56(%rsp),%xmm1
    movsd 8(%rbx),%xmm2
    movapd %xmm2,%xmm3
    mulsd 64(%rsp),%xmm2
    mulsd 72(%rsp),%xmm3
    addsd %xmm2,%xmm0
    addsd %xmm3,%xmm1
    movsd %xmm0,64(%rbx)
    movsd %xmm1,72(%rbx)
    movsd 16(%rbx),%xmm0
    movapd %xmm0,%xmm1
    mulsd 48(%rsp),%xmm0
    mulsd 56(%rsp),%xmm1
    movsd 24(%rbx),%xmm2
    movapd %xmm2,%xmm3
    mulsd 64(%rsp),%xmm2
    mulsd 72(%rsp),%xmm3
    addsd %xmm2,%xmm0
    addsd %xmm3,%xmm1
    movsd %xmm0,80(%rbx)
    movsd %xmm1,88(%rbx)
    pxor %xmm0,%xmm0
    pxor %xmm1,%xmm1
    testl $2,24(%rsp)
    jz 19f
    cvtsi2sdl 32(%rsp),%xmm0
    cvtsi2sdl 36(%rsp),%xmm1
    testl $2048,24(%rsp)
    jz 18f
    movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
    mulsd 48(%rsp),%xmm0
    mulsd 56(%rsp),%xmm1
    addsd %xmm1,%xmm0
    mulsd 64(%rsp),%xmm2
    mulsd 72(%rsp),%xmm3
    addsd %xmm3,%xmm2
    movapd %xmm2,%xmm1
18: movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
    mulsd (%rbx),%xmm0
    mulsd 8(%rbx),%xmm1
    addsd %xmm1,%xmm0
    mulsd 16(%rbx),%xmm2
    mulsd 24(%rbx),%xmm3
    addsd %xmm3,%xmm2
    movapd %xmm2,%xmm1
19: addsd 32(%rbx),%xmm0
    addsd 40(%rbx),%xmm1
    testl $4,24(%rsp)
    jz 191f
    cvtsd2si %xmm0,%eax
    cvtsi2sd %eax,%xmm0
    cvtsd2si %xmm1,%eax
    cvtsi2sd %eax,%xmm1
191: movsd %xmm0,96(%rbx)
    movsd %xmm1,104(%rbx)
    mov .Lf_point_count(%rip),%eax
    mov %eax,40(%rsp)
    mov 28(%rsp),%edi
    mov 0(%rsp),%esi
    inc %esi
    call .Lf_outline
    test %rax,%rax
    js .Lf_outline_done
    testl $2,24(%rsp)
    jnz 22f
    # Match an existing parent point to a point in the newly appended child.
    mov 32(%rsp),%eax
    add 20(%rsp),%eax
    cmp 40(%rsp),%eax
    jae .Lf_outline_invalid
    imul $24,%rax,%rax
    lea .Lf_points(%rip),%rdi
    movsd (%rdi,%rax),%xmm0
    movsd 8(%rdi,%rax),%xmm1
    mov 36(%rsp),%eax
    add 40(%rsp),%eax
    cmp .Lf_point_count(%rip),%eax
    jae .Lf_outline_invalid
    imul $24,%rax,%rax
    subsd (%rdi,%rax),%xmm0
    subsd 8(%rdi,%rax),%xmm1
    mov 40(%rsp),%eax
    mov .Lf_point_count(%rip),%ecx
    sub %eax,%ecx
    imul $24,%rax,%rax
    add %rax,%rdi
21: movsd (%rdi),%xmm2
    movsd 8(%rdi),%xmm3
    addsd %xmm0,%xmm2
    addsd %xmm1,%xmm3
    movsd %xmm2,(%rdi)
    movsd %xmm3,8(%rdi)
    add $24,%rdi
    loop 21b
22: testl $32,24(%rsp)
    jnz .Lf_component
    testl $256,24(%rsp)
    jz .Lf_outline_ok
    lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
    mov %r12,%rdi
    call .Lf_u16
    lea 2(%r12,%rax),%rax
    cmp %r13,%rax
    ja .Lf_outline_invalid
.Lf_outline_ok:
    xor %eax,%eax
    jmp .Lf_outline_done
.Lf_outline_invalid:
    mov $-22,%rax
.Lf_outline_done:
    add $176,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Emit directed edge from xmm0/xmm1 to xmm2/xmm3, all in baseline pixels.
# Quantize to 26.6 after subtracting the bitmap origin.
.Lf_edge:
    cvtsi2sdl .Lf_left(%rip),%xmm4
    cvtsi2sdl .Lf_ymin(%rip),%xmm5
    subsd %xmm4,%xmm0
    subsd %xmm5,%xmm1
    subsd %xmm4,%xmm2
    subsd %xmm5,%xmm3
    mulsd .Lf_64(%rip),%xmm0
    mulsd .Lf_64(%rip),%xmm1
    mulsd .Lf_64(%rip),%xmm2
    mulsd .Lf_64(%rip),%xmm3
    cvtsd2si %xmm0,%eax
    cvtsd2si %xmm1,%ecx
    cvtsd2si %xmm2,%edx
    cvtsd2si %xmm3,%esi
    cmp %ecx,%esi
    je 9f
    mov $1,%r8d
    ja 1f
    xchg %eax,%edx
    xchg %ecx,%esi
    mov $-1,%r8d
1:  mov .Lf_edge_count(%rip),%r9d
    cmp $FONT_MAX_EDGES,%r9d
    jae 8f
    imul $24,%r9,%r9
    lea .Lf_edges(%rip),%rdi
    add %r9,%rdi
    mov %eax,(%rdi)
    mov %ecx,4(%rdi)
    sub %eax,%edx
    mov %edx,8(%rdi)
    mov %esi,12(%rdi)
    sub %ecx,%esi
    mov %esi,16(%rdi)
    mov %r8d,20(%rdi)
    incl .Lf_edge_count(%rip)
9:  xor %eax,%eax
    ret
8:  mov $-7,%rax
    ret

# Adaptive quadratic subdivision, <=0.25 pixel chord error, recursion<=10.
# xmm0/1=start, xmm2/3=control, xmm4/5=end, edi=depth.
.Lf_quad:
    sub $104,%rsp
    mov %edi,96(%rsp)
    movsd %xmm0,0(%rsp)
    movsd %xmm1,8(%rsp)
    movsd %xmm2,16(%rsp)
    movsd %xmm3,24(%rsp)
    movsd %xmm4,32(%rsp)
    movsd %xmm5,40(%rsp)
    cmp $10,%edi
    jae 1f
    movapd %xmm2,%xmm6
    addsd %xmm2,%xmm6
    subsd %xmm0,%xmm6
    subsd %xmm4,%xmm6
    andpd .Lf_abs_mask(%rip),%xmm6
    movapd %xmm3,%xmm7
    addsd %xmm3,%xmm7
    subsd %xmm1,%xmm7
    subsd %xmm5,%xmm7
    andpd .Lf_abs_mask(%rip),%xmm7
    addsd %xmm7,%xmm6
    comisd .Lf_one(%rip),%xmm6
    ja 2f
1:  movapd %xmm4,%xmm2
    movapd %xmm5,%xmm3
    call .Lf_edge
    jmp 4f
2:  addsd %xmm2,%xmm0
    addsd %xmm3,%xmm1
    addsd %xmm4,%xmm2
    addsd %xmm5,%xmm3
    mulsd .Lf_half(%rip),%xmm0
    mulsd .Lf_half(%rip),%xmm1
    mulsd .Lf_half(%rip),%xmm2
    mulsd .Lf_half(%rip),%xmm3
    movsd %xmm0,48(%rsp)
    movsd %xmm1,56(%rsp)
    movsd %xmm2,64(%rsp)
    movsd %xmm3,72(%rsp)
    addsd %xmm0,%xmm2
    addsd %xmm1,%xmm3
    mulsd .Lf_half(%rip),%xmm2
    mulsd .Lf_half(%rip),%xmm3
    movsd %xmm2,80(%rsp)
    movsd %xmm3,88(%rsp)
    movapd %xmm2,%xmm4
    movapd %xmm3,%xmm5
    movsd 48(%rsp),%xmm2
    movsd 56(%rsp),%xmm3
    movsd 0(%rsp),%xmm0
    movsd 8(%rsp),%xmm1
    inc %edi
    call .Lf_quad
    test %rax,%rax
    js 4f
    movsd 80(%rsp),%xmm0
    movsd 88(%rsp),%xmm1
    movsd 64(%rsp),%xmm2
    movsd 72(%rsp),%xmm3
    movsd 32(%rsp),%xmm4
    movsd 40(%rsp),%xmm5
    mov 96(%rsp),%edi
    inc %edi
    call .Lf_quad
4:  add $104,%rsp
    ret

.Lf_build_edges:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $64,%rsp
    xor %r12d,%r12d
    xor %r13d,%r13d
    movl $0,.Lf_edge_count(%rip)
1:  cmp .Lf_contour_count(%rip),%r12d
    jae 9f
    lea .Lf_contours(%rip),%rax
    mov (%rax,%r12,4),%r14d
    imul $24,%r13,%rax
    lea .Lf_points(%rip),%rbx
    add %rax,%rbx
    imul $24,%r14,%rax
    lea .Lf_points(%rip),%r15
    add %rax,%r15
    movsd (%rbx),%xmm0
    movsd 8(%rbx),%xmm1
    mov %r14d,%eax
    sub %r13d,%eax
    inc %eax
    mov %eax,48(%rsp)
    testl $1,16(%rbx)
    jz 2f
    add $24,%rbx
    decl 48(%rsp)
    jmp 4f
2:  testl $1,16(%r15)
    jz 3f
    movsd (%r15),%xmm0
    movsd 8(%r15),%xmm1
    decl 48(%rsp)
    jmp 4f
3:  addsd (%r15),%xmm0
    addsd 8(%r15),%xmm1
    mulsd .Lf_half(%rip),%xmm0
    mulsd .Lf_half(%rip),%xmm1
4:  movsd %xmm0,0(%rsp) # contour start
    movsd %xmm1,8(%rsp)
    movsd %xmm0,16(%rsp) # current
    movsd %xmm1,24(%rsp)
5:  cmpl $0,48(%rsp)
    je 8f
    movsd 16(%rsp),%xmm0
    movsd 24(%rsp),%xmm1
    movsd (%rbx),%xmm2
    movsd 8(%rbx),%xmm3
    testl $1,16(%rbx)
    jz 6f
    movsd %xmm2,16(%rsp)
    movsd %xmm3,24(%rsp)
    call .Lf_edge
    test %rax,%rax
    js 10f
    add $24,%rbx
    decl 48(%rsp)
    jmp 5b
6:  cmpl $2,16(%rbx)
    jne 60f
    cmpl $3,48(%rsp)
    jb 11f
    cmpl $2,40(%rbx)
    jne 11f
    cmpl $1,64(%rbx)
    jne 11f
    movsd 24(%rbx),%xmm4
    movsd 32(%rbx),%xmm5
    movsd 48(%rbx),%xmm6
    movsd 56(%rbx),%xmm7
    movsd %xmm6,16(%rsp)
    movsd %xmm7,24(%rsp)
    xor %edi,%edi
    call .Lf_cubic
    test %rax,%rax
    js 10f
    add $72,%rbx
    subl $3,48(%rsp)
    jmp 5b
60: cmpl $1,48(%rsp)
    jne 61f
    movsd 0(%rsp),%xmm4
    movsd 8(%rsp),%xmm5
    jmp 7f
61: movsd 24(%rbx),%xmm4
    movsd 32(%rbx),%xmm5
    testl $1,40(%rbx)
    jz 62f
    add $24,%rbx
    decl 48(%rsp)
    jmp 7f
62: addsd %xmm2,%xmm4
    addsd %xmm3,%xmm5
    mulsd .Lf_half(%rip),%xmm4
    mulsd .Lf_half(%rip),%xmm5
7:  movsd %xmm4,16(%rsp)
    movsd %xmm5,24(%rsp)
    xor %edi,%edi
    call .Lf_quad
    test %rax,%rax
    js 10f
    add $24,%rbx
    decl 48(%rsp)
    jmp 5b
8:  movsd 16(%rsp),%xmm0
    movsd 24(%rsp),%xmm1
    movsd 0(%rsp),%xmm2
    movsd 8(%rsp),%xmm3
    call .Lf_edge
    test %rax,%rax
    js 10f
    lea 1(%r14),%r13d
    inc %r12d
    jmp 1b
9:  xor %eax,%eax
    jmp 10f
11: mov $-22,%rax
10: add $64,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Cubic de Casteljau subdivision with bounded recursion and the same pixel
# flatness criterion as quadratic outlines. xmm0..7 hold four x/y points.
.Lf_cubic:
    sub $168,%rsp
    mov %edi,160(%rsp)
    movsd %xmm0,0(%rsp)
    movsd %xmm1,8(%rsp)
    movsd %xmm2,16(%rsp)
    movsd %xmm3,24(%rsp)
    movsd %xmm4,32(%rsp)
    movsd %xmm5,40(%rsp)
    movsd %xmm6,48(%rsp)
    movsd %xmm7,56(%rsp)
    cmp $10,%edi
    jae 1f
    movapd %xmm2,%xmm8
    addsd %xmm2,%xmm8
    addsd %xmm2,%xmm8
    subsd %xmm0,%xmm8
    subsd %xmm0,%xmm8
    subsd %xmm6,%xmm8
    andpd .Lf_abs_mask(%rip),%xmm8
    movapd %xmm3,%xmm9
    addsd %xmm3,%xmm9
    addsd %xmm3,%xmm9
    subsd %xmm1,%xmm9
    subsd %xmm1,%xmm9
    subsd %xmm7,%xmm9
    andpd .Lf_abs_mask(%rip),%xmm9
    addsd %xmm9,%xmm8
    comisd .Lf_one(%rip),%xmm8
    ja 2f
    movapd %xmm4,%xmm8
    addsd %xmm4,%xmm8
    addsd %xmm4,%xmm8
    subsd %xmm6,%xmm8
    subsd %xmm6,%xmm8
    subsd %xmm0,%xmm8
    andpd .Lf_abs_mask(%rip),%xmm8
    movapd %xmm5,%xmm9
    addsd %xmm5,%xmm9
    addsd %xmm5,%xmm9
    subsd %xmm7,%xmm9
    subsd %xmm7,%xmm9
    subsd %xmm1,%xmm9
    andpd .Lf_abs_mask(%rip),%xmm9
    addsd %xmm9,%xmm8
    comisd .Lf_one(%rip),%xmm8
    ja 2f
1:  movapd %xmm6,%xmm2
    movapd %xmm7,%xmm3
    call .Lf_edge
    jmp 4f
2:  addsd %xmm2,%xmm0
    addsd %xmm3,%xmm1
    addsd %xmm4,%xmm2
    addsd %xmm5,%xmm3
    addsd %xmm6,%xmm4
    addsd %xmm7,%xmm5
    mulsd .Lf_half(%rip),%xmm0
    mulsd .Lf_half(%rip),%xmm1
    mulsd .Lf_half(%rip),%xmm2
    mulsd .Lf_half(%rip),%xmm3
    mulsd .Lf_half(%rip),%xmm4
    mulsd .Lf_half(%rip),%xmm5
    movsd %xmm0,64(%rsp)
    movsd %xmm1,72(%rsp)
    movsd %xmm2,80(%rsp)
    movsd %xmm3,88(%rsp)
    movsd %xmm4,96(%rsp)
    movsd %xmm5,104(%rsp)
    addsd %xmm2,%xmm0
    addsd %xmm3,%xmm1
    addsd %xmm4,%xmm2
    addsd %xmm5,%xmm3
    mulsd .Lf_half(%rip),%xmm0
    mulsd .Lf_half(%rip),%xmm1
    mulsd .Lf_half(%rip),%xmm2
    mulsd .Lf_half(%rip),%xmm3
    movsd %xmm0,112(%rsp)
    movsd %xmm1,120(%rsp)
    movsd %xmm2,128(%rsp)
    movsd %xmm3,136(%rsp)
    addsd %xmm0,%xmm2
    addsd %xmm1,%xmm3
    mulsd .Lf_half(%rip),%xmm2
    mulsd .Lf_half(%rip),%xmm3
    movsd %xmm2,144(%rsp)
    movsd %xmm3,152(%rsp)
    movapd %xmm2,%xmm6
    movapd %xmm3,%xmm7
    movsd 112(%rsp),%xmm4
    movsd 120(%rsp),%xmm5
    movsd 64(%rsp),%xmm2
    movsd 72(%rsp),%xmm3
    movsd 0(%rsp),%xmm0
    movsd 8(%rsp),%xmm1
    inc %edi
    call .Lf_cubic
    test %rax,%rax
    js 4f
    movsd 144(%rsp),%xmm0
    movsd 152(%rsp),%xmm1
    movsd 128(%rsp),%xmm2
    movsd 136(%rsp),%xmm3
    movsd 96(%rsp),%xmm4
    movsd 104(%rsp),%xmm5
    movsd 48(%rsp),%xmm6
    movsd 56(%rsp),%xmm7
    mov 160(%rsp),%edi
    inc %edi
    call .Lf_cubic
4:  add $168,%rsp
    ret

# Nonzero winding scan conversion, four samples per axis (16-level coverage).
.Lf_scan:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov .Lf_bitmap(%rip),%rbx
    mov .Lf_height(%rip),%eax
    shl $2,%eax
    mov %eax,0(%rsp)
    xor %r12d,%r12d
1:  cmp 0(%rsp),%r12d
    jae 9f
    mov %r12d,%r13d
    shl $4,%r13d
    add $8,%r13d
    lea .Lf_edges(%rip),%r14
    mov .Lf_edge_count(%rip),%r15d
    movl $0,4(%rsp)
2:  test %r15d,%r15d
    jz 4f
    cmp 4(%r14),%r13d
    jl 3f
    cmp 12(%r14),%r13d
    jge 3f
    mov %r13d,%eax
    sub 4(%r14),%eax
    movslq 8(%r14),%rdx
    imul %rdx,%rax
    cqto
    movslq 16(%r14),%rdi
    idiv %rdi
    add (%r14),%eax
    # First covered x sample is ceil((intersection-8)/16).
    add $7,%eax
    sar $4,%eax
    mov 20(%r14),%edx
    shl $32,%rdx
    mov %eax,%eax
    or %rdx,%rax
    lea .Lf_crossings(%rip),%rdi
    mov 4(%rsp),%ecx
    # Insertion sort keeps signed x and winding together.
21: test %ecx,%ecx
    jz 22f
    mov -8(%rdi,%rcx,8),%rdx
    cmp %eax,%edx
    jle 22f
    mov %rdx,(%rdi,%rcx,8)
    dec %ecx
    jmp 21b
22: mov %rax,(%rdi,%rcx,8)
    incl 4(%rsp)
3:  add $24,%r14
    dec %r15d
    jmp 2b
4:  xor %r14d,%r14d # winding
    xor %r15d,%r15d # crossing index
    xor %r13d,%r13d # previous crossing
5:  cmp 4(%rsp),%r15d
    jae 8f
    lea .Lf_crossings(%rip),%rdi
    mov (%rdi,%r15,8),%rax
    mov %eax,%edx
    sar $32,%rax
    mov %eax,8(%rsp)
    mov %edx,12(%rsp)
    test %r14d,%r14d
    jz 7f
    xor %eax,%eax
    test %r13d,%r13d
    cmovs %eax,%r13d
    mov .Lf_width(%rip),%eax
    shl $2,%eax
    cmp %eax,%edx
    cmovg %eax,%edx
    mov %r12d,%eax
    shr $2,%eax
    imul .Lf_width(%rip),%eax
    lea (%rbx,%rax),%rdi
6:  cmp %edx,%r13d
    jge 7f
    mov %r13d,%ecx
    shr $2,%ecx
    movzbl (%rdi,%rcx),%eax
    add $16,%eax
    cmp $255,%eax
    jbe 61f
    mov $255,%eax
61: mov %al,(%rdi,%rcx)
    inc %r13d
    jmp 6b
7:  add 8(%rsp),%r14d
    mov 12(%rsp),%r13d
    inc %r15d
    jmp 5b
8:  inc %r12d
    jmp 1b
9:  add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

font_raster:
    mov $0xffffff,%r8d
font_raster_color:
    cmpl $0,.Lb_rendering(%rip)
    jne 1001f
    or $0xff000000,%r8d
    mov %r8d,.Lb_foreground(%rip)
1001:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    and $5,%ecx
    mov %ecx,%r14d
    cmp $4,%edx
    jb .Lf_raster_invalid
    cmp $256,%edx
    ja .Lf_raster_invalid
    cmp F_GLYPHS(%rbx),%esi
    jae .Lf_raster_invalid
    cmpl $0,.Lb_rendering(%rip)
    jne 1001f
    call .Lb_color_raster
    test %rax,%rax
    jns .Lf_raster_done
    cmp $-2,%rax
    jne .Lf_raster_done
1001:
    lea .Lf_cache(%rip),%r15
    mov .Lf_cache_count(%rip),%r8d
1:  test %r8d,%r8d
    jz 2f
    cmp (%r15),%rbx
    jne 11f
    cmp 8(%r15),%r12d
    jne 11f
    cmp 12(%r15),%r13d
    jne 11f
    cmp 16(%r15),%r14d
    je .Lf_raster_cached
11: add $64,%r15
    dec %r8d
    jmp 1b
2:  mov %rbx,.Lf_current_face(%rip)
    mov %r12d,.Lf_current_glyph(%rip)
    mov %r13d,.Lf_current_px(%rip)
    mov %r14d,.Lf_current_style(%rip)
    movl $0,.Lf_point_count(%rip)
    movl $0,.Lf_contour_count(%rip)
    movl $4096,.Lf_outline_budget(%rip)
    cvtsi2sd %r13d,%xmm0
    cvtsi2sdl F_UPM(%rbx),%xmm1
    divsd %xmm1,%xmm0
    lea .Lf_matrices(%rip),%rdi
    movsd %xmm0,(%rdi)
    pxor %xmm1,%xmm1
    movsd %xmm1,8(%rdi)
    movsd %xmm1,16(%rdi)
    movsd %xmm1,32(%rdi)
    movsd %xmm1,40(%rdi)
    test $4,%r14d
    jz 21f
    movapd %xmm0,%xmm1
    mulsd .Lf_slant(%rip),%xmm1
    movsd %xmm1,8(%rdi)
21: xorpd .Lf_sign_mask(%rip),%xmm0
    movsd %xmm0,24(%rdi)
    cmpq $0,F_GLYF(%rbx)
    jne 22f
    mov %rbx,%rdi
    mov %r12d,%esi
    call .Lc_outline
    jmp 23f
22:
    mov %r12d,%edi
    xor %esi,%esi
    call .Lf_outline
23:
    test %rax,%rax
    js .Lf_raster_done
    movl $0,.Lf_width(%rip)
    movl $0,.Lf_height(%rip)
    movl $0,.Lf_left(%rip)
    movl $0,.Lf_ymin(%rip)
    mov .Lf_point_count(%rip),%ecx
    test %ecx,%ecx
    jz 4f
    lea .Lf_points(%rip),%rdi
    movsd (%rdi),%xmm0
    movsd 8(%rdi),%xmm1
    movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
3:  minsd (%rdi),%xmm0
    minsd 8(%rdi),%xmm1
    maxsd (%rdi),%xmm2
    maxsd 8(%rdi),%xmm3
    add $24,%rdi
    loop 3b
    movapd %xmm0,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja .Lf_raster_too_big
    movapd %xmm1,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja .Lf_raster_too_big
    movapd %xmm2,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja .Lf_raster_too_big
    movapd %xmm3,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja .Lf_raster_too_big
    # floor(min), ceil(max), without requiring SSE4.1.
    cvttsd2si %xmm0,%eax
    cvtsi2sd %eax,%xmm4
    comisd %xmm0,%xmm4
    jbe 31f
    dec %eax
31: mov %eax,.Lf_left(%rip)
    cvttsd2si %xmm1,%eax
    cvtsi2sd %eax,%xmm4
    comisd %xmm1,%xmm4
    jbe 32f
    dec %eax
32: mov %eax,.Lf_ymin(%rip)
    cvttsd2si %xmm2,%eax
    cvtsi2sd %eax,%xmm4
    comisd %xmm2,%xmm4
    jae 33f
    inc %eax
33: sub .Lf_left(%rip),%eax
    test $1,%r14d
    jz 34f
    inc %eax
34: cmp $512,%eax
    ja .Lf_raster_too_big
    mov %eax,.Lf_width(%rip)
    cvttsd2si %xmm3,%eax
    cvtsi2sd %eax,%xmm4
    comisd %xmm3,%xmm4
    jae 35f
    inc %eax
35: sub .Lf_ymin(%rip),%eax
    cmp $512,%eax
    ja .Lf_raster_too_big
    mov %eax,.Lf_height(%rip)
4:  mov .Lf_width(%rip),%r12d
    imul .Lf_height(%rip),%r12d
    cmpq $0,.Lf_cache_data(%rip)
    jne 5f
    mov $9,%eax
    xor %edi,%edi
    mov $FONT_CACHE_SIZE,%esi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js .Lf_raster_done
    mov %rax,.Lf_cache_data(%rip)
5:  mov .Lf_cache_used(%rip),%eax
    add %r12d,%eax
    cmp $FONT_CACHE_SIZE,%eax
    ja 51f
    cmpl $FONT_CACHE_ENTRIES,.Lf_cache_count(%rip)
    jb 52f
51: movl $0,.Lf_cache_used(%rip)
    movl $0,.Lf_cache_count(%rip)
52: mov .Lf_cache_data(%rip),%rdi
    mov .Lf_cache_used(%rip),%eax
    add %rax,%rdi
    mov %rdi,.Lf_bitmap(%rip)
    mov %r12d,%ecx
    xor %eax,%eax
    rep stosb
    test %r12d,%r12d
    jz 7f
    call .Lf_build_edges
    test %rax,%rax
    js .Lf_raster_done
    call .Lf_scan
    test $1,%r14d
    jz 7f
    # One-pixel horizontal dilation; iterate backwards to preserve source alpha.
    mov .Lf_height(%rip),%ecx
    mov .Lf_width(%rip),%edx
    mov .Lf_bitmap(%rip),%rdi
6:  mov %edx,%esi
    dec %esi
61: test %esi,%esi
    jz 62f
    movzbl -1(%rdi,%rsi),%eax
    cmp (%rdi,%rsi),%al
    jbe 611f
    mov %al,(%rdi,%rsi)
611: dec %esi
    jmp 61b
62: add %rdx,%rdi
    loop 6b
7:  mov .Lf_cache_count(%rip),%eax
    shl $6,%eax
    lea .Lf_cache(%rip),%r15
    add %rax,%r15
    mov %rbx,(%r15)
    mov .Lf_current_glyph(%rip),%eax
    mov %eax,8(%r15)
    mov %r13d,12(%r15)
    mov %r14d,16(%r15)
    mov .Lf_bitmap(%rip),%rax
    mov %rax,24(%r15)
    mov .Lf_width(%rip),%eax
    mov %eax,32(%r15)
    mov %eax,40(%r15)
    mov .Lf_height(%rip),%eax
    mov %eax,36(%r15)
    mov .Lf_left(%rip),%eax
    mov %eax,44(%r15)
    mov .Lf_ymin(%rip),%eax
    neg %eax
    mov %eax,48(%r15)
    mov %rbx,%rdi
    mov .Lf_current_glyph(%rip),%esi
    call .Lf_advance
    mov %rbx,%rdi
    mov %r13d,%esi
    call .Lf_scale_ceil
    mov %eax,52(%r15)
    movl $0,56(%r15) # descriptor.format: grayscale A8
    add %r12d,.Lf_cache_used(%rip)
    incl .Lf_cache_count(%rip)
.Lf_raster_cached:
    lea 24(%r15),%rax
    jmp .Lf_raster_done
.Lf_raster_invalid:
    mov $-22,%rax
    jmp .Lf_raster_done
.Lf_raster_too_big:
    mov $-7,%rax
    jmp .Lf_raster_done
.Lf_raster_unsupported:
    mov $-95,%rax
.Lf_raster_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.include "asm/font_cff.inc"
.include "asm/font_bitmap.inc"
.section .rodata
.Lf_tags:
    .ascii "headmaxphheahmtxcmaplocaglyfGSUBGPOSCFF GDEFkernCOLRCPALCBDTCBLCsbixname"
.balign 8
.Lf_one: .double 1.0
.Lf_half: .double 0.5
.Lf_slant: .double 0.2
.Lf_64: .double 64.0
.Lf_zero: .double 0.0
.Lf_f2scale: .double 0.00006103515625
.balign 16
.Lf_abs_mask: .quad 0x7fffffffffffffff,0x7fffffffffffffff
.Lf_sign_mask: .quad 0x8000000000000000,0
.section .bss
.balign 16
.Lf_faces: .skip FONT_FACE_SIZE*FONT_MAX_FACES
.Lf_cache_count: .skip 4
.Lf_cache_used: .skip 4
.Lf_cache_data: .skip 8
.Lf_cache: .skip FONT_CACHE_ENTRIES*64
.Lf_current_face: .skip 8
.Lf_current_glyph: .skip 4
.Lf_current_px: .skip 4
.Lf_current_style: .skip 4
.Lf_outline_budget: .skip 4
.Lf_point_count: .skip 4
.Lf_contour_count: .skip 4
.Lf_edge_count: .skip 4
.Lf_width: .skip 4
.Lf_height: .skip 4
.Lf_left: .skip 4
.Lf_ymin: .skip 4
.balign 8
.Lf_bitmap: .skip 8
.Lf_matrices: .skip 17*64
.Lf_points: .skip FONT_MAX_POINTS*24
.Lf_contours: .skip FONT_MAX_CONTOURS*4
.Lf_edges: .skip FONT_MAX_EDGES*24
.Lf_crossings: .skip FONT_MAX_EDGES*8
.section .note.GNU-stack,"",@progbits
