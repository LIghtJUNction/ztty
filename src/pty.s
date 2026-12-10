# Linux PTY ownership and a bounded, readiness-driven event loop.
# No libc/libutil: ptmx + TIOCGPTPEER, fork, signalfd, poll and execve.
.include "version.inc"
.equ INPUT_CAPACITY,6291456
.equ OUTPUT_CAPACITY,262144
.section .text
.globl pty_run
.globl master_fd,child_pid,child_result,child_reaped,close_requested,requested_status
.globl input_offset,input_length,queue_input,flush_input,set_winsize
.globl pty_state_write,pty_state_read,pty_resume,pty_signal_fd
.set pty_signal_fd,signal_fd
.weak graphics_tick,graphics_next_deadline,gfx_revision
.weak session_reload_worker_gate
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
    movl $0,master_eof(%rip)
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
    mov active_backend(%rip),%r11
    call *0(%r11)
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
    cmpq $0,session_worker_slot(%rip)
    je 9f
    call session_worker_ready
    # The child already owns its argv copy; the worker's environment is S_ENV.
    # Reload resumes this PTY and does not reuse the create request's JSON.
    call mcp_json_discard_scratch
    call session_broker_discard_request
    jmp .Lloop_setup
9:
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
    cmpq $0,session_worker_slot(%rip)
    jne 1f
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
    cmpq $0,session_worker_slot(%rip)
    je 91f
    lea session_reload_worker_gate(%rip),%rax
    test %rax,%rax
    je 91f
    call *%rax
91:
    cmpl $0,runtime_error(%rip)
    jne .Lruntime_failed
    cmpl $0,close_requested(%rip)
    jne .Lruntime_closed
    call flush_input
    call .Lpty_graphics_tick
    call monotonic_ms
    mov %rax,%rdi
    call session_clipboard_tick
    # Buffered X events must be processed without waiting for socket readiness.
    cmpl $0,window_active(%rip)
    je 1f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,16(%r11)
    jne 0f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,32(%r11)
    jne 0f
    cmpl $0,68(%r11)
    jne 0f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,24(%r11)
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
8:  cmpl $0,master_eof(%rip)
    jne 81f
    cmpl $0,child_reaped(%rip)
    je 9f
    cmpl $0,output_drained(%rip)
    je 9f
81: movl $-1,(%rdi)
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
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 64(%r11),%eax
    mov %ax,20(%rdi)
    cmpl $0,16(%r11)
    je 8f
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-32,%eax
    jbe 8f
    andw $-2,20(%rdi)
    cmpw $0,20(%rdi)
    je 3f
8:
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 0(%r11),%eax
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
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,32(%r11)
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
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 68(%r11),%eax
    test %eax,%eax
    jz 0f
    cmp %eax,%edx
    cmova %eax,%edx
0:
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    cmp $INPUT_CAPACITY-64,%eax
    ja 4f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,24(%r11)
    jne .Lpoll_immediate
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,16(%r11)
    je 4f
.Lpoll_immediate:
    xor %edx,%edx
4:  call .Lpty_graphics_timeout
    lea poll_fds(%rip),%rdi
    mov $7,%eax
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
5:  testw $0x3f,poll_fds+22(%rip)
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
    cmpq $0,session_worker_slot(%rip)
    je 9f
    call session_worker_exited
    jmp .Lpoll_prepare
9:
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
    mov active_backend(%rip),%r11
    call *24(%r11)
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
    mov input_length(%rip),%eax
    sub input_offset(%rip),%eax
    add %rsi,%rax
    cmp $INPUT_CAPACITY,%rax
    ja 2f
    jmp queue_input
1:  xor %eax,%eax
    ret
2:  mov $-105,%eax
    ret
.size term_reply,.-term_reply

# Reload record:80-byte fixed header then exactly the pending input bytes.
# magic[8]="ZTTYPTY1", total_sizeu64@8, masterfd i32@16, childpid@20,
# signalfd@24, childstatus@28, reaped@32, masterEOF@36, close_requested@40,
# requestedstatus@44, pendinglength@48, runmode@52(2), geometry@56(1),
# reserved@60(0), previoussigmasku64@64, reservedu64@72(0).
# Both APIs advance the supplied FD to the byte after their own record.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
pty_state_write:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov input_length(%rip),%r12d
    sub input_offset(%rip),%r12d
    cmp $INPUT_CAPACITY,%r12d
    ja .Lps_write_bad
    lea pty_state_header(%rip),%rdi
    xor %eax,%eax
    mov $10,%ecx
    rep stosq
    movabs $0x315954505954545a,%rax
    mov %rax,pty_state_header(%rip)
    lea 80(%r12),%rax
    mov %rax,pty_state_header+8(%rip)
    mov master_fd(%rip),%eax
    mov %eax,pty_state_header+16(%rip)
    mov child_pid(%rip),%eax
    mov %eax,pty_state_header+20(%rip)
    mov signal_fd(%rip),%eax
    mov %eax,pty_state_header+24(%rip)
    mov child_result(%rip),%eax
    mov %eax,pty_state_header+28(%rip)
    mov child_reaped(%rip),%eax
    mov %eax,pty_state_header+32(%rip)
    mov master_eof(%rip),%eax
    mov %eax,pty_state_header+36(%rip)
    mov close_requested(%rip),%eax
    mov %eax,pty_state_header+40(%rip)
    mov requested_status(%rip),%eax
    mov %eax,pty_state_header+44(%rip)
    mov %r12d,pty_state_header+48(%rip)
    movl $2,pty_state_header+52(%rip)
    movl $1,pty_state_header+56(%rip)
    mov previous_mask(%rip),%rax
    mov %rax,pty_state_header+64(%rip)
    mov %ebx,%edi
    lea pty_state_header(%rip),%rsi
    mov $80,%edx
    call write_all
    test %rax,%rax
    js .Lps_write_return
    test %r12d,%r12d
    je .Lps_write_return
    mov %ebx,%edi
    lea input_buffer(%rip),%rsi
    mov input_offset(%rip),%eax
    add %rax,%rsi
    mov %r12d,%edx
    call write_all
    jmp .Lps_write_return
.Lps_write_bad:
    mov $-22,%eax
.Lps_write_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

pty_state_read:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    xor %r14d,%r14d
    lea pty_state_header(%rip),%rsi
    mov $80,%edx
    call .Lps_read_exact
    test %rax,%rax
    js .Lps_read_return
    movabs $0x315954505954545a,%rax
    cmp pty_state_header(%rip),%rax
    jne .Lps_read_bad
    mov pty_state_header+48(%rip),%r13d
    cmp $INPUT_CAPACITY,%r13d
    ja .Lps_read_bad
    lea 80(%r13),%rax
    cmp pty_state_header+8(%rip),%rax
    jne .Lps_read_bad
    cmpl $3,pty_state_header+16(%rip)
    jl .Lps_read_bad
    cmpl $3,pty_state_header+24(%rip)
    jl .Lps_read_bad
    mov pty_state_header+16(%rip),%eax
    cmp pty_state_header+24(%rip),%eax
    je .Lps_read_bad
    cmpl $0,pty_state_header+20(%rip)
    jle .Lps_read_bad
    cmpl $1,pty_state_header+32(%rip)
    ja .Lps_read_bad
    cmpl $1,pty_state_header+36(%rip)
    ja .Lps_read_bad
    cmpl $1,pty_state_header+40(%rip)
    ja .Lps_read_bad
    cmpl $2,pty_state_header+52(%rip)
    jne .Lps_read_bad
    cmpl $1,pty_state_header+56(%rip)
    jne .Lps_read_bad
    cmpl $0,pty_state_header+60(%rip)
    jne .Lps_read_bad
    cmpq $0,pty_state_header+72(%rip)
    jne .Lps_read_bad
    test %r13d,%r13d
    je .Lps_install
    xor %edi,%edi
    mov %r13,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lps_read_return
    mov %rax,%r14
    mov %ebx,%edi
    mov %rax,%rsi
    mov %r13,%rdx
    call .Lps_read_exact
    test %rax,%rax
    js .Lps_unmap_return
.Lps_install:
    mov pty_state_header+16(%rip),%eax
    mov %eax,master_fd(%rip)
    mov pty_state_header+20(%rip),%eax
    mov %eax,child_pid(%rip)
    mov pty_state_header+24(%rip),%eax
    mov %eax,signal_fd(%rip)
    mov pty_state_header+28(%rip),%eax
    mov %eax,child_result(%rip)
    mov pty_state_header+32(%rip),%eax
    mov %eax,child_reaped(%rip)
    mov pty_state_header+36(%rip),%eax
    mov %eax,master_eof(%rip)
    mov pty_state_header+40(%rip),%eax
    mov %eax,close_requested(%rip)
    mov pty_state_header+44(%rip),%eax
    mov %eax,requested_status(%rip)
    mov pty_state_header+64(%rip),%rax
    mov %rax,previous_mask(%rip)
    lea input_buffer(%rip),%rdi
    mov %r14,%rsi
    mov %r13,%rcx
    rep movsb
    movl $0,input_offset(%rip)
    mov %r13d,input_length(%rip)
    movl $2,run_mode(%rip)
    movl $1,geometry_explicit(%rip)
    xor %eax,%eax
.Lps_unmap_return:
    mov %rax,%r15
    test %r14,%r14
    je 1f
    mov $11,%eax
    mov %r14,%rdi
    mov %r13,%rsi
    syscall
1:  mov %r15,%rax
    jmp .Lps_read_return
.Lps_read_bad:
    mov $-22,%eax
.Lps_read_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lps_read_exact:
1:  test %rdx,%rdx
    jz 3f
    xor %eax,%eax
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jne 4f
    mov $-5,%rax
    ret
2:  add %rax,%rsi
    sub %rax,%rdx
    jmp 1b
3:  xor %eax,%eax
4:  ret

# A restored worker resumes its already-open master and existing child PID.
# Caller restores the terminal checkpoint and session_worker_slot beforehand.
pty_resume:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    movl $-1,slave_fd(%rip)
    movl $1,signals_blocked(%rip)
    movl $0,window_active(%rip)
    movl $0,stdin_active(%rip)
    movl $0,stdout_nonblocking(%rip)
    movl $0,outer_terminal(%rip)
    movl $0,output_offset(%rip)
    movl $0,output_length(%rip)
    movl $0,output_drained(%rip)
    movl $0,runtime_error(%rip)
    mov $14,%eax
    xor %edi,%edi
    lea signal_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $72,%eax
    mov master_fd(%rip),%edi
    mov $2,%esi
    mov $1,%edx
    syscall
    mov $72,%eax
    mov signal_fd(%rip),%edi
    mov $2,%esi
    mov $1,%edx
    syscall
    call session_worker_queue
    jmp .Lmain_loop

.popsection # optional function placement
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
3:  jmp session_worker_queue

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
    cmpl $0,master_eof(%rip)
    jne 4f
    movl $0,output_drained(%rip)
1:  xor %eax,%eax
    mov master_fd(%rip),%edi
    lea read_buffer(%rip),%rsi
    mov $65536,%edx
    cmpl $0,window_active(%rip)
    jne 8f
    cmpq $0,session_worker_slot(%rip)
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
    je 5f
    cmp $-5,%rax
    je .Ldrain_eof
    test %rax,%rax
    je .Ldrain_eof
    movl $1,runtime_error(%rip)
    jmp 4f
2:  push %rax
    sub $8,%rsp
    cmpq $0,session_worker_slot(%rip)
    je 9f
    lea read_buffer(%rip),%rdi
    mov %rax,%rsi
    call session_worker_output
9:
    lea read_buffer(%rip),%rdi
    mov 8(%rsp),%rsi
    call term_feed
    add $8,%rsp
    pop %rdx
    movl $1,render_pending(%rip)
    cmpl $0,window_active(%rip)
    jne 3f
    cmpq $0,session_worker_slot(%rip)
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
.Ldrain_eof:
    movl $1,master_eof(%rip)
    cmpq $0,session_worker_slot(%rip)
    je 4b
    call session_worker_output_eof
    jmp 4b
5:  cmpq $0,session_worker_slot(%rip)
    je 4b
    # A direct child may exit while its descendants still hold the slave.
    # Persistent sessions retain that PTY until a real zero/EIO, not EAGAIN.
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
    cmpq $0,session_worker_slot(%rip)
    je 3f
    sub $8,%rsp
    call session_worker_child_status
    add $8,%rsp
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
    cmp $10,%eax
    jne 8f
    cmpq $0,session_worker_slot(%rip)
    je 8f
    call session_worker_command
    jmp 1b
8:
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
0:
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
  mov %eax,20(%r11)
    mov active_backend(%rip),%r11
    call *8(%r11)
    test %rax,%rax
    js 6f
    mov %eax,%ebx
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    cmpl $0,28(%r11)
    jge 7f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    movl $0,28(%r11)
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
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 4(%r11),%edi
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 8(%r11),%esi
    call term_resize
    test %rax,%rax
    js 6f
    call set_winsize
2:  test $16,%ebx
    je 3f
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    movslq 40(%r11),%rdi
    call term_scroll_view
3:  test $8,%ebx
    je 4f
    mov term_view_offset(%rip),%edi
    neg %rdi
    call term_scroll_view
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 56(%r11),%rdi
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 12(%r11),%esi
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
    mov active_backend(%rip),%r11
    call *16(%r11)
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
    mov (%r12),%rdi
    lea term_program_prefix(%rip),%rsi
    call has_prefix
    test %eax,%eax
    jne 2f
    mov (%r12),%rdi
    lea term_program_version_prefix(%rip),%rsi
    call has_prefix
    test %eax,%eax
    jne 2f
    cmp $8187,%ebx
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
    lea term_program_environment(%rip),%rax
    mov %rax,16(%r13,%rbx,8)
    lea term_program_version_environment(%rip),%rax
    mov %rax,24(%r13,%rbx,8)
    movq $0,32(%r13,%rbx,8)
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
    mov active_backend(%rip),%r11
    mov 32(%r11),%r11
    mov 0(%r11),%edi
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

.Lpty_graphics_tick:
    lea graphics_tick(%rip),%rax
    test %rax,%rax
    je 2f
    push %rbx
    mov %rax,%rbx
    call monotonic_ms
    mov %rax,%rdi
    call *%rbx
    mov %rax,pty_graphics_deadline(%rip)
    lea gfx_revision(%rip),%rax
    test %rax,%rax
    je 1f
    mov (%rax),%rax
    cmp pty_graphics_revision(%rip),%rax
    je 1f
    mov %rax,pty_graphics_revision(%rip)
    movl $1,render_pending(%rip)
    call session_worker_visual_changed
1:  pop %rbx
2:  ret
.Lpty_graphics_timeout:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edx,%ebx
    mov pty_graphics_deadline(%rip),%r12
    mov session_clipboard_deadline(%rip),%rax
    test %rax,%rax
    je 0f
    test %r12,%r12
    je 9f
    cmp %r12,%rax
    jae 0f
9:  mov %rax,%r12
0:  test %r12,%r12
    je 2f
    call monotonic_ms
    mov %r12,%rdx
    sub %rax,%rdx
    mov $0,%eax
    cmovs %rax,%rdx
    mov $2147483647,%eax
    cmp %rax,%rdx
    cmova %rax,%rdx
    cmp %ebx,%edx
    cmova %ebx,%edx
    mov %edx,%ebx
2:  mov %ebx,%edx
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

.section .rodata
ptmx_path: .asciz "/dev/ptmx"
# HUP, INT, PIPE, TERM, CHLD, WINCH. signalfd handles them synchronously.
signal_mask: .quad (1<<0)|(1<<1)|(1<<9)|(1<<12)|(1<<14)|(1<<16)|(1<<27)
zero_mask: .quad 0
term_prefix: .asciz "TERM="
colorterm_prefix: .asciz "COLORTERM="
term_program_prefix: .asciz "TERM_PROGRAM="
term_program_version_prefix: .asciz "TERM_PROGRAM_VERSION="
term_environment: .asciz "TERM=xterm-256color"
colorterm_environment: .asciz "COLORTERM=truecolor"
# Some clients select graphics by the program name before consulting TERM.
term_program_environment: .asciz "TERM_PROGRAM=ztty-kitty-graphics"
term_program_version_environment: .ascii "TERM_PROGRAM_VERSION="
    ZTTY_VERSION
    .byte 0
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
    .skip 400 # Complete state span lives in .bss.hot_extra.
saved_termios: .skip 64
raw_termios: .skip 64
eof_termios: .skip 64
eof_bytes: .skip 2
input_scratch: .skip 4096
executable_path: .skip 4096
# Environment pointers are prepared before fork and consumed only by the child.
# The parent begins PTY reads afterward; fork keeps the child copy independent.
# Dump mode uses this same byte buffer without preparing a child environment.
.globl read_buffer
read_buffer:
child_env: .skip 65536
input_buffer: .skip INPUT_CAPACITY
output_buffer: .skip OUTPUT_CAPACITY
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_pty_begin:
master_fd: .skip 4
master_eof: .skip 4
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
pty_graphics_deadline: .skip 8
pty_graphics_revision: .skip 8
pty_state_header: .skip 80
poll_fds: .skip 40
signal_event: .skip 128
.Lhot_extra_pty_end:
.if .Lhot_extra_pty_end-.Lhot_extra_pty_begin != 400
.error "hot pty span changed"
.endif
