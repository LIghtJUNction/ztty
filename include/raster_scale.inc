# Density belongs to the framebuffer, not to terminal/UI layout. During a
# scaled paint, surfaces retain logical width/height/stride and an opaque
# logical origin (pixels + y*logical_stride + x*4). Existing pane/scene clipping
# therefore stays in surface coordinates. Only the final pixel writers resolve
# that origin into a device surface; no scaled surface is dereferenced directly.
# All helpers are read-only with respect to their source surface.
.section .text
.globl frontend_paint_scaled,frontend_device_surface,frontend_device_point
.globl frontend_device_rect,frontend_raster_color
frontend_paint_scaled: # logical surface,scale120,device width,height,stride
    push %rbx
    mov %rdi,%rbx
    mov %esi,.Lrd_scale(%rip)
    mov R_PIXELS(%rdi),%rax
    mov %rax,.Lrd_pixels(%rip)
    mov R_STRIDE(%rdi),%eax
    mov %eax,.Lrd_logical_stride(%rip)
    mov %edx,.Lrd_width(%rip)
    mov %ecx,.Lrd_height(%rip)
    mov %r8d,.Lrd_stride(%rip)
    test %esi,%esi
    jz .Lrd_paint_invalid
    mov frontend_font_pixels(%rip),%eax
    call .Lrd_edge
    cmp $4,%rax
    jb .Lrd_paint_invalid
    cmp $256,%rax # sfnt's bounded raster API, checked before any partial frame.
    ja .Lrd_paint_large
    mov %rbx,%rdi
    call frontend_paint
.Lrd_paint_done:
    movl $120,.Lrd_scale(%rip)
    pop %rbx
    ret
.Lrd_paint_invalid:
    mov $-22,%rax
    jmp .Lrd_paint_done
.Lrd_paint_large:
    mov $-7,%rax
    jmp .Lrd_paint_done

# rax signed logical edge -> rax device edge. Round halfway away from zero,
# as fractional-scale-v1 specifies for a toplevel buffer size.
.Lrd_edge:
    mov .Lrd_scale(%rip),%r10d
    imul %r10,%rax
    mov %rax,%r11
    sar $63,%r11
    xor %r11,%rax
    sub %r11,%rax
    add $60,%rax
    xor %edx,%edx
    mov $120,%r10d
    div %r10
    xor %r11,%rax
    sub %r11,%rax
    ret

# rdi logical surface -> r8/r9 absolute logical x/y. Subviews use the root
# stride; their origin is inside the root, while individual primitives may
# have negative bearings/coordinates and are clipped after transformation.
.Lrd_origin:
    mov R_PIXELS(%rdi),%rax
    sub .Lrd_pixels(%rip),%rax
    xor %edx,%edx
    mov .Lrd_logical_stride(%rip),%r10d
    div %r10
    mov %rax,%r9
    shr $2,%rdx
    mov %rdx,%r8
    ret

frontend_device_point: # surface,x,y -> eax device x,edx device y, relative
    cmpl $120,.Lrd_scale(%rip)
    jne 1f
    mov %esi,%eax
    ret
1:  push %rbx
    push %r12
    push %r13
    movslq %esi,%r12
    movslq %edx,%r13
    call .Lrd_origin
    mov %r8,%rax
    call .Lrd_edge
    mov %rax,%rbx
    lea (%r8,%r12),%rax
    call .Lrd_edge
    sub %rbx,%rax
    mov %rax,%r12
    mov %r9,%rax
    call .Lrd_edge
    mov %rax,%rbx
    lea (%r9,%r13),%rax
    call .Lrd_edge
    sub %rbx,%rax
    mov %eax,%edx
    mov %r12d,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_device_rect: # surface, in/out int32 rect{x,y,w,h}
    cmpl $120,.Lrd_scale(%rip)
    jne 1f
    ret
1:  push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%rbx
    mov (%rbx),%esi
    mov 4(%rbx),%edx
    add 8(%rbx),%esi
    add 12(%rbx),%edx
    call frontend_device_point
    mov %eax,%r13d
    push %rdx
    sub $8,%rsp
    mov %r12,%rdi
    mov (%rbx),%esi
    mov 4(%rbx),%edx
    call frontend_device_point
    add $8,%rsp
    pop %rcx
    sub %eax,%r13d
    sub %edx,%ecx
    mov %eax,(%rbx)
    mov %edx,4(%rbx)
    mov %r13d,8(%rbx)
    mov %ecx,12(%rbx)
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_device_surface: # logical source, physical destination[40]
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%rbx
    mov %rdi,%rsi
    mov %rbx,%rdi
    mov $5,%ecx
    rep movsq
    cmpl $120,.Lrd_scale(%rip)
    je 9f
    mov %r12,%rdi
    call .Lrd_origin
    mov %r8,%rax
    call .Lrd_edge
    mov %rax,%r13
    mov %r9,%rax
    call .Lrd_edge
    mov %rax,%r14
    mov R_WIDTH(%r12),%eax
    add %r8,%rax
    call .Lrd_edge
    mov .Lrd_width(%rip),%ecx
    cmp %rcx,%rax
    cmova %rcx,%rax
    sub %r13,%rax
    mov %eax,R_WIDTH(%rbx)
    mov R_HEIGHT(%r12),%eax
    add %r9,%rax
    call .Lrd_edge
    mov .Lrd_height(%rip),%ecx
    cmp %rcx,%rax
    cmova %rcx,%rax
    sub %r14,%rax
    mov %eax,R_HEIGHT(%rbx)
    mov .Lrd_stride(%rip),%eax
    mov %eax,R_STRIDE(%rbx)
    imul %r14,%rax
    lea (%rax,%r13,4),%rax
    add .Lrd_pixels(%rip),%rax
    mov %rax,R_PIXELS(%rbx)
9:  mov %rbx,%rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Shape/measure at logical size. Only glyph rasterization uses device pixels;
# the font cache already includes pixel size, so a density change cannot reuse
# a low-resolution bitmap. This is independent of user font zoom.
frontend_raster_color: # same ABI as font_raster_color
    cmpl $120,.Lrd_scale(%rip)
    je 2f
    push %rdi
    push %rsi
    push %rcx
    push %r8
    sub $8,%rsp
    mov %edx,%eax
    call .Lrd_edge
    mov %eax,%edx
    add $8,%rsp
    pop %r8
    pop %rcx
    pop %rsi
    pop %rdi
2:  mov %edx,frontend_raster_pixels(%rip)
    jmp font_raster_color

.section .data
.Lrd_scale: .long 120
.globl frontend_raster_pixels
frontend_raster_pixels: .long 0
.section .bss
.balign 8
.Lrd_pixels: .skip 8
.Lrd_logical_stride: .skip 4
.Lrd_width: .skip 4
.Lrd_height: .skip 4
.Lrd_stride: .skip 4
.Lrd_rect: .skip 16
.Lrd_surface: .skip 40
