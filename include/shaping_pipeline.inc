.section .bss
.balign 16
sh_pens: .skip SHAPE_MAX_GLYPHS*16
.section .text

# Typography-specific ordering of fixed-position marks. Hebrew follows the
# SBL Hebrew ordering; Arabic shadda precedes other vowel signs. These are
# display properties only and never modify the terminal's stored Unicode.
sh_properties:
    pushq %rdi
    call unicode_properties
    popq %rdx
    movl %eax,%ecx
    shrl $8,%ecx
    andl $255,%ecx
    leal -10(%rcx),%esi
    cmpl $16,%esi
    ja .Lsh_props_arabic
    leaq sh_hebrew_order(%rip),%rdi
    movzbl (%rdi,%rsi),%ecx
    jmp .Lsh_props_done
.Lsh_props_arabic:
    leal -27(%rcx),%esi
    cmpl $6,%esi
    ja .Lsh_props_other
    incl %ecx
    cmpl $34,%ecx
    jne .Lsh_props_done
    movl $27,%ecx
    jmp .Lsh_props_done
.Lsh_props_other:
    cmpl $84,%ecx
    jne .Lsh_props_telugu91
    movl $4,%ecx
.Lsh_props_telugu91:
    cmpl $91,%ecx
    jne .Lsh_props_thai
    movl $5,%ecx
.Lsh_props_thai:
    cmpl $103,%ecx
    jne .Lsh_props_tibetan
    movl $3,%ecx
.Lsh_props_tibetan:
    cmpl $0x1a60,%edx
    je .Lsh_props_late
    cmpl $0xfc6,%edx
    je .Lsh_props_late
    cmpl $0xf39,%edx
    jne .Lsh_props_done
    movl $127,%ecx
    jmp .Lsh_props_done
.Lsh_props_late:
    movl $254,%ecx
.Lsh_props_done:
    andl $0xffff00ff,%eax
    shll $8,%ecx
    orl %ecx,%eax
    cmpl $0x115f,%edx
    je .Lsh_props_hangul_filler
    cmpl $0x1160,%edx
    je .Lsh_props_hangul_filler
    cmpl $0x3164,%edx
    je .Lsh_props_hangul_filler
    cmpl $0xffa0,%edx
    jne .Lsh_props_return
.Lsh_props_hangul_filler:
    andl $~0x1000000,%eax
.Lsh_props_return:
    ret
.section .rodata
sh_hebrew_order: .byte 22,15,16,17,23,18,19,20,21,14,24,12,25,13,10,11,26
.section .text

# Canonically decompose a missing nominal glyph only if every leaf is present
# in this font. Recursion is bounded by 8 and a Unicode decomposition has at
# most 32 leaves; a failed attempt leaves the original scalar intact.
sh_decompose_collect:
    cmpl $8,%edx
    jae .Lsh_decompose_missing
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movl %edi,%ebx
    movq %rsi,%r12
    movl %edx,%r13d
    call sh_indic_properties
    andl $255,%eax
    cmpl $ISC_VOWEL_DEPENDENT,%eax
    jne .Lsh_decompose_nominal
    movl %ebx,%edi
    call unicode_decompose
    testl %eax,%eax
    jnz .Lsh_decompose_parts
.Lsh_decompose_nominal:
    movl %ebx,%edi
    movl %edi,%esi
    movq sh_face(%rip),%rdi
    call font_glyph
    testl %eax,%eax
    jz .Lsh_decompose_split
    movl %ebx,(%r12)
    movl $1,%eax
    jmp .Lsh_decompose_return
.Lsh_decompose_split:
    movl %ebx,%edi
    call unicode_decompose
    testl %eax,%eax
    jz .Lsh_decompose_return
.Lsh_decompose_parts:
    movl %edx,%r14d
    movl %eax,%edi
    movq %r12,%rsi
    leal 1(%r13),%edx
    call sh_decompose_collect
    testl %eax,%eax
    jz .Lsh_decompose_fallback
    testl %r14d,%r14d
    jz .Lsh_decompose_return
    movl %eax,%ebp
    movl %r14d,%edi
    leaq (%r12,%rbp,4),%rsi
    leal 1(%r13),%edx
    call sh_decompose_collect
    testl %eax,%eax
    jz .Lsh_decompose_fallback
    addl %ebp,%eax
    jmp .Lsh_decompose_return
.Lsh_decompose_fallback:
    movq sh_face(%rip),%rdi
    movl %ebx,%esi
    call font_glyph
    testl %eax,%eax
    jz .Lsh_decompose_return
    movl %ebx,(%r12)
    movl $1,%eax
.Lsh_decompose_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lsh_decompose_missing:
    xorl %eax,%eax
    ret

# Remove a bounded record interval, preserving logical cluster identities.
sh_erase:
    testl %esi,%esi
    jz .Lsh_erase_done
    movl sh_count(%rip),%eax
    cmpl %eax,%edi
    ja sh_bad
    subl %edi,%eax
    cmpl %eax,%esi
    ja sh_bad
    pushq %rdi
    pushq %rsi
    subq $8,%rsp
    xorl %edx,%edx
    call sh_edit_remap
    addq $8,%rsp
    popq %rsi
    popq %rdi
    movl sh_count(%rip),%eax
    subl %edi,%eax
    cmpl %eax,%esi
    ja sh_bad
    subl %esi,%eax
    movl %eax,%ecx
    shlq $6,%rcx
    subl %esi,sh_count(%rip)
    movl sh_run_end(%rip),%eax
    cmpl %edi,%eax
    jbe .Lsh_erase_address
    subl %edi,%eax
    cmpl %esi,%eax
    cmoval %esi,%eax
    subl %eax,sh_run_end(%rip)
.Lsh_erase_address:
    movl %edi,%edx
    shlq $6,%rdx
    leaq sh_records(%rip),%rdi
    addq %rdx,%rdi
    shlq $6,%rsi
    addq %rdi,%rsi
    rep movsb
.Lsh_erase_done:
    ret

# Insert esi empty slots at index edi, moving the tail backwards. New slots
# are initialized by the caller, and every expansion is charged to the bound.
sh_insert:
    movl sh_count(%rip),%eax
    cmpl %eax,%edi
    ja sh_bad
    addl %esi,%eax
    cmpl sh_record_limit(%rip),%eax
    ja sh_exhausted
    pushq %rdi
    pushq %rsi
    subq $8,%rsp
    movl %esi,%edx
    xorl %esi,%esi
    call sh_edit_remap
    addq $8,%rsp
    popq %rsi
    popq %rdi
    movl sh_count(%rip),%eax
    addl %esi,%eax
    cmpl sh_record_limit(%rip),%eax
    ja sh_exhausted
    movl sh_count(%rip),%ecx
    subl %edi,%ecx
    jb sh_bad
    movl %eax,sh_count(%rip)
    addl %esi,sh_run_end(%rip)
    movl %eax,%edx
    subl %esi,%edx
    shlq $6,%rdx
    shlq $6,%rax
    shlq $6,%rcx
    leaq sh_records-1(%rip),%rsi
    leaq (%rsi,%rax),%rdi
    addq %rdx,%rsi
    std
    rep movsb
    cld
    ret

# Stable canonical ordering within each complete grapheme, followed by
# canonical composition when the selected face contains the composed glyph.
sh_normalize:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $152,%rsp
    leaq sh_records(%rip),%r12
    xorl %ebx,%ebx
.Lsh_normalize_decompose:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_normalize_order_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%edi
    leaq 16(%rsp),%rsi
    xorl %edx,%edx
    call sh_decompose_collect
    testl %eax,%eax
    jz .Lsh_normalize_decompose_next
    movl %eax,%ebp
    leal -1(%rax),%esi
    testl %esi,%esi
    jz .Lsh_normalize_decompose_records
    leal 1(%rbx),%edi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lsh_normalize_done
.Lsh_normalize_decompose_records:
    xorl %r14d,%r14d
.Lsh_normalize_decompose_record:
    movl %r14d,%eax
    shlq $6,%rax
    leaq (%r13,%rax),%r15
    movq %r15,%rdi
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    movl 16(%rsp,%r14,4),%edi
    movl %edi,24(%r15)
    call sh_properties
    movl %eax,28(%r15)
    incl %r14d
    cmpl %ebp,%r14d
    jb .Lsh_normalize_decompose_record
    addl %ebp,%ebx
    jmp .Lsh_normalize_decompose
.Lsh_normalize_decompose_next:
    incl %ebx
    jmp .Lsh_normalize_decompose
.Lsh_normalize_order_start:
    movl $1,%ebx
.Lsh_normalize_order:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_compose_start
    movl %ebx,%ebp
.Lsh_normalize_bubble:
    testl %ebp,%ebp
    jz .Lsh_normalize_next
    movl %ebp,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 28(%r13),%eax
    shrl $8,%eax
    andl $255,%eax
    jz .Lsh_normalize_next
    movl -36(%r13),%edx
    shrl $8,%edx
    andl $255,%edx
    cmpl %eax,%edx
    jbe .Lsh_normalize_next
    movl 4(%r13),%eax
    cmpl -60(%r13),%eax
    jne .Lsh_normalize_next
    movdqu (%r13),%xmm0
    movdqu 16(%r13),%xmm1
    movdqu 32(%r13),%xmm2
    movdqu 48(%r13),%xmm3
    movdqu -64(%r13),%xmm4
    movdqu -48(%r13),%xmm5
    movdqu -32(%r13),%xmm6
    movdqu -16(%r13),%xmm7
    movdqu %xmm0,-64(%r13)
    movdqu %xmm1,-48(%r13)
    movdqu %xmm2,-32(%r13)
    movdqu %xmm3,-16(%r13)
    movdqu %xmm4,(%r13)
    movdqu %xmm5,16(%r13)
    movdqu %xmm6,32(%r13)
    movdqu %xmm7,48(%r13)
    decl %ebp
    jmp .Lsh_normalize_bubble
.Lsh_normalize_next:
    incl %ebx
    jmp .Lsh_normalize_order
.Lsh_compose_start:
    xorl %ebp,%ebp
    xorl %r15d,%r15d
    movl $1,%ebx
.Lsh_compose_record:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_variant_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl %ebp,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r14
    movl 28(%r13),%eax
    shrl $8,%eax
    andl $255,%eax
    movl %eax,0(%rsp)
    cmpl %r15d,%eax
    ja .Lsh_compose_try
    testl %r15d,%r15d
    jnz .Lsh_compose_no
.Lsh_compose_try:
    movl 24(%r14),%edi
    movl 24(%r13),%esi
    call unicode_compose
    testl %eax,%eax
    jz .Lsh_compose_no
    movl %eax,4(%rsp)
    movl %eax,%edi
    call sh_indic_properties
    andl $255,%eax
    cmpl $ISC_VOWEL_DEPENDENT,%eax
    je .Lsh_compose_no
    movq sh_face(%rip),%rdi
    movl 4(%rsp),%esi
    call font_glyph
    testl %eax,%eax
    jz .Lsh_compose_no
    movl 4(%rsp),%edi
    movl %edi,24(%r14)
    call sh_properties
    movl %eax,28(%r14)
    movl %ebx,%edi
    movl $1,%esi
    call sh_erase
    jmp .Lsh_compose_record
.Lsh_compose_no:
    movl 0(%rsp),%r15d
    testl %r15d,%r15d
    jnz .Lsh_compose_next
    movl %ebx,%ebp
.Lsh_compose_next:
    incl %ebx
    jmp .Lsh_compose_record
.Lsh_variant_start:
    movl $1,%ebx
.Lsh_variant_loop:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_normalize_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%edx
    leal -0xfe00(%rdx),%eax
    cmpl $15,%eax
    jbe .Lsh_variant_match
    leal -0xe0100(%rdx),%eax
    cmpl $239,%eax
    ja .Lsh_variant_next
.Lsh_variant_match:
    movq font_glyph_variant@GOTPCREL(%rip),%rax
    testq %rax,%rax
    jz .Lsh_variant_remove
    movq sh_face(%rip),%rdi
    movl -40(%r13),%esi
    call *%rax
    testl %eax,%eax
    jz .Lsh_variant_remove
    movl %eax,-64(%r13)
    orl $SH_VARIANT,-4(%r13)
.Lsh_variant_remove:
    movl %ebx,%edi
    movl $1,%esi
    call sh_erase
    jmp .Lsh_variant_loop
.Lsh_variant_next:
    incl %ebx
    jmp .Lsh_variant_loop
.Lsh_normalize_done:
    addq $152,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_apply_bidi:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    movl $0,sh_bidi_printable(%rip)
    movq %r12,%r14
    movl sh_count(%rip),%ecx
.Lsh_bidi_printable_scan:
    testl %ecx,%ecx
    jz .Lsh_bidi_printable_start
    movl 24(%r14),%eax
    subl $32,%eax
    cmpl $94,%eax
    ja .Lsh_bidi_general
    addq $SH_RECORD,%r14
    decl %ecx
    jmp .Lsh_bidi_printable_scan
.Lsh_bidi_printable_start:
    movl $1,sh_bidi_printable(%rip)
    movl $0,sh_bidi_base(%rip)
    xorl %ebx,%ebx
.Lsh_bidi_printable_glyphs:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_bidi_return
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r14
    movl $0,36(%r14)
    testl $SH_VARIANT,60(%r14)
    jnz .Lsh_bidi_printable_next
    movl 24(%r14),%esi
    movq sh_face(%rip),%rdi
    call font_glyph
    movl %eax,(%r14)
.Lsh_bidi_printable_next:
    incl %ebx
    jmp .Lsh_bidi_printable_glyphs
.Lsh_bidi_general:
    leaq sh_cps(%rip),%r13
    xorl %ebx,%ebx
.Lsh_bidi_cps:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_bidi_resolve
    movl %ebx,%eax
    shlq $6,%rax
    movl 24(%r12,%rax),%eax
    movl %eax,(%r13,%rbx,4)
    incl %ebx
    jmp .Lsh_bidi_cps
.Lsh_bidi_resolve:
    movq %r13,%rdi
    movl sh_count(%rip),%esi
    movl $-1,%edx
    leaq sh_levels(%rip),%rcx
    leaq sh_order(%rip),%r8
    call unicode_bidi
    movl %edx,sh_bidi_base(%rip)
    xorl %ebx,%ebx
    xorl %ebp,%ebp
    leaq sh_levels(%rip),%r13
.Lsh_bidi_map:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_bidi_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r14
    movzbl (%r13,%rbx),%edx
    cmpl $255,%edx
    jne .Lsh_bidi_keep
    # X9 removes BN from visual ordering, but default ignorables such as ZWJ
    # must survive until GSUB so emoji and joining behavior can consume them.
    movl 28(%r14),%eax
    movl %eax,%ecx
    andl $31,%ecx
    cmpl $BD_BN,%ecx
    jne .Lsh_bidi_next
    testl $0x1000000,%eax
    jz .Lsh_bidi_next
    movl sh_bidi_base(%rip),%edx
    testl %ebp,%ebp
    jz .Lsh_bidi_keep
    leal -1(%rbp),%eax
    shlq $6,%rax
    movl 36(%r12,%rax),%edx
.Lsh_bidi_keep:
    movl %edx,36(%r14)
    testl $SH_VARIANT,60(%r14)
    jnz .Lsh_bidi_copy
    movl 24(%r14),%edi
    testl $1,%edx
    jz .Lsh_bidi_nominal
    call unicode_mirror
    movl %eax,%edi
.Lsh_bidi_nominal:
    movl %edi,%esi
    movq sh_face(%rip),%rdi
    call font_glyph
    movl %eax,(%r14)
.Lsh_bidi_copy:
    movl %ebp,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdi
    movq %r14,%rsi
    movl $8,%ecx
    rep movsq
    incl %ebp
.Lsh_bidi_next:
    incl %ebx
    jmp .Lsh_bidi_map
.Lsh_bidi_done:
    movl %ebp,sh_count(%rip)
.Lsh_bidi_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Arabic-style joining masks: isolated1,initial2,medial4,final8. Transparent
# characters are skipped; ZWNJ remains U and breaks connections, ZWJ is C.
sh_joining:
    leaq sh_records(%rip),%r8
    movl sh_count(%rip),%r9d
    xorl %ecx,%ecx
    xorl %esi,%esi
    movl $-1,%r10d
.Lsh_join_loop:
    cmpl %r9d,%ecx
    jae .Lsh_join_done
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r8,%rax),%r11
    movl 28(%r11),%eax
    andl $0xff0000,%eax
    jz .Lsh_join_type
    testl %esi,%esi
    jz .Lsh_join_script_store
    cmpl %esi,%eax
    je .Lsh_join_type
    movl $-1,%r10d
.Lsh_join_script_store:
    movl %eax,%esi
.Lsh_join_type:
    movl 28(%r11),%edx
    shrl $5,%edx
    andl $7,%edx
    cmpl $5,%edx
    je .Lsh_join_next
    movl $1,32(%r11)
    testl %edx,%edx
    jz .Lsh_join_remember
    cmpl $2,%edx
    je .Lsh_join_remember
    cmpl $-1,%r10d
    je .Lsh_join_remember
    movl %r10d,%eax
    shlq $6,%rax
    leaq (%r8,%rax),%rdi
    movl 36(%rdi),%eax
    cmpl 36(%r11),%eax
    jne .Lsh_join_remember
    movl 28(%rdi),%eax
    shrl $5,%eax
    andl $7,%eax
    cmpl $2,%eax
    jb .Lsh_join_remember
    cmpl $4,%eax
    ja .Lsh_join_remember
    movl $8,32(%r11)
    movl $2,%eax
    cmpl $8,32(%rdi)
    jne .Lsh_join_previous
    movl $4,%eax
.Lsh_join_previous:
    movl %eax,32(%rdi)
.Lsh_join_remember:
    movl %ecx,%r10d
.Lsh_join_next:
    incl %ecx
    jmp .Lsh_join_loop
.Lsh_join_done:
    jmp sh_syriac_forms

sh_find_run:
    leaq sh_records(%rip),%r8
    movl sh_run_start(%rip),%ecx
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r8,%rax),%rdx
    movl 36(%rdx),%eax
    movl %eax,sh_run_level(%rip)
    xorl %r9d,%r9d
.Lsh_find_script:
    cmpl sh_count(%rip),%ecx
    jae .Lsh_find_script_ready
    cmpl 36(%rdx),%eax
    jne .Lsh_find_script_ready
    movl 28(%rdx),%r9d
    andl $0xff0000,%r9d
    jnz .Lsh_find_script_ready
    incl %ecx
    addq $SH_RECORD,%rdx
    jmp .Lsh_find_script
.Lsh_find_script_ready:
    movl %r9d,%edi
    subq $8,%rsp
    call unicode_script
    addq $8,%rsp
    movl %eax,sh_run_script(%rip)
    movl sh_run_start(%rip),%ecx
    movl %ecx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    addq %rax,%rdx
.Lsh_find_end:
    cmpl sh_count(%rip),%ecx
    jae .Lsh_find_end_done
    movl 36(%rdx),%eax
    cmpl sh_run_level(%rip),%eax
    jne .Lsh_find_end_done
    movl 28(%rdx),%eax
    andl $0xff0000,%eax
    testl %eax,%eax
    jz .Lsh_find_end_next
    cmpl %r9d,%eax
    jne .Lsh_find_end_done
.Lsh_find_end_next:
    incl %ecx
    addq $SH_RECORD,%rdx
    jmp .Lsh_find_end
.Lsh_find_end_done:
    movl %ecx,sh_run_end(%rip)
    jmp sh_indic_bound_run

# Reorder complete glyph records using the resolved levels, then remap GPOS
# attachment references and resolve their visual origins without recursive
# calls. This keeps marks attached when the run is right-to-left.
sh_visual_order:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    leaq sh_order(%rip),%r13
    leaq sh_mapping(%rip),%r14
    cmpl $0,sh_bidi_printable(%rip)
    jne .Lsh_visual_identity
    xorl %ebx,%ebx
    xorl %r8d,%r8d
    movl $255,%r9d
.Lsh_visual_indices:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_visual_level
    movl %ebx,(%r13,%rbx,4)
    movl %ebx,%eax
    shlq $6,%rax
    movl 36(%r12,%rax),%eax
    cmpl %r8d,%eax
    cmoval %eax,%r8d
    testl $1,%eax
    jz .Lsh_visual_index_next
    cmpl %r9d,%eax
    cmovbl %eax,%r9d
.Lsh_visual_index_next:
    incl %ebx
    jmp .Lsh_visual_indices
.Lsh_visual_level:
    cmpl %r9d,%r8d
    jb .Lsh_visual_copy_start
    xorl %ebx,%ebx
.Lsh_visual_run:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_visual_level_next
    movl (%r13,%rbx,4),%eax
    shlq $6,%rax
    cmpl %r8d,36(%r12,%rax)
    jae .Lsh_visual_run_start
    incl %ebx
    jmp .Lsh_visual_run
.Lsh_visual_run_start:
    movl %ebx,%edx
.Lsh_visual_run_end:
    incl %ebx
    cmpl sh_count(%rip),%ebx
    jae .Lsh_visual_reverse_start
    movl (%r13,%rbx,4),%eax
    shlq $6,%rax
    cmpl %r8d,36(%r12,%rax)
    jae .Lsh_visual_run_end
.Lsh_visual_reverse_start:
    leal -1(%rbx),%ecx
.Lsh_visual_reverse:
    cmpl %ecx,%edx
    jae .Lsh_visual_run
    movl (%r13,%rdx,4),%eax
    movl (%r13,%rcx,4),%esi
    movl %esi,(%r13,%rdx,4)
    movl %eax,(%r13,%rcx,4)
    incl %edx
    decl %ecx
    jmp .Lsh_visual_reverse
.Lsh_visual_level_next:
    decl %r8d
    jmp .Lsh_visual_level
.Lsh_visual_copy_start:
    leaq sh_temporary(%rip),%rdi
    xorl %ebx,%ebx
.Lsh_visual_copy:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_visual_restore
    movl (%r13,%rbx,4),%eax
    movl %ebx,(%r14,%rax,4)
    shlq $6,%rax
    leaq (%r12,%rax),%rsi
    movl $8,%ecx
    rep movsq
    incl %ebx
    jmp .Lsh_visual_copy
.Lsh_visual_restore:
    leaq sh_temporary(%rip),%rsi
    movq %r12,%rdi
    movl sh_count(%rip),%ecx
    shll $3,%ecx
    rep movsq
    xorl %ebp,%ebp
    jmp .Lsh_visual_pens_start
.Lsh_visual_identity:
    movq %r12,%rax
    movl sh_count(%rip),%ecx
.Lsh_visual_identity_scan:
    testl %ecx,%ecx
    jz .Lsh_visual_done
    cmpl $-1,44(%rax)
    jne .Lsh_visual_identity_attach
    addq $SH_RECORD,%rax
    decl %ecx
    jmp .Lsh_visual_identity_scan
.Lsh_visual_identity_attach:
    movl $1,%ebp
.Lsh_visual_pens_start:
    leaq sh_pens(%rip),%r13
    xorl %ebx,%ebx
    xorl %r8d,%r8d
    xorl %r9d,%r9d
.Lsh_visual_pens:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_attach_start
    movl %ebx,%eax
    shlq $4,%rax
    movq %r8,(%r13,%rax)
    movq %r9,8(%r13,%rax)
    shlq $2,%rax
    leaq (%r12,%rax),%rdx
    movslq 8(%rdx),%rax
    addq %rax,%r8
    movslq 12(%rdx),%rax
    addq %rax,%r9
    movl 44(%rdx),%eax
    cmpl $-1,%eax
    je .Lsh_visual_pens_next
    cmpl sh_count(%rip),%eax
    jae .Lsh_attach_invalid
    testl %ebp,%ebp
    jnz .Lsh_visual_pens_next
    movl (%r14,%rax,4),%eax
    movl %eax,44(%rdx)
.Lsh_visual_pens_next:
    incl %ebx
    jmp .Lsh_visual_pens
.Lsh_attach_start:
    xorl %ebx,%ebx
.Lsh_attach_outer:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_visual_done
    movl %ebx,%ecx
    xorl %ebp,%ebp
.Lsh_attach_follow:
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdx
    testl $0x40000000,60(%rdx)
    jnz .Lsh_attach_unwind
    testl $0x80000000,60(%rdx)
    jnz .Lsh_attach_invalid
    movl 44(%rdx),%eax
    cmpl $-1,%eax
    je .Lsh_attach_root
    orl $0x80000000,60(%rdx)
    movl %ecx,(%r14,%rbp,4)
    incl %ebp
    movl %eax,%ecx
    jmp .Lsh_attach_follow
.Lsh_attach_root:
    orl $0x40000000,60(%rdx)
.Lsh_attach_unwind:
    testl %ebp,%ebp
    jz .Lsh_attach_next
    decl %ebp
    movl (%r14,%rbp,4),%ecx
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdx
    movl 44(%rdx),%esi
    movl %esi,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdi
    shll $4,%esi
    shll $4,%ecx
    testl $4,60(%rdx)
    jnz .Lsh_attach_y
    movq (%r13,%rsi),%rax
    subq (%r13,%rcx),%rax
    movslq 16(%rdi),%r8
    addq %r8,%rax
    movslq 48(%rdx),%r8
    addq %r8,%rax
    movslq 16(%rdx),%r8
    addq %r8,%rax
    movslq %eax,%r8
    cmpq %r8,%rax
    jne .Lsh_attach_invalid
    movl %eax,16(%rdx)
.Lsh_attach_y:
    movq 8(%r13,%rsi),%rax
    subq 8(%r13,%rcx),%rax
    movslq 20(%rdi),%r8
    addq %r8,%rax
    movslq 52(%rdx),%r8
    addq %r8,%rax
    movslq 20(%rdx),%r8
    addq %r8,%rax
    movslq %eax,%r8
    cmpq %r8,%rax
    jne .Lsh_attach_invalid
    movl %eax,20(%rdx)
    andl $0x7fffffff,60(%rdx)
    orl $0x40000000,60(%rdx)
    jmp .Lsh_attach_unwind
.Lsh_attach_next:
    incl %ebx
    jmp .Lsh_attach_outer
.Lsh_attach_invalid:
    call sh_bad
.Lsh_visual_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_output_glyphs:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    cmpl $0,sh_error(%rip)
    jne .Lsh_output_error
    leaq sh_records(%rip),%r12
    xorl %ebx,%ebx
    xorl %ebp,%ebp
.Lsh_output_count:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_output_check
    movl %ebx,%eax
    shlq $6,%rax
    testl $0x1000000,28(%r12,%rax)
    jz .Lsh_output_count_one
    testl $SH_CHANGED,60(%r12,%rax)
    jz .Lsh_output_count_next
.Lsh_output_count_one:
    incl %ebp
.Lsh_output_count_next:
    incl %ebx
    jmp .Lsh_output_count
.Lsh_output_check:
    cmpq sh_capacity(%rip),%rbp
    ja .Lsh_output_space
    movq sh_output(%rip),%r13
    xorl %ebx,%ebx
.Lsh_output_record:
    cmpl sh_count(%rip),%ebx
    jae .Lsh_output_done
    testl $0x1000000,28(%r12)
    jz .Lsh_output_store
    testl $SH_CHANGED,60(%r12)
    jz .Lsh_output_next
.Lsh_output_store:
    movq (%r12),%rax
    movq %rax,(%r13)
    movl $8,%r14d
.Lsh_output_position:
    movl (%r12,%r14),%eax
    movl %eax,(%r13,%r14)
    addl $4,%r14d
    cmpl $24,%r14d
    jb .Lsh_output_position
    addq $24,%r13
.Lsh_output_next:
    addq $SH_RECORD,%r12
    incl %ebx
    jmp .Lsh_output_record
.Lsh_output_done:
    movl %ebp,%eax
    jmp .Lsh_output_return
.Lsh_output_error:
    movslq sh_error(%rip),%rax
    jmp .Lsh_output_return
.Lsh_output_space:
    movq $-28,%rax
.Lsh_output_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_scale:
    movq sh_face(%rip),%rax
    movl F_UPM(%rax),%ecx
    movl sh_pixels(%rip),%eax
    shlq $6,%rax
    imulq %rdi,%rax
    movq %rcx,%rdx
    shrq $1,%rdx
    addq %rdx,%rax
    cqto
    idivq %rcx
    testq %rdx,%rdx
    jns .Lsh_scale_positive
    decq %rax
.Lsh_scale_positive:
    movq $2147483647,%rdx
    cmpq %rdx,%rax
    cmovgq %rdx,%rax
    movq $-2147483648,%rdx
    cmpq %rdx,%rax
    cmovlq %rdx,%rax
    ret
