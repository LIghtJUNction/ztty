# Native popout windows are direct children. Reap only these recorded PIDs;
# plugins and reload validators own their own wait status.
.include "session_workspace.inc"
.section .text
.globl session_workspace_reap_windows,session_workspace_child_reserve
.globl session_workspace_children
session_workspace_reap_windows:
    push %rbx
    push %r12
    sub $8,%rsp
    lea session_workspace_children(%rip),%rbx
    mov $WORKSPACE_PANES,%r12d
1:  mov (%rbx),%edi
    test %edi,%edi
    jle 3f
2:  mov $61,%eax
    lea .Lwch_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    cmp $-4,%rax
    je 2b
    test %eax,%eax
    jg 4f
    cmp $-10,%eax
    jne 3f
4:  movl $0,(%rbx)
3:  add $4,%rbx
    dec %r12d
    jne 1b
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
session_workspace_child_reserve:
    sub $8,%rsp
    call session_workspace_reap_windows
    lea session_workspace_children(%rip),%rdx
    xor %eax,%eax
1:  cmpl $0,(%rdx,%rax,4)
    je 2f
    inc %eax
    cmp $WORKSPACE_PANES,%eax
    jb 1b
    mov $-28,%eax
2:  add $8,%rsp
    ret
.section .bss
.balign 8
session_workspace_children: .skip WORKSPACE_PANES*4
.Lwch_status: .skip 4
.section .note.GNU-stack,"",@progbits
