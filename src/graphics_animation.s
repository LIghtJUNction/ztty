# Kitty frame animation. Every fully rendered frame shares the same scene
# byte budget; clocks advance only for images with visible placements.
.include "graphics.inc"
.section .text
.global gfx_animation_frame,gfx_animation_control,gfx_animation_compose
.global gfx_animation_delete,gfx_animation_release,graphics_tick
.global gfx_frames,gfx_frame_find,gfx_animation_ensure,gfx_frame_slot

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_frame_find:
    lea gfx_frames(%rip),%rax
    mov $1024,%ecx
1:  cmpl $0,GF_USED(%rax)
    je 2f
    cmp GF_IMAGE(%rax),%edi
    jne 2f
    cmp GF_ORDER(%rax),%esi
    je 3f
2:  add $GF_SIZE,%rax
    dec %ecx
    jnz 1b
    xor %eax,%eax
3:  ret
gfx_frame_slot:
    mov %edi,%eax
    shr $7,%eax
    shl $9,%eax
    imul $GF_SIZE,%rax,%rax
    lea gfx_frames(%rip),%rdx
    add %rdx,%rax
    mov $512,%ecx
1:  cmpl $0,GF_USED(%rax)
    je 2f
    add $GF_SIZE,%rax
    dec %ecx
    jnz 1b
    xor %eax,%eax
2:  ret

# Convert a static image to a one-frame stopped animation without copying.
gfx_animation_ensure:
    push %rbx
    push %r12
    mov %edi,%r12d
    imul $GI_SIZE,%rdi,%rax
    lea gfx_images(%rip),%rbx
    add %rax,%rbx
    cmpl $0,GI_FRAME_COUNT(%rbx)
    jne 2f
    call gfx_frame_slot
    test %rax,%rax
    jz 3f
    mov GI_PIXELS(%rbx),%rdx
    mov %rdx,GF_PIXELS(%rax)
    mov %r12d,GF_IMAGE(%rax)
    movl $0,GF_ORDER(%rax)
    movl $0,GF_GAP(%rax)
    movl $1,GF_USED(%rax)
    movl $1,GI_FRAME_COUNT(%rbx)
    movl $1,GI_ANIMATION(%rbx)
    movl $0,GI_CURRENT_FRAME(%rbx)
    movl $0,GI_FIRST_FRAME(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    lea gfx_content_revision(%rip),%rdx
    mov gfx_revision(%rip),%rax
    inc %rax
    mov %rax,(%rdx,%r12,8)
2:  xor %eax,%eax
    jmp 4f
3:  mov $-28,%eax
4:  pop %r12
    pop %rbx
    ret

# Release pixel ownership; caller separately accounts bytes and clears image.
gfx_animation_release:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    imul $GI_SIZE,%rdi,%rax
    lea gfx_images(%rip),%rbx
    add %rax,%rbx
    cmpl $0,GI_FRAME_COUNT(%rbx)
    jne 2f
    mov GI_PIXELS(%rbx),%rdi
    test %rdi,%rdi
    jz 5f
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    jmp 5f
2:  lea gfx_frames(%rip),%r13
    movl $1024,ga_release_count(%rip)
3:  cmpl $0,GF_USED(%r13)
    je 4f
    cmp GF_IMAGE(%r13),%r12d
    jne 4f
    mov GF_PIXELS(%r13),%rdi
    test %rdi,%rdi
    jz 31f
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
31:
    movq $0,GF_PIXELS(%r13)
    movl $0,GF_USED(%r13)
4:  add $GF_SIZE,%r13
    decl ga_release_count(%rip)
    jnz 3b
5:  pop %r13
    pop %r12
    pop %rbx
    ret

# Resolve the command identity and return slot in eax, image pointer in rdx.
ga_resolve:
    sub $8,%rsp
    mov gfx_cmd+GC_i(%rip),%edi
    mov gfx_cmd+GC_I(%rip),%esi
    call gfx_find
    test %eax,%eax
    js 1f
    imul $GI_SIZE,%rax,%rdx
    lea gfx_images(%rip),%rcx
    add %rcx,%rdx
    mov GI_ID(%rdx),%ecx
    mov %ecx,gfx_resolved_id(%rip)
    testl $2,GI_ANONYMOUS(%rdx)
    jz 1f
    mov $-1,%eax
1:  add $8,%rsp
    ret
ga_count:
    mov GI_FRAME_COUNT(%rdi),%eax
    test %eax,%eax
    jnz 1f
    inc %eax
1:  ret

# Frame pointer by zero-based order, including the implicit static frame.
# rdi=image slot, esi=order -> rax=pixels/0, edx=gap.
ga_pixels:
    imul $GI_SIZE,%rdi,%rax
    lea gfx_images(%rip),%rdx
    add %rax,%rdx
    cmpl $0,GI_FRAME_COUNT(%rdx)
    jne 2f
    test %esi,%esi
    jnz 1f
    mov GI_PIXELS(%rdx),%rax
    xor %edx,%edx
    ret
1:  xor %eax,%eax
    ret
2:  sub $8,%rsp
    call gfx_frame_find
    test %rax,%rax
    jz 3f
    mov GF_GAP(%rax),%edx
    mov GF_PIXELS(%rax),%rax
3:  add $8,%rsp
    ret

gfx_animation_frame:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    movq $0,ga_canvas(%rip)
    call ga_resolve
    test %eax,%eax
    js .Laf_bad
    mov %eax,%r12d
    mov %rdx,%rbx
    cmpl $1,gfx_cmd+GC_X(%rip)
    ja .Laf_bad
    mov gfx_cmd+GC_x(%rip),%eax
    mov gfx_decoded+16(%rip),%edx
    add %rdx,%rax
    mov GI_WIDTH(%rbx),%edx
    cmp %rdx,%rax
    ja .Laf_bad
    mov gfx_cmd+GC_y(%rip),%eax
    mov gfx_decoded+20(%rip),%edx
    add %rdx,%rax
    mov GI_HEIGHT(%rbx),%edx
    cmp %rdx,%rax
    ja .Laf_bad
    mov %rbx,%rdi
    call ga_count
    mov %eax,%r13d
    mov gfx_cmd+GC_r(%rip),%r14d
    test %r14d,%r14d
    jz .Laf_append_check
    dec %r14d
    cmp %r13d,%r14d
    jae .Laf_bad
    mov %r14d,%r15d
    jmp .Laf_allocate
.Laf_append_check:
    mov $-1,%r14d
    mov gfx_cmd+GC_c(%rip),%r15d
    dec %r15d
    cmp $-1,%r15d
    je 1f
    cmp %r13d,%r15d
    jae .Laf_bad
1:  mov %r13d,%eax
    inc %eax
    imul GI_BYTES(%rbx),%rax
    cmp $G_MAX_IMAGE,%rax
    ja .Laf_bad
    call gfx_scene
    mov G_SCENE_BYTES(%rax),%rdx
    add GI_BYTES(%rbx),%rdx
    cmp $G_MAX_IMAGE,%rdx
    ja .Laf_bad
    # The 512-frame bound includes static images as one frame each.
    mov GI_SCENE(%rbx),%eax
    shl $7,%eax
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%rdx
    add %rax,%rdx
    mov $128,%ecx
    xor %r8d,%r8d
2:  cmpl $0,GI_USED(%rdx)
    je 3f
    mov GI_FRAME_COUNT(%rdx),%eax
    test %eax,%eax
    jnz 21f
    inc %eax
21: add %eax,%r8d
3:  add $GI_SIZE,%rdx
    dec %ecx
    jnz 2b
    cmp $512,%r8d
    jae .Laf_bad
.Laf_allocate:
    mov GI_BYTES(%rbx),%rsi
    call gfx_map
    test %rax,%rax
    js .Laf_bad
    mov %rax,ga_canvas(%rip)
    cmp $-1,%r15d
    je 5f
    mov %r12d,%edi
    mov %r15d,%esi
    call ga_pixels
    test %rax,%rax
    jz .Laf_bad
    mov %edx,8(%rsp)
    mov %rax,%rsi
    mov ga_canvas(%rip),%rdi
    mov GI_BYTES(%rbx),%rcx
    rep movsb
    jmp 6f
5:  mov ga_canvas(%rip),%rdi
    mov GI_BYTES(%rbx),%rcx
    shr $2,%rcx
    mov gfx_cmd+GC_Y(%rip),%eax
    bswap %eax
    rep stosl
6:  mov gfx_cmd+GC_x(%rip),%eax
    mov %eax,ga_dx(%rip)
    mov gfx_cmd+GC_y(%rip),%eax
    mov %eax,ga_dy(%rip)
    movq $0,ga_sx(%rip)
    mov gfx_cmd+GC_X(%rip),%eax
    mov %eax,ga_replace(%rip)
    mov ga_canvas(%rip),%rdi
    mov gfx_decoded(%rip),%rsi
    mov GI_WIDTH(%rbx),%edx
    mov gfx_decoded+16(%rip),%ecx
    mov %ecx,%r8d
    mov gfx_decoded+20(%rip),%r9d
    call ga_blit
    mov %r12d,%edi
    call gfx_animation_ensure
    test %eax,%eax
    js .Laf_bad
    cmp $-1,%r14d
    je .Laf_append
    mov %r12d,%edi
    mov %r14d,%esi
    call gfx_frame_find
    mov %rax,%r15
    mov GF_PIXELS(%r15),%rdi
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    mov gfx_cmd+GC_z(%rip),%eax
    test %eax,%eax
    jnz 7f
    mov GF_GAP(%r15),%eax
    jmp 8f
.Laf_append:
    mov %r12d,%edi
    call gfx_frame_slot
    mov %rax,%r15
    mov GI_FRAME_COUNT(%rbx),%eax
    mov %eax,GF_ORDER(%r15)
    incl GI_FRAME_COUNT(%rbx)
    call gfx_scene
    mov GI_BYTES(%rbx),%rdx
    add %rdx,G_SCENE_BYTES(%rax)
    cmpl $0,GI_FIRST_FRAME(%rbx)
    je 61f
    incl GI_CURRENT_FRAME(%rbx)
    movl $0,GI_FIRST_FRAME(%rbx)
    movq $0,GI_DEADLINE(%rbx)
61: mov gfx_cmd+GC_z(%rip),%eax
    test %eax,%eax
    jnz 7f
    mov $40,%eax
7:  test %eax,%eax
    jns 8f
    xor %eax,%eax
8:  mov %eax,GF_GAP(%r15)
    mov %r12d,GF_IMAGE(%r15)
    movl $1,GF_USED(%r15)
    mov ga_canvas(%rip),%rax
    mov %rax,GF_PIXELS(%r15)
    movq $0,ga_canvas(%rip)
    mov %r12d,%edi
    mov GI_CURRENT_FRAME(%rbx),%esi
    call ga_pixels
    mov %rax,GI_PIXELS(%rbx)
    call ga_content_changed
    call ga_changed
    xor %eax,%eax
    jmp .Laf_return
.Laf_bad:
    mov ga_canvas(%rip),%rdi
    test %rdi,%rdi
    jz 9f
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    movq $0,ga_canvas(%rip)
9:  mov $-22,%eax
.Laf_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Composite a bounded source rectangle over a full image canvas.
# rdi=dst,rsi=src,edx=dst stride pixels,ecx=src stride,r8d=w,r9d=h.
ga_blit:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %edx,%eax
    shl $2,%rax
    mov %rax,(%rsp)
    mov %ecx,%eax
    shl $2,%rax
    mov %rax,8(%rsp)
    mov ga_dy(%rip),%eax
    imul %rdx,%rax
    mov ga_dx(%rip),%edx
    add %rdx,%rax
    lea (%rdi,%rax,4),%r12
    mov ga_sy(%rip),%eax
    imul %rcx,%rax
    mov ga_sx(%rip),%edx
    add %rdx,%rax
    lea (%rsi,%rax,4),%r13
    mov %r8d,%r14d
    mov %r9d,%r15d
1:  xor %ebx,%ebx
2:  lea (%r12,%rbx,4),%rdi
    lea (%r13,%rbx,4),%rsi
    mov ga_replace(%rip),%edx
    call ga_blend_pixel
    inc %ebx
    cmp %r14d,%ebx
    jb 2b
    add (%rsp),%r12
    add 8(%rsp),%r13
    dec %r15d
    jnz 1b
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
ga_blend_pixel:
    test %edx,%edx
    jnz 4f
    movzbl 3(%rsi),%r9d
    cmp $255,%r9d
    je 4f
    test %r9d,%r9d
    jz 5f
    mov $255,%r10d
    sub %r9d,%r10d
    movzbl 3(%rdi),%eax
    imul %eax,%r10d
    imul $255,%r9d,%r9d
    lea (%r9,%r10),%r8d
    mov %r8d,%r11d
    shr $1,%r11d
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    imul %r9d,%eax
    movzbl (%rdi,%rcx),%edx
    imul %r10d,%edx
    add %edx,%eax
    add %r11d,%eax
    xor %edx,%edx
    div %r8d
    mov %al,(%rdi,%rcx)
    inc %ecx
    cmp $3,%ecx
    jb 1b
    lea 127(%r8),%eax
    xor %edx,%edx
    mov $255,%ecx
    div %ecx
    mov %al,3(%rdi)
    ret
4:  mov (%rsi),%eax
    mov %eax,(%rdi)
5:  ret

gfx_animation_control:
    push %rbx
    push %r12
    push %r13
    call ga_resolve
    test %eax,%eax
    js .Lac_bad
    mov %eax,%r12d
    mov %rdx,%rbx
    cmpl $3,gfx_cmd+GC_s(%rip)
    ja .Lac_bad
    mov %rbx,%rdi
    call ga_count
    cmp gfx_cmd+GC_c(%rip),%eax
    jb .Lac_bad
    cmp gfx_cmd+GC_r(%rip),%eax
    jb .Lac_bad
    mov %r12d,%edi
    call gfx_animation_ensure
    test %eax,%eax
    js .Lac_bad
    mov gfx_cmd+GC_z(%rip),%r13d
    test %r13d,%r13d
    jz 2f
    jns 1f
    xor %r13d,%r13d
1:  mov gfx_cmd+GC_r(%rip),%esi
    test %esi,%esi
    jz 11f
    dec %esi
    jmp 12f
11: mov GI_CURRENT_FRAME(%rbx),%esi
12: mov %r12d,%edi
    call gfx_frame_find
    mov %r13d,GF_GAP(%rax)
    movq $0,GI_DEADLINE(%rbx)
2:  mov gfx_cmd+GC_v(%rip),%eax
    test %eax,%eax
    jz 3f
    dec %eax
    mov %eax,GI_LOOP_LIMIT(%rbx)
    mov %eax,GI_LOOPS(%rbx)
3:  mov gfx_cmd+GC_s(%rip),%eax
    test %eax,%eax
    jz 4f
    mov %eax,GI_ANIMATION(%rbx)
    mov GI_LOOP_LIMIT(%rbx),%eax
    mov %eax,GI_LOOPS(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    movl $0,GI_FIRST_FRAME(%rbx)
4:  mov gfx_cmd+GC_c(%rip),%eax
    test %eax,%eax
    jz 5f
    dec %eax
    mov %eax,GI_CURRENT_FRAME(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    movl $0,GI_FIRST_FRAME(%rbx)
    mov %eax,%esi
    mov %r12d,%edi
    call ga_pixels
    mov %rax,GI_PIXELS(%rbx)
5:  call ga_changed
    xor %eax,%eax
    jmp .Lac_done
.Lac_bad:
    mov $-22,%eax
.Lac_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

# Refresh display generation after a successful image operation.
ga_changed:
    push %rbx
    mov gfx_generation(%rip),%eax
    incl gfx_generation(%rip)
    mov %eax,GI_GENERATION(%rbx)
    call gfx_dirty
    call monotonic_ms
    mov %rax,%rdi
    call graphics_tick
    pop %rbx
    ret
ga_content_changed:
    lea gfx_content_revision(%rip),%rdx
    mov gfx_revision(%rip),%rax
    inc %rax
    mov %rax,(%rdx,%r12,8)
    ret

gfx_animation_compose:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    movq $0,ga_canvas(%rip)
    call ga_resolve
    test %eax,%eax
    js .Lcomp_bad
    mov %eax,%r12d
    mov %rdx,%rbx
    mov %rbx,%rdi
    call ga_count
    mov gfx_cmd+GC_c(%rip),%r14d
    dec %r14d
    cmp %eax,%r14d
    jae .Lcomp_bad
    mov gfx_cmd+GC_r(%rip),%r15d
    dec %r15d
    cmp %eax,%r15d
    jae .Lcomp_bad
    mov gfx_cmd+GC_w(%rip),%eax
    test %eax,%eax
    jnz 1f
    mov GI_WIDTH(%rbx),%eax
1:  mov %eax,(%rsp)
    mov gfx_cmd+GC_h(%rip),%eax
    test %eax,%eax
    jnz 2f
    mov GI_HEIGHT(%rbx),%eax
2:  mov %eax,4(%rsp)
    mov gfx_cmd+GC_x(%rip),%eax
    mov %eax,ga_dx(%rip)
    mov (%rsp),%edx
    add %rdx,%rax
    mov GI_WIDTH(%rbx),%edx
    cmp %rdx,%rax
    ja .Lcomp_bad
    mov %rax,ga_right(%rip)
    mov gfx_cmd+GC_y(%rip),%eax
    mov %eax,ga_dy(%rip)
    mov 4(%rsp),%edx
    add %rdx,%rax
    mov GI_HEIGHT(%rbx),%edx
    cmp %rdx,%rax
    ja .Lcomp_bad
    mov %rax,ga_bottom(%rip)
    mov gfx_cmd+GC_X(%rip),%eax
    mov %eax,ga_sx(%rip)
    mov (%rsp),%edx
    add %rdx,%rax
    mov GI_WIDTH(%rbx),%edx
    cmp %rdx,%rax
    ja .Lcomp_bad
    mov gfx_cmd+GC_Y(%rip),%edx
    mov %edx,ga_sy(%rip)
    mov 4(%rsp),%ecx
    add %rcx,%rdx
    mov GI_HEIGHT(%rbx),%ecx
    cmp %rcx,%rdx
    ja .Lcomp_bad
    cmp %r14d,%r15d
    jne 3f
    mov ga_dx(%rip),%ecx
    cmp %rcx,%rax
    jbe 3f
    mov ga_sx(%rip),%ecx
    cmp ga_right(%rip),%rcx
    jae 3f
    mov ga_dy(%rip),%ecx
    cmp %rcx,%rdx
    jbe 3f
    mov ga_sy(%rip),%ecx
    cmp ga_bottom(%rip),%rcx
    jb .Lcomp_bad
3:  mov %r12d,%edi
    mov %r15d,%esi
    call ga_pixels
    mov %rax,%r13
    mov GI_BYTES(%rbx),%rsi
    call gfx_map
    test %rax,%rax
    js .Lcomp_bad
    mov %rax,ga_canvas(%rip)
    mov %r12d,%edi
    mov %r14d,%esi
    call ga_pixels
    mov %rax,%rsi
    mov ga_canvas(%rip),%rdi
    mov GI_BYTES(%rbx),%rcx
    rep movsb
    mov gfx_cmd+GC_C(%rip),%eax
    mov %eax,ga_replace(%rip)
    mov ga_canvas(%rip),%rdi
    mov %r13,%rsi
    mov GI_WIDTH(%rbx),%edx
    mov %edx,%ecx
    mov (%rsp),%r8d
    mov 4(%rsp),%r9d
    call ga_blit
    mov %r12d,%edi
    call gfx_animation_ensure
    test %eax,%eax
    js .Lcomp_bad
    mov %r12d,%edi
    mov %r14d,%esi
    call gfx_frame_find
    mov %rax,%r13
    mov GF_PIXELS(%r13),%rdi
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    mov ga_canvas(%rip),%rax
    mov %rax,GF_PIXELS(%r13)
    movq $0,ga_canvas(%rip)
    mov %r12d,%edi
    mov GI_CURRENT_FRAME(%rbx),%esi
    call ga_pixels
    mov %rax,GI_PIXELS(%rbx)
    call ga_content_changed
    call ga_changed
    xor %eax,%eax
    jmp .Lcomp_done
.Lcomp_bad:
    mov ga_canvas(%rip),%rdi
    test %rdi,%rdi
    jz 8f
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    movq $0,ga_canvas(%rip)
8:  mov $-22,%eax
.Lcomp_done:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

gfx_animation_delete:
    push %rbx
    push %r12
    push %r13
    call ga_resolve
    test %eax,%eax
    js .Lad_bad
    mov %eax,%r12d
    mov %rdx,%rbx
    mov %rbx,%rdi
    call ga_count
    mov gfx_cmd+GC_r(%rip),%r13d
    test %r13d,%r13d
    jz 1f
    dec %r13d
    cmp %eax,%r13d
    jae .Lad_bad
    jmp 2f
1:  mov GI_CURRENT_FRAME(%rbx),%r13d
2:  cmp $1,%eax
    ja 3f
    testl $32,gfx_cmd+GC_d(%rip)
    jnz .Lad_ok
    mov %r12d,%edi
    call gfx_clear_image
    call gfx_prune
    call gfx_dirty
    jmp .Lad_ok
3:  mov %r12d,%edi
    mov %r13d,%esi
    call gfx_frame_find
    movl $0,GF_USED(%rax)
    mov GF_PIXELS(%rax),%rdi
    mov GI_BYTES(%rbx),%rsi
    mov $11,%eax
    syscall
    call gfx_scene
    mov GI_BYTES(%rbx),%rdx
    sub %rdx,G_SCENE_BYTES(%rax)
    decl GI_FRAME_COUNT(%rbx)
    lea gfx_frames(%rip),%rax
    mov $1024,%ecx
4:  cmpl $0,GF_USED(%rax)
    je 5f
    cmp GF_IMAGE(%rax),%r12d
    jne 5f
    cmp GF_ORDER(%rax),%r13d
    jae 5f
    decl GF_ORDER(%rax)
5:  add $GF_SIZE,%rax
    dec %ecx
    jnz 4b
    mov GI_CURRENT_FRAME(%rbx),%eax
    cmp %r13d,%eax
    jbe 6f
    dec %eax
6:  mov GI_FRAME_COUNT(%rbx),%edx
    dec %edx
    cmp %edx,%eax
    cmova %edx,%eax
    mov %eax,GI_CURRENT_FRAME(%rbx)
    movl $0,GI_FIRST_FRAME(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    mov %eax,%esi
    mov %r12d,%edi
    call ga_pixels
    mov %rax,GI_PIXELS(%rbx)
    call ga_content_changed
    call ga_changed
.Lad_ok:
    xor %eax,%eax
    jmp .Lad_done
.Lad_bad:
    mov $-22,%eax
.Lad_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

# Is an image visible at the current viewport? Relative and history anchors
# use the same geometry as rendering. Virtual images use decoded text tiles.
ga_visible:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov term_alt_active(%rip),%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rbx
    add %rax,%rbx
    mov $512,%r13d
1:  cmpl $0,GP_USED(%rbx)
    je 3f
    cmp GP_IMAGE(%rbx),%r12d
    jne 3f
    mov %rbx,%rdi
    call term_graphics_history
    mov %eax,%esi
    mov %rbx,%rdi
    call gfx_rect
    jc 3f
    add %rax,%r8
    add %rdx,%r9
    test %r8,%r8
    jle 3f
    test %r9,%r9
    jle 3f
    mov term_cols(%rip),%ecx
    imul term_cell_width(%rip),%ecx
    cmp %rcx,%rax
    jge 3f
    mov term_rows(%rip),%ecx
    imul term_cell_height(%rip),%ecx
    cmp %rcx,%rdx
    jl 4f
3:  add $GP_SIZE,%rbx
    dec %r13d
    jnz 1b
    xor %eax,%eax
    jmp 5f
4:  mov $1,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
graphics_tick:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%r15
    movq $0,graphics_next_deadline(%rip)
    movl $0,(%rsp)
    xor %r12d,%r12d
    lea gfx_images(%rip),%rbx
.Lat_image:
    cmpl $0,GI_USED(%rbx)
    je .Lat_next
    cmpl $0,GI_FRAME_COUNT(%rbx)
    je .Lat_next
    cmpl $2,GI_ANIMATION(%rbx)
    jb .Lat_suspend
    mov GI_SCENE(%rbx),%eax
    cmp term_alt_active(%rip),%eax
    jne .Lat_suspend
    mov %r12d,%edi
    call ga_visible
    test %eax,%eax
    jz .Lat_suspend
    # Gapless-only animations never schedule a wake or spin the event loop.
    xor %r13d,%r13d
1:  mov %r12d,%edi
    mov %r13d,%esi
    call gfx_frame_find
    cmpl $0,GF_GAP(%rax)
    jne .Lat_has_gap
    inc %r13d
    cmp GI_FRAME_COUNT(%rbx),%r13d
    jb 1b
    jmp .Lat_suspend
.Lat_has_gap:
    cmpl $0,GI_FIRST_FRAME(%rbx)
    jne .Lat_suspend
    mov GI_CURRENT_FRAME(%rbx),%eax
    mov %eax,4(%rsp)
    mov GI_FRAME_COUNT(%rbx),%r13d
    mov GI_DEADLINE(%rbx),%r14
    test %r14,%r14
    jnz .Lat_step
    mov %r12d,%edi
    mov GI_CURRENT_FRAME(%rbx),%esi
    call gfx_frame_find
    mov GF_GAP(%rax),%r14d
    add %r15,%r14
    jc .Lat_suspend
.Lat_step:
    cmp %r15,%r14
    ja .Lat_publish
    mov GI_CURRENT_FRAME(%rbx),%eax
    inc %eax
    cmp GI_FRAME_COUNT(%rbx),%eax
    jb .Lat_advance
    cmpl $2,GI_ANIMATION(%rbx)
    jne 2f
    movl $1,GI_FIRST_FRAME(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    jmp .Lat_update_pixels
2:  cmpl $0,GI_LOOP_LIMIT(%rbx)
    je 3f
    cmpl $1,GI_LOOPS(%rbx)
    ja 21f
    movl $1,GI_ANIMATION(%rbx)
    mov GI_LOOP_LIMIT(%rbx),%eax
    mov %eax,GI_LOOPS(%rbx)
    movq $0,GI_DEADLINE(%rbx)
    jmp .Lat_update_pixels
21: decl GI_LOOPS(%rbx)
3:  xor %eax,%eax
.Lat_advance:
    mov %eax,GI_CURRENT_FRAME(%rbx)
    mov %eax,%esi
    mov %r12d,%edi
    call gfx_frame_find
    mov GF_GAP(%rax),%eax
    add %rax,%r14
    jc .Lat_suspend
    dec %r13d
    jnz .Lat_step
.Lat_publish:
    cmp %r15,%r14
    ja 4f
    mov %r12d,%edi
    mov GI_CURRENT_FRAME(%rbx),%esi
    call gfx_frame_find
    mov GF_GAP(%rax),%r14d
    test %r14,%r14
    jnz 31f
    inc %r14
31: add %r15,%r14
    jc .Lat_suspend
4:  mov %r14,GI_DEADLINE(%rbx)
    mov graphics_next_deadline(%rip),%rax
    test %rax,%rax
    jz 5f
    cmp %rax,%r14
    jae .Lat_update_pixels
5:  mov %r14,graphics_next_deadline(%rip)
.Lat_update_pixels:
    mov GI_CURRENT_FRAME(%rbx),%esi
    cmp 4(%rsp),%esi
    je .Lat_next
    mov %r12d,%edi
    call ga_pixels
    mov %rax,GI_PIXELS(%rbx)
    mov gfx_generation(%rip),%eax
    incl gfx_generation(%rip)
    mov %eax,GI_GENERATION(%rbx)
    movl $1,(%rsp)
    jmp .Lat_next
.Lat_suspend:
    movq $0,GI_DEADLINE(%rbx)
.Lat_next:
    add $GI_SIZE,%rbx
    inc %r12d
    cmp $256,%r12d
    jb .Lat_image
    cmpl $0,(%rsp)
    je 6f
    call gfx_dirty
6:  mov graphics_next_deadline(%rip),%rax
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .bss
.balign 16
gfx_frames: .skip 32768
ga_canvas: .skip 8
ga_right: .skip 8
ga_bottom: .skip 8
ga_dx: .skip 4
ga_dy: .skip 4
ga_sx: .skip 4
ga_sy: .skip 4
ga_replace: .skip 4
ga_release_count: .skip 4
.section .note.GNU-stack,"",@progbits
