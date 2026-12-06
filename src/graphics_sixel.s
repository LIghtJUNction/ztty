# Sixel framing and cursor/scene integration; pixel decoding is in sixel.s.
.include "graphics.inc"
.section .text
.global gfx_sixel
gfx_sixel:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    xor %ebx,%ebx
    xor %r14d,%r14d
    xor %r15d,%r15d
    xor %eax,%eax
1:  cmp %r13,%r12
    jae .Lgs_done
    movzbl (%r12),%edx
    inc %r12
    cmp $'q',%edx
    je 4f
    cmp $';',%edx
    je 3f
    cmp $32,%edx
    jb 1b
    sub $'0',%edx
    cmp $9,%edx
    ja .Lgs_done
    imul $10,%eax,%eax
    add %edx,%eax
    cmp $65535,%eax
    ja .Lgs_done
    jmp 1b
3:  test %ebx,%ebx
    jnz 31f
    mov %eax,%r14d
31: cmp $1,%ebx
    jne 32f
    mov %eax,%r15d
32: inc %ebx
    cmp $2,%ebx
    ja .Lgs_done
    xor %eax,%eax
    jmp 1b
4:  test %ebx,%ebx
    jnz 41f
    mov %eax,%r14d
41: cmp $1,%ebx
    jne 42f
    mov %eax,%r15d
42: mov %r12,%rdi
    mov %r13,%rsi
    sub %r12,%rsi
    lea gfx_decoded(%rip),%rdx
    mov term_bg(%rip),%ecx
    mov %r14d,%r8d
    xor %r9d,%r9d
    cmp $1,%r15d
    sete %r9b
    mov term_sixel_private(%rip),%eax
    and $1,%eax
    shl $1,%eax
    or %eax,%r9d
    call z_sixel_decode
    test %eax,%eax
    js .Lgs_free
    cmpq $0,gfx_decoded(%rip)
    je .Lgs_done
    # Validate slot capacity before ownership changes.
    mov term_alt_active(%rip),%eax
    and $1,%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rdx
    add %rax,%rdx
    mov $512,%ecx
5:  cmpl $0,GP_USED(%rdx)
    je 6f
    add $GP_SIZE,%rdx
    dec %ecx
    jnz 5b
    jmp .Lgs_free
6:  lea gfx_decoded(%rip),%rdi
    xor %esi,%esi
    xor %edx,%edx
    call gfx_install
    test %eax,%eax
    js .Lgs_free
    mov %eax,%r12d
    imul $GI_SIZE,%r12,%rax
    lea gfx_images(%rip),%rbx
    add %rax,%rbx
    movl $3,GI_ANONYMOUS(%rbx)
    call gfx_scene
    incl G_SCENE_SIXELS(%rax)
    # Count live source pixels once; erase can release an exhausted image.
    mov GI_PIXELS(%rbx),%rdi
    mov GI_BYTES(%rbx),%rcx
    shr $2,%rcx
    xor %edx,%edx
7:  cmpb $0,3(%rdi)
    je 71f
    inc %edx
71: add $4,%rdi
    dec %rcx
    jnz 7b
    mov %edx,GI_FIRST_FRAME(%rbx)
    lea gfx_new_placement(%rip),%rdi
    mov %rdi,%r13
    xor %eax,%eax
    mov $GP_SIZE/8,%ecx
    rep stosq
    movl $1,GP_USED(%r13)
    movl $1,GP_FLAGS(%r13)
    movl $-1,GP_Z(%r13)
    mov term_alt_active(%rip),%eax
    mov %eax,GP_SCENE(%r13)
    mov GI_WIDTH(%rbx),%eax
    mov %eax,GP_SW(%r13)
    mov GI_HEIGHT(%rbx),%eax
    mov %eax,GP_SH(%r13)
    mov gfx_decoded+24(%rip),%eax
    mov %eax,GP_SCALE_Y(%r13)
    cmpl $0,term_sixel_display(%rip)
    jne 8f
    mov term_cursor_x(%rip),%eax
    mov %eax,GP_COL(%r13)
    mov term_cursor_y(%rip),%eax
    mov %eax,GP_ROW(%r13)
8:  mov %r13,%rdi
    call gfx_geometry
    mov %eax,(%rsp)
    mov %edx,4(%rsp)
    mov %r12d,%edi
    xor %esi,%esi
    call gfx_place
    test %eax,%eax
    js .Lgs_done
    mov (%rsp),%eax
    mov term_cell_width(%rip),%ecx
    lea -1(%rax,%rcx),%eax
    xor %edx,%edx
    div %ecx
    mov %eax,%r12d
    mov 4(%rsp),%eax
    mov term_cell_height(%rip),%ecx
    lea -1(%rax,%rcx),%eax
    xor %edx,%edx
    div %ecx
    mov %eax,%esi
    mov %r12d,%edi
    mov $1,%edx
    call term_image_advance
    jmp .Lgs_done
.Lgs_free:
    call gfx_free_decoded
.Lgs_done:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .note.GNU-stack,"",@progbits
