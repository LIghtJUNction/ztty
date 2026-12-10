.include "session.inc"
.include "session_view.inc"
.include "mcp-wire/json.inc"
.include "session_workspace.inc"
.section .text
.globl session_view_connect,session_view_lock,session_view_unlock,session_mux_resolve
.globl session_view_acquire,session_view_release,session_view_frame
.globl session_open_proc_fd,session_view_selector,session_view_actor
.weak graphics_frame_read,gfx_revision
.macro vc_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
.macro vc_field label
    mov %rbx,%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lvc_bad
.endm

# Resolve/create uses the same mux actor and lookup rules without acquiring input.
# The ephemeral owner dies when this command returns; attach takes its dead lease.
.pushsection .ztty.optional_text.ssh_resolve,"ax",@progbits
session_mux_resolve: # selector,flags -> CLI status; stdout is structured info
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    lea session_view_state(%rip),%rdi
    xor %eax,%eax
    mov $V_SIZE/8,%ecx
    rep stosq
    mov %r12d,session_view_state+V_FLAGS(%rip)
    mov initial_cols(%rip),%eax
    mov %eax,session_view_state+V_COLS(%rip)
    mov initial_rows(%rip),%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    lea session_view_selector(%rip),%rdi
    mov %rbx,%rsi
    mov $4096,%edx
    call session_copy_z
    test %rax,%rax
    js 1f
    movl $1,.Lvc_resolve_only(%rip)
    call session_view_connect
    movl $0,.Lvc_resolve_only(%rip)
    test %eax,%eax
    jns 2f
1:  mov $1,%eax
2:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
.popsection

session_view_connect:
    push %rbx
    push %r12
    push %r13
    mov $39,%eax
    syscall
    mov %eax,session_view_state+V_PID(%rip)
    mov %eax,%edi
    call session_process_start
    mov %rax,session_view_state+V_START(%rip)
    mov session_view_state+V_FLAGS(%rip),%eax
    test $VF_TERMINAL,%eax
    jz 1f
    call mcp_json_begin
    vc_text .Lvc_mux_prefix
    mov session_view_state+V_PID(%rip),%edi
    call mcp_json_u64
    mov $58,%edi
    call mcp_json_byte
    mov session_view_state+V_START(%rip),%rdi
    call mcp_json_u64
    lea session_view_actor(%rip),%rdi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rcx
    cmp $128,%rcx
    ja .Lvc_bad
    rep movsb
    movb $0,(%rdi)
    lea session_view_actor(%rip),%rax
    mov %rax,session_client_actor(%rip)
    lea .Lvc_mux_origin(%rip),%rax
    mov %rax,session_client_origin(%rip)
    jmp 2f
1:  lea .Lvc_local(%rip),%rax
    mov %rax,session_client_actor(%rip)
    mov %rax,session_client_origin(%rip)
    lea session_view_actor(%rip),%rdi
    mov %rax,%rsi
    mov $129,%edx
    call session_copy_z
2:  movl $0,.Lvc_created(%rip)
.Lvc_lookup:
    call mcp_json_begin
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jz 21f
    cmpl $0,.Lvc_resolve_only(%rip)
    je 21f
    vc_text .Lvc_info_request
    jmp 22f
21: vc_text .Lvc_view_request
22: lea session_view_selector(%rip),%rdi
    call mcp_json_quote_z
    xor %edi,%edi
    call .Lvc_exchange
    mov %rax,%r12
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jnz .Lvc_map
    cmpl $0,.Lvc_created(%rip)
    jne .Lvc_report
    mov session_view_state+V_FLAGS(%rip),%eax
    test $VF_OBSERVE,%eax
    jnz .Lvc_report
    test $VF_CREATE,%eax
    jz .Lvc_report
    movl $1,.Lvc_created(%rip)
    call .Lvc_create
    jmp .Lvc_lookup
.Lvc_map:
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jz 23f
    cmpl $0,.Lvc_resolve_only(%rip)
    je 23f
    mov %r12,%rdi
    call session_cli_print
    jmp .Lvc_return
23: mov %rax,%rbx
    vc_field .Lvc_broker_key
    cmp $2147483647,%rax
    ja .Lvc_bad
    mov %eax,session_view_state+V_SHARED_PID(%rip)
    vc_field .Lvc_fd_key
    cmp $2147483647,%rax
    ja .Lvc_bad
    mov %eax,%r13d
    vc_field .Lvc_id_key
    mov %rax,session_view_state+V_ID(%rip)
    vc_field .Lvc_offset_key
    cmp $REGISTRY_HEADER,%rax
    jb .Lvc_bad
    cmp $REGISTRY_SIZE-SESSION_SIZE,%rax
    ja .Lvc_bad
    mov %rax,%r12
    sub $REGISTRY_HEADER,%rax
    test $SESSION_SIZE-1,%eax
    jnz .Lvc_bad
    mov session_view_state+V_SHARED_PID(%rip),%edi
    mov %r13d,%esi
    mov $2,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Lvc_bad
    mov %eax,session_view_state+V_REGFD(%rip)
    mov %eax,session_registry_fd(%rip)
    mov %eax,%r8d
    xor %edi,%edi
    mov $REGISTRY_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lvc_bad
    mov %rax,session_registry(%rip)
    movl $1,session_view_state+V_REGOWN(%rip)
    movabs $0x315353455954545a,%rdx
    cmp %rdx,R_MAGIC(%rax)
    jne .Lvc_bad
    cmpl $1,R_VERSION(%rax)
    jne .Lvc_bad
    mov session_view_state+V_SHARED_PID(%rip),%edx
    cmp R_PID(%rax),%edx
    jne .Lvc_bad
    add %r12,%rax
    mov %rax,session_view_state+V_SLOT(%rip)
    call session_view_lock
    test %eax,%eax
    js .Lvc_bad
    mov session_view_state+V_SLOT(%rip),%rbx
    mov S_COLS(%rbx),%eax
    mov %eax,session_view_state+V_COLS(%rip)
    mov S_ROWS(%rbx),%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    lea session_view_selector(%rip),%rdi
    lea S_URI(%rbx),%rsi
    mov $256,%edx
    call session_copy_z
    call session_view_unlock
    call session_view_acquire
    jmp .Lvc_return
.Lvc_report:
    mov %r12,%rdi
    call session_cli_print
    mov $-1,%eax
    jmp .Lvc_return
.Lvc_bad:
    mov $-22,%eax
.Lvc_return:
    movq $0,session_view_expected(%rip)
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lvc_exchange:
    push %rbx
    mov %edi,%ebx
    cmpq $0,session_view_expected(%rip)
    je 1f
    vc_text .Lvc_expected_field
    mov session_view_expected(%rip),%rdi
    call mcp_json_z
1:  mov %ebx,%edi
    pop %rbx
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    jmp session_exchange
.Lvc_create:
    push %rbx
    call mcp_json_begin
    vc_text .Lvc_create_request
    lea session_view_selector(%rip),%rdi
    call mcp_json_quote_z
    vc_text .Lvc_cols
    mov session_view_state+V_COLS(%rip),%edi
    call mcp_json_u64
    vc_text .Lvc_rows
    mov session_view_state+V_ROWS(%rip),%edi
    call mcp_json_u64
    call session_theme_json
    vc_text .Lvc_cwd
    mov $79,%eax
    lea .Lvc_cwd_buffer(%rip),%rdi
    mov $4096,%esi
    syscall
    test %rax,%rax
    js 9f
    lea .Lvc_cwd_buffer(%rip),%rdi
    call mcp_json_quote_z
    mov session_view_command(%rip),%rbx
    test %rbx,%rbx
    je 3f
    vc_text .Lvc_command
1:  mov (%rbx),%rdi
    call mcp_json_quote_z
    add $8,%rbx
    cmpq $0,(%rbx)
    je 2f
    mov $44,%edi
    call mcp_json_byte
    jmp 1b
2:  mov $93,%edi
    call mcp_json_byte
3:  mov $1,%edi
    call .Lvc_exchange
9:  pop %rbx
    ret

session_view_lock:
    push %rbx
    mov session_view_state+V_SLOT(%rip),%rbx
    test %rbx,%rbx
    jz 2f
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js 3f
    cmpl $2,S_USED(%rbx)
    jne 1f
    mov session_view_state+V_ID(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne 1f
    xor %eax,%eax
    jmp 3f
1:  lea S_LOCK(%rbx),%rdi
    call session_unlock
2:  mov $-2,%eax
3:  pop %rbx
    ret
session_view_unlock:
    mov session_view_state+V_SLOT(%rip),%rdi
    add $S_LOCK,%rdi
    jmp session_unlock

# Native windows only type while the local actor owns input. Mux terminals
# take a unique process lease, with explicit takeover or a dead-lease check.
session_view_acquire:
    push %rbx
    push %r12
    call session_view_lock
    test %eax,%eax
    js .Lva_return_view
    mov session_view_state+V_SLOT(%rip),%rbx
    mov session_view_state+V_FLAGS(%rip),%r12d
    test $VF_OBSERVE,%r12d
    jnz .Lva_observe_view
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lva_owned_view
    test $VF_TAKEOVER,%r12d
    jnz .Lva_take_view
    test $VF_TERMINAL,%r12d
    jz .Lva_observe_view
    cmpb $0,S_OWNER(%rbx)
    je .Lva_take_view
    test $VF_LAUNCHED,%r12d
    jz 1f
    lea S_OWNER(%rbx),%rdi
    lea .Lvc_local(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lva_take_view
1:  cmpl $0x3a78756d,S_OWNER(%rbx)
    jne .Lva_denied_view
    lea S_OWNER+4(%rbx),%rdi
    call parse_uint
    test %rax,%rax
    jle .Lva_denied_view
    cmpb $58,(%rdx)
    jne .Lva_denied_view
    mov %eax,.Lvc_old_owner_pid(%rip)
    lea 1(%rdx),%rdi
    call session_parse_u64
    cmp $-1,%rax
    je .Lva_denied_view
    cmpb $0,(%rdx)
    jne .Lva_denied_view
    mov %rax,%r12
    mov .Lvc_old_owner_pid(%rip),%edi
    call session_process_start
    cmp %r12,%rax
    je .Lva_denied_view
.Lva_take_view:
    mov %rbx,%rdi
    mov $SESSION_CMD_CANCEL_INPUT,%esi
    call session_request
    test %eax,%eax
    js .Lva_denied_view
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    mov $129,%edx
    call session_copy_z
    incq S_CONTROL_EPOCH(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
.Lva_owned_view:
    movl $0,session_view_state+V_READONLY(%rip)
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    je .Lva_success_view
    movl $1,session_view_state+V_OWNS(%rip)
    jmp .Lva_success_view
.Lva_observe_view:
    movl $1,session_view_state+V_READONLY(%rip)
.Lva_success_view:
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jne 4f
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    test %rax,%rax
    je 4f
    cmp S_VIEW_TOKEN(%rbx),%rax
    jne 4f
    mov session_view_state+V_READONLY(%rip),%eax
    mov %eax,S_VIEW_READONLY(%rbx)
    testl $VF_TAKEOVER,session_view_state+V_FLAGS(%rip)
    je 4f
    movl $0,S_VIEW_OBSERVE(%rbx)
    andl $~VF_OBSERVE,S_VIEW_FLAGS(%rbx)
4:
    call session_view_unlock
    xor %eax,%eax
    jmp .Lva_return_view
.Lva_denied_view:
    call session_view_unlock
    mov $2,%edi
    lea .Lvc_owner_error(%rip),%rsi
    mov $.Lvc_owner_error_end-.Lvc_owner_error,%edx
    call write_all
    mov $-13,%eax
.Lva_return_view:
    pop %r12
    pop %rbx
    ret

session_view_release:
    push %rbx
    cmpl $0,session_view_state+V_OWNS(%rip)
    je 3f
    call session_view_lock
    test %eax,%eax
    js 3f
    mov session_view_state+V_SLOT(%rip),%rbx
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 2f
    movb $0,S_OWNER(%rbx)
    incq S_CONTROL_EPOCH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CANCEL_INPUT,%esi
    call session_request
2:  call session_view_unlock
3:  pop %rbx
    ret

# Open a separate file description so each frontend has an independent seek
# offset. The slot mutex remains held until both text and graphics import.
session_view_frame:
    push %rbx
    push %r12
    push %r13
    call session_workspace_model_forget
    call session_view_lock
    test %eax,%eax
    js .Lvf_return
    mov session_view_state+V_SLOT(%rip),%rbx
    mov session_view_state+V_LASTREV(%rip),%rax
    btr $63,%rax
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    je 1f
    bts $63,%rax
1:  mov %rax,S_ARG0(%rbx)
    mov session_view_state+V_LASTGFX(%rip),%rax
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 11f
    xor %eax,%eax
11:
    mov %rax,S_ARG1(%rbx)
    mov session_view_state+V_HISTORY(%rip),%eax
    mov %eax,S_LENGTH(%rbx)
    mov session_view_state+V_ANCHOR(%rip),%rax
    mov %rax,S_INPUT(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_FRAME,%esi
    call session_request
    test %eax,%eax
    js .Lvf_unlock_error
    mov S_ARG0(%rbx),%rax
    mov %rax,.Lvf_revision(%rip)
    mov S_WORKER(%rbx),%edi
    mov S_FRAME_FD(%rbx),%esi
    xor %edx,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Lvf_unlock_error
    mov %eax,%r12d
    mov %eax,%edi
    call term_frame_import
    test %eax,%eax
    js .Lvf_close_error
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 12f
    mov %r12d,%edi
    xor %esi,%esi
    mov $1,%edx
    mov $8,%eax
    syscall
    test %rax,%rax
    js .Lvf_close_error
    mov %rax,%r13
12:
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jne 3f
    lea graphics_frame_read(%rip),%rax
    test %rax,%rax
    je 3f
    mov %r12d,%edi
    call *%rax
    test %eax,%eax
    js .Lvf_close_error
    lea gfx_revision(%rip),%rax
    test %rax,%rax
    je 3f
    mov (%rax),%rax
    mov %rax,session_view_state+V_LASTGFX(%rip)
3:  mov .Lvf_revision(%rip),%rax
    mov %rax,session_view_state+V_LASTREV(%rip)
    movl $1,session_view_state+V_VALID(%rip)
    movl $0,session_view_state+V_FAILURES(%rip)
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 31f
    mov %r12d,%edi
    call session_workspace_store_frame
    test %eax,%eax
    js .Lvf_close_error
    mov %r13,%rdi
    call session_workspace_model_bind
31:
    mov %r12d,%edi
    mov $3,%eax
    syscall
    call session_view_unlock
    xor %eax,%eax
    jmp .Lvf_return
.Lvf_close_error:
    mov %r12d,%edi
    mov $3,%eax
    syscall
.Lvf_unlock_error:
    call session_workspace_model_forget
    movl $0,session_view_state+V_VALID(%rip)
    movq $0,session_view_state+V_LASTGFX(%rip)
    call session_view_unlock
    mov $-5,%eax
.Lvf_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

session_open_proc_fd:
    push %rbx
    push %r12
    mov %esi,%r12d
    mov %edx,%ebx
    or $0x80000,%ebx
    push %rdi
    lea .Lvf_proc_path(%rip),%rdi
    lea .Lvf_proc_prefix(%rip),%rsi
    mov $6,%ecx
    rep movsb
    mov %rdi,%rsi
    pop %rdi
    call session_decimal
    lea .Lvf_proc_path+6(%rip),%rdi
    add %rax,%rdi
    lea .Lvf_fd_prefix(%rip),%rsi
    mov $4,%ecx
    rep movsb
    mov %rdi,%rsi
    mov %r12d,%edi
    call session_decimal
    mov $2,%eax
    lea .Lvf_proc_path(%rip),%rdi
    mov %ebx,%esi
    xor %edx,%edx
    syscall
    pop %r12
    pop %rbx
    ret
.section .rodata
.Lvc_mux_prefix: .asciz "mux:"
.Lvc_mux_origin: .asciz "mux"
.Lvc_local: .asciz "local"
.Lvc_view_request: .asciz "{\"op\":\"__view\",\"session\":"
.Lvc_info_request: .asciz "{\"op\":\"info\",\"session\":"
.Lvc_expected_field: .asciz ",\"expected_session\":"
.Lvc_create_request: .asciz "{\"op\":\"create\",\"name\":"
.Lvc_cols: .asciz ",\"cols\":"
.Lvc_rows: .asciz ",\"rows\":"
.Lvc_cwd: .asciz ",\"cwd\":"
.Lvc_command: .asciz ",\"command\":["
.Lvc_broker_key: .asciz "broker_pid"
.Lvc_fd_key: .asciz "shared_fd"
.Lvc_id_key: .asciz "id"
.Lvc_offset_key: .asciz "offset"
.Lvc_owner_error: .ascii "ztty: input control already has an owner; use --observe or --takeover\n"
.Lvc_owner_error_end:
.Lvf_proc_prefix: .ascii "/proc/"
.Lvf_fd_prefix: .ascii "/fd/"
.section .bss
.balign 8
    .skip 4096 # Selector now owns the consumed CLI input scratch.
    .skip 137 # Complete state span lives in .bss.hot_extra.
.Lvc_cwd_buffer: .skip 4096
.Lvf_proc_path: .skip 64
.Lvf_revision: .skip 8
.Lvc_resolve_only: .skip 4
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_extra_view_actor_begin:
session_view_actor: .skip 129
.Lvc_created: .skip 4
.Lvc_old_owner_pid: .skip 4
.Lhot_extra_view_actor_end:
.if .Lhot_extra_view_actor_end-.Lhot_extra_view_actor_begin != 137
.error "hot view_actor span changed"
.endif
