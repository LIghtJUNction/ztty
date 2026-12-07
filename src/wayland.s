# Native Wayland xdg-shell/wl_shm client implemented at the wire boundary.
# No libwayland, EGL, XKB library, libc, or generated C protocol stubs.
.include "wayland.inc"
.include "raster.inc"
.section .text
.globl wayland_open,wayland_handle,wayland_render,wayland_close
.extern frontend_init,frontend_paint,frontend_cell_width,frontend_cell_height
.extern frontend_padding,frontend_selection_valid,frontend_selection_lo,frontend_selection_hi
.extern term_cols,term_rows,term_dirty,term_title,term_cursor_x,term_cursor_y
.extern term_modes,term_focus_events,term_cell_utf8,term_view_row,term_view_row_wrapped

# Allocate a client object id; an id is reusable only after wl_display.delete_id.
.Lw_object:
    mov $2,%eax
    lea .Lw_types(%rip),%rdx
1:  cmpw $0,(%rdx,%rax,2)
    je 2f
    inc %eax
    cmp $WL_OBJECTS,%eax
    jb 1b
    mov $-24,%rax
    ret
2:  mov %di,(%rdx,%rax,2)
    ret

# Request bytes rdi/rsi, optional owned FD edx (-1 none). FD ownership transfers
# only on success. A successful sendmsg sends SCM_RIGHTS once even on short I/O.
.Lw_emit:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    cmp $8,%esi
    jb 8f
    test $3,%esi
    jnz 8f
    mov .Lw_out_len(%rip),%eax
    add %esi,%eax
    cmp $WL_OUT_CAP,%eax
    jbe 1f
    call .Lw_flush
    test %rax,%rax
    js 9f
    mov .Lw_out_len(%rip),%eax
    add %r12d,%eax
    cmp $WL_OUT_CAP,%eax
    ja 7f
1:  test %r13d,%r13d
    js 2f
    mov .Lw_out_fd_count(%rip),%eax
    cmp $64,%eax
    jae 7f
    lea .Lw_out_fds(%rip),%rdi
    mov .Lw_out_len(%rip),%edx
    mov %edx,(%rdi,%rax,8)
    mov %r13d,4(%rdi,%rax,8)
    incl .Lw_out_fd_count(%rip)
2:  lea .Lw_out(%rip),%rdi
    mov .Lw_out_len(%rip),%eax
    add %rax,%rdi
    mov %rbx,%rsi
    mov %r12d,%ecx
    rep movsb
    add %r12d,.Lw_out_len(%rip)
    orl $4,wayland_wanted_events(%rip)
    xor %eax,%eax
    jmp 9f
7:  mov $-11,%rax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_flush:
    push %rbx
    push %r12
    push %r13
1:  mov .Lw_out_pos(%rip),%r12d
    cmp .Lw_out_len(%rip),%r12d
    jae 7f
    mov .Lw_out_len(%rip),%r13d
    mov $-1,%ebx
    mov .Lw_out_fd_pos(%rip),%eax
    cmp .Lw_out_fd_count(%rip),%eax
    jae 3f
    lea .Lw_out_fds(%rip),%rdi
    mov (%rdi,%rax,8),%edx
    cmp %r12d,%edx
    jne 2f
    mov 4(%rdi,%rax,8),%ebx
    inc %eax
    cmp .Lw_out_fd_count(%rip),%eax
    jae 3f
    mov (%rdi,%rax,8),%edx
2:  mov %edx,%r13d
3:  sub %r12d,%r13d
    lea .Lw_out(%rip),%rax
    add %r12,%rax
    mov %rax,.Lw_iov(%rip)
    mov %r13,.Lw_iov+8(%rip)
    lea .Lw_msg(%rip),%rdi
    xor %eax,%eax
    mov $7,%ecx
    rep stosq
    lea .Lw_iov(%rip),%rax
    mov %rax,.Lw_msg+16(%rip)
    movq $1,.Lw_msg+24(%rip)
    test %ebx,%ebx
    js 4f
    movq $20,.Lw_control(%rip)
    movl $1,.Lw_control+8(%rip)
    movl $1,.Lw_control+12(%rip)
    mov %ebx,.Lw_control+16(%rip)
    movl $0,.Lw_control+20(%rip)
    lea .Lw_control(%rip),%rax
    mov %rax,.Lw_msg+32(%rip)
    movq $24,.Lw_msg+40(%rip)
4:  mov $46,%eax
    mov wayland_fd(%rip),%edi
    lea .Lw_msg(%rip),%rsi
    mov $0x4040,%edx
    syscall
    test %rax,%rax
    jg 5f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    jne 9f
    orl $4,wayland_wanted_events(%rip)
    xor %eax,%eax
    jmp 9f
5:  add %eax,.Lw_out_pos(%rip)
    test %ebx,%ebx
    js 1b
    mov $3,%eax
    mov %ebx,%edi
    syscall
    incl .Lw_out_fd_pos(%rip)
    jmp 1b
7:  movl $0,.Lw_out_len(%rip)
    movl $0,.Lw_out_pos(%rip)
    movl $0,.Lw_out_fd_count(%rip)
    movl $0,.Lw_out_fd_pos(%rip)
    andl $-5,wayland_wanted_events(%rip)
    xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Complete fixed request in .Lw_request, edi object,esi opcode,edx size.
.Lw_request_emit:
    mov %edi,.Lw_request(%rip)
    mov %edx,%eax
    shl $16,%eax
    or %esi,%eax
    mov %eax,.Lw_request+4(%rip)
    lea .Lw_request(%rip),%rdi
    mov %edx,%esi
    mov $-1,%edx
    jmp .Lw_emit

# Emit string request for rdi object, esi opcode,rdx bytes C-string (<4096).
.Lw_string_request:
    push %rbx
    push %r12
    mov %edi,%ebx
    mov %esi,%r12d
    mov %rdx,%rsi
    lea .Lw_request+12(%rip),%rdi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    cmp $4095,%ecx
    jae 8f
    mov %al,(%rdi,%rcx)
    inc %ecx
    test %eax,%eax
    jnz 1b
    mov %ecx,.Lw_request+8(%rip)
    lea 3(%rcx),%edx
    and $-4,%edx
2:  cmp %edx,%ecx
    jae 3f
    movb $0,(%rdi,%rcx)
    inc %ecx
    jmp 2b
3:  add $12,%edx
    mov %ebx,%edi
    mov %r12d,%esi
    call .Lw_request_emit
    jmp 9f
8:  mov $-22,%rax
9:  pop %r12
    pop %rbx
    ret

.Lw_clock:
    mov $228,%eax
    mov $1,%edi
    lea .Lw_timespec(%rip),%rsi
    syscall
    test %rax,%rax
    js 1f
    mov .Lw_timespec(%rip),%r8
    imul $1000,%r8,%r8
    mov .Lw_timespec+8(%rip),%rax
    xor %edx,%edx
    mov $1000000,%ecx
    div %rcx
    add %r8,%rax
    ret
1:  xor %eax,%eax
    ret

.Lw_roundtrip:
    push %rbx
    mov $WT_SYNC,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_sync_id(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov $1,%edi
    xor %esi,%esi
    mov $12,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    call .Lw_clock
    lea 5000(%rax),%rbx
1:  call wayland_handle
    test $WL_CLOSE,%eax
    jnz 8f
    cmpl $0,.Lw_sync_id(%rip)
    je 7f
    call .Lw_clock
    cmp %rbx,%rax
    jae 6f
    mov wayland_fd(%rip),%eax
    mov %eax,.Lw_poll(%rip)
    mov wayland_wanted_events(%rip),%eax
    mov %ax,.Lw_poll+4(%rip)
    movw $0,.Lw_poll+6(%rip)
    mov $7,%eax
    lea .Lw_poll(%rip),%rdi
    mov $1,%esi
    mov $50,%edx
    syscall
    test %rax,%rax
    jns 1b
    cmp $-4,%rax
    je 1b
    jmp 9f
6:  mov $-110,%rax
    jmp 9f
7:  xor %eax,%eax
    jmp 9f
8:  mov $-71,%rax
9:  pop %rbx
    ret

# A compositor may send the initial configure after the sync callback.  Sync
# orders requests, but does not require the shell to have chosen window state.
.Lw_wait_configure:
    push %rbx
    call .Lw_clock
    lea 5000(%rax),%rbx
1:  cmpl $0,.Lw_configured(%rip)
    jne 7f
    call wayland_handle
    test $WL_CLOSE,%eax
    jnz 8f
    cmpl $0,.Lw_configured(%rip)
    jne 7f
    call .Lw_clock
    cmp %rbx,%rax
    jae 6f
    mov wayland_fd(%rip),%eax
    mov %eax,.Lw_poll(%rip)
    mov wayland_wanted_events(%rip),%eax
    mov %ax,.Lw_poll+4(%rip)
    movw $0,.Lw_poll+6(%rip)
    mov $7,%eax
    lea .Lw_poll(%rip),%rdi
    mov $1,%esi
    mov $50,%edx
    syscall
    test %rax,%rax
    jns 1b
    cmp $-4,%rax
    je 1b
    jmp 9f
6:  mov $-110,%rax
    jmp 9f
7:  xor %eax,%eax
    jmp 9f
8:  mov $-71,%rax
9:  pop %rbx
    ret

wayland_open:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%r12
    mov %rsi,%r13
    mov %rdx,%r14
    call frontend_init
    test %rax,%rax
    js .Lw_open_done
    movl $-1,wayland_fd(%rip)
    movl $1,wayland_wanted_events(%rip)
    movl $120,wayland_scale120(%rip)
    movw $WT_DISPLAY,.Lw_types+2(%rip)
    mov wayland_inherited_fd(%rip),%edi
    test %edi,%edi
    js 2f
    mov $72,%eax
    mov $1030,%esi # F_DUPFD_CLOEXEC
    mov $3,%edx
    syscall
    test %rax,%rax
    js .Lw_open_done
    mov %eax,wayland_fd(%rip)
    mov $3,%eax
    mov wayland_inherited_fd(%rip),%edi
    syscall
    movl $-1,wayland_inherited_fd(%rip)
    jmp 6f
2:  movw $1,.Lw_sockaddr(%rip)
    lea .Lw_sockaddr+2(%rip),%rdi
    xor %ecx,%ecx
    test %r12,%r12
    jnz 21f
    lea .Lw_default_display(%rip),%r12
21: cmpb $47,(%r12)
    je 4f
    test %r13,%r13
    jz .Lw_open_invalid
3:  movzbl (%r13),%eax
    inc %r13
    test %eax,%eax
    jz 31f
    cmp $106,%ecx
    jae .Lw_open_invalid
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 3b
31: movb $47,(%rdi,%rcx)
    inc %ecx
4:  movzbl (%r12),%eax
    inc %r12
    cmp $107,%ecx
    jae .Lw_open_invalid
    mov %al,(%rdi,%rcx)
    inc %ecx
    test %eax,%eax
    jnz 4b
    lea 2(%rcx),%ebx
    mov $41,%eax
    mov $1,%edi
    mov $0x80001,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lw_open_done
    mov %eax,wayland_fd(%rip)
    mov %eax,%edi
    mov $42,%eax
    lea .Lw_sockaddr(%rip),%rsi
    mov %ebx,%edx
    syscall
    test %rax,%rax
    js .Lw_open_fail
6:  mov $72,%eax
    mov wayland_fd(%rip),%edi
    mov $3,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lw_open_fail
    mov %eax,%edx
    or $0x800,%edx
    mov $72,%eax
    mov wayland_fd(%rip),%edi
    mov $4,%esi
    syscall
    test %rax,%rax
    js .Lw_open_fail
    mov $WT_REGISTRY,%edi
    call .Lw_object
    mov %eax,.Lw_registry(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov $1,%edi
    mov $1,%esi
    mov $12,%edx
    call .Lw_request_emit
    test %rax,%rax
    js .Lw_open_fail
    call .Lw_roundtrip
    test %rax,%rax
    js .Lw_open_fail
    cmpl $0,.Lw_compositor(%rip)
    je .Lw_open_protocol
    cmpl $0,.Lw_shm(%rip)
    je .Lw_open_protocol
    cmpl $0,.Lw_wmbase(%rip)
    je .Lw_open_protocol
    call .Lw_roundtrip # Bound seat/keyboard capabilities are now delivered.
    test %rax,%rax
    js .Lw_open_fail
    mov $WT_SURFACE,%edi
    call .Lw_object
    mov %eax,.Lw_surface(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_compositor(%rip),%edi
    xor %esi,%esi
    mov $12,%edx
    call .Lw_request_emit
    test %rax,%rax
    js .Lw_open_fail
    call .Lw_scale_create
    test %rax,%rax
    js .Lw_open_fail
    mov $WT_XDGSURFACE,%edi
    call .Lw_object
    mov %eax,.Lw_xdgsurface(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_surface(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_wmbase(%rip),%edi
    mov $2,%esi
    mov $16,%edx
    call .Lw_request_emit
    mov $WT_TOPLEVEL,%edi
    call .Lw_object
    mov %eax,.Lw_toplevel(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_xdgsurface(%rip),%edi
    mov $1,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov .Lw_toplevel(%rip),%edi
    mov $2,%esi
    mov %r14,%rdx
    test %rdx,%rdx
    jnz 7f
    lea .Lw_default_title(%rip),%rdx
7:  call .Lw_string_request
    mov .Lw_toplevel(%rip),%edi
    mov $3,%esi
    lea .Lw_appid(%rip),%rdx
    call .Lw_string_request
    movl $32,.Lw_request+8(%rip)
    movl $32,.Lw_request+12(%rip)
    mov .Lw_toplevel(%rip),%edi
    mov $8,%esi
    mov $16,%edx
    call .Lw_request_emit
    mov term_cols(%rip),%eax
    mov %eax,wayland_cols(%rip)
    imul frontend_cell_width(%rip),%eax
    mov frontend_padding(%rip),%edx
    lea (%rax,%rdx,2),%eax
    mov %eax,.Lw_width(%rip)
    mov term_rows(%rip),%eax
    mov %eax,wayland_rows(%rip)
    imul frontend_cell_height(%rip),%eax
    lea (%rax,%rdx,2),%eax
    mov %eax,.Lw_height(%rip)
    call .Lw_services_create
    mov .Lw_surface(%rip),%edi
    mov $6,%esi
    mov $8,%edx
    call .Lw_request_emit # Initial empty commit requests xdg configure.
    test %rax,%rax
    js .Lw_open_fail
    call .Lw_roundtrip
    test %rax,%rax
    js .Lw_open_fail
    call .Lw_wait_configure
    test %rax,%rax
    js .Lw_open_fail
    call .Lw_ui_hooks
    mov wayland_fd(%rip),%eax
    jmp .Lw_open_done
.Lw_open_invalid:
    mov $-22,%rax
    jmp .Lw_open_done
.Lw_open_protocol:
    mov $-71,%rax
.Lw_open_fail:
    mov %rax,%rbx
    call wayland_close
    mov %rbx,%rax
.Lw_open_done:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Bind a recognized registry global from table row rbx. Fields nameptr/type/ver/
# idglobalptr; registry event at r12, total length r13.
.Lw_bind:
    push %r14
    push %r15
    mov 8(%rbx),%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,%r14d
    mov 16(%rbx),%rdx
    mov %eax,(%rdx)
    mov 8(%r12),%eax
    mov %eax,.Lw_request+8(%rip)
    mov (%rbx),%rsi
    lea .Lw_request+16(%rip),%rdi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    mov %al,(%rdi,%rcx)
    inc %ecx
    test %eax,%eax
    jnz 1b
    mov %ecx,.Lw_request+12(%rip)
    add $3,%ecx
    and $-4,%ecx
    lea 16(%rcx),%r15d
    mov 12(%r12),%eax
    add $3,%eax
    and $-4,%eax
    mov 16(%r12,%rax),%edx
    cmp 12(%rbx),%edx
    jbe 2f
    mov 12(%rbx),%edx
2:  lea .Lw_request(%rip),%rdi
    mov %edx,(%rdi,%r15)
    mov %r14d,4(%rdi,%r15)
    lea 8(%r15),%edx
    mov .Lw_registry(%rip),%edi
    xor %esi,%esi
    call .Lw_request_emit
9:  pop %r15
    pop %r14
    ret

.Lw_registry_event:
    cmp $0,%ebp
    jne 8f
    cmp $24,%r13d
    jb .Lw_protocol
    mov 12(%r12),%eax
    test %eax,%eax
    jz .Lw_protocol
    cmp $128,%eax
    ja .Lw_protocol
    lea 19(%rax),%edx
    and $-4,%edx
    add $4,%edx
    cmp %r13d,%edx
    ja .Lw_protocol
    cmpb $0,15(%r12,%rax)
    jne .Lw_protocol
    lea .Lw_interfaces(%rip),%rbx
1:  cmpq $0,(%rbx)
    je 9f
    mov (%rbx),%rdi
    lea 16(%r12),%rsi
    mov 12(%r12),%ecx
    repe cmpsb
    jne 2f
    mov 16(%rbx),%rax
    cmpl $0,(%rax)
    jne 9f
    call .Lw_bind
    test %rax,%rax
    js .Lw_protocol
    ret
2:  add $24,%rbx
    jmp 1b
8:  # Losing any bound singleton requires reconnecting, never use stale ids.
    cmp $1,%ebp
    jne .Lw_protocol
    cmp $12,%r13d
    jb .Lw_protocol
    # Object identities survive registry removal, but no new devices are bound.
9:  ret

.Lw_seat_event:
    test %ebp,%ebp
    jnz 9f # seat.name has no operational effect.
    cmp $12,%r13d
    jb .Lw_protocol
    mov 8(%r12),%ebx
    test $2,%ebx
    jz 2f
    cmpl $0,.Lw_keyboard(%rip)
    jne 3f
    mov $WT_KEYBOARD,%edi
    call .Lw_object
    mov %eax,.Lw_keyboard(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_seat(%rip),%edi
    mov $1,%esi
    mov $12,%edx
    call .Lw_request_emit
    jmp 3f
2:  mov .Lw_keyboard(%rip),%edi
    test %edi,%edi
    jz 3f
    xor %esi,%esi
    mov $8,%edx
    call .Lw_request_emit
    movl $0,.Lw_keyboard(%rip)
    movl $0,.Lw_repeat_key(%rip)
3:  test $1,%ebx
    jz 5f
    cmpl $0,.Lw_pointer(%rip)
    jne 9f
    mov $WT_POINTER,%edi
    call .Lw_object
    mov %eax,.Lw_pointer(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_seat(%rip),%edi
    xor %esi,%esi
    mov $12,%edx
    call .Lw_request_emit
    jmp 9f
5:  mov .Lw_pointer(%rip),%edi
    test %edi,%edi
    jz 9f
    mov $1,%esi
    mov $8,%edx
    call .Lw_request_emit
    movl $0,.Lw_pointer(%rip)
9:  ret

.Lw_xdg_configure:
    cmp $12,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_xdgsurface(%rip),%edi
    mov $4,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov .Lw_pending_width(%rip),%eax
    test %eax,%eax
    jle 1f
    mov %eax,.Lw_width(%rip)
1:  mov .Lw_pending_height(%rip),%eax
    test %eax,%eax
    jle 2f
    mov %eax,.Lw_height(%rip)
2:
.Lw_resize_grid:
    mov frontend_scene_invalidate@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 100f
    call *%rax
100:
    mov .Lw_width(%rip),%eax
    mov frontend_padding(%rip),%ecx
    shl $1,%ecx
    sub %ecx,%eax
    jg 3f
    mov $1,%eax
3:  xor %edx,%edx
    divl frontend_cell_width(%rip)
    mov $1,%edx
    cmp %edx,%eax
    cmovb %edx,%eax
    mov $512,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    cmp wayland_cols(%rip),%eax
    je 4f
    mov %eax,wayland_cols(%rip)
    orl $WL_RESIZE,.Lw_flags(%rip)
4:  mov .Lw_height(%rip),%eax
    sub %ecx,%eax
    jg 5f
    mov $1,%eax
5:  xor %edx,%edx
    divl frontend_cell_height(%rip)
    mov $1,%edx
    cmp %edx,%eax
    cmovb %edx,%eax
    mov $256,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    cmp wayland_rows(%rip),%eax
    je 6f
    mov %eax,wayland_rows(%rip)
    orl $WL_RESIZE,.Lw_flags(%rip)
6:  movl $1,.Lw_configured(%rip)
    movl $0,frontend_selection_valid(%rip)
    orl $WL_REDRAW,.Lw_flags(%rip)
    ret

# FIFO descriptor consumption follows protocol signature order, independent of
# recvmsg chunk boundaries. fd reception sets CLOEXEC atomically.
.Lw_take_fd:
    mov .Lw_fd_count(%rip),%ecx
    test %ecx,%ecx
    jz 8f
    mov .Lw_fds(%rip),%eax
    dec %ecx
    mov %ecx,.Lw_fd_count(%rip)
    lea .Lw_fds+4(%rip),%rsi
    lea .Lw_fds(%rip),%rdi
    rep movsl
    ret
8:  mov $-71,%rax
    ret

.Lw_receive:
    push %rbx
    push %r12
    mov .Lw_in_len(%rip),%ebx
    cmp $WL_IN_CAP,%ebx
    jae 7f
    lea .Lw_in(%rip),%rax
    add %rbx,%rax
    mov %rax,.Lw_iov(%rip)
    mov $WL_IN_CAP,%eax
    sub %ebx,%eax
    mov %rax,.Lw_iov+8(%rip)
    lea .Lw_msg(%rip),%rdi
    xor %eax,%eax
    mov $7,%ecx
    rep stosq
    lea .Lw_iov(%rip),%rax
    mov %rax,.Lw_msg+16(%rip)
    movq $1,.Lw_msg+24(%rip)
    lea .Lw_control(%rip),%rax
    mov %rax,.Lw_msg+32(%rip)
    movq $4096,.Lw_msg+40(%rip)
1:  mov $47,%eax
    mov wayland_fd(%rip),%edi
    lea .Lw_msg(%rip),%rsi
    mov $0x40000040,%edx
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jg 2f
    jz 8f
    cmp $-11,%rax
    je 7f
    jmp 9f
2:  add %eax,.Lw_in_len(%rip)
    lea .Lw_control(%rip),%rbx
    mov .Lw_msg+40(%rip),%r12
    add %rbx,%r12
3:  lea 16(%rbx),%rax
    cmp %r12,%rax
    ja 6f
    mov (%rbx),%r8
    cmp $16,%r8
    jb 8f
    lea (%rbx,%r8),%r9
    cmp %r12,%r9
    ja 8f
    cmpl $1,8(%rbx)
    jne 5f
    cmpl $1,12(%rbx)
    jne 5f
    lea 16(%rbx),%r10
4:  lea 4(%r10),%rax
    cmp %r9,%rax
    ja 5f
    mov (%r10),%edi
    mov .Lw_fd_count(%rip),%eax
    cmp $64,%eax
    jae 41f
    lea .Lw_fds(%rip),%rsi
    mov %edi,(%rsi,%rax,4)
    incl .Lw_fd_count(%rip)
    jmp 42f
41: mov $3,%eax
    syscall
    movl $1,.Lw_fd_overflow(%rip)
42: add $4,%r10
    jmp 4b
5:  add $7,%r8
    and $-8,%r8
    add %r8,%rbx
    jmp 3b
6:  testl $8,.Lw_msg+48(%rip) # MSG_CTRUNC must never silently drop rights.
    jnz 8f
    cmpl $0,.Lw_fd_overflow(%rip)
    jne 8f
7:  xor %eax,%eax
    jmp 9f
8:  mov $-71,%rax
9:  pop %r12
    pop %rbx
    ret

wayland_handle:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    movl $0,wayland_input_len(%rip)
    movl $0,wayland_scroll_delta(%rip)
    movl $0,wayland_pending(%rip)
    movl $0,.Lw_flags(%rip)
    orl $1,wayland_wanted_events(%rip)
    cmpl $0,.Lw_requested_width(%rip)
    je 1090f
    mov .Lw_requested_width(%rip),%eax
    mov %eax,.Lw_width(%rip)
    mov .Lw_requested_height(%rip),%eax
    mov %eax,.Lw_height(%rip)
    movl $0,.Lw_requested_width(%rip)
    call .Lw_resize_grid
1090:
    call .Lw_ime_sync
    call .Lw_service_tick
    call .Lw_key_tick
    call .Lw_appearance_tick
    cmpl $0,wayland_transfer_pending(%rip)
    je 991f
    mov wayland_tick_ms(%rip),%eax
    test %eax,%eax
    jz 990f
    cmp $5,%eax
    jbe 991f
990: movl $5,wayland_tick_ms(%rip)
991:
    call .Lw_flush
    test %rax,%rax
    js .Lw_handle_error
    call .Lw_receive
    test %rax,%rax
    js .Lw_handle_error
    xor %r15d,%r15d
    xor %r14d,%r14d
.Lw_event:
    mov .Lw_in_len(%rip),%eax
    sub %r15d,%eax
    cmp $8,%eax
    jb .Lw_handle_finish
    lea .Lw_in(%rip),%r12
    add %r15,%r12
    mov 4(%r12),%r13d
    movzwl %r13w,%ebp
    shr $16,%r13d
    cmp $8,%r13d
    jb .Lw_handle_protocol
    test $3,%r13d
    jnz .Lw_handle_protocol
    cmp %r13d,%eax
    jb .Lw_handle_finish
    mov (%r12),%eax
    cmp $WL_OBJECTS,%eax
    jae .Lw_server_object
    lea .Lw_types(%rip),%rdx
    movzwl (%rdx,%rax,2),%eax
    cmp $WT_DISPLAY,%eax
    je .Lw_display_event
    cmp $WT_REGISTRY,%eax
    je .Lw_global_event
    cmp $WT_SYNC,%eax
    je .Lw_sync_event
    cmp $WT_WMBASE,%eax
    je .Lw_ping_event
    cmp $WT_SEAT,%eax
    je .Lw_seat_dispatch
    cmp $WT_TOPLEVEL,%eax
    je .Lw_toplevel_event
    cmp $WT_XDGSURFACE,%eax
    je .Lw_surface_event
    cmp $WT_BUFFER,%eax
    je .Lw_buffer_event
    cmp $WT_RETIRED_BUFFER,%eax
    je .Lw_retired_buffer_event
    cmp $WT_FRAME,%eax
    je .Lw_frame_event
    cmp $WT_KEYBOARD,%eax
    je .Lw_keyboard_dispatch
    cmp $WT_POINTER,%eax
    je .Lw_pointer_dispatch
    cmp $WT_FRACTIONAL_SCALE,%eax
    je .Lw_fractional_event
    cmp $WT_BLUR_MANAGER,%eax
    jae .Lw_handle_protocol # KWin blur objects have no events.
    cmp $WT_DATA_DEVICE,%eax
    jae .Lw_service_dispatch
    cmp $WT_SHM,%eax
    je .Lw_event_next
    cmp $WT_SURFACE,%eax
    je .Lw_event_next
    jmp .Lw_handle_protocol
.Lw_server_object:
    call .Lw_offer_event
    jmp .Lw_event_next
.Lw_global_event:
    call .Lw_registry_event
    jmp .Lw_event_next
.Lw_seat_dispatch:
    call .Lw_seat_event
    jmp .Lw_event_next
.Lw_display_event:
    cmp $1,%ebp
    jne .Lw_handle_protocol
    cmp $12,%r13d
    jb .Lw_handle_protocol
    mov 8(%r12),%eax
    cmp $2,%eax
    jb .Lw_handle_protocol
    cmp $WL_OBJECTS,%eax
    jae .Lw_handle_protocol
    lea .Lw_types(%rip),%rdi
    movw $0,(%rdi,%rax,2)
    jmp .Lw_event_next
.Lw_sync_event:
    mov (%r12),%eax
    cmp .Lw_sync_id(%rip),%eax
    jne .Lw_event_next
    movl $0,.Lw_sync_id(%rip)
    jmp .Lw_event_next
.Lw_ping_event:
    cmp $12,%r13d
    jb .Lw_handle_protocol
    mov 8(%r12),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_wmbase(%rip),%edi
    mov $3,%esi
    mov $12,%edx
    call .Lw_request_emit
    jmp .Lw_event_next
.Lw_toplevel_event:
    cmp $1,%ebp
    je .Lw_handle_closed
    test %ebp,%ebp
    jnz .Lw_handle_protocol
    cmp $20,%r13d
    jb .Lw_handle_protocol
    mov 16(%r12),%eax
    add $20,%eax
    cmp %r13d,%eax
    ja .Lw_handle_protocol
    mov 8(%r12),%eax
    cmp $8192,%eax
    ja .Lw_handle_protocol
    mov %eax,.Lw_pending_width(%rip)
    mov 12(%r12),%eax
    cmp $8192,%eax
    ja .Lw_handle_protocol
    mov %eax,.Lw_pending_height(%rip)
    jmp .Lw_event_next
.Lw_surface_event:
    call .Lw_xdg_configure
    jmp .Lw_event_next
.Lw_frame_event:
    movl $0,.Lw_frame_pending(%rip)
    cmpl $0,.Lw_needs_render(%rip)
    je .Lw_event_next
    orl $WL_REDRAW,.Lw_flags(%rip)
    jmp .Lw_event_next
.Lw_retired_buffer_event:
    # A release already queued by the compositor may follow local destruction.
    # Keep the ID reserved until wl_display.delete_id acknowledges it.
    test %ebp,%ebp
    jnz .Lw_handle_protocol
    cmp $8,%r13d
    jne .Lw_handle_protocol
    jmp .Lw_event_next
.Lw_buffer_event:
    mov (%r12),%eax
    cmp .Lw_cursor_buffer+24(%rip),%eax
    je .Lw_event_next
    lea .Lw_buffers(%rip),%rdi
    mov $16,%ecx
    mov (%r12),%eax
1:  cmp 24(%rdi),%eax
    je 2f
    add $64,%rdi
    loop 1b
    jmp .Lw_handle_protocol
2:  movl $0,28(%rdi)
    call .Lw_collect_buffers
    cmpl $0,.Lw_needs_render(%rip)
    je .Lw_event_next
    orl $WL_REDRAW,.Lw_flags(%rip)
    jmp .Lw_event_next
.Lw_keyboard_dispatch:
    cmpl $0,frontend_ui_mode(%rip)
    jne 1f
    cmpl $0,frontend_read_only(%rip)
    jne 1f
    cmp $3,%ebp
    jne 1f
    mov wayland_input_budget(%rip),%eax
    sub wayland_input_len(%rip),%eax
    cmp $64,%eax
    jl .Lw_input_blocked
1:  call .Lw_keyboard_event
    jmp .Lw_event_next
.Lw_pointer_dispatch:
    call .Lw_pointer_event
    jmp .Lw_event_next
.Lw_service_dispatch:
    call .Lw_service_event
.Lw_event_next:
    cmpl $0,.Lw_event_blocked(%rip)
    jne .Lw_input_blocked
    testl $WL_CLOSE,.Lw_flags(%rip)
    jnz .Lw_handle_finish
    add %r13d,%r15d
    cmpl $0,frontend_action(%rip)
    jne .Lw_handle_finish
    inc %r14d
    cmp $512,%r14d
    jb .Lw_event
    jmp .Lw_handle_finish
.Lw_input_blocked:
    andl $-2,wayland_wanted_events(%rip)
.Lw_handle_finish:
    movl $0,.Lw_event_blocked(%rip)
    mov .Lw_in_len(%rip),%ecx
    sub %r15d,%ecx
    mov %ecx,.Lw_in_len(%rip)
    lea .Lw_in(%rip),%rdi
    lea (%rdi,%r15),%rsi
    rep movsb
    mov .Lw_in_len(%rip),%eax
    cmp $8,%eax
    jb 1f
    movzwl .Lw_in+6(%rip),%edx
    cmp %edx,%eax
    jb 1f
    movl $1,wayland_pending(%rip)
1:  call .Lw_input_drain
    call .Lw_clip_api_tick
    call .Lw_flush
    test %rax,%rax
    js .Lw_handle_error
    mov .Lw_flags(%rip),%eax
    jmp .Lw_handle_done
.Lw_protocol:
    # May also be reached from a called event helper: never unwind via a jump.
    movl $-71,wayland_last_error(%rip)
    orl $WL_CLOSE,.Lw_flags(%rip)
    ret
 .Lw_handle_protocol:
    mov $-71,%rax
.Lw_handle_error:
    mov %eax,wayland_last_error(%rip)
.Lw_handle_closed:
    mov $WL_CLOSE,%eax
.Lw_handle_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# Create/mmap one independently released wl_shm buffer.
# rdi=empty64-byte slot, esi/edx=physical width/height (cursor has its own size).
.Lw_new_buffer:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%rbx
    test %esi,%esi
    jle 8f
    test %edx,%edx
    jle 8f
    cmp $16384,%esi
    ja 8f
    cmp $16384,%edx
    ja 8f
    mov %esi,16(%rbx)
    mov %edx,20(%rbx)
    mov %esi,%r12d
    mov %edx,%eax
    imul %rax,%r12
    cmp $16777216,%r12
    ja 8f
    shl $2,%r12d
    mov .Lw_mapped_bytes(%rip),%eax
    add %r12d,%eax
    cmp $WL_IMAGE_CAP,%eax
    ja 8f
    mov $319,%eax
    lea .Lw_shm_name(%rip),%rdi
    mov $3,%esi
    syscall
    test %rax,%rax
    js 9f
    mov %eax,%r13d
    mov %eax,%edi
    mov %r12,%rsi
    mov $77,%eax
    syscall
    test %rax,%rax
    js 7f
    mov $72,%eax
    mov %r13d,%edi
    mov $1033,%esi
    mov $2,%edx # F_SEAL_SHRINK prevents accidental SIGBUS in the compositor.
    syscall
    mov $9,%eax
    xor %edi,%edi
    mov %r12,%rsi
    mov $3,%edx
    mov $1,%r10d
    mov %r13d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js 7f
    mov %rax,(%rbx)
    mov %r12,8(%rbx)
    add %r12d,.Lw_mapped_bytes(%rip)
    mov $WT_POOL,%edi
    call .Lw_object
    test %rax,%rax
    js 7f
    mov %eax,%r14d
    mov .Lw_shm(%rip),%eax
    mov %eax,.Lw_request(%rip)
    movl $0x00100000,.Lw_request+4(%rip)
    mov %r14d,.Lw_request+8(%rip)
    mov %r12d,.Lw_request+12(%rip)
    lea .Lw_request(%rip),%rdi
    mov $16,%esi
    mov %r13d,%edx
    call .Lw_emit
    test %rax,%rax
    js 7f
    mov $-1,%r13d
    mov $WT_BUFFER,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,24(%rbx)
    mov %eax,.Lw_request+8(%rip)
    movl $0,.Lw_request+12(%rip)
    mov 16(%rbx),%eax
    mov %eax,.Lw_request+16(%rip)
    shl $2,%eax
    mov %eax,.Lw_request+24(%rip)
    mov 20(%rbx),%eax
    mov %eax,.Lw_request+20(%rip)
    movl $0,.Lw_request+28(%rip) # wl_shm ARGB8888, premultiplied alpha
    mov %r14d,%edi
    xor %esi,%esi
    mov $32,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    mov %r14d,%edi
    mov $1,%esi
    mov $8,%edx
    call .Lw_request_emit
    jmp 9f
7:  mov %rax,%r12
    mov $3,%eax
    mov %r13d,%edi
    syscall
    mov %r12,%rax
    jmp 9f
8:  mov $-12,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_buffer_destroy:
    push %rbx
    mov %rdi,%rbx
    cmp .Lw_last_buffer(%rip),%rbx
    jne 1001f
    movq $0,.Lw_last_buffer(%rip)
1001: mov 24(%rbx),%edi
    test %edi,%edi
    jz 1f
    lea .Lw_types(%rip),%rax
    movw $WT_RETIRED_BUFFER,(%rax,%rdi,2)
    xor %esi,%esi
    mov $8,%edx
    call .Lw_request_emit
1:  mov (%rbx),%rdi
    test %rdi,%rdi
    jz 2f
    mov 8(%rbx),%rsi
    sub %esi,.Lw_mapped_bytes(%rip)
    mov $11,%eax
    syscall
2:  mov %rbx,%rdi
    xor %eax,%eax
    mov $8,%ecx
    rep stosq
    pop %rbx
    ret

# Keep reusable buffers at the submitted size, and every buffer still owned by
# the compositor. Released buffers from older sizes cannot seed the current
# frame and must not remain resident behind an earlier reusable slot.
.Lw_collect_buffers:
    push %rbx
    push %r12
    push %r13
    mov .Lw_last_buffer(%rip),%r12
    test %r12,%r12
    jz 4f
    lea .Lw_buffers(%rip),%rbx
    mov $16,%r13d
1:  cmp %r12,%rbx
    je 3f
    cmpl $0,28(%rbx)
    jne 3f
    cmpq $0,(%rbx)
    je 3f
    mov 16(%r12),%eax
    cmp 16(%rbx),%eax
    jne 2f
    mov 20(%r12),%eax
    cmp 20(%rbx),%eax
    je 3f
2:  mov %rbx,%rdi
    call .Lw_buffer_destroy
3:  add $64,%rbx
    dec %r13d
    jnz 1b
4:  pop %r13
    pop %r12
    pop %rbx
    ret

wayland_render:
    push %rbx
    push %r12
    push %r13
    cmpl $0,.Lw_configured(%rip)
    je 8f
    cmpl $0,.Lw_frame_pending(%rip)
    jne 7f
    call .Lw_scale_size
    test %rax,%rax
    js 9f
    lea .Lw_buffers(%rip),%rbx
    xor %r12d,%r12d
1:  cmpl $0,28(%rbx)
    jne 3f
    cmpq $0,(%rbx)
    je 4f
    mov wayland_buffer_width(%rip),%eax
    cmp 16(%rbx),%eax
    jne 2f
    mov wayland_buffer_height(%rip),%eax
    cmp 20(%rbx),%eax
    je 5f
2:  mov %rbx,%rdi
    call .Lw_buffer_destroy
    jmp 4f
3:  add $64,%rbx
    inc %r12d
    cmp $16,%r12d
    jb 1b
    jmp 7f
4:  mov %rbx,%rdi
    mov wayland_buffer_width(%rip),%esi
    mov wayland_buffer_height(%rip),%edx
    call .Lw_new_buffer
    test %rax,%rax
    js 9f
5:  # Workspace painting may retain unchanged panes. Seed a different shm
    # buffer from the last submitted frame before invoking the paint hook.
    cmpq $0,frontend_paint_hook(%rip)
    je 501f
    mov .Lw_last_buffer(%rip),%rdi
    test %rdi,%rdi
    jz 501f
    cmp %rbx,%rdi
    je 501f
    mov 16(%rbx),%eax
    cmp 16(%rdi),%eax
    jne 501f
    mov 20(%rbx),%eax
    cmp 20(%rdi),%eax
    jne 501f
    mov (%rdi),%rsi
    mov (%rbx),%rdi
    mov 8(%rbx),%rcx
    rep movsb
501: mov (%rbx),%rax
    mov %rax,.Lw_paint_surface(%rip)
    # UI/panes use a logical canvas; raster_scale resolves its opaque origins
    # to actual shm pixels at the final draw boundary.
    mov .Lw_width(%rip),%eax
    mov %eax,.Lw_paint_surface+8(%rip)
    shl $2,%eax
    mov %eax,.Lw_paint_surface+16(%rip)
    mov .Lw_height(%rip),%eax
    mov %eax,.Lw_paint_surface+12(%rip)
    mov frontend_cell_width(%rip),%eax
    mov %eax,.Lw_paint_surface+20(%rip)
    mov frontend_cell_height(%rip),%eax
    mov %eax,.Lw_paint_surface+24(%rip)
    mov frontend_padding(%rip),%eax
    mov %eax,.Lw_paint_surface+28(%rip)
    mov %eax,.Lw_paint_surface+32(%rip)
    lea .Lw_paint_surface(%rip),%rdi
    mov wayland_scale120(%rip),%esi
    mov 16(%rbx),%edx
    mov 20(%rbx),%ecx
    lea (,%rdx,4),%r8d
    call frontend_paint_scaled
    test %rax,%rax
    js 9f
    call .Lw_ime_cursor
    call .Lw_viewport_size
    test %rax,%rax
    js 9f
    mov 24(%rbx),%eax
    mov %eax,.Lw_request+8(%rip)
    movl $0,.Lw_request+12(%rip)
    movl $0,.Lw_request+16(%rip)
    mov .Lw_surface(%rip),%edi
    mov $1,%esi
    mov $20,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    movl $0,.Lw_request+8(%rip)
    movl $0,.Lw_request+12(%rip)
    mov 16(%rbx),%eax
    mov %eax,.Lw_request+16(%rip)
    mov 20(%rbx),%eax
    mov %eax,.Lw_request+20(%rip)
    mov .Lw_surface(%rip),%edi
    mov $9,%esi
    mov $24,%edx
    call .Lw_request_emit
    mov $WT_FRAME,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_surface(%rip),%edi
    mov $3,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov .Lw_surface(%rip),%edi
    mov $6,%esi
    mov $8,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    mov %rbx,.Lw_last_buffer(%rip)
    movl $1,28(%rbx)
    movl $1,.Lw_frame_pending(%rip)
    movl $0,.Lw_needs_render(%rip)
    call .Lw_collect_buffers
    call .Lw_flush
    jmp 9f
7:  movl $1,.Lw_needs_render(%rip)
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Drop only this fork's mappings. Protocol objects and shared pixels remain
# owned by the parent; wl_buffer.destroy and service callbacks are forbidden.
.globl wayland_fork_discard
.hidden wayland_fork_discard
.pushsection .text.hot.wayland_fork,"ax",@progbits # optional function placement
wayland_fork_discard:
    push %rbx
    push %r12
    lea .Lw_buffers(%rip),%rbx
    mov $16,%r12d
1:  mov (%rbx),%rdi
    test %rdi,%rdi
    jz 2f
    mov 8(%rbx),%rsi
    mov $11,%eax
    syscall
2:  add $64,%rbx
    dec %r12d
    jnz 1b
    mov .Lw_cursor_buffer(%rip),%rdi
    test %rdi,%rdi
    jz 3f
    mov .Lw_cursor_buffer+8(%rip),%rsi
    mov $11,%eax
    syscall
3:  lea .Lw_sources(%rip),%rbx
    mov $16,%r12d
4:  mov 8(%rbx),%rdi
    test %rdi,%rdi
    jz 5f
    mov 20(%rbx),%esi
    mov $11,%eax
    syscall
5:  add $48,%rbx
    dec %r12d
    jnz 4b
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
wayland_close:
    push %rbx
    push %r12
    call .Lw_ui_hooks_clear
    call .Lw_cursor_close
    call .Lw_services_close
    call .Lw_clip_api_tick
    mov wayland_fd(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
1:  movl $-1,wayland_fd(%rip)
    lea .Lw_buffers(%rip),%rbx
    mov $16,%r12d
2:  mov (%rbx),%rdi
    test %rdi,%rdi
    jz 3f
    mov 8(%rbx),%rsi
    mov $11,%eax
    syscall
3:  add $64,%rbx
    dec %r12d
    jnz 2b
    xor %ebx,%ebx
4:  cmp .Lw_fd_count(%rip),%ebx
    jae 5f
    lea .Lw_fds(%rip),%rdi
    mov (%rdi,%rbx,4),%edi
    mov $3,%eax
    syscall
    inc %ebx
    jmp 4b
5:  mov .Lw_out_fd_pos(%rip),%ebx
6:  cmp .Lw_out_fd_count(%rip),%ebx
    jae 7f
    lea .Lw_out_fds(%rip),%rdi
    mov 4(%rdi,%rbx,8),%edi
    mov $3,%eax
    syscall
    inc %ebx
    jmp 6b
7:  lea .Lw_reset_begin(%rip),%rdi
    lea .Lw_reset_end(%rip),%rcx
    sub %rdi,%rcx
    xor %eax,%eax
    rep stosb
    lea .Lw_input_reset_begin(%rip),%rdi
    lea .Lw_input_reset_end(%rip),%rcx
    sub %rdi,%rcx
    rep stosb
    call frontend_input_reset
    movl $0,frontend_selection_valid(%rip)
    movl $0,wayland_input_len(%rip)
    movl $0,wayland_pending(%rip)
    movl $0,wayland_scroll_delta(%rip)
    movl $0,wayland_tick_ms(%rip)
    movl $1,wayland_wanted_events(%rip)
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lw_default_display: .asciz "wayland-0"
.Lw_default_title: .asciz "ztty"
.Lw_appid: .asciz "org.project-z.ztty"
.Lw_shm_name: .asciz "ztty-frame"
.Lw_if_compositor: .asciz "wl_compositor"
.Lw_if_shm: .asciz "wl_shm"
.Lw_if_seat: .asciz "wl_seat"
.Lw_if_wmbase: .asciz "xdg_wm_base"
.Lw_if_data: .asciz "wl_data_device_manager"
.Lw_if_primary: .asciz "zwp_primary_selection_device_manager_v1"
.Lw_if_text: .asciz "zwp_text_input_manager_v3"
.Lw_if_blur: .asciz "org_kde_kwin_blur_manager"
.Lw_if_viewporter: .asciz "wp_viewporter"
.Lw_if_fractional: .asciz "wp_fractional_scale_manager_v1"
.balign 8
.Lw_interfaces:
    .quad .Lw_if_compositor
    .long WT_COMPOSITOR,4
    .quad .Lw_compositor
    .quad .Lw_if_shm
    .long WT_SHM,1
    .quad .Lw_shm
    .quad .Lw_if_seat
    .long WT_SEAT,5
    .quad .Lw_seat
    .quad .Lw_if_wmbase
    .long WT_WMBASE,1
    .quad .Lw_wmbase
    .quad .Lw_if_data
    .long WT_DATA_MANAGER,3
    .quad .Lw_data_manager
    .quad .Lw_if_primary
    .long WT_PRIMARY_MANAGER,1
    .quad .Lw_primary_manager
    .quad .Lw_if_text
    .long WT_TEXT_MANAGER,1
    .quad .Lw_text_manager
    .quad .Lw_if_blur
    .long WT_BLUR_MANAGER,1
    .quad .Lw_blur_manager
    .quad .Lw_if_viewporter
    .long WT_VIEWPORTER,1
    .quad .Lw_viewporter
    .quad .Lw_if_fractional
    .long WT_FRACTIONAL_MANAGER,1
    .quad .Lw_fractional_manager
    .quad 0
.section .data
.balign 8
.globl wayland_backend,wayland_fd,wayland_cols,wayland_rows,wayland_input_len
.globl wayland_pending,wayland_input_budget,wayland_paste_pending
.globl wayland_clipboard_status,wayland_transfer_pending,wayland_last_error
.globl wayland_scroll_delta,wayland_font_name,wayland_input_ptr,wayland_input
.globl wayland_wanted_events,wayland_tick_ms,wayland_inherited_fd
wayland_fd: .long -1
wayland_cols: .long 80
wayland_rows: .long 24
wayland_input_len: .long 0
wayland_pending: .long 0
wayland_input_budget: .long 4096
wayland_paste_pending: .long 0
wayland_clipboard_status: .long 0
wayland_transfer_pending: .long 0
wayland_last_error: .long 0
wayland_scroll_delta: .long 0
    .long 0
wayland_font_name: .quad 0
wayland_input_ptr: .quad wayland_input
wayland_wanted_events: .long 1
wayland_tick_ms: .long 0
.globl wayland_window_id
wayland_window_id: .quad 0
wayland_backend:
    .quad wayland_open,wayland_handle,wayland_render,wayland_close,wayland_fd
    .quad wayland_clipboard_get,wayland_clipboard_set,wayland_clipboard_cancel
    .quad wayland_request_size,wayland_activate
wayland_inherited_fd: .long -1
.section .bss
.balign 16
wayland_input: .skip 4096
.Lw_reset_begin:
.Lw_last_buffer: .skip 8
.globl wayland_scale120,wayland_buffer_width,wayland_buffer_height
wayland_scale120: .skip 4
wayland_buffer_width: .skip 4
wayland_buffer_height: .skip 4
.Lw_viewporter: .skip 4
.Lw_viewport: .skip 4
.Lw_fractional_manager: .skip 4
.Lw_fractional_scale: .skip 4
.Lw_generation: .skip 4
.Lw_types: .skip WL_OBJECTS*2
.Lw_compositor: .skip 4
.Lw_registry: .skip 4
.Lw_shm: .skip 4
.Lw_seat: .skip 4
.Lw_wmbase: .skip 4
.Lw_surface: .skip 4
.Lw_xdgsurface: .skip 4
.Lw_toplevel: .skip 4
.Lw_keyboard: .skip 4
.Lw_pointer: .skip 4
.Lw_data_manager: .skip 4
.Lw_primary_manager: .skip 4
.Lw_text_manager: .skip 4
.Lw_blur_manager: .skip 4
.Lw_blur: .skip 4
.Lw_cursor_surface: .skip 4
.Lw_cursor_committed: .skip 4
.balign 8
.Lw_cursor_buffer: .skip 64
.Lw_title_last: .skip 256
.Lw_width: .skip 4
.Lw_height: .skip 4
.Lw_requested_width: .skip 4
.Lw_requested_height: .skip 4
.Lw_pending_width: .skip 4
.Lw_pending_height: .skip 4
.Lw_configured: .skip 4
.Lw_sync_id: .skip 4
.Lw_frame_pending: .skip 4
.Lw_needs_render: .skip 4
.Lw_flags: .skip 4
.Lw_mapped_bytes: .skip 4
.Lw_out_len: .skip 4
.Lw_out_pos: .skip 4
.Lw_out_fd_count: .skip 4
.Lw_out_fd_pos: .skip 4
.Lw_in_len: .skip 4
.Lw_fd_count: .skip 4
.Lw_fd_overflow: .skip 4
.Lw_repeat_key: .skip 4
.balign 8
.Lw_buffers: .skip 16*64
.Lw_paint_surface: .skip 40
.Lw_reset_end:
.Lw_out_fds: .skip 64*8
.Lw_fds: .skip 64*4
.Lw_sockaddr: .skip 112
.Lw_timespec: .skip 16
.Lw_poll: .skip 8
.Lw_iov: .skip 16
.Lw_msg: .skip 56
.Lw_control: .skip 4096
.Lw_request: .skip 8192
.Lw_out: .skip WL_OUT_CAP
.Lw_in: .skip WL_IN_CAP
.include "wayland_input.inc"
.include "wayland_services.inc"
.section .note.GNU-stack,"",@progbits

.include "wayland_clipboard_api.inc"

.section .text
.Lw_appearance_tick:
    call .Lw_title_tick
    call .Lw_blur_tick
    cmpl $0,.Lw_configured(%rip)
    je 1f
    mov frontend_generation(%rip),%eax
    cmp .Lw_generation(%rip),%eax
    je 1f
    mov %eax,.Lw_generation(%rip)
    call .Lw_resize_grid
1:  call frontend_tick
    test %eax,%eax
    jz 2f
    orl $WL_REDRAW,.Lw_flags(%rip)
2:  mov frontend_tick_ms(%rip),%eax
    test %eax,%eax
    jz 9f
    cmpl $0,wayland_tick_ms(%rip)
    je 3f
    cmp wayland_tick_ms(%rip),%eax
    jae 9f
3:  mov %eax,wayland_tick_ms(%rip)
9:  ret

.section .text
.globl wayland_request_size,wayland_activate
# A floating xdg-toplevel may choose its client size. A later compositor
# configure remains authoritative (e.g. tiled/fullscreen dimensions).
wayland_request_size:
    cmpl $0,wayland_fd(%rip)
    jl 8f
    test %edi,%edi
    jle 7f
    test %esi,%esi
    jle 7f
    cmp $8192,%edi
    ja 7f
    cmp $8192,%esi
    ja 7f
    mov %edi,%eax
    imul %esi,%eax
    cmp $16777216,%eax
    ja 7f
    mov %edi,.Lw_requested_width(%rip)
    mov %esi,.Lw_requested_height(%rip)
    movl $1,wayland_pending(%rip)
    xor %eax,%eax
    ret
7:  mov $-22,%rax
    ret
8:  mov $-107,%rax
    ret
wayland_activate:
    # Activation requires a token minted for the initiating surface/serial.
    # The workspace IPC does not carry that token; never invent focus success.
    mov $-95,%rax
    ret

.include "wayland_appearance.inc"
.globl wayland_surface_width,wayland_surface_height
.set wayland_surface_width,.Lw_width
.set wayland_surface_height,.Lw_height

.include "wayland_scale.inc"
