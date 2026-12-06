# OpenType positioning operates in 26.6 pixel coordinates. Font-unit values
# are scaled on read; Device-table pixel deltas therefore remain exact.
.section .text

sh_value_size:
    testl $0xffffff00,%edi
    jnz sh_bad
    xorl %eax,%eax
.Lsv_size_loop:
    testl %edi,%edi
    jz .Lsv_size_done
    leal -1(%rdi),%edx
    andl %edx,%edi
    addl $2,%eax
    jmp .Lsv_size_loop
.Lsv_size_done:
    ret

# Device pointer -> signed 26.6-pixel adjustment. VariationIndex entries have
# zero delta at the font's default variation instance (the public face ABI).
sh_device:
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    call sh_u16
    movl %eax,%r12d
    leaq 2(%rbx),%rdi
    call sh_u16
    movl %eax,%r13d
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl $0x8000,%eax
    je .Lsv_device_zero
    decl %eax
    cmpl $2,%eax
    ja .Lsv_device_invalid
    movl %eax,%ecx
    movl $2,%r8d
    shll %cl,%r8d
    movl sh_pixels(%rip),%r9d
    cmpl %r12d,%r9d
    jb .Lsv_device_zero
    cmpl %r13d,%r9d
    ja .Lsv_device_zero
    subl %r12d,%r9d
    imull %r8d,%r9d
    movl %r9d,%eax
    shrl $4,%eax
    leaq 6(%rbx,%rax,2),%rdi
    call sh_u16
    andl $15,%r9d
    movl $16,%ecx
    subl %r8d,%ecx
    subl %r9d,%ecx
    shrl %cl,%eax
    movl $32,%ecx
    subl %r8d,%ecx
    shll %cl,%eax
    sarl %cl,%eax
    shll $6,%eax
    jmp .Lsv_device_done
.Lsv_device_invalid:
    call sh_bad
.Lsv_device_zero:
    xorl %eax,%eax
.Lsv_device_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

# ValueRecord pointer, format, glyph index, containing-subtable pointer.
# The four signed placements/advances and four optional Device offsets are
# consumed in their specified order. Reserved format bits are invalid.
sh_value:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    movq %rdi,%rbx
    movl %esi,%r12d
    movq %rcx,%r13
    testl $0xffffff00,%esi
    jnz .Lsv_invalid
    movl %edx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r14
    addq %rax,%r14
    xorl %ebp,%ebp
.Lsv_loop:
    cmpl $8,%ebp
    jae .Lsv_done
    btl %ebp,%r12d
    jnc .Lsv_next
    movq %rbx,%rdi
    cmpl $4,%ebp
    jae .Lsv_device_value
    call sh_s16
    movslq %eax,%rdi
    call sh_scale
    jmp .Lsv_add
.Lsv_device_value:
    call sh_u16
    testl %eax,%eax
    jz .Lsv_advance
    leaq (%r13,%rax),%rdi
    call sh_device
.Lsv_add:
    movl %ebp,%edx
    andl $3,%edx
    cmpl $3,%edx # yAdvance is ignored in a horizontal text run.
    je .Lsv_advance
    xorl $2,%edx
    addl %eax,8(%r14,%rdx,4)
    jo .Lsv_invalid
.Lsv_advance:
    addq $2,%rbx
.Lsv_next:
    incl %ebp
    jmp .Lsv_loop
.Lsv_invalid:
    call sh_bad
.Lsv_done:
    movq %rbx,%rax
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Anchor pointer -> eax x,edx y in font units,ecx present; r8d/r9d contain
# Device corrections in 26.6 pixels. Scale anchor differences together to
# avoid accumulating rounding error between two attachment coordinates.
sh_anchor:
    testq %rdi,%rdi
    jz .Lsa_absent
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $24,%rsp
    movq $0,0(%rsp)
    movq %rdi,%rbx
    call sh_u16
    movl %eax,%r14d
    decl %eax
    cmpl $2,%eax
    ja .Lsa_invalid
    leaq 2(%rbx),%rdi
    call sh_s16
    movl %eax,%r12d
    leaq 4(%rbx),%rdi
    call sh_s16
    movl %eax,%r13d
    cmpl $3,%r14d
    jne .Lsa_present
    leaq 6(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsa_y_device
    leaq (%rbx,%rax),%rdi
    call sh_device
    movl %eax,0(%rsp)
.Lsa_y_device:
    leaq 8(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsa_present
    leaq (%rbx,%rax),%rdi
    call sh_device
    movl %eax,4(%rsp)
.Lsa_present:
    movl %r12d,%eax
    movl %r13d,%edx
    movl 0(%rsp),%r8d
    movl 4(%rsp),%r9d
    movl $1,%ecx
    jmp .Lsa_return
.Lsa_invalid:
    call sh_bad
    xorl %edx,%edx
    xorl %ecx,%ecx
.Lsa_return:
    addq $24,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
.Lsa_absent:
    xorl %eax,%eax
    xorl %edx,%edx
    xorl %ecx,%ecx
    ret

# Subtable,type,position,LookupFlag,mark set,depth -> next position / -1.
sh_gpos_subtable:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $152,%rsp
    movq %rdi,%rbx
    movl %esi,12(%rsp)
    movl %edx,%r12d
    movl %ecx,0(%rsp)
    movl %r8d,4(%rsp)
    movl %r9d,8(%rsp)
    cmpl $7,%esi
    je .Lsp_context
    cmpl $8,%esi
    je .Lsp_context
    cmpl $9,%esi
    je .Lsp_extension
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
    js .Lsp_none
    movl %eax,%r13d
    cmpl $1,12(%rsp)
    je .Lsp_single
    cmpl $2,12(%rsp)
    je .Lsp_pair
    cmpl $1,16(%rsp)
    jne .Lsp_none
    cmpl $3,12(%rsp)
    je .Lsp_cursive
    cmpl $4,12(%rsp)
    jb .Lsp_none
    cmpl $6,12(%rsp)
    jbe .Lsp_mark
    jmp .Lsp_none
.Lsp_context:
    subl $7,%esi
    call sh_context
    jmp .Lsp_return
.Lsp_extension:
    call sh_u16
    cmpl $1,%eax
    jne .Lsp_none
    leaq 2(%rbx),%rdi
    call sh_u16
    cmpl $9,%eax
    je .Lsp_invalid
    movl %eax,%r13d
    leaq 4(%rbx),%rdi
    call sh_u32
    leaq (%rbx,%rax),%rdi
    movl %r13d,%esi
    movl %r12d,%edx
    movl 0(%rsp),%ecx
    movl 4(%rsp),%r8d
    movl 8(%rsp),%r9d
    call sh_gpos_subtable
    jmp .Lsp_return
.Lsp_single:
    leaq 4(%rbx),%rdi
    call sh_u16
    movl %eax,24(%rsp)
    movl %eax,%edi
    call sh_value_size
    movl %eax,32(%rsp)
    cmpl $1,16(%rsp)
    jne .Lsp_single_array
    leaq 6(%rbx),%rdi
    jmp .Lsp_single_apply
.Lsp_single_array:
    cmpl $2,16(%rsp)
    jne .Lsp_none
    leaq 6(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsp_none
    movl %r13d,%eax
    imull 32(%rsp),%eax
    leaq 8(%rbx,%rax),%rdi
.Lsp_single_apply:
    movl 24(%rsp),%esi
    movl %r12d,%edx
    movq %rbx,%rcx
    call sh_value
    jmp .Lsp_one
.Lsp_pair:
    movl %r12d,%edi
    movl $1,%esi
    movl 0(%rsp),%edx
    movl 4(%rsp),%ecx
    call sh_next
    testl %eax,%eax
    js .Lsp_none
    movl %eax,40(%rsp)
    leaq 4(%rbx),%rdi
    call sh_u16
    movl %eax,24(%rsp)
    movl %eax,%edi
    call sh_value_size
    movl %eax,32(%rsp)
    leaq 6(%rbx),%rdi
    call sh_u16
    movl %eax,28(%rsp)
    movl %eax,%edi
    call sh_value_size
    movl %eax,36(%rsp)
    cmpl $1,16(%rsp)
    jne .Lsp_pair_classes
    leaq 8(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsp_none
    leaq 10(%rbx,%r13,2),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    movq %r14,%rdi
    call sh_u16
    movl %eax,%r15d
    xorl %ebp,%ebp
    movl 32(%rsp),%eax
    addl 36(%rsp),%eax
    addl $2,%eax
    movl %eax,44(%rsp)
    movl 40(%rsp),%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%r13d
.Lsp_pair_search:
    cmpl %r15d,%ebp
    jae .Lsp_none
    leal (%rbp,%r15),%eax
    shrl $1,%eax
    movl %eax,96(%rsp)
    imull 44(%rsp),%eax
    leaq 2(%r14,%rax),%rdi
    movq %rdi,64(%rsp)
    call sh_u16
    cmpl %eax,%r13d
    jb .Lsp_pair_lower
    ja .Lsp_pair_upper
    movq 64(%rsp),%r14
    addq $2,%r14
    jmp .Lsp_pair_apply
.Lsp_pair_lower:
    movl 96(%rsp),%r15d
    jmp .Lsp_pair_search
.Lsp_pair_upper:
    movl 96(%rsp),%ebp
    incl %ebp
    jmp .Lsp_pair_search
.Lsp_pair_classes:
    cmpl $2,16(%rsp)
    jne .Lsp_none
    leaq 8(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_class
    movl %eax,%r14d
    leaq 10(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl 40(%rsp),%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_class
    movl %eax,%r15d
    leaq 12(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r14d
    jae .Lsp_none
    leaq 14(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r15d
    jae .Lsp_none
    imulq %rax,%r14
    addq %r15,%r14
    movl 32(%rsp),%eax
    addl 36(%rsp),%eax
    imulq %rax,%r14
    leaq 16(%rbx,%r14),%r14
.Lsp_pair_apply:
    movq %r14,%rdi
    movl 24(%rsp),%esi
    movl %r12d,%edx
    movq %rbx,%rcx
    call sh_value
    movl 32(%rsp),%eax
    leaq (%r14,%rax),%rdi
    movl 28(%rsp),%esi
    movl 40(%rsp),%edx
    movq %rbx,%rcx
    call sh_value
    cmpl $0,28(%rsp)
    je .Lsp_one
    movl 40(%rsp),%eax
    incl %eax
    jmp .Lsp_return
.Lsp_cursive:
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsp_none
    movl %eax,44(%rsp)
    leaq 8(%rbx,%r13,4),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    leaq (%rbx,%rax),%rdi
    call sh_anchor
    testl %ecx,%ecx
    jz .Lsp_none
    movl %eax,48(%rsp)
    movl %edx,52(%rsp)
    movl %r8d,104(%rsp)
    movl %r9d,108(%rsp)
    movl %r12d,%edi
    movl $1,%esi
    movl 0(%rsp),%edx
    movl 4(%rsp),%ecx
    call sh_next
    testl %eax,%eax
    js .Lsp_none
    movl %eax,40(%rsp)
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%r13d
    leaq 2(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl %r13d,%esi
    call sh_coverage
    testl %eax,%eax
    js .Lsp_none
    cmpl 44(%rsp),%eax
    jae .Lsp_none
    leaq 6(%rbx,%rax,4),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    leaq (%rbx,%rax),%rdi
    call sh_anchor
    testl %ecx,%ecx
    jz .Lsp_none
    movl %eax,56(%rsp)
    movl %edx,60(%rsp)
    movl %r8d,112(%rsp)
    movl %r9d,116(%rsp)
    movslq 48(%rsp),%rdi
    call sh_scale
    addl 104(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,48(%rsp)
    movslq 56(%rsp),%rdi
    call sh_scale
    addl 112(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,56(%rsp)
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r14
    addq %rax,%r14
    movl 40(%rsp),%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r15
    addq %rax,%r15
    testl $1,sh_run_level(%rip)
    jnz .Lsp_cursive_rtl_advance
    movl 48(%rsp),%eax
    addl 16(%r14),%eax
    jo .Lsp_invalid
    movl %eax,8(%r14)
    movl 56(%rsp),%eax
    addl 16(%r15),%eax
    jo .Lsp_invalid
    subl %eax,8(%r15)
    jo .Lsp_invalid
    subl %eax,16(%r15)
    jo .Lsp_invalid
    jmp .Lsp_cursive_attach
.Lsp_cursive_rtl_advance:
    movl 48(%rsp),%eax
    addl 16(%r14),%eax
    jo .Lsp_invalid
    subl %eax,8(%r14)
    jo .Lsp_invalid
    subl %eax,16(%r14)
    jo .Lsp_invalid
    movl 56(%rsp),%eax
    addl 16(%r15),%eax
    jo .Lsp_invalid
    movl %eax,8(%r15)
.Lsp_cursive_attach:
    testl $1,0(%rsp)
    jnz .Lsp_cursive_attach_rtl
    movl 52(%rsp),%eax
    subl 60(%rsp),%eax
    jo .Lsp_invalid
    movslq %eax,%rdi
    call sh_scale
    addl 108(%rsp),%eax
    jo .Lsp_invalid
    subl 116(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,52(%r15)
    movl %r12d,44(%r15)
    orl $4,60(%r15)
    jmp .Lsp_one
.Lsp_cursive_attach_rtl:
    movl 60(%rsp),%eax
    subl 52(%rsp),%eax
    jo .Lsp_invalid
    movslq %eax,%rdi
    call sh_scale
    addl 116(%rsp),%eax
    jo .Lsp_invalid
    subl 108(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,52(%r14)
    movl 40(%rsp),%eax
    movl %eax,44(%r14)
    orl $4,60(%r14)
    jmp .Lsp_one
.Lsp_mark:
    leaq 6(%rbx),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    movl %eax,44(%rsp)
    leaq 8(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    movq %r14,%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsp_none
    leaq 2(%r14,%r13,4),%rdi
    call sh_u16
    cmpl 44(%rsp),%eax
    jae .Lsp_invalid
    movl %eax,96(%rsp)
    leaq 4(%r14,%r13,4),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    leaq (%r14,%rax),%rdi
    call sh_anchor
    testl %ecx,%ecx
    jz .Lsp_none
    movl %eax,48(%rsp)
    movl %edx,52(%rsp)
    movl %r8d,104(%rsp)
    movl %r9d,108(%rsp)
    movl %r12d,%ebp
.Lsp_mark_target:
    movl %ebp,%edi
    movl $-1,%esi
    movl 0(%rsp),%edx
    cmpl $6,12(%rsp)
    je .Lsp_mark_target_flags
    orl $8,%edx
.Lsp_mark_target_flags:
    movl 4(%rsp),%ecx
    call sh_next
    testl %eax,%eax
    js .Lsp_none
    movl %eax,%ebp
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    testl $0x1000000,28(%rdx,%rax)
    jnz .Lsp_mark_target
    cmpl $6,12(%rsp)
    jne .Lsp_mark_coverage
    movl %ebp,%edi
    call sh_glyph_class
    cmpl $3,%eax
    jne .Lsp_none
.Lsp_mark_coverage:
    movl %ebp,40(%rsp)
    leaq 4(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%rdi
    movl %ebp,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl (%rdx,%rax),%esi
    call sh_coverage
    testl %eax,%eax
    js .Lsp_none
    movl %eax,%r13d
    leaq 10(%rbx),%rdi
    call sh_u16
    leaq (%rbx,%rax),%r14
    movq %r14,%rdi
    call sh_u16
    cmpl %eax,%r13d
    jae .Lsp_none
    cmpl $5,12(%rsp)
    je .Lsp_mark_ligature
    movl %r13d,%eax
    imull 44(%rsp),%eax
    addl 96(%rsp),%eax
    leaq 2(%r14,%rax,2),%rdi
    jmp .Lsp_mark_base_anchor
.Lsp_mark_ligature:
    leaq 2(%r14,%r13,2),%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    addq %rax,%r14
    movq %r14,%rdi
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    movl %eax,%r13d
    movl %r12d,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%rdx
    movl 56(%rdx,%rax),%eax
    testl %eax,%eax
    jz .Lsp_mark_lig_last
    cmpl %r13d,%eax
    jbe .Lsp_mark_lig_component
.Lsp_mark_lig_last:
    movl %r13d,%eax
.Lsp_mark_lig_component:
    decl %eax
    imull 44(%rsp),%eax
    addl 96(%rsp),%eax
    leaq 2(%r14,%rax,2),%rdi
.Lsp_mark_base_anchor:
    call sh_u16
    testl %eax,%eax
    jz .Lsp_none
    leaq (%r14,%rax),%rdi
    call sh_anchor
    testl %ecx,%ecx
    jz .Lsp_none
    movl %eax,56(%rsp)
    movl %edx,60(%rsp)
    movl %r8d,112(%rsp)
    movl %r9d,116(%rsp)
    subl 48(%rsp),%eax
    jo .Lsp_invalid
    movslq %eax,%rdi
    call sh_scale
    addl 112(%rsp),%eax
    jo .Lsp_invalid
    subl 104(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,56(%rsp)
    movl 60(%rsp),%eax
    subl 52(%rsp),%eax
    jo .Lsp_invalid
    movslq %eax,%rdi
    call sh_scale
    addl 116(%rsp),%eax
    jo .Lsp_invalid
    subl 108(%rsp),%eax
    jo .Lsp_invalid
    movl %eax,%edx
    movl 56(%rsp),%eax
    movl %r12d,%ecx
    shlq $6,%rcx
    leaq sh_records(%rip),%r14
    addq %rcx,%r14
    movl %eax,48(%r14)
    movl %edx,52(%r14)
    movl $0,16(%r14)
    movl $0,20(%r14)
    movl 40(%rsp),%eax
    movl %eax,44(%r14)
    andl $-5,60(%r14)
.Lsp_one:
    leal 1(%r12),%eax
    jmp .Lsp_return
.Lsp_invalid:
    call sh_bad
.Lsp_none:
    movl $-1,%eax
.Lsp_return:
    addq $152,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
