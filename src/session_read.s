.include "session.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_read_request
.macro rreq label
    mov session_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm
.macro rtext label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

# Slot with S_LOCK held. May temporarily release it for wait_ms, then reacquire
# and revalidate the immutable ID. Successful result leaves lock held.
session_read_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    movq $0,.Lsr_cursor(%rip)
    movq $16384,.Lsr_max(%rip)
    movl $0,.Lsr_wait(%rip)
    movl $0,.Lsr_timed_out(%rip)
    mov S_ID(%rbx),%rax
    mov %rax,.Lsr_identity(%rip)
    rreq .Lsr_key_cursor
    test %rax,%rax
    je 1f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsr_invalid
    mov %rax,.Lsr_cursor(%rip)
1:  rreq .Lsr_key_max
    test %rax,%rax
    je 2f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsr_invalid
    cmp $1,%rax
    jb .Lsr_invalid
    cmp $65536,%rax
    ja .Lsr_invalid
    mov %rax,.Lsr_max(%rip)
2:  rreq .Lsr_key_wait
    test %rax,%rax
    je 3f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsr_invalid
    cmp $30000,%rax
    ja .Lsr_invalid
    mov %eax,.Lsr_wait(%rip)
3:  call monotonic_ms
    mov .Lsr_wait(%rip),%edx
    add %rdx,%rax
    mov %rax,.Lsr_deadline(%rip)
.Lsr_check:
    call .Lsr_copy_tail
    test %rax,%rax
    js .Lsr_invalid
    cmpl $0,.Lsr_length(%rip)
    jne .Lsr_ready
    cmpl $0,.Lsr_truncated(%rip)
    jne .Lsr_ready
    cmpl $0,.Lsr_metadata+S_EOF(%rip)
    jne .Lsr_ready
    cmpl $0,.Lsr_wait(%rip)
    je .Lsr_ready
    call monotonic_ms
    mov .Lsr_deadline(%rip),%rdx
    sub %rax,%rdx
    jle .Lsr_timeout
    cmp $100,%rdx
    jbe 31f
    mov $100,%edx
31:
    mov %rdx,%rax
    xor %edx,%edx
    mov $1000,%ecx
    div %rcx
    mov %rax,.Lsr_timespec(%rip)
    imul $1000000,%rdx,%rdx
    mov %rdx,.Lsr_timespec+8(%rip)
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    mov .Lsr_change(%rip),%edx
    lea .Lsr_timespec(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lsr_invalid
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    # Closing a transport worker cancels its parked broker read. A bounded
    # peek interval also returns the handler quota when no PTY output arrives.
    mov $45,%eax
    mov session_client_fd(%rip),%edi
    lea .Lsr_peek(%rip),%rsi
    mov $1,%edx
    mov $0x42,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    je .Lsr_invalid
    mov .Lsr_identity(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne .Lsr_invalid
    cmpl $2,S_USED(%rbx)
    jne .Lsr_invalid
    jmp .Lsr_check
.Lsr_timeout:
    movl $1,.Lsr_timed_out(%rip)
.Lsr_ready:
    mov %rbx,%rdi
    mov $SESSION_CMD_SCREEN,%esi
    call session_request
    test %eax,%eax
    js .Lsr_invalid
    # Capture info, screen and raw bytes together. EOF cannot claim a partially
    # drained older output snapshot is the end of stream.
    call .Lsr_copy_tail
    test %rax,%rax
    js .Lsr_invalid
    cmpl $0,.Lsr_length(%rip)
    jne 0f
    cmpl $0,.Lsr_truncated(%rip)
    jne 0f
    cmpl $0,.Lsr_metadata+S_EOF(%rip)
    je .Lsr_metadata_ready
0:  movl $0,.Lsr_timed_out(%rip)
.Lsr_metadata_ready:
    call mcp_json_begin
    rtext .Lsr_ok
    lea .Lsr_metadata(%rip),%rdi
    call session_info_json
    decq mcp_json_output_length(%rip)
    rtext .Lsr_output
    lea .Lsr_bytes(%rip),%rdi
    mov .Lsr_length(%rip),%esi
    call mcp_json_quote
    rtext .Lsr_base64
    lea .Lsr_bytes(%rip),%rdi
    mov .Lsr_length(%rip),%esi
    call mcp_json_base64
    rtext .Lsr_cursor_key
    mov .Lsr_next(%rip),%rdi
    call mcp_json_u64
    rtext .Lsr_next_key
    mov .Lsr_next(%rip),%rdi
    call mcp_json_u64
    rtext .Lsr_first_key
    mov .Lsr_first(%rip),%rdi
    call mcp_json_u64
    rtext .Lsr_truncated_key
    mov .Lsr_truncated(%rip),%edi
    call mcp_json_true
    rtext .Lsr_more
    xor %edi,%edi
    mov .Lsr_next(%rip),%rax
    cmp .Lsr_end(%rip),%rax
    setb %dil
    call mcp_json_true
    rtext .Lsr_screen
    lea .Lsr_metadata+S_SCREEN(%rip),%rdi
    mov .Lsr_metadata+S_RESPONSE_LEN(%rip),%esi
    call mcp_json_quote
    rtext .Lsr_screen_trunc
    mov .Lsr_metadata+S_SCREEN_TRUNC(%rip),%edi
    call mcp_json_true
    cmpl $0,.Lsr_wait(%rip)
    je 1f
    rtext .Lsr_timed_key
    mov .Lsr_timed_out(%rip),%edi
    call mcp_json_true
1:  mov $125,%edi
    call mcp_json_byte
    xor %eax,%eax
    jmp .Lsr_return
.Lsr_invalid:
    mov $-22,%rax
.Lsr_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lsr_copy_tail:
1:  mov S_CHANGE(%rbx),%eax
    mov %eax,.Lsr_change(%rip)
    mov S_OUT_SEQ(%rbx),%r15d
    test $1,%r15d
    jnz 1b
    mov %rbx,%rsi
    lea .Lsr_metadata(%rip),%rdi
    mov $S_SCREEN/8,%ecx
    rep movsq
    # The first raw poll can follow another command's response; cap its length
    # at the screen buffer. After SESSION_CMD_SCREEN this is the exact size.
    mov .Lsr_metadata+S_RESPONSE_LEN(%rip),%ecx
    mov $(S_INPUT-S_SCREEN),%eax
    cmp %eax,%ecx
    cmova %eax,%ecx
    rep movsb
    cmpl $0,S_SSH_LEN(%rbx)
    je 0f
    lea S_SSH(%rbx),%rsi
    lea .Lsr_metadata+S_SSH(%rip),%rdi
    mov $(SESSION_SIZE-S_SSH)/8,%ecx
    rep movsq
0:
    mov .Lsr_metadata+S_OUT_END(%rip),%r12
    mov %r12,.Lsr_end(%rip)
    mov .Lsr_cursor(%rip),%r13
    cmp %r12,%r13
    ja 9f
    mov %r12,%rax
    sub $SESSION_TAIL,%rax
    mov $0,%edx
    cmovb %rdx,%rax
    mov %rax,.Lsr_first(%rip)
    movl $0,.Lsr_truncated(%rip)
    cmp %rax,%r13
    jae 3f
    mov %rax,%r13
    movl $1,.Lsr_truncated(%rip)
2:  cmp %r12,%r13
    jae 3f
    mov %r13d,%eax
    and $SESSION_TAIL-1,%eax
    movzbl S_RAW(%rbx,%rax),%edx
    and $0xc0,%edx
    cmp $0x80,%edx
    jne 3f
    inc %r13
    jmp 2b
3:  mov %r13,.Lsr_start(%rip)
    sub %r13,%r12
    mov .Lsr_max(%rip),%rax
    add $3,%rax
    cmp %rax,%r12
    cmova %rax,%r12
    mov %r12d,.Lsr_length(%rip)
    mov %r13d,%eax
    and $SESSION_TAIL-1,%eax
    mov $SESSION_TAIL,%ecx
    sub %eax,%ecx
    cmp %r12,%rcx
    cmova %r12,%rcx
    mov %rcx,%r14
    lea S_RAW(%rbx,%rax),%rsi
    lea .Lsr_bytes(%rip),%rdi
    rep movsb
    mov %r12,%rcx
    sub %r14,%rcx
    lea S_RAW(%rbx),%rsi
    rep movsb
    cmp S_OUT_SEQ(%rbx),%r15d
    jne 1b
    cmpl $0,.Lsr_metadata+S_EOF(%rip)
    jne 7f
    xor %r14d,%r14d
4:  cmp %r12,%r14
    jae 7f
    lea .Lsr_bytes(%rip),%rdi
    add %r14,%rdi
    mov %r12,%rsi
    sub %r14,%rsi
    mov %rsi,%r13
    call mcp_json_utf8_decode
    test %ecx,%ecx
    jnz 6f
    cmp %r13,%rdx
    jne 6f
    lea .Lsr_bytes(%rip),%rax
    movzbl (%rax,%r14),%eax
    cmp $0xc2,%eax
    jb 6f
    cmp $0xf4,%eax
    ja 6f
    mov $2,%ecx
    cmp $0xe0,%eax
    jb 5f
    inc %ecx
    cmp $0xf0,%eax
    jb 5f
    inc %ecx
5:  cmp %rcx,%r13
    jae 6f
    mov %r14,%r12
    jmp 7f
6:  add %rdx,%r14
    jmp 4b
7:  mov .Lsr_max(%rip),%rax
    cmp %rax,%r12
    jbe 8f
    lea .Lsr_bytes(%rip),%rdi
71: cmp %r12,%rax
    jae 72f
    movzbl (%rdi,%rax),%edx
    and $0xc0,%edx
    cmp $0x80,%edx
    jne 72f
    inc %rax
    jmp 71b
72: mov %rax,%r12
8:  mov %r12d,.Lsr_length(%rip)
    add .Lsr_start(%rip),%r12
    mov %r12,.Lsr_next(%rip)
    xor %eax,%eax
    ret
9:  mov $-22,%rax
    ret

.section .rodata
.Lsr_key_cursor: .asciz "cursor"
.Lsr_key_max: .asciz "max_bytes"
.Lsr_key_wait: .asciz "wait_ms"
.Lsr_ok: .asciz "{\"ok\":true,\"result\":"
.Lsr_output: .asciz ",\"output\":"
.Lsr_base64: .asciz ",\"output_base64\":"
.Lsr_cursor_key: .asciz ",\"cursor\":"
.Lsr_next_key: .asciz ",\"next_cursor\":"
.Lsr_first_key: .asciz ",\"first_cursor\":"
.Lsr_truncated_key: .asciz ",\"truncated\":"
.Lsr_more: .asciz ",\"has_more\":"
.Lsr_screen: .asciz ",\"screen\":"
.Lsr_screen_trunc: .asciz ",\"screen_truncated\":"
.Lsr_timed_key: .asciz ",\"timed_out\":"
.section .bss
.balign 16
.Lsr_cursor: .skip 8
.Lsr_max: .skip 8
.Lsr_start: .skip 8
.Lsr_first: .skip 8
.Lsr_next: .skip 8
.Lsr_end: .skip 8
.Lsr_identity: .skip 8
.Lsr_deadline: .skip 8
.Lsr_timespec: .skip 16
.Lsr_change: .skip 4
.Lsr_wait: .skip 4
.Lsr_peek: .skip 4
.Lsr_length: .skip 4
.Lsr_timed_out: .skip 4
.Lsr_truncated: .skip 4
.balign 16
.Lsr_metadata: .skip SESSION_SIZE
.Lsr_bytes: .skip 65540
.section .note.GNU-stack,"",@progbits
