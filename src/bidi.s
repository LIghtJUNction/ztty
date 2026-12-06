# Unicode 17 UAX9 directional analysis. Tables are generated from public UCD
# data; the algorithm and all runtime storage are standalone x86-64 assembly.
.include "shaping.inc"
.include "shaping_unicode.inc"
.section .bss
.balign 16
bd_cps: .skip 8
bd_count: .skip 4
bd_base: .skip 4
bd_out_levels: .skip 8
bd_out_order: .skip 8
bd_seq_count: .skip 4
bd_seq_level: .skip 4
bd_sos: .skip 4
bd_eos: .skip 4
bd_result_count: .skip 4
bd_types: .skip SHAPE_MAX_GLYPHS
bd_original: .skip SHAPE_MAX_GLYPHS
bd_levels: .skip SHAPE_MAX_GLYPHS
bd_embedding: .skip SHAPE_MAX_GLYPHS
bd_visited: .skip SHAPE_MAX_GLYPHS
bd_mates: .skip SHAPE_MAX_GLYPHS*4
bd_stack: .skip SHAPE_MAX_GLYPHS*4
bd_sequence: .skip SHAPE_MAX_GLYPHS*4
bd_order: .skip SHAPE_MAX_GLYPHS*4
bd_bracket_pairs: .skip SHAPE_MAX_GLYPHS*4
bd_bracket_stack: .skip 63*8
bd_explicit_stack: .skip 126*4

.section .text
.global shape_unicode_properties, shape_unicode_mirror, shape_unicode_bracket
.global shape_unicode_compose, shape_unicode_decompose, shape_unicode_script
.global font_bidi

shape_unicode_properties:
    xorl %r8d,%r8d
    movl $SH_UNICODE_RANGES,%r9d
    leaq sh_unicode_ranges(%rip),%r10
.Lsh_properties_loop:
    cmpl %r9d,%r8d
    jae .Lsh_properties_default
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%rax,%rax,2),%rdx
    leaq (%r10,%rdx,4),%rdx
    cmpl (%rdx),%edi
    jb .Lsh_properties_lower
    cmpl 4(%rdx),%edi
    ja .Lsh_properties_upper
    movl 8(%rdx),%eax
    ret
.Lsh_properties_lower:
    movl %eax,%r9d
    jmp .Lsh_properties_loop
.Lsh_properties_upper:
    leal 1(%rax),%r8d
    jmp .Lsh_properties_loop
.Lsh_properties_default:
    xorl %eax,%eax
    ret

shape_unicode_script:
    shrl $16,%edi
    andl $255,%edi
    leaq sh_script_tags(%rip),%rax
    movl (%rax,%rdi,4),%eax
    ret

# Scalar -> paired scalar eax and bracket kind edx (0 none,1 open,2 close).
shape_unicode_bracket:
    xorl %r8d,%r8d
    movl $SH_BRACKET_COUNT,%r9d
    leaq sh_brackets(%rip),%r10
.Lsh_bracket_loop:
    cmpl %r9d,%r8d
    jae .Lsh_bracket_none
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%rax,%rax,2),%rdx
    leaq (%r10,%rdx,4),%rdx
    cmpl (%rdx),%edi
    jb .Lsh_bracket_lower
    ja .Lsh_bracket_upper
    movl 4(%rdx),%eax
    movl 8(%rdx),%edx
    ret
.Lsh_bracket_lower:
    movl %eax,%r9d
    jmp .Lsh_bracket_loop
.Lsh_bracket_upper:
    leal 1(%rax),%r8d
    jmp .Lsh_bracket_loop
.Lsh_bracket_none:
    xorl %eax,%eax
    xorl %edx,%edx
    ret

shape_unicode_mirror:
    xorl %r8d,%r8d
    movl $SH_MIRROR_COUNT,%r9d
    leaq sh_mirrors(%rip),%r10
.Lsh_mirror_loop:
    cmpl %r9d,%r8d
    jae .Lsh_mirror_same
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%r10,%rax,8),%rdx
    cmpl (%rdx),%edi
    jb .Lsh_mirror_lower
    ja .Lsh_mirror_upper
    movl 4(%rdx),%eax
    ret
.Lsh_mirror_lower:
    movl %eax,%r9d
    jmp .Lsh_mirror_loop
.Lsh_mirror_upper:
    leal 1(%rax),%r8d
    jmp .Lsh_mirror_loop
.Lsh_mirror_same:
    movl %edi,%eax
    ret

# Canonical composition lookup, including algorithmic Hangul. Returns0 absent.
shape_unicode_compose:
    leal -0x1100(%rdi),%eax
    cmpl $18,%eax
    ja .Lsh_compose_hangul_t
    leal -0x1161(%rsi),%edx
    cmpl $20,%edx
    ja .Lsh_compose_table
    imull $21,%eax,%eax
    addl %edx,%eax
    imull $28,%eax,%eax
    addl $0xac00,%eax
    ret
.Lsh_compose_hangul_t:
    leal -0xac00(%rdi),%eax
    cmpl $11171,%eax
    ja .Lsh_compose_table
    xorl %edx,%edx
    movl $28,%ecx
    divl %ecx
    testl %edx,%edx
    jnz .Lsh_compose_table
    leal -0x11a8(%rsi),%eax
    cmpl $26,%eax
    ja .Lsh_compose_table
    leal 1(%rdi,%rax),%eax
    ret
.Lsh_compose_table:
    xorl %r8d,%r8d
    movl $SH_COMPOSE_COUNT,%r9d
    leaq sh_compositions(%rip),%r10
.Lsh_compose_loop:
    cmpl %r9d,%r8d
    jae .Lsh_properties_default
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%rax,%rax,2),%rdx
    leaq (%r10,%rdx,4),%rdx
    cmpl (%rdx),%edi
    jb .Lsh_compose_lower
    ja .Lsh_compose_upper
    cmpl 4(%rdx),%esi
    jb .Lsh_compose_lower
    ja .Lsh_compose_upper
    movl 8(%rdx),%eax
    ret
.Lsh_compose_lower:
    movl %eax,%r9d
    jmp .Lsh_compose_loop
.Lsh_compose_upper:
    leal 1(%rax),%r8d
    jmp .Lsh_compose_loop

shape_unicode_decompose:
    leal -0xac00(%rdi),%eax
    cmpl $11171,%eax
    ja .Lsh_decompose_table
    xorl %edx,%edx
    movl $28,%ecx
    divl %ecx
    testl %edx,%edx
    jz .Lsh_decompose_hangul_lv
    movl %edi,%eax
    subl %edx,%eax
    addl $0x11a7,%edx
    ret
.Lsh_decompose_hangul_lv:
    xorl %edx,%edx
    movl $21,%ecx
    divl %ecx
    addl $0x1100,%eax
    addl $0x1161,%edx
    ret
.Lsh_decompose_table:
    xorl %r8d,%r8d
    movl $SH_DECOMPOSE_COUNT,%r9d
    leaq sh_decompositions(%rip),%r10
.Lsh_decompose_loop:
    cmpl %r9d,%r8d
    jae .Lsh_bracket_none
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%rax,%rax,2),%rdx
    leaq (%r10,%rdx,4),%rdx
    cmpl (%rdx),%edi
    jb .Lsh_decompose_lower
    ja .Lsh_decompose_upper
    movl 4(%rdx),%eax
    movl 8(%rdx),%edx
    ret
.Lsh_decompose_lower:
    movl %eax,%r9d
    jmp .Lsh_decompose_loop
.Lsh_decompose_upper:
    leal 1(%rax),%r8d
    jmp .Lsh_decompose_loop

font_bidi:
    cmpl $SHAPE_MAX_GLYPHS,%esi
    ja .Lbd_too_large
    cmpl $1,%edx
    jbe .Lbd_args_ok
    cmpl $-1,%edx
    jne .Lbd_invalid
.Lbd_args_ok:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    movq %rdi,bd_cps(%rip)
    movl %esi,bd_count(%rip)
    movl %edx,bd_base(%rip)
    movq %rcx,bd_out_levels(%rip)
    movq %r8,bd_out_order(%rip)
    leaq bd_visited(%rip),%rdi
    movl %esi,%ecx
    xorl %eax,%eax
    rep stosb
    leaq bd_mates(%rip),%rdi
    movl %esi,%ecx
    movl $-1,%eax
    rep stosl
    xorl %ebx,%ebx
    xorl %ebp,%ebp
    leaq bd_types(%rip),%r12
    leaq bd_original(%rip),%r13
    leaq bd_stack(%rip),%r14
    leaq bd_mates(%rip),%r15
.Lbd_classify:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_base_resolve
    movq bd_cps(%rip),%rax
    movl (%rax,%rbx,4),%edi
    cmpl $0x10ffff,%edi
    ja .Lbd_public_invalid
    cmpl $0xd800,%edi
    jb .Lbd_classify_property
    cmpl $0xdfff,%edi
    jbe .Lbd_public_invalid
.Lbd_classify_property:
    call shape_unicode_properties
    andl $31,%eax
    movb %al,(%r12,%rbx)
    movb %al,(%r13,%rbx)
    cmpl $BD_B,%eax
    jne .Lbd_classify_isolate
    xorl %ebp,%ebp
.Lbd_classify_isolate:
    cmpl $BD_LRI,%eax
    jb .Lbd_classify_next
    cmpl $BD_FSI,%eax
    ja .Lbd_classify_pdi
    movl %ebx,(%r14,%rbp,4)
    incl %ebp
    jmp .Lbd_classify_next
.Lbd_classify_pdi:
    cmpl $BD_PDI,%eax
    jne .Lbd_classify_next
    testl %ebp,%ebp
    jz .Lbd_classify_next
    decl %ebp
    movl (%r14,%rbp,4),%edx
    movl %edx,(%r15,%rbx,4)
    movl %ebx,(%r15,%rdx,4)
.Lbd_classify_next:
    incl %ebx
    jmp .Lbd_classify
.Lbd_base_resolve:
    cmpl $-1,bd_base(%rip)
    jne .Lbd_fsi_start
    xorl %edi,%edi
    movl bd_count(%rip),%esi
    call bd_first_strong
    movl %eax,bd_base(%rip)
.Lbd_fsi_start:
    xorl %ebx,%ebx
.Lbd_fsi_loop:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_do_explicit
    cmpb $BD_FSI,(%r12,%rbx)
    jne .Lbd_fsi_next
    leal 1(%rbx),%edi
    movl (%r15,%rbx,4),%esi
    cmpl $-1,%esi
    jne .Lbd_fsi_scan
    movl bd_count(%rip),%esi
.Lbd_fsi_scan:
    call bd_first_strong
    addl $BD_LRI,%eax
    movb %al,(%r12,%rbx)
.Lbd_fsi_next:
    incl %ebx
    jmp .Lbd_fsi_loop
.Lbd_do_explicit:
    call bd_explicit
    leaq bd_levels(%rip),%rsi
    leaq bd_embedding(%rip),%rdi
    movl bd_count(%rip),%ecx
    rep movsb
    call bd_sequences
    call bd_reorder
    movq bd_out_levels(%rip),%rdi
    leaq bd_levels(%rip),%rsi
    movl bd_count(%rip),%ecx
    rep movsb
    movq bd_out_order(%rip),%rdi
    leaq bd_order(%rip),%rsi
    movl bd_result_count(%rip),%ecx
    rep movsl
    movl bd_result_count(%rip),%eax
    movl bd_base(%rip),%edx
    jmp .Lbd_public_return
.Lbd_public_invalid:
    movq $-22,%rax
.Lbd_public_return:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lbd_too_large:
    movq $-7,%rax
    ret
.Lbd_invalid:
    movq $-22,%rax
    ret

# P2/P3 applied to [edi,esi), ignoring nested isolate content.
bd_first_strong:
    leaq bd_original(%rip),%r8
    leaq bd_mates(%rip),%r9
.Lbd_first_loop:
    cmpl %esi,%edi
    jae .Lbd_first_ltr
    movzbl (%r8,%rdi),%eax
    cmpl $BD_B,%eax
    je .Lbd_first_ltr
    cmpl $BD_L,%eax
    je .Lbd_first_ltr
    cmpl $BD_R,%eax
    je .Lbd_first_rtl
    cmpl $BD_AL,%eax
    je .Lbd_first_rtl
    subl $BD_LRI,%eax
    cmpl $2,%eax
    ja .Lbd_first_next
    movl (%r9,%rdi,4),%edi
    cmpl $-1,%edi
    je .Lbd_first_ltr
.Lbd_first_next:
    incl %edi
    jmp .Lbd_first_loop
.Lbd_first_ltr:
    xorl %eax,%eax
    ret
.Lbd_first_rtl:
    movl $1,%eax
    ret

# X1..X8: explicit stack entries pack level0..7, override8..9, isolate16.
bd_explicit:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    leaq bd_types(%rip),%r8
    leaq bd_levels(%rip),%r9
    leaq bd_explicit_stack(%rip),%r10
    movl bd_base(%rip),%eax
    movl %eax,(%r10)
    xorl %ebx,%ebx
    xorl %ebp,%ebp
    movl $1,%r12d
    xorl %r13d,%r13d
    xorl %r14d,%r14d
.Lbd_explicit_loop:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_explicit_done
    movl -4(%r10,%r12,4),%r15d
    movb %r15b,(%r9,%rbx)
    movzbl (%r8,%rbx),%edi
    cmpl $BD_BN,%edi
    je .Lbd_explicit_next
    cmpl $BD_B,%edi
    je .Lbd_explicit_paragraph
    cmpl $BD_LRE,%edi
    jb .Lbd_explicit_override
    cmpl $BD_RLO,%edi
    jbe .Lbd_explicit_embed
    cmpl $BD_PDF,%edi
    je .Lbd_explicit_pdf
    cmpl $BD_PDI,%edi
    je .Lbd_explicit_pdi
    # FSI was already converted to LRI or RLI.
    movl %r15d,%eax
    andl $255,%eax
    cmpl $BD_RLI,%edi
    je .Lbd_isolate_odd
    addl $2,%eax
    andl $~1,%eax
    jmp .Lbd_isolate_push
.Lbd_isolate_odd:
    incl %eax
    orl $1,%eax
.Lbd_isolate_push:
    testl %r13d,%r13d
    jnz .Lbd_isolate_overflow
    testl %r14d,%r14d
    jnz .Lbd_isolate_overflow
    cmpl $125,%eax
    ja .Lbd_isolate_overflow
    orl $65536,%eax
    movl %eax,(%r10,%r12,4)
    incl %r12d
    incl %ebp
    jmp .Lbd_explicit_override
.Lbd_isolate_overflow:
    incl %r13d
    jmp .Lbd_explicit_override
.Lbd_explicit_embed:
    movb $BD_BN,(%r8,%rbx)
    movl %r15d,%eax
    andl $255,%eax
    cmpl $BD_RLE,%edi
    jae .Lbd_embed_odd
    addl $2,%eax
    andl $~1,%eax
    jmp .Lbd_embed_depth
.Lbd_embed_odd:
    incl %eax
    orl $1,%eax
.Lbd_embed_depth:
    testl %r13d,%r13d
    jnz .Lbd_explicit_next
    testl %r14d,%r14d
    jnz .Lbd_embed_overflow
    cmpl $125,%eax
    ja .Lbd_embed_overflow
    cmpl $BD_LRO,%edi
    jne .Lbd_embed_rlo
    orl $256,%eax
.Lbd_embed_rlo:
    cmpl $BD_RLO,%edi
    jne .Lbd_embed_store
    orl $512,%eax
.Lbd_embed_store:
    movl %eax,(%r10,%r12,4)
    incl %r12d
    jmp .Lbd_explicit_next
.Lbd_embed_overflow:
    incl %r14d
    jmp .Lbd_explicit_next
.Lbd_explicit_pdf:
    movb $BD_BN,(%r8,%rbx)
    testl %r13d,%r13d
    jnz .Lbd_explicit_next
    testl %r14d,%r14d
    jz .Lbd_pdf_stack
    decl %r14d
    jmp .Lbd_explicit_next
.Lbd_pdf_stack:
    cmpl $1,%r12d
    jbe .Lbd_explicit_next
    testl $65536,%r15d
    jnz .Lbd_explicit_next
    decl %r12d
    jmp .Lbd_explicit_next
.Lbd_explicit_pdi:
    testl %r13d,%r13d
    jz .Lbd_pdi_valid
    decl %r13d
    jmp .Lbd_pdi_current
.Lbd_pdi_valid:
    testl %ebp,%ebp
    jz .Lbd_pdi_current
    xorl %r14d,%r14d
.Lbd_pdi_pop:
    decl %r12d
    testl $65536,(%r10,%r12,4)
    jz .Lbd_pdi_pop
    decl %ebp
.Lbd_pdi_current:
    movl -4(%r10,%r12,4),%r15d
    movb %r15b,(%r9,%rbx)
    jmp .Lbd_explicit_override
.Lbd_explicit_paragraph:
    movl bd_base(%rip),%eax
    movb %al,(%r9,%rbx)
    movl %eax,(%r10)
    movl $1,%r12d
    xorl %r13d,%r13d
    xorl %r14d,%r14d
    xorl %ebp,%ebp
    jmp .Lbd_explicit_next
.Lbd_explicit_override:
    shrl $8,%r15d
    andl $3,%r15d
    testl %r15d,%r15d
    jz .Lbd_explicit_next
    decl %r15d
    movb %r15b,(%r8,%rbx)
.Lbd_explicit_next:
    incl %ebx
    jmp .Lbd_explicit_loop
.Lbd_explicit_done:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# X10 isolating run sequences. Embedding levels remain immutable while the
# resolved levels are changed by I1/I2, so neighboring sequence boundaries do
# not depend on the order in which we process them.
bd_sequences:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    leaq bd_types(%rip),%r12
    leaq bd_embedding(%rip),%r13
    leaq bd_visited(%rip),%r14
    leaq bd_sequence(%rip),%r15
    xorl %ebx,%ebx
.Lbd_sequences_find:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_sequences_done
    cmpb $BD_BN,(%r12,%rbx)
    je .Lbd_sequences_next
    cmpb $0,(%r14,%rbx)
    jne .Lbd_sequences_next
    movzbl (%r13,%rbx),%eax
    movl %eax,bd_seq_level(%rip)
    movl %ebx,%ebp
    xorl %ecx,%ecx
.Lbd_sequence_append:
    movb $1,(%r14,%rbp)
    movl %ebp,(%r15,%rcx,4)
    incl %ecx
    leal 1(%rbp),%edx
.Lbd_sequence_next_nonremoved:
    cmpl bd_count(%rip),%edx
    jae .Lbd_sequence_link
    cmpb $BD_BN,(%r12,%rdx)
    jne .Lbd_sequence_level
    incl %edx
    jmp .Lbd_sequence_next_nonremoved
.Lbd_sequence_level:
    movzbl (%r13,%rdx),%eax
    cmpl bd_seq_level(%rip),%eax
    jne .Lbd_sequence_link
    movl %edx,%ebp
    jmp .Lbd_sequence_append
.Lbd_sequence_link:
    leaq bd_original(%rip),%rax
    movzbl (%rax,%rbp),%eax
    subl $BD_LRI,%eax
    cmpl $2,%eax
    ja .Lbd_sequence_boundary
    leaq bd_mates(%rip),%rax
    movl (%rax,%rbp,4),%edx
    cmpl $-1,%edx
    je .Lbd_sequence_boundary
    movzbl (%r13,%rdx),%eax
    cmpl bd_seq_level(%rip),%eax
    jne .Lbd_sequence_boundary
    cmpb $0,(%r14,%rdx)
    jne .Lbd_sequence_boundary
    movl %edx,%ebp
    jmp .Lbd_sequence_append
.Lbd_sequence_boundary:
    movl %ecx,bd_seq_count(%rip)
    movl bd_base(%rip),%edx
    movl %ebx,%eax
.Lbd_sos_previous:
    testl %eax,%eax
    jz .Lbd_sos_resolve
    decl %eax
    cmpb $BD_BN,(%r12,%rax)
    je .Lbd_sos_previous
    movzbl (%r13,%rax),%edx
.Lbd_sos_resolve:
    cmpl bd_seq_level(%rip),%edx
    cmovbl bd_seq_level(%rip),%edx
    andl $1,%edx
    movl %edx,bd_sos(%rip)
    movl bd_base(%rip),%edx
    leaq bd_original(%rip),%rax
    movzbl (%rax,%rbp),%eax
    subl $BD_LRI,%eax
    cmpl $2,%eax
    jbe .Lbd_eos_resolve
    leal 1(%rbp),%eax
.Lbd_eos_next:
    cmpl bd_count(%rip),%eax
    jae .Lbd_eos_resolve
    cmpb $BD_BN,(%r12,%rax)
    jne .Lbd_eos_level
    incl %eax
    jmp .Lbd_eos_next
.Lbd_eos_level:
    movzbl (%r13,%rax),%edx
.Lbd_eos_resolve:
    cmpl bd_seq_level(%rip),%edx
    cmovbl bd_seq_level(%rip),%edx
    andl $1,%edx
    movl %edx,bd_eos(%rip)
    call bd_weak
    call bd_brackets_resolve
    call bd_neutral_implicit
.Lbd_sequences_next:
    incl %ebx
    jmp .Lbd_sequences_find
.Lbd_sequences_done:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

bd_weak:
    leaq bd_sequence(%rip),%r8
    leaq bd_types(%rip),%r9
    movl bd_seq_count(%rip),%r10d
    movl bd_sos(%rip),%edx
    xorl %ecx,%ecx
.Lbd_w1:
    cmpl %r10d,%ecx
    jae .Lbd_w2_start
    movl (%r8,%rcx,4),%edi
    movzbl (%r9,%rdi),%eax
    cmpl $BD_NSM,%eax
    jne .Lbd_w1_previous
    movl %edx,%eax
    cmpl $BD_LRI,%eax
    jb .Lbd_w1_store
    movl $BD_ON,%eax
.Lbd_w1_store:
    movb %al,(%r9,%rdi)
.Lbd_w1_previous:
    movl %eax,%edx
    incl %ecx
    jmp .Lbd_w1
.Lbd_w2_start:
    xorl %ecx,%ecx
    movl bd_sos(%rip),%edx
.Lbd_w2:
    cmpl %r10d,%ecx
    jae .Lbd_w3_start
    movl (%r8,%rcx,4),%edi
    movzbl (%r9,%rdi),%eax
    cmpl $BD_AL,%eax
    ja .Lbd_w2_number
    movl %eax,%edx
    jmp .Lbd_w2_next
.Lbd_w2_number:
    cmpl $BD_EN,%eax
    jne .Lbd_w2_next
    cmpl $BD_AL,%edx
    jne .Lbd_w2_next
    movb $BD_AN,(%r9,%rdi)
.Lbd_w2_next:
    incl %ecx
    jmp .Lbd_w2
.Lbd_w3_start:
    xorl %ecx,%ecx
.Lbd_w3:
    cmpl %r10d,%ecx
    jae .Lbd_w4_start
    movl (%r8,%rcx,4),%edi
    cmpb $BD_AL,(%r9,%rdi)
    jne .Lbd_w3_next
    movb $BD_R,(%r9,%rdi)
.Lbd_w3_next:
    incl %ecx
    jmp .Lbd_w3
.Lbd_w4_start:
    movl $1,%ecx
.Lbd_w4:
    leal 1(%rcx),%eax
    cmpl %r10d,%eax
    jae .Lbd_w5_start
    movl (%r8,%rcx,4),%edi
    movzbl (%r9,%rdi),%eax
    cmpl $BD_ES,%eax
    je .Lbd_w4_neighbors
    cmpl $BD_CS,%eax
    jne .Lbd_w4_next
.Lbd_w4_neighbors:
    movl -4(%r8,%rcx,4),%edx
    movzbl (%r9,%rdx),%edx
    movl 4(%r8,%rcx,4),%esi
    movzbl (%r9,%rsi),%esi
    cmpl %esi,%edx
    jne .Lbd_w4_next
    cmpl $BD_EN,%edx
    je .Lbd_w4_store
    cmpl $BD_AN,%edx
    jne .Lbd_w4_next
    cmpl $BD_CS,%eax
    jne .Lbd_w4_next
.Lbd_w4_store:
    movb %dl,(%r9,%rdi)
.Lbd_w4_next:
    incl %ecx
    jmp .Lbd_w4
.Lbd_w5_start:
    xorl %ecx,%ecx
.Lbd_w5:
    cmpl %r10d,%ecx
    jae .Lbd_w6_start
    movl (%r8,%rcx,4),%edi
    cmpb $BD_ET,(%r9,%rdi)
    jne .Lbd_w5_next
    movl %ecx,%edx
.Lbd_w5_end:
    incl %edx
    cmpl %r10d,%edx
    jae .Lbd_w5_before
    movl (%r8,%rdx,4),%edi
    cmpb $BD_ET,(%r9,%rdi)
    je .Lbd_w5_end
    cmpb $BD_EN,(%r9,%rdi)
    je .Lbd_w5_convert
.Lbd_w5_before:
    testl %ecx,%ecx
    jz .Lbd_w5_skip
    movl -4(%r8,%rcx,4),%edi
    cmpb $BD_EN,(%r9,%rdi)
    jne .Lbd_w5_skip
.Lbd_w5_convert:
    movl (%r8,%rcx,4),%edi
    movb $BD_EN,(%r9,%rdi)
    incl %ecx
    cmpl %edx,%ecx
    jb .Lbd_w5_convert
.Lbd_w5_skip:
    movl %edx,%ecx
    jmp .Lbd_w5
.Lbd_w5_next:
    incl %ecx
    jmp .Lbd_w5
.Lbd_w6_start:
    xorl %ecx,%ecx
.Lbd_w6:
    cmpl %r10d,%ecx
    jae .Lbd_w7_start
    movl (%r8,%rcx,4),%edi
    movzbl (%r9,%rdi),%eax
    cmpl $BD_ES,%eax
    je .Lbd_w6_store
    cmpl $BD_ET,%eax
    je .Lbd_w6_store
    cmpl $BD_CS,%eax
    jne .Lbd_w6_next
.Lbd_w6_store:
    movb $BD_ON,(%r9,%rdi)
.Lbd_w6_next:
    incl %ecx
    jmp .Lbd_w6
.Lbd_w7_start:
    xorl %ecx,%ecx
    movl bd_sos(%rip),%edx
.Lbd_w7:
    cmpl %r10d,%ecx
    jae .Lbd_weak_done
    movl (%r8,%rcx,4),%edi
    movzbl (%r9,%rdi),%eax
    cmpl $BD_R,%eax
    ja .Lbd_w7_number
    movl %eax,%edx
    jmp .Lbd_w7_next
.Lbd_w7_number:
    cmpl $BD_EN,%eax
    jne .Lbd_w7_next
    testl %edx,%edx
    jnz .Lbd_w7_next
    movb $BD_L,(%r9,%rdi)
.Lbd_w7_next:
    incl %ecx
    jmp .Lbd_w7
.Lbd_weak_done:
    ret

# Normalize resolved L/R/EN/AN to direction0/1; other types return2.
bd_strong_type:
    cmpl $BD_R,%eax
    jbe .Lbd_strong_return
    cmpl $BD_EN,%eax
    je .Lbd_strong_r
    cmpl $BD_AN,%eax
    je .Lbd_strong_r
    movl $2,%eax
.Lbd_strong_return:
    ret
.Lbd_strong_r:
    movl $1,%eax
    ret

bd_brackets_resolve:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    leaq bd_sequence(%rip),%r12
    leaq bd_types(%rip),%r13
    leaq bd_bracket_pairs(%rip),%r15
    movq %r15,%rdi
    movl bd_seq_count(%rip),%ecx
    movl $-1,%eax
    rep stosl
    xorl %ebx,%ebx
    xorl %ebp,%ebp
.Lbd_bracket_scan:
    cmpl bd_seq_count(%rip),%ebx
    jae .Lbd_n0_start
    movl (%r12,%rbx,4),%eax
    cmpb $BD_ON,(%r13,%rax)
    jne .Lbd_bracket_next
    movq bd_cps(%rip),%rdx
    movl (%rdx,%rax,4),%edi
    movl %edi,0(%rsp)
    call shape_unicode_bracket
    testl %edx,%edx
    jz .Lbd_bracket_next
    cmpl $1,%edx
    jne .Lbd_bracket_close
    cmpl $63,%ebp
    jae .Lbd_n0_start
    cmpl $0x232a,%eax
    jne .Lbd_bracket_open_ready
    movl $0x3009,%eax
.Lbd_bracket_open_ready:
    leaq bd_bracket_stack(%rip),%rdx
    movl %eax,(%rdx,%rbp,8)
    movl %ebx,4(%rdx,%rbp,8)
    incl %ebp
    jmp .Lbd_bracket_next
.Lbd_bracket_close:
    movl 0(%rsp),%eax
    cmpl $0x232a,%eax
    jne .Lbd_bracket_close_ready
    movl $0x3009,%eax
.Lbd_bracket_close_ready:
    movl %ebp,%ecx
    leaq bd_bracket_stack(%rip),%rdx
.Lbd_bracket_find_open:
    testl %ecx,%ecx
    jz .Lbd_bracket_next
    decl %ecx
    cmpl (%rdx,%rcx,8),%eax
    jne .Lbd_bracket_find_open
    movl 4(%rdx,%rcx,8),%eax
    movl %ebx,(%r15,%rax,4)
    movl %ecx,%ebp
.Lbd_bracket_next:
    incl %ebx
    jmp .Lbd_bracket_scan
.Lbd_n0_start:
    xorl %ebx,%ebx
    movl bd_seq_level(%rip),%eax
    andl $1,%eax
    movl %eax,4(%rsp)
.Lbd_n0_pair:
    cmpl bd_seq_count(%rip),%ebx
    jae .Lbd_brackets_done
    movl (%r15,%rbx,4),%ebp
    cmpl $-1,%ebp
    je .Lbd_n0_next
    leal 1(%rbx),%r14d
    movl $0,8(%rsp)
.Lbd_n0_inside:
    cmpl %ebp,%r14d
    jae .Lbd_n0_inside_done
    movl (%r12,%r14,4),%eax
    movzbl (%r13,%rax),%eax
    call bd_strong_type
    cmpl $2,%eax
    je .Lbd_n0_inside_next
    cmpl 4(%rsp),%eax
    je .Lbd_n0_assign
    movl $1,8(%rsp)
.Lbd_n0_inside_next:
    incl %r14d
    jmp .Lbd_n0_inside
.Lbd_n0_inside_done:
    cmpl $0,8(%rsp)
    je .Lbd_n0_next
    movl %ebx,%r14d
.Lbd_n0_preceding:
    testl %r14d,%r14d
    jz .Lbd_n0_sos
    decl %r14d
    movl (%r12,%r14,4),%eax
    movzbl (%r13,%rax),%eax
    call bd_strong_type
    cmpl $2,%eax
    je .Lbd_n0_preceding
    jmp .Lbd_n0_assign
.Lbd_n0_sos:
    movl bd_sos(%rip),%eax
.Lbd_n0_assign:
    movl %eax,12(%rsp)
    movl (%r12,%rbx,4),%edx
    movb %al,(%r13,%rdx)
    movl (%r12,%rbp,4),%edx
    movb %al,(%r13,%rdx)
    leal 1(%rbx),%r14d
    call bd_bracket_following_marks
    leal 1(%rbp),%r14d
    call bd_bracket_following_marks
.Lbd_n0_next:
    incl %ebx
    jmp .Lbd_n0_pair
.Lbd_brackets_done:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Local helper uses the caller's registers and assigned type at caller rsp+12.
bd_bracket_following_marks:
    leaq bd_original(%rip),%r8
    movl 20(%rsp),%eax
.Lbd_bracket_nsm:
    cmpl bd_seq_count(%rip),%r14d
    jae .Lbd_bracket_nsm_done
    movl (%r12,%r14,4),%edx
    cmpb $BD_NSM,(%r8,%rdx)
    jne .Lbd_bracket_nsm_done
    movb %al,(%r13,%rdx)
    incl %r14d
    jmp .Lbd_bracket_nsm
.Lbd_bracket_nsm_done:
    ret

bd_neutral_implicit:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq bd_sequence(%rip),%r12
    leaq bd_types(%rip),%r13
    movl bd_sos(%rip),%r14d
    xorl %ebx,%ebx
.Lbd_neutral_loop:
    cmpl bd_seq_count(%rip),%ebx
    jae .Lbd_implicit_start
    movl (%r12,%rbx,4),%eax
    movzbl (%r13,%rax),%eax
    call bd_strong_type
    cmpl $2,%eax
    je .Lbd_neutral_run
    movl %eax,%r14d
    incl %ebx
    jmp .Lbd_neutral_loop
.Lbd_neutral_run:
    movl %ebx,%ebp
.Lbd_neutral_end:
    incl %ebp
    cmpl bd_seq_count(%rip),%ebp
    jae .Lbd_neutral_eos
    movl (%r12,%rbp,4),%eax
    movzbl (%r13,%rax),%eax
    call bd_strong_type
    cmpl $2,%eax
    je .Lbd_neutral_end
    jmp .Lbd_neutral_assign
.Lbd_neutral_eos:
    movl bd_eos(%rip),%eax
.Lbd_neutral_assign:
    cmpl %r14d,%eax
    je .Lbd_neutral_fill
    movl bd_seq_level(%rip),%eax
    andl $1,%eax
.Lbd_neutral_fill:
    movl (%r12,%rbx,4),%edx
    movb %al,(%r13,%rdx)
    incl %ebx
    cmpl %ebp,%ebx
    jb .Lbd_neutral_fill
    movl %eax,%r14d
    jmp .Lbd_neutral_loop
.Lbd_implicit_start:
    xorl %ebx,%ebx
    leaq bd_levels(%rip),%r14
.Lbd_implicit_loop:
    cmpl bd_seq_count(%rip),%ebx
    jae .Lbd_implicit_done
    movl (%r12,%rbx,4),%edx
    movzbl (%r13,%rdx),%eax
    movl bd_seq_level(%rip),%ecx
    testl $1,%ecx
    jnz .Lbd_implicit_odd
    cmpl $BD_R,%eax
    je .Lbd_implicit_add_one
    cmpl $BD_EN,%eax
    je .Lbd_implicit_add_two
    cmpl $BD_AN,%eax
    je .Lbd_implicit_add_two
    jmp .Lbd_implicit_store
.Lbd_implicit_odd:
    cmpl $BD_R,%eax
    je .Lbd_implicit_store
.Lbd_implicit_add_one:
    incl %ecx
    jmp .Lbd_implicit_store
.Lbd_implicit_add_two:
    addl $2,%ecx
.Lbd_implicit_store:
    movb %cl,(%r14,%rdx)
    incl %ebx
    jmp .Lbd_implicit_loop
.Lbd_implicit_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# L1/L2. The public order excludes X9 characters; their level is255 so callers
# can preserve logical byte offsets without accidentally drawing controls.
bd_reorder:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq bd_original(%rip),%r12
    leaq bd_levels(%rip),%r13
    leaq bd_order(%rip),%r14
    xorl %ebx,%ebx
.Lbd_l1_separator:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_l1_trailing
    movzbl (%r12,%rbx),%eax
    cmpl $BD_B,%eax
    je .Lbd_l1_reset_separator
    cmpl $BD_S,%eax
    jne .Lbd_l1_next
.Lbd_l1_reset_separator:
    movl bd_base(%rip),%eax
    movb %al,(%r13,%rbx)
    movl %ebx,%edi
    call bd_reset_back
.Lbd_l1_next:
    incl %ebx
    jmp .Lbd_l1_separator
.Lbd_l1_trailing:
    movl bd_count(%rip),%edi
    call bd_reset_back
    xorl %ebx,%ebx
    xorl %ebp,%ebp
    xorl %r8d,%r8d
    movl $255,%r9d
.Lbd_order_build:
    cmpl bd_count(%rip),%ebx
    jae .Lbd_l2_start
    movzbl (%r12,%rbx),%eax
    cmpl $BD_BN,%eax
    je .Lbd_order_remove
    subl $BD_LRE,%eax
    cmpl $4,%eax
    jbe .Lbd_order_remove
    movl %ebx,(%r14,%rbp,4)
    incl %ebp
    movzbl (%r13,%rbx),%eax
    cmpl %r8d,%eax
    cmoval %eax,%r8d
    testl $1,%eax
    jz .Lbd_order_next
    cmpl %r9d,%eax
    cmovbl %eax,%r9d
    jmp .Lbd_order_next
.Lbd_order_remove:
    movb $255,(%r13,%rbx)
.Lbd_order_next:
    incl %ebx
    jmp .Lbd_order_build
.Lbd_l2_start:
    movl %ebp,bd_result_count(%rip)
.Lbd_l2_level:
    cmpl %r9d,%r8d
    jb .Lbd_reorder_done
    xorl %ebx,%ebx
.Lbd_l2_run:
    cmpl %ebp,%ebx
    jae .Lbd_l2_next_level
    movl (%r14,%rbx,4),%eax
    movzbl (%r13,%rax),%eax
    cmpl %r8d,%eax
    jae .Lbd_l2_run_start
    incl %ebx
    jmp .Lbd_l2_run
.Lbd_l2_run_start:
    movl %ebx,%edx
.Lbd_l2_run_end:
    incl %ebx
    cmpl %ebp,%ebx
    jae .Lbd_l2_reverse_start
    movl (%r14,%rbx,4),%eax
    movzbl (%r13,%rax),%eax
    cmpl %r8d,%eax
    jae .Lbd_l2_run_end
.Lbd_l2_reverse_start:
    leal -1(%rbx),%ecx
.Lbd_l2_reverse:
    cmpl %ecx,%edx
    jae .Lbd_l2_run
    movl (%r14,%rdx,4),%eax
    movl (%r14,%rcx,4),%esi
    movl %esi,(%r14,%rdx,4)
    movl %eax,(%r14,%rcx,4)
    incl %edx
    decl %ecx
    jmp .Lbd_l2_reverse
.Lbd_l2_next_level:
    decl %r8d
    jmp .Lbd_l2_level
.Lbd_reorder_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

bd_reset_back:
    leaq bd_original(%rip),%r8
    leaq bd_levels(%rip),%r9
    movl bd_base(%rip),%edx
.Lbd_reset_back_loop:
    testl %edi,%edi
    jz .Lbd_reset_back_done
    decl %edi
    movzbl (%r8,%rdi),%eax
    cmpl $BD_WS,%eax
    je .Lbd_reset_back_store
    cmpl $BD_BN,%eax
    je .Lbd_reset_back_store
    cmpl $BD_LRE,%eax
    jb .Lbd_reset_back_done
.Lbd_reset_back_store:
    movb %dl,(%r9,%rdi)
    jmp .Lbd_reset_back_loop
.Lbd_reset_back_done:
    ret
.section .note.GNU-stack,"",@progbits
