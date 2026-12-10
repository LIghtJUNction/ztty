.include "mcp.inc"
.include "mcp_http.inc"
.section .text
.globl mcp_http,mcp_http_registry,mcp_http_authorities,mcp_http_authority_count
.globl mcp_http_origin,mcp_http_handler_index,mcp_http_pending_clear
.macro hs label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

mcp_http:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    movl $-1,.Lhs_listener(%rip)
    movl $-1,.Lhs_signal_fd(%rip)
    mov mcp_http_host(%rip),%rsi
    lea .Lhs_host(%rip),%rdi
    mov $256,%edx
    call session_copy_z
    test %eax,%eax
    js .Lhs_bad
    lea .Lhs_host(%rip),%r12
    cmpb $91,(%r12)
    jne 1f
    mov %r12,%rdi
    call str_len
    cmp $3,%rax
    jb .Lhs_bad
    cmpb $93,-1(%r12,%rax)
    jne .Lhs_bad
    movb $0,-1(%r12,%rax)
    inc %r12
1:  mov %r12,.Lhs_normal_host(%rip)
    mov %r12,%rdi
    lea .Lhs_localhost(%rip),%rsi
    call mcp_http_case_equal
    test %eax,%eax
    je 2f
    lea .Lhs_ipv4_loop(%rip),%r12
2:  mov %r12,%rdi
3:  movzbl (%rdi),%eax
    test %eax,%eax
    je .Lhs_ipv4
    cmp $58,%eax
    je .Lhs_ipv6
    inc %rdi
    jmp 3b
.Lhs_ipv4:
    mov %r12,%rdi
    lea .Lhs_address+4(%rip),%rsi
    call .Lhs_parse_ipv4
    test %eax,%eax
    js .Lhs_bad
    movl $2,.Lhs_family(%rip)
    movw $2,.Lhs_address(%rip)
    movl $16,.Lhs_address_length(%rip)
    cmpb $127,.Lhs_address+4(%rip)
    sete %al
    movzbl %al,%eax
    mov %eax,.Lhs_local(%rip)
    jmp .Lhs_auth_bind
.Lhs_ipv6:
    mov %r12,%rdi
    lea .Lhs_address+8(%rip),%rsi
    call .Lhs_parse_ipv6
    test %eax,%eax
    js .Lhs_bad
    movl $10,.Lhs_family(%rip)
    movw $10,.Lhs_address(%rip)
    movl $28,.Lhs_address_length(%rip)
    xor %eax,%eax
    cmpq $0,.Lhs_address+8(%rip)
    jne 1f
    # Last IPv6 byte is at offset23, so compare halves without a 64bit immediate.
    mov .Lhs_address+16(%rip),%rdx
    movabs $0x0100000000000000,%rcx
    cmp %rcx,%rdx
    sete %al
1:  mov %eax,.Lhs_local(%rip)
.Lhs_auth_bind:
    cmpl $0,.Lhs_local(%rip)
    jne 1f
    cmpq $0,mcp_http_token(%rip)
    jne 1f
    cmpq $0,mcp_http_observer_token(%rip)
    je .Lhs_require_token
1:  mov mcp_http_port(%rip),%eax
    rol $8,%ax
    mov %ax,.Lhs_address+2(%rip)
    mov $41,%eax
    mov .Lhs_family(%rip),%edi
    mov $0x80801,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lhs_bad
    mov %eax,.Lhs_listener(%rip)
    mov %eax,%edi
    mov $54,%eax
    mov $1,%esi
    mov $2,%edx
    lea .Lhs_one(%rip),%r10
    mov $4,%r8d
    syscall
    cmpl $10,.Lhs_family(%rip)
    jne 2f
    mov $54,%eax
    mov .Lhs_listener(%rip),%edi
    mov $41,%esi
    mov $26,%edx
    lea .Lhs_one(%rip),%r10
    mov $4,%r8d
    syscall
2:  mov $49,%eax
    mov .Lhs_listener(%rip),%edi
    lea .Lhs_address(%rip),%rsi
    mov .Lhs_address_length(%rip),%edx
    syscall
    test %rax,%rax
    js .Lhs_bad
    mov $50,%eax
    mov .Lhs_listener(%rip),%edi
    mov $128,%esi
    syscall
    test %rax,%rax
    js .Lhs_bad
    mov $51,%eax
    mov .Lhs_listener(%rip),%edi
    lea .Lhs_address(%rip),%rsi
    lea .Lhs_address_length(%rip),%rdx
    syscall
    test %rax,%rax
    js .Lhs_bad
    movzwl .Lhs_address+2(%rip),%eax
    rol $8,%ax
    mov %eax,mcp_http_port(%rip)
    call .Lhs_make_names
    test %eax,%eax
    js .Lhs_bad
    mov $9,%eax
    xor %edi,%edi
    mov $HR_SIZE,%esi
    mov $3,%edx
    mov $0x21,%r10d
    mov $-1,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js .Lhs_bad
    mov %rax,mcp_http_registry(%rip)
    movq $1,HR_GENERATION(%rax)
    mov $14,%eax
    xor %edi,%edi
    lea .Lhs_mask(%rip),%rsi
    lea .Lhs_oldmask(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js .Lhs_bad
    movl $1,.Lhs_masked(%rip)
    mov $289,%eax
    mov $-1,%edi
    lea .Lhs_mask(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    test %rax,%rax
    js .Lhs_bad
    mov %eax,.Lhs_signal_fd(%rip)
    call mcp_json_begin
    hs .Lhs_listening
    lea .Lhs_authority(%rip),%rdi
    call mcp_json_z
    hs .Lhs_endpoint_line
    mov $2,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
.Lhs_loop:
    call .Lhs_reap
    mov .Lhs_listener(%rip),%eax
    mov %eax,.Lhs_poll(%rip)
    movl $1,.Lhs_poll+4(%rip)
    mov .Lhs_signal_fd(%rip),%eax
    mov %eax,.Lhs_poll+8(%rip)
    movl $1,.Lhs_poll+12(%rip)
    mov $7,%eax
    lea .Lhs_poll(%rip),%rdi
    mov $2,%esi
    mov $-1,%edx
    syscall
    cmp $-4,%rax
    je .Lhs_loop
    test %rax,%rax
    js .Lhs_bad
    testw $0x39,.Lhs_poll+14(%rip)
    je .Lhs_accept
    mov $0,%eax
    mov .Lhs_signal_fd(%rip),%edi
    lea .Lhs_signal(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne .Lhs_loop
    cmpl $17,.Lhs_signal(%rip)
    je .Lhs_loop
    mov .Lhs_signal(%rip),%eax
    add $128,%eax
    mov %eax,.Lhs_status(%rip)
    jmp .Lhs_cleanup
.Lhs_accept:
    testw $1,.Lhs_poll+6(%rip)
    je .Lhs_loop
    mov $288,%eax
    mov .Lhs_listener(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    mov $0x80000,%r10d
    syscall
    test %rax,%rax
    js .Lhs_loop
    mov %eax,%r12d
    xor %r13d,%r13d
    lea .Lhs_children(%rip),%r14
1:  cmpl $0,(%r14,%r13,4)
    je 2f
    inc %r13d
    cmp $HTTP_CLIENTS,%r13d
    jb 1b
    mov %r12d,mcp_http_fd(%rip)
    mov $503,%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %ecx,%ecx
    call mcp_http_send_response
    jmp 4f
2:  mov $57,%eax
    syscall
    test %rax,%rax
    js 4f
    jz .Lhs_child
    mov %eax,(%r14,%r13,4)
4:  mov %r12d,%edi
    mov $3,%eax
    syscall
    jmp .Lhs_loop
.Lhs_child:
    mov %r13d,mcp_http_handler_index(%rip)
    mov .Lhs_listener(%rip),%edi
    mov $3,%eax
    syscall
    mov .Lhs_signal_fd(%rip),%edi
    mov $3,%eax
    syscall
    mov $14,%eax
    mov $2,%edi
    lea .Lhs_zero(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $157,%eax
    mov $1,%edi
    mov $15,%esi
    syscall
    mov %r12d,%edi
    call mcp_http_request
    mov mcp_http_registry(%rip),%rdi
    call session_lock
    mov mcp_http_handler_index(%rip),%edi
    call mcp_http_pending_clear
    mov mcp_http_registry(%rip),%rdi
    call session_unlock
    xor %edi,%edi
    mov $60,%eax
    syscall
    ud2
.Lhs_require_token:
    lea .Lhs_token_error(%rip),%rsi
    mov $.Lhs_token_error_end-.Lhs_token_error,%edx
    jmp .Lhs_report
.Lhs_bad:
    lea .Lhs_bind_error(%rip),%rsi
    mov $.Lhs_bind_error_end-.Lhs_bind_error,%edx
.Lhs_report:
    mov $2,%edi
    call write_all
    movl $2,.Lhs_status(%rip)
.Lhs_cleanup:
    xor %ebx,%ebx
    lea .Lhs_children(%rip),%r12
1:  mov (%r12,%rbx,4),%edi
    test %edi,%edi
    jle 2f
    mov $15,%esi
    mov $62,%eax
    syscall
2:  inc %ebx
    cmp $HTTP_CLIENTS,%ebx
    jb 1b
    xor %ebx,%ebx
3:  mov (%r12,%rbx,4),%edi
    test %edi,%edi
    jle 4f
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    mov $61,%eax
    syscall
    cmp $-4,%rax
    je 3b
4:  inc %ebx
    cmp $HTTP_CLIENTS,%ebx
    jb 3b
    mov .Lhs_listener(%rip),%edi
    test %edi,%edi
    js 5f
    mov $3,%eax
    syscall
5:  mov .Lhs_signal_fd(%rip),%edi
    test %edi,%edi
    js 6f
    mov $3,%eax
    syscall
6:  cmpl $0,.Lhs_masked(%rip)
    je 7f
    mov $14,%eax
    mov $2,%edi
    lea .Lhs_oldmask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
7:  mov mcp_http_registry(%rip),%rdi
    test %rdi,%rdi
    jz 8f
    mov $11,%eax
    mov $HR_SIZE,%esi
    syscall
8:  mov .Lhs_status(%rip),%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lhs_reap:
    push %rbx
    push %r12
1:  mov mcp_http_registry(%rip),%rdi
    call session_lock
    mov $61,%eax
    mov $-1,%edi
    xor %esi,%esi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle 4f
    xor %ebx,%ebx
    lea .Lhs_children(%rip),%r12
2:  cmp (%r12,%rbx,4),%eax
    je 3f
    inc %ebx
    cmp $HTTP_CLIENTS,%ebx
    jb 2b
    jmp 4f
3:  movl $0,(%r12,%rbx,4)
    mov %ebx,%edi
    call mcp_http_pending_clear
    mov mcp_http_registry(%rip),%rdi
    call session_unlock
    jmp 1b
4:  mov mcp_http_registry(%rip),%rdi
    call session_unlock
5:  pop %r12
    pop %rbx
    ret

# Caller holds registry mutex. Clear quota before cancelling its process.
mcp_http_pending_clear:
    mov mcp_http_registry(%rip),%r8
    mov %edi,%eax
    shl $6,%rax
    lea HR_PENDING(%r8,%rax),%r9
    cmpl $0,HP_PID(%r9)
    je 1f
    mov HP_WAIT(%r9),%eax
    sub %eax,HR_WAITING(%r8)
    movl $0,HP_PID(%r9)
    movl $0,HP_WAIT(%r9)
    test %eax,%eax
    je 1f
    lea HR_WAITING(%r8),%rdi
    jmp session_wake
1:  ret

.Lhs_make_names:
    call mcp_json_begin
    cmpl $10,.Lhs_family(%rip)
    jne 1f
    mov $91,%edi
    call mcp_json_byte
1:  mov .Lhs_normal_host(%rip),%rdi
    call mcp_json_z
    cmpl $10,.Lhs_family(%rip)
    jne 2f
    mov $93,%edi
    call mcp_json_byte
2:  mov $58,%edi
    call mcp_json_byte
    mov mcp_http_port(%rip),%edi
    call mcp_json_u64
    mov mcp_json_output_length(%rip),%rcx
    cmp $110,%rcx
    ja 9f
    lea .Lhs_authority(%rip),%rdi
    lea mcp_json_output(%rip),%rsi
    rep movsb
    movb $0,(%rdi)
    lea .Lhs_authority(%rip),%rax
    mov %rax,mcp_http_authorities(%rip)
    movl $1,mcp_http_authority_count(%rip)
    call mcp_json_begin
    hs .Lhs_origin_prefix
    lea .Lhs_authority(%rip),%rdi
    call mcp_json_z
    lea mcp_http_origin(%rip),%rdi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rcx
    rep movsb
    movb $0,(%rdi)
    cmpl $0,.Lhs_local(%rip)
    je 5f
    xor %ebx,%ebx
3:  call mcp_json_begin
    lea .Lhs_aliases(%rip),%rax
    mov (%rax,%rbx,8),%rdi
    call mcp_json_z
    mov mcp_http_port(%rip),%edi
    call mcp_json_u64
    mov %rbx,%rax
    imul $128,%rax,%rax
    lea .Lhs_alias_storage(%rip),%rdi
    add %rax,%rdi
    lea mcp_http_authorities(%rip),%rdx
    mov mcp_http_authority_count(%rip),%ecx
    mov %rdi,(%rdx,%rcx,8)
    incl mcp_http_authority_count(%rip)
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rcx
    rep movsb
    movb $0,(%rdi)
    inc %ebx
    cmp $3,%ebx
    jb 3b
5:  xor %ebx,%ebx
6:  cmp mcp_http_allowed_count(%rip),%ebx
    jae 8f
    lea mcp_http_allowed(%rip),%rsi
    mov (%rsi,%rbx,8),%rax
    lea mcp_http_authorities(%rip),%rdi
    mov mcp_http_authority_count(%rip),%ecx
    mov %rax,(%rdi,%rcx,8)
    incl mcp_http_authority_count(%rip)
    inc %ebx
    jmp 6b
8:  xor %eax,%eax
    ret
9:  mov $-1,%eax
    ret
.Lhs_parse_ipv4:
    xor %r8d,%r8d
1:  xor %eax,%eax
    xor %ecx,%ecx
2:  movzbl (%rdi),%edx
    sub $48,%edx
    cmp $9,%edx
    ja 3f
    imul $10,%eax,%eax
    add %edx,%eax
    cmp $255,%eax
    ja 6f
    inc %ecx
    inc %rdi
    jmp 2b
3:  test %ecx,%ecx
    jz 6f
    mov %al,(%rsi,%r8)
    inc %r8d
    cmp $4,%r8d
    je 5f
    cmpb $46,(%rdi)
    jne 6f
    inc %rdi
    jmp 1b
5:  cmpb $0,(%rdi)
    jne 6f
    xor %eax,%eax
    ret
6:  mov $-1,%eax
    ret
.globl session_parse_ipv6
session_parse_ipv6:
.Lhs_parse_ipv6:
    push %rbx
    mov %rsi,%rbx
    xor %r8d,%r8d
    mov $-1,%r9d
    cmpb $58,(%rdi)
    jne 2f
    cmpb $58,1(%rdi)
    jne 9f
    xor %r9d,%r9d
    add $2,%rdi
1:  cmpb $0,(%rdi)
    je 6f
2:  cmp $8,%r8d
    jae 9f
    xor %eax,%eax
    xor %ecx,%ecx
3:  movzbl (%rdi),%edx
    test %edx,%edx
    jz 4f
    cmp $58,%edx
    je 4f
    sub $48,%edx
    cmp $9,%edx
    jbe 31f
    movzbl (%rdi),%edx
    or $32,%edx
    sub $97,%edx
    cmp $5,%edx
    ja 9f
    add $10,%edx
31: shl $4,%eax
    add %edx,%eax
    inc %ecx
    cmp $4,%ecx
    ja 9f
    inc %rdi
    jmp 3b
4:  test %ecx,%ecx
    jz 9f
    rol $8,%ax
    mov %ax,(%rbx,%r8,2)
    inc %r8d
    cmpb $0,(%rdi)
    je 6f
    inc %rdi
    cmpb $58,(%rdi)
    jne 5f
    cmp $-1,%r9d
    jne 9f
    mov %r8d,%r9d
    inc %rdi
    jmp 1b
5:  cmpb $0,(%rdi)
    je 9f
    jmp 2b
6:  cmp $-1,%r9d
    jne 7f
    cmp $8,%r8d
    jne 9f
    jmp 8f
7:  cmp $8,%r8d
    jae 9f
    mov $8,%ecx
    sub %r8d,%ecx
    mov %r8d,%edx
71: cmp %r9d,%edx
    jbe 72f
    dec %edx
    movzwl (%rbx,%rdx,2),%eax
    lea (%rdx,%rcx),%esi
    mov %ax,(%rbx,%rsi,2)
    jmp 71b
72: movw $0,(%rbx,%rdx,2)
    inc %edx
    dec %ecx
    jnz 72b
8:  xor %eax,%eax
    pop %rbx
    ret
9:  mov $-1,%eax
    pop %rbx
    ret

.section .rodata
.Lhs_one: .long 1
.Lhs_zero: .quad 0
.Lhs_mask: .quad (1<<0)|(1<<1)|(1<<14)|(1<<16)
.Lhs_localhost: .asciz "localhost"
.Lhs_ipv4_loop: .asciz "127.0.0.1"
.Lhs_alias0: .asciz "localhost:"
.Lhs_alias1: .asciz "127.0.0.1:"
.Lhs_alias2: .asciz "[::1]:"
.Lhs_aliases: .quad .Lhs_alias0,.Lhs_alias1,.Lhs_alias2
.Lhs_origin_prefix: .asciz "mcp/http/"
.Lhs_listening: .asciz "ztty MCP listening at http://"
.Lhs_endpoint_line: .asciz "/mcp\n"
.Lhs_token_error: .ascii "Non-loopback HTTP listeners require an operator or observer bearer token.\n"
.Lhs_token_error_end:
.Lhs_bind_error: .ascii "Cannot bind MCP HTTP listener; use a numeric address or localhost.\n"
.Lhs_bind_error_end:
.section .bss
.balign 16
mcp_http_registry: .skip 8
mcp_http_handler_index: .skip 4
mcp_http_authority_count: .skip 4
mcp_http_authorities: .skip 36*8
mcp_http_origin: .skip 128
.Lhs_listener: .skip 4
.Lhs_signal_fd: .skip 4
.Lhs_family: .skip 4
.Lhs_address_length: .skip 4
.Lhs_local: .skip 4
.Lhs_status: .skip 4
.Lhs_masked: .skip 4
.Lhs_address: .skip 32
.Lhs_oldmask: .skip 8
.Lhs_poll: .skip 16
.Lhs_signal: .skip 128
.Lhs_children: .skip HTTP_CLIENTS*4
.Lhs_normal_host: .skip 8
.Lhs_host: .skip 256
.Lhs_authority: .skip 128
.Lhs_alias_storage: .skip 3*128
.section .note.GNU-stack,"",@progbits
