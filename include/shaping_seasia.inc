# Khmer and Myanmar display ordering. The cell's original Unicode remains
# untouched: these operations apply only to bounded transient shape records.
.equ SI_CFAR,0x20000
.section .text

# Khmer split vowels have a left E component without a canonical Unicode
# decomposition. Expand once before normalization, retaining the source byte.
sh_khmer_preprocess:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    xorl %ebx,%ebx
    leaq sh_records(%rip),%r12
.Lskh_pre_loop:
    cmpl sh_count(%rip),%ebx
    jae .Lskh_pre_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%ebp
    leal -0x17be(%rbp),%eax
    cmpl $2,%eax
    jbe .Lskh_pre_expand
    subl $0x17c4,%ebp
    cmpl $1,%ebp
    ja .Lskh_pre_next
.Lskh_pre_expand:
    movq sh_face(%rip),%rdi
    movl $0x17c1,%esi
    call font_glyph
    testl %eax,%eax
    jz .Lskh_pre_next
    leal 1(%rbx),%edi
    movl $1,%esi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lskh_pre_done
    leaq 64(%r13),%rdi
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    movl $0x17c1,24(%r13)
    movl $0x17c1,%edi
    call sh_properties
    movl %eax,28(%r13)
    incl %ebx
.Lskh_pre_next:
    incl %ebx
    jmp .Lskh_pre_loop
.Lskh_pre_done:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
sh_seasia_feature_mask:
    cmpl $11,sh_indic_active(%rip)
    je .Lskh_features
    movl sh_stage(%rip),%edx
    cmpl $1,%edx
    je .Lsi_feature_local
    cmpl $16,%edx
    je .Lsi_feature_presentation
    cmpl $17,%edx
    je .Lsi_feature_final
    cmpl $5,%edx
    je .Lsmy_feature_rphf
    cmpl $7,%edx
    je .Lsmy_feature_pref
    cmpl $8,%edx
    je .Lsmy_feature_blwf
    cmpl $11,%edx
    jne .Lsh_feature_no
    cmpl $0x70737466,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsmy_feature_rphf:
    cmpl $0x72706866,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsmy_feature_pref:
    cmpl $0x70726566,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsmy_feature_blwf:
    cmpl $0x626c7766,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lskh_features:
    movl sh_stage(%rip),%edx
    cmpl $16,%edx
    je .Lsi_feature_presentation
    cmpl $17,%edx
    je .Lsi_feature_final
    cmpl $1,%edx
    jne .Lsh_feature_no
    cmpl $0x70726566,%eax
    je .Lskh_feature_pref
    cmpl $0x626c7766,%eax
    je .Lskh_feature_blwf
    cmpl $0x61627666,%eax
    je .Lskh_feature_abvf
    cmpl $0x70737466,%eax
    je .Lskh_feature_pstf
    cmpl $0x63666172,%eax
    je .Lskh_feature_cfar
    jmp .Lsi_feature_local
.Lskh_feature_pref:
    movl $SI_PREF,%eax
    ret
.Lskh_feature_blwf:
    movl $SI_BLWF,%eax
    ret
.Lskh_feature_abvf:
    movl $SI_ABVF,%eax
    ret
.Lskh_feature_pstf:
    movl $SI_PSTF,%eax
    ret
.Lskh_feature_cfar:
    movl $SI_CFAR,%eax
    ret

sh_seasia_stage_hook:
    cmpl $11,sh_indic_active(%rip)
    jne .Lsmy_hook
    cmpl $1,sh_stage(%rip)
    je sh_khmer_initial
    ret
.Lsmy_hook:
    cmpl $2,sh_stage(%rip)
    je sh_myanmar_initial
    ret

# The first Khmer base remains stationary relative to its post-base forms.
# Coeng-Ro and left vowels move to the beginning; the two-coeng bound prevents
# malformed input from giving later consonants a pre-base feature mask.
sh_khmer_initial:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    movl sh_run_start(%rip),%ebx
.Lskh_classify:
    cmpl sh_run_end(%rip),%ebx
    jae .Lskh_reorder_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%edi
    call sh_indic_properties
    movl %eax,40(%r13)
    movl $SI_BLWF|SI_ABVF|SI_PSTF,32(%r13)
    cmpl sh_run_start(%rip),%ebx
    jne .Lskh_classify_next
    movl $SI_BASE,32(%r13)
.Lskh_classify_next:
    incl %ebx
    jmp .Lskh_classify
.Lskh_reorder_start:
    movl sh_run_start(%rip),%ebx
    incl %ebx
    xorl %ebp,%ebp
.Lskh_reorder:
    cmpl sh_run_end(%rip),%ebx
    jae .Lskh_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    cmpl $0x17d2,24(%r13)
    jne .Lskh_left
    cmpl $2,%ebp
    jae .Lskh_next
    leal 1(%rbx),%eax
    cmpl sh_run_end(%rip),%eax
    jae .Lskh_next
    incl %ebp
    cmpl $0x179a,88(%r13)
    jne .Lskh_next
    orl $SI_PREF,32(%r13)
    orl $SI_PREF,96(%r13)
    movl %ebx,%edi
    movl sh_run_start(%rip),%esi
    call sh_move_record
    leal 1(%rbx),%edi
    movl sh_run_start(%rip),%esi
    incl %esi
    call sh_move_record
    leal 2(%rbx),%r14d
.Lskh_cfar:
    cmpl sh_run_end(%rip),%r14d
    jae .Lskh_coeng_done
    movl %r14d,%eax
    shlq $6,%rax
    orl $SI_CFAR,32(%r12,%rax)
    incl %r14d
    jmp .Lskh_cfar
.Lskh_coeng_done:
    movl $2,%ebp
    jmp .Lskh_next
.Lskh_left:
    movl 40(%r13),%eax
    shrl $8,%eax
    cmpl $IPC_LEFT,%eax
    jne .Lskh_next
    movl %ebx,%edi
    movl sh_run_start(%rip),%esi
    call sh_move_record
.Lskh_next:
    incl %ebx
    jmp .Lskh_reorder
.Lskh_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Myanmar: select the first base after a possible three-scalar kinzi prefix.
# A stable rank sort orders left vowels, medial Ra, base, kinzi/above marks,
# below vowels and following marks. The source order inside each class is
# preserved except repeated left vowels, which are displayed right-to-left.
sh_myanmar_initial:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    leaq sh_records(%rip),%r12
    movl sh_run_start(%rip),%ebx
    movl %ebx,%ebp
    movl %ebx,%r14d
    leal 3(%rbx),%eax
    cmpl sh_run_end(%rip),%eax
    ja .Lsmy_find_base
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%eax
    cmpl $0x1004,%eax
    je .Lsmy_kinzi_tail
    cmpl $0x101b,%eax
    je .Lsmy_kinzi_tail
    cmpl $0x105a,%eax
    jne .Lsmy_find_base
.Lsmy_kinzi_tail:
    cmpl $0x103a,88(%r13)
    jne .Lsmy_find_base
    cmpl $0x1039,152(%r13)
    jne .Lsmy_find_base
    addl $3,%ebx
    movl %ebx,%r14d
.Lsmy_find_base:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsmy_classify_start
    movl %ebx,%eax
    shlq $6,%rax
    movl 24(%r12,%rax),%edi
    call sh_indic_properties
    andl $255,%eax
    cmpl $ISC_CONSONANT,%eax
    je .Lsmy_base_found
    cmpl $ISC_CONSONANT_WITH_STACKER,%eax
    je .Lsmy_base_found
    cmpl $ISC_CONSONANT_PLACEHOLDER,%eax
    je .Lsmy_base_found
    cmpl $ISC_VOWEL_INDEPENDENT,%eax
    je .Lsmy_base_found
    incl %ebx
    jmp .Lsmy_find_base
.Lsmy_base_found:
    movl %ebx,%ebp
.Lsmy_classify_start:
    movl sh_run_start(%rip),%ebx
    movl $3,%r15d
.Lsmy_classify:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsmy_sort_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%edi
    call sh_indic_properties
    movl %eax,40(%r13)
    movl $-1,32(%r13)
    movl $3,%edx
    cmpl %r14d,%ebx
    jb .Lsmy_rank_store
    movl $1,%edx
    cmpl %ebp,%ebx
    jb .Lsmy_rank_store
    movl $2,%edx
    je .Lsmy_rank_store
    movl $1,%edx
    cmpl $0x103c,24(%r13)
    je .Lsmy_rank_store
    movl 40(%r13),%eax
    shrl $8,%eax
    xorl %edx,%edx
    cmpl $IPC_LEFT,%eax
    je .Lsmy_rank_store
    movl 40(%r13),%eax
    cmpl $(IPC_BOTTOM<<8)|ISC_VOWEL_DEPENDENT,%eax
    je .Lsmy_below_vowel
    movl %r15d,%edx
    cmpl $5,%r15d
    jne .Lsmy_rank_store
    cmpl $0x1032,24(%r13)
    je .Lsmy_before_sub
    cmpl $0x1036,24(%r13)
    je .Lsmy_before_sub
    movl $6,%r15d
    movl $6,%edx
    jmp .Lsmy_rank_store
.Lsmy_before_sub:
    movl $4,%edx
    jmp .Lsmy_rank_store
.Lsmy_below_vowel:
    cmpl $3,%r15d
    jne .Lsmy_existing_rank
    movl $5,%r15d
.Lsmy_existing_rank:
    movl %r15d,%edx
.Lsmy_rank_store:
    shll $16,%edx
    orl %edx,40(%r13)
    incl %ebx
    jmp .Lsmy_classify
.Lsmy_sort_start:
    movl sh_run_start(%rip),%ebx
    incl %ebx
.Lsmy_sort:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsmy_done
    movl %ebx,%eax
    shlq $6,%rax
    movl 40(%r12,%rax),%r14d
    shrl $16,%r14d
    movl %ebx,%ebp
.Lsmy_sort_back:
    cmpl sh_run_start(%rip),%ebp
    jbe .Lsmy_sort_move
    leal -1(%rbp),%eax
    shlq $6,%rax
    movl 40(%r12,%rax),%eax
    shrl $16,%eax
    cmpl %r14d,%eax
    jb .Lsmy_sort_move
    ja .Lsmy_sort_step
    testl %r14d,%r14d
    jnz .Lsmy_sort_move
.Lsmy_sort_step:
    decl %ebp
    jmp .Lsmy_sort_back
.Lsmy_sort_move:
    movl %ebx,%edi
    movl %ebp,%esi
    call sh_move_record
    incl %ebx
    jmp .Lsmy_sort
.Lsmy_done:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.popsection # remaining optional function placement
