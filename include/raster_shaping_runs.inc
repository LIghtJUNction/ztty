.section .text
# Paint one logical row, grouping only equal face/foreground/style. Complete
# grapheme bytes and logical cell spans remain available throughout shaping.
.Lrs_row: # rdi cells,esi logicalrow
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_row_unobserved
    mov %esi,.Lrows_current(%rip)
.Lrows_row_unobserved:
    movl $0,.Lrs_run_len(%rip)
    movl $0,.Lrs_cell_count(%rip)
    mov .Lr_surface(%rip),%rax
    imul R_CELL_H(%rax),%esi
    add R_PAD_Y(%rax),%esi
    mov %esi,.Lrs_row_y(%rip)
    xor %r13d,%r13d
1:  cmp term_cols(%rip),%r13d
    jae 8f
    cmpb $0,22(%rbx)
    je 7f
    cmpl $0x10eeee,(%rbx)
    je 6f
    mov %r12d,%esi
    imul term_cols(%rip),%esi
    add %r13d,%esi
    mov %rbx,%rdi
    call .Lr_colors
    test $64,%ecx
    jnz 6f
    mov %eax,.Lrs_one_fg(%rip)
    mov %ecx,.Lrs_one_attr(%rip)
    test $0x110,%ecx # Text blink is visual damage even without a new model.
    jz .Lrows_no_text_blink
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_no_text_blink
    mov .Lrows_scratch(%rip),%rax
    bts %r12,FR_RENDER_MASK(%rax)
.Lrows_no_text_blink:
    mov %rbx,%rdi
    call term_cell_link_id
    test %eax,%eax
    jz 11f
    orl $8,.Lrs_one_attr(%rip)
11: mov %rbx,%rdi
    lea .Lrs_one(%rip),%rsi
    mov $256,%edx
    call term_cell_utf8
    test %rax,%rax
    jle 6f
    mov %eax,.Lrs_one_len(%rip)
    cmp $1,%eax
    jne 12f
    cmpb $0,.Lrs_one(%rip)
    jne 12f
    movb $32,.Lrs_one(%rip)
12: lea .Lrs_one(%rip),%rdi
    mov .Lrs_one_len(%rip),%esi
    call frontend_resolve_cluster
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lrs_row_done
    mov %rax,%r14
    cmpl $0,.Lrs_run_len(%rip)
    je 3f
    cmp .Lrs_run_face(%rip),%r14
    jne 2f
    mov .Lrs_one_fg(%rip),%eax
    cmp .Lrs_run_fg(%rip),%eax
    jne 2f
    mov .Lrs_one_attr(%rip),%eax
    cmp .Lrs_run_attr(%rip),%eax
    jne 2f
    mov .Lrs_run_len(%rip),%eax
    add .Lrs_one_len(%rip),%eax
    cmp $16384,%eax
    jbe 4f
2:  call .Lrs_flush_cells
3:  mov %r14,.Lrs_run_face(%rip)
    mov .Lrs_one_fg(%rip),%eax
    mov %eax,.Lrs_run_fg(%rip)
    mov .Lrs_one_attr(%rip),%eax
    mov %eax,.Lrs_run_attr(%rip)
    movl $0,.Lrs_run_len(%rip)
    movl $0,.Lrs_cell_count(%rip)
4:  mov .Lrs_cell_count(%rip),%r15d
    mov %r15d,%eax
    shl $4,%eax
    lea .Lrs_cells(%rip),%rdi
    add %rax,%rdi
    mov .Lrs_run_len(%rip),%eax
    mov %eax,(%rdi)
    mov .Lr_surface(%rip),%rdx
    mov %r13d,%eax
    imul R_CELL_W(%rdx),%eax
    add R_PAD_X(%rdx),%eax
    mov %eax,4(%rdi)
    movzbl 22(%rbx),%eax
    imul R_CELL_W(%rdx),%eax
    mov %eax,8(%rdi)
    mov %r13d,12(%rdi)
    mov .Lrs_run_len(%rip),%eax
    lea .Lrs_byte_cells(%rip),%rdi
    lea (%rdi,%rax,2),%rdi
    mov %r15d,%eax
    mov .Lrs_one_len(%rip),%ecx
    rep stosw
    lea .Lrs_run_text(%rip),%rdi
    mov .Lrs_run_len(%rip),%eax
    add %rax,%rdi
    lea .Lrs_one(%rip),%rsi
    mov .Lrs_one_len(%rip),%ecx
    add %ecx,.Lrs_run_len(%rip)
    rep movsb
    incl .Lrs_cell_count(%rip)
    jmp 7f
6:  call .Lrs_flush_cells
    movl $0,.Lrs_run_len(%rip)
    movl $0,.Lrs_cell_count(%rip)
7:  add $24,%rbx
    inc %r13d
    jmp 1b
8:  call .Lrs_flush_cells
.Lrs_row_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lrs_flush_cells:
    cmpl $0,.Lrs_run_len(%rip)
    je .Lrs_flush_empty
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lpf_store_run
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov .Lrs_run_face(%rip),%rdi
    lea .Lrs_run_text(%rip),%rsi
    mov .Lrs_run_len(%rip),%edx
    call .Lrs_shape
    test %rax,%rax
    jns .Lrows_shape_ok
    FRONTEND_ROWS_ERROR
    jmp .Lrs_flush_done
.Lrows_shape_ok:
    mov %rax,%r12
    mov %edx,%r13d
    lea .Lrs_boundaries(%rip),%rdi
    mov .Lrs_run_len(%rip),%ecx
    inc %ecx
    xor %eax,%eax
    rep stosb
    xor %ecx,%ecx
    mov %r12,%rdi
1:  cmp %r13d,%ecx
    jae 2f
    mov 4(%rdi),%eax
    cmp .Lrs_run_len(%rip),%eax
    jae .Lrs_flush_done
    lea .Lrs_boundaries(%rip),%rsi
    movb $1,(%rsi,%rax)
    add $24,%rdi
    inc %ecx
    jmp 1b
2:  mov .Lrs_run_len(%rip),%edx
    mov %edx,%ecx
    lea .Lrs_boundaries(%rip),%rsi
    lea .Lrs_next(%rip),%rdi
21: test %ecx,%ecx
    jz 3f
    dec %ecx
    mov %dx,(%rdi,%rcx,2)
    cmpb $0,(%rsi,%rcx)
    je 21b
    mov %ecx,%edx
    jmp 21b
3:  xor %ebx,%ebx
.Lrs_group:
    cmp %r13d,%ebx
    jae .Lrs_decorate
    mov 4(%r12),%eax
    mov %eax,.Lrs_group_cluster(%rip)
    mov %ebx,%r14d
    mov %r12,%r15
    xor %r9d,%r9d
4:  cmp %r13d,%r14d
    jae 5f
    cmp 4(%r15),%eax
    jne 5f
    movslq 8(%r15),%rdx
    add %rdx,%r9
    add $24,%r15
    inc %r14d
    jmp 4b
5:  mov %r14d,.Lrs_group_end(%rip)
    lea .Lrs_byte_cells(%rip),%rdi
    movzwl (%rdi,%rax,2),%ecx
    shl $4,%ecx
    lea .Lrs_cells(%rip),%rsi
    add %rcx,%rsi
    mov 4(%rsi),%ecx
    mov %ecx,.Lrs_group_x(%rip)
    lea .Lrs_next(%rip),%rdx
    movzwl (%rdx,%rax,2),%eax
    dec %eax
    movzwl (%rdi,%rax,2),%eax
    shl $4,%eax
    lea .Lrs_cells(%rip),%rsi
    add %rax,%rsi
    mov 4(%rsi),%eax
    add 8(%rsi),%eax
    sub .Lrs_group_x(%rip),%eax
    mov $65536,%edx
    test %r9,%r9
    jz 6f
    jns 51f
    neg %r9
51: shl $22,%rax
    xor %edx,%edx
    div %r9
    mov $1048576,%edx # A malformed font cannot request >16x bitmap expansion.
    cmp %rdx,%rax
    cmova %rdx,%rax
    mov %eax,%edx
6:  mov %edx,.Lrs_group_scale(%rip)
    movq $0,.Lrs_pen(%rip)
.Lrs_group_glyph:
    cmp .Lrs_group_end(%rip),%ebx
    jae .Lrs_group
    mov .Lrs_run_face(%rip),%rdi
    mov (%r12),%esi
    mov frontend_font_pixels(%rip),%edx
    mov .Lrs_run_attr(%rip),%ecx
    mov .Lrs_run_fg(%rip),%r8d
    call frontend_raster_color
    test %rax,%rax
    jns .Lrows_group_raster_ok
    FRONTEND_ROWS_ERROR
    jmp 8f
.Lrows_group_raster_ok:
    mov %rax,%rdi
    movslq 16(%r12),%rax
    add .Lrs_pen(%rip),%rax
    cmp $1073741824,%rax
    jg 8f
    cmp $-1073741824,%rax
    jl 8f
    mov .Lrs_group_scale(%rip),%ecx
    imul %rcx,%rax
    add $2097152,%rax
    sar $22,%rax
    add .Lrs_group_x(%rip),%eax
    mov %eax,%esi
    movslq 20(%r12),%rax
    add $32,%rax
    sar $6,%rax
    mov .Lrs_row_y(%rip),%edx
    add frontend_ascent(%rip),%edx
    sub %eax,%edx
    mov .Lrs_run_fg(%rip),%ecx
    mov .Lrs_group_scale(%rip),%r8d
    call .Lrs_blit
8:  movslq 8(%r12),%rax
    add %rax,.Lrs_pen(%rip)
    add $24,%r12
    inc %ebx
    jmp .Lrs_group_glyph
.Lrs_decorate:
    mov .Lrs_cells+4(%rip),%r12d
    mov .Lrs_cell_count(%rip),%eax
    test %eax,%eax
    jz .Lrs_flush_done
    dec %eax
    shl $4,%eax
    lea .Lrs_cells(%rip),%rdi
    add %rax,%rdi
    mov 4(%rdi),%r13d
    add 8(%rdi),%r13d
    sub %r12d,%r13d
    testl $8,.Lrs_run_attr(%rip)
    jz 91f
    mov %r12d,%edi
    mov .Lrs_row_y(%rip),%esi
    add frontend_ascent(%rip),%esi
    inc %esi
    mov %r13d,%edx
    mov $1,%ecx
    mov .Lrs_run_fg(%rip),%r8d
    call .Lr_rect
91: testl $128,.Lrs_run_attr(%rip)
    jz .Lrs_flush_done
    mov %r12d,%edi
    mov .Lr_surface(%rip),%rax
    mov R_CELL_H(%rax),%esi
    shr $1,%esi
    add .Lrs_row_y(%rip),%esi
    mov %r13d,%edx
    mov $1,%ecx
    mov .Lrs_run_fg(%rip),%r8d
    call .Lr_rect
.Lrs_flush_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
.Lrs_flush_empty:
    ret

# Cursor block repaint uses the same shaping/scaling as its original cell.
.Lrs_cluster:
    push %rbx
    mov %rdi,%rbx
    cmpl $0x10eeee,(%rbx)
    je 9f
    lea .Lrs_run_text(%rip),%rsi
    mov $16384,%edx
    call term_cell_utf8
    test %rax,%rax
    jle 9f
    mov %eax,.Lrs_run_len(%rip)
    lea .Lrs_run_text(%rip),%rdi
    mov %eax,%esi
    call frontend_resolve_cluster
    mov %rax,.Lrs_run_face(%rip)
    mov .Lr_draw_fg(%rip),%eax
    mov %eax,.Lrs_run_fg(%rip)
    mov .Lr_draw_attr(%rip),%eax
    and $~(8|128),%eax
    mov %eax,.Lrs_run_attr(%rip)
    movl $1,.Lrs_cell_count(%rip)
    movl $0,.Lrs_cells(%rip)
    mov .Lr_draw_x(%rip),%eax
    mov %eax,.Lrs_cells+4(%rip)
    movzbl 22(%rbx),%eax
    imul frontend_cell_width(%rip),%eax
    mov %eax,.Lrs_cells+8(%rip)
    mov .Lr_draw_y(%rip),%eax
    mov %eax,.Lrs_row_y(%rip)
    lea .Lrs_byte_cells(%rip),%rdi
    mov .Lrs_run_len(%rip),%ecx
    xor %eax,%eax
    rep stosw
    call .Lrs_flush_cells
9:  pop %rbx
    ret

# UI text is segmented into complete Unicode graphemes before choosing a face.
# Equal-face runs are shaped together, preserving cursive and mark context.
.Lrs_span: # UTF8,len; draw_x/y/fg/style globals
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    movl $0,.Lrs_run_len(%rip)
    movslq .Lr_draw_x(%rip),%rax
    shl $6,%rax
    mov %rax,.Lrs_ui_pen(%rip)
    mov .Lr_draw_y(%rip),%eax
    mov %eax,.Lrs_ui_y(%rip)
    mov .Lr_draw_fg(%rip),%eax
    mov %eax,.Lrs_run_fg(%rip)
    mov .Lr_draw_attr(%rip),%eax
    mov %eax,.Lrs_run_attr(%rip)
1:  cmp %r13,%r12
    jae 8f
    mov %r12,%r14
    mov %r12,%rdi
    mov %r13,%rsi
    call frontend_decode
    test %eax,%eax
    js 8f
    mov %rdi,%r15
2:  cmp %r13,%r15
    jae 3f
    mov %r15,%rdi
    mov %r13,%rsi
    call frontend_decode
    test %eax,%eax
    js 3f
    mov %rdi,.Lrs_ui_next(%rip)
    mov %eax,%edx
    mov %r14,%rdi
    mov %r15,%rsi
    sub %r14,%rsi
    call term_grapheme_boundary
    test %eax,%eax
    jnz 3f
    mov .Lrs_ui_next(%rip),%r15
    jmp 2b
3:  mov %r14,%rdi
    mov %r15,%rsi
    sub %r14,%rsi
    cmp $16384,%rsi
    ja 8f
    mov %esi,.Lrs_ui_cluster_len(%rip)
    call frontend_resolve_cluster
    mov %rax,%rbx
    cmpl $0,.Lrs_run_len(%rip)
    je 5f
    cmp .Lrs_run_face(%rip),%rbx
    jne 4f
    mov .Lrs_run_len(%rip),%eax
    add .Lrs_ui_cluster_len(%rip),%eax
    cmp $16384,%eax
    jbe 6f
4:  call .Lrs_flush_span
5:  mov %rbx,.Lrs_run_face(%rip)
    movl $0,.Lrs_run_len(%rip)
6:  lea .Lrs_run_text(%rip),%rdi
    mov .Lrs_run_len(%rip),%eax
    add %rax,%rdi
    mov %r14,%rsi
    mov .Lrs_ui_cluster_len(%rip),%ecx
    add %ecx,.Lrs_run_len(%rip)
    rep movsb
    mov %r15,%r12
    jmp 1b
8:  call .Lrs_flush_span
    mov .Lrs_ui_pen(%rip),%rax
    add $32,%rax
    sar $6,%rax
    mov %eax,.Lr_draw_x(%rip)
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lrs_flush_span:
    cmpl $0,.Lrs_run_len(%rip)
    je 9f
    push %rbx
    push %r12
    push %r13
    mov .Lrs_run_face(%rip),%rdi
    lea .Lrs_run_text(%rip),%rsi
    mov .Lrs_run_len(%rip),%edx
    call .Lrs_shape
    test %rax,%rax
    jns .Lrows_cluster_shape_ok
    FRONTEND_ROWS_ERROR
    jmp 8f
.Lrows_cluster_shape_ok:
    mov %rax,%rbx
    mov %edx,%r12d
    xor %r13d,%r13d
1:  cmp %r12d,%r13d
    jae 8f
    cmpl $0,.Lrs_measure_only(%rip)
    jne 2f
    mov .Lrs_run_face(%rip),%rdi
    mov (%rbx),%esi
    mov frontend_font_pixels(%rip),%edx
    mov .Lrs_run_attr(%rip),%ecx
    mov .Lrs_run_fg(%rip),%r8d
    call frontend_raster_color
    test %rax,%rax
    jns .Lrows_cluster_raster_ok
    FRONTEND_ROWS_ERROR
    jmp 2f
.Lrows_cluster_raster_ok:
    mov %rax,%rdi
    movslq 16(%rbx),%rax
    add .Lrs_ui_pen(%rip),%rax
    add $32,%rax
    sar $6,%rax
    mov %eax,%esi
    movslq 20(%rbx),%rax
    add $32,%rax
    sar $6,%rax
    mov .Lrs_ui_y(%rip),%edx
    add frontend_ascent(%rip),%edx
    sub %eax,%edx
    mov .Lrs_run_fg(%rip),%ecx
    call .Lr_blit
2:  movslq 8(%rbx),%rax
    add %rax,.Lrs_ui_pen(%rip)
    add $24,%rbx
    inc %r13d
    jmp 1b
8:  pop %r13
    pop %r12
    pop %rbx
9:  ret

.section .bss
.balign 16
.Lrs_one: .skip 256
.Lrs_one_len: .skip 4
.Lrs_one_fg: .skip 4
.Lrs_one_attr: .skip 4
.Lrs_run_len: .skip 4
.Lrs_run_fg: .skip 4
.Lrs_run_attr: .skip 4
.Lrs_cell_count: .skip 4
.Lrs_row_y: .skip 4
.Lrs_group_cluster: .skip 4
.Lrs_group_end: .skip 4
.Lrs_group_x: .skip 4
.Lrs_group_scale: .skip 4
.Lrs_ui_y: .skip 4
.Lrs_ui_cluster_len: .skip 4
.balign 8
.Lrs_run_face: .skip 8
.Lrs_pen: .skip 8
.Lrs_ui_pen: .skip 8
.Lrs_ui_next: .skip 8
.Lrs_run_text: .skip 16384
.Lrs_cells: .skip 512*16
.Lrs_byte_cells: .skip 16384*2
# The shape result has already been copied to the cache arena before this map
# is built. Only .Lrs_next remains live while glyph scaling uses the same scratch.
.set .Lrs_boundaries,.Lrs_uncached
.skip 16385
.balign 2
.Lrs_next: .skip 16384*2

.section .text
.globl frontend_measure_text
frontend_measure_text: # bounded valid UTF8,len -> advance in pixels
    sub $8,%rsp
    movl $1,.Lrs_measure_only(%rip)
    movl $0,.Lr_draw_x(%rip)
    movl $0,.Lr_draw_y(%rip)
    movl $0,.Lr_draw_attr(%rip)
    call .Lrs_span
    movl $0,.Lrs_measure_only(%rip)
    mov .Lr_draw_x(%rip),%eax
    add $8,%rsp
    ret
.section .bss
.Lrs_measure_only: .skip 4
