.include "mcp-wire/json.inc"
.section .text
.globl session_attach_cli,session_view_command,session_view_is_mux
.globl session_view_expected
.weak session_view_run,frontend_prepare,session_mux_resolve
.macro sa_option label,target
    mov %r14,%rdi
    lea \label(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne \target
.endm
.macro sa_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
session_attach_cli:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    mov $2,%ebx
    xor %r15d,%r15d
    movl $0,session_view_is_mux(%rip)
    movq $0,session_view_command(%rip)
    movq $0,session_view_expected(%rip)
    movl $0,.Lsa_resolve_only(%rip)
    mov 8(%r13),%rdi
    lea .Lsa_mux(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsa_native
    movl $1,session_view_is_mux(%rip)
    mov $12,%r15d
    cmp $3,%r12
    jb .Lsa_help
    mov 16(%r13),%r14
    sa_option .Lsa_help_opt,.Lsa_help
    sa_option .Lsa_help_short,.Lsa_help
    sa_option .Lsa_list_name,.Lsa_list
    sa_option .Lsa_close_name,.Lsa_close
    sa_option .Lsa_attach,.Lsa_mux_attach
    sa_option .Lsa_resolve,.Lsa_mux_resolve
    jmp .Lsa_bad
.Lsa_mux_resolve:
    movl $1,.Lsa_resolve_only(%rip)
.Lsa_mux_attach:
    mov $3,%ebx
    jmp .Lsa_options
.Lsa_native:
    cmp $2,%r12
    je .Lsa_list
    mov 16(%r13),%r14
    sa_option .Lsa_list_name,.Lsa_list
    sa_option .Lsa_list_opt,.Lsa_list
.Lsa_options:
    cmp %r12,%rbx
    jae .Lsa_bad
    mov (%r13,%rbx,8),%r14
    sa_option .Lsa_observe,.Lsa_set_observe
    sa_option .Lsa_takeover,.Lsa_set_takeover
    sa_option .Lsa_terminal,.Lsa_set_terminal
    sa_option .Lsa_expected,.Lsa_set_expected
    sa_option .Lsa_geometry,.Lsa_set_geometry
    sa_option .Lsa_backend,.Lsa_set_backend
    sa_option .Lsa_help_opt,.Lsa_help
    sa_option .Lsa_help_short,.Lsa_help
    test $3,%r15d
    jz 1f
    mov %r15d,%eax
    and $3,%eax
    cmp $3,%eax
    je .Lsa_bad
1:  cmpb $45,(%r14)
    je .Lsa_bad
    mov %r14,.Lsa_selector(%rip)
    inc %rbx
    cmp %r12,%rbx
    je .Lsa_view
    cmpl $0,session_view_is_mux(%rip)
    je .Lsa_bad
    test $1,%r15d
    jnz .Lsa_bad
    mov (%r13,%rbx,8),%rdi
    lea .Lsa_separator(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsa_bad
    inc %rbx
    cmp %r12,%rbx
    jae .Lsa_bad
    cmpq $0,session_view_expected(%rip)
    jne .Lsa_bad
    lea (%r13,%rbx,8),%rax
    mov %rax,session_view_command(%rip)
.Lsa_view:
    test $4,%r15d
    jz 1f
    movl $2,run_mode(%rip)
1:  lea frontend_prepare(%rip),%rax
    test %rax,%rax
    jz 2f
    call *%rax
    test %eax,%eax
    js .Lsa_bad
2:  cmpl $0,.Lsa_resolve_only(%rip)
    je 21f
    mov .Lsa_selector(%rip),%rdi
    mov %r15d,%esi
    lea session_mux_resolve(%rip),%rax
    test %rax,%rax
    jz .Lsa_bad
    call *%rax
    jmp .Lsa_return
21: lea session_view_run(%rip),%rax
    test %rax,%rax
    jz .Lsa_bad
    mov .Lsa_selector(%rip),%rdi
    mov %r15d,%esi
    call *%rax
    jmp .Lsa_return
.Lsa_set_expected:
    cmpq $0,session_view_expected(%rip)
    jne .Lsa_bad
    inc %rbx
    cmp %r12,%rbx
    jae .Lsa_bad
    mov (%r13,%rbx,8),%r14
    mov %r14,%rdi
    call str_len
    test %rax,%rax
    jz .Lsa_bad
    cmp $1023,%rax
    ja .Lsa_bad
    mov %rax,%rsi
    mov %r14,%rdi
    call mcp_json_parse
    test %rax,%rax
    jz .Lsa_bad
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lsa_bad
    cmpl $4,J_LENGTH(%rax)
    jne .Lsa_bad
    mov %r14,session_view_expected(%rip)
    and $-9,%r15d
    jmp .Lsa_next
.Lsa_set_geometry:
    cmpl $0,.Lsa_resolve_only(%rip)
    je .Lsa_bad
    inc %rbx
    cmp %r12,%rbx
    jae .Lsa_bad
    mov (%r13,%rbx,8),%rdi
    call parse_uint
    cmp $1,%rax
    jl .Lsa_bad
    cmp $512,%rax
    ja .Lsa_bad
    cmpb $'x',(%rdx)
    jne .Lsa_bad
    mov %eax,initial_cols(%rip)
    lea 1(%rdx),%rdi
    call parse_uint
    cmp $1,%rax
    jl .Lsa_bad
    cmp $256,%rax
    ja .Lsa_bad
    cmpb $0,(%rdx)
    jne .Lsa_bad
    mov %eax,initial_rows(%rip)
    movl $1,geometry_explicit(%rip)
    jmp .Lsa_next
.Lsa_set_observe:
    or $1,%r15d
    jmp .Lsa_next
.Lsa_set_takeover:
    or $2,%r15d
    jmp .Lsa_next
.Lsa_set_terminal:
    or $4,%r15d
    jmp .Lsa_next
.Lsa_set_backend:
    inc %rbx
    cmp %r12,%rbx
    jae .Lsa_bad
    mov (%r13,%rbx,8),%r14
    sa_option .Lsa_auto,.Lsa_backend_auto
    sa_option .Lsa_x11,.Lsa_backend_x11
    sa_option .Lsa_wayland,.Lsa_backend_wayland
    sa_option .Lsa_terminal_value,.Lsa_set_terminal
    jmp .Lsa_bad
.Lsa_backend_auto:
    movl $0,backend_choice(%rip)
    jmp .Lsa_next
.Lsa_backend_x11:
    movl $1,backend_choice(%rip)
    jmp .Lsa_next
.Lsa_backend_wayland:
    movl $2,backend_choice(%rip)
.Lsa_next:
    inc %rbx
    jmp .Lsa_options
.Lsa_list:
    cmp $3,%r12
    ja .Lsa_bad
    call mcp_json_begin
    sa_text .Lsa_list_request
    call .Lsa_exchange
    cmpl $0,session_view_is_mux(%rip)
    jne .Lsa_print
    mov %rax,%rbx
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jz 4f
    mov %rax,%rdi
    lea .Lsa_sessions_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je .Lsa_bad
    mov J_CHILD(%rax),%r12
    call mcp_json_begin
    test %r12,%r12
    je 3f
    sa_text .Lsa_table
1:  mov %r12,%rdi
    lea .Lsa_uri_key(%rip),%rsi
    call mcp_json_get
    mov J_DATA(%rax),%rdi
    call mcp_json_z
    sa_text .Lsa_tab
    mov %r12,%rdi
    lea .Lsa_running_key(%rip),%rsi
    call mcp_json_get
    cmpq $0,J_NUMBER(%rax)
    je 11f
    sa_text .Lsa_running
    jmp 12f
11: sa_text .Lsa_exited
12: sa_text .Lsa_tab
    mov %r12,%rdi
    lea .Lsa_cols_key(%rip),%rsi
    call mcp_json_get
    mov J_NUMBER(%rax),%rdi
    call mcp_json_u64
    mov $120,%edi
    call mcp_json_byte
    mov %r12,%rdi
    lea .Lsa_rows_key(%rip),%rsi
    call mcp_json_get
    mov J_NUMBER(%rax),%rdi
    call mcp_json_u64
    sa_text .Lsa_tab
    mov %r12,%rdi
    lea .Lsa_attached_key(%rip),%rsi
    call mcp_json_get
    cmpq $0,J_NUMBER(%rax)
    je 13f
    sa_text .Lsa_attached
    jmp 14f
13: sa_text .Lsa_detached
14: mov $10,%edi
    call mcp_json_byte
    mov J_NEXT(%r12),%r12
    test %r12,%r12
    jnz 1b
    jmp 5f
3:  sa_text .Lsa_empty
5:  mov $1,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
    xor %eax,%eax
    jmp .Lsa_return
4:  mov %rbx,%rax
.Lsa_print:
    mov %rax,%rdi
    call session_cli_print
    jmp .Lsa_return
.Lsa_close:
    cmp $4,%r12
    jne .Lsa_bad
    mov 24(%r13),%rax
    mov %rax,.Lsa_selector(%rip)
    call mcp_json_begin
    sa_text .Lsa_control_request
    mov .Lsa_selector(%rip),%rdi
    call mcp_json_quote_z
    sa_text .Lsa_takeover_request
    call .Lsa_exchange
    mov %rax,%rbx
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    je 4b
    call mcp_json_begin
    sa_text .Lsa_close_request
    mov .Lsa_selector(%rip),%rdi
    call mcp_json_quote_z
    call .Lsa_exchange
    jmp .Lsa_print
.Lsa_exchange:
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    jmp session_exchange
.Lsa_help:
    mov $1,%edi
    lea .Lsa_help_text(%rip),%rsi
    mov $.Lsa_help_end-.Lsa_help_text,%edx
    call write_all
    xor %eax,%eax
    jmp .Lsa_return
.Lsa_bad:
    mov $2,%edi
    lea .Lsa_help_text(%rip),%rsi
    mov $.Lsa_help_end-.Lsa_help_text,%edx
    call write_all
    mov $2,%eax
.Lsa_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata.cold.session_attach,"a",@progbits
.Lsa_mux: .asciz "mux"
.Lsa_attach: .asciz "attach"
.Lsa_resolve: .asciz "resolve"
.Lsa_expected: .asciz "--expected"
.Lsa_geometry: .asciz "--geometry"
.Lsa_list_name: .asciz "list"
.Lsa_list_opt: .asciz "--list"
.Lsa_close_name: .asciz "close"
.Lsa_help_opt: .asciz "--help"
.Lsa_help_short: .asciz "-h"
.Lsa_observe: .asciz "--observe"
.Lsa_takeover: .asciz "--takeover"
.Lsa_terminal: .asciz "--terminal"
.Lsa_backend: .asciz "--backend"
.Lsa_auto: .asciz "auto"
.Lsa_x11: .asciz "x11"
.Lsa_wayland: .asciz "wayland"
.Lsa_terminal_value: .asciz "terminal"
.Lsa_separator: .asciz "--"
.Lsa_list_request: .asciz "{\"op\":\"list\""
.Lsa_control_request: .asciz "{\"op\":\"control\",\"session\":"
.Lsa_takeover_request: .asciz ",\"action\":\"acquire\",\"takeover\":true"
.Lsa_close_request: .asciz "{\"op\":\"close\",\"session\":"
.Lsa_sessions_key: .asciz "sessions"
.Lsa_uri_key: .asciz "uri"
.Lsa_running_key: .asciz "running"
.Lsa_cols_key: .asciz "cols"
.Lsa_rows_key: .asciz "rows"
.Lsa_attached_key: .asciz "attached"
.Lsa_table: .asciz "SESSION\tSTATE\tSIZE\tWINDOW\n"
.Lsa_tab: .asciz "\t"
.Lsa_running: .asciz "running"
.Lsa_exited: .asciz "exited"
.Lsa_attached: .asciz "attached"
.Lsa_detached: .asciz "detached"
.Lsa_empty: .asciz "No ztty sessions.\n"
.Lsa_help_text: .ascii "Usage: ztty attach [--observe|--takeover] [--backend auto|x11|wayland|terminal] [--expected JSON] NAME\n       ztty attach [--list]\n       ztty mux attach [--observe|--takeover] [--expected JSON] NAME [-- COMMAND...]\n       ztty mux resolve [--observe] [--geometry COLSxROWS] [--expected JSON] NAME [-- COMMAND...]\n       ztty attach --terminal [--observe|--takeover] [--expected JSON] NAME\n       ztty mux list | close NAME\nresolve returns the persistent session identity; --expected never creates a session.\nCtrl+] detaches a terminal view and preserves its real PTY.\n"
.Lsa_help_end:
.section .bss
.balign 8
session_view_command: .skip 8
.skip 8 # preserve ordinary-state offsets; expected is in the reserved hot page
.Lsa_resolve_only: .skip 4
session_view_is_mux: .skip 4
.Lsa_selector: .skip 8
.pushsection .bss.hot_extra.ssh_expected,"aw",@nobits
.balign 8
session_view_expected: .skip 8
.popsection
.section .note.GNU-stack,"",@progbits
