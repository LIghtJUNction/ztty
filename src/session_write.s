# Raw binary mux input uses the same ownership gate as ordinary UTF8 writes.
# Optional drain acknowledgement waits for kernel PTY acceptance, never just
# queue insertion, and is invalidated by any ownership-epoch change.
.include "session.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_write_request
.macro wr_get label
    mov session_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm
.macro wr_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
session_write_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    movq $0,.Lwr_deadline(%rip)
    wr_get .Lwr_drain_key
    test %rax,%rax
    je 1f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lwr_bad
    test %rax,%rax
    jz .Lwr_bad
    cmp $5000,%rax
    ja .Lwr_bad
    mov %rax,.Lwr_deadline(%rip)
1:  wr_get .Lwr_hex_key
    test %rax,%rax
    je .Lwr_text_input
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lwr_bad
    mov J_LENGTH(%rax),%r12d
    cmp $131072,%r12d
    ja .Lwr_bad
    test $1,%r12d
    jnz .Lwr_bad
    mov J_DATA(%rax),%r13
    wr_get .Lwr_data_key
    test %rax,%rax
    jnz .Lwr_bad
    xor %r14d,%r14d
2:  cmp %r12d,%r14d
    jae 3f
    movzbl (%r13,%r14),%edi
    call .Lwr_nibble
    test %eax,%eax
    js .Lwr_bad
    shl $4,%eax
    mov %eax,%r15d
    movzbl 1(%r13,%r14),%edi
    call .Lwr_nibble
    test %eax,%eax
    js .Lwr_bad
    or %r15d,%eax
    mov %r14d,%edx
    shr %edx
    mov %al,S_INPUT(%rbx,%rdx)
    add $2,%r14d
    jmp 2b
3:  shr %r12d
    jmp .Lwr_enqueue
.Lwr_text_input:
    wr_get .Lwr_data_key
    test %rax,%rax
    je .Lwr_bad
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lwr_bad
    mov J_LENGTH(%rax),%r12d
    cmp $65536,%r12d
    ja .Lwr_bad
    mov J_DATA(%rax),%rsi
    lea S_INPUT(%rbx),%rdi
    mov %r12d,%ecx
    rep movsb
.Lwr_enqueue:
    mov S_ID(%rbx),%rax
    mov %rax,.Lwr_id(%rip)
    mov S_CONTROL_EPOCH(%rbx),%r13
    mov %r12d,S_LENGTH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_WRITE,%esi
    call session_request
    cmp $-105,%eax
    je .Lwr_full
    test %eax,%eax
    js .Lwr_exited
    cmpq $0,.Lwr_deadline(%rip)
    je .Lwr_success
    call monotonic_ms
    add %rax,.Lwr_deadline(%rip)
.Lwr_wait:
    cmp S_CONTROL_EPOCH(%rbx),%r13
    jne .Lwr_owner_changed
    lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lwr_owner_changed
    mov S_CHANGE(%rbx),%r14d
    cmpl $0,S_QUEUE_BYTES(%rbx)
    je .Lwr_success
    cmpl $0,S_RUNNING(%rbx)
    je .Lwr_exited
    cmpl $0,S_EOF(%rbx)
    jne .Lwr_exited
    call monotonic_ms
    mov .Lwr_deadline(%rip),%rdx
    sub %rax,%rdx
    jle .Lwr_timed_out
    cmp $100,%rdx
    jbe 4f
    mov $100,%edx
4:  imul $1000000,%rdx,%rdx
    movq $0,.Lwr_timeout(%rip)
    mov %rdx,.Lwr_timeout+8(%rip)
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    mov $202,%eax
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    mov %r14d,%edx
    lea .Lwr_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwr_exited
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    mov .Lwr_id(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne .Lwr_exited
    cmpl $2,S_USED(%rbx)
    jne .Lwr_exited
    mov $45,%eax
    mov session_client_fd(%rip),%edi
    lea .Lwr_peek(%rip),%rsi
    mov $1,%edx
    mov $0x42,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    je .Lwr_exited
    jmp .Lwr_wait
.Lwr_success:
    call mcp_json_begin
    wr_text .Lwr_success_prefix
    mov %r12d,%edi
    call mcp_json_u64
    wr_text .Lwr_uri
    lea S_URI(%rbx),%rdi
    call mcp_json_quote_z
    cmpq $0,.Lwr_deadline(%rip)
    je 5f
    wr_text .Lwr_drained
5:  wr_text .Lwr_end
    jmp .Lwr_return
.Lwr_bad: lea .Lwr_invalid(%rip),%r12; jmp .Lwr_error
.Lwr_full: lea .Lwr_queue_full(%rip),%r12; jmp .Lwr_error
.Lwr_exited: lea .Lwr_exit_error(%rip),%r12; jmp .Lwr_error
.Lwr_owner_changed: lea .Lwr_owner_error(%rip),%r12; jmp .Lwr_error
.Lwr_timed_out: lea .Lwr_timeout_error(%rip),%r12
.Lwr_error:
    call mcp_json_begin
    wr_text .Lwr_error_prefix
    mov %r12,%rdi
    call mcp_json_quote_z
    mov $125,%edi
    call mcp_json_byte
.Lwr_return:
    xor %eax,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lwr_nibble:
    lea -48(%rdi),%eax
    cmp $9,%eax
    jbe 1f
    or $32,%edi
    lea -97(%rdi),%eax
    cmp $5,%eax
    ja 2f
    add $10,%eax
1:  ret
2:  mov $-1,%eax
    ret
.section .rodata
.Lwr_drain_key: .asciz "_drain_ms"
.Lwr_hex_key: .asciz "_data_hex"
.Lwr_data_key: .asciz "data"
.Lwr_success_prefix: .asciz "{\"ok\":true,\"result\":{\"written\":"
.Lwr_uri: .asciz ",\"uri\":"
.Lwr_drained: .asciz ",\"drained\":true"
.Lwr_end: .asciz "}}"
.Lwr_error_prefix: .asciz "{\"ok\":false,\"error\":"
.Lwr_invalid: .asciz "choose data or _data_hex; input is limited to 65536 bytes and _drain_ms to 1..5000"
.Lwr_queue_full: .asciz "session input queue is full"
.Lwr_exit_error: .asciz "session exited before pending input reached the PTY"
.Lwr_owner_error: .asciz "input control changed while draining pending input"
.Lwr_timeout_error: .asciz "terminal input drain timed out; pending bytes were not accepted by the PTY"
.section .bss
.balign 8
.Lwr_deadline: .skip 8
.Lwr_id: .skip 8
.Lwr_timeout: .skip 16
.Lwr_peek: .skip 1
.section .note.GNU-stack,"",@progbits
