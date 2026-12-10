# Revision waits do not copy a screen or output ring. The slot lock is released
# while the shared futex sleeps, allowing writers and other observers to run.
.include "session.inc"
.section .text
.global session_watch_request
session_watch_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov S_ID(%rbx),%rax
    mov %rax,sw_identity(%rip)
    mov session_request_root(%rip),%rdi
    lea sw_revision(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsw_bad
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsw_bad
    mov %rax,%r12
    mov session_request_root(%rip),%rdi
    lea sw_epoch(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsw_bad
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsw_bad
    mov %rax,%r13
    mov $30000,%r14d
    mov session_request_root(%rip),%rdi
    lea sw_wait(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz 1f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsw_bad
    cmp $30000,%rax
    ja .Lsw_bad
    mov %eax,%r14d
1:  call monotonic_ms
    add %rax,%r14
.Lsw_check:
    mov S_CHANGE(%rbx),%r15d
    cmp S_FRAME_REV(%rbx),%r12
    jne .Lsw_ready
    cmp S_CONTROL_EPOCH(%rbx),%r13
    jne .Lsw_ready
    cmpl $0,S_EOF(%rbx)
    je 2f
    cmpl $-1,S_EXIT(%rbx)
    jne .Lsw_ready
2:  call monotonic_ms
    mov %r14,%rdx
    sub %rax,%rdx
    jle .Lsw_ready
    cmp $100,%rdx
    jbe 3f
    mov $100,%edx
3:  imul $1000000,%rdx,%rdx
    movq $0,sw_timeout(%rip)
    mov %rdx,sw_timeout+8(%rip)
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    mov %r15d,%edx
    lea sw_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lsw_bad
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    mov sw_identity(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne .Lsw_bad
    cmpl $2,S_USED(%rbx)
    jne .Lsw_bad
    mov session_client_fd(%rip),%edi
    lea sw_peek(%rip),%rsi
    mov $1,%edx
    mov $0x42,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $45,%eax
    syscall
    test %rax,%rax
    jz .Lsw_bad
    jmp .Lsw_check
.Lsw_ready:
    call mcp_json_begin
    lea sw_begin(%rip),%rdi
    call mcp_json_z
    mov S_FRAME_REV(%rbx),%rdi
    call mcp_json_u64
    lea sw_epoch_field(%rip),%rdi
    call mcp_json_z
    mov S_CONTROL_EPOCH(%rbx),%rdi
    call mcp_json_u64
    lea sw_eof(%rip),%rdi
    call mcp_json_z
    mov S_EOF(%rbx),%edi
    call mcp_json_true
    lea sw_end(%rip),%rdi
    call mcp_json_z
    xor %eax,%eax
    jmp .Lsw_return
.Lsw_bad:
    mov $-22,%eax
.Lsw_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
sw_revision: .asciz "revision"
sw_epoch: .asciz "control_epoch"
sw_wait: .asciz "wait_ms"
sw_begin: .asciz "{\"ok\":true,\"result\":{\"revision\":"
sw_epoch_field: .asciz ",\"control_epoch\":"
sw_eof: .asciz ",\"output_eof\":"
sw_end: .asciz "}}"
.section .bss
.balign 8
sw_identity: .skip 8
sw_timeout: .skip 16
sw_peek: .skip 1
.section .note.GNU-stack,"",@progbits
