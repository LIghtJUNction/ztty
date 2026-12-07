.section .text
frontend_ui_paint:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    cmpl $0,frontend_ui_mode(%rip)
    je .Lup_status
    cmpl $4,frontend_ui_mode(%rip)
    jne .Lup_panel_layout
    call .Lum_layout
    test %eax,%eax
    jz .Lup_done
    jmp .Lup_panel_border
.Lup_panel_layout:
    mov R_WIDTH(%rbx),%eax
    sub $32,%eax
    cmp $96,%eax
    jl .Lup_done
    mov $680,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    mov %eax,.Lu_panel_w(%rip)
    mov R_WIDTH(%rbx),%edx
    sub %eax,%edx
    shr $1,%edx
    mov %edx,.Lu_panel_x(%rip)
    movl $16,.Lu_panel_y(%rip)
    mov frontend_cell_height(%rip),%eax
    add $14,%eax
    mov %eax,.Lu_line_h(%rip)
    mov R_HEIGHT(%rbx),%eax
    sub $32,%eax
    mov frontend_cell_height(%rip),%edx
    imul $3,%edx
    add $68,%edx
    cmp %edx,%eax
    jl .Lup_done
    cmpl $1,frontend_ui_mode(%rip)
    jne 1f
    mov %edx,.Lu_panel_h(%rip)
    movl $0,.Lu_visible_items(%rip)
    jmp 3f
1:  sub %edx,%eax
    xor %edx,%edx
    divl .Lu_line_h(%rip)
    mov $10,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    cmp .Lu_item_count(%rip),%eax
    cmova .Lu_item_count(%rip),%eax
    mov %eax,.Lu_visible_items(%rip)
    imul .Lu_line_h(%rip),%eax
    mov frontend_cell_height(%rip),%edx
    imul $3,%edx
    add $68,%edx
    add %edx,%eax
    mov %eax,.Lu_panel_h(%rip)
    mov .Lu_selected(%rip),%eax
    cmp .Lu_first(%rip),%eax
    jae 2f
    mov %eax,.Lu_first(%rip)
2:  mov .Lu_first(%rip),%edx
    add .Lu_visible_items(%rip),%edx
    cmp %edx,%eax
    jb 3f
    inc %eax
    sub .Lu_visible_items(%rip),%eax
    mov %eax,.Lu_first(%rip)
3:
.Lup_panel_border:
    mov %rbx,%rdi
    mov .Lu_panel_x(%rip),%esi
    mov .Lu_panel_y(%rip),%edx
    mov .Lu_panel_w(%rip),%ecx
    mov .Lu_panel_h(%rip),%r8d
    mov $ZTTY_THEME_BORDER,%r9d
    cmpl $4,frontend_ui_mode(%rip)
    jne .Lup_square_border
    mov $U_MENU_BORDER,%r9d
    call .Lum_round_rect
    jmp .Lup_surface
.Lup_square_border:
    call frontend_draw_rect
.Lup_surface:
    # A subsurface clips every label/preedit glyph to the panel, including
    # proportional fallbacks and negative glyph bearings.
    lea .Lu_panel_surface(%rip),%rdi
    mov %rbx,%rsi
    mov $5,%ecx
    rep movsq
    mov R_STRIDE(%rbx),%eax
    imul .Lu_panel_y(%rip),%eax
    mov .Lu_panel_x(%rip),%edx
    lea (%rax,%rdx,4),%rax
    add R_PIXELS(%rbx),%rax
    mov %rax,.Lu_panel_surface+R_PIXELS(%rip)
    mov .Lu_panel_w(%rip),%eax
    mov %eax,.Lu_panel_surface+R_WIDTH(%rip)
    mov .Lu_panel_h(%rip),%eax
    mov %eax,.Lu_panel_surface+R_HEIGHT(%rip)
    lea .Lu_panel_surface(%rip),%rdi
    mov $1,%esi
    mov $1,%edx
    mov .Lu_panel_w(%rip),%ecx
    sub $2,%ecx
    mov .Lu_panel_h(%rip),%r8d
    sub $2,%r8d
    mov $ZTTY_THEME_PANEL,%r9d
    cmpl $4,frontend_ui_mode(%rip)
    jne .Lup_square_body
    mov $U_MENU_BG,%r9d
    call .Lum_round_rect
    mov .Lum_row_pad(%rip),%r12d
    add $6,%r12d
    jmp .Lup_items
.Lup_square_body:
    call frontend_draw_rect
    lea .Lup_palette_title(%rip),%rcx
    cmpl $1,frontend_ui_mode(%rip)
    jne 31f
    lea .Lup_search_title(%rip),%rcx
31: cmpl $3,frontend_ui_mode(%rip)
    jne 32f
    lea .Lup_sessions_title(%rip),%rcx
32: mov %rcx,%rdi
    call str_len
    mov %eax,%r8d
    mov %rcx,%rsi
    # str_len preserves rdi, not rcx by contract; choose the title once more.
    lea .Lup_palette_title(%rip),%rcx
    cmpl $1,frontend_ui_mode(%rip)
    jne 34f
    lea .Lup_search_title(%rip),%rcx
34: cmpl $3,frontend_ui_mode(%rip)
    jne 35f
    lea .Lup_sessions_title(%rip),%rcx
35: lea .Lu_panel_surface(%rip),%rdi
    mov $16,%esi
    mov $14,%edx
    mov frontend_foreground(%rip),%r9d
    call frontend_draw_text
    lea .Lu_panel_surface(%rip),%rdi
    mov $12,%esi
    mov frontend_cell_height(%rip),%edx
    add $26,%edx
    mov .Lu_panel_w(%rip),%ecx
    sub $24,%ecx
    mov frontend_cell_height(%rip),%r8d
    add $16,%r8d
    mov $ZTTY_THEME_INPUT,%r9d
    call frontend_draw_rect
    lea .Lu_panel_surface(%rip),%rdi
    mov $20,%esi
    mov frontend_cell_height(%rip),%edx
    add $34,%edx
    lea .Lu_query(%rip),%rcx
    mov .Lu_query_len(%rip),%r8d
    mov frontend_foreground(%rip),%r9d
    call frontend_draw_text
    # The UI input method owns its own preedit; it never reaches the PTY.
    cmpl $0,frontend_preedit_len(%rip)
    je 4f
    lea .Lu_query(%rip),%rdi
    mov .Lu_query_len(%rip),%esi
    call frontend_measure_text
    mov %eax,%esi
    add $20,%esi
    lea .Lu_panel_surface(%rip),%rdi
    mov frontend_cell_height(%rip),%edx
    add $34,%edx
    lea frontend_preedit(%rip),%rcx
    mov frontend_preedit_len(%rip),%r8d
    mov $ZTTY_THEME_ACCENT,%r9d
    call frontend_draw_text
4:  mov frontend_cell_height(%rip),%eax
    add %eax,%eax
    add $56,%eax
    mov %eax,%r12d
    add .Lu_panel_y(%rip),%eax
    mov %eax,.Lu_list_y(%rip)
    cmpl $1,frontend_ui_mode(%rip)
    je .Lup_search_info
.Lup_items:
    xor %r13d,%r13d
5:  cmp .Lu_visible_items(%rip),%r13d
    jae 7f
    mov .Lu_first(%rip),%r14d
    add %r13d,%r14d
    cmp .Lu_item_count(%rip),%r14d
    jae 7f
    cmp .Lu_selected(%rip),%r14d
    jne 6f
    cmpl $4,frontend_ui_mode(%rip)
    jne .Lup_palette_selection
    lea .Lu_panel_surface(%rip),%rdi
    mov $6,%esi
    mov %r12d,%edx
    sub .Lum_row_pad(%rip),%edx
    inc %edx
    mov .Lu_panel_w(%rip),%ecx
    sub $12,%ecx
    mov .Lu_line_h(%rip),%r8d
    sub $2,%r8d
    mov $U_MENU_HOVER,%r9d
    call .Lum_round_rect
    jmp 6f
.Lup_palette_selection:
    lea .Lu_panel_surface(%rip),%rdi
    mov $12,%esi
    mov %r12d,%edx
    sub $6,%edx
    mov .Lu_panel_w(%rip),%ecx
    sub $24,%ecx
    mov .Lu_line_h(%rip),%r8d
    mov $ZTTY_THEME_HOVER,%r9d
    call frontend_draw_rect
6:  imul $U_ITEM,%r14,%rax
    lea .Lu_items(%rip),%r15
    add %rax,%r15
    cmpl $4,frontend_ui_mode(%rip)
    jne .Lup_palette_item
    lea .Lu_panel_surface(%rip),%rdi
    mov %r12d,%esi
    mov %r15,%rdx
    call .Lum_draw_item
    jmp .Lup_next_item
.Lup_palette_item:
    lea .Lu_panel_surface(%rip),%rdi
    mov $20,%esi
    mov %r12d,%edx
    lea 16(%r15),%rcx
    mov 208(%r15),%r8d
    mov frontend_foreground(%rip),%r9d
    call frontend_draw_text
.Lup_next_item:
    add .Lu_line_h(%rip),%r12d
    inc %r13d
    jmp 5b
7:  cmpl $4,frontend_ui_mode(%rip)
    je .Lup_status
    lea .Lup_palette_hint(%rip),%rcx
    mov $(.Lup_palette_hint_end-.Lup_palette_hint),%r8d
    jmp 8f
.Lup_search_info:
    lea .Lup_info(%rip),%rdi
    mov frontend_search_ordinal(%rip),%rax
    cmpq $0,frontend_search_count(%rip)
    je 71f
    inc %rax
71: call .Lup_decimal
    movb $47,(%rdi)
    inc %rdi
    mov frontend_search_count(%rip),%rax
    call .Lup_decimal
    lea .Lup_search_hint(%rip),%rsi
    mov $(.Lup_search_hint_end-.Lup_search_hint),%ecx
    rep movsb
    lea .Lup_info(%rip),%rcx
    mov %rdi,%r8
    sub %rcx,%r8
8:  lea .Lu_panel_surface(%rip),%rdi
    mov $16,%esi
    mov .Lu_panel_h(%rip),%edx
    sub frontend_cell_height(%rip),%edx
    sub $14,%edx
    mov $ZTTY_THEME_MUTED,%r9d
    call frontend_draw_text
.Lup_status:
    cmpl $0,.Lu_status_len(%rip)
    je .Lup_done
    mov R_HEIGHT(%rbx),%edx
    sub frontend_cell_height(%rip),%edx
    sub $24,%edx
    mov %edx,%r12d
    mov %rbx,%rdi
    mov $12,%esi
    mov R_WIDTH(%rbx),%ecx
    sub $24,%ecx
    mov frontend_cell_height(%rip),%r8d
    add $12,%r8d
    mov $ZTTY_THEME_BUTTON,%r9d
    call frontend_draw_rect
    mov %rbx,%rdi
    mov $20,%esi
    lea 6(%r12),%edx
    lea .Lu_status(%rip),%rcx
    mov .Lu_status_len(%rip),%r8d
    mov frontend_foreground(%rip),%r9d
    call frontend_draw_text
.Lup_done:
    xor %eax,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lup_decimal: # rax u64,rdi destination -> advancing rdi
    lea .Lup_digits+24(%rip),%rsi
    xor %ecx,%ecx
    mov $10,%r8d
1:  xor %edx,%edx
    div %r8
    add $48,%dl
    dec %rsi
    mov %dl,(%rsi)
    inc %ecx
    test %rax,%rax
    jnz 1b
    rep movsb
    ret
.popsection # remaining optional function placement
.section .bss
.balign 8
.Lu_panel_surface: .skip 40
.Lu_panel_x: .skip 4
.Lu_panel_y: .skip 4
.Lu_panel_w: .skip 4
.Lu_panel_h: .skip 4
.Lu_list_y: .skip 4
.Lu_line_h: .skip 4
.Lu_visible_items: .skip 4
.Lup_digits: .skip 24
.Lup_info: .skip 256
.section .rodata
.Lup_palette_title: .asciz "Command palette"
.Lup_search_title: .asciz "Search history"
.Lup_sessions_title: .asciz "Sessions"
.Lup_palette_hint: .ascii "Enter select   Up/Down navigate   Esc close"
.Lup_palette_hint_end:
.Lup_search_hint: .ascii "   Enter next   Shift+Enter previous   Alt+C case   Esc close"
.Lup_search_hint_end:
