.section .text
.globl wayland_clipboard_get,wayland_clipboard_set,wayland_clipboard_cancel
.extern frontend_clipboard_complete,frontend_read_only
wayland_clipboard_get:
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    cmp $1,%edi
    ja 8f
    cmpl $0,.Lw_receiving(%rip)
    jne 6f
    cmpl $0,wayland_paste_pending(%rip)
    jne 6f
    cmpl $0,.Lw_clip_api_active(%rip)
    jne 6f
    mov %edi,.Lw_clip_api_kind(%rip)
    mov %rsi,.Lw_clip_api_id(%rip)
    movl $1,.Lw_clip_api_active(%rip)
    call .Lw_paste
    test %rax,%rax
    jns 9f
    movl $0,.Lw_clip_api_active(%rip)
9:  ret

wayland_clipboard_cancel:
    cmpl $0,.Lw_clip_api_active(%rip)
    je 9f
    cmp .Lw_clip_api_id(%rip),%rdi
    jne 9f
    movl $0,.Lw_clip_api_active(%rip)
    cmpl $0,.Lw_receiving(%rip)
    je 1f
    mov .Lw_receive_fd(%rip),%edi
    mov $3,%eax
    syscall
1:  movl $0,.Lw_receiving(%rip)
    movl $0,.Lw_paste_length(%rip)
    movl $0,.Lw_paste_offset(%rip)
    movl $0,wayland_paste_pending(%rip)
    movl $0,wayland_clipboard_status(%rip)
9:  xor %eax,%eax
    ret
6:  mov $-11,%rax
    ret
7:  mov $-1,%rax
    ret
8:  mov $-22,%rax
    ret

wayland_clipboard_set:
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    cmp $1,%edi
    ja 8f
    cmp $WL_CLIP_CAP,%rdx
    ja 81f
    mov %edi,%r9d
    lea .Lw_selection_bytes(%rip),%rdi
    mov %edx,.Lw_clip_external_length(%rip)
    mov %rdx,%rcx
    rep movsb
    movl $1,.Lw_clip_external(%rip)
    mov %r9d,%edi
    jmp .Lw_copy
7:  mov $-1,%rax
    ret
8:  mov $-22,%rax
    ret
81: mov $-7,%rax
    ret

.Lw_clip_api_ready:
    movl $0,.Lw_clip_api_active(%rip)
    mov .Lw_clip_api_id(%rip),%rdi
    mov .Lw_clip_api_kind(%rip),%esi
    lea .Lw_paste_bytes(%rip),%rdx
    mov .Lw_paste_length(%rip),%ecx
    xor %r8d,%r8d
    call frontend_clipboard_complete
    movl $0,.Lw_paste_length(%rip)
    movl $0,.Lw_paste_offset(%rip)
    movl $0,wayland_paste_pending(%rip)
    xor %eax,%eax
    ret
.Lw_clip_api_tick:
    cmpl $0,.Lw_clip_api_active(%rip)
    je 9f
    cmpl $0,.Lw_receiving(%rip)
    jne 9f
    movslq wayland_clipboard_status(%rip),%r8
    test %r8,%r8
    js 1f
    mov $-125,%r8
1:  movl $0,.Lw_clip_api_active(%rip)
    movl $0,wayland_clipboard_status(%rip)
    mov .Lw_clip_api_id(%rip),%rdi
    mov .Lw_clip_api_kind(%rip),%esi
    xor %edx,%edx
    xor %ecx,%ecx
    jmp frontend_clipboard_complete
9:  ret
.section .bss
.Lw_clip_api_active: .skip 4
.Lw_clip_api_kind: .skip 4
.Lw_clip_external: .skip 4
.Lw_clip_external_length: .skip 4
.Lw_clip_api_id: .skip 8

.section .text
.weak frontend_ui_shutdown
.Lw_ui_hooks:
    lea .Lw_ui_wake(%rip),%rax
    mov %rax,frontend_wake_hook(%rip)
    lea .Lw_ui_copy(%rip),%rax
    mov %rax,frontend_copy_hook(%rip)
    lea .Lw_paste(%rip),%rax
    mov %rax,frontend_paste_hook(%rip)
    lea wayland_clipboard_set(%rip),%rax
    mov %rax,frontend_set_clipboard_hook(%rip)
    lea .Lw_ui_selection_text(%rip),%rax
    mov %rax,frontend_selection_text_hook(%rip)
    ret
.Lw_ui_copy:
    xor %edi,%edi
    jmp .Lw_copy
.Lw_ui_selection_text:
    cmpl $0,frontend_selection_valid(%rip)
    je 8f
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
    call .Lw_extract
    test %rax,%rax
    js 9f
    cmp %r12,%rax
    ja 7f
    mov %rbx,%rdi
    lea .Lw_selection_bytes(%rip),%rsi
    mov %eax,%ecx
    rep movsb
    jmp 9f
7:  mov $-28,%rax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
8:  xor %eax,%eax
    ret
.Lw_ui_hooks_clear:
    movq $0,frontend_wake_hook(%rip)
    movq $0,frontend_copy_hook(%rip)
    movq $0,frontend_paste_hook(%rip)
    movq $0,frontend_set_clipboard_hook(%rip)
    movq $0,frontend_selection_text_hook(%rip)
    mov frontend_ui_shutdown@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    jmp *%rax
9:  ret

.section .text
.Lw_ui_wake:
    movl $1,wayland_pending(%rip)
    ret
