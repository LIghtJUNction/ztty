# Native and current-terminal attachments share a stable worker-owned model.
# Input leases, immutable session identity, and bounded queues are independent
# from the frontend process lifetime.
.include "session.inc"
.include "session_view.inc"
.include "actions.inc"
.include "session_workspace.inc"
.section .text
.globl session_view_run,session_view_state,session_view_resize,session_view_preopened
.globl session_view_flush_input,session_view_release_window
.globl session_view_resume,session_view_reload_close
.globl session_view_present_size
.globl session_view_check
.globl session_view_initial_history,session_view_initial_anchor
.set session_view_check,.Lv_check_session
.set session_view_flush_input,.Lv_flush_input
.set session_view_release_window,.Lv_release_window
.weak frontend_read_only,frontend_workspace,frontend_action,frontend_action_arg
.weak frontend_local_action,frontend_action_text,session_workspace_action
.weak session_clipboard_view_poll
.weak session_reload_view_tick
.weak session_reload_view_ready

session_view_resume:
    push %rbx
    push %r12
    push %r13
    movl $1,.Lv_resuming(%rip)
    mov session_workspace_restore_width(%rip),%eax
    mov %eax,.Lv_resume_width(%rip)
    mov session_workspace_restore_height(%rip),%eax
    mov %eax,.Lv_resume_height(%rip)
    call frontend_prepare
    test %eax,%eax
    js .Lv_setup_error
    call session_workspace_runtime_open
    test %eax,%eax
    js .Lv_setup_error
    call session_view_signals_open
    test %eax,%eax
    js .Lv_setup_error
    call session_view_frame
    test %eax,%eax
    js .Lv_setup_error
    call .Lv_publish_readonly
    movl $1,frontend_workspace(%rip)
    jmp .Lv_resume_window_open

session_view_reload_close:
    push %rbx
    call session_workspace_save
    call session_clipboard_view_close
    call session_view_watch_close
    call session_view_signals_close
    cmpl $0,session_view_state+V_WINDOW(%rip)
    je 1f
    mov active_backend(%rip),%r11
    call *24(%r11)
    movl $0,session_view_state+V_WINDOW(%rip)
1:  xor %eax,%eax
    pop %rbx
    ret

session_view_run:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %esi,%r12d
    lea session_view_state(%rip),%rdi
    xor %eax,%eax
    mov $V_SIZE/8,%ecx
    rep stosq
    mov session_view_initial_history(%rip),%eax
    mov %eax,session_view_state+V_HISTORY(%rip)
    mov session_view_initial_anchor(%rip),%rax
    mov %rax,session_view_state+V_ANCHOR(%rip)
    movl $0,session_view_initial_history(%rip)
    movq $0,session_view_initial_anchor(%rip)
    mov %r12d,session_view_state+V_FLAGS(%rip)
    mov session_view_preopened(%rip),%eax
    mov %eax,session_view_state+V_WINDOW(%rip)
    movl $0,session_view_preopened(%rip)
    movl $-1,session_view_state+V_REGFD(%rip)
    movl $-1,session_view_state+V_FRAMEFD(%rip)
    movl $-1,session_view_state+V_WATCHFD(%rip)
    movl $-1,session_view_state+V_SIGFD(%rip)
    movl $-1,session_view_state+V_STDIN_FLAGS(%rip)
    movl $-1,session_view_state+V_STDOUT_FLAGS(%rip)
    movl $-1,session_view_state+V_EXIT(%rip)
    movq $-1,session_view_state+V_LASTREV(%rip)
    movl $1,session_view_state+V_DIRTY(%rip)
    mov initial_cols(%rip),%eax
    mov %eax,session_view_state+V_COLS(%rip)
    mov initial_rows(%rip),%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    lea session_view_selector(%rip),%rdi
    mov %rbx,%rsi
    mov $4096,%edx
    call session_copy_z
    test %rax,%rax
    js .Lv_setup_error
    test $VF_TERMINAL,%r12d
    je 1f
    call session_view_tty_probe
    test %rax,%rax
    js .Lv_tty_error
1:  call session_view_connect
    test %eax,%eax
    js .Lv_setup_error
    # Connect has copied the response's identity, URI and actor into owned state.
    call mcp_json_discard_scratch
    call session_reply_discard_scratch
    call session_theme_update
    call session_view_signals_open
    test %eax,%eax
    js .Lv_setup_error
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    je .Lv_open_native
    # connect loads the worker geometry; the viewer keeps its own dimensions.
    call session_view_tty_resize
    call session_view_resize
    test %eax,%eax
    js .Lv_setup_error
    call session_view_tty_open
    test %eax,%eax
    js .Lv_setup_error
    jmp .Lv_open_watch
.Lv_open_native:
    call .Lv_claim_window
    test %eax,%eax
    js .Lv_setup_error
    cmpl $0,session_view_state+V_JOIN(%rip)
    jne .Lv_cleanup
    call session_workspace_init
    test %eax,%eax
    js .Lv_setup_error
    call session_view_frame
    test %eax,%eax
    js .Lv_setup_error
    call .Lv_publish_readonly
    lea frontend_workspace(%rip),%rax
    test %rax,%rax
    je 2f
    movl $1,(%rax)
2:  cmpl $0,session_view_state+V_WINDOW(%rip)
    jne .Lv_window_opened
.Lv_resume_window_open:
    mov display_name(%rip),%rdi
    mov authority_name(%rip),%rsi
    mov window_title(%rip),%rdx
    mov active_backend(%rip),%r11
    call *0(%r11)
    test %rax,%rax
    js .Lv_window_error
    movl $1,session_view_state+V_WINDOW(%rip)
.Lv_window_opened:
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 4(%r11),%eax
    mov %eax,session_view_state+V_COLS(%rip)
    mov 8(%r11),%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    call session_view_lock
    test %eax,%eax
    js .Lv_setup_error
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 72(%r11),%rax
    mov session_view_state+V_SLOT(%rip),%rdx
    mov %rax,S_VIEW_WINDOW(%rdx)
    test %rax,%rax
    jne 0f
    mov session_view_state+V_ATTACHMENT(%rip),%rax
0:  mov %rax,S_VIEW_WORKSPACE(%rdx)
    call session_view_unlock
    call session_workspace_window_publish
    call session_workspace_apply_size
    test %eax,%eax
    js .Lv_setup_error
    cmpl $1,session_workspace_model+W_COUNT(%rip)
    ja .Lv_open_watch
    call session_view_resize
    test %eax,%eax
    js .Lv_setup_error
.Lv_open_watch:
    call session_view_watch_open
    test %eax,%eax
    js .Lv_setup_error
    cmpl $0,.Lv_resuming(%rip)
    je .Lv_loop
    call .Lv_resume_present
    test %eax,%eax
    js .Lv_setup_error
    movl $0,.Lv_resuming(%rip)
    lea session_reload_view_ready(%rip),%rax
    test %rax,%rax
    je .Lv_loop
    xor %edi,%edi
    call *%rax
.Lv_loop:
    cmpl $0,session_view_state+V_STOP(%rip)
    jne .Lv_cleanup
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 91f
    lea session_reload_view_tick(%rip),%rax
    test %rax,%rax
    je 91f
    call *%rax
91:
    call config_poll
    test %eax,%eax
    jz .Lv_config_done
    js .Lv_config_error
    call session_theme_update
    movl $1,session_view_state+V_DIRTY(%rip)
    jmp .Lv_config_done
.Lv_config_error:
    call config_report_error
.Lv_config_done:
    call session_workspace_tick
    cmpl $0,session_view_state+V_STOP(%rip)
    jne .Lv_cleanup
    call .Lv_check_session
    test %eax,%eax
    js .Lv_disconnected
    call .Lv_flush_input
    call monotonic_ms
    mov %rax,%r13
    cmpq $0,session_view_state+V_ESCAPE_DEADLINE(%rip)
    je 1f
    cmp session_view_state+V_ESCAPE_DEADLINE(%rip),%r13
    jb 1f
    mov session_view_state+V_INPUTLEN(%rip),%eax
    lea session_view_input(%rip),%rdi
    add %rax,%rdi
    call session_detach_flush
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 0f
    add %eax,session_view_state+V_INPUTLEN(%rip)
0:
    movq $0,session_view_state+V_ESCAPE_DEADLINE(%rip)
    call .Lv_flush_input
1:  cmpl $0,session_view_state+V_DETACH(%rip)
    je 3f
    mov session_view_state+V_INPUTLEN(%rip),%eax
    cmp session_view_state+V_INPUTOFF(%rip),%eax
    jne 2f
    mov session_view_state+V_SLOT(%rip),%rax
    cmpl $0,S_QUEUE_BYTES(%rax)
    je .Lv_cleanup
2:  cmp session_view_state+V_DETACH_DEADLINE(%rip),%r13
    jb 3f
    movl $1,session_view_state+V_RESULT(%rip)
    jmp .Lv_cleanup
3:  cmpl $0,session_view_state+V_WINDOW(%rip)
    je .Lv_tty_tick
    call .Lv_backend_pending
    test %eax,%eax
    je 4f
    call .Lv_handle_window
4:  lea session_clipboard_view_poll(%rip),%rax
    test %rax,%rax
    je 5f
    call *%rax
5:  cmpl $0,session_view_state+V_DIRTY(%rip)
    je .Lv_exit_ready
    cmp session_view_state+V_NEXTFRAME(%rip),%r13
    jb .Lv_exit_ready
    call .Lv_fetch_frame
    test %eax,%eax
    js .Lv_frame_error
    mov active_backend(%rip),%r11
    call *16(%r11)
    test %rax,%rax
    js .Lv_setup_error
    movl $0,session_view_state+V_DIRTY(%rip)
    jmp .Lv_exit_ready
.Lv_tty_tick:
    call session_view_flush_output
    cmpl $0,session_view_state+V_OUTLEN(%rip)
    jne .Lv_exit_ready
    cmpl $0,session_view_state+V_RENDER_ACTIVE(%rip)
    jne 6f
    cmpl $0,session_view_state+V_DIRTY(%rip)
    je .Lv_exit_ready
    cmp session_view_state+V_NEXTFRAME(%rip),%r13
    jb .Lv_exit_ready
    call .Lv_fetch_frame
    test %eax,%eax
    js .Lv_frame_error
6:  call session_view_render_tty
    test %eax,%eax
    js .Lv_setup_error
    call session_view_flush_output
.Lv_exit_ready:
    cmpl $1,session_workspace_model+W_COUNT(%rip)
    ja .Lv_poll
    cmpl $0,session_view_state+V_EXIT(%rip)
    jl .Lv_poll
    cmpl $0,session_view_state+V_DIRTY(%rip)
    jne .Lv_poll
    cmpl $0,session_view_state+V_RENDER_ACTIVE(%rip)
    jne .Lv_poll
    cmpl $0,session_view_state+V_OUTLEN(%rip)
    jne .Lv_poll
    mov session_view_state+V_EXIT(%rip),%eax
    mov %eax,session_view_state+V_RESULT(%rip)
    jmp .Lv_cleanup
.Lv_poll:
    call .Lv_poll_once
    test %eax,%eax
    js .Lv_setup_error
    jmp .Lv_loop
.Lv_frame_error:
    incl session_view_state+V_FAILURES(%rip)
    cmpl $3,session_view_state+V_FAILURES(%rip)
    jae .Lv_setup_error
    lea 50(%r13),%rax
    mov %rax,session_view_state+V_NEXTFRAME(%rip)
    jmp .Lv_poll
.Lv_disconnected:
    # A broker close can retire the focused slot after workspace_tick has
    # inspected it. Let the next tick wait for its child and remove that pane.
    cmp $-2,%eax
    jne 1f
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 1f
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    je .Lv_loop
1:
    # Explicit session close/retirement wakes every viewer without reusing it.
    cmpl $0,session_view_state+V_DETACH(%rip)
    jne .Lv_cleanup
    movl $1,session_view_state+V_RESULT(%rip)
    jmp .Lv_cleanup
.Lv_tty_error:
    lea .Lv_tty_text(%rip),%rsi
    mov $.Lv_tty_end-.Lv_tty_text,%edx
    jmp .Lv_report_error
.Lv_window_error:
    cmpl $0,.Lv_resuming(%rip)
    jne .Lv_resume_failed
    lea .Lv_window_text(%rip),%rsi
    mov $.Lv_window_end-.Lv_window_text,%edx
    jmp .Lv_report_error
.Lv_setup_error:
    cmpl $0,.Lv_resuming(%rip)
    jne .Lv_resume_failed
    lea .Lv_error_text(%rip),%rsi
    mov $.Lv_error_end-.Lv_error_text,%edx
.Lv_report_error:
    mov $2,%edi
    call write_all
    movl $1,session_view_state+V_RESULT(%rip)
.Lv_cleanup:
    call session_view_watch_close
    call session_workspace_cleanup
    call session_view_release
    call session_clipboard_view_close
    call .Lv_release_window
    cmpl $0,session_view_state+V_WINDOW(%rip)
    je 7f
    mov active_backend(%rip),%r11
    call *24(%r11)
    movl $0,session_view_state+V_WINDOW(%rip)
7:  call session_view_tty_close
    call session_view_signals_close
    cmpl $0,session_view_state+V_REGOWN(%rip)
    je 8f
    mov $11,%eax
    mov session_registry(%rip),%rdi
    mov $REGISTRY_SIZE,%esi
    syscall
    movq $0,session_registry(%rip)
8:  mov session_view_state+V_REGFD(%rip),%edi
    test %edi,%edi
    js 9f
    mov $3,%eax
    syscall
9:  mov session_view_state+V_RESULT(%rip),%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lv_resume_failed:
    call session_view_reload_close
    lea session_reload_view_ready(%rip),%rax
    test %rax,%rax
    je 1f
    mov $-5,%edi
    call *%rax
1:  lea session_reload_view_tick(%rip),%rax
    test %rax,%rax
    je 2f
    call *%rax
2:  mov session_workspace_mailbox(%rip),%rdi
    test %rdi,%rdi
    je 3f
    add $80,%rdi
    mov (%rdi),%edx
    xor %esi,%esi
    lea .Lv_close_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    jmp 1b
3:  mov $35,%eax
    lea .Lv_close_timeout(%rip),%rdi
    xor %esi,%esi
    syscall
    jmp 1b

# ConfigureWindow is asynchronous. Publish a restored X11 view only after a
# configured frame has actually been painted at the saved outer dimensions.
# Wayland configure remains authoritative when the compositor changes size.
session_view_present_size:
    push %rbx
    mov %edi,.Lv_resume_width(%rip)
    mov %esi,.Lv_resume_height(%rip)
    mov active_backend(%rip),%r11
    call *64(%r11)
    test %eax,%eax
    js 1f
    call .Lv_resume_present
1:  pop %rbx
    ret
.Lv_resume_present:
    push %rbx
    call monotonic_ms
    lea 2000(%rax),%rbx
    movl $1,session_view_state+V_DIRTY(%rip)
1:  lea x11_backend(%rip),%rax
    cmp active_backend(%rip),%rax
    jne 10f
    mov .Lv_resume_width(%rip),%eax
    test %eax,%eax
    je 10f
    cmp x11_surface_width(%rip),%eax
    jne 2f
    mov .Lv_resume_height(%rip),%eax
    cmp x11_surface_height(%rip),%eax
    jne 2f
10: cmpl $0,session_view_state+V_DIRTY(%rip)
    je 11f
    mov active_backend(%rip),%r11
    call *16(%r11)
    test %eax,%eax
    js 5f
    movl $0,session_view_state+V_DIRTY(%rip)
11:
    lea x11_backend(%rip),%rax
    cmp active_backend(%rip),%rax
    jne 4f
    mov .Lv_resume_width(%rip),%eax
    test %eax,%eax
    je 4f
    cmp session_workspace_model+W_WIDTH(%rip),%eax
    jne 2f
    mov .Lv_resume_height(%rip),%eax
    cmp session_workspace_model+W_HEIGHT(%rip),%eax
    jne 2f
    mov active_backend(%rip),%rax
    mov 32(%rax),%rax
    testl $4,64(%rax)
    je 4f
2:  call monotonic_ms
    cmp %rbx,%rax
    jae 6f
    call .Lv_backend_pending
    test %eax,%eax
    jne 3f
    mov active_backend(%rip),%rax
    mov 32(%rax),%rax
    mov (%rax),%edx
    mov %edx,.Lv_resume_poll(%rip)
    mov 64(%rax),%edx
    mov %edx,.Lv_resume_poll+4(%rip)
    mov $7,%eax
    lea .Lv_resume_poll(%rip),%rdi
    mov $1,%esi
    mov $50,%edx
    syscall
    cmp $-4,%rax
    je 1b
    test %eax,%eax
    js 5f
    je 1b
3:  call .Lv_handle_window
    jmp 1b
4:  xor %eax,%eax
5:  pop %rbx
    ret
6:  mov $-110,%eax
    jmp 5b

.Lv_fetch_frame:
    push %rbx
    mov session_view_state+V_SLOT(%rip),%rbx
    cmpl $0,session_view_state+V_VALID(%rip)
    je 1f
    mov S_FRAME_REV(%rbx),%rax
    cmp session_view_state+V_LASTREV(%rip),%rax
    je 2f
1:  call session_view_frame
    test %eax,%eax
    js 3f
2:  call monotonic_ms
    add $16,%rax
    mov %rax,session_view_state+V_NEXTFRAME(%rip)
    xor %eax,%eax
3:  pop %rbx
    ret

.Lv_check_session:
    push %rbx
    call session_view_lock
    test %eax,%eax
    js 9f
    mov session_view_state+V_SLOT(%rip),%rbx
    mov S_FRAME_REV(%rbx),%rax
    cmp session_view_state+V_LASTREV(%rip),%rax
    je 1f
    movl $1,session_view_state+V_DIRTY(%rip)
1:  cmpl $0,S_EOF(%rbx)
    je 2f
    mov S_EXIT(%rbx),%eax
    mov %eax,session_view_state+V_EXIT(%rip)
2:  testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jne .Lv_check_lease
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    cmp S_VIEW_TOKEN(%rbx),%rax
    jne .Lv_check_bad
    cmpl $0,S_ATTACH(%rbx)
    jne 3f
    movl $1,session_view_state+V_DETACH(%rip)
    movl $1,session_view_state+V_STOP(%rip)
    jmp 5f
3:  mov session_view_state+V_FLAGS(%rip),%eax
    call session_workspace_sync_control
    mov session_view_state+V_FLAGS(%rip),%eax
    and $VF_OBSERVE,%eax
    jnz 4f
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    xor $1,%eax
    or S_VIEW_OBSERVE(%rbx),%eax
4:  mov %eax,S_VIEW_READONLY(%rbx)
    cmp session_view_state+V_READONLY(%rip),%eax
    je 5f
    mov %eax,session_view_state+V_READONLY(%rip)
    movl $1,session_view_state+V_DIRTY(%rip)
    movl $0,session_view_state+V_INPUTLEN(%rip)
    movl $0,session_view_state+V_INPUTOFF(%rip)
5:  call .Lv_publish_readonly
    jmp .Lv_check_ok
.Lv_check_lease:
    cmpl $0,session_view_state+V_OWNS(%rip)
    je .Lv_check_ok
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lv_check_bad
.Lv_check_ok:
    call session_view_unlock
    xor %eax,%eax
    jmp 9f
.Lv_check_bad:
    call session_view_unlock
    mov $-13,%eax
9:  pop %rbx
    ret

.Lv_publish_readonly:
    mov session_view_state+V_ID(%rip),%rax
    mov %rax,frontend_context_id(%rip)
    mov session_view_state+V_SLOT(%rip),%rax
    test %rax,%rax
    je 0f
    mov S_CONTROL_EPOCH(%rax),%rax
    mov %rax,frontend_owner_epoch(%rip)
0:
    lea session_ui_view_action(%rip),%rax
    mov %rax,frontend_ui_action_hook(%rip)
    lea frontend_read_only(%rip),%rax
    test %rax,%rax
    je 1f
    mov session_view_state+V_READONLY(%rip),%edx
    mov %edx,(%rax)
1:  ret

.Lv_claim_window:
    push %rbx
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    mov S_VIEW_PID(%rbx),%edi
    test %edi,%edi
    jle 2f
    cmpl $0,S_ATTACH(%rbx)
    je 2f
    call session_process_start
    test %rax,%rax
    je 2f
    cmp S_VIEW_START(%rbx),%rax
    jne 2f
    movl $1,session_view_state+V_JOIN(%rip)
    mov session_view_state+V_READONLY(%rip),%eax
    mov %eax,S_VIEW_READONLY(%rbx)
    mov session_view_state+V_FLAGS(%rip),%eax
    and $VF_OBSERVE,%eax
    mov %eax,S_VIEW_OBSERVE(%rbx)
    mov session_view_state+V_FLAGS(%rip),%eax
    mov %eax,S_VIEW_FLAGS(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    jmp 4f
2:  mov session_registry(%rip),%rdx
    mov $1,%eax
    lock xadd %rax,R_NEXT_ATTACHMENT(%rdx)
    inc %rax
    mov %rax,session_view_state+V_ATTACHMENT(%rip)
    mov %rax,S_VIEW_TOKEN(%rbx)
    mov session_view_state+V_PID(%rip),%eax
    mov %eax,S_VIEW_PID(%rbx)
    mov %rax,S_VIEW_WORKSPACE(%rbx)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,S_VIEW_START(%rbx)
    mov session_view_state+V_READONLY(%rip),%eax
    mov %eax,S_VIEW_READONLY(%rbx)
    mov session_view_state+V_FLAGS(%rip),%eax
    and $VF_OBSERVE,%eax
    mov %eax,S_VIEW_OBSERVE(%rbx)
    mov backend_choice(%rip),%eax
    test %eax,%eax
    jne 3f
    mov $1,%eax
    lea wayland_backend(%rip),%rdx
    cmp active_backend(%rip),%rdx
    jne 3f
    inc %eax
3:  mov %eax,S_VIEW_BACKEND(%rbx)
    mov session_view_state+V_FLAGS(%rip),%eax
    mov %eax,S_VIEW_FLAGS(%rbx)
    movq $0,S_VIEW_WIDTH(%rbx)
    movl $1,S_ATTACH(%rbx)
    movl $1,S_VIEW_VISIBLE(%rbx)
    mov %rbx,%rdi
    mov $1,%esi
    call session_ui_host_locked
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
4:  call session_view_unlock
    xor %eax,%eax
5:  pop %rbx
    ret

.Lv_release_window:
    push %rbx
    movl $0,.Lv_wait_close(%rip)
    cmpq $0,session_view_state+V_ATTACHMENT(%rip)
    je 5f
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    cmp S_VIEW_TOKEN(%rbx),%rax
    jne 4f
    mov %rbx,%rdi
    xor %esi,%esi
    call session_ui_host_locked
    movl $0,S_ATTACH(%rbx)
    movl $0,S_VIEW_VISIBLE(%rbx)
    movl $0,S_WORKSPACE_FD(%rbx)
    movl $0,S_VIEW_PID(%rbx)
    movq $0,S_VIEW_START(%rbx)
    movq $0,S_VIEW_WORKSPACE(%rbx)
    movq $0,S_VIEW_TOKEN(%rbx)
    movq $0,S_VIEW_WINDOW(%rbx)
    movq $0,S_VIEW_WIDTH(%rbx)
    testl $VF_LAUNCHED,session_view_state+V_FLAGS(%rip)
    je 3f
    cmpl $0,session_view_state+V_WINDOW(%rip)
    je 3f
    cmpl $0,S_PERSISTENT(%rbx)
    jne 3f
    cmpl $0,session_view_state+V_DETACH(%rip)
    jne 3f
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 3f
    movl $3,S_USED(%rbx)
    movl $1,.Lv_wait_close(%rip)
    mov %rbx,%rdi
    mov $SESSION_CMD_CLOSE,%esi
    call session_request
3:  lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
4:  call session_view_unlock
    cmpl $0,.Lv_wait_close(%rip)
    je 5f
    call monotonic_ms
    add $2000,%rax
    mov %rax,.Lv_close_deadline(%rip)
6:  mov session_view_state+V_ID(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne 5f
    cmpl $0,S_RUNNING(%rbx)
    je 5f
    call monotonic_ms
    cmp .Lv_close_deadline(%rip),%rax
    jae 7f
    mov S_CHANGE(%rbx),%edx
    mov $202,%eax
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    lea .Lv_close_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp 6b
7:  movl $1,session_view_state+V_RESULT(%rip)
5:  pop %rbx
    ret

session_view_resize:
    push %rbx
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 4f
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 3f
    mov session_view_state+V_COLS(%rip),%eax
    cmp S_COLS(%rbx),%eax
    jne 1f
    mov session_view_state+V_ROWS(%rip),%eax
    cmp S_ROWS(%rbx),%eax
    je 3f
1:  mov session_view_state+V_COLS(%rip),%eax
    mov %rax,S_ARG0(%rbx)
    mov session_view_state+V_ROWS(%rip),%eax
    mov %rax,S_ARG1(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_RESIZE,%esi
    call session_request
    mov %eax,%ebx
    call session_view_unlock
    mov %ebx,%eax
    jmp 5f
3:  call session_view_unlock
4:  xor %eax,%eax
5:  pop %rbx
    ret

.Lv_compact_input:
    mov session_view_state+V_INPUTOFF(%rip),%eax
    test %eax,%eax
    je 1f
    mov session_view_state+V_INPUTLEN(%rip),%ecx
    sub %eax,%ecx
    mov %ecx,session_view_state+V_INPUTLEN(%rip)
    lea session_view_input(%rip),%rdi
    lea (%rdi,%rax),%rsi
    rep movsb
    movl $0,session_view_state+V_INPUTOFF(%rip)
1:  ret
.Lv_flush_input:
    push %rbx
    push %r12
    sub $8,%rsp
1:  mov session_view_state+V_INPUTLEN(%rip),%r12d
    sub session_view_state+V_INPUTOFF(%rip),%r12d
    jz 5f
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 5f
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    jne 11f
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    cmp S_VIEW_TOKEN(%rbx),%rax
    jne 4f
    call session_workspace_sync_control
    mov session_view_state+V_INPUTLEN(%rip),%r12d
    sub session_view_state+V_INPUTOFF(%rip),%r12d
    jz 4f
11:
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 4f
    mov $65536,%eax
    cmp %eax,%r12d
    cmova %eax,%r12d
    lea S_INPUT(%rbx),%rdi
    lea session_view_input(%rip),%rsi
    mov session_view_state+V_INPUTOFF(%rip),%eax
    add %rax,%rsi
    mov %r12d,%ecx
    rep movsb
    mov %r12d,S_LENGTH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_WRITE,%esi
    call session_request
    mov %eax,%ebx
    call session_view_unlock
    test %ebx,%ebx
    js 5f
    add %r12d,session_view_state+V_INPUTOFF(%rip)
    jmp 1b
4:  call session_view_unlock
5:  call .Lv_compact_input
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

.Lv_read_input:
    push %rbx
    call .Lv_compact_input
    mov $65536,%edx
    mov $VIEW_INPUT_CAPACITY-128,%eax
    sub session_view_state+V_INPUTLEN(%rip),%eax
    cmp %eax,%edx
    cmova %eax,%edx
    test %edx,%edx
    jz 5f
    xor %eax,%eax
    xor %edi,%edi
    lea .Lv_read_buffer(%rip),%rsi
    syscall
    test %rax,%rax
    jg 1f
    cmp $-4,%rax
    je 5f
    cmp $-11,%rax
    je 5f
    movl $1,session_view_state+V_INPUT_EOF(%rip)
    call .Lv_start_detach
    jmp 5f
1:  mov %rax,%rsi
    lea .Lv_read_buffer(%rip),%rdi
    mov session_view_state+V_INPUTLEN(%rip),%ebx
    lea session_view_input(%rip),%rdx
    add %rbx,%rdx
    call session_detach_feed
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 2f
    add %eax,session_view_state+V_INPUTLEN(%rip)
    test %eax,%eax
    je 2f
    movl $0,session_view_state+V_HISTORY(%rip)
2:  test %edx,%edx
    jz 3f
    call .Lv_start_detach
3:  cmpl $0,session_detach_pending(%rip)
    je 4f
    call monotonic_ms
    add $30,%rax
    mov %rax,session_view_state+V_ESCAPE_DEADLINE(%rip)
    jmp 5f
4:  movq $0,session_view_state+V_ESCAPE_DEADLINE(%rip)
5:  pop %rbx
    ret
.Lv_start_detach:
    sub $8,%rsp
    movl $1,session_view_state+V_DETACH(%rip)
    call monotonic_ms
    add $5000,%rax
    mov %rax,session_view_state+V_DETACH_DEADLINE(%rip)
    add $8,%rsp
    ret

.Lv_backend_pending:
    xor %eax,%eax
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,32(%r11)
    jne 2f
    cmpl $0,68(%r11)
    jne 2f
    mov session_view_state+V_INPUTLEN(%rip),%edx
    cmp $VIEW_INPUT_CAPACITY-4096,%edx
    ja 3f
    cmpl $0,16(%r11)
    jne 2f
    cmpl $0,24(%r11)
    je 3f
2:  mov $1,%eax
3:  ret
.Lv_handle_window:
    push %rbx
    call .Lv_compact_input
    mov $VIEW_INPUT_CAPACITY,%eax
    sub session_view_state+V_INPUTLEN(%rip),%eax
    mov $4096,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 1f
    cmp $32,%eax
    jae 2f
1:  xor %eax,%eax
2:  mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov %eax,20(%r11)
    mov active_backend(%rip),%r11
    call *8(%r11)
    test %rax,%rax
    js 9f
    mov %eax,%ebx
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,28(%r11)
    jge 21f
    movl $0,28(%r11)
    mov $2,%edi
    lea .Lv_clipboard_error(%rip),%rsi
    mov $.Lv_clipboard_error_end-.Lv_clipboard_error,%edx
    call write_all
21:
    test $4,%ebx
    je 3f
    movl $1,session_view_state+V_STOP(%rip)
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,36(%r11)
    je 3f
    mov $2,%edi
    lea .Lv_backend_error(%rip),%rsi
    mov $.Lv_backend_error_end-.Lv_backend_error,%edx
    call write_all
    movl $1,session_view_state+V_RESULT(%rip)
    jmp 10f
3:  test $2,%ebx
    je 4f
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 31f
    movl $1,session_workspace_model+W_REPAINT(%rip)
    jmp 4f
31:
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 4(%r11),%eax
    mov %eax,session_view_state+V_COLS(%rip)
    mov 8(%r11),%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    call session_view_resize
    test %eax,%eax
    js 9f
4:  test $16,%ebx
    je 5f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    movslq 40(%r11),%rax
    mov term_frame_view_offset(%rip),%edx
    add %rdx,%rax
    mov $0,%edx
    test %rax,%rax
    cmovs %rdx,%rax
    mov term_frame_history_count(%rip),%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
    mov %eax,session_view_state+V_HISTORY(%rip)
    mov term_primary_line(%rip),%rdx
    sub %rax,%rdx
    mov %rdx,session_view_state+V_ANCHOR(%rip)
    movl $0,session_view_state+V_VALID(%rip)
5:  test $8,%ebx
    je 7f
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 7f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 12(%r11),%ecx
    mov $VIEW_INPUT_CAPACITY,%eax
    sub session_view_state+V_INPUTLEN(%rip),%eax
    cmp %eax,%ecx
    ja 9f
    mov 56(%r11),%rsi
    lea session_view_input(%rip),%rdi
    mov session_view_state+V_INPUTLEN(%rip),%eax
    add %rax,%rdi
    add %ecx,session_view_state+V_INPUTLEN(%rip)
    rep movsb
    movl $0,session_view_state+V_HISTORY(%rip)
    movl $0,session_view_state+V_VALID(%rip)
7:  test $27,%ebx
    je 8f
    movl $1,session_view_state+V_DIRTY(%rip)
8:  lea frontend_action(%rip),%rax
    test %rax,%rax
    je 10f
    mov (%rax),%edi
    movl $0,(%rax)
    test %edi,%edi
    je 10f
    lea frontend_action_arg(%rip),%rax
    mov (%rax),%esi
    cmp $ACTION_SEARCH,%edi
    jb 80f
    cmp $ACTION_RELOAD,%edi
    je 82f
    cmp $34,%edi
    jne 81f
80:
    lea session_workspace_action(%rip),%rax
    test %rax,%rax
    je 10f
    call *%rax
    jmp 10f
81: lea frontend_local_action(%rip),%rax
    test %rax,%rax
    je 10f
    lea frontend_action_text(%rip),%rdx
    call *%rax
    jmp 10f
82: call config_reload
    test %eax,%eax
    js 83f
    call session_theme_update
    movl $1,session_view_state+V_DIRTY(%rip)
    jmp 10f
83: call config_report_error
    jmp 10f
9:  movl $1,session_view_state+V_STOP(%rip)
    movl $1,session_view_state+V_RESULT(%rip)
10: pop %rbx
    ret

# poll five independently bounded surfaces. Queue availability is published
# by the worker and wakes the pipe, avoiding retry timers under backpressure.
.Lv_poll_once:
    push %rbx
    push %r12
    push %r13
    lea .Lv_pollfds(%rip),%rdi
    xor %eax,%eax
    mov $6,%ecx
    rep stosq
    mov session_view_state+V_WATCHFD(%rip),%eax
    mov %eax,.Lv_pollfds(%rip)
    movw $1,.Lv_pollfds+4(%rip)
    mov session_view_state+V_SIGFD(%rip),%eax
    mov %eax,.Lv_pollfds+8(%rip)
    movw $1,.Lv_pollfds+12(%rip)
    movl $-1,.Lv_pollfds+16(%rip)
    movl $-1,.Lv_pollfds+24(%rip)
    movl $-1,.Lv_pollfds+32(%rip)
    mov config_watch_fd(%rip),%eax
    mov %eax,.Lv_pollfds+40(%rip)
    movw $1,.Lv_pollfds+44(%rip)
    mov $1000,%r12d
    call monotonic_ms
    mov %rax,%r13
    cmpq $0,session_view_state+V_ESCAPE_DEADLINE(%rip)
    je 1f
    mov session_view_state+V_ESCAPE_DEADLINE(%rip),%rax
    call .Lv_deadline
1:  cmpl $0,session_view_state+V_DETACH(%rip)
    je 2f
    mov session_view_state+V_DETACH_DEADLINE(%rip),%rax
    call .Lv_deadline
2:  cmpl $0,session_view_state+V_DIRTY(%rip)
    je 3f
    cmpl $0,session_view_state+V_OUTLEN(%rip)
    jne 3f
    mov session_view_state+V_NEXTFRAME(%rip),%rax
    call .Lv_deadline
3:  cmpl $0,session_view_state+V_WINDOW(%rip)
    jne .Lvp_window
    cmpl $0,session_view_state+V_OUTLEN(%rip)
    je 4f
    movl $1,.Lv_pollfds+32(%rip)
    movw $4,.Lv_pollfds+36(%rip)
4:  cmpl $0,session_view_state+V_DETACH(%rip)
    jne .Lvp_call
    cmpl $VIEW_INPUT_CAPACITY-256,session_view_state+V_INPUTLEN(%rip)
    ja .Lvp_call
    movl $0,.Lv_pollfds+16(%rip)
    movw $1,.Lv_pollfds+20(%rip)
    jmp .Lvp_call
.Lvp_window:
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 0(%r11),%eax
    mov %eax,.Lv_pollfds+24(%rip)
    mov 64(%r11),%eax
    cmpl $0,16(%r11)
    je 5f
    cmpl $VIEW_INPUT_CAPACITY-32,session_view_state+V_INPUTLEN(%rip)
    jbe 5f
    and $-2,%eax
5:  mov %ax,.Lv_pollfds+28(%rip)
    mov 68(%r11),%eax
    test %eax,%eax
    jz 6f
    add %r13,%rax
    call .Lv_deadline
6:  cmpl $0,32(%r11)
    je 7f
    lea 100(%r13),%rax
    call .Lv_deadline
7:  cmpl $VIEW_INPUT_CAPACITY-4096,session_view_state+V_INPUTLEN(%rip)
    ja .Lvp_call
    cmpl $0,16(%r11)
    jne 8f
    cmpl $0,24(%r11)
    je .Lvp_call
8:  xor %r12d,%r12d
.Lvp_call:
    mov $7,%eax
    lea .Lv_pollfds(%rip),%rdi
    mov $6,%esi
    mov %r12d,%edx
    syscall
    cmp $-4,%rax
    je .Lvp_ok
    test %rax,%rax
    js .Lvp_return
    testw $0x39,.Lv_pollfds+6(%rip)
    je 1f
    call session_view_watch_drain
1:  testw $0x39,.Lv_pollfds+14(%rip)
    je 2f
    call session_view_signals_read
2:  testw $0x39,.Lv_pollfds+22(%rip)
    je 3f
    call .Lv_read_input
3:  testw $0x3f,.Lv_pollfds+30(%rip)
    je 4f
    call .Lv_handle_window
4:  testw $0x3c,.Lv_pollfds+38(%rip)
    je .Lvp_ok
    call session_view_flush_output
.Lvp_ok:
    xor %eax,%eax
.Lvp_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lv_deadline:
    sub %r13,%rax
    mov $0,%edx
    cmovs %rdx,%rax
    mov $2147483647,%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
    cmp $-1,%r12d
    je 1f
    cmp %r12d,%eax
    jae 2f
1:  mov %eax,%r12d
2:  ret

.section .rodata
.Lv_error_text: .ascii "ztty: session attachment failed or input control changed\n"
.Lv_error_end:
.Lv_window_text: .ascii "ztty: cannot open the selected window backend\n"
.Lv_window_end:
.Lv_backend_error: .ascii "ztty: window backend connection lost or protocol failed\n"
.Lv_backend_error_end:
.Lv_tty_text: .ascii "ztty: terminal attachment requires a terminal on stdin and stdout\n"
.Lv_tty_end:
.Lv_clipboard_error: .ascii "ztty: clipboard transfer cancelled (unavailable, invalid, too large or timed out)\n"
.Lv_clipboard_error_end:
.Lv_close_timeout: .quad 0,100000000
.section .bss
.balign 16
    .skip 336 # Complete state span lives in .bss.hot_extra.
.Lv_read_buffer: .skip 65536
.balign 8
    .skip 12 # Keep the ordinary BSS offsets after the relocated close controls.
.pushsection .data,"aw",@progbits
.balign 8
.Lv_close_deadline: .quad 0
.Lv_wait_close: .long 0
.popsection
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_view_begin:
.Lv_resuming: .skip 4
.Lv_resume_width: .skip 4
.Lv_resume_height: .skip 4
.Lv_resume_poll: .skip 8
.balign 16
session_view_state: .skip V_SIZE
session_view_preopened: .skip 4
session_view_initial_history: .skip 4
.balign 8
session_view_initial_anchor: .skip 8
.Lv_pollfds: .skip 48
.Lhot_extra_view_end:
