.include "theme.inc"
# Native Linux x86-64 X11 protocol frontend. No Xlib, libc or font library.
# X11 resources (including the core font) live in the display server.
# Wire layouts follow the X Consortium X11 protocol specification.
.include "x11.inc"
.equ X11_OUT_CAP, 1048576

.section .text
.globl x11_open, x11_close, x11_render, x11_handle
.extern term_cols, term_rows, term_cursor_x, term_cursor_y, term_dirty
.extern term_cursor_visible, term_modes, term_title, term_view_row, term_view_offset
.extern term_cell_utf8, term_view_row_wrapped

# Bounded C-string length: rdi -> rax; -EINVAL for >4095 bytes.
.Lstrlen:
    xor %eax,%eax
1:  cmpb $0,(%rdi,%rax)
    je 2f
    inc %eax
    cmp $4096,%eax
    jb 1b
    mov $-22,%rax
2:  ret

# Wait for readiness. edi=poll events, returns 0 or a negative errno.
.Lwait:
    mov x11_fd(%rip),%eax
    mov %eax,.Lpollfd(%rip)
    mov %di,.Lpollfd+4(%rip)
    movw $0,.Lpollfd+6(%rip)
1:  mov $7,%eax
    lea .Lpollfd(%rip),%rdi
    mov $1,%esi
    mov $5000,%edx
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    js 3f
    jz 2f
    testw $0x38,.Lpollfd+6(%rip)
    jnz 4f
    xor %eax,%eax
3:  ret
2:  mov $-110,%rax
    ret
4:  mov $-32,%rax
    ret

# Complete a bounded buffer write; MSG_NOSIGNAL avoids process-global changes.
.Lwrite_all:
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
1:  test %r13,%r13
    jz 4f
    mov $44,%eax
    mov x11_fd(%rip),%edi
    mov %r12,%rsi
    mov %r13,%rdx
    mov $0x4040,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    jne 5f
    mov $4,%edi
    call .Lwait
    test %rax,%rax
    js 5f
    jmp 1b
2:  add %rax,%r12
    sub %rax,%r13
    jmp 1b
4:  xor %eax,%eax
5:  pop %r13
    pop %r12
    ret

# Before mapping, synchronous query setup uses the bounded wait helper. After
# mapping, all writes are nonblocking and POLLOUT drives queued progress.
.Lflush:
    cmpl $0,.Llive(%rip)
    jne .Lflush_async
    push %r12
    mov .Lout_used(%rip),%r12d
    test %r12d,%r12d
    jz 1f
    lea .Lout(%rip),%rdi
    mov %r12d,%esi
    call .Lwrite_all
    test %rax,%rax
    js 2f
    movl $0,.Lout_used(%rip)
1:  xor %eax,%eax
2:  pop %r12
    ret
.Lflush_async:
1:  mov .Lout_used(%rip),%edx
    sub .Lout_pos(%rip),%edx
    jz 3f
    mov $44,%eax
    mov x11_fd(%rip),%edi
    lea .Lout(%rip),%rsi
    mov .Lout_pos(%rip),%ecx
    add %rcx,%rsi
    mov $0x4040,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    jne 4f
    orl $4,x11_wanted_events(%rip)
    xor %eax,%eax
    ret
2:  add %eax,.Lout_pos(%rip)
    jmp 1b
3:  movl $0,.Lout_used(%rip)
    movl $0,.Lout_pos(%rip)
    andl $-5,x11_wanted_events(%rip)
    xor %eax,%eax
4:  ret

# Append one complete bounded X request. Setup and asynchronous runtime share
# the same sequence accounting; partial writes never duplicate a request.
.Lemit:
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    # This is the only control-queue writer. Revoke the temporary shape loan
    # before append/compaction; no later consumer may retain a queue pointer.
    call .Limage_rows_prefetch_cancel
    mov %r12,%rdi
    mov %r13,%rsi
    cmp $65536,%esi
    ja 8f
    mov .Lout_used(%rip),%eax
    add %esi,%eax
    cmp $X11_OUT_CAP,%eax
    jbe 1f
    call .Lflush
    test %rax,%rax
    js 9f
    mov .Lout_pos(%rip),%eax
    test %eax,%eax
    jz 2f
    lea .Lout(%rip),%rdi
    lea (%rdi,%rax),%rsi
    mov .Lout_used(%rip),%ecx
    sub %eax,%ecx
    mov %ecx,.Lout_used(%rip)
    rep movsb
    movl $0,.Lout_pos(%rip)
2:  mov .Lout_used(%rip),%eax
    add %r13d,%eax
    cmp $X11_OUT_CAP,%eax
    ja 7f
1:  lea .Lout(%rip),%rdi
    mov .Lout_used(%rip),%eax
    add %rax,%rdi
    mov %r12,%rsi
    mov %r13,%rcx
    rep movsb
    add %r13d,.Lout_used(%rip)
    incw .Lsequence(%rip)
    cmpl $0,.Llive(%rip)
    je 3f
    orl $4,x11_wanted_events(%rip)
3:  xor %eax,%eax
    jmp 9f
7:  mov $-11,%rax
    jmp 9f
8:  mov $-7,%rax
9:  pop %r13
    pop %r12
    ret

# Read exactly rsi bytes into rdi during setup and synchronous queries.
.Lread_exact:
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
1:  test %r13,%r13
    jz 4f
    mov $45,%eax
    mov x11_fd(%rip),%edi
    mov %r12,%rsi
    mov %r13,%rdx
    mov $0x40,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 2f
    jz 6f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    jne 5f
    mov $1,%edi
    call .Lwait
    test %rax,%rax
    js 5f
    jmp 1b
2:  add %rax,%r12
    sub %rax,%r13
    jmp 1b
4:  xor %eax,%eax
5:  pop %r13
    pop %r12
    ret
6:  mov $-32,%rax
    jmp 5b

# Returns the next reply in replybuf, skipping initial non-reply core events.
# All use is before MapWindow, so input/expose events cannot be discarded here.
.Lreply:
    push %r12
    mov $64,%r12d
    call .Lflush
    test %rax,%rax
    js 5f
1:  lea .Lreplybuf(%rip),%rdi
    mov $32,%esi
    call .Lread_exact
    test %rax,%rax
    js 5f
    movzbl .Lreplybuf(%rip),%eax
    test %eax,%eax
    jz 4f
    cmp $1,%eax
    je 2f
    dec %r12d
    jnz 1b
    jmp 6f
2:  mov .Lreplybuf+4(%rip),%eax
    cmp $65528,%eax
    ja 6f
    shl $2,%eax
    mov %eax,%esi
    lea .Lreplybuf+32(%rip),%rdi
    call .Lread_exact
    jmp 5f
4:  movzbl .Lreplybuf+1(%rip),%eax
    mov %eax,x11_last_error(%rip)
6:  mov $-71,%rax
5:  pop %r12
    ret

# Read one big-endian length-prefixed authority field. rbx cursor, r12 end.
# Returns ptr in rax and byte count in ecx; null on malformed data.
.Lauth_field:
    lea 2(%rbx),%rax
    cmp %r12,%rax
    ja 2f
    movzwl (%rbx),%ecx
    rol $8,%cx
    lea (%rax,%rcx),%rdx
    cmp %r12,%rdx
    ja 2f
    mov %rdx,%rbx
    ret
2:  xor %eax,%eax
    ret

# Optional Xauthority input. Accept only local or wildcard cookies for this display.
.Lauthority:
    push %rbx
    push %r12
    push %r13
    push %r14
    movl $0,.Lcookie_len(%rip)
    test %rdi,%rdi
    jz 9f
    cmpb $0,(%rdi)
    je 9f
    xor %esi,%esi
    xor %edx,%edx
    mov $2,%eax
    syscall
    test %rax,%rax
    js 9f
    mov %eax,%r14d
    mov %eax,%edi
    lea .Lauthbuf(%rip),%rsi
    mov $65536,%edx
    xor %eax,%eax
    syscall
    mov %rax,%r13
    mov %r14d,%edi
    mov $3,%eax
    syscall
    test %r13,%r13
    jle 9f
    lea .Lauthbuf(%rip),%rbx
    lea (%rbx,%r13),%r12
    lea .Luname(%rip),%rdi
    mov $63,%eax
    syscall
1:  lea 2(%rbx),%rax
    cmp %r12,%rax
    ja 9f
    movzwl (%rbx),%r13d
    rol $8,%r13w
    add $2,%rbx
    call .Lauth_field
    test %rax,%rax
    jz 9f
    mov %rax,.Lauth_addr(%rip)
    mov %ecx,.Lauth_addr_len(%rip)
    call .Lauth_field
    test %rax,%rax
    jz 9f
    mov %rax,.Lauth_num(%rip)
    mov %ecx,.Lauth_num_len(%rip)
    call .Lauth_field
    test %rax,%rax
    jz 9f
    mov %rax,.Lauth_name(%rip)
    mov %ecx,.Lauth_name_len(%rip)
    call .Lauth_field
    test %rax,%rax
    jz 9f
    mov %rax,.Lauth_data(%rip)
    mov %ecx,.Lauth_data_len(%rip)
    cmp $65535,%r13d
    je 3f
    cmp $256,%r13d
    je 21f
    test %r13d,%r13d
    jnz 1b
    cmpl $1,.Ltcp_transport(%rip)
    jne 1b
    cmpl $4,.Lauth_addr_len(%rip)
    jne 1b
    mov .Lauth_addr(%rip),%rax
    cmpl $0x0100007f,(%rax)
    jne 1b
    jmp 3f
21: mov .Lauth_addr_len(%rip),%ecx
    cmp $64,%ecx
    ja 1b
    mov .Lauth_addr(%rip),%rsi
    lea .Luname+65(%rip),%rdi
    repe cmpsb
    jne 1b
    cmpb $0,(%rdi)
    jne 1b
3:  mov .Lauth_num_len(%rip),%ecx
    test %ecx,%ecx
    jz 1b
    cmp $5,%ecx
    ja 1b
    mov .Lauth_num(%rip),%rsi
    xor %edx,%edx
4:  movzbl (%rsi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 1b
    imul $10,%edx,%edx
    add %eax,%edx
    inc %rsi
    dec %ecx
    jnz 4b
    cmp .Ldisplay_num(%rip),%edx
    jne 1b
    cmpl $18,.Lauth_name_len(%rip)
    jne 1b
    cmpl $16,.Lauth_data_len(%rip)
    jne 1b
    mov .Lauth_name(%rip),%rsi
    lea .Lcookie_name(%rip),%rdi
    mov $18,%ecx
    repe cmpsb
    jne 1b
    mov .Lauth_data(%rip),%rsi
    lea .Lcookie(%rip),%rdi
    mov $16,%ecx
    rep movsb
    movl $16,.Lcookie_len(%rip)
9:  xor %eax,%eax
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Display parser: only :N[.screen], unix:N[.screen] and unix/:N[.screen].
.Ldisplay:
    test %rdi,%rdi
    jnz 1f
    lea .Ldisplay_default(%rip),%rdi
1:  movl $0,.Ltcp_transport(%rip)
    cmpb $58,(%rdi)
    je 3f
    mov %rdi,%r9
    lea .Ldisplay_localhost(%rip),%rsi
    mov $10,%ecx
    repe cmpsb
    je 11f
    mov %r9,%rdi
    lea .Ldisplay_loopback(%rip),%rsi
    mov $10,%ecx
    repe cmpsb
    je 11f
    mov %r9,%rdi
    jmp 12f
11: movl $1,.Ltcp_transport(%rip)
    dec %rdi
    jmp 3f
12: cmpl $0x78696e75,(%rdi)
    jne 8f
    add $4,%rdi
    cmpb $47,(%rdi)
    jne 2f
    inc %rdi
2:  cmpb $58,(%rdi)
    jne 8f
3:  inc %rdi
    mov %rdi,%r8
    xor %edx,%edx
    xor %ecx,%ecx
4:  movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 5f
    imul $10,%edx,%edx
    add %eax,%edx
    cmp $65535,%edx
    ja 8f
    inc %ecx
    inc %rdi
    jmp 4b
5:  test %ecx,%ecx
    jz 8f
    cmp $5,%ecx
    ja 8f
    cmpl $0,.Ltcp_transport(%rip)
    je 51f
    cmp $59535,%edx
    ja 8f
51: mov %edx,.Ldisplay_num(%rip)
    mov %ecx,.Ldisplay_digits_len(%rip)
    mov %rdi,%r9
    lea .Ldisplay_digits(%rip),%rdi
    mov %r8,%rsi
    rep movsb
    movb $0,(%rdi)
    mov %r9,%rdi
    xor %edx,%edx
    cmpb $46,(%rdi)
    jne 7f
    inc %rdi
    xor %ecx,%ecx
6:  movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 61f
    imul $10,%edx,%edx
    add %eax,%edx
    cmp $255,%edx
    ja 8f
    inc %rdi
    inc %ecx
    jmp 6b
61: test %ecx,%ecx
    jz 8f
7:  cmpb $0,(%rdi)
    jne 8f
    mov %edx,.Lscreen_num(%rip)
    xor %eax,%eax
    ret
8:  mov $-22,%rax
    ret

# Skip the screen at rbx; r12 is buffer end. Returns next screen or NULL.
.Lskip_screen:
    lea 40(%rbx),%rax
    cmp %r12,%rax
    ja 4f
    movzbl 39(%rbx),%r8d
    mov %rax,%rbx
1:  test %r8d,%r8d
    jz 3f
    lea 8(%rbx),%rax
    cmp %r12,%rax
    ja 4f
    movzwl 2(%rbx),%edx
    imul $24,%rdx,%rdx
    add %rdx,%rax
    cmp %r12,%rax
    ja 4f
    mov %rax,%rbx
    dec %r8d
    jmp 1b
3:  mov %rbx,%rax
    ret
4:  xor %eax,%eax
    ret

# Parse setup body; standard 24/32-bit TrueColor is deliberately explicit.
.Lsetup_parse:
    push %rbx
    push %r12
    push %r13
    lea .Lreplybuf(%rip),%rbx
    mov .Lsetup_size(%rip),%eax
    lea (%rbx,%rax),%r12
    cmp $32,%eax
    jb 8f
    mov 4(%rbx),%eax
    mov %eax,.Lrid_base(%rip)
    mov 8(%rbx),%eax
    mov %eax,.Lrid_mask(%rip)
    and $7,%eax
    cmp $7,%eax
    jne 8f
    movzwl 18(%rbx),%eax
    shl $2,%eax
    cmp $4096,%eax
    jb 8f
    cmp $65536,%eax
    jbe 101f
    mov $65536,%eax
101: mov %eax,.Limage_limit(%rip)
    movl $0,.Limage_format_ok(%rip)
    movzbl 22(%rbx),%eax
    mov %eax,.Limage_byte_order(%rip)
    movzwl 16(%rbx),%eax
    add $3,%eax
    and $-4,%eax
    lea 32(%rbx,%rax),%rax
    mov %rax,.Limage_formats(%rip)
    movzbl 21(%rbx),%eax
    mov %eax,.Limage_formats_count(%rip)
    movzbl 26(%rbx),%eax
    mov %eax,.Lkey_min(%rip)
    movzbl 27(%rbx),%edx
    sub %eax,%edx
    inc %edx
    cmp $248,%edx
    ja 8f
    mov %edx,.Lkey_count(%rip)
    movzbl 20(%rbx),%eax
    mov .Lscreen_num(%rip),%r13d
    cmp %eax,%r13d
    jae 8f
    movzwl 16(%rbx),%eax
    add $3,%eax
    and $-4,%eax
    movzbl 21(%rbx),%edx
    lea 32(%rax,%rdx,8),%rax
    add %rax,%rbx
    cmp %r12,%rbx
    ja 8f
1:  test %r13d,%r13d
    jz 2f
    call .Lskip_screen
    test %rax,%rax
    jz 8f
    mov %rax,%rbx
    dec %r13d
    jmp 1b
2:  lea 40(%rbx),%rax
    cmp %r12,%rax
    ja 8f
    mov (%rbx),%eax
    mov %eax,.Lroot(%rip)
    mov 32(%rbx),%eax
    mov %eax,.Lvisual(%rip)
    movzbl 38(%rbx),%eax
    mov %eax,.Ldepth(%rip)
    cmp $24,%eax
    je 3f
    cmp $32,%eax
    jne 8f
3:  cmpl $0,.Limage_byte_order(%rip)
    jne 32f
    mov .Limage_formats(%rip),%rdi
    mov .Limage_formats_count(%rip),%ecx
31: test %ecx,%ecx
    jz 32f
    movzbl (%rdi),%eax
    cmp .Ldepth(%rip),%eax
    jne 311f
    cmpb $32,1(%rdi)
    jne 311f
    cmpb $32,2(%rdi)
    jne 311f
    movl $1,.Limage_format_ok(%rip)
311: add $8,%rdi
    dec %ecx
    jmp 31b
32: movl $0,.Largb_visual(%rip)
    movl $0,.Lroot_visual_valid(%rip)
    movzbl 39(%rbx),%r13d
    add $40,%rbx
4:  test %r13d,%r13d
    jz .Lsetup_visuals_done
    lea 8(%rbx),%rax
    cmp %r12,%rax
    ja 8f
    movzbl (%rbx),%r10d
    movzwl 2(%rbx),%r8d
    add $8,%rbx
5:  test %r8d,%r8d
    jz 7f
    lea 24(%rbx),%rax
    cmp %r12,%rax
    ja 8f
    cmpb $4,4(%rbx)
    jne 6f
    cmpl $0x00ff0000,8(%rbx)
    jne 6f
    cmpl $0x0000ff00,12(%rbx)
    jne 6f
    cmpl $0x000000ff,16(%rbx)
    jne 6f
    mov (%rbx),%eax
    cmp .Lvisual(%rip),%eax
    jne 51f
    movl $1,.Lroot_visual_valid(%rip)
51: cmp $32,%r10d
    jne 6f
    mov %eax,.Largb_visual(%rip)
6:  add $24,%rbx
    dec %r8d
    jmp 5b
7:  dec %r13d
    jmp 4b
.Lsetup_visuals_done:
    cmpl $0,.Lroot_visual_valid(%rip)
    je 8f
    mov .Lrid_base(%rip),%eax
    or $1,%eax
    mov %eax,.Lwindow(%rip)
    mov %eax,x11_window_id(%rip)
    mov .Lrid_base(%rip),%eax
    or $2,%eax
    mov %eax,.Lfont(%rip)
    mov .Lrid_base(%rip),%eax
    or $3,%eax
    mov %eax,.Lgc(%rip)
    mov .Lrid_base(%rip),%eax
    or $4,%eax
    mov %eax,.Lpixmap(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-95,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Intern an atom: rdi=name, returns atom or a negative errno.
.Latom:
    push %r12
    mov %rdi,%r12
    call .Lstrlen
    test %rax,%rax
    js 3f
    cmp $255,%eax
    ja 4f
    mov %eax,%edx
    add $11,%eax
    and $-4,%eax
    mov %eax,.Lrequest_size(%rip)
    lea .Lrequest(%rip),%rdi
    mov %eax,%ecx
    xor %eax,%eax
    rep stosb
    movb $16,.Lrequest(%rip)
    mov .Lrequest_size(%rip),%eax
    shr $2,%eax
    mov %ax,.Lrequest+2(%rip)
    mov %dx,.Lrequest+4(%rip)
    lea .Lrequest+8(%rip),%rdi
    mov %r12,%rsi
    mov %edx,%ecx
    rep movsb
    lea .Lrequest(%rip),%rdi
    mov .Lrequest_size(%rip),%esi
    call .Lemit
    test %rax,%rax
    js 3f
    call .Lreply
    test %rax,%rax
    js 3f
    mov .Lreplybuf+8(%rip),%eax
3:  pop %r12
    ret
4:  mov $-22,%rax
    jmp 3b

# Property replacement: edi=property, esi=type, edx=format(8/32),
# ecx=item count, r8=data. Supported data size <=1024 bytes.
.Lproperty:
    push %r12
    push %r13
    mov %r8,%r12
    mov %ecx,%r13d
    movl $0,.Lrequest(%rip)
    movb $18,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov %edi,.Lrequest+8(%rip)
    mov %esi,.Lrequest+12(%rip)
    mov %dl,.Lrequest+16(%rip)
    movl $0,.Lrequest+17(%rip)
    mov %ecx,.Lrequest+20(%rip)
    shr $3,%edx
    imul %ecx,%edx
    cmp $1024,%edx
    ja 2f
    mov %edx,%ecx
    lea .Lrequest+24(%rip),%rdi
    mov %r12,%rsi
    rep movsb
    lea 27(%rdx),%eax
    and $-4,%eax
    mov %eax,%r13d
    movl $0,(%rdi)
    shr $2,%eax
    mov %ax,.Lrequest+2(%rip)
    lea .Lrequest(%rip),%rdi
    mov %r13d,%esi
    call .Lemit
    jmp 3f
2:  mov $-22,%rax
3:  pop %r13
    pop %r12
    ret

# Open a core fixed font by name and query 'M' for cell metrics.
.Lopen_font:
    push %r12
    mov %rdi,%r12
    call .Lstrlen
    test %rax,%rax
    js 4f
    cmp $255,%eax
    ja 5f
    mov %eax,%edx
    add $15,%eax
    and $-4,%eax
    mov %eax,.Lrequest_size(%rip)
    lea .Lrequest(%rip),%rdi
    mov %eax,%ecx
    xor %eax,%eax
    rep stosb
    movb $45,.Lrequest(%rip)
    mov .Lrequest_size(%rip),%eax
    shr $2,%eax
    mov %ax,.Lrequest+2(%rip)
    mov .Lfont(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov %dx,.Lrequest+8(%rip)
    mov %r12,%rsi
    lea .Lrequest+12(%rip),%rdi
    mov %edx,%ecx
    rep movsb
    lea .Lrequest(%rip),%rdi
    mov .Lrequest_size(%rip),%esi
    call .Lemit
    test %rax,%rax
    js 4f
    # A roundtrip distinguishes a failed OpenFont before referring to its id.
    movl $0x0001002b,.Lrequest(%rip)
    lea .Lrequest(%rip),%rdi
    mov $4,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    jns 1f
    # Consume the GetInputFocus reply queued after an OpenFont error.
    push %rax
    call .Lreply
    pop %rax
    jmp 4f
1:  movl $0x00030130,.Lrequest(%rip)
    mov .Lfont(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    movl $0x00004d00,.Lrequest+8(%rip)
    lea .Lrequest(%rip),%rdi
    mov $12,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 4f
    movswl .Lreplybuf+8(%rip),%eax
    movswl .Lreplybuf+10(%rip),%edx
    cmp $1,%eax
    jl 5f
    add %eax,%edx
    cmp $4,%edx
    jl 5f
    cmp $64,%edx
    jg 5f
    mov %eax,.Lfont_ascent(%rip)
    mov %edx,.Lcell_h(%rip)
    mov .Lreplybuf+16(%rip),%eax
    cmp $1,%eax
    jl 5f
    cmp $32,%eax
    jg 5f
    mov %eax,.Lcell_w(%rip)
    xor %eax,%eax
4:  pop %r12
    ret
5:  mov $-95,%rax
    jmp 4b

# An optional CJK bitmap font uses the same server-side text path.
.Lfallback_font:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov .Lfont(%rip),%ebx
    mov .Lcell_w(%rip),%r12d
    mov .Lcell_h(%rip),%r13d
    mov .Lfont_ascent(%rip),%r14d
    mov .Lrid_base(%rip),%eax
    or $5,%eax
    mov %eax,.Lfont(%rip)
    lea .Lfont_cjk13(%rip),%rdi
    cmp $18,%r13d
    jb 1f
    lea .Lfont_cjk18(%rip),%rdi
1:  call .Lopen_font
    test %rax,%rax
    js 2f
    mov .Lfont(%rip),%eax
    mov %eax,.Lcjk_font(%rip)
2:  mov %ebx,.Lfont(%rip)
    mov %r12d,.Lcell_w(%rip)
    mov %r13d,.Lcell_h(%rip)
    mov %r14d,.Lfont_ascent(%rip)
    movl $0,x11_last_error(%rip)
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lkeyboard:
    push %rbx
    push %r12
    push %r13
    movl $0x00020065,.Lrequest(%rip)
    mov .Lkey_min(%rip),%eax
    mov %al,.Lrequest+4(%rip)
    mov .Lkey_count(%rip),%eax
    mov %al,.Lrequest+5(%rip)
    movw $0,.Lrequest+6(%rip)
    lea .Lrequest(%rip),%rdi
    mov $8,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 8f
    movzbl .Lreplybuf+1(%rip),%r12d
    test %r12d,%r12d
    jz 7f
    mov .Lkey_count(%rip),%eax
    imul %r12d,%eax
    cmp .Lreplybuf+4(%rip),%eax
    ja 7f
    lea .Lreplybuf+32(%rip),%rsi
    lea .Lkeymap(%rip),%rdi
    mov .Lkey_min(%rip),%eax
    shl $5,%eax
    add %rax,%rdi
    mov .Lkey_count(%rip),%r13d
1:  mov %r12d,%ecx
    cmp $8,%ecx
    jbe 2f
    mov $8,%ecx
2:  mov %rdi,%rbx
    mov %rsi,%rdx
    rep movsl
    lea 32(%rbx),%rdi
    lea (%rdx,%r12,4),%rsi
    dec %r13d
    jnz 1b
    # Resolve NumLock and Mode_switch modifier bits from the server map.
    movl $0x00010077,.Lrequest(%rip)
    lea .Lrequest(%rip),%rdi
    mov $4,%esi
    call .Lemit
    call .Lreply
    test %rax,%rax
    js 8f
    movzbl .Lreplybuf+1(%rip),%r12d
    mov %r12d,%eax
    shl $1,%eax
    cmp .Lreplybuf+4(%rip),%eax
    ja 7f
    lea .Lreplybuf+32(%rip),%rsi
    xor %r13d,%r13d
3:  mov %r12d,%ebx
4:  test %ebx,%ebx
    jz 6f
    movzbl (%rsi),%eax
    inc %rsi
    shl $5,%eax
    lea .Lkeymap(%rip),%rdi
    mov (%rdi,%rax),%edx
    mov $1,%eax
    mov %r13d,%ecx
    shl %cl,%eax
    cmp $0xff7f,%edx
    jne 5f
    or %eax,.Lnumlock_mask(%rip)
5:  cmp $0xff7e,%edx
    je 51f
    cmp $0xfe03,%edx
    jne 52f
51: or %eax,.Lgroup_mask(%rip)
52: dec %ebx
    jmp 4b
6:  inc %r13d
    cmp $8,%r13d
    jb 3b
    xor %eax,%eax
    jmp 8f
7:  mov $-71,%rax
8:  pop %r13
    pop %r12
    pop %rbx
    ret

# Release only whole private pages owned by the expired setup reply buffer.
# The leading page may contain live .Lin bytes; the trailing page contains
# other state. Neither boundary is advised. Failure is only a missed saving.
.Lsetup_discard_reply:
    lea .Lreplybuf+4095(%rip),%rdi
    and $-4096,%rdi
    lea .Lreplybuf+262144(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx # MADV_DONTNEED
    mov $28,%eax
    syscall
1:  xor %eax,%eax
    ret


# The idle timer is the only caller. A wire transaction, a partially consumed
# input, or already requested repaint keeps all working pages until later.
.Lidle_trim_scratch:
    call .Limage_rows_prefetch_cancel
    cmpl $0,.Llive(%rip)
    je .Lidle_trim_done
    cmpl $0,.Limage_state(%rip)
    jne .Lidle_trim_done
    cmpl $0,.Limage_again(%rip)
    jne .Lidle_trim_done
    cmpl $0,.Lout_used(%rip)
    jne .Lidle_trim_done
    cmpl $0,.Lin_used(%rip)
    jne .Lidle_trim_done
    cmpl $0,.Lforce_redraw(%rip)
    jne .Lidle_trim_done
    testl $X11_REDRAW,.Levent_flags(%rip)
    jnz .Lidle_trim_done
    # Private event chains enter with either stack alignment. Normalize only
    # this new public-call boundary and restore the caller's exact stack.
    push %rbp
    mov %rsp,%rbp
    and $-16,%rsp
    call frontend_trim_scratch
    mov %rbp,%rsp
    pop %rbp
    # Authentication/setup bytes have expired. Empty input/output queues own
    # no bytes; include their shared internal edge pages in the same interval.
    # Request headers/iovecs and all control/clipboard/XIM state stay outside.
    lea .Lauthbuf+4095(%rip),%rdi
    and $-4096,%rdi
    lea .Lreplybuf+262144(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe .Lidle_trim_done
    mov $4,%edx
    mov $28,%eax
    syscall
.Lidle_trim_done:
    xor %eax,%eax
    ret

x11_open:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rsi,%r12
    mov %rdx,%r13
    movl $0,.Llive(%rip)
    movl $0,.Lout_pos(%rip)
    movl $1,x11_wanted_events(%rip)
    movl $12,.Lpadding(%rip)
    movl $24,.Lpadding_twice(%rip)
    movl $-1,x11_fd(%rip)
    movl $0,x11_last_error(%rip)
    movl $0,.Lout_used(%rip)
    movl $0,.Lin_used(%rip)
    movl $0,.Lpixmap_ready(%rip)
    movw $0,.Lsequence(%rip)
    call .Ldisplay
    test %rax,%rax
    js .Lopen_done
    mov %r12,%rdi
    call .Lauthority
    mov $41,%eax
    mov $1,%edi
    add .Ltcp_transport(%rip),%edi
    mov $0x80801,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lopen_done
    mov %eax,x11_fd(%rip)
    cmpl $0,.Ltcp_transport(%rip)
    je .Lconnect_unix
    movw $2,.Lsockaddr(%rip)
    mov .Ldisplay_num(%rip),%eax
    add $6000,%eax
    rol $8,%ax
    mov %ax,.Lsockaddr+2(%rip)
    movl $0x0100007f,.Lsockaddr+4(%rip)
    movq $0,.Lsockaddr+8(%rip)
    mov $42,%eax
    mov x11_fd(%rip),%edi
    lea .Lsockaddr(%rip),%rsi
    mov $16,%edx
    syscall
    test %rax,%rax
    jns .Lconnect_done
    cmp $-115,%rax
    jne .Lopen_fail
    mov $4,%edi
    call .Lwait
    test %rax,%rax
    js .Lopen_fail
    jmp .Lconnect_done
.Lconnect_unix:
    movw $1,.Lsockaddr(%rip)
    lea .Lsockaddr+2(%rip),%rdi
    lea .Lsocket_prefix(%rip),%rsi
    mov $16,%ecx
    rep movsb
    lea .Ldisplay_digits(%rip),%rsi
    mov .Ldisplay_digits_len(%rip),%ecx
    rep movsb
    movb $0,(%rdi)
    mov .Ldisplay_digits_len(%rip),%edx
    add $19,%edx
    mov $42,%eax
    mov x11_fd(%rip),%edi
    lea .Lsockaddr(%rip),%rsi
    syscall
    test %rax,%rax
    jns 1f
    # Linux also exposes X sockets in the abstract namespace.
    lea .Lsockaddr+2(%rip),%rsi
    lea .Lsockaddr+3(%rip),%rdi
    mov .Ldisplay_digits_len(%rip),%ecx
    add $16,%ecx
    add %rcx,%rsi
    add %rcx,%rdi
    dec %rsi
    dec %rdi
    std
    rep movsb
    cld
    movb $0,.Lsockaddr+2(%rip)
    mov .Ldisplay_digits_len(%rip),%edx
    add $19,%edx
    mov $42,%eax
    mov x11_fd(%rip),%edi
    lea .Lsockaddr(%rip),%rsi
    syscall
    test %rax,%rax
    js .Lopen_fail
1:
.Lconnect_done:
    lea .Lrequest(%rip),%rdi
    xor %eax,%eax
    mov $64,%ecx
    rep stosb
    movb $108,.Lrequest(%rip)
    movw $11,.Lrequest+2(%rip)
    mov $12,%ebx
    cmpl $0,.Lcookie_len(%rip)
    je 2f
    movw $18,.Lrequest+6(%rip)
    movw $16,.Lrequest+8(%rip)
    lea .Lcookie_name(%rip),%rsi
    lea .Lrequest+12(%rip),%rdi
    mov $18,%ecx
    rep movsb
    lea .Lcookie(%rip),%rsi
    lea .Lrequest+32(%rip),%rdi
    mov $16,%ecx
    rep movsb
    mov $48,%ebx
2:  lea .Lrequest(%rip),%rdi
    mov %ebx,%esi
    call .Lwrite_all
    test %rax,%rax
    js .Lopen_fail
    lea .Lrequest(%rip),%rdi
    mov $8,%esi
    call .Lread_exact
    test %rax,%rax
    js .Lopen_fail
    cmpb $1,.Lrequest(%rip)
    jne .Lopen_auth_fail
    cmpw $11,.Lrequest+2(%rip)
    jne .Lopen_proto_fail
    movzwl .Lrequest+6(%rip),%esi
    shl $2,%esi
    mov %esi,.Lsetup_size(%rip)
    lea .Lreplybuf(%rip),%rdi
    call .Lread_exact
    test %rax,%rax
    js .Lopen_fail
    call .Lsetup_parse
    test %rax,%rax
    js .Lopen_fail
    call .Lnative_init
    test %rax,%rax
    js .Lopen_core_font
    call .Lchoose_argb
    jmp .Lopen_fonts_ready
.Lopen_core_font:
    mov x11_font_name(%rip),%rdi
    test %rdi,%rdi
    jnz 3f
    lea .Lfont_unicode(%rip),%rdi
3:  call .Lopen_font
    test %rax,%rax
    jns 4f
    # An unavailable default font falls back to the server's fixed alias.
    cmpl $15,x11_last_error(%rip)
    jne .Lopen_fail
    lea .Lfont_fixed(%rip),%rdi
    call .Lopen_font
    test %rax,%rax
    js .Lopen_fail
    movl $0,x11_last_error(%rip)
4:  call .Lfallback_font
.Lopen_fonts_ready:
    # The core map is only read when XKB setup is unavailable. Avoid keeping
    # two keyboard maps and two extra query roundtrips on the XKB path.
    call .Lxkb_setup
    cmpl $0,.Lxkb_ready(%rip)
    jne .Lopen_keyboard_ready
    call .Lkeyboard
    test %rax,%rax
    js .Lopen_fail
.Lopen_keyboard_ready:
    mov term_cols(%rip),%eax
    mov %eax,x11_cols(%rip)
    imul .Lcell_w(%rip),%eax
    add .Lpadding_twice(%rip),%eax
    mov %eax,.Lwidth(%rip)
    mov term_rows(%rip),%eax
    mov %eax,x11_rows(%rip)
    imul .Lcell_h(%rip),%eax
    add .Lpadding_twice(%rip),%eax
    mov %eax,.Lheight(%rip)
    # A visual with an alpha channel needs its own matching colormap.
    movl $0x0004004e,.Lrequest(%rip)
    mov .Lrid_base(%rip),%eax
    or $6,%eax
    mov %eax,.Lcolormap(%rip)
    mov %eax,.Lrequest+4(%rip)
    mov .Lroot(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lvisual(%rip),%eax
    mov %eax,.Lrequest+12(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    call .Lemit
    test %rax,%rax
    js .Lopen_fail
    lea .Lrequest(%rip),%rdi
    xor %eax,%eax
    mov $48,%ecx
    rep stosb
    movl $0x000c0001,.Lrequest(%rip)
    mov .Ldepth(%rip),%eax
    mov %al,.Lrequest+1(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lroot(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lwidth(%rip),%eax
    mov %ax,.Lrequest+16(%rip)
    mov .Lheight(%rip),%eax
    mov %ax,.Lrequest+18(%rip)
    movw $1,.Lrequest+22(%rip)
    mov .Lvisual(%rip),%eax
    mov %eax,.Lrequest+24(%rip)
    movl $0x280a,.Lrequest+28(%rip)
    mov frontend_background(%rip),%eax
    or $0xff000000,%eax
    mov %eax,.Lrequest+32(%rip)
    movl $0,.Lrequest+36(%rip)
    movl $0x62804f,.Lrequest+40(%rip)
    mov .Lcolormap(%rip),%eax
    mov %eax,.Lrequest+44(%rip)
    lea .Lrequest(%rip),%rdi
    mov $48,%esi
    call .Lemit
    test %rax,%rax
    js .Lopen_fail
    movl $0x00080037,.Lrequest(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    movl $0x1400c,.Lrequest+12(%rip)
    movl $ZTTY_THEME_FG,.Lrequest+16(%rip)
    movl $ZTTY_THEME_BG,.Lrequest+20(%rip)
    mov .Lfont(%rip),%eax
    mov %eax,.Lrequest+24(%rip)
    movl $0,.Lrequest+28(%rip)
    mov $32,%esi
    cmpl $0,.Lnative_raster(%rip)
    je 41f
    movl $0x00070037,.Lrequest(%rip)
    movl $0x1000c,.Lrequest+12(%rip)
    movl $0,.Lrequest+24(%rip)
    mov $28,%esi
41: lea .Lrequest(%rip),%rdi
    call .Lemit
    lea .Latom_protocols_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_protocols(%rip)
    lea .Latom_delete_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_delete(%rip)
    lea .Latom_utf8_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_utf8(%rip)
    lea .Latom_netname_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_netname(%rip)
    lea .Latom_clipboard_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_clipboard(%rip)
    lea .Latom_targets_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_targets(%rip)
    lea .Latom_incr_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_incr(%rip)
    lea .Latom_paste_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js .Lopen_fail
    mov %eax,.Latom_paste(%rip)
    mov .Latom_protocols(%rip),%edi
    mov $4,%esi
    mov $32,%edx
    mov $1,%ecx
    lea .Latom_delete(%rip),%r8
    call .Lproperty
    mov $67,%edi
    mov $31,%esi
    mov $8,%edx
    mov $10,%ecx
    lea .Lclass_name(%rip),%r8
    call .Lproperty
    test %r13,%r13
    jnz 5f
    lea .Ltitle_default(%rip),%r13
5:  mov %r13,%rdi
    call .Lset_title
    test %rax,%rax
    js .Lopen_fail
    # ICCCM resize increments keep the grid aligned without owning WM policy.
    lea .Lhints(%rip),%rdi
    mov $18,%ecx
    xor %eax,%eax
    rep stosl
    movl $0x150,.Lhints(%rip)
    mov .Lcell_w(%rip),%eax
    mov %eax,.Lhints+36(%rip)
    add .Lpadding_twice(%rip),%eax
    mov %eax,.Lhints+20(%rip)
    mov .Lcell_h(%rip),%eax
    mov %eax,.Lhints+40(%rip)
    add .Lpadding_twice(%rip),%eax
    mov %eax,.Lhints+24(%rip)
    mov .Lpadding_twice(%rip),%eax
    mov %eax,.Lhints+60(%rip)
    mov %eax,.Lhints+64(%rip)
    mov $40,%edi
    mov $41,%esi
    mov $32,%edx
    mov $18,%ecx
    lea .Lhints(%rip),%r8
    call .Lproperty
    call .Lappearance_setup
    test %rax,%rax
    js .Lopen_fail
    call .Lxim_init
    movl $0x00020008,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    lea .Lrequest(%rip),%rdi
    mov $8,%esi
    call .Lemit
    call .Lflush
    test %rax,%rax
    js .Lopen_fail
    # All synchronous setup replies, including the XIM atom queries, have
    # been consumed. Runtime replies use .Lin and keep their own lifetime.
    call .Lsetup_discard_reply
    movl $-1,.Lold_cursor_y(%rip)
    movl $1,.Lforce_redraw(%rip)
    movl $1,.Llive(%rip)
    call .Lui_hooks
    mov x11_fd(%rip),%eax
    jmp .Lopen_done
.Lopen_auth_fail:
    mov $-13,%rax
    jmp .Lopen_fail
.Lopen_proto_fail:
    mov $-71,%rax
.Lopen_fail:
    mov %rax,%r14
    call x11_close
    mov %r14,%rax
.Lopen_done:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

x11_close:
    call .Lxim_clear
    call .Lui_hooks_clear
    movl $0,.Lpaste_state(%rip)
    call .Lclip_api_tick
    call .Limage_release
    call .Limage_rows_disable
    movl $0,.Llive(%rip)
    movl $0,.Lout_pos(%rip)
    movl $1,x11_wanted_events(%rip)
    mov x11_fd(%rip),%edi
    cmp $0,%edi
    jl 1f
    mov $3,%eax
    syscall
1:  movl $-1,x11_fd(%rip)
    movq $0,x11_window_id(%rip)
    movl $0,x11_pending(%rip)
    movl $0,.Lout_used(%rip)
    movl $0,.Lin_used(%rip)
    xor %eax,%eax
    ret

# Select a server font without rebuilding the GC.
.Lset_font:
    cmp .Lcurrent_font(%rip),%edi
    jne 1f
    xor %eax,%eax
    ret
1:  mov %edi,.Lcurrent_font(%rip)
    movl $0x00040038,.Lrequest(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    movl $0x4000,.Lrequest+8(%rip)
    mov %edi,.Lrequest+12(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    jmp .Lemit

# Change foreground/background only when necessary; repeated styled runs are cheap.
# edi=foreground, esi=background.
.Lcolors:
    cmp .Lcurrent_fg(%rip),%edi
    jne 1f
    cmp .Lcurrent_bg(%rip),%esi
    jne 1f
    xor %eax,%eax
    ret
1:  mov %edi,.Lcurrent_fg(%rip)
    mov %esi,.Lcurrent_bg(%rip)
    movl $0x00050038,.Lrequest(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    movl $12,.Lrequest+8(%rip)
    mov %edi,.Lrequest+12(%rip)
    mov %esi,.Lrequest+16(%rip)
    lea .Lrequest(%rip),%rdi
    mov $20,%esi
    jmp .Lemit

# Fill rectangle on retained pixmap: edi=x, esi=y, edx=w, ecx=h.
.Lfill:
    movl $0x00050046,.Lrequest(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov %di,.Lrequest+12(%rip)
    mov %si,.Lrequest+14(%rip)
    mov %dx,.Lrequest+16(%rip)
    mov %cx,.Lrequest+18(%rip)
    lea .Lrequest(%rip),%rdi
    mov $20,%esi
    jmp .Lemit

.Lresize_pixmap:
    cmpl $0,.Lpixmap_ready(%rip)
    je 1f
    mov .Lwidth(%rip),%eax
    cmp .Lpixmap_width(%rip),%eax
    jne 2f
    mov .Lheight(%rip),%eax
    cmp .Lpixmap_height(%rip),%eax
    jne 2f
    xor %eax,%eax
    ret
2:  movl $0x00020036,.Lrequest(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    lea .Lrequest(%rip),%rdi
    mov $8,%esi
    call .Lemit
    test %rax,%rax
    js 3f
1:  call .Limage_rows_abort # Same XID may name a newly empty server pixmap.
    movl $0x00040035,.Lrequest(%rip)
    mov .Ldepth(%rip),%eax
    mov %al,.Lrequest+1(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lwidth(%rip),%eax
    mov %eax,.Lpixmap_width(%rip)
    mov %ax,.Lrequest+12(%rip)
    mov .Lheight(%rip),%eax
    mov %eax,.Lpixmap_height(%rip)
    mov %ax,.Lrequest+14(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    call .Lemit
    test %rax,%rax
    js 3f
    movl $1,.Lpixmap_ready(%rip)
    movl $1,.Lforce_redraw(%rip)
    movl $-1,.Lcurrent_fg(%rip)
    movl $-1,.Lcurrent_bg(%rip)
    mov $ZTTY_THEME_BG,%edi
    mov %edi,%esi
    call .Lcolors
    test %rax,%rax
    js 3f
    xor %edi,%edi
    xor %esi,%esi
    mov .Lwidth(%rip),%edx
    mov .Lheight(%rip),%ecx
    call .Lfill
3:  ret

# Cell colors: rdi=cell -> eax=fg, edx=bg, ecx=attr.
# Cursor appearance is applied by the caller to keep run grouping deterministic.
.Lcell_colors:
    mov 12(%rdi),%eax
    mov 16(%rdi),%edx
    movzwl 20(%rdi),%ecx
    test $32,%ecx
    jz 1f
    xchg %eax,%edx
1:  test $2,%ecx
    jz 2f
    and $0xfefefe,%eax
    shr $1,%eax
2:  test $64,%ecx
    jz 3f
    mov %edx,%eax
3:  cmpl $0,.Lselection_valid(%rip)
    je 4f
    mov %eax,%r8d
    mov %edx,%r9d
    mov .Ldraw_logical_row(%rip),%eax
    imul term_cols(%rip),%eax
    add %esi,%eax
    cmp .Lselection_lo(%rip),%eax
    jb 31f
    cmp .Lselection_hi(%rip),%eax
    ja 31f
    mov $ZTTY_THEME_SELECTION_FG,%r8d
    mov $ZTTY_THEME_SELECTION_BG,%r9d
31: mov %r8d,%eax
    mov %r9d,%edx
4:  ret

# Text run in draw_chars, draw_count. edi=x px, esi=baseline px.
# Opaque text uses ImageText16; overstrike/combining uses PolyText16.
.Ltext_opaque:
    mov %di,.Ltext_x(%rip)
    mov %si,.Ltext_y(%rip)
    movl $0,.Lrequest(%rip)
    movb $77,.Lrequest(%rip)
    mov .Ldraw_count(%rip),%eax
    mov %al,.Lrequest+1(%rip)
    lea 19(%rax,%rax),%ecx
    and $-4,%ecx
    mov %ecx,.Lrequest_size(%rip)
    shr $2,%ecx
    mov %cx,.Lrequest+2(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov %di,.Lrequest+12(%rip)
    mov %si,.Lrequest+14(%rip)
    mov .Ldraw_count(%rip),%ecx
    shl $1,%ecx
    lea .Ldraw_chars(%rip),%rsi
    lea .Lrequest+16(%rip),%rdi
    rep movsb
    movw $0,(%rdi)
    lea .Lrequest(%rip),%rdi
    mov .Lrequest_size(%rip),%esi
    jmp .Lemit

.Ltext_transparent:
    movl $0,.Lrequest(%rip)
    movb $75,.Lrequest(%rip)
    mov .Ldraw_count(%rip),%eax
    lea 21(%rax,%rax),%ecx
    and $-4,%ecx
    mov %ecx,.Lrequest_size(%rip)
    shr $2,%ecx
    mov %cx,.Lrequest+2(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov %di,.Lrequest+12(%rip)
    mov %si,.Lrequest+14(%rip)
    mov .Ldraw_count(%rip),%eax
    mov %al,.Lrequest+16(%rip)
    movb $0,.Lrequest+17(%rip)
    lea .Ldraw_chars(%rip),%rsi
    lea .Lrequest+18(%rip),%rdi
    lea (%rax,%rax),%ecx
    rep movsb
    movl $0,(%rdi)
    lea .Lrequest(%rip),%rdi
    mov .Lrequest_size(%rip),%esi
    jmp .Lemit

# Draw one dirty row. edi=logical row.
.Ldraw_row:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r13d
    mov %edi,.Ldraw_logical_row(%rip)
    call term_view_row
    mov %rax,%r12
    xor %r14d,%r14d
1:  cmp term_cols(%rip),%r14d
    jae 9f
    imul $24,%r14,%rax
    lea (%r12,%rax),%rbx
    cmpb $0,22(%rbx)
    jne 2f
    inc %r14d
    jmp 1b
2:  mov %rbx,%rdi
    mov %r14d,%esi
    call .Lcell_colors
    mov %ecx,.Ldraw_attr(%rip)
    mov %eax,.Ldraw_fg(%rip)
    mov %edx,.Ldraw_bg(%rip)
    movl $0,.Ldraw_cursor(%rip)
    cmpl $0,term_cursor_visible(%rip)
    je 21f
    cmpl $0,term_view_offset(%rip)
    jne 21f
    cmp term_cursor_y(%rip),%r13d
    jne 21f
    cmp term_cursor_x(%rip),%r14d
    jne 21f
    mov %edx,.Ldraw_fg(%rip)
    mov %eax,.Ldraw_bg(%rip)
    movl $1,.Ldraw_cursor(%rip)
21: movzbl 22(%rbx),%eax
    cmp $2,%eax
    jbe 22f
    mov $1,%eax
22: mov %eax,.Ldraw_width(%rip)
    movl $0,.Ldraw_count(%rip)
    mov %r14d,%r15d
    lea .Ldraw_chars(%rip),%rdi
3:  mov (%rbx),%eax
    test %eax,%eax
    jnz 31f
    mov $32,%eax
31: cmp $0xffff,%eax
    jbe 32f
    mov $0xfffd,%eax
32: rol $8,%ax
    mov %ax,(%rdi)
    add $2,%rdi
    incl .Ldraw_count(%rip)
    inc %r15d
    cmpl $1,.Ldraw_width(%rip)
    jne 4f
    cmpl $0,.Ldraw_cursor(%rip)
    jne 4f
    cmpq $0,4(%rbx)
    jne 4f
    cmpl $254,.Ldraw_count(%rip)
    jae 4f
    cmp term_cols(%rip),%r15d
    jae 4f
    cmpb $1,46(%rbx)
    jne 4f
    cmpq $0,28(%rbx)
    jne 4f
    cmpl $0,term_cursor_visible(%rip)
    je 33f
    cmpl $0,term_view_offset(%rip)
    jne 33f
    cmp term_cursor_y(%rip),%r13d
    jne 33f
    cmp term_cursor_x(%rip),%r15d
    je 4f
33: mov %rdi,.Lchars_pos(%rip)
    lea 24(%rbx),%rdi
    mov %r15d,%esi
    call .Lcell_colors
    cmp .Ldraw_fg(%rip),%eax
    jne 4f
    cmp .Ldraw_bg(%rip),%edx
    jne 4f
    cmp .Ldraw_attr(%rip),%ecx
    jne 4f
    mov .Lchars_pos(%rip),%rdi
    add $24,%rbx
    jmp 3b
4:  # Return to the first cell; it owns any combining marks.
    imul $24,%r14,%rax
    lea (%r12,%rax),%rbx
    mov %r14d,%eax
    imul .Lcell_w(%rip),%eax
    add $12,%eax
    mov %eax,.Ldraw_px(%rip)
    mov %r13d,%eax
    imul .Lcell_h(%rip),%eax
    add $12,%eax
    mov %eax,.Ldraw_py(%rip)
    mov .Ldraw_count(%rip),%eax
    imul .Ldraw_width(%rip),%eax
    imul .Lcell_w(%rip),%eax
    mov %eax,.Ldraw_pixels(%rip)
    # Clear both columns of a wide cell before emitting its glyph.
    cmpl $2,.Ldraw_width(%rip)
    jne 5f
    mov .Ldraw_bg(%rip),%edi
    mov %edi,%esi
    call .Lcolors
    test %rax,%rax
    js 8f
    mov .Ldraw_px(%rip),%edi
    mov .Ldraw_py(%rip),%esi
    mov .Ldraw_pixels(%rip),%edx
    mov .Lcell_h(%rip),%ecx
    call .Lfill
    test %rax,%rax
    js 8f
5:  mov .Lfont(%rip),%edi
    cmpl $2,.Ldraw_width(%rip)
    jne 501f
    cmpl $0,.Lcjk_font(%rip)
    je 501f
    mov .Lcjk_font(%rip),%edi
501: call .Lset_font
    test %rax,%rax
    js 8f
    mov .Ldraw_fg(%rip),%edi
    mov .Ldraw_bg(%rip),%esi
    call .Lcolors
    test %rax,%rax
    js 8f
    mov .Ldraw_px(%rip),%edi
    mov .Ldraw_py(%rip),%esi
    add .Lfont_ascent(%rip),%esi
    call .Ltext_opaque
    test %rax,%rax
    js 8f
    testl $1,.Ldraw_attr(%rip)
    jz 51f
    mov .Ldraw_px(%rip),%edi
    inc %edi
    mov .Ldraw_py(%rip),%esi
    add .Lfont_ascent(%rip),%esi
    call .Ltext_transparent
    test %rax,%rax
    js 8f
51: testl $8,.Ldraw_attr(%rip)
    jz 52f
    mov .Ldraw_px(%rip),%edi
    mov .Ldraw_py(%rip),%esi
    add .Lfont_ascent(%rip),%esi
    inc %esi
    mov .Ldraw_pixels(%rip),%edx
    mov $1,%ecx
    call .Lfill
    test %rax,%rax
    js 8f
52: testl $128,.Ldraw_attr(%rip)
    jz 6f
    mov .Ldraw_px(%rip),%edi
    mov .Lcell_h(%rip),%esi
    shr $1,%esi
    add .Ldraw_py(%rip),%esi
    mov .Ldraw_pixels(%rip),%edx
    mov $1,%ecx
    call .Lfill
    test %rax,%rax
    js 8f
6:  mov .Ldraw_count(%rip),%eax
    imul .Ldraw_width(%rip),%eax
    add %eax,%r14d
    cmpl $1,.Ldraw_count(%rip)
    jne 1b
    mov 4(%rbx),%eax
    test %eax,%eax
    jz 1b
    cmp $0xffff,%eax
    ja 61f
    rol $8,%ax
    mov %ax,.Ldraw_chars(%rip)
    mov .Ldraw_px(%rip),%edi
    mov .Ldraw_py(%rip),%esi
    add .Lfont_ascent(%rip),%esi
    call .Ltext_transparent
    test %rax,%rax
    js 8f
61: mov 8(%rbx),%eax
    test %eax,%eax
    jz 1b
    cmp $0xffff,%eax
    ja 1b
    rol $8,%ax
    mov %ax,.Ldraw_chars(%rip)
    mov .Ldraw_px(%rip),%edi
    mov .Ldraw_py(%rip),%esi
    add .Lfont_ascent(%rip),%esi
    call .Ltext_transparent
    test %rax,%rax
    js 8f
    jmp 1b
9:  xor %eax,%eax
8:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Set both the UTF-8 EWMH name and the legacy WM_NAME property.
.Lset_title:
    push %r12
    push %r13
    mov %rdi,%r12
    call .Lstrlen
    test %rax,%rax
    js 3f
    cmp $255,%eax
    jbe 1f
    mov $255,%eax
1:  mov %eax,%r13d
    mov %eax,%ecx
    mov .Latom_netname(%rip),%edi
    mov .Latom_utf8(%rip),%esi
    mov $8,%edx
    mov %r12,%r8
    call .Lproperty
    test %rax,%rax
    js 3f
    mov $39,%edi
    mov $31,%esi
    mov $8,%edx
    mov %r13d,%ecx
    mov %r12,%r8
    call .Lproperty
3:  pop %r13
    pop %r12
    ret

.Ltitle_check:
    lea term_title(%rip),%rsi
    lea .Ltitle_cache(%rip),%rdi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    cmp (%rdi,%rcx),%al
    jne 2f
    test %al,%al
    jz 4f
    inc %ecx
    cmp $255,%ecx
    jb 1b
4:  xor %eax,%eax
    ret
2:  lea term_title(%rip),%rdi
    call .Lset_title
    test %rax,%rax
    js 3f
    lea term_title(%rip),%rsi
    lea .Ltitle_cache(%rip),%rdi
    mov $256,%ecx
    rep movsb
    xor %eax,%eax
3:  ret

x11_render:
    push %rbx
    push %r12
    cmpl $0,x11_fd(%rip)
    jl .Lrender_closed
    call .Ltitle_check
    test %rax,%rax
    js .Lrender_done
    cmpl $0,.Lnative_raster(%rip)
    je 101f
    cmpl $0,.Limage_state(%rip)
    jne 102f
    call .Lresize_pixmap
    test %rax,%rax
    js .Lrender_done
102: call .Limage_frame
    jmp .Lrender_done
101: call .Lresize_pixmap
    test %rax,%rax
    js .Lrender_done
    # A moved or hidden cursor damages its previous row and its current row.
    mov term_cursor_y(%rip),%eax
    mov term_cursor_x(%rip),%edx
    mov term_cursor_visible(%rip),%ecx
    cmp .Lold_cursor_y(%rip),%eax
    jne 1f
    cmp .Lold_cursor_x(%rip),%edx
    jne 1f
    cmp .Lold_cursor_visible(%rip),%ecx
    je 3f
1:  mov .Lold_cursor_y(%rip),%ebx
    cmp term_rows(%rip),%ebx
    jae 2f
    lea term_dirty(%rip),%rdi
    movb $1,(%rdi,%rbx)
2:  lea term_dirty(%rip),%rdi
    cmp term_rows(%rip),%eax
    jae 21f
    movb $1,(%rdi,%rax)
21: mov %eax,.Lold_cursor_y(%rip)
    mov %edx,.Lold_cursor_x(%rip)
    mov %ecx,.Lold_cursor_visible(%rip)
3:  xor %ebx,%ebx
    xor %r12d,%r12d
4:  cmp term_rows(%rip),%ebx
    jae 6f
    cmpl $0,.Lforce_redraw(%rip)
    jne 5f
    lea term_dirty(%rip),%rdi
    cmpb $0,(%rdi,%rbx)
    je 51f
5:  mov %ebx,%edi
    call .Ldraw_row
    test %rax,%rax
    js .Lrender_done
    mov $1,%r12d
51: inc %ebx
    jmp 4b
6:  test %r12d,%r12d
    jz 8f
    # All dirty rows enter one retained frame before it becomes visible.
    movl $0x0007003e,.Lrequest(%rip)
    mov .Lpixmap(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lgc(%rip),%eax
    mov %eax,.Lrequest+12(%rip)
    movq $0,.Lrequest+16(%rip)
    mov .Lwidth(%rip),%eax
    mov %ax,.Lrequest+24(%rip)
    mov .Lheight(%rip),%eax
    mov %ax,.Lrequest+26(%rip)
    lea .Lrequest(%rip),%rdi
    mov $28,%esi
    call .Lemit
    test %rax,%rax
    js .Lrender_done
8:  call .Lflush
    test %rax,%rax
    js .Lrender_done
    # Only clear damage after requests have been delivered successfully.
    lea term_dirty(%rip),%rdi
    mov term_rows(%rip),%ecx
    xor %eax,%eax
    rep stosb
    movl $0,.Lforce_redraw(%rip)
    jmp .Lrender_done
.Lrender_closed:
    mov $-9,%rax
.Lrender_done:
    pop %r12
    pop %rbx
    ret

# Append one complete input encoding (space is reserved before each event).
.Lappend:
    cmpl $0,.Lxim_capture(%rip)
    jne .Lxim_append
    cmpl $0,frontend_read_only(%rip)
    je 1f
    xor %eax,%eax
    ret
1:  mov x11_input_len(%rip),%eax
    lea (%rax,%rsi),%edx
    cmp $4096,%edx
    ja 2f
    cmp x11_input_budget(%rip),%edx
    ja 2f
    mov %edx,x11_input_len(%rip)
    mov %rsi,%rcx
    mov %rdi,%rsi
    lea x11_input(%rip),%rdi
    add %rax,%rdi
    rep movsb
    orl $X11_INPUT,.Levent_flags(%rip)
    xor %eax,%eax
    ret
2:  mov $-105,%rax
    ret

.Lbyte:
    mov %al,.Lkeybytes(%rip)
    lea .Lkeybytes(%rip),%rdi
    mov $1,%esi
    jmp .Lappend

# eax is a Unicode scalar. Encode without consulting a locale or runtime.
.Lutf8:
    lea .Lkeybytes(%rip),%rdi
    cmp $0x7f,%eax
    ja 1f
    mov %al,(%rdi)
    mov $1,%esi
    jmp .Lappend
1:  cmp $0x7ff,%eax
    ja 2f
    mov %eax,%edx
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    and $0x3f,%dl
    or $0x80,%dl
    mov %dl,1(%rdi)
    mov $2,%esi
    jmp .Lappend
2:  cmp $0xffff,%eax
    ja 3f
    cmp $0xd800,%eax
    jb 21f
    cmp $0xdfff,%eax
    jbe 4f
21: mov %eax,%edx
    shr $12,%eax
    or $0xe0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $0x3f,%al
    or $0x80,%al
    mov %al,1(%rdi)
    and $0x3f,%dl
    or $0x80,%dl
    mov %dl,2(%rdi)
    mov $3,%esi
    jmp .Lappend
3:  cmp $0x10ffff,%eax
    ja 4f
    mov %eax,%edx
    shr $18,%eax
    or $0xf0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $12,%eax
    and $0x3f,%al
    or $0x80,%al
    mov %al,1(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $0x3f,%al
    or $0x80,%al
    mov %al,2(%rdi)
    and $0x3f,%dl
    or $0x80,%dl
    mov %dl,3(%rdi)
    mov $4,%esi
    jmp .Lappend
4:  xor %eax,%eax
    ret

# Compute xterm modifier parameter (1 + Shift + 2*Alt + 4*Control).
.Lmodifier:
    mov .Lkey_state(%rip),%ecx
    mov %ecx,%edx
    and $1,%edx
    inc %edx
    test $8,%ecx
    jz 1f
    add $2,%edx
1:  test $4,%ecx
    jz 2f
    add $4,%edx
2:  ret

# Navigation final byte in al. Normal cursor mode uses CSI; app cursor uses SS3.
.Lnavigation:
    mov %al,.Lkey_final(%rip)
    call .Lmodifier
    lea .Lkeybytes(%rip),%rdi
    movw $0x5b1b,(%rdi)
    cmp $1,%edx
    jne 2f
    testl $2,term_modes(%rip)
    jz 1f
    movb $79,1(%rdi)
1:  mov .Lkey_final(%rip),%al
    mov %al,2(%rdi)
    mov $3,%esi
    jmp .Lappend
2:  movw $0x3b31,2(%rdi)
    add $48,%dl
    mov %dl,4(%rdi)
    mov .Lkey_final(%rip),%al
    mov %al,5(%rdi)
    mov $6,%esi
    jmp .Lappend

# A numeric CSI key (2~, 3~, 5~, etc.) in eax.
.Ltilde_key:
    mov %eax,.Lkey_number(%rip)
    call .Lmodifier
    lea .Lkeybytes(%rip),%rdi
    movw $0x5b1b,(%rdi)
    mov .Lkey_number(%rip),%eax
    mov $2,%ecx
    cmp $10,%eax
    jb 1f
    mov %edx,%r8d
    xor %edx,%edx
    mov $10,%r9d
    div %r9d
    add $48,%al
    mov %al,2(%rdi)
    mov %edx,%eax
    mov %r8d,%edx
    inc %ecx
1:  add $48,%al
    mov %al,(%rdi,%rcx)
    inc %ecx
    cmp $1,%edx
    je 2f
    movb $59,(%rdi,%rcx)
    inc %ecx
    add $48,%dl
    mov %dl,(%rdi,%rcx)
    inc %ecx
2:  movb $126,(%rdi,%rcx)
    lea 1(%rcx),%esi
    jmp .Lappend

.Lkey_event:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%r14
    movzwl 28(%rdi),%r13d
    mov %r13d,.Lkey_state(%rip)
    cmpl $0,.Lxim_bypass(%rip)
    je 100f
    mov .Lxim_bypass_action(%rip),%ecx
    jmp 103f
100:
    movzbl (%rdi),%esi
    test $128,%esi
    jz 1001f
    # Synthetic XSendEvent input has no physical key-down lifetime.
    # In particular, a test/automation press must not make a later hardware
    # press look like an auto-repeat.
    and $127,%esi
    xor %ecx,%ecx
    cmp $2,%esi
    sete %cl
    jmp 103f
1001:
    movzbl 1(%rdi),%eax
    lea .Lkeys_down(%rip),%rdx
    movzbl (%rdx,%rax),%ecx
    inc %ecx
    cmp $2,%ecx
    jbe 101f
    mov $2,%ecx
101: movb $1,(%rdx,%rax)
    movzbl (%rdi),%esi
102: and $127,%esi
    cmp $3,%esi
    jne 103f
    movb $0,(%rdx,%rax)
    xor %ecx,%ecx
103: mov %ecx,.Lkey_action(%rip)
    cmpl $0,.Lxkb_ready(%rip)
    je 104f
    mov %r13d,%edi
    and $255,%edi
    xor %esi,%esi
    xor %edx,%edx
    mov %r13d,%ecx
    shr $13,%ecx
    and $3,%ecx
    call xkb_update
    movzbl 1(%r14),%edi
    sub $8,%edi
    call xkb_key
    mov %eax,%ebx
    mov %edx,.Lkey_unicode(%rip)
    mov %ecx,.Lkey_mods(%rip)
    mov xkb_base_unicode(%rip),%eax
    mov %eax,frontend_key_base(%rip)
    mov xkb_shifted_unicode(%rip),%eax
    mov %eax,frontend_key_shifted(%rip)
    movl $0,frontend_key_physical(%rip)
    mov %ecx,%edx
    jmp .Lkey_shortcuts
104: shl $5,%eax
    lea .Lkeymap(%rip),%r12
    add %rax,%r12
    mov %r13d,%ebx
    shr $13,%ebx
    and $3,%ebx
    shl $1,%ebx
    mov .Lgroup_mask(%rip),%eax
    test %r13d,%eax
    jz 1f
    cmpl $0,8(%r12)
    je 1f
    mov $2,%ebx
1:  mov (%r12,%rbx,4),%edi
    call xkb_keysym_unicode
    mov %eax,frontend_key_base(%rip)
    mov 4(%r12,%rbx,4),%edi
    test %edi,%edi
    jnz 11f
    mov (%r12,%rbx,4),%edi
    call xkb_keysym_upper
    mov %eax,%edi
11: call xkb_keysym_unicode
    mov %eax,frontend_key_shifted(%rip)
    movl $0,frontend_key_physical(%rip)
    test $1,%r13d
    jz 12f
    inc %ebx
12: mov (%r12,%rbx,4),%eax
    test %eax,%eax
    jnz 2f
    and $-2,%ebx
    mov (%r12,%rbx,4),%eax
    test $1,%r13d
    jz 2f
    mov %eax,%edi
    call xkb_keysym_upper
2:  mov .Lnumlock_mask(%rip),%edx
    test %r13d,%edx
    jz 3f
    mov %ebx,%ecx
    or $1,%ecx
    mov (%r12,%rcx,4),%edx
    cmp $0xff80,%edx
    jb 3f
    cmp $0xffbd,%edx
    ja 3f
    test $1,%r13d
    jnz 3f
    mov %edx,%eax
3:  test $2,%r13d
    jz 4f
    mov %eax,%edi
    test $1,%r13d
    jnz 31f
    call xkb_keysym_upper
    jmp 4f
31: call xkb_keysym_lower
4:  mov %eax,%ebx
    mov %eax,%edi
    call xkb_keysym_unicode
    mov %eax,.Lkey_unicode(%rip)
    xor %edx,%edx
    test $1,%r13d
    jz 41f
    or $1,%edx
41: test $8,%r13d
    jz 42f
    or $2,%edx
42: test $4,%r13d
    jz 43f
    or $4,%edx
43: test $64,%r13d
    jz 44f
    or $8,%edx
44: test $2,%r13d
    jz 45f
    or $64,%edx
45: mov .Lnumlock_mask(%rip),%eax
    test %r13d,%eax
    jz 46f
    or $128,%edx
46: mov %edx,.Lkey_mods(%rip)
.Lkey_shortcuts:
7:  mov %r14,%rdi
    mov %ebx,%esi
    mov .Lkey_mods(%rip),%edx
    mov .Lkey_action(%rip),%ecx
    call .Lxim_filter
    test %eax,%eax
    jnz 9f
    mov %ebx,%edi
    mov .Lkey_unicode(%rip),%esi
    mov .Lkey_mods(%rip),%edx
    mov .Lkey_action(%rip),%ecx
    lea .Lkeybytes(%rip),%r8
    mov $128,%r9d
    call frontend_key
    test %rax,%rax
    jle 8f
    lea .Lkeybytes(%rip),%rdi
    mov %eax,%esi
    call .Lappend
8:  call .Lfrontend_action
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Convert eax <=9999 to decimal at rdi, returning the next pointer in rdi.
.Ldecimal:
    push %rbx
    mov %rdi,%rbx
    xor %ecx,%ecx
    mov $10,%r8d
1:  xor %edx,%edx
    div %r8d
    add $48,%dl
    push %rdx
    inc %ecx
    test %eax,%eax
    jnz 1b
2:  pop %rax
    mov %al,(%rdi)
    inc %rdi
    dec %ecx
    jnz 2b
    pop %rbx
    ret

.Lmouse_event:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rsi
    lea .Lpointer_event_copy(%rip),%rdi
    mov $4,%ecx
    rep movsq
    lea .Lpointer_event_copy(%rip),%r12
    movzbl (%r12),%eax
    and $127,%eax
    sub $3,%eax
    mov %eax,%edi
    movzbl 1(%r12),%ecx
    cmp $1,%edi
    jne 1001f
    cmp $4,%ecx
    jb 1001f
    cmp $5,%ecx
    ja 1001f
    mov $4,%edi
    mov $9,%eax
    lea (%rcx,%rcx),%edx
    sub %edx,%eax
    mov %eax,%ecx
1001: movzwl 28(%r12),%eax
    mov %eax,%r8d
    and $5,%r8d
    test $8,%eax
    jz 1002f
    or $2,%r8d
1002: test $64,%eax
    jz 1003f
    or $8,%r8d
1003: movswl 24(%r12),%esi
    movswl 26(%r12),%edx
    call frontend_pointer
    test %eax,%eax
    jnz 9f
    mov frontend_pointer_x(%rip),%eax
    mov %ax,24(%r12)
    mov frontend_pointer_y(%rip),%eax
    mov %ax,26(%r12)
    mov %r12,%rdi
    call .Lselection_mouse
    test %eax,%eax
    jnz 9f
    mov %r12,%rdi
    movzbl (%rdi),%eax
    and $127,%eax
    mov %eax,.Lmouse_type(%rip)
    movzwl 28(%rdi),%r13d
    movzbl 1(%rdi),%ebx
    # Wheel scrolls history unless a terminal application owns mouse reporting.
    cmp $4,%eax
    jne 2f
    cmp $4,%ebx
    jb 2f
    cmp $5,%ebx
    ja 2f
    test $1,%r13d
    jnz 1f
    cmpl $0,frontend_read_only(%rip)
    jne 1f
    testl $28,term_modes(%rip)
    jnz 2f
1:  mov $3,%eax
    cmp $4,%ebx
    je 11f
    neg %eax
11: movl $0,.Lselection_valid(%rip)
    add %eax,x11_scroll_delta(%rip)
    orl $X11_SCROLL,.Levent_flags(%rip)
    jmp 9f
2:  cmpl $0,frontend_read_only(%rip)
    jne 9f
    test $1,%r13d
    jnz 9f
    testl $28,term_modes(%rip)
    jz 9f
    cmpl $6,.Lmouse_type(%rip)
    jne 3f
    testl $16,term_modes(%rip)
    jnz 21f
    testl $8,term_modes(%rip)
    jz 9f
    test $0x700,%r13d
    jz 9f
21: mov $3,%ebx
    test $0x400,%r13d
    jz 22f
    mov $2,%ebx
22: test $0x200,%r13d
    jz 23f
    mov $1,%ebx
23: test $0x100,%r13d
    jz 24f
    xor %ebx,%ebx
24: add $32,%ebx
    jmp 4f
3:  cmp $1,%ebx
    jb 9f
    cmp $5,%ebx
    ja 9f
    dec %ebx
    cmp $3,%ebx
    jb 4f
    cmpl $5,.Lmouse_type(%rip)
    je 9f
    add $61,%ebx
4:  test $8,%r13d
    jz 41f
    add $8,%ebx
41: test $4,%r13d
    jz 42f
    add $16,%ebx
42: mov %ebx,.Lmouse_button(%rip)
    movswl 24(%r12),%eax
    sub .Lpadding(%rip),%eax
    jns 43f
    xor %eax,%eax
43: xor %edx,%edx
    divl .Lcell_w(%rip)
    inc %eax
    cmp term_cols(%rip),%eax
    jbe 44f
    mov term_cols(%rip),%eax
44: mov %eax,.Lmouse_x(%rip)
    movswl 26(%r12),%eax
    sub .Lpadding(%rip),%eax
    jns 45f
    xor %eax,%eax
45: xor %edx,%edx
    divl .Lcell_h(%rip)
    inc %eax
    cmp term_rows(%rip),%eax
    jbe 46f
    mov term_rows(%rip),%eax
46: mov %eax,.Lmouse_y(%rip)
    testl $32,term_modes(%rip)
    jz 7f
    lea .Lkeybytes(%rip),%rdi
    movw $0x5b1b,(%rdi)
    movb $60,2(%rdi)
    add $3,%rdi
    mov .Lmouse_button(%rip),%eax
    call .Ldecimal
    movb $59,(%rdi)
    inc %rdi
    mov .Lmouse_x(%rip),%eax
    call .Ldecimal
    movb $59,(%rdi)
    inc %rdi
    mov .Lmouse_y(%rip),%eax
    call .Ldecimal
    movb $77,(%rdi)
    cmpl $5,.Lmouse_type(%rip)
    jne 6f
    movb $109,(%rdi)
6:  inc %rdi
    lea .Lkeybytes(%rip),%rax
    sub %rax,%rdi
    mov %edi,%esi
    mov %rax,%rdi
    call .Lappend
    jmp 9f
7:  cmpl $223,.Lmouse_x(%rip)
    ja 9f
    cmpl $223,.Lmouse_y(%rip)
    ja 9f
    movl $0x004d5b1b,.Lkeybytes(%rip)
    mov .Lmouse_button(%rip),%eax
    cmpl $5,.Lmouse_type(%rip)
    jne 71f
    and $28,%eax
    or $3,%eax
71: add $32,%al
    mov %al,.Lkeybytes+3(%rip)
    mov .Lmouse_x(%rip),%eax
    add $32,%al
    mov %al,.Lkeybytes+4(%rip)
    mov .Lmouse_y(%rip),%eax
    add $32,%al
    mov %al,.Lkeybytes+5(%rip)
    lea .Lkeybytes(%rip),%rdi
    mov $6,%esi
    call .Lappend
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lconfigure:
    mov .Lwindow(%rip),%eax
    cmp 8(%rdi),%eax
    jne 9f
    movzwl 20(%rdi),%eax
    test %eax,%eax
    jz 9f
    movzwl 22(%rdi),%edx
    test %edx,%edx
    jz 9f
    cmp .Lwidth(%rip),%eax
    jne 100f
    cmp .Lheight(%rip),%edx
    je 9f
100: mov %eax,.Lwidth(%rip)
    mov %edx,.Lheight(%rip)
    mov frontend_scene_invalidate@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lconfigure_grid
    call *%rax
.Lconfigure_grid:
    mov .Lwidth(%rip),%eax
    sub .Lpadding_twice(%rip),%eax
    jg 1f
    mov $1,%eax
1:  xor %edx,%edx
    divl .Lcell_w(%rip)
    cmp $1,%eax
    jae 2f
    mov $1,%eax
2:  cmp $512,%eax
    jbe 3f
    mov $512,%eax
3:  cmp x11_cols(%rip),%eax
    je 4f
    mov %eax,x11_cols(%rip)
    orl $X11_RESIZE,.Levent_flags(%rip)
4:  mov .Lheight(%rip),%eax
    sub .Lpadding_twice(%rip),%eax
    jg 5f
    mov $1,%eax
5:  xor %edx,%edx
    divl .Lcell_h(%rip)
    cmp $1,%eax
    jae 6f
    mov $1,%eax
6:  cmp $256,%eax
    jbe 7f
    mov $256,%eax
7:  cmp x11_rows(%rip),%eax
    je 8f
    mov %eax,x11_rows(%rip)
    orl $X11_RESIZE,.Levent_flags(%rip)
8:  movl $0,.Lselection_valid(%rip)
    movl $0,.Lselection_drag(%rip)
    movl $1,.Lforce_redraw(%rip)
    orl $X11_REDRAW,.Levent_flags(%rip)
9:  ret

x11_handle:
    push %rbx
    push %r12
    push %r13
    push %r14
    movl $0,x11_input_len(%rip)
    movl $0,x11_scroll_delta(%rip)
    movl $0,.Levent_flags(%rip)
    movl $0,x11_pending(%rip)
    movl $0,.Loutput_blocked(%rip)
    orl $1,x11_wanted_events(%rip)
    call .Limage_progress
    test %rax,%rax
    js .Lhandle_io_error
    call .Lflush
    test %rax,%rax
    js .Lhandle_io_error
    call .Lclipboard_tick
    call .Lnative_tick
    call .Lxim_tick
    call .Lpaste_drain
    cmpl $0,x11_fd(%rip)
    jl .Lhandle_badfd
    mov .Lin_used(%rip),%r12d
    cmp $65536,%r12d
    jae .Lhandle_parse
.Lhandle_read:
    mov $45,%eax
    mov x11_fd(%rip),%edi
    lea .Lin(%rip),%rsi
    add %r12,%rsi
    mov $65536,%edx
    sub %r12d,%edx
    mov $0x40,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 1f
    jz .Lhandle_eof
    cmp $-4,%rax
    je .Lhandle_read
    cmp $-11,%rax
    jne .Lhandle_io_error
    jmp .Lhandle_parse
1:  add %eax,%r12d
    mov %r12d,.Lin_used(%rip)
.Lhandle_parse:
    xor %ebx,%ebx
.Lhandle_event_loop:
    mov .Lout_used(%rip),%eax
    sub .Lout_pos(%rip),%eax
    cmp $X11_OUT_CAP-32768,%eax
    ja .Lhandle_output_blocked
    mov %r12d,%eax
    sub %ebx,%eax
    cmp $32,%eax
    jb .Lhandle_finish
    lea .Lin(%rip),%rdi
    add %rbx,%rdi
    movzbl (%rdi),%eax
    and $127,%eax
    mov $32,%r14d
    test %eax,%eax
    jz .Lhandle_error
    cmp $1,%eax
    je .Lhandle_variable
    cmp $35,%eax
    je .Lhandle_variable
    cmp .Lxkb_event(%rip),%eax
    je .Lhandle_xkb_event
    cmp $34,%eax
    je .Lhandle_mapping
    cmp $2,%eax
    je .Lhandle_key
    cmp $3,%eax
    je .Lhandle_key
    cmp $9,%eax
    je .Lhandle_focus
    cmp $10,%eax
    je .Lhandle_focus
    cmp $4,%eax
    je .Lhandle_mouse
    cmp $5,%eax
    je .Lhandle_mouse
    cmp $6,%eax
    je .Lhandle_mouse
    cmp $12,%eax
    je .Lhandle_redraw
    cmp $22,%eax
    je .Lhandle_configure
    cmp $17,%eax
    je .Lhandle_destroy
    cmp $33,%eax
    je .Lhandle_client
    cmp $28,%eax
    je .Lhandle_property
    cmp $29,%eax
    je .Lhandle_selection_clear
    cmp $30,%eax
    je .Lhandle_selection_request
    cmp $31,%eax
    je .Lhandle_selection_notify
    jmp .Lhandle_next
.Lhandle_variable:
    mov 4(%rdi),%r14d
    cmp $16376,%r14d
    ja .Lhandle_error
    lea 32(,%r14,4),%r14d
    mov %r12d,%eax
    sub %ebx,%eax
    cmp %r14d,%eax
    jb .Lhandle_finish
    cmpb $1,(%rdi)
    jne .Lhandle_next
    push %rdi
    call .Lxim_reply
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    push %rdi
    call .Lxkb_reply
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    call .Lpaste_reply
    jmp .Lhandle_next
.Lhandle_xkb_event:
    cmpb $1,1(%rdi)
    ja .Lhandle_next
.Lhandle_mapping:
    call .Lxkb_changed
    jmp .Lhandle_next
.Lhandle_key:
    cmpl $0,frontend_ui_mode(%rip)
    jne 2f
    cmpl $0,frontend_read_only(%rip)
    jne 2f
    mov x11_input_budget(%rip),%eax
    sub x11_input_len(%rip),%eax
    cmp $64,%eax
    jl .Lhandle_finish
2:  call .Lkey_event
    jmp .Lhandle_next
.Lhandle_focus:
    cmpl $0,frontend_read_only(%rip)
    jne 1001f
    cmpl $0,term_focus_events(%rip)
    je 1001f
    mov x11_input_budget(%rip),%eax
    sub x11_input_len(%rip),%eax
    cmp $3,%eax
    jb .Lhandle_finish
1001: movzbl (%rdi),%eax
    and $127,%eax
    mov %eax,.Lfocus_event(%rip)
    mov %eax,%edi
    call .Lxim_focus_event
    mov .Lfocus_event(%rip),%eax
    cmp $10,%eax
    jne 1f
    call frontend_input_reset
    mov frontend_scene_blur@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1002f
    call *%rax
1002:
    lea .Lkeys_down(%rip),%rdi
    xor %eax,%eax
    mov $32,%ecx
    rep stosq
1:  cmpl $0,term_focus_events(%rip)
    je .Lhandle_next
    lea .Lfocus_in(%rip),%rdi
    cmpl $9,.Lfocus_event(%rip)
    je 2f
    lea .Lfocus_out(%rip),%rdi
2:  mov $3,%esi
    call .Lappend
    jmp .Lhandle_next
.Lhandle_mouse:
    cmpl $0,frontend_read_only(%rip)
    jne 2f
    mov x11_input_budget(%rip),%eax
    sub x11_input_len(%rip),%eax
    cmp $32,%eax
    jl .Lhandle_finish
2:  call .Lmouse_event
    jmp .Lhandle_next
.Lhandle_redraw:
    movl $1,.Lforce_redraw(%rip)
    orl $X11_REDRAW,.Levent_flags(%rip)
    jmp .Lhandle_next
.Lhandle_configure:
    call .Lconfigure
    jmp .Lhandle_next
.Lhandle_destroy:
    push %rdi
    call .Lxim_event
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    mov .Lwindow(%rip),%eax
    cmp 8(%rdi),%eax
    jne .Lhandle_next
    orl $X11_CLOSE,.Levent_flags(%rip)
    jmp .Lhandle_next
.Lhandle_client:
    push %rdi
    call .Lxim_event
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    cmpb $32,1(%rdi)
    jne .Lhandle_next
    mov .Latom_protocols(%rip),%eax
    cmp 8(%rdi),%eax
    jne .Lhandle_next
    mov .Latom_delete(%rip),%eax
    cmp 12(%rdi),%eax
    jne .Lhandle_next
    orl $X11_CLOSE,.Levent_flags(%rip)
    jmp .Lhandle_next
.Lhandle_property:
    push %rdi
    call .Lxim_event
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    call .Lclipboard_property_event
    jmp .Lhandle_next
.Lhandle_selection_clear:
    call .Lselection_clear
    jmp .Lhandle_next
.Lhandle_selection_request:
    call .Lselection_request
    jmp .Lhandle_next
.Lhandle_selection_notify:
    call .Lselection_notify
.Lhandle_next:
    add %r14d,%ebx
    cmpl $0,frontend_action(%rip)
    jne .Lhandle_finish
    jmp .Lhandle_event_loop
.Lhandle_error:
    push %rdi
    call .Lxim_error
    pop %rdi
    test %eax,%eax
    jnz .Lhandle_next
    movzbl 1(%rdi),%eax
    cmp $3,%eax
    jne 2f
    mov 4(%rdi),%edx
    cmp .Lwindow(%rip),%edx
    je 2f
    movzbl 10(%rdi),%ecx
    cmp $18,%ecx
    je 1f
    cmp $25,%ecx
    je 1f
    cmp $2,%ecx
    jne 2f
1:  cmp .Lsend_window(%rip),%edx
    jne .Lhandle_next
    movl $0,.Lsend_active(%rip)
    jmp .Lhandle_next
2:  mov %eax,x11_last_error(%rip)
    jmp .Lhandle_close
.Lhandle_badfd:
    mov $-9,%eax
    jmp .Lhandle_io_error
.Lhandle_eof:
    mov $-32,%eax
.Lhandle_io_error:
    mov %eax,x11_last_error(%rip)
.Lhandle_close:
    orl $X11_CLOSE,.Levent_flags(%rip)
    movl $0,.Lin_used(%rip)
    jmp .Lhandle_done
.Lhandle_output_blocked:
    movl $1,.Loutput_blocked(%rip)
.Lhandle_finish:
    sub %ebx,%r12d
    mov %r12d,.Lin_used(%rip)
    test %r12d,%r12d
    jz .Lhandle_done
    lea .Lin(%rip),%rdi
    lea (%rdi,%rbx),%rsi
    mov %r12d,%ecx
    rep movsb
    cmp $32,%r12d
    jb .Lhandle_done
    movzbl .Lin(%rip),%eax
    and $127,%eax
    cmp $1,%eax
    je 1f
    cmp $35,%eax
    jne 2f
1:  mov .Lin+4(%rip),%eax
    cmp $16376,%eax
    ja 2f
    lea 32(,%rax,4),%eax
    cmp %eax,%r12d
    jb .Lhandle_done
2:  movl $1,x11_pending(%rip)
.Lhandle_done:
    call .Lxim_tick
    call .Lclip_api_tick
    xor %eax,%eax
    cmpl $0,.Lpaste_state(%rip)
    setne %al
    cmpl $0,.Lsend_active(%rip)
    setne %dl
    movzbl %dl,%edx
    or %edx,%eax
    mov %eax,x11_transfer_pending(%rip)
    call .Limage_progress
    test %rax,%rax
    js 2f
    call .Lflush
    test %rax,%rax
    jns 1f
2:  mov %eax,x11_last_error(%rip)
    orl $X11_CLOSE,.Levent_flags(%rip)
1:  cmpl $0,.Loutput_blocked(%rip)
    je 3f
    cmpl $0,.Lout_used(%rip)
    je 3f
    andl $-2,x11_wanted_events(%rip)
    movl $0,x11_pending(%rip)
3:  cmpl $0,.Limage_state(%rip)
    je 4f
    orl $4,x11_wanted_events(%rip)
4:  mov .Levent_flags(%rip),%eax
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lfocus_in: .ascii "\033[I"
.Lfocus_out: .ascii "\033[O"
.Ldisplay_default: .asciz ":0"
.Ldisplay_localhost: .ascii "localhost:"
.Ldisplay_loopback: .ascii "127.0.0.1:"
.Lsocket_prefix: .ascii "/tmp/.X11-unix/X"
.Lcookie_name: .ascii "MIT-MAGIC-COOKIE-1"
.Lfont_unicode: .asciz "-misc-fixed-medium-r-normal--14-*-*-*-c-*-iso10646-1"
.Lfont_fixed: .asciz "fixed"
.Lfont_cjk13: .asciz "-misc-fixed-medium-r-normal-ja-13-120-75-75-c-120-iso10646-1"
.Lfont_cjk18: .asciz "-misc-fixed-medium-r-normal-ja-18-120-100-100-c-180-iso10646-1"
.Ltitle_default: .asciz "ztty"
.Lclass_name: .asciz "ztty", "Ztty"
.Latom_protocols_name: .asciz "WM_PROTOCOLS"
.Latom_delete_name: .asciz "WM_DELETE_WINDOW"
.Latom_utf8_name: .asciz "UTF8_STRING"
.Latom_netname_name: .asciz "_NET_WM_NAME"
.Latom_clipboard_name: .asciz "CLIPBOARD"
.Latom_targets_name: .asciz "TARGETS"
.Latom_incr_name: .asciz "INCR"
.Latom_paste_name: .asciz "_ZTTY_PASTE"
.Lbacktab: .ascii "\033[Z"
.Lfunction_numbers: .byte 15,17,18,19,20,21,23,24
.balign 4
.Lkeypad_navigation:
    .long 0xff50,0xff51,0xff52,0xff53,0xff54,0xff55
    .long 0xff56,0xff57,0xff58,0xff63,0xffff

.section .data
.balign 8
.globl x11_fd, x11_cols, x11_rows, x11_input, x11_input_len
.globl x11_pending, x11_last_error, x11_scroll_delta, x11_font_name
.globl x11_input_budget, x11_paste_pending, x11_clipboard_status, x11_transfer_pending
x11_fd: .long -1
x11_cols: .long 80
x11_rows: .long 24
x11_input_len: .long 0
x11_pending: .long 0
x11_input_budget: .long 4096
x11_paste_pending: .long 0
x11_clipboard_status: .long 0
x11_transfer_pending: .long 0
x11_last_error: .long 0
x11_scroll_delta: .long 0
.balign 8
x11_font_name: .quad 0
.globl x11_input_ptr, x11_backend
x11_input_ptr: .quad x11_input
.globl x11_wanted_events,x11_tick_ms
x11_wanted_events: .long 1
x11_tick_ms: .long 0
.globl x11_window_id
x11_window_id: .quad 0
x11_backend:
    .quad x11_open,x11_handle,x11_render,x11_close,x11_fd
    .quad x11_clipboard_get,x11_clipboard_set,x11_clipboard_cancel
    .quad x11_request_size,x11_activate

.section .bss
.balign 16
x11_input: .skip 4096
.Lpollfd: .skip 8
.Ldisplay_num: .skip 4
.Ltcp_transport: .skip 4
.Ldisplay_digits_len: .skip 4
.Lscreen_num: .skip 4
.Ldisplay_digits: .skip 8
.Lsockaddr: .skip 112
.Lcookie: .skip 16
.Lcookie_len: .skip 4
.Luname: .skip 390
.balign 8
.Lauth_addr: .skip 8
.Lauth_num: .skip 8
.Lauth_name: .skip 8
.Lauth_data: .skip 8
.Lauth_addr_len: .skip 4
.Lauth_num_len: .skip 4
.Lauth_name_len: .skip 4
.Lauth_data_len: .skip 4
.Lsetup_size: .skip 4
.Lrid_base: .skip 4
.Lrid_mask: .skip 4
.Lroot: .skip 4
.Lvisual: .skip 4
.Ldepth: .skip 4
.Lwindow: .skip 4
.Lfont: .skip 4
.Lcjk_font: .skip 4
.Lcurrent_font: .skip 4
.Lgc: .skip 4
.Lpixmap: .skip 4
.Lpixmap_ready: .skip 4
.Lpixmap_width: .skip 4
.Lpixmap_height: .skip 4
.Lkey_min: .skip 4
.Lkey_count: .skip 4
.Lgroup_mask: .skip 4
.Lnumlock_mask: .skip 4
.Lfont_ascent: .skip 4
.Lcell_w: .skip 4
.Lcell_h: .skip 4
.Lwidth: .skip 4
.Lheight: .skip 4
.Latom_protocols: .skip 4
.Latom_delete: .skip 4
.Latom_utf8: .skip 4
.Latom_netname: .skip 4
.Latom_clipboard: .skip 4
.Latom_targets: .skip 4
.Latom_incr: .skip 4
.Latom_paste: .skip 4
.Lhints: .skip 72
.Lsequence: .skip 2
.Ltext_x: .skip 2
.Ltext_y: .skip 2
.Lkey_final: .skip 1
.balign 8
.Lchars_pos: .skip 8
.Lkey_state: .skip 4
.Lkey_number: .skip 4
.Lmouse_button: .skip 4
.Lmouse_x: .skip 4
.Lmouse_y: .skip 4
.Lmouse_type: .skip 4
.Levent_flags: .skip 4
.Lold_cursor_x: .skip 4
.Lold_cursor_y: .skip 4
.Lold_cursor_visible: .skip 4
.Lforce_redraw: .skip 4
.Lcurrent_fg: .skip 4
.Lcurrent_bg: .skip 4
.Ldraw_logical_row: .skip 4
.Ldraw_fg: .skip 4
.Ldraw_bg: .skip 4
.Ldraw_attr: .skip 4
.Ldraw_width: .skip 4
.Ldraw_cursor: .skip 4
.Ldraw_count: .skip 4
.Ldraw_px: .skip 4
.Ldraw_py: .skip 4
.Ldraw_pixels: .skip 4
.Lrequest_size: .skip 4
.Lout_used: .skip 4
.Lout_pos: .skip 4
.Llive: .skip 4
.Loutput_blocked: .skip 4
.Lpadding: .skip 4
.Lpadding_twice: .skip 4
.Limage_byte_order: .skip 4
.Limage_formats_count: .skip 4
.balign 8
.Limage_formats: .skip 8
.Lin_used: .skip 4
.Ltitle_cache: .skip 256
.Lkeybytes: .skip 128
.Lkeys_down: .skip 256
.Lkey_action: .skip 4
.Lkey_unicode: .skip 4
.Lkey_mods: .skip 4
.Lfocus_event: .skip 4
.Ldraw_chars: .skip 512
.balign 16
.Lrequest: .skip 4096
.Lkeymap: .skip 8192
.Lauthbuf: .skip 65536
.Lout: .skip X11_OUT_CAP
.Lin: .skip 65536
.Lreplybuf: .skip 262144

.section .note.GNU-stack,"",@progbits

.section .text
# UTF-8 scalar encoder for clipboard extraction. eax -> bytes at rdi; advances rdi.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lencode_scalar:
    cmp $0x10ffff,%eax
    jbe 1f
    mov $0xfffd,%eax
1:  cmp $0x7f,%eax
    ja 2f
    mov %al,(%rdi)
    inc %rdi
    ret
2:  cmp $0x7ff,%eax
    ja 3f
    mov %eax,%edx
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    and $63,%dl
    or $0x80,%dl
    mov %dl,1(%rdi)
    add $2,%rdi
    ret
3:  cmp $0xffff,%eax
    ja 4f
    mov %eax,%edx
    shr $12,%eax
    or $0xe0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $63,%al
    or $0x80,%al
    mov %al,1(%rdi)
    and $63,%dl
    or $0x80,%dl
    mov %dl,2(%rdi)
    add $3,%rdi
    ret
4:  mov %eax,%edx
    shr $18,%eax
    or $0xf0,%al
    mov %al,(%rdi)
    mov %edx,%eax
    shr $12,%eax
    and $63,%al
    or $0x80,%al
    mov %al,1(%rdi)
    mov %edx,%eax
    shr $6,%eax
    and $63,%al
    or $0x80,%al
    mov %al,2(%rdi)
    and $63,%dl
    or $0x80,%dl
    mov %dl,3(%rdi)
    add $4,%rdi
    ret

# Return a clamped linear visible-cell index for an input event.
.Lcell_position:
    movswl 24(%rdi),%eax
    sub .Lpadding(%rip),%eax
    jns 1f
    xor %eax,%eax
1:  xor %edx,%edx
    divl .Lcell_w(%rip)
    cmp term_cols(%rip),%eax
    jb 2f
    mov term_cols(%rip),%eax
    dec %eax
2:  mov %eax,%r8d
    movswl 26(%rdi),%eax
    sub .Lpadding(%rip),%eax
    jns 3f
    xor %eax,%eax
3:  xor %edx,%edx
    divl .Lcell_h(%rip)
    cmp term_rows(%rip),%eax
    jb 4f
    mov term_rows(%rip),%eax
    dec %eax
4:  imul term_cols(%rip),%eax
    add %r8d,%eax
    mov %eax,%edi
    jmp term_view_cell_start

.popsection # remaining optional function placement
.Lselection_mouse:
    push %rbx
    push %r12
    mov %rdi,%r12
    movzbl (%rdi),%ebx
    and $127,%ebx
    cmpl $0,frontend_read_only(%rip)
    jne 1f
    testl $28,term_modes(%rip)
    jz 1f
    testw $1,28(%rdi)
    jz 9f
1:  cmp $4,%ebx
    jne 2f
    cmpb $2,1(%rdi)
    jne 11f
    mov $1,%edi
    call .Lpaste_start
    jmp 8f
11: cmpb $1,1(%rdi)
    jne 9f
    call .Lcell_position
    mov %eax,.Lselection_anchor(%rip)
    mov %eax,.Lselection_lo(%rip)
    mov %eax,.Lselection_hi(%rip)
    movl $1,.Lselection_valid(%rip)
    movl $1,.Lselection_drag(%rip)
    jmp 7f
2:  cmpl $0,.Lselection_drag(%rip)
    je 9f
    cmp $5,%ebx
    je 21f
    cmp $6,%ebx
    jne 9f
    testw $0x100,28(%rdi)
    jz 9f
    jmp 3f
21: cmpb $1,1(%rdi)
    jne 9f
3:  call .Lcell_position
    mov .Lselection_anchor(%rip),%edx
    cmp %edx,%eax
    jae 4f
    xchg %eax,%edx
4:  mov %edx,.Lselection_lo(%rip)
    mov %eax,.Lselection_hi(%rip)
    cmp $5,%ebx
    jne 7f
    movl $0,.Lselection_drag(%rip)
    call .Lextract_selection
    test %rax,%rax
    js 7f
    mov $1,%edi
    call .Lown_selection
    movl $1,.Lown_primary(%rip)
7:  movl $1,.Lforce_redraw(%rip)
    orl $X11_REDRAW,.Levent_flags(%rip)
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r12
    pop %rbx
    ret

# Cluster-aware extraction with an explicit 4MiB bound; oversized selections
# fail atomically rather than exposing a partial grapheme or truncating silently.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lextract_selection:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov .Lselection_lo(%rip),%eax
    xor %edx,%edx
    divl term_cols(%rip)
    mov %eax,%r12d
    mov %edx,.Lselection_first_x(%rip)
    mov .Lselection_hi(%rip),%eax
    xor %edx,%edx
    divl term_cols(%rip)
    mov %eax,.Lselection_last_y(%rip)
    mov %edx,.Lselection_last_x(%rip)
    lea .Lselection_text(%rip),%r15
1:  mov %r12d,%edi
    call term_view_row
    mov %rax,%r13
    mov %r12d,%edi
    call term_view_wrap_columns
    mov %eax,.Lselection_row_wrap(%rip)
    mov .Lselection_first_x(%rip),%ebx
    mov term_cols(%rip),%r14d
    test %eax,%eax
    jz 101f
    cmp %eax,%r14d
    cmova %eax,%r14d
101: dec %r14d
    cmp .Lselection_last_y(%rip),%r12d
    jne 2f
    mov .Lselection_last_x(%rip),%eax
    cmp %eax,%r14d
    cmova %eax,%r14d
2:  cmpl $0,.Lselection_row_wrap(%rip)
    jne 3f
22: cmp %ebx,%r14d
    jl 4f
    imul $24,%r14,%rax
    lea (%r13,%rax),%rdi
    cmpb $0,22(%rdi)
    je 21f
    mov (%rdi),%eax
    test %eax,%eax
    jz 21f
    cmp $32,%eax
    jne 3f
    testw $0x8000,20(%rdi)
    jnz 3f
    cmpq $0,4(%rdi)
    jne 3f
21: dec %r14d
    jmp 22b
3:  cmp %r14d,%ebx
    jg 4f
    imul $24,%rbx,%rax
    lea (%r13,%rax),%rdi
    cmpb $0,22(%rdi)
    je 31f
    lea .Lselection_text+4194304(%rip),%rdx
    sub %r15,%rdx
    cmp $256,%rdx
    jb 8f
    mov %r15,%rsi
    call term_cell_utf8
    test %rax,%rax
    js 8f
    add %rax,%r15
31: inc %ebx
    jmp 3b
4:  cmp .Lselection_last_y(%rip),%r12d
    je 5f
    mov %r12d,%edi
    call term_view_row_wrapped
    test %eax,%eax
    jnz 41f
    lea .Lselection_text+4194304(%rip),%rax
    cmp %rax,%r15
    jae 8f
    movb $10,(%r15)
    inc %r15
41: inc %r12d
    movl $0,.Lselection_first_x(%rip)
    jmp 1b
5:  lea .Lselection_text(%rip),%rax
    sub %rax,%r15
    mov %r15d,.Lselection_length(%rip)
    xor %eax,%eax
    jmp 9f
8:  movl $0,.Lselection_length(%rip)
    movl $-7,x11_clipboard_status(%rip)
    mov $-7,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lown_selection:
    movl $0x00040016,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov %edi,.Lrequest+8(%rip)
    movl $0,.Lrequest+12(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    jmp .Lemit

.Lcopy_clipboard:
    cmpl $0,.Lselection_valid(%rip)
    je 1f
    call .Lextract_selection
    test %rax,%rax
    js 1f
    lea .Lselection_text(%rip),%rsi
    lea .Lclipboard_text(%rip),%rdi
    mov .Lselection_length(%rip),%ecx
    mov %ecx,.Lclipboard_length(%rip)
    rep movsb
    movl $1,.Lown_clipboard(%rip)
    mov .Latom_clipboard(%rip),%edi
    jmp .Lown_selection
1:  xor %eax,%eax
    ret

.Lselection_clear:
    mov 12(%rdi),%eax
    cmp $1,%eax
    jne 1f
    movl $0,.Lown_primary(%rip)
    ret
1:  cmp .Latom_clipboard(%rip),%eax
    jne 2f
    movl $0,.Lown_clipboard(%rip)
2:  ret

# ChangeProperty for a clipboard window; <=16KiB, specified by stored metadata.
# edi=window, esi=property, edx=type, ecx=format, r8=ptr, r9=item count.
.Lclip_property:
    push %r12
    push %r13
    mov %r8,%r12
    movl $0x00000012,.Lclip_request(%rip)
    mov %edi,.Lclip_request+4(%rip)
    mov %esi,.Lclip_request+8(%rip)
    mov %edx,.Lclip_request+12(%rip)
    mov %cl,.Lclip_request+16(%rip)
    movl $0,.Lclip_request+17(%rip)
    mov %r9d,.Lclip_request+20(%rip)
    shr $3,%ecx
    imul %r9d,%ecx
    cmp $16384,%ecx
    ja 2f
    lea 27(%rcx),%r13d
    and $-4,%r13d
    mov %r13d,%eax
    shr $2,%eax
    mov %ax,.Lclip_request+2(%rip)
    lea .Lclip_request+24(%rip),%rdi
    mov %r12,%rsi
    rep movsb
    movl $0,(%rdi)
    lea .Lclip_request(%rip),%rdi
    mov %r13d,%esi
    call .Lemit
    jmp 3f
2:  mov $-7,%rax
3:  pop %r13
    pop %r12
    ret

# Reply to the saved SelectionRequest, property in edi (None on refusal).
.Lselection_notify_send:
    mov %edi,.Lnotify_property(%rip)
    lea .Lrequest(%rip),%rdi
    xor %eax,%eax
    mov $44,%ecx
    rep stosb
    movl $0x000b0019,.Lrequest(%rip)
    mov .Lselection_requestor(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    movb $31,.Lrequest+12(%rip)
    mov .Lselection_time(%rip),%eax
    mov %eax,.Lrequest+16(%rip)
    mov .Lselection_requestor(%rip),%eax
    mov %eax,.Lrequest+20(%rip)
    mov .Lselection_atom(%rip),%eax
    mov %eax,.Lrequest+24(%rip)
    mov .Lselection_target(%rip),%eax
    mov %eax,.Lrequest+28(%rip)
    mov .Lnotify_property(%rip),%eax
    mov %eax,.Lrequest+32(%rip)
    lea .Lrequest(%rip),%rdi
    mov $44,%esi
    jmp .Lemit

.Lselection_request:
    push %rbx
    push %r12
    push %r13
    mov 4(%rdi),%eax
    mov %eax,.Lselection_time(%rip)
    mov 12(%rdi),%eax
    mov %eax,.Lselection_requestor(%rip)
    mov %eax,.Llast_clip_requestor(%rip)
    mov 16(%rdi),%eax
    mov %eax,.Lselection_atom(%rip)
    mov 20(%rdi),%eax
    mov %eax,.Lselection_target(%rip)
    mov 24(%rdi),%edx
    test %edx,%edx
    cmovz %eax,%edx
    mov %edx,.Lselection_property(%rip)
    cmpl $1,.Lselection_atom(%rip)
    jne 1f
    cmpl $0,.Lown_primary(%rip)
    je 8f
    lea .Lselection_text(%rip),%r12
    mov .Lselection_length(%rip),%r13d
    jmp 2f
1:  mov .Lselection_atom(%rip),%eax
    cmp .Latom_clipboard(%rip),%eax
    jne 8f
    cmpl $0,.Lown_clipboard(%rip)
    je 8f
    lea .Lclipboard_text(%rip),%r12
    mov .Lclipboard_length(%rip),%r13d
2:  mov .Lselection_target(%rip),%eax
    cmp .Latom_targets(%rip),%eax
    je 6f
    cmp .Latom_utf8(%rip),%eax
    jne 8f
    cmp $16384,%r13d
    jbe 5f
    cmpl $0,.Lsend_active(%rip)
    jne 8f
    mov .Lselection_requestor(%rip),%eax
    mov %eax,.Lsend_window(%rip)
    mov .Lselection_property(%rip),%eax
    mov %eax,.Lsend_property(%rip)
    mov .Lselection_target(%rip),%eax
    mov %eax,.Lsend_target(%rip)
    mov %r13d,.Lsend_length(%rip)
    movl $0,.Lsend_offset(%rip)
    lea .Lsend_text(%rip),%rdi
    mov %r12,%rsi
    mov %r13d,%ecx
    rep movsb
    # Our own window already subscribes to PropertyChange; retain its input mask.
    mov .Lsend_window(%rip),%eax
    cmp .Lwindow(%rip),%eax
    je 31f
    # PropertyDelete on the requestor acknowledges each INCR chunk.
    movl $0x00040002,.Lrequest(%rip)
    mov .Lsend_window(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    movl $0x800,.Lrequest+8(%rip)
    movl $0x400000,.Lrequest+12(%rip)
    lea .Lrequest(%rip),%rdi
    mov $16,%esi
    call .Lemit
31: mov .Lsend_window(%rip),%edi
    mov .Lsend_property(%rip),%esi
    mov .Latom_incr(%rip),%edx
    mov $32,%ecx
    lea .Lsend_length(%rip),%r8
    mov $1,%r9d
    call .Lclip_property
    movl $1,.Lsend_active(%rip)
    call .Ltouch_send
    jmp 7f
5:  mov .Lselection_requestor(%rip),%edi
    mov .Lselection_property(%rip),%esi
    mov .Lselection_target(%rip),%edx
    mov $8,%ecx
    mov %r12,%r8
    mov %r13d,%r9d
    call .Lclip_property
    jmp 7f
6:  mov .Latom_utf8(%rip),%eax
    mov %eax,.Ltarget_list(%rip)
    mov .Latom_targets(%rip),%eax
    mov %eax,.Ltarget_list+4(%rip)
    mov .Lselection_requestor(%rip),%edi
    mov .Lselection_property(%rip),%esi
    mov $4,%edx
    mov $32,%ecx
    lea .Ltarget_list(%rip),%r8
    mov $2,%r9d
    call .Lclip_property
7:  mov .Lselection_property(%rip),%edi
    call .Lselection_notify_send
    jmp 9f
8:  xor %edi,%edi
    call .Lselection_notify_send
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Ldelete_paste_property:
    movl $0x00030013,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Latom_paste(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    lea .Lrequest(%rip),%rdi
    mov $12,%esi
    jmp .Lemit

.Lpaste_start:
    cmpl $0,frontend_read_only(%rip)
    je 101f
    xor %eax,%eax
    ret
101:
    cmpl $0,.Lpaste_state(%rip)
    jne 2f
    cmpl $0,x11_paste_pending(%rip)
    jne 2f
    mov %edi,.Lpaste_selection(%rip)
    movl $0,x11_clipboard_status(%rip)
    movl $0,.Lpaste_length(%rip)
    movl $0,.Lpaste_offset(%rip)
    movl $0,.Lpaste_property_offset(%rip)
    movl $0,.Lpaste_started(%rip)
    movl $0,.Lpaste_bracket(%rip)
    call .Ldelete_paste_property
    mov .Latom_utf8(%rip),%eax
    mov %eax,.Lpaste_target(%rip)
    movl $1,.Lpaste_state(%rip)
    call .Ltouch_paste
    jmp .Lconvert_selection
2:  mov $-11,%rax
    ret

.Lconvert_selection:
    movl $0x00060018,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lpaste_selection(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    mov .Lpaste_target(%rip),%eax
    mov %eax,.Lrequest+12(%rip)
    mov .Latom_paste(%rip),%eax
    mov %eax,.Lrequest+16(%rip)
    movl $0,.Lrequest+20(%rip)
    lea .Lrequest(%rip),%rdi
    mov $24,%esi
    jmp .Lemit

.Lselection_notify:
    cmpl $2,.Lpaste_state(%rip)
    ja 9f
    cmpl $0,.Lpaste_state(%rip)
    je 9f
    mov .Lwindow(%rip),%eax
    cmp 8(%rdi),%eax
    jne 9f
    mov .Lpaste_selection(%rip),%eax
    cmp 12(%rdi),%eax
    jne 9f
    mov .Lpaste_target(%rip),%eax
    cmp 16(%rdi),%eax
    jne 9f
    mov 20(%rdi),%eax
    test %eax,%eax
    jnz 2f
    cmpl $1,.Lpaste_state(%rip)
    jne 1f
    movl $2,.Lpaste_state(%rip)
    movl $31,.Lpaste_target(%rip)
    jmp .Lconvert_selection
1:  movl $-61,x11_clipboard_status(%rip)
    movl $0,.Lpaste_state(%rip)
    ret
2:  cmp .Latom_paste(%rip),%eax
    jne 9f
    movl $3,.Lpaste_state(%rip)
    movl $0,.Lpaste_property_offset(%rip)
    jmp .Lget_paste_property
9:  ret

.Lget_paste_property:
    movl $0x00060114,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Latom_paste(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    movl $0,.Lrequest+12(%rip)
    mov .Lpaste_property_offset(%rip),%eax
    mov %eax,.Lrequest+16(%rip)
    movl $4096,.Lrequest+20(%rip)
    lea .Lrequest(%rip),%rdi
    mov $24,%esi
    call .Lemit
    mov .Lsequence(%rip),%ax
    mov %ax,.Lpaste_sequence(%rip)
    ret

.popsection # remaining optional function placement
.Lclipboard_property_event:
    push %rbx
    mov %rdi,%rbx
    cmpl $0,.Lsend_active(%rip)
    je 3f
    mov .Lsend_window(%rip),%eax
    cmp 4(%rbx),%eax
    jne 3f
    mov .Lsend_property(%rip),%eax
    cmp 8(%rbx),%eax
    jne 3f
    cmpb $1,16(%rbx)
    jne 3f
    call .Ltouch_send
    mov .Lsend_length(%rip),%r9d
    sub .Lsend_offset(%rip),%r9d
    cmp $16384,%r9d
    jbe 1f
    mov $16384,%r9d
1:  lea .Lsend_text(%rip),%r8
    mov .Lsend_offset(%rip),%eax
    add %rax,%r8
    add %r9d,.Lsend_offset(%rip)
    test %r9d,%r9d
    jnz 2f
    movl $0,.Lsend_active(%rip)
2:  mov .Lsend_window(%rip),%edi
    mov .Lsend_property(%rip),%esi
    mov .Lsend_target(%rip),%edx
    mov $8,%ecx
    call .Lclip_property
3:  cmpl $4,.Lpaste_state(%rip)
    jne 5f
    mov .Lwindow(%rip),%eax
    cmp 4(%rbx),%eax
    jne 5f
    mov .Latom_paste(%rip),%eax
    cmp 8(%rbx),%eax
    jne 5f
    cmpb $0,16(%rbx)
    jne 5f
    movl $5,.Lpaste_state(%rip)
    movl $0,.Lpaste_property_offset(%rip)
    call .Lget_paste_property
5:  pop %rbx
    ret

# Decode a bounded GetProperty reply. INCR and ordinary multi-page properties
# share the same accumulator. Unrequested/image property types are rejected.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lpaste_reply:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    movzwl 2(%rdi),%eax
    cmp .Lpaste_sequence(%rip),%ax
    jne 9f
    cmpl $3,.Lpaste_state(%rip)
    je 1f
    cmpl $5,.Lpaste_state(%rip)
    jne 9f
1:  call .Ltouch_paste
    mov 8(%rbx),%eax
    cmp .Latom_incr(%rip),%eax
    jne 2f
    cmpl $3,.Lpaste_state(%rip)
    jne 8f
    cmpb $32,1(%rbx)
    jne 8f
    cmpl $1,16(%rbx)
    jb 8f
    cmpl $1,4(%rbx)
    jb 8f
    cmpl $4194304,32(%rbx)
    ja 81f
    movl $4,.Lpaste_state(%rip)
    jmp 9f
2:  cmpb $8,1(%rbx)
    jne 8f
    cmp .Latom_utf8(%rip),%eax
    je 3f
    cmp $31,%eax
    jne 8f
3:  mov 16(%rbx),%r12d
    cmp $16384,%r12d
    ja 8f
    mov 4(%rbx),%eax
    shl $2,%eax
    cmp %eax,%r12d
    ja 8f
    mov .Lpaste_length(%rip),%eax
    add %r12d,%eax
    add 12(%rbx),%eax
    jc 81f
    cmp $4194304,%eax
    ja 81f
    test %r12d,%r12d
    jnz 4f
    cmpl $5,.Lpaste_state(%rip)
    je 7f
4:  lea 32(%rbx),%rsi
    lea .Lpaste_text(%rip),%rdi
    mov .Lpaste_length(%rip),%eax
    add %rax,%rdi
    cmpl $31,8(%rbx)
    jne 5f
    mov %r12d,%r13d
41: test %r13d,%r13d
    jz 6f
    movzbl (%rsi),%eax
    inc %rsi
    lea .Lpaste_text+4194304(%rip),%rdx
    sub %rdi,%rdx
    cmp $127,%eax
    jbe 411f
    cmp $2,%rdx
    jb 81f
    mov %eax,%edx
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    inc %rdi
    and $63,%dl
    or $0x80,%dl
    mov %dl,(%rdi)
    inc %rdi
    jmp 43f
411: test %rdx,%rdx
    jz 81f
42: mov %al,(%rdi)
    inc %rdi
43: lea .Lpaste_text+4194304(%rip),%rax
    cmp %rax,%rdi
    ja 81f
    dec %r13d
    jmp 41b
5:  mov %r12d,%ecx
    rep movsb
6:  lea .Lpaste_text(%rip),%rax
    sub %rax,%rdi
    mov %edi,.Lpaste_length(%rip)
    cmpl $0,12(%rbx)
    je 61f
    test $3,%r12d
    jnz 8f
    shr $2,%r12d
    add %r12d,.Lpaste_property_offset(%rip)
    call .Lget_paste_property
    jmp 9f
61: cmpl $5,.Lpaste_state(%rip)
    jne 7f
    movl $4,.Lpaste_state(%rip)
    jmp 9f
7:  call .Lpaste_ready
    jmp 9f
81: movl $-27,x11_clipboard_status(%rip)
    jmp 82f
8:  movl $-71,x11_clipboard_status(%rip)
82: movl $0,.Lpaste_state(%rip)
    movl $0,.Lpaste_length(%rip)
    call .Ldelete_paste_property
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Normalize textual paste in place and prevent embedded control sequences from
# closing bracketed paste. Tab and line-feed remain ordinary textual content.
.Lpaste_ready:
    cmpl $0,.Lclip_api_active(%rip)
    jne .Lclip_api_ready
    lea .Lpaste_text(%rip),%rsi
    mov %rsi,%rdi
    mov .Lpaste_length(%rip),%ecx
    lea (%rsi,%rcx),%rdx
1:  cmp %rdx,%rsi
    jae 5f
    movzbl (%rsi),%eax
    inc %rsi
    cmp $13,%eax
    jne 2f
    mov $10,%eax
    cmp %rdx,%rsi
    jae 4f
    cmpb $10,(%rsi)
    jne 4f
    inc %rsi
    jmp 4f
2:  cmp $32,%eax
    jae 3f
    cmp $9,%eax
    je 4f
    cmp $10,%eax
    je 4f
    jmp 1b
3:  cmp $127,%eax
    je 1b
4:  mov %al,(%rdi)
    inc %rdi
    jmp 1b
5:  lea .Lpaste_text(%rip),%rax
    sub %rax,%rdi
    mov %edi,.Lpaste_length(%rip)
    movl $0,.Lpaste_offset(%rip)
    movl $0,.Lpaste_state(%rip)
    movl $0,.Lpaste_started(%rip)
    movl $0,.Lpaste_bracket(%rip)
    test %edi,%edi
    jz 6f
    movl $1,x11_paste_pending(%rip)
6:  xor %eax,%eax
    ret

# One budgeted paste chunk per event-loop turn leaves room for keyboard events.
.popsection # remaining optional function placement
.Lpaste_drain:
    push %rbx
    push %r12
    cmpl $0,frontend_read_only(%rip)
    je 101f
    movl $0,x11_paste_pending(%rip)
    movl $0,.Lpaste_length(%rip)
    movl $0,.Lpaste_offset(%rip)
    movl $0,.Lpaste_state(%rip)
    jmp 9f
101: cmpl $0,x11_paste_pending(%rip)
    je 9f
    mov x11_input_budget(%rip),%ebx
    sub $44,%ebx
    cmp $1,%ebx
    jl 9f
    cmpl $0,.Lpaste_started(%rip)
    jne 2f
    movl $1,.Lpaste_started(%rip)
    testl $64,term_modes(%rip)
    jz 2f
    movl $1,.Lpaste_bracket(%rip)
    lea .Lpaste_begin(%rip),%rdi
    mov $6,%esi
    call .Lappend
2:  mov .Lpaste_length(%rip),%r12d
    sub .Lpaste_offset(%rip),%r12d
    cmp %ebx,%r12d
    jbe 3f
    mov %ebx,%r12d
3:  lea .Lpaste_text(%rip),%rdi
    mov .Lpaste_offset(%rip),%eax
    add %rax,%rdi
    mov %r12d,%esi
    call .Lappend
    add %r12d,.Lpaste_offset(%rip)
    mov .Lpaste_offset(%rip),%eax
    cmp .Lpaste_length(%rip),%eax
    jb 9f
    cmpl $0,.Lpaste_bracket(%rip)
    je 4f
    lea .Lpaste_end(%rip),%rdi
    mov $6,%esi
    call .Lappend
4:  movl $0,x11_paste_pending(%rip)
    movl $0,.Lpaste_length(%rip)
9:  pop %r12
    pop %rbx
    ret

.section .rodata
.Lpaste_begin: .ascii "\033[200~"
.Lpaste_end: .ascii "\033[201~"
.section .bss
.balign 8
.pushsection .bss.hot,"aw",@nobits
.balign 4
.Lhot_x11_selection_begin:
.Lselection_valid: .skip 4
.Lselection_drag: .skip 4
.Lhot_x11_selection_end:
.popsection
.skip .Lhot_x11_selection_end-.Lhot_x11_selection_begin
.Lselection_anchor: .skip 4
.Lselection_lo: .skip 4
.Lselection_hi: .skip 4
.Lselection_first_x: .skip 4
.Lselection_row_wrap: .skip 4
.Lselection_last_y: .skip 4
.Lselection_last_x: .skip 4
.Lselection_length: .skip 4
.Lclipboard_length: .skip 4
.Lown_primary: .skip 4
.Lown_clipboard: .skip 4
.Lselection_time: .skip 4
.Lselection_requestor: .skip 4
.Llast_clip_requestor: .skip 4
.Lselection_atom: .skip 4
.Lselection_target: .skip 4
.Lselection_property: .skip 4
.Lnotify_property: .skip 4
.Ltarget_list: .skip 8
.Lsend_active: .skip 4
.Lsend_window: .skip 4
.Lsend_property: .skip 4
.Lsend_target: .skip 4
.Lsend_length: .skip 4
.Lsend_offset: .skip 4
.pushsection .bss.hot,"aw",@nobits
.balign 4
.Lhot_x11_paste_state_begin:
.Lpaste_state: .skip 4
.Lhot_x11_paste_state_end:
.popsection
.skip .Lhot_x11_paste_state_end-.Lhot_x11_paste_state_begin
.Lpaste_selection: .skip 4
.Lpaste_target: .skip 4
.pushsection .bss.hot,"aw",@nobits
.balign 4
.Lhot_x11_paste_size_begin:
.Lpaste_length: .skip 4
.Lpaste_offset: .skip 4
.Lhot_x11_paste_size_end:
.popsection
.skip .Lhot_x11_paste_size_end-.Lhot_x11_paste_size_begin
.Lpaste_property_offset: .skip 4
.Lpaste_started: .skip 4
.Lpaste_bracket: .skip 4
.Lpaste_sequence: .skip 2
.balign 16
.Lclip_request: .skip 16416
.Lselection_text: .skip 4194304
.Lclipboard_text: .skip 4194304
.Lsend_text: .skip 4194304
.Lpaste_text: .skip 4194304

.section .text
.Lclipboard_clock:
    mov $228,%eax
    mov $1,%edi
    lea .Lclipboard_timespec(%rip),%rsi
    syscall
    test %rax,%rax
    js 1f
    mov .Lclipboard_timespec(%rip),%r8
    imul $1000,%r8,%r8
    mov .Lclipboard_timespec+8(%rip),%rax
    xor %edx,%edx
    mov $1000000,%ecx
    div %rcx
    add %r8,%rax
    ret
1:  xor %eax,%eax
    ret
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Ltouch_paste:
    call .Lclipboard_clock
    add $5000,%rax
    mov %rax,.Lpaste_deadline(%rip)
    ret
.Ltouch_send:
    call .Lclipboard_clock
    add $5000,%rax
    mov %rax,.Lsend_deadline(%rip)
    ret
.popsection # remaining optional function placement
.Lclipboard_tick:
    push %rbx
    call .Lclipboard_clock
    mov %rax,%rbx
    cmpl $0,.Lpaste_state(%rip)
    je 1f
    cmp .Lpaste_deadline(%rip),%rbx
    jb 1f
    movl $0,.Lpaste_state(%rip)
    movl $0,.Lpaste_length(%rip)
    movl $-110,x11_clipboard_status(%rip)
    call .Ldelete_paste_property
1:  cmpl $0,.Lsend_active(%rip)
    je 2f
    cmp .Lsend_deadline(%rip),%rbx
    jb 2f
    movl $0,.Lsend_active(%rip)
2:  pop %rbx
    ret
.section .bss
.balign 8
.pushsection .bss.hot,"aw",@nobits
.balign 8
.Lhot_x11_clock_begin:
.Lclipboard_timespec: .skip 16
.Lhot_x11_clock_end:
.popsection
.skip .Lhot_x11_clock_end-.Lhot_x11_clock_begin
.Lpaste_deadline: .skip 8
.Lsend_deadline: .skip 8

.include "x11_raster.inc"

.include "x11_xkb.inc"

.include "x11_clipboard_api.inc"

.section .text
.weak frontend_local_action
.Lfrontend_action:
    mov frontend_action(%rip),%edi
    cmp $21,%edi
    je 1f
    cmp $22,%edi
    je 2f
    cmp $23,%edi
    je 3f
    cmp $24,%edi
    je 4f
    cmp $25,%edi
    je 5f
    cmp $33,%edi
    je 8f
    mov frontend_local_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    mov frontend_action_arg(%rip),%esi
    xor %edx,%edx
    call *%rax
    test %eax,%eax
    jnz 8f
    ret
1:  call .Lcopy_clipboard
    jmp 8f
2:  mov .Latom_clipboard(%rip),%edi
    call .Lpaste_start
    jmp 8f
3:  mov $1,%edi
    call .Lpaste_start
    jmp 8f
4:  mov term_rows(%rip),%eax
    jmp 6f
5:  mov term_rows(%rip),%eax
    neg %eax
6:  add %eax,x11_scroll_delta(%rip)
    orl $X11_SCROLL,.Levent_flags(%rip)
8:  movl $0,frontend_action(%rip)
9:  ret

.section .bss
.balign 8
.Lpointer_event_copy: .skip 32

.include "x11_appearance.inc"

.section .text
.weak frontend_ui_shutdown,frontend_scene_invalidate,frontend_scene_blur
.Lui_hooks:
    lea .Lui_wake(%rip),%rax
    mov %rax,frontend_wake_hook(%rip)
    lea .Lcopy_clipboard(%rip),%rax
    mov %rax,frontend_copy_hook(%rip)
    lea .Lui_paste(%rip),%rax
    mov %rax,frontend_paste_hook(%rip)
    lea x11_clipboard_set(%rip),%rax
    mov %rax,frontend_set_clipboard_hook(%rip)
    lea .Lui_selection_text(%rip),%rax
    mov %rax,frontend_selection_text_hook(%rip)
    ret
.Lui_paste:
    test %edi,%edi
    jnz 1f
    mov .Latom_clipboard(%rip),%edi
    jmp .Lpaste_start
1:  mov $1,%edi
    jmp .Lpaste_start
.Lui_selection_text:
    cmpl $0,.Lselection_valid(%rip)
    je 8f
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
    call .Lextract_selection
    test %rax,%rax
    js 9f
    mov .Lselection_length(%rip),%eax
    cmp %r12,%rax
    ja 7f
    mov %rbx,%rdi
    lea .Lselection_text(%rip),%rsi
    mov %eax,%ecx
    rep movsb
    jmp 9f
7:  mov $-28,%rax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
8:  xor %eax,%eax
    ret
.Lui_hooks_clear:
    movq $0,frontend_wake_hook(%rip)
    movq $0,frontend_copy_hook(%rip)
    movq $0,frontend_paste_hook(%rip)
    movq $0,frontend_set_clipboard_hook(%rip)
    movq $0,frontend_selection_text_hook(%rip)
    mov frontend_ui_shutdown@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    jmp *%rax
9:  ret

.section .text
.globl x11_request_size,x11_activate
# Client-requested geometry; actual dimensions are committed by ConfigureNotify.
x11_request_size:
    cmpl $0,x11_fd(%rip)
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
    sub $40,%rsp
    movl $0x0005000c,(%rsp)
    mov .Lwindow(%rip),%eax
    mov %eax,4(%rsp)
    movl $12,8(%rsp)
    mov %edi,12(%rsp)
    mov %esi,16(%rsp)
    mov %rsp,%rdi
    mov $20,%esi
    call .Lemit
    test %rax,%rax
    js 1f
    call .Lflush
1:  add $40,%rsp
    ret
7:  mov $-22,%rax
    ret
8:  mov $-107,%rax
    ret

# Only called for an explicit local focus action, never observer startup.
x11_activate:
    cmpl $0,x11_fd(%rip)
    jl 8f
    sub $40,%rsp
    movl $0x0004000c,(%rsp)
    mov .Lwindow(%rip),%eax
    mov %eax,4(%rsp)
    movl $64,8(%rsp)
    movl $0,12(%rsp) # Above
    mov %rsp,%rdi
    mov $16,%esi
    call .Lemit
    test %rax,%rax
    js 1f
    movl $0x0003012a,(%rsp)
    mov .Lwindow(%rip),%eax
    mov %eax,4(%rsp)
    movl $0,8(%rsp) # CurrentTime
    mov %rsp,%rdi
    mov $12,%esi
    call .Lemit
    test %rax,%rax
    js 1f
    call .Lflush
1:  add $40,%rsp
    ret
8:  mov $-107,%rax
    ret

.section .text
.Lui_wake:
    movl $1,x11_pending(%rip)
    ret
.globl x11_surface_width,x11_surface_height
.set x11_surface_width,.Lwidth
.set x11_surface_height,.Lheight
.include "x11_xim.inc"
