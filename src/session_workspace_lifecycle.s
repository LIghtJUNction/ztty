.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.include "actions.inc"
.section .text
.globl session_workspace_add_slot,session_workspace_drop,session_workspace_spawn
.globl session_workspace_display_key,session_workspace_new_window
.globl session_workspace_new_window_view
.globl session_workspace_popout
.globl session_workspace_display
.macro wl_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

session_workspace_display_key:
    movabs $0xcbf29ce484222325,%rax
    movabs $0x100000001b3,%r8
    mov display_name(%rip),%rdi
    test %rdi,%rdi
    jz 2f
1:  movzbl (%rdi),%edx
    test %edx,%edx
    jz 2f
    xor %rdx,%rax
    imul %r8,%rax
    inc %rdi
    jmp 1b
2:  mov $1,%edx
    lea wayland_backend(%rip),%r9
    cmp active_backend(%rip),%r9
    jne 3f
    mov display_name(%rip),%rdi
    test %rdi,%rdi
    je 22f
    cmpb $47,(%rdi)
    je 24f
22: # A relative Wayland name is scoped to its runtime directory.
    imul %r8,%rax
    mov authority_name(%rip),%rdi
    test %rdi,%rdi
    je 24f
23: movzbl (%rdi),%edx
    test %edx,%edx
    je 24f
    xor %rdx,%rax
    imul %r8,%rax
    inc %rdi
    jmp 23b
24:
    mov $2,%edx
3:
    xor %rdx,%rax
    imul %r8,%rax
    mov %rax,session_workspace_display(%rip)
    ret

# Add a live session as tab/right/down without starting or replaying its child.
# rdi=slot,esi=view flags,edx=layout. The current focus is the target leaf.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
session_workspace_add_slot:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    movq $0,.Lwl_transfer_anchor(%rip)
    movl $0,.Lwl_transfer_history(%rip)
    mov S_ID(%rbx),%rax
    mov %rax,0(%rsp)
    mov %rax,%rdi
    call session_workspace_find
    test %eax,%eax
    jns .Lwl_add_existing
    cmpl $WORKSPACE_PANES,session_workspace_model+W_COUNT(%rip)
    jae .Lwl_add_full
    cmp $1,%r13d
    jne 1f
    cmpl $WORKSPACE_TABS,session_workspace_model+W_TABCOUNT(%rip)
    jae .Lwl_add_full
1:  cmp $1,%r13d
    jb .Lwl_add_bad
    cmp $3,%r13d
    ja .Lwl_add_bad
    xor %r14d,%r14d
    lea session_workspace_panes(%rip),%r15
2:  cmpl $0,P_USED(%r15)
    je 3f
    inc %r14d
    add $P_SIZE,%r15
    cmp $WORKSPACE_PANES,%r14d
    jb 2b
    jmp .Lwl_add_full
3:  lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwl_add_return
    mov 0(%rsp),%rax
    cmp S_ID(%rbx),%rax
    jne .Lwl_add_unlock_bad
    cmpl $2,S_USED(%rbx)
    jne .Lwl_add_unlock_bad
    cmpl $0,S_ATTACH(%rbx)
    je .Lwl_adopt_locked
    mov S_VIEW_PID(%rbx),%edi
    cmp session_view_state+V_PID(%rip),%edi
    je .Lwl_add_unlock_bad
    call session_process_start
    test %rax,%rax
    jz .Lwl_adopt_locked
    cmp S_VIEW_START(%rbx),%rax
    jne .Lwl_adopt_locked
    mov session_workspace_display(%rip),%rax
    cmp S_VIEW_DISPLAY(%rbx),%rax
    jne .Lwl_add_unlock_bad
    # Preserve close/detach policy when moving an existing view.
    mov S_VIEW_FLAGS(%rbx),%eax
    and $(VF_LAUNCHED|VF_OBSERVE),%eax
    or %eax,%r12d
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    call mcp_json_begin
    wl_text .Lwl_release
    lea S_URI(%rbx),%rdi
    call mcp_json_quote_z
    wl_text .Lwl_transfer
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    je .Lwl_add_bad
    mov %rax,.Lwl_transfer_root(%rip)
    mov %rax,%rdi
    lea .Lwl_history_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je 81f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    je .Lwl_add_bad
    cmp $100000,%rax
    ja .Lwl_add_bad
    mov %eax,.Lwl_transfer_history(%rip)
    mov .Lwl_transfer_root(%rip),%rdi
    lea .Lwl_anchor_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    je .Lwl_add_bad
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    je .Lwl_add_bad
    mov %rax,.Lwl_transfer_anchor(%rip)
81: lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwl_add_return
    mov 0(%rsp),%rax
    cmp S_ID(%rbx),%rax
    jne .Lwl_add_unlock_bad
    cmpl $2,S_USED(%rbx)
    jne .Lwl_add_unlock_bad
    cmpl $0,S_ATTACH(%rbx)
    jne .Lwl_add_unlock_bad
.Lwl_adopt_locked:
    call session_workspace_save
    mov %r15,%rdi
    xor %eax,%eax
    mov $P_SIZE/8,%ecx
    rep stosq
    mov %r15,%rdi
    lea session_view_state(%rip),%rsi
    mov $V_SIZE/8,%ecx
    rep movsq
    movl $-1,P_NODE(%r15)
    movl $-1,P_CACHEFD(%r15)
    mov %rbx,V_SLOT(%r15)
    mov 0(%rsp),%rax
    mov %rax,V_ID(%r15)
    mov %r12d,V_FLAGS(%r15)
    movl $0,V_OWNS(%r15)
    mov S_COLS(%rbx),%eax
    mov %eax,V_COLS(%r15)
    mov S_ROWS(%rbx),%eax
    mov %eax,V_ROWS(%r15)
    movl $-1,V_EXIT(%r15)
    movl $0,V_DETACH(%r15)
    movl $0,V_INPUTOFF(%r15)
    movl $0,V_INPUTLEN(%r15)
    movl $1,V_DIRTY(%r15)
    movl $0,V_VALID(%r15)
    movq $-1,V_LASTREV(%r15)
    movq $0,V_LASTGFX(%r15)
    movq $0,V_NEXTFRAME(%r15)
    mov .Lwl_transfer_history(%rip),%eax
    mov %eax,V_HISTORY(%r15)
    movl $0,V_FAILURES(%r15)
    mov .Lwl_transfer_anchor(%rip),%rax
    mov %rax,V_ANCHOR(%r15)
    movq $-1,V_DRAW_REV(%r15)
    movl $1,P_USED(%r15)
    movl $1,P_DIRTY(%r15)
    lea S_OWNER(%rbx),%rdi
    lea .Lwl_local(%rip),%rsi
    call str_eq
    xor $1,%eax
    and $VF_OBSERVE,%r12d
    or %r12d,%eax
    mov %eax,V_READONLY(%r15)
    mov %eax,S_VIEW_READONLY(%rbx)
    mov %r12d,S_VIEW_OBSERVE(%rbx)
    mov V_FLAGS(%r15),%eax
    mov %eax,S_VIEW_FLAGS(%rbx)
    mov session_registry(%rip),%rdx
    mov $1,%eax
    lock xadd %rax,R_NEXT_ATTACHMENT(%rdx)
    inc %rax
    mov %rax,V_ATTACHMENT(%r15)
    mov %rax,S_VIEW_TOKEN(%rbx)
    mov session_view_state+V_PID(%rip),%eax
    mov %eax,S_VIEW_PID(%rbx)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,S_VIEW_START(%rbx)
    mov active_backend(%rip),%rdx
    mov 32(%rdx),%rdx
    mov 72(%rdx),%rax
    mov %rax,S_VIEW_WINDOW(%rbx)
    test %rax,%rax
    jne 4f
    mov session_workspace_mailbox(%rip),%rax
    mov WM_PID(%rax),%eax
4:  mov %rax,S_VIEW_WORKSPACE(%rbx)
    mov backend_choice(%rip),%eax
    test %eax,%eax
    jne 5f
    mov $1,%eax
5:  mov %eax,S_VIEW_BACKEND(%rbx)
    mov session_workspace_display(%rip),%rax
    mov %rax,S_VIEW_DISPLAY(%rbx)
    mov session_workspace_fd(%rip),%eax
    mov %eax,S_WORKSPACE_FD(%rbx)
    movl $1,S_ATTACH(%rbx)
    movl $0,S_VIEW_VISIBLE(%rbx)
    mov %rbx,%rdi
    mov $1,%esi
    call session_ui_host_locked
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    mov %r14d,%edi
    mov %r13d,%esi
    call workspace_tree_add
    test %eax,%eax
    js .Lwl_add_bad
    mov %r14d,%edi
    call session_workspace_load
    call session_view_frame
    test %eax,%eax
    js 6f
    call session_workspace_save
    movl $1,session_view_state+V_DIRTY(%rip)
    xor %eax,%eax
    jmp .Lwl_add_return
6:  mov %r14d,%edi
    mov $1,%esi
    call session_workspace_drop
    jmp .Lwl_add_bad
.Lwl_add_existing:
    # Reparent within this forest: remove topology only, retaining frame/input.
    cmp session_workspace_model+W_FOCUS(%rip),%eax
    je .Lwl_add_bad
    mov %eax,%r14d
    cmp $1,%r13d
    jne 81f
    cmpl $WORKSPACE_TABS,session_workspace_model+W_TABCOUNT(%rip)
    jb 81f
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r8
    mov P_NODE(%r8,%rax),%eax
    imul $N_SIZE,%eax,%eax
    lea session_workspace_nodes(%rip),%r8
    cmpl $-1,N_PARENT(%r8,%rax)
    jne .Lwl_add_full
81:
    mov %r14d,%edi
    call workspace_tree_remove
    mov %r14d,%edi
    mov %r13d,%esi
    call workspace_tree_add
    test %eax,%eax
    js .Lwl_add_return
    mov %r14d,%edi
    call session_workspace_switch
    jmp .Lwl_add_return
.Lwl_add_unlock_bad:
    lea S_LOCK(%rbx),%rdi
    call session_unlock
.Lwl_add_bad:
    mov $-22,%eax
    jmp .Lwl_add_return
.Lwl_add_full:
    mov $-28,%eax
.Lwl_add_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# mode0 explicit close,1 detach,2 retired/transferred,3 transfer,4 child EOF.
.popsection # remaining optional function placement
session_workspace_drop:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    mov %esi,%r13d
    cmp $WORKSPACE_PANES,%edi
    jae .Lwl_drop_bad
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%rbx
    add %rax,%rbx
    cmpl $0,P_USED(%rbx)
    je .Lwl_drop_bad
    mov session_workspace_model+W_FOCUS(%rip),%r14d
    call session_workspace_save
    mov %r12d,%edi
    call session_workspace_load
    cmp $2,%r13d
    je .Lwl_drop_local
    call session_view_lock
    test %eax,%eax
    js .Lwl_drop_local
    mov session_view_state+V_SLOT(%rip),%r15
    mov V_ATTACHMENT(%rbx),%rax
    cmp S_VIEW_TOKEN(%r15),%rax
    jne .Lwl_drop_unlock
    cmp $3,%r13d
    je .Lwl_drop_transfer
    cmp $4,%r13d
    je 2f
    test %r13d,%r13d
    jne 1f
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 1f
    lea S_OWNER(%r15),%rdi
    lea .Lwl_local(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 1f
    movl $0,S_PERSISTENT(%r15)
    orl $VF_LAUNCHED,session_view_state+V_FLAGS(%rip)
    movl $0,session_view_state+V_DETACH(%rip)
    jmp 2f
1:  movl $1,S_PERSISTENT(%r15)
    movl $1,session_view_state+V_DETACH(%rip)
2:  call session_view_unlock
    call session_view_release_window
    jmp .Lwl_drop_local
.Lwl_drop_transfer:
    movl $0,S_ATTACH(%r15)
    movl $0,S_VIEW_VISIBLE(%r15)
    movl $0,S_VIEW_PID(%r15)
    movl $0,S_WORKSPACE_FD(%r15)
    movq $0,S_VIEW_START(%r15)
    movq $0,S_VIEW_TOKEN(%r15)
    movq $0,S_VIEW_WINDOW(%r15)
    movq $0,S_VIEW_WORKSPACE(%r15)
    movq $0,S_VIEW_WIDTH(%r15)
    lock incl S_CHANGE(%r15)
    lea S_CHANGE(%r15),%rdi
    call session_wake
.Lwl_drop_unlock:
    call session_view_unlock
.Lwl_drop_local:
    call session_workspace_model_forget
    call session_clipboard_view_close
    mov %r12d,%edi
    call workspace_tree_remove
    mov P_CACHEFD(%rbx),%edi
    test %edi,%edi
    js 3f
    mov $3,%eax
    syscall
    mov P_CACHEBYTES(%rbx),%eax
    sub %rax,session_workspace_cache_bytes(%rip)
3:  movl $0,P_USED(%rbx)
    movl $-1,P_CACHEFD(%rbx)
    movl $0,P_CACHEBYTES(%rbx)
    movl $0,V_INPUTLEN(%rbx)
    movl $0,V_INPUTOFF(%rbx)
    movl $-1,session_workspace_model+W_LOADED(%rip)
    movq $0,session_view_state+V_ATTACHMENT(%rip)
    cmpl $0,session_workspace_model+W_COUNT(%rip)
    je 4f
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    call session_workspace_refresh
    movl $1,session_view_state+V_DIRTY(%rip)
    jmp 5f
4:  movl $1,session_view_state+V_STOP(%rip)
5:  xor %eax,%eax
    jmp .Lwl_drop_return
.Lwl_drop_bad:
    mov $-22,%eax
.Lwl_drop_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Create a related local/SSH shell, using literal argv and the current source
# working directory. The original command is never replayed into a new pane.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
session_workspace_spawn:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    movl $0,.Lwl_source_locked(%rip)
    call session_view_lock
    test %eax,%eax
    js .Lwl_spawn_bad
    movl $1,.Lwl_source_locked(%rip)
    mov session_view_state+V_SLOT(%rip),%rbx
    movq $0,.Lwl_command(%rip)
    cmpl $0,S_SSH_LEN(%rbx)
    je 1f
    lea .Lwl_new_name(%rip),%rdi
    lea .Lwl_pane_name(%rip),%rsi
    mov $5,%ecx
    rep movsb
    mov %rdi,%rsi
    mov session_view_state+V_PID(%rip),%edi
    call session_decimal
    lea .Lwl_new_name+5(%rip),%rdi
    add %rax,%rdi
    movb $45,(%rdi)
    inc %rdi
    mov %rdi,%r14
    call monotonic_ms
    mov %rax,%rdi
    mov %r14,%rsi
    call session_decimal
    mov %rbx,%rdi
    lea .Lwl_new_name(%rip),%rsi
    call session_ssh_related
    test %rax,%rax
    je .Lwl_spawn_bad
    mov %rax,.Lwl_command(%rip)
1:  call mcp_json_begin
    wl_text .Lwl_create
    mov session_view_state+V_COLS(%rip),%edi
    call mcp_json_u64
    wl_text .Lwl_rows
    mov session_view_state+V_ROWS(%rip),%edi
    call mcp_json_u64
    call session_theme_json
    cmpq $0,.Lwl_command(%rip)
    je 2f
    call session_ssh_json
2:  wl_text .Lwl_cwd
    mov %rbx,%rdi
    call .Lwl_related_cwd
    mov %rax,%rdi
    call mcp_json_quote_z
    wl_text .Lwl_command_field
    mov .Lwl_command(%rip),%r14
    test %r14,%r14
    jne 4f
    mov %rbx,%rdi
    lea .Lwl_shell_env(%rip),%rsi
    call session_environment_get
    test %rax,%rax
    je 3f
    cmpb $0,(%rax)
    jne 31f
3:  lea .Lwl_shell(%rip),%rax
31: mov %rax,%rdi
    call mcp_json_quote_z
    jmp 6f
4:  xor %r15d,%r15d
41: mov (%r14),%rdi
    test %rdi,%rdi
    je 6f
    test %r15d,%r15d
    jz 5f
    mov $44,%edi
    call mcp_json_byte
    mov (%r14),%rdi
5:  call mcp_json_quote_z
    mov $1,%r15d
    add $8,%r14
    jmp 41b
6:  mov $93,%edi
    call mcp_json_byte
    mov %rbx,%rdi
    call session_environment_json
    test %eax,%eax
    js .Lwl_spawn_bad
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    call session_view_unlock
    movl $0,.Lwl_source_locked(%rip)
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    je .Lwl_spawn_bad
    mov %rax,%rdi
    lea .Lwl_uri(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lwl_spawn_bad
    mov J_DATA(%rax),%rdi
    call session_workspace_resolve
    test %rax,%rax
    jz .Lwl_spawn_bad
    mov %rax,%rbx
    mov %rax,session_workspace_action_result(%rip)
    cmp $ACTION_NEW_WINDOW,%r12d
    jne 7f
    mov %rbx,%rdi
    mov $VF_LAUNCHED,%esi
    call session_workspace_new_window
    test %eax,%eax
    jns .Lwl_spawn_return
    jmp .Lwl_spawn_close
7:  mov %rbx,%rdi
    mov $VF_LAUNCHED,%esi
    mov %r12d,%edx
    call session_workspace_add_slot
    test %eax,%eax
    jns .Lwl_spawn_return
    # A failed grouping must not orphan a shell that this action just created.
.Lwl_spawn_close:
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lwl_spawn_bad
    movl $3,S_USED(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CLOSE,%esi
    call session_request
    lea S_LOCK(%rbx),%rdi
    call session_unlock
.Lwl_spawn_bad:
    cmpl $0,.Lwl_source_locked(%rip)
    je 1f
    call session_view_unlock
    movl $0,.Lwl_source_locked(%rip)
1:
    mov $-22,%eax
.Lwl_spawn_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Local absolute OSC7 only; invalid/nonlocal URLs retain original launch cwd.
.Lwl_related_cwd:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    cmpl $0,S_SSH_LEN(%rbx)
    jne 8f
    lea term_cwd(%rip),%rsi
    movabs $0x2f2f3a656c6966,%rax
    mov (%rsi),%rdx
    shl $8,%rdx
    shr $8,%rdx
    cmp %rax,%rdx
    jne 8f
    add $7,%rsi
    cmpb $47,(%rsi)
    je 2f
    mov %rsi,%r12
    lea .Lwl_localhost(%rip),%rdi
    mov $9,%ecx
1:  mov (%rdi),%al
    cmp (%rsi),%al
    jne 8f
    inc %rdi
    inc %rsi
    loop 1b
    cmpb $47,(%rsi)
    jne 8f
2:  lea .Lwl_cwd_buffer(%rip),%rdi
    xor %ecx,%ecx
3:  movzbl (%rsi),%eax
    test %eax,%eax
    je 6f
    cmp $4095,%ecx
    jae 8f
    inc %rsi
    cmp $37,%eax
    jne 5f
    movzbl (%rsi),%eax
    call .Lwl_hex
    test %eax,%eax
    js 8f
    mov %eax,%edx
    shl $4,%edx
    inc %rsi
    movzbl (%rsi),%eax
    call .Lwl_hex
    test %eax,%eax
    js 8f
    or %edx,%eax
    inc %rsi
5:  cmp $32,%eax
    jb 8f
    cmp $127,%eax
    je 8f
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 3b
6:  movb $0,(%rdi,%rcx)
    mov $0x90000,%esi
    xor %edx,%edx
    mov $2,%eax
    syscall
    test %rax,%rax
    js 8f
    mov %eax,%edi
    mov $3,%eax
    syscall
    lea .Lwl_cwd_buffer(%rip),%rax
    jmp 9f
8:  lea S_CWD(%rbx),%rax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
.Lwl_hex:
    sub $48,%eax
    cmp $9,%eax
    jbe 2f
    add $48,%eax
    or $32,%eax
    sub $97,%eax
    cmp $5,%eax
    ja 1f
    add $10,%eax
    ret
1:  mov $-1,%eax
2:  ret

# A fresh process opens its own backend connection, preserving the existing PTY.
# rdi=slot,esi=view flags. The internal entry carries close policy explicitly.
session_workspace_new_window:
    xor %edx,%edx
    xor %ecx,%ecx
session_workspace_new_window_view:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,.Lwl_window_history_value(%rip)
    mov %rcx,.Lwl_window_anchor_value(%rip)
    call session_workspace_child_reserve
    test %eax,%eax
    js 4f
    mov %eax,.Lwl_window_index(%rip)
    mov .Lwl_window_history_value(%rip),%edi
    lea .Lwl_window_history(%rip),%rsi
    call session_decimal
    mov .Lwl_window_anchor_value(%rip),%rdi
    lea .Lwl_window_anchor(%rip),%rsi
    call session_decimal
    mov S_ID(%rbx),%rax
    mov %rax,.Lwl_window_id(%rip)
    mov backend_choice(%rip),%edi
    lea .Lwl_window_backend(%rip),%rsi
    call session_decimal
    lea config_path(%rip),%rax
    mov %rax,.Lwl_window_argv+40(%rip)
    mov display_name(%rip),%rax
    test %rax,%rax
    jne 0f
    lea .Lwl_empty(%rip),%rax
0:  mov %rax,.Lwl_window_argv+48(%rip)
    mov config_cli_font(%rip),%rax
    test %rax,%rax
    jne 91f
    lea .Lwl_empty(%rip),%rax
91: mov %rax,.Lwl_window_argv+56(%rip)
    lea .Lwl_window_uri(%rip),%rdi
    lea S_URI(%rbx),%rsi
    mov $256,%edx
    call session_copy_z
    mov $57,%eax
    syscall
    test %rax,%rax
    js 4f
    jnz 3f
    mov $14,%eax
    mov $2,%edi
    lea .Lwl_zero(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $436,%eax
    mov $3,%edi
    mov $-1,%esi
    xor %edx,%edx
    syscall
    mov %r12d,%edi
    lea .Lwl_window_flags(%rip),%rsi
    call session_decimal
    mov $59,%eax
    lea .Lwl_exe(%rip),%rdi
    lea .Lwl_window_argv(%rip),%rsi
    mov process_env(%rip),%rdx
    syscall
    mov $231,%eax
    mov $127,%edi
    syscall
3:  mov %eax,%r12d
    lea session_workspace_children(%rip),%rdx
    mov .Lwl_window_index(%rip),%eax
    mov %r12d,(%rdx,%rax,4)
    call monotonic_ms
    add $5000,%rax
    mov %rax,.Lwl_window_deadline(%rip)
31: mov .Lwl_window_id(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne 35f
    cmpl $2,S_USED(%rbx)
    jne 35f
    cmp S_VIEW_PID(%rbx),%r12d
    jne 32f
    cmpl $0,S_ATTACH(%rbx)
    je 32f
    cmpl $0,S_VIEW_WIDTH(%rbx)
    jg 34f
32: mov $61,%eax
    mov %r12d,%edi
    lea .Lwl_window_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    jg 36f
    cmp $-10,%eax
    je 36f
    call monotonic_ms
    cmp .Lwl_window_deadline(%rip),%rax
    jae 35f
    mov $35,%eax
    lea .Lwl_window_wait(%rip),%rdi
    xor %esi,%esi
    syscall
    jmp 31b
34: xor %eax,%eax
    jmp 4f
36: lea session_workspace_children(%rip),%rdx
    mov .Lwl_window_index(%rip),%eax
    movl $0,(%rdx,%rax,4)
35: mov $-5,%eax
4:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

session_workspace_popout:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    cmp $WORKSPACE_PANES,%edi
    jae 4f
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%r8
    add %rax,%r8
    cmpl $0,P_USED(%r8)
    je 4f
    mov V_SLOT(%r8),%rbx
    mov V_FLAGS(%r8),%r12d
    mov V_HISTORY(%r8),%r14d
    mov V_ANCHOR(%r8),%r15
    mov %edi,%r13d
    mov $3,%esi
    call session_workspace_drop
    test %eax,%eax
    js 5f
    mov %rbx,%rdi
    mov %r12d,%esi
    mov %r14d,%edx
    mov %r15,%rcx
    call session_workspace_new_window_view
    test %eax,%eax
    jns 5f
    # A failed new backend leaves the original PTY attachable. Reclaim it in
    # the existing window when it is still alive; no command is restarted.
    movl $0,session_view_state+V_STOP(%rip)
    mov %rbx,%rdi
    mov %r12d,%esi
    mov $1,%edx
    call session_workspace_add_slot
    test %eax,%eax
    js 4f
    mov %r14d,session_view_state+V_HISTORY(%rip)
    mov %r15,session_view_state+V_ANCHOR(%rip)
    movl $0,session_view_state+V_VALID(%rip)
    call session_workspace_save
4:  mov $-22,%eax
5:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.popsection # remaining optional function placement
.section .rodata
.Lwl_local: .asciz "local"
.Lwl_release: .asciz "{\"op\":\"__workspace-release\",\"session\":"
.Lwl_transfer: .asciz ",\"transfer\":true"
.Lwl_create: .asciz "{\"op\":\"create\",\"_ui_host\":true,\"cols\":"
.Lwl_rows: .asciz ",\"rows\":"
.Lwl_cwd: .asciz ",\"cwd\":"
.Lwl_command_field: .asciz ",\"command\":["
.Lwl_uri: .asciz "uri"
.Lwl_history_key: .asciz "history"
.Lwl_anchor_key: .asciz "anchor"
.Lwl_shell_env: .asciz "SHELL"
.Lwl_shell: .asciz "/bin/sh"
.Lwl_localhost: .ascii "localhost"
.Lwl_pane_name: .ascii "pane-"
.Lwl_exe: .asciz "/proc/self/exe"
.Lwl_window_command: .asciz "__native-view"
.Lwl_zero: .quad 0
.Lwl_window_wait: .quad 0,20000000
.Lwl_empty: .asciz ""
.section .data
.Lwl_window_argv: .quad .Lwl_exe,.Lwl_window_command,.Lwl_window_uri,.Lwl_window_flags,.Lwl_window_backend,.Lwl_empty,.Lwl_empty,.Lwl_empty,.Lwl_window_history,.Lwl_window_anchor,0
.section .bss
.balign 8
# Keep all remaining cold storage at its existing offset.
.skip 8
.pushsection .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_workspace_display_begin:
session_workspace_display: .skip 8
.Lhot_workspace_display_end:
.if (.Lhot_workspace_display_end-.Lhot_workspace_display_begin) != 8
.error "hot workspace_display span changed"
.endif
.popsection
.Lwl_command: .skip 8
.Lwl_cwd_buffer: .skip 4096
.Lwl_new_name: .skip 96
.Lwl_window_uri: .skip 256
.Lwl_window_flags: .skip 32
.Lwl_window_backend: .skip 32
.Lwl_window_history: .skip 32
.Lwl_window_anchor: .skip 32
.Lwl_window_history_value: .skip 4
.Lwl_window_index: .skip 4
.Lwl_window_anchor_value: .skip 8
.Lwl_window_deadline: .skip 8
.Lwl_window_id: .skip 8
.Lwl_window_status: .skip 4
.Lwl_transfer_history: .skip 4
.Lwl_transfer_anchor: .skip 8
.Lwl_transfer_root: .skip 8
.Lwl_source_locked: .skip 4
.section .note.GNU-stack,"",@progbits
