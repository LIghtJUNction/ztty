# XKB keyboard types and detectable repeat, decoded directly from X11 wire.
.section .text
.extern xkb_load_x11,xkb_update,xkb_key,xkb_base_unicode,xkb_shifted_unicode
.Lxkb_map_request:
    lea .Lrequest(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    mov .Lxkb_opcode(%rip),%eax
    mov %al,.Lrequest(%rip)
    movb $8,.Lrequest+1(%rip)
    movw $7,.Lrequest+2(%rip)
    movw $0x100,.Lrequest+4(%rip)
    movw $7,.Lrequest+6(%rip)
    lea .Lrequest(%rip),%rdi
    mov $28,%esi
    call .Lemit
    test %rax,%rax
    js 1f
    mov .Lsequence(%rip),%ax
    mov %ax,.Lxkb_map_sequence(%rip)
    movl $1,.Lxkb_map_pending(%rip)
    xor %eax,%eax
1:  ret

.Lxkb_setup:
    movl $0,.Lxkb_ready(%rip)
    movl $0x00050062,.Lrequest(%rip)
    movl $9,.Lrequest+4(%rip)
    movabs $0x52414f4259454b58,%rax # XKEYBOAR
    mov %rax,.Lrequest+8(%rip)
    movl $0x44,.Lrequest+16(%rip)
    lea .Lrequest(%rip),%rdi
    mov $20,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 8f
    cmpb $0,.Lreplybuf+8(%rip)
    je 8f
    movzbl .Lreplybuf+9(%rip),%eax
    mov %eax,.Lxkb_opcode(%rip)
    movzbl .Lreplybuf+10(%rip),%eax
    mov %eax,.Lxkb_event(%rip)
    movl $0x00020000,.Lrequest(%rip)
    mov .Lxkb_opcode(%rip),%eax
    mov %al,.Lrequest(%rip)
    movl $1,.Lrequest+4(%rip)
    lea .Lrequest(%rip),%rdi
    mov $8,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 8f
    cmpb $0,.Lreplybuf+1(%rip)
    je 8f
    call .Lxkb_map_request
    test %rax,%rax
    js 8f
    call .Lreply
    test %rax,%rax
    js 8f
    lea .Lreplybuf(%rip),%rdi
    mov .Lreplybuf+4(%rip),%eax
    lea 32(,%rax,4),%rsi
    call xkb_load_x11
    test %rax,%rax
    js 8f
    movl $0,.Lxkb_map_pending(%rip)
    movl $1,.Lxkb_ready(%rip)
    # Request server repeats as repeated presses, with one final release.
    lea .Lrequest(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    mov .Lxkb_opcode(%rip),%eax
    mov %al,.Lrequest(%rip)
    movb $21,.Lrequest+1(%rip)
    movw $7,.Lrequest+2(%rip)
    movw $0x100,.Lrequest+4(%rip)
    movl $17,.Lrequest+8(%rip)
    movl $17,.Lrequest+12(%rip)
    lea .Lrequest(%rip),%rdi
    mov $28,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 8f
    # Receive keyboard-map changes. Group/modifier state comes with key events.
    movl $0x00040100,.Lrequest(%rip)
    mov .Lxkb_opcode(%rip),%eax
    mov %al,.Lrequest(%rip)
    movw $0x100,.Lrequest+4(%rip)
    movw $3,.Lrequest+6(%rip)
    movw $0,.Lrequest+8(%rip)
    movw $3,.Lrequest+10(%rip)
    movw $7,.Lrequest+12(%rip)
    movw $7,.Lrequest+14(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    call .Lemit
    xor %eax,%eax
    ret
8:  movl $0,.Lxkb_map_pending(%rip)
    movl $0,.Lxkb_ready(%rip)
    movl $0,x11_last_error(%rip)
    xor %eax,%eax
    ret

.Lxkb_changed:
    cmpl $0,.Lxkb_ready(%rip)
    je 2f
    cmpl $0,.Lxkb_map_pending(%rip)
    jne 1f
    jmp .Lxkb_map_request
1:  movl $1,.Lxkb_map_again(%rip)
2:  xor %eax,%eax
    ret

.Lxkb_reply: # rdi reply; returns1 when handled,0 for other reply sequences
    cmpl $0,.Lxkb_map_pending(%rip)
    je 8f
    mov .Lxkb_map_sequence(%rip),%ax
    cmp 2(%rdi),%ax
    jne 8f
    movl $0,.Lxkb_map_pending(%rip)
    mov 4(%rdi),%eax
    lea 32(,%rax,4),%rsi
    call xkb_load_x11
    test %rax,%rax
    js 7f
    cmpl $0,.Lxkb_map_again(%rip)
    je 1f
    movl $0,.Lxkb_map_again(%rip)
    call .Lxkb_map_request
1:  mov $1,%eax
    ret
7:  mov %eax,x11_last_error(%rip)
    orl $X11_CLOSE,.Levent_flags(%rip)
    jmp 1b
8:  xor %eax,%eax
    ret
.section .bss
.Lxkb_opcode: .skip 4
.Lxkb_event: .skip 4
.Lxkb_ready: .skip 4
.Lxkb_map_pending: .skip 4
.Lxkb_map_again: .skip 4
.Lxkb_map_sequence: .skip 4
