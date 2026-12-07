# Shared integer RGBA compositor. Scaling maps are built once per draw row
# transform; opaque pixels use a direct channel shuffle and alpha is exact.
.include "graphics.inc"
.section .text
.global gfx_paint,gfx_draw,gfx_paint_invalidate
gfx_paint_invalidate:
    movq $-1,gp_sorted_revision(%rip)
    ret
gfx_paint:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %esi,%r13d
    cmpl $0,gfx_virtual_seen(%rip)
    je 0f
    cmp $-2,%r13d
    jne .Lpaint_refresh_placeholders
    call gfx_placeholder_invalidate
.Lpaint_refresh_placeholders:
    call gfx_placeholder_refresh
0:
    cmpq $0,GS_PIXELS(%r12)
    je .Lpaint_return
    cmpl $0,GS_WIDTH(%r12)
    je .Lpaint_return
    cmpl $262144,GS_WIDTH(%r12)
    ja .Lpaint_return
    cmpl $0,GS_HEIGHT(%r12)
    je .Lpaint_return
    mov GS_WIDTH(%r12),%eax
    shl $2,%rax
    cmp GS_STRIDE(%r12),%eax
    ja .Lpaint_return
    call gfx_scene
    cmpl $0,G_SCENE_COUNT(%rax)
    je .Lpaint_return
    mov gfx_revision(%rip),%rax
    cmp gp_sorted_revision(%rip),%rax
    jne .Lpaint_sort
    mov term_alt_active(%rip),%eax
    cmp gp_sorted_scene(%rip),%eax
    je .Lpaint_sorted
.Lpaint_sort:
    mov gfx_revision(%rip),%rax
    mov %rax,gp_sorted_revision(%rip)
    mov term_alt_active(%rip),%eax
    mov %eax,gp_sorted_scene(%rip)
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rbx
    add %rax,%rbx
    mov $512,%r14d
    xor %r15d,%r15d
.Lpaint_sort_loop:
    cmpl $0,GP_USED(%rbx)
    je .Lpaint_sort_next
    mov GP_Z(%rbx),%eax
    xor $0x80000000,%eax
    shl $32,%rax
    mov GP_IMAGE(%rbx),%ecx
    imul $GI_SIZE,%rcx,%rcx
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rcx),%edx
    or %rdx,%rax
    mov %r15d,%ecx
    shl $4,%rcx
    lea gp_order(%rip),%rdx
    add %rcx,%rdx
    mov %r15d,%ecx
1:  test %ecx,%ecx
    jz 2f
    cmp -16(%rdx),%rax
    jae 2f
    mov -16(%rdx),%r8
    mov -8(%rdx),%r9
    mov %r8,(%rdx)
    mov %r9,8(%rdx)
    sub $16,%rdx
    dec %ecx
    jmp 1b
2:  mov %rax,(%rdx)
    mov %rbx,8(%rdx)
    inc %r15d
.Lpaint_sort_next:
    add $GP_SIZE,%rbx
    dec %r14d
    jnz .Lpaint_sort_loop
    mov %r15d,gp_order_count(%rip)
.Lpaint_sorted:
    xor %r14d,%r14d
.Lpaint_loop:
    cmp gp_order_count(%rip),%r14d
    jae .Lpaint_return
    mov %r14d,%eax
    shl $4,%rax
    lea gp_order(%rip),%rdx
    mov 8(%rdx,%rax),%rbx
    mov GP_Z(%rbx),%eax
    xor %edx,%edx
    test %eax,%eax
    jns 3f
    dec %edx
    cmp $-1073741824,%eax
    jge 3f
    dec %edx
3:  cmp %r13d,%edx
    jne .Lpaint_next
    testl $2,GP_FLAGS(%rbx)
    jnz .Lpaint_virtual
    mov %rbx,%rdi
    mov %r12,%rsi
    call gfx_draw
    jmp .Lpaint_next
.Lpaint_virtual:
    mov %rbx,%rdi
    mov %r12,%rsi
    call gfx_draw_virtual
.Lpaint_next:
    inc %r14d
    jmp .Lpaint_loop
.Lpaint_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Draw one resolved placement. A virtual tile may set gp_extra_clip first.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_draw:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rsi,%r12
    mov %rdi,gp_placement(%rip)
    mov %rsi,gp_surface(%rip)
    call term_graphics_history
    mov %eax,%esi
    mov %rbx,%rdi
    call gfx_rect
    jc .Ldraw_return
    jmp .Ldraw_rect_ready
.global gfx_draw_rectangle
# Shared entry used by placeholder tiles: placement/surface globals set by
# caller; rax/rdx rectangle origin, r8d/r9d rectangle size.
gfx_draw_rectangle:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov gp_placement(%rip),%rbx
    mov gp_surface(%rip),%r12
.Ldraw_rect_ready:
    mov GS_PAD_X(%r12),%ecx
    add %rcx,%rax
    mov GS_PAD_Y(%r12),%ecx
    add %rcx,%rdx
    mov %rax,gp_x(%rip)
    mov %rdx,gp_y(%rip)
    mov %r8d,gp_w(%rip)
    mov %r9d,gp_h(%rip)
    mov GS_PAD_X(%r12),%r10d
    cmp %rax,%r10
    cmovl %rax,%r10
    mov GS_PAD_Y(%r12),%r11d
    cmp %rdx,%r11
    cmovl %rdx,%r11
    add %r8,%rax
    add %r9,%rdx
    mov term_cols(%rip),%ecx
    imul GS_CELL_WIDTH(%r12),%ecx
    add GS_PAD_X(%r12),%ecx
    cmp GS_WIDTH(%r12),%ecx
    cmova GS_WIDTH(%r12),%ecx
    cmp %rcx,%rax
    cmovg %rcx,%rax
    mov term_rows(%rip),%ecx
    imul GS_CELL_HEIGHT(%r12),%ecx
    add GS_PAD_Y(%r12),%ecx
    cmp GS_HEIGHT(%r12),%ecx
    cmova GS_HEIGHT(%r12),%ecx
    cmp %rcx,%rdx
    cmovg %rcx,%rdx
    cmpl $0,gp_extra_clip(%rip)
    je 1f
    cmp gp_clip_left(%rip),%r10
    cmovl gp_clip_left(%rip),%r10
    cmp gp_clip_top(%rip),%r11
    cmovl gp_clip_top(%rip),%r11
    cmp gp_clip_right(%rip),%rax
    cmovg gp_clip_right(%rip),%rax
    cmp gp_clip_bottom(%rip),%rdx
    cmovg gp_clip_bottom(%rip),%rdx
1:  cmp %r10,%rax
    jle .Ldraw_return
    cmp %r11,%rdx
    jle .Ldraw_return
    mov %r10,gp_left(%rip)
    mov %r11,gp_top(%rip)
    mov %rax,gp_right(%rip)
    mov %rdx,gp_bottom(%rip)
    # The terminal scene and its clipping remain logical. Native fractional
    # density is applied only after placement/placeholder geometry is resolved.
    mov frontend_device_rect@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lgp_device_ready
    mov gp_x(%rip),%eax
    mov %eax,.Lgp_device_rect(%rip)
    mov gp_y(%rip),%eax
    mov %eax,.Lgp_device_rect+4(%rip)
    mov gp_w(%rip),%rax
    mov %rax,.Lgp_device_rect+8(%rip)
    mov %r12,%rdi
    lea .Lgp_device_rect(%rip),%rsi
    call frontend_device_rect
    movslq .Lgp_device_rect(%rip),%rax
    mov %rax,gp_x(%rip)
    movslq .Lgp_device_rect+4(%rip),%rax
    mov %rax,gp_y(%rip)
    mov .Lgp_device_rect+8(%rip),%rax
    mov %rax,gp_w(%rip)
    mov gp_left(%rip),%rax
    mov %eax,.Lgp_device_rect(%rip)
    mov gp_top(%rip),%rdx
    mov %edx,.Lgp_device_rect+4(%rip)
    neg %rax
    add gp_right(%rip),%rax
    mov %eax,.Lgp_device_rect+8(%rip)
    neg %rdx
    add gp_bottom(%rip),%rdx
    mov %edx,.Lgp_device_rect+12(%rip)
    mov %r12,%rdi
    lea .Lgp_device_rect(%rip),%rsi
    call frontend_device_rect
    movslq .Lgp_device_rect(%rip),%rax
    mov %rax,gp_left(%rip)
    movslq .Lgp_device_rect+4(%rip),%rdx
    mov %rdx,gp_top(%rip)
    movslq .Lgp_device_rect+8(%rip),%rcx
    add %rcx,%rax
    mov %rax,gp_right(%rip)
    movslq .Lgp_device_rect+12(%rip),%rcx
    add %rcx,%rdx
    mov %rdx,gp_bottom(%rip)
    mov %r12,%rdi
    lea .Lgp_device_surface(%rip),%rsi
    call frontend_device_surface
    mov %rax,%r12
.Lgp_device_ready:
    mov gp_right(%rip),%rax
    mov gp_left(%rip),%r10
    cmp %r10,%rax
    jle .Ldraw_return
    mov gp_bottom(%rip),%rdx
    cmp gp_top(%rip),%rdx
    jle .Ldraw_return
    mov %rax,%r13
    sub %r10,%r13
    mov %r13,gp_columns(%rip)
    mov GP_IMAGE(%rbx),%eax
    cmp $256,%eax
    jae .Ldraw_return
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%r14
    add %rax,%r14
    cmpl $0,GI_USED(%r14)
    je .Ldraw_return
    mov %r14,gp_image(%rip)
    movl $0,.Lgp_filter(%rip)
    mov GP_SW(%rbx),%eax
    cmp gp_w(%rip),%eax
    jne .Lgp_filter_enable
    mov GP_SH(%rbx),%eax
    cmp gp_h(%rip),%eax
    je .Lgp_filter_ready
.Lgp_filter_enable:
    movl $1,.Lgp_filter(%rip)
.Lgp_filter_ready:
    lea gp_xmap(%rip),%r15
    xor %ecx,%ecx
2:  mov gp_left(%rip),%rax
    add %rcx,%rax
    sub gp_x(%rip),%rax
    cmpl $0,.Lgp_filter(%rip)
    je .Lgp_map_direct
    mov %eax,%edi
    mov GP_SW(%rbx),%esi
    mov gp_w(%rip),%edx
    push %rcx
    push %r13
    call gfx_filter_axis
    pop %r13
    pop %rcx
    jmp .Lgp_map_store
.Lgp_map_direct:
    add GP_SX(%rbx),%eax
.Lgp_map_store:
    mov %eax,(%r15,%rcx,4)
    inc %rcx
    cmp %r13,%rcx
    jb 2b
    mov gp_top(%rip),%r13
.Ldraw_row:
    mov %r13,%rax
    sub gp_y(%rip),%rax
    cmpl $0,.Lgp_filter(%rip)
    je .Lgp_row_direct
    mov %eax,%edi
    mov GP_SH(%rbx),%esi
    mov gp_h(%rip),%edx
    call gfx_filter_axis
    mov %eax,%edx
    shr $16,%edx
    mov %edx,.Lgp_filter_y(%rip)
    and $65535,%eax
    add GP_SY(%rbx),%eax
    lea 1(%rax),%ecx
    mov GP_SY(%rbx),%edx
    add GP_SH(%rbx),%edx
    cmp %edx,%ecx
    cmovae %eax,%ecx
    mov GI_WIDTH(%r14),%edx
    imul %rdx,%rcx
    imul %rdx,%rax
    mov GP_SX(%rbx),%edx
    add %rdx,%rcx
    add %rdx,%rax
    mov GI_PIXELS(%r14),%rdi
    lea (%rdi,%rcx,4),%rcx
    lea (%rdi,%rax,4),%r8
    mov %rcx,.Lgp_filter_row1(%rip)
    mov %r8,.Lgp_filter_row0(%rip)
    jmp .Lgp_row_ready
.Lgp_row_direct:
    add GP_SY(%rbx),%eax
    mov GI_WIDTH(%r14),%ecx
    imul %rcx,%rax
    mov GI_PIXELS(%r14),%r8
    lea (%r8,%rax,4),%r8
.Lgp_row_ready:
    mov %r13,%rax
    mov GS_STRIDE(%r12),%ecx
    imul %rcx,%rax
    mov gp_left(%rip),%rcx
    lea (%rax,%rcx,4),%rax
    add GS_PIXELS(%r12),%rax
    mov %rax,%r9
    xor %r10d,%r10d
.Ldraw_pixel:
    cmpl $0,.Lgp_filter(%rip)
    je .Lgp_pixel_direct
    push %r9
    push %r10
    mov .Lgp_filter_row0(%rip),%rdi
    mov .Lgp_filter_row1(%rip),%rsi
    mov (%r15,%r10,4),%edx
    mov GP_SW(%rbx),%ecx
    mov .Lgp_filter_y(%rip),%r8d
    call gfx_filter_sample
    mov 8(%rsp),%rdi
    mov %eax,%esi
    call gfx_filter_blend
    pop %r10
    pop %r9
    jmp .Ldraw_pixel_next
.Lgp_pixel_direct:
    mov (%r15,%r10,4),%eax
    mov (%r8,%rax,4),%edx
    mov %edx,%edi
    shr $24,%edi
    test %edi,%edi
    jz .Ldraw_pixel_next
    cmp $255,%edi
    je .Ldraw_opaque
    mov $255,%r11d
    sub %edi,%r11d
    # source red + destination red
    movzbl %dl,%eax
    imul %edi,%eax
    movzbl 2(%r9),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,2(%r9)
    mov %edx,%eax
    shr $8,%eax
    and $255,%eax
    imul %edi,%eax
    movzbl 1(%r9),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,1(%r9)
    mov %edx,%eax
    shr $16,%eax
    and $255,%eax
    imul %edi,%eax
    movzbl (%r9),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,(%r9)
    # Destination is premultiplied ARGB; preserve translucent window coverage.
    movzbl 3(%r9),%eax
    imul %r11d,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    add %edi,%eax
    mov %al,3(%r9)
    jmp .Ldraw_pixel_next
.Ldraw_opaque:
    bswap %edx
    shr $8,%edx
    or $0xff000000,%edx
    mov %edx,(%r9)
.Ldraw_pixel_next:
    add $4,%r9
    inc %r10
    cmp gp_columns(%rip),%r10
    jb .Ldraw_pixel
    inc %r13
    cmp gp_bottom(%rip),%r13
    jl .Ldraw_row
.Ldraw_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.weak frontend_device_rect,frontend_device_surface
.popsection # optional function placement
.section .data
gp_sorted_revision: .quad -1
gp_sorted_scene: .long -1
.section .bss
.balign 16
.global gp_placement,gp_surface,gp_extra_clip,gp_clip_left,gp_clip_top
.global gp_clip_right,gp_clip_bottom
gp_placement: .skip 8
gp_surface: .skip 8
gp_image: .skip 8
gp_x: .skip 8
gp_y: .skip 8
gp_left: .skip 8
gp_top: .skip 8
gp_right: .skip 8
gp_bottom: .skip 8
gp_columns: .skip 8
gp_w: .skip 4
gp_h: .skip 4
gp_extra_clip: .skip 4
gp_order_count: .skip 4
gp_clip_left: .skip 8
gp_clip_top: .skip 8
gp_clip_right: .skip 8
gp_clip_bottom: .skip 8
gp_order: .skip 8192
gp_xmap: .skip 1048576
.Lgp_device_rect: .skip 16
.Lgp_device_surface: .skip 40
.Lgp_filter_row0: .skip 8
.Lgp_filter_row1: .skip 8
.Lgp_filter_y: .skip 4
.Lgp_filter: .skip 4
.section .note.GNU-stack,"",@progbits
