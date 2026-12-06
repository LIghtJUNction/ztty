# Close completion means the owned child has actually been waited for. A view
# may observe slot retirement before the worker's asynchronous close finishes.
.include "session.inc"
.section .text
.globl session_wait_child_exit
# rdi=slot,rsi=immutable ID; callable while the slot mutex is held.
session_wait_child_exit:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
    call monotonic_ms
    lea 2000(%rax),%r13
1:  cmp S_ID(%rbx),%r12
    jne 3f
    cmpl $0,S_RUNNING(%rbx)
    je 3f
    call monotonic_ms
    cmp %r13,%rax
    jae 4f
    lea S_CHANGE(%rbx),%rdi
    mov (%rdi),%edx
    xor %esi,%esi
    lea .Lsl_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    jmp 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-110,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
.Lsl_wait: .quad 0,10000000
.section .note.GNU-stack,"",@progbits
