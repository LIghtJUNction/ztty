# Native seat keyboard/pointer handling; included by wayland.s.
.section .text
.extern xkb_load,xkb_update,xkb_key,xkb_repeats,xkb_base_unicode,xkb_shifted_unicode
.extern frontend_key,frontend_key_base,frontend_key_shifted,frontend_key_physical
.extern frontend_input_reset,term_mouse_tracking

.Lw_append: # rdi bytes,esi len, atomic within caller's PTY queue budget
    cmpl $0,frontend_read_only(%rip)
    je 1f
    xor %eax,%eax
    ret
1:  mov wayland_input_len(%rip),%eax
    lea (%rax,%rsi),%edx
    cmp wayland_input_budget(%rip),%edx
    ja 8f
    cmp $4096,%edx
    ja 8f
    mov %rdi,%rsi
    lea wayland_input(%rip),%rdi
    add %rax,%rdi
    mov %edx,%ecx
    sub %eax,%ecx
    mov %edx,wayland_input_len(%rip)
    rep movsb
    orl $WL_INPUT,.Lw_flags(%rip)
    xor %eax,%eax
    ret
8:  mov $-28,%rax
    ret

.Lw_keymap:
    push %rbx
    push %r14
    push %r15
    sub $160,%rsp
    cmp $16,%r13d
    jb 8f
    cmpl $1,8(%r12)
    jne 8f
    mov 12(%r12),%r14d
    test %r14d,%r14d
    jz 8f
    cmp $16777216,%r14d
    ja 8f
    call .Lw_take_fd
    test %rax,%rax
    js 8f
    mov %eax,%ebx
    mov $5,%eax
    mov %ebx,%edi
    mov %rsp,%rsi
    syscall
    test %rax,%rax
    js 7f
    cmp 48(%rsp),%r14
    ja 7f
    mov $9,%eax
    xor %edi,%edi
    mov %r14,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js 7f
    mov %rax,%r15
    movq $0,144(%rsp)
1:  mov $17,%eax # pread64 snapshots data, avoiding SIGBUS from short keymap FDs.
    mov %ebx,%edi
    mov 144(%rsp),%r10
    lea (%r15,%r10),%rsi
    mov %r14,%rdx
    sub %r10,%rdx
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 5f
    add %rax,144(%rsp)
    cmp 144(%rsp),%r14
    jne 1b
    mov %r15,%rdi
    mov %r14,%rsi
    call xkb_load
    mov %rax,152(%rsp)
    jmp 6f
5:  movq $-71,152(%rsp)
6:  mov $11,%eax
    mov %r15,%rdi
    mov %r14,%rsi
    syscall
    mov $3,%eax
    mov %ebx,%edi
    syscall
    cmpq $0,152(%rsp)
    js 8f
    movl $1,.Lw_keymap_ready(%rip)
    jmp 9f
7:  mov $3,%eax
    mov %ebx,%edi
    syscall
8:  call .Lw_protocol
9:  add $160,%rsp
    pop %r15
    pop %r14
    pop %rbx
    ret

.Lw_key_emit: # edi evdev,esi action
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %esi,%r12d
    call xkb_key
    mov %eax,%r13d
    mov %edx,.Lw_key_unicode(%rip)
    mov %ecx,.Lw_key_mods(%rip)
    mov xkb_base_unicode(%rip),%edx
    mov %edx,frontend_key_base(%rip)
    mov xkb_shifted_unicode(%rip),%edx
    mov %edx,frontend_key_shifted(%rip)
    movl $0,frontend_key_physical(%rip)
4:  mov %r13d,%edi
    mov .Lw_key_unicode(%rip),%esi
    mov .Lw_key_mods(%rip),%edx
    mov %r12d,%ecx
    lea .Lw_keybytes(%rip),%r8
    mov $128,%r9d
    call frontend_key
    test %rax,%rax
    jle 8f
    lea .Lw_keybytes(%rip),%rdi
    mov %eax,%esi
    call .Lw_append
8:  call .Lw_frontend_action
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_keyboard_event:
    cmp $0,%ebp
    je .Lw_keymap
    cmp $1,%ebp
    je .Lw_key_enter
    cmp $2,%ebp
    je .Lw_key_leave
    cmp $3,%ebp
    je .Lw_key_event
    cmp $4,%ebp
    je .Lw_key_modifiers
    cmp $5,%ebp
    je .Lw_repeat_info
    jmp .Lw_protocol
.Lw_key_enter:
    cmp $20,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_serial(%rip)
    movl $1,.Lw_focus(%rip)
    cmpl $0,term_focus_events(%rip)
    je 1f
    lea .Lw_focus_in(%rip),%rdi
    mov $3,%esi
    call .Lw_append
1:  jmp .Lw_ime_sync
.Lw_key_leave:
    movl $0,.Lw_focus(%rip)
    movl $0,.Lw_repeat_key(%rip)
    call frontend_input_reset
    mov frontend_scene_blur@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 100f
    call *%rax
100:
    cmpl $0,term_focus_events(%rip)
    je 1f
    lea .Lw_focus_out(%rip),%rdi
    mov $3,%esi
    call .Lw_append
1:  jmp .Lw_ime_sync
.Lw_key_event:
    cmp $24,%r13d
    jb .Lw_protocol
    cmpl $0,.Lw_keymap_ready(%rip)
    je .Lw_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_serial(%rip)
    mov 20(%r12),%esi
    cmp $1,%esi
    ja .Lw_protocol
    mov 16(%r12),%edi
    call .Lw_key_emit
    cmpl $0,20(%r12)
    je 3f
    mov 16(%r12),%edi
    call xkb_repeats
    test %eax,%eax
    jz 4f
    cmpl $0,.Lw_repeat_rate(%rip)
    je 4f
    mov 16(%r12),%eax
    inc %eax
    mov %eax,.Lw_repeat_key(%rip)
    call .Lw_clock
    mov .Lw_repeat_delay(%rip),%edx
    add %rdx,%rax
    mov %rax,.Lw_repeat_deadline(%rip)
    jmp 4f
3:  mov 16(%r12),%eax
    inc %eax
    cmp .Lw_repeat_key(%rip),%eax
    jne 4f
    movl $0,.Lw_repeat_key(%rip)
4:  ret
.Lw_key_modifiers:
    cmp $28,%r13d
    jb .Lw_protocol
    mov 12(%r12),%edi
    mov 16(%r12),%esi
    mov 20(%r12),%edx
    mov 24(%r12),%ecx
    jmp xkb_update
.Lw_repeat_info:
    cmp $16,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    test %eax,%eax
    jns 1f
    xor %eax,%eax
1:  cmp $1000,%eax
    jbe 2f
    mov $1000,%eax
2:  mov %eax,.Lw_repeat_rate(%rip)
    mov 12(%r12),%eax
    test %eax,%eax
    jns 3f
    xor %eax,%eax
3:  cmp $60000,%eax
    jbe 4f
    mov $60000,%eax
4:  mov %eax,.Lw_repeat_delay(%rip)
    ret

.Lw_key_tick:
    movl $0,wayland_tick_ms(%rip)
    cmpl $0,frontend_ui_mode(%rip)
    jne 101f
    cmpl $0,frontend_read_only(%rip)
    jne 9f
101: cmpl $0,.Lw_repeat_key(%rip)
    je 9f
    cmpl $0,.Lw_focus(%rip)
    je 9f
    cmpl $0,.Lw_repeat_rate(%rip)
    je 9f
    push %rbx
    call .Lw_clock
    mov %rax,%rbx
    mov .Lw_repeat_deadline(%rip),%rax
    sub %rbx,%rax
    jg 3f
    cmpl $0,frontend_ui_mode(%rip)
    jne 102f
    mov wayland_input_budget(%rip),%eax
    sub wayland_input_len(%rip),%eax
    cmp $128,%eax
    jb 2f
102: mov .Lw_repeat_key(%rip),%edi
    dec %edi
    mov $2,%esi
    call .Lw_key_emit
    mov $1000,%eax
    xor %edx,%edx
    divl .Lw_repeat_rate(%rip)
    add %rax,%rbx
    mov %rbx,.Lw_repeat_deadline(%rip)
    jmp 3f
2:  mov $10,%eax
3:  cmp $1000,%eax
    jbe 4f
    mov $1000,%eax
4:  test %eax,%eax
    jnz 5f
    inc %eax
5:  mov %eax,wayland_tick_ms(%rip)
    pop %rbx
9:  ret

.Lw_pointer_cell:
    mov frontend_pointer_x(%rip),%eax
    sub frontend_padding(%rip),%eax
    jns 1f
    xor %eax,%eax
1:  xor %edx,%edx
    divl frontend_cell_width(%rip)
    mov term_cols(%rip),%ecx
    dec %ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,.Lw_mouse_col(%rip)
    mov frontend_pointer_y(%rip),%eax
    sub frontend_padding(%rip),%eax
    jns 2f
    xor %eax,%eax
2:  xor %edx,%edx
    divl frontend_cell_height(%rip)
    mov term_rows(%rip),%ecx
    dec %ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    mov %eax,.Lw_mouse_row(%rip)
    imul term_cols(%rip),%eax
    add .Lw_mouse_col(%rip),%eax
    ret

.Lw_pointer_event:
    cmp $0,%ebp
    je 1f
    cmp $1,%ebp
    je 9f
    cmp $2,%ebp
    je 2f
    cmp $3,%ebp
    je 3f
    cmp $4,%ebp
    je 4f
    cmp $5,%ebp
    je 5f
    cmp $8,%ebp
    je 8f
    ret # axis_source/stop have no bytes of their own.
1:  cmp $24,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_serial(%rip)
    mov 16(%r12),%eax
    sar $8,%eax
    mov %eax,.Lw_pointer_x(%rip)
    mov 20(%r12),%eax
    sar $8,%eax
    mov %eax,.Lw_pointer_y(%rip)
    call .Lw_cursor_set
    mov $3,%edi
    xor %esi,%esi
    jmp .Lw_route_pointer
2:  cmp $20,%r13d
    jb .Lw_protocol
    mov 12(%r12),%eax
    sar $8,%eax
    mov %eax,.Lw_pointer_x(%rip)
    mov 16(%r12),%eax
    sar $8,%eax
    mov %eax,.Lw_pointer_y(%rip)
    mov $3,%edi
    xor %esi,%esi
    call .Lw_route_pointer
    test %eax,%eax
    jnz 9f
    cmpl $0,.Lw_select_drag(%rip)
    je 21f
    call .Lw_pointer_cell
    mov %eax,%edi
    call term_view_cell_start
    mov .Lw_select_anchor(%rip),%edx
    cmp %edx,%eax
    jae 201f
    xchg %eax,%edx
201: mov %eax,frontend_selection_hi(%rip)
    mov %edx,frontend_selection_lo(%rip)
    orl $WL_REDRAW,.Lw_flags(%rip)
    ret
21: cmpl $0,frontend_read_only(%rip)
    jne 9f
    cmpl $1003,term_mouse_tracking(%rip)
    je 22f
    cmpl $1002,term_mouse_tracking(%rip)
    jne 9f
    cmpl $0,.Lw_mouse_down(%rip)
    je 9f
22: mov .Lw_mouse_button(%rip),%edi
    or $32,%edi
    mov $77,%esi
    jmp .Lw_mouse_report
3:  cmp $24,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_serial(%rip)
    mov 16(%r12),%eax
    sub $272,%eax
    cmp $2,%eax
    ja 9f
    cmp $1,%eax
    jne 301f
    mov $2,%eax
    jmp 302f
301: cmp $2,%eax
    jne 302f
    mov $1,%eax
302: mov %eax,.Lw_mouse_button(%rip)
    mov 20(%r12),%eax
    mov %eax,.Lw_mouse_down(%rip)
    mov $2,%edi
    sub %eax,%edi
    mov .Lw_mouse_button(%rip),%esi
    inc %esi
    call .Lw_route_pointer
    test %eax,%eax
    jnz 9f
    # Shift explicitly overrides application mouse tracking for selection.
    mov $42,%edi
    call xkb_key
    test $1,%ecx
    jnz 31f
    cmpl $0,frontend_read_only(%rip)
    jne 31f
    cmpl $0,term_mouse_tracking(%rip)
    jne 35f
31: cmpl $1,.Lw_mouse_button(%rip)
    jne 32f
    cmpl $0,.Lw_mouse_down(%rip)
    je 9f
    mov $1,%edi
    jmp .Lw_paste
32: cmpl $0,.Lw_mouse_button(%rip)
    jne 9f
    call .Lw_pointer_cell
    mov %eax,%edi
    call term_view_cell_start
    cmpl $0,.Lw_mouse_down(%rip)
    je 34f
    mov %eax,.Lw_select_anchor(%rip)
    mov %eax,frontend_selection_lo(%rip)
    mov %eax,frontend_selection_hi(%rip)
    movl $1,frontend_selection_valid(%rip)
    movl $1,.Lw_select_drag(%rip)
    jmp 33f
34: movl $0,.Lw_select_drag(%rip)
    # PRIMARY is an optional compositor protocol. A local selection still
    # works when it is absent; only an explicit paste request can fail.
    cmpl $0,.Lw_primary_device(%rip)
    je 33f
    mov $1,%edi
    call .Lw_copy
33: orl $WL_REDRAW,.Lw_flags(%rip)
    ret
35: mov .Lw_mouse_button(%rip),%edi
    mov $77,%esi
    cmpl $0,.Lw_mouse_down(%rip)
    jne .Lw_mouse_report
    cmpl $9,term_mouse_tracking(%rip)
    je 9f
    mov $109,%esi
    jmp .Lw_mouse_report
4:  cmp $20,%r13d
    jb .Lw_protocol
    cmpl $0,12(%r12)
    jne 9f
    mov 16(%r12),%eax
    add %eax,.Lw_axis_value(%rip)
    ret
8:  cmp $16,%r13d
    jb .Lw_protocol
    cmpl $0,8(%r12)
    jne 9f
    mov 12(%r12),%eax
    add %eax,.Lw_axis_discrete(%rip)
    ret
5:  mov .Lw_axis_discrete(%rip),%ebx
    test %ebx,%ebx
    jnz 51f
    mov .Lw_axis_value(%rip),%eax
    cltd
    mov $2560,%ecx
    idiv %ecx
    mov %eax,%ebx
51: movl $0,.Lw_axis_value(%rip)
    movl $0,.Lw_axis_discrete(%rip)
    test %ebx,%ebx
    jz 9f
    cmp $64,%ebx
    jle 52f
    mov $64,%ebx
52: cmp $-64,%ebx
    jge 53f
    mov $-64,%ebx
53: mov $4,%edi
    mov %ebx,%esi
    neg %esi
    call .Lw_route_pointer
    test %eax,%eax
    jnz 9f
    cmpl $0,frontend_read_only(%rip)
    jne 54f
    cmpl $0,term_mouse_tracking(%rip)
    jne 55f
54: neg %ebx
    imul $3,%ebx,%ebx
    add %ebx,wayland_scroll_delta(%rip)
    orl $WL_SCROLL,.Lw_flags(%rip)
    ret
55: mov $65,%edi
    test %ebx,%ebx
    jg 56f
    mov $64,%edi
    neg %ebx
56: mov %edi,.Lw_axis_button(%rip)
57: mov .Lw_axis_button(%rip),%edi
    mov $77,%esi
    call .Lw_mouse_report
    dec %ebx
    jnz 57b
9:  ret

.Lw_mouse_report: # edi button code,esi final M/m
    push %rbx
    push %r14
    push %r15
    mov %edi,%r14d
    mov %esi,%r15d
    call .Lw_pointer_cell
    mov $42,%edi
    call xkb_key
    test $1,%ecx
    jz 1f
    or $4,%r14d
1:  test $2,%ecx
    jz 2f
    or $8,%r14d
2:  test $4,%ecx
    jz 3f
    or $16,%r14d
3:  lea .Lw_keybytes(%rip),%rdi
    movw $0x5b1b,(%rdi)
    testl $32,term_modes(%rip)
    jz 5f
    movb $60,2(%rdi)
    add $3,%rdi
    mov %r14d,%eax
    call .Lw_decimal
    movb $59,(%rdi)
    inc %rdi
    mov .Lw_mouse_col(%rip),%eax
    inc %eax
    call .Lw_decimal
    movb $59,(%rdi)
    inc %rdi
    mov .Lw_mouse_row(%rip),%eax
    inc %eax
    call .Lw_decimal
    mov %r15b,(%rdi)
    inc %rdi
    lea .Lw_keybytes(%rip),%rsi
    sub %rsi,%rdi
    mov %edi,%esi
    lea .Lw_keybytes(%rip),%rdi
    call .Lw_append
    jmp 9f
5:  movb $77,2(%rdi)
    cmp $109,%r15d
    jne 6f
    and $28,%r14d
    or $3,%r14d
6:  add $32,%r14d
    mov %r14b,3(%rdi)
    mov .Lw_mouse_col(%rip),%eax
    cmp $222,%eax
    ja 9f
    add $33,%eax
    mov %al,4(%rdi)
    mov .Lw_mouse_row(%rip),%eax
    cmp $222,%eax
    ja 9f
    add $33,%eax
    mov %al,5(%rdi)
    mov $6,%esi
    call .Lw_append
9:  pop %r15
    pop %r14
    pop %rbx
    ret

.Lw_decimal:
    lea .Lw_digits+16(%rip),%rsi
    xor %ecx,%ecx
    mov $10,%r8d
1:  xor %edx,%edx
    div %r8d
    add $48,%dl
    dec %rsi
    mov %dl,(%rsi)
    inc %ecx
    test %eax,%eax
    jnz 1b
    rep movsb
    ret
.section .rodata
.Lw_focus_in: .ascii "\033[I"
.Lw_focus_out: .ascii "\033[O"
.section .bss
.balign 8
.Lw_input_reset_begin:
.Lw_keymap_ready: .skip 4
.Lw_key_unicode: .skip 4
.Lw_key_mods: .skip 4
.Lw_serial: .skip 4
.Lw_focus: .skip 4
.Lw_repeat_rate: .skip 4
.Lw_repeat_delay: .skip 4
.Lw_repeat_deadline: .skip 8
.Lw_pointer_x: .skip 4
.Lw_pointer_y: .skip 4
.Lw_mouse_col: .skip 4
.Lw_mouse_row: .skip 4
.Lw_mouse_down: .skip 4
.Lw_mouse_button: .skip 4
.Lw_select_drag: .skip 4
.Lw_select_anchor: .skip 4
.Lw_axis_value: .skip 4
.Lw_axis_discrete: .skip 4
.Lw_axis_button: .skip 4
.Lw_input_reset_end:
.Lw_keybytes: .skip 128
.Lw_digits: .skip 16

.section .text
.weak frontend_local_action
.weak frontend_scene_blur,frontend_scene_invalidate
.Lw_frontend_action:
    mov frontend_action(%rip),%edi
    cmp $21,%edi
    je 1f
    cmp $22,%edi
    je 2f
    cmp $23,%edi
    je 3f
    cmp $24,%edi
    je 4f
    cmp $25,%edi
    je 5f
    cmp $33,%edi
    je 8f
    mov frontend_local_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    mov frontend_action_arg(%rip),%esi
    xor %edx,%edx
    call *%rax
    test %eax,%eax
    jnz 8f
    ret
1:  xor %edi,%edi
    call .Lw_copy
    jmp 8f
2:  xor %edi,%edi
    call .Lw_paste
    jmp 8f
3:  mov $1,%edi
    call .Lw_paste
    jmp 8f
4:  mov term_rows(%rip),%eax
    jmp 6f
5:  mov term_rows(%rip),%eax
    neg %eax
6:  add %eax,wayland_scroll_delta(%rip)
    orl $WL_SCROLL,.Lw_flags(%rip)
8:  movl $0,frontend_action(%rip)
9:  ret

.section .text
.Lw_route_pointer: # edi kind,esi button/signed wheel steps
    push %rbx
    push %r14
    mov %edi,%ebx
    mov %esi,%r14d
    mov $42,%edi
    call xkb_key
    mov %ecx,%r8d
    mov %ebx,%edi
    mov .Lw_pointer_x(%rip),%esi
    mov .Lw_pointer_y(%rip),%edx
    mov %r14d,%ecx
    call frontend_pointer
    pop %r14
    pop %rbx
    ret
