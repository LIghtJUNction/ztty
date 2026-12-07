# Center-aligned bilinear filtering for straight RGBA8 sources. The four
# samples are premultiplied before interpolation so transparent RGB cannot
# bleed into visible edges. Q8 phases and 8-bit premultiplied channels keep
# the bounded per-row maps compact; no resized image allocation is needed.
.section .ztty.optional_text,"ax",@progbits
.global gfx_filter_axis,gfx_filter_sample,gfx_filter_blend

# edi=destination position, esi=source extent, edx=destination extent.
# eax packs the clamped source index in bits 0..15 and Q8 phase in 16..23.
gfx_filter_axis:
    cmp $1,%esi
    jbe .Lfilter_axis_zero
    mov %edx,%ecx
    shl $1,%rcx
    mov %edi,%eax
    lea 1(%rax,%rax),%rax
    mov %esi,%r8d
    imul %r8,%rax
    shl $8,%rax
    xor %edx,%edx
    div %rcx
    sub $128,%rax
    jle .Lfilter_axis_zero
    dec %r8d
    mov %r8,%rcx
    shl $8,%rcx
    cmp %rcx,%rax
    jae .Lfilter_axis_last
    mov %eax,%edx
    and $255,%edx
    shl $16,%edx
    shr $8,%eax
    or %edx,%eax
    ret
.Lfilter_axis_last:
    mov %r8d,%eax
    ret
.Lfilter_axis_zero:
    xor %eax,%eax
    ret

.macro filter_premultiply vector
    punpcklbw %xmm7,\vector
    pshuflw $255,\vector,%xmm4
    pinsrw $3,%eax,%xmm4
    pmullw %xmm4,\vector
    paddw %xmm6,\vector
    movdqa \vector,%xmm4
    psrlw $8,%xmm4
    paddw %xmm4,\vector
    psrlw $8,\vector
.endm

# rdi/rsi=top/bottom source row at the crop's left edge, edx=packed x,
# ecx=crop width, r8d=Q8 y phase. Return premultiplied 0xAARRGGBB in eax.
# Both rows and both x samples are clamped to the selected source crop.
gfx_filter_sample:
    mov %edx,%eax
    and $65535,%eax
    lea (,%rax,4),%rax
    lea 4(%rax),%r9
    lea (,%rcx,4),%rcx
    cmp %rcx,%r9
    cmovae %rax,%r9
    movd (%rdi,%rax),%xmm0
    movd (%rdi,%r9),%xmm1
    movd (%rsi,%rax),%xmm2
    movd (%rsi,%r9),%xmm3
    pxor %xmm7,%xmm7
    movdqa .Lfilter_round(%rip),%xmm6
    mov $255,%eax
    filter_premultiply %xmm0
    filter_premultiply %xmm1
    filter_premultiply %xmm2
    filter_premultiply %xmm3
    shr $16,%edx
    movd %edx,%xmm4
    pshuflw $0,%xmm4,%xmm4
    movdqa .Lfilter_one(%rip),%xmm5
    psubw %xmm4,%xmm5
    pmullw %xmm5,%xmm0
    pmullw %xmm4,%xmm1
    paddw %xmm1,%xmm0
    paddw %xmm6,%xmm0
    psrlw $8,%xmm0
    pmullw %xmm5,%xmm2
    pmullw %xmm4,%xmm3
    paddw %xmm3,%xmm2
    paddw %xmm6,%xmm2
    psrlw $8,%xmm2
    movd %r8d,%xmm4
    pshuflw $0,%xmm4,%xmm4
    movdqa .Lfilter_one(%rip),%xmm5
    psubw %xmm4,%xmm5
    pmullw %xmm5,%xmm0
    pmullw %xmm4,%xmm2
    paddw %xmm2,%xmm0
    paddw %xmm6,%xmm0
    psrlw $8,%xmm0
    pshuflw $198,%xmm0,%xmm0
    packuswb %xmm7,%xmm0
    movd %xmm0,%eax
    ret

# rdi=destination pixel, esi=premultiplied 0xAARRGGBB source.
# Source-over keeps the native frontend's premultiplied destination format.
gfx_filter_blend:
    mov %esi,%eax
    shr $24,%eax
    test %eax,%eax
    jz .Lfilter_blend_done
    cmp $255,%eax
    je .Lfilter_blend_opaque
    mov $255,%ecx
    sub %eax,%ecx
    pxor %xmm3,%xmm3
    movd %ecx,%xmm2
    pshuflw $0,%xmm2,%xmm2
    movd (%rdi),%xmm0
    punpcklbw %xmm3,%xmm0
    pmullw %xmm2,%xmm0
    paddw .Lfilter_round(%rip),%xmm0
    movdqa %xmm0,%xmm2
    psrlw $8,%xmm2
    paddw %xmm2,%xmm0
    psrlw $8,%xmm0
    movd %esi,%xmm1
    punpcklbw %xmm3,%xmm1
    paddw %xmm1,%xmm0
    packuswb %xmm3,%xmm0
    movd %xmm0,(%rdi)
.Lfilter_blend_done:
    ret
.Lfilter_blend_opaque:
    mov %esi,(%rdi)
    ret

.section .rodata
.balign 16
.Lfilter_round: .short 128,128,128,128,128,128,128,128
.Lfilter_one: .short 256,256,256,256,256,256,256,256
.section .note.GNU-stack,"",@progbits
