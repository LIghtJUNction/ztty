# Immutable launch environment belongs to the worker identity, not the window
# currently displaying it. It survives detach, transfer and executable reload
# in the existing shared registry without additional inherited descriptors.
.include "session.inc"
.section .text
.globl session_environment_store,session_environment_get,session_environment_json
.globl session_environment_bind

# slot, envp -> 0/-E2BIG. Called before publishing the allocated worker slot.
session_environment_store:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rsi,%r12
    xor %r13d,%r13d
    xor %r14d,%r14d
    movl $0,S_ENV_VALID(%rbx)
    movl $0,S_ENV_LEN(%rbx)
    movl $0,S_ENV_COUNT(%rbx)
1:  mov (%r12,%r13,8),%r15
    test %r15,%r15
    je 3f
    cmp $1020,%r13d
    jae 4f
    mov %r15,%rdi
    call str_len
    inc %rax
    lea (%rax,%r14),%rdx
    cmp $SESSION_ENV_CAPACITY,%rdx
    ja 4f
    lea S_ENV(%rbx,%r14),%rdi
    mov %r15,%rsi
    mov %rax,%rcx
    rep movsb
    mov %rdx,%r14
    inc %r13d
    jmp 1b
3:  mov %r14d,S_ENV_LEN(%rbx)
    mov %r13d,S_ENV_COUNT(%rbx)
    movl $1,S_ENV_VALID(%rbx)
    xor %eax,%eax
    jmp 5f
4:  mov $-7,%eax
5:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# slot, envp[1021] -> 0/-EINVAL. Bind pointers to the immutable registry copy.
# Validate the entire record before writing the vector; preserve order and empty
# entries. The caller retains the slot identity for the vector's lifetime.
session_environment_bind:
    cmpl $1,S_ENV_VALID(%rdi)
    jne .Lenv_bind_bad
    mov S_ENV_COUNT(%rdi),%r8d
    cmp $1020,%r8d
    ja .Lenv_bind_bad
    mov S_ENV_LEN(%rdi),%r9d
    cmp $SESSION_ENV_CAPACITY,%r9d
    ja .Lenv_bind_bad
    lea S_ENV(%rdi),%r10
    lea (%r10,%r9),%r11
    mov %rsi,%rdx
    mov %r10,%rdi
    mov %r8d,%r9d
1:  test %r9d,%r9d
    jz 2f
    mov %r11,%rcx
    sub %rdi,%rcx
    je .Lenv_bind_bad
    xor %eax,%eax
    repne scasb
    jne .Lenv_bind_bad
    dec %r9d
    jmp 1b
2:  cmp %r11,%rdi
    jne .Lenv_bind_bad
    mov %r10,%rdi
3:  test %r8d,%r8d
    jz 4f
    mov %rdi,(%rdx)
    add $8,%rdx
    mov %r11,%rcx
    sub %rdi,%rcx
    xor %eax,%eax
    repne scasb
    dec %r8d
    jmp 3b
4:  movq $0,(%rdx)
    xor %eax,%eax
    ret
.Lenv_bind_bad:
    mov $-22,%eax
    ret

# slot,key -> borrowed value pointer/NULL. Caller holds the identity's lock.
session_environment_get:
    cmpl $1,S_ENV_VALID(%rdi)
    je 1f
    mov %rsi,%rdi
    jmp env_get
1:  push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
    mov %rsi,%rdi
    call str_len
    mov %rax,%r13
    lea S_ENV(%rbx),%r8
    mov S_ENV_LEN(%rbx),%edx
    cmp $SESSION_ENV_CAPACITY,%edx
    ja 6f
    lea (%r8,%rdx),%r9
    mov S_ENV_COUNT(%rbx),%r10d
    cmp $1020,%r10d
    ja 6f
2:  test %r10d,%r10d
    je 6f
    mov %r8,%rdi
    mov %r9,%rcx
    sub %r8,%rcx
    je 6f
    xor %eax,%eax
    repne scasb
    jne 6f
    mov %rdi,%r11
    sub %r8,%rdi
    dec %rdi
    cmp %r13,%rdi
    jbe 4f
    cmpb $61,(%r8,%r13)
    jne 4f
    mov %r12,%rsi
    mov %r8,%rdi
    mov %r13,%rcx
    repe cmpsb
    je 5f
4:  mov %r11,%r8
    dec %r10d
    jmp 2b
5:  lea 1(%r8,%r13),%rax
    jmp 7f
6:  xor %eax,%eax
7:  pop %r13
    pop %r12
    pop %rbx
    ret

# Append the original environment field. Actor and transport credentials are
# still taken from the current authenticated frontend by rpc_context(0).
session_environment_json:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    lea .Lenv_field(%rip),%rdi
    call mcp_json_z
    xor %r12d,%r12d
    cmpl $1,S_ENV_VALID(%rbx)
    jne .Lenv_legacy
    mov S_ENV_COUNT(%rbx),%r13d
    cmp $1020,%r13d
    ja .Lenv_bad
    mov S_ENV_LEN(%rbx),%eax
    cmp $SESSION_ENV_CAPACITY,%eax
    ja .Lenv_bad
    lea S_ENV(%rbx),%r14
    lea (%r14,%rax),%r15
1:  cmp %r13d,%r12d
    jae 4f
    mov %r14,%rdi
    mov %r15,%rcx
    sub %r14,%rcx
    je .Lenv_bad
    xor %eax,%eax
    repne scasb
    jne .Lenv_bad
    mov %rdi,%rbx
    test %r12d,%r12d
    je 2f
    mov $44,%edi
    call mcp_json_byte
2:  mov %r14,%rdi
    call mcp_json_quote_z
    mov %rbx,%r14
    inc %r12d
    jmp 1b
4:  cmp %r15,%r14
    jne .Lenv_bad
    jmp .Lenv_end
.Lenv_legacy:
    mov process_env(%rip),%r13
5:  mov (%r13,%r12,8),%r14
    test %r14,%r14
    je .Lenv_end
    cmp $1020,%r12d
    jae .Lenv_bad
    test %r12d,%r12d
    je 6f
    mov $44,%edi
    call mcp_json_byte
6:  mov %r14,%rdi
    call mcp_json_quote_z
    inc %r12d
    jmp 5b
.Lenv_end:
    mov $93,%edi
    call mcp_json_byte
    mov mcp_json_output_error(%rip),%eax
    jmp .Lenv_return
.Lenv_bad:
    mov $-22,%eax
.Lenv_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
.Lenv_field: .asciz ",\"_env\":["
.section .note.GNU-stack,"",@progbits
