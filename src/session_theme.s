.include "session.inc"
.include "session_view.inc"
.include "mcp_json.inc"
.include "config.inc"
.include "terminal.inc"
.section .text
.globl session_theme_json,session_theme_parse,session_theme_initial
.globl session_theme_update,session_theme_worker

session_theme_json:
    push %rbx
    lea .Lst_history(%rip),%rdi
    call json_z
    mov initial_history(%rip),%edi
    call json_u64
    lea .Lst_theme_field(%rip),%rdi
    call json_z
    mov config_state+CFG_FG(%rip),%edi
    call json_u64
    mov $44,%edi
    call json_byte
    mov config_state+CFG_BG(%rip),%edi
    call json_u64
    xor %ebx,%ebx
1:  mov $44,%edi
    call json_byte
    lea config_state+CFG_PALETTE(%rip),%rax
    mov (%rax,%rbx,4),%edi
    call json_u64
    inc %ebx
    cmp $16,%ebx
    jb 1b
    mov $93,%edi
    call json_byte
    pop %rbx
    ret

session_theme_parse:
    push %rbx
    push %r12
    sub $8,%rsp
    lea .Lst_defaults(%rip),%rsi
    lea .Lst_theme(%rip),%rdi
    mov $18,%ecx
    rep movsl
    mov session_request_root(%rip),%rdi
    lea .Lst_theme_key(%rip),%rsi
    call json_get
    test %rax,%rax
    je 3f
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne 4f
    cmpl $18,J_LENGTH(%rax)
    jne 4f
    mov J_CHILD(%rax),%rbx
    xor %r12d,%r12d
1:  mov %rbx,%rdi
    call json_uint
    test %edx,%edx
    jz 4f
    cmp $0xffffff,%rax
    ja 4f
    lea .Lst_theme(%rip),%rdx
    mov %eax,(%rdx,%r12,4)
    mov J_NEXT(%rbx),%rbx
    inc %r12d
    cmp $18,%r12d
    jb 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
session_theme_initial:
    mov .Lst_theme(%rip),%edi
    mov .Lst_theme+4(%rip),%esi
    lea .Lst_theme+8(%rip),%rdx
    jmp term_apply_theme

session_theme_update:
    push %rbx
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 4f
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    lea S_OWNER(%rbx),%rdi
    lea session_view_actor(%rip),%rsi
    call str_eq
    test %eax,%eax
    je 3f
    mov config_state+CFG_FG(%rip),%eax
    mov %eax,S_INPUT(%rbx)
    mov config_state+CFG_BG(%rip),%eax
    mov %eax,S_INPUT+4(%rbx)
    lea config_state+CFG_PALETTE(%rip),%rsi
    lea S_INPUT+8(%rbx),%rdi
    mov $16,%ecx
    rep movsl
    mov %rbx,%rdi
    mov $SESSION_CMD_THEME,%esi
    call session_request
3:  call session_view_unlock
4:  xor %eax,%eax
5:  pop %rbx
    ret
session_theme_worker:
    push %rbx
    mov %rdi,%rbx
    lea S_INPUT(%rbx),%rdx
    mov $18,%ecx
1:  cmpl $0xffffff,(%rdx)
    ja 3f
    add $4,%rdx
    loop 1b
    mov S_INPUT(%rbx),%edi
    mov S_INPUT+4(%rbx),%esi
    lea S_INPUT+8(%rbx),%rdx
    call term_apply_theme
    xor %eax,%eax
    pop %rbx
    ret
3:  mov $-22,%eax
    pop %rbx
    ret
.section .rodata
.Lst_history: .asciz ",\"history\":"
.Lst_theme_field: .asciz ",\"_theme\":["
.Lst_theme_key: .asciz "_theme"
.Lst_defaults:
    .long TERM_DEFAULT_FG,TERM_DEFAULT_BG
    .long 0x000000,0xcd3131,0x0dbc79,0xe5e510,0x2472c8,0xbc3fbc,0x11a8cd,0xe5e5e5
    .long 0x666666,0xf14c4c,0x23d18b,0xf5f543,0x3b8eea,0xd670d6,0x29b8db,0xffffff
.section .bss
.balign 8
    .skip 72 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_extra_theme_begin:
.Lst_theme: .skip 72
.Lhot_extra_theme_end:
.if .Lhot_extra_theme_end-.Lhot_extra_theme_begin != 72
.error "hot theme span changed"
.endif
