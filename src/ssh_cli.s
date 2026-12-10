# OpenSSH remains the transport and authentication implementation. Every local
# option is an argv element; every remote word is single-quoted explicitly.
.include "mcp-wire/json.inc"
.include "ssh.inc"
.section .text
.globl session_ssh_cli,session_ssh_json
.globl ssh_destination,ssh_session,ssh_profile_active
.globl ssh_value_validate,ssh_build_argv,ssh_argv,ssh_profile_prepare
.globl ssh_build_native_argv,ssh_native_argv,ssh_transport_action,ssh_transport_command
.globl ssh_transport_expected,ssh_transport_retry,ssh_no_reconnect,ssh_exec_path
.set ssh_transport_action,.Lsh_action
.set ssh_transport_command,.Lsh_command
.set ssh_exec_path,.Lsh_exec_path
.set ssh_value_validate,.Lsh_valid_value
.set ssh_build_argv,.Lsh_build
.set ssh_argv,.Lsh_argv
.macro sh_option label,target
    mov %r14,%rdi
    lea \label(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne \target
.endm
.macro sh_arg label
    lea \label(%rip),%rdi
    call .Lsh_arg
.endm
.macro sh_word label
    lea \label(%rip),%rdi
    call .Lsh_word
.endm
session_ssh_cli:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    cmp $258,%r12
    ja .Lsh_bad
    mov $2,%ebx
    xor %r15d,%r15d
.Lsh_validate_args:
    cmp %r12,%rbx
    jae .Lsh_options_begin
    mov (%r13,%rbx,8),%rdi
    call .Lsh_valid_value
    test %rax,%rax
    js .Lsh_bad
    add %rax,%r15
    cmp $65536,%r15
    ja .Lsh_bad
    inc %rbx
    jmp .Lsh_validate_args
.Lsh_options_begin:
    lea .Lsh_default_bin(%rip),%rax
    mov %rax,.Lsh_remote_bin(%rip)
    lea .Lsh_default_session(%rip),%rax
    mov %rax,ssh_session(%rip)
    mov $2,%ebx
.Lsh_options:
    cmp %r12,%rbx
    jae .Lsh_validate
    mov (%r13,%rbx,8),%r14
    sh_option .Lsh_help,.Lsh_usage
    sh_option .Lsh_help_short,.Lsh_usage
    sh_option .Lsh_separator,.Lsh_command_start
    sh_option .Lsh_port_opt,.Lsh_set_port
    sh_option .Lsh_port_long,.Lsh_set_port
    sh_option .Lsh_identity_opt,.Lsh_set_identity
    sh_option .Lsh_identity_long,.Lsh_set_identity
    sh_option .Lsh_config_opt,.Lsh_set_config
    sh_option .Lsh_config_long,.Lsh_set_config
    sh_option .Lsh_bin_opt,.Lsh_set_bin
    sh_option .Lsh_list_opt,.Lsh_set_list
    sh_option .Lsh_close_opt,.Lsh_set_close
    sh_option .Lsh_observe_opt,.Lsh_set_observe
    sh_option .Lsh_takeover_opt,.Lsh_set_takeover
    sh_option .Lsh_terminal_opt,.Lsh_set_terminal
    sh_option .Lsh_no_reconnect_opt,.Lsh_set_no_reconnect
    sh_option .Lsh_reconnect_opt,.Lsh_set_reconnect
    sh_option .Lsh_tab_opt,.Lsh_set_tab
    sh_option .Lsh_right_opt,.Lsh_set_right
    sh_option .Lsh_down_opt,.Lsh_set_down
    cmpb $'-',(%r14)
    je .Lsh_bad
    cmpq $0,.Lsh_endpoint(%rip)
    jne 1f
    mov %r14,.Lsh_endpoint(%rip)
    jmp .Lsh_next
1:  cmpl $0,.Lsh_explicit_session(%rip)
    jne .Lsh_bad
    movl $1,.Lsh_explicit_session(%rip)
    mov %r14,ssh_session(%rip)
.Lsh_next:
    inc %rbx
    jmp .Lsh_options
.Lsh_set_port:
    cmpl $0,.Lsh_port(%rip)
    jne .Lsh_bad
    call .Lsh_next_value
    test %rax,%rax
    je .Lsh_bad
    mov %rax,%rdi
    call parse_uint
    test %rax,%rax
    jle .Lsh_bad
    cmp $65535,%rax
    ja .Lsh_bad
    cmpb $0,(%rdx)
    jne .Lsh_bad
    mov %eax,.Lsh_port(%rip)
    jmp .Lsh_next
.Lsh_set_identity:
    cmpq $0,.Lsh_identity(%rip)
    jne .Lsh_bad
    call .Lsh_next_value
    test %rax,%rax
    je .Lsh_bad
    mov %rax,.Lsh_identity(%rip)
    jmp .Lsh_next
.Lsh_set_config:
    cmpq $0,.Lsh_config(%rip)
    jne .Lsh_bad
    call .Lsh_next_value
    test %rax,%rax
    je .Lsh_bad
    mov %rax,.Lsh_config(%rip)
    jmp .Lsh_next
.Lsh_set_bin:
    cmpl $0,.Lsh_explicit_bin(%rip)
    jne .Lsh_bad
    call .Lsh_next_value
    test %rax,%rax
    je .Lsh_bad
    cmpb $'-',(%rax)
    je .Lsh_bad
    mov %rax,.Lsh_remote_bin(%rip)
    movl $1,.Lsh_explicit_bin(%rip)
    jmp .Lsh_next
.Lsh_set_list:
    mov $1,%eax
    jmp .Lsh_set_action
.Lsh_set_close:
    mov $2,%eax
.Lsh_set_action:
    cmpl $0,.Lsh_action(%rip)
    jne .Lsh_bad
    mov %eax,.Lsh_action(%rip)
    jmp .Lsh_next
.Lsh_set_observe:
    movl $1,.Lsh_observe(%rip)
    jmp .Lsh_next
.Lsh_set_takeover:
    movl $1,.Lsh_takeover(%rip)
    jmp .Lsh_next
.Lsh_set_no_reconnect:
    movl $1,ssh_no_reconnect(%rip)
    jmp .Lsh_next
.Lsh_set_reconnect:
    movl $0,ssh_no_reconnect(%rip)
    jmp .Lsh_next
.Lsh_set_terminal:
    movl $1,.Lsh_terminal(%rip)
    jmp .Lsh_next
.Lsh_set_tab:
    mov $1,%r15d
    jmp .Lsh_layout
.Lsh_set_right:
    mov $2,%r15d
    jmp .Lsh_layout
.Lsh_set_down:
    mov $3,%r15d
.Lsh_layout:
    cmpq $0,session_target(%rip)
    jne .Lsh_bad
    call .Lsh_next_value
    test %rax,%rax
    je .Lsh_bad
    mov %rax,session_target(%rip)
    mov %r15d,session_layout(%rip)
    jmp .Lsh_next
.Lsh_command_start:
    cmpq $0,.Lsh_endpoint(%rip)
    je .Lsh_bad
    inc %rbx
    cmp %r12,%rbx
    jae .Lsh_bad
    mov (%r13,%rbx,8),%rax
    cmpb $0,(%rax)
    je .Lsh_bad
    lea (%r13,%rbx,8),%rax
    mov %rax,.Lsh_command(%rip)
.Lsh_validate:
    cmpq $0,.Lsh_endpoint(%rip)
    je .Lsh_bad
    mov .Lsh_observe(%rip),%eax
    and .Lsh_takeover(%rip),%eax
    jnz .Lsh_bad
    cmpl $0,.Lsh_observe(%rip)
    je 1f
    cmpq $0,.Lsh_command(%rip)
    jne .Lsh_bad
1:  cmpl $0,.Lsh_terminal(%rip)
    je 2f
    cmpq $0,session_target(%rip)
    jne .Lsh_bad
2:  cmpl $0,.Lsh_action(%rip)
    je 3f
    mov .Lsh_observe(%rip),%eax
    or .Lsh_takeover(%rip),%eax
    or .Lsh_terminal(%rip),%eax
    jnz .Lsh_bad
    cmpq $0,session_target(%rip)
    jne .Lsh_bad
    cmpq $0,.Lsh_command(%rip)
    jne .Lsh_bad
    cmpl $1,.Lsh_action(%rip)
    jne 3f
    cmpl $0,.Lsh_explicit_session(%rip)
    jne .Lsh_bad
3:  mov ssh_session(%rip),%rdi
    cmpb $'-',(%rdi)
    je .Lsh_bad
    call str_len
    mov %eax,%esi
    mov ssh_session(%rip),%rdi
    mov $64,%edx
    call session_valid_actor
    test %eax,%eax
    je .Lsh_bad
    call .Lsh_destination
    test %eax,%eax
    js .Lsh_bad
    call .Lsh_control_path
    test %eax,%eax
    js .Lsh_control_error
    call .Lsh_build
    test %eax,%eax
    js .Lsh_bad
    cmpl $0,.Lsh_action(%rip)
    jne .Lsh_exec
    cmpl $0,.Lsh_terminal(%rip)
    jne .Lsh_supervise
    movl $1,ssh_profile_active(%rip)
    call ssh_build_native_argv
    lea ssh_native_argv(%rip),%rax
    mov %rax,child_argv(%rip)
    mov .Lsh_observe(%rip),%eax
    mov %eax,session_observe(%rip)
    call frontend_prepare
    test %eax,%eax
    js .Lsh_bad
    mov initial_cols(%rip),%edi
    mov initial_rows(%rip),%esi
    call term_init
    test %rax,%rax
    js .Lsh_bad
    call session_launch
    jmp .Lsh_return
.Lsh_supervise:
    call ssh_transport_run
    jmp .Lsh_return
.Lsh_exec:
    call .Lsh_exec_path
    mov $2,%edi
    lea .Lsh_exec_error(%rip),%rsi
    mov $.Lsh_exec_error_end-.Lsh_exec_error,%edx
    call write_all
    mov $127,%eax
    jmp .Lsh_return
.Lsh_control_error:
    lea .Lsh_control_text(%rip),%rsi
    mov $.Lsh_control_end-.Lsh_control_text,%edx
    jmp .Lsh_report
.Lsh_bad:
    lea .Lsh_bad_text(%rip),%rsi
    mov $.Lsh_bad_end-.Lsh_bad_text,%edx
.Lsh_report:
    mov $2,%edi
    call write_all
    mov $2,%eax
    jmp .Lsh_return
.Lsh_usage:
    mov $1,%edi
    lea .Lsh_help_text(%rip),%rsi
    mov $.Lsh_help_end-.Lsh_help_text,%edx
    call write_all
    xor %eax,%eax
.Lsh_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lsh_next_value:
    inc %rbx
    cmp %r12,%rbx
    jae 1f
    mov (%r13,%rbx,8),%rax
    cmpb $0,(%rax)
    je 1f
    ret
1:  xor %eax,%eax
    ret

.Lsh_valid_value:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    call str_len
    cmp $16384,%rax
    ja 4f
    mov %rax,%r12
    mov %rax,%r13
1:  test %r12,%r12
    jz 3f
    mov %rbx,%rdi
    mov %r12,%rsi
    call mcp_json_utf8_decode
    test %ecx,%ecx
    je 4f
    cmp $32,%eax
    jb 4f
    lea -127(%rax),%ecx
    cmp $32,%ecx
    jbe 4f
    add %rdx,%rbx
    sub %rdx,%r12
    jmp 1b
3:  mov %r13,%rax
    jmp 5f
4:  mov $-1,%rax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lsh_destination:
    push %rbx
    push %r12
    push %r13
    mov .Lsh_endpoint(%rip),%rsi
    movl $0,.Lsh_uri(%rip)
    cmpl $0x3a687373,(%rsi)
    jne 1f
    cmpw $0x2f2f,4(%rsi)
    jne 1f
    movl $1,.Lsh_uri(%rip)
    add $6,%rsi
1:  lea ssh_destination(%rip),%rdi
    mov $1025,%edx
    call session_copy_z
    test %rax,%rax
    js .Lsh_dest_bad
    lea ssh_destination(%rip),%rbx
    mov %rbx,%r12
    xor %r13d,%r13d
2:  movzbl (%r12),%eax
    test %eax,%eax
    je 4f
    cmp $'/',%eax
    je .Lsh_dest_bad
    cmp $'@',%eax
    jne 3f
    test %r13,%r13
    jnz .Lsh_dest_bad
    mov %r12,%r13
3:  inc %r12
    jmp 2b
4:  test %r13,%r13
    je 5f
    movb $0,(%r13)
    mov %rbx,%rdi
    call .Lsh_host_word
    movb $'@',(%r13)
    test %eax,%eax
    js .Lsh_dest_bad
    lea 1(%r13),%rbx
5:  cmpb $'[',(%rbx)
    jne .Lsh_unbracketed
    lea 1(%rbx),%r12
    mov %r12,%r13
6:  movzbl (%r13),%eax
    test %eax,%eax
    je .Lsh_dest_bad
    cmp $']',%eax
    je 7f
    inc %r13
    jmp 6b
7:  cmpb $0,1(%r13)
    je 8f
    cmpl $0,.Lsh_uri(%rip)
    je .Lsh_dest_bad
    cmpb $':',1(%r13)
    jne .Lsh_dest_bad
    lea 2(%r13),%rdi
    call .Lsh_uri_port
    test %eax,%eax
    js .Lsh_dest_bad
8:  movb $0,(%r13)
    mov %r12,%rdi
    lea .Lsh_ip(%rip),%rsi
    call session_parse_ipv6
    test %eax,%eax
    js .Lsh_dest_bad
    mov %rbx,%rdi
    mov %r12,%rsi
    mov %r13,%rcx
    sub %r12,%rcx
    inc %rcx
    rep movsb
    jmp .Lsh_dest_ok
.Lsh_unbracketed:
    mov %rbx,%r12
1:  cmpb $0,(%r12)
    je 3f
    cmpb $':',(%r12)
    je 2f
    inc %r12
    jmp 1b
2:  cmpl $0,.Lsh_uri(%rip)
    je 4f
    movb $0,(%r12)
    lea 1(%r12),%rdi
    call .Lsh_uri_port
    test %eax,%eax
    js .Lsh_dest_bad
3:  mov %rbx,%rdi
    call .Lsh_host_word
    test %eax,%eax
    js .Lsh_dest_bad
    jmp .Lsh_dest_ok
4:  mov %rbx,%rdi
    lea .Lsh_ip(%rip),%rsi
    call session_parse_ipv6
    test %eax,%eax
    js .Lsh_dest_bad
.Lsh_dest_ok:
    xor %eax,%eax
    jmp .Lsh_dest_return
.Lsh_dest_bad:
    mov $-22,%eax
.Lsh_dest_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lsh_host_word:
    cmpb $0,(%rdi)
    je 4f
    cmpb $'-',(%rdi)
    je 4f
1:  movzbl (%rdi),%eax
    test %eax,%eax
    je 3f
    cmp $'_',%eax
    je 2f
    lea -48(%rax),%edx
    cmp $9,%edx
    jbe 2f
    or $32,%eax
    lea -97(%rax),%edx
    cmp $25,%edx
    jbe 2f
    cmp $'.',%eax
    je 2f
    cmp $'_',%eax
    je 2f
    cmp $'-',%eax
    jne 4f
2:  inc %rdi
    jmp 1b
3:  xor %eax,%eax
    ret
4:  mov $-22,%eax
    ret
.Lsh_uri_port:
    cmpl $0,.Lsh_port(%rip)
    jne 2f
    sub $8,%rsp
    call parse_uint
    add $8,%rsp
    test %rax,%rax
    jle 2f
    cmp $65535,%rax
    ja 2f
    cmpb $0,(%rdx)
    jne 2f
    mov %eax,.Lsh_port(%rip)
    xor %eax,%eax
    ret
2:  mov $-22,%eax
    ret

.Lsh_control_path:
    push %rbx
    push %r12
    sub $8,%rsp
    lea .Lsh_runtime_env(%rip),%rdi
    call env_get
    test %rax,%rax
    je 1f
    cmpb $'/',(%rax)
    jne 1f
    mov %rax,%rbx
    mov %rax,%rdi
    call str_len
    cmp $50,%rax
    jae 1f
    mov %rax,%r12
    lea .Lsh_control(%rip),%rdi
    mov %rbx,%rsi
    mov %r12,%rcx
    rep movsb
    lea .Lsh_dir_suffix(%rip),%rsi
    mov $10,%ecx
    rep movsb
    jmp 2f
1:  lea .Lsh_control(%rip),%rdi
    lea .Lsh_dir_fallback(%rip),%rsi
    mov $14,%ecx
    rep movsb
    mov $102,%eax
    syscall
    mov %eax,%edi
    lea .Lsh_control+14(%rip),%rsi
    call session_decimal
2:  mov $83,%eax
    lea .Lsh_control(%rip),%rdi
    mov $0700,%esi
    syscall
    test %rax,%rax
    jns 3f
    cmp $-17,%rax
    jne 8f
3:  mov $6,%eax
    lea .Lsh_control(%rip),%rdi
    lea .Lsh_stat(%rip),%rsi
    syscall
    test %rax,%rax
    js 8f
    mov .Lsh_stat+24(%rip),%eax
    test $077,%eax
    jne 8f
    and $0170000,%eax
    cmp $0040000,%eax
    jne 8f
    mov $102,%eax
    syscall
    cmp .Lsh_stat+28(%rip),%eax
    jne 8f
    lea .Lsh_control(%rip),%rdi
    call str_len
    lea .Lsh_control(%rip),%rdi
    add %rax,%rdi
    movl $0x0043252f,(%rdi)
    xor %eax,%eax
    jmp 9f
8:  mov $-13,%eax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

.Lsh_build:
    push %rbx
    movq $0,.Lsh_wire_len(%rip)
    movl $0,.Lsh_wire_error(%rip)
    mov .Lsh_remote_bin(%rip),%rdi
    lea .Lsh_default_bin(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 1f
    lea .Lsh_bootstrap(%rip),%rdi
    call .Lsh_put_z
    jmp 2f
1:  lea .Lsh_exec_prefix(%rip),%rdi
    call .Lsh_put_z
    mov .Lsh_remote_bin(%rip),%rdi
    call .Lsh_word
2:  cmpl $4,.Lsh_action(%rip)
    je .Lsh_existing_attach
    sh_word .Lsh_mux
    cmpl $3,.Lsh_action(%rip)
    je .Lsh_resolve
    cmpl $1,.Lsh_action(%rip)
    je 3f
    cmpl $2,.Lsh_action(%rip)
    je 4f
    sh_word .Lsh_attach
    jmp 5f
3:  sh_word .Lsh_list
    jmp 8f
4:  sh_word .Lsh_close
    jmp 5f
.Lsh_existing_attach:
    sh_word .Lsh_mux
    sh_word .Lsh_attach
    sh_word .Lsh_terminal_opt
    jmp 5f
.Lsh_resolve:
    sh_word .Lsh_resolve_name
    sh_word .Lsh_terminal_opt
    cmpq $0,ssh_transport_expected(%rip)
    jne 5f
    cmpb $0,ssh_transport_geometry(%rip)
    je 5f
    sh_word .Lsh_geometry_opt
    sh_word ssh_transport_geometry
5:  cmpl $0,.Lsh_observe(%rip)
    je 6f
    sh_word .Lsh_observe_opt
6:  cmpl $3,.Lsh_action(%rip)
    je 7f
    cmpl $0,.Lsh_takeover(%rip)
    je 7f
    sh_word .Lsh_takeover_opt
7:  cmpq $0,ssh_transport_expected(%rip)
    je 72f
    sh_word .Lsh_expected_opt
    mov ssh_transport_expected(%rip),%rdi
    call .Lsh_word
72: mov ssh_session(%rip),%rdi
    call .Lsh_word
    mov .Lsh_command(%rip),%rbx
    test %rbx,%rbx
    je 8f
    sh_word .Lsh_separator
71: mov (%rbx),%rdi
    test %rdi,%rdi
    je 8f
    call .Lsh_word
    add $8,%rbx
    jmp 71b
8:  cmpl $0,.Lsh_wire_error(%rip)
    jne .Lsh_build_bad
    mov .Lsh_wire_len(%rip),%rax
    lea .Lsh_wire(%rip),%rdx
    movb $0,(%rdx,%rax)
    movl $0,.Lsh_argc(%rip)
    sh_arg .Lsh_ssh
    cmpl $4,.Lsh_action(%rip)
    je 91f
    cmpl $0,.Lsh_action(%rip)
    jne 9f
91: sh_arg .Lsh_tty_arg
    jmp 10f
9:  sh_arg .Lsh_notty_arg
10: cmpl $3,.Lsh_action(%rip)
    jne 101f
    sh_arg .Lsh_stdin_null
101: cmpl $0,ssh_transport_retry(%rip)
    je 102f
    sh_arg .Lsh_o
    sh_arg .Lsh_batch_mode
    sh_arg .Lsh_o
    sh_arg .Lsh_connect_timeout
    sh_arg .Lsh_o
    sh_arg .Lsh_connection_attempts
102: sh_arg .Lsh_o
    sh_arg .Lsh_alive_interval
    sh_arg .Lsh_o
    sh_arg .Lsh_alive_count
    sh_arg .Lsh_o
    sh_arg .Lsh_control_master
    sh_arg .Lsh_o
    sh_arg .Lsh_control_persist
    sh_arg .Lsh_S
    sh_arg .Lsh_control
    cmpl $0,.Lsh_port(%rip)
    je 11f
    sh_arg .Lsh_port_opt
    mov .Lsh_port(%rip),%edi
    lea .Lsh_port_text(%rip),%rsi
    call session_decimal
    sh_arg .Lsh_port_text
11: mov .Lsh_identity(%rip),%rbx
    test %rbx,%rbx
    je 12f
    sh_arg .Lsh_identity_opt
    mov %rbx,%rdi
    call .Lsh_arg
12: mov .Lsh_config(%rip),%rbx
    test %rbx,%rbx
    je 13f
    sh_arg .Lsh_config_opt
    mov %rbx,%rdi
    call .Lsh_arg
13: sh_arg .Lsh_separator
    sh_arg ssh_destination
    sh_arg .Lsh_wire
    xor %eax,%eax
    pop %rbx
    ret
.Lsh_build_bad:
    mov $-7,%eax
    pop %rbx
    ret
.Lsh_arg:
    mov .Lsh_argc(%rip),%eax
    lea .Lsh_argv(%rip),%rdx
    mov %rdi,(%rdx,%rax,8)
    inc %eax
    mov %eax,.Lsh_argc(%rip)
    movq $0,(%rdx,%rax,8)
    ret
.Lsh_word:
    push %rbx
    mov %rdi,%rbx
    mov $' ',%edi
    call .Lsh_byte
    mov $39,%edi
    call .Lsh_byte
1:  movzbl (%rbx),%edi
    test %edi,%edi
    je 3f
    cmp $39,%edi
    jne 2f
    lea .Lsh_quote_escape(%rip),%rdi
    call .Lsh_put_z
    jmp 4f
2:  call .Lsh_byte
4:  inc %rbx
    jmp 1b
3:  mov $39,%edi
    call .Lsh_byte
    pop %rbx
    ret
.Lsh_put_z:
    push %rbx
    mov %rdi,%rbx
1:  movzbl (%rbx),%edi
    test %edi,%edi
    je 2f
    call .Lsh_byte
    inc %rbx
    jmp 1b
2:  pop %rbx
    ret
.Lsh_byte:
    mov .Lsh_wire_len(%rip),%rax
    cmp $65536,%rax
    jae 1f
    lea .Lsh_wire(%rip),%rdx
    mov %dil,(%rdx,%rax)
    incq .Lsh_wire_len(%rip)
    ret
1:  movl $1,.Lsh_wire_error(%rip)
    ret
.Lsh_exec_path:
    push %rbx
    push %r12
    sub $8,%rsp
    lea .Lsh_path_env(%rip),%rdi
    call env_get
    test %rax,%rax
    jne 1f
    lea .Lsh_default_path(%rip),%rax
1:  mov %rax,%rbx
2:  mov %rbx,%r12
3:  cmpb $0,(%r12)
    je 4f
    cmpb $':',(%r12)
    je 4f
    inc %r12
    jmp 3b
4:  mov %r12,%rcx
    sub %rbx,%rcx
    cmp $4088,%rcx
    ja 7f
    lea .Lsh_exec_path_buf(%rip),%rdi
    mov %rbx,%rsi
    rep movsb
    cmp %rbx,%r12
    je 5f
    movb $'/',(%rdi)
    inc %rdi
5:  movl $0x00687373,(%rdi)
    mov $59,%eax
    lea .Lsh_exec_path_buf(%rip),%rdi
    lea .Lsh_argv(%rip),%rsi
    mov process_env(%rip),%rdx
    syscall
7:  cmpb $0,(%r12)
    je 8f
    lea 1(%r12),%rbx
    jmp 2b
8:  mov $-2,%eax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret


# Build a native PTY child without a shell wrapper. GUI-only layout options stay
# with the launching frontend; SSH options and literal command words are retained.
ssh_build_native_argv:
    push %rbx
    push %r12
    sub $8,%rsp
    lea ssh_native_argv(%rip),%rbx
.macro sn_arg label
    lea \label(%rip),%rax
    mov %rax,(%rbx)
    add $8,%rbx
.endm
    sn_arg .Lsh_self
    sn_arg .Lsh_ssh
    sn_arg .Lsh_terminal_opt
    cmpl $0,ssh_no_reconnect(%rip)
    je 1f
    sn_arg .Lsh_no_reconnect_opt
1:  cmpl $0,.Lsh_observe(%rip)
    je 2f
    sn_arg .Lsh_observe_opt
2:  cmpl $0,.Lsh_takeover(%rip)
    je 3f
    sn_arg .Lsh_takeover_opt
3:  cmpl $0,.Lsh_port(%rip)
    je 4f
    sn_arg .Lsh_port_opt
    mov .Lsh_port(%rip),%edi
    lea .Lsh_port_text(%rip),%rsi
    call session_decimal
    sn_arg .Lsh_port_text
4:  mov .Lsh_identity(%rip),%rax
    test %rax,%rax
    je 5f
    mov %rax,%r12
    sn_arg .Lsh_identity_opt
    mov %r12,(%rbx)
    add $8,%rbx
5:  mov .Lsh_config(%rip),%rax
    test %rax,%rax
    je 6f
    mov %rax,%r12
    sn_arg .Lsh_config_opt
    mov %r12,(%rbx)
    add $8,%rbx
6:  sn_arg .Lsh_bin_opt
    mov .Lsh_remote_bin(%rip),%rax
    mov %rax,(%rbx)
    add $8,%rbx
    sn_arg ssh_destination
    mov ssh_session(%rip),%rax
    mov %rax,(%rbx)
    add $8,%rbx
    mov .Lsh_command(%rip),%r12
    test %r12,%r12
    je 8f
    sn_arg .Lsh_separator
7:  mov (%r12),%rax
    test %rax,%rax
    je 8f
    mov %rax,(%rbx)
    add $8,%rbx
    add $8,%r12
    jmp 7b
8:  movq $0,(%rbx)
    lea ssh_native_argv(%rip),%rax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

# Metadata is appended by session_launch only for a native SSH view.
# Restore a validated packed profile into the process-local SSH argv builder.
ssh_profile_prepare:
    push %rbx
    mov %rdi,%rbx
    movl $0,.Lsh_action(%rip)
    movl $0,.Lsh_observe(%rip)
    movl $0,.Lsh_takeover(%rip)
    movl $0,.Lsh_terminal(%rip)
    movq $0,.Lsh_command(%rip)
    movq $0,ssh_transport_expected(%rip)
    movl $0,ssh_transport_retry(%rip)
    mov SSH_FLAGS(%rbx),%eax
    and $SSH_NO_RECONNECT,%eax
    mov %eax,ssh_no_reconnect(%rip)
    mov SSH_PORT(%rbx),%eax
    mov %eax,.Lsh_port(%rip)
    lea SSH_DESTINATION(%rbx),%rax
    mov %rax,.Lsh_endpoint(%rip)
    call .Lsh_destination
    test %eax,%eax
    js 2f
    lea SSH_SESSION(%rbx),%rax
    mov %rax,ssh_session(%rip)
    lea SSH_REMOTE_BIN(%rbx),%rax
    mov %rax,.Lsh_remote_bin(%rip)
    lea SSH_CONTROL_PATH(%rbx),%rsi
    lea .Lsh_control(%rip),%rdi
    mov $128,%edx
    call session_copy_z
    test %rax,%rax
    js 2f
    lea SSH_IDENTITY(%rbx),%rax
    xor %edx,%edx
    cmpb $0,(%rax)
    cmove %rdx,%rax
    mov %rax,.Lsh_identity(%rip)
    lea SSH_CONFIG(%rbx),%rax
    cmpb $0,(%rax)
    cmove %rdx,%rax
    mov %rax,.Lsh_config(%rip)
    xor %eax,%eax
2:  pop %rbx
    ret

.pushsection .text.hot.ssh_json,"ax",@progbits
session_ssh_json:
    cmpl $0,ssh_profile_active(%rip)
    jne .Lsh_json_active
    ret
.popsection

# Local launches only use the hot gate above. The full serializer belongs to
# the optional SSH code, beside its argv builder and connection profile.
.Lsh_json_active:
    push %rbx
    lea .Lsh_profile_prefix(%rip),%rdi
    call mcp_json_z
    lea ssh_destination(%rip),%rdi
    call mcp_json_quote_z
    lea .Lsh_profile_session(%rip),%rdi
    call mcp_json_z
    mov ssh_session(%rip),%rdi
    call mcp_json_quote_z
    lea .Lsh_profile_bin(%rip),%rdi
    call mcp_json_z
    mov .Lsh_remote_bin(%rip),%rdi
    call mcp_json_quote_z
    lea .Lsh_profile_control(%rip),%rdi
    call mcp_json_z
    lea .Lsh_control(%rip),%rdi
    call mcp_json_quote_z
    lea .Lsh_profile_port(%rip),%rdi
    call mcp_json_z
    mov .Lsh_port(%rip),%edi
    call mcp_json_u64
    lea .Lsh_profile_identity(%rip),%rdi
    call mcp_json_z
    mov .Lsh_identity(%rip),%rdi
    call .Lsh_nullable
    lea .Lsh_profile_config(%rip),%rdi
    call mcp_json_z
    mov .Lsh_config(%rip),%rdi
    call .Lsh_nullable
    lea .Lsh_profile_reconnect(%rip),%rdi
    call mcp_json_z
    mov ssh_no_reconnect(%rip),%edi
    xor $1,%edi
    call mcp_json_true
    mov $125,%edi
    call mcp_json_byte
1:  pop %rbx
    ret
.Lsh_nullable:
    test %rdi,%rdi
    jne mcp_json_quote_z
    lea .Lsh_null(%rip),%rdi
    jmp mcp_json_z
.section .rodata.cold.ssh_cli,"a",@progbits
.Lsh_help: .asciz "--help"
.Lsh_help_short: .asciz "-h"
.Lsh_separator: .asciz "--"
.Lsh_port_opt: .asciz "-p"
.Lsh_port_long: .asciz "--port"
.Lsh_identity_opt: .asciz "-i"
.Lsh_identity_long: .asciz "--identity"
.Lsh_config_opt: .asciz "-F"
.Lsh_config_long: .asciz "--ssh-config"
.Lsh_bin_opt: .asciz "--remote-bin"
.Lsh_list_opt: .asciz "--list"
.Lsh_close_opt: .asciz "--close"
.Lsh_observe_opt: .asciz "--observe"
.Lsh_takeover_opt: .asciz "--takeover"
.Lsh_terminal_opt: .asciz "--terminal"
.Lsh_no_reconnect_opt: .asciz "--no-reconnect"
.Lsh_reconnect_opt: .asciz "--reconnect"
.Lsh_expected_opt: .asciz "--expected"
.Lsh_resolve_name: .asciz "resolve"
.Lsh_geometry_opt: .asciz "--geometry"
.Lsh_self: .asciz "/proc/self/exe"
.Lsh_stdin_null: .asciz "-n"
.Lsh_batch_mode: .asciz "BatchMode=yes"
.Lsh_connect_timeout: .asciz "ConnectTimeout=10"
.Lsh_connection_attempts: .asciz "ConnectionAttempts=1"
.Lsh_tab_opt: .asciz "--tab"
.Lsh_right_opt: .asciz "--split-right"
.Lsh_down_opt: .asciz "--split-down"
.Lsh_default_bin: .asciz "ztty"
.Lsh_default_session: .asciz "main"
.Lsh_runtime_env: .asciz "XDG_RUNTIME_DIR"
.Lsh_dir_suffix: .asciz "/ztty-ssh"
.Lsh_dir_fallback: .ascii "/tmp/ztty-ssh-"
.Lsh_path_env: .asciz "PATH"
.Lsh_default_path: .asciz "/usr/local/bin:/usr/bin:/bin"
.Lsh_ssh: .asciz "ssh"
.Lsh_tty_arg: .asciz "-tt"
.Lsh_notty_arg: .asciz "-T"
.Lsh_o: .asciz "-o"
.Lsh_S: .asciz "-S"
.Lsh_alive_interval: .asciz "ServerAliveInterval=15"
.Lsh_alive_count: .asciz "ServerAliveCountMax=3"
.Lsh_control_master: .asciz "ControlMaster=auto"
.Lsh_control_persist: .asciz "ControlPersist=60"
.Lsh_exec_prefix: .asciz "exec"
.Lsh_bootstrap: .asciz "sh -c 'if command -v ztty >/dev/null 2>&1; then exec ztty \"$@\"; else exec \"$HOME/.local/bin/ztty\" \"$@\"; fi' 'ztty-ssh'"
.Lsh_mux: .asciz "mux"
.Lsh_attach: .asciz "attach"
.Lsh_list: .asciz "list"
.Lsh_close: .asciz "close"
.Lsh_quote_escape: .asciz "'\\''"
.Lsh_profile_prefix: .asciz ",\"_ssh\":{\"destination\":"
.Lsh_profile_session: .asciz ",\"session\":"
.Lsh_profile_bin: .asciz ",\"remote_bin\":"
.Lsh_profile_control: .asciz ",\"control_path\":"
.Lsh_profile_port: .asciz ",\"port\":"
.Lsh_profile_identity: .asciz ",\"identity\":"
.Lsh_profile_config: .asciz ",\"ssh_config\":"
.Lsh_profile_reconnect: .asciz ",\"reconnect\":"
.Lsh_null: .asciz "null"
.Lsh_help_text: .ascii "Usage: ztty ssh [--terminal|--observe|--takeover] [--reconnect|--no-reconnect] [-p PORT] [-i FILE] [-F FILE]\n                 [--remote-bin PATH] [--tab|--split-right|--split-down TARGET]\n                 HOST [SESSION] [-- COMMAND ...]\n       ztty ssh --list HOST | --close HOST [SESSION]\n\nHOST accepts an SSH alias, user@host, or ssh://user@host:port.\nAuthentication and host verification use the system OpenSSH client.\nCtrl+] detaches and preserves the remote PTY.\nAuto reconnect preserves the resolved remote identity and never reruns COMMAND.\n--no-reconnect disables recovery; --reconnect enables it (default).\nRecovery waits 1, 2, 4, 8, then 10 seconds, with at most 8 attempts per outage.\nRetry connections use BatchMode=yes and ConnectTimeout=10; initial authentication is unchanged.\n"
.Lsh_help_end:
.Lsh_bad_text: .ascii "ztty: invalid SSH arguments; use ztty ssh --help\n"
.Lsh_bad_end:
.Lsh_control_text: .ascii "ztty: SSH connection directory must be owned by you with mode 0700\n"
.Lsh_control_end:
.Lsh_exec_error: .ascii "ztty: could not execute ssh from PATH\n"
.Lsh_exec_error_end:
.section .bss
.balign 8
ssh_destination: .skip 1025
.balign 8
ssh_session: .skip 8
ssh_profile_active: .skip 4
ssh_no_reconnect: .skip 4
ssh_transport_retry: .skip 4
.balign 8
ssh_transport_expected: .skip 8
ssh_native_argv: .skip 300*8
.Lsh_explicit_session: .skip 4
.Lsh_explicit_bin: .skip 4
.Lsh_port: .skip 4
.Lsh_action: .skip 4
.Lsh_observe: .skip 4
.Lsh_takeover: .skip 4
.Lsh_terminal: .skip 4
.Lsh_uri: .skip 4
.Lsh_argc: .skip 4
.Lsh_wire_error: .skip 4
.balign 8
.Lsh_endpoint: .skip 8
.Lsh_remote_bin: .skip 8
.Lsh_identity: .skip 8
.Lsh_config: .skip 8
.Lsh_command: .skip 8
.Lsh_wire_len: .skip 8
.Lsh_control: .skip 128
.Lsh_stat: .skip 144
.Lsh_ip: .skip 16
.Lsh_port_text: .skip 24
.Lsh_argv: .skip 40*8
.Lsh_exec_path_buf: .skip 4096
.Lsh_wire: .skip 65537
.section .note.GNU-stack,"",@progbits
