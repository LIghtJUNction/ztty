.include "theme.inc"
# Native ZUI/1 presentation. The scene is declarative; activation emits only a
# captured intent through the session's owner/epoch-checked callback.
.include "ui.inc"
.include "raster.inc"
.section .text
.globl frontend_scene_paint,frontend_scene_pointer,frontend_scene_key
.globl frontend_scene_blur,frontend_scene_invalidate
.globl frontend_scene_has_focus

frontend_scene_has_focus:
    cmpl $0,.Lz_focus(%rip)
    je 1f
    jmp .Lz_current
1:  xor %eax,%eax
    ret

frontend_scene_blur:
    movl $0,.Lz_focus(%rip)
    movl $0,.Lz_pressed(%rip)
    ret
frontend_scene_invalidate:
    movl $0,.Lz_valid(%rip)
    jmp frontend_scene_blur

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lz_index: # node -> index
    mov %rdi,%rax
    sub .Lz_scene(%rip),%rax
    sub $UI_HEADER,%rax
    xor %edx,%edx
    mov $UI_NODE_SIZE,%ecx
    div %rcx
    ret

.Lz_height: # node,depth -> bounded natural pixel height
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    cmp $9,%esi
    jae 8f
    mov UI_NODE_TYPE(%rbx),%eax
    cmp $2,%eax
    jbe 2f
    mov .Lz_ch(%rip),%r14d
    cmp $3,%eax
    je 1f
    cmp $4,%eax
    je 11f
    cmp $5,%eax
    je 12f
    cmp $6,%eax
    jne 8f
    imul UI_NODE_ROWS(%rbx),%r14d
    jmp 7f
11: add $14,%r14d
    jmp 7f
12: add $16,%r14d
    jmp 7f
1:  mov UI_NODE_TEXT(%rbx),%rdi
    add .Lz_scene(%rip),%rdi
    mov UI_NODE_TEXT_LEN(%rbx),%ecx
    xor %edx,%edx
101: cmp %ecx,%edx
    jae 7f
    cmpb $10,(%rdi,%rdx)
    jne 102f
    add .Lz_ch(%rip),%r14d
102: inc %edx
    jmp 101b
2:  xor %r13d,%r13d
    xor %r14d,%r14d
    xor %r15d,%r15d
3:  cmp UI_NODE_CHILD_COUNT(%rbx),%r13d
    jae 7f
    mov UI_NODE_CHILDREN(%rbx),%rax
    add .Lz_scene(%rip),%rax
    mov (%rax,%r13,4),%edi
    call term_ui_node
    test %rax,%rax
    jz 8f
    mov %rax,%rdi
    lea 1(%r12),%esi
    call .Lz_height
    cmpl $2,UI_NODE_TYPE(%rbx)
    je 4f
    test %eax,%eax
    jz 5f
    test %r15d,%r15d
    jz 31f
    add $10,%r14d
31: add %eax,%r14d
    inc %r15d
    jmp 5f
4:  cmp %eax,%r14d
    cmovl %eax,%r14d
5:  inc %r13d
    jmp 3b
7:  mov %rbx,%rdi
    call .Lz_index
    cmp $256,%eax
    jae 8f
    lea .Lz_heights(%rip),%rdi
    mov %r14d,(%rdi,%rax,4)
    mov %r14d,%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Layout stores one rectangle per validated node. Child heights are cached,
# so deep rows/columns do not repeatedly walk text or allocate any objects.
.Lz_layout: # node,x,y,width,height,depth
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $48,%rsp
    mov %rdi,%rbx
    mov %esi,0(%rsp)
    mov %edx,4(%rsp)
    mov %ecx,8(%rsp)
    mov %r8d,12(%rsp)
    mov %r9d,16(%rsp)
    cmp $9,%r9d
    jae 9f
    test %ecx,%ecx
    jle 9f
    test %r8d,%r8d
    jle 9f
    call .Lz_index
    cmp $256,%eax
    jae 9f
    shl $4,%eax
    lea .Lz_rects(%rip),%rdi
    add %rax,%rdi
    mov 0(%rsp),%rax
    mov %rax,(%rdi)
    mov 8(%rsp),%rax
    mov %rax,8(%rdi)
    cmpl $2,UI_NODE_TYPE(%rbx)
    ja 9f
    mov UI_NODE_CHILD_COUNT(%rbx),%r15d
    test %r15d,%r15d
    jz 9f
    xor %r12d,%r12d
    mov 0(%rsp),%r13d
    mov 4(%rsp),%r14d
    cmpl $2,UI_NODE_TYPE(%rbx)
    jne 2f
    lea -1(%r15),%eax
    imul $12,%eax,%eax
    mov 8(%rsp),%ecx
    sub %eax,%ecx
    jle 9f
    mov %ecx,%eax
    xor %edx,%edx
    div %r15d
    mov %eax,20(%rsp)
    mov %edx,24(%rsp)
2:  cmp %r15d,%r12d
    jae 9f
    mov UI_NODE_CHILDREN(%rbx),%rax
    add .Lz_scene(%rip),%rax
    mov (%rax,%r12,4),%edi
    call term_ui_node
    test %rax,%rax
    jz 9f
    mov %rax,32(%rsp)
    mov %rax,%rdi
    call .Lz_index
    lea .Lz_heights(%rip),%rdi
    mov (%rdi,%rax,4),%r8d
    mov %r8d,28(%rsp)
    cmpl $2,UI_NODE_TYPE(%rbx)
    je 4f
    test %r8d,%r8d
    jz 7f
    mov 4(%rsp),%eax
    add 12(%rsp),%eax
    sub %r14d,%eax
    jle 9f
    cmp %eax,%r8d
    cmovg %eax,%r8d
    mov 8(%rsp),%ecx
    jmp 5f
4:  mov 20(%rsp),%ecx
    cmp 24(%rsp),%r12d
    jae 41f
    inc %ecx
41: mov 12(%rsp),%eax
    cmp %eax,%r8d
    cmovg %eax,%r8d
5:  mov %ecx,40(%rsp)
    mov 32(%rsp),%rdi
    mov %r13d,%esi
    mov %r14d,%edx
    mov 16(%rsp),%r9d
    inc %r9d
    call .Lz_layout
    cmpl $2,UI_NODE_TYPE(%rbx)
    je 6f
    add 28(%rsp),%r14d
    add $10,%r14d
    jmp 7f
6:  add 40(%rsp),%r13d
    add $12,%r13d
7:  inc %r12d
    jmp 2b
9:  add $48,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lz_subsurface: # source surface, rectptr -> .Lz_sub
    mov %rdi,%r8
    mov %rsi,%r9
    mov %rdi,%rsi
    lea .Lz_sub(%rip),%rdi
    mov $5,%ecx
    rep movsq
    mov 4(%r9),%eax
    mov R_STRIDE(%r8),%ecx
    imul %rcx,%rax
    mov (%r9),%ecx
    lea (%rax,%rcx,4),%rax
    add R_PIXELS(%r8),%rax
    mov %rax,.Lz_sub(%rip)
    mov 8(%r9),%eax
    mov %eax,.Lz_sub+R_WIDTH(%rip)
    mov 12(%r9),%eax
    mov %eax,.Lz_sub+R_HEIGHT(%rip)
    ret

.Lz_text: # sub surface, UTF8,len,RGB; explicit LF, no unbounded logical line
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rsi,%r12
    lea (%rsi,%rdx),%r13
    mov %ecx,%r14d
    xor %r15d,%r15d
1:  cmp %r13,%r12
    jae 9f
    cmp R_HEIGHT(%rbx),%r15d
    jae 9f
    mov %r12,%rax
2:  cmp %r13,%rax
    jae 3f
    cmpb $10,(%rax)
    je 3f
    inc %rax
    jmp 2b
3:  mov %rax,.Lz_line_end(%rip)
    sub %r12,%rax
    mov %rax,%r8
    mov %rbx,%rdi
    xor %esi,%esi
    mov %r15d,%edx
    mov %r12,%rcx
    mov %r14d,%r9d
    call frontend_draw_text
    mov .Lz_line_end(%rip),%r12
    inc %r12
    add .Lz_ch(%rip),%r15d
    jmp 1b
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
frontend_scene_paint:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    call term_ui_scene
    test %rax,%rax
    jz .Lz_not_visible
    mov %rax,.Lz_scene(%rip)
    mov R_CELL_H(%rbx),%eax
    mov %eax,.Lz_ch(%rip)
    mov R_CELL_W(%rbx),%eax
    mov %eax,.Lz_cw(%rip)
    mov R_PAD_X(%rbx),%eax
    add $12,%eax
    mov %eax,.Lz_panel(%rip)
    mov %eax,.Lz_panel+4(%rip)
    add %eax,%eax
    mov R_WIDTH(%rbx),%edx
    sub %eax,%edx
    cmp $96,%edx
    jl .Lz_not_visible
    mov $760,%ecx
    cmp %ecx,%edx
    cmovg %ecx,%edx
    mov %edx,.Lz_panel+8(%rip)
    mov R_HEIGHT(%rbx),%edx
    sub %eax,%edx
    mov .Lz_ch(%rip),%eax
    lea 40(%rax,%rax),%ecx
    cmp %ecx,%edx
    jl .Lz_not_visible
    add $40,%eax
    sub %eax,%edx
    mov %edx,.Lz_available(%rip)
    mov .Lz_scene(%rip),%rax
    mov UI_ROOT(%rax),%edi
    call term_ui_node
    test %rax,%rax
    jz .Lz_not_visible
    mov %rax,%r12
    mov %rax,%rdi
    xor %esi,%esi
    call .Lz_height
    mov .Lz_available(%rip),%edx
    cmp %edx,%eax
    cmovg %edx,%eax
    mov %eax,%r14d
    add .Lz_ch(%rip),%eax
    add $40,%eax
    mov %eax,.Lz_panel+12(%rip)
    lea .Lz_rects(%rip),%rdi
    xor %eax,%eax
    mov $512,%ecx
    rep stosq
    mov %r12,%rdi
    mov .Lz_panel(%rip),%esi
    add $16,%esi
    mov .Lz_panel+4(%rip),%edx
    add .Lz_ch(%rip),%edx
    add $24,%edx
    mov .Lz_panel+8(%rip),%ecx
    sub $32,%ecx
    mov %r14d,%r8d
    xor %r9d,%r9d
    call .Lz_layout
    cmpl $0,frontend_paint_active(%rip)
    je 2f
    call .Lz_capture
2:  mov %rbx,%rdi
    mov .Lz_panel(%rip),%esi
    mov .Lz_panel+4(%rip),%edx
    mov .Lz_panel+8(%rip),%ecx
    mov .Lz_panel+12(%rip),%r8d
    mov $ZTTY_THEME_BORDER,%r9d
    call frontend_draw_rect
    mov %rbx,%rdi
    mov .Lz_panel(%rip),%esi
    inc %esi
    mov .Lz_panel+4(%rip),%edx
    inc %edx
    mov .Lz_panel+8(%rip),%ecx
    sub $2,%ecx
    mov .Lz_panel+12(%rip),%r8d
    sub $2,%r8d
    mov $ZTTY_THEME_PANEL,%r9d
    call frontend_draw_rect
    mov .Lz_panel(%rip),%eax
    add $16,%eax
    mov %eax,.Lz_auxrect(%rip)
    mov .Lz_panel+4(%rip),%eax
    add $10,%eax
    mov %eax,.Lz_auxrect+4(%rip)
    mov .Lz_panel+8(%rip),%eax
    sub $32,%eax
    mov %eax,.Lz_auxrect+8(%rip)
    mov .Lz_ch(%rip),%eax
    mov %eax,.Lz_auxrect+12(%rip)
    mov %rbx,%rdi
    lea .Lz_auxrect(%rip),%rsi
    call .Lz_subsurface
    lea .Lz_header(%rip),%rsi
    mov $(.Lz_header_end-.Lz_header),%edx
    cmpl $0,frontend_read_only(%rip)
    je 21f
    lea .Lz_readonly(%rip),%rsi
    mov $(.Lz_readonly_end-.Lz_readonly),%edx
21: lea .Lz_sub(%rip),%rdi
    mov $ZTTY_THEME_MUTED,%ecx
    call .Lz_text
    xor %r12d,%r12d
.Lz_paint_nodes:
    mov .Lz_scene(%rip),%r13
    cmp UI_COUNT(%r13),%r12d
    jae .Lz_paint_done
    imul $UI_NODE_SIZE,%r12,%rax
    lea UI_HEADER(%r13,%rax),%r13
    mov %r12d,%eax
    shl $4,%eax
    lea .Lz_rects(%rip),%r14
    add %rax,%r14
    cmpl $0,8(%r14)
    jle .Lz_next_node
    cmpl $0,12(%r14)
    jle .Lz_next_node
    cmpl $2,UI_NODE_TYPE(%r13)
    jbe .Lz_next_node
    mov %rbx,%rdi
    mov %r14,%rsi
    call .Lz_subsurface
    mov UI_NODE_TYPE(%r13),%eax
    cmp $4,%eax
    je .Lz_progress
    cmp $5,%eax
    je .Lz_button
    cmp $6,%eax
    je .Lz_image
    mov UI_NODE_STYLE(%r13),%eax
    cmp $3,%eax
    ja .Lz_next_node
    lea .Lz_colors(%rip),%rcx
    mov (%rcx,%rax,4),%ecx
    jmp .Lz_node_text
.Lz_progress:
    mov $ZTTY_THEME_FG,%ecx
    call .Lz_node_text_call
    mov .Lz_ch(%rip),%eax
    add $10,%eax
    cmp 12(%r14),%eax
    jg .Lz_next_node
    lea .Lz_sub(%rip),%rdi
    xor %esi,%esi
    mov .Lz_ch(%rip),%edx
    add $6,%edx
    mov 8(%r14),%ecx
    mov $4,%r8d
    mov $ZTTY_THEME_TRACK,%r9d
    call frontend_draw_rect
    mov 8(%r14),%eax
    imul UI_NODE_VALUE(%r13),%eax
    xor %edx,%edx
    mov $10000,%ecx
    div %ecx
    mov %eax,%ecx
    lea .Lz_sub(%rip),%rdi
    xor %esi,%esi
    mov .Lz_ch(%rip),%edx
    add $6,%edx
    mov $4,%r8d
    mov $ZTTY_THEME_ACCENT,%r9d
    call frontend_draw_rect
    jmp .Lz_next_node
.Lz_button:
    mov .Lz_ch(%rip),%eax
    add $16,%eax
    cmp 12(%r14),%eax
    jg .Lz_next_node
    mov $ZTTY_THEME_BORDER,%r9d
    cmpl $0,frontend_paint_active(%rip)
    je 31f
    mov UI_NODE_ID(%r13),%eax
    cmp .Lz_focus(%rip),%eax
    jne 31f
    mov $ZTTY_THEME_ACCENT,%r9d
31: lea .Lz_sub(%rip),%rdi
    xor %esi,%esi
    xor %edx,%edx
    mov 8(%r14),%ecx
    mov 12(%r14),%r8d
    call frontend_draw_rect
    mov $ZTTY_THEME_PANEL,%r9d
    mov $ZTTY_THEME_DISABLED,%r15d
    cmpl $0,frontend_read_only(%rip)
    jne 32f
    cmpl $0,UI_NODE_ENABLED(%r13)
    je 32f
    mov $ZTTY_THEME_BUTTON,%r9d
    mov $ZTTY_THEME_BRIGHT,%r15d
32: lea .Lz_sub(%rip),%rdi
    mov $1,%esi
    mov $1,%edx
    mov 8(%r14),%ecx
    sub $2,%ecx
    mov 12(%r14),%r8d
    sub $2,%r8d
    call frontend_draw_rect
    mov %r15d,%ecx
    mov $12,%edi
    mov $8,%esi
    call .Lz_inset_text
    jmp .Lz_next_node
.Lz_image:
    mov UI_NODE_COLS(%r13),%eax
    imul .Lz_cw(%rip),%eax
    cmp 8(%r14),%eax
    cmovg 8(%r14),%eax
    mov %eax,.Lz_auxrect+8(%rip)
    mov UI_NODE_ROWS(%r13),%eax
    imul .Lz_ch(%rip),%eax
    cmp 12(%r14),%eax
    cmovg 12(%r14),%eax
    mov %eax,.Lz_auxrect+12(%rip)
    movq $0,.Lz_auxrect(%rip)
    mov $-1,%rdx
    cmpl $0,UI_NODE_GENERATION_PRESENT(%r13)
    je 4f
    mov UI_NODE_GENERATION(%r13),%rdx
4:  lea .Lz_sub(%rip),%rdi
    mov UI_NODE_IMAGE(%r13),%esi
    lea .Lz_auxrect(%rip),%rcx
    call frontend_draw_image
    test %eax,%eax
    jnz .Lz_next_node
    lea .Lz_sub(%rip),%rdi
    xor %esi,%esi
    xor %edx,%edx
    mov .Lz_auxrect+8(%rip),%ecx
    mov .Lz_auxrect+12(%rip),%r8d
    mov $ZTTY_THEME_INPUT,%r9d
    call frontend_draw_rect
    mov $8,%edi
    mov $8,%esi
    mov $ZTTY_THEME_MUTED,%ecx
    call .Lz_inset_text
    jmp .Lz_next_node
.Lz_node_text:
    call .Lz_node_text_call
.Lz_next_node:
    inc %r12d
    jmp .Lz_paint_nodes
.Lz_not_visible:
    cmpl $0,frontend_paint_active(%rip)
    je .Lz_paint_done
    call frontend_scene_invalidate
.Lz_paint_done:
    xor %eax,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lz_node_text_call:
    lea .Lz_sub(%rip),%rdi
    mov UI_NODE_TEXT(%r13),%rsi
    add .Lz_scene(%rip),%rsi
    mov UI_NODE_TEXT_LEN(%r13),%edx
    jmp .Lz_text
.Lz_inset_text: # edi x inset,esi y inset,ecx color
    mov %ecx,%r9d
    mov %edi,%eax
    shl $2,%eax
    mov .Lz_sub+R_STRIDE(%rip),%edx
    imul %esi,%edx
    add %edx,%eax
    add %rax,.Lz_sub(%rip)
    add %edi,%edi
    sub %edi,.Lz_sub+R_WIDTH(%rip)
    add %esi,%esi
    sub %esi,.Lz_sub+R_HEIGHT(%rip)
    cmpl $0,.Lz_sub+R_WIDTH(%rip)
    jle 9f
    cmpl $0,.Lz_sub+R_HEIGHT(%rip)
    jle 9f
    mov %r9d,%ecx
    jmp .Lz_node_text_call
9:  ret

# Snapshot current geometry and node rectangles only for the focused pane.
.Lz_capture:
    push %rbx
    mov .Lz_scene(%rip),%rbx
    mov UI_SURFACE(%rbx),%rax
    cmp .Lz_hit_surface(%rip),%rax
    jne 1f
    mov UI_REVISION(%rbx),%rax
    cmp .Lz_hit_revision(%rip),%rax
    jne 1f
    mov UI_CHANGE(%rbx),%rax
    cmp .Lz_hit_change(%rip),%rax
    jne 1f
    mov frontend_context_id(%rip),%rax
    cmp .Lz_hit_context(%rip),%rax
    jne 1f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lz_hit_epoch(%rip),%rax
    jne 1f
    mov .Lz_panel(%rip),%rax
    cmp .Lz_hit_panel(%rip),%rax
    jne 1f
    mov .Lz_panel+8(%rip),%rax
    cmp .Lz_hit_panel+8(%rip),%rax
    je 2f
1:  call frontend_scene_blur
2:  mov UI_SURFACE(%rbx),%rax
    mov %rax,.Lz_hit_surface(%rip)
    mov UI_REVISION(%rbx),%rax
    mov %rax,.Lz_hit_revision(%rip)
    mov UI_CHANGE(%rbx),%rax
    mov %rax,.Lz_hit_change(%rip)
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lz_hit_context(%rip)
    mov frontend_owner_epoch(%rip),%rax
    mov %rax,.Lz_hit_epoch(%rip)
    mov frontend_generation(%rip),%eax
    mov %eax,.Lz_hit_generation(%rip)
    lea .Lz_hit_panel(%rip),%rdi
    lea .Lz_panel(%rip),%rsi
    mov $2,%ecx
    rep movsq
    mov UI_COUNT(%rbx),%eax
    mov %eax,.Lz_hit_count(%rip)
    lea UI_HEADER(%rbx),%rsi
    lea .Lz_hit_items(%rip),%rdi
    lea .Lz_rects(%rip),%rdx
    mov .Lz_hit_count(%rip),%ecx
3:  test %ecx,%ecx
    jz 4f
    mov UI_NODE_ID(%rsi),%eax
    mov %eax,(%rdi)
    mov (%rdx),%rax
    mov %rax,4(%rdi)
    mov 8(%rdx),%rax
    mov %rax,12(%rdi)
    mov UI_NODE_TYPE(%rsi),%eax
    mov %eax,20(%rdi)
    mov UI_NODE_ENABLED(%rsi),%eax
    mov %eax,24(%rdi)
    add $UI_NODE_SIZE,%rsi
    add $16,%rdx
    add $32,%rdi
    dec %ecx
    jmp 3b
4:  movl $1,.Lz_valid(%rip)
    pop %rbx
    ret

.popsection # remaining optional function placement
.Lz_current: # bool; no stale hit can activate after update, control or resize
    cmpl $0,.Lz_valid(%rip)
    je 8f
    mov frontend_context_id(%rip),%rax
    cmp .Lz_hit_context(%rip),%rax
    jne 8f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lz_hit_epoch(%rip),%rax
    jne 8f
    mov frontend_generation(%rip),%eax
    cmp .Lz_hit_generation(%rip),%eax
    jne 8f
    push %rbx
    call term_ui_scene
    test %rax,%rax
    jz 7f
    mov UI_SURFACE(%rax),%rdx
    cmp .Lz_hit_surface(%rip),%rdx
    jne 7f
    mov UI_REVISION(%rax),%rdx
    cmp .Lz_hit_revision(%rip),%rdx
    jne 7f
    mov UI_CHANGE(%rax),%rdx
    cmp .Lz_hit_change(%rip),%rdx
    jne 7f
    mov $1,%eax
    pop %rbx
    ret
7:  pop %rbx
8:  xor %eax,%eax
    ret
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lz_contains: # rect,rsi x,edx y ->bool; positive pixel sizes
    cmp (%rdi),%esi
    jl 8f
    cmp 4(%rdi),%edx
    jl 8f
    mov (%rdi),%eax
    add 8(%rdi),%eax
    cmp %eax,%esi
    jge 8f
    mov 4(%rdi),%eax
    add 12(%rdi),%eax
    cmp %eax,%edx
    jge 8f
    mov $1,%eax
    ret
8:  xor %eax,%eax
    ret
.Lz_button_at: # esi x,edx y ->node id/0
    push %rbx
    push %r12
    push %r13
    mov %esi,%r12d
    mov %edx,%r13d
    lea .Lz_hit_items(%rip),%rbx
    movl $0,.Lz_hit_i(%rip)
1:  mov .Lz_hit_i(%rip),%eax
    cmp .Lz_hit_count(%rip),%eax
    jae 8f
    cmpl $5,20(%rbx)
    jne 2f
    cmpl $0,24(%rbx)
    je 2f
    mov .Lz_ch(%rip),%eax
    add $16,%eax
    cmp 16(%rbx),%eax
    jg 2f
    lea 4(%rbx),%rdi
    mov %r12d,%esi
    mov %r13d,%edx
    call .Lz_contains
    test %eax,%eax
    jz 2f
    mov (%rbx),%eax
    jmp 9f
2:  add $32,%rbx
    incl .Lz_hit_i(%rip)
    jmp 1b
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret
.Lz_activate: # edi node
    cmpl $0,frontend_read_only(%rip)
    jne 9f
    mov frontend_ui_action_hook(%rip),%rax
    test %rax,%rax
    jz 9f
    mov .Lz_hit_surface(%rip),%rsi
    mov .Lz_hit_revision(%rip),%rdx
    jmp *%rax
9:  ret
.Lz_dirty:
    jmp frontend_ui_invalidate

.popsection # remaining optional function placement
frontend_scene_pointer:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    cmp $3,%ebx
    jne 100f
    mov $1,%r14d
100:
    cmp $4,%ebx
    jne 1f
    mov $4,%r14d
1:  cmp $1,%r14d
    jb .Lz_pointer_no
    cmp $11,%r14d
    ja .Lz_pointer_no
    mov $1,%r15d
    mov %r14d,%ecx
    shl %cl,%r15d
    cmp $2,%ebx
    jne 3f
    test .Lz_swallowed(%rip),%r15d
    jz .Lz_pointer_no
    not %r15d
    and %r15d,.Lz_swallowed(%rip)
    mov .Lz_pressed(%rip),%r15d
    movl $0,.Lz_pressed(%rip)
    cmp $1,%r14d
    jne .Lz_pointer_yes
    test %r15d,%r15d
    jz .Lz_pointer_yes
    call .Lz_current
    test %eax,%eax
    jz .Lz_pointer_yes
    mov %r12d,%esi
    mov %r13d,%edx
    call .Lz_button_at
    cmp %r15d,%eax
    jne .Lz_pointer_yes
    mov %r15d,%edi
    call .Lz_activate
    jmp .Lz_pointer_yes
3:  call .Lz_current
    test %eax,%eax
    jz .Lz_pointer_no
    lea .Lz_hit_panel(%rip),%rdi
    mov %r12d,%esi
    mov %r13d,%edx
    call .Lz_contains
    test %eax,%eax
    jnz 4f
    cmp $1,%ebx
    jne .Lz_pointer_no
    call frontend_scene_blur
    call .Lz_dirty
    jmp .Lz_pointer_no
4:  cmp $1,%ebx
    jne .Lz_pointer_yes
    or %r15d,.Lz_swallowed(%rip)
    cmp $1,%r14d
    jne .Lz_pointer_yes
    call frontend_scene_blur
    cmpl $0,frontend_read_only(%rip)
    jne .Lz_pointer_yes
    mov %r12d,%esi
    mov %r13d,%edx
    call .Lz_button_at
    mov %eax,.Lz_focus(%rip)
    mov %eax,.Lz_pressed(%rip)
    call .Lz_dirty
.Lz_pointer_yes:
    mov $1,%eax
    jmp .Lz_pointer_return
.Lz_pointer_no:
    xor %eax,%eax
.Lz_pointer_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_scene_key:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %edx,%r12d
    mov %ecx,%r13d
    test %ecx,%ecx
    jnz 1f
    cmp .Lz_swallow_key(%rip),%ebx
    jne 1f
    movl $0,.Lz_swallow_key(%rip)
    jmp 8f
1:  cmpl $0,.Lz_focus(%rip)
    je 9f
    mov %ebx,.Lz_swallow_key(%rip)
    call .Lz_current
    test %eax,%eax
    jz 6f
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    test %r13d,%r13d
    jz 8f
    cmp $0xff1b,%ebx
    je 7f
    cmp $0xff09,%ebx
    je 3f
    cmp $0xfe20,%ebx
    je 3f
    cmp $1,%r13d
    jne 8f
    cmp $0xff0d,%ebx
    je 2f
    cmp $0xff8d,%ebx
    je 2f
    cmp $32,%ebx
    jne 8f
2:  mov .Lz_focus(%rip),%edi
    call .Lz_activate
    jmp 8f
3:  mov $1,%r13d
    test $1,%r12d
    jnz 31f
    cmp $0xfe20,%ebx
    jne 32f
31: mov $-1,%r13d
32: xor %ebx,%ebx
    lea .Lz_hit_items(%rip),%rdi
    mov .Lz_focus(%rip),%eax
33: cmp .Lz_hit_count(%rip),%ebx
    jae 8f
    mov %ebx,%edx
    shl $5,%edx
    cmp (%rdi,%rdx),%eax
    je 4f
    inc %ebx
    jmp 33b
4:  mov .Lz_hit_count(%rip),%r12d
41: test %r12d,%r12d
    jz 8f
    dec %r12d
    add %r13d,%ebx
    test %ebx,%ebx
    jns 42f
    mov .Lz_hit_count(%rip),%ebx
    dec %ebx
42: cmp .Lz_hit_count(%rip),%ebx
    jb 43f
    xor %ebx,%ebx
43: mov %ebx,%eax
    shl $5,%eax
    lea .Lz_hit_items(%rip),%rdi
    add %rax,%rdi
    cmpl $5,20(%rdi)
    jne 41b
    cmpl $0,24(%rdi)
    je 41b
    mov .Lz_ch(%rip),%eax
    add $16,%eax
    cmp 16(%rdi),%eax
    jg 41b
    mov (%rdi),%eax
    mov %eax,.Lz_focus(%rip)
    call .Lz_dirty
    jmp 8f
6:  # A removed/replaced scene no longer owns a new physical key. Retain
    # release ownership above only for a key whose press was actually used.
    movl $0,.Lz_swallow_key(%rip)
    call frontend_scene_blur
    call .Lz_dirty
    jmp 9f
7:  call frontend_scene_blur
    call .Lz_dirty
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lz_colors: .long ZTTY_THEME_FG,ZTTY_THEME_BRIGHT,ZTTY_THEME_MUTED,ZTTY_THEME_ACCENT
.Lz_header: .ascii "ztty UI   Click to focus   Tab select   Enter activate   Esc return"
.Lz_header_end:
.Lz_readonly: .ascii "ztty UI   Read-only preview"
.Lz_readonly_end:
.section .bss
.balign 16
.Lz_scene: .skip 8
.Lz_line_end: .skip 8
.Lz_ch: .skip 4
.Lz_cw: .skip 4
.Lz_available: .skip 4
.Lz_panel: .skip 16
.Lz_auxrect: .skip 16
.Lz_sub: .skip 40
.Lz_heights: .skip 256*4
.Lz_rects: .skip 256*16
.Lz_hit_items: .skip 256*32
.Lz_hit_panel: .skip 16
.balign 8
.Lz_hit_surface: .skip 8
.Lz_hit_revision: .skip 8
.Lz_hit_change: .skip 8
.Lz_hit_context: .skip 8
.Lz_hit_epoch: .skip 8
.Lz_hit_count: .skip 4
.Lz_hit_generation: .skip 4
.Lz_hit_i: .skip 4
.pushsection .bss.hot,"aw",@nobits
.balign 4
.Lhot_scene_flags_begin:
.Lz_valid: .skip 4
.Lz_focus: .skip 4
.Lz_pressed: .skip 4
.Lz_swallowed: .skip 4
.Lz_swallow_key: .skip 4
.Lhot_scene_flags_end:
.popsection
.skip .Lhot_scene_flags_end-.Lhot_scene_flags_begin
.section .note.GNU-stack,"",@progbits
