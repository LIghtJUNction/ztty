.section .text
.globl x11_clipboard_get,x11_clipboard_set,x11_clipboard_cancel
.extern frontend_clipboard_complete,frontend_read_only
# get(kind,request_id), set(kind,data,len); kinds0CLIPBOARD,1PRIMARY.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
x11_clipboard_get:
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    cmp $1,%edi
    ja 8f
    cmpl $0,.Lpaste_state(%rip)
    jne 6f
    cmpl $0,x11_paste_pending(%rip)
    jne 6f
    cmpl $0,.Lclip_api_active(%rip)
    jne 6f
    mov %edi,.Lclip_api_kind(%rip)
    mov %rsi,.Lclip_api_id(%rip)
    movl $1,.Lclip_api_active(%rip)
    test %edi,%edi
    jnz 1f
    mov .Latom_clipboard(%rip),%edi
    jmp 2f
1:  mov $1,%edi
2:  call .Lpaste_start
    test %rax,%rax
    jns 9f
    movl $0,.Lclip_api_active(%rip)
9:  ret
6:  mov $-11,%rax
    ret
7:  mov $-1,%rax
    ret
8:  mov $-22,%rax
    ret

x11_clipboard_set:
    push %rbx
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    cmp $1,%edi
    ja 8f
    cmp $4194304,%rdx
    ja 81f
    mov %edi,%ebx
    mov %rdx,%rcx
    test %ebx,%ebx
    jnz 1f
    lea .Lclipboard_text(%rip),%rdi
    mov %edx,.Lclipboard_length(%rip)
    rep movsb
    mov .Latom_clipboard(%rip),%edi
    call .Lown_selection
    test %rax,%rax
    js 9f
    movl $1,.Lown_clipboard(%rip)
    jmp 2f
1:  lea .Lselection_text(%rip),%rdi
    mov %edx,.Lselection_length(%rip)
    rep movsb
    mov $1,%edi
    call .Lown_selection
    test %rax,%rax
    js 9f
    movl $1,.Lown_primary(%rip)
2:  call .Lflush
    jmp 9f
7:  mov $-1,%rax
    jmp 9f
8:  mov $-22,%rax
    jmp 9f
81: mov $-7,%rax
9:  pop %rbx
    ret

.Lclip_api_ready:
    movl $0,.Lclip_api_active(%rip)
    movl $0,.Lpaste_state(%rip)
    movl $0,x11_paste_pending(%rip)
    mov .Lclip_api_id(%rip),%rdi
    mov .Lclip_api_kind(%rip),%esi
    lea .Lpaste_text(%rip),%rdx
    mov .Lpaste_length(%rip),%ecx
    xor %r8d,%r8d
    call frontend_clipboard_complete
    movl $0,.Lpaste_length(%rip)
    xor %eax,%eax
    ret

.popsection # remaining optional function placement
.Lclip_api_tick:
    cmpl $0,.Lclip_api_active(%rip)
    je 9f
    cmpl $0,.Lpaste_state(%rip)
    jne 9f
    movslq x11_clipboard_status(%rip),%r8
    test %r8,%r8
    js 1f
    mov $-125,%r8
1:  movl $0,.Lclip_api_active(%rip)
    movl $0,x11_clipboard_status(%rip)
    mov .Lclip_api_id(%rip),%rdi
    mov .Lclip_api_kind(%rip),%esi
    xor %edx,%edx
    xor %ecx,%ecx
    jmp frontend_clipboard_complete
9:  ret

# Cancel only the matching program query; manual paste and other IDs survive.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
x11_clipboard_cancel:
    cmpl $0,.Lclip_api_active(%rip)
    je 9f
    cmp .Lclip_api_id(%rip),%rdi
    jne 9f
    movl $0,.Lclip_api_active(%rip)
    movl $0,.Lpaste_state(%rip)
    movl $0,.Lpaste_length(%rip)
    movl $0,.Lpaste_offset(%rip)
    movl $0,x11_paste_pending(%rip)
    movl $0,x11_clipboard_status(%rip)
    call .Ldelete_paste_property
9:  xor %eax,%eax
    ret
.popsection # remaining optional function placement
.section .bss
.Lclip_api_active: .skip 4
.Lclip_api_kind: .skip 4
.balign 8
.Lclip_api_id: .skip 8
