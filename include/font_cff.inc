# CFF1 INDEX/DICT reader and Type2 interpreter. Included by font.s.
# File bounds, operand/call stacks, hint masks, and instruction work are bounded.
.section .text

# Read a 1..4-byte unsigned big-endian INDEX offset (rdi/ecx).
.Lc_offset:
    xor %eax,%eax
1:  shl $8,%eax
    movzbl (%rdi),%r11d
    or %r11d,%eax
    inc %rdi
    loop 1b
    ret

# INDEX at rdi, end rsi, item edx -> rax=ptr, rcx=len,r8=next,r9=count.
# A zero-count INDEX returns ptr=0,len=0. The requested item must otherwise exist.
.Lc_index:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rsi,%r12
    mov %edx,%r13d
    lea 2(%rdi),%rax
    cmp %r12,%rax
    ja 8f
    call .Lf_u16
    mov %eax,%r9d
    test %eax,%eax
    jnz 1f
    lea 2(%rbx),%r8
    xor %eax,%eax
    xor %ecx,%ecx
    jmp 9f
1:  cmp %eax,%r13d
    jae 8f
    lea 3(%rbx),%rax
    cmp %r12,%rax
    ja 8f
    movzbl 2(%rbx),%r14d
    lea -1(%r14),%eax
    cmp $3,%eax
    ja 8f
    lea 1(%r9),%eax
    imul %r14d,%eax
    lea 3(%rbx,%rax),%r15
    cmp %r12,%r15
    ja 8f
    lea 3(%rbx),%rdi
    mov %r14d,%ecx
    call .Lc_offset
    cmp $1,%eax
    jne 8f
    mov %r9d,%eax
    imul %r14d,%eax
    lea 3(%rbx,%rax),%rdi
    mov %r14d,%ecx
    call .Lc_offset
    test %eax,%eax
    jz 8f
    lea -1(%r15,%rax),%r8
    cmp %r12,%r8
    ja 8f
    mov %r13d,%eax
    imul %r14d,%eax
    lea 3(%rbx,%rax),%rdi
    mov %r14d,%ecx
    call .Lc_offset
    test %eax,%eax
    jz 8f
    mov %eax,%r10d
    mov %r14d,%ecx
    call .Lc_offset
    cmp %r10d,%eax
    jb 8f
    lea -1(%r15,%rax),%rcx
    cmp %r8,%rcx
    ja 8f
    lea -1(%r15,%r10),%rax
    sub %rax,%rcx
    jmp 9f
8:  mov $-22,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# DICT -> selected integer fields in .Lc_dict, other entries are validated/skipped.
.Lc_dict_parse:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    lea .Lc_dict(%rip),%rdi
    xor %eax,%eax
    mov $8,%ecx
    rep stosq
    xor %r14d,%r14d
    lea .Lc_dstack(%rip),%rbx
1:  cmp %r13,%r12
    jae 7f
    movzbl (%r12),%eax
    inc %r12
    cmp $28,%eax
    je 2f
    cmp $29,%eax
    je 3f
    cmp $30,%eax
    je 4f
    cmp $32,%eax
    jae 5f
    cmp $12,%eax
    jne 61f
    cmp %r13,%r12
    jae 8f
    movzbl (%r12),%eax
    inc %r12
    add $0x100,%eax
    jmp 61f
2:  lea 2(%r12),%rdx
    cmp %r13,%rdx
    ja 8f
    mov %r12,%rdi
    call .Lf_s16
    add $2,%r12
    jmp 55f
3:  lea 4(%r12),%rdx
    cmp %r13,%rdx
    ja 8f
    mov %r12,%rdi
    call .Lf_u32
    add $4,%r12
    jmp 55f
4:  # DICT real values have a nibble terminator. Bound even skipped numbers.
    cmp %r13,%r12
    jae 8f
    movzbl (%r12),%eax
    inc %r12
    mov %eax,%edx
    and $15,%edx
    cmp $15,%edx
    je 41f
    shr $4,%eax
    cmp $15,%eax
    jne 4b
41: xor %eax,%eax
    jmp 55f
5:  cmp $247,%eax
    jb 51f
    cmp $255,%eax
    jae 8f
    cmp %r13,%r12
    jae 8f
    movzbl (%r12),%edx
    inc %r12
    cmp $251,%eax
    jae 52f
    sub $247,%eax
    shl $8,%eax
    lea 108(%rax,%rdx),%eax
    jmp 55f
51: sub $139,%eax
    jmp 55f
52: sub $251,%eax
    shl $8,%eax
    lea 108(%rax,%rdx),%eax
    neg %eax
55: cmp $48,%r14d
    jae 8f
    mov %eax,(%rbx,%r14,4)
    inc %r14d
    jmp 1b
61: cmp $17,%eax
    je 62f
    cmp $18,%eax
    je 63f
    cmp $0x124,%eax
    je 64f
    cmp $0x125,%eax
    je 65f
    cmp $19,%eax
    je 66f
    cmp $0x106,%eax
    je 67f
    cmp $15,%eax
    je 68f
    jmp 69f
62: cmp $1,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict(%rip)
    jmp 69f
63: cmp $2,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict+8(%rip)
    mov 4(%rbx),%eax
    mov %eax,.Lc_dict+16(%rip)
    jmp 69f
64: cmp $1,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict+24(%rip)
    jmp 69f
65: cmp $1,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict+32(%rip)
    jmp 69f
66: cmp $1,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict+40(%rip)
    jmp 69f
67: cmp $1,%r14d
    jne 8f
    cmpl $2,(%rbx)
    jne 8f
    jmp 69f
68: cmp $1,%r14d
    jne 8f
    mov (%rbx),%eax
    mov %eax,.Lc_dict+56(%rip)
69: xor %r14d,%r14d
    jmp 1b
7:  test %r14d,%r14d
    jnz 8f
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Selected Private DICT resolves its Subrs INDEX relative to itself.
.Lc_private:
    mov .Lc_dict+16(%rip),%eax
    mov .Lc_dict+8(%rip),%esi
    mov %eax,%edx
    add %rsi,%rdx
    cmp F_CFF+8(%rbx),%rdx
    ja 8f
    add F_CFF(%rbx),%rax
    mov %rax,F_PRIVATE(%rbx)
    mov %rax,%rdi
    call .Lc_dict_parse
    test %rax,%rax
    js 9f
    movl .Lc_dict+40(%rip),%eax
    test %eax,%eax
    jz 9f
    add F_PRIVATE(%rbx),%rax
    cmp .Lc_end(%rip),%rax
    jae 8f
    mov %rax,F_SUBRS(%rbx)
    xor %eax,%eax
9:  ret
8:  mov $-22,%rax
    ret

.Lc_prepare:
    push %r12
    push %r13
    mov F_CFF(%rbx),%r12
    mov F_CFF+8(%rbx),%r13
    cmp $4,%r13
    jb 8f
    cmpb $1,(%r12)
    jne 8f
    movzbl 2(%r12),%eax
    cmp $4,%eax
    jb 8f
    cmp %r13,%rax
    ja 8f
    lea (%r12,%rax),%rdi
    mov .Lc_end(%rip),%rsi
    xor %edx,%edx
    call .Lc_index # Name
    test %rax,%rax
    js 9f
    cmp $1,%r9d
    jne 8f
    mov %r8,%rdi
    mov .Lc_end(%rip),%rsi
    xor %edx,%edx
    call .Lc_index # Top DICT
    test %rax,%rax
    js 9f
    cmp $1,%r9d
    jne 8f
    mov %r8,%r13
    mov %rax,%rdi
    mov %rcx,%rsi
    call .Lc_dict_parse
    test %rax,%rax
    js 9f
    mov .Lc_dict(%rip),%eax
    test %eax,%eax
    jz 8f
    add %r12,%rax
    cmp .Lc_end(%rip),%rax
    jae 8f
    mov %rax,F_CHARSTRINGS(%rbx)
    mov .Lc_dict+24(%rip),%eax
    test %eax,%eax
    jz 1f
    add %r12,%rax
    cmp .Lc_end(%rip),%rax
    jae 8f
    mov %rax,F_FDARRAY(%rbx)
    mov .Lc_dict+32(%rip),%eax
    test %eax,%eax
    jz 8f
    add %r12,%rax
    cmp .Lc_end(%rip),%rax
    jae 8f
    mov %rax,F_FDSELECT(%rbx)
    jmp 2f
1:  call .Lc_private
    test %rax,%rax
    js 9f
2:  mov %r13,%rdi
    mov .Lc_end(%rip),%rsi
    xor %edx,%edx
    call .Lc_index # String INDEX
    test %rax,%rax
    js 9f
    mov %r8,F_GSUBRS(%rbx)
    mov %r8,%rdi
    mov .Lc_end(%rip),%rsi
    xor %edx,%edx
    call .Lc_index
    test %rax,%rax
    js 9f
    movl $1,F_CFF_READY(%rbx)
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    ret

.Lc_outline:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %esi,%r12d
    mov F_CFF(%rbx),%rax
    add F_CFF+8(%rbx),%rax
    mov %rax,.Lc_end(%rip)
    cmpl $0,F_CFF_READY(%rbx)
    jne 1f
    call .Lc_prepare
    test %rax,%rax
    js 9f
1:  mov F_FDARRAY(%rbx),%rax
    test %rax,%rax
    jz 4f
    mov F_FDSELECT(%rbx),%r13
    cmpb $0,(%r13)
    jne 2f
    lea 2(%r13,%r12),%rax
    cmp .Lc_end(%rip),%rax
    ja 8f
    movzbl 1(%r13,%r12),%edx
    jmp 3f
2:  cmpb $3,(%r13)
    jne 8f
    lea 3(%r13),%rax
    cmp .Lc_end(%rip),%rax
    ja 8f
    lea 1(%r13),%rdi
    call .Lf_u16
    test %eax,%eax
    jz 8f
    mov %eax,%r10d
    lea (%rax,%rax,2),%rax
    lea 5(%r13,%rax),%rax
    cmp .Lc_end(%rip),%rax
    ja 8f
    add $3,%r13
21: mov %r13,%rdi
    call .Lf_u16
    cmp %eax,%r12d
    jb 8f
    lea 3(%r13),%rdi
    call .Lf_u16
    cmp %eax,%r12d
    jb 22f
    add $3,%r13
    dec %r10d
    jnz 21b
    jmp 8f
22: movzbl 2(%r13),%edx
3:  mov F_FDARRAY(%rbx),%rdi
    mov .Lc_end(%rip),%rsi
    call .Lc_index
    test %rax,%rax
    js 9f
    mov %rax,%rdi
    mov %rcx,%rsi
    call .Lc_dict_parse
    test %rax,%rax
    js 9f
    movq $0,F_SUBRS(%rbx)
    call .Lc_private
    test %rax,%rax
    js 9f
4:  mov F_SUBRS(%rbx),%rax
    mov %rax,.Lc_subrs(%rip)
    mov F_GSUBRS(%rbx),%rax
    mov %rax,.Lc_gsubrs(%rip)
    mov F_CHARSTRINGS(%rbx),%rdi
    mov .Lc_end(%rip),%rsi
    mov %r12d,%edx
    call .Lc_index
    test %rax,%rax
    js 9f
    cmp F_GLYPHS(%rbx),%r9d
    jne 8f
    mov %rax,%r12
    mov %rcx,%r13
    lea .Lc_stack(%rip),%rdi
    xor %eax,%eax
    mov $(48+32),%ecx
    rep stosq
    movl $0,.Lc_count(%rip)
    movl $0,.Lc_hints(%rip)
    movl $0,.Lc_width_done(%rip)
    movl $0,.Lc_contour_open(%rip)
    movl $0,.Lc_ended(%rip)
    movl $100000,.Lc_budget(%rip)
    movq $0,.Lc_x(%rip)
    movq $0,.Lc_y(%rip)
    mov %r12,%rdi
    mov %r13,%rsi
    xor %edx,%edx
    call .Lc_run
    test %rax,%rax
    js 9f
    cmpl $1,.Lc_ended(%rip)
    jne 8f
    call .Lc_close
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lc_close:
    cmpl $0,.Lc_contour_open(%rip)
    je 2f
    mov .Lf_contour_count(%rip),%eax
    cmp $FONT_MAX_CONTOURS,%eax
    jae 8f
    mov .Lf_point_count(%rip),%edx
    dec %edx
    lea .Lf_contours(%rip),%rdi
    mov %edx,(%rdi,%rax,4)
    incl .Lf_contour_count(%rip)
    movl $0,.Lc_contour_open(%rip)
2:  xor %eax,%eax
    ret
8:  mov $-7,%rax
    ret

# Append absolute current font point transformed into pixels; edi=point flag.
.Lc_point:
    mov .Lf_point_count(%rip),%eax
    cmp $FONT_MAX_POINTS,%eax
    jae 8f
    imul $24,%rax,%rax
    lea .Lf_points(%rip),%rdx
    add %rax,%rdx
    mov %edi,16(%rdx)
    movsd .Lc_x(%rip),%xmm0
    movsd .Lc_y(%rip),%xmm1
    movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
    mulsd .Lf_matrices(%rip),%xmm0
    mulsd .Lf_matrices+8(%rip),%xmm1
    addsd %xmm1,%xmm0
    mulsd .Lf_matrices+16(%rip),%xmm2
    mulsd .Lf_matrices+24(%rip),%xmm3
    addsd %xmm3,%xmm2
    # Bound transformed coordinates before integer conversion/raster work.
    movapd %xmm0,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja 8f
    jp 8f
    movapd %xmm2,%xmm4
    andpd .Lf_abs_mask(%rip),%xmm4
    comisd .Lc_coord_limit(%rip),%xmm4
    ja 8f
    jp 8f
    movsd %xmm0,(%rdx)
    movsd %xmm2,8(%rdx)
    incl .Lf_point_count(%rip)
    xor %eax,%eax
    ret
8:  mov $-7,%rax
    ret

# Relative line from xmm0/xmm1; current contour must exist.
.Lc_line:
    cmpl $0,.Lc_contour_open(%rip)
    je 8f
    addsd .Lc_x(%rip),%xmm0
    addsd .Lc_y(%rip),%xmm1
    movsd %xmm0,.Lc_x(%rip)
    movsd %xmm1,.Lc_y(%rip)
    mov $1,%edi
    jmp .Lc_point
8:  mov $-22,%rax
    ret
# Six relative deltas in .Lc_curve; append two cubic controls then endpoint.
.Lc_curve_emit:
    push %rbx
    push %r12
    cmpl $0,.Lc_contour_open(%rip)
    je 8f
    lea .Lc_curve(%rip),%rbx
    xor %r12d,%r12d
1:  movsd (%rbx),%xmm0
    movsd 8(%rbx),%xmm1
    addsd .Lc_x(%rip),%xmm0
    addsd .Lc_y(%rip),%xmm1
    movsd %xmm0,.Lc_x(%rip)
    movsd %xmm1,.Lc_y(%rip)
    mov $2,%edi
    cmp $2,%r12d
    jne 2f
    mov $1,%edi
2:  call .Lc_point
    test %rax,%rax
    js 9f
    add $16,%rbx
    inc %r12d
    cmp $3,%r12d
    jb 1b
    jmp 9f
8:  mov $-22,%rax
9:  pop %r12
    pop %rbx
    ret

# Remove a leading optional width if count parity/arity requires it.
# edi=expected count parity (0 for stems/rmoveto,1 for h/vmoveto).
.Lc_width:
    cmpl $0,.Lc_width_done(%rip)
    jne 2f
    movl $1,.Lc_width_done(%rip)
    mov .Lc_count(%rip),%eax
    and $1,%eax
    cmp %edi,%eax
    je 2f
    mov .Lc_count(%rip),%ecx
    test %ecx,%ecx
    jz 8f
    dec %ecx
    mov %ecx,.Lc_count(%rip)
    lea .Lc_stack+8(%rip),%rsi
    lea .Lc_stack(%rip),%rdi
    rep movsq
2:  xor %eax,%eax
    ret
8:  mov $-22,%rax
    ret

.Lc_run:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    cmp $10,%edx
    jae .Lc_bad
    mov %edx,0(%rsp)
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    lea .Lc_stack(%rip),%rbx
.Lc_next:
    decl .Lc_budget(%rip)
    js .Lc_bad
    cmp %r13,%r12
    jae .Lc_bad
    movzbl (%r12),%eax
    inc %r12
    cmp $32,%eax
    jae .Lc_number
    cmp $28,%eax
    je .Lc_number
    cmp $1,%eax
    je .Lc_stem
    cmp $3,%eax
    je .Lc_stem
    cmp $18,%eax
    je .Lc_stem
    cmp $23,%eax
    je .Lc_stem
    cmp $19,%eax
    je .Lc_mask
    cmp $20,%eax
    je .Lc_mask
    cmp $4,%eax
    je .Lc_move
    cmp $21,%eax
    je .Lc_move
    cmp $22,%eax
    je .Lc_move
    cmp $5,%eax
    je .Lc_lines
    cmp $6,%eax
    je .Lc_hvline
    cmp $7,%eax
    je .Lc_hvline
    cmp $8,%eax
    je .Lc_rrcurve
    cmp $24,%eax
    je .Lc_curveline
    cmp $25,%eax
    je .Lc_linecurve
    cmp $26,%eax
    je .Lc_hhvvc
    cmp $27,%eax
    je .Lc_hhvvc
    cmp $30,%eax
    je .Lc_hvcurve
    cmp $31,%eax
    je .Lc_hvcurve
    cmp $10,%eax
    je .Lc_callsub
    cmp $29,%eax
    je .Lc_callsub
    cmp $11,%eax
    je .Lc_return
    cmp $14,%eax
    je .Lc_endchar
    cmp $12,%eax
    je .Lc_escape
    jmp .Lc_bad
.Lc_number:
    cmp $28,%eax
    je 1f
    cmp $255,%eax
    je 2f
    cmp $247,%eax
    jb 3f
    cmp %r13,%r12
    jae .Lc_bad
    movzbl (%r12),%edx
    inc %r12
    cmp $251,%eax
    jae 4f
    sub $247,%eax
    shl $8,%eax
    lea 108(%rax,%rdx),%eax
    jmp 5f
1:  lea 2(%r12),%rax
    cmp %r13,%rax
    ja .Lc_bad
    mov %r12,%rdi
    call .Lf_s16
    add $2,%r12
    jmp 5f
2:  lea 4(%r12),%rax
    cmp %r13,%rax
    ja .Lc_bad
    mov %r12,%rdi
    call .Lf_u32
    add $4,%r12
    cvtsi2sd %eax,%xmm0
    mulsd .Lc_fixed(%rip),%xmm0
    jmp .Lc_push
3:  sub $139,%eax
    jmp 5f
4:  sub $251,%eax
    shl $8,%eax
    lea 108(%rax,%rdx),%eax
    neg %eax
5:  cvtsi2sd %eax,%xmm0
.Lc_push:
    mov .Lc_count(%rip),%eax
    cmp $48,%eax
    jae .Lc_bad
    movsd %xmm0,(%rbx,%rax,8)
    incl .Lc_count(%rip)
    jmp .Lc_next
.Lc_stem:
    movl $0,4(%rsp)
    jmp 1f
.Lc_mask:
    movl $1,4(%rsp)
1:  xor %edi,%edi
    call .Lc_width
    test %rax,%rax
    js .Lc_done
    mov .Lc_count(%rip),%eax
    test $1,%eax
    jnz .Lc_bad
    shr $1,%eax
    add %eax,.Lc_hints(%rip)
    cmpl $96,.Lc_hints(%rip)
    ja .Lc_bad
    movl $0,.Lc_count(%rip)
    cmpl $0,4(%rsp)
    je .Lc_next
    mov .Lc_hints(%rip),%eax
    add $7,%eax
    shr $3,%eax
    add %rax,%r12
    cmp %r13,%r12
    ja .Lc_bad
    jmp .Lc_next
.Lc_move:
    mov %eax,%r14d
    mov $1,%edi
    cmp $21,%eax
    jne 1f
    xor %edi,%edi
1:  call .Lc_width
    test %rax,%rax
    js .Lc_done
    call .Lc_close
    test %rax,%rax
    js .Lc_done
    pxor %xmm0,%xmm0
    pxor %xmm1,%xmm1
    cmp $21,%r14d
    jne 2f
    cmpl $2,.Lc_count(%rip)
    jne .Lc_bad
    movsd (%rbx),%xmm0
    movsd 8(%rbx),%xmm1
    jmp 4f
2:  cmpl $1,.Lc_count(%rip)
    jne .Lc_bad
    cmp $4,%r14d
    jne 3f
    movsd (%rbx),%xmm1
    jmp 4f
3:  movsd (%rbx),%xmm0
4:  addsd .Lc_x(%rip),%xmm0
    addsd .Lc_y(%rip),%xmm1
    movsd %xmm0,.Lc_x(%rip)
    movsd %xmm1,.Lc_y(%rip)
    movl $1,.Lc_contour_open(%rip)
    mov $1,%edi
    call .Lc_point
    jmp .Lc_clear
.Lc_lines:
    mov .Lc_count(%rip),%r15d
    test %r15d,%r15d
    jz .Lc_bad
    test $1,%r15d
    jnz .Lc_bad
    xor %r14d,%r14d
1:  movsd (%rbx,%r14,8),%xmm0
    movsd 8(%rbx,%r14,8),%xmm1
    call .Lc_line
    test %rax,%rax
    js .Lc_done
    add $2,%r14d
    cmp %r15d,%r14d
    jb 1b
    jmp .Lc_clear
.Lc_hvline:
    mov %eax,4(%rsp)
    mov .Lc_count(%rip),%r15d
    test %r15d,%r15d
    jz .Lc_bad
    xor %r14d,%r14d
1:  pxor %xmm0,%xmm0
    pxor %xmm1,%xmm1
    cmpl $6,4(%rsp)
    jne 2f
    movsd (%rbx,%r14,8),%xmm0
    jmp 3f
2:  movsd (%rbx,%r14,8),%xmm1
3:  call .Lc_line
    test %rax,%rax
    js .Lc_done
    xorl $1,4(%rsp)
    inc %r14d
    cmp %r15d,%r14d
    jb 1b
    jmp .Lc_clear
.Lc_rrcurve:
    mov .Lc_count(%rip),%r15d
    xor %r14d,%r14d
1:  mov %r15d,%eax
    sub %r14d,%eax
    cmp $6,%eax
    jb .Lc_bad
    lea (%rbx,%r14,8),%rsi
    lea .Lc_curve(%rip),%rdi
    mov $6,%ecx
    rep movsq
    call .Lc_curve_emit
    test %rax,%rax
    js .Lc_done
    add $6,%r14d
    cmp %r15d,%r14d
    jb 1b
    jmp .Lc_clear
.Lc_curveline:
    mov .Lc_count(%rip),%r15d
    cmp $8,%r15d
    jb .Lc_bad
    sub $2,%r15d
    xor %r14d,%r14d
1:  mov %r15d,%eax
    sub %r14d,%eax
    cmp $6,%eax
    jb .Lc_bad
    lea (%rbx,%r14,8),%rsi
    lea .Lc_curve(%rip),%rdi
    mov $6,%ecx
    rep movsq
    call .Lc_curve_emit
    test %rax,%rax
    js .Lc_done
    add $6,%r14d
    cmp %r15d,%r14d
    jb 1b
    movsd (%rbx,%r14,8),%xmm0
    movsd 8(%rbx,%r14,8),%xmm1
    call .Lc_line
    jmp .Lc_clear
.Lc_linecurve:
    mov .Lc_count(%rip),%r15d
    sub $6,%r15d
    cmp $2,%r15d
    jl .Lc_bad
    test $1,%r15d
    jnz .Lc_bad
    xor %r14d,%r14d
1:  movsd (%rbx,%r14,8),%xmm0
    movsd 8(%rbx,%r14,8),%xmm1
    call .Lc_line
    test %rax,%rax
    js .Lc_done
    add $2,%r14d
    cmp %r15d,%r14d
    jb 1b
    lea (%rbx,%r14,8),%rsi
    lea .Lc_curve(%rip),%rdi
    mov $6,%ecx
    rep movsq
    call .Lc_curve_emit
    jmp .Lc_clear
.Lc_hhvvc:
    mov %eax,4(%rsp)
    mov .Lc_count(%rip),%r15d
    xor %r14d,%r14d
    pxor %xmm0,%xmm0
    test $1,%r15d
    jz 1f
    movsd (%rbx),%xmm0
    inc %r14d
1:  movsd %xmm0,8(%rsp)
2:  mov %r15d,%eax
    sub %r14d,%eax
    cmp $4,%eax
    jb .Lc_bad
    lea .Lc_curve(%rip),%rdi
    xor %eax,%eax
    mov $6,%ecx
    rep stosq
    movsd (%rbx,%r14,8),%xmm0
    movsd 8(%rbx,%r14,8),%xmm1
    movsd 16(%rbx,%r14,8),%xmm2
    movsd 24(%rbx,%r14,8),%xmm3
    movsd %xmm1,.Lc_curve+16(%rip)
    movsd %xmm2,.Lc_curve+24(%rip)
    cmpl $26,4(%rsp)
    jne 3f
    movsd 8(%rsp),%xmm4
    movsd %xmm4,.Lc_curve(%rip)
    movsd %xmm0,.Lc_curve+8(%rip)
    movsd %xmm3,.Lc_curve+40(%rip)
    jmp 4f
3:  movsd 8(%rsp),%xmm4
    movsd %xmm4,.Lc_curve+8(%rip)
    movsd %xmm0,.Lc_curve(%rip)
    movsd %xmm3,.Lc_curve+32(%rip)
4:  call .Lc_curve_emit
    test %rax,%rax
    js .Lc_done
    movq $0,8(%rsp)
    add $4,%r14d
    cmp %r15d,%r14d
    jb 2b
    jmp .Lc_clear
.Lc_hvcurve:
    mov %eax,4(%rsp)
    mov .Lc_count(%rip),%r15d
    xor %r14d,%r14d
1:  mov %r15d,%eax
    sub %r14d,%eax
    cmp $4,%eax
    jb .Lc_bad
    lea .Lc_curve(%rip),%rdi
    xor %eax,%eax
    mov $6,%ecx
    rep stosq
    movsd (%rbx,%r14,8),%xmm0
    movsd 8(%rbx,%r14,8),%xmm1
    movsd 16(%rbx,%r14,8),%xmm2
    movsd 24(%rbx,%r14,8),%xmm3
    movsd %xmm1,.Lc_curve+16(%rip)
    movsd %xmm2,.Lc_curve+24(%rip)
    cmpl $31,4(%rsp)
    jne 2f
    movsd %xmm0,.Lc_curve(%rip)
    movsd %xmm3,.Lc_curve+40(%rip)
    mov $32,%edx
    jmp 3f
2:  movsd %xmm0,.Lc_curve+8(%rip)
    movsd %xmm3,.Lc_curve+32(%rip)
    mov $40,%edx
3:  add $4,%r14d
    mov %r15d,%eax
    sub %r14d,%eax
    cmp $1,%eax
    jne 4f
    movsd (%rbx,%r14,8),%xmm0
    lea .Lc_curve(%rip),%rdi
    movsd %xmm0,(%rdi,%rdx)
    inc %r14d
4:  call .Lc_curve_emit
    test %rax,%rax
    js .Lc_done
    xorl $1,4(%rsp)
    cmp %r15d,%r14d
    jb 1b
    jmp .Lc_clear
.Lc_callsub:
    mov %eax,%r14d
    mov .Lc_count(%rip),%eax
    test %eax,%eax
    jz .Lc_bad
    dec %eax
    mov %eax,.Lc_count(%rip)
    cvttsd2si (%rbx,%rax,8),%r15d
    mov .Lc_subrs(%rip),%rdi
    cmp $10,%r14d
    je 1f
    mov .Lc_gsubrs(%rip),%rdi
1:  test %rdi,%rdi
    jz .Lc_bad
    mov %rdi,%r14
    lea 2(%rdi),%rax
    cmp .Lc_end(%rip),%rax
    ja .Lc_bad
    call .Lf_u16
    mov $107,%edx
    cmp $1240,%eax
    jb 2f
    mov $1131,%edx
    cmp $33900,%eax
    jb 2f
    mov $32768,%edx
2:  add %r15d,%edx
    mov %r14,%rdi
    mov .Lc_end(%rip),%rsi
    call .Lc_index
    test %rax,%rax
    js .Lc_done
    test %rax,%rax
    jz .Lc_bad
    mov %rax,%rdi
    mov %rcx,%rsi
    mov 0(%rsp),%edx
    inc %edx
    call .Lc_run
    test %rax,%rax
    js .Lc_done
    cmpl $0,.Lc_ended(%rip)
    jne .Lc_done
    jmp .Lc_next
.Lc_return:
    cmpl $0,0(%rsp)
    je .Lc_bad
    xor %eax,%eax
    jmp .Lc_done
.Lc_endchar:
    xor %edi,%edi
    call .Lc_width
    test %rax,%rax
    js .Lc_done
    cmpl $0,.Lc_count(%rip)
    jne .Lc_bad # deprecated seac rejected, never guessed as another glyph
    movl $1,.Lc_ended(%rip)
    xor %eax,%eax
    jmp .Lc_done
.Lc_escape:
    cmp %r13,%r12
    jae .Lc_bad
    movzbl (%r12),%eax
    inc %r12
    cmp $34,%eax
    jae .Lc_flex
    jmp .Lc_arithmetic
.Lc_clear:
    test %rax,%rax
    js .Lc_done
    movl $0,.Lc_count(%rip)
    jmp .Lc_next
.Lc_bad:
    mov $-22,%rax
.Lc_done:
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Flex variants expand to two ordinary cubic curves; hint suppression does not
# change the actual outline at the terminal's antialiased pixel sizes.
.Lc_flex:
    mov %eax,%r14d
    lea .Lc_flexbuf(%rip),%rdi
    xor %eax,%eax
    mov $12,%ecx
    rep stosq
    cmp $35,%r14d
    je 1f
    cmp $34,%r14d
    je 2f
    cmp $36,%r14d
    je 3f
    cmp $37,%r14d
    je 4f
    jmp .Lc_bad
1:  cmpl $13,.Lc_count(%rip)
    jne .Lc_bad
    mov %rbx,%rsi
    lea .Lc_flexbuf(%rip),%rdi
    mov $12,%ecx
    rep movsq
    jmp 6f
2:  cmpl $7,.Lc_count(%rip)
    jne .Lc_bad
    movsd 0(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf(%rip)
    movsd 8(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+16(%rip)
    movsd 16(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+24(%rip)
    xorpd .Lf_sign_mask(%rip),%xmm0
    movsd %xmm0,.Lc_flexbuf+72(%rip)
    movsd 24(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+32(%rip)
    movsd 32(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+48(%rip)
    movsd 40(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+64(%rip)
    movsd 48(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+80(%rip)
    jmp 6f
3:  cmpl $9,.Lc_count(%rip)
    jne .Lc_bad
    mov %rbx,%rsi
    lea .Lc_flexbuf(%rip),%rdi
    mov $5,%ecx
    rep movsq
    movsd 40(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+48(%rip)
    movsd 48(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+64(%rip)
    movsd 56(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+72(%rip)
    addsd 8(%rbx),%xmm0
    addsd 24(%rbx),%xmm0
    xorpd .Lf_sign_mask(%rip),%xmm0
    movsd %xmm0,.Lc_flexbuf+88(%rip)
    movsd 64(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+80(%rip)
    jmp 6f
4:  cmpl $11,.Lc_count(%rip)
    jne .Lc_bad
    mov %rbx,%rsi
    lea .Lc_flexbuf(%rip),%rdi
    mov $10,%ecx
    rep movsq
    pxor %xmm0,%xmm0
    pxor %xmm1,%xmm1
    xor %eax,%eax
41: addsd (%rbx,%rax,8),%xmm0
    addsd 8(%rbx,%rax,8),%xmm1
    add $2,%eax
    cmp $10,%eax
    jb 41b
    movapd %xmm0,%xmm2
    movapd %xmm1,%xmm3
    andpd .Lf_abs_mask(%rip),%xmm2
    andpd .Lf_abs_mask(%rip),%xmm3
    comisd %xmm3,%xmm2
    ja 5f
    xorpd .Lf_sign_mask(%rip),%xmm0
    movsd %xmm0,.Lc_flexbuf+80(%rip)
    movsd 80(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+88(%rip)
    jmp 6f
5:  xorpd .Lf_sign_mask(%rip),%xmm1
    movsd %xmm1,.Lc_flexbuf+88(%rip)
    movsd 80(%rbx),%xmm0
    movsd %xmm0,.Lc_flexbuf+80(%rip)
6:  lea .Lc_flexbuf(%rip),%rsi
    lea .Lc_curve(%rip),%rdi
    mov $6,%ecx
    rep movsq
    call .Lc_curve_emit
    test %rax,%rax
    js .Lc_done
    lea .Lc_flexbuf+48(%rip),%rsi
    lea .Lc_curve(%rip),%rdi
    mov $6,%ecx
    rep movsq
    call .Lc_curve_emit
    jmp .Lc_clear

.Lc_arithmetic:
    mov .Lc_count(%rip),%ecx
    cmp $23,%eax
    je .Lc_random
    test %ecx,%ecx
    jz .Lc_bad
    dec %ecx
    movsd (%rbx,%rcx,8),%xmm0
    cmp $5,%eax
    je .Lc_not
    cmp $9,%eax
    je .Lc_abs
    cmp $14,%eax
    je .Lc_neg
    cmp $18,%eax
    je .Lc_drop
    cmp $21,%eax
    je .Lc_get
    cmp $26,%eax
    je .Lc_sqrt
    cmp $27,%eax
    je .Lc_dup
    cmp $29,%eax
    je .Lc_indexop
    test %ecx,%ecx
    jz .Lc_bad
    movsd -8(%rbx,%rcx,8),%xmm1
    cmp $3,%eax
    je .Lc_and
    cmp $4,%eax
    je .Lc_or
    cmp $10,%eax
    je .Lc_add
    cmp $11,%eax
    je .Lc_sub
    cmp $12,%eax
    je .Lc_div
    cmp $15,%eax
    je .Lc_eq
    cmp $20,%eax
    je .Lc_put
    cmp $22,%eax
    je .Lc_ifelse
    cmp $24,%eax
    je .Lc_mul
    cmp $28,%eax
    je .Lc_exch
    cmp $30,%eax
    je .Lc_roll
    jmp .Lc_bad
.Lc_not:
    pxor %xmm1,%xmm1
    comisd %xmm1,%xmm0
    sete %al
    movzbl %al,%eax
    cvtsi2sd %eax,%xmm0
    jmp .Lc_unary
.Lc_abs:
    andpd .Lf_abs_mask(%rip),%xmm0
    jmp .Lc_unary
.Lc_neg:
    xorpd .Lf_sign_mask(%rip),%xmm0
    jmp .Lc_unary
.Lc_sqrt:
    pxor %xmm1,%xmm1
    comisd %xmm1,%xmm0
    jb .Lc_bad
    sqrtsd %xmm0,%xmm0
    jmp .Lc_unary
.Lc_drop:
    mov %ecx,.Lc_count(%rip)
    jmp .Lc_next
.Lc_dup:
    jmp .Lc_push
.Lc_random:
    movsd .Lf_half(%rip),%xmm0 # deterministic nonzero pseudo-random seed value
    jmp .Lc_push
.Lc_get:
    cvttsd2si %xmm0,%eax
    cmp $32,%eax
    jae .Lc_bad
    lea .Lc_transient(%rip),%rdi
    movsd (%rdi,%rax,8),%xmm0
    jmp .Lc_unary
.Lc_indexop:
    cvttsd2si %xmm0,%eax
    xor %edx,%edx
    test %eax,%eax
    cmovs %edx,%eax
    cmp %ecx,%eax
    jae .Lc_bad
    mov %ecx,%edx
    dec %edx
    sub %eax,%edx
    movsd (%rbx,%rdx,8),%xmm0
    jmp .Lc_unary
.Lc_unary:
    movsd %xmm0,(%rbx,%rcx,8)
    jmp .Lc_next
.Lc_add:
    addsd %xmm1,%xmm0
    jmp .Lc_binary
.Lc_sub:
    subsd %xmm0,%xmm1
    movapd %xmm1,%xmm0
    jmp .Lc_binary
.Lc_mul:
    mulsd %xmm1,%xmm0
    jmp .Lc_binary
.Lc_div:
    pxor %xmm2,%xmm2
    comisd %xmm2,%xmm0
    je .Lc_bad
    divsd %xmm0,%xmm1
    movapd %xmm1,%xmm0
    jmp .Lc_binary
.Lc_eq:
    comisd %xmm1,%xmm0
    sete %al
    movzbl %al,%eax
    cvtsi2sd %eax,%xmm0
    jmp .Lc_binary
.Lc_and:
    pxor %xmm2,%xmm2
    comisd %xmm2,%xmm0
    setne %al
    comisd %xmm2,%xmm1
    setne %dl
    and %dl,%al
    movzbl %al,%eax
    cvtsi2sd %eax,%xmm0
    jmp .Lc_binary
.Lc_or:
    pxor %xmm2,%xmm2
    comisd %xmm2,%xmm0
    setne %al
    comisd %xmm2,%xmm1
    setne %dl
    or %dl,%al
    movzbl %al,%eax
    cvtsi2sd %eax,%xmm0
.Lc_binary:
    mov %ecx,.Lc_count(%rip)
    movsd %xmm0,-8(%rbx,%rcx,8)
    jmp .Lc_next
.Lc_put:
    cvttsd2si %xmm0,%eax
    cmp $32,%eax
    jae .Lc_bad
    lea .Lc_transient(%rip),%rdi
    movsd %xmm1,(%rdi,%rax,8)
    dec %ecx
    mov %ecx,.Lc_count(%rip)
    jmp .Lc_next
.Lc_ifelse:
    cmp $3,%ecx
    jb .Lc_bad
    comisd %xmm0,%xmm1
    ja 1f
    movsd -24(%rbx,%rcx,8),%xmm0
    jmp 2f
1:  movsd -16(%rbx,%rcx,8),%xmm0
2:  sub $2,%ecx
    jmp .Lc_binary
.Lc_exch:
    movsd %xmm1,(%rbx,%rcx,8)
    movsd %xmm0,-8(%rbx,%rcx,8)
    jmp .Lc_next
.Lc_roll:
    cvttsd2si %xmm1,%edi # n
    cvttsd2si %xmm0,%eax # j
    dec %ecx
    cmp %ecx,%edi
    ja .Lc_bad
    test %edi,%edi
    jle .Lc_bad
    mov %ecx,.Lc_count(%rip)
    cltd
    idiv %edi
    test %edx,%edx
    jns 1f
    add %edi,%edx
1:  test %edx,%edx
    jz .Lc_next
    mov %ecx,%r8d
    sub %edi,%r8d
2:  movsd -8(%rbx,%rcx,8),%xmm0
    lea -1(%rcx),%eax
3:  cmp %r8d,%eax
    jbe 4f
    movsd -8(%rbx,%rax,8),%xmm1
    movsd %xmm1,(%rbx,%rax,8)
    dec %eax
    jmp 3b
4:  movsd %xmm0,(%rbx,%r8,8)
    dec %edx
    jnz 2b
    jmp .Lc_next

.section .rodata
.Lc_fixed: .double 0.0000152587890625
.Lc_coord_limit: .double 32768.0
.section .bss
.balign 16
.Lc_end: .skip 8
.Lc_subrs: .skip 8
.Lc_gsubrs: .skip 8
.Lc_dict: .skip 64
.Lc_dstack: .skip 48*4
.Lc_stack: .skip 48*8
.Lc_transient: .skip 32*8
.Lc_count: .skip 4
.Lc_hints: .skip 4
.Lc_width_done: .skip 4
.Lc_contour_open: .skip 4
.Lc_ended: .skip 4
.Lc_budget: .skip 4
.Lc_x: .skip 8
.Lc_y: .skip 8
.Lc_curve: .skip 48
.Lc_flexbuf: .skip 96
