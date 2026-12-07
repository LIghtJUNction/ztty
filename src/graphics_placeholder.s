# Text-backed Kitty placements. The bounded run cache follows complete cell
# graphemes, raw image/placement IDs, omitted-mark inheritance and history.
.include "graphics.inc"
.include "graphics_diacritics.inc"
.section .text
.global gfx_draw_virtual,gfx_placeholder_refresh,gfx_placeholder_anchor
.global gfx_virtual_seen,gfx_text_revision,gfx_placeholder_invalidate
.global gfx_placeholder_runs,gfx_placeholder_count
.weak term_cell_placeholder
gfx_placeholder_invalidate:
    incq gfx_text_revision(%rip)
    ret
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_placeholder_refresh:
    cmpl $0,gfx_virtual_seen(%rip)
    je .Lgph_fast
    mov gfx_text_revision(%rip),%rax
    cmp gph_text_key(%rip),%rax
    jne .Lgph_rebuild
    mov gfx_revision(%rip),%rax
    cmp gph_graphics_key(%rip),%rax
    jne .Lgph_rebuild
    sub $8,%rsp
    call term_graphics_history
    add $8,%rsp
    cmp gph_view_key(%rip),%eax
    jne .Lgph_rebuild
    mov term_alt_active(%rip),%eax
    cmp gph_scene_key(%rip),%eax
    jne .Lgph_rebuild
    mov term_cols(%rip),%eax
    cmp gph_cols_key(%rip),%eax
    jne .Lgph_rebuild
    mov term_rows(%rip),%eax
    cmp gph_rows_key(%rip),%eax
    je .Lgph_fast
.Lgph_rebuild:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov gfx_text_revision(%rip),%rax
    mov %rax,gph_text_key(%rip)
    mov gfx_revision(%rip),%rax
    mov %rax,gph_graphics_key(%rip)
    call term_graphics_history
    mov %eax,gph_view_key(%rip)
    mov term_alt_active(%rip),%eax
    mov %eax,gph_scene_key(%rip)
    mov term_cols(%rip),%eax
    mov %eax,gph_cols_key(%rip)
    mov term_rows(%rip),%eax
    mov %eax,gph_rows_key(%rip)
    movl $0,gfx_placeholder_count(%rip)
    xor %r12d,%r12d
.Lgph_row:
    movl $0,gph_previous_valid(%rip)
    mov %r12d,%edi
    call term_view_row
    mov %rax,%rbx
    xor %r13d,%r13d
.Lgph_cell:
    cmpl $0x10eeee,(%rbx)
    jne .Lgph_break
    cmpb $0,22(%rbx)
    je .Lgph_break
    mov term_cell_placeholder@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    mov %rbx,%rdi
    call *%rax
    mov %eax,gph_color(%rip)
    mov %edx,gph_placement(%rip)
    jmp 2f
1:  mov 12(%rbx),%eax
    mov %eax,gph_color(%rip)
    mov %rbx,%rdi
    call term_cell_underline
    mov %eax,gph_placement(%rip)
2:  movq $-1,gph_marks(%rip)
    movl $-1,gph_marks+8(%rip)
    mov %rbx,%rdi
    lea gph_text(%rip),%rsi
    mov $264,%edx
    call term_cell_utf8
    cmp $4,%rax
    jl .Lgph_break
    lea gph_text(%rip),%r14
    lea (%r14,%rax),%r15
    add $4,%r14
    movl $0,gph_mark_count(%rip)
.Lgph_mark:
    cmp %r15,%r14
    jae .Lgph_decode
    movzbl (%r14),%edi
    inc %r14
    cmp $128,%edi
    jb .Lgph_search
    mov $1,%ecx
    cmp $0xe0,%edi
    jb 3f
    inc %ecx
    cmp $0xf0,%edi
    jb 4f
    inc %ecx
    and $7,%edi
    jmp 5f
3:  and $31,%edi
    jmp 5f
4:  and $15,%edi
5:  cmp %r15,%r14
    jae .Lgph_break
    movzbl (%r14),%eax
    and $63,%eax
    shl $6,%edi
    or %eax,%edi
    inc %r14
    dec %ecx
    jnz 5b
.Lgph_search:
    xor %ecx,%ecx
    mov $GPH_DIACRITICS_COUNT,%edx
    lea gph_diacritics(%rip),%rsi
6:  cmp %edx,%ecx
    jae .Lgph_mark
    lea (%rcx,%rdx),%eax
    shr $1,%eax
    cmp (%rsi,%rax,4),%edi
    je 8f
    jb 7f
    lea 1(%rax),%ecx
    jmp 6b
7:  mov %eax,%edx
    jmp 6b
8:  mov gph_mark_count(%rip),%ecx
    lea gph_marks(%rip),%rdx
    mov %eax,(%rdx,%rcx,4)
    inc %ecx
    mov %ecx,gph_mark_count(%rip)
    cmp $3,%ecx
    jb .Lgph_mark
.Lgph_decode:
    mov gph_marks+8(%rip),%eax
    cmp $-1,%eax
    je 1f
    cmp $255,%eax
    ja .Lgph_break
1:  xor %r14d,%r14d
    cmpl $0,gph_previous_valid(%rip)
    je 3f
    mov gph_color(%rip),%eax
    cmp gph_previous_color(%rip),%eax
    jne 3f
    mov gph_placement(%rip),%eax
    cmp gph_previous_placement(%rip),%eax
    jne 3f
    mov gph_marks(%rip),%eax
    cmp $-1,%eax
    je 2f
    cmp gph_previous_row(%rip),%eax
    jne 3f
2:  mov $1,%r14d
3:  mov gph_marks(%rip),%eax
    cmp $-1,%eax
    jne 4f
    xor %eax,%eax
    test %r14d,%r14d
    jz 4f
    mov gph_previous_row(%rip),%eax
4:  mov %eax,gph_row(%rip)
    mov gph_marks+4(%rip),%eax
    cmp $-1,%eax
    jne 6f
    xor %eax,%eax
    test %r14d,%r14d
    jz 5f
    mov gph_previous_col(%rip),%eax
    inc %eax
5:  mov %eax,gph_col(%rip)
    jmp 7f
6:  mov %eax,gph_col(%rip)
    mov gph_previous_col(%rip),%edx
    inc %edx
    cmp %edx,%eax
    je 7f
    xor %r14d,%r14d
7:  mov gph_marks+8(%rip),%eax
    cmp $-1,%eax
    jne 9f
    xor %eax,%eax
    test %r14d,%r14d
    jz 9f
    mov gph_previous_image(%rip),%eax
    shr $24,%eax
9:  shl $24,%eax
    mov gph_color(%rip),%edx
    and $0xffffff,%edx
    or %edx,%eax
    mov %eax,gph_image(%rip)
    mov %eax,gph_previous_image(%rip)
    mov gph_color(%rip),%eax
    mov %eax,gph_previous_color(%rip)
    mov gph_placement(%rip),%eax
    mov %eax,gph_previous_placement(%rip)
    mov gph_row(%rip),%eax
    mov %eax,gph_previous_row(%rip)
    mov gph_col(%rip),%eax
    mov %eax,gph_previous_col(%rip)
    movl $1,gph_previous_valid(%rip)
    mov gfx_placeholder_count(%rip),%eax
    test %eax,%eax
    jz .Lgph_new_run
    dec %eax
    shl $5,%eax
    lea gfx_placeholder_runs(%rip),%rdi
    add %rax,%rdi
    mov gph_image(%rip),%eax
    cmp (%rdi),%eax
    jne .Lgph_new_run
    mov gph_placement(%rip),%eax
    cmp 4(%rdi),%eax
    jne .Lgph_new_run
    cmp 12(%rdi),%r12d
    jne .Lgph_new_run
    mov 8(%rdi),%eax
    add 24(%rdi),%eax
    cmp %r13d,%eax
    jne .Lgph_new_run
    mov gph_row(%rip),%eax
    cmp 20(%rdi),%eax
    jne .Lgph_new_run
    mov 16(%rdi),%eax
    add 24(%rdi),%eax
    cmp gph_col(%rip),%eax
    jne .Lgph_new_run
    incl 24(%rdi)
    jmp .Lgph_next
.Lgph_new_run:
    mov gfx_placeholder_count(%rip),%eax
    cmp $8192,%eax
    jae .Lgph_done
    shl $5,%eax
    lea gfx_placeholder_runs(%rip),%rdi
    add %rax,%rdi
    mov gph_image(%rip),%eax
    mov %eax,(%rdi)
    mov gph_placement(%rip),%eax
    mov %eax,4(%rdi)
    mov %r13d,8(%rdi)
    mov %r12d,12(%rdi)
    mov gph_col(%rip),%eax
    mov %eax,16(%rdi)
    mov gph_row(%rip),%eax
    mov %eax,20(%rdi)
    movl $1,24(%rdi)
    incl gfx_placeholder_count(%rip)
    jmp .Lgph_next
.Lgph_break:
    movl $0,gph_previous_valid(%rip)
.Lgph_next:
    add $24,%rbx
    inc %r13d
    cmp term_cols(%rip),%r13d
    jb .Lgph_cell
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb .Lgph_row
.Lgph_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
.Lgph_fast:
    ret

# Virtual-parent anchor is the minimum visible text-cell position, in cells.
# rdi=placement; rax=x,rdx=y, carry set when no matching placeholder exists.
gfx_placeholder_anchor:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    call gfx_placeholder_refresh
    mov GP_IMAGE(%rbx),%eax
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rax),%r12d
    mov $0x7fffffff,%r8d
    mov $0x7fffffff,%r9d
    lea gfx_placeholder_runs(%rip),%rdi
    mov gfx_placeholder_count(%rip),%ecx
    test %ecx,%ecx
    jz 4f
1:  cmp (%rdi),%r12d
    jne 3f
    mov 4(%rdi),%eax
    test %eax,%eax
    jz 2f
    cmp GP_ID(%rbx),%eax
    jne 3f
2:  mov 8(%rdi),%eax
    cmp %r8d,%eax
    cmovl %eax,%r8d
    mov 12(%rdi),%eax
    cmp %r9d,%eax
    cmovl %eax,%r9d
3:  add $32,%rdi
    dec %ecx
    jnz 1b
4:  cmp $0x7fffffff,%r8d
    je 5f
    movslq %r8d,%rax
    movslq %r9d,%rdx
    clc
    jmp 6f
5:  stc
6:  pop %r13
    pop %r12
    pop %rbx
    ret

gfx_draw_virtual:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
    mov %rdi,gp_placement(%rip)
    mov %rsi,gp_surface(%rip)
    call gfx_placeholder_refresh
    mov GP_IMAGE(%rbx),%eax
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rax),%r13d
    mov %rbx,%rdi
    call gfx_geometry
    mov %eax,(%rsp)
    mov %edx,4(%rsp)
    add GP_XOFF(%rbx),%r8d
    add GP_YOFF(%rbx),%r9d
    mov %r8d,8(%rsp)
    mov %r9d,12(%rsp)
    mov GP_COLS(%rbx),%ecx
    test %ecx,%ecx
    jnz 1f
    mov term_cell_width(%rip),%ecx
    lea -1(%rax,%rcx),%rax
    xor %edx,%edx
    div %rcx
    mov %eax,%ecx
1:  mov %ecx,16(%rsp)
    mov GP_ROWS(%rbx),%ecx
    test %ecx,%ecx
    jnz 2f
    mov 4(%rsp),%eax
    mov term_cell_height(%rip),%ecx
    lea -1(%rax,%rcx),%rax
    xor %edx,%edx
    div %rcx
    mov %eax,%ecx
2:  mov %ecx,20(%rsp)
    lea gfx_placeholder_runs(%rip),%r14
    xor %r15d,%r15d
.Lvirtual_run:
    cmp gfx_placeholder_count(%rip),%r15d
    jae .Lvirtual_done
    cmp (%r14),%r13d
    jne .Lvirtual_next
    mov 4(%r14),%eax
    test %eax,%eax
    jz 3f
    cmp GP_ID(%rbx),%eax
    jne .Lvirtual_next
3:  mov 16(%r14),%eax
    cmp 16(%rsp),%eax
    jae .Lvirtual_next
    mov 20(%r14),%eax
    cmp 20(%rsp),%eax
    jae .Lvirtual_next
    mov 8(%r14),%eax
    mov term_cell_width(%rip),%ecx
    imul %rcx,%rax
    mov GS_PAD_X(%r12),%edx
    add %rdx,%rax
    mov %rax,gp_clip_left(%rip)
    mov 16(%rsp),%edx
    sub 16(%r14),%edx
    cmp 24(%r14),%edx
    cmova 24(%r14),%edx
    imul %rcx,%rdx
    add %rdx,%rax
    mov %rax,gp_clip_right(%rip)
    mov 12(%r14),%eax
    mov term_cell_height(%rip),%ecx
    imul %rcx,%rax
    mov GS_PAD_Y(%r12),%edx
    add %rdx,%rax
    mov %rax,gp_clip_top(%rip)
    add %rcx,%rax
    mov %rax,gp_clip_bottom(%rip)
    movslq 8(%r14),%rax
    mov 16(%r14),%edx
    sub %rdx,%rax
    mov term_cell_width(%rip),%ecx
    imul %rcx,%rax
    mov 8(%rsp),%edx
    add %rdx,%rax
    movslq 12(%r14),%rdx
    mov 20(%r14),%ecx
    sub %rcx,%rdx
    mov term_cell_height(%rip),%ecx
    imul %rcx,%rdx
    mov 12(%rsp),%ecx
    add %rcx,%rdx
    mov (%rsp),%r8d
    mov 4(%rsp),%r9d
    movl $1,gp_extra_clip(%rip)
    call gfx_draw_rectangle
.Lvirtual_next:
    add $32,%r14
    inc %r15d
    jmp .Lvirtual_run
.Lvirtual_done:
    movl $0,gp_extra_clip(%rip)
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
.section .data
gph_text_key: .quad -1
gph_graphics_key: .quad -1
gph_view_key: .long -1
gph_scene_key: .long -1
gph_cols_key: .long -1
gph_rows_key: .long -1
.section .bss
.balign 16
.pushsection .bss.hot,"aw",@nobits
.balign 16
.Lhot_placeholder_begin:
gfx_text_revision: .skip 8
gfx_virtual_seen: .skip 4
gfx_placeholder_count: .skip 4
.Lhot_placeholder_end:
.popsection
.skip .Lhot_placeholder_end-.Lhot_placeholder_begin
gfx_placeholder_runs: .skip 262144
gph_previous_valid: .skip 4
gph_previous_color: .skip 4
gph_previous_placement: .skip 4
gph_previous_image: .skip 4
gph_previous_row: .skip 4
gph_previous_col: .skip 4
gph_marks: .skip 12
gph_mark_count: .skip 4
gph_color: .skip 4
gph_placement: .skip 4
gph_row: .skip 4
gph_col: .skip 4
gph_image: .skip 4
gph_text: .skip 272
.section .note.GNU-stack,"",@progbits
