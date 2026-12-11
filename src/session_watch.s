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
2:  mov %rbx,%rdi
    mov %r15d,%esi
    mov %r14,%rdx
    call session_wait_change
    test %eax,%eax
    js .Lsw_bad
    jnz .Lsw_check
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
.section .note.GNU-stack,"",@progbits
