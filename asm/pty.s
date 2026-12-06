# Linux PTY ownership and a bounded, readiness-driven event loop.
# No libc/libutil: ptmx + TIOCGPTPEER, fork, signalfd, poll and execve.
.equ INPUT_CAPACITY,131072
.equ OUTPUT_CAPACITY,262144
.section .text
.globl pty_run
.type pty_run,@function
pty_run:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    movl $-1,master_fd(%rip)
    movl $-1,slave_fd(%rip)
    movl $-1,signal_fd(%rip)
    movl $-1,child_result(%rip)
    # Block signals before creating the child, removing the SIGCHLD race.
    mov $14,%eax
    xor %edi,%edi
    lea signal_mask(%rip),%rsi
    lea previous_mask(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    movl $1,signals_blocked(%rip)
    mov $289,%eax
    mov $-1,%edi
    lea signal_mask(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    mov %eax,signal_fd(%rip)
    # Auto opens a window only when a display is supplied.
    cmpl $1,run_mode(%rip)
    je .Lopen_window
    cmpl $0,run_mode(%rip)
    jne .Lopen_pty
    mov display_name(%rip),%rax
    test %rax,%rax
    je .Lopen_pty
    cmpb $0,(%rax)
    je .Lopen_pty
.Lopen_window:
    mov display_name(%rip),%rdi
    mov authority_name(%rip),%rsi
    mov window_title(%rip),%rdx
    call x11_open
    test %rax,%rax
    js .Lwindow_error
    movl $1,window_active(%rip)
.Lopen_pty:
    # An outer terminal supplies its actual grid for the terminal backend.
    cmpl $0,window_active(%rip)
    jne 2f
    cmpl $0,geometry_explicit(%rip)
    jne 2f
    mov $16,%eax
    xor %edi,%edi
    mov $0x5413,%esi
    lea winsize(%rip),%rdx
    syscall
    test %rax,%rax
    js 2f
    movzwl winsize+2(%rip),%edi
    movzwl winsize(%rip),%esi
    call term_resize
2:  mov $2,%eax
    lea ptmx_path(%rip),%rdi
    mov $0x80802,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    mov %eax,master_fd(%rip)
    mov %eax,%edi
    mov $16,%eax
    mov $0x40045431,%esi
    lea unlocked(%rip),%rdx
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    mov $16,%eax
    mov master_fd(%rip),%edi
    mov $0x5441,%esi
    mov $0x80102,%edx
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    mov %eax,slave_fd(%rip)
    call set_winsize
    test %rax,%rax
    js .Lpty_setup_error
    call prepare_child_env
    test %eax,%eax
    js .Lpty_setup_error
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lpty_setup_error
    je child_start
    mov %eax,child_pid(%rip)
    mov $3,%eax
    mov slave_fd(%rip),%edi
    syscall
    movl $-1,slave_fd(%rip)
    # Save and restore termios only when stdin is a terminal.
    cmpl $0,window_active(%rip)
    jne .Lloop_setup
    mov $16,%eax
    xor %edi,%edi
    mov $0x5401,%esi
    lea saved_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js .Lloop_setup
    lea saved_termios(%rip),%rsi
    lea raw_termios(%rip),%rdi
    mov $8,%ecx
    rep movsq
    andl $0xfffffa14,raw_termios(%rip)
    andl $-2,raw_termios+4(%rip)
    andl $0xfffffecf,raw_termios+8(%rip)
    orl $48,raw_termios+8(%rip)
    andl $0xffff7fb4,raw_termios+12(%rip)
    movb $0,raw_termios+22(%rip)
    movb $1,raw_termios+23(%rip)
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea raw_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js .Lloop_setup
    movl $1,raw_active(%rip)
.Lloop_setup:
    movl $1,render_pending(%rip)
    cmpl $0,window_active(%rip)
    jne 1f
    movl $1,stdin_active(%rip)
    # A terminal frontend already answers the queries we transparently relay.
    # Piped headless consumers have no outer terminal and use our own replies.
    mov $16,%eax
    mov $1,%edi
    mov $0x5401,%esi
    lea eof_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js 8f
    movl $1,outer_terminal(%rip)
8:
    # Preserve event-loop responsiveness while downstream output is full.
    mov $72,%eax
    mov $1,%edi
    mov $3,%esi
    syscall
    test %rax,%rax
    js .Lruntime_failed
    mov %eax,saved_stdout_flags(%rip)
    mov %eax,%edx
    or $2048,%edx
    mov $72,%eax
    mov $4,%esi
    syscall
    test %rax,%rax
    js .Lruntime_failed
    movl $1,stdout_nonblocking(%rip)
1:  call monotonic_ms
    mov %rax,next_frame(%rip)
.Lmain_loop:
    cmpl $0,runtime_error(%rip)
    jne .Lruntime_failed
    cmpl $0,close_requested(%rip)
    jne .Lruntime_closed
    call flush_input
    # Buffered X events must be processed without waiting for socket readiness.
    cmpl $0,window_active(%rip)
    je 1f
    cmpl $0,x11_pending(%rip)
    jne 0f
    cmpl $0,x11_transfer_pending(%rip)
    jne 0f
    cmpl $0,x11_paste_pending(%rip)
    je 1f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-32,%eax
    ja 1f
0:
    call handle_window
1:  call flush_input
    call flush_output
    call render_due
    call reap_child
    cmpl $0,child_reaped(%rip)
    je .Lpoll_prepare
    call drain_output
    cmpl $0,output_drained(%rip)
    je .Lpoll_prepare
    mov output_offset(%rip),%eax
    cmp output_length(%rip),%eax
    je .Lruntime_finished
.Lpoll_prepare:
    lea poll_fds(%rip),%rdi
    mov master_fd(%rip),%eax
    mov %eax,(%rdi)
    movw $1,4(%rdi)
    cmpl $0,window_active(%rip)
    jne 8f
    mov output_length(%rip),%eax
    sub output_offset(%rip),%eax
    cmp $OUTPUT_CAPACITY,%eax
    jb 8f
    movl $-1,(%rdi)
8:  cmpl $0,child_reaped(%rip)
    je 9f
    cmpl $0,output_drained(%rip)
    je 9f
    movl $-1,(%rdi)
9:
    mov input_length(%rip),%eax
    cmp input_offset(%rip),%eax
    je 1f
    orw $4,4(%rdi)
1:  movl $-1,8(%rdi)
    movw $1,12(%rdi)
    cmpl $0,stdin_active(%rip)
    je 2f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-4096,%eax
    ja 2f
    movl $0,8(%rdi)
2:  movl $-1,16(%rdi)
    movw $1,20(%rdi)
    cmpl $0,window_active(%rip)
    je 3f
    cmpl $0,x11_pending(%rip)
    je 8f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-32,%eax
    ja 3f
8:
    mov x11_fd(%rip),%eax
    mov %eax,16(%rdi)
3:  mov signal_fd(%rip),%eax
    mov %eax,24(%rdi)
    movw $1,28(%rdi)
    movl $-1,32(%rdi)
    movw $4,36(%rdi)
    mov output_offset(%rip),%eax
    cmp output_length(%rip),%eax
    je 9f
    movl $1,32(%rdi)
9:
    mov $-1,%edx
    cmpl $0,window_active(%rip)
    je 8f
    cmpl $0,x11_transfer_pending(%rip)
    je 8f
    mov $100,%edx
8:
    cmpl $0,render_pending(%rip)
    je .Lpoll_buffered
    cmpl $0,window_active(%rip)
    je .Lpoll_buffered
    mov $16,%edx
.Lpoll_buffered:
    cmpl $0,window_active(%rip)
    je 4f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-64,%eax
    ja 4f
    cmpl $0,x11_paste_pending(%rip)
    jne .Lpoll_immediate
    cmpl $0,x11_pending(%rip)
    je 4f
.Lpoll_immediate:
    xor %edx,%edx
4:  mov $7,%eax
    mov $5,%esi
    syscall
    cmp $-4,%rax
    je .Lmain_loop
    test %rax,%rax
    js .Lruntime_failed
    # Input and control are serviced before the bounded PTY output batch.
    testw $0x3b,poll_fds+30(%rip)
    je 5f
    call handle_signals
5:  testw $0x3b,poll_fds+22(%rip)
    je 6f
    call handle_window
6:  testw $0x3b,poll_fds+14(%rip)
    je 7f
    call read_stdin
7:  testw $4,poll_fds+6(%rip)
    je 8f
    call flush_input
8:  testw $0x3c,poll_fds+38(%rip)
    je 9f
    call flush_output
9:  testw $0x3b,poll_fds+6(%rip)
    je .Lmain_loop
    call drain_output
    jmp .Lmain_loop
.Lruntime_finished:
    call term_finish
    call term_present
    mov child_result(%rip),%ebx
    jmp .Lcleanup
.Lruntime_closed:
    mov requested_status(%rip),%ebx
    jmp .Lcleanup
.Lruntime_failed:
    lea io_error_text(%rip),%rsi
    mov $io_error_end-io_error_text,%edx
    jmp .Lreport_failure
.Lwindow_error:
    lea window_error_text(%rip),%rsi
    mov $window_error_end-window_error_text,%edx
    jmp .Lreport_failure
.Lpty_setup_error:
    lea pty_error_text(%rip),%rsi
    mov $pty_error_end-pty_error_text,%edx
.Lreport_failure:
    mov $2,%edi
    call write_all
    mov $1,%ebx
.Lcleanup:
    # Closing the controller and sending HUP terminate only our child session.
    cmpl $0,stdout_nonblocking(%rip)
    je 0f
    mov $72,%eax
    mov $1,%edi
    mov $4,%esi
    mov saved_stdout_flags(%rip),%edx
    syscall
    movl $0,stdout_nonblocking(%rip)
0:
    cmpl $0,raw_active(%rip)
    je 1f
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea saved_termios(%rip),%rdx
    syscall
    movl $0,raw_active(%rip)
1:  cmpl $0,window_active(%rip)
    je 2f
    call x11_close
    movl $0,window_active(%rip)
2:  mov master_fd(%rip),%edi
    test %edi,%edi
    js 3f
    mov $3,%eax
    syscall
    movl $-1,master_fd(%rip)
3:  mov slave_fd(%rip),%edi
    test %edi,%edi
    js 4f
    mov $3,%eax
    syscall
4:  cmpl $0,child_pid(%rip)
    je 7f
    cmpl $0,child_reaped(%rip)
    jne 7f
    mov $1,%edi
    call signal_child
    call monotonic_ms
    add $300,%rax
    mov %rax,%r12
5:  call reap_child
    cmpl $0,child_reaped(%rip)
    jne 7f
    call monotonic_ms
    cmp %r12,%rax
    jae 6f
    mov $7,%eax
    lea poll_fds(%rip),%rdi
    xor %esi,%esi
    mov $10,%edx
    syscall
    jmp 5b
6:  mov $9,%edi
    call signal_child
    mov $61,%eax
    mov child_pid(%rip),%edi
    lea wait_status(%rip),%rsi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
7:  mov signal_fd(%rip),%edi
    test %edi,%edi
    js 8f
    mov $3,%eax
    syscall
8:  cmpl $0,signals_blocked(%rip)
    je 9f
    mov $14,%eax
    mov $2,%edi
    lea previous_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
9:  mov %ebx,%eax
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
.size pty_run,.-pty_run

set_winsize:
    mov term_rows(%rip),%eax
    mov %ax,winsize(%rip)
    mov term_cols(%rip),%eax
    mov %ax,winsize+2(%rip)
    mov $16,%eax
    mov master_fd(%rip),%edi
    mov $0x5414,%esi
    lea winsize(%rip),%rdx
    syscall
    ret

# All query replies and user input share one bounded, ordered byte queue.
.globl term_reply
.type term_reply,@function
term_reply:
    cmpl $0,child_pid(%rip)
    je 1f
    cmpl $0,outer_terminal(%rip)
    jne 1f
    jmp queue_input
1:  xor %eax,%eax
    ret
.size term_reply,.-term_reply

queue_input:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    mov input_length(%rip),%ebx
    mov %ebx,%eax
    sub input_offset(%rip),%eax
    add %rsi,%rax
    cmp $INPUT_CAPACITY,%rax
    ja 3f
    mov %ebx,%eax
    add %rsi,%rax
    cmp $INPUT_CAPACITY,%rax
    jbe 2f
    lea input_buffer(%rip),%rdi
    mov input_offset(%rip),%eax
    lea (%rdi,%rax),%rsi
    sub %eax,%ebx
    mov %ebx,%ecx
    rep movsb
    movl $0,input_offset(%rip)
2:  lea input_buffer(%rip),%rdi
    add %rbx,%rdi
    mov %r12,%rsi
    mov %r13,%rcx
    rep movsb
    add %r13d,%ebx
    mov %ebx,input_length(%rip)
    xor %eax,%eax
    jmp 4f
3:  movl $1,runtime_error(%rip)
    mov $-105,%rax
4:  pop %r13
    pop %r12
    pop %rbx
    ret

flush_input:
    mov input_offset(%rip),%edx
    cmp input_length(%rip),%edx
    jae 3f
    lea input_buffer(%rip),%rsi
    add %rdx,%rsi
    neg %edx
    add input_length(%rip),%edx
    mov master_fd(%rip),%edi
    mov $1,%eax
    syscall
    test %rax,%rax
    jg 1f
    cmp $-4,%rax
    je flush_input
    cmp $-11,%rax
    je 3f
    cmp $-5,%rax
    je 3f
    movl $1,runtime_error(%rip)
    ret
1:  add %eax,input_offset(%rip)
    cmp input_length(%rip),%eax
    mov input_offset(%rip),%eax
    cmp input_length(%rip),%eax
    jb 3f
    movl $0,input_offset(%rip)
    movl $0,input_length(%rip)
3:  ret

read_stdin:
    sub $8,%rsp
    xor %eax,%eax
    xor %edi,%edi
    lea input_scratch(%rip),%rsi
    mov $4096,%edx
    syscall
    test %rax,%rax
    jg 1f
    cmp $-4,%rax
    je 3f
    cmp $-11,%rax
    je 3f
    movl $0,stdin_active(%rip)
    test %rax,%rax
    jne 3f
    # PTYs cannot half-close. Two configured VEOF characters complete a
    # pending canonical line and then end the next read, including no-final-LF.
    mov $16,%eax
    mov master_fd(%rip),%edi
    mov $0x5401,%esi
    lea eof_termios(%rip),%rdx
    syscall
    test %rax,%rax
    js 3f
    testl $2,eof_termios+12(%rip)
    je 3f
    movzbl eof_termios+21(%rip),%eax
    test %al,%al
    je 3f
    mov %al,eof_bytes(%rip)
    mov %al,eof_bytes+1(%rip)
    lea eof_bytes(%rip),%rdi
    mov $2,%esi
    call queue_input
    jmp 3f
1:  lea input_scratch(%rip),%rdi
    mov %rax,%rsi
    call queue_input
3:  add $8,%rsp
    ret

# At most 256 KiB per turn: key events and signals always get another turn.
drain_output:
    push %r12
    mov $4,%r12d
    movl $0,output_drained(%rip)
1:  xor %eax,%eax
    mov master_fd(%rip),%edi
    lea read_buffer(%rip),%rsi
    mov $65536,%edx
    cmpl $0,window_active(%rip)
    jne 8f
    mov output_length(%rip),%ecx
    sub output_offset(%rip),%ecx
    neg %ecx
    add $OUTPUT_CAPACITY,%ecx
    jz 7f
    cmp %edx,%ecx
    cmovb %ecx,%edx
8:
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    je 4f
    cmp $-5,%rax
    je 4f
    test %rax,%rax
    je 4f
    movl $1,runtime_error(%rip)
    jmp 4f
2:  push %rax
    sub $8,%rsp
    lea read_buffer(%rip),%rdi
    mov %rax,%rsi
    call term_feed
    add $8,%rsp
    pop %rdx
    movl $1,render_pending(%rip)
    cmpl $0,window_active(%rip)
    jne 3f
    lea read_buffer(%rip),%rdi
    mov %rdx,%rsi
    call queue_output
3:  dec %r12d
    jne 1b
7:
    pop %r12
    ret
4:  movl $1,output_drained(%rip)
    pop %r12
    ret

queue_output:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    mov output_length(%rip),%ebx
    mov %ebx,%eax
    add %rsi,%rax
    cmp $OUTPUT_CAPACITY,%rax
    jbe 1f
    lea output_buffer(%rip),%rdi
    mov output_offset(%rip),%eax
    lea (%rdi,%rax),%rsi
    sub %eax,%ebx
    mov %ebx,%ecx
    rep movsb
    movl $0,output_offset(%rip)
1:  lea output_buffer(%rip),%rdi
    add %rbx,%rdi
    mov %r12,%rsi
    mov %r13,%rcx
    rep movsb
    add %r13d,%ebx
    mov %ebx,output_length(%rip)
    pop %r13
    pop %r12
    pop %rbx
    ret

flush_output:
    mov output_offset(%rip),%edx
    cmp output_length(%rip),%edx
    jae 3f
    lea output_buffer(%rip),%rsi
    add %rdx,%rsi
    neg %edx
    add output_length(%rip),%edx
    mov $1,%edi
    mov $1,%eax
    syscall
    test %rax,%rax
    jg 1f
    cmp $-4,%rax
    je flush_output
    cmp $-11,%rax
    je 3f
    movl $1,runtime_error(%rip)
    ret
1:  add %eax,output_offset(%rip)
    mov output_offset(%rip),%eax
    cmp output_length(%rip),%eax
    jb 3f
    movl $0,output_offset(%rip)
    movl $0,output_length(%rip)
3:  ret

reap_child:
    cmpl $0,child_reaped(%rip)
    jne 3f
    mov child_pid(%rip),%edi
    test %edi,%edi
    jle 3f
    mov $61,%eax
    lea wait_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jle 3f
    mov wait_status(%rip),%eax
    mov %eax,%edx
    and $127,%edx
    jne 1f
    shr $8,%eax
    and $255,%eax
    jmp 2f
1:  lea 128(%rdx),%eax
2:  mov %eax,child_result(%rip)
    movl $1,child_reaped(%rip)
3:  ret

signal_child:
    cmpl $0,child_reaped(%rip)
    jne 2f
    mov %edi,%esi
    mov child_pid(%rip),%edi
    test %edi,%edi
    jle 2f
    neg %edi
    mov $62,%eax
    syscall
    cmp $-3,%rax
    jne 2f
    mov child_pid(%rip),%edi
    mov $62,%eax
    syscall
2:  ret

handle_signals:
    sub $8,%rsp
1:  xor %eax,%eax
    mov signal_fd(%rip),%edi
    lea signal_event(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne 7f
    mov signal_event(%rip),%eax
    cmp $17,%eax
    je 5f
    cmp $28,%eax
    je 2f
    cmp $13,%eax
    je 6f
    lea 128(%rax),%edx
    mov %edx,requested_status(%rip)
    movl $1,close_requested(%rip)
    mov %eax,%edi
    call signal_child
    jmp 1b
2:  cmpl $0,window_active(%rip)
    jne 1b
    mov $16,%eax
    xor %edi,%edi
    mov $0x5413,%esi
    lea winsize(%rip),%rdx
    syscall
    test %rax,%rax
    js 1b
    movzwl winsize+2(%rip),%edi
    movzwl winsize(%rip),%esi
    call term_resize
    test %rax,%rax
    js 1b
    call set_winsize
    jmp 1b
5:  call reap_child
    jmp 1b
6:  movl $1,runtime_error(%rip)
    jmp 1b
7:  add $8,%rsp
    ret

handle_window:
    push %rbx
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    neg %eax
    add $INPUT_CAPACITY,%eax
    mov $4096,%edx
    cmp %edx,%eax
    cmova %edx,%eax
    cmp $32,%eax
    jae 0f
    xor %eax,%eax
0:  mov %eax,x11_input_budget(%rip)
    call x11_handle
    test %rax,%rax
    js 6f
    mov %eax,%ebx
    cmpl $0,x11_clipboard_status(%rip)
    jge 7f
    movl $0,x11_clipboard_status(%rip)
    mov $2,%edi
    lea clipboard_error_text(%rip),%rsi
    mov $clipboard_error_end-clipboard_error_text,%edx
    call write_all
7:
    test $4,%ebx
    je 1f
    movl $1,close_requested(%rip)
1:  test $2,%ebx
    je 2f
    mov x11_cols(%rip),%edi
    mov x11_rows(%rip),%esi
    call term_resize
    test %rax,%rax
    js 6f
    call set_winsize
2:  test $16,%ebx
    je 3f
    movslq x11_scroll_delta(%rip),%rdi
    call term_scroll_view
3:  test $8,%ebx
    je 4f
    mov term_view_offset(%rip),%edi
    neg %rdi
    call term_scroll_view
    lea x11_input(%rip),%rdi
    mov x11_input_len(%rip),%esi
    call queue_input
4:  test $27,%ebx
    je 5f
    movl $1,render_pending(%rip)
5:  pop %rbx
    ret
6:  movl $1,runtime_error(%rip)
    pop %rbx
    ret

render_due:
    sub $8,%rsp
    cmpl $0,window_active(%rip)
    je 5f
    cmpl $0,render_pending(%rip)
    je 5f
    call monotonic_ms
    cmpl $0,term_sync_active(%rip)
    je 3f
    cmpq $0,sync_started(%rip)
    jne 1f
    mov %rax,sync_started(%rip)
1:  mov %rax,%rdx
    sub sync_started(%rip),%rdx
    cmp $150,%rdx
    jb 5f
    movl $0,term_sync_active(%rip)
3:  movq $0,sync_started(%rip)
    cmp next_frame(%rip),%rax
    jb 5f
    add $16,%rax
    mov %rax,next_frame(%rip)
    call term_present
5:  add $8,%rsp
    ret

# Called at synchronized-output boundaries while parsing, before later bytes.
.globl term_present
.type term_present,@function
term_present:
    cmpl $0,window_active(%rip)
    je 2f
    sub $8,%rsp
    call x11_render
    test %rax,%rax
    jns 1f
    movl $1,runtime_error(%rip)
1:  movl $0,render_pending(%rip)
    movq $0,sync_started(%rip)
    add $8,%rsp
2:  ret
.size term_present,.-term_present

prepare_child_env:
    push %rbx
    push %r12
    push %r13
    mov process_env(%rip),%r12
    lea child_env(%rip),%r13
    xor %ebx,%ebx
1:  mov (%r12),%rdi
    test %rdi,%rdi
    je 3f
    lea term_prefix(%rip),%rsi
    call has_prefix
    test %eax,%eax
    jne 2f
    mov (%r12),%rdi
    lea colorterm_prefix(%rip),%rsi
    call has_prefix
    test %eax,%eax
    jne 2f
    cmp $8189,%ebx
    jae 4f
    mov (%r12),%rax
    mov %rax,(%r13,%rbx,8)
    inc %ebx
2:  add $8,%r12
    jmp 1b
3:  lea term_environment(%rip),%rax
    mov %rax,(%r13,%rbx,8)
    lea colorterm_environment(%rip),%rax
    mov %rax,8(%r13,%rbx,8)
    movq $0,16(%r13,%rbx,8)
    xor %eax,%eax
    jmp 5f
4:  mov $-7,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret
has_prefix:
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    test %al,%al
    je 2f
    cmpb (%rdi,%rcx),%al
    jne 3f
    inc %rcx
    jmp 1b
2:  mov $1,%eax
    ret
3:  xor %eax,%eax
    ret

child_start:
    mov $112,%eax
    syscall
    test %rax,%rax
    js child_exec_error
    mov $16,%eax
    mov slave_fd(%rip),%edi
    mov $0x540e,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js child_exec_error
    mov slave_fd(%rip),%r12d
    xor %r13d,%r13d
1:  mov $33,%eax
    mov %r12d,%edi
    mov %r13d,%esi
    syscall
    test %rax,%rax
    js child_exec_error
    inc %r13d
    cmp $3,%r13d
    jb 1b
    mov master_fd(%rip),%edi
    mov $3,%eax
    syscall
    cmp $3,%r12d
    jb 2f
    mov %r12d,%edi
    mov $3,%eax
    syscall
2:  mov signal_fd(%rip),%edi
    mov $3,%eax
    syscall
    cmpl $0,window_active(%rip)
    je 3f
    mov x11_fd(%rip),%edi
    mov $3,%eax
    syscall
3:  mov $14,%eax
    mov $2,%edi
    lea zero_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov child_argv(%rip),%rax
    mov (%rax),%r12
    mov %r12,%rdi
    call str_len
    mov %rax,%r13
    cmp $4095,%r13
    ja child_exec_error
    test %r13,%r13
    je child_not_found
    mov %r12,%rdi
4:  movzbl (%rdi),%eax
    test %al,%al
    je .Lexec_path_search
    cmp $'/',%al
    je .Lexec_direct
    inc %rdi
    jmp 4b
.Lexec_direct:
    mov %r12,%rdi
    mov child_argv(%rip),%rsi
    lea child_env(%rip),%rdx
    mov $59,%eax
    syscall
    cmp $-2,%rax
    je child_not_found
    jmp child_exec_error
.Lexec_path_search:
    lea path_environment_name(%rip),%rdi
    call env_get
    test %rax,%rax
    jne 1f
    lea default_path(%rip),%rax
1:  mov %rax,%r14
.Lpath_next:
    mov %r14,%r15
2:  movzbl (%r15),%eax
    test %al,%al
    je 3f
    cmp $':',%al
    je 3f
    inc %r15
    jmp 2b
3:  mov %r15,%rbx
    sub %r14,%rbx
    lea 2(%rbx,%r13),%rax
    cmp $4096,%rax
    ja 6f
    lea executable_path(%rip),%rdi
    test %rbx,%rbx
    je 4f
    mov %r14,%rsi
    mov %rbx,%rcx
    rep movsb
    movb $'/',(%rdi)
    inc %rdi
4:  mov %r12,%rsi
    lea 1(%r13),%rcx
    rep movsb
    lea executable_path(%rip),%rdi
    mov child_argv(%rip),%rsi
    lea child_env(%rip),%rdx
    mov $59,%eax
    syscall
    cmp $-13,%rax
    jne 5f
    movl $1,exec_denied(%rip)
    jmp 6f
5:  cmp $-2,%rax
    je 6f
    cmp $-20,%rax
    jne child_exec_error
6:  cmpb $0,(%r15)
    je 7f
    lea 1(%r15),%r14
    jmp .Lpath_next
7:  cmpl $0,exec_denied(%rip)
    jne child_exec_error
child_not_found:
    mov $127,%r12d
    jmp child_fail
child_exec_error:
    mov $126,%r12d
child_fail:
    mov $2,%edi
    lea child_error_text(%rip),%rsi
    mov $child_error_end-child_error_text,%edx
    call write_all
    mov %r12d,%edi
    mov $231,%eax
    syscall
    ud2

.section .rodata
ptmx_path: .asciz "/dev/ptmx"
# HUP, INT, PIPE, TERM, CHLD, WINCH. signalfd handles them synchronously.
signal_mask: .quad (1<<0)|(1<<1)|(1<<12)|(1<<14)|(1<<16)|(1<<27)
zero_mask: .quad 0
term_prefix: .asciz "TERM="
colorterm_prefix: .asciz "COLORTERM="
term_environment: .asciz "TERM=xterm-256color"
colorterm_environment: .asciz "COLORTERM=truecolor"
path_environment_name: .asciz "PATH"
default_path: .asciz "/usr/local/bin:/usr/bin:/bin"
pty_error_text: .ascii "ztty: could not create the PTY session\n"
pty_error_end:
window_error_text: .ascii "ztty: could not open the local X11 display or font\n"
window_error_end:
io_error_text: .ascii "ztty: terminal input/output failed\n"
io_error_end:
clipboard_error_text: .ascii "ztty: clipboard transfer cancelled (unavailable, invalid, too large or timed out)\n"
clipboard_error_end:
child_error_text: .ascii "ztty: could not execute the requested program\n"
child_error_end:
.section .bss
.align 16
master_fd: .skip 4
slave_fd: .skip 4
signal_fd: .skip 4
child_pid: .skip 4
child_result: .skip 4
child_reaped: .skip 4
wait_status: .skip 4
window_active: .skip 4
raw_active: .skip 4
stdin_active: .skip 4
signals_blocked: .skip 4
runtime_error: .skip 4
close_requested: .skip 4
requested_status: .skip 4
output_drained: .skip 4
render_pending: .skip 4
input_length: .skip 4
input_offset: .skip 4
exec_denied: .skip 4
outer_terminal: .skip 4
saved_stdout_flags: .skip 4
stdout_nonblocking: .skip 4
output_length: .skip 4
output_offset: .skip 4
unlocked: .skip 4
winsize: .skip 8
previous_mask: .skip 8
next_frame: .skip 8
sync_started: .skip 8
poll_fds: .skip 40
signal_event: .skip 128
saved_termios: .skip 64
raw_termios: .skip 64
eof_termios: .skip 64
eof_bytes: .skip 2
input_scratch: .skip 4096
executable_path: .skip 4096
child_env: .skip 65536
input_buffer: .skip INPUT_CAPACITY
output_buffer: .skip OUTPUT_CAPACITY
.section .note.GNU-stack,"",@progbits
