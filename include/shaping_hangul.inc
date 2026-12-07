.section .text
# Return L=1,V=2,T=3,precomposed syllable=4,other=0.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
sh_hangul_class:
    leal -0x1100(%rdi),%eax
    cmpl $0x5f,%eax
    jbe .Lshang_l
    leal -0xa960(%rdi),%eax
    cmpl $0x1c,%eax
    jbe .Lshang_l
    leal -0x1160(%rdi),%eax
    cmpl $0x47,%eax
    jbe .Lshang_v
    leal -0xd7b0(%rdi),%eax
    cmpl $0x16,%eax
    jbe .Lshang_v
    leal -0x11a8(%rdi),%eax
    cmpl $0x57,%eax
    jbe .Lshang_t
    leal -0xd7cb(%rdi),%eax
    cmpl $0x30,%eax
    jbe .Lshang_t
    leal -0xac00(%rdi),%eax
    cmpl $11171,%eax
    ja .Lshang_other
    movl $4,%eax
    ret
.Lshang_l:
    movl $1,%eax
    ret
.Lshang_v:
    movl $2,%eax
    ret
.Lshang_t:
    movl $3,%eax
    ret
.Lshang_other:
    xorl %eax,%eax
    ret

# Modern syllables are composed by canonical normalization. An LV followed
# by an archaic trailing consonant must instead use the font's jamo forms.
# Spacing Hangul tones precede their completed syllable in display order.
.popsection # remaining optional function placement
sh_hangul_prepare:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    leaq sh_records(%rip),%r12
    xorl %ebx,%ebx
.Lshang_decomp_loop:
    leal 1(%rbx),%eax
    cmpl sh_count(%rip),%eax
    jae .Lshang_tone_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%eax
    subl $0xac00,%eax
    cmpl $11171,%eax
    ja .Lshang_decomp_next
    xorl %edx,%edx
    movl $28,%ecx
    divl %ecx
    testl %edx,%edx
    jnz .Lshang_decomp_next
    movl %eax,%ebp
    movl 88(%r13),%edi
    call sh_hangul_class
    cmpl $3,%eax
    jne .Lshang_decomp_next
    movl %ebp,%eax
    xorl %edx,%edx
    movl $21,%ecx
    divl %ecx
    leal 0x1100(%rax),%r14d
    leal 0x1161(%rdx),%r15d
    movq sh_face(%rip),%rdi
    movl %r14d,%esi
    call font_glyph
    testl %eax,%eax
    jz .Lshang_decomp_next
    movq sh_face(%rip),%rdi
    movl %r15d,%esi
    call font_glyph
    testl %eax,%eax
    jz .Lshang_decomp_next
    leal 1(%rbx),%edi
    movl $1,%esi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lshang_done
    leaq 64(%r13),%rdi
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    movl %r14d,24(%r13)
    movl %r14d,%edi
    call sh_properties
    movl %eax,28(%r13)
    movl %r15d,88(%r13)
    movl %r15d,%edi
    call sh_properties
    movl %eax,92(%r13)
    incl %ebx
.Lshang_decomp_next:
    incl %ebx
    jmp .Lshang_decomp_loop
.Lshang_tone_start:
    xorl %ebx,%ebx
.Lshang_tone_loop:
    cmpl sh_count(%rip),%ebx
    jae .Lshang_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%esi
    leal -0x302e(%rsi),%eax
    cmpl $1,%eax
    ja .Lshang_tone_next
    movq sh_face(%rip),%rdi
    call font_glyph
    movl %eax,%esi
    movq sh_face(%rip),%rdi
    call font_advance
    movl %eax,%r15d
    testl %ebx,%ebx
    jz .Lshang_orphan
    leal -1(%rbx),%ebp
    movl %ebp,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r14
    testl $128,60(%r14)
    jnz .Lshang_orphan
    movl 24(%r14),%edi
    cmpl $0x25cc,%edi
    je .Lshang_tone_reorder
    call sh_hangul_class
    cmpl $4,%eax
    je .Lshang_tone_reorder
    cmpl $3,%eax
    jne .Lshang_check_v
    testl %ebp,%ebp
    jz .Lshang_orphan
    decl %ebp
    subq $64,%r14
    movl 24(%r14),%edi
    call sh_hangul_class
.Lshang_check_v:
    cmpl $2,%eax
    jne .Lshang_non_syllable
    testl %ebp,%ebp
    jz .Lshang_orphan
    decl %ebp
    subq $64,%r14
    movl 24(%r14),%edi
    call sh_hangul_class
    cmpl $1,%eax
    jne .Lshang_orphan
.Lshang_tone_reorder:
    testl %r15d,%r15d
    jz .Lshang_tone_next
    movl %ebx,%edi
    movl %ebp,%esi
    call sh_move_record
    jmp .Lshang_tone_next
.Lshang_non_syllable:
    testl %eax,%eax
    jnz .Lshang_orphan
    movl 24(%r14),%eax
    subl $0x302e,%eax
    cmpl $1,%eax
    ja .Lshang_tone_next
.Lshang_orphan:
    movq sh_face(%rip),%rdi
    movl $0x25cc,%esi
    call font_glyph
    testl %eax,%eax
    jz .Lshang_tone_next
    leal 1(%rbx),%edi
    movl $1,%esi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lshang_done
    leaq 64(%r13),%rdi
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    testl %r15d,%r15d
    jz .Lshang_circle_at_current
    addq $64,%r13
.Lshang_circle_at_current:
    movl $0x25cc,24(%r13)
    movl $0x25cc,%edi
    call sh_properties
    movl %eax,28(%r13)
    orl $128,60(%r13)
    incl %ebx
.Lshang_tone_next:
    incl %ebx
    jmp .Lshang_tone_loop
.Lshang_done:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
