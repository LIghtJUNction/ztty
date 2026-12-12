# Bounded VT negotiation, metadata and control-string framing.
# No libc, locale, allocation or host clipboard side effects.
.include "terminal.inc"
.section .data
.balign 8
.global term_protocol_data_start, term_protocol_data_end
term_protocol_data_start:
.global term_keyboard_flags, term_focus_events, term_cursor_shape, term_cursor_blink
.global term_mouse_tracking, term_sixel_display, term_sixel_private, term_sixel_right
.global term_cell_width, term_cell_height, term_underline_color, term_active_link
.global term_graphics_fg, term_underline_raw
.global term_csi_intermediate, term_csi_started, term_osc_bell
.global term_string_kind, term_string_len, term_string_total, term_string_query, term_string_query_overflow
.global term_link_count, term_link_bytes, term_links, term_keyboards
.global term_protocol_data_size, term_protocol_bss_size
term_keyboard_flags: .long 0
term_focus_events: .long 0
term_cursor_shape: .long 0
term_cursor_blink: .long -1
term_mouse_tracking: .long 0
term_sixel_display: .long 0
term_sixel_private: .long 1
term_sixel_right: .long 0
term_cell_width: .long 8
term_cell_height: .long 16
term_underline_color: .long 0
term_graphics_fg: .long 0
term_underline_raw: .long 0
term_active_link: .long 0
term_csi_intermediate: .long 0
term_csi_started: .long 0
term_osc_bell: .long 0
term_string_kind: .long 0
term_string_len: .long 0
term_string_total: .long 0
term_string_query: .long 0
term_string_query_overflow: .long 0
term_link_count: .long 0
term_link_bytes: .long 0
term_links: .quad 0
.global term_shell_phase, term_shell_count, term_shell_first, term_shell_next_id
.global term_primary_line
term_shell_phase: .long 0
term_shell_count: .long 0
term_shell_first: .long 0
.balign 8
term_shell_next_id: .quad 0
term_primary_line: .quad 0
term_protocol_data_end:
.set term_protocol_data_size, .-term_protocol_data_start
# Physical byte ownership, outside the versioned protocol record. Zero means
# every shell-record byte is zero, including unused records and reserved tails.
.global term_shell_records_dirty
term_shell_records_dirty: .long 0

.section .bss
.balign 16
.global term_protocol_bss_start, term_protocol_bss_end
term_protocol_bss_start:
.global term_csi_sep, term_tabs, term_cwd, term_shell_records
term_csi_sep: .skip 32
term_tabs: .skip 512
term_cwd: .skip 2049
.balign 8
# Per-screen Kitty stack: flags u32, depth u32, stack[32] u8.
term_keyboards: .skip 80
# Shell record96: id u64; four positions(line u64,column u32,valid u32);
# exit u32, exit-valid u32, available u32, reserved12.
term_shell_records: .skip 12288
.balign 16
term_protocol_response: .skip 640
term_string_buffer: .skip 4096
term_string_query_buffer: .skip 512
term_protocol_bss_end:
.set term_protocol_bss_size, .-term_protocol_bss_start
term_sgr_values: .skip 128
term_sgr_starts: .skip 32
term_clean_buffer: .skip 4096

.weak term_graphics_begin, term_graphics_data, term_graphics_end, term_graphics_event
.section .text
.global term_protocol_reset, term_protocol_alt, term_protocol_mode
.global term_protocol_csi, term_protocol_osc, term_tab_move, term_protocol_sgr
.global term_string_begin, term_string_byte, term_string_end, term_string_flush
.global term_set_cell_metrics, term_link_uri, term_shell_record

term_set_cell_metrics:
    testl %edi, %edi
    jz .Lmetrics_done
    testl %esi, %esi
    jz .Lmetrics_done
    cmpl $65535, %edi
    ja .Lmetrics_done
    cmpl $65535, %esi
    ja .Lmetrics_done
    incq term_model_generation(%rip)
    movl %edi, term_cell_width(%rip)
    movl %esi, term_cell_height(%rip)
.Lmetrics_done:
    ret

term_protocol_reset:
    pushq %rbx
    movq term_graphics_event@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lprotocol_reset_model
    movl $1, %edi
    movl $1, %esi
    xorl %edx, %edx
    xorl %ecx, %ecx
    call *%rax
.Lprotocol_reset_model:
    movl $0, term_keyboard_flags(%rip)
    movl $0, term_focus_events(%rip)
    movl $0, term_cursor_shape(%rip)
    movl $-1, term_cursor_blink(%rip)
    movl $0, term_mouse_tracking(%rip)
    movl $0, term_sixel_display(%rip)
    movl $1, term_sixel_private(%rip)
    movl $0, term_sixel_right(%rip)
    movl $0, term_active_link(%rip)
    movl $0, term_underline_color(%rip)
    movl $0, term_graphics_fg(%rip)
    movl $0, term_underline_raw(%rip)
    movl $0, term_string_kind(%rip)
    movl $0, term_shell_phase(%rip)
    movl $0, term_shell_count(%rip)
    movl $0, term_shell_first(%rip)
    movq $0, term_primary_line(%rip)
    # Fresh BSS is already canonical zero. Read it without allocating private
    # pages; after initialization the default tabs stop this scan immediately.
    xorl %eax, %eax
    cmpq $0, term_tabs+8(%rip)
    jne .Lprotocol_reset_clear
    leaq term_protocol_bss_start(%rip), %rdi
    movl $((term_protocol_bss_end-term_protocol_bss_start)/8), %ecx
    repe scasq
    jne .Lprotocol_reset_clear
    movl $((term_protocol_bss_end-term_protocol_bss_start) & 7), %ecx
    repe scasb
    je .Lprotocol_reset_tabs
.Lprotocol_reset_clear:
    leaq term_protocol_bss_start(%rip), %rdi
    movl $(term_protocol_bss_end-term_protocol_bss_start), %ecx
    rep stosb
.Lprotocol_reset_tabs:
    movl $0, term_shell_records_dirty(%rip)
    leaq term_tabs(%rip), %rdx
    movl $8, %eax
.Lreset_tab_loop:
    movb $1, (%rdx,%rax)
    addl $8, %eax
    cmpl $512, %eax
    jb .Lreset_tab_loop
    # Link IDs are immutable until reset, when no cells retain old IDs.
    movl $0, term_link_count(%rip)
    movl $0, term_link_bytes(%rip)
    popq %rbx
    ret

term_protocol_alt:
    cmpl $0, term_alt_clear_requested(%rip)
    je .Lprotocol_alt_keyboard
    leaq term_screen_wraps+512(%rip), %rdi
    movl $64, %ecx
    xorl %eax, %eax
    rep stosq
.Lprotocol_alt_keyboard:
    movl term_alt_active(%rip), %eax
    imull $40, %eax, %eax
    leaq term_keyboards(%rip), %rdx
    movl (%rdx,%rax), %eax
    movl %eax, term_keyboard_flags(%rip)
    movq term_graphics_event@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lprotocol_alt_done
    movl $4, %edi
    movl term_alt_active(%rip), %esi
    movl term_alt_clear_requested(%rip), %edx
    xorl %ecx, %ecx
    jmp *%rax
.Lprotocol_alt_done:
    ret

# Mode hook: return1 when handled, otherwise let the original core handle it.
term_protocol_mode:
    cmpl $1, term_csi_private(%rip)
    je .Lprotocol_mode_private
    cmpl $0, term_csi_private(%rip)
    jne .Lprotocol_mode_handled
    cmpl $20, %edi
    jne .Lprotocol_mode_unhandled
    andl $~TERM_MODE_NEWLINE, term_modes(%rip)
    testl %esi, %esi
    jz .Lprotocol_mode_handled
    orl $TERM_MODE_NEWLINE, term_modes(%rip)
    jmp .Lprotocol_mode_handled
.Lprotocol_mode_private:
    cmpl $12, %edi
    je .Lmode_blink
    cmpl $1004, %edi
    je .Lmode_focus
    cmpl $80, %edi
    je .Lmode_sixel_display
    cmpl $1070, %edi
    je .Lmode_sixel_private
    cmpl $8452, %edi
    je .Lmode_sixel_right
    cmpl $9, %edi
    je .Lmode_mouse
    cmpl $1000, %edi
    je .Lmode_mouse
    cmpl $1002, %edi
    je .Lmode_mouse
    cmpl $1003, %edi
    je .Lmode_mouse
.Lprotocol_mode_unhandled:
    xorl %eax, %eax
    ret
.Lmode_blink:
    movl %esi, term_cursor_blink(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_focus:
    movl %esi, term_focus_events(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_sixel_display:
    movl %esi, term_sixel_display(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_sixel_private:
    movl %esi, term_sixel_private(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_sixel_right:
    movl %esi, term_sixel_right(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_mouse:
    testl %esi, %esi
    jnz .Lmode_mouse_set
    cmpl term_mouse_tracking(%rip), %edi
    jne .Lprotocol_mode_handled
    xorl %edi, %edi
.Lmode_mouse_set:
    movl %edi, term_mouse_tracking(%rip)
    andl $~(TERM_MODE_MOUSE_X10|TERM_MODE_MOUSE_BUTTON|TERM_MODE_MOUSE_DRAG|TERM_MODE_MOUSE_ANY), term_modes(%rip)
    cmpl $9, %edi
    jne .Lmode_mouse_button_test
    orl $TERM_MODE_MOUSE_X10, term_modes(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_mouse_button_test:
    cmpl $1000, %edi
    jne .Lmode_mouse_drag_test
    orl $TERM_MODE_MOUSE_BUTTON, term_modes(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_mouse_drag_test:
    cmpl $1002, %edi
    jne .Lmode_mouse_any_test
    orl $TERM_MODE_MOUSE_DRAG, term_modes(%rip)
    jmp .Lprotocol_mode_handled
.Lmode_mouse_any_test:
    cmpl $1003, %edi
    jne .Lprotocol_mode_handled
    orl $TERM_MODE_MOUSE_ANY, term_modes(%rip)
.Lprotocol_mode_handled:
    movl $1, %eax
    ret

# Move over configured tab stops. Signed count, negative for CBT.
term_tab_move:
    movl term_cursor_x(%rip), %eax
    movl term_cols(%rip), %r8d
    decl %r8d
    leaq term_tabs(%rip), %rdx
    testl %edi, %edi
    js .Ltab_backward
    cmpl $512, %edi
    jbe .Ltab_forward_loop
    movl $512, %edi
.Ltab_forward_loop:
    cmpl %r8d, %eax
    jae .Ltab_store
    incl %eax
    cmpb $0, (%rdx,%rax)
    je .Ltab_forward_loop
    decl %edi
    jnz .Ltab_forward_loop
    jmp .Ltab_store
.Ltab_backward:
    negl %edi
    cmpl $512, %edi
    jbe .Ltab_back_loop
    movl $512, %edi
.Ltab_back_loop:
    testl %eax, %eax
    jz .Ltab_store
    decl %eax
    cmpb $0, (%rdx,%rax)
    je .Ltab_back_loop
    decl %edi
    jnz .Ltab_back_loop
.Ltab_store:
    movl %eax, term_cursor_x(%rip)
    movl $0, term_wrap(%rip)
    ret

# Extended CSI dispatch. The SGR path retains colon grouping; all other paths
# compact parameter groups to their first value before legacy dispatch.
term_protocol_csi:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r12d
    cmpl $'m', %edi
    jne .Lprotocol_csi_compact
    cmpl $0, term_csi_private(%rip)
    jne .Lprotocol_csi_yes
    cmpl $0, term_csi_intermediate(%rip)
    jne .Lprotocol_csi_yes
    call term_protocol_sgr
    jmp .Lprotocol_csi_yes
.Lprotocol_csi_compact:
    cmpl $0, term_csi_colon(%rip)
    je .Lprotocol_csi_compacted
    leaq term_csi(%rip), %rdi
    leaq term_csi_sep(%rip), %rdx
    xorl %ecx, %ecx
    xorl %r8d, %r8d
.Lcsi_compact_loop:
    cmpb $':', (%rdx,%rcx)
    je .Lcsi_compact_next
    movl (%rdi,%rcx,4), %eax
    movl %eax, (%rdi,%r8,4)
    incl %r8d
.Lcsi_compact_next:
    incl %ecx
    cmpl term_csi_count(%rip), %ecx
    jbe .Lcsi_compact_loop
    decl %r8d
    movl %r8d, term_csi_count(%rip)
.Lprotocol_csi_compacted:
    cmpl $'u', %r12d
    jne .Lcsi_cursor_shape_test
    cmpl $0, term_csi_private(%rip)
    je .Lprotocol_csi_no
    cmpl $0, term_csi_intermediate(%rip)
    jne .Lprotocol_csi_yes
    call term_keyboard
    jmp .Lprotocol_csi_yes
.Lcsi_cursor_shape_test:
    cmpl $'q', %r12d
    jne .Lcsi_mode_query_test
    cmpl $' ', term_csi_intermediate(%rip)
    jne .Lprotocol_csi_no
    cmpl $0, term_csi_private(%rip)
    jne .Lprotocol_csi_yes
    movl term_csi(%rip), %eax
    cmpl $6, %eax
    ja .Lprotocol_csi_yes
    movl $1, %edx
    testl %eax, %eax
    jz .Lcsi_shape_store
    movl %eax, %edx
    andl $1, %edx
    decl %eax
    shrl $1, %eax
.Lcsi_shape_store:
    incl %eax #0unspecified at reset; explicit block1,underline2,bar3.
    movl %eax, term_cursor_shape(%rip)
    movl %edx, term_cursor_blink(%rip)
    call term_mark_all
    jmp .Lprotocol_csi_yes
.Lcsi_mode_query_test:
    cmpl $'p', %r12d
    jne .Lcsi_normal_extra
    cmpl $'$', term_csi_intermediate(%rip)
    jne .Lprotocol_csi_no
    cmpl $1, term_csi_private(%rip)
    ja .Lprotocol_csi_yes
    xorl %ebx, %ebx
.Lcsi_query_modes_loop:
    leaq term_csi(%rip), %rax
    movl (%rax,%rbx,4), %edi
    call term_query_mode
    incl %ebx
    cmpl term_csi_count(%rip), %ebx
    jbe .Lcsi_query_modes_loop
    jmp .Lprotocol_csi_yes
.Lcsi_normal_extra:
    cmpl $0, term_csi_private(%rip)
    jne .Lprotocol_csi_no
    cmpl $0, term_csi_intermediate(%rip)
    jne .Lprotocol_csi_no
    cmpl $'t', %r12d
    je .Lcsi_window_query
    cmpl $'g', %r12d
    je .Lcsi_tab_clear
    cmpl $'I', %r12d
    je .Lcsi_extra_tab_forward
    cmpl $'Z', %r12d
    je .Lcsi_extra_tab_backward
    cmpl $'b', %r12d
    je .Lcsi_repeat
    jmp .Lprotocol_csi_no
.Lcsi_repeat:
    movl term_csi(%rip), %ebx
    testl %ebx, %ebx
    jnz .Lcsi_repeat_loop
    incl %ebx
.Lcsi_repeat_loop:
    movl term_last_char(%rip), %edi
    call term_put_cp
    decl %ebx
    jnz .Lcsi_repeat_loop
    jmp .Lprotocol_csi_yes
.Lcsi_extra_tab_forward:
    xorl %edi, %edi
    movl $1, %esi
    call term_param
    movl %eax, %edi
    call term_tab_move
    jmp .Lprotocol_csi_yes
.Lcsi_extra_tab_backward:
    xorl %edi, %edi
    movl $1, %esi
    call term_param
    negl %eax
    movl %eax, %edi
    call term_tab_move
    jmp .Lprotocol_csi_yes
.Lcsi_tab_clear:
    movl term_csi(%rip), %eax
    testl %eax, %eax
    jnz .Lcsi_tab_clear_all
    movl term_cursor_x(%rip), %eax
    leaq term_tabs(%rip), %rdx
    movb $0, (%rdx,%rax)
    jmp .Lprotocol_csi_yes
.Lcsi_tab_clear_all:
    cmpl $3, %eax
    jne .Lprotocol_csi_yes
    leaq term_tabs(%rip), %rdi
    movl $64, %ecx
    xorl %eax, %eax
    rep stosq
    jmp .Lprotocol_csi_yes
.Lcsi_window_query:
    movl term_csi(%rip), %eax
    cmpl $18, %eax
    je .Lcsi_query_chars
    cmpl $14, %eax
    je .Lcsi_query_pixels
    cmpl $16, %eax
    jne .Lprotocol_csi_yes
    movl $6, %ebx
    movl term_cell_height(%rip), %r12d
    movl term_cell_width(%rip), %r13d
    jmp .Lcsi_query_size_send
.Lcsi_query_chars:
    movl $8, %ebx
    movl term_rows(%rip), %r12d
    movl term_cols(%rip), %r13d
    jmp .Lcsi_query_size_send
.Lcsi_query_pixels:
    movl $4, %ebx
    movl term_rows(%rip), %r12d
    imull term_cell_height(%rip), %r12d
    movl term_cols(%rip), %r13d
    imull term_cell_width(%rip), %r13d
.Lcsi_query_size_send:
    leaq term_protocol_response(%rip), %rdi
    movw $0x5b1b, (%rdi)
    addq $2, %rdi
    movl %ebx, %eax
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
    movl %r12d, %eax
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
    movl %r13d, %eax
    call term_decimal
    movb $'t', (%rdi)
    incq %rdi
    call term_protocol_reply
.Lprotocol_csi_yes:
    movl $1, %eax
    jmp .Lprotocol_csi_done
.Lprotocol_csi_no:
    xorl %eax, %eax
.Lprotocol_csi_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

# End pointer in rdi -> bounded reply buffer.
term_protocol_reply:
    movq %rdi, %rsi
    leaq term_protocol_response(%rip), %rdi
    subq %rdi, %rsi
    jmp term_reply

term_keyboard:
    pushq %rbx
    movl term_alt_active(%rip), %eax
    imull $40, %eax, %eax
    leaq term_keyboards(%rip), %rbx
    addq %rax, %rbx
    movl term_csi_private(%rip), %eax
    movl term_csi(%rip), %edx
    andl $31, %edx
    cmpl $1, %eax
    je .Lkeyboard_query
    cmpl $2, %eax
    je .Lkeyboard_push
    cmpl $3, %eax
    je .Lkeyboard_pop
    cmpl $4, %eax
    jne .Lkeyboard_done
    movl $1, %eax
    cmpl $0, term_csi_count(%rip)
    je .Lkeyboard_operation
    movl term_csi+4(%rip), %eax
    testl %eax, %eax
    jnz .Lkeyboard_operation
    incl %eax
.Lkeyboard_operation:
    cmpl $1, %eax
    je .Lkeyboard_replace
    cmpl $2, %eax
    je .Lkeyboard_or
    cmpl $3, %eax
    jne .Lkeyboard_done
    notl %edx
    andl %edx, (%rbx)
    jmp .Lkeyboard_publish
.Lkeyboard_or:
    orl %edx, (%rbx)
    jmp .Lkeyboard_publish
.Lkeyboard_replace:
    movl %edx, (%rbx)
    jmp .Lkeyboard_publish
.Lkeyboard_push:
    movl 4(%rbx), %eax
    cmpl $32, %eax
    jb .Lkeyboard_push_room
    leaq 8(%rbx), %rdi
    leaq 9(%rbx), %rsi
    movl $31, %ecx
    rep movsb
    movl $31, %eax
.Lkeyboard_push_room:
    movl (%rbx), %ecx
    movb %cl, 8(%rbx,%rax)
    incl %eax
    movl %eax, 4(%rbx)
    movl %edx, (%rbx)
    jmp .Lkeyboard_publish
.Lkeyboard_pop:
    movl term_csi(%rip), %eax
    testl %eax, %eax
    jnz .Lkeyboard_pop_count
    incl %eax
.Lkeyboard_pop_count:
    movl 4(%rbx), %ecx
    cmpl %ecx, %eax
    ja .Lkeyboard_pop_empty
    subl %eax, %ecx
    movl %ecx, 4(%rbx)
    movzbl 8(%rbx,%rcx), %eax
    movl %eax, (%rbx)
    jmp .Lkeyboard_publish
.Lkeyboard_pop_empty:
    movq $0, (%rbx)
.Lkeyboard_publish:
    movl (%rbx), %eax
    movl %eax, term_keyboard_flags(%rip)
    jmp .Lkeyboard_done
.Lkeyboard_query:
    leaq term_protocol_response(%rip), %rdi
    movl $0x003f5b1b, (%rdi)
    addq $3, %rdi
    movl (%rbx), %eax
    call term_decimal
    movb $'u', (%rdi)
    incq %rdi
    call term_protocol_reply
.Lkeyboard_done:
    popq %rbx
    ret

# DECRQM uses 0=unknown,1=set,2=reset. Unknown never asserts support.
term_query_mode:
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movl %edi, %ebx
    xorl %r12d, %r12d
    cmpl $1, term_csi_private(%rip)
    je .Lquery_private
    cmpl $4, %edi
    je .Lquery_insert
    cmpl $20, %edi
    jne .Lquery_format
    movl $TERM_MODE_NEWLINE, %eax
    jmp .Lquery_bit
.Lquery_insert:
    movl $TERM_MODE_INSERT, %eax
    jmp .Lquery_bit
.Lquery_private:
    cmpl $1, %edi
    je .Lquery_appcursor
    cmpl $6, %edi
    je .Lquery_origin
    cmpl $7, %edi
    je .Lquery_wrap
    cmpl $12, %edi
    je .Lquery_blink
    cmpl $25, %edi
    je .Lquery_visible
    cmpl $47, %edi
    je .Lquery_alt
    cmpl $1047, %edi
    je .Lquery_alt
    cmpl $1049, %edi
    je .Lquery_alt
    cmpl $80, %edi
    je .Lquery_sixel_display
    cmpl $1070, %edi
    je .Lquery_sixel_private
    cmpl $8452, %edi
    je .Lquery_sixel_right
    cmpl $1004, %edi
    je .Lquery_focus
    cmpl $1006, %edi
    je .Lquery_sgrmouse
    cmpl $2004, %edi
    je .Lquery_paste
    cmpl $2026, %edi
    je .Lquery_sync
    cmpl $9, %edi
    je .Lquery_mouse
    cmpl $1000, %edi
    je .Lquery_mouse
    cmpl $1002, %edi
    je .Lquery_mouse
    cmpl $1003, %edi
    jne .Lquery_format
.Lquery_mouse:
    xorl %eax, %eax
    cmpl term_mouse_tracking(%rip), %edi
    sete %al
    jmp .Lquery_boolean
.Lquery_appcursor: movl $TERM_MODE_APP_CURSOR, %eax; jmp .Lquery_bit
.Lquery_origin: movl $TERM_MODE_ORIGIN, %eax; jmp .Lquery_bit
.Lquery_wrap: movl $TERM_MODE_WRAP, %eax; jmp .Lquery_bit
.Lquery_sgrmouse: movl $TERM_MODE_MOUSE_SGR, %eax; jmp .Lquery_bit
.Lquery_paste: movl $TERM_MODE_BRACKET_PASTE, %eax
.Lquery_bit:
    testl %eax, term_modes(%rip)
    setne %al
    movzbl %al, %eax
    jmp .Lquery_boolean
.Lquery_blink:
    movl term_cursor_blink(%rip), %eax
    testl %eax, %eax
    js .Lquery_format
    jmp .Lquery_boolean
.Lquery_visible: movl term_cursor_visible(%rip), %eax; jmp .Lquery_boolean
.Lquery_alt: movl term_alt_active(%rip), %eax; jmp .Lquery_boolean
.Lquery_sixel_display: movl term_sixel_display(%rip), %eax; jmp .Lquery_boolean
.Lquery_sixel_private: movl term_sixel_private(%rip), %eax; jmp .Lquery_boolean
.Lquery_sixel_right: movl term_sixel_right(%rip), %eax; jmp .Lquery_boolean
.Lquery_focus: movl term_focus_events(%rip), %eax; jmp .Lquery_boolean
.Lquery_sync: movl term_sync_active(%rip), %eax
.Lquery_boolean:
    movl $2, %r12d
    subl %eax, %r12d
.Lquery_format:
    leaq term_protocol_response(%rip), %rdi
    movw $0x5b1b, (%rdi)
    addq $2, %rdi
    cmpl $1, term_csi_private(%rip)
    jne .Lquery_format_mode
    movb $'?', (%rdi)
    incq %rdi
.Lquery_format_mode:
    movl %ebx, %eax
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
    movl %r12d, %eax
    call term_decimal
    movw $0x7924, (%rdi)
    addq $2, %rdi
    call term_protocol_reply
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret

.section .note.GNU-stack,"",@progbits

.section .text
# Complete SGR parameter groups. Colon subparameters are consumed as one group,
# so underline styles and omitted color-space fields cannot become stray SGRs.
term_protocol_sgr:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    leaq term_csi(%rip), %r12
    leaq term_csi_sep(%rip), %r13
    movl term_csi_count(%rip), %r14d
    incl %r14d
    xorl %ebx, %ebx
.Lpsgr_loop:
    cmpl %r14d, %ebx
    jae .Lpsgr_done
    leal 1(%rbx), %r15d
.Lpsgr_group_end:
    cmpl %r14d, %r15d
    jae .Lpsgr_dispatch
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_dispatch
    incl %r15d
    jmp .Lpsgr_group_end
.Lpsgr_dispatch:
    movl (%r12,%rbx,4), %eax
    testl %eax, %eax
    je .Lpsgr_reset
    cmpl $1, %eax
    je .Lpsgr_bold
    cmpl $2, %eax
    je .Lpsgr_dim
    cmpl $3, %eax
    je .Lpsgr_italic
    cmpl $4, %eax
    je .Lpsgr_underline_style
    cmpl $21, %eax
    je .Lpsgr_underline
    cmpl $5, %eax
    je .Lpsgr_blink
    cmpl $6, %eax
    je .Lpsgr_rapid
    cmpl $7, %eax
    je .Lpsgr_inverse
    cmpl $8, %eax
    je .Lpsgr_hidden
    cmpl $9, %eax
    je .Lpsgr_strike
    cmpl $22, %eax
    je .Lpsgr_no_bold
    cmpl $23, %eax
    je .Lpsgr_no_italic
    cmpl $24, %eax
    je .Lpsgr_no_underline
    cmpl $25, %eax
    je .Lpsgr_no_blink
    cmpl $27, %eax
    je .Lpsgr_no_inverse
    cmpl $28, %eax
    je .Lpsgr_no_hidden
    cmpl $29, %eax
    je .Lpsgr_no_strike
    cmpl $39, %eax
    je .Lpsgr_default_fg
    cmpl $49, %eax
    je .Lpsgr_default_bg
    cmpl $59, %eax
    je .Lpsgr_default_ul
    cmpl $38, %eax
    je .Lpsgr_extended
    cmpl $48, %eax
    je .Lpsgr_extended
    cmpl $58, %eax
    je .Lpsgr_extended
    cmpl $30, %eax
    jb .Lpsgr_next
    cmpl $37, %eax
    jbe .Lpsgr_ansi_fg
    cmpl $40, %eax
    jb .Lpsgr_next
    cmpl $47, %eax
    jbe .Lpsgr_ansi_bg
    cmpl $90, %eax
    jb .Lpsgr_next
    cmpl $97, %eax
    jbe .Lpsgr_bright_fg
    cmpl $100, %eax
    jb .Lpsgr_next
    cmpl $107, %eax
    jbe .Lpsgr_bright_bg
    jmp .Lpsgr_next
.Lpsgr_reset:
    movl $0, term_attr(%rip)
    movq term_default_fg(%rip), %rax
    movq %rax, term_fg(%rip)
    movl $19, %edi
    call term_set_color_source
    movl $0, term_underline_color(%rip)
    movl $0, term_graphics_fg(%rip)
    movl $0, term_underline_raw(%rip)
    jmp .Lpsgr_next
.Lpsgr_bold: orl $TERM_ATTR_BOLD, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_dim: orl $TERM_ATTR_DIM, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_italic: orl $TERM_ATTR_ITALIC, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_underline_style:
    leal 1(%rbx), %eax
    cmpl %r15d, %eax
    jae .Lpsgr_underline
    cmpl $0, (%r12,%rax,4)
    je .Lpsgr_no_underline
.Lpsgr_underline: orl $TERM_ATTR_UNDERLINE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_blink:
    andl $~TERM_ATTR_RAPID_BLINK, term_attr(%rip)
    orl $TERM_ATTR_BLINK, term_attr(%rip)
    jmp .Lpsgr_next
.Lpsgr_rapid:
    andl $~TERM_ATTR_BLINK, term_attr(%rip)
    orl $TERM_ATTR_RAPID_BLINK, term_attr(%rip)
    jmp .Lpsgr_next
.Lpsgr_inverse: orl $TERM_ATTR_INVERSE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_hidden: orl $TERM_ATTR_INVISIBLE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_strike: orl $TERM_ATTR_STRIKE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_bold: andl $~(TERM_ATTR_BOLD|TERM_ATTR_DIM), term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_italic: andl $~TERM_ATTR_ITALIC, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_underline: andl $~TERM_ATTR_UNDERLINE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_blink: andl $~(TERM_ATTR_BLINK|TERM_ATTR_RAPID_BLINK), term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_inverse: andl $~TERM_ATTR_INVERSE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_hidden: andl $~TERM_ATTR_INVISIBLE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_no_strike: andl $~TERM_ATTR_STRIKE, term_attr(%rip); jmp .Lpsgr_next
.Lpsgr_default_fg:
    movl term_default_fg(%rip), %eax
    movl %eax, term_fg(%rip)
    movl $0, term_graphics_fg(%rip)
    movl $1, %edi
    call term_set_fg_source
    jmp .Lpsgr_next
.Lpsgr_default_bg:
    movl term_default_bg(%rip), %eax
    movl %eax, term_bg(%rip)
    movl $1, %edi
    call term_set_bg_source
    jmp .Lpsgr_next
.Lpsgr_default_ul:
    movl $0, term_underline_color(%rip)
    movl $0, term_underline_raw(%rip)
    jmp .Lpsgr_next
.Lpsgr_ansi_fg: leal -30(%rax), %edi; jmp .Lpsgr_fg_index
.Lpsgr_bright_fg: leal -82(%rax), %edi
.Lpsgr_fg_index:
    movl %edi, term_graphics_fg(%rip)
    call term_color
    movl %eax, term_fg(%rip)
    addl $2, %edi
    call term_set_fg_source
    jmp .Lpsgr_next
.Lpsgr_ansi_bg: leal -40(%rax), %edi; jmp .Lpsgr_bg_index
.Lpsgr_bright_bg: leal -92(%rax), %edi
.Lpsgr_bg_index:
    call term_color
    movl %eax, term_bg(%rip)
    addl $2, %edi
    call term_set_bg_source
    jmp .Lpsgr_next
.Lpsgr_extended:
    movl %eax, %ebp
    leal 1(%rbx), %edx
    cmpl %r15d, %edx
    jb .Lpsgr_color_colon
    # Semicolon form consumes parameter groups, not their subparameters.
    cmpl %r14d, %r15d
    jae .Lpsgr_next
    movl (%r12,%r15,4), %eax
    cmpl $5, %eax
    je .Lpsgr_sem_index
    cmpl $2, %eax
    jne .Lpsgr_next
    incl %r15d
.Lpsgr_skip_rgb_mode:
    cmpl %r14d, %r15d
    jae .Lpsgr_next
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_rgb_first
    incl %r15d
    jmp .Lpsgr_skip_rgb_mode
.Lpsgr_rgb_first:
    movl (%r12,%r15,4), %eax
    movl %eax, 0(%rsp)
    incl %r15d
.Lpsgr_skip_rgb_first:
    cmpl %r14d, %r15d
    jae .Lpsgr_next
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_rgb_second
    incl %r15d
    jmp .Lpsgr_skip_rgb_first
.Lpsgr_rgb_second:
    movl (%r12,%r15,4), %eax
    movl %eax, 4(%rsp)
    incl %r15d
.Lpsgr_skip_rgb_second:
    cmpl %r14d, %r15d
    jae .Lpsgr_next
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_rgb_third
    incl %r15d
    jmp .Lpsgr_skip_rgb_second
.Lpsgr_rgb_third:
    movl (%r12,%r15,4), %ecx
    incl %r15d
.Lpsgr_skip_rgb_third:
    cmpl %r14d, %r15d
    jae .Lpsgr_rgb_sem_values
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_rgb_sem_values
    incl %r15d
    jmp .Lpsgr_skip_rgb_third
.Lpsgr_rgb_sem_values:
    movl 0(%rsp), %eax
    movl 4(%rsp), %edx
    jmp .Lpsgr_rgb_validate
.Lpsgr_sem_index:
    incl %r15d
.Lpsgr_skip_index_mode:
    cmpl %r14d, %r15d
    jae .Lpsgr_next
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_index_value
    incl %r15d
    jmp .Lpsgr_skip_index_mode
.Lpsgr_index_value:
    movl (%r12,%r15,4), %edi
    incl %r15d
.Lpsgr_skip_index_value:
    cmpl %r14d, %r15d
    jae .Lpsgr_index_validate
    cmpb $':', (%r13,%r15)
    jne .Lpsgr_index_validate
    incl %r15d
    jmp .Lpsgr_skip_index_value
.Lpsgr_color_colon:
    movl (%r12,%rdx,4), %eax
    cmpl $5, %eax
    je .Lpsgr_colon_index
    cmpl $2, %eax
    jne .Lpsgr_next
    movl %r15d, %eax
    subl %ebx, %eax
    cmpl $5, %eax
    jb .Lpsgr_next
    leal 2(%rbx), %edx
    cmpl $6, %eax
    jb .Lpsgr_colon_rgb_values
    incl %edx
.Lpsgr_colon_rgb_values:
    movl (%r12,%rdx,4), %eax
    movl 8(%r12,%rdx,4), %ecx
    movl 4(%r12,%rdx,4), %edx
.Lpsgr_rgb_validate:
    cmpl $255, %eax
    ja .Lpsgr_next
    cmpl $255, %edx
    ja .Lpsgr_next
    cmpl $255, %ecx
    ja .Lpsgr_next
    shll $16, %eax
    shll $8, %edx
    orl %edx, %eax
    orl %ecx, %eax
    movl %eax, 0(%rsp)
    movl $0, 4(%rsp)
    jmp .Lpsgr_color_store
.Lpsgr_colon_index:
    leal 2(%rbx), %edx
    cmpl %r15d, %edx
    jae .Lpsgr_next
    movl (%r12,%rdx,4), %edi
.Lpsgr_index_validate:
    cmpl $255, %edi
    ja .Lpsgr_next
    movl %edi, 0(%rsp)
    leal 2(%rdi), %eax
    xorl %edx, %edx
    cmpl $16, %edi
    cmovael %edx, %eax
    movl %eax, 4(%rsp)
    call term_color
.Lpsgr_color_store:
    cmpl $38, %ebp
    je .Lpsgr_color_fg
    cmpl $48, %ebp
    je .Lpsgr_color_bg
    orl $0x1000000, %eax
    movl %eax, term_underline_color(%rip)
    movl 0(%rsp), %eax
    movl %eax, term_underline_raw(%rip)
    jmp .Lpsgr_next
.Lpsgr_color_fg:
    movl %eax, term_fg(%rip)
    movl 0(%rsp), %eax
    movl %eax, term_graphics_fg(%rip)
    movl 4(%rsp), %edi
    call term_set_fg_source
    jmp .Lpsgr_next
.Lpsgr_color_bg:
    movl %eax, term_bg(%rip)
    movl 4(%rsp), %edi
    call term_set_bg_source
.Lpsgr_next:
    movl %r15d, %ebx
    jmp .Lpsgr_loop
.Lpsgr_done:
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Decode one scalar in [rdi, rsi). Return eax scalar and edx byte count,
# or zero bytes for invalid or incomplete input.
.global term_utf8_checked
term_utf8_checked:
    cmpq %rsi, %rdi
    jae .Lchecked_invalid
    movzbl (%rdi), %eax
    movl $1, %r8d
    cmpl $0x80, %eax
    jb .Lchecked_scalar
    cmpl $0xc2, %eax
    jb .Lchecked_invalid
    cmpl $0xdf, %eax
    jbe .Lchecked_two
    cmpl $0xef, %eax
    jbe .Lchecked_three
    cmpl $0xf4, %eax
    ja .Lchecked_invalid
    andl $7, %eax
    movl $4, %r8d
    movl $0x10000, %r9d
    jmp .Lchecked_continuations
.Lchecked_two:
    andl $31, %eax
    movl $2, %r8d
    movl $0x80, %r9d
    jmp .Lchecked_continuations
.Lchecked_three:
    andl $15, %eax
    movl $3, %r8d
    movl $0x800, %r9d
.Lchecked_continuations:
    leaq (%rdi,%r8), %rdx
    cmpq %rsi, %rdx
    ja .Lchecked_invalid
    movl $1, %ecx
.Lchecked_cont_loop:
    movzbl (%rdi,%rcx), %edx
    movl %edx, %r10d
    andl $0xc0, %r10d
    cmpl $0x80, %r10d
    jne .Lchecked_invalid
    andl $63, %edx
    shll $6, %eax
    orl %edx, %eax
    incl %ecx
    cmpl %r8d, %ecx
    jb .Lchecked_cont_loop
    cmpl %r9d, %eax
    jb .Lchecked_invalid
    cmpl $0x10ffff, %eax
    ja .Lchecked_invalid
    cmpl $0xd800, %eax
    jb .Lchecked_scalar
    cmpl $0xdfff, %eax
    jbe .Lchecked_invalid
.Lchecked_scalar:
    movl %r8d, %edx
    ret
.Lchecked_invalid:
    xorl %edx, %edx
    ret

# Strict UTF-8 cleaning: source rdi/len rsi -> destination rdx/cap rcx.
# Whole scalars only; C0/C1 controls are omitted. Invalid input returns -1 and
# empties the destination. Capacity excludes the guaranteed NUL terminator.
.global term_clean_text
term_clean_text:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movq %rdi, %r12
    leaq (%rdi,%rsi), %r13
    movq %rdx, %rbx
    movq %rdx, %r14
    movq %rcx, %rbp
.Lclean_next:
    cmpq %r13, %r12
    jae .Lclean_done
    movzbl (%r12), %eax
    movl $1, %r8d
    cmpl $0x80, %eax
    jb .Lclean_scalar
    movq %r12, %rdi
    movq %r13, %rsi
    call term_utf8_checked
    testl %edx, %edx
    jz .Lclean_invalid
    movl %edx, %r8d
.Lclean_scalar:
    cmpl $0x20, %eax
    jb .Lclean_skip
    cmpl $0x7f, %eax
    jb .Lclean_copy
    cmpl $0x9f, %eax
    jbe .Lclean_skip
.Lclean_copy:
    movq %rbx, %rax
    subq %r14, %rax
    addq %r8, %rax
    cmpq %rbp, %rax
    ja .Lclean_done
    movq %rbx, %rdi
    movq %r12, %rsi
    movq %r8, %rcx
    rep movsb
    movq %rdi, %rbx
.Lclean_skip:
    addq %r8, %r12
    jmp .Lclean_next
.Lclean_invalid:
    movb $0, (%r14)
    movq $-1, %rax
    jmp .Lclean_return
.Lclean_done:
    movb $0, (%rbx)
    movq %rbx, %rax
    subq %r14, %rax
.Lclean_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

term_protocol_osc:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    leaq term_osc(%rip), %rbx
    movl term_osc_len(%rip), %eax
    leaq (%rbx,%rax), %r12
    xorl %r13d, %r13d
.Lposc_command:
    cmpq %r12, %rbx
    jae .Lposc_no
    movzbl (%rbx), %eax
    incq %rbx
    cmpl $';', %eax
    je .Lposc_dispatch
    subl $'0', %eax
    cmpl $9, %eax
    ja .Lposc_no
    imull $10, %r13d, %r13d
    addl %eax, %r13d
    cmpl $99999, %r13d
    ja .Lposc_no
    jmp .Lposc_command
.Lposc_dispatch:
    cmpl $7, %r13d
    je .Lposc_cwd
    cmpl $8, %r13d
    je .Lposc_link
    cmpl $4, %r13d
    je .Lposc_palette
    cmpl $10, %r13d
    je .Lposc_default_color
    cmpl $11, %r13d
    je .Lposc_default_color
    cmpl $133, %r13d
    je .Lposc_shell
    jmp .Lposc_no
.Lposc_cwd:
    movq %rbx, %rdi
    movq %r12, %rsi
    subq %rbx, %rsi
    leaq term_cwd(%rip), %rdx
    movl $2048, %ecx
    call term_clean_text
    jmp .Lposc_yes
.Lposc_link:
    movq %rbx, %rdi
    movq %r12, %rsi
    subq %rbx, %rsi
    call term_link_set
    jmp .Lposc_yes
.Lposc_shell:
    movq %rbx, %rdi
    movq %r12, %rsi
    subq %rbx, %rsi
    call term_shell_mark
    jmp .Lposc_yes
.Lposc_palette:
    cmpq %r12, %rbx
    jae .Lposc_yes
    xorl %r14d, %r14d
    xorl %r15d, %r15d
.Lposc_palette_index:
    cmpq %r12, %rbx
    jae .Lposc_yes
    movzbl (%rbx), %eax
    incq %rbx
    cmpl $';', %eax
    je .Lposc_palette_value
    subl $'0', %eax
    cmpl $9, %eax
    ja .Lposc_palette_bad
    imull $10, %r14d, %r14d
    addl %eax, %r14d
    cmpl $255, %r14d
    ja .Lposc_palette_bad
    orl $1, %r15d
    jmp .Lposc_palette_index
.Lposc_palette_bad:
    orl $2, %r15d
    jmp .Lposc_palette_index
.Lposc_palette_value:
    movq %rbx, %rax
.Lposc_palette_end:
    cmpq %r12, %rbx
    jae .Lposc_palette_check
    cmpb $';', (%rbx)
    je .Lposc_palette_check
    incq %rbx
    jmp .Lposc_palette_end
.Lposc_palette_check:
    leaq 1(%rax), %rdx
    cmpq %rbx, %rdx
    jne .Lposc_palette_next
    cmpb $'?', (%rax)
    jne .Lposc_palette_next
    cmpl $1, %r15d
    jne .Lposc_palette_next
    movl %r14d, %edi
    call term_color
    movl %eax, %edx
    movl $4, %edi
    movl %r14d, %esi
    call term_reply_color
.Lposc_palette_next:
    incq %rbx
    jmp .Lposc_palette
.Lposc_default_color:
    cmpq %r12, %rbx
    jae .Lposc_yes
    movq %rbx, %rax
.Lposc_default_end:
    cmpq %r12, %rbx
    jae .Lposc_default_check
    cmpb $';', (%rbx)
    je .Lposc_default_check
    incq %rbx
    jmp .Lposc_default_end
.Lposc_default_check:
    leaq 1(%rax), %rdx
    cmpq %rbx, %rdx
    jne .Lposc_default_next
    cmpb $'?', (%rax)
    jne .Lposc_default_next
    movl term_default_fg(%rip), %edx
    cmpl $10, %r13d
    je .Lposc_default_send
    movl term_default_bg(%rip), %edx
.Lposc_default_send:
    movl %r13d, %edi
    movl $-1, %esi
    call term_reply_color
.Lposc_default_next:
    incq %rbx
    incl %r13d
    cmpl $11, %r13d
    jbe .Lposc_default_color
.Lposc_yes:
    movl $1, %eax
    jmp .Lposc_done
.Lposc_no:
    xorl %eax, %eax
.Lposc_done:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

# OSC color reply: command edi,index esi(-1 absent),RGB edx.
term_reply_color:
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movl %edx, %ebx
    movl %esi, %r12d
    movl %edi, %eax
    leaq term_protocol_response(%rip), %rdi
    movw $0x5d1b, (%rdi)
    addq $2, %rdi
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
    testl %r12d, %r12d
    js .Lcolor_reply_rgb
    movl %r12d, %eax
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
.Lcolor_reply_rgb:
    movl $0x3a626772, (%rdi)
    addq $4, %rdi
    movl %ebx, %eax
    shrl $16, %eax
    call term_hex_component
    movb $'/', (%rdi)
    incq %rdi
    movl %ebx, %eax
    shrl $8, %eax
    call term_hex_component
    movb $'/', (%rdi)
    incq %rdi
    movl %ebx, %eax
    call term_hex_component
    cmpl $0, term_osc_bell(%rip)
    je .Lcolor_reply_st
    movb $7, (%rdi)
    incq %rdi
    jmp .Lcolor_reply_send
.Lcolor_reply_st:
    movw $0x5c1b, (%rdi)
    addq $2, %rdi
.Lcolor_reply_send:
    call term_protocol_reply
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret
term_hex_component:
    leaq term_hex_digits(%rip), %rcx
    movl %eax, %edx
    shrl $4, %eax
    andl $15, %eax
    andl $15, %edx
    movzbl (%rcx,%rax), %eax
    movzbl (%rcx,%rdx), %edx
    movb %al, 0(%rdi)
    movb %dl, 1(%rdi)
    movb %al, 2(%rdi)
    movb %dl, 3(%rdi)
    addq $4, %rdi
    ret

term_link_uri:
    testl %edi, %edi
    jz .Llink_uri_none
    cmpl term_link_count(%rip), %edi
    ja .Llink_uri_none
    leal -1(%rdi), %eax
    imulq $2320, %rax, %rax
    addq term_links(%rip), %rax
    addq $264, %rax
    ret
.Llink_uri_none:
    xorl %eax, %eax
    ret

term_link_set:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    movq %rdi, %rbx
    leaq (%rdi,%rsi), %r12
    movq %rdi, %r13
.Llink_find_separator:
    cmpq %r12, %r13
    jae .Llink_done
    cmpb $';', (%r13)
    je .Llink_parameters
    incq %r13
    jmp .Llink_find_separator
.Llink_parameters:
    leaq 1(%r13), %r14
    cmpq %r12, %r14
    jae .Llink_clear
    movq %r12, %r15
    subq %r14, %r15
    cmpq $2048, %r15
    ja .Llink_clear
    movq %rbx, %rdi
    movq %r13, %rsi
    subq %rbx, %rsi
    leaq term_clean_buffer(%rip), %rdx
    movl $256, %ecx
    call term_clean_text
    testq %rax, %rax
    js .Llink_clear
    movl %eax, %ebp
    movq %r14, %rdi
    movq %r15, %rsi
    leaq term_clean_buffer+264(%rip), %rdx
    movl $2048, %ecx
    call term_clean_text
    cmpq %r15, %rax
    jne .Llink_clear
    cmpq $0, term_links(%rip)
    jne .Llink_find
    xorl %edi, %edi
    movl $(2320*1024), %esi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Llink_clear
    movq %rax, term_links(%rip)
.Llink_find:
    xorl %r13d, %r13d
    movq term_links(%rip), %rbx
.Llink_find_loop:
    cmpl term_link_count(%rip), %r13d
    jae .Llink_append
    movzwl (%rbx), %eax
    cmpl %ebp, %eax
    jne .Llink_find_next
    movzwl 2(%rbx), %eax
    cmpl %r15d, %eax
    jne .Llink_find_next
    leaq 4(%rbx), %rdi
    leaq term_clean_buffer(%rip), %rsi
    movl %ebp, %ecx
    repe cmpsb
    jne .Llink_find_next
    leaq 264(%rbx), %rdi
    leaq term_clean_buffer+264(%rip), %rsi
    movl %r15d, %ecx
    repe cmpsb
    je .Llink_found
.Llink_find_next:
    incl %r13d
    addq $2320, %rbx
    jmp .Llink_find_loop
.Llink_append:
    cmpl $1024, %r13d
    jae .Llink_clear
    movw %bp, (%rbx)
    movw %r15w, 2(%rbx)
    leaq 4(%rbx), %rdi
    leaq term_clean_buffer(%rip), %rsi
    leal 1(%rbp), %ecx
    rep movsb
    leaq 264(%rbx), %rdi
    leaq term_clean_buffer+264(%rip), %rsi
    leal 1(%r15), %ecx
    rep movsb
    incl term_link_count(%rip)
.Llink_found:
    incl %r13d
    movl %r13d, term_active_link(%rip)
    jmp .Llink_done
.Llink_clear:
    movl $0, term_active_link(%rip)
.Llink_done:
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

.section .rodata
term_hex_digits: .ascii "0123456789abcdef"
term_cap_tn: .ascii "787465726d2d323536636f6c6f72"
term_cap_co: .ascii "323536"

.section .text
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
term_string_begin:
    movl %edi, term_string_kind(%rip)
    movl $0, term_string_len(%rip)
    movl $0, term_string_total(%rip)
    movl $0, term_string_query(%rip)
    movl $0, term_string_query_overflow(%rip)
    movq term_graphics_begin@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lstring_begin_done
    jmp *%rax
.Lstring_begin_done:
    ret

term_string_byte:
    movl term_string_total(%rip), %eax
    cmpl $2, term_string_kind(%rip)
    jne .Lstring_stage
    testl %eax, %eax
    jz .Lstring_query_first
    cmpl $1, %eax
    je .Lstring_query_second
    cmpl $2, term_string_query(%rip)
    jne .Lstring_stage
    leal -2(%rax), %edx
    cmpl $512, %edx
    jae .Lstring_query_full
    leaq term_string_query_buffer(%rip), %rcx
    movb %dil, (%rcx,%rdx)
    jmp .Lstring_stage
.Lstring_query_first:
    cmpl $'+', %edi
    jne .Lstring_stage
    movl $1, term_string_query(%rip)
    jmp .Lstring_stage
.Lstring_query_second:
    cmpl $1, term_string_query(%rip)
    jne .Lstring_stage
    cmpl $'q', %edi
    jne .Lstring_query_abort
    movl $2, term_string_query(%rip)
    jmp .Lstring_stage
.Lstring_query_abort:
    movl $0, term_string_query(%rip)
    jmp .Lstring_stage
.Lstring_query_full:
    movl $1, term_string_query_overflow(%rip)
.Lstring_stage:
    cmpl $0x7fffffff, %eax
    jae .Lstring_total_capped
    incl %eax
    movl %eax, term_string_total(%rip)
.Lstring_total_capped:
    movl term_string_len(%rip), %eax
    leaq term_string_buffer(%rip), %rdx
    movb %dil, (%rdx,%rax)
    incl %eax
    movl %eax, term_string_len(%rip)
    cmpl $4096, %eax
    jne .Lstring_byte_done
    jmp term_string_flush
.Lstring_byte_done:
    ret
term_string_flush:
    movl term_string_len(%rip), %esi
    testl %esi, %esi
    jz .Lstring_flush_done
    movl $0, term_string_len(%rip)
    movq term_graphics_data@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lstring_flush_done
    leaq term_string_buffer(%rip), %rdi
    jmp *%rax
.Lstring_flush_done:
    ret

term_string_end:
    pushq %rbx
    movl %edi, %ebx
    testl %ebx, %ebx
    jnz .Lstring_end_cancel_buffer
    call term_string_flush
    jmp .Lstring_end_callback
.Lstring_end_cancel_buffer:
    movl $0, term_string_len(%rip)
.Lstring_end_callback:
    movq term_graphics_end@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lstring_end_query
    movl %ebx, %edi
    call *%rax
.Lstring_end_query:
    testl %ebx, %ebx
    jnz .Lstring_end_done
    cmpl $2, term_string_query(%rip)
    jne .Lstring_end_done
    cmpl $0, term_string_query_overflow(%rip)
    jne .Lstring_end_done
    call term_xtgettcap
.Lstring_end_done:
    movl $0, term_string_kind(%rip)
    movl $0, term_string_query(%rip)
    popq %rbx
    ret

term_xtgettcap:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    leaq term_string_query_buffer(%rip), %rbx
    movl term_string_total(%rip), %eax
    subl $2, %eax
    leaq (%rbx,%rax), %r12
.Lcap_next:
    cmpq %r12, %rbx
    jae .Lcap_done
    movq %rbx, %r13
    xorl %ebp, %ebp
.Lcap_name_loop:
    cmpq %r12, %rbx
    jae .Lcap_name_end
    movzbl (%rbx), %eax
    cmpl $';', %eax
    je .Lcap_name_end
    incq %rbx
    cmpl $'0', %eax
    jb .Lcap_bad_hex
    cmpl $'9', %eax
    jbe .Lcap_name_loop
    orl $32, %eax
    cmpl $'a', %eax
    jb .Lcap_bad_hex
    cmpl $'f', %eax
    jbe .Lcap_name_loop
.Lcap_bad_hex:
    movl $1, %ebp
    jmp .Lcap_name_loop
.Lcap_name_end:
    movq %rbx, %r14
    subq %r13, %r14
    testq $1, %r14
    jnz .Lcap_skip
    testl %ebp, %ebp
    jnz .Lcap_skip
    xorl %r15d, %r15d
    xorl %ebp, %ebp
    cmpq $4, %r14
    jne .Lcap_format
    movl (%r13), %eax
    orl $0x20200000, %eax
    cmpl $0x65343435, %eax
    je .Lcap_name_tn
    cmpl $0x66363334, %eax
    je .Lcap_name_co
    cmpl $0x33363435, %eax
    je .Lcap_name_tc
    jmp .Lcap_format
.Lcap_name_tn:
    leaq term_cap_tn(%rip), %r15
    movl $28, %ebp
    jmp .Lcap_format
.Lcap_name_co:
    leaq term_cap_co(%rip), %r15
    movl $6, %ebp
    jmp .Lcap_format
.Lcap_name_tc:
    leaq term_cap_co(%rip), %r15
.Lcap_format:
    leaq term_protocol_response(%rip), %rdi
    movl $0x2b30501b, (%rdi)
    movb $'r', 4(%rdi)
    testq %r15, %r15
    jz .Lcap_prefix_ready
    movb $'1', 2(%rdi)
.Lcap_prefix_ready:
    addq $5, %rdi
    movq %r13, %rsi
    movq %r14, %rcx
    rep movsb
    testq %r15, %r15
    jz .Lcap_end
    movb $'=', (%rdi)
    incq %rdi
    movq %r15, %rsi
    movl %ebp, %ecx
    rep movsb
.Lcap_end:
    movw $0x5c1b, (%rdi)
    addq $2, %rdi
    call term_protocol_reply
.Lcap_skip:
    incq %rbx
    jmp .Lcap_next
.Lcap_done:
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Chronological shell record accessor; IDs are never inferred from output.
.popsection # remaining optional function placement
term_shell_record:
    cmpl term_shell_count(%rip), %edi
    jae .Lshell_record_none
    addl term_shell_first(%rip), %edi
    andl $127, %edi
    imull $96, %edi, %eax
    leaq term_shell_records(%rip), %rdx
    addq %rdx, %rax
    ret
.Lshell_record_none:
    xorl %eax, %eax
    ret

term_shell_mark:
    cmpl $0, term_alt_active(%rip)
    jne .Lshell_mark_return
    testq %rsi, %rsi
    jz .Lshell_mark_return
    cmpq $1, %rsi
    je .Lshell_mark_valid
    cmpb $';', 1(%rdi)
    jne .Lshell_mark_return
.Lshell_mark_valid:
    # A valid OSC133 event may update an existing imported record as well as
    # create one. No per-cell bookkeeping is needed for this whole-table flag.
    movl $1, term_shell_records_dirty(%rip)
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movzbl (%rdi), %r12d
    movq %rdi, %r14
    movq %rsi, %r15
    movl term_shell_count(%rip), %edi
    testl %edi, %edi
    jz .Lshell_no_current
    decl %edi
    call term_shell_record
    movq %rax, %rbx
    jmp .Lshell_dispatch
.Lshell_no_current:
    xorl %ebx, %ebx
.Lshell_dispatch:
    cmpl $'A', %r12d
    je .Lshell_prompt
    cmpl $'B', %r12d
    je .Lshell_input
    cmpl $'C', %r12d
    je .Lshell_output
    cmpl $'D', %r12d
    je .Lshell_end
    jmp .Lshell_mark_done
.Lshell_prompt:
    # OSC133 A;k=s is a secondary prompt and does not start another command.
    movl $2, %ecx
.Lshell_prompt_options:
    leaq 3(%rcx), %rax
    cmpq %r15, %rax
    ja .Lshell_prompt_primary
    cmpw $0x3d6b, (%r14,%rcx)
    jne .Lshell_prompt_skip_option
    cmpb $'s', 2(%r14,%rcx)
    jne .Lshell_prompt_skip_option
    cmpq %r15, %rax
    je .Lshell_mark_done
    cmpb $';', (%r14,%rax)
    je .Lshell_mark_done
.Lshell_prompt_skip_option:
    cmpq %r15, %rcx
    jae .Lshell_prompt_primary
    movb (%r14,%rcx), %al
    incq %rcx
    cmpb $';', %al
    jne .Lshell_prompt_skip_option
    jmp .Lshell_prompt_options
.Lshell_prompt_primary:
    movl term_shell_phase(%rip), %eax
    cmpl $3, %eax
    jne .Lshell_prompt_reuse
    leaq 56(%rbx), %rdi
    call term_shell_position
    movl $0, term_shell_phase(%rip)
    jmp .Lshell_begin
.Lshell_prompt_reuse:
    testq %rbx, %rbx
    jz .Lshell_begin
    cmpl $1, %eax
    je .Lshell_repaint
    cmpl $2, %eax
    jne .Lshell_begin
.Lshell_repaint:
    movl $0, 36(%rbx)
    movl $1, 80(%rbx)
    leaq 8(%rbx), %rdi
    call term_shell_position
    movl $1, term_shell_phase(%rip)
    jmp .Lshell_mark_done
.Lshell_begin:
    call term_shell_begin_record
    jmp .Lshell_mark_done
.Lshell_input:
    movl term_shell_phase(%rip), %eax
    cmpl $1, %eax
    je .Lshell_input_store
    cmpl $2, %eax
    jne .Lshell_mark_done
.Lshell_input_store:
    leaq 24(%rbx), %rdi
    call term_shell_position
    movl $2, term_shell_phase(%rip)
    jmp .Lshell_mark_done
.Lshell_output:
    cmpl $3, term_shell_phase(%rip)
    je .Lshell_mark_done
    cmpl $0, term_shell_phase(%rip)
    jne .Lshell_output_store
    call term_shell_begin_record
.Lshell_output_store:
    leaq 40(%rbx), %rdi
    call term_shell_position
    movl $3, term_shell_phase(%rip)
    jmp .Lshell_mark_done
.Lshell_end:
    cmpl $3, term_shell_phase(%rip)
    jne .Lshell_mark_done
    xorl %r13d, %r13d
    cmpq $2, %r15
    jbe .Lshell_end_position
    movl $2, %ecx
    xorl %eax, %eax
.Lshell_status_loop:
    cmpq %r15, %rcx
    jae .Lshell_status_valid
    movzbl (%r14,%rcx), %edx
    cmpl $';', %edx
    je .Lshell_status_valid
    subl $'0', %edx
    cmpl $9, %edx
    ja .Lshell_mark_done
    imulq $10, %rax, %rax
    addq %rdx, %rax
    movl $0xffffffff, %edx
    cmpq %rdx, %rax
    ja .Lshell_mark_done
    incq %rcx
    jmp .Lshell_status_loop
.Lshell_status_valid:
    cmpq $2, %rcx
    je .Lshell_end_position
    movl %eax, 72(%rbx)
    movl $1, %r13d
.Lshell_end_position:
    movl %r13d, 76(%rbx)
    leaq 56(%rbx), %rdi
    call term_shell_position
    movl $0, term_shell_phase(%rip)
.Lshell_mark_done:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
.Lshell_mark_return:
    ret

# Internal begin: return new record in rbx for the caller.
term_shell_begin_record:
    movl term_shell_count(%rip), %eax
    cmpl $128, %eax
    jb .Lshell_begin_append
    movl term_shell_first(%rip), %eax
    leal 1(%rax), %edx
    andl $127, %edx
    movl %edx, term_shell_first(%rip)
    jmp .Lshell_begin_slot
.Lshell_begin_append:
    incl term_shell_count(%rip)
    addl term_shell_first(%rip), %eax
    andl $127, %eax
.Lshell_begin_slot:
    imull $96, %eax, %eax
    leaq term_shell_records(%rip), %rbx
    addq %rax, %rbx
    movq %rbx, %rdi
    movl $12, %ecx
    xorl %eax, %eax
    rep stosq
    movq term_shell_next_id(%rip), %rax
    cmpq $-1, %rax
    je .Lshell_begin_id
    incq %rax
    movq %rax, term_shell_next_id(%rip)
.Lshell_begin_id:
    movq %rax, (%rbx)
    movl $1, 80(%rbx)
    movl $1, term_shell_phase(%rip)
    leaq 8(%rbx), %rdi
    jmp term_shell_position
term_shell_position:
    movq term_primary_line(%rip), %rax
    movl term_cursor_y(%rip), %edx
    addq %rdx, %rax
    movq %rax, (%rdi)
    movl term_cursor_x(%rip), %eax
    addl term_wrap(%rip), %eax
    movl %eax, 8(%rdi)
    movl $1, 12(%rdi)
    ret

# Successful image placement cursor movement. cols/rows are occupied cell counts;
# kind0 Kitty,kind1 Sixel. Decoder bounds geometry; this path is independently
# capped at65536 rows to bound work even if called by a malformed host request.
.global term_image_advance
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
term_image_advance:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movl %esi, %ebx
    cmpl $65536, %ebx
    jbe .Limage_rows_bounded
    movl $65536, %ebx
.Limage_rows_bounded:
    movl term_cursor_x(%rip), %eax
    addq %rdi, %rax
    movl term_cols(%rip), %r12d
    decl %r12d
    cmpq %r12, %rax
    cmovbq %rax, %r12
    testl %edx, %edx
    jnz .Limage_sixel
    cmpl term_rows(%rip), %ebx
    jbe .Limage_kitty_loop
    movl term_rows(%rip), %ebx
.Limage_kitty_loop:
    testl %ebx, %ebx
    jz .Limage_store_right
    call term_lf
    decl %ebx
    jmp .Limage_kitty_loop
.Limage_sixel:
    testl %ebx, %ebx
    jz .Limage_advance_done
    cmpl $0, term_sixel_display(%rip)
    jne .Limage_advance_done
    subl term_sixel_right(%rip), %ebx
    movl term_cursor_y(%rip), %r13d
    addl %ebx, %r13d
    movl term_cursor_y(%rip), %eax
    cmpl term_bottom(%rip), %eax
    ja .Limage_sixel_below
    movl %r13d, %ebx
    subl term_bottom(%rip), %ebx
    jns .Limage_sixel_overflow
    xorl %ebx, %ebx
.Limage_sixel_overflow:
    movl term_bottom(%rip), %r14d
    subl term_top(%rip), %r14d
    incl %r14d
    cmpl term_rows(%rip), %r14d
    je .Limage_sixel_scroll
    cmpl %r14d, %ebx
    cmoval %r14d, %ebx
.Limage_sixel_scroll:
    testl %ebx, %ebx
    jz .Limage_sixel_position
    call term_scroll_up_history
    decl %ebx
    jmp .Limage_sixel_scroll
.Limage_sixel_position:
    cmpl term_bottom(%rip), %r13d
    jbe .Limage_sixel_y
    movl term_bottom(%rip), %r13d
    jmp .Limage_sixel_y
.Limage_sixel_below:
    movl term_rows(%rip), %eax
    decl %eax
    cmpl %eax, %r13d
    cmoval %eax, %r13d
.Limage_sixel_y:
    movl %r13d, term_cursor_y(%rip)
    cmpl $0, term_sixel_right(%rip)
    jne .Limage_store_right
    xorl %r12d, %r12d
.Limage_store_right:
    movl %r12d, term_cursor_x(%rip)
    movl $0, term_wrap(%rip)
    movl $0, term_grapheme_valid(%rip)
.Limage_advance_done:
    call term_mark_all
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret
.popsection # remaining optional function placement
