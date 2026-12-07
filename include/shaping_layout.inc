.section .text
sh_gdef_initialize:
    pushq %rbx
    movq $0,sh_gdef_class(%rip)
    movq $0,sh_gdef_attach(%rip)
    movq $0,sh_gdef_sets(%rip)
    movq sh_face(%rip),%rax
    movq F_GDEF(%rax),%rbx
    testq %rbx,%rbx
    jz .Lsh_gdef_done
    cmpq $12,F_GDEF+8(%rax)
    jb .Lsh_gdef_done
    movq F_GDEF+8(%rax),%rdx
    addq %rbx,%rdx
    movq %rdx,sh_gdef_end(%rip)
    leaq 4(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsh_gdef_attach
    addq %rbx,%rax
    movq %rax,sh_gdef_class(%rip)
.Lsh_gdef_attach:
    leaq 10(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsh_gdef_version
    addq %rbx,%rax
    movq %rax,sh_gdef_attach(%rip)
.Lsh_gdef_version:
    movq %rbx,%rdi
    call sh_u32
    cmpl $0x10002,%eax
    jb .Lsh_gdef_done
    leaq 12(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsh_gdef_done
    addq %rbx,%rax
    movq %rax,sh_gdef_sets(%rip)
.Lsh_gdef_done:
    popq %rbx
    ret

sh_glyph_class:
    pushq %rbx
    movl %edi,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rbx
    addq %rax,%rbx
    movq sh_gdef_class(%rip),%rdi
    movl (%rbx),%esi
    call sh_class
    # A present GDEF class table is authoritative, including class zero.
    # Some spacing vowels are deliberately unclassified so IgnoreMarks
    # lookups can form their consonant-vowel ligatures.
    cmpq $0,sh_gdef_class(%rip)
    jne .Lsh_glyph_class_done
    movl $3,%eax
    testl $0x6000000,28(%rbx)
    jnz .Lsh_glyph_class_done
    movl $2,%eax
    cmpl $1,56(%rbx)
    ja .Lsh_glyph_class_done
    movl $1,%eax
.Lsh_glyph_class_done:
    popq %rbx
    ret

# Position,LookupFlag,mark filtering set -> boolean eligible.
sh_eligible:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi,%ebx
    movl %esi,%r12d
    movl %edx,%r13d
    call sh_glyph_class
    cmpl $1,%eax
    jne .Lsh_eligible_ligature
    testl $2,%r12d
    jnz .Lsh_eligible_no
    jmp .Lsh_eligible_yes
.Lsh_eligible_ligature:
    cmpl $2,%eax
    jne .Lsh_eligible_mark
    testl $4,%r12d
    jnz .Lsh_eligible_no
    jmp .Lsh_eligible_yes
.Lsh_eligible_mark:
    cmpl $3,%eax
    jne .Lsh_eligible_yes
    testl $8,%r12d
    jnz .Lsh_eligible_no
    testl $16,%r12d
    jnz .Lsh_eligible_set
    shrl $8,%r12d
    testl %r12d,%r12d
    jz .Lsh_eligible_yes
    movl %ebx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    movq sh_gdef_attach(%rip),%rdi
    call sh_class
    cmpl %r12d,%eax
    jne .Lsh_eligible_no
    jmp .Lsh_eligible_yes
.Lsh_eligible_set:
    movq sh_gdef_sets(%rip),%r12
    testq %r12,%r12
    jz .Lsh_eligible_no
    movq %r12,%rdi
    call sh_u16
    cmpl $1,%eax
    jne .Lsh_eligible_no
    leaq 2(%r12),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsh_eligible_no
    leaq 4(%r12,%r13,4),%rdi
    call sh_u32
    leaq (%r12,%rax),%rdi
    movl %ebx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_coverage
    testl %eax,%eax
    js .Lsh_eligible_no
.Lsh_eligible_yes:
    movl $1,%eax
    jmp .Lsh_eligible_return
.Lsh_eligible_no:
    xorl %eax,%eax
.Lsh_eligible_return:
    popq %r13
    popq %r12
    popq %rbx
    ret

# Search strictly after current position in the requested logical direction.
sh_next:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8,%rsp
    movl %edi,%ebx
    movl %esi,%r12d
    movl %edx,%r13d
    movl %ecx,%r14d
.Lsh_next_loop:
    addl %r12d,%ebx
    cmpl sh_run_start(%rip),%ebx
    jb .Lsh_next_none
    cmpl sh_run_end(%rip),%ebx
    jae .Lsh_next_none
    movl %ebx,%edi
    movl %r13d,%esi
    movl %r14d,%edx
    call sh_eligible
    testl %eax,%eax
    jz .Lsh_next_loop
    movl %ebx,%eax
    jmp .Lsh_next_return
.Lsh_next_none:
    movl $-1,%eax
.Lsh_next_return:
    addq $8,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

# Script/default-language selection and feature stages. Offsets originate
# from the font table containing them, never from host pointers or glyph data.
sh_layout_run:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movq sh_face(%rip),%rbx
    movl sh_table_kind(%rip),%eax
    shll $4,%eax
    movq F_GSUB(%rbx,%rax),%r12
    movq F_GSUB+8(%rbx,%rax),%rdx
    testq %r12,%r12
    jz .Lsh_layout_done
    cmpq $10,%rdx
    jb .Lsh_layout_done
    movq %r12,sh_layout(%rip)
    addq %r12,%rdx
    movq %rdx,sh_layout_end(%rip)
    movq %r12,%rdi
    call sh_u16
    cmpl $1,%eax
    jne .Lsh_layout_done
    leaq 8(%r12),%rdi
    call sh_u16
    leaq (%r12,%rax),%rdi
    movq %rdi,sh_lookup_list(%rip)
    call sh_u16
    cmpl $SH_MAX_LOOKUPS,%eax
    ja .Lsh_layout_limit
    movl %eax,sh_lookup_count(%rip)
    leaq 6(%r12),%rdi
    call sh_u16
    addq %r12,%rax
    movq %rax,sh_feature_list(%rip)
    leaq 4(%r12),%rdi
    call sh_u16
    leaq (%r12,%rax),%rbx
    movq %rbx,%rdi
    call sh_u16
    cmpl $256,%eax
    ja .Lsh_layout_limit
    movl %eax,%r13d
    movl $-1,%r14d
    movl $-1,%r15d
    call sh_modern_script
    movl %eax,16(%rsp)
    movl $-1,4(%rsp)
    xorl %ebp,%ebp
.Lsh_script_search:
    cmpl %r13d,%ebp
    jae .Lsh_script_select
    leaq (%rbp,%rbp,2),%rax
    leaq 2(%rbx,%rax,2),%rdi
    call sh_u32
    cmpl $0x44464c54,%eax
    jne .Lsh_script_desired
    movl %ebp,%r14d
.Lsh_script_desired:
    movl sh_run_script(%rip),%edx
    bswap %edx
    cmpl %edx,%eax
    jne .Lsh_script_modern
    movl %ebp,%r15d
.Lsh_script_modern:
    cmpl 16(%rsp),%eax
    jne .Lsh_script_next
    movl %ebp,4(%rsp)
.Lsh_script_next:
    incl %ebp
    jmp .Lsh_script_search
.Lsh_script_select:
    movl 4(%rsp),%eax
    cmpl $-1,%eax
    je .Lsh_script_legacy
    movl %eax,%r15d
    movl $1,sh_indic_modern(%rip)
.Lsh_script_legacy:
    cmpl $-1,%r15d
    cmovel %r14d,%r15d
    cmpl $-1,%r15d
    je .Lsh_layout_done
    leaq (%r15,%r15,2),%rax
    leaq 6(%rbx,%rax,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r12
    movq %r12,%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsh_layout_done
    addq %r12,%rax
    movq %rax,sh_language(%rip)
    movl $0,sh_stage(%rip)
.Lsh_layout_stage:
    call sh_indic_stage_hook
    call sh_build_lookups
    cmpl $0,sh_error(%rip)
    jne .Lsh_layout_done
    xorl %ebx,%ebx
.Lsh_layout_lookup:
    cmpl sh_lookup_count(%rip),%ebx
    jae .Lsh_layout_next_stage
    leaq sh_lookup_masks(%rip),%rax
    movl (%rax,%rbx,4),%eax
    testl %eax,%eax
    jz .Lsh_layout_next_lookup
    movl %eax,sh_form_mask(%rip)
    movl %ebx,%edi
    call sh_lookup_reverse
    movl %eax,0(%rsp)
    movl sh_run_start(%rip),%ebp
    testl %eax,%eax
    jz .Lsh_layout_position
    movl sh_run_end(%rip),%ebp
    decl %ebp
.Lsh_layout_position:
    cmpl sh_run_end(%rip),%ebp
    jae .Lsh_layout_next_lookup
    cmpl sh_run_start(%rip),%ebp
    jb .Lsh_layout_next_lookup
    cmpl $0,sh_error(%rip)
    jne .Lsh_layout_done
    cmpl $-1,sh_form_mask(%rip)
    je .Lsh_layout_apply
    movl %ebp,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl 32(%rdx,%rax),%eax
    testl sh_form_mask(%rip),%eax
    jz .Lsh_layout_advance
.Lsh_layout_apply:
    movl sh_count(%rip),%eax
    movl %eax,4(%rsp)
    movl %ebx,%edi
    movl %ebp,%esi
    xorl %edx,%edx
    call sh_apply_lookup
    cmpl $0,0(%rsp)
    jne .Lsh_layout_advance
    testl %eax,%eax
    js .Lsh_layout_advance
    cmpl %ebp,%eax
    ja .Lsh_layout_new_position
    movl sh_count(%rip),%edx
    cmpl 4(%rsp),%edx
    jae .Lsh_layout_advance
.Lsh_layout_new_position:
    movl %eax,%ebp
    jmp .Lsh_layout_position
.Lsh_layout_advance:
    cmpl $0,0(%rsp)
    jne .Lsh_layout_retreat
    incl %ebp
    jmp .Lsh_layout_position
.Lsh_layout_retreat:
    decl %ebp
    jmp .Lsh_layout_position
.Lsh_layout_next_lookup:
    incl %ebx
    jmp .Lsh_layout_lookup
.Lsh_layout_next_stage:
    incl sh_stage(%rip)
    movl $5,%eax
    cmpl $0,sh_table_kind(%rip)
    jne .Lsh_layout_position_bound
    cmpl $0,sh_indic_active(%rip)
    je .Lsh_layout_stage_bound
    movl $17,%eax
    jmp .Lsh_layout_stage_bound
.Lsh_layout_position_bound:
    movl $1,%eax
.Lsh_layout_stage_bound:
    cmpl sh_stage(%rip),%eax
    jae .Lsh_layout_stage
    jmp .Lsh_layout_done
.Lsh_layout_limit:
    call sh_exhausted
.Lsh_layout_done:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_build_lookups:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    leaq sh_lookup_masks(%rip),%rdi
    # Both feature writes and lookup iteration are bounded by this table's
    # validated count; a later larger table clears its own complete prefix.
    movl sh_lookup_count(%rip),%ecx
    xorl %eax,%eax
    rep stosl
    movq sh_language(%rip),%r12
    cmpl $0,sh_stage(%rip)
    jne .Lsh_build_optional
    leaq 2(%r12),%rdi
    call sh_u16
    cmpl $65535,%eax
    je .Lsh_build_done
    movl %eax,%edi
    movl $-1,%esi
    call sh_add_feature
    jmp .Lsh_build_done
.Lsh_build_optional:
    leaq 4(%r12),%rdi
    call sh_u16
    cmpl $4096,%eax
    ja .Lsh_build_limit
    movl %eax,%r13d
    xorl %ebx,%ebx
.Lsh_build_feature:
    cmpl %r13d,%ebx
    jae .Lsh_build_done
    cmpl $0,sh_error(%rip)
    jne .Lsh_build_done
    leaq 6(%r12,%rbx,2),%rdi
    call sh_u16
    movl %eax,%ebp
    movq sh_feature_list(%rip),%rdi
    call sh_u16
    cmpl %eax,%ebp
    jae .Lsh_build_next
    leaq (%rbp,%rbp,2),%rax
    movq sh_feature_list(%rip),%rdi
    leaq 2(%rdi,%rax,2),%rdi
    call sh_u32
    call sh_feature_mask
    testl %eax,%eax
    jz .Lsh_build_next
    movl %eax,%esi
    movl %ebp,%edi
    call sh_add_feature
.Lsh_build_next:
    incl %ebx
    jmp .Lsh_build_feature
.Lsh_build_limit:
    call sh_exhausted
.Lsh_build_done:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_feature_mask:
    cmpl $0,sh_table_kind(%rip)
    jne .Lsh_feature_position
    cmpl $0,sh_indic_active(%rip)
    jne sh_indic_feature_mask
    movl sh_stage(%rip),%edx
    cmpl $1,%edx
    jne .Lsh_feature_locl
    cmpl $0x63636d70,%eax #ccmp
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsh_feature_locl:
    cmpl $2,%edx
    jne .Lsh_feature_forms
    cmpl $0x6c6f636c,%eax #locl
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsh_feature_forms:
    cmpl $3,%edx
    jne .Lsh_feature_required_ligatures
    cmpl $0x676e6168,sh_run_script(%rip) # hang
    je .Lsh_feature_jamo
    cmpl $0x69736f6c,%eax
    je .Lsh_feature_isol
    cmpl $0x696e6974,%eax
    je .Lsh_feature_init
    cmpl $0x6d656469,%eax
    je .Lsh_feature_medi
    cmpl $0x66696e61,%eax
    je .Lsh_feature_fina
    cmpl $0x66696e32,%eax
    je .Lsh_feature_fin2
    cmpl $0x66696e33,%eax
    je .Lsh_feature_fin3
    cmpl $0x6d656432,%eax
    je .Lsh_feature_med2
    jmp .Lsh_feature_no
.Lsh_feature_jamo:
    cmpl $0x6c6a6d6f,%eax
    je .Lsh_feature_all
    cmpl $0x766a6d6f,%eax
    je .Lsh_feature_all
    cmpl $0x746a6d6f,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsh_feature_required_ligatures:
    cmpl $4,%edx
    jne .Lsh_feature_final
    cmpl $0x726c6967,%eax #rlig
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsh_feature_final:
    cmpl $0x6c696761,%eax #liga
    je .Lsh_feature_all
    cmpl $0x636c6967,%eax #clig
    je .Lsh_feature_all
    cmpl $0x63616c74,%eax #calt
    je .Lsh_feature_all
    cmpl $0x72636c74,%eax #rclt
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsh_feature_position:
    cmpl $0x6b65726e,%eax #kern
    jne .Lsh_feature_position_marks
    movl $1,sh_gpos_kern(%rip)
    jmp .Lsh_feature_all
.Lsh_feature_position_marks:
    cmpl $0x6d61726b,%eax #mark
    je .Lsh_feature_all
    cmpl $0x6d6b6d6b,%eax #mkmk
    je .Lsh_feature_all
    cmpl $0x63757273,%eax #curs
    je .Lsh_feature_all
    cmpl $0x64697374,%eax #dist
    je .Lsh_feature_all
    cmpl $0x6162766d,%eax #abvm
    je .Lsh_feature_all
    cmpl $0x626c776d,%eax #blwm
    jne .Lsh_feature_no
.Lsh_feature_all:
    movl $-1,%eax
    ret
.Lsh_feature_isol:
    movl $1,%eax
    ret
.Lsh_feature_init:
    movl $2,%eax
    ret
.Lsh_feature_medi:
    movl $4,%eax
    ret
.Lsh_feature_fina:
    movl $8,%eax
    ret
.Lsh_feature_fin2:
    movl $16,%eax
    ret
.Lsh_feature_fin3:
    movl $32,%eax
    ret
.Lsh_feature_med2:
    movl $64,%eax
    ret
.Lsh_feature_no:
    xorl %eax,%eax
    ret

sh_add_feature:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    movl %edi,%ebx
    movl %esi,%r12d
    movq sh_feature_list(%rip),%r13
    movq %r13,%rdi
    call sh_u16
    cmpl %eax,%ebx
    jae .Lsh_add_feature_done
    leaq (%rbx,%rbx,2),%rax
    leaq 6(%r13,%rax,2),%rdi
    call sh_u16
    addq %rax,%r13
    leaq 2(%r13),%rdi
    call sh_u16
    cmpl $SH_MAX_LOOKUPS,%eax
    ja .Lsh_add_feature_limit
    movl %eax,%ebp
    xorl %ebx,%ebx
.Lsh_add_lookup:
    cmpl %ebp,%ebx
    jae .Lsh_add_feature_done
    leaq 4(%r13,%rbx,2),%rdi
    call sh_u16
    cmpl sh_lookup_count(%rip),%eax
    jae .Lsh_add_feature_next
    leaq sh_lookup_masks(%rip),%rdx
    orl %r12d,(%rdx,%rax,4)
.Lsh_add_feature_next:
    incl %ebx
    jmp .Lsh_add_lookup
.Lsh_add_feature_limit:
    call sh_exhausted
.Lsh_add_feature_done:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_lookup_reverse:
    cmpl $0,sh_table_kind(%rip)
    jne .Lsh_feature_no
    pushq %rbx
    movq sh_lookup_list(%rip),%rbx
    leaq 2(%rbx,%rdi,2),%rdi
    call sh_u16
    addq %rax,%rbx
    movq %rbx,%rdi
    call sh_u16
    cmpl $8,%eax
    je .Lsh_reverse_yes
    cmpl $7,%eax
    jne .Lsh_reverse_no
    leaq 4(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsh_reverse_no
    leaq 6(%rbx),%rdi
    call sh_u16
    leaq 2(%rbx,%rax),%rdi
    call sh_u16
    cmpl $8,%eax
    jne .Lsh_reverse_no
.Lsh_reverse_yes:
    movl $1,%eax
    popq %rbx
    ret
.Lsh_reverse_no:
    xorl %eax,%eax
    popq %rbx
    ret

# Lookup index,position,depth -> next input position on match, -1 on no match.
# Recursion is limited independently of the work budget for contextual fonts.
sh_apply_lookup:
    cmpl $16,%edx
    jae .Lsh_apply_limit_leaf
    cmpl sh_lookup_count(%rip),%edi
    jae .Lsh_apply_none_leaf
    cmpl sh_run_start(%rip),%esi
    jb .Lsh_apply_none_leaf
    cmpl sh_run_end(%rip),%esi
    jae .Lsh_apply_none_leaf
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movl %esi,%r12d
    movl %edx,0(%rsp)
    movq sh_lookup_list(%rip),%rbx
    leaq 2(%rbx,%rdi,2),%rdi
    call sh_u16
    addq %rax,%rbx
    movq %rbx,%rdi
    call sh_u16
    movl %eax,4(%rsp)
    leaq 2(%rbx),%rdi
    call sh_u16
    movl %eax,%r13d
    leaq 4(%rbx),%rdi
    call sh_u16
    # Noto CJK has 268 contextual subtables in one lookup. Iteration is
    # bounded independently by the shared font-read work budget.
    cmpl $4096,%eax
    ja .Lsh_apply_limit
    movl %eax,%r15d
    xorl %r14d,%r14d
    testl $16,%r13d
    jz .Lsh_apply_eligibility
    leaq 6(%rbx,%r15,2),%rdi
    call sh_u16
    movl %eax,%r14d
.Lsh_apply_eligibility:
    movl %r12d,%edi
    movl %r13d,%esi
    movl %r14d,%edx
    call sh_eligible
    testl %eax,%eax
    jz .Lsh_apply_none
    xorl %ebp,%ebp
.Lsh_apply_subtable:
    cmpl %r15d,%ebp
    jae .Lsh_apply_none
    cmpl $0,sh_error(%rip)
    jne .Lsh_apply_none
    leaq 6(%rbx,%rbp,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl 4(%rsp),%esi
    movl %r12d,%edx
    movl %r13d,%ecx
    movl %r14d,%r8d
    movl 0(%rsp),%r9d
    incl %r9d
    cmpl $0,sh_table_kind(%rip)
    jne .Lsh_apply_position
    call sh_gsub_subtable
    jmp .Lsh_apply_result
.Lsh_apply_position:
    call sh_gpos_subtable
.Lsh_apply_result:
    testl %eax,%eax
    jns .Lsh_apply_return
    incl %ebp
    jmp .Lsh_apply_subtable
.Lsh_apply_limit:
    call sh_exhausted
.Lsh_apply_none:
    movl $-1,%eax
.Lsh_apply_return:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lsh_apply_limit_leaf:
    movl $-7,sh_error(%rip)
.Lsh_apply_none_leaf:
    movl $-1,%eax
    ret
