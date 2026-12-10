# Identity-bound native workspace requests. The broker never keeps a session
# mutex while waiting for a frontend: the frontend must be able to lock workers.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.include "actions.inc"
.section .text
.globl session_workspace_mailbox_open,session_workspace_mailbox_close
.globl session_workspace_mailbox_poll,session_workspace_broker_request
.globl session_workspace_restore_request,session_workspace_resolve
.globl session_workspace_find,session_workspace_request_root
.globl session_workspace_layout_mode
.weak session_workspace_export,session_workspace_restore,session_workspace_add_slot
.weak session_workspace_drop
.macro wm_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
.macro wm_get label
    mov session_workspace_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm
.macro wm_op label,target
    mov .Lwm_op_node(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne \target
.endm

session_workspace_mailbox_open:
    push %rbx
    mov $319,%eax
    lea .Lwm_name(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    js 3f
    mov %eax,session_workspace_fd(%rip)
    mov %eax,%edi
    mov $WM_SIZE,%esi
    mov $77,%eax
    syscall
    test %rax,%rax
    js 3f
    mov session_workspace_fd(%rip),%r8d
    xor %edi,%edi
    mov $WM_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae 3f
    mov %rax,session_workspace_mailbox(%rip)
    mov %rax,%rbx
    movabs $0x315653575954545a,%rax
    mov %rax,WM_MAGIC(%rbx)
    mov session_view_state+V_PID(%rip),%eax
    mov %eax,WM_PID(%rbx)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,WM_START(%rbx)
    call session_workspace_display_key
    call session_view_lock
    test %eax,%eax
    js 3f
    mov session_view_state+V_SLOT(%rip),%rdi
    mov session_workspace_fd(%rip),%eax
    mov %eax,S_WORKSPACE_FD(%rdi)
    mov session_workspace_display(%rip),%rax
    mov %rax,S_VIEW_DISPLAY(%rdi)
    call session_view_unlock
    xor %eax,%eax
3:  pop %rbx
    ret

session_workspace_mailbox_close:
    mov session_workspace_mailbox(%rip),%rdi
    test %rdi,%rdi
    je 1f
    mov $11,%eax
    mov $WM_SIZE,%esi
    syscall
    movq $0,session_workspace_mailbox(%rip)
1:  mov session_workspace_fd(%rip),%edi
    test %edi,%edi
    js 2f
    mov $3,%eax
    syscall
    movl $-1,session_workspace_fd(%rip)
2:  ret

# Canonical URI, numeric ID or unambiguous short name -> slot/NULL.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
session_workspace_resolve:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    xor %r15d,%r15d
    call parse_uint
    test %rax,%rax
    jle 0f
    cmpb $0,(%rdx)
    jne 0f
    mov %rax,%r15
0:  xor %r14d,%r14d
    mov session_registry(%rip),%rbx
    test %rbx,%rbx
    je 7f
    add $REGISTRY_HEADER,%rbx
    mov $SESSION_MAX,%r13d
1:  cmpl $2,S_USED(%rbx)
    jne 5f
    test %r15,%r15
    je 2f
    cmp S_ID(%rbx),%r15
    je 6f
2:  mov %r12,%rdi
    lea S_URI(%rbx),%rsi
    call str_eq
    test %eax,%eax
    jne 6f
    mov %r12,%rdi
    lea S_NAME(%rbx),%rsi
    call str_eq
    test %eax,%eax
    je 5f
    test %r14,%r14
    jne 7f
    mov %rbx,%r14
5:  add $SESSION_SIZE,%rbx
    dec %r13d
    jne 1b
    mov %r14,%rax
    jmp 8f
6:  mov %rbx,%rax
    jmp 8f
7:  xor %eax,%eax
8:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# rdi=session ID -> pane index/-1, without relying on a recycled slot address.
session_workspace_find:
    xor %eax,%eax
    lea session_workspace_panes(%rip),%r8
1:  cmpl $0,P_USED(%r8)
    je 2f
    cmp V_ID(%r8),%rdi
    je 3f
2:  inc %eax
    add $P_SIZE,%r8
    cmp $WORKSPACE_PANES,%eax
    jb 1b
    mov $-1,%eax
3:  ret

# A restore has no top-level session selector; route to the saved focus view.
session_workspace_restore_request:
    push %rbx
    lea .Lwm_layout(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je 3f
    mov %rax,%rdi
    lea .Lwm_focused(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je 3f
    cmpl $J_STRING,J_TYPE(%rax)
    jne 3f
    mov J_DATA(%rax),%rdi
    call session_workspace_resolve
    test %rax,%rax
    je 3f
    mov %rax,%rbx
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js 4f
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
    mov %rbx,%rdi
    call session_workspace_broker_request
    jmp 4f
3:  mov $-22,%eax
4:  pop %rbx
    ret

# Broker entry with selected slot locked. Returns complete JSON in mcp_json_output.
session_workspace_broker_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    xor %r14d,%r14d
    movl $-1,0(%rsp)
    movl $0,4(%rsp)
    mov session_request_root(%rip),%rdi
    lea .Lwm_op(%rip),%rsi
    call mcp_json_get
    mov %rax,%r12
    mov %rax,%rdi
    lea .Lwm_save(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne 1f
    mov session_actor(%rip),%rdi
    lea .Lwm_local(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lwm_client_denied
1:  mov %r12,%rdi
    lea .Lwm_move(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    je 2f
    mov session_request_root(%rip),%rdi
    lea .Lwm_target(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je .Lwm_client_invalid
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lwm_client_invalid
    mov J_DATA(%rax),%rdi
    call session_workspace_resolve
    test %rax,%rax
    je .Lwm_client_invalid
    mov %rax,%r12
    mov session_held_lock(%rip),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    mov %r12,%rbx
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwm_client_return
    lea S_LOCK(%rbx),%rax
    mov %rax,session_held_lock(%rip)
2:  cmpl $2,S_USED(%rbx)
    jne .Lwm_client_invalid
    cmpl $0,S_ATTACH(%rbx)
    je .Lwm_client_invalid
    mov S_ID(%rbx),%rax
    mov %rax,8(%rsp)
    mov S_VIEW_PID(%rbx),%edi
    call session_process_start
    test %rax,%rax
    jz .Lwm_client_invalid
    cmp S_VIEW_START(%rbx),%rax
    jne .Lwm_client_invalid
    mov S_WORKSPACE_FD(%rbx),%esi
    cmp $3,%esi
    jl .Lwm_client_invalid
    mov S_VIEW_PID(%rbx),%edi
    mov $2,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Lwm_client_return
    mov %eax,0(%rsp)
    mov %eax,%edi
    lea .Lwm_stat(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lwm_client_cleanup
    cmpq $WM_SIZE,.Lwm_stat+48(%rip)
    jne .Lwm_client_invalid
    xor %edi,%edi
    mov $WM_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    mov 0(%rsp),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lwm_client_cleanup
    mov %rax,%r14
    movabs $0x315653575954545a,%rdx
    cmp WM_MAGIC(%r14),%rdx
    jne .Lwm_client_invalid
    mov S_VIEW_PID(%rbx),%eax
    cmp WM_PID(%r14),%eax
    jne .Lwm_client_invalid
    mov S_VIEW_START(%rbx),%rax
    cmp WM_START(%r14),%rax
    jne .Lwm_client_invalid
    # Crucially unlock the slot before acquiring/waiting on the view mailbox.
    mov session_held_lock(%rip),%rdi
    call session_unlock
    movq $0,session_held_lock(%rip)
    lea WM_LOCK(%r14),%rdi
    call session_lock
    test %eax,%eax
    js .Lwm_client_cleanup
    movl $1,4(%rsp)
    call monotonic_ms
    lea 5000(%rax),%r15
.Lwm_wait_idle:
    cmpl $0,WM_COMMAND(%r14)
    je .Lwm_send
    call .Lwm_wait
    test %eax,%eax
    jns .Lwm_wait_idle
    jmp .Lwm_client_cleanup
.Lwm_send:
    mov 8(%rsp),%rax
    cmp S_ID(%rbx),%rax
    jne .Lwm_client_invalid
    mov S_VIEW_PID(%rbx),%eax
    cmp WM_PID(%r14),%eax
    jne .Lwm_client_invalid
    call mcp_json_begin
    mov session_request_root(%rip),%rdi
    call mcp_json_emit
    mov mcp_json_output_length(%rip),%rcx
    cmp $WM_REQUEST_CAPACITY,%rcx
    ja .Lwm_client_invalid
    mov %ecx,WM_REQUEST_LEN(%r14)
    lea WM_REQUEST(%r14),%rdi
    lea mcp_json_output(%rip),%rsi
    rep movsb
    mov 8(%rsp),%rax
    mov %rax,WM_TARGET(%r14)
    mov WM_DONE(%r14),%r12d
    movl $1,WM_COMMAND(%r14)
    mov session_registry(%rip),%rdi
    add $R_CHANGE,%rdi
    lock incl (%rdi)
    call session_wake
1:  cmp WM_DONE(%r14),%r12d
    jne 2f
    call .Lwm_wait
    test %eax,%eax
    jns 1b
    jmp .Lwm_client_cleanup
2:  mov WM_RESPONSE_LEN(%r14),%r13d
    cmp $WM_RESPONSE_CAPACITY,%r13d
    ja .Lwm_client_invalid
    test %r13d,%r13d
    jz .Lwm_client_invalid
    call mcp_json_begin
    lea WM_RESPONSE(%r14),%rdi
    mov %r13d,%esi
    call mcp_json_put
    xor %eax,%eax
    jmp .Lwm_client_cleanup
.Lwm_wait:
    push %rbx
    call monotonic_ms
    cmp %r15,%rax
    jae 2f
    mov WM_PID(%r14),%edi
    call session_process_start
    cmp WM_START(%r14),%rax
    jne 2f
    lea WM_DONE(%r14),%rdi
    mov (%rdi),%edx
    xor %esi,%esi
    lea .Lwm_wait_time(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    xor %eax,%eax
    pop %rbx
    ret
2:  mov $-110,%eax
    pop %rbx
    ret
.Lwm_client_denied:
    mov $-13,%eax
    jmp .Lwm_client_cleanup
.Lwm_client_invalid:
    mov $-22,%eax
.Lwm_client_cleanup:
    mov %eax,%r13d
    cmpl $0,4(%rsp)
    je 3f
    lea WM_LOCK(%r14),%rdi
    call session_unlock
3:  test %r14,%r14
    jz 4f
    mov %r14,%rdi
    mov $WM_SIZE,%esi
    mov $11,%eax
    syscall
4:  mov 0(%rsp),%edi
    test %edi,%edi
    js 5f
    mov $3,%eax
    syscall
5:  mov %r13d,%eax
.Lwm_client_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Frontend consumes one bounded request at a time. It never acquires WM_LOCK,
# which belongs to the waiting client; all worker mutations use their own lock.
.popsection # remaining optional function placement
session_workspace_mailbox_poll:
    push %rbx
    push %r12
    push %r13
    mov session_workspace_mailbox(%rip),%rbx
    test %rbx,%rbx
    jz .Lwm_poll_done
    cmpl $0,WM_COMMAND(%rbx)
    je .Lwm_poll_done
    movq $0,.Lwm_result_slot(%rip)
    mov WM_REQUEST_LEN(%rbx),%esi
    cmp $WM_REQUEST_CAPACITY,%esi
    ja .Lwm_poll_invalid
    lea WM_REQUEST(%rbx),%rdi
    call mcp_json_parse
    test %rax,%rax
    je .Lwm_poll_invalid
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lwm_poll_invalid
    mov %rax,session_workspace_request_root(%rip)
    wm_get .Lwm_op
    mov %rax,.Lwm_op_node(%rip)
    mov WM_TARGET(%rbx),%rdi
    call session_workspace_find
    test %eax,%eax
    js .Lwm_poll_invalid
    mov %eax,%r12d
    wm_op .Lwm_save,.Lwm_poll_save
    wm_op .Lwm_restore,.Lwm_poll_restore
    mov %r12d,%edi
    call session_workspace_switch
    test %eax,%eax
    js .Lwm_poll_invalid
    wm_op .Lwm_action,.Lwm_poll_action
    wm_op .Lwm_add,.Lwm_poll_add
    wm_op .Lwm_move,.Lwm_poll_move
    wm_op .Lwm_release,.Lwm_poll_release
    wm_op .Lwm_focus,.Lwm_poll_focus
    jmp .Lwm_poll_invalid
.Lwm_poll_focus:
    mov active_backend(%rip),%r11
    call *72(%r11)
    test %eax,%eax
    js .Lwm_poll_invalid
    jmp .Lwm_poll_info
.Lwm_poll_save:
    lea session_workspace_export(%rip),%rax
    test %rax,%rax
    je .Lwm_poll_invalid
    call mcp_json_begin
    wm_text .Lwm_ok
    call session_workspace_export
    test %eax,%eax
    js .Lwm_poll_invalid
    mov $125,%edi
    call mcp_json_byte
    jmp .Lwm_poll_reply
.Lwm_poll_restore:
    wm_get .Lwm_layout
    mov %rax,%rdi
    lea session_workspace_restore(%rip),%rax
    test %rax,%rax
    je .Lwm_poll_invalid
    call *%rax
    test %eax,%eax
    js .Lwm_poll_invalid
    jmp .Lwm_poll_info
.Lwm_poll_action:
    wm_get .Lwm_action
    mov %rax,%r13
    mov $1,%r12d
1:  mov %r12d,%edi
    call config_action_name
    test %rax,%rax
    jz .Lwm_poll_invalid
    mov %rax,%rsi
    mov %r13,%rdi
    call mcp_json_string_equal
    test %eax,%eax
    jne 2f
    inc %r12d
    jmp 1b
2:  mov %r12d,%edi
    xor %esi,%esi
    cmp $ACTION_SEARCH,%edi
    jae 3f
    call session_workspace_action
    jmp 4f
3:  xor %edx,%edx
    call frontend_local_action
    test %eax,%eax
    jnz 4f
    mov $-22,%eax
4:  test %eax,%eax
    js .Lwm_poll_invalid
    mov session_workspace_action_result(%rip),%rax
    mov %rax,.Lwm_result_slot(%rip)
    cmpl $0,session_workspace_model+W_COUNT(%rip)
    je .Lwm_poll_empty
    jmp .Lwm_poll_info
.Lwm_poll_add:
    wm_get .Lwm_pane
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lwm_poll_invalid
    mov %rax,%r13
    mov session_registry(%rip),%r12
    add $REGISTRY_HEADER,%r12
    mov $SESSION_MAX,%ecx
1:  cmpl $2,S_USED(%r12)
    jne 2f
    cmp S_ID(%r12),%r13
    je .Lwm_poll_adopt
2:  add $SESSION_SIZE,%r12
    loop 1b
    jmp .Lwm_poll_invalid
.Lwm_poll_move:
    wm_get .Lwm_session
    test %rax,%rax
    jz .Lwm_poll_invalid
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lwm_poll_invalid
    mov J_DATA(%rax),%rdi
    call session_workspace_resolve
    test %rax,%rax
    je .Lwm_poll_invalid
    mov %rax,%r12
.Lwm_poll_adopt:
    wm_get .Lwm_layout
    mov %rax,%rdi
    call session_workspace_layout_mode
    test %eax,%eax
    js .Lwm_poll_invalid
    mov %eax,%r13d
    wm_get .Lwm_flags
    test %rax,%rax
    je 3f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lwm_poll_invalid
    test $~(VF_OBSERVE|VF_LAUNCHED),%rax
    jne .Lwm_poll_invalid
    mov %eax,%esi
    jmp 4f
3:  xor %esi,%esi
4:  mov %r12,%rdi
    mov %r13d,%edx
    lea session_workspace_add_slot(%rip),%rax
    test %rax,%rax
    je .Lwm_poll_invalid
    call *%rax
    test %eax,%eax
    js .Lwm_poll_invalid
    mov %r12,.Lwm_result_slot(%rip)
    jmp .Lwm_poll_info
.Lwm_poll_release:
    mov session_view_state+V_INPUTLEN(%rip),%eax
    cmp session_view_state+V_INPUTOFF(%rip),%eax
    jne .Lwm_poll_invalid
    wm_get .Lwm_transfer
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    je .Lwm_poll_invalid
    test %eax,%eax
    je .Lwm_poll_invalid
    mov session_view_state+V_HISTORY(%rip),%eax
    mov %eax,.Lwm_transfer_history(%rip)
    mov session_view_state+V_ANCHOR(%rip),%rax
    mov %rax,.Lwm_transfer_anchor(%rip)
    mov session_workspace_model+W_FOCUS(%rip),%edi
    mov $3,%esi
    call session_workspace_drop
    test %eax,%eax
    js .Lwm_poll_invalid
    call mcp_json_begin
    wm_text .Lwm_transfer_reply
    mov .Lwm_transfer_history(%rip),%edi
    call mcp_json_u64
    wm_text .Lwm_anchor_reply
    mov .Lwm_transfer_anchor(%rip),%rdi
    call mcp_json_u64
    wm_text .Lwm_object_end
    jmp .Lwm_poll_reply
.Lwm_poll_info:
    call session_workspace_save
    mov active_backend(%rip),%r11
    call *16(%r11)
    test %eax,%eax
    js .Lwm_poll_invalid
    call mcp_json_begin
    wm_text .Lwm_ok
    mov session_view_state+V_SLOT(%rip),%rdi
    cmpq $0,.Lwm_result_slot(%rip)
    je 61f
    mov .Lwm_result_slot(%rip),%rdi
61:
    call session_info_json
    mov $125,%edi
    call mcp_json_byte
    jmp .Lwm_poll_reply
.Lwm_poll_empty:
    call mcp_json_begin
    wm_text .Lwm_done
    jmp .Lwm_poll_reply
.Lwm_poll_invalid:
    call mcp_json_begin
    wm_text .Lwm_error
.Lwm_poll_reply:
    mov mcp_json_output_length(%rip),%rcx
    cmp $WM_RESPONSE_CAPACITY,%rcx
    ja .Lwm_poll_invalid
    mov %ecx,WM_RESPONSE_LEN(%rbx)
    lea WM_RESPONSE(%rbx),%rdi
    lea mcp_json_output(%rip),%rsi
    rep movsb
    incq WM_REVISION(%rbx)
    movl $0,WM_COMMAND(%rbx)
    lock incl WM_DONE(%rbx)
    lea WM_DONE(%rbx),%rdi
    call session_wake
.Lwm_poll_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
session_workspace_layout_mode:
    push %rbx
    mov %rdi,%rbx
    test %rdi,%rdi
    je 1f
    lea .Lwm_tab(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne 1f
    mov %rbx,%rdi
    lea .Lwm_right(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne 2f
    mov %rbx,%rdi
    lea .Lwm_down(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jne 3f
    mov $-22,%eax
    jmp 4f
1:  mov $1,%eax; jmp 4f
2:  mov $2,%eax; jmp 4f
3:  mov $3,%eax
4:  pop %rbx
    ret
.popsection # remaining optional function placement
.section .rodata
.Lwm_name: .asciz "ztty-workspace-v1"
.Lwm_wait_time: .quad 0,100000000
.Lwm_local: .asciz "local"
.Lwm_op: .asciz "op"
.Lwm_action: .asciz "action"
.Lwm_save: .asciz "save-layout"
.Lwm_restore: .asciz "restore-layout"
.Lwm_add: .asciz "__workspace-add"
.Lwm_move: .asciz "move"
.Lwm_release: .asciz "__workspace-release"
.Lwm_focus: .asciz "__workspace-focus"
.Lwm_pane: .asciz "pane"
.Lwm_flags: .asciz "flags"
.Lwm_layout: .asciz "layout"
.Lwm_focused: .asciz "focused"
.Lwm_target: .asciz "target"
.Lwm_session: .asciz "session"
.Lwm_transfer: .asciz "transfer"
.Lwm_tab: .asciz "tab"
.Lwm_right: .asciz "right"
.Lwm_down: .asciz "down"
.Lwm_ok: .asciz "{\"ok\":true,\"result\":"
.Lwm_done: .asciz "{\"ok\":true,\"result\":{\"completed\":true}}"
.Lwm_transfer_reply: .asciz "{\"ok\":true,\"result\":{\"completed\":true,\"history\":"
.Lwm_anchor_reply: .asciz ",\"anchor\":"
.Lwm_object_end: .asciz "}}"
.Lwm_error: .asciz "{\"ok\":false,\"error\":\"workspace operation failed validation, ownership or native view availability\"}"
.section .bss
.balign 8
session_workspace_request_root: .skip 8
.Lwm_op_node: .skip 8
.Lwm_stat: .skip 144
.Lwm_result_slot: .skip 8
.Lwm_transfer_history: .skip 8
.Lwm_transfer_anchor: .skip 8
.section .note.GNU-stack,"",@progbits
