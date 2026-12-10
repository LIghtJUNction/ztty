.include "mcp-wire/json.inc"
.section .text
.globl session_cli_dispatch,session_launch,session_rpc_context,session_rpc_result
.globl session_client_actor,session_client_origin,session_cli_print
.weak mcp_cli,session_ssh_cli,session_attach_cli,session_view_run,session_reload_cli
.macro cli_match name,target
    mov 8(%r13),%rdi
    lea \name(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne \target
.endm
.macro ctext label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

# Early entry before the ordinary launch parser; -1 means not a subcommand.
session_cli_dispatch:
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %rdi,%r12
    mov %rsi,%r13
    cmp $2,%r12
    jb .Lcli_unhandled
    cli_match .Lc_mcp,.Lc_mcp_call
    cli_match .Lc_ssh,.Lc_ssh_call
    cli_match .Lc_mux,.Lc_mux_call
    cli_match .Lc_attach,.Lc_attach_call
    cli_match .Lc_reload,.Lc_reload_call
    cli_match .Lc_list,.Lc_list_call
    cli_match .Lc_info,.Lc_simple_call
    cli_match .Lc_detach,.Lc_simple_call
    cli_match .Lc_close,.Lc_simple_call
    cli_match .Lc_commands,.Lc_simple_call
    cli_match .Lc_read,.Lc_simple_call
    cli_match .Lc_save,.Lc_simple_call
    cli_match .Lc_restore,.Lc_restore_call
    cli_match .Lc_native_view,.Lc_native_view_call
    cli_match .Lc_rename,.Lc_rename_call
    cli_match .Lc_control,.Lc_control_call
    cli_match .Lc_command_output,.Lc_command_call
    cli_match .Lc_rpc,.Lc_rpc_call
    jmp .Lcli_unhandled
.Lc_mcp_call:
    lea mcp_cli(%rip),%rax
    jmp .Lc_extension
.Lc_ssh_call:
    lea session_ssh_cli(%rip),%rax
    jmp .Lc_extension
.Lc_mux_call:
    lea session_attach_cli(%rip),%rax
    jmp .Lc_extension
.Lc_attach_call:
    lea session_attach_cli(%rip),%rax
    jmp .Lc_extension
.Lc_reload_call:
    lea session_reload_cli(%rip),%rax
    jmp .Lc_extension
.Lc_restore_call:
    lea session_workspace_restore_cli(%rip),%rax
    jmp .Lc_extension
.Lc_native_view_call:
    lea session_native_view_cli(%rip),%rax
.Lc_extension:
    test %rax,%rax
    jz .Lc_bad
    mov %r12,%rdi
    mov %r13,%rsi
    call *%rax
    jmp .Lc_return
.Lc_list_call:
    cmp $3,%r12
    ja .Lc_bad
    call .Lc_begin
    cmp $3,%r12
    jne .Lc_send
    ctext .Lc_filter
    mov 16(%r13),%rdi
    call mcp_json_quote_z
    jmp .Lc_send
.Lc_simple_call:
    cmp $3,%r12
    jne .Lc_bad
    call .Lc_begin
    call .Lc_session
    jmp .Lc_send
.Lc_rename_call:
    cmp $4,%r12
    jne .Lc_bad
    call .Lc_begin
    call .Lc_session
    ctext .Lc_name_field
    mov 24(%r13),%rdi
    call mcp_json_quote_z
    jmp .Lc_send
.Lc_control_call:
    cmp $4,%r12
    jb .Lc_bad
    cmp $5,%r12
    ja .Lc_bad
    call .Lc_begin
    call .Lc_session
    ctext .Lc_action
    mov 24(%r13),%rdi
    call mcp_json_quote_z
    cmp $5,%r12
    jne .Lc_send
    mov 32(%r13),%rdi
    lea .Lc_takeover_opt(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lc_bad
    ctext .Lc_takeover
    jmp .Lc_send
.Lc_command_call:
    cmp $4,%r12
    jne .Lc_bad
    call mcp_json_begin
    ctext .Lc_command_request
    call .Lc_session
    ctext .Lc_command_id
    mov 24(%r13),%rdi
    call parse_uint
    test %rax,%rax
    jle .Lc_bad
    cmpb $0,(%rdx)
    jne .Lc_bad
    mov %rax,%rdi
    call mcp_json_u64
    jmp .Lc_send
.Lc_begin:
    call mcp_json_begin
    ctext .Lc_op
    mov 8(%r13),%rdi
    call mcp_json_quote_z
    ret
.Lc_session:
    ctext .Lc_session_field
    mov 16(%r13),%rdi
    call mcp_json_quote_z
    ret
.Lc_send:
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rdi
    call session_cli_print
    jmp .Lc_return
.Lc_rpc_call:
    cmp $2,%r12
    jne .Lc_bad
    xor %edi,%edi
    lea .Lc_rpc_input(%rip),%rsi
    mov $JSON_LIMIT,%edx
    call session_read_line
    test %rax,%rax
    jle .Lc_bad
    mov %rax,%rsi
    lea .Lc_rpc_input(%rip),%rdi
    call mcp_json_parse
    test %rax,%rax
    jz .Lc_bad
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lc_bad
    mov %rax,%r14
    call mcp_json_begin
    mov %r14,%rdi
    call mcp_json_emit
    decq mcp_json_output_length(%rip)
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    test %rax,%rax
    jz .Lc_bad
    mov %rax,%r14
    call mcp_json_begin
    mov %r14,%rdi
    call mcp_json_emit
    mov $10,%edi
    call mcp_json_byte
    mov $1,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
    xor %eax,%eax
    jmp .Lc_return
.Lc_bad:
    mov $2,%edi
    lea .Lc_error(%rip),%rsi
    mov $.Lc_error_end-.Lc_error,%edx
    call write_all
    mov $1,%eax
    jmp .Lc_return
.Lcli_unhandled:
    mov $-1,%eax
.Lc_return:
    add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Add private actor/origin/authentication and optionally the caller environment.
session_rpc_context:
    push %rbx
    push %r12
    mov %edi,%r12d
    call session_address_init
    ctext .Lc_actor
    mov session_client_actor(%rip),%rdi
    call mcp_json_quote_z
    ctext .Lc_origin
    mov session_client_origin(%rip),%rdi
    call mcp_json_quote_z
    cmpq $0,session_token(%rip)
    je 1f
    ctext .Lc_token
    mov session_token(%rip),%rdi
    call mcp_json_quote_z
1:  test %r12d,%r12d
    jz 4f
    ctext .Lc_env
    mov process_env(%rip),%rbx
    xor %r12d,%r12d
2:  mov (%rbx),%rdi
    test %rdi,%rdi
    jz 3f
    test %r12d,%r12d
    jz 21f
    mov $44,%edi
    call mcp_json_byte
    mov (%rbx),%rdi
21: call mcp_json_quote_z
    mov $1,%r12d
    add $8,%rbx
    jmp 2b
3:  mov $93,%edi
    call mcp_json_byte
4:  pop %r12
    pop %rbx
    ret

# Success returns the result node; failure returns0 (envelope remains parsed).
session_rpc_result:
    push %rbx
    mov %rdi,%rbx
    lea .Lc_ok_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz 1f
    test %eax,%eax
    jz 1f
    mov %rbx,%rdi
    lea .Lc_result_key(%rip),%rsi
    call mcp_json_get
    pop %rbx
    ret
1:  xor %eax,%eax
    pop %rbx
    ret

session_cli_print:
    push %rbx
    mov %rdi,%rbx
    call session_rpc_result
    test %rax,%rax
    jz 1f
    mov %rax,%rbx
    call mcp_json_begin
    mov %rbx,%rdi
    call mcp_json_emit
    mov $10,%edi
    call mcp_json_byte
    mov $1,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
    xor %eax,%eax
    jmp 3f
1:  mov %rbx,%rdi
    lea .Lc_error_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz 2f
    cmpl $J_STRING,J_TYPE(%rax)
    jne 2f
    mov J_DATA(%rax),%rsi
    mov J_LENGTH(%rax),%edx
    mov $2,%edi
    call write_all
    mov $2,%edi
    lea .Lc_lf(%rip),%rsi
    mov $1,%edx
    call write_all
    mov $1,%eax
    jmp 3f
2:  mov $2,%edi
    lea .Lc_error(%rip),%rsi
    mov $.Lc_error_end-.Lc_error,%edx
    call write_all
    mov $1,%eax
3:  pop %rbx
    ret

session_launch:
    push %rbx
    push %r12
    push %r13
    call session_workspace_target_prepare
    test %eax,%eax
    js 92f
    cmpl $2,run_mode(%rip)
    je 91f
    cmpq $0,session_target(%rip)
    jne 91f
    lea frontend_read_only(%rip),%rax
    test %rax,%rax
    je 90f
    mov session_observe(%rip),%edx
    mov %edx,(%rax)
90: mov display_name(%rip),%rdi
    mov authority_name(%rip),%rsi
    mov window_title(%rip),%rdx
    mov active_backend(%rip),%r11
    call *0(%r11)
    test %rax,%rax
    js 92f
    movl $1,session_view_preopened(%rip)
91:
    call mcp_json_begin
    ctext .Lc_create
    mov session_name(%rip),%rdi
    test %rdi,%rdi
    je 0f
    ctext .Lc_name_field
    mov session_name(%rip),%rdi
    call mcp_json_quote_z
0:  ctext .Lc_cols
    mov term_cols(%rip),%edi
    call mcp_json_u64
    ctext .Lc_rows
    mov term_rows(%rip),%edi
    call mcp_json_u64
    call session_theme_json
    call session_ssh_json
    cmpl $2,run_mode(%rip)
    je 43f
    ctext .Lc_ui_host
43:
    ctext .Lc_cwd
    mov $79,%eax
    lea .Lc_cwd_buffer(%rip),%rdi
    mov $4096,%esi
    syscall
    test %rax,%rax
    js 5f
    lea .Lc_cwd_buffer(%rip),%rdi
    call mcp_json_quote_z
    ctext .Lc_command
    mov child_argv(%rip),%rbx
    xor %r12d,%r12d
1:  mov (%rbx),%rdi
    test %rdi,%rdi
    jz 2f
    test %r12d,%r12d
    jz 11f
    mov $44,%edi
    call mcp_json_byte
    mov (%rbx),%rdi
11: call mcp_json_quote_z
    mov $1,%r12d
    add $8,%rbx
    jmp 1b
2:  mov $93,%edi
    call mcp_json_byte
    mov $1,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rbx
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jz 4f
    mov %rax,%r12
    mov %rax,%rdi
    lea .Lc_id_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    mov %rax,.Lc_created_id(%rip)
    mov %r12,%rax
    mov %rax,%rdi
    lea .Lc_uri_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz 5f
    mov J_DATA(%rax),%rsi
    lea .Lc_created_uri(%rip),%rdi
    mov $256,%edx
    call session_copy_z
    cmpq $0,session_target(%rip)
    je 44f
    mov .Lc_created_id(%rip),%rdi
    lea .Lc_created_uri(%rip),%rsi
    call session_workspace_target_join
    jmp 6f
44:
    lea session_view_run(%rip),%rax
    test %rax,%rax
    jz 4f
    lea .Lc_created_uri(%rip),%rdi
    mov $16,%esi
    cmpl $2,run_mode(%rip)
    jne 41f
    mov $20,%esi
41:
    cmpl $0,session_observe(%rip)
    je 42f
    or $1,%esi
42:
    call *%rax
    jmp 6f
4:  mov %rbx,%rdi
    call session_cli_print
    jmp 6f
5:  mov $1,%eax
6:  mov %eax,%r13d
    cmpl $0,session_view_preopened(%rip)
    je 93f
    mov active_backend(%rip),%r11
    call *24(%r11)
    movl $0,session_view_preopened(%rip)
93: mov %r13d,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret
92: mov $2,%edi
    lea .Lc_window_error(%rip),%rsi
    mov $.Lc_window_error_end-.Lc_window_error,%edx
    call write_all
    mov $1,%eax
    jmp 6b

.section .rodata
.Lc_mcp: .asciz "mcp"
.Lc_window_error: .ascii "ztty: cannot open the selected window backend\n"
.Lc_window_error_end:
.Lc_ssh: .asciz "ssh"
.Lc_mux: .asciz "mux"
.Lc_attach: .asciz "attach"
.Lc_reload: .asciz "reload"
.Lc_list: .asciz "list"
.Lc_info: .asciz "info"
.Lc_detach: .asciz "detach"
.Lc_close: .asciz "close"
.Lc_commands: .asciz "commands"
.Lc_read: .asciz "read"
.Lc_save: .asciz "save-layout"
.Lc_restore: .asciz "restore-layout"
.Lc_native_view: .asciz "__native-view"
.Lc_id_key: .asciz "id"
.Lc_rename: .asciz "rename"
.Lc_control: .asciz "control"
.Lc_command_output: .asciz "command-output"
.Lc_rpc: .asciz "__session-rpc"
.Lc_local: .asciz "local"
.Lc_op: .asciz "{\"op\":"
.Lc_filter: .asciz ",\"filter\":"
.Lc_session_field: .asciz ",\"session\":"
.Lc_name_field: .asciz ",\"name\":"
.Lc_action: .asciz ",\"action\":"
.Lc_takeover: .asciz ",\"takeover\":true"
.Lc_takeover_opt: .asciz "--takeover"
.Lc_command_request: .asciz "{\"op\":\"command-read\""
.Lc_command_id: .asciz ",\"command_id\":"
.Lc_actor: .asciz ",\"_actor\":"
.Lc_origin: .asciz ",\"_origin\":"
.Lc_token: .asciz ",\"_token\":"
.Lc_env: .asciz ",\"_env\":["
.Lc_ok_key: .asciz "ok"
.Lc_result_key: .asciz "result"
.Lc_error_key: .asciz "error"
.Lc_uri_key: .asciz "uri"
.Lc_create: .asciz "{\"op\":\"create\""
.Lc_ui_host: .asciz ",\"_ui_host\":true"
.Lc_cols: .asciz ",\"cols\":"
.Lc_rows: .asciz ",\"rows\":"
.Lc_cwd: .asciz ",\"cwd\":"
.Lc_command: .asciz ",\"command\":["
.Lc_lf: .byte 10
.Lc_error: .ascii "ztty: invalid session command or unavailable broker\n"
.Lc_error_end:
.section .data
session_client_actor: .quad .Lc_local
session_client_origin: .quad .Lc_local
.section .bss
.Lc_created_id: .skip 8
.balign 16
# Native launch has finished reading CLI input before entering the view.  The
# initial URI may be copied in place; later selector reads own these 4096 bytes.
# The raw-RPC dispatch path never starts a view.
.globl session_view_selector
session_view_selector:
.Lc_rpc_input: .skip JSON_LIMIT
# The RPC command and native create path are separate dispatch modes.
# Native cwd is copied into JSON before exchange returns the URI.
.set .Lc_cwd_buffer,.Lc_rpc_input
    .skip 4096 # Preserve following input-section offsets.
.set .Lc_created_uri,.Lc_rpc_input
    .skip 256
.section .note.GNU-stack,"",@progbits
