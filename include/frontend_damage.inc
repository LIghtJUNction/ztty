# Damage describes only pixels defined by this paint. The X11 backend may
# discard its CPU image after sending these regions; clean panes stay on the
# server pixmap. This file is included after raster.inc.
#
# begin(root) defaults to a fully painted root for non-workspace renderers.
# reset() lets a retained workspace report exactly the regions it repainted.
# surface(subsurface) records its clipped root-relative rectangle before paint.
# An optional one-frame prepare hook receives each new validated rectangle;
# it must return zero. Begin/end/error clear the hook, and reset preserves it.
# end() disables recording and returns the sticky error, preserving the list.
# All functions return 0 or -errno. A failed frame must never be uploaded.
.equ FRONTEND_DAMAGE_CAPACITY,64
.section .text
.globl frontend_damage_begin,frontend_damage_reset,frontend_damage_surface
.globl frontend_damage_end,frontend_damage_count,frontend_damage_rects
.globl frontend_damage_error,frontend_damage_prepare_hook

frontend_damage_begin:
    movq $0,frontend_damage_prepare_hook(%rip)
    movl $0,.Lfd_active(%rip)
    movl $0,.Lfd_full(%rip)
    movl $0,frontend_damage_count(%rip)
    movl $0,frontend_damage_error(%rip)
    test %rdi,%rdi
    jz .Lfd_invalid
    mov R_PIXELS(%rdi),%rdx
    test %rdx,%rdx
    jz .Lfd_invalid
    test $3,%dl
    jnz .Lfd_invalid
    mov R_WIDTH(%rdi),%r8d
    test %r8d,%r8d
    jle .Lfd_invalid
    mov R_HEIGHT(%rdi),%r9d
    test %r9d,%r9d
    jle .Lfd_invalid
    mov R_STRIDE(%rdi),%r10d
    test $3,%r10d
    jnz .Lfd_invalid
    mov %r8d,%eax
    shl $2,%rax
    cmp %rax,%r10
    jb .Lfd_invalid
    mov %r10,%rax
    imul %r9,%rax
    add %rdx,%rax
    jc .Lfd_invalid
    mov %rdx,.Lfd_pixels(%rip)
    mov %r8d,.Lfd_width(%rip)
    mov %r9d,.Lfd_height(%rip)
    mov %r10d,.Lfd_stride(%rip)
    movq $0,frontend_damage_rects(%rip)
    mov %r8d,frontend_damage_rects+8(%rip)
    mov %r9d,frontend_damage_rects+12(%rip)
    movl $1,frontend_damage_count(%rip)
    movl $1,.Lfd_full(%rip)
    movl $1,.Lfd_active(%rip)
    xor %eax,%eax
    ret

frontend_damage_reset:
    cmpl $0,.Lfd_active(%rip)
    je .Lfd_ok
    movl $0,frontend_damage_count(%rip)
    movl $0,.Lfd_full(%rip)
    mov frontend_damage_error(%rip),%eax
    ret

frontend_damage_surface:
    cmpl $0,.Lfd_active(%rip)
    je .Lfd_ok
    mov frontend_damage_error(%rip),%eax
    test %eax,%eax
    jnz .Lfd_return
    test %rdi,%rdi
    jz .Lfd_invalid
    mov R_WIDTH(%rdi),%r8d
    test %r8d,%r8d
    js .Lfd_invalid
    jz .Lfd_ok
    mov R_HEIGHT(%rdi),%r9d
    test %r9d,%r9d
    js .Lfd_invalid
    jz .Lfd_ok
    mov R_STRIDE(%rdi),%ecx
    cmp .Lfd_stride(%rip),%ecx
    jne .Lfd_invalid
    mov R_PIXELS(%rdi),%rax
    sub .Lfd_pixels(%rip),%rax
    jc .Lfd_invalid
    xor %edx,%edx
    div %rcx
    mov .Lfd_height(%rip),%r11d
    cmp %r11,%rax
    jae .Lfd_invalid
    test $3,%dl
    jnz .Lfd_invalid
    shr $2,%edx
    cmp .Lfd_width(%rip),%edx
    jae .Lfd_invalid
    mov %eax,%ecx
    mov .Lfd_width(%rip),%eax
    sub %edx,%eax
    cmp %eax,%r8d
    cmova %eax,%r8d
    mov .Lfd_height(%rip),%eax
    sub %ecx,%eax
    cmp %eax,%r9d
    cmova %eax,%r9d
    cmpl $0,.Lfd_full(%rip)
    jne .Lfd_ok
    test %edx,%edx
    jnz .Lfd_append
    test %ecx,%ecx
    jnz .Lfd_append
    cmp .Lfd_width(%rip),%r8d
    jne .Lfd_append
    cmp .Lfd_height(%rip),%r9d
    jne .Lfd_append
    # A genuinely repainted root covers every earlier/later pane report.
    movl $0,frontend_damage_count(%rip)
    movl $1,.Lfd_full(%rip)
.Lfd_append:
    mov frontend_damage_count(%rip),%eax
    cmp $FRONTEND_DAMAGE_CAPACITY,%eax
    jae .Lfd_full_error
    shl $4,%eax
    lea frontend_damage_rects(%rip),%rdi
    add %rax,%rdi
    mov %edx,0(%rdi)
    mov %ecx,4(%rdi)
    mov %r8d,8(%rdi)
    mov %r9d,12(%rdi)
    incl frontend_damage_count(%rip)
    mov frontend_damage_prepare_hook(%rip),%rax
    test %rax,%rax
    jz .Lfd_ok
    jmp *%rax
.Lfd_ok:
    xor %eax,%eax
.Lfd_return:
    ret
.Lfd_full_error:
    mov $-28,%eax
    jmp .Lfd_error
.Lfd_invalid:
    mov $-22,%eax
.Lfd_error:
    movq $0,frontend_damage_prepare_hook(%rip)
    mov %eax,frontend_damage_error(%rip)
    ret

frontend_damage_end:
    movq $0,frontend_damage_prepare_hook(%rip)
    movl $0,.Lfd_active(%rip)
    mov frontend_damage_error(%rip),%eax
    ret

.section .bss
.balign 16
frontend_damage_rects: .skip FRONTEND_DAMAGE_CAPACITY*16
frontend_damage_count: .skip 4
frontend_damage_error: .skip 4
.Lfd_active: .skip 4
.Lfd_full: .skip 4
.Lfd_pixels: .skip 8
.Lfd_width: .skip 4
.Lfd_height: .skip 4
.Lfd_stride: .skip 4
.balign 8
frontend_damage_prepare_hook: .skip 8
