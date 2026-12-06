# An optional completion page outlives its reusable registry slot. The worker
# writes it, while a grouped launcher keeps an independent read-only mapping.
.include "session.inc"
.include "session_completion.inc"
.section .text
.globl session_completion_ensure,session_completion_restore
.globl session_completion_publish,session_completion_map

# rdi=slot. Called only by that slot's worker while processing a command.
session_completion_ensure:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    cmpq $0,session_completion_map(%rip)
    jne .Lcp_good
    cmpl $3,S_COMPLETION_FD(%rbx)
    jl 1f
    call session_completion_restore
    jmp .Lcp_return
1:  mov $319,%eax
    lea .Lcp_name(%rip),%rdi
    mov $3,%esi
    syscall
    test %eax,%eax
    js .Lcp_return
    mov %eax,%r12d
    mov %eax,%edi
    mov $COMPLETION_MAPPING,%esi
    mov $77,%eax
    syscall
    test %eax,%eax
    js .Lcp_close_error
    mov $72,%eax
    mov %r12d,%edi
    mov $1033,%esi
    mov $7,%edx
    syscall
    test %eax,%eax
    js .Lcp_close_error
    xor %edi,%edi
    mov $COMPLETION_MAPPING,%esi
    mov $3,%edx
    mov $1,%r10d
    mov %r12d,%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lcp_close_error
    mov %rax,session_completion_map(%rip)
    movabs $COMPLETION_MAGIC,%rdx
    mov %rdx,CP_MAGIC(%rax)
    movl $1,CP_VERSION(%rax)
    movl $COMPLETION_BYTES,CP_SIZE(%rax)
    mov S_ID(%rbx),%rdx
    mov %rdx,CP_ID(%rax)
    mov S_CREATED(%rbx),%rdx
    mov %rdx,CP_CREATED(%rax)
    mov %r12d,S_COMPLETION_FD(%rbx)
    call session_completion_publish
.Lcp_good:
    xor %eax,%eax
.Lcp_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.Lcp_close_error:
    mov %eax,%ebx
    mov %r12d,%edi
    mov $3,%eax
    syscall
    mov %ebx,%eax
    jmp .Lcp_return

# Re-map an inherited worker descriptor after executable replacement. With no
# page yet, old workers need no additional state and can create one later.
session_completion_restore:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    cmpq $0,session_completion_map(%rip)
    jne .Lcp_good
    mov S_COMPLETION_FD(%rbx),%edi
    cmp $3,%edi
    jl .Lcp_good
    mov $5,%eax
    lea .Lcp_stat(%rip),%rsi
    syscall
    test %eax,%eax
    js .Lcp_return
    cmpq $COMPLETION_MAPPING,.Lcp_stat+48(%rip)
    jne .Lcp_bad
    mov S_COMPLETION_FD(%rbx),%edi
    mov $72,%eax
    mov $1034,%esi
    syscall
    test %eax,%eax
    js .Lcp_return
    and $7,%eax
    cmp $7,%eax
    jne .Lcp_bad
    xor %edi,%edi
    mov $COMPLETION_MAPPING,%esi
    mov $3,%edx
    mov $1,%r10d
    mov S_COMPLETION_FD(%rbx),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lcp_return
    mov %rax,%r12
    movabs $COMPLETION_MAGIC,%rdx
    cmp %rdx,CP_MAGIC(%rax)
    jne .Lcp_unmap_bad
    cmpl $1,CP_VERSION(%rax)
    jne .Lcp_unmap_bad
    cmpl $COMPLETION_BYTES,CP_SIZE(%rax)
    jne .Lcp_unmap_bad
    mov S_ID(%rbx),%rdx
    cmp %rdx,CP_ID(%rax)
    jne .Lcp_unmap_bad
    mov S_CREATED(%rbx),%rdx
    cmp %rdx,CP_CREATED(%rax)
    jne .Lcp_unmap_bad
    mov CP_EXIT(%rax),%edx
    inc %edx
    cmp $256,%edx
    ja .Lcp_unmap_bad
    cmpl $1,CP_EOF(%rax)
    ja .Lcp_unmap_bad
    cmpl $1,CP_RUNNING(%rax)
    ja .Lcp_unmap_bad
    mov %rax,session_completion_map(%rip)
    jmp .Lcp_good
.Lcp_unmap_bad:
    mov $11,%eax
    mov %r12,%rdi
    mov $COMPLETION_MAPPING,%esi
    syscall
.Lcp_bad:
    mov $-22,%eax
    jmp .Lcp_return

# The fields are copied before change/futex publication. Child status and
# output EOF are independent: a program may close all PTY FDs and keep running.
session_completion_publish:
    mov session_completion_map(%rip),%rdi
    test %rdi,%rdi
    je 1f
    mov session_worker_slot(%rip),%r8
    test %r8,%r8
    je 1f
    mov S_EXIT(%r8),%eax
    mov %eax,CP_EXIT(%rdi)
    mov S_EOF(%r8),%eax
    mov %eax,CP_EOF(%rdi)
    mov S_CHILD(%r8),%eax
    mov %eax,CP_CHILD(%rdi)
    mov S_RUNNING(%r8),%eax
    mov %eax,CP_RUNNING(%rdi)
    add $CP_CHANGE,%rdi
    lock incl (%rdi)
    mov $202,%eax
    mov $1,%esi
    mov $2147483647,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
1:  ret
.section .rodata
.Lcp_name: .asciz "ztty-completion-v1"
.section .bss
.balign 8
session_completion_map: .skip 8
.Lcp_stat: .skip 144
.section .note.GNU-stack,"",@progbits
