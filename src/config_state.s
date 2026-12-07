# Pointer-free view appearance handoff. Parsing and all bounds checks precede
# installation; font availability is checked in the new-image validator.
.include "config.inc"
.equ CS_STATE,128
.equ CS_PATH,CS_STATE+CFG_SIZE
.equ CS_FONT,CS_PATH+4096
.equ CS_DISPLAY,CS_FONT+1032
.equ CS_TITLE,CS_DISPLAY+4096
.equ CS_PLUGINS,CS_TITLE+4096
.equ CS_SIZE,CS_PLUGINS+64*4144
.section .text
.global config_state_write,config_state_read
.weak frontend_init
config_state_write:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    lea cs_record(%rip),%rdi
    mov $CS_SIZE,%ecx
    xor %eax,%eax
    rep stosb
    movabs $0x313047464354545a,%rax
    mov %rax,cs_record(%rip)
    movl $CS_SIZE,cs_record+8(%rip)
    movl $1,cs_record+12(%rip)
.macro cs_write_q symbol,offset
    mov \symbol(%rip),%rax
    mov %rax,cs_record+\offset(%rip)
.endm
.macro cs_write_l symbol,offset
    mov \symbol(%rip),%eax
    mov %eax,cs_record+\offset(%rip)
.endm
    cs_write_q config_generation,16
    cs_write_l frontend_font_pixels,24
    cs_write_l frontend_font_base_pixels,28
    cs_write_l backend_choice,32
    cs_write_l run_mode,36
    cs_write_l display_explicit,40
    cs_write_l initial_history,44
    cs_write_l cfi_explicit,48
    cs_write_l cfg_cli_plugin_count,52
    lea cs_record+CS_STATE(%rip),%rdi
    lea config_state(%rip),%rsi
    mov $CFG_SIZE,%ecx
    rep movsb
    lea cs_record+CS_PATH(%rip),%rdi
    lea config_path(%rip),%rsi
    mov $4096,%edx
    call cs_copy
    test %eax,%eax
    js .Lcsw_return
.macro cs_pointer symbol,offset,capacity,flag
    mov \symbol(%rip),%rsi
    test %rsi,%rsi
    jz 1f
    movl $1,cs_record+\flag(%rip)
    lea cs_record+\offset(%rip),%rdi
    mov $\capacity,%edx
    call cs_copy
    test %eax,%eax
    js .Lcsw_return
1:
.endm
    cs_pointer window_title,CS_TITLE,4096,56
    cmpq $0,config_cli_path(%rip)
    setne cs_record+60(%rip)
    cs_pointer config_cli_font,CS_FONT,1025,64
    cs_pointer display_name,CS_DISPLAY,4096,68
    xor %r12d,%r12d
1:  cmp cs_record+52(%rip),%r12d
    jae 2f
    cmp $64,%r12d
    jae .Lcsw_bad
    lea cfg_cli_plugins(%rip),%rax
    mov (%rax,%r12,8),%rsi
    imul $4144,%r12,%rax
    lea cs_record+CS_PLUGINS(%rip),%rdi
    add %rax,%rdi
    mov $4141,%edx
    call cs_copy
    test %eax,%eax
    js .Lcsw_return
    inc %r12d
    jmp 1b
2:  mov %ebx,%edi
    lea cs_record(%rip),%rsi
    mov $CS_SIZE,%edx
    call write_all
    jmp .Lcsw_return
.Lcsw_bad:
    mov $-22,%eax
.Lcsw_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
cs_copy: # bounded NUL-terminated source, preserves destination after NUL
    test %rsi,%rsi
    jz 2f
1:  test %edx,%edx
    jz 2f
    lodsb
    stosb
    dec %edx
    test %al,%al
    jnz 1b
    xor %eax,%eax
    ret
2:  mov $-22,%eax
    ret
cs_string: # ptr, capacity -> UTF8 length/-EINVAL
    push %rbx
    mov %rdi,%rbx
    xor %edx,%edx
1:  cmp %esi,%edx
    jae 2f
    cmpb $0,(%rdi,%rdx)
    je 3f
    inc %edx
    jmp 1b
2:  mov $-22,%eax
    pop %rbx
    ret
3:  push %rdx
    sub $8,%rsp
    mov %edx,%esi
    call clipboard_validate_utf8
    add $8,%rsp
    pop %rdx
    test %eax,%eax
    cmovns %edx,%eax
    pop %rbx
    ret

config_state_read:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    lea cs_record(%rip),%rsi
    mov $CS_SIZE,%edx
1:  mov %ebx,%edi
    xor %eax,%eax
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle .Lcsr_bad
    add %rax,%rsi
    sub %rax,%rdx
    jnz 1b
    movabs $0x313047464354545a,%rax
    cmp cs_record(%rip),%rax
    jne .Lcsr_bad
    cmpl $CS_SIZE,cs_record+8(%rip)
    jne .Lcsr_bad
    cmpl $1,cs_record+12(%rip)
    jne .Lcsr_bad
    cmpq $0,cs_record+16(%rip)
    je .Lcsr_bad
    mov cs_record+24(%rip),%eax
    sub $4,%eax
    cmp $252,%eax
    ja .Lcsr_bad
    mov cs_record+28(%rip),%eax
    sub $4,%eax
    cmp $252,%eax
    ja .Lcsr_bad
    cmpl $2,cs_record+32(%rip)
    ja .Lcsr_bad
    cmpl $1,cs_record+36(%rip)
    ja .Lcsr_bad
    cmpl $1,cs_record+40(%rip)
    ja .Lcsr_bad
    cmpl $1000000,cs_record+44(%rip)
    ja .Lcsr_bad
    cmpl $1,cs_record+48(%rip)
    ja .Lcsr_bad
    cmpl $64,cs_record+52(%rip)
    ja .Lcsr_bad
    lea cs_record+56(%rip),%rdi
    mov $4,%ecx
2:  cmpl $1,(%rdi)
    ja .Lcsr_bad
    add $4,%rdi
    dec %ecx
    jnz 2b
    mov $7,%ecx
3:  cmpq $0,(%rdi)
    jne .Lcsr_bad
    add $8,%rdi
    dec %ecx
    jnz 3b
    lea cs_record+CS_STATE(%rip),%r13
    mov %r13,%rdi
    mov $1025,%esi
    call cs_string
    test %eax,%eax
    jle .Lcsr_bad
    mov CFG_RENDERER(%r13),%eax
    test %eax,%eax
    je 4f
    cmp $2,%eax
    jne .Lcsr_bad
4:  cmpl $128,CFG_PADDING(%r13)
    ja .Lcsr_bad
    cmpl $100,CFG_OPACITY(%r13)
    ja .Lcsr_bad
    cmpl $1,CFG_BLUR(%r13)
    ja .Lcsr_bad
    cmpl $1,CFG_CURSOR_BLINK(%r13)
    ja .Lcsr_bad
    mov CFG_CURSOR_SHAPE(%r13),%eax
    dec %eax
    cmp $2,%eax
    ja .Lcsr_bad
    mov CFG_CURSOR_MS(%r13),%eax
    sub $100,%eax
    cmp $4900,%eax
    ja .Lcsr_bad
    lea cs_color_offsets(%rip),%rsi
    mov $5,%ecx
5:  mov (%rsi),%eax
    cmpl $0xffffff,(%r13,%rax)
    ja .Lcsr_bad
    add $4,%rsi
    dec %ecx
    jnz 5b
    lea CFG_PALETTE(%r13),%rdi
    mov $16,%ecx
6:  cmpl $0xffffff,(%rdi)
    ja .Lcsr_bad
    add $4,%rdi
    dec %ecx
    jnz 6b
    mov CFG_BINDING_COUNT(%r13),%ecx
    cmp $128,%ecx
    ja .Lcsr_bad
    lea CFG_BINDINGS(%r13),%rdi
7:  test %ecx,%ecx
    jz 8f
    cmpq $0,(%rdi)
    je .Lcsr_bad
    cmpq $0x1000000b,(%rdi)
    ja .Lcsr_bad
    testl $~77,8(%rdi)
    jnz .Lcsr_bad
    mov 12(%rdi),%eax
    dec %eax
    cmp $32,%eax
    ja .Lcsr_bad
    add $16,%rdi
    dec %ecx
    jmp 7b
8:  cmpl $8,CFG_PLUGIN_COUNT(%r13)
    ja .Lcsr_bad
    xor %r12d,%r12d
9:  cmp CFG_PLUGIN_COUNT(%r13),%r12d
    jae 10f
    imul $CFG_PLUGIN_SIZE,%r12,%rax
    lea CFG_PLUGINS(%r13,%rax),%rbx
    mov %rbx,%rdi
    mov $33,%esi
    call cs_string
    test %eax,%eax
    jle .Lcsr_bad
    cmpb $'/',CFG_PLUGIN_PATH(%rbx)
    jne .Lcsr_bad
    lea CFG_PLUGIN_PATH(%rbx),%rdi
    mov $4097,%esi
    call cs_string
    test %eax,%eax
    jle .Lcsr_bad
    inc %r12d
    jmp 9b
10:
.macro cs_validate offset,capacity
    lea cs_record+\offset(%rip),%rdi
    mov $\capacity,%esi
    call cs_string
    test %eax,%eax
    js .Lcsr_bad
.endm
    cs_validate CS_PATH,4096
    cs_validate CS_FONT,1025
    cs_validate CS_DISPLAY,4096
    cs_validate CS_TITLE,4096
    xor %r12d,%r12d
11: cmp cs_record+52(%rip),%r12d
    jae .Lcsr_install
    imul $4144,%r12,%rax
    lea cs_record+CS_PLUGINS(%rip),%rdi
    add %rax,%rdi
    mov $4141,%esi
    call cs_string
    test %eax,%eax
    jle .Lcsr_bad
    inc %r12d
    jmp 11b
.Lcsr_install:
    # Retain opaque bytes outside the active counts in version-1 handoffs.
    movl $1,cfg_stage_full(%rip)
    lea cfg_stage(%rip),%rdi
    mov %r13,%rsi
    mov $CFG_SIZE,%ecx
    rep movsb
    call config_commit
    test %eax,%eax
    js .Lcsr_return
    mov cs_record+24(%rip),%eax
    mov %eax,frontend_font_pixels(%rip)
    call frontend_font_reload
    test %eax,%eax
    js .Lcsr_return
    mov cs_record+28(%rip),%eax
    mov %eax,frontend_font_base_pixels(%rip)
    mov frontend_init@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 14f
    call *%rax
    test %eax,%eax
    js .Lcsr_return
14:
.macro cs_read_l symbol,offset
    mov cs_record+\offset(%rip),%eax
    mov %eax,\symbol(%rip)
.endm
    cs_read_l backend_choice,32
    cs_read_l run_mode,36
    cs_read_l display_explicit,40
    cs_read_l initial_history,44
    cs_read_l cfi_explicit,48
    cs_read_l cfg_cli_plugin_count,52
    mov cs_record+16(%rip),%rax
    mov %rax,config_generation(%rip)
    lea cs_live(%rip),%rdi
    lea cs_record(%rip),%rsi
    mov $CS_SIZE,%ecx
    rep movsb
    lea config_path(%rip),%rdi
    lea cs_record+CS_PATH(%rip),%rsi
    mov $4096,%ecx
    rep movsb
.macro cs_restore_pointer symbol,offset,flag
    xor %eax,%eax
    cmpl $0,cs_record+\flag(%rip)
    je 1f
    lea cs_live+\offset(%rip),%rax
1:  mov %rax,\symbol(%rip)
.endm
    cs_restore_pointer window_title,CS_TITLE,56
    cs_restore_pointer config_cli_path,CS_PATH,60
    cs_restore_pointer config_cli_font,CS_FONT,64
    cs_restore_pointer display_name,CS_DISPLAY,68
    xor %ecx,%ecx
12: cmp cs_record+52(%rip),%ecx
    jae 13f
    imul $4144,%rcx,%rax
    lea cs_live+CS_PLUGINS(%rip),%rdx
    add %rdx,%rax
    lea cfg_cli_plugins(%rip),%rdx
    mov %rax,(%rdx,%rcx,8)
    inc %ecx
    jmp 12b
13: call cfi_watch_setup
    xor %eax,%eax
    jmp .Lcsr_return
.Lcsr_bad:
    mov $-22,%eax
.Lcsr_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
cs_color_offsets: .long CFG_FG,CFG_BG,CFG_CURSOR_COLOR,CFG_SELECTION_FG,CFG_SELECTION_BG
.section .bss
.balign 16
cs_record: .skip CS_SIZE
cs_live: .skip CS_SIZE
.section .note.GNU-stack,"",@progbits
