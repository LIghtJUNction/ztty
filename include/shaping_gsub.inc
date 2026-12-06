.section .bss
.balign 8
sh_match_base: .skip 8
sh_match_store: .skip 8
sh_match_flags: .skip 4
sh_match_set: .skip 4
sh_context_active: .skip 4
.balign 8
# Active contextual match maps are remapped by every actual insert/delete.
sh_context_maps: .skip 16*16
# Context sequence indices address the results of preceding actions. Each
# bounded map may grow after a multiple substitution, up to the glyph bound.
sh_context_indices: .skip 16*SHAPE_MAX_GLYPHS*4
.section .text

sh_gsub_subtable:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $312,%rsp
    movq %rdi,%rbx
    movl %esi,12(%rsp)
    movl %edx,%r12d
    movl %ecx,0(%rsp)
    movl %r8d,4(%rsp)
    movl %r9d,8(%rsp)
    cmpl $5,%esi
    je .Lsg_context
    cmpl $6,%esi
    je .Lsg_context
    cmpl $7,%esi
    je .Lsg_extension
    call sh_u16
    movl %eax,16(%rsp)
    leaq 2(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_coverage
    testl %eax,%eax
    js .Lsg_none
    movl %eax,%r13d
    cmpl $1,12(%rsp)
    je .Lsg_single
    cmpl $2,12(%rsp)
    je .Lsg_multiple
    cmpl $3,12(%rsp)
    je .Lsg_alternate
    cmpl $4,12(%rsp)
    je .Lsg_ligature
    cmpl $8,12(%rsp)
    je .Lsg_reverse
    jmp .Lsg_none
.Lsg_extension:
    call sh_u16
    cmpl $1,%eax
    jne .Lsg_none
    leaq 2(%rbx),%rdi
    call sh_u16
    cmpl $7,%eax
    je .Lsg_invalid
    movl %eax,%r13d
    leaq 4(%rbx),%rdi
    call sh_u32
    leaq (%rbx,%rax),%rdi
    movl %r13d,%esi
    movl %r12d,%edx
    movl 0(%rsp),%ecx
    movl 4(%rsp),%r8d
    movl 8(%rsp),%r9d
    call sh_gsub_subtable
    jmp .Lsg_return
.Lsg_context:
    subl $5,%esi
    call sh_context
    jmp .Lsg_return
.Lsg_single:
    cmpl $1,16(%rsp)
    jne .Lsg_single_two
    leaq 4(%rbx),%rdi
    call sh_s16
    movl %r12d,%edx
    shlq $6,%rdx
    leaq sh_records(%rip),%rcx
    addl (%rcx,%rdx),%eax
    andl $65535,%eax
    jmp .Lsg_store
.Lsg_single_two:
    cmpl $2,16(%rsp)
    jne .Lsg_none
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsg_none
    leaq 6(%rbx,%r13,2),%rdi
    call sh_u16
    jmp .Lsg_store
.Lsg_alternate:
    cmpl $1,16(%rsp)
    jne .Lsg_none
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsg_none
    leaq 6(%rbx,%r13,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    movq %r14,%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsg_none
    leaq 2(%r14),%rdi
    call sh_u16
    jmp .Lsg_store
.Lsg_multiple:
    cmpl $1,16(%rsp)
    jne .Lsg_none
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsg_none
    leaq 6(%rbx,%r13,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    movq %r14,%rdi
    call sh_u16
    cmpl $256,%eax
    ja .Lsg_limit
    movl %eax,%ebp
    testl %eax,%eax
    jnz .Lsg_multiple_insert
    movl %r12d,%edi
    movl $1,%esi
    call sh_erase
    movl %r12d,%eax
    jmp .Lsg_return
.Lsg_multiple_insert:
    cmpl $1,%ebp
    je .Lsg_multiple_records
    leal 1(%r12),%edi
    leal -1(%rbp),%esi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lsg_none
.Lsg_multiple_records:
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r13
    addq %rax,%r13
    xorl %r15d,%r15d
.Lsg_multiple_loop:
    cmpl %ebp,%r15d
    jae .Lsg_multiple_done
    leaq 2(%r14,%r15,2),%rdi
    call sh_u16
    movq sh_face(%rip),%rdx
    cmpl F_GLYPHS(%rdx),%eax
    jae .Lsg_invalid
    movl %eax,20(%rsp)
    movl %r15d,%eax
    shlq $6,%rax
    leaq (%r13,%rax),%rdi
    movq %rdi,%rbx
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    movl 20(%rsp),%eax
    movl %eax,(%rbx)
    movq %rbx,%rdi
    call sh_indic_note
    incl %r15d
    jmp .Lsg_multiple_loop
.Lsg_multiple_done:
    leal (%r12,%rbp),%eax
    jmp .Lsg_return
.Lsg_ligature:
    cmpl $1,16(%rsp)
    jne .Lsg_none
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsg_none
    leaq 6(%rbx,%r13,2),%rdi
    call sh_u16
    addq %rax,%rbx
    movq %rbx,%rdi
    call sh_u16
    cmpl $4096,%eax
    ja .Lsg_limit
    movl %eax,24(%rsp)
    xorl %r15d,%r15d
.Lsg_ligature_choice:
    cmpl 24(%rsp),%r15d
    jae .Lsg_none
    cmpl $0,sh_error(%rip)
    jne .Lsg_none
    leaq 2(%rbx,%r15,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    leaq 2(%r14),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsg_ligature_next
    cmpl $64,%eax
    ja .Lsg_limit
    movl %eax,%r13d
    movl %r12d,48(%rsp)
    movl %r12d,%ebp
    movl $1,28(%rsp)
.Lsg_ligature_match:
    movl 28(%rsp),%eax
    cmpl %r13d,%eax
    jae .Lsg_ligature_commit
    leaq 2(%r14,%rax,2),%rdi
    call sh_u16
    movl %eax,20(%rsp)
.Lsg_ligature_candidate:
    movl %ebp,%edi
    movl $1,%esi
    movl 0(%rsp),%edx
    movl 4(%rsp),%ecx
    call sh_next
    testl %eax,%eax
    js .Lsg_ligature_next
    movl %eax,%ebp
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    addq %rax,%rdx
    movl (%rdx),%eax
    cmpl 20(%rsp),%eax
    je .Lsg_ligature_match_store
    testl $0x1000000,28(%rdx)
    jnz .Lsg_ligature_candidate
    jmp .Lsg_ligature_next
.Lsg_ligature_match_store:
    movl 28(%rsp),%eax
    movl %ebp,48(%rsp,%rax,4)
    incl 28(%rsp)
    jmp .Lsg_ligature_match
.Lsg_ligature_commit:
    cmpl $0,sh_indic_active(%rip)
    je .Lsg_ligature_read_gid
    xorl %ecx,%ecx
    xorl %r8d,%r8d
    leaq sh_records(%rip),%rdx
.Lsg_indic_base_components:
    movl 48(%rsp,%rcx,4),%eax
    shlq $6,%rax
    orl 32(%rdx,%rax),%r8d
    incl %ecx
    cmpl %r13d,%ecx
    jb .Lsg_indic_base_components
    testl $SI_BASE,%r8d
    jz .Lsg_ligature_read_gid
    movl %r12d,%eax
    shlq $6,%rax
    orl $SI_BASE,32(%rdx,%rax)
    andl $~SI_HALF,32(%rdx,%rax)
.Lsg_ligature_read_gid:
    movq %r14,%rdi
    call sh_u16
    movq sh_face(%rip),%rdx
    cmpl F_GLYPHS(%rdx),%eax
    jae .Lsg_invalid
    movl %eax,20(%rsp)
    movl %r12d,%edi
    leal -1(%r13),%eax
    movl 48(%rsp,%rax,4),%esi
    call sh_merge_lig_clusters
    # Marks skipped between components retain a one-based component identity.
    movl $1,%ebp
.Lsg_ligature_mark_components:
    cmpl %r13d,%ebp
    jae .Lsg_ligature_erase_start
    movl 44(%rsp,%rbp,4),%ecx
    incl %ecx
    movl 48(%rsp,%rbp,4),%edx
.Lsg_ligature_mark_span:
    cmpl %edx,%ecx
    jae .Lsg_ligature_mark_next
    movl %ecx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdi
    movl %ebp,56(%rdi,%rax)
    incl %ecx
    jmp .Lsg_ligature_mark_span
.Lsg_ligature_mark_next:
    incl %ebp
    jmp .Lsg_ligature_mark_components
.Lsg_ligature_erase_start:
    leal -1(%r13),%ebp
.Lsg_ligature_erase:
    testl %ebp,%ebp
    jz .Lsg_ligature_store
    movl 48(%rsp,%rbp,4),%edi
    movl $1,%esi
    call sh_erase
    decl %ebp
    jmp .Lsg_ligature_erase
.Lsg_ligature_store:
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl %r13d,56(%rdx,%rax)
    movl 20(%rsp),%eax
    jmp .Lsg_store
.Lsg_ligature_next:
    incl %r15d
    jmp .Lsg_ligature_choice
.Lsg_reverse:
    cmpl $1,16(%rsp)
    jne .Lsg_none
    movq %rbx,sh_match_base(%rip)
    movq $0,sh_match_store(%rip)
    movl 0(%rsp),%eax
    movl %eax,sh_match_flags(%rip)
    movl 4(%rsp),%eax
    movl %eax,sh_match_set(%rip)
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl $64,%eax
    ja .Lsg_limit
    leaq 6(%rbx,%rax,2),%r14
    movl %eax,%esi
    leaq 6(%rbx),%rdi
    movl %r12d,%edx
    movl $-1,%ecx
    movl $2,%r8d
    xorl %r9d,%r9d
    call sh_match_array
    testl %eax,%eax
    js .Lsg_none
    movq %r14,%rdi
    call sh_u16
    cmpl $64,%eax
    ja .Lsg_limit
    leaq 2(%r14,%rax,2),%r15
    movl %eax,%esi
    leaq 2(%r14),%rdi
    movl %r12d,%edx
    movl $1,%ecx
    movl $2,%r8d
    xorl %r9d,%r9d
    call sh_match_array
    testl %eax,%eax
    js .Lsg_none
    movq %r15,%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsg_none
    leaq 2(%r15,%r13,2),%rdi
    call sh_u16
.Lsg_store:
    movq sh_face(%rip),%rdx
    cmpl F_GLYPHS(%rdx),%eax
    jae .Lsg_invalid
    movl %r12d,%edx
    shlq $6,%rdx
    leaq sh_records(%rip),%rcx
    movl %eax,(%rcx,%rdx)
    leaq (%rcx,%rdx),%rdi
    call sh_indic_note
    leal 1(%r12),%eax
    jmp .Lsg_return
.Lsg_invalid:
    call sh_bad
    jmp .Lsg_none
.Lsg_limit:
    call sh_exhausted
.Lsg_none:
    movl $-1,%eax
.Lsg_return:
    addq $312,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Array matching shared by all three contextual formats and reverse chaining.
# rdi array,rsi count,edx start (excluded),ecx +/-1,r8 mode0gid/1class/2coverage,
# r9 ClassDef. Flags/set/base and optional output map are scoped to this match.
sh_match_array:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movq %rdi,%rbx
    movl %esi,%ebp
    movl %edx,%r12d
    movl %ecx,%r13d
    movl %r8d,%r14d
    movq %r9,%r15
    movq sh_match_store(%rip),%rax
    movq %rax,8(%rsp)
    movl $0,0(%rsp)
.Lsh_match_loop:
    movl 0(%rsp),%eax
    cmpl %ebp,%eax
    jae .Lsh_match_done
    leaq (%rbx,%rax,2),%rdi
    call sh_u16
    movl %eax,4(%rsp)
.Lsh_match_candidate:
    movl %r12d,%edi
    movl %r13d,%esi
    movl sh_match_flags(%rip),%edx
    movl sh_match_set(%rip),%ecx
    call sh_next
    testl %eax,%eax
    js .Lsh_match_fail
    movl %eax,%r12d
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    addq %rax,%rdx
    movl (%rdx),%esi
    cmpl $2,%r14d
    je .Lsh_match_coverage
    cmpl $1,%r14d
    je .Lsh_match_class
    movl %esi,%eax
    jmp .Lsh_match_compare
.Lsh_match_coverage:
    movl 4(%rsp),%edi
    addq sh_match_base(%rip),%rdi
    call sh_coverage
    testl %eax,%eax
    jns .Lsh_match_success
    jmp .Lsh_match_default_ignorable
.Lsh_match_class:
    movq %r15,%rdi
    call sh_class
.Lsh_match_compare:
    cmpl 4(%rsp),%eax
    je .Lsh_match_success
.Lsh_match_default_ignorable:
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    testl $0x1000000,28(%rdx,%rax)
    jnz .Lsh_match_candidate
    jmp .Lsh_match_fail
.Lsh_match_success:
    movq 8(%rsp),%rdx
    testq %rdx,%rdx
    jz .Lsh_match_next
    movl 0(%rsp),%eax
    movl %r12d,(%rdx,%rax,4)
.Lsh_match_next:
    incl 0(%rsp)
    jmp .Lsh_match_loop
.Lsh_match_done:
    movl %r12d,%eax
    jmp .Lsh_match_return
.Lsh_match_fail:
    movl $-1,%eax
.Lsh_match_return:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Merge all consumed clusters, including marks belonging to the last consumed
# character, before a ligature removes its component records.
sh_merge_lig_clusters:
    movl %edi,%r8d
    movl %esi,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r10
    movl 4(%r10,%rax),%r9d
    incl %esi
.Lsh_merge_lig_tail:
    cmpl sh_count(%rip),%esi
    jae .Lsh_merge_lig_min_start
    movl %esi,%eax
    shlq $6,%rax
    cmpl 4(%r10,%rax),%r9d
    jne .Lsh_merge_lig_min_start
    incl %esi
    jmp .Lsh_merge_lig_tail
.Lsh_merge_lig_min_start:
    movl %edi,%ecx
.Lsh_merge_lig_min:
    cmpl %esi,%ecx
    jae .Lsh_merge_lig_store
    movl %ecx,%eax
    shlq $6,%rax
    movl 4(%r10,%rax),%eax
    cmpl %eax,%r9d
    cmoval %eax,%r9d
    incl %ecx
    jmp .Lsh_merge_lig_min
.Lsh_merge_lig_store:
    cmpl %esi,%r8d
    jae .Lsh_merge_lig_done
    movl %r8d,%eax
    shlq $6,%rax
    movl %r9d,4(%r10,%rax)
    incl %r8d
    jmp .Lsh_merge_lig_store
.Lsh_merge_lig_done:
    ret

# Keep nested contextual sequence positions accurate after actual mutations.
# Inserted glyphs become new sequence elements; removed ones disappear. This
# implements SequenceLookup indices into the modified input, not stale slots.
sh_edit_remap:
    cmpl $0,sh_context_active(%rip)
    jz .Lsh_remap_done
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    movl %edi,%ebx
    movl %esi,%ebp
    movl %edx,%r12d
    xorl %r13d,%r13d
    leaq sh_context_maps(%rip),%r14
.Lsh_remap_context:
    cmpl sh_context_active(%rip),%r13d
    jae .Lsh_remap_return
    movq (%r14),%r15
    movl 8(%r14),%ecx
    xorl %r8d,%r8d
    xorl %r9d,%r9d
    testl %ebp,%ebp
    jz .Lsh_remap_insert_start
    leal (%rbx,%rbp),%r10d
.Lsh_remap_delete:
    cmpl %ecx,%r8d
    jae .Lsh_remap_delete_count
    movl (%r15,%r8,4),%eax
    incl %r8d
    cmpl %ebx,%eax
    jb .Lsh_remap_delete_store
    cmpl %r10d,%eax
    jb .Lsh_remap_delete
    subl %ebp,%eax
.Lsh_remap_delete_store:
    movl %eax,(%r15,%r9,4)
    incl %r9d
    jmp .Lsh_remap_delete
.Lsh_remap_delete_count:
    movl %r9d,8(%r14)
    movl 12(%r14),%eax
    cmpl %ebx,%eax
    jbe .Lsh_remap_next
    cmpl %r10d,%eax
    jbe .Lsh_remap_delete_end
    subl %ebp,%eax
    movl %eax,12(%r14)
    jmp .Lsh_remap_next
.Lsh_remap_delete_end:
    movl %ebx,12(%r14)
    jmp .Lsh_remap_next
.Lsh_remap_insert_start:
    movl $0,0(%rsp)
    movl %ecx,4(%rsp)
    testl %ecx,%ecx
    jz .Lsh_remap_insert_shift
    cmpl (%r15),%ebx
    jbe .Lsh_remap_insert_shift
    cmpl 12(%r14),%ebx
    ja .Lsh_remap_insert_shift
    leal (%rcx,%r12),%eax
    cmpl $SHAPE_MAX_GLYPHS,%eax
    ja .Lsh_remap_limit
    movl $1,0(%rsp)
.Lsh_remap_insert_shift:
    cmpl %ecx,%r8d
    jae .Lsh_remap_insert_slots
    movl (%r15,%r8,4),%eax
    cmpl %ebx,%eax
    jb .Lsh_remap_insert_next_index
    cmpl %r8d,4(%rsp)
    jbe .Lsh_remap_insert_shift_value
    movl %r8d,4(%rsp)
.Lsh_remap_insert_shift_value:
    addl %r12d,(%r15,%r8,4)
.Lsh_remap_insert_next_index:
    incl %r8d
    jmp .Lsh_remap_insert_shift
.Lsh_remap_insert_slots:
    cmpl $0,0(%rsp)
    je .Lsh_remap_insert_end
    movl %ecx,%eax
    subl 4(%rsp),%ecx
    leaq -4(%r15,%rax,4),%rsi
    leaq (%rsi,%r12,4),%rdi
    std
    rep movsl
    cld
    movl 4(%rsp),%eax
    leaq (%r15,%rax,4),%rdi
    movl %ebx,%eax
    movl %r12d,%ecx
.Lsh_remap_insert_fill:
    movl %eax,(%rdi)
    incl %eax
    addq $4,%rdi
    decl %ecx
    jnz .Lsh_remap_insert_fill
    addl %r12d,8(%r14)
.Lsh_remap_insert_end:
    cmpl 12(%r14),%ebx
    ja .Lsh_remap_next
    addl %r12d,12(%r14)
.Lsh_remap_next:
    addq $16,%r14
    incl %r13d
    jmp .Lsh_remap_context
.Lsh_remap_limit:
    call sh_exhausted
.Lsh_remap_return:
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
.Lsh_remap_done:
    ret

# Shared GSUB5/6 and GPOS7/8 contextual implementation, formats1/2/3.
# Each context has its own bounded position map, registered only after a match.
sh_context:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $360,%rsp
    movq %rdi,%rbx
    movl %esi,0(%rsp)
    movl %edx,%r12d
    movl %edx,8(%rsp)
    movl %ecx,12(%rsp)
    movl %r8d,16(%rsp)
    movl %r9d,20(%rsp)
    movq $0,48(%rsp)
    movq $0,56(%rsp)
    movq $0,64(%rsp)
    movl $1,24(%rsp)
    movl $0,28(%rsp)
    movq %rbx,sh_match_base(%rip)
    movl %ecx,sh_match_flags(%rip)
    movl %r8d,sh_match_set(%rip)
    call sh_u16
    movl %eax,%ebp
    movl %eax,352(%rsp)
    cmpl $3,%eax
    je .Lctx_format_three
    cmpl $1,%eax
    jb .Lctx_none
    cmpl $2,%eax
    ja .Lctx_none
    leal -1(%rax),%eax
    movl %eax,4(%rsp)
    leaq 2(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_coverage
    testl %eax,%eax
    js .Lctx_none
    movl %eax,%r13d
    cmpl $1,%ebp
    je .Lctx_glyph_sets
    cmpl $0,0(%rsp)
    jne .Lctx_chain_classes
    leaq 4(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movq %rdi,56(%rsp)
    leaq 6(%rbx),%r14
    jmp .Lctx_first_class
.Lctx_chain_classes:
    leaq 4(%rbx),%rdi
    call sh_u16
    addq %rbx,%rax
    movq %rax,48(%rsp)
    leaq 8(%rbx),%rdi
    call sh_u16
    addq %rbx,%rax
    movq %rax,64(%rsp)
    leaq 6(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movq %rdi,56(%rsp)
    leaq 10(%rbx),%r14
.Lctx_first_class:
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_class
    movl %eax,%r13d
    jmp .Lctx_sets
.Lctx_glyph_sets:
    leaq 4(%rbx),%r14
.Lctx_sets:
    movq %r14,%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lctx_none
    leaq 2(%r14,%r13,2),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lctx_none
    leaq (%rbx,%rax),%r14
    movq %r14,72(%rsp)
    movq %r14,%rdi
    call sh_u16
    cmpl $256,%eax
    ja .Lctx_limit
    movl %eax,24(%rsp)
.Lctx_rule:
    movl 28(%rsp),%eax
    cmpl 24(%rsp),%eax
    jae .Lctx_none
    cmpl $0,sh_error(%rip)
    jne .Lctx_none
    movq 72(%rsp),%r14
    leaq 2(%r14,%rax,2),%rdi
    call sh_u16
    addq %rax,%r14
    cmpl $0,0(%rsp)
    jne .Lctx_chain_back
    movq %r14,%rdi
    call sh_u16
    movl %eax,32(%rsp)
    leaq 2(%r14),%rdi
    call sh_u16
    movl %eax,36(%rsp)
    addq $4,%r14
    movl 32(%rsp),%eax
    testl %eax,%eax
    jz .Lctx_rule_next
    decl %eax
    leaq (%r14,%rax,2),%r15
    movq %r15,40(%rsp)
    jmp .Lctx_input
.Lctx_format_three:
    movl $2,4(%rsp)
    cmpl $0,0(%rsp)
    jne .Lctx_three_back
    leaq 2(%rbx),%rdi
    call sh_u16
    movl %eax,32(%rsp)
    leaq 4(%rbx),%rdi
    call sh_u16
    movl %eax,36(%rsp)
    leaq 6(%rbx),%r14
    movl 32(%rsp),%eax
    leaq (%r14,%rax,2),%r15
    movq %r15,40(%rsp)
    jmp .Lctx_input
.Lctx_three_back:
    leaq 2(%rbx),%r14
.Lctx_chain_back:
    movq %r14,%rdi
    call sh_u16
    cmpl $64,%eax
    ja .Lctx_limit
    leaq 2(%r14,%rax,2),%r15
    movl %eax,%esi
    leaq 2(%r14),%rdi
    movl %r12d,%edx
    movl $-1,%ecx
    movl 4(%rsp),%r8d
    movq 48(%rsp),%r9
    movq $0,sh_match_store(%rip)
    call sh_match_array
    testl %eax,%eax
    js .Lctx_rule_next
    movq %r15,%r14
    movq %r14,%rdi
    call sh_u16
    movl %eax,32(%rsp)
    testl %eax,%eax
    jz .Lctx_rule_next
    cmpl $64,%eax
    ja .Lctx_limit
    cmpl $2,4(%rsp)
    je .Lctx_chain_input_count
    decl %eax
.Lctx_chain_input_count:
    addq $2,%r14
    leaq (%r14,%rax,2),%r15 #lookahead count follows input sequence
.Lctx_input:
    movl 32(%rsp),%esi
    testl %esi,%esi
    jz .Lctx_rule_next
    cmpl $64,%esi
    ja .Lctx_limit
    movl %r12d,96(%rsp)
    leaq 100(%rsp),%rax
    movl %r12d,%edx
    cmpl $2,4(%rsp)
    jne .Lctx_input_implicit_first
    subq $4,%rax
    decl %edx
    jmp .Lctx_input_arguments
.Lctx_input_implicit_first:
    decl %esi
.Lctx_input_arguments:
    movq %rax,sh_match_store(%rip)
    movq %r14,%rdi
    movl $1,%ecx
    movl 4(%rsp),%r8d
    movq 56(%rsp),%r9
    call sh_match_array
    testl %eax,%eax
    js .Lctx_rule_next
    movl %eax,88(%rsp)
    cmpl $0,0(%rsp)
    je .Lctx_actions
    movq %r15,%r14
    movq %r14,%rdi
    call sh_u16
    cmpl $64,%eax
    ja .Lctx_limit
    leaq 2(%r14,%rax,2),%r15
    movl %eax,%esi
    leaq 2(%r14),%rdi
    movl 88(%rsp),%edx
    movl $1,%ecx
    movl 4(%rsp),%r8d
    movq 64(%rsp),%r9
    movq $0,sh_match_store(%rip)
    call sh_match_array
    testl %eax,%eax
    js .Lctx_rule_next
    movq %r15,%rdi
    call sh_u16
    movl %eax,36(%rsp)
    addq $2,%r15
    movq %r15,40(%rsp)
.Lctx_actions:
    cmpl $64,36(%rsp)
    ja .Lctx_limit
    movl sh_context_active(%rip),%eax
    cmpl $16,%eax
    jae .Lctx_limit
    movl %eax,92(%rsp)
    shlq $4,%rax
    leaq sh_context_maps(%rip),%rdi
    addq %rax,%rdi
    movq %rdi,80(%rsp)
    movl 92(%rsp),%eax
    shlq $16,%rax
    leaq sh_context_indices(%rip),%rdx
    addq %rdx,%rax
    movq %rax,(%rdi)
    movl 32(%rsp),%eax
    movl %eax,8(%rdi)
    movl 88(%rsp),%eax
    incl %eax
    movl %eax,12(%rdi)
    movq (%rdi),%rdi
    leaq 96(%rsp),%rsi
    movl 32(%rsp),%ecx
    rep movsl
    incl sh_context_active(%rip)
    xorl %ebp,%ebp
.Lctx_action_loop:
    cmpl 36(%rsp),%ebp
    jae .Lctx_actions_done
    cmpl $0,sh_error(%rip)
    jne .Lctx_actions_done
    movq 40(%rsp),%r14
    leaq (%r14,%rbp,4),%rdi
    call sh_u16
    movq 80(%rsp),%rdx
    cmpl 8(%rdx),%eax
    jae .Lctx_action_next
    movq (%rdx),%rdx
    movl (%rdx,%rax,4),%r13d
    leaq 2(%r14,%rbp,4),%rdi
    call sh_u16
    movl %eax,%edi
    movl %r13d,%esi
    movl 20(%rsp),%edx
    call sh_apply_lookup
.Lctx_action_next:
    incl %ebp
    jmp .Lctx_action_loop
.Lctx_action_invalid:
    call sh_bad
.Lctx_actions_done:
    decl sh_context_active(%rip)
    movl 92(%rsp),%eax
    shlq $4,%rax
    leaq sh_context_maps(%rip),%rdx
    movl 12(%rdx,%rax),%eax
    jmp .Lctx_return
.Lctx_rule_next:
    cmpl $3,352(%rsp)
    je .Lctx_none
    incl 28(%rsp)
    jmp .Lctx_rule
.Lctx_limit:
    call sh_exhausted
.Lctx_none:
    movl $-1,%eax
.Lctx_return:
    addq $360,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
