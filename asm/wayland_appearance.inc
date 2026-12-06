# Native surface services: private software cursor, OSC title, optional KWin
# blur region. Unsupported compositor extensions do not create fake resources.
.section .text
.Lw_cursor_set:
    push %rbx
    push %r12
    push %r13
    cmpl $0,.Lw_pointer(%rip)
    je 9f
    cmpl $0,.Lw_cursor_surface(%rip)
    jne 3f
    mov $WT_SURFACE,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_cursor_surface(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_compositor(%rip),%edi
    xor %esi,%esi
    mov $12,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    mov .Lw_width(%rip),%r12d
    mov .Lw_height(%rip),%r13d
    movl $24,.Lw_width(%rip)
    movl $24,.Lw_height(%rip)
    lea .Lw_cursor_buffer(%rip),%rdi
    call .Lw_new_buffer
    mov %r12d,.Lw_width(%rip)
    mov %r13d,.Lw_height(%rip)
    test %rax,%rax
    js 9f
    mov .Lw_cursor_buffer(%rip),%rdi
    mov $24*24,%ecx
    xor %eax,%eax
    rep stosl
    # Black outline with a white one-pixel stem and caps remains visible on
    # both opaque and transparent terminal backgrounds.
    mov .Lw_cursor_buffer(%rip),%rbx
    mov $3,%r12d
1:  cmp $21,%r12d
    jae 3f
    mov $10,%r13d
    cmp $5,%r12d
    jb 101f
    cmp $19,%r12d
    jb 102f
101: mov $7,%r13d
102: mov $14,%edx
    cmp $5,%r12d
    jb 103f
    cmp $19,%r12d
    jb 104f
103: mov $17,%edx
104: imul $24,%r12d,%eax
    lea (%rbx,%rax,4),%rdi
2:  mov $0xff000000,%eax
    cmp $12,%r13d
    jne 201f
    cmp $4,%r12d
    jb 202f
    cmp $20,%r12d
    jae 202f
    mov $0xffffffff,%eax
201: cmp $4,%r12d
    je 203f
    cmp $19,%r12d
    jne 202f
203: cmp $8,%r13d
    jb 202f
    cmp $16,%r13d
    jae 202f
    mov $0xffffffff,%eax
202: mov %eax,(%rdi,%r13,4)
    inc %r13d
    cmp %edx,%r13d
    jb 2b
    inc %r12d
    jmp 1b
3:  cmpl $0,.Lw_cursor_buffer+24(%rip)
    je 9f
    mov .Lw_serial(%rip),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_cursor_surface(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    movl $12,.Lw_request+16(%rip)
    movl $12,.Lw_request+20(%rip)
    mov .Lw_pointer(%rip),%edi
    xor %esi,%esi
    mov $24,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    cmpl $0,.Lw_cursor_committed(%rip)
    jne 9f
    mov .Lw_cursor_buffer+24(%rip),%eax
    mov %eax,.Lw_request+8(%rip)
    movq $0,.Lw_request+12(%rip)
    mov .Lw_cursor_surface(%rip),%edi
    mov $1,%esi
    mov $20,%edx
    call .Lw_request_emit
    movq $0,.Lw_request+8(%rip)
    movl $24,.Lw_request+16(%rip)
    movl $24,.Lw_request+20(%rip)
    mov .Lw_cursor_surface(%rip),%edi
    mov $2,%esi
    mov $24,%edx
    call .Lw_request_emit
    mov .Lw_cursor_surface(%rip),%edi
    mov $6,%esi
    mov $8,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    movl $1,.Lw_cursor_committed(%rip)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_cursor_close:
    lea .Lw_cursor_buffer(%rip),%rdi
    jmp .Lw_buffer_destroy

.Lw_title_tick:
    cmpl $0,.Lw_toplevel(%rip)
    je 9f
    cmpb $0,term_title(%rip)
    je 9f
    lea term_title(%rip),%rsi
    lea .Lw_title_last(%rip),%rdi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    cmp (%rdi,%rcx),%al
    jne 2f
    test %eax,%eax
    jz 9f
    inc %ecx
    cmp $255,%ecx
    jb 1b
    ret
2:  mov $256,%ecx
    rep movsb
    movb $0,.Lw_title_last+255(%rip)
    mov .Lw_toplevel(%rip),%edi
    mov $2,%esi
    lea .Lw_title_last(%rip),%rdx
    jmp .Lw_string_request
9:  ret

.Lw_blur_tick:
    cmpl $0,.Lw_blur_manager(%rip)
    je 9f
    cmpl $0,.Lw_surface(%rip)
    je 9f
    cmpl $0,frontend_blur(%rip)
    je 5f
    cmpl $0,.Lw_blur(%rip)
    jne 9f
    mov $WT_BLUR,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_blur(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_surface(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_blur_manager(%rip),%edi
    xor %esi,%esi
    mov $16,%edx
    call .Lw_request_emit
    movl $0,.Lw_request+8(%rip) # Null region = entire surface.
    mov .Lw_blur(%rip),%edi
    mov $1,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov .Lw_blur(%rip),%edi
    xor %esi,%esi
    mov $8,%edx
    jmp .Lw_request_emit
5:  cmpl $0,.Lw_blur(%rip)
    je 9f
    mov .Lw_surface(%rip),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_blur_manager(%rip),%edi
    mov $1,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov .Lw_blur(%rip),%edi
    mov $2,%esi
    mov $8,%edx
    call .Lw_request_emit
    movl $0,.Lw_blur(%rip)
9:  ret
