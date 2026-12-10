.include "mcp-wire/json.inc"
.include "mcp.inc"
.include "mcp-wire/id.inc"
.equ MP_PID,0
.equ MP_FD,4
.equ MP_WAIT,8
.equ MP_EOF,12
.equ MP_LENGTH,16
.equ MP_BUFFER,24
.equ MP_KEY,32
.equ MP_KEYLEN,40
.equ MP_SIZE,64
.equ MP_CAPACITY,4194304
.equ MP_OUT_CAPACITY,8388608
.section .text
.globl mcp_stdio

# Bounded concurrent stdio transport. Each accepted tool call owns its own
# pipe/child and canonical ID; only this process writes complete JSON lines.
mcp_stdio:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,.Lms_state(%rip)
    movl $0,.Lms_status(%rip)
    movl $-1,.Lms_signal_fd(%rip)
    mov $14,%eax
    xor %edi,%edi
    lea .Lms_mask(%rip),%rsi
    lea .Lms_oldmask(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js .Lms_error
    mov $289,%eax
    mov $-1,%edi
    lea .Lms_mask(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    test %rax,%rax
    js .Lms_error
    mov %eax,.Lms_signal_fd(%rip)
    xor %ebx,%ebx
1:  mov $72,%eax
    mov %ebx,%edi
    mov $3,%esi
    syscall
    test %rax,%rax
    js .Lms_error
    lea .Lms_flags(%rip),%rdx
    mov %eax,(%rdx,%rbx,4)
    mov %eax,%edx
    or $2048,%edx
    mov $72,%eax
    mov %ebx,%edi
    mov $4,%esi
    syscall
    test %rax,%rax
    js .Lms_error
    inc %ebx
    cmp $2,%ebx
    jb 1b
.Lms_loop:
    call .Lms_flush
    test %eax,%eax
    js .Lms_error
    mov $16,%r14d
.Lms_lines:
    cmpq $MP_CAPACITY,.Lms_out_length(%rip)
    jae .Lms_poll_setup
    mov .Lms_input_length(%rip),%rcx
    test %rcx,%rcx
    jz .Lms_poll_setup
    lea .Lms_input(%rip),%rdi
    mov $10,%al
    repne scasb
    je 1f
    cmpl $0,.Lms_eof(%rip)
    je .Lms_poll_setup
    lea .Lms_input(%rip),%rdi
    add .Lms_input_length(%rip),%rdi
1:  lea .Lms_input(%rip),%rax
    sub %rax,%rdi
    mov %rdi,.Lms_consumed(%rip)
    mov %rdi,%rsi
    lea .Lms_input(%rip),%rdi
    call mcp_json_parse
    test %rax,%rax
    jz .Lms_parse_error
    mov %rax,%rdi
    mov .Lms_state(%rip),%rsi
    call mcp_dispatch
    test %eax,%eax
    jz .Lms_consume
    cmp $3,%eax
    je .Lms_cancel
    mov %eax,%r15d
    call .Lms_find_id
    test %rax,%rax
    jnz .Lms_duplicate
    cmp $1,%r15d
    je .Lms_immediate
    jmp .Lms_admit
.Lms_parse_error:
    call mcp_id_null
    mov $-32700,%edi
    lea .Lms_parse_text(%rip),%rsi
    call mcp_error
    jmp .Lms_immediate
.Lms_duplicate:
    mov $-32600,%edi
    lea .Lms_duplicate_text(%rip),%rsi
    call mcp_error
.Lms_immediate:
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call .Lms_append
    test %eax,%eax
    js .Lms_error
    jmp .Lms_consume
.Lms_cancel:
    call .Lms_find_id
    test %rax,%rax
    jz .Lms_consume
    mov %rax,%rdi
    call .Lms_cancel_one
    jmp .Lms_consume
.Lms_admit:
    cmpl $MCP_PENDING_MAX,.Lms_active(%rip)
    jae .Lms_busy
    cmpl $0,mcp_request_wait(%rip)
    je 1f
    cmpl $MCP_WAIT_MAX,.Lms_waiting(%rip)
    jae .Lms_busy
    cmpl $0,.Lms_eof(%rip)
    jne .Lms_consume
1:  lea .Lms_pending(%rip),%rbx
    xor %r12d,%r12d
2:  cmpl $0,MP_PID(%rbx)
    je 3f
    add $MP_SIZE,%rbx
    inc %r12d
    jmp 2b
3:  mov $9,%eax
    xor %edi,%edi
    mov $MP_CAPACITY,%esi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js .Lms_busy
    mov %rax,MP_BUFFER(%rbx)
    mov $293,%eax
    mov %rsp,%rdi
    mov $0x80000,%esi
    syscall
    test %rax,%rax
    js .Lms_alloc_fail
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lms_fork_fail
    jz .Lms_child
    mov %eax,MP_PID(%rbx)
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
    mov (%rsp),%edi
    mov %edi,MP_FD(%rbx)
    mov $72,%eax
    mov $4,%esi
    mov $2048,%edx
    syscall
    mov mcp_request_wait(%rip),%eax
    mov %eax,MP_WAIT(%rbx)
    add %eax,.Lms_waiting(%rip)
    incl .Lms_active(%rip)
    movl $0,MP_EOF(%rbx)
    movq $0,MP_LENGTH(%rbx)
    shl $20,%r12
    lea .Lms_keys(%rip),%rdi
    add %r12,%rdi
    mov %rdi,MP_KEY(%rbx)
    lea mcp_id_key(%rip),%rsi
    mov mcp_id_key_length(%rip),%ecx
    mov %ecx,MP_KEYLEN(%rbx)
    rep movsb
    jmp .Lms_consume
.Lms_fork_fail:
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
.Lms_alloc_fail:
    mov MP_BUFFER(%rbx),%rdi
    mov $MP_CAPACITY,%esi
    mov $11,%eax
    syscall
.Lms_busy:
    mov $-32000,%edi
    lea .Lms_busy_text(%rip),%rsi
    call mcp_error
    jmp .Lms_immediate
.Lms_consume:
    mov .Lms_consumed(%rip),%rdx
    mov .Lms_input_length(%rip),%rcx
    sub %rdx,%rcx
    mov %rcx,.Lms_input_length(%rip)
    lea .Lms_input(%rip),%rdi
    lea (%rdi,%rdx),%rsi
    rep movsb
    dec %r14d
    jnz .Lms_lines
.Lms_poll_setup:
    cmpl $0,.Lms_eof(%rip)
    je 1f
    cmpl $0,.Lms_active(%rip)
    jne 1f
    cmpq $0,.Lms_input_length(%rip)
    jne 1f
    cmpq $0,.Lms_out_length(%rip)
    je .Lms_done
1:  lea .Lms_poll(%rip),%rdi
    movl $-1,(%rdi)
    movl $1,4(%rdi)
    cmpl $0,.Lms_eof(%rip)
    jne 2f
    cmpq $MP_CAPACITY,.Lms_out_length(%rip)
    jae 2f
    movl $0,(%rdi)
2:  movl $-1,8(%rdi)
    movl $4,12(%rdi)
    cmpq $0,.Lms_out_length(%rip)
    je 3f
    movl $1,8(%rdi)
3:  mov .Lms_signal_fd(%rip),%eax
    mov %eax,16(%rdi)
    movl $1,20(%rdi)
    lea .Lms_pending(%rip),%rbx
    xor %r12d,%r12d
4:  movl $-1,24(%rdi,%r12,8)
    movl $1,28(%rdi,%r12,8)
    cmpl $0,MP_PID(%rbx)
    je 5f
    cmpl $0,MP_EOF(%rbx)
    jne 5f
    mov MP_FD(%rbx),%eax
    mov %eax,24(%rdi,%r12,8)
5:  add $MP_SIZE,%rbx
    inc %r12d
    cmp $MCP_PENDING_MAX,%r12d
    jb 4b
    mov $-1,%edx
    cmpl $0,.Lms_active(%rip)
    je 6f
    mov $100,%edx
6:  cmpq $MP_CAPACITY,.Lms_out_length(%rip)
    jae 8f
    lea .Lms_input(%rip),%rdi
    mov .Lms_input_length(%rip),%rcx
    mov $10,%al
    repne scasb
    jne 7f
    xor %edx,%edx
    jmp 8f
7:  cmpl $0,.Lms_eof(%rip)
    je 8f
    cmpq $0,.Lms_input_length(%rip)
    je 8f
    xor %edx,%edx
8:  mov $7,%eax
    lea .Lms_poll(%rip),%rdi
    mov $MCP_PENDING_MAX+3,%esi
    syscall
    cmp $-4,%rax
    je .Lms_loop
    test %rax,%rax
    js .Lms_error
    testw $0x39,.Lms_poll+22(%rip)
    je .Lms_input_read
    mov $0,%eax
    mov .Lms_signal_fd(%rip),%edi
    lea .Lms_signal(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne .Lms_input_read
    cmpl $17,.Lms_signal(%rip)
    je .Lms_input_read
    cmpl $13,.Lms_signal(%rip)
    je .Lms_error
    mov .Lms_signal(%rip),%eax
    add $128,%eax
    mov %eax,.Lms_status(%rip)
    jmp .Lms_cleanup
.Lms_input_read:
    testw $0x39,.Lms_poll+6(%rip)
    je .Lms_children
    mov .Lms_input_length(%rip),%r12
    cmp $JSON_LIMIT,%r12
    jb 1f
    # A line larger than the admitted frame bound is rejected once, then
    # drained through its next newline without allocating attacker-sized data.
    movl $1,.Lms_discard(%rip)
    movq $0,.Lms_input_length(%rip)
    xor %r12d,%r12d
    call mcp_id_null
    mov $-32700,%edi
    lea .Lms_size_text(%rip),%rsi
    call mcp_error
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call .Lms_append
1:  xor %eax,%eax
    xor %edi,%edi
    lea .Lms_input(%rip),%rsi
    add %r12,%rsi
    mov $JSON_LIMIT,%edx
    sub %r12,%rdx
    syscall
    test %rax,%rax
    jg 2f
    cmp $-11,%rax
    je .Lms_children
    cmp $-4,%rax
    je .Lms_children
    test %rax,%rax
    js .Lms_error
    movl $1,.Lms_eof(%rip)
    movl $0,.Lms_discard(%rip)
    lea .Lms_pending(%rip),%rbx
    mov $MCP_PENDING_MAX,%r12d
11: cmpl $0,MP_PID(%rbx)
    je 12f
    cmpl $0,MP_WAIT(%rbx)
    je 12f
    mov %rbx,%rdi
    call .Lms_cancel_one
12: add $MP_SIZE,%rbx
    dec %r12d
    jnz 11b
    jmp .Lms_children
2:  add %r12,%rax
    mov %rax,.Lms_input_length(%rip)
    cmpl $0,.Lms_discard(%rip)
    je .Lms_children
    mov %rax,%rcx
    lea .Lms_input(%rip),%rdi
    mov $10,%al
    repne scasb
    jne 3f
    movl $0,.Lms_discard(%rip)
    mov %rdi,%rsi
    lea .Lms_input(%rip),%rdi
    mov %rcx,.Lms_input_length(%rip)
    rep movsb
    jmp .Lms_children
3:  movq $0,.Lms_input_length(%rip)
.Lms_children:
    lea .Lms_pending(%rip),%rbx
    xor %r12d,%r12d
.Lms_child_scan:
    cmpl $0,MP_PID(%rbx)
    je .Lms_child_next
    cmpl $0,MP_EOF(%rbx)
    jne .Lms_child_complete
    lea .Lms_poll(%rip),%rax
    testw $0x39,30(%rax,%r12,8)
    je .Lms_child_next
    xor %eax,%eax
    mov MP_FD(%rbx),%edi
    mov MP_BUFFER(%rbx),%rsi
    add MP_LENGTH(%rbx),%rsi
    mov $MP_CAPACITY,%edx
    sub MP_LENGTH(%rbx),%rdx
    cmp $65536,%rdx
    jbe 1f
    mov $65536,%edx
1:  test %rdx,%rdx
    jz .Lms_error
    syscall
    test %rax,%rax
    jg 2f
    cmp $-11,%rax
    je .Lms_child_next
    cmp $-4,%rax
    je .Lms_child_next
    test %rax,%rax
    js .Lms_error
    movl $1,MP_EOF(%rbx)
    jmp .Lms_child_complete
2:  add %rax,MP_LENGTH(%rbx)
    jmp .Lms_child_next
.Lms_child_complete:
    cmpq $MP_CAPACITY,.Lms_out_length(%rip)
    jae .Lms_child_next
    mov MP_LENGTH(%rbx),%rsi
    test %rsi,%rsi
    jz .Lms_child_failed
    mov MP_BUFFER(%rbx),%rdi
    call .Lms_append
    test %eax,%eax
    js .Lms_error
    mov %rbx,%rdi
    call .Lms_free_one
    jmp .Lms_child_next
.Lms_child_failed:
    # Children only exit after a complete result or fatal transport failure.
    # An incomplete response cannot be forwarded as a valid JSON document.
    movl $1,.Lms_status(%rip)
    jmp .Lms_cleanup
.Lms_child_next:
    add $MP_SIZE,%rbx
    inc %r12d
    cmp $MCP_PENDING_MAX,%r12d
    jb .Lms_child_scan
    jmp .Lms_loop
.Lms_child:
    mov 4(%rsp),%r12d
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    mov $157,%eax
    mov $1,%edi
    mov $15,%esi
    syscall
    mov $14,%eax
    mov $2,%edi
    lea .Lms_zero_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    # Preserve only the response pipe, stdio (for broker launch) and immutable
    # arguments; none of the parent's other pending pipes may keep EOF open.
    lea .Lms_pending(%rip),%rbx
    mov $MCP_PENDING_MAX,%r13d
1:  cmpl $0,MP_PID(%rbx)
    je 2f
    mov MP_FD(%rbx),%edi
    mov $3,%eax
    syscall
2:  add $MP_SIZE,%rbx
    dec %r13d
    jnz 1b
    mov .Lms_signal_fd(%rip),%edi
    mov $3,%eax
    syscall
    call mcp_tool_execute
    mov %r12d,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
    xor %edi,%edi
    test %rax,%rax
    setne %dil
    mov $60,%eax
    syscall
    ud2
.Lms_error:
    movl $1,.Lms_status(%rip)
.Lms_cleanup:
    lea .Lms_pending(%rip),%rbx
    mov $MCP_PENDING_MAX,%r12d
1:  cmpl $0,MP_PID(%rbx)
    je 2f
    mov %rbx,%rdi
    call .Lms_cancel_one
2:  add $MP_SIZE,%rbx
    dec %r12d
    jnz 1b
.Lms_done:
    xor %ebx,%ebx
1:  lea .Lms_flags(%rip),%rax
    mov (%rax,%rbx,4),%edx
    test %edx,%edx
    js 2f
    mov $72,%eax
    mov %ebx,%edi
    mov $4,%esi
    syscall
2:  inc %ebx
    cmp $2,%ebx
    jb 1b
    mov .Lms_signal_fd(%rip),%edi
    test %edi,%edi
    js 3f
    mov $3,%eax
    syscall
3:  mov $14,%eax
    mov $2,%edi
    lea .Lms_oldmask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov .Lms_status(%rip),%eax
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Match canonical typed IDs without floating point or fixed integer limits.
.Lms_find_id:
    lea .Lms_pending(%rip),%r8
    mov $MCP_PENDING_MAX,%r9d
1:  cmpl $0,MP_PID(%r8)
    je 2f
    mov mcp_id_key_length(%rip),%ecx
    cmp MP_KEYLEN(%r8),%ecx
    jne 2f
    lea mcp_id_key(%rip),%rsi
    mov MP_KEY(%r8),%rdi
    repe cmpsb
    je 3f
2:  add $MP_SIZE,%r8
    dec %r9d
    jnz 1b
    xor %eax,%eax
    ret
3:  mov %r8,%rax
    ret
.Lms_cancel_one:
    push %rbx
    mov %rdi,%rbx
    mov MP_PID(%rbx),%edi
    mov $15,%esi
    mov $62,%eax
    syscall
    mov %rbx,%rdi
    call .Lms_free_one
    pop %rbx
    ret
.Lms_free_one:
    push %rbx
    mov %rdi,%rbx
1:  mov MP_PID(%rbx),%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    mov $61,%eax
    syscall
    cmp $-4,%rax
    je 1b
    mov MP_FD(%rbx),%edi
    mov $3,%eax
    syscall
    mov MP_BUFFER(%rbx),%rdi
    mov $MP_CAPACITY,%esi
    mov $11,%eax
    syscall
    mov MP_WAIT(%rbx),%eax
    sub %eax,.Lms_waiting(%rip)
    decl .Lms_active(%rip)
    movl $0,MP_PID(%rbx)
    pop %rbx
    ret

# Append exactly one newline-terminated frame, preserving prior queued bytes.
.Lms_append:
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %rsi,%r12
    mov .Lms_out_length(%rip),%rax
    lea 1(%rax,%r12),%rdx
    cmp $MP_OUT_CAPACITY,%rdx
    ja 3f
    cmpq $0,.Lms_out_offset(%rip)
    je 1f
    lea .Lms_output(%rip),%rdi
    mov %rdi,%rsi
    add .Lms_out_offset(%rip),%rsi
    mov %rax,%rcx
    rep movsb
    movq $0,.Lms_out_offset(%rip)
1:  lea .Lms_output(%rip),%rdi
    add %rax,%rdi
    mov %rbx,%rsi
    mov %r12,%rcx
    rep movsb
    movb $10,(%rdi)
    add %r12,%rax
    inc %rax
    mov %rax,.Lms_out_length(%rip)
    xor %eax,%eax
    jmp 4f
3:  mov $-105,%eax
4:  pop %r12
    pop %rbx
    ret
.Lms_flush:
    mov .Lms_out_length(%rip),%rdx
    test %rdx,%rdx
    jz 3f
    lea .Lms_output(%rip),%rsi
    add .Lms_out_offset(%rip),%rsi
    mov $1,%eax
    mov $1,%edi
    syscall
    test %rax,%rax
    jg 1f
    cmp $-11,%rax
    je 3f
    cmp $-4,%rax
    je 3f
    ret
1:  add %rax,.Lms_out_offset(%rip)
    sub %rax,.Lms_out_length(%rip)
    jne 3f
    movq $0,.Lms_out_offset(%rip)
3:  xor %eax,%eax
    ret

.section .rodata
.Lms_mask: .quad (1<<0)|(1<<1)|(1<<12)|(1<<14)|(1<<16)
.Lms_zero_mask: .quad 0
.Lms_parse_text: .asciz "Parse error"
.Lms_size_text: .asciz "JSON frame exceeds the 1 MiB bound"
.Lms_duplicate_text: .asciz "JSON-RPC ID is already pending"
.Lms_busy_text: .asciz "Pending request limit reached"
.section .data
.Lms_flags: .long -1,-1
.section .bss
.balign 16
.Lms_state: .skip 8
.Lms_status: .skip 4
.Lms_signal_fd: .skip 4
.Lms_oldmask: .skip 8
.Lms_active: .skip 4
.Lms_waiting: .skip 4
.Lms_eof: .skip 4
.Lms_discard: .skip 4
.Lms_consumed: .skip 8
.Lms_input_length: .skip 8
.Lms_out_length: .skip 8
.Lms_out_offset: .skip 8
.Lms_poll: .skip (MCP_PENDING_MAX+3)*8
.Lms_pending: .skip MCP_PENDING_MAX*MP_SIZE
.Lms_signal: .skip 128
.Lms_input: .skip JSON_LIMIT+1
.Lms_output: .skip MP_OUT_CAPACITY
.Lms_keys: .skip MCP_PENDING_MAX*MCP_ID_LIMIT
.section .note.GNU-stack,"",@progbits
