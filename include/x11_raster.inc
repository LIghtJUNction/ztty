# Shared standalone font/image renderer with bounded asynchronous PutImage.
# The CPU frame is immutable until every stripe has entered the wire queue.
.section .text
.extern frontend_init,frontend_font_config,frontend_paint,frontend_cell_width
.extern frontend_cell_height,frontend_ascent,frontend_padding
.extern frontend_selection_valid,frontend_selection_lo,frontend_selection_hi

.Lnative_init:
    movl $0,.Lnative_raster(%rip)
    mov x11_font_name(%rip),%rdi
    test %rdi,%rdi
    jz 2f
    cmpb $45,(%rdi) # An explicit XLFD keeps the legacy server-font mode.
    je 8f
    lea .Lfixed_font_name(%rip),%rsi
    xor %ecx,%ecx
101: movzbl (%rdi,%rcx),%eax
    cmp (%rsi,%rcx),%al
    jne 1f
    inc %ecx
    test %eax,%eax
    jnz 101b
    jmp 8f
1:  call frontend_font_config
    test %rax,%rax
    js 9f
2:  cmpl $0,.Limage_format_ok(%rip)
    je 8f
    call frontend_init
    test %rax,%rax
    js 9f
    mov frontend_cell_width(%rip),%eax
    mov %eax,.Lcell_w(%rip)
    mov frontend_cell_height(%rip),%eax
    mov %eax,.Lcell_h(%rip)
    mov frontend_ascent(%rip),%eax
    mov %eax,.Lfont_ascent(%rip)
    mov frontend_padding(%rip),%eax
    mov %eax,.Lpadding(%rip)
    add %eax,%eax
    mov %eax,.Lpadding_twice(%rip)
    movl $1,.Lnative_raster(%rip)
    xor %eax,%eax
    ret
8:  mov $-95,%rax
9:  ret

.Limage_release:
    mov .Limage_pixels(%rip),%rdi
    test %rdi,%rdi
    jz 1f
    mov .Limage_bytes(%rip),%rsi
    mov $11,%eax
    syscall
1:  movq $0,.Limage_pixels(%rip)
    movq $0,.Limage_bytes(%rip)
    movl $0,.Limage_state(%rip)
    movl $0,.Limage_again(%rip)
    ret

.Limage_frame:
    push %rbx
    push %r12
    cmpl $0,.Limage_state(%rip)
    je 1f
    movl $1,.Limage_again(%rip)
    xor %eax,%eax
    jmp 9f
1:  mov .Lwidth(%rip),%eax
    test %eax,%eax
    jz 8f
    cmp $8192,%eax
    ja 8f
    mov .Lheight(%rip),%edx
    test %edx,%edx
    jz 8f
    cmp $8192,%edx
    ja 8f
    imul %rdx,%rax
    cmp $16777216,%rax
    ja 8f
    shl $2,%rax
    mov %rax,%r12
    cmp .Limage_bytes(%rip),%rax
    je 3f
    call .Limage_release
    mov $9,%eax
    xor %edi,%edi
    mov %r12,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js 9f
    mov %rax,.Limage_pixels(%rip)
    mov %r12,.Limage_bytes(%rip)
3:  mov .Limage_pixels(%rip),%rax
    mov %rax,.Limage_surface(%rip)
    mov .Lwidth(%rip),%eax
    mov %eax,.Limage_width(%rip)
    mov %eax,.Limage_surface+8(%rip)
    shl $2,%eax
    mov %eax,.Limage_surface+16(%rip)
    mov .Lheight(%rip),%eax
    mov %eax,.Limage_height(%rip)
    mov %eax,.Limage_surface+12(%rip)
    mov .Lcell_w(%rip),%eax
    mov %eax,.Limage_surface+20(%rip)
    mov .Lcell_h(%rip),%eax
    mov %eax,.Limage_surface+24(%rip)
    mov .Lpadding(%rip),%eax
    mov %eax,.Limage_surface+28(%rip)
    mov %eax,.Limage_surface+32(%rip)
    mov .Lselection_valid(%rip),%eax
    mov %eax,frontend_selection_valid(%rip)
    mov .Lselection_lo(%rip),%eax
    mov %eax,frontend_selection_lo(%rip)
    mov .Lselection_hi(%rip),%eax
    mov %eax,frontend_selection_hi(%rip)
    lea .Limage_surface(%rip),%rdi
    mov frontend_opacity(%rip),%eax
    push %rax
    cmpl $32,.Ldepth(%rip)
    je 301f
    movl $255,frontend_opacity(%rip)
301: call frontend_paint
    pop %rdx
    mov %edx,frontend_opacity(%rip)
    test %rax,%rax
    js 9f
    movl $0,.Limage_x(%rip)
    movl $0,.Limage_y(%rip)
    movl $1,.Limage_state(%rip)
    movl $0,.Limage_again(%rip)
    movl $0,.Lforce_redraw(%rip)
    call .Limage_progress
    jmp 9f
8:  mov $-7,%rax
9:  pop %r12
    pop %rbx
    ret

.Limage_progress:
    push %rbx
    push %r12
    push %r13
    push %r14
    cmpl $0,.Limage_state(%rip)
    je 7f
    call .Lflush
    test %rax,%rax
    js 9f
    cmpl $2,.Limage_state(%rip)
    je 6f
    mov $4,%ebx # At most256KiB of new image requests per event-loop turn.
1:  mov .Limage_y(%rip),%eax
    cmp .Limage_height(%rip),%eax
    jae 5f
    mov .Lout_used(%rip),%eax
    sub .Lout_pos(%rip),%eax
    cmp $X11_OUT_CAP-131072,%eax
    ja 71f
    mov .Limage_limit(%rip),%r12d
    sub $24,%r12d
    shr $2,%r12d
    mov .Limage_width(%rip),%eax
    sub .Limage_x(%rip),%eax
    cmp %eax,%r12d
    cmova %eax,%r12d
    mov $1,%r13d
    cmpl $0,.Limage_x(%rip)
    jne 2f
    cmp .Limage_width(%rip),%r12d
    jne 2f
    mov .Limage_limit(%rip),%eax
    sub $24,%eax
    xor %edx,%edx
    lea (,%r12,4),%ecx
    div %ecx
    mov %eax,%r13d
    mov .Limage_height(%rip),%eax
    sub .Limage_y(%rip),%eax
    cmp %eax,%r13d
    cmova %eax,%r13d
2:  lea .Limage_request(%rip),%rdi
    movl $0x00000248,(%rdi) # PutImage ZPixmap
    mov .Lpixmap(%rip),%eax
    mov %eax,4(%rdi)
    mov .Lgc(%rip),%eax
    mov %eax,8(%rdi)
    mov %r12w,12(%rdi)
    mov %r13w,14(%rdi)
    mov .Limage_x(%rip),%eax
    mov %ax,16(%rdi)
    mov .Limage_y(%rip),%eax
    mov %ax,18(%rdi)
    movl $0,20(%rdi)
    mov .Ldepth(%rip),%eax
    mov %al,21(%rdi)
    mov %r12d,%eax
    imul %r13d,%eax
    lea 24(,%rax,4),%r14d
    shr $2,%r14d
    mov %r14w,2(%rdi)
    shl $2,%r14d
    add $24,%rdi
    mov .Limage_y(%rip),%eax
    imul .Limage_width(%rip),%eax
    add .Limage_x(%rip),%eax
    shl $2,%rax
    add .Limage_pixels(%rip),%rax
    mov %rax,%rsi
    mov %r13d,%edx
3:  lea (,%r12,4),%ecx
    push %rsi
    rep movsb
    pop %rsi
    mov .Limage_surface+16(%rip),%eax
    add %rax,%rsi
    dec %edx
    jnz 3b
    lea .Limage_request(%rip),%rdi
    mov %r14d,%esi
    call .Lemit
    test %rax,%rax
    js 9f
    add %r12d,.Limage_x(%rip)
    mov .Limage_x(%rip),%eax
    cmp .Limage_width(%rip),%eax
    jb 4f
    movl $0,.Limage_x(%rip)
    add %r13d,.Limage_y(%rip)
4:  dec %ebx
    jnz 1b
    call .Lflush
    test %rax,%rax
    js 9f
    jmp 71f
5:  movl $0x0007003e,.Lrequest(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+12(%rip)
    movq $0,.Lrequest+16(%rip)
    mov .Limage_width(%rip),%eax
    mov %ax,.Lrequest+24(%rip)
    mov .Limage_height(%rip),%eax
    mov %ax,.Lrequest+26(%rip)
    lea .Lrequest(%rip),%rdi
    mov $28,%esi
    call .Lemit
    test %rax,%rax
    js 9f
    movl $2,.Limage_state(%rip)
    call .Lflush
    test %rax,%rax
    js 9f
6:  cmpl $0,.Lout_used(%rip)
    jne 71f
    movl $0,.Limage_state(%rip)
    cmpl $0,.Limage_again(%rip)
    je 7f
    orl $X11_REDRAW,.Levent_flags(%rip)
    movl $0,.Limage_again(%rip)
7:  xor %eax,%eax
    jmp 9f
71: orl $4,x11_wanted_events(%rip)
    xor %eax,%eax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .bss
.balign 8
.Lnative_raster: .skip 4
.Limage_format_ok: .skip 4
.Limage_limit: .skip 4
.Limage_state: .skip 4
.Limage_again: .skip 4
.Limage_width: .skip 4
.Limage_height: .skip 4
.Limage_x: .skip 4
.Limage_y: .skip 4
.balign 8
.Limage_pixels: .skip 8
.Limage_bytes: .skip 8
.Limage_surface: .skip 40
.Limage_request: .skip 65536

.section .text
.Lnative_tick:
    cmpl $0,.Lnative_raster(%rip)
    je 9f
    mov frontend_generation(%rip),%eax
    cmp .Lnative_generation(%rip),%eax
    je 1f
    mov %eax,.Lnative_generation(%rip)
    mov frontend_cell_width(%rip),%eax
    mov %eax,.Lcell_w(%rip)
    mov frontend_cell_height(%rip),%eax
    mov %eax,.Lcell_h(%rip)
    mov frontend_ascent(%rip),%eax
    mov %eax,.Lfont_ascent(%rip)
    mov frontend_padding(%rip),%eax
    mov %eax,.Lpadding(%rip)
    add %eax,%eax
    mov %eax,.Lpadding_twice(%rip)
    call .Lconfigure_grid
    call .Lappearance_apply
1:  call frontend_tick
    test %eax,%eax
    jz 2f
    movl $1,.Lforce_redraw(%rip)
    orl $X11_REDRAW,.Levent_flags(%rip)
2:  mov frontend_tick_ms(%rip),%eax
    mov %eax,x11_tick_ms(%rip)
9:  ret
.section .rodata
.Lfixed_font_name: .asciz "fixed"
.section .bss
.Lnative_generation: .skip 4
