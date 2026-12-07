# Frontend terminal I/O and an event-driven shared-registry notification pipe.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "terminal.inc"
.section .text
.globl session_view_tty_probe,session_view_tty_open,session_view_tty_close
.globl session_view_watch_open,session_view_watch_close,session_view_watch_drain
.globl session_view_render_tty,session_view_flush_output,session_view_tty_resize
.globl session_view_input,session_view_output
.globl session_view_signals_open,session_view_signals_close,session_view_signals_read
.weak frontend_fork_discard,x11_fork_discard,wayland_fork_discard
.weak term_graphics_event,gfx_release_control
.hidden __bss_start,_end
.weak __watch_data_pages_begin,__watch_data_pages_end
.hidden __watch_data_pages_begin,__watch_data_pages_end

# Probe both ends before taking a mux input lease. A pipe is not an outer TTY.
session_view_tty_probe:
    mov $16,%eax
    xor %edi,%edi
    mov $0x5401,%esi
    lea .Lvi_saved_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js 2f
    mov $16,%eax
    mov $1,%edi
    mov $0x5401,%esi
    lea .Lvi_raw_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js 2f
    jmp session_view_tty_resize
2:  mov $-25,%eax
    ret

session_view_tty_resize:
    mov $16,%eax
    xor %edi,%edi
    mov $0x5413,%esi
    lea .Lvi_winsize(%rip),%rdx
    syscall
    test %rax,%rax
    js 3f
    movzwl .Lvi_winsize+2(%rip),%eax
    mov $2,%edx
    cmp %edx,%eax
    cmovb %edx,%eax
    mov $512,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    mov %eax,session_view_state+V_COLS(%rip)
    movzwl .Lvi_winsize(%rip),%eax
    mov $2,%edx
    cmp %edx,%eax
    cmovb %edx,%eax
    mov $256,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    mov %eax,session_view_state+V_ROWS(%rip)
    lea .Lvi_row_hashes(%rip),%rdi
    xor %eax,%eax
    mov $256,%ecx
    rep stosq
    movl $1,session_view_state+V_DIRTY(%rip)
3:  ret

session_view_tty_open:
    push %rbx
    lea .Lvi_saved_termios(%rip),%rsi
    lea .Lvi_raw_termios(%rip),%rdi
    mov $8,%ecx
    rep movsq
    andl $0xfffffa14,.Lvi_raw_termios(%rip)
    andl $-2,.Lvi_raw_termios+4(%rip)
    andl $0xfffffecf,.Lvi_raw_termios+8(%rip)
    orl $48,.Lvi_raw_termios+8(%rip)
    andl $0xffff7fb4,.Lvi_raw_termios+12(%rip)
    movb $0,.Lvi_raw_termios+22(%rip)
    movb $1,.Lvi_raw_termios+23(%rip)
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea .Lvi_raw_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js 4f
    movl $1,session_view_state+V_RAW(%rip)
    xor %ebx,%ebx
1:  mov $72,%eax
    mov %ebx,%edi
    mov $3,%esi
    syscall
    test %rax,%rax
    js 4f
    lea session_view_state+V_STDIN_FLAGS(%rip),%rdx
    mov %eax,(%rdx,%rbx,4)
    mov %eax,%edx
    or $2048,%edx
    mov $72,%eax
    mov $4,%esi
    syscall
    test %rax,%rax
    js 4f
    inc %ebx
    cmp $2,%ebx
    jb 1b
    xor %eax,%eax
4:  pop %rbx
    ret

session_view_tty_close:
    push %rbx
    cmpl $0,session_view_state+V_RAW(%rip)
    je 4f
    # A short best-effort reset never blocks behind a stalled downstream TTY.
    mov $1,%eax
    mov $1,%edi
    lea .Lvi_leave(%rip),%rsi
    mov $.Lvi_leave_end-.Lvi_leave,%edx
    syscall
    xor %ebx,%ebx
1:  lea session_view_state+V_STDIN_FLAGS(%rip),%rdx
    mov (%rdx,%rbx,4),%edx
    test %edx,%edx
    js 2f
    mov $72,%eax
    mov %ebx,%edi
    mov $4,%esi
    syscall
2:  inc %ebx
    cmp $2,%ebx
    jb 1b
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea .Lvi_saved_termios(%rip),%rdx
    syscall
    movl $0,session_view_state+V_RAW(%rip)
4:  pop %rbx
    ret

session_view_signals_open:
    mov $14,%eax
    xor %edi,%edi
    lea .Lvi_signal_mask(%rip),%rsi
    lea session_view_state+V_SAVED_MASK(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js 1f
    movl $1,session_view_state+V_SIGNAL_BLOCKED(%rip)
    mov $289,%eax
    mov $-1,%edi
    lea .Lvi_signal_mask(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    mov %eax,session_view_state+V_SIGFD(%rip)
1:  ret
session_view_signals_close:
    mov session_view_state+V_SIGFD(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
    movl $-1,session_view_state+V_SIGFD(%rip)
1:  cmpl $0,session_view_state+V_SIGNAL_BLOCKED(%rip)
    je 2f
    mov $14,%eax
    mov $2,%edi
    lea session_view_state+V_SAVED_MASK(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    movl $0,session_view_state+V_SIGNAL_BLOCKED(%rip)
2:  ret

session_view_signals_read:
    push %rbx
1:  xor %eax,%eax
    mov session_view_state+V_SIGFD(%rip),%edi
    lea .Lvi_signal_info(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne 5f
    mov .Lvi_signal_info(%rip),%ebx
    cmp $28,%ebx
    je 3f
    cmp $17,%ebx
    je 4f
    movl $1,session_view_state+V_STOP(%rip)
    add $128,%ebx
    mov %ebx,session_view_state+V_RESULT(%rip)
    jmp 1b
3:  testl $VF_TERMINAL,session_view_state+V_FLAGS(%rip)
    je 1b
    call session_view_tty_resize
    call session_view_resize
    jmp 1b
4:  mov session_view_state+V_WATCHPID(%rip),%edi
    test %edi,%edi
    jle 41f
    mov $61,%eax
    lea .Lvi_wait_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    jle 41f
    movl $0,session_view_state+V_WATCHPID(%rip)
    movl $1,session_view_state+V_DIRTY(%rip)
    # A normal watcher exit means that the session identity was retired.
    # Plugins supervise and reap their own workers. Never consume another
    # subsystem's wait status with waitpid(-1) from this event loop.
41: call session_workspace_reap_windows
    jmp 1b
5:  pop %rbx
    ret

session_view_watch_open:
    push %rbx
    push %r12
    push %r13
    mov $293,%eax
    lea .Lvi_pipe(%rip),%rdi
    mov $0x80800,%esi
    syscall
    test %rax,%rax
    js .Lwatch_return
    mov .Lvi_pipe(%rip),%eax
    mov %eax,session_view_state+V_WATCHFD(%rip)
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lwatch_fork_error
    je .Lwatch_child
    mov %eax,session_view_state+V_WATCHPID(%rip)
    mov .Lvi_pipe+4(%rip),%edi
    mov $3,%eax
    syscall
    xor %eax,%eax
.Lwatch_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lwatch_fork_error:
    mov %rax,%rbx
    mov .Lvi_pipe+4(%rip),%edi
    mov $3,%eax
    syscall
    mov %rbx,%rax
    jmp .Lwatch_return
.Lwatch_child:
    mov .Lvi_pipe+4(%rip),%r12d
    mov session_view_state+V_SLOT(%rip),%rbx
    mov session_view_state+V_ID(%rip),%r13
    xor %r15d,%r15d
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    je 1f
    mov session_registry(%rip),%r15
    add $R_CHANGE,%r15
1:  mov $157,%eax
    mov $1,%edi
    mov $15,%esi
    syscall
    mov $110,%eax
    syscall
    cmp session_view_state+V_PID(%rip),%eax
    jne .Lwatch_exit
    # The child never renders or returns to the frontend. Release inherited
    # mapping owners before discarding their pointers and other private BSS.
    call .Lwatch_discard
    mov $14,%eax
    mov $2,%edi
    lea .Lvi_zero(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $436,%eax
    xor %edi,%edi
    lea -1(%r12),%esi
    xor %edx,%edx
    syscall
    mov $436,%eax
    lea 1(%r12),%edi
    mov $-1,%esi
    xor %edx,%edx
    syscall
    # Only whole .bss pages belong exclusively to zero-initialized storage.
    # Registry/slot state lives in a separate shared mapping and stays mapped.
    lea __bss_start(%rip),%rdi
    add $4095,%rdi
    and $-4096,%rdi
    lea _end(%rip),%rsi
    and $-4096,%rsi
    cmp %rdi,%rsi
    jbe 1f
    sub %rdi,%rsi
    mov $4,%edx # MADV_DONTNEED: discard this child's private anonymous pages.
    mov $28,%eax
    syscall
1:  # Every owner has been released. The remaining leaf uses only registers,
    # shared registry state and rodata, including its raw-syscall exit paths.
    # Read both optional endpoints before discarding any DATA/GOT storage.
    mov __watch_data_pages_begin@GOTPCREL(%rip),%rdi
    mov __watch_data_pages_end@GOTPCREL(%rip),%rsi
    test %rdi,%rdi
    jz .Lwatch_data_ready
    cmp %rdi,%rsi
    jbe .Lwatch_data_ready
    sub %rdi,%rsi
    mov $4,%edx # MADV_DONTNEED drops this child's private file-mapping copies.
    mov $28,%eax
    syscall
.Lwatch_data_ready:
    test %r15,%r15
    jne .Lwatch_workspace
1:  mov S_CHANGE(%rbx),%r14d
    mov $1,%eax
    mov %r12d,%edi
    lea .Lvi_notify(%rip),%rsi
    mov $1,%edx
    syscall
    cmp $-32,%rax
    je .Lwatch_exit
    cmp %r13,S_ID(%rbx)
    jne .Lwatch_exit
    cmpl $2,S_USED(%rbx)
    jne .Lwatch_exit
    mov $202,%eax
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    mov %r14d,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp 1b
.Lwatch_workspace:
    mov %r15,%rbx
1:  mov (%rbx),%r14d
    mov $1,%eax
    mov %r12d,%edi
    lea .Lvi_notify(%rip),%rsi
    mov $1,%edx
    syscall
    cmp $-32,%rax
    je .Lwatch_exit
    mov $202,%eax
    mov %rbx,%rdi
    xor %esi,%esi
    mov %r14d,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp 1b
.Lwatch_exit:
    mov $60,%eax
    xor %edi,%edi
    syscall
    ud2

# Child-only ownership release. No backend close/protocol, shared-registry
# mutation or model reset is permitted after this helper returns.
.Lwatch_discard:
    push %rbx
    mov frontend_fork_discard@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
1:  mov x11_fork_discard@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 2f
    call *%rax
2:  mov wayland_fork_discard@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 3f
    call *%rax
3:  mov term_graphics_event@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 4f
    mov $1,%edi # Reset both private scenes, including every animation frame.
    mov $1,%esi
    xor %edx,%edx
    xor %ecx,%ecx
    call *%rax
4:  mov gfx_release_control@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 5f
    call *%rax
5:  mov term_storage(%rip),%rdi
    mov term_screen_bytes(%rip),%rsi
    add %rsi,%rsi
    call .Lwatch_unmap
    mov term_hist(%rip),%rdi
    mov term_hist_bytes(%rip),%rsi
    call .Lwatch_unmap
    mov term_cluster_pool(%rip),%rdi
    mov $272*16384,%esi # The fixed-capacity private grapheme pool.
    call .Lwatch_unmap
    mov term_links(%rip),%rdi
    mov $2320*1024,%esi # The fixed-capacity private OSC 8 link pool.
    call .Lwatch_unmap
    mov session_workspace_mailbox(%rip),%rdi
    mov $WM_SIZE,%esi
    call .Lwatch_unmap
    pop %rbx
    ret
.Lwatch_unmap:
    test %rdi,%rdi
    jz 1f
    test %rsi,%rsi
    jz 1f
    mov $11,%eax
    syscall
1:  ret

session_view_watch_close:
    mov session_view_state+V_WATCHPID(%rip),%edi
    test %edi,%edi
    jle 2f
    mov $62,%eax
    mov $15,%esi
    syscall
1:  mov $61,%eax
    mov session_view_state+V_WATCHPID(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp $-4,%rax
    je 1b
    movl $0,session_view_state+V_WATCHPID(%rip)
2:  mov session_view_state+V_WATCHFD(%rip),%edi
    test %edi,%edi
    js 3f
    mov $3,%eax
    syscall
    movl $-1,session_view_state+V_WATCHFD(%rip)
3:  ret
session_view_watch_drain:
1:  xor %eax,%eax
    mov session_view_state+V_WATCHFD(%rip),%edi
    lea .Lvi_watch_bytes(%rip),%rsi
    mov $4096,%edx
    syscall
    test %rax,%rax
    jg 1b
    ret

session_view_flush_output:
1:  mov session_view_state+V_OUTOFF(%rip),%eax
    mov session_view_state+V_OUTLEN(%rip),%edx
    sub %eax,%edx
    jz 3f
    lea session_view_output(%rip),%rsi
    add %rax,%rsi
    mov $1,%eax
    mov $1,%edi
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    je 4f
    movl $1,session_view_state+V_STOP(%rip)
    movl $1,session_view_state+V_RESULT(%rip)
    ret
2:  add %eax,session_view_state+V_OUTOFF(%rip)
    jmp 1b
3:  movl $0,session_view_state+V_OUTOFF(%rip)
    movl $0,session_view_state+V_OUTLEN(%rip)
4:  ret

# Each call emits bounded rows. A slow outer terminal retains the imported
# frame until every row is delivered; no frame can overwrite queued output.
session_view_render_tty:
    push %rbx
    push %r12
    push %r13
    cmpl $0,session_view_state+V_OUTLEN(%rip)
    jne .Lrender_ok
    cmpl $0,session_view_state+V_RENDER_ACTIVE(%rip)
    jne .Lrender_rows
    movl $1,session_view_state+V_RENDER_ACTIVE(%rip)
    movl $0,session_view_state+V_RENDER_ROW(%rip)
    mov session_view_state+V_LASTREV(%rip),%rax
    mov %rax,session_view_state+V_DRAW_REV(%rip)
    cmpl $0,session_view_state+V_INIT_OUTPUT(%rip)
    jne 1f
    movl $1,session_view_state+V_INIT_OUTPUT(%rip)
    lea .Lvi_enter(%rip),%rdi
    call .Lvo_z
1:  lea .Lvi_hide_cursor(%rip),%rdi
    call .Lvo_z
.Lrender_rows:
    mov session_view_state+V_RENDER_ROW(%rip),%ebx
    cmp session_view_state+V_ROWS(%rip),%ebx
    jae .Lrender_modes
    mov session_view_state+V_OUTLEN(%rip),%r12d
    lea .Lvi_csi(%rip),%rdi
    call .Lvo_z
    lea 1(%rbx),%edi
    call .Lvo_number
    lea .Lvi_column_one(%rip),%rdi
    call .Lvo_z
    mov session_view_state+V_OUTLEN(%rip),%r13d
    xor %edi,%edi
    xor %esi,%esi
    cmp term_rows(%rip),%ebx
    jae 2f
    mov %ebx,%edi
    call term_view_row
    mov %rax,%rdi
    mov term_cols(%rip),%esi
2:  mov session_view_state+V_COLS(%rip),%edx
    lea session_view_output(%rip),%rcx
    add %r13,%rcx
    mov $VIEW_OUTPUT_CAPACITY,%r8d
    sub %r13,%r8
    call session_vt_row
    test %rax,%rax
    js .Lrender_error
    mov %rax,%rcx
    add %eax,session_view_state+V_OUTLEN(%rip)
    lea session_view_output(%rip),%rsi
    add %r13,%rsi
    movabs $0xcbf29ce484222325,%rax
    movabs $0x100000001b3,%rdi
3:  test %rcx,%rcx
    je 4f
    movzbl (%rsi),%edx
    xor %rdx,%rax
    imul %rdi,%rax
    inc %rsi
    dec %rcx
    jmp 3b
4:  lea .Lvi_row_hashes(%rip),%rdx
    cmp (%rdx,%rbx,8),%rax
    jne 5f
    mov %r12d,session_view_state+V_OUTLEN(%rip)
    jmp 6f
5:  mov %rax,(%rdx,%rbx,8)
6:  inc %ebx
    mov %ebx,session_view_state+V_RENDER_ROW(%rip)
    cmpl $524288,session_view_state+V_OUTLEN(%rip)
    jae .Lrender_ok
    jmp .Lrender_rows
.Lrender_modes:
    lea .Lvi_reset_modes(%rip),%rdi
    call .Lvo_z
    mov $1,%edi
    mov term_modes(%rip),%esi
    and $TERM_MODE_APP_CURSOR,%esi
    call .Lvo_mode
    mov $2004,%edi
    mov term_modes(%rip),%esi
    and $TERM_MODE_BRACKET_PASTE,%esi
    call .Lvo_mode
    mov $1004,%edi
    mov term_focus_events(%rip),%esi
    call .Lvo_mode
    mov $1006,%edi
    mov term_modes(%rip),%esi
    and $TERM_MODE_MOUSE_SGR,%esi
    call .Lvo_mode
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 1f
    mov term_mouse_tracking(%rip),%edi
    test %edi,%edi
    jz 1f
    mov $1,%esi
    call .Lvo_mode
1:  lea .Lvi_keypad_normal(%rip),%rdi
    testl $TERM_MODE_APP_KEYPAD,term_modes(%rip)
    je 2f
    lea .Lvi_keypad_application(%rip),%rdi
2:  call .Lvo_z
    lea .Lvi_keyboard(%rip),%rdi
    call .Lvo_z
    xor %edi,%edi
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 3f
    mov term_keyboard_flags(%rip),%edi
3:  call .Lvo_number
    mov $'u',%edi
    call .Lvo_byte
    lea .Lvi_csi(%rip),%rdi
    call .Lvo_z
    mov term_cursor_shape(%rip),%edi
    test %edi,%edi
    je 4f
    add %edi,%edi
    cmpl $0,term_cursor_blink(%rip)
    je 4f
    dec %edi
4:  call .Lvo_number
    lea .Lvi_shape_end(%rip),%rdi
    call .Lvo_z
    mov term_cursor_y(%rip),%ebx
    cmp session_view_state+V_ROWS(%rip),%ebx
    jae 6f
    mov term_cursor_x(%rip),%r12d
    cmp session_view_state+V_COLS(%rip),%r12d
    jae 6f
    lea .Lvi_csi(%rip),%rdi
    call .Lvo_z
    lea 1(%rbx),%edi
    call .Lvo_number
    mov $';',%edi
    call .Lvo_byte
    lea 1(%r12),%edi
    call .Lvo_number
    mov $'H',%edi
    call .Lvo_byte
    cmpl $0,term_cursor_visible(%rip)
    je 6f
    cmpl $0,session_view_state+V_HISTORY(%rip)
    jne 6f
    lea .Lvi_show_cursor(%rip),%rdi
    call .Lvo_z
6:  movl $0,session_view_state+V_RENDER_ACTIVE(%rip)
    movl $0,session_view_state+V_DIRTY(%rip)
.Lrender_ok:
    xor %eax,%eax
    jmp .Lrender_return
.Lrender_error:
    mov $-75,%eax
.Lrender_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lvo_mode:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    cmpl $0,session_view_state+V_READONLY(%rip)
    je 1f
    xor %r12d,%r12d
1:  lea .Lvi_private(%rip),%rdi
    call .Lvo_z
    mov %ebx,%edi
    call .Lvo_number
    mov $'l',%edi
    test %r12d,%r12d
    jz 2f
    mov $'h',%edi
2:  call .Lvo_byte
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.Lvo_z:
    mov %rdi,%rsi
    mov session_view_state+V_OUTLEN(%rip),%edx
    lea session_view_output(%rip),%rdi
    add %rdx,%rdi
1:  lodsb
    test %al,%al
    je 2f
    stosb
    inc %edx
    jmp 1b
2:  mov %edx,session_view_state+V_OUTLEN(%rip)
    ret
.Lvo_byte:
    mov session_view_state+V_OUTLEN(%rip),%eax
    lea session_view_output(%rip),%rdx
    mov %dil,(%rdx,%rax)
    incl session_view_state+V_OUTLEN(%rip)
    ret
.Lvo_number:
    push %rbx
    mov session_view_state+V_OUTLEN(%rip),%ebx
    lea session_view_output(%rip),%rsi
    add %rbx,%rsi
    call session_decimal
    add %eax,session_view_state+V_OUTLEN(%rip)
    pop %rbx
    ret

.section .rodata
.Lvi_signal_mask: .quad (1<<0)|(1<<1)|(1<<2)|(1<<14)|(1<<16)|(1<<27)
.Lvi_zero: .quad 0
.Lvi_notify: .byte 1
.Lvi_enter: .asciz "\033[?1049h\033[?7l\033[?25l\033[0m\033[2J"
.Lvi_leave: .ascii "\033[0m\033[?7h\033[?25h\033[?1l\033[?2004l\033[?1004l\033[?1006l\033[?9l\033[?1000l\033[?1002l\033[?1003l\033[=0u\033>\033[?1049l"
.Lvi_leave_end:
.Lvi_reset_modes: .asciz "\033[0m\033[?9l\033[?1000l\033[?1002l\033[?1003l"
.Lvi_hide_cursor: .asciz "\033[?25l"
.Lvi_show_cursor: .asciz "\033[?25h"
.Lvi_keypad_normal: .asciz "\033>"
.Lvi_keypad_application: .asciz "\033="
.Lvi_keyboard: .asciz "\033[="
.Lvi_csi: .asciz "\033["
.Lvi_private: .asciz "\033[?"
.Lvi_column_one: .asciz ";1H"
.Lvi_shape_end: .asciz " q"
.section .bss
.balign 16
.Lvi_saved_termios: .skip 64
.Lvi_raw_termios: .skip 64
.Lvi_winsize: .skip 8
.Lvi_pipe: .skip 8
.Lvi_wait_status: .skip 4
.Lvi_signal_info: .skip 128
.Lvi_watch_bytes: .skip 4096
.Lvi_row_hashes: .skip 2048
session_view_input: .skip VIEW_INPUT_CAPACITY
session_view_output: .skip VIEW_OUTPUT_CAPACITY
.section .note.GNU-stack,"",@progbits
