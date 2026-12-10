.include "session.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_address_init,session_connect,session_connect_start,session_exchange
.globl session_send_all,session_read_line,session_lock,session_unlock,session_request
.globl session_address,session_address_length,session_address_family,session_token
.globl session_registry,session_registry_fd,session_listener,session_reply_buffer
.globl session_decimal,session_copy_z,session_sleep_ms

# Narrow test transport permits real cloud tests when AF_UNIX is unavailable.
# It is loopback-only and requires a caller-supplied >=32-byte bearer secret.
# The production default remains the same-user abstract Unix broker.
session_address_init:
    cmpw $0,session_address_family(%rip)
    jne .Lsa_good
    push %rbx
    push %r12
    lea .Lsa_tcp_env(%rip),%rdi
    call env_get
    test %rax,%rax
    je .Lsa_unix
    mov %rax,%rdi
    call parse_uint
    test %rax,%rax
    jle .Lsa_bad
    cmp $65535,%rax
    ja .Lsa_bad
    cmpb $0,(%rdx)
    jne .Lsa_bad
    mov %eax,%ebx
    lea .Lsa_token_env(%rip),%rdi
    call env_get
    test %rax,%rax
    je .Lsa_bad
    mov %rax,%r12
    mov %rax,%rdi
    call str_len
    cmp $32,%rax
    jb .Lsa_bad
    cmp $128,%rax
    ja .Lsa_bad
    mov %r12,session_token(%rip)
    movw $2,session_address_family(%rip)
    movw $2,session_address(%rip)
    mov %ebx,%eax
    xchg %al,%ah
    mov %ax,session_address+2(%rip)
    movl $0x0100007f,session_address+4(%rip)
    movl $16,session_address_length(%rip)
    jmp .Lsa_done
.Lsa_unix:
    lea .Lsa_socket_env(%rip),%rdi
    call env_get
    test %rax,%rax
    jne 1f
    mov $102,%eax
    syscall
    mov %eax,%edi
    lea .Lsa_default+10(%rip),%rsi
    call session_decimal
    cmpl $0,session_view_is_mux(%rip)
    je 0f
    lea .Lsa_default+10(%rip),%rdi
    add %rax,%rdi
    lea .Lsa_mux_suffix(%rip),%rsi
    mov $8,%ecx
    rep movsb
0:
    lea .Lsa_default(%rip),%rax
1:  mov %rax,%r12
    mov %rax,%rdi
    call str_len
    cmp $2,%rax
    jb .Lsa_bad
    cmp $107,%rax
    ja .Lsa_bad
    cmpb $64,(%r12)
    jne .Lsa_bad
    mov %eax,%ebx
    lea session_address+3(%rip),%rdi
    lea 1(%r12),%rsi
    lea -1(%rax),%rcx
    rep movsb
    lea 2(%rbx),%eax
    mov %eax,session_address_length(%rip)
    movw $1,session_address(%rip)
    movw $1,session_address_family(%rip)
.Lsa_done:
    xor %eax,%eax
    pop %r12
    pop %rbx
    ret
.Lsa_bad:
    mov $-22,%rax
    pop %r12
    pop %rbx
    ret
.Lsa_good:
    xor %eax,%eax
    ret

# rdi value, rsi output (>=21 bytes); returns length and writes a terminating0.
session_decimal:
    sub $40,%rsp
    mov %rsi,%r9
    lea 32(%rsp),%rsi
    mov %rdi,%rax
    mov $10,%r8d
    xor %ecx,%ecx
1:  xor %edx,%edx
    div %r8
    add $48,%edx
    dec %rsi
    mov %dl,(%rsi)
    inc %ecx
    test %rax,%rax
    jnz 1b
    mov %ecx,%eax
    mov %r9,%rdi
    rep movsb
    movb $0,(%rdi)
    add $40,%rsp
    ret
session_copy_z:
    xor %eax,%eax
1:  cmp %rdx,%rax
    jae 3f
    mov (%rsi,%rax),%cl
    mov %cl,(%rdi,%rax)
    test %cl,%cl
    jz 2f
    inc %rax
    jmp 1b
2:  ret
3:  mov $-22,%rax
    ret
session_sleep_ms:
    mov %edi,%edx
    xor %edi,%edi
    xor %esi,%esi
    mov $7,%eax
    syscall
    ret

session_connect:
    push %rbx
    call session_address_init
    test %rax,%rax
    js 8f
    mov $41,%eax
    movzwl session_address_family(%rip),%edi
    mov $0x80001,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js 8f
    mov %eax,%ebx
    mov $42,%eax
    mov %ebx,%edi
    lea session_address(%rip),%rsi
    mov session_address_length(%rip),%edx
    syscall
    test %rax,%rax
    js 6f
    cmpw $1,session_address_family(%rip)
    jne 3f
    movl $12,.Lsa_credlen(%rip)
    mov $55,%eax
    mov %ebx,%edi
    mov $1,%esi
    mov $17,%edx
    lea .Lsa_cred(%rip),%r10
    lea .Lsa_credlen(%rip),%r8
    syscall
    test %rax,%rax
    js 6f
    mov $102,%eax
    syscall
    cmp .Lsa_cred+4(%rip),%eax
    jne 5f
3:  mov %ebx,%edi
    call .Lsa_timeouts
    mov %ebx,%eax
8:  pop %rbx
    ret
5:  mov $-13,%rax
6:  push %rax
    mov $3,%eax
    mov %ebx,%edi
    syscall
    pop %rax
    jmp 8b
.Lsa_timeouts:
    push %rbx
    mov %edi,%ebx
    mov $54,%eax
    mov $1,%esi
    mov $20,%edx
    lea .Lsa_timeout(%rip),%r10
    mov $16,%r8d
    syscall
    mov $54,%eax
    mov %ebx,%edi
    mov $1,%esi
    mov $21,%edx
    lea .Lsa_timeout(%rip),%r10
    mov $16,%r8d
    syscall
    pop %rbx
    ret
.globl session_socket_timeouts
.set session_socket_timeouts,.Lsa_timeouts

session_connect_start:
    push %rbx
    call session_connect
    test %rax,%rax
    jns 4f
    cmp $-111,%rax
    je 1f
    cmp $-2,%rax
    jne 4f
1:  call session_start_server
    test %rax,%rax
    js 4f
    mov $100,%ebx
2:  call session_connect
    test %rax,%rax
    jns 4f
    push %rax
    mov $20,%edi
    call session_sleep_ms
    pop %rax
    dec %ebx
    jne 2b
4:  pop %rbx
    ret

# fd,bytes,len ->0 or negativeerrno. Socket writes never generate SIGPIPE.
session_send_all:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rsi,%r12
    mov %rdx,%r13
1:  test %r13,%r13
    jz 3f
    mov $44,%eax
    mov %ebx,%edi
    mov %r12,%rsi
    mov %r13,%rdx
    mov $0x4000,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jne 4f
    mov $-32,%rax
    jmp 4f
2:  add %rax,%r12
    sub %rax,%r13
    jmp 1b
3:  xor %eax,%eax
4:  pop %r13
    pop %r12
    pop %rbx
    ret

# fd,buffer,capacity: one newline-framed JSON document, EOF may terminate it.
session_read_line:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %edi,%ebx
    mov %rsi,%r12
    mov %rdx,%r13
    xor %r14d,%r14d
1:  cmp %r13,%r14
    jae 6f
    xor %eax,%eax
    mov %ebx,%edi
    lea (%r12,%r14),%rsi
    mov %r13,%rdx
    sub %r14,%rdx
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    js 5f
    mov %r14,%rax
    jmp 5f
2:  lea (%r14,%rax),%rcx
3:  cmp %rcx,%r14
    jae 1b
    cmpb $10,(%r12,%r14)
    je 4f
    inc %r14
    jmp 3b
4:  mov %r14,%rax
5:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
6:  mov $-90,%rax
    jmp 5b

# Request JSON pointer/length -> parsed response envelope or0; error inrdx.
session_exchange:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    call session_connect_start
    test %rax,%rax
    js 5f
    mov %eax,%ebx
    mov %ebx,%edi
    mov %r12,%rsi
    mov %r13,%rdx
    call session_send_all
    test %rax,%rax
    js 4f
    mov %ebx,%edi
    lea .Lsa_lf(%rip),%rsi
    mov $1,%edx
    call session_send_all
    test %rax,%rax
    js 4f
    mov %ebx,%edi
    lea session_reply_buffer(%rip),%rsi
    mov $JSON_LIMIT,%edx
    call session_read_line
4:  mov %rax,%r12
    mov $3,%eax
    mov %ebx,%edi
    syscall
    mov %r12,%rax
    test %rax,%rax
    jle 5f
    lea session_reply_buffer(%rip),%rdi
    mov %rax,%rsi
    call mcp_json_parse
    mov $-71,%rdx
    test %rax,%rax
    jz 6f
    xor %edx,%edx
    jmp 6f
5:  mov %rax,%rdx
    xor %eax,%eax
6:  pop %r13
    pop %r12
    pop %rbx
    ret

# Shared mutex stores its owner's PID, allowing recovery if a client exits.
session_lock:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov $39,%eax
    syscall
    mov %eax,%r12d
    call monotonic_ms
    lea 5000(%rax),%r13
1:  xor %eax,%eax
    lock cmpxchgl %r12d,(%rbx)
    je 5f
    mov %eax,%edi
    xor %esi,%esi
    mov $62,%eax
    syscall
    cmp $-3,%rax
    jne 2f
    mov %edi,%eax
    xor %edx,%edx
    lock cmpxchgl %edx,(%rbx)
    jmp 1b
2:  mov (%rbx),%edx
    mov %rbx,%rdi
    xor %esi,%esi
    lea .Lsa_shortwait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb 1b
    mov $-110,%eax
    jmp 6f
5:  xor %eax,%eax
6:  pop %r13
    pop %r12
    pop %rbx
    ret
session_unlock:
    xor %eax,%eax
    xchg %eax,(%rdi)
    jmp session_wake

# With S_LOCK held: slot,command -> status. SIGUSR1 wakes the worker's signalfd.
session_request:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov S_DONE(%rbx),%r12d
    mov %esi,S_CMD(%rbx)
    mov $62,%eax
    mov S_WORKER(%rbx),%edi
    mov $10,%esi
    syscall
    test %rax,%rax
    js 5f
    call monotonic_ms
    lea 5000(%rax),%r13
1:  cmp S_DONE(%rbx),%r12d
    jne 4f
    lea S_DONE(%rbx),%rdi
    xor %esi,%esi
    mov %r12d,%edx
    lea .Lsa_shortwait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb 1b
    mov $-110,%eax
    jmp 5f
4:  mov S_STATUS(%rbx),%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

# Only after every parsed response borrower has copied its values.  Numeric JSON
# nodes may still reference this input until then.  Keep both partial boundary
# pages: they can share storage with state owned by another module.
.globl session_reply_discard_scratch
session_reply_discard_scratch:
    lea session_reply_buffer+4095(%rip),%rdi
    and $-4096,%rdi
    lea session_reply_buffer+JSON_LIMIT(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx                         # MADV_DONTNEED; private zero-fill pages.
    mov $28,%eax
    syscall
1:  xor %eax,%eax                       # Advice is best effort and repeatable.
    ret

.section .rodata
.Lsa_socket_env: .asciz "ZTTY_SOCKET"
.Lsa_tcp_env: .asciz "ZTTY_SESSION_TCP"
.Lsa_token_env: .asciz "ZTTY_SESSION_TOKEN"
.Lsa_timeout: .quad 35,0
.Lsa_shortwait: .quad 0,100000000
.Lsa_lf: .byte 10
.Lsa_mux_suffix: .asciz "-mux-v1"
.section .data
.Lsa_default: .ascii "@ztty-asm-"
    .zero 24
session_registry_fd: .long -1
session_listener: .long -1
.section .bss
.balign 16
    .skip 152 # Complete state span lives in .bss.hot_extra.
session_reply_buffer: .skip JSON_LIMIT
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_session_io_begin:
session_registry: .skip 8
session_token: .skip 8
session_address_family: .skip 2
.balign 4
session_address_length: .skip 4
session_address: .skip 112
.Lsa_cred: .skip 12
.Lsa_credlen: .skip 4
.Lhot_extra_session_io_end:
