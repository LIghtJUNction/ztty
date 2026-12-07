.include "config.inc"
.include "actions.inc"
.section .text
.global cfg_binding,cfg_plugin

# Mutable CHORD = ACTION; return0 or -EINVAL. Repeated chords replace in place.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
cfg_binding:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,(%rsp)
    xor %edx,%edx
1:  movzbl (%rdi),%eax
    test %eax,%eax
    jz 2f
    cmp $'=',%eax
    jne 11f
    mov %rdi,%rdx
11: inc %rdi
    jmp 1b
2:  test %rdx,%rdx
    jz .Lcb_bad
    movb $0,(%rdx)
    lea 1(%rdx),%rdi
    call cfg_trim
    mov %rdi,%r12
    mov $1,%r13d
.Lcb_action:
    mov %r13d,%edi
    call config_action_name
    test %rax,%rax
    jz .Lcb_bad
    mov %rax,%rsi
    mov %r12,%rdi
    call str_eq
    test %eax,%eax
    jnz .Lcb_keys
    inc %r13d
    jmp .Lcb_action
.Lcb_keys:
    xor %r14d,%r14d
    xor %r15d,%r15d
.Lcb_part:
    mov %rbx,%r12
3:  movzbl (%r12),%eax
    test %eax,%eax
    jz 4f
    cmp $'+',%eax
    je 4f
    inc %r12
    jmp 3b
4:  mov %eax,4(%rsp)
    movb $0,(%r12)
    inc %r12
    mov %rbx,%rdi
    call cfg_trim
    mov %rdi,%rbx
    lea cb_mod_table(%rip),%rcx
    xor %edx,%edx
.Lcb_mod:
    cmp $4,%edx
    jae .Lcb_symbol
    mov %edx,8(%rsp)
    movslq (%rcx,%rdx,8),%rsi
    add %rcx,%rsi
    mov %rbx,%rdi
    call str_eq
    lea cb_mod_table(%rip),%rcx
    mov 8(%rsp),%edx
    test %eax,%eax
    jnz .Lcb_modifier
    inc %edx
    jmp .Lcb_mod
.Lcb_modifier:
    mov 4(%rcx,%rdx,8),%eax
    test %r14d,%eax
    jnz .Lcb_bad
    or %eax,%r14d
    jmp .Lcb_next
.Lcb_symbol:
    test %r15,%r15
    jnz .Lcb_bad
    cmpl $0,(%rsp)
    jne .Lcb_mouse
    cmpb $0,1(%rbx)
    jne .Lcb_named
    movzbl (%rbx),%edi
    cmp $33,%edi
    jb .Lcb_bad
    cmp $126,%edi
    ja .Lcb_bad
    call cfg_canonical
    mov %rdi,%r15
    jmp .Lcb_next
.Lcb_named:
    lea cb_key_table(%rip),%rcx
    mov %rcx,%rdx
.Lcb_find_key:
    cmpl $0,(%rdx)
    je .Lcb_function
    mov %rdx,8(%rsp)
    movslq (%rdx),%rsi
    add %rcx,%rsi
    mov %rbx,%rdi
    call str_eq
    mov 8(%rsp),%rdx
    lea cb_key_table(%rip),%rcx
    test %eax,%eax
    jnz 5f
    add $8,%rdx
    jmp .Lcb_find_key
5:  mov 4(%rdx),%r15d
    jmp .Lcb_next
.Lcb_function:
    cmpb $'f',(%rbx)
    jne .Lcb_bad
    lea 1(%rbx),%rdi
    call parse_uint
    cmp $1,%rax
    jb .Lcb_bad
    cmp $35,%rax
    ja .Lcb_bad
    cmpb $0,(%rdx)
    jne .Lcb_bad
    lea 0xffbd(%rax),%r15
    jmp .Lcb_next
.Lcb_mouse:
    cmpl $0x74747562,(%rbx)
    jne .Lcb_bad
    cmpw $0x6e6f,4(%rbx)
    jne .Lcb_bad
    lea 6(%rbx),%rdi
    call parse_uint
    cmp $1,%rax
    jb .Lcb_bad
    cmp $11,%rax
    ja .Lcb_bad
    cmpb $0,(%rdx)
    jne .Lcb_bad
    lea 0x10000000(%rax),%r15
.Lcb_next:
    cmpl $0,4(%rsp)
    je .Lcb_finish
    mov %r12,%rbx
    jmp .Lcb_part
.Lcb_finish:
    test %r15,%r15
    jz .Lcb_bad
    lea cfg_stage+CFG_BINDINGS(%rip),%rbx
    mov cfg_stage+CFG_BINDING_COUNT(%rip),%ecx
    xor %eax,%eax
6:  cmp %ecx,%eax
    jae 7f
    cmp (%rbx),%r15
    jne 61f
    cmp 8(%rbx),%r14d
    je 8f
61: add $16,%rbx
    inc %eax
    jmp 6b
7:  cmp $128,%ecx
    jae .Lcb_bad
    incl cfg_stage+CFG_BINDING_COUNT(%rip)
8:  mov %r15,(%rbx)
    mov %r14d,8(%rbx)
    mov %r13d,12(%rbx)
    xor %eax,%eax
    jmp .Lcb_return
.Lcb_bad:
    mov $-22,%eax
.Lcb_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# NAME=/absolute/path. The registration does not map or call executable code.
cfg_plugin:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rdi,%r12
1:  movzbl (%r12),%eax
    test %eax,%eax
    jz .Lcpb_bad
    cmp $32,%eax
    jb .Lcpb_bad
    cmp $127,%eax
    je .Lcpb_bad
    cmp $'=',%eax
    je 2f
    inc %r12
    jmp 1b
2:  movb $0,(%r12)
    lea 1(%r12),%rdi
    call cfg_trim
    mov %rdi,%r13
    cmpb $'/',(%rdi)
    jne .Lcpb_bad
    call str_len
    cmp $4096,%rax
    ja .Lcpb_bad
    mov %rax,%r14
    xor %ecx,%ecx
3:  cmp %r14,%rcx
    jae 4f
    movzbl (%r13,%rcx),%edx
    cmp $32,%edx
    jb .Lcpb_bad
    cmp $127,%edx
    je .Lcpb_bad
    cmp $0xc2,%edx
    jne 31f
    movzbl 1(%r13,%rcx),%edx
    sub $0x80,%edx
    cmp $31,%edx
    jbe .Lcpb_bad
31: inc %ecx
    jmp 3b
4:  mov %rbx,%rdi
    call cfg_trim
    mov %rdi,%rbx
    call str_len
    test %rax,%rax
    jz .Lcpb_bad
    cmp $32,%rax
    ja .Lcpb_bad
    mov %rax,%r15
    xor %ecx,%ecx
5:  movzbl (%rbx,%rcx),%eax
    mov %eax,%edx
    or $32,%edx
    sub $'a',%edx
    cmp $25,%edx
    jbe 6f
    test %ecx,%ecx
    jz .Lcpb_bad
    cmp $'-',%eax
    je 7f
    cmp $'_',%eax
    je 7f
    sub $'0',%eax
    cmp $9,%eax
    ja .Lcpb_bad
    jmp 7f
6:  add $'a',%edx
    mov %dl,(%rbx,%rcx)
7:  inc %ecx
    cmp %r15d,%ecx
    jb 5b
    lea cfg_stage+CFG_PLUGINS(%rip),%r12
    xor %r15d,%r15d
8:  cmp cfg_stage+CFG_PLUGIN_COUNT(%rip),%r15d
    jae 9f
    mov %rbx,%rdi
    mov %r12,%rsi
    call str_eq
    test %eax,%eax
    jnz 10f
    inc %r15d
    add $CFG_PLUGIN_SIZE,%r12
    jmp 8b
9:  cmp $8,%r15d
    jae .Lcpb_bad
    incl cfg_stage+CFG_PLUGIN_COUNT(%rip)
10: mov %rbx,%rdi
    call str_len
    lea 1(%rax),%rcx
    mov %rbx,%rsi
    mov %r12,%rdi
    rep movsb
    lea CFG_PLUGIN_PATH(%r12),%rdi
    mov %r13,%rsi
    lea 1(%r14),%rcx
    rep movsb
    xor %eax,%eax
    jmp .Lcpb_return
.Lcpb_bad:
    mov $-22,%eax
.Lcpb_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
.section .rodata
cb_mod_table:
    .long cb_ctrl-cb_mod_table,4,cb_shift-cb_mod_table,1
    .long cb_alt-cb_mod_table,8,cb_super-cb_mod_table,64
cb_ctrl: .asciz "ctrl"
cb_shift: .asciz "shift"
cb_alt: .asciz "alt"
cb_super: .asciz "super"
.macro cb_key label,symbol
    .long \label-cb_key_table,\symbol
.endm
cb_key_table:
    cb_key cb_enter,0xff0d
    cb_key cb_escape,0xff1b
    cb_key cb_tab,0xff09
    cb_key cb_backspace,0xff08
    cb_key cb_space,0x20
    cb_key cb_pageup,0xff55
    cb_key cb_pagedown,0xff56
    cb_key cb_left,0xff51
    cb_key cb_right,0xff53
    cb_key cb_up,0xff52
    cb_key cb_down,0xff54
    cb_key cb_home,0xff50
    cb_key cb_end,0xff57
    cb_key cb_plus,0x3d
    cb_key cb_equal,0x3d
    cb_key cb_minus,0x2d
    cb_key cb_kp_add,0xffab
    cb_key cb_kp_subtract,0xffad
    cb_key cb_kp_zero,0xffb0
    .long 0,0
cb_enter: .asciz "enter"
cb_escape: .asciz "escape"
cb_tab: .asciz "tab"
cb_backspace: .asciz "backspace"
cb_space: .asciz "space"
cb_pageup: .asciz "pageup"
cb_pagedown: .asciz "pagedown"
cb_left: .asciz "left"
cb_right: .asciz "right"
cb_up: .asciz "up"
cb_down: .asciz "down"
cb_home: .asciz "home"
cb_end: .asciz "end"
cb_plus: .asciz "plus"
cb_equal: .asciz "equal"
cb_minus: .asciz "minus"
cb_kp_add: .asciz "kp-add"
cb_kp_subtract: .asciz "kp-subtract"
cb_kp_zero: .asciz "kp-0"
.section .note.GNU-stack,"",@progbits
