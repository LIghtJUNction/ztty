.include "session.inc"
.section .text
.globl session_worker_ready,session_worker_output,session_worker_command
.globl session_worker_exited,session_worker_slot,session_wake
.globl session_worker_child_status
.globl session_worker_queue,session_worker_visual_changed
.globl session_worker_output_eof
.weak term_cell_utf8,term_frame_export,term_checkpoint_export
.weak graphics_frame_write
.weak session_terminal_frame_worker
.weak session_reload_worker_command
.weak session_reload_worker_gate
.globl session_worker_complete

session_worker_ready:
    mov session_worker_slot(%rip),%r8
    mov child_pid(%rip),%eax
    mov %eax,S_CHILD(%r8)
    mov term_cols(%rip),%eax
    mov %eax,S_COLS(%r8)
    mov term_rows(%rip),%eax
    mov %eax,S_ROWS(%r8)
    movl $1,S_RUNNING(%r8)
    movl $2,S_USED(%r8)
    movl $-1,S_EXIT(%r8)
    movl $0,S_EOF(%r8)
    lea S_CHANGE(%r8),%rdi
    incl (%rdi)
    jmp session_wake

# Wake shared futex waiters. No periodic timer is needed for detached sessions.
session_wake:
    # Native workspaces watch one shared counter for all their independent
    # workers. Do not publish lock/command acknowledgements as redraw events.
    mov session_registry(%rip),%r8
    test %r8,%r8
    jz 1f
    mov %rdi,%rax
    sub %r8,%rax
    cmp $REGISTRY_HEADER,%rax
    jb 1f
    cmp $REGISTRY_SIZE,%rax
    jae 1f
    sub $REGISTRY_HEADER,%rax
    and $SESSION_SIZE-1,%eax
    cmp $S_CHANGE,%eax
    jne 1f
    push %rdi
    lea R_CHANGE(%r8),%rdi
    lock incl (%rdi)
    mov $202,%eax
    mov $1,%esi
    mov $2147483647,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    pop %rdi
1:
    mov $202,%eax
    mov $1,%esi
    mov $2147483647,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    ret

# Append a raw PTY batch to a 256KiB ring, publishing an absolute byte cursor.
session_worker_output:
    push %rbx
    push %r12
    push %r13
    mov session_worker_slot(%rip),%rbx
    mov %rdi,%r12
    mov %rsi,%r13
    lock incl S_OUT_SEQ(%rbx)
    mov S_OUT_END(%rbx),%rax
    and $SESSION_TAIL-1,%eax
    mov $SESSION_TAIL,%ecx
    sub %eax,%ecx
    cmp %r13,%rcx
    cmova %r13,%rcx
    lea S_RAW(%rbx,%rax),%rdi
    mov %r12,%rsi
    mov %rcx,%r8
    rep movsb
    mov %r13,%rcx
    sub %r8,%rcx
    jz 1f
    lea S_RAW(%rbx),%rdi
    rep movsb
1:  add %r13,S_OUT_END(%rbx)
    lock incl S_OUT_SEQ(%rbx)
    lock incq S_FRAME_REV(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    pop %r13
    pop %r12
    pop %rbx
    ret

session_worker_child_status:
    mov session_worker_slot(%rip),%r8
    lock incl S_OUT_SEQ(%r8)
    lock incq S_FRAME_REV(%r8)
    movl $0,S_RUNNING(%r8)
    mov child_result(%rip),%eax
    mov %eax,S_EXIT(%r8)
    lock incl S_OUT_SEQ(%r8)
    lock incl S_CHANGE(%r8)
    sub $8,%rsp
    call session_completion_publish
    add $8,%rsp
    mov session_worker_slot(%rip),%r8
    lea S_CHANGE(%r8),%rdi
    jmp session_wake

session_worker_visual_changed:
    mov session_worker_slot(%rip),%r8
    test %r8,%r8
    jz 1f
    lock incq S_FRAME_REV(%r8)
    lock incl S_CHANGE(%r8)
    lea S_CHANGE(%r8),%rdi
    jmp session_wake
1:  ret

session_worker_queue:
    mov session_worker_slot(%rip),%r8
    test %r8,%r8
    jz 1f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp S_QUEUE_BYTES(%r8),%eax
    je 1f
    mov %eax,S_QUEUE_BYTES(%r8)
    lock incl S_CHANGE(%r8)
    lea S_CHANGE(%r8),%rdi
    jmp session_wake
1:  ret

session_worker_exited:
session_worker_output_eof:
    push %rbx
    mov session_worker_slot(%rip),%rbx
    cmpl $0,S_EOF(%rbx)
    jne 1f
    call term_finish
    lock incl S_OUT_SEQ(%rbx)
    movl $1,S_EOF(%rbx)
    lock incl S_OUT_SEQ(%rbx)
    lock incq S_FRAME_REV(%rbx)
    lock incl S_CHANGE(%rbx)
    call session_completion_publish
    lea S_CHANGE(%rbx),%rdi
    call session_wake
1:  pop %rbx
    ret

# A request holder serializes mutations in shared memory before sending USR1.
# PTY processing continues between commands; deferred reads never hold this lock.
session_worker_command:
    push %rbx
    push %r12
    push %r13
    mov session_worker_slot(%rip),%rbx
    mov S_CMD(%rbx),%eax
    test %eax,%eax
    je .Lsw_done
    movl $0,S_STATUS(%rbx)
    cmp $SESSION_CMD_WRITE,%eax
    je .Lsw_write
    cmp $SESSION_CMD_RESIZE,%eax
    je .Lsw_resize
    cmp $SESSION_CMD_SCREEN,%eax
    je .Lsw_screen
    cmp $SESSION_CMD_CANCEL_INPUT,%eax
    je .Lsw_cancel
    cmp $SESSION_CMD_CLOSE,%eax
    je .Lsw_close
    cmp $SESSION_CMD_FRAME,%eax
    je .Lsw_frame
    cmp $SESSION_CMD_CHECKPOINT,%eax
    je .Lsw_checkpoint
    cmp $SESSION_CMD_SCROLL,%eax
    je .Lsw_scroll
    cmp $SESSION_CMD_COMMANDS,%eax
    je .Lsw_commands
    cmp $SESSION_CMD_COMMAND_READ,%eax
    je .Lsw_command_read
    cmp $SESSION_CMD_DRAIN,%eax
    je .Lsw_drain
    cmp $SESSION_CMD_TERMINAL_FRAME,%eax
    je .Lsw_terminal_frame
    cmp $SESSION_CMD_CLIPBOARD,%eax
    je .Lsw_clipboard
    cmp $SESSION_CMD_THEME,%eax
    je .Lsw_theme
    cmp $SESSION_CMD_UI_HOST,%eax
    je .Lsw_ui_host
    cmp $SESSION_CMD_UI_ACTION,%eax
    je .Lsw_ui_action
    cmp $SESSION_CMD_COMPLETION,%eax
    je .Lsw_completion_page
    cmp $17,%eax
    jb 90f
    cmp $19,%eax
    ja 90f
    lea session_reload_worker_command(%rip),%rdx
    test %rdx,%rdx
    je 90f
    mov %eax,%edi
    call *%rdx
    jmp .Lsw_complete
90:
    mov $-38,%eax
    jmp .Lsw_complete
.Lsw_write:
    cmpl $0,S_RUNNING(%rbx)
    je .Lsw_exited
    mov S_LENGTH(%rbx),%r12d
    cmp $65536,%r12d
    ja .Lsw_invalid
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    add %r12d,%eax
    cmp $131072,%eax
    ja .Lsw_full
    lea S_INPUT(%rbx),%rdi
    mov %r12d,%esi
    call queue_input
    test %eax,%eax
    js .Lsw_complete
    call flush_input
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_cancel:
    movl $0,input_length(%rip)
    movl $0,input_offset(%rip)
    call session_worker_queue
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_drain:
    call flush_input
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    mov %eax,S_ARG0(%rbx)
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_terminal_frame:
    lea session_terminal_frame_worker(%rip),%rax
    test %rax,%rax
    jz .Lsw_unavailable
    mov %rbx,%rdi
    call *%rax
    jmp .Lsw_complete
.Lsw_clipboard:
    mov %rbx,%rdi
    call session_clipboard_worker
    jmp .Lsw_complete
.Lsw_theme:
    mov %rbx,%rdi
    call session_theme_worker
    jmp .Lsw_complete
.Lsw_resize:
    mov S_ARG0(%rbx),%edi
    mov S_ARG1(%rbx),%esi
    cmp $2,%edi
    jb .Lsw_invalid
    cmp $512,%edi
    ja .Lsw_invalid
    cmp $2,%esi
    jb .Lsw_invalid
    cmp $256,%esi
    ja .Lsw_invalid
    call term_resize
    test %rax,%rax
    js .Lsw_complete
    call set_winsize
    test %rax,%rax
    js .Lsw_complete
    mov term_cols(%rip),%eax
    mov %eax,S_COLS(%rbx)
    mov term_rows(%rip),%eax
    mov %eax,S_ROWS(%rbx)
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_scroll:
    mov S_ARG0(%rbx),%rdi
    call term_scroll_view
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_close:
    movl $1,close_requested(%rip)
    movl $0,requested_status(%rip)
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_frame:
    mov S_ARG0(%rbx),%rax
    mov %rax,.Lsw_frame_flags(%rip)
    mov term_view_offset(%rip),%eax
    mov %eax,.Lsw_frame_saved_view(%rip)
    xor %eax,%eax
    cmpl $0,S_LENGTH(%rbx)
    je 1f
    mov term_primary_line(%rip),%rax
    sub S_INPUT(%rbx),%rax
    mov $0,%edx
    cmovb %rdx,%rax
    mov term_hist_count(%rip),%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
1:  mov %eax,term_view_offset(%rip)
    lea term_frame_export(%rip),%r12
    lea S_FRAME_FD(%rbx),%r13
    jmp .Lsw_export
.Lsw_checkpoint:
    lea term_checkpoint_export(%rip),%r12
    lea S_CHECKPOINT_FD(%rbx),%r13
.Lsw_export:
    test %r12,%r12
    jz .Lsw_unavailable
    mov (%r13),%edi
    test %edi,%edi
    jns 1f
    mov $319,%eax
    lea .Lsw_memfd(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    js .Lsw_complete
    mov %eax,(%r13)
1:  mov (%r13),%edi
    xor %esi,%esi
    mov $77,%eax
    syscall
    mov (%r13),%edi
    xor %esi,%esi
    xor %edx,%edx
    mov $8,%eax
    syscall
    mov (%r13),%edi
    call *%r12
    test %eax,%eax
    js .Lsw_complete
    cmpl $SESSION_CMD_FRAME,S_CMD(%rbx)
    jne .Lsw_complete
    btq $63,.Lsw_frame_flags(%rip)
    jc .Lsw_complete
    lea graphics_frame_write(%rip),%rax
    test %rax,%rax
    je .Lsw_complete
    mov (%r13),%edi
    mov S_ARG1(%rbx),%rsi
    call *%rax
    jmp .Lsw_complete
.Lsw_commands:
    call mcp_json_begin
    lea .Lsw_commands_prefix(%rip),%rdi
    call mcp_json_z
    xor %r12d,%r12d
1:  cmp term_shell_count(%rip),%r12d
    jae 5f
    mov %r12d,%edi
    call term_shell_record
    test %rax,%rax
    jz 5f
    mov %rax,%r13
    test %r12d,%r12d
    jz 2f
    mov $44,%edi
    call mcp_json_byte
2:  lea .Lsw_command_id_prefix(%rip),%rdi
    call mcp_json_z
    mov (%r13),%rdi
    call mcp_json_u64
    lea .Lsw_command_exit(%rip),%rdi
    call mcp_json_z
    cmpl $0,76(%r13)
    je 3f
    movslq 72(%r13),%rdi
    call mcp_json_i64
    jmp 4f
3:  lea .Lsw_null(%rip),%rdi
    call mcp_json_z
4:  lea .Lsw_command_available(%rip),%rdi
    call mcp_json_z
    mov 80(%r13),%edi
    call mcp_json_true
    lea .Lsw_command_output(%rip),%rdi
    call mcp_json_z
    mov 52(%r13),%edi
    call mcp_json_true
    lea .Lsw_command_complete(%rip),%rdi
    call mcp_json_z
    mov 68(%r13),%edi
    call mcp_json_true
    mov $125,%edi
    call mcp_json_byte
    inc %r12d
    jmp 1b
5:  lea .Lsw_commands_suffix(%rip),%rdi
    call mcp_json_z
    jmp .Lsw_json_result
.Lsw_command_read:
    mov S_ARG0(%rbx),%rdi
    mov S_ARG1(%rbx),%rsi
    lea S_INPUT(%rbx),%rdx
    mov S_LENGTH(%rbx),%ecx
    lea .Lsw_command_flags(%rip),%r8
    call term_command_text
    test %rax,%rax
    js .Lsw_complete
    mov %rax,%r12
    call mcp_json_begin
    lea .Lsw_command_text(%rip),%rdi
    call mcp_json_z
    lea S_INPUT(%rbx),%rdi
    mov %r12,%rsi
    call mcp_json_quote
    lea .Lsw_command_truncated(%rip),%rdi
    call mcp_json_z
    mov .Lsw_command_flags(%rip),%edi
    call mcp_json_true
    lea .Lsw_command_complete(%rip),%rdi
    call mcp_json_z
    mov .Lsw_command_flags+4(%rip),%edi
    call mcp_json_true
    lea .Lsw_command_read_id(%rip),%rdi
    call mcp_json_z
    mov S_ARG0(%rbx),%rdi
    call mcp_json_u64
    mov $125,%edi
    call mcp_json_byte
.Lsw_json_result:
    mov mcp_json_output_length(%rip),%rcx
    cmp $SESSION_RESPONSE_CAPACITY,%rcx
    ja .Lsw_full
    mov %ecx,S_RESPONSE_LEN(%rbx)
    lea S_RESPONSE(%rbx),%rdi
    lea mcp_json_output(%rip),%rsi
    rep movsb
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_screen:
    call .Lsw_capture_screen
    jmp .Lsw_complete
.Lsw_ui_host:
    mov S_ARG0(%rbx),%edi
    cmp $1,%edi
    ja .Lsw_invalid
    call term_ui_set_host
    xor %eax,%eax
    jmp .Lsw_complete
.Lsw_ui_action:
    mov %rbx,%rdi
    call session_ui_worker_action
    jmp .Lsw_complete
.Lsw_completion_page:
    mov %rbx,%rdi
    call session_completion_ensure
    jmp .Lsw_complete
.Lsw_invalid:
    mov $-22,%eax
    jmp .Lsw_complete
.Lsw_exited:
    mov $-32,%eax
    jmp .Lsw_complete
.Lsw_full:
    mov $-105,%eax
    jmp .Lsw_complete
.Lsw_unavailable:
    mov $-38,%eax
.Lsw_complete:
    mov %eax,S_STATUS(%rbx)
    cmpl $SESSION_CMD_FRAME,S_CMD(%rbx)
    jne 0f
    mov .Lsw_frame_saved_view(%rip),%eax
    mov %eax,term_view_offset(%rip)
    mov S_FRAME_REV(%rbx),%rax
    mov %rax,S_ARG0(%rbx)
0:
    lea term_title(%rip),%rsi
    lea S_TITLE(%rbx),%rdi
    mov $256,%ecx
    rep movsb
    movb $0,S_TITLE+255(%rbx)
    mov S_CMD(%rbx),%r13d
    movl $0,S_CMD(%rbx)
    lock incl S_DONE(%rbx)
    lea S_DONE(%rbx),%rdi
    call session_wake
    cmp $17,%r13d
    jne 90f
    lea session_reload_worker_gate(%rip),%rax
    test %rax,%rax
    je 90f
    call *%rax
90:
    cmp $SESSION_CMD_RESIZE,%r13d
    je 1f
    cmp $SESSION_CMD_SCROLL,%r13d
    je 1f
    cmp $SESSION_CMD_THEME,%r13d
    je 1f
    cmp $SESSION_CMD_UI_HOST,%r13d
    je 1f
    cmp $SESSION_CMD_CLOSE,%r13d
    je 2f
    cmp $SESSION_CMD_CANCEL_INPUT,%r13d
    jne .Lsw_done
    jmp 2f
1:  lock incq S_FRAME_REV(%rbx)
2:
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
.Lsw_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

# A newly exec'd worker has no pre-exec call stack. Publish its saved command
# result through this standalone ABI: rdi=slot,esi=status.
session_worker_complete:
    push %rbx
    mov %rdi,%rbx
    mov %esi,S_STATUS(%rbx)
    movl $0,S_CMD(%rbx)
    lock incl S_DONE(%rbx)
    lea S_DONE(%rbx),%rdi
    call session_wake
    lock incq S_FRAME_REV(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    pop %rbx
    ret

# Rendered screen text, clipped only on a complete row at 64KiB.
.Lsw_capture_screen:
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    sub $520,%rsp
    lea S_SCREEN(%rbx),%r15
    movl $0,S_SCREEN_TRUNC(%rbx)
    xor %r12d,%r12d
1:  cmp term_rows(%rip),%r12d
    jae 8f
    mov %r15,%rbp
    mov %r15,.Lsw_last_nonspace(%rip)
    mov %r12d,%edi
    call term_row_read
    mov %rax,%r13
    xor %r14d,%r14d
2:  cmp term_cols(%rip),%r14d
    jae 6f
    cmpb $0,22(%r13)
    je 5f
    lea term_cell_utf8(%rip),%rax
    test %rax,%rax
    je .Lsw_capture_basic
    mov %r13,%rdi
    mov %rsp,%rsi
    mov $512,%edx
    call *%rax
    test %rax,%rax
    js .Lsw_capture_overflow
    jmp 3f
.Lsw_capture_basic:
    mov (%r13),%eax
    mov %rsp,%rdi
    call .Lsw_encode
    mov 4(%r13),%eax
    test %eax,%eax
    jz 21f
    call .Lsw_encode
21: mov 8(%r13),%eax
    test %eax,%eax
    jz 22f
    call .Lsw_encode
22: mov %rdi,%rax
    sub %rsp,%rax
3:  lea S_SCREEN+65535(%rbx),%rdx
    lea (%r15,%rax),%rdi
    cmp %rdx,%rdi
    ja .Lsw_capture_overflow
    mov %r15,%rdi
    mov %rsp,%rsi
    mov %rax,%rcx
    rep movsb
    mov %rdi,%r15
    cmp $1,%eax
    jne 4f
    cmpb $32,(%rsp)
    je 5f
4:  mov %r15,.Lsw_last_nonspace(%rip)
5:  add $24,%r13
    inc %r14d
    jmp 2b
6:  mov .Lsw_last_nonspace(%rip),%r15
    movb $10,(%r15)
    inc %r15
    inc %r12d
    jmp 1b
.Lsw_capture_overflow:
    mov %rbp,%r15
    movl $1,S_SCREEN_TRUNC(%rbx)
8:  lea S_SCREEN(%rbx),%rax
    sub %rax,%r15
    mov %r15d,S_RESPONSE_LEN(%rbx)
    xor %eax,%eax
    add $520,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    ret
.Lsw_encode:
    cmp $0x80,%eax
    jae 1f
    mov %al,(%rdi)
    inc %rdi
    ret
1:  mov %eax,%edx
    cmp $0x800,%eax
    jae 2f
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    inc %rdi
    jmp 4f
2:  cmp $0x10000,%eax
    jae 3f
    shr $12,%eax
    or $0xe0,%al
    mov %al,(%rdi)
    inc %rdi
    jmp 31f
3:  shr $18,%eax
    or $0xf0,%al
    mov %al,(%rdi)
    inc %rdi
    mov %edx,%eax
    shr $12,%eax
    and $63,%al
    or $0x80,%al
    mov %al,(%rdi)
    inc %rdi
31: mov %edx,%eax
    shr $6,%eax
    and $63,%al
    or $0x80,%al
    mov %al,(%rdi)
    inc %rdi
4:  and $63,%dl
    or $0x80,%dl
    mov %dl,(%rdi)
    inc %rdi
    ret
.section .rodata
.Lsw_commands_prefix: .asciz "{\"commands\":["
.Lsw_commands_suffix: .asciz "]}"
.Lsw_command_id_prefix: .asciz "{\"id\":"
.Lsw_command_exit: .asciz ",\"exit_status\":"
.Lsw_command_available: .asciz ",\"available\":"
.Lsw_command_output: .asciz ",\"has_output\":"
.Lsw_command_complete: .asciz ",\"complete\":"
.Lsw_command_text: .asciz "{\"text\":"
.Lsw_command_truncated: .asciz ",\"truncated\":"
.Lsw_command_read_id: .asciz ",\"command_id\":"
.Lsw_null: .asciz "null"
.Lsw_memfd: .asciz "ztty-frame"
.section .bss
.balign 8
    .skip 40 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_extra_worker_begin:
.Lsw_command_flags: .skip 8
.Lsw_frame_flags: .skip 8
.Lsw_frame_saved_view: .skip 4
.balign 8
session_worker_slot: .skip 8
.Lsw_last_nonspace: .skip 8
.Lhot_extra_worker_end:
