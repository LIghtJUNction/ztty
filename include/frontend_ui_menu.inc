# Context-menu layout and gestures. Other overlay modes keep their own layout.
.equ U_MENU_BG,ZTTY_THEME_PANEL
.equ U_MENU_BORDER,ZTTY_THEME_BORDER
.equ U_MENU_HOVER,ZTTY_THEME_HOVER
.equ U_MENU_FG,ZTTY_THEME_FG
.equ U_MENU_HINT,ZTTY_THEME_MUTED
.equ U_MENU_DISABLED,ZTTY_THEME_DISABLED
.section .text

# Add four short built-ins; the caller appends the existing plugin items.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lum_build:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    xor %ebx,%ebx
1:  lea .Lum_actions(%rip),%r13
    mov %ebx,%eax
    shl $4,%eax
    lea (%r13,%rax),%r12
    movslq 8(%r12),%r14
    add %r13,%r14
    mov config_key_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 2f
    mov 12(%r12),%edi
    mov $5,%esi
    call *%rax
    cmp (%r12),%eax
    je 2f
    xor %r14d,%r14d
2:  mov $1,%edi
    mov (%r12),%esi
    xor %edx,%edx
    movslq 4(%r12),%rcx
    add %r13,%rcx
    call .Lu_add_item
    mov .Lu_item_count(%rip),%eax
    dec %eax
    imul $U_ITEM,%rax,%rax
    lea .Lu_items(%rip),%r15
    add %rax,%r15
    mov %r14,216(%r15)
    inc %ebx
    cmp $4,%ebx
    jb 1b
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# The displayed Ctrl+Shift shortcut selects its built-in row. Hidden/overridden
# shortcuts do nothing; text and IME commits never turn this menu into a filter.
.Lum_shortcut: # edi keysym, esi canonical modifiers -> row or -1
    and $63,%esi
    cmp $5,%esi
    jne 3f
    or $32,%edi
    lea .Lum_actions(%rip),%rdx
    xor %eax,%eax
1:  cmp 12(%rdx),%edi
    je 2f
    add $16,%rdx
    inc %eax
    cmp $4,%eax
    jb 1b
    jmp 3f
2:  imul $U_ITEM,%rax,%rcx
    lea .Lu_items(%rip),%rdx
    cmpq $0,216(%rdx,%rcx)
    jne 4f
3:  mov $-1,%eax
4:  ret

# Full-window coordinates are captured before the workspace converts them into
# pane-local coordinates. The anchor remains fixed while the pointer moves.
.Lum_layout: # rdi full surface -> bool
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    movl $0,.Lu_panel_w(%rip)
    movl $0,.Lu_panel_h(%rip)
    cmpl $24,R_WIDTH(%rbx)
    jb 9f
    cmpl $24,R_HEIGHT(%rbx)
    jb 9f
    mov $240,%r14d
    xor %r13d,%r13d
1:  cmp .Lu_item_count(%rip),%r13d
    jae 3f
    imul $U_ITEM,%r13,%rax
    lea .Lu_items(%rip),%r15
    add %rax,%r15
    lea 16(%r15),%rdi
    mov 208(%r15),%esi
    call frontend_measure_text
    lea 28(%rax),%r12d
    mov 216(%r15),%rdi
    test %rdi,%rdi
    jz 2f
    mov $12,%esi
    call frontend_measure_text
    mov %eax,212(%r15)
    lea 24(%rax,%r12),%r12d
2:  cmp %r12d,%r14d
    cmovb %r12d,%r14d
    inc %r13d
    jmp 1b
3:  mov $480,%eax
    cmp %eax,%r14d
    cmova %eax,%r14d
    mov R_WIDTH(%rbx),%eax
    sub $8,%eax
    cmp %eax,%r14d
    cmova %eax,%r14d
    mov %r14d,.Lu_panel_w(%rip)
    mov frontend_cell_height(%rip),%ecx
    add $14,%ecx
    mov R_HEIGHT(%rbx),%eax
    sub $20,%eax
    cmp %eax,%ecx
    cmova %eax,%ecx
    mov %ecx,.Lu_line_h(%rip)
    xor %edx,%edx
    div %ecx
    cmp .Lu_item_count(%rip),%eax
    cmova .Lu_item_count(%rip),%eax
    mov %eax,.Lu_visible_items(%rip)
    imul %ecx,%eax
    add $12,%eax
    mov %eax,.Lu_panel_h(%rip)
    mov %ecx,%eax
    sub frontend_cell_height(%rip),%eax
    jns 31f
    xor %eax,%eax
31: shr $1,%eax
    mov %eax,.Lum_row_pad(%rip)
    mov .Lu_item_count(%rip),%eax
    sub .Lu_visible_items(%rip),%eax
    cmp %eax,.Lu_first(%rip)
    jbe 4f
    mov %eax,.Lu_first(%rip)
4:  mov .Lu_selected(%rip),%eax
    cmp .Lu_item_count(%rip),%eax
    jae 6f
    cmp .Lu_first(%rip),%eax
    jae 5f
    mov %eax,.Lu_first(%rip)
5:  mov .Lu_first(%rip),%edx
    add .Lu_visible_items(%rip),%edx
    cmp %edx,%eax
    jb 6f
    inc %eax
    sub .Lu_visible_items(%rip),%eax
    mov %eax,.Lu_first(%rip)
6:  mov .Lum_anchor_x(%rip),%eax
    add $4,%eax
    mov $4,%ecx
    cmp %ecx,%eax
    cmovl %ecx,%eax
    mov R_WIDTH(%rbx),%edx
    sub .Lu_panel_w(%rip),%edx
    sub $4,%edx
    cmp %edx,%eax
    cmovg %edx,%eax
    mov %eax,.Lu_panel_x(%rip)
    mov .Lum_anchor_y(%rip),%eax
    add $4,%eax
    cmp %ecx,%eax
    cmovl %ecx,%eax
    mov R_HEIGHT(%rbx),%edx
    sub .Lu_panel_h(%rip),%edx
    sub $4,%edx
    cmp %edx,%eax
    cmovg %edx,%eax
    mov %eax,.Lu_panel_y(%rip)
    add $6,%eax
    mov %eax,.Lu_list_y(%rip)
    mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Fixed eight-pixel corners using the existing clipped rectangle primitive.
# ABI matches frontend_draw_rect; tiny rectangles retain a plain outline.
.Lum_round_rect:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8d,%r15d
    mov %r9d,(%rsp)
    cmp $16,%ecx
    jb 3f
    cmp $16,%r8d
    jb 3f
    add $8,%edx
    sub $16,%r8d
    call frontend_draw_rect
    movl $0,4(%rsp)
1:  lea .Lum_corners(%rip),%rax
    mov 4(%rsp),%ecx
    movzbl (%rax,%rcx),%eax
    mov %eax,8(%rsp)
    mov %rbx,%rdi
    lea (%r12,%rax),%esi
    lea (%r13,%rcx),%edx
    mov %r14d,%ecx
    sub %eax,%ecx
    sub %eax,%ecx
    mov $1,%r8d
    mov (%rsp),%r9d
    call frontend_draw_rect
    mov 8(%rsp),%eax
    mov %rbx,%rdi
    lea (%r12,%rax),%esi
    lea -1(%r13,%r15),%edx
    sub 4(%rsp),%edx
    mov %r14d,%ecx
    sub %eax,%ecx
    sub %eax,%ecx
    mov $1,%r8d
    mov (%rsp),%r9d
    call frontend_draw_rect
    incl 4(%rsp)
    cmpl $8,4(%rsp)
    jb 1b
    jmp 4f
3:  call frontend_draw_rect
4:  add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# A clipped label region reserves space for the shortcut when it fits.
.Lum_draw_item: # rdi panel surface, esi text y, rdx item
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %rdx,%r13
    mov $U_MENU_FG,%r15d
    cmpl $1,(%r13)
    jne 1f
    cmpl $ACTION_PASTE,4(%r13)
    jne 1f
    cmpl $0,frontend_read_only(%rip)
    je 1f
    mov $U_MENU_DISABLED,%r15d
1:  lea .Lum_label_surface(%rip),%rdi
    mov %rbx,%rsi
    mov $5,%ecx
    rep movsq
    mov R_WIDTH(%rbx),%eax
    sub $14,%eax
    xor %r14d,%r14d
    cmpq $0,216(%r13)
    je 3f
    sub 212(%r13),%eax
    mov %eax,%r14d
    sub $38,%eax
    cmp $48,%eax
    jge 2f
    xor %r14d,%r14d
    mov R_WIDTH(%rbx),%eax
    sub $14,%eax
    jmp 3f
2:  lea -24(%r14),%eax
3:  mov %eax,.Lum_label_surface+R_WIDTH(%rip)
    lea .Lum_label_surface(%rip),%rdi
    mov $14,%esi
    mov %r12d,%edx
    lea 16(%r13),%rcx
    mov 208(%r13),%r8d
    mov %r15d,%r9d
    call frontend_draw_text
    test %r14d,%r14d
    jz 5f
    mov %rbx,%rdi
    mov %r14d,%esi
    mov %r12d,%edx
    mov 216(%r13),%rcx
    mov $12,%r8d
    mov $U_MENU_HINT,%r9d
    cmp $U_MENU_DISABLED,%r15d
    jne 4f
    mov %r15d,%r9d
4:  call frontend_draw_text
5:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lum_hit: # esi/edx full-window point -> row, -1 padding/disabled, -2 outside
    cmpl $0,.Lu_panel_w(%rip)
    je 8f
    sub .Lu_panel_x(%rip),%esi
    js 9f
    cmp .Lu_panel_w(%rip),%esi
    jae 9f
    sub .Lu_panel_y(%rip),%edx
    js 9f
    cmp .Lu_panel_h(%rip),%edx
    jae 9f
    cmp $6,%esi
    jb 8f
    mov .Lu_panel_w(%rip),%eax
    sub $6,%eax
    cmp %eax,%esi
    jae 8f
    sub $6,%edx
    js 8f
    mov %edx,%eax
    xor %edx,%edx
    divl .Lu_line_h(%rip)
    cmp .Lu_visible_items(%rip),%eax
    jae 8f
    add .Lu_first(%rip),%eax
    cmp .Lu_item_count(%rip),%eax
    jae 8f
    cmpl $0,frontend_read_only(%rip)
    je 10f
    imul $U_ITEM,%rax,%rdx
    lea .Lu_items(%rip),%rcx
    cmpl $1,(%rcx,%rdx)
    jne 10f
    cmpl $ACTION_PASTE,4(%rcx,%rdx)
    jne 10f
8:  mov $-1,%eax
    ret
9:  mov $-2,%eax
10: ret

# Every button pressed while the menu owns input is tracked through release,
# including dismissal followed by drag/release outside the menu or a pane.
.Lum_pointer:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    lea -1(%rcx),%ecx
    cmp $2,%ecx
    ja 2f
    mov $1,%eax
    shl %cl,%eax
    cmp $1,%ebx
    jne 1f
    or %eax,.Lum_buttons(%rip)
    jmp 2f
1:  cmp $2,%ebx
    jne 2f
    not %eax
    and %eax,.Lum_buttons(%rip)
2:  cmpl $4,frontend_ui_mode(%rip)
    jne 9f
    mov frontend_context_id(%rip),%rax
    cmp .Lu_context(%rip),%rax
    jne 8f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lum_epoch(%rip),%rax
    jne 8f
    cmp $4,%ebx
    jne 3f
    mov %r14d,%edi
    neg %edi
    call .Lu_move
    jmp 9f
3:  mov %r12d,%esi
    mov %r13d,%edx
    call .Lum_hit
    mov %eax,%r15d
    cmp $1,%ebx
    jne 4f
    cmp $-2,%eax
    je 8f
    cmp $1,%r14d
    jne 6f
    mov %eax,.Lum_press(%rip)
    jmp 6f
4:  cmp $2,%ebx
    jne 6f
    cmp $1,%r14d
    jne 9f
    mov .Lum_press(%rip),%edx
    movl $-1,.Lum_press(%rip)
    test %edx,%edx
    js 6f
    cmp %edx,%eax
    jne 6f
    mov %eax,.Lu_selected(%rip)
    call .Lu_activate
    jmp 9f
6:  test %r15d,%r15d
    jns 7f
    mov $-1,%r15d
7:  cmp .Lu_selected(%rip),%r15d
    je 9f
    mov %r15d,.Lu_selected(%rip)
    call .Lu_dirty
    jmp 9f
8:  call frontend_ui_close
9:  mov $1,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
.section .rodata
.Lum_corners: .byte 5,3,2,1,1,0,0,0
.balign 4
.Lum_actions:
    .long ACTION_COPY,.Lum_copy-.Lum_actions,.Lum_copy_hint-.Lum_actions,0x63
    .long ACTION_PASTE,.Lum_paste-.Lum_actions,.Lum_paste_hint-.Lum_actions,0x76
    .long ACTION_SEARCH,.Lum_find-.Lum_actions,.Lum_find_hint-.Lum_actions,0x66
    .long ACTION_PALETTE,.Lum_palette-.Lum_actions,.Lum_palette_hint-.Lum_actions,0x70
.Lum_copy: .asciz "Copy"
.Lum_paste: .asciz "Paste"
.Lum_find: .asciz "Find"
.Lum_palette: .asciz "Command palette"
.Lum_copy_hint: .ascii "Ctrl+Shift+C"
.Lum_paste_hint: .ascii "Ctrl+Shift+V"
.Lum_find_hint: .ascii "Ctrl+Shift+F"
.Lum_palette_hint: .ascii "Ctrl+Shift+P"
.section .bss
.balign 8
.Lum_epoch: .skip 8
.Lum_label_surface: .skip 40
.Lum_anchor_x: .skip 4
.Lum_anchor_y: .skip 4
.Lum_buttons: .skip 4
.Lum_press: .skip 4
.Lum_row_pad: .skip 4
