.include "session.inc"
.include "mcp-wire/json.inc"
.include "ssh.inc"
.section .text
.global session_ssh_store,session_ssh_info,session_ssh_related,session_ssh_profile_json

session_ssh_store: # slot, parsed create request ->0/-EINVAL
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%rdi
    lea sp_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsp_absent
    cmpl $J_NULL,J_TYPE(%rax)
    je .Lsp_absent
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lsp_bad
    mov %rax,%r12
    lea sp_stage(%rip),%rdi
    mov $SSH_PROFILE_SIZE,%ecx
    xor %eax,%eax
    rep stosb
.macro sp_read key,offset,cap,optional=0
    mov %r12,%rdi
    lea \key(%rip),%rsi
    lea sp_stage+\offset(%rip),%rdx
    mov $\cap,%ecx
    mov $\optional,%r8d
    call sp_string
    test %eax,%eax
    js .Lsp_bad
.endm
    sp_read sp_destination,SSH_DESTINATION,1025
    sp_read sp_session,SSH_SESSION,65
    sp_read sp_remote_bin,SSH_REMOTE_BIN,4097
    sp_read sp_control,SSH_CONTROL_PATH,101
    sp_read sp_identity,SSH_IDENTITY,4097,1
    sp_read sp_config,SSH_CONFIG,4097,1
    mov %r12,%rdi
    lea sp_port(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsp_bad
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsp_bad
    cmp $65535,%rax
    ja .Lsp_bad
    mov %eax,sp_stage+SSH_PORT(%rip)
    mov %r12,%rdi
    lea sp_reconnect(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je 1f
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lsp_bad
    xor $1,%eax
    mov %eax,sp_stage+SSH_FLAGS(%rip)
1:
    cmpb $'/',sp_stage+SSH_CONTROL_PATH(%rip)
    jne .Lsp_bad
    cmpb $'-',sp_stage+SSH_REMOTE_BIN(%rip)
    je .Lsp_bad
    lea sp_stage+SSH_SESSION(%rip),%rdi
    call sp_session_name
    test %eax,%eax
    js .Lsp_bad
    lea sp_stage(%rip),%rdi
    call ssh_profile_prepare
    test %eax,%eax
    js .Lsp_bad
    # Profiles contain canonical destinations, not a second encoded URI/port.
    lea sp_stage+SSH_DESTINATION(%rip),%rdi
    lea ssh_destination(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsp_bad
    lea S_SSH(%rbx),%rdi
    lea sp_stage(%rip),%rsi
    mov $SSH_PROFILE_SIZE,%ecx
    rep movsb
    movl $SSH_PROFILE_SIZE,S_SSH_LEN(%rbx)
    xor %eax,%eax
    jmp .Lsp_store_return
.Lsp_absent:
    movl $0,S_SSH_LEN(%rbx)
    xor %eax,%eax
    jmp .Lsp_store_return
.Lsp_bad:
    mov $-22,%eax
.Lsp_store_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

sp_string: # object,key,output,capacity,optional ->0/-EINVAL
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %rdx,%rbx
    mov %ecx,%r12d
    mov %r8d,%r13d
    call mcp_json_get
    test %rax,%rax
    jz 3f
    cmpl $J_NULL,J_TYPE(%rax)
    je 3f
    cmpl $J_STRING,J_TYPE(%rax)
    jne 4f
    mov J_DATA(%rax),%r14
    mov J_LENGTH(%rax),%eax
    test %eax,%eax
    jz 4f
    cmp %r12d,%eax
    jae 4f
    mov %eax,%r12d
    mov %r14,%rdi
    call ssh_value_validate
    cmp %r12,%rax
    jne 4f
    mov %rbx,%rdi
    mov %r14,%rsi
    lea 1(%r12),%rcx
    rep movsb
    jmp 2f
3:  test %r13d,%r13d
    jz 4f
    movb $0,(%rbx)
2:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

sp_session_name:
    push %rbx
    mov %rdi,%rbx
    cmpb $'-',(%rdi)
    je 2f
    call str_len
    mov %eax,%esi
    mov %rbx,%rdi
    mov $64,%edx
    call session_valid_actor
    test %eax,%eax
    jz 2f
    xor %eax,%eax
    pop %rbx
    ret
2:  mov $-22,%eax
    pop %rbx
    ret

# Append only public remote identity; private identity/config paths stay local.
session_ssh_info:
    push %rbx
    mov %rdi,%rbx
    cmpl $SSH_PROFILE_SIZE,S_SSH_LEN(%rbx)
    jne 1f
    lea sp_remote_prefix(%rip),%rdi
    call mcp_json_z
    lea S_SSH+SSH_DESTINATION(%rbx),%rdi
    call mcp_json_quote_z
    lea sp_session_field(%rip),%rdi
    call mcp_json_z
    lea S_SSH+SSH_SESSION(%rbx),%rdi
    call mcp_json_quote_z
    mov $'}',%edi
    call mcp_json_byte
1:  pop %rbx
    ret

# Prepare an unrelated remote shell on the same SSH connection. A one-shot
# command/observe/takeover from the original launch is intentionally not replayed.
session_ssh_related: # slot,new session name ->argv pointer or NULL
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
    cmpl $SSH_PROFILE_SIZE,S_SSH_LEN(%rbx)
    jne 4f
    mov %r12,%rdi
    call sp_session_name
    test %eax,%eax
    js 4f
    lea S_SSH(%rbx),%rdi
    call ssh_profile_prepare
    test %eax,%eax
    js 4f
    mov %r12,ssh_session(%rip)
    call ssh_build_native_argv
    movl $1,ssh_profile_active(%rip)
    lea ssh_native_argv(%rip),%rax
    jmp 5f
4:  xor %eax,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

# Append a complete profile for layout save/restore or clone, without parsing
# into the shared JSON arena while another request is still using that arena.
session_ssh_profile_json:
    push %rbx
    mov %rdi,%rbx
    cmpl $SSH_PROFILE_SIZE,S_SSH_LEN(%rbx)
    jne 1f
    lea S_SSH(%rbx),%rdi
    call ssh_profile_prepare
    test %eax,%eax
    js 1f
    movl $1,ssh_profile_active(%rip)
    call session_ssh_json
1:  pop %rbx
    ret

.section .rodata
sp_key: .asciz "_ssh"
sp_destination: .asciz "destination"
sp_session: .asciz "session"
sp_remote_bin: .asciz "remote_bin"
sp_control: .asciz "control_path"
sp_identity: .asciz "identity"
sp_config: .asciz "ssh_config"
sp_reconnect: .asciz "reconnect"
sp_port: .asciz "port"
sp_remote_prefix: .asciz ",\"remote\":{\"destination\":"
sp_session_field: .asciz ",\"session\":"
.section .bss
.balign 16
sp_stage: .skip SSH_PROFILE_SIZE
.section .note.GNU-stack,"",@progbits
