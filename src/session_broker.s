.include "session.inc"
.include "mcp-wire/json.inc"
.weak session_watch_request,session_terminal_frame_request
.weak session_reload_request,session_reload_broker_tick
.section .text
.globl session_start_server,session_broker_dispatch,session_info_json
.globl session_request_root,session_selected,session_actor,session_origin
.globl session_held_lock
.globl session_valid_actor,session_client_fd
.set session_valid_actor,.Lsb_valid_actor
.set session_client_fd,.Lsb_client_fd
.globl session_broker_resume,session_broker_signal_fd
.set session_broker_resume,.Lsb_accept_loop
.set session_broker_signal_fd,.Lsb_signal_fd

.macro jtext label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
.macro req label
    mov session_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm
.macro op label,target
    mov .Lsb_operation(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne \target
.endm

session_start_server:
    push %rbx
    call session_address_init
    test %rax,%rax
    js 9f
    mov $41,%eax
    movzwl session_address_family(%rip),%edi
    mov $0x80801,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js 9f
    mov %eax,%ebx
    mov $49,%eax
    mov %ebx,%edi
    lea session_address(%rip),%rsi
    mov session_address_length(%rip),%edx
    syscall
    test %rax,%rax
    js 7f
    mov $57,%eax
    syscall
    test %rax,%rax
    js 7f
    jz .Lsb_daemon
    mov $3,%eax
    mov %ebx,%edi
    syscall
    xor %eax,%eax
9:  pop %rbx
    ret
7:  mov %rax,%r8
    mov $3,%eax
    mov %ebx,%edi
    syscall
    mov %r8,%rax
    cmp $-98,%rax
    jne 9b
    xor %eax,%eax
    jmp 9b

.Lsb_daemon:
    mov %ebx,session_listener(%rip)
    # The launcher keeps its request in its private address space. This daemon
    # only accepts future requests; responses are produced by per-client peers.
    call mcp_json_discard_output_scratch
    # Unix stream peer credentials are captured by listen(). The long-lived
    # broker must call it after fork so SO_PEERCRED names R_PID, not a launcher
    # that may already have exited. bind() still reserves the address first.
    mov $50,%eax
    mov %ebx,%edi
    mov $128,%esi
    syscall
    test %rax,%rax
    js .Lsb_daemon_fail
    mov $112,%eax
    syscall
    # A cold broker may be forked by MCP's request worker. It must not retain
    # that worker's response pipes or any unrelated caller descriptors.
    cmp $3,%ebx
    jbe 0f
    mov $436,%eax
    mov $3,%edi
    lea -1(%rbx),%esi
    xor %edx,%edx
    syscall
0:  mov $436,%eax
    lea 1(%rbx),%edi
    mov $-1,%esi
    xor %edx,%edx
    syscall
    mov $157,%eax
    mov $36,%edi
    mov $1,%esi
    syscall
    mov $2,%eax
    lea .Lsb_devnull(%rip),%rdi
    mov $2,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lsb_daemon_fail
    mov %eax,%r12d
    xor %r13d,%r13d
1:  mov $33,%eax
    mov %r12d,%edi
    mov %r13d,%esi
    syscall
    inc %r13d
    cmp $3,%r13d
    jb 1b
    cmp $3,%r12d
    jb 2f
    mov $3,%eax
    mov %r12d,%edi
    syscall
2:  mov $319,%eax
    lea .Lsb_memfd(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    js .Lsb_daemon_fail
    mov %eax,session_registry_fd(%rip)
    mov %eax,%edi
    mov $REGISTRY_SIZE,%esi
    mov $77,%eax
    syscall
    test %rax,%rax
    js .Lsb_daemon_fail
    mov $9,%eax
    xor %edi,%edi
    mov $REGISTRY_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    mov session_registry_fd(%rip),%r8d
    xor %r9d,%r9d
    syscall
    cmp $-4095,%rax
    jae .Lsb_daemon_fail
    mov %rax,session_registry(%rip)
    mov %rax,%r12
    movabs $0x315353455954545a,%rdx
    mov %rdx,R_MAGIC(%r12)
    movl $1,R_VERSION(%r12)
    movq $1,R_NEXT_ID(%r12)
    mov $39,%eax
    syscall
    mov %eax,R_PID(%r12)
    mov session_registry_fd(%rip),%eax
    mov %eax,R_DATA_FD(%r12)
    mov session_listener(%rip),%eax
    mov %eax,R_LISTEN_FD(%r12)
    # SIGCHLD is drained in the listener loop; TERM closes only owned workers.
    mov $14,%eax
    xor %edi,%edi
    lea .Lsb_signals(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $289,%eax
    mov $-1,%edi
    lea .Lsb_signals(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    test %rax,%rax
    js .Lsb_daemon_fail
    mov %eax,.Lsb_signal_fd(%rip)
.Lsb_accept_loop:
    mov $61,%eax
    mov $-1,%edi
    lea .Lsb_wait_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle .Lsb_poll
    lea .Lsb_peers(%rip),%rdi
    mov $192,%ecx
1:  cmp (%rdi),%eax
    jne 2f
    movl $0,(%rdi)
    jmp .Lsb_accept_loop
2:  add $4,%rdi
    loop 1b
    jmp .Lsb_accept_loop
.Lsb_poll:
    mov session_listener(%rip),%eax
    mov %eax,.Lsb_pollfds(%rip)
    movl $1,.Lsb_pollfds+4(%rip)
    mov .Lsb_signal_fd(%rip),%eax
    mov %eax,.Lsb_pollfds+8(%rip)
    movl $1,.Lsb_pollfds+12(%rip)
    mov $7,%eax
    lea .Lsb_pollfds(%rip),%rdi
    mov $2,%esi
    mov $-1,%edx
    syscall
    cmp $-4,%rax
    je .Lsb_accept_loop
    test %rax,%rax
    js .Lsb_stop
    testw $1,.Lsb_pollfds+14(%rip)
    jz .Lsb_accept
3:  xor %eax,%eax
    mov .Lsb_signal_fd(%rip),%edi
    lea .Lsb_signal_event(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne .Lsb_accept
    cmpl $17,.Lsb_signal_event(%rip)
    je 3b
    cmpl $12,.Lsb_signal_event(%rip)
    jne .Lsb_stop
    lea session_reload_broker_tick(%rip),%rax
    test %rax,%rax
    jz 3b
    call *%rax
    jmp 3b
.Lsb_accept:
    testw $1,.Lsb_pollfds+6(%rip)
    jz .Lsb_accept_loop
    mov $288,%eax
    mov session_listener(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    mov $0x80000,%r10d
    syscall
    test %rax,%rax
    js .Lsb_accept_loop
    mov %eax,%r12d
    lea .Lsb_peers(%rip),%r13
    mov $192,%ecx
1:  cmpl $0,(%r13)
    je 2f
    add $4,%r13
    loop 1b
    jmp .Lsb_drop
2:  cmpw $1,session_address_family(%rip)
    jne 3f
    movl $12,.Lsb_credential_size(%rip)
    mov $55,%eax
    mov %r12d,%edi
    mov $1,%esi
    mov $17,%edx
    lea .Lsb_credentials(%rip),%r10
    lea .Lsb_credential_size(%rip),%r8
    syscall
    test %rax,%rax
    js .Lsb_drop
    mov $102,%eax
    syscall
    cmp .Lsb_credentials+4(%rip),%eax
    jne .Lsb_drop
3:  mov %r12d,%edi
    call session_socket_timeouts
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lsb_drop
    jz .Lsb_peer
    mov %eax,(%r13)
.Lsb_drop:
    mov $3,%eax
    mov %r12d,%edi
    syscall
    jmp .Lsb_accept_loop
.Lsb_peer:
    mov $3,%eax
    mov session_listener(%rip),%edi
    syscall
    mov $3,%eax
    mov .Lsb_signal_fd(%rip),%edi
    syscall
    mov $14,%eax
    mov $2,%edi
    lea .Lsb_zero_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov %r12d,.Lsb_client_fd(%rip)
    mov %r12d,%edi
    lea .Lsb_request_bytes(%rip),%rsi
    mov $JSON_LIMIT,%edx
    call session_read_line
    test %rax,%rax
    jle .Lsb_peer_exit
    lea .Lsb_request_bytes(%rip),%rdi
    mov %rax,%rsi
    call mcp_json_parse
    mov %rax,%rdi
    call session_broker_dispatch
    mov $10,%edi
    call mcp_json_byte
    mov .Lsb_client_fd(%rip),%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call session_send_all
.Lsb_peer_exit:
    xor %edi,%edi
    mov $231,%eax
    syscall
.Lsb_stop:
    mov session_registry(%rip),%r12
    add $REGISTRY_HEADER,%r12
    mov $SESSION_MAX,%r13d
1:  cmpl $0,S_USED(%r12)
    je 2f
    mov S_WORKER(%r12),%edi
    test %edi,%edi
    jle 2f
    mov $15,%esi
    mov $62,%eax
    syscall
2:  add $SESSION_SIZE,%r12
    dec %r13d
    jne 1b
    xor %edi,%edi
    mov $231,%eax
    syscall
.Lsb_daemon_fail:
    mov $1,%edi
    mov $231,%eax
    syscall

# Request tree -> mcp_json_output envelope. Every mutation uses actor and identity.
session_broker_dispatch:
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %rdi,session_request_root(%rip)
    movq $0,session_selected(%rip)
    movq $0,session_held_lock(%rip)
    test %rdi,%rdi
    jz .Lsb_bad_json
    cmpl $J_OBJECT,J_TYPE(%rdi)
    jne .Lsb_bad_json
    cmpq $0,session_token(%rip)
    je 1f
    req .Lkey_token
    mov %rax,%rdi
    mov session_token(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz .Lsb_auth_error
1:  lea .Llocal(%rip),%rax
    mov %rax,session_actor(%rip)
    mov %rax,session_origin(%rip)
    req .Lkey_actor
    test %rax,%rax
    je 2f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsb_invalid
    mov J_DATA(%rax),%rdi
    mov J_LENGTH(%rax),%esi
    mov $128,%edx
    call .Lsb_valid_actor
    test %eax,%eax
    jz .Lsb_invalid
    req .Lkey_actor
    mov J_DATA(%rax),%rax
    mov %rax,session_actor(%rip)
2:  req .Lkey_origin
    test %rax,%rax
    je 3f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsb_invalid
    mov J_LENGTH(%rax),%ecx
    cmp $1,%ecx
    jb .Lsb_invalid
    cmp $128,%ecx
    ja .Lsb_invalid
    mov J_DATA(%rax),%rax
    xor %edx,%edx
21: movzbl (%rax,%rdx),%esi
    cmp $33,%esi
    jb .Lsb_invalid
    cmp $126,%esi
    ja .Lsb_invalid
    inc %edx
    cmp %ecx,%edx
    jb 21b
    mov %rax,session_origin(%rip)
3:  req .Lkey_op
    mov %rax,.Lsb_operation(%rip)
    op .Lop_list,.Lsb_list
    op .Lop_create,.Lsb_create
    op .Lop_ping,.Lsb_ping
    op .Lop_reload,.Lsb_reload
    op .Lop_restore_layout,.Lsb_restore_layout
    call .Lsb_select
    test %rax,%rax
    jz .Lsb_missing
    mov %rax,%rbx
    mov %rax,session_selected(%rip)
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lsb_busy
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    cmpl $2,S_USED(%rbx)
    jne .Lsb_missing
    call .Lsb_expected
    test %eax,%eax
    jz .Lsb_identity_error
    op .Lop_info,.Lsb_info
    op .Lop_read,.Lsb_read
    op .Lop_control,.Lsb_control
    op .Lop_commands,.Lsb_commands
    op .Lop_command_read,.Lsb_command_read
    op .Lop_watch,.Lsb_watch
    op .Lop_terminal_frame,.Lsb_terminal_frame
    op .Lop_view,.Lsb_view
    op .Lop_detach,.Lsb_detach
    op .Lop_workspace_action,.Lsb_workspace
    op .Lop_save_layout,.Lsb_workspace
    op .Lop_workspace_add,.Lsb_workspace
    op .Lop_workspace_release,.Lsb_workspace
    op .Lop_workspace_move,.Lsb_workspace
    op .Lop_workspace_focus,.Lsb_workspace
    # Shared mutation gate. Read-only views never gain control implicitly.
    lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsb_control_error
    op .Lop_write,.Lsb_write
    op .Lop_resize,.Lsb_resize
    op .Lop_rename,.Lsb_rename
    op .Lop_close,.Lsb_close
    op .Lop_ui_action,.Lsb_ui_action
    jmp .Lsb_invalid
.Lsb_ui_action:
    mov %rbx,%rdi
    call session_ui_request
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_return
.Lsb_reload:
    lea session_reload_request(%rip),%rax
    test %rax,%rax
    jz .Lsb_invalid
    mov session_request_root(%rip),%rdi
    call *%rax
    test %rax,%rax
    js .Lsb_worker_error
    jmp .Lsb_return
.Lsb_restore_layout:
    mov session_request_root(%rip),%rdi
    call session_workspace_restore_request
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_return
.Lsb_workspace:
    mov %rbx,%rdi
    call session_workspace_broker_request
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_return
.Lsb_ping:
    call .Lsb_ok
    jtext .Lping_body
    jmp .Lsb_success_end
.Lsb_info:
    mov %rbx,%rdi
    mov $SESSION_CMD_SCREEN,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
    call .Lsb_ok
    mov %rbx,%rdi
    call session_info_json
    jmp .Lsb_success_end
.Lsb_ok:
    call mcp_json_begin
    jtext .Lok_prefix
    ret
.Lsb_success_end:
    mov $125,%edi
    call mcp_json_byte
    jmp .Lsb_return
.Lsb_return:
    mov session_held_lock(%rip),%rdi
    test %rdi,%rdi
    je 1f
    call session_unlock
    movq $0,session_held_lock(%rip)
1:  add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lsb_error:
    mov %rdi,%r12
    call mcp_json_begin
    jtext .Lerror_prefix
    mov %r12,%rdi
    call mcp_json_quote_z
    mov $125,%edi
    call mcp_json_byte
    jmp .Lsb_return
.Lsb_bad_json: lea .Lerr_json(%rip),%rdi; jmp .Lsb_error
.Lsb_auth_error: lea .Lerr_auth(%rip),%rdi; jmp .Lsb_error
.Lsb_invalid: lea .Lerr_invalid(%rip),%rdi; jmp .Lsb_error
.Lsb_missing: lea .Lerr_missing(%rip),%rdi; jmp .Lsb_error
.Lsb_busy: lea .Lerr_busy(%rip),%rdi; jmp .Lsb_error
.Lsb_identity_error:
    op .Lop_read,.Lsb_read_identity_error
    lea .Lerr_identity(%rip),%rdi
    jmp .Lsb_error
.Lsb_read_identity_error:
    lea .Lerr_read_identity(%rip),%rdi
    jmp .Lsb_error
.Lsb_control_error: lea .Lerr_control(%rip),%rdi; jmp .Lsb_error
.Lsb_worker_error: lea .Lerr_worker(%rip),%rdi; jmp .Lsb_error

.Lsb_valid_actor:
    test %esi,%esi
    jz 5f
    cmp %edx,%esi
    ja 5f
    cmp $64,%edx
    jne 0f
    cmp $1,%esi
    jne 6f
    cmpb $'.',(%rdi)
    je 5f
6:  cmp $2,%esi
    jne 0f
    cmpw $0x2e2e,(%rdi)
    je 5f
0:
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%eax
    cmp $48,%eax
    jb 2f
    cmp $57,%eax
    jbe 4f
    cmp $65,%eax
    jb 2f
    cmp $90,%eax
    jbe 4f
    cmp $97,%eax
    jb 2f
    cmp $122,%eax
    jbe 4f
2:  cmp $46,%eax
    je 4f
    cmp $95,%eax
    je 4f
    cmp $45,%eax
    je 4f
    cmp $58,%eax
    jne 5f
    cmp $64,%edx
    je 5f
4:  inc %ecx
    cmp %esi,%ecx
    jb 1b
    mov $1,%eax
    ret
5:  xor %eax,%eax
    ret

# Resolve numeric IDs, immutable canonical URIs, or unambiguous short names.
.Lsb_select:
    push %rbx
    push %r12
    push %r13
    req .Lkey_session
    test %rax,%rax
    je 8f
    cmpl $J_STRING,J_TYPE(%rax)
    jne 8f
    mov %rax,%r12
    mov session_registry(%rip),%rbx
    add $REGISTRY_HEADER,%rbx
    mov $SESSION_MAX,%r13d
    movq $0,.Lsb_found(%rip)
1:  cmpl $2,S_USED(%rbx)
    jne 6f
    mov %r12,%rdi
    lea S_URI(%rbx),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 7f
    mov S_ID(%rbx),%rdi
    lea .Lsb_id_text(%rip),%rsi
    call session_decimal
    mov %r12,%rdi
    lea .Lsb_id_text(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 7f
    mov %r12,%rdi
    lea S_NAME(%rbx),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz 6f
    cmpq $0,.Lsb_found(%rip)
    jne 8f
    mov %rbx,.Lsb_found(%rip)
6:  add $SESSION_SIZE,%rbx
    dec %r13d
    jne 1b
    mov .Lsb_found(%rip),%rax
    jmp 9f
7:  mov %rbx,%rax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret
.Lsb_expected:
    push %r12
    req .Lkey_expected
    test %rax,%rax
    je 7f
    mov %rax,%r12
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne 8f
    cmpl $4,J_LENGTH(%rax)
    jne 8f
    mov %r12,%rdi
    lea .Lkey_uri(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    lea S_URI(%rbx),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz 8f
    mov %r12,%rdi
    lea .Lkey_id(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz 8f
    cmp S_ID(%rbx),%rax
    jne 8f
    mov %r12,%rdi
    lea .Lkey_created(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz 8f
    cmp S_CREATED(%rbx),%rax
    jne 8f
    mov %r12,%rdi
    lea .Lkey_broker_pid(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz 8f
    mov session_registry(%rip),%rdx
    mov R_PID(%rdx),%edx
    cmp %rdx,%rax
    jne 8f
7:  mov $1,%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r12
    ret

# Wait once on a locked slot. rdi=slot, esi=observed S_CHANGE,
# rdx=absolute monotonic deadline in ms. Sample S_CHANGE before checking
# the caller's predicate so a concurrent worker update cannot be missed.
# eax=1 recheck, 0 expired, -1 cancelled. The broker releases any lock
# recorded in session_held_lock, including on cancellation after relocking.
.globl session_wait_change
session_wait_change:
    push %rbx
    push %r12
    push %r13
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %rdx,%r13
    call monotonic_ms
    sub %rax,%r13
    jle .Lwait_expired
    # Bound cancellation latency when an idle client disconnects.
    mov $100,%eax
    cmp %rax,%r13
    cmova %rax,%r13
    imul $1000000,%r13,%rax
    movq $0,(%rsp)
    mov %rax,8(%rsp)
    mov S_ID(%rbx),%r13
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi                      # FUTEX_WAIT, shared across processes
    mov %r12d,%edx
    mov %rsp,%r10
    mov $202,%eax
    syscall
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwait_cancel
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    cmp S_ID(%rbx),%r13
    jne .Lwait_cancel
    cmpl $2,S_USED(%rbx)
    jne .Lwait_cancel
    mov session_client_fd(%rip),%edi
    mov %rsp,%rsi                      # reuse the timespec storage
    mov $1,%edx
    mov $0x42,%r10d                    # MSG_PEEK | MSG_DONTWAIT
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $45,%eax
    syscall
    test %rax,%rax
    jg .Lwait_recheck
    cmp $-11,%rax                      # EAGAIN
    je .Lwait_recheck
    cmp $-4,%rax                       # EINTR
    je .Lwait_recheck
.Lwait_cancel:
    mov $-1,%eax
    jmp .Lwait_return
.Lwait_expired:
    xor %eax,%eax
    jmp .Lwait_return
.Lwait_recheck:
    mov $1,%eax
.Lwait_return:
    add $16,%rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

# Append complete common session metadata; caller may replace closing brace.
session_info_json:
    push %rbx
    mov %rdi,%rbx
    jtext .Linfo_id
    mov S_ID(%rbx),%rdi
    call mcp_json_u64
    jtext .Linfo_created
    mov S_CREATED(%rbx),%rdi
    call mcp_json_u64
    jtext .Linfo_uri
    lea S_URI(%rbx),%rdi
    call mcp_json_quote_z
    jtext .Linfo_name
    lea S_NAME(%rbx),%rdi
    call mcp_json_quote_z
    jtext .Linfo_origin
    lea S_ORIGIN(%rbx),%rdi
    call mcp_json_quote_z
    jtext .Linfo_pid
    mov S_CHILD(%rbx),%edi
    call mcp_json_u64
    jtext .Linfo_broker
    mov session_registry(%rip),%rax
    mov R_PID(%rax),%edi
    call mcp_json_u64
    jtext .Linfo_cols
    mov S_COLS(%rbx),%edi
    call mcp_json_u64
    jtext .Linfo_rows
    mov S_ROWS(%rbx),%edi
    call mcp_json_u64
    jtext .Linfo_running
    mov S_RUNNING(%rbx),%edi
    call mcp_json_true
    jtext .Linfo_exit
    mov S_EXIT(%rbx),%edi
    cmp $-1,%edi
    jne 1f
    jtext .Lnull
    jmp 2f
1:  call mcp_json_u64
2:  jtext .Linfo_eof
    mov S_EOF(%rbx),%edi
    call mcp_json_true
    jtext .Linfo_owner
    cmpb $0,S_OWNER(%rbx)
    je 3f
    lea S_OWNER(%rbx),%rdi
    call mcp_json_quote_z
    jmp 4f
3:  jtext .Lnull
4:  jtext .Linfo_title
    lea S_TITLE(%rbx),%rdi
    call mcp_json_quote_z
    jtext .Linfo_attached
    mov S_ATTACH(%rbx),%edi
    call mcp_json_true
    mov %rbx,%rdi
    call session_view_metadata
    pop %rbx
    ret

.Lsb_list:
    call .Lsb_ok
    jtext .Llist_prefix
    mov session_registry(%rip),%rbx
    add $REGISTRY_HEADER,%rbx
    mov $SESSION_MAX,%r12d
    xor %r13d,%r13d
1:  cmpl $2,S_USED(%rbx)
    jne 4f
    req .Lkey_filter
    test %rax,%rax
    je 2f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsb_invalid
    cmpl $256,J_LENGTH(%rax)
    ja .Lsb_invalid
    mov %rax,%r14
    lea S_NAME(%rbx),%rdi
    mov J_DATA(%r14),%rsi
    call .Lsb_contains
    test %eax,%eax
    jnz 2f
    lea S_URI(%rbx),%rdi
    mov J_DATA(%r14),%rsi
    call .Lsb_contains
    test %eax,%eax
    jz 4f
2:  test %r13d,%r13d
    jz 3f
    mov $44,%edi
    call mcp_json_byte
3:  mov $1,%r13d
    mov %rbx,%rdi
    call session_info_json
4:  add $SESSION_SIZE,%rbx
    dec %r12d
    jne 1b
    jtext .Llist_broker
    mov session_registry(%rip),%rax
    mov R_PID(%rax),%edi
    call mcp_json_u64
    mov $125,%edi
    call mcp_json_byte
    jmp .Lsb_success_end
.Lsb_contains:
    cmpb $0,(%rsi)
    je 4f
1:  cmpb $0,(%rdi)
    je 5f
    xor %ecx,%ecx
2:  mov (%rsi,%rcx),%al
    test %al,%al
    jz 4f
    cmp (%rdi,%rcx),%al
    jne 3f
    inc %rcx
    jmp 2b
3:  inc %rdi
    jmp 1b
4:  mov $1,%eax
    ret
5:  xor %eax,%eax
    ret

.Lsb_create:
    call session_create_request
    test %rax,%rax
    js .Lsb_create_failed
    mov %rax,%rbx
    call .Lsb_ok
    mov %rbx,%rdi
    call session_info_json
    jmp .Lsb_success_end
.Lsb_create_failed:
    lea .Lerr_create(%rip),%rdi
    jmp .Lsb_error
.Lsb_write:
    mov %rbx,%rdi
    call session_write_request
    jmp .Lsb_return
.Lsb_resize:
    req .Lkey_cols
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsb_invalid
    mov %rax,S_ARG0(%rbx)
    req .Lkey_rows
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsb_invalid
    mov %rax,S_ARG1(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_RESIZE,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_info
.Lsb_control:
    req .Lkey_action
    mov %rax,%r12
    mov %rax,%rdi
    lea .Lacquire(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 1f
    mov %r12,%rdi
    lea .Lrelease(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz .Lsb_invalid
    lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsb_control_error
    movb $0,S_OWNER(%rbx)
    jmp 4f
1:  lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lsb_info
    cmpb $0,S_OWNER(%rbx)
    je 3f
    req .Lkey_takeover
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lsb_takeover_error
    test %eax,%eax
    jz .Lsb_takeover_error
3:  lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    mov $129,%edx
    call session_copy_z
4:  incq S_CONTROL_EPOCH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CANCEL_INPUT,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_info
.Lsb_takeover_error:
    lea .Lerr_takeover(%rip),%rdi
    jmp .Lsb_error
.Lsb_rename:
    req .Lkey_name
    test %rax,%rax
    je .Lsb_invalid
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsb_invalid
    mov %rax,%r12
    mov J_DATA(%rax),%rdi
    mov J_LENGTH(%rax),%esi
    mov $64,%edx
    call .Lsb_valid_actor
    test %eax,%eax
    jz .Lsb_invalid
    mov session_registry(%rip),%rdi
    add $R_LOCK,%rdi
    call session_lock
    test %eax,%eax
    js .Lsb_busy
    mov session_registry(%rip),%r13
    add $REGISTRY_HEADER,%r13
    mov $SESSION_MAX,%r14d
1:  cmp %r13,%rbx
    je 2f
    cmpl $2,S_USED(%r13)
    jne 2f
    lea S_ORIGIN(%rbx),%rdi
    lea S_ORIGIN(%r13),%rsi
    call str_eq
    test %eax,%eax
    jz 2f
    mov %r12,%rdi
    lea S_NAME(%r13),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz .Lsb_rename_conflict
2:  add $SESSION_SIZE,%r13
    dec %r14d
    jne 1b
    lea S_NAME(%rbx),%rdi
    mov J_DATA(%r12),%rsi
    mov $65,%edx
    call session_copy_z
    mov session_registry(%rip),%rdi
    add $R_LOCK,%rdi
    call session_unlock
    jmp .Lsb_info
.Lsb_rename_conflict:
    mov session_registry(%rip),%rdi
    add $R_LOCK,%rdi
    call session_unlock
    jmp .Lsb_create_failed
.Lsb_close:
    movl $3,S_USED(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CLOSE,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
    mov %rbx,%rdi
    mov S_ID(%rbx),%rsi
    call session_wait_child_exit
    test %eax,%eax
    js .Lsb_worker_error
    call .Lsb_ok
    jtext .Lclosed
    jmp .Lsb_success_end
.Lsb_detach:
    mov session_actor(%rip),%rdi
    lea .Llocal(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsb_control_error
    movl $1,S_PERSISTENT(%rbx)
    movl $0,S_ATTACH(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    jmp .Lsb_info
.Lsb_view:
    req .Lkey_completion
    test %rax,%rax
    je 1f
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lsb_invalid
    test %eax,%eax
    jz 1f
    mov %rbx,%rdi
    mov $SESSION_CMD_COMPLETION,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
1:
    call .Lsb_ok
    jtext .Lview_prefix
    mov session_registry(%rip),%rax
    mov R_PID(%rax),%edi
    call mcp_json_u64
    jtext .Lview_fd
    mov session_registry(%rip),%rax
    mov R_DATA_FD(%rax),%edi
    call mcp_json_u64
    jtext .Lview_slot
    mov %rbx,%rdi
    sub session_registry(%rip),%rdi
    call mcp_json_u64
    jtext .Lview_id
    mov S_ID(%rbx),%rdi
    call mcp_json_u64
    jtext .Lview_display
    mov S_VIEW_DISPLAY(%rbx),%rdi
    call mcp_json_u64
    jtext .Lview_attached
    mov S_ATTACH(%rbx),%edi
    call mcp_json_true
    jtext .Lview_worker
    mov S_WORKER(%rbx),%edi
    call mcp_json_u64
    jtext .Lview_completion
    mov S_COMPLETION_FD(%rbx),%edi
    cmp $3,%edi
    jl 2f
    call mcp_json_u64
    jmp 3f
2:  jtext .Lnull
3:
    mov $125,%edi
    call mcp_json_byte
    jmp .Lsb_success_end
.Lsb_read:
    mov %rbx,%rdi
    call session_read_request
    test %rax,%rax
    js .Lsb_read_error
    jmp .Lsb_success_end
.Lsb_read_error:
    lea .Lerr_read(%rip),%rdi
    jmp .Lsb_error
.Lsb_commands:
    mov %rbx,%rdi
    mov $SESSION_CMD_COMMANDS,%esi
    call session_request
    test %eax,%eax
    js .Lsb_worker_error
.Lsb_command_result:
    call .Lsb_ok
    lea S_RESPONSE(%rbx),%rdi
    mov S_RESPONSE_LEN(%rbx),%esi
    call mcp_json_put
    jmp .Lsb_success_end
.Lsb_command_read:
    req .Lkey_command_id
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsb_invalid
    test %rax,%rax
    jz .Lsb_invalid
    mov %rax,S_ARG0(%rbx)
    movq $1,S_ARG1(%rbx)
    movl $65536,S_LENGTH(%rbx)
    req .Lkey_part
    test %rax,%rax
    je 2f
    mov %rax,%r12
    mov %rax,%rdi
    lea .Loutput_part(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 2f
    mov %r12,%rdi
    lea .Linput_part(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz .Lsb_invalid
    movq $0,S_ARG1(%rbx)
2:  req .Lkey_max_bytes
    test %rax,%rax
    je 3f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsb_invalid
    test %rax,%rax
    jz .Lsb_invalid
    cmp $65536,%rax
    ja .Lsb_invalid
    mov %eax,S_LENGTH(%rbx)
3:  mov %rbx,%rdi
    mov $SESSION_CMD_COMMAND_READ,%esi
    call session_request
    test %eax,%eax
    jns .Lsb_command_result
    lea .Lerr_command(%rip),%rdi
    jmp .Lsb_error
.Lsb_watch:
    lea session_watch_request(%rip),%rax
    jmp .Lsb_external_query
.Lsb_terminal_frame:
    lea session_terminal_frame_request(%rip),%rax
.Lsb_external_query:
    test %rax,%rax
    jz .Lsb_invalid
    mov %rbx,%rdi
    call *%rax
    # Optional query handlers return a signed 32-bit status.
    cmp $-22,%eax
    je .Lsb_invalid
    test %eax,%eax
    js .Lsb_worker_error
    jmp .Lsb_return

.section .rodata
.Lsb_devnull: .asciz "/dev/null"
.Lsb_memfd: .asciz "ztty-sessions-v1"
.Lsb_signals: .quad (1<<0)|(1<<1)|(1<<11)|(1<<14)|(1<<16)
.Lsb_zero_mask: .quad 0
.Llocal: .asciz "local"
.Lkey_token: .asciz "_token"
.Lkey_completion: .asciz "_completion"
.Lkey_op: .asciz "op"
.Lkey_actor: .asciz "_actor"
.Lkey_origin: .asciz "_origin"
.Lkey_session: .asciz "session"
.Lkey_expected: .asciz "expected_session"
.Lkey_uri: .asciz "uri"
.Lkey_id: .asciz "id"
.Lkey_created: .asciz "created_at"
.Lkey_broker_pid: .asciz "broker_pid"
.Lkey_filter: .asciz "filter"
.Lkey_data: .asciz "data"
.Lkey_cols: .asciz "cols"
.Lkey_rows: .asciz "rows"
.Lkey_action: .asciz "action"
.Lkey_takeover: .asciz "takeover"
.Lkey_name: .asciz "name"
.Lkey_command_id: .asciz "command_id"
.Lkey_max_bytes: .asciz "max_bytes"
.Lkey_part: .asciz "part"
.Linput_part: .asciz "input"
.Loutput_part: .asciz "output"
.Lop_list: .asciz "list"
.Lop_create: .asciz "create"
.Lop_ping: .asciz "__assembly-ping"
.Lop_info: .asciz "info"
.Lop_read: .asciz "read"
.Lop_control: .asciz "control"
.Lop_write: .asciz "write"
.Lop_resize: .asciz "resize"
.Lop_rename: .asciz "rename"
.Lop_close: .asciz "close"
.Lop_detach: .asciz "detach"
.Lop_view: .asciz "__view"
.Lop_reload: .asciz "reload"
.Lop_restore_layout: .asciz "restore-layout"
.Lop_workspace_action: .asciz "action"
.Lop_save_layout: .asciz "save-layout"
.Lop_workspace_add: .asciz "__workspace-add"
.Lop_workspace_release: .asciz "__workspace-release"
.Lop_workspace_move: .asciz "move"
.Lop_workspace_focus: .asciz "__workspace-focus"
.Lop_ui_action: .asciz "ui-action"
.Lop_commands: .asciz "commands"
.Lop_command_read: .asciz "command-read"
.Lop_watch: .asciz "watch"
.Lop_terminal_frame: .asciz "terminal-frame"
.Lacquire: .asciz "acquire"
.Lrelease: .asciz "release"
.Lok_prefix: .asciz "{\"ok\":true,\"result\":"
.Lerror_prefix: .asciz "{\"ok\":false,\"error\":"
.Lping_body: .asciz "{\"assembly\":1,\"protocol\":1}"
.Linfo_id: .asciz "{\"id\":"
.Linfo_created: .asciz ",\"created_at\":"
.Linfo_uri: .asciz ",\"uri\":"
.Linfo_name: .asciz ",\"name\":"
.Linfo_origin: .asciz ",\"origin\":"
.Linfo_pid: .asciz ",\"pid\":"
.Linfo_broker: .asciz ",\"broker_pid\":"
.Linfo_cols: .asciz ",\"cols\":"
.Linfo_rows: .asciz ",\"rows\":"
.Linfo_running: .asciz ",\"running\":"
.Linfo_exit: .asciz ",\"exit_code\":"
.Linfo_eof: .asciz ",\"output_eof\":"
.Linfo_owner: .asciz ",\"input_owner\":"
.Linfo_title: .asciz ",\"title\":"
.Linfo_attached: .asciz ",\"attached\":"
.Llist_prefix: .asciz "{\"sessions\":["
.Llist_broker: .asciz "],\"broker_pid\":"
.Lwrite_prefix: .asciz "{\"written\":"
.Lclosed: .asciz "{\"closed\":true,\"running\":false,\"attached\":false}"
.Lview_prefix: .asciz "{\"broker_pid\":"
.Lview_fd: .asciz ",\"shared_fd\":"
.Lview_slot: .asciz ",\"offset\":"
.Lview_id: .asciz ",\"id\":"
.Lview_display: .asciz ",\"view_display\":"
.Lview_attached: .asciz ",\"attached\":"
.Lview_worker: .asciz ",\"worker_pid\":"
.Lview_completion: .asciz ",\"completion_fd\":"
.Lempty_commands: .asciz "{\"commands\":[]}"
.Lnull: .asciz "null"
.Lerr_json: .asciz "invalid JSON request"
.Lerr_auth: .asciz "broker authentication failed"
.Lerr_invalid: .asciz "invalid session operation or arguments"
.Lerr_missing: .asciz "session not found or ambiguous"
.Lerr_busy: .asciz "session operation timed out"
.Lerr_identity: .asciz "session identity changed; refresh session metadata"
.Lerr_read_identity: .asciz "session identity changed; start a new read"
.Lerr_control: .asciz "input control is required; acquire or explicitly take over this session"
.Lerr_worker: .asciz "session worker rejected the operation or has exited"
.Lerr_create: .asciz "session creation failed; check name, command and working directory"
.Lerr_queue: .asciz "session input queue is full"
.Lerr_takeover: .asciz "session already has an input owner; explicit takeover is required"
.Lerr_read: .asciz "invalid output cursor or read bounds"
.Lerr_command: .asciz "command is not retained or does not contain the requested region"
.section .bss
.balign 16
session_request_root: .skip 8
session_selected: .skip 8
session_actor: .skip 8
session_origin: .skip 8
.Lsb_operation: .skip 8
session_held_lock: .skip 8
.Lsb_found: .skip 8
.Lsb_id_text: .skip 24
.Lsb_signal_fd: .skip 4
.Lsb_client_fd: .skip 4
.Lsb_wait_status: .skip 4
.Lsb_credential_size: .skip 4
.Lsb_credentials: .skip 12
.Lsb_pollfds: .skip 16
.Lsb_signal_event: .skip 128
.Lsb_peers: .skip 192*4
.Lsb_request_bytes: .skip JSON_LIMIT
.section .note.GNU-stack,"",@progbits

.section .text
.globl session_broker_discard_request
.hidden session_broker_discard_request
# Worker parent only, after create arguments are consumed and the child has
# forked. The broker retains its own private request copy. Preserve both
# partial boundary pages, which may contain independent control state.
session_broker_discard_request:
    lea .Lsb_request_bytes+4095(%rip),%rdi
    and $-4096,%rdi
    lea .Lsb_request_bytes+JSON_LIMIT(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx # MADV_DONTNEED; failure only misses a memory saving.
    mov $28,%eax
    syscall
1:  xor %eax,%eax
    ret
