# Indic syllable classification and staged OpenType layout. Categories are
# generated from Unicode17; all operations are on bounded transient records.
.include "unicode/shaping_indic_data.inc"
.equ SI_RPHF,0x100
.equ SI_PREF,0x200
.equ SI_BLWF,0x400
.equ SI_HALF,0x800
.equ SI_ABVF,0x1000
.equ SI_PSTF,0x2000
.equ SI_VATU,0x4000
.equ SI_CJCT,0x8000
.equ SI_INIT,0x10000
.equ SI_BASE,0x80000000
.section .bss
.balign 8
sh_probe_backup: .skip 256*SH_RECORD
.section .rodata
.balign 4
# legacy tag,new tag,halant,Ra,reph behavior (0none,1implicit,2explicit).
sh_indic_configs:
    .ascii "devadev2"
    .long 0x94d,0x930,1
    .ascii "bengbng2"
    .long 0x9cd,0x9b0,1
    .ascii "gurugur2"
    .long 0xa4d,0xa30,0
    .ascii "gujrgjr2"
    .long 0xacd,0xab0,1
    .ascii "oryaory2"
    .long 0xb4d,0xb30,1
    .ascii "tamltml2"
    .long 0xbcd,0xbb0,0
    .ascii "telutel2"
    .long 0xc4d,0xc30,2
    .ascii "kndaknd2"
    .long 0xccd,0xcb0,1
    .ascii "mlymmlm2"
    .long 0xd4d,0xd30,0
    .ascii "sinhsinh"
    .long 0xdca,0xdbb,2
    .ascii "khmrkhmr"
    .long 0x17d2,0x179a,0
    .ascii "mymrmym2"
    .long 0x1039,0x1004,0
sh_indic_stages:
    .long 0,0,0,0x6e756b74,0x616b686e,0x72706866,0x726b7266
    .long 0x70726566,0x626c7766,0x68616c66,0x61627666,0x70737466
    .long 0x76617475,0x636a6374,0,0x696e6974,0,0
sh_indic_stage_masks:
    .long 0,-1,0,-1,-1,SI_RPHF,-1,SI_PREF,SI_BLWF,SI_HALF
    .long SI_ABVF,SI_PSTF,SI_VATU,SI_CJCT,0,SI_INIT,-1,-1
.section .text

sh_indic_properties:
    # Latin-1 is not uniformly zero: digits and several symbols have categories.
    cmpl $256,%edi
    jb .Lsi_props_latin1
    xorl %r8d,%r8d
    movl $SH_INDIC_RANGES,%r9d
    leaq sh_indic_ranges(%rip),%r10
.Lsi_props_search:
    cmpl %r9d,%r8d
    jae .Lsi_props_none
    leal (%r8,%r9),%eax
    shrl $1,%eax
    leaq (%rax,%rax,2),%rdx
    leaq (%r10,%rdx,4),%rdx
    cmpl (%rdx),%edi
    jb .Lsi_props_lower
    cmpl 4(%rdx),%edi
    ja .Lsi_props_upper
    movl 8(%rdx),%eax
    ret
.Lsi_props_lower:
    movl %eax,%r9d
    jmp .Lsi_props_search
.Lsi_props_upper:
    leal 1(%rax),%r8d
    jmp .Lsi_props_search
.Lsi_props_none:
    xorl %eax,%eax
    ret

.Lsi_props_latin1:
    movl %edi,%eax
    leaq sh_indic_latin1(%rip),%rdx
    movzwl (%rdx,%rax,2),%eax
    ret

# Select the script and bound the run to its complete Unicode syllable.
sh_indic_bound_run:
    movl $0,sh_indic_active(%rip)
    movl $0,sh_indic_modern(%rip)
    movl sh_run_script(%rip),%eax
    leaq sh_indic_configs(%rip),%rdx
    movl $1,%ecx
.Lsi_config:
    cmpl (%rdx),%eax
    je .Lsi_config_found
    addq $20,%rdx
    incl %ecx
    cmpl $12,%ecx
    jbe .Lsi_config
    ret
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lsi_config_found:
    movl %ecx,sh_indic_active(%rip)
    movl 8(%rdx),%eax
    movl %eax,sh_indic_virama(%rip)
    movl 12(%rdx),%eax
    movl %eax,sh_indic_ra(%rip)
    movl 16(%rdx),%eax
    movl %eax,sh_indic_reph_mode(%rip)
    cmpl $0,sh_layout_phase(%rip)
    jne .Lsi_hook_done
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movl sh_run_start(%rip),%ebx
    movl %ebx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r12
    addq %rax,%r12
    movl 4(%r12),%ebp
    xorl %r13d,%r13d
.Lsi_syllable_end:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_syllable_done
    movl 24(%r12),%r14d
    movl %r14d,%edi
    call sh_indic_properties
    andl $255,%eax
    cmpl 4(%r12),%ebp
    je .Lsi_syllable_accept
    testl %r13d,%r13d
    jz .Lsi_syllable_done
    cmpl $ISC_CONSONANT,%eax
    je .Lsi_syllable_accept
    cmpl $ISC_VOWEL_INDEPENDENT,%eax
    jne .Lsi_syllable_done
.Lsi_syllable_accept:
    movl 4(%r12),%ebp
    cmpl sh_indic_virama(%rip),%r14d
    je .Lsi_syllable_halant
    cmpl $0x200d,%r14d
    je .Lsi_syllable_next
    cmpl $ISC_NUKTA,%eax
    je .Lsi_syllable_next
    xorl %r13d,%r13d
    jmp .Lsi_syllable_next
.Lsi_syllable_halant:
    movl $1,%r13d
.Lsi_syllable_next:
    incl %ebx
    addq $64,%r12
    jmp .Lsi_syllable_end
.Lsi_syllable_done:
    movl %ebx,sh_run_end(%rip)
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Return a preferred modern OpenType tag in big-endian comparison order.
.popsection # remaining optional function placement
sh_modern_script:
    movl sh_run_script(%rip),%eax
    leaq sh_indic_configs(%rip),%rdx
    movl $12,%ecx
.Lsi_modern_loop:
    cmpl (%rdx),%eax
    je .Lsi_modern_found
    addq $20,%rdx
    decl %ecx
    jnz .Lsi_modern_loop
    cmpl $0x726d796d,%eax # mymr -> mym2
    jne .Lsi_props_none
    movl $0x6d796d32,%eax
    ret
.Lsi_modern_found:
    movl 4(%rdx),%eax
    bswap %eax
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
sh_indic_feature_mask:
    cmpl $11,sh_indic_active(%rip)
    jae sh_seasia_feature_mask
    movl sh_stage(%rip),%edx
    cmpl $1,%edx
    je .Lsi_feature_local
    cmpl $16,%edx
    je .Lsi_feature_presentation
    cmpl $17,%edx
    je .Lsi_feature_final
    leaq sh_indic_stages(%rip),%rcx
    cmpl (%rcx,%rdx,4),%eax
    jne .Lsh_feature_no
    leaq sh_indic_stage_masks(%rip),%rcx
    movl (%rcx,%rdx,4),%eax
    ret
.Lsi_feature_local:
    cmpl $0x63636d70,%eax
    je .Lsh_feature_all
    cmpl $0x6c6f636c,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsi_feature_presentation:
    cmpl $0x70726573,%eax
    je .Lsh_feature_all
    cmpl $0x61627673,%eax
    je .Lsh_feature_all
    cmpl $0x626c7773,%eax
    je .Lsh_feature_all
    cmpl $0x70737473,%eax
    je .Lsh_feature_all
    cmpl $0x68616c6e,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no
.Lsi_feature_final:
    cmpl $0x63616c74,%eax
    je .Lsh_feature_all
    cmpl $0x636c6967,%eax
    je .Lsh_feature_all
    cmpl $0x726c6967,%eax
    je .Lsh_feature_all
    jmp .Lsh_feature_no

.popsection # remaining optional function placement
sh_indic_stage_hook:
    cmpl $0,sh_indic_active(%rip)
    je .Lsi_hook_done
    cmpl $0,sh_table_kind(%rip)
    jne .Lsi_hook_done
    cmpl $11,sh_indic_active(%rip)
    jae sh_seasia_stage_hook
    cmpl $2,sh_stage(%rip)
    je sh_indic_initial
    cmpl $14,sh_stage(%rip)
    je sh_indic_final
.Lsi_hook_done:
    ret

# Locate one feature in the selected script's default language.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
sh_indic_find_feature:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    movl %edi,%r12d
    movq sh_language(%rip),%r13
    leaq 4(%r13),%rdi
    call sh_u16
    cmpl $4096,%eax
    ja .Lsi_feature_invalid
    movl %eax,%ebp
    xorl %ebx,%ebx
.Lsi_find_feature_loop:
    cmpl %ebp,%ebx
    jae .Lsi_find_feature_none
    cmpl $0,sh_error(%rip)
    jne .Lsi_find_feature_none
    leaq 6(%r13,%rbx,2),%rdi
    call sh_u16
    movl %eax,0(%rsp)
    movq sh_feature_list(%rip),%rdi
    call sh_u16
    cmpl %eax,0(%rsp)
    jae .Lsi_find_feature_next
    movl 0(%rsp),%eax
    leaq (%rax,%rax,2),%rax
    movq sh_feature_list(%rip),%rdi
    leaq 2(%rdi,%rax,2),%rdi
    call sh_u32
    cmpl %r12d,%eax
    jne .Lsi_find_feature_next
    addq $4,%rdi
    call sh_u16
    addq sh_feature_list(%rip),%rax
    jmp .Lsi_find_feature_return
.Lsi_find_feature_next:
    incl %ebx
    jmp .Lsi_find_feature_loop
.Lsi_feature_invalid:
    call sh_bad
.Lsi_find_feature_none:
    xorl %eax,%eax
.Lsi_find_feature_return:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Font-dependent consonant classification: apply a requested feature to a
# two-glyph context-free probe, then restore all live glyphs and parser state.
# Actual GSUB dispatch is reused, including contextual/extension formats.
sh_indic_probe:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $72,%rsp
    movl %esi,28(%rsp)
    movl %edx,32(%rsp)
    movl $0,40(%rsp)
    call sh_indic_find_feature
    testq %rax,%rax
    jz .Lsi_probe_done
    movq %rax,%r14
    movl sh_run_start(%rip),%eax
    movl %eax,0(%rsp)
    movl sh_run_end(%rip),%eax
    movl %eax,4(%rsp)
    movl sh_count(%rip),%eax
    movl %eax,8(%rsp)
    movl sh_record_limit(%rip),%eax
    movl %eax,16(%rsp)
    leaq sh_records(%rip),%r12
    movq %r12,%rsi
    leaq sh_probe_backup(%rip),%rdi
    movl $(256*SH_RECORD/8),%ecx
    rep movsq
    movq %r12,%rdi
    xorl %eax,%eax
    movl $(2*SH_RECORD/8),%ecx
    rep stosq
    movl 28(%rsp),%eax
    movl %eax,(%r12)
    movl 32(%rsp),%eax
    movl %eax,64(%r12)
    movl $-1,44(%r12)
    movl $-1,108(%r12)
    movl $2,sh_count(%rip)
    movl $0,sh_run_start(%rip)
    movl $2,sh_run_end(%rip)
    movl $256,sh_record_limit(%rip)
    leaq 2(%r14),%rdi
    call sh_u16
    cmpl $4096,%eax
    ja .Lsi_probe_invalid
    movl %eax,%ebp
    xorl %ebx,%ebx
.Lsi_probe_lookup:
    cmpl %ebp,%ebx
    jae .Lsi_probe_restore
    cmpl $0,sh_error(%rip)
    jne .Lsi_probe_restore
    leaq 4(%r14,%rbx,2),%rdi
    call sh_u16
    movl %eax,%edi
    xorl %esi,%esi
    xorl %edx,%edx
    call sh_apply_lookup
    cmpl $2,sh_count(%rip)
    jne .Lsi_probe_changed
    movl 28(%rsp),%eax
    cmpl (%r12),%eax
    jne .Lsi_probe_changed
    movl 32(%rsp),%eax
    cmpl 64(%r12),%eax
    jne .Lsi_probe_changed
    incl %ebx
    jmp .Lsi_probe_lookup
.Lsi_probe_changed:
    movl $1,40(%rsp)
    jmp .Lsi_probe_restore
.Lsi_probe_invalid:
    call sh_bad
.Lsi_probe_restore:
    leaq sh_probe_backup(%rip),%rsi
    movq %r12,%rdi
    movl $(256*SH_RECORD/8),%ecx
    rep movsq
    movl 0(%rsp),%eax
    movl %eax,sh_run_start(%rip)
    movl 4(%rsp),%eax
    movl %eax,sh_run_end(%rip)
    movl 8(%rsp),%eax
    movl %eax,sh_count(%rip)
    movl 16(%rsp),%eax
    movl %eax,sh_record_limit(%rip)
.Lsi_probe_done:
    movl 40(%rsp),%eax
    addq $72,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_indic_initial:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    movl sh_run_start(%rip),%ebx
    movl %ebx,sh_indic_base(%rip)
    movl $0,sh_indic_reph(%rip)
    movq sh_face(%rip),%rdi
    movl sh_indic_virama(%rip),%esi
    call font_glyph
    movl %eax,sh_indic_halant_gid(%rip)
.Lsi_initial_classify:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_initial_reph
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%edi
    call sh_indic_properties
    movl %eax,40(%r13)
    movl $SI_VATU|SI_CJCT,32(%r13)
    andl $255,%eax
    cmpl $ISC_CONSONANT,%eax
    je .Lsi_initial_base
    cmpl $ISC_CONSONANT_DEAD,%eax
    je .Lsi_initial_base
    cmpl $ISC_CONSONANT_PLACEHOLDER,%eax
    je .Lsi_initial_base
    cmpl $ISC_VOWEL_INDEPENDENT,%eax
    jne .Lsi_initial_next
.Lsi_initial_base:
    movl %ebx,sh_indic_base(%rip)
.Lsi_initial_next:
    incl %ebx
    jmp .Lsi_initial_classify
.Lsi_initial_reph:
    movl sh_run_start(%rip),%ebx
    leal 2(%rbx),%eax
    cmpl sh_run_end(%rip),%eax
    jae .Lsi_choose_base
    cmpl $0,sh_indic_reph_mode(%rip)
    je .Lsi_choose_base
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl sh_indic_ra(%rip),%eax
    cmpl 24(%r13),%eax
    jne .Lsi_choose_base
    movl sh_indic_virama(%rip),%eax
    cmpl 88(%r13),%eax
    jne .Lsi_choose_base
    movl 152(%r13),%eax
    cmpl $2,sh_indic_reph_mode(%rip)
    je .Lsi_explicit_reph
    cmpl $0x200c,%eax
    je .Lsi_choose_base
    cmpl $0x200d,%eax
    je .Lsi_choose_base
    jmp .Lsi_reph_found
.Lsi_explicit_reph:
    cmpl $0x200d,%eax
    jne .Lsi_choose_base
.Lsi_reph_found:
    movl $0x72706866,%edi
    movl (%r13),%esi
    movl 64(%r13),%edx
    call sh_indic_probe
    testl %eax,%eax
    jz .Lsi_choose_base
    movl $1,sh_indic_reph(%rip)
    orl $SI_RPHF,32(%r13)
    orl $SI_RPHF,96(%r13)
.Lsi_choose_base:
    movl sh_indic_base(%rip),%ebx
    movl sh_run_start(%rip),%ebp
    cmpl $0,sh_indic_reph(%rip)
    je .Lsi_choose_candidate
    addl $2,%ebp
.Lsi_choose_candidate:
    cmpl $0,sh_error(%rip)
    jne .Lsi_initial_done
    cmpl %ebp,%ebx
    jbe .Lsi_initial_masks
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl $0x626c7766,%edi
    call sh_indic_probe_consonant
    testl %eax,%eax
    jnz .Lsi_previous_base
    movl $0x70737466,%edi
    call sh_indic_probe_consonant
    testl %eax,%eax
    jnz .Lsi_previous_base
    movl $0x70726566,%edi
    call sh_indic_probe_consonant
    testl %eax,%eax
    jz .Lsi_initial_masks
.Lsi_previous_base:
    decl %ebx
    cmpl %ebp,%ebx
    jb .Lsi_initial_masks
    movl %ebx,%eax
    shlq $6,%rax
    movl 40(%r12,%rax),%eax
    andl $255,%eax
    cmpl $ISC_CONSONANT,%eax
    je .Lsi_choose_store
    cmpl $ISC_VOWEL_INDEPENDENT,%eax
    jne .Lsi_previous_base
.Lsi_choose_store:
    movl %ebx,sh_indic_base(%rip)
    jmp .Lsi_choose_candidate
.Lsi_initial_masks:
    movl sh_indic_base(%rip),%ebp
    movl sh_run_start(%rip),%ebx
.Lsi_mask_loop:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_matra_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    cmpl %ebp,%ebx
    jb .Lsi_mask_before
    je .Lsi_mask_base
    orl $SI_PREF|SI_BLWF|SI_ABVF|SI_PSTF,32(%r13)
    jmp .Lsi_mask_joiner
.Lsi_mask_before:
    orl $SI_HALF,32(%r13)
    jmp .Lsi_mask_joiner
.Lsi_mask_base:
    orl $SI_BASE,32(%r13)
.Lsi_mask_joiner:
    cmpl $0x200d,24(%r13)
    jne .Lsi_mask_next
    movl %ebx,%ecx
.Lsi_zwj_previous:
    cmpl sh_run_start(%rip),%ecx
    jbe .Lsi_mask_next
    decl %ecx
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdx
    movl 40(%rdx),%eax
    andl $255,%eax
    cmpl $ISC_CONSONANT,%eax
    jne .Lsi_zwj_previous
    orl $SI_HALF,32(%rdx)
.Lsi_mask_next:
    incl %ebx
    jmp .Lsi_mask_loop
.Lsi_matra_start:
    movl sh_run_start(%rip),%ebp
    cmpl $0,sh_indic_reph(%rip)
    je .Lsi_matra_loop_start
    addl $2,%ebp
.Lsi_matra_loop_start:
    movl %ebp,%ebx
.Lsi_matra_loop:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_post_matra_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 40(%r13),%eax
    shrl $8,%eax
    cmpl $IPC_LEFT,%eax
    jne .Lsi_matra_next
    orl $32,60(%r13)
    movl sh_run_start(%rip),%eax
    testl %eax,%eax
    jz .Lsi_matra_initial
    decl %eax
    shlq $6,%rax
    movl 24(%r12,%rax),%edi
    call sh_indic_properties
    testl %eax,%eax
    jnz .Lsi_matra_move
.Lsi_matra_initial:
    orl $SI_INIT,32(%r13)
.Lsi_matra_move:
    movl %ebx,%edi
    movl %ebp,%esi
    call sh_move_record
    incl %ebp
.Lsi_matra_next:
    incl %ebx
    jmp .Lsi_matra_loop
.Lsi_post_matra_start:
    movl sh_indic_active(%rip),%eax
    cmpl $7,%eax
    je .Lsi_post_matra_base
    cmpl $8,%eax
    jne .Lsi_initial_done
.Lsi_post_matra_base:
    call sh_indic_find_base
    leal 1(%rax),%ebp
    movl %ebp,%ebx
.Lsi_post_matra_loop:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_initial_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 40(%r13),%eax
    andl $255,%eax
    cmpl $ISC_VOWEL_DEPENDENT,%eax
    jne .Lsi_post_matra_next
    cmpl $8,sh_indic_active(%rip)
    jne .Lsi_post_matra_move
    movl 24(%r13),%eax
    subl $0xcd5,%eax
    cmpl $1,%eax # Kannada length marks stay after the subjoined forms.
    jbe .Lsi_post_matra_next
.Lsi_post_matra_move:
    movl %ebx,%edi
    movl %ebp,%esi
    call sh_move_record
    incl %ebp
.Lsi_post_matra_next:
    incl %ebx
    jmp .Lsi_post_matra_loop
.Lsi_initial_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Internal convention: r13 points to the candidate consonant record.
sh_indic_probe_consonant:
    movl sh_indic_halant_gid(%rip),%esi
    movl (%r13),%edx
    cmpl $0,sh_indic_modern(%rip)
    jne sh_indic_probe
    xchgl %esi,%edx
    jmp sh_indic_probe

# Find the surviving base marker. Ligature formation transfers the marker
# when an earlier component consumes the designated base consonant.
sh_indic_find_base:
    movl sh_run_start(%rip),%eax
    leaq sh_records(%rip),%rdx
.Lsi_find_base:
    cmpl sh_run_end(%rip),%eax
    jae .Lsi_find_base_fallback
    movl %eax,%ecx
    shlq $6,%rcx
    testl $SI_BASE,32(%rdx,%rcx)
    jnz .Lsi_find_base_done
    incl %eax
    jmp .Lsi_find_base
.Lsi_find_base_fallback:
    movl sh_run_start(%rip),%eax
.Lsi_find_base_done:
    movl %eax,sh_indic_base(%rip)
    ret

sh_indic_final:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    call sh_indic_find_base
    movl %eax,%ebp
    movl sh_run_start(%rip),%ebx
.Lsi_final_matras:
    cmpl %ebp,%ebx
    jae .Lsi_final_reph_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    testl $32,60(%r13)
    jz .Lsi_final_matra_next
    leal 1(%rbx),%r14d
    movl %ebx,%esi
.Lsi_final_halants:
    cmpl %ebp,%r14d
    jae .Lsi_final_matra_move
    movl %r14d,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdx
    movl sh_indic_halant_gid(%rip),%eax
    cmpl (%rdx),%eax
    jne .Lsi_final_halant_next
    movl %r14d,%esi
    leal 1(%r14),%eax
    cmpl %ebp,%eax
    jae .Lsi_final_halant_next
    movl 88(%rdx),%eax
    subl $0x200c,%eax
    cmpl $1,%eax
    ja .Lsi_final_halant_next
    incl %esi
.Lsi_final_halant_next:
    incl %r14d
    jmp .Lsi_final_halants
.Lsi_final_matra_move:
    movl %ebx,%edi
    call sh_move_record
.Lsi_final_matra_next:
    incl %ebx
    jmp .Lsi_final_matras
.Lsi_final_reph_start:
    movl sh_run_start(%rip),%ebx
.Lsi_final_reph:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_final_pref_start
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    testl $8,60(%r13)
    jz .Lsi_final_reph_next
    leal 1(%rbx),%ebp
.Lsi_final_reph_end:
    cmpl sh_run_end(%rip),%ebp
    jae .Lsi_final_reph_move
    movl %ebp,%eax
    shlq $6,%rax
    movl 40(%r12,%rax),%eax
    andl $255,%eax
    cmpl $ISC_BINDU,%eax
    je .Lsi_final_reph_move
    cmpl $ISC_VISARGA,%eax
    je .Lsi_final_reph_move
    cmpl $ISC_CANTILLATION_MARK,%eax
    je .Lsi_final_reph_move
    incl %ebp
    jmp .Lsi_final_reph_end
.Lsi_final_reph_move:
    movl %ebx,%edi
    leal -1(%rbp),%esi
    call sh_move_record
    jmp .Lsi_final_pref_start
.Lsi_final_reph_next:
    incl %ebx
    jmp .Lsi_final_reph
.Lsi_final_pref_start:
    call sh_indic_find_base
    movl %eax,%ebp
    leal 1(%rbp),%ebx
.Lsi_final_pref:
    cmpl sh_run_end(%rip),%ebx
    jae .Lsi_final_done
    movl %ebx,%eax
    shlq $6,%rax
    testl $16,60(%r12,%rax)
    jz .Lsi_final_pref_next
    movl %ebx,%edi
    movl %ebp,%esi
    call sh_move_record
    incl %ebp
.Lsi_final_pref_next:
    incl %ebx
    jmp .Lsi_final_pref
.Lsi_final_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Tag actual substitutions for reph/pref final reordering.
.popsection # remaining optional function placement
sh_indic_note:
    orl $SH_CHANGED,60(%rdi)
    cmpl $0,sh_indic_active(%rip)
    je .Lsi_note_done
    cmpl $5,sh_stage(%rip)
    jne .Lsi_note_pref
    orl $8,60(%rdi)
.Lsi_note_pref:
    cmpl $7,sh_stage(%rip)
    jne .Lsi_note_done
    orl $16,60(%rdi)
.Lsi_note_done:
    ret
