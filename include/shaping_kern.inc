# Legacy OpenType/Apple 'kern' format0 is used only when the active language
# has no GPOS kern feature. Pair data is validated within its own subtable.
.section .text
sh_kern_pair:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40,%rsp
    movl %edi,%r12d
    shll $16,%r12d
    orl %esi,%r12d
    xorl %r15d,%r15d
    movq sh_face(%rip),%rax
    movq F_KERN(%rax),%rbx
    testq %rbx,%rbx
    jz .Lsk_query_done
    movq F_KERN+8(%rax),%rdx
    cmpq $4,%rdx
    jb .Lsk_query_done
    addq %rbx,%rdx
    movq %rdx,0(%rsp)
    movq %rbx,%rdi
    call sh_u32
    xorl %ebp,%ebp
    cmpl $0x10000,%eax
    je .Lsk_apple
    shrl $16,%eax
    testl %eax,%eax
    jnz .Lsk_query_done
    leaq 2(%rbx),%rdi
    call sh_u16
    addq $4,%rbx
    jmp .Lsk_table_count
.Lsk_apple:
    movl $1,%ebp
    leaq 4(%rbx),%rdi
    call sh_u32
    addq $8,%rbx
.Lsk_table_count:
    cmpl $4096,%eax
    ja .Lsk_query_limit
    movl %eax,%r13d
    xorl %r14d,%r14d
.Lsk_table:
    cmpl %r13d,%r14d
    jae .Lsk_query_done
    cmpl $0,sh_error(%rip)
    jne .Lsk_query_done
    leaq 6(%rbx),%rax
    cmpq 0(%rsp),%rax
    ja .Lsk_query_invalid
    testl %ebp,%ebp
    jnz .Lsk_apple_length
    leaq 2(%rbx),%rdi
    call sh_u16
    jmp .Lsk_length
.Lsk_apple_length:
    movq %rbx,%rdi
    call sh_u32
.Lsk_length:
    cmpl $14,%eax
    jb .Lsk_query_invalid
    leaq (%rbx,%rax),%rax
    cmpq 0(%rsp),%rax
    ja .Lsk_query_invalid
    movq %rax,8(%rsp)
    leaq 4(%rbx),%rdi
    call sh_u16
    movl %eax,16(%rsp)
    testl %ebp,%ebp
    jnz .Lsk_apple_coverage
    testl $0xfff6,%eax # format0,horizontal; ignore minimum/cross-stream.
    jnz .Lsk_table_next
    testl $1,%eax
    jz .Lsk_table_next
    leaq 6(%rbx),%rdi
    jmp .Lsk_pairs
.Lsk_apple_coverage:
    testl $0xe0ff,%eax
    jnz .Lsk_table_next
    movl $0,16(%rsp)
    leaq 8(%rbx),%rdi
.Lsk_pairs:
    leaq 8(%rdi),%rax
    movq %rax,24(%rsp)
    call sh_u16
    movl %eax,%r9d
    leaq (%rax,%rax,2),%rax
    addq %rax,%rax
    addq 24(%rsp),%rax
    cmpq 8(%rsp),%rax
    ja .Lsk_query_invalid
    xorl %r8d,%r8d
.Lsk_search:
    cmpl %r9d,%r8d
    jae .Lsk_table_next
    leal (%r8,%r9),%r10d
    shrl $1,%r10d
    leaq (%r10,%r10,2),%rax
    movq 24(%rsp),%rdi
    leaq (%rdi,%rax,2),%rdi
    call sh_u32
    cmpl %eax,%r12d
    jb .Lsk_lower
    ja .Lsk_upper
    addq $4,%rdi
    call sh_s16
    testl $8,16(%rsp)
    jnz .Lsk_override
    addl %eax,%r15d
    jo .Lsk_query_invalid
    jmp .Lsk_table_next
.Lsk_override:
    movl %eax,%r15d
    jmp .Lsk_table_next
.Lsk_lower:
    movl %r10d,%r9d
    jmp .Lsk_search
.Lsk_upper:
    leal 1(%r10),%r8d
    jmp .Lsk_search
.Lsk_table_next:
    movq 8(%rsp),%rbx
    incl %r14d
    jmp .Lsk_table
.Lsk_query_invalid:
    call sh_bad
    jmp .Lsk_query_done
.Lsk_query_limit:
    call sh_exhausted
.Lsk_query_done:
    movl %r15d,%eax
    addq $40,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

sh_legacy_kern:
    cmpl $0,sh_gpos_kern(%rip)
    jne .Lsk_done
    movq sh_face(%rip),%rax
    cmpq $0,F_KERN(%rax)
    je .Lsk_done
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movl sh_run_start(%rip),%ebx
    decl %ebx
.Lsk_first:
    movl %ebx,%edi
    movl $1,%esi
    movl $8,%edx
    xorl %ecx,%ecx
    call sh_next
    testl %eax,%eax
    js .Lsk_return
    movl %eax,%ebx
    shlq $6,%rax
    leaq sh_records(%rip),%r12
    addq %rax,%r12
    testl $0x1000000,28(%r12)
    jnz .Lsk_first
.Lsk_pair:
    movl %ebx,%ebp
.Lsk_second:
    movl %ebp,%edi
    movl $1,%esi
    movl $8,%edx
    xorl %ecx,%ecx
    call sh_next
    testl %eax,%eax
    js .Lsk_return
    movl %eax,%ebp
    shlq $6,%rax
    leaq sh_records(%rip),%r13
    addq %rax,%r13
    testl $0x1000000,28(%r13)
    jnz .Lsk_second
    movq %r12,%r14
    testl $1,sh_run_level(%rip)
    jz .Lsk_pair_visual
    xchgq %r12,%r13
.Lsk_pair_visual:
    movl (%r12),%edi
    movl (%r13),%esi
    call sh_kern_pair
    movslq %eax,%rdi
    call sh_scale
    movl %eax,%edx
    sarl $1,%edx
    subl %edx,%eax
    addl %edx,8(%r12)
    jo .Lsk_invalid
    addl %eax,8(%r13)
    jo .Lsk_invalid
    addl %eax,16(%r13)
    jo .Lsk_invalid
    movl %ebp,%ebx
    movl %ebp,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r12
    addq %rax,%r12
    cmpl $0,sh_error(%rip)
    je .Lsk_pair
    jmp .Lsk_return
.Lsk_invalid:
    call sh_bad
.Lsk_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
.Lsk_done:
    ret
