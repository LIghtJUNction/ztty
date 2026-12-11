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
3:  mov .Lsr_cursor(%rip),%rax
    cmp S_OUT_END(%rbx),%rax
    ja .Lsr_invalid
    cmpl $0,.Lsr_wait(%rip)
    je .Lsr_ready
    call monotonic_ms
    mov .Lsr_wait(%rip),%edx
    add %rdx,%rax
    mov %rax,.Lsr_deadline(%rip)
.Lsr_check:
    # Four available bytes always contain at least one complete scalar
    # or a known decoding error. Only a short live prefix needs a probe.
    mov S_CHANGE(%rbx),%r14d
    cmpl $0,S_EOF(%rbx)
    jne .Lsr_ready
    mov S_OUT_END(%rbx),%rax
    sub .Lsr_cursor(%rip),%rax
    jz .Lsr_wait_change
    cmp $4,%rax
    jae .Lsr_ready
    call .Lsr_copy_tail
    test %rax,%rax
    js .Lsr_invalid
    cmpl $0,.Lsr_length(%rip)
    jne .Lsr_ready
    mov .Lsr_change(%rip),%r14d
    cmpl $0,.Lsr_metadata+S_EOF(%rip)
    jne .Lsr_ready
.Lsr_wait_change:
    mov %rbx,%rdi
    mov %r14d,%esi
    mov .Lsr_deadline(%rip),%rdx
    call session_wait_change
    test %eax,%eax
    js .Lsr_invalid
    jnz .Lsr_check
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
    # Preserve every byte from first_cursor, even if the ring begins
    # inside a UTF-8 sequence. JSON quoting handles orphan continuations.
3:  mov %r13,.Lsr_start(%rip)
    sub %r13,%r12
    mov .Lsr_max(%rip),%rax
    add $3,%rax
    cmp %rax,%r12
    cmova %rax,%r12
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

    # Only the scalar containing the last requested byte can cross the
    # page boundary. Look back at most three bytes for its leading byte.
    # r12=available including lookahead, r13=cut, r14=candidate start.
    mov .Lsr_max(%rip),%r13
    cmp %r12,%r13
    cmova %r12,%r13
    test %r13,%r13
    jz .Lsr_cut
    mov %r13,%r14
    lea .Lsr_bytes(%rip),%rdi
    mov $4,%ecx
.Lsr_lead:
    dec %r14
    movzbl (%rdi,%r14),%eax
    cmp $0x80,%eax
    jb .Lsr_cut
    cmp $0xc0,%eax
    jae .Lsr_decode
    test %r14,%r14
    jz .Lsr_cut
    dec %ecx
    jnz .Lsr_lead
    jmp .Lsr_cut
.Lsr_decode:
    cmp $0xc2,%eax
    jb .Lsr_cut
    cmp $0xf4,%eax
    ja .Lsr_cut
    add %r14,%rdi
    mov %r12,%rsi
    sub %r14,%rsi
    sub $8,%rsp
    call mcp_json_utf8_decode
    add $8,%rsp
    add %r14,%rdx
    # The decoder consumes a maximal valid prefix on error. If there is
    # another byte, the prefix is known invalid. Otherwise wait for more
    # input unless the PTY has closed.
    test %ecx,%ecx
    jnz .Lsr_extend
    cmp %r12,%rdx
    jne .Lsr_extend
    cmpl $0,.Lsr_metadata+S_EOF(%rip)
    jne .Lsr_extend
    mov %r14,%r13
    jmp .Lsr_cut
.Lsr_extend:
    cmp %r13,%rdx
    cmova %rdx,%r13
.Lsr_cut:
    mov %r13d,.Lsr_length(%rip)
    add .Lsr_start(%rip),%r13
    mov %r13,.Lsr_next(%rip)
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
.Lsr_deadline: .skip 8
.Lsr_change: .skip 4
.Lsr_wait: .skip 4
.Lsr_length: .skip 4
.Lsr_timed_out: .skip 4
.Lsr_truncated: .skip 4
.balign 16
.Lsr_metadata: .skip SESSION_SIZE
.Lsr_bytes: .skip 65540
.section .note.GNU-stack,"",@progbits
