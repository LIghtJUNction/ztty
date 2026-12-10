# Compatible bounded JSON terminal frames for local/SSH TTY viewers.
.include "session.inc"
.include "terminal.inc"
.equ TF_LIMIT,491520
.section .text
.global session_terminal_frame_request,session_terminal_frame_worker
.macro tf_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
.macro tf_get label
    mov session_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm

session_terminal_frame_request:
    push %rbx
    mov %rdi,%rbx
    mov S_COLS(%rbx),%eax
    mov %rax,S_ARG0(%rbx)
    mov S_ROWS(%rbx),%eax
    mov %rax,S_ARG1(%rbx)
    movq $0,S_INPUT(%rbx)
    movl $0,S_INPUT+8(%rbx)
    tf_get tf_view_cols
    test %rax,%rax
    jz 1f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Ltf_request_bad
    mov %rax,S_ARG0(%rbx)
1:  cmpq $2,S_ARG0(%rbx)
    jb .Ltf_request_bad
    cmpq $512,S_ARG0(%rbx)
    ja .Ltf_request_bad
    tf_get tf_view_rows
    test %rax,%rax
    jz 2f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Ltf_request_bad
    mov %rax,S_ARG1(%rbx)
2:  cmpq $2,S_ARG1(%rbx)
    jb .Ltf_request_bad
    cmpq $256,S_ARG1(%rbx)
    ja .Ltf_request_bad
    tf_get tf_history_since
    test %rax,%rax
    jz 3f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Ltf_request_bad
    mov %rax,S_INPUT(%rbx)
    movl $1,S_INPUT+8(%rbx)
3:  mov %rbx,%rdi
    mov $SESSION_CMD_TERMINAL_FRAME,%esi
    call session_request
    test %eax,%eax
    js .Ltf_request_return
    mov S_RESPONSE_LEN(%rbx),%eax
    test %eax,%eax
    jz .Ltf_request_bad
    cmp $TF_LIMIT,%eax
    ja .Ltf_request_bad
    call mcp_json_begin
    tf_text tf_envelope
    lea S_RESPONSE(%rbx),%rdi
    mov S_RESPONSE_LEN(%rbx),%esi
    call mcp_json_put
    mov $'}',%edi
    call mcp_json_byte
    mov mcp_json_output_error(%rip),%eax
    jmp .Ltf_request_return
.Ltf_request_bad:
    mov $-22,%eax
.Ltf_request_return:
    pop %rbx
    ret

session_terminal_frame_worker:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rdi,tf_slot(%rip)
    movl $0,S_RESPONSE_LEN(%rbx)
    mov S_ARG0(%rbx),%r12d
    mov S_ARG1(%rbx),%r13d
    cmp $2,%r12d
    jb .Ltf_bad
    cmp $512,%r12d
    ja .Ltf_bad
    cmp $2,%r13d
    jb .Ltf_bad
    cmp $256,%r13d
    ja .Ltf_bad
    mov %r12d,tf_cols(%rip)
    mov %r13d,tf_rows(%rip)
    movq $TF_LIMIT-4096,tf_remaining(%rip)
    movl $0,tf_history_count(%rip)
    movl $0,tf_history_bytes(%rip)
    call mcp_json_begin
    tf_text tf_begin
    mov %r12d,%edi
    call mcp_json_u64
    tf_text tf_rows_field
    mov %r13d,%edi
    call mcp_json_u64
    tf_text tf_lines
    xor %r14d,%r14d
.Ltf_line:
    test %r14d,%r14d
    jz 1f
    mov $',',%edi
    call mcp_json_byte
1:  mov %r14d,%edi
    call term_row_read
    mov %rax,%rdi
    mov term_cols(%rip),%esi
    mov %r12d,%edx
    lea tf_row_buffer(%rip),%rcx
    mov tf_remaining(%rip),%r8
    call session_vt_row
    test %rax,%rax
    js .Ltf_bad
    mov %rax,%r15
    lea tf_row_buffer(%rip),%rdi
    mov %r15,%rsi
    call tf_quoted_size
    inc %rax
    sub %rax,tf_remaining(%rip)
    jc .Ltf_bad
    lea tf_row_buffer(%rip),%rdi
    mov %r15,%rsi
    call mcp_json_quote
    inc %r14d
    cmp %r13d,%r14d
    jb .Ltf_line
    tf_text tf_cursor_x
    mov term_cursor_x(%rip),%edi
    lea -1(%r12),%eax
    cmp %eax,%edi
    cmova %eax,%edi
    call mcp_json_u64
    tf_text tf_cursor_y
    mov term_cursor_y(%rip),%edi
    lea -1(%r13),%eax
    cmp %eax,%edi
    cmova %eax,%edi
    call mcp_json_u64
    call tf_modes
    tf_text tf_alternate
    mov term_alt_active(%rip),%edi
    call mcp_json_true
    # Compute the reconnect range in absolute primary-screen coordinates.
    mov term_primary_line(%rip),%r15
    mov %r15,tf_position(%rip)
    mov term_hist_count(%rip),%r14d
    cmpl $0,term_alt_active(%rip)
    je 2f
    xor %r14d,%r14d
2:  mov %r15,%rax
    sub %r14,%rax
    xor %edx,%edx
    cmovb %rdx,%rax
    cmpl $0,S_INPUT+8(%rbx)
    je 3f
    mov S_INPUT(%rbx),%rdx
    cmp %r15,%rdx
    ja 3f
    mov %rdx,%rax
3:  mov %rax,tf_requested(%rip)
    mov %r15,%rdx
    sub %rax,%rdx
    cmp %r14,%rdx
    cmova %r14,%rdx
    cmp $2000,%rdx
    jbe 4f
    mov $2000,%edx
4:  mov %edx,tf_wanted(%rip)
    mov $1,%r14d
.Ltf_history_capture:
    cmp tf_wanted(%rip),%r14d
    ja .Ltf_history_emit
    mov %r15,%rdi
    sub %r14,%rdi
    call term_retained_row
    test %rax,%rax
    jz .Ltf_history_emit
    mov %rax,%rdi
    mov term_cols(%rip),%esi
    mov %r12d,%edx
    lea tf_row_buffer(%rip),%rcx
    mov tf_remaining(%rip),%r8
    call session_vt_row
    test %rax,%rax
    js .Ltf_history_emit
    mov %rax,tf_row_length(%rip)
    lea tf_row_buffer(%rip),%rdi
    mov %rax,%rsi
    call tf_quoted_size
    inc %rax
    cmp tf_remaining(%rip),%rax
    ja .Ltf_history_emit
    sub %rax,tf_remaining(%rip)
    mov tf_history_bytes(%rip),%eax
    mov tf_row_length(%rip),%rcx
    lea (%rax,%rcx),%rdx
    cmp $TF_LIMIT,%rdx
    ja .Ltf_history_emit
    mov tf_history_count(%rip),%edi
    lea tf_history_records(%rip),%rsi
    mov %eax,(%rsi,%rdi,8)
    mov %ecx,4(%rsi,%rdi,8)
    mov %edx,tf_history_bytes(%rip)
    incl tf_history_count(%rip)
    lea tf_history_buffer(%rip),%rdi
    add %rax,%rdi
    lea tf_row_buffer(%rip),%rsi
    rep movsb
    inc %r14d
    jmp .Ltf_history_capture
.Ltf_history_emit:
    tf_text tf_history_position
    mov %r15,%rdi
    call mcp_json_u64
    mov tf_history_count(%rip),%eax
    sub %rax,%r15
    tf_text tf_history_start
    mov %r15,%rdi
    call mcp_json_u64
    tf_text tf_history
    mov tf_history_count(%rip),%r14d
    test %r14d,%r14d
    jz .Ltf_history_end
5:  dec %r14d
    lea tf_history_records(%rip),%rdx
    mov (%rdx,%r14,8),%eax
    mov 4(%rdx,%r14,8),%esi
    lea tf_history_buffer(%rip),%rdi
    add %rax,%rdi
    call mcp_json_quote
    test %r14d,%r14d
    jz .Ltf_history_end
    mov $',',%edi
    call mcp_json_byte
    jmp 5b
.Ltf_history_end:
    tf_text tf_history_truncated
    xor %edi,%edi
    cmp tf_requested(%rip),%r15
    seta %dil
    call mcp_json_true
    tf_text tf_title
    call tf_safe_title
    lea tf_title_buffer(%rip),%rdi
    mov %eax,%esi
    call mcp_json_quote
    tf_text tf_revision
    mov S_FRAME_REV(%rbx),%rdi
    call mcp_json_u64
    tf_text tf_control_epoch
    mov S_CONTROL_EPOCH(%rbx),%rdi
    call mcp_json_u64
    tf_text tf_session
    mov %rbx,%rdi
    call session_info_json
    mov $'}',%edi
    call mcp_json_byte
    cmpl $0,mcp_json_output_error(%rip)
    jne .Ltf_bad
    mov mcp_json_output_length(%rip),%rcx
    cmp $TF_LIMIT,%rcx
    ja .Ltf_bad
    mov %ecx,S_RESPONSE_LEN(%rbx)
    lea mcp_json_output(%rip),%rsi
    lea S_RESPONSE(%rbx),%rdi
    rep movsb
    xor %eax,%eax
    jmp .Ltf_return
.Ltf_bad:
    mov $-75,%eax
.Ltf_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Exact size of this serializer's quoted UTF8 row, including its quotes.
tf_quoted_size:
    mov $2,%eax
    test %rsi,%rsi
    jz 4f
1:  movzbl (%rdi),%edx
    inc %rax
    cmp $32,%edx
    jae 2f
    add $5,%rax
    jmp 3f
2:  cmp $'"',%edx
    je 21f
    cmp $'\\',%edx
    jne 3f
21: inc %rax
3:  inc %rdi
    dec %rsi
    jnz 1b
4:  ret

tf_modes:
    push %rbx
    tf_text tf_modes_begin
    mov term_modes(%rip),%ebx
    mov %ebx,%edi
    and $TERM_MODE_APP_CURSOR,%edi
    call mcp_json_true
    tf_text tf_app_keypad
    mov %ebx,%edi
    and $TERM_MODE_APP_KEYPAD,%edi
    call mcp_json_true
    tf_text tf_cursor_visible
    mov term_cursor_visible(%rip),%edi
    call mcp_json_true
    tf_text tf_cursor_blink
    mov term_cursor_blink(%rip),%edi
    test %edi,%edi
    js 1f
    call mcp_json_true
    jmp 2f
1:  tf_text tf_null
2:  tf_text tf_cursor_shape
    mov term_cursor_shape(%rip),%edi
    call mcp_json_u64
    tf_text tf_bracketed_paste
    mov %ebx,%edi
    and $TERM_MODE_BRACKET_PASTE,%edi
    call mcp_json_true
    tf_text tf_focus_events
    mov term_focus_events(%rip),%edi
    call mcp_json_true
    tf_text tf_mouse_tracking
    mov term_mouse_tracking(%rip),%edi
    call mcp_json_u64
    tf_text tf_sgr_mouse
    mov %ebx,%edi
    and $TERM_MODE_MOUSE_SGR,%edi
    call mcp_json_true
    tf_text tf_kitty_keyboard
    mov term_keyboard_flags(%rip),%edi
    call mcp_json_u64
    mov $'}',%edi
    call mcp_json_byte
    pop %rbx
    ret

tf_safe_title:
    lea term_title(%rip),%rdi
    lea tf_title_buffer(%rip),%rsi
    xor %eax,%eax
    xor %ecx,%ecx
1:  cmp $255,%ecx
    jae 5f
    movzbl (%rdi,%rcx),%edx
    test %edx,%edx
    jz 5f
    inc %ecx
    cmp $32,%edx
    jb 1b
    cmp $127,%edx
    je 1b
    cmp $0xc2,%edx
    jne 3f
    cmp $255,%ecx
    jae 3f
    movzbl (%rdi,%rcx),%r8d
    sub $0x80,%r8d
    cmp $31,%r8d
    ja 3f
    inc %ecx
    jmp 1b
3:  mov %dl,(%rsi,%rax)
    inc %eax
    jmp 1b
5:  ret

.section .rodata
tf_view_cols: .asciz "view_cols"
tf_view_rows: .asciz "view_rows"
tf_history_since: .asciz "history_since"
tf_envelope: .asciz "{\"ok\":true,\"result\":"
tf_begin: .asciz "{\"cols\":"
tf_rows_field: .asciz ",\"rows\":"
tf_lines: .asciz ",\"lines\":["
tf_cursor_x: .asciz "],\"cursor_x\":"
tf_cursor_y: .asciz ",\"cursor_y\":"
tf_modes_begin: .asciz ",\"modes\":{\"app_cursor\":"
tf_app_keypad: .asciz ",\"app_keypad\":"
tf_cursor_visible: .asciz ",\"cursor_visible\":"
tf_cursor_blink: .asciz ",\"cursor_blink\":"
tf_cursor_shape: .asciz ",\"cursor_shape\":"
tf_bracketed_paste: .asciz ",\"bracketed_paste\":"
tf_focus_events: .asciz ",\"focus_events\":"
tf_mouse_tracking: .asciz ",\"mouse_tracking\":"
tf_sgr_mouse: .asciz ",\"sgr_mouse\":"
tf_kitty_keyboard: .asciz ",\"kitty_keyboard\":"
tf_alternate: .asciz ",\"alternate\":"
tf_history_position: .asciz ",\"history_position\":"
tf_history_start: .asciz ",\"history_start\":"
tf_history: .asciz ",\"history\":["
tf_history_truncated: .asciz "],\"history_truncated\":"
tf_title: .asciz ",\"title\":"
tf_revision: .asciz ",\"revision\":"
tf_control_epoch: .asciz ",\"control_epoch\":"
tf_session: .asciz ",\"session\":"
tf_null: .asciz "null"
.section .bss
.balign 16
tf_slot: .skip 8
tf_remaining: .skip 8
tf_position: .skip 8
tf_requested: .skip 8
tf_row_length: .skip 8
tf_cols: .skip 4
tf_rows: .skip 4
tf_wanted: .skip 4
tf_history_count: .skip 4
tf_history_bytes: .skip 4
tf_title_buffer: .skip 256
tf_row_buffer: .skip TF_LIMIT
tf_history_buffer: .skip TF_LIMIT
tf_history_records: .skip 16000
.section .note.GNU-stack,"",@progbits
