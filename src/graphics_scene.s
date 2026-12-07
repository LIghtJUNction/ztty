# Image ownership, placement geometry and CPU composition shared by frontends.
.include "graphics.inc"
.section .text
.global gfx_find,gfx_install,gfx_clear_image,gfx_prepare,gfx_place,gfx_geometry
.global gfx_rect,gfx_dirty,gfx_prune,gfx_delete,gfx_new_placement
.global gfx_identity_generation
.global term_graphics_event,gfx_paint,gfx_dump_json

# Find an image in the active scene: id takes precedence, otherwise number.
# Returns global slot index, or -1. Number lookup uses latest generation.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_find:
    mov term_alt_active(%rip),%r8d
    and $1,%r8d
    shl $7,%r8d
    lea 128(%r8),%r9d
    mov $-1,%eax
    xor %r10d,%r10d
1:  imul $GI_SIZE,%r8,%rdx
    lea gfx_images(%rip),%rcx
    add %rdx,%rcx
    cmpl $0,GI_USED(%rcx)
    je 4f
    test %edi,%edi
    jz 2f
    cmp GI_ID(%rcx),%edi
    jne 4f
    mov %r8d,%eax
    ret
2:  test %esi,%esi
    jz 4f
    cmp GI_NUMBER(%rcx),%esi
    jne 4f
    lea gfx_identity_generation(%rip),%rdx
    cmp (%rdx,%r8,4),%r10d
    ja 4f
    mov (%rdx,%r8,4),%r10d
    mov %r8d,%eax
4:  inc %r8d
    cmp %r9d,%r8d
    jb 1b
    ret

.popsection # optional function placement
gfx_dirty:
    incq gfx_revision(%rip)
    jmp term_mark_all

# Drop a fully owned image and every placement referring to it.
gfx_clear_image:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    imul $GI_SIZE,%rdi,%r12
    lea gfx_images(%rip),%rax
    add %rax,%r12
    cmpl $0,GI_USED(%r12)
    je 4f
    mov GI_SCENE(%r12),%eax
    imul $G_SCENE_SIZE,%rax,%rax
    lea gfx_scenes(%rip),%r13
    add %rax,%r13
    decl G_SCENE_COUNT(%r13)
    testl $2,GI_ANONYMOUS(%r12)
    jz 5f
    decl G_SCENE_SIXELS(%r13)
5:
    mov GI_BYTES(%r12),%rax
    mov GI_FRAME_COUNT(%r12),%ecx
    test %ecx,%ecx
    jz 6f
    imul %rcx,%rax
6:
    sub %rax,G_SCENE_BYTES(%r13)
    mov %ebx,%edi
    call gfx_animation_release
1:  mov %r12,%rdi
    xor %eax,%eax
    mov $GI_SIZE/8,%ecx
    rep stosq
    lea gfx_placements(%rip),%rdx
    mov $1024,%ecx
2:  cmpl $0,GP_USED(%rdx)
    je 3f
    cmp GP_IMAGE(%rdx),%ebx
    jne 3f
    movl $0,GP_USED(%rdx)
3:  add $GP_SIZE,%rdx
    dec %ecx
    jnz 2b
4:  pop %r13
    pop %r12
    pop %rbx
    ret

# Install decoded {pointer,bytes,width,height}. Ownership moves only on
# success. Existing pixels and placements survive every validation failure.
# rdi=decoded, esi=id (zero allocates), edx=number; returns image slot/-errno.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_install:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %esi,%r13d
    mov %edx,%r14d
    test %r13d,%r13d
    jnz 2f
1:  mov gfx_next_id(%rip),%r13d
    incl gfx_next_id(%rip)
    test %r13d,%r13d
    jz 1b
    mov %r13d,%edi
    xor %esi,%esi
    call gfx_find
    test %eax,%eax
    jns 1b
2:  mov %r13d,%edi
    xor %esi,%esi
    call gfx_find
    mov %eax,%ebx
    call gfx_scene
    mov %rax,%r15
    mov G_SCENE_BYTES(%rax),%rdx
    test %ebx,%ebx
    js 3f
    imul $GI_SIZE,%rbx,%rax
    lea gfx_images(%rip),%rcx
    add %rax,%rcx
    mov GI_BYTES(%rcx),%rax
    mov GI_FRAME_COUNT(%rcx),%ecx
    test %ecx,%ecx
    jz 31f
    imul %rcx,%rax
31: sub %rax,%rdx
3:  add 8(%r12),%rdx
    jc .Linstall_space
    cmp $G_MAX_IMAGE,%rdx
    ja .Linstall_space
    test %ebx,%ebx
    jns 6f
    mov term_alt_active(%rip),%ebx
    and $1,%ebx
    shl $7,%ebx
    lea 128(%rbx),%r8d
4:  imul $GI_SIZE,%rbx,%rax
    lea gfx_images(%rip),%rcx
    cmpl $0,GI_USED(%rcx,%rax)
    je 7f
    inc %ebx
    cmp %r8d,%ebx
    jb 4b
    jmp .Linstall_space
6:  mov %ebx,%edi
    call gfx_clear_image
7:  imul $GI_SIZE,%rbx,%rax
    lea gfx_images(%rip),%rdi
    add %rax,%rdi
    mov %rdi,%r8
    xor %eax,%eax
    mov $GI_SIZE/8,%ecx
    rep stosq
    mov (%r12),%rax
    mov %rax,GI_PIXELS(%r8)
    mov 8(%r12),%rax
    mov %rax,GI_BYTES(%r8)
    add %rax,G_SCENE_BYTES(%r15)
    incl G_SCENE_COUNT(%r15)
    mov 16(%r12),%rax
    mov %rax,GI_WIDTH(%r8)
    mov %r13d,GI_ID(%r8)
    mov %r14d,GI_NUMBER(%r8)
    movl $1,GI_USED(%r8)
    mov term_alt_active(%rip),%eax
    and $1,%eax
    mov %eax,GI_SCENE(%r8)
    mov gfx_generation(%rip),%eax
    incl gfx_generation(%rip)
    mov %eax,GI_GENERATION(%r8)
    lea gfx_identity_generation(%rip),%rdx
    mov %eax,(%rdx,%rbx,4)
    movq $0,(%r12)
    mov %r13d,gfx_resolved_id(%rip)
    lea gfx_content_revision(%rip),%rdx
    mov gfx_revision(%rip),%rax
    inc %rax
    mov %rax,(%rdx,%rbx,8)
    call gfx_prune
    call gfx_dirty
    mov %ebx,%eax
    jmp .Linstall_return
.Linstall_space:
    mov $-28,%eax
.Linstall_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Prepare a validated Kitty placement without mutating a scene.
# edi=image width, esi=image height; image slot is supplied to gfx_place.
gfx_prepare:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov %esi,%r13d
    lea gfx_new_placement(%rip),%rdi
    mov %rdi,%rbx
    xor %eax,%eax
    mov $GP_SIZE/8,%ecx
    rep stosq
    movl $1,GP_USED(%rbx)
    movl $1,GP_SCALE_Y(%rbx)
    mov term_alt_active(%rip),%eax
    and $1,%eax
    mov %eax,GP_SCENE(%rbx)
    mov gfx_cmd+GC_p(%rip),%eax
    mov %eax,GP_ID(%rbx)
    mov term_cursor_x(%rip),%eax
    mov %eax,GP_COL(%rbx)
    mov term_cursor_y(%rip),%eax
    mov %eax,GP_ROW(%rbx)
    mov gfx_cmd+GC_x(%rip),%eax
    cmp %r12d,%eax
    jae .Lprepare_bad
    mov %eax,GP_SX(%rbx)
    sub %eax,%r12d
    mov gfx_cmd+GC_y(%rip),%eax
    cmp %r13d,%eax
    jae .Lprepare_bad
    mov %eax,GP_SY(%rbx)
    sub %eax,%r13d
    mov gfx_cmd+GC_w(%rip),%eax
    test %eax,%eax
    jz 1f
    cmp %eax,%r12d
    cmova %eax,%r12d
1:  mov %r12d,GP_SW(%rbx)
    mov gfx_cmd+GC_h(%rip),%eax
    test %eax,%eax
    jz 2f
    cmp %eax,%r13d
    cmova %eax,%r13d
2:  mov %r13d,GP_SH(%rbx)
    mov gfx_cmd+GC_c(%rip),%eax
    cmp $65535,%eax
    ja .Lprepare_bad
    mov %eax,GP_COLS(%rbx)
    mov gfx_cmd+GC_r(%rip),%eax
    cmp $65535,%eax
    ja .Lprepare_bad
    mov %eax,GP_ROWS(%rbx)
    mov gfx_cmd+GC_X(%rip),%eax
    cmp term_cell_width(%rip),%eax
    jae .Lprepare_bad
    mov %eax,GP_XOFF(%rbx)
    mov gfx_cmd+GC_Y(%rip),%eax
    cmp term_cell_height(%rip),%eax
    jae .Lprepare_bad
    mov %eax,GP_YOFF(%rbx)
    mov gfx_cmd+GC_z(%rip),%eax
    mov %eax,GP_Z(%rbx)
    cmpl $1,gfx_cmd+GC_U(%rip)
    ja .Lprepare_bad
    mov gfx_cmd+GC_U(%rip),%eax
    test %eax,%eax
    jz 21f
    movl $1,gfx_virtual_seen(%rip)
21:
    shl $1,%eax
    mov %eax,GP_FLAGS(%rbx)
    mov gfx_cmd+GC_P(%rip),%eax
    mov %eax,GP_PARENT_IMAGE(%rbx)
    mov gfx_cmd+GC_Q(%rip),%eax
    mov %eax,GP_PARENT_PLACEMENT(%rbx)
    mov gfx_cmd+GC_H(%rip),%eax
    mov %eax,GP_HORIZONTAL(%rbx)
    mov gfx_cmd+GC_V(%rip),%eax
    mov %eax,GP_VERTICAL(%rbx)
    mov %rbx,%rdi
    call gfx_validate_parent
    test %eax,%eax
    js .Lprepare_bad
    mov %rbx,%rdi
    call gfx_geometry
    xor %eax,%eax
    jmp .Lprepare_return
.Lprepare_bad:
    mov $-22,%eax
.Lprepare_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

# Width/height and centering inset use 64-bit intermediates and preserve
# aspect ratio exactly. The offset is independent from the requested box.
# rdi=placement; eax=w, edx=h, r8d=inset x, r9d=inset y.
gfx_geometry:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov GP_SW(%rbx),%r10d
    mov GP_SH(%rbx),%r11d
    mov GP_SCALE_Y(%rbx),%eax
    imul %rax,%r11
    mov GP_COLS(%rbx),%r12d
    mov term_cell_width(%rip),%eax
    imul %rax,%r12
    mov GP_ROWS(%rbx),%r13d
    mov term_cell_height(%rip),%eax
    imul %rax,%r13
    mov %r10,%r8
    mov %r11,%r9
    test %r12,%r12
    jz 2f
    test %r13,%r13
    jz 1f
    mov %r10,%rax
    imul %r13,%rax
    mov %r11,%rdx
    imul %r12,%rdx
    cmp %rdx,%rax
    jbe 3f
1:  mov %r12,%r8
    mov %r11,%rax
    imul %r12,%rax
    xor %edx,%edx
    div %r10
    test %rax,%rax
    jnz 4f
    inc %eax
4:  mov %rax,%r9
    jmp 5f
2:  test %r13,%r13
    jz 5f
3:  mov %r13,%r9
    mov %r10,%rax
    imul %r13,%rax
    xor %edx,%edx
    div %r11
    test %rax,%rax
    jnz 6f
    inc %eax
6:  mov %rax,%r8
5:  mov $0xffffffff,%eax
    cmp %rax,%r8
    cmova %rax,%r8
    cmp %rax,%r9
    cmova %rax,%r9
    mov %r8d,GP_WIDTH(%rbx)
    mov %r9d,GP_HEIGHT(%rbx)
    mov %r8d,%eax
    mov %r9d,%edx
    test %r12,%r12
    jnz 7f
    mov %r8,%r12
7:  test %r13,%r13
    jnz 8f
    mov %r9,%r13
8:  sub %r8,%r12
    inc %r12
    shr $1,%r12
    sub %r9,%r13
    inc %r13
    shr $1,%r13
    mov %r12d,%r8d
    mov %r13d,%r9d
    pop %r13
    pop %r12
    pop %rbx
    ret

# Find a placement key in the active scene. rdi=image id, esi=placement id.
gfx_find_placement:
    mov term_alt_active(%rip),%r8d
    and $1,%r8d
    mov %r8d,%r9d
    shl $9,%r8d
    imul $GP_SIZE,%r8,%r8
    lea gfx_placements(%rip),%rax
    add %r8,%rax
    mov $512,%ecx
1:  cmpl $0,GP_USED(%rax)
    je 2f
    cmp GP_ID(%rax),%esi
    jne 2f
    mov GP_IMAGE(%rax),%edx
    imul $GI_SIZE,%rdx,%rdx
    lea gfx_images(%rip),%r10
    cmp GI_ID(%r10,%rdx),%edi
    je 3f
2:  add $GP_SIZE,%rax
    dec %ecx
    jnz 1b
    xor %eax,%eax
3:  ret

gfx_validate_parent:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov GP_PARENT_IMAGE(%rbx),%edi
    test %edi,%edi
    jnz 1f
    mov GP_PARENT_PLACEMENT(%rbx),%eax
    or GP_HORIZONTAL(%rbx),%eax
    or GP_VERTICAL(%rbx),%eax
    jnz 8f
    jmp 7f
1:  testl $2,GP_FLAGS(%rbx)
    jnz 8f
    mov GP_PARENT_PLACEMENT(%rbx),%esi
    xor %r12d,%r12d
2:  inc %r12d
    cmp $16,%r12d
    ja 8f
    cmp gfx_resolved_id(%rip),%edi
    jne 3f
    cmp GP_ID(%rbx),%esi
    je 8f
3:  call gfx_find_placement
    test %rax,%rax
    jz 8f
    mov GP_PARENT_IMAGE(%rax),%edi
    mov GP_PARENT_PLACEMENT(%rax),%esi
    test %edi,%edi
    jnz 2b
    orl $4,GP_FLAGS(%rbx)
    # Replacing an ancestor must not make an existing descendant exceed the
    # same16-link bound, even when the new parent's own chain is valid.
    mov term_alt_active(%rip),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%r13
    add %rax,%r13
    mov $512,%r14d
.Lparent_child:
    cmpl $0,GP_USED(%r13)
    je .Lparent_next_child
    mov GP_PARENT_IMAGE(%r13),%edi
    mov GP_PARENT_PLACEMENT(%r13),%esi
    mov $1,%r15d
.Lparent_ancestor:
    test %edi,%edi
    jz .Lparent_next_child
    cmp gfx_resolved_id(%rip),%edi
    jne .Lparent_walk
    cmp GP_ID(%rbx),%esi
    jne .Lparent_walk
    lea (%r12,%r15),%eax
    cmp $16,%eax
    ja 8f
    jmp .Lparent_next_child
.Lparent_walk:
    call gfx_find_placement
    test %rax,%rax
    jz .Lparent_next_child
    mov GP_PARENT_IMAGE(%rax),%edi
    mov GP_PARENT_PLACEMENT(%rax),%esi
    inc %r15d
    cmp $16,%r15d
    jbe .Lparent_ancestor
.Lparent_next_child:
    add $GP_SIZE,%r13
    dec %r14d
    jnz .Lparent_child
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%eax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Commit prepared placement. rdi=image slot, esi=1 advances Kitty cursor.
gfx_place:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov %esi,%r13d
    lea gfx_new_placement(%rip),%rbx
    mov %r12d,GP_IMAGE(%rbx)
    mov GP_ID(%rbx),%esi
    test %esi,%esi
    jz 1f
    imul $GI_SIZE,%r12,%rax
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rax),%edi
    call gfx_find_placement
    test %rax,%rax
    jnz 3f
1:  mov GP_SCENE(%rbx),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rdx
    add %rdx,%rax
    mov $512,%ecx
2:  cmpl $0,GP_USED(%rax)
    je 3f
    add $GP_SIZE,%rax
    dec %ecx
    jnz 2b
    mov $-28,%eax
    jmp 9f
3:  mov %rax,%rdi
    mov %rbx,%rsi
    mov $GP_SIZE/8,%ecx
    rep movsq
    call gfx_prune
    call gfx_dirty
    test %r13d,%r13d
    jz 8f
    cmpl $0,gfx_cmd+GC_C(%rip)
    jne 8f
    testl $6,GP_FLAGS(%rbx)
    jnz 8f
    mov GP_COLS(%rbx),%r12d
    test %r12d,%r12d
    jnz 4f
    mov GP_WIDTH(%rbx),%eax
    mov GP_XOFF(%rbx),%ecx
    add %rcx,%rax
    mov term_cell_width(%rip),%ecx
    lea -1(%rax,%rcx),%rax
    xor %edx,%edx
    div %rcx
    mov %eax,%r12d
4:  mov GP_ROWS(%rbx),%esi
    test %esi,%esi
    jnz 5f
    mov GP_HEIGHT(%rbx),%eax
    mov GP_YOFF(%rbx),%ecx
    add %rcx,%rax
    mov term_cell_height(%rip),%ecx
    lea -1(%rax,%rcx),%rax
    xor %edx,%edx
    div %rcx
    mov %eax,%esi
5:  mov %r12d,%edi
    xor %edx,%edx
    call term_image_advance
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Remove children whose parent disappeared, including cascading removals.
gfx_prune:
    push %rbx
    push %r12
    push %r13
    mov $16,%r13d
1:  lea gfx_placements(%rip),%rbx
    xor %r12d,%r12d
2:  cmpl $0,GP_USED(%rbx)
    je 3f
    mov GP_SCENE(%rbx),%eax
    cmp term_alt_active(%rip),%eax
    jne 3f
    mov GP_PARENT_IMAGE(%rbx),%edi
    test %edi,%edi
    jz 3f
    mov GP_PARENT_PLACEMENT(%rbx),%esi
    call gfx_find_placement
    test %rax,%rax
    jnz 3f
    movl $0,GP_USED(%rbx)
3:  add $GP_SIZE,%rbx
    inc %r12d
    cmp $1024,%r12d
    jb 2b
    dec %r13d
    jnz 1b
    pop %r13
    pop %r12
    pop %rbx
    ret

# Resolve geometry to pixel rectangle. View offset is supplied in esi.
# Returns x in rax, y in rdx, w/h in r8d/r9d; carry set when no anchor.
gfx_rect:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    call gfx_geometry
    mov %eax,(%rsp)
    mov %edx,4(%rsp)
    add GP_XOFF(%rbx),%r8d
    add GP_YOFF(%rbx),%r9d
    mov %r8d,8(%rsp)
    mov %r9d,12(%rsp)
    xor %r13d,%r13d
    xor %r14d,%r14d
    mov $17,%r15d
1:  mov GP_PARENT_IMAGE(%rbx),%edi
    test %edi,%edi
    jz 3f
    movslq GP_HORIZONTAL(%rbx),%rax
    add %rax,%r13
    movslq GP_VERTICAL(%rbx),%rax
    add %rax,%r14
    mov GP_PARENT_PLACEMENT(%rbx),%esi
    call gfx_find_placement
    test %rax,%rax
    jz 8f
    mov %rax,%rbx
    dec %r15d
    jnz 1b
    jmp 8f
3:  testl $2,GP_FLAGS(%rbx)
    jz 31f
    mov %rbx,%rdi
    call gfx_placeholder_anchor
    jc 8f
    add %rax,%r13
    add %rdx,%r14
    jmp 32f
31:
    movslq GP_COL(%rbx),%rax
    add %rax,%r13
    movslq GP_ROW(%rbx),%rax
    add %rax,%r14
    add %r12,%r14
32:
    mov term_cell_width(%rip),%eax
    imul %rax,%r13
    mov term_cell_height(%rip),%eax
    imul %rax,%r14
    mov 8(%rsp),%eax
    add %r13,%rax
    mov 12(%rsp),%edx
    add %r14,%rdx
    mov (%rsp),%r8d
    mov 4(%rsp),%r9d
    clc
    jmp 9f
8:  stc
9:  lea 16(%rsp),%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
.section .bss
.balign 16
gfx_new_placement: .skip GP_SIZE
# Keep the original graphics object size and subsequent object addresses.
.skip 1024
.pushsection .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_graphics_identity_begin:
gfx_identity_generation: .skip 1024
.Lhot_graphics_identity_end:
.if (.Lhot_graphics_identity_end-.Lhot_graphics_identity_begin) != 1024
.error "hot graphics_identity span changed"
.endif
.popsection
.section .note.GNU-stack,"",@progbits
