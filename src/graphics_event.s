# Scene lifetime follows terminal content, including history and screen swaps.
.include "graphics.inc"
.section .text
.global term_graphics_event,gfx_delete,gfx_collect
.global graphics_reflow_count,graphics_reflow_get,graphics_reflow_apply
.weak term_ui_reset

graphics_reflow_count:
    mov $1024,%eax
    ret
graphics_reflow_get:
    cmp $1024,%edi
    jae 2f
    imul $GP_SIZE,%rdi,%rax
    lea gfx_placements(%rip),%rdx
    add %rax,%rdx
    cmpl $0,GP_USED(%rdx)
    je 2f
    testl $6,GP_FLAGS(%rdx)
    jnz 2f
    mov GP_COL(%rdx),%rax
    mov %rax,(%rsi)
    mov GP_SCENE(%rdx),%eax
    mov %eax,8(%rsi)
    mov %edi,12(%rsi)
    movq $0,16(%rsi)
    xor %eax,%eax
    ret
2:  mov $-1,%eax
    ret
graphics_reflow_apply:
    cmp $1024,%edi
    jae 1f
    imul $GP_SIZE,%rdi,%rax
    lea gfx_placements(%rip),%rcx
    add %rax,%rcx
    cmp $0x80000000,%edx
    jne 2f
    movl $0,GP_USED(%rcx)
    ret
2:
    mov %esi,GP_COL(%rcx)
    mov %edx,GP_ROW(%rcx)
1:  ret

# edi=kind, esi=a, edx=b, ecx=c (see terminal/core hook contract).
term_graphics_event:
    cmpl $0,gfx_virtual_seen(%rip)
    je 0f
    incq gfx_text_revision(%rip)
0:
    cmp $1,%edi
    je 1f
    cmp $4,%edi
    je 1f
    mov term_alt_active(%rip),%eax
    imul $G_SCENE_SIZE,%rax,%rax
    lea gfx_scenes(%rip),%r8
    cmp $3,%edi
    je 7f
    cmpl $0,G_SCENE_COUNT(%r8,%rax)
    je .Lge_fast_return
    jmp 1f
7:
    cmpl $0,G_SCENE_SIXELS(%r8,%rax)
    je .Lge_fast_return
1:  push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    mov %esi,%r13d
    mov %edx,%r14d
    mov %ecx,%r15d
    cmp $1,%r12d
    je 9f
    cmp $4,%r12d
    jne 8f
9:  mov term_ui_reset@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 8f
    call *%rax
8:
    cmp $1,%r12d
    je .Lge_reset
    cmp $4,%r12d
    je .Lge_screen
    call gfx_scene
    cmpl $0,G_SCENE_COUNT(%rax)
    je .Lge_return
    cmp $2,%r12d
    je .Lge_scroll
    cmp $3,%r12d
    je .Lge_erase
    cmp $5,%r12d
    je .Lge_changed
    jmp .Lge_return
.Lge_screen:
    test %r14d,%r14d
    jz .Lge_changed
    xor %r13d,%r13d
.Lge_reset:
    mov term_alt_active(%rip),%r12d
    and $1,%r12d
    mov %r12d,%r14d
    inc %r14d
    test %r13d,%r13d
    jz 2f
    xor %r12d,%r12d
    mov $2,%r14d
2:  imul $G_SCENE_SIZE,%r12,%rax
    lea gfx_scenes(%rip),%rdi
    add %rax,%rdi
    call gfx_abort
    mov %r12d,%ebx
    shl $7,%ebx
    lea 128(%rbx),%r15d
3:  mov %ebx,%edi
    call gfx_clear_image
    inc %ebx
    cmp %r15d,%ebx
    jb 3b
    inc %r12d
    cmp %r14d,%r12d
    jb 2b
    jmp .Lge_changed
.Lge_scroll:
    test %r15d,%r15d
    jz .Lge_return
    xor %r12d,%r12d
    test %r13d,%r13d
    jnz 4f
    mov term_rows(%rip),%eax
    dec %eax
    cmp %r14d,%eax
    jne 4f
    test %r15d,%r15d
    js 4f
    cmpl $0,term_alt_active(%rip)
    jne 4f
    cmpl $0,term_scroll_history(%rip)
    je 4f
    call term_history_ensure
    mov $1,%r12d
4:  mov term_alt_active(%rip),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rbx
    add %rax,%rbx
    movl $512,ge_count(%rip)
5:  cmpl $0,GP_USED(%rbx)
    je 8f
    testl $6,GP_FLAGS(%rbx)
    jnz 8f
    test %r12d,%r12d
    jnz 6f
    mov GP_ROW(%rbx),%eax
    cmp %r13d,%eax
    jl 8f
    cmp %r14d,%eax
    jg 8f
6:  sub %r15d,GP_ROW(%rbx)
    test %r12d,%r12d
    jz 7f
    mov %rbx,%rdi
    call gfx_geometry
    mov GP_ROW(%rbx),%eax
    mov term_hist_count(%rip),%ecx
    add %r15d,%ecx
    cmp term_hist_capacity(%rip),%ecx
    cmova term_hist_capacity(%rip),%ecx
    add %ecx,%eax
    movslq %eax,%rax
    mov term_cell_height(%rip),%ecx
    imul %rcx,%rax
    mov GP_HEIGHT(%rbx),%edx
    add %rdx,%rax
    test %rax,%rax
    jg 8f
    jmp 71f
7:  mov GP_ROW(%rbx),%eax
    cmp %r13d,%eax
    jl 71f
    cmp %r14d,%eax
    jle 8f
71: movl $0,GP_USED(%rbx)
8:  add $GP_SIZE,%rbx
    decl ge_count(%rip)
    jnz 5b
    call gfx_prune
    call gfx_collect
    jmp .Lge_changed
.Lge_erase:
    mov %r13d,%eax
    and $65535,%eax
    mov term_cell_width(%rip),%ecx
    imul %rcx,%rax
    mov %rax,ge_left(%rip)
    mov %r13d,%eax
    shr $16,%eax
    mov term_cell_height(%rip),%ecx
    imul %rcx,%rax
    mov %rax,ge_top(%rip)
    mov %r14d,%eax
    and $65535,%eax
    mov term_cell_width(%rip),%ecx
    imul %rcx,%rax
    add ge_left(%rip),%rax
    mov %rax,ge_right(%rip)
    mov %r14d,%eax
    shr $16,%eax
    mov term_cell_height(%rip),%ecx
    imul %rcx,%rax
    add ge_top(%rip),%rax
    mov %rax,ge_bottom(%rip)
    mov term_alt_active(%rip),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rbx
    add %rax,%rbx
    movl $512,ge_count(%rip)
9:  cmpl $0,GP_USED(%rbx)
    je 91f
    testl $1,GP_FLAGS(%rbx)
    jz 91f
    mov %rbx,%rdi
    call gfx_erase_sixel
91: add $GP_SIZE,%rbx
    decl ge_count(%rip)
    jnz 9b
.Lge_changed:
    call gfx_dirty
.Lge_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
.Lge_fast_return:
    ret

# Clear whole intersecting source pixels at scaled edges, never Kitty data.
gfx_erase_sixel:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov %rdi,%rbx
    xor %esi,%esi
    call gfx_rect
    jc .Lerase_return
    mov %rax,%r12
    mov %rdx,%r13
    mov %r8d,%r14d
    mov %r9d,%r15d
    mov ge_left(%rip),%r10
    cmp %rax,%r10
    cmovl %rax,%r10
    mov ge_top(%rip),%r11
    cmp %rdx,%r11
    cmovl %rdx,%r11
    add %r8,%rax
    cmp ge_right(%rip),%rax
    cmovg ge_right(%rip),%rax
    cmp %r10,%rax
    jle .Lerase_return
    mov %rax,16(%rsp)
    add %r9,%rdx
    cmp ge_bottom(%rip),%rdx
    cmovg ge_bottom(%rip),%rdx
    cmp %r11,%rdx
    jle .Lerase_return
    mov %rdx,24(%rsp)
    mov %r10,%rax
    sub %r12,%rax
    mov GP_SW(%rbx),%ecx
    imul %rcx,%rax
    xor %edx,%edx
    div %r14
    add GP_SX(%rbx),%eax
    mov %eax,(%rsp)
    mov 16(%rsp),%rax
    sub %r12,%rax
    imul %rcx,%rax
    lea -1(%rax,%r14),%rax
    xor %edx,%edx
    div %r14
    add GP_SX(%rbx),%eax
    mov %eax,4(%rsp)
    mov %r11,%rax
    sub %r13,%rax
    mov GP_SH(%rbx),%ecx
    imul %rcx,%rax
    xor %edx,%edx
    div %r15
    add GP_SY(%rbx),%eax
    mov %eax,8(%rsp)
    mov 24(%rsp),%rax
    sub %r13,%rax
    imul %rcx,%rax
    lea -1(%rax,%r15),%rax
    xor %edx,%edx
    div %r15
    add GP_SY(%rbx),%eax
    mov %eax,12(%rsp)
    mov GP_IMAGE(%rbx),%r12d
    imul $GI_SIZE,%r12,%rax
    lea gfx_images(%rip),%r13
    add %rax,%r13
    mov 8(%rsp),%r14d
1:  mov %r14d,%eax
    mov GI_WIDTH(%r13),%ecx
    imul %rcx,%rax
    mov (%rsp),%edx
    add %rdx,%rax
    mov GI_PIXELS(%r13),%rdi
    lea (%rdi,%rax,4),%rdi
    mov 4(%rsp),%ecx
    sub (%rsp),%ecx
    jz 3f
2:  cmpb $0,3(%rdi)
    je 21f
    movl $0,(%rdi)
    decl GI_FIRST_FRAME(%r13)
21: add $4,%rdi
    dec %ecx
    jnz 2b
3:  inc %r14d
    cmp 12(%rsp),%r14d
    jb 1b
    cmpl $0,GI_FIRST_FRAME(%r13)
    jne 4f
    mov %r12d,%edi
    call gfx_clear_image
    jmp .Lerase_return
4:  mov gfx_generation(%rip),%eax
    incl gfx_generation(%rip)
    mov %eax,GI_GENERATION(%r13)
    lea gfx_content_revision(%rip),%rdx
    mov gfx_revision(%rip),%rax
    inc %rax
    mov %rax,(%rdx,%r12,8)
.Lerase_return:
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Garbage collect only anonymous images after their last placement vanished.
gfx_collect:
    push %rbx
    push %r12
    mov term_alt_active(%rip),%ebx
    shl $7,%ebx
    lea 128(%rbx),%r12d
1:  imul $GI_SIZE,%rbx,%rax
    lea gfx_images(%rip),%rdx
    add %rax,%rdx
    cmpl $0,GI_USED(%rdx)
    je 4f
    testl $1,GI_ANONYMOUS(%rdx)
    jz 4f
    lea gfx_placements(%rip),%rax
    mov $1024,%ecx
2:  cmpl $0,GP_USED(%rax)
    je 3f
    cmp GP_IMAGE(%rax),%ebx
    je 4f
3:  add $GP_SIZE,%rax
    dec %ecx
    jnz 2b
    mov %ebx,%edi
    call gfx_clear_image
4:  inc %ebx
    cmp %r12d,%ebx
    jb 1b
    pop %r12
    pop %rbx
    ret

gfx_delete:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov gfx_cmd+GC_d(%rip),%r13d
    or $32,%r13d
    cmp $'f',%r13d
    jne 11f
    call gfx_animation_delete
    jmp .Ldelete_return
11:
    lea gd_selectors(%rip),%rdx
1:  movzbl (%rdx),%eax
    test %eax,%eax
    jz .Ldelete_invalid
    inc %rdx
    cmp %r13d,%eax
    jne 1b
    lea gd_affected(%rip),%rdi
    xor %eax,%eax
    mov $32,%ecx
    rep stosq
    mov gfx_cmd+GC_i(%rip),%edi
    mov gfx_cmd+GC_I(%rip),%esi
    call gfx_find
    mov %eax,gd_image(%rip)
    mov gfx_cmd+GC_x(%rip),%r14d
    test %r14d,%r14d
    jz 2f
    dec %r14d
2:  mov gfx_cmd+GC_y(%rip),%r15d
    test %r15d,%r15d
    jz 3f
    dec %r15d
3:  cmp $'c',%r13d
    jne 4f
    mov term_cursor_x(%rip),%r14d
    mov term_cursor_y(%rip),%r15d
4:  mov term_cell_width(%rip),%eax
    imul %rax,%r14
    mov term_cell_height(%rip),%eax
    imul %rax,%r15
    mov term_alt_active(%rip),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rbx
    add %rax,%rbx
    mov $512,%r12d
.Ldelete_loop:
    cmpl $0,GP_USED(%rbx)
    je .Ldelete_next
    cmp $'i',%r13d
    je .Ldelete_id
    cmp $'n',%r13d
    je .Ldelete_id
    cmp $'r',%r13d
    je .Ldelete_range
    mov %rbx,%rdi
    xor %esi,%esi
    call gfx_rect
    jc .Ldelete_next
    lea (%rax,%r8),%r10
    lea (%rdx,%r9),%r11
    test %r10,%r10
    jle .Ldelete_next
    test %r11,%r11
    jle .Ldelete_next
    mov term_cols(%rip),%ecx
    imul term_cell_width(%rip),%ecx
    cmp %rcx,%rax
    jge .Ldelete_next
    mov term_rows(%rip),%ecx
    imul term_cell_height(%rip),%ecx
    cmp %rcx,%rdx
    jge .Ldelete_next
    cmp $'a',%r13d
    je .Ldelete_hit
    cmp $'z',%r13d
    je .Ldelete_z
    cmp $'y',%r13d
    je .Ldelete_hit_y
    cmp %r14,%r10
    jle .Ldelete_next
    mov term_cell_width(%rip),%ecx
    add %r14,%rcx
    cmp %rcx,%rax
    jge .Ldelete_next
    cmp $'x',%r13d
    je .Ldelete_hit
.Ldelete_hit_y:
    cmp %r15,%r11
    jle .Ldelete_next
    mov term_cell_height(%rip),%ecx
    add %r15,%rcx
    cmp %rcx,%rdx
    jge .Ldelete_next
    cmp $'q',%r13d
    jne .Ldelete_hit
.Ldelete_z:
    mov gfx_cmd+GC_z(%rip),%eax
    cmp GP_Z(%rbx),%eax
    jne .Ldelete_next
    jmp .Ldelete_hit
.Ldelete_id:
    mov gd_image(%rip),%eax
    cmp GP_IMAGE(%rbx),%eax
    jne .Ldelete_next
    mov gfx_cmd+GC_p(%rip),%eax
    test %eax,%eax
    jz .Ldelete_hit
    cmp GP_ID(%rbx),%eax
    jne .Ldelete_next
    jmp .Ldelete_hit
.Ldelete_range:
    mov GP_IMAGE(%rbx),%eax
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rax),%eax
    cmp gfx_cmd+GC_x(%rip),%eax
    jb .Ldelete_next
    cmp gfx_cmd+GC_y(%rip),%eax
    ja .Ldelete_next
.Ldelete_hit:
    movl $0,GP_USED(%rbx)
    mov GP_IMAGE(%rbx),%eax
    lea gd_affected(%rip),%rdx
    movb $1,(%rdx,%rax)
.Ldelete_next:
    add $GP_SIZE,%rbx
    dec %r12d
    jnz .Ldelete_loop
    call gfx_prune
    testl $32,gfx_cmd+GC_d(%rip)
    jnz .Ldelete_collect
    mov term_alt_active(%rip),%ebx
    shl $7,%ebx
    lea 128(%rbx),%r12d
.Ldelete_free_loop:
    imul $GI_SIZE,%rbx,%rax
    lea gfx_images(%rip),%rdx
    add %rax,%rdx
    cmpl $0,GI_USED(%rdx)
    je .Ldelete_free_next
    cmp $'i',%r13d
    je 5f
    cmp $'n',%r13d
    jne 6f
5:  cmp gd_image(%rip),%ebx
    jne .Ldelete_free_next
    jmp 8f
6:  cmp $'r',%r13d
    jne 7f
    mov GI_ID(%rdx),%eax
    cmp gfx_cmd+GC_x(%rip),%eax
    jb .Ldelete_free_next
    cmp gfx_cmd+GC_y(%rip),%eax
    ja .Ldelete_free_next
    jmp 8f
7:  lea gd_affected(%rip),%rax
    cmpb $0,(%rax,%rbx)
    je .Ldelete_free_next
8:  lea gfx_placements(%rip),%rax
    mov $1024,%ecx
9:  cmpl $0,GP_USED(%rax)
    je 91f
    cmp GP_IMAGE(%rax),%ebx
    je .Ldelete_free_next
91: add $GP_SIZE,%rax
    dec %ecx
    jnz 9b
    mov %ebx,%edi
    call gfx_clear_image
.Ldelete_free_next:
    inc %ebx
    cmp %r12d,%ebx
    jb .Ldelete_free_loop
.Ldelete_collect:
    call gfx_collect
    call gfx_dirty
    xor %eax,%eax
    jmp .Ldelete_return
.Ldelete_invalid:
    mov $-22,%eax
.Ldelete_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
gd_selectors: .asciz "aincpqrxyz"
.section .bss
.balign 8
ge_left: .skip 8
ge_top: .skip 8
ge_right: .skip 8
ge_bottom: .skip 8
ge_count: .skip 4
gd_image: .skip 4
gd_affected: .skip 256
.section .note.GNU-stack,"",@progbits
