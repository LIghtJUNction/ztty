# Shared standalone font/image renderer with bounded asynchronous PutImage.
# The CPU frame is immutable until every stripe has reached the wire or queue.
.section .text
.extern frontend_init,frontend_font_config,frontend_paint,frontend_cell_width
.extern frontend_cell_height,frontend_ascent,frontend_padding
.extern frontend_selection_valid,frontend_selection_lo,frontend_selection_hi
.extern frontend_damage_begin,frontend_damage_end,frontend_damage_count
.extern frontend_damage_rects,frontend_damage_error
.extern frontend_damage_prepare_hook,frontend_paint_hook
.extern monotonic_ms

.Lnative_init:
    call .Limage_rows_disable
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
    call .Limage_rows_enable
    xor %eax,%eax
    ret
8:  mov $-95,%rax
9:  ret

# Fork children discard only their local mapping; no X11 request is emitted.
.globl x11_fork_discard
.hidden x11_fork_discard
.set x11_fork_discard,.Limage_release
    .extern frontend_rows_enable,frontend_rows_disable,frontend_rows_open,frontend_rows_finish
    .extern frontend_rows_ack,frontend_rows_abort
# Legacy X11 private helpers have both stack parities. Keep these new SysV
# frontend boundaries aligned without changing any private caller's stack.
.macro X11_ROWS_WRAPPER name
.Limage_rows_\name:
    push %rbp
    mov %rsp,%rbp
    and $-16,%rsp
    call frontend_rows_\name
    mov %rbp,%rsp
    pop %rbp
    ret
.endm
X11_ROWS_WRAPPER enable
X11_ROWS_WRAPPER disable
X11_ROWS_WRAPPER open
X11_ROWS_WRAPPER finish
X11_ROWS_WRAPPER ack
X11_ROWS_WRAPPER abort
X11_ROWS_WRAPPER prefetch_arm
X11_ROWS_WRAPPER prefetch_cancel
.purgem X11_ROWS_WRAPPER

.Limage_release:
    call .Limage_rows_abort
    movq $0,frontend_damage_prepare_hook(%rip)
    movl $0,.Limage_discarded(%rip)
    movq $0,.Limage_reclaim_deadline(%rip)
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
1:  movq $0,frontend_damage_prepare_hook(%rip)
    movq $0,.Limage_reclaim_deadline(%rip)
    mov .Lwidth(%rip),%eax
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
    lea .Limage_iov(%rip),%rsi
    mov .Ldepth(%rip),%edx
    call .Limage_rows_open
    # Borrow complete owned pages only while no request or frozen frame exists.
    cmpl $0,.Limage_discarded(%rip)
    je .Limage_no_prefetch_loan
    cmpl $0,.Lout_used(%rip)
    jne .Limage_no_prefetch_loan
    cmpl $0,.Lout_pos(%rip)
    jne .Limage_no_prefetch_loan
    lea .Lout+4095(%rip),%rdi
    and $-4096,%rdi
    call .Limage_rows_prefetch_arm
.Limage_no_prefetch_loan:
    lea .Limage_surface(%rip),%rdi
    call frontend_damage_begin
    call .Limage_prepare_begin
    lea .Limage_surface(%rip),%rdi
    mov frontend_opacity(%rip),%eax
    push %rax
    cmpl $32,.Ldepth(%rip)
    je 301f
    movl $255,frontend_opacity(%rip)
301: call frontend_paint
    pop %rdx
    mov %edx,frontend_opacity(%rip)
    mov %rax,%rbx
    call frontend_damage_end
    movslq %ebx,%rax
    test %eax,%eax
    js 9f
    movslq frontend_damage_error(%rip),%rax
    test %rax,%rax
    js 9f
    call .Limage_rows_finish
    movl $0,.Limage_rect(%rip)
    movl $0,.Limage_x(%rip)
    movl $0,.Limage_y(%rip)
    movl $1,.Limage_state(%rip)
    movl $0,.Limage_again(%rip)
    movl $0,.Lforce_redraw(%rip)
    call .Limage_progress
    jmp 9f
8:  mov $-7,%rax
9:  test %rax,%rax
    jns .Lrows_frame_return
    push %rax
    call .Limage_rows_abort
    pop %rax
.Lrows_frame_return:
    movq $0,frontend_damage_prepare_hook(%rip)
    pop %r12
    pop %rbx
    ret

.Limage_progress:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    cmpl $0,.Limage_state(%rip)
    je 7f
    call .Lflush
    test %rax,%rax
    js 9f
    # A partial older request must reach the wire before the next image batch.
    cmpl $0,.Lout_used(%rip)
    jne 71f
    cmpl $2,.Limage_state(%rip)
    je 6f
    xor %ebx,%ebx
    xor %r15d,%r15d
    movl $0,.Limage_iov_count(%rip)
1:  mov .Limage_rect(%rip),%eax
    cmp frontend_damage_count(%rip),%eax
    jae .Limage_batch_send
    shl $4,%eax
    lea frontend_damage_rects(%rip),%r9
    add %rax,%r9
    mov .Limage_limit(%rip),%r12d
    sub $24,%r12d
    shr $2,%r12d
    mov 8(%r9),%eax
    sub .Limage_x(%rip),%eax
    cmp %eax,%r12d
    cmova %eax,%r12d
    mov $1,%r13d
    cmpl $0,.Limage_x(%rip)
    jne 2f
    cmp 8(%r9),%r12d
    jne 2f
    mov .Limage_limit(%rip),%eax
    sub $24,%eax
    xor %edx,%edx
    lea (,%r12,4),%ecx
    div %ecx
    mov %eax,%r13d
    # A cropped multirow rectangle needs one iovec per source row. Bound the
    # vectors independently of width; full-width spans remain one contiguous iov.
    cmp .Limage_width(%rip),%r12d
    je 11f
    mov $31,%eax
    cmp %eax,%r13d
    cmova %eax,%r13d
11: mov 12(%r9),%eax
    sub .Limage_y(%rip),%eax
    cmp %eax,%r13d
    cmova %eax,%r13d
2:  imul $24,%ebx,%eax
    lea .Limage_request(%rip),%rdi
    add %rax,%rdi
    movl $0x00000248,(%rdi) # PutImage ZPixmap
    mov .Lpixmap(%rip),%eax
    mov %eax,4(%rdi)
    mov .Lgc(%rip),%eax
    mov %eax,8(%rdi)
    mov %r12w,12(%rdi)
    mov %r13w,14(%rdi)
    mov .Limage_x(%rip),%eax
    add 0(%r9),%eax
    mov %ax,16(%rdi)
    mov .Limage_y(%rip),%eax
    add 4(%r9),%eax
    mov %ax,18(%rdi)
    movl $0,20(%rdi)
    mov .Ldepth(%rip),%eax
    mov %al,21(%rdi)
    mov %r12d,%eax
    imul %r13d,%eax
    lea 24(,%rax,4),%r14d
    mov %r14d,%eax
    shr $2,%eax
    mov %ax,2(%rdi)
    mov .Limage_iov_count(%rip),%ecx
    shl $4,%ecx
    lea .Limage_iov(%rip),%rdx
    add %rcx,%rdx
    mov %rdi,(%rdx)
    movq $24,8(%rdx)
    add $16,%rdx
    incl .Limage_iov_count(%rip)
    mov .Limage_y(%rip),%eax
    add 4(%r9),%eax
    imul .Limage_width(%rip),%eax
    add .Limage_x(%rip),%eax
    add 0(%r9),%eax
    shl $2,%rax
    add .Limage_pixels(%rip),%rax
    cmp .Limage_width(%rip),%r12d
    jne .Limage_row_vectors
    mov %rax,(%rdx)
    lea -24(%r14),%eax
    mov %rax,8(%rdx)
    incl .Limage_iov_count(%rip)
    jmp .Limage_vectors_ready
.Limage_row_vectors:
    mov %r13d,%r8d
    lea (,%r12,4),%ecx
    mov .Limage_surface+16(%rip),%r10d
12: mov %rax,(%rdx)
    mov %rcx,8(%rdx)
    add %r10,%rax
    add $16,%rdx
    incl .Limage_iov_count(%rip)
    dec %r8d
    jnz 12b
.Limage_vectors_ready:
    add %r14d,%r15d
    add %r12d,.Limage_x(%rip)
    mov .Limage_x(%rip),%eax
    cmp 8(%r9),%eax
    jb 4f
    movl $0,.Limage_x(%rip)
    add %r13d,.Limage_y(%rip)
    mov .Limage_y(%rip),%eax
    cmp 12(%r9),%eax
    jb 4f
    movl $0,.Limage_y(%rip)
    incl .Limage_rect(%rip)
4:  inc %ebx
    cmp $4,%ebx # Keep the existing four-request / 256KiB progress budget.
    jb 1b
.Limage_batch_send:
    test %ebx,%ebx
    jz 5f
    lea .Limage_iov(%rip),%rdi
    mov .Limage_iov_count(%rip),%esi
    mov %r15d,%edx
    call .Limage_send
    test %rax,%rax
    js 9f
    add %bx,.Lsequence(%rip)
    cmpl $0,.Lout_used(%rip)
    jne 71f
    mov .Limage_rect(%rip),%eax
    cmp frontend_damage_count(%rip),%eax
    jb 71f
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
    # Keep recently drawn pages hot. Reclaim once, after 100ms without a new
    # paint, through the existing backend timer rather than on every frame.
    call .Limage_rows_ack
    movl $0,.Limage_state(%rip)
    call .Limage_reclaim_arm
    cmpl $0,.Limage_again(%rip)
    je 7f
    orl $X11_REDRAW,.Levent_flags(%rip)
    movl $0,.Limage_again(%rip)
7:  xor %eax,%eax
    jmp 9f
71: orl $4,x11_wanted_events(%rip)
    xor %eax,%eax
9:  test %rax,%rax
    jns .Lrows_progress_return
    push %rax
    call .Limage_rows_abort
    pop %rax
.Lrows_progress_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Idle image cache. An active frame or queued request always owns its bytes.
# A failed clock/advice is best effort and cannot invalidate a delivered frame.
.Limage_reclaim_arm:
    cmpq $0,.Limage_bytes(%rip)
    je .Limage_reclaim_done
    push %rbx
    call monotonic_ms
    test %rax,%rax
    jz .Limage_reclaim_clock_failed
    add $100,%rax
    mov %rax,.Limage_reclaim_deadline(%rip)
    mov $100,%eax
    call .Limage_reclaim_delay
    pop %rbx
    ret
.Limage_reclaim_clock_failed:
    movq $0,.Limage_reclaim_deadline(%rip)
    pop %rbx
.Limage_reclaim_done:
    xor %eax,%eax
    ret

.Limage_reclaim_tick:
    cmpq $0,.Limage_reclaim_deadline(%rip)
    je .Limage_reclaim_done
    cmpl $0,.Limage_state(%rip)
    jne .Limage_reclaim_done
    cmpl $0,.Lout_used(%rip)
    jne .Limage_reclaim_done
    push %rbx
    mov .Limage_reclaim_deadline(%rip),%rbx
    call monotonic_ms
    test %rax,%rax
    jz .Limage_reclaim_clock_failed
    sub %rax,%rbx
    jle .Limage_reclaim_due
    mov %ebx,%eax
    call .Limage_reclaim_delay
    pop %rbx
    ret
.Limage_reclaim_due:
    # Clear before the syscall: failures are not retried in a timer busy loop.
    movq $0,.Limage_reclaim_deadline(%rip)
    call .Lidle_trim_scratch
    mov .Limage_bytes(%rip),%rsi
    test %rsi,%rsi
    jz 1f
    mov .Limage_pixels(%rip),%rdi
    mov $4,%edx # MADV_DONTNEED
    mov $28,%eax
    syscall
    test %rax,%rax
    js 1f
    movl $1,.Limage_discarded(%rip)
1:  pop %rbx
    xor %eax,%eax
    ret

# Install a hint only for the first paint after successful idle reclamation.
# A workspace reports actual dirty surfaces before drawing. Other renderers
# paint the default root, so their full rectangle can be prepared immediately.
.Limage_prepare_begin:
    cmpl $0,.Limage_discarded(%rip)
    je .Limage_prepare_done
    movl $0,.Limage_discarded(%rip)
    cmpq $0,.Limage_bytes(%rip)
    je .Limage_prepare_done
    cmpl $0,frontend_damage_error(%rip)
    jne .Limage_prepare_done
    lea .Limage_populate(%rip),%rax
    mov %rax,frontend_damage_prepare_hook(%rip)
    cmpq $0,frontend_paint_hook(%rip)
    jne .Limage_prepare_done
    lea frontend_damage_rects(%rip),%rdi
    jmp .Limage_populate

# rdi=validated {x,y,width,height}. Only full-width rectangles are contiguous;
# narrow panes retain normal demand faults rather than populating their gaps.
# The kernel rounds the last page; the first page is aligned explicitly.
.Limage_populate:
    cmpl $0,(%rdi)
    jne .Limage_prepare_done
    mov 8(%rdi),%eax
    cmp .Limage_width(%rip),%eax
    jne .Limage_prepare_done
    mov 4(%rdi),%eax
    mov .Limage_height(%rip),%edx
    cmp %edx,%eax
    jae .Limage_prepare_done
    sub %eax,%edx
    mov 12(%rdi),%esi
    cmp %edx,%esi
    cmova %edx,%esi
    test %esi,%esi
    jz .Limage_prepare_done
    mov .Limage_surface+16(%rip),%edx
    imul %rdx,%rax
    imul %rdx,%rsi
    add .Limage_pixels(%rip),%rax
    mov %rax,%rdi
    and $-4096,%rdi
    sub %rdi,%rax
    add %rax,%rsi
    mov $23,%edx # MADV_POPULATE_WRITE: optional on Linux 5.14 and newer.
    mov $28,%eax
    syscall
    test %rax,%rax
    jns .Limage_prepare_done
    # Unsupported advice and partial population are harmless. Stop hinting
    # this frame; normal drawing supplies every required page without retry.
    movq $0,frontend_damage_prepare_hook(%rip)
.Limage_prepare_done:
    xor %eax,%eax
    ret

# eax=positive milliseconds; merge without postponing cursor/UI/XIM deadlines.
.Limage_reclaim_delay:
    mov x11_tick_ms(%rip),%edx
    test %edx,%edx
    jz 1f
    cmp %edx,%eax
    jae .Limage_reclaim_done
1:  mov %eax,x11_tick_ms(%rip)
    xor %eax,%eax
    ret

# Send up to four requests from the immutable CPU frame. The caller
# drained older output first. Only an unsent suffix enters the ordinary queue,
# so later control requests retain exactly the same stream ordering.
# rdi=iov, esi=count, edx=bytes (at most 256KiB).
.Limage_send:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %esi,%ebx
    mov %edx,%r13d
    movq $0,.Limage_msg(%rip)
    movq $0,.Limage_msg+8(%rip)
    mov %r12,.Limage_msg+16(%rip)
    mov %rbx,.Limage_msg+24(%rip)
    movq $0,.Limage_msg+32(%rip)
    movq $0,.Limage_msg+40(%rip)
    movq $0,.Limage_msg+48(%rip)
.Limage_send_retry:
    mov $46,%eax
    mov x11_fd(%rip),%edi
    lea .Limage_msg(%rip),%rsi
    mov $0x4040,%edx # MSG_DONTWAIT | MSG_NOSIGNAL
    syscall
    cmp $-4,%rax
    je .Limage_send_retry
    cmp $-11,%rax
    je .Limage_queue_all
    test %rax,%rax
    js .Limage_send_return
    jz .Limage_send_closed
    cmp %r13,%rax
    je .Limage_send_done
    mov %rax,%r8
    jmp .Limage_queue_remaining
.Limage_queue_all:
    xor %r8d,%r8d
.Limage_queue_remaining:
    mov %r13d,%eax
    sub %r8d,%eax
    mov %eax,.Lout_used(%rip)
    movl $0,.Lout_pos(%rip)
    lea .Lout(%rip),%rdi
1:  mov 8(%r12),%rcx
    cmp %rcx,%r8
    jb 2f
    sub %rcx,%r8
    jmp 3f
2:  mov (%r12),%rsi
    add %r8,%rsi
    sub %r8,%rcx
    xor %r8d,%r8d
    rep movsb
3:  add $16,%r12
    dec %ebx
    jnz 1b
    orl $4,x11_wanted_events(%rip)
.Limage_send_done:
    xor %eax,%eax
.Limage_send_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.Limage_send_closed:
    mov $-32,%rax
    jmp .Limage_send_return

.section .bss
.balign 8
.pushsection .bss.hot,"aw",@nobits
.balign 8
.Lhot_x11_image_begin:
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
.Lhot_x11_image_end:
.popsection
.skip .Lhot_x11_image_end-.Lhot_x11_image_begin
.Limage_bytes: .skip 8
.Limage_reclaim_deadline: .skip 8
.Limage_discarded: .skip 4
.balign 8
.Limage_surface: .skip 40
.Limage_request: .skip 4*24
.Limage_iov: .skip 128*16
.Limage_iov_count: .skip 4
.Limage_rect: .skip 4
.Limage_msg: .skip 56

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
    jmp .Limage_reclaim_tick
9:  ret
.section .rodata
.Lfixed_font_name: .asciz "fixed"
.section .bss
.Lnative_generation: .skip 4
