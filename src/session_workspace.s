.weak frontend_rows_prefetch
.weak frontend_damage_prepare_hook
.include "theme.inc"
# Native panes are separate worker models rendered into clipped sub-surfaces.
# Per-pane frames are private immutable copies, never aliases of a worker's
# reusable export memfd. A failed import is never presented as a partial frame.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "actions.inc"
.include "ui.inc"
.section .text
.globl session_workspace_init,session_workspace_save,session_workspace_load
.globl session_workspace_switch,session_workspace_import,session_workspace_store_frame
.globl session_workspace_paint,session_workspace_pointer,session_workspace_tick
.globl session_workspace_cleanup,session_workspace_action,session_workspace_refresh
.globl session_workspace_fd,session_workspace_mailbox,session_workspace_cache_bytes
.globl session_workspace_action_result
.globl session_workspace_runtime_open,session_workspace_window_publish
.globl session_workspace_apply_size
.globl session_workspace_sync_control
.globl session_workspace_model_forget,session_workspace_model_bind
.globl session_workspace_input_buffers
.set session_workspace_input_buffers,.Lws_inputs
.weak session_workspace_mailbox_open,session_workspace_mailbox_poll
.weak session_workspace_mailbox_close,session_workspace_spawn,session_workspace_drop
.weak session_workspace_providers
.weak frontend_overlay_generation

session_workspace_init:
    push %rbx
    call session_workspace_model_forget
    call workspace_tree_reset
    movl $1,session_workspace_model+W_ENABLED(%rip)
    movl $0,session_workspace_model+W_LOADED(%rip)
    movl $1,session_workspace_panes+P_USED(%rip)
    call session_workspace_save
    xor %edi,%edi
    mov $1,%esi
    call workspace_tree_add
    call session_workspace_runtime_open
    pop %rbx
    ret
session_workspace_runtime_open:
    push %rbx
    mov $1,%edi
    call term_ui_set_host
    call session_workspace_display_key
    lea session_workspace_paint(%rip),%rax
    mov %rax,frontend_paint_hook(%rip)
    lea session_workspace_pointer(%rip),%rax
    mov %rax,frontend_pointer_hook(%rip)
    lea .Lws_ime_rect(%rip),%rax
    mov %rax,frontend_ime_rect_hook(%rip)
    lea session_workspace_mailbox_open(%rip),%rax
    test %rax,%rax
    jz 1f
    cmpq $0,session_workspace_mailbox(%rip)
    jne 1f
    call *%rax
    test %eax,%eax
    js 2f
1:  lea session_workspace_providers(%rip),%rax
    test %rax,%rax
    jz 11f
    call *%rax
11: xor %eax,%eax
2:  pop %rbx
    ret

session_workspace_window_publish:
    push %rbx
    push %r12
    push %r13
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 5f
    lea session_workspace_panes(%rip),%rbx
    mov $WORKSPACE_PANES,%r12d
1:  cmpl $0,P_USED(%rbx)
    je 4f
    mov V_SLOT(%rbx),%r13
    lea S_LOCK(%r13),%rdi
    call session_lock
    test %eax,%eax
    js 4f
    mov V_ID(%rbx),%rax
    cmp S_ID(%r13),%rax
    jne 3f
    mov V_ATTACHMENT(%rbx),%rax
    cmp S_VIEW_TOKEN(%r13),%rax
    jne 3f
    mov active_backend(%rip),%rax
    mov 32(%rax),%rax
    mov 72(%rax),%rax
    mov %rax,S_VIEW_WINDOW(%r13)
    test %rax,%rax
    jne 2f
    mov session_view_state+V_PID(%rip),%eax
2:  mov %rax,S_VIEW_WORKSPACE(%r13)
    mov session_workspace_fd(%rip),%eax
    mov %eax,S_WORKSPACE_FD(%r13)
    mov session_view_state+V_PID(%rip),%eax
    mov %eax,S_VIEW_PID(%r13)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,S_VIEW_START(%r13)
3:  lea S_LOCK(%r13),%rdi
    call session_unlock
4:  add $P_SIZE,%rbx
    dec %r12d
    jne 1b
5:  pop %r13
    pop %r12
    pop %rbx
    ret

session_workspace_apply_size:
    push %rbx
    mov session_workspace_restore_width(%rip),%edi
    test %edi,%edi
    je 1f
    mov session_workspace_restore_height(%rip),%esi
    mov active_backend(%rip),%r11
    call *64(%r11)
    test %eax,%eax
    js 2f
    movl $0,session_workspace_restore_width(%rip)
    movl $0,session_workspace_restore_height(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    movl $1,session_view_state+V_DIRTY(%rip)
1:  xor %eax,%eax
2:  pop %rbx
    ret

# Preserve the complete session context, and its bounded pending input queue.
session_workspace_save:
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae 2f
    mov %eax,%r8d
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r9
    add %rax,%r9
    mov %r9,%rdi
    lea session_view_state(%rip),%rsi
    mov $V_SIZE/8,%ecx
    rep movsq
    cmpl $0,V_DIRTY(%r9)
    je 0f
    movl $1,P_DIRTY(%r9)
0:
    mov V_SLOT(%r9),%rax
    test %rax,%rax
    je 1f
    mov S_CREATED(%rax),%rdx
    mov %rdx,P_CREATED(%r9)
    lea P_URI(%r9),%rdi
    lea S_URI(%rax),%rsi
    mov $256/8,%ecx
    rep movsq
1:  mov V_INPUTLEN(%r9),%ecx
    cmp $VIEW_INPUT_CAPACITY,%ecx
    ja 2f
    imul $VIEW_INPUT_CAPACITY,%r8d,%r8d
    lea .Lws_inputs(%rip),%rdi
    add %r8,%rdi
    lea session_view_input(%rip),%rsi
    rep movsb
2:  ret

# Load only session-specific fields; window, registry, signals and watcher are
# shared by the containing frontend process, and must never follow focus.
session_workspace_load:
    cmp $WORKSPACE_PANES,%edi
    jae .Lws_load_bad
    mov %edi,session_workspace_model+W_LOADED(%rip)
    mov %edi,%r10d
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%r8
    add %rax,%r8
    cmpl $0,P_USED(%r8)
    je .Lws_load_bad
    lea session_view_state(%rip),%r9
    lea .Lws_context_qwords(%rip),%rsi
1:  movzbl (%rsi),%ecx
    cmp $255,%ecx
    je 2f
    mov (%r8,%rcx),%rax
    mov %rax,(%r9,%rcx)
    inc %rsi
    jmp 1b
2:  mov V_OWNS(%r8),%eax
    mov %eax,V_OWNS(%r9)
    mov V_CHANGE(%r8),%eax
    mov %eax,V_CHANGE(%r9)
    mov V_INPUTLEN(%r8),%ecx
    cmp $VIEW_INPUT_CAPACITY,%ecx
    ja .Lws_load_bad
    imul $VIEW_INPUT_CAPACITY,%r10d,%r10d
    lea .Lws_inputs(%rip),%rsi
    add %r10,%rsi
    lea session_view_input(%rip),%rdi
    rep movsb
    mov V_READONLY(%r8),%eax
    mov %eax,frontend_read_only(%rip)
    mov V_ID(%r8),%rax
    mov %rax,frontend_context_id(%rip)
    mov V_SLOT(%r8),%rax
    mov S_CONTROL_EPOCH(%rax),%rax
    mov %rax,frontend_owner_epoch(%rip)
    xor %eax,%eax
    ret
.Lws_load_bad:
    mov $-22,%eax
    ret

# edi=pane index; preserves prior pending input before changing focus/model.
session_workspace_switch:
    push %rbx
    mov %edi,%ebx
    call session_workspace_save
    mov %ebx,%edi
    call workspace_tree_focus
    test %eax,%eax
    js 2f
    call session_clipboard_view_close
    mov %ebx,%edi
    call session_workspace_load
    test %eax,%eax
    js 2f
    incq frontend_context_generation(%rip)
    call session_workspace_refresh
    movl $1,session_view_state+V_DIRTY(%rip)
2:  pop %rbx
    ret

# Copy the fully validated frame while its worker slot is still locked.
session_workspace_store_frame:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    call session_workspace_model_forget
    mov %edi,%r12d
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae .Lws_cache_bad
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rbx
    add %rax,%rbx
    mov $5,%eax
    lea .Lws_stat(%rip),%rsi
    syscall
    test %rax,%rax
    js .Lws_cache_return
    mov .Lws_stat+48(%rip),%r13
    test %r13,%r13
    jle .Lws_cache_bad
    cmp $WORKSPACE_CACHE_LIMIT,%r13
    ja .Lws_cache_full
    mov session_workspace_cache_bytes(%rip),%rax
    mov P_CACHEBYTES(%rbx),%edx
    sub %rdx,%rax
    add %r13,%rax
    cmp $WORKSPACE_CACHE_LIMIT,%rax
    ja .Lws_cache_full
    mov %rax,%r15
    mov $319,%eax
    lea .Lws_frame_name(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    js .Lws_cache_return
    mov %eax,%r14d
    mov %r12d,%edi
    xor %esi,%esi
    xor %edx,%edx
    mov $8,%eax
    syscall
    test %rax,%rax
    js .Lws_cache_failed
    mov %r13,.Lws_copy_left(%rip)
    # Both descriptors are memfds. Keep their offsets in sync so a partial
    # kernel copy can continue in the existing read/write fallback unchanged.
.Lws_copy_file:
    mov .Lws_copy_left(%rip),%r8
    mov %r12d,%edi
    xor %esi,%esi
    mov %r14d,%edx
    xor %r10d,%r10d
    xor %r9d,%r9d
    mov $326,%eax
    syscall
    test %rax,%rax
    jle .Lws_copy_fallback
    sub %rax,.Lws_copy_left(%rip)
    jnz .Lws_copy_file
    jmp 3f
.Lws_copy_fallback:
    je 1f
    cmp $-4,%rax
    je .Lws_copy_file
    cmp $-38,%rax
    je 1f
    cmp $-95,%rax
    je 1f
    cmp $-18,%rax
    je 1f
    cmp $-22,%rax
    jne .Lws_cache_failed
1:  mov .Lws_copy_left(%rip),%rdx
    test %rdx,%rdx
    jz 3f
    mov $65536,%eax
    cmp %rax,%rdx
    cmova %rax,%rdx
    mov %r12d,%edi
    lea .Lws_copy_buffer(%rip),%rsi
    xor %eax,%eax
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle .Lws_cache_failed
    sub %rax,.Lws_copy_left(%rip)
    mov %rax,%rdx
    mov %r14d,%edi
    lea .Lws_copy_buffer(%rip),%rsi
    call write_all
    test %rax,%rax
    js .Lws_cache_failed
    jmp 1b
3:  mov P_CACHEFD(%rbx),%edi
    test %edi,%edi
    js 4f
    mov $3,%eax
    syscall
4:  mov %r14d,P_CACHEFD(%rbx)
    mov %r13d,P_CACHEBYTES(%rbx)
    mov %r15,session_workspace_cache_bytes(%rip)
    movl $1,P_DIRTY(%rbx)
    xor %eax,%eax
    jmp .Lws_cache_return
.Lws_cache_failed:
    mov %r14d,%edi
    mov $3,%eax
    syscall
    mov $-5,%eax
    jmp .Lws_cache_return
.Lws_cache_bad:
    mov $-22,%eax
    jmp .Lws_cache_return
.Lws_cache_full:
    mov $-28,%eax
.Lws_cache_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

session_workspace_refresh:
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
2:  call session_workspace_import
3:  pop %rbx
    ret
# Reuse only the one currently installed text model. The pane cache is immutable
# until store/drop closes it; those paths invalidate before an FD can be reused.
# Graphics and UI state still follow their normal import path on every request.
session_workspace_import:
    push %rbx
    push %r12
    sub $8,%rsp
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae .Lws_import_invalid
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rbx
    add %rax,%rbx
    cmpl $0,P_USED(%rbx)
    je .Lws_import_invalid
    mov P_CACHEFD(%rbx),%edi
    test %edi,%edi
    js .Lws_import_invalid
    cmpl $1,session_workspace_model+W_ENABLED(%rip)
    jne .Lws_import_text
    cmpl $0,session_view_state+V_VALID(%rip)
    je .Lws_import_text
    cmpl $0,.Lws_model_valid(%rip)
    je .Lws_import_text
    cmp .Lws_model_fd(%rip),%edi
    jne .Lws_import_text
    mov session_view_state+V_ID(%rip),%rax
    cmp .Lws_model_id(%rip),%rax
    jne .Lws_import_text
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    cmp .Lws_model_attachment(%rip),%rax
    jne .Lws_import_text
    mov session_view_state+V_LASTREV(%rip),%rax
    cmp .Lws_model_revision(%rip),%rax
    jne .Lws_import_text
    mov term_model_generation(%rip),%rax
    cmp .Lws_model_generation(%rip),%rax
    jne .Lws_import_text
    mov term_storage(%rip),%rax
    cmp .Lws_model_storage(%rip),%rax
    jne .Lws_import_text
    mov .Lws_model_text_end(%rip),%r12
    call session_workspace_model_forget
    mov %r12,%rsi
    xor %edx,%edx
    mov $8,%eax
    syscall
    test %rax,%rax
    js .Lws_import_error
    cmp %r12,%rax
    jne .Lws_import_seek_bad
    # ck_commit normally dirties the complete model. Keep that visible behavior
    # even if a prior paint consumed term_dirty since the previous import.
    call term_mark_all
    jmp .Lws_import_graphics
.Lws_import_text:
    call session_workspace_model_forget
    xor %esi,%esi
    xor %edx,%edx
    mov $8,%eax
    syscall
    test %rax,%rax
    js .Lws_import_error
    mov P_CACHEFD(%rbx),%edi
    call term_frame_import
    test %eax,%eax
    js .Lws_import_error
    mov P_CACHEFD(%rbx),%edi
    xor %esi,%esi
    mov $1,%edx
    mov $8,%eax
    syscall
    test %rax,%rax
    js .Lws_import_error
    mov %rax,%r12
.Lws_import_graphics:
    mov P_CACHEFD(%rbx),%edi
    call graphics_frame_read
    test %eax,%eax
    js .Lws_import_error
    mov %r12,%rdi
    call session_workspace_model_bind
    xor %eax,%eax
    jmp .Lws_import_return
.Lws_import_seek_bad:
    mov $-5,%eax
    jmp .Lws_import_error
.Lws_import_invalid:
    mov $-22,%eax
.Lws_import_error:
    call session_workspace_model_forget
    movl $0,session_view_state+V_VALID(%rip)
.Lws_import_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

# This leaf intentionally preserves all registers and flags so ownership paths
# may invalidate before saving their input arguments or examining errno.
session_workspace_model_forget:
    movl $0,.Lws_model_valid(%rip)
    ret

# rdi is the validated text section's absolute end offset in P_CACHEFD. Bind
# only after both text and graphics succeeded, including a new worker frame
# copied under its slot lock. VIEW context may not yet have been saved to P_*.
session_workspace_model_bind:
    movl $0,.Lws_model_valid(%rip)
    cmpl $1,session_workspace_model+W_ENABLED(%rip)
    jne .Lws_model_bind_return
    cmpl $0,session_view_state+V_VALID(%rip)
    je .Lws_model_bind_return
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae .Lws_model_bind_return
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rdx
    add %rax,%rdx
    cmpl $0,P_USED(%rdx)
    je .Lws_model_bind_return
    mov P_CACHEFD(%rdx),%ecx
    test %ecx,%ecx
    js .Lws_model_bind_return
    test %rdi,%rdi
    jle .Lws_model_bind_return
    mov P_CACHEBYTES(%rdx),%eax
    cmp %rax,%rdi
    ja .Lws_model_bind_return
    mov term_storage(%rip),%rax
    test %rax,%rax
    je .Lws_model_bind_return
    mov %rax,.Lws_model_storage(%rip)
    mov term_model_generation(%rip),%rax
    mov %rax,.Lws_model_generation(%rip)
    mov session_view_state+V_ID(%rip),%rax
    mov %rax,.Lws_model_id(%rip)
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    mov %rax,.Lws_model_attachment(%rip)
    mov session_view_state+V_LASTREV(%rip),%rax
    mov %rax,.Lws_model_revision(%rip)
    mov %rdi,.Lws_model_text_end(%rip)
    mov %ecx,.Lws_model_fd(%rip)
    movl $1,.Lws_model_valid(%rip)
.Lws_model_bind_return:
    ret

# Paint dirty panes and restore the focused model for input/IME/hit testing.
session_workspace_paint:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    call frontend_damage_reset
    call session_workspace_save
    lea frontend_overlay_generation(%rip),%rax
    test %rax,%rax
    je 0f
    mov (%rax),%eax
    cmp .Lws_overlay_generation(%rip),%eax
    je 0f
    mov %eax,.Lws_overlay_generation(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
0:
    mov 8(%r12),%eax
    cmp session_workspace_model+W_WIDTH(%rip),%eax
    jne 1f
    mov 12(%r12),%eax
    cmp session_workspace_model+W_HEIGHT(%rip),%eax
    je 2f
1:  movl $1,session_workspace_model+W_REPAINT(%rip)
2:  cmpl $0,session_workspace_model+W_REPAINT(%rip)
    je 3f
    mov 8(%r12),%edi
    mov 12(%r12),%esi
    xor %edx,%edx
    cmpl $1,session_workspace_model+W_TABCOUNT(%rip)
    jbe 21f
    mov 24(%r12),%edx
    add $8,%edx
    lea -1(%rsi),%eax
    cmp %eax,%edx
    cmova %eax,%edx
21: call workspace_tree_place
    mov %r12,%rdi
    call frontend_damage_surface
    test %eax,%eax
    js .Lws_paint_error
    mov %r12,%rdi
    xor %esi,%esi
    xor %edx,%edx
    mov 8(%r12),%ecx
    mov 12(%r12),%r8d
    mov $ZTTY_THEME_BORDER,%r9d
    call frontend_draw_rect
    mov %r12,%rdi
    call .Lws_draw_tabs
3:  xor %r13d,%r13d
    lea session_workspace_panes(%rip),%rbx
.Lws_paint_loop:
    cmpl $0,P_USED(%rbx)
    je .Lws_paint_next
    cmpl $0,P_VISIBLE(%rbx)
    je .Lws_paint_publish
    mov %r13d,%edi
    call session_workspace_load
    mov P_WIDTH(%rbx),%eax
    mov 28(%r12),%ecx
    add %ecx,%ecx
    sub %ecx,%eax
    mov $2,%ecx
    test %eax,%eax
    jle 31f
    xor %edx,%edx
    divl 20(%r12)
    cmp %ecx,%eax
    cmovb %ecx,%eax
    mov $512,%ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,%ecx
31: mov %ecx,%r14d
    mov P_HEIGHT(%rbx),%eax
    mov 32(%r12),%ecx
    add %ecx,%ecx
    sub %ecx,%eax
    mov $2,%ecx
    test %eax,%eax
    jle 32f
    xor %edx,%edx
    divl 24(%r12)
    cmp %ecx,%eax
    cmovb %ecx,%eax
    mov $256,%ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,%ecx
32: mov %ecx,%r15d
    cmp session_view_state+V_COLS(%rip),%r14d
    jne 33f
    cmp session_view_state+V_ROWS(%rip),%r15d
    je 34f
33: mov %r14d,session_view_state+V_COLS(%rip)
    mov %r15d,session_view_state+V_ROWS(%rip)
    call session_view_resize
    test %eax,%eax
    js .Lws_paint_error
    movl $1,P_DIRTY(%rbx)
    movl $0,session_view_state+V_VALID(%rip)
34: cmpl $0,session_workspace_model+W_REPAINT(%rip)
    jne 35f
    cmpl $0,P_DIRTY(%rbx)
    je .Lws_paint_saved
35: call session_workspace_refresh
    test %eax,%eax
    js .Lws_paint_error
    mov P_X(%rbx),%eax
    cmp 8(%r12),%eax
    jae .Lws_paint_saved
    mov P_Y(%rbx),%eax
    cmp 12(%r12),%eax
    jae .Lws_paint_saved
    lea .Lws_subsurface(%rip),%rdi
    mov %r12,%rsi
    mov $5,%ecx
    rep movsq
    mov P_Y(%rbx),%eax
    mov 16(%r12),%ecx
    imul %rcx,%rax
    mov P_X(%rbx),%edx
    lea (%rax,%rdx,4),%rax
    add 0(%r12),%rax
    mov %rax,.Lws_subsurface(%rip)
    mov P_WIDTH(%rbx),%eax
    mov 8(%r12),%ecx
    sub P_X(%rbx),%ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,.Lws_subsurface+8(%rip)
    mov P_HEIGHT(%rbx),%eax
    mov 12(%r12),%ecx
    sub P_Y(%rbx),%ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,.Lws_subsurface+12(%rip)
    test %ecx,%ecx
    jle .Lws_paint_saved
    cmpl $0,.Lws_subsurface+8(%rip)
    jle .Lws_paint_saved
    xor %eax,%eax
    cmp session_workspace_model+W_FOCUS(%rip),%r13d
    sete %al
    mov %eax,frontend_paint_active(%rip)
    # Only a successfully reclaimed X11 frame installs this prepare hook.
    # Preflight finishes before the original prefault, full clear and paint.
    mov frontend_damage_prepare_hook@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lws_paint_no_prefetch
    cmpq $0,(%rax)
    je .Lws_paint_no_prefetch
    mov frontend_rows_prefetch@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lws_paint_no_prefetch
    lea .Lws_subsurface(%rip),%rdi
    call *%rax
.Lws_paint_no_prefetch:
    lea .Lws_subsurface(%rip),%rdi
    call frontend_damage_surface
    test %eax,%eax
    js .Lws_paint_error
    lea .Lws_subsurface(%rip),%rdi
    call frontend_paint_model
    test %eax,%eax
    js .Lws_paint_error
    movl $0,P_DIRTY(%rbx)
    movl $0,session_view_state+V_DIRTY(%rip)
.Lws_paint_saved:
    call session_workspace_save
.Lws_paint_publish:
    mov V_SLOT(%rbx),%r14
    lea S_LOCK(%r14),%rdi
    call session_lock
    test %eax,%eax
    js .Lws_paint_next
    mov V_ID(%rbx),%rax
    cmp S_ID(%r14),%rax
    jne .Lws_paint_unlock
    mov V_ATTACHMENT(%rbx),%rax
    cmp S_VIEW_TOKEN(%r14),%rax
    jne .Lws_paint_unlock
    cmpl $2,S_USED(%r14)
    jne .Lws_paint_unlock
    mov P_VISIBLE(%rbx),%eax
    mov %eax,S_VIEW_VISIBLE(%r14)
    mov P_X(%rbx),%rax
    mov %rax,S_VIEW_X(%r14)
    mov P_WIDTH(%rbx),%rax
    mov %rax,S_VIEW_WIDTH(%r14)
.Lws_paint_unlock:
    lea S_LOCK(%r14),%rdi
    call session_unlock
.Lws_paint_next:
    add $P_SIZE,%rbx
    inc %r13d
    cmp $WORKSPACE_PANES,%r13d
    jb .Lws_paint_loop
    movl $0,session_workspace_model+W_REPAINT(%rip)
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    call session_workspace_import
    test %eax,%eax
    js .Lws_paint_error
    movl $1,frontend_paint_active(%rip)
    jmp .Lws_paint_return
.Lws_paint_error:
    movl $1,session_workspace_model+W_REPAINT(%rip)
    mov %eax,%r15d
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    movslq %r15d,%rax
    movl $1,frontend_paint_active(%rip)
.Lws_paint_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lws_draw_tabs:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    cmpl $1,session_workspace_model+W_TABCOUNT(%rip)
    jbe 5f
    mov 8(%r12),%eax
    xor %edx,%edx
    divl session_workspace_model+W_TABCOUNT(%rip)
    mov %eax,%r14d
    test %eax,%eax
    jz 5f
    xor %r13d,%r13d
1:  lea .Lws_subsurface(%rip),%rdi
    mov %r12,%rsi
    mov $5,%ecx
    rep movsq
    mov %r13d,%eax
    imul %r14d,%eax
    lea 0(,%rax,4),%rax
    add 0(%r12),%rax
    mov %rax,.Lws_subsurface(%rip)
    mov %r14d,.Lws_subsurface+8(%rip)
    mov session_workspace_model+W_BAR(%rip),%eax
    mov %eax,.Lws_subsurface+12(%rip)
    lea .Lws_subsurface(%rip),%rdi
    xor %esi,%esi
    xor %edx,%edx
    mov %r14d,%ecx
    mov %eax,%r8d
    mov $ZTTY_THEME_PANEL,%r9d
    cmp session_workspace_model+W_ACTIVE(%rip),%r13d
    jne 2f
    mov $ZTTY_THEME_HOVER,%r9d
2:  call frontend_draw_rect
    lea session_workspace_tabs(%rip),%rax
    mov (%rax,%r13,4),%eax
    lea session_workspace_nodes(%rip),%r8
3:  imul $N_SIZE,%eax,%eax
    cmpl $0,N_KIND(%r8,%rax)
    je 4f
    mov N_FIRST(%r8,%rax),%eax
    jmp 3b
4:  mov N_PANE(%r8,%rax),%eax
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r8
    mov V_SLOT(%r8,%rax),%rbx
    lea S_NAME(%rbx),%rdi
    call str_len
    mov %eax,%r8d
    lea .Lws_subsurface(%rip),%rdi
    mov $6,%esi
    mov $4,%edx
    lea S_NAME(%rbx),%rcx
    mov $ZTTY_THEME_FG,%r9d
    call frontend_draw_text
    inc %r13d
    cmp session_workspace_model+W_TABCOUNT(%rip),%r13d
    jb 1b
5:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lws_ime_rect:
    mov session_workspace_model+W_FOCUS(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae 1f
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rdx
    mov P_X(%rdx,%rax),%ecx
    add %ecx,0(%rdi)
    mov P_Y(%rdx,%rax),%ecx
    add %ecx,4(%rdi)
1:  ret

# Local navigation runs before application mouse encoding. Only press/wheel
# changes focus; a dragged selection remains anchored in its original pane.
session_workspace_pointer:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    mov %esi,%r13d
    mov %edx,%r14d
    mov %ecx,%r15d
    cmp session_workspace_model+W_BAR(%rip),%edx
    jge 2f
    cmp $1,%edi
    jne .Lws_pointer_consumed
    cmp $1,%ecx
    jne .Lws_pointer_consumed
    mov session_workspace_model+W_WIDTH(%rip),%eax
    xor %edx,%edx
    divl session_workspace_model+W_TABCOUNT(%rip)
    test %eax,%eax
    jz .Lws_pointer_consumed
    mov %eax,%ecx
    mov %r13d,%eax
    xor %edx,%edx
    div %ecx
    cmp session_workspace_model+W_TABCOUNT(%rip),%eax
    jae .Lws_pointer_consumed
    mov %eax,%ebx
    call session_workspace_save
    mov %ebx,session_workspace_model+W_ACTIVE(%rip)
    xor %edi,%edi
    call workspace_tree_tab
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_switch
    jmp .Lws_pointer_consumed
2:  cmp $1,%r12d
    je 3f
    cmp $4,%r12d
    jne 7f
3:  xor %ebx,%ebx
    lea session_workspace_panes(%rip),%r8
4:  cmpl $0,P_USED(%r8)
    je 6f
    cmpl $0,P_VISIBLE(%r8)
    je 6f
    mov %r13d,%eax
    sub P_X(%r8),%eax
    js 6f
    cmp P_WIDTH(%r8),%eax
    jae 6f
    mov %r14d,%eax
    sub P_Y(%r8),%eax
    js 6f
    cmp P_HEIGHT(%r8),%eax
    jae 6f
    cmp session_workspace_model+W_FOCUS(%rip),%ebx
    je 7f
    mov %ebx,%edi
    call session_workspace_switch
    test %eax,%eax
    js .Lws_pointer_consumed
    jmp 7f
6:  inc %ebx
    add $P_SIZE,%r8
    cmp $WORKSPACE_PANES,%ebx
    jb 4b
    jmp .Lws_pointer_consumed
7:  mov session_workspace_model+W_FOCUS(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae .Lws_pointer_consumed
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r8
    sub P_X(%r8,%rax),%r13d
    sub P_Y(%r8,%rax),%r14d
    mov %r13d,frontend_pointer_x(%rip)
    mov %r14d,frontend_pointer_y(%rip)
    xor %eax,%eax
    jmp .Lws_pointer_return
.Lws_pointer_consumed:
    mov $1,%eax
.Lws_pointer_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

session_workspace_tick:
    push %rbx
    push %r12
    push %r13
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 9f
    call session_workspace_save
    lea session_workspace_mailbox_poll(%rip),%rax
    test %rax,%rax
    jz 0f
    call *%rax
0:  xor %r12d,%r12d
    xor %r13d,%r13d
    lea session_workspace_panes(%rip),%rbx
1:  cmpl $0,P_USED(%rbx)
    je 7f
    mov V_SLOT(%rbx),%r8
    mov V_ID(%rbx),%rax
    cmp S_ID(%r8),%rax
    jne 3f
    cmpl $2,S_USED(%r8)
    jne 3f
    mov V_ATTACHMENT(%rbx),%rax
    cmp S_VIEW_TOKEN(%r8),%rax
    jne 3f
    cmpl $0,S_ATTACH(%r8)
    je 3f
    cmpl $1,session_workspace_model+W_COUNT(%rip)
    jbe 11f
    cmpl $0,S_EOF(%r8)
    je 11f
    cmpl $0,S_EXIT(%r8)
    jl 11f
    mov %r12d,%edi
    mov $4,%esi
    call session_workspace_drop
    mov $1,%r13d
    jmp 7f
11: mov S_CONTROL_EPOCH(%r8),%rax
    cmp P_OWNER_EPOCH(%rbx),%rax
    je 12f
    mov %r12d,%edi
    call session_workspace_load
    call session_view_check
    call session_workspace_save
    mov V_SLOT(%rbx),%r8
12:
    mov S_FRAME_REV(%r8),%rax
    cmp V_LASTREV(%rbx),%rax
    je 2f
    movl $1,P_DIRTY(%rbx)
2:  cmpl $0,P_VISIBLE(%rbx)
    je 6f
    or P_DIRTY(%rbx),%r13d
    jmp 6f
3:  mov V_SLOT(%rbx),%rdi
    mov V_ID(%rbx),%rsi
    cmp S_ID(%rdi),%rsi
    jne 31f
    cmpl $3,S_USED(%rdi)
    jne 31f
    call session_wait_child_exit
    test %eax,%eax
    jns 31f
    movl $1,session_view_state+V_RESULT(%rip)
31: lea session_workspace_drop(%rip),%rax
    test %rax,%rax
    jz 7f
    mov %r12d,%edi
    mov $2,%esi
    call *%rax
    mov $1,%r13d
    jmp 7f
6:  mov V_INPUTLEN(%rbx),%eax
    cmp V_INPUTOFF(%rbx),%eax
    je 7f
    mov %r12d,%edi
    call session_workspace_load
    call session_view_flush_input
    call session_workspace_save
7:  add $P_SIZE,%rbx
    inc %r12d
    cmp $WORKSPACE_PANES,%r12d
    jb 1b
    cmpl $0,session_workspace_model+W_COUNT(%rip)
    je 8f
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    test %r13d,%r13d
    jnz 71f
    cmpl $0,session_workspace_model+W_REPAINT(%rip)
    je 9f
71: movl $1,session_view_state+V_DIRTY(%rip)
    jmp 9f
8:  movl $1,session_view_state+V_STOP(%rip)
9:  xor %eax,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

# Called with the focused slot locked. Input gathered under an earlier owner
# epoch must not be delivered after another actor acquired and released it.
session_workspace_sync_control:
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 2f
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae 2f
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rdx
    add %rax,%rdx
    mov session_view_state+V_SLOT(%rip),%rax
    mov S_CONTROL_EPOCH(%rax),%rax
    cmp P_OWNER_EPOCH(%rdx),%rax
    je 2f
    mov %rax,P_OWNER_EPOCH(%rdx)
    movl $0,V_INPUTLEN(%rdx)
    movl $0,V_INPUTOFF(%rdx)
    movl $0,session_view_state+V_INPUTLEN(%rip)
    movl $0,session_view_state+V_INPUTOFF(%rip)
    movl $1,session_view_state+V_DIRTY(%rip)
    movl $1,P_DIRTY(%rdx)
2:  ret

session_workspace_action:
    push %rbx
    mov %edi,%ebx
    mov %esi,.Lws_action_arg(%rip)
    mov session_view_state+V_SLOT(%rip),%rax
    mov %rax,session_workspace_action_result(%rip)
    call session_workspace_save
    cmp $ACTION_NEW_TAB,%ebx
    jb .Lws_action_invalid
    cmp $ACTION_SPLIT_DOWN,%ebx
    jbe .Lws_action_spawn
    cmp $ACTION_NEXT_TAB,%ebx
    je .Lws_next_tab
    cmp $ACTION_PREVIOUS_TAB,%ebx
    je .Lws_prev_tab
    cmp $ACTION_NEXT_PANE,%ebx
    je .Lws_next_pane
    cmp $ACTION_PREVIOUS_PANE,%ebx
    je .Lws_prev_pane
    cmp $ACTION_SWAP_NEXT,%ebx
    je .Lws_swap_next
    cmp $ACTION_SWAP_PREVIOUS,%ebx
    je .Lws_swap_prev
    cmp $ACTION_MAXIMIZE,%ebx
    je .Lws_maximize
    cmp $ACTION_GROW,%ebx
    je .Lws_grow
    cmp $ACTION_SHRINK,%ebx
    je .Lws_shrink
    cmp $ACTION_NEW_WINDOW,%ebx
    je .Lws_action_spawn
    cmp $ACTION_MOVE_WINDOW,%ebx
    je .Lws_action_popout
    cmp $ACTION_DETACH,%ebx
    je .Lws_detach
    cmp $ACTION_CLOSE,%ebx
    je .Lws_close
    cmp $ACTION_TAKE_CONTROL,%ebx
    je .Lws_take
    cmp $34,%ebx
    je .Lws_direction
    jmp .Lws_action_invalid
.Lws_next_tab: mov $1,%edi; jmp .Lws_tab
.Lws_prev_tab: mov $-1,%edi
.Lws_tab: call workspace_tree_tab; jmp .Lws_action_focus
.Lws_next_pane: mov $1,%edi; xor %esi,%esi; jmp .Lws_cycle
.Lws_prev_pane: mov $-1,%edi; xor %esi,%esi; jmp .Lws_cycle
.Lws_swap_next: mov $1,%edi; mov $1,%esi; jmp .Lws_cycle
.Lws_swap_prev: mov $-1,%edi; mov $1,%esi
.Lws_cycle: call workspace_tree_cycle; jmp .Lws_action_focus
.Lws_maximize:
    xorl $1,session_workspace_model+W_MAXIMIZED(%rip)
    jmp .Lws_action_focus
.Lws_grow: mov $50,%edi; jmp .Lws_adjust
.Lws_shrink: mov $-50,%edi
.Lws_adjust: call workspace_tree_adjust; jmp .Lws_action_focus
.Lws_direction:
    mov .Lws_action_arg(%rip),%edi
    call workspace_tree_direction
    jmp .Lws_action_focus
.Lws_take:
    orl $VF_TAKEOVER,session_view_state+V_FLAGS(%rip)
    andl $~VF_OBSERVE,session_view_state+V_FLAGS(%rip)
    call session_view_acquire
    andl $~VF_TAKEOVER,session_view_state+V_FLAGS(%rip)
    test %eax,%eax
    js .Lws_action_return
    call session_workspace_save
    jmp .Lws_action_focus
.Lws_action_spawn:
    lea session_workspace_spawn(%rip),%rax
    test %rax,%rax
    je .Lws_action_invalid
    mov %ebx,%edi
    call *%rax
    jmp .Lws_action_return
.Lws_action_popout:
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_popout
    jmp .Lws_action_return
.Lws_detach: mov $1,%esi; jmp .Lws_drop_action
.Lws_close: xor %esi,%esi
.Lws_drop_action:
    lea session_workspace_drop(%rip),%rax
    test %rax,%rax
    je .Lws_action_invalid
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call *%rax
    jmp .Lws_action_return
.Lws_action_focus:
    movl $1,session_workspace_model+W_REPAINT(%rip)
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_switch
    jmp .Lws_action_return
.Lws_action_invalid:
    mov $-22,%eax
.Lws_action_return:
    pop %rbx
    ret

session_workspace_cleanup:
    push %rbx
    push %r12
    sub $8,%rsp
    call session_workspace_model_forget
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 4f
    call session_workspace_save
    xor %r12d,%r12d
    lea session_workspace_panes(%rip),%rbx
1:  cmpl $0,P_USED(%rbx)
    je 3f
    mov %r12d,%edi
    call session_workspace_load
    call session_view_release_window
    mov P_CACHEFD(%rbx),%edi
    test %edi,%edi
    js 2f
    mov $3,%eax
    syscall
2:  movl $0,P_USED(%rbx)
    movl $-1,P_CACHEFD(%rbx)
3:  add $P_SIZE,%rbx
    inc %r12d
    cmp $WORKSPACE_PANES,%r12d
    jb 1b
    lea session_workspace_mailbox_close(%rip),%rax
    test %rax,%rax
    je 31f
    call *%rax
31: movl $0,session_workspace_model+W_ENABLED(%rip)
    movq $0,session_view_state+V_ATTACHMENT(%rip)
    movq $0,session_workspace_cache_bytes(%rip)
    movq $0,frontend_paint_hook(%rip)
    movq $0,frontend_pointer_hook(%rip)
    movq $0,frontend_ime_rect_hook(%rip)
    xor %edi,%edi
    call term_ui_set_host
4:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
.section .rodata
.Lws_context_qwords: .byte 0,8,16,52,60,84,100,112,120,128,160,176,184,232,255
.Lws_frame_name: .asciz "ztty-pane-frame"
.section .data
session_workspace_fd: .long -1
.balign 8
session_workspace_mailbox: .quad 0
session_workspace_cache_bytes: .quad 0
session_workspace_action_result: .quad 0
.section .bss
.balign 16
.Lws_inputs: .skip WORKSPACE_PANES*VIEW_INPUT_CAPACITY
.Lws_copy_buffer: .skip 65536
# Keep all remaining cold storage at its existing offset.
.skip 256
.pushsection .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_workspace_runtime_begin:
.Lws_copy_left: .skip 8
.Lws_stat: .skip 144
.Lws_subsurface: .skip 40
.Lws_overlay_generation: .skip 4
.Lws_action_arg: .skip 4
# Process-local ownership; never serialized with a pane or workspace forest.
.balign 8
.Lws_model_id: .skip 8
.Lws_model_attachment: .skip 8
.Lws_model_revision: .skip 8
.Lws_model_generation: .skip 8
.Lws_model_storage: .skip 8
.Lws_model_text_end: .skip 8
.Lws_model_fd: .skip 4
.Lws_model_valid: .skip 4
.Lhot_workspace_runtime_end:
# The preserved internal alignment is checked in the assembled layout proof.
.popsection
.section .note.GNU-stack,"",@progbits

.section .text
.globl session_workspace_rows_context
.hidden session_workspace_rows_context
.weak frontend_ui_rows_clear
# rdi=128-byte private certificate, rsi=actual model surface -> 1 if a single
# plain full-root pane owns it. No mutation, allocation or cache-FD identity.
session_workspace_rows_context:
    cmpl $1,session_workspace_model+W_ENABLED(%rip)
    jne .Lws_rows_no
    cmpl $1,session_workspace_model+W_COUNT(%rip)
    jne .Lws_rows_no
    cmpl $1,session_workspace_model+W_TABCOUNT(%rip)
    jne .Lws_rows_no
    cmpl $1,session_view_state+V_VALID(%rip)
    jne .Lws_rows_no
    mov session_workspace_model+W_LOADED(%rip),%eax
    cmp session_workspace_model+W_FOCUS(%rip),%eax
    jne .Lws_rows_no
    cmp $WORKSPACE_PANES,%eax
    jae .Lws_rows_no
    mov %eax,28(%rdi)
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rdx
    add %rax,%rdx
    cmpl $1,P_USED(%rdx)
    jne .Lws_rows_no
    cmpl $1,P_VISIBLE(%rdx)
    jne .Lws_rows_no
    cmpq $0,P_X(%rdx)
    jne .Lws_rows_no
    mov P_WIDTH(%rdx),%rax
    cmp 8(%rsi),%rax
    jne .Lws_rows_no
    mov session_view_state+V_ID(%rip),%rax
    mov %rax,0(%rdi)
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    mov %rax,8(%rdi)
    mov P_OWNER_EPOCH(%rdx),%rax
    mov %rax,16(%rdi)
    # Both scenes must be empty, including pending transfers/virtual images.
    mov gfx_scenes+0(%rip),%rax
    or gfx_scenes+8(%rip),%rax
    or gfx_scenes+16(%rip),%rax
    or gfx_scenes+24(%rip),%rax
    or gfx_scenes+544+0(%rip),%rax
    or gfx_scenes+544+8(%rip),%rax
    or gfx_scenes+544+16(%rip),%rax
    or gfx_scenes+544+24(%rip),%rax
    or graphics_next_deadline(%rip),%rax
    jnz .Lws_rows_no
    cmpl $0,gfx_virtual_seen(%rip)
    jne .Lws_rows_no
    # ZUI state is an independent overlay even when modal UI is inactive.
    cmpl $0,term_ui_state+UI_PRESENT(%rip)
    jne .Lws_rows_no
    mov $1,%eax
    ret
.Lws_rows_no:
    xor %eax,%eax
    ret
