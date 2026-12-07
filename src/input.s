# Shared legacy/CSI-u keyboard encoder and Unicode dead-key composition.
# frontend_key(keysym,unicode,mods,action,out,capacity)->byte count/-ENOSPC.
# mods Shift1 Alt2 Ctrl4 Super8 Hyper16 Meta32 Caps64 Num128; action0/1/2.
# Output is staged, so capacity failure never exposes a partial escape sequence.
.include "actions.inc"
.include "terminal.inc"
.weak config_key_action
.weak frontend_ui_key,frontend_ui_pointer,frontend_ui_model_pointer
.section .text
.globl frontend_key,frontend_input_reset,frontend_utf8
.extern term_modes,term_keyboard_flags

frontend_utf8: # eax scalar,rdi output -> rax byte count
    cmp $0x10ffff,%eax
    ja 8f
    cmp $0xd800,%eax
    jb 1f
    cmp $0xdfff,%eax
    jbe 8f
1:  cmp $128,%eax
    jae 2f
    mov %al,(%rdi)
    mov $1,%eax
    ret
2:  cmp $2048,%eax
    jae 3f
    mov %eax,%edx
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    and $63,%edx
    or $0x80,%dl
    mov %dl,1(%rdi)
    mov $2,%eax
    ret
3:  cmp $65536,%eax
    jae 4f
    mov %eax,%edx
    shr $12,%eax
    or $0xe0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $63,%eax
    or $0x80,%al
    mov %al,1(%rdi)
    and $63,%edx
    or $0x80,%dl
    mov %dl,2(%rdi)
    mov $3,%eax
    ret
4:  mov %eax,%edx
    shr $18,%eax
    or $0xf0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $12,%eax
    and $63,%eax
    or $0x80,%al
    mov %al,1(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $63,%eax
    or $0x80,%al
    mov %al,2(%rdi)
    and $63,%edx
    or $0x80,%dl
    mov %dl,3(%rdi)
    mov $4,%eax
    ret
8:  xor %eax,%eax
    ret

.Li_decimal: # eax number,rdi advancing output
    lea .Li_digits+16(%rip),%rsi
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

frontend_input_reset:
    movl $0,.Li_dead(%rip)
    ret

frontend_key:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8,.Li_output(%rip)
    mov %r9,.Li_capacity(%rip)
    mov term_keyboard_flags(%rip),%r15d
    movl $0,.Li_length(%rip)
    mov frontend_ui_key@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 100f
    call *%rax
    test %eax,%eax
    jnz .Li_empty
100:
    # Config uses X11 modifier masks; the encoder/kitty ABI uses canonical
    # Shift1 Alt2 Ctrl4 Super8. Lock state never changes shortcut matching.
    mov config_key_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Li_fallback_binding
    mov %r13d,%esi
    and $5,%esi
    test $2,%r13d
    jz 101f
    or $8,%esi
101: test $8,%r13d
    jz 102f
    or $64,%esi
102: mov %ebx,%edi
    call *%rax
    jmp .Li_binding_found
.Li_fallback_binding:
    mov %r13d,%edx
    and $63,%edx
    mov %ebx,%eax
    cmp $65,%eax
    jb 103f
    cmp $90,%eax
    ja 103f
    add $32,%eax
103: cmp $0xfe20,%eax
    jne 104f
    mov $0xff09,%eax
104: lea .Li_bindings(%rip),%rdi
    mov $(.Li_bindings_end-.Li_bindings)/12,%ecx
105: cmp (%rdi),%eax
    jne 106f
    cmp 4(%rdi),%edx
    je 107f
106: add $12,%rdi
    loop 105b
    xor %eax,%eax
    jmp .Li_binding_found
107: mov 8(%rdi),%eax
.Li_binding_found:
    test %eax,%eax
    jnz 108f
    cmpl $0,frontend_workspace(%rip)
    je .Li_no_workspace
    mov %r13d,%edx
    and $63,%edx
    cmp $2,%edx
    jne .Li_no_workspace
    mov %ebx,%edx
    sub $0xff51,%edx
    cmp $3,%edx
    ja .Li_no_workspace
    # Extension34 directional focus: Left0 Right1 Up2 Down3.
    lea .Li_directions(%rip),%rax
    movzbl (%rax,%rdx),%edx
    cmp $1,%r14d
    jne .Li_empty
    mov %edx,frontend_action_arg(%rip)
    movl $34,frontend_action(%rip)
    jmp .Li_empty
108: cmp $ACTION_TAKE_CONTROL,%eax
    ja .Li_local_binding
    cmpl $0,frontend_workspace(%rip)
    je .Li_no_workspace
.Li_local_binding:
    test %r14d,%r14d
    jz .Li_empty
    cmp $1,%r14d
    je .Li_set_action
    cmp $ACTION_SCROLL_UP,%eax
    je .Li_set_action
    cmp $ACTION_SCROLL_DOWN,%eax
    je .Li_set_action
    cmp $ACTION_FONT_INCREASE,%eax
    je .Li_set_action
    cmp $ACTION_FONT_DECREASE,%eax
    jne .Li_empty
.Li_set_action:
    mov %eax,frontend_action(%rip)
    movl $0,frontend_action_arg(%rip)
    jmp .Li_empty
.Li_no_workspace:
    cmpl $0,frontend_read_only(%rip)
    jne .Li_empty
    # Legacy Shift+Enter sends a line feed through the app's paste mode.
    # Preserve raw keypad identity, local shortcuts and report-all key events.
    mov %r13d,%eax
    and $-193,%eax # ignore CapsLock64 and NumLock128, but no other modifier
    cmp $1,%eax
    jne .Li_key_event
    test $8,%r15d
    jnz .Li_key_event
    cmp $0xff0d,%ebx
    je .Li_insert_newline
    cmp $0xff8d,%ebx
    jne .Li_key_event
    test $3,%r15d
    jnz .Li_key_event
    testl $TERM_MODE_APP_KEYPAD,term_modes(%rip)
    jz .Li_insert_newline
    test $128,%r13d
    jz .Li_key_event
.Li_insert_newline:
    test %r14d,%r14d
    jz .Li_empty
    lea .Li_buffer(%rip),%rdi
    testl $TERM_MODE_BRACKET_PASTE,term_modes(%rip)
    jnz .Li_newline_paste
    movb $10,(%rdi)
    inc %rdi
    jmp .Li_finish
.Li_newline_paste:
    lea .Li_paste_newline(%rip),%rsi
    mov $(.Li_paste_newline_end-.Li_paste_newline),%ecx
    rep movsb
    jmp .Li_finish
.Li_key_event:
    test %r14d,%r14d
    jnz 1f
    test $2,%r15d
    jz .Li_empty
    test $8,%r15d
    jnz 1f
    cmp $0xff0d,%ebx
    je .Li_empty
    cmp $0xff08,%ebx
    je .Li_empty
    cmp $0xff09,%ebx
    je .Li_empty
1:  # Standard dead accents compose before text encoding, not on key release.
    test %r14d,%r14d
    jz 4f
    test $8,%r15d
    jnz 4f
    mov %ebx,%eax
    sub $0xfe50,%eax
    cmp $31,%eax
    ja 2f
    lea .Li_dead_marks(%rip),%rdi
    mov (%rdi,%rax,4),%edx
    test %edx,%edx
    jz .Li_empty
    mov %edx,.Li_dead(%rip)
    lea .Li_dead_spacing(%rip),%rdi
    mov (%rdi,%rax,4),%edx
    mov %edx,.Li_dead_space(%rip)
    jmp .Li_empty
2:  cmpl $0,.Li_dead(%rip)
    je 4f
    test %r12d,%r12d
    jz 21f
    cmp $32,%r12d
    jne 22f
    mov .Li_dead_space(%rip),%r12d
    jmp 3f
21: movl $0,.Li_dead(%rip)
    jmp 4f
22: lea .Li_compositions(%rip),%rdi
    mov .Li_comp_count(%rip),%ecx
    mov .Li_dead(%rip),%edx
23: test %ecx,%ecx
    jz 24f
    cmp (%rdi),%edx
    jne 231f
    cmp 4(%rdi),%r12d
    je 232f
231: add $12,%rdi
    dec %ecx
    jmp 23b
232: mov 8(%rdi),%r12d
    jmp 3f
24: mov .Li_dead_space(%rip),%eax
    lea .Li_buffer(%rip),%rdi
    call frontend_utf8
    mov %eax,.Li_length(%rip)
3:  movl $0,.Li_dead(%rip)
4:  # In legacy mode keypad navigation uses the corresponding ordinary key.
    test $9,%r15d
    jnz 40f
    cmp $0xff95,%ebx
    jb 4101f
    cmp $0xff9f,%ebx
    ja 4101f
    mov %ebx,%eax
    sub $0xff95,%eax
    lea .Li_kp_aliases(%rip),%rdi
    mov (%rdi,%rax,4),%ebx
    jmp 40f
4101: cmp $0xff8d,%ebx
    jne 402f
    mov $0xff0d,%ebx
    jmp 40f
402: cmp $0xff89,%ebx
    jne 40f
    mov $0xff09,%ebx
40: test $9,%r15d
    jnz 403f
    cmp $0xffaa,%ebx
    jb 403f
    cmp $0xffbd,%ebx
    ja 403f
    test %r12d,%r12d
    jz 403f
    mov %r12d,%ebx
403: movl $0,.Li_code(%rip)
    movl $117,.Li_final(%rip)
    movl $0,.Li_function(%rip)
    lea .Li_functions(%rip),%rdi
    mov $(.Li_functions_end-.Li_functions)/16,%ecx
5:  test %ecx,%ecx
    jz 6f
    cmp (%rdi),%ebx
    je 51f
    add $16,%rdi
    dec %ecx
    jmp 5b
51: mov 4(%rdi),%eax
    mov %eax,.Li_code(%rip)
    mov 8(%rdi),%eax
    mov %eax,.Li_final(%rip)
    mov 12(%rdi),%eax
    mov %eax,.Li_function(%rip)
    jmp 7f
6:  cmp $0xffbe,%ebx
    jb 61f
    cmp $0xffe0,%ebx
    ja 61f
    lea 57364-0xffbe(%rbx),%eax
    mov %eax,.Li_code(%rip)
    movl $1,.Li_function(%rip)
    jmp .Li_enhanced
61: cmp $0xffb0,%ebx
    jb 62f
    cmp $0xffb9,%ebx
    ja 62f
    test $9,%r15d
    jz 611f
    lea 57399-0xffb0(%rbx),%eax
    mov %eax,.Li_code(%rip)
    movl $1,.Li_function(%rip)
    jmp .Li_enhanced
611: lea 48-0xffb0(%rbx),%r12d
62: test %r12d,%r12d
    jz .Li_empty
    cmp $0x10ffff,%r12d
    ja .Li_empty
    mov frontend_key_base(%rip),%eax
    test %eax,%eax
    jnz 63f
    mov %r12d,%eax
63: mov %eax,.Li_code(%rip)
7:  test $8,%r15d
    jnz .Li_enhanced
    cmpl $2,.Li_function(%rip)
    je .Li_empty # modifier keys require report-all
    cmpl $1,.Li_function(%rip)
    je .Li_functional
    # Enter/Tab/Backspace retain their legacy reset-shell escape hatch.
    cmp $0xff0d,%ebx
    je .Li_legacy_control
    cmp $0xff09,%ebx
    je .Li_legacy_control
    cmp $0xfe20,%ebx
    je .Li_legacy_control
    cmp $0xff08,%ebx
    je .Li_legacy_control
    test $1,%r15d
    jz 8f
    cmp $0xff1b,%ebx
    je .Li_enhanced
    test $6,%r13d
    jnz .Li_enhanced
8:  test $8,%r13d
    jnz .Li_enhanced
    test %r14d,%r14d
    jz .Li_empty
.Li_legacy_control:
    lea .Li_buffer(%rip),%rdi
    mov .Li_length(%rip),%eax
    add %rax,%rdi
    test $2,%r13d
    jz 1f
    movb $27,(%rdi)
    inc %rdi
1:  cmp $0xff08,%ebx
    jne 2f
    mov $127,%r12d
    test $4,%r13d
    jz 6f
    mov $8,%r12d
    jmp 6f
2:  cmp $0xff0d,%ebx
    jne 3f
    mov $13,%r12d
    jmp 6f
3:  cmp $0xff1b,%ebx
    jne 4f
    mov $27,%r12d
    jmp 6f
4:  cmp $0xfe20,%ebx
    je 41f
    cmp $0xff09,%ebx
    jne 5f
    test $1,%r13d
    jnz 41f
    mov $9,%r12d
    jmp 6f
41: movw $0x5b1b,(%rdi)
    movb $90,2(%rdi)
    add $3,%rdi
    jmp .Li_finish
5:  test $4,%r13d
    jz 6f
    cmp $128,%r12d
    jae 6f
    lea .Li_ctrl(%rip),%rax
    movzbl (%rax,%r12),%r12d
6:  mov %r12d,%eax
    mov %rdi,.Li_position(%rip)
    call frontend_utf8
    mov .Li_position(%rip),%rdi
    add %rax,%rdi
    jmp .Li_finish
.Li_functional:
    test %r14d,%r14d
    jz .Li_enhanced
    mov %r13d,%eax
    and $63,%eax
    jnz .Li_enhanced
    test $3,%r15d
    jnz .Li_enhanced
    lea .Li_buffer(%rip),%rdi
    cmp $0xffc0,%ebx
    jne 101f
    movw $0x4f1b,(%rdi)
    movb $82,2(%rdi)
    add $3,%rdi
    jmp .Li_finish
101:
    mov .Li_final(%rip),%eax
    cmp $117,%eax
    je .Li_enhanced
    movw $0x5b1b,(%rdi)
    add $2,%rdi
    cmp $126,%eax
    je 3f
    cmp $80,%eax
    jb 1f
    cmp $83,%eax
    ja 1f
    movb $79,-1(%rdi)
    jmp 2f
1:  testl $2,term_modes(%rip)
    jz 2f
    movb $79,-1(%rdi)
2:  mov %al,(%rdi)
    inc %rdi
    jmp .Li_finish
3:  mov .Li_code(%rip),%eax
    call .Li_decimal
    movb $126,(%rdi)
    inc %rdi
    jmp .Li_finish
.Li_enhanced:
    # Releases need event-type reporting; text presses remain legacy without
    # report-all, but a release for a key encoded as CSI is unambiguous.
    test %r14d,%r14d
    jnz 1f
    test $2,%r15d
    jz .Li_empty
1:  lea .Li_buffer(%rip),%rdi
    movw $0x5b1b,(%rdi)
    add $2,%rdi
    mov .Li_code(%rip),%eax
    test %eax,%eax
    jz .Li_empty
    call .Li_decimal
    test $4,%r15d
    jz 3f
    cmpl $117,.Li_final(%rip)
    jne 3f
    mov frontend_key_shifted(%rip),%eax
    test %eax,%eax
    jz 2f
    cmp .Li_code(%rip),%eax
    je 2f
    movb $58,(%rdi)
    inc %rdi
    call .Li_decimal
    jmp 21f
2:  cmpl $0,frontend_key_physical(%rip)
    je 3f
    movb $58,(%rdi)
    inc %rdi
21: mov frontend_key_physical(%rip),%eax
    test %eax,%eax
    jz 3f
    movb $58,(%rdi)
    inc %rdi
    call .Li_decimal
3:  movb $59,(%rdi)
    inc %rdi
    mov %r13d,%eax
    test $8,%r15d
    jnz 31f
    and $63,%eax
31: inc %eax
    call .Li_decimal
    test $2,%r15d
    jz 4f
    cmp $1,%r14d
    je 4f
    movb $58,(%rdi)
    inc %rdi
    mov $3,%eax
    test %r14d,%r14d
    jz 32f
    mov $2,%eax
32: call .Li_decimal
4:  test $16,%r15d
    jz 5f
    test $8,%r15d
    jz 5f
    test %r14d,%r14d
    jz 5f
    cmp $32,%r12d
    jb 5f
    test $4,%r13d
    jnz 5f
    movb $59,(%rdi)
    inc %rdi
    mov %r12d,%eax
    call .Li_decimal
5:  mov .Li_final(%rip),%eax
    mov %al,(%rdi)
    inc %rdi
.Li_finish:
    lea .Li_buffer(%rip),%rsi
    sub %rsi,%rdi
    mov %rdi,%rax
    cmp .Li_capacity(%rip),%rax
    ja .Li_nospace
    mov %rax,%rcx
    mov .Li_output(%rip),%rdi
    rep movsb
    jmp .Li_done
.Li_empty:
    xor %eax,%eax
    jmp .Li_done
.Li_nospace:
    mov $-28,%rax
.Li_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Li_paste_newline: .ascii "\033[200~\n\033[201~"
.Li_paste_newline_end:
.Li_ctrl:
    .byte 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,0,33,34,35,36,37,38,39,40,41,42,43,44,45,46,31,48,49,0,27,28,29,30,31,127,57,58,59,60,61,62,127,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,96,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,123,124,125,30,127
.Li_dead_marks:
    .long 0x300,0x301,0x302,0x303,0x304,0x306,0x307,0x308
    .long 0x30a,0x30b,0x30c,0x327,0x328,0x345,0x3099,0x309a
    .long 0x323,0x309,0x31b,0x338,0x313,0x314,0x30f,0x325
    .long 0x331,0x32d,0x330,0x32e,0x324,0x311,0x326,0
.balign 4
.Li_directions: .byte 0,2,1,3
.Li_bindings:
    .long 0xff55,1,ACTION_SCROLL_UP, 0xff56,1,ACTION_SCROLL_DOWN
    .long 0x3d,4,ACTION_FONT_INCREASE,0x2b,5,ACTION_FONT_INCREASE
    .long 0x2d,4,ACTION_FONT_DECREASE,0x30,4,ACTION_FONT_RESET
    .long 0xff09,4,ACTION_NEXT_TAB,0xff09,5,ACTION_PREVIOUS_TAB
    .long 0x74,5,ACTION_NEW_TAB,0x65,5,ACTION_SPLIT_RIGHT
    .long 0x6f,5,ACTION_SPLIT_DOWN,0x6e,5,ACTION_NEW_WINDOW
    .long 0x75,5,ACTION_MOVE_WINDOW,0x64,5,ACTION_DETACH
    .long 0x77,5,ACTION_CLOSE,0x67,5,ACTION_TAKE_CONTROL
    .long 0x66,5,ACTION_SEARCH,0x70,5,ACTION_PALETTE,0x73,5,ACTION_SESSIONS
    .long 0x63,5,ACTION_COPY,0x76,5,ACTION_PASTE
    .long 0xff63,4,ACTION_COPY,0xff63,1,ACTION_PASTE_PRIMARY
    .long 0x72,5,ACTION_RELOAD,0x6b,5,ACTION_PREVIOUS_COMMAND
    .long 0x6a,5,ACTION_NEXT_COMMAND,0x79,5,ACTION_COPY_COMMAND_OUTPUT
    .long 0xff55,5,ACTION_PREVIOUS_TAB,0xff56,5,ACTION_NEXT_TAB
    .long 0xff51,5,ACTION_PREVIOUS_PANE,0xff53,5,ACTION_NEXT_PANE
    .long 0xff52,5,ACTION_SWAP_PREVIOUS,0xff54,5,ACTION_SWAP_NEXT
    .long 0xff0d,5,ACTION_MAXIMIZE,0x3d,7,ACTION_GROW,0x2d,7,ACTION_SHRINK
.Li_bindings_end:
.Li_dead_spacing:
    .long 0x60,0xb4,0x5e,0x7e,0xaf,0x2d8,0x2d9,0xa8
    .long 0x2da,0x2dd,0x2c7,0xb8,0x2db,0x37a,0x309b,0x309c
    .long 0x323,0x309,0x31b,0x2f,0x2bc,0x2bd,0x2f5,0x325
    .long 0x331,0x32d,0x330,0x32e,0x324,0x311,0x326,0
.Li_kp_aliases:
    .long 0xff50,0xff51,0xff52,0xff53,0xff54,0xff55,0xff56
    .long 0xff57,0xff58,0xff63,0xffff
# keysym, canonical number, final byte, classification(text0,function1,modifier2)
.Li_functions:
    .long 0xff1b,27,117,0, 0xff0d,13,117,0, 0xff09,9,117,0
    .long 0xfe20,9,117,0, 0xff08,127,117,0
    .long 0xff50,1,72,1, 0xff51,1,68,1, 0xff52,1,65,1
    .long 0xff53,1,67,1, 0xff54,1,66,1, 0xff55,5,126,1
    .long 0xff56,6,126,1, 0xff57,1,70,1, 0xff63,2,126,1
    .long 0xffff,3,126,1
    .long 0xffbe,1,80,1, 0xffbf,1,81,1, 0xffc0,13,126,1
    .long 0xffc1,1,83,1, 0xffc2,15,126,1, 0xffc3,17,126,1
    .long 0xffc4,18,126,1, 0xffc5,19,126,1, 0xffc6,20,126,1
    .long 0xffc7,21,126,1, 0xffc8,23,126,1, 0xffc9,24,126,1
    .long 0xffe5,57358,117,1,0xff14,57359,117,1,0xff7f,57360,117,1
    .long 0xff61,57361,117,1,0xff13,57362,117,1,0xff67,57363,117,1
    .long 0xffe1,57441,117,2,0xffe3,57442,117,2,0xffe9,57443,117,2
    .long 0xffeb,57444,117,2,0xffed,57445,117,2,0xffe7,57446,117,2
    .long 0xffe2,57447,117,2,0xffe4,57448,117,2,0xffea,57449,117,2
    .long 0xffec,57450,117,2,0xffee,57451,117,2,0xffe8,57452,117,2
    .long 0xfe03,57453,117,2,0xfe11,57454,117,2
    .long 0xffae,57409,117,1,0xffaf,57410,117,1,0xffaa,57411,117,1
    .long 0xffad,57412,117,1,0xffab,57413,117,1,0xff8d,57414,117,1
    .long 0xffbd,57415,117,1,0xffac,57416,117,1
    .long 0xff96,57417,117,1,0xff98,57418,117,1,0xff97,57419,117,1
    .long 0xff99,57420,117,1,0xff9a,57421,117,1,0xff9b,57422,117,1
    .long 0xff95,57423,117,1,0xff9c,57424,117,1,0xff9e,57425,117,1
    .long 0xff9f,57426,117,1,0xff9d,1,69,1
.Li_functions_end:
.include "compose.inc"
.section .data
.globl frontend_key_base,frontend_key_shifted,frontend_key_physical
frontend_key_base: .long 0
frontend_key_shifted: .long 0
frontend_key_physical: .long 0
.section .data
.globl frontend_read_only,frontend_workspace,frontend_action,frontend_action_arg
frontend_read_only: .long 0
frontend_workspace: .long 0
frontend_action: .long 0
frontend_action_arg: .long 0
.section .bss
.balign 16
    .skip 192 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

# The native view installs this callback to route owner/epoch-checked OSC52
# replies back to its authoritative worker. No callback means no reply sink.
.section .text
.globl frontend_clipboard_complete
frontend_clipboard_complete:
    mov frontend_clipboard_callback(%rip),%rax
    test %rax,%rax
    jz 1f
    jmp *%rax
1:  ret
.section .data
.balign 8
.globl frontend_clipboard_callback
frontend_clipboard_callback: .quad 0

.section .text
.globl frontend_pointer
# kind1press/2release/3motion/4wheel, x,y pixel coordinates, button1..3 or
# signed wheel steps, canonical modifiers. Callback may replace pointer_x/y.
frontend_pointer:
    mov %esi,frontend_pointer_x(%rip)
    mov %edx,frontend_pointer_y(%rip)
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8d,%r15d
    mov frontend_ui_pointer@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
    test %eax,%eax
    jnz 9f
1:  mov %ebx,%edi
    mov %r12d,%esi
    mov %r13d,%edx
    mov %r14d,%ecx
    mov %r15d,%r8d
    mov frontend_pointer_hook(%rip),%rax
    test %rax,%rax
    jz 2f
    call *%rax
    test %eax,%eax
    jnz 9f
2:  mov frontend_ui_model_pointer@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    mov %ebx,%edi
    mov frontend_pointer_x(%rip),%esi
    mov frontend_pointer_y(%rip),%edx
    mov %r14d,%ecx
    mov %r15d,%r8d
    call *%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .data
.balign 8
.globl frontend_pointer_hook,frontend_pointer_x,frontend_pointer_y
frontend_pointer_hook: .quad 0
frontend_pointer_x: .long 0
frontend_pointer_y: .long 0

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_input_begin:
.Li_output: .skip 8
.Li_capacity: .skip 8
.Li_position: .skip 8
.Li_length: .skip 4
.Li_code: .skip 4
.Li_final: .skip 4
.Li_function: .skip 4
.Li_dead: .skip 4
.Li_dead_space: .skip 4
.Li_buffer: .skip 128
.Li_digits: .skip 16
.Lhot_extra_input_end:
.if .Lhot_extra_input_end-.Lhot_extra_input_begin != 192
.error "hot input span changed"
.endif
