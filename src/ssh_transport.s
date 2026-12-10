# One bounded SSH supervisor for terminal clients and native-window PTY children.
# OpenSSH owns authentication, host keys, encryption and terminal forwarding.
# An initial structured resolve pins the remote session before any interactive
# attachment. Every subsequent query and attachment carries that same identity.
.include "mcp-wire/json.inc"
.section .ztty.optional_text.ssh_transport,"ax",@progbits
.globl ssh_transport_run
.globl ssh_transport_geometry
.equ SR_CAPTURE_LIMIT,65536
.equ SR_MAX_RETRIES,8

ssh_transport_run:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    movl $-1,.Lsr_sigfd(%rip)
    movl $0,.Lsr_cancel(%rip)
    movl $0,.Lsr_attempt(%rip)
    movl $0,.Lsr_identity_set(%rip)
    movl $0,ssh_transport_retry(%rip)
    movq $0,ssh_transport_expected(%rip)
    mov $14,%eax
    xor %edi,%edi
    lea .Lsr_mask(%rip),%rsi
    lea .Lsr_previous_mask(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js .Lsr_setup_failed
    movl $1,.Lsr_mask_active(%rip)
    mov $289,%eax
    mov $-1,%edi
    lea .Lsr_mask(%rip),%rsi
    mov $8,%edx
    mov $0x80800,%r10d
    syscall
    test %rax,%rax
    js .Lsr_setup_failed
    mov %eax,.Lsr_sigfd(%rip)
    mov $16,%eax
    xor %edi,%edi
    mov $0x5401,%esi
    lea .Lsr_termios(%rip),%rdx
    syscall
    test %rax,%rax
    setns .Lsr_tty(%rip)
    movb $0,ssh_transport_geometry(%rip)
    cmpb $0,.Lsr_tty(%rip)
    je .Lsr_initial_resolve
    mov $16,%eax
    xor %edi,%edi
    mov $0x5413,%esi
    lea .Lsr_winsize(%rip),%rdx
    syscall
    test %rax,%rax
    js .Lsr_initial_resolve
    movzwl .Lsr_winsize+2(%rip),%edi
    mov $2,%eax
    cmp %eax,%edi
    cmovb %eax,%edi
    mov $512,%eax
    cmp %eax,%edi
    cmova %eax,%edi
    lea ssh_transport_geometry(%rip),%rsi
    call session_decimal
    lea ssh_transport_geometry(%rip),%rsi
    add %rax,%rsi
    movb $'x',(%rsi)
    inc %rsi
    movzwl .Lsr_winsize(%rip),%edi
    mov $2,%eax
    cmp %eax,%edi
    cmovb %eax,%edi
    mov $256,%eax
    cmp %eax,%edi
    cmova %eax,%edi
    call session_decimal

.Lsr_initial_resolve:
    # Initial authentication has the user's normal OpenSSH interaction policy.
    # A failure here is returned immediately, without creating a retry loop.
    movl $3,ssh_transport_action(%rip)
    mov $1,%edi
    call .Lsr_run
    test %eax,%eax
    jne .Lsr_finish
    call .Lsr_info
    test %eax,%eax
    js .Lsr_invalid_info
    movl $1,.Lsr_identity_set(%rip)
    lea .Lsr_expected(%rip),%rax
    mov %rax,ssh_transport_expected(%rip)
    movq $0,ssh_transport_command(%rip)

.Lsr_attach:
    movl $4,ssh_transport_action(%rip)
    call monotonic_ms
    mov %rax,.Lsr_attach_started(%rip)
    xor %edi,%edi
    call .Lsr_run
    cmpl $0,.Lsr_cancel(%rip)
    jne .Lsr_cancelled
    cmp $255,%eax
    jne .Lsr_finish
    cmpl $0,ssh_no_reconnect(%rip)
    jne .Lsr_finish
    call monotonic_ms
    sub .Lsr_attach_started(%rip),%rax
    cmp $30000,%rax
    jb .Lsr_probe
    movl $0,.Lsr_attempt(%rip)
.Lsr_probe:
    # Remote exit 255 and a broken transport share OpenSSH's exit status.
    # Query the pinned session before deciding whether recovery is necessary.
    movl $1,ssh_transport_retry(%rip)
    movl $3,ssh_transport_action(%rip)
    mov $1,%edi
    call .Lsr_run
    cmpl $0,.Lsr_cancel(%rip)
    jne .Lsr_cancelled
    test %eax,%eax
    jz .Lsr_probe_info
    cmp $255,%eax
    jne .Lsr_finish
    call .Lsr_delay
    test %eax,%eax
    jnz .Lsr_finish
    jmp .Lsr_probe
.Lsr_probe_info:
    call .Lsr_info
    test %eax,%eax
    js .Lsr_invalid_info
    mov .Lsr_remote_exit(%rip),%eax
    test %eax,%eax
    jns .Lsr_finish
    call .Lsr_delay
    test %eax,%eax
    jnz .Lsr_finish
    jmp .Lsr_attach
.Lsr_invalid_info:
    mov $2,%edi
    lea .Lsr_identity_error(%rip),%rsi
    mov $.Lsr_identity_error_end-.Lsr_identity_error,%edx
    call write_all
    mov $1,%eax
    jmp .Lsr_finish
.Lsr_setup_failed:
    mov $1,%eax
    jmp .Lsr_finish
.Lsr_cancelled:
    mov .Lsr_cancel(%rip),%eax
.Lsr_finish:
    mov %eax,%ebx
    and $255,%ebx
    call .Lsr_restore_tty
    mov .Lsr_sigfd(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
1:  cmpl $0,.Lsr_mask_active(%rip)
    je 2f
    mov $14,%eax
    mov $2,%edi
    lea .Lsr_previous_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
2:  mov %ebx,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# edi=capture stdout. Returns the exact SSH status, with bounded cancellation.
# Captures are never sent to the terminal model or inherited by another child.
.Lsr_run:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,.Lsr_capture(%rip)
    movq $0,.Lsr_output_len(%rip)
    movl $-1,.Lsr_pipe(%rip)
    movl $-1,.Lsr_pipe+4(%rip)
    movq $0,.Lsr_kill_deadline(%rip)
    movl $0,.Lsr_capture_bad(%rip)
    call ssh_build_argv
    test %eax,%eax
    js .Lsr_run_failed
    cmpl $0,.Lsr_capture(%rip)
    je 1f
    mov $293,%eax
    lea .Lsr_pipe(%rip),%rdi
    mov $0x80000,%esi
    syscall
    test %rax,%rax
    js .Lsr_run_failed
1:  mov $57,%eax
    syscall
    test %rax,%rax
    js .Lsr_run_failed
    jz .Lsr_child
    mov %eax,.Lsr_child_pid(%rip)
    mov .Lsr_pipe+4(%rip),%edi
    test %edi,%edi
    js 2f
    mov $3,%eax
    syscall
    movl $-1,.Lsr_pipe+4(%rip)
    mov $72,%eax
    mov .Lsr_pipe(%rip),%edi
    mov $4,%esi
    mov $0x800,%edx
    syscall
2:  mov .Lsr_sigfd(%rip),%eax
    mov %eax,.Lsr_poll(%rip)
    movl $1,.Lsr_poll+4(%rip)
    mov .Lsr_pipe(%rip),%eax
    mov %eax,.Lsr_poll+8(%rip)
    movl $1,.Lsr_poll+12(%rip)
.Lsr_wait_child:
    call .Lsr_drain
    call .Lsr_signals
    cmpl $0,.Lsr_capture_bad(%rip)
    je 3f
    mov $9,%esi
    jmp .Lsr_kill
3:  cmpl $0,.Lsr_cancel(%rip)
    je .Lsr_reap
    cmpq $0,.Lsr_kill_deadline(%rip)
    jne 4f
    call monotonic_ms
    add $2000,%rax
    mov %rax,.Lsr_kill_deadline(%rip)
    mov .Lsr_cancel_signal(%rip),%esi
    jmp .Lsr_kill
4:  call monotonic_ms
    cmp .Lsr_kill_deadline(%rip),%rax
    jb .Lsr_reap
    mov $9,%esi
.Lsr_kill:
    mov $62,%eax
    mov .Lsr_child_pid(%rip),%edi
    syscall
.Lsr_reap:
    mov $61,%eax
    mov .Lsr_child_pid(%rip),%edi
    lea .Lsr_wait_status(%rip),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    jg .Lsr_reaped
    cmp $-4,%eax
    je .Lsr_wait_child
    test %eax,%eax
    js .Lsr_run_failed
    mov $7,%eax
    lea .Lsr_poll(%rip),%rdi
    mov $2,%esi
    mov $-1,%edx
    cmpl $0,.Lsr_cancel(%rip)
    je 5f
    mov $50,%edx
5:  syscall
    jmp .Lsr_wait_child
.Lsr_reaped:
    call .Lsr_drain
    movl $0,.Lsr_child_pid(%rip)
    cmpl $0,.Lsr_cancel(%rip)
    jne .Lsr_run_cancel
    cmpl $0,.Lsr_capture_bad(%rip)
    jne .Lsr_run_failed
    mov .Lsr_wait_status(%rip),%eax
    mov %eax,%edx
    and $127,%edx
    jnz 6f
    shr $8,%eax
    and $255,%eax
    jmp .Lsr_run_close
6:  lea 128(%rdx),%eax
    jmp .Lsr_run_close
.Lsr_run_cancel:
    mov .Lsr_cancel(%rip),%eax
    jmp .Lsr_run_close
.Lsr_run_failed:
    mov $1,%eax
.Lsr_run_close:
    mov %eax,%ebx
    mov .Lsr_pipe(%rip),%edi
    test %edi,%edi
    js 7f
    mov $3,%eax
    syscall
7:  mov .Lsr_pipe+4(%rip),%edi
    test %edi,%edi
    js 8f
    mov $3,%eax
    syscall
8:  call .Lsr_restore_tty
    mov %ebx,%eax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

.Lsr_child:
    cmpl $0,.Lsr_capture(%rip)
    je 1f
    mov $33,%eax
    mov .Lsr_pipe+4(%rip),%edi
    mov $1,%esi
    syscall
    test %rax,%rax
    js .Lsr_child_failed
    mov $2,%eax
    lea .Lsr_devnull(%rip),%rdi
    mov $0x80000,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js .Lsr_child_failed
    mov %eax,%edi
    xor %esi,%esi
    mov $33,%eax
    syscall
1:  mov $14,%eax
    mov $2,%edi
    lea .Lsr_previous_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    call ssh_exec_path
.Lsr_child_failed:
    mov $231,%eax
    mov $127,%edi
    syscall
    ud2

.Lsr_drain:
    cmpl $0,.Lsr_capture(%rip)
    je 4f
    cmpl $0,.Lsr_capture_bad(%rip)
    jne 4f
1:  mov .Lsr_output_len(%rip),%r8
    lea .Lsr_output(%rip),%rsi
    add %r8,%rsi
    mov $SR_CAPTURE_LIMIT,%edx
    sub %r8d,%edx
    test %edx,%edx
    jz 3f
    mov .Lsr_pipe(%rip),%edi
    xor %eax,%eax
    syscall
    test %rax,%rax
    jle 2f
    add %rax,.Lsr_output_len(%rip)
    jmp 1b
2:  test %rax,%rax
    jnz 21f
    movl $-1,.Lsr_poll+8(%rip)
21: cmp $-4,%rax
    je 1b
    ret
3:  movl $1,.Lsr_capture_bad(%rip)
4:  ret

.Lsr_signals:
1:  xor %eax,%eax
    mov .Lsr_sigfd(%rip),%edi
    lea .Lsr_siginfo(%rip),%rsi
    mov $128,%edx
    syscall
    cmp $128,%rax
    jne 4f
    mov .Lsr_siginfo(%rip),%esi
    cmp $17,%esi
    je 1b
    cmp $28,%esi
    je 3f
    cmpl $0,.Lsr_cancel(%rip)
    jne 1b
    mov %esi,.Lsr_cancel_signal(%rip)
    lea 128(%rsi),%eax
    mov %eax,.Lsr_cancel(%rip)
    jmp 1b
3:  mov .Lsr_child_pid(%rip),%edi
    test %edi,%edi
    jle 1b
    mov $62,%eax
    syscall
    jmp 1b
4:  ret

.Lsr_restore_tty:
    cmpb $0,.Lsr_tty(%rip)
    je 1f
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea .Lsr_termios(%rip),%rdx
    syscall
1:  ret

# Read only the fields used by the recovery contract, copy them into owned
# storage, and emit an expected object before the shared JSON arena is reused.
.Lsr_info:
    push %rbx
    push %r12
    sub $8,%rsp
    lea .Lsr_output(%rip),%rdi
    mov .Lsr_output_len(%rip),%rsi
    call mcp_json_parse
    test %rax,%rax
    jz .Lsr_info_bad
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lsr_info_bad
    mov %rax,%rbx
.macro sr_number key,target
    mov %rbx,%rdi
    lea \key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsr_info_bad
    test %rax,%rax
    jz .Lsr_info_bad
    mov %rax,\target(%rip)
.endm
    sr_number .Lsr_id_key,.Lsr_info_id
    sr_number .Lsr_created_key,.Lsr_info_created
    sr_number .Lsr_broker_key,.Lsr_info_broker
    cmp $2147483647,%rax
    ja .Lsr_info_bad
    mov %rbx,%rdi
    lea .Lsr_uri_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsr_info_bad
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsr_info_bad
    cmpl $1,J_LENGTH(%rax)
    jb .Lsr_info_bad
    cmpl $255,J_LENGTH(%rax)
    ja .Lsr_info_bad
    mov J_DATA(%rax),%rsi
    lea .Lsr_info_uri(%rip),%rdi
    mov $256,%edx
    call session_copy_z
    test %rax,%rax
    js .Lsr_info_bad
    mov %rbx,%rdi
    lea .Lsr_running_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lsr_info_bad
    mov %eax,%r12d
    mov %rbx,%rdi
    lea .Lsr_exit_key(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lsr_info_bad
    movl $-1,.Lsr_remote_exit(%rip)
    cmpl $J_NULL,J_TYPE(%rax)
    jne 1f
    test %r12d,%r12d
    jz .Lsr_info_bad
    jmp 2f
1:  mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsr_info_bad
    cmp $255,%rax
    ja .Lsr_info_bad
    mov %eax,.Lsr_remote_exit(%rip)
2:  cmpl $0,.Lsr_identity_set(%rip)
    je .Lsr_pin
    mov .Lsr_info_id(%rip),%rax
    cmp .Lsr_id(%rip),%rax
    jne .Lsr_info_bad
    mov .Lsr_info_created(%rip),%rax
    cmp .Lsr_created(%rip),%rax
    jne .Lsr_info_bad
    mov .Lsr_info_broker(%rip),%rax
    cmp .Lsr_broker(%rip),%rax
    jne .Lsr_info_bad
    lea .Lsr_info_uri(%rip),%rdi
    lea .Lsr_uri(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsr_info_bad
    jmp .Lsr_info_ok
.Lsr_pin:
    mov .Lsr_info_id(%rip),%rax
    mov %rax,.Lsr_id(%rip)
    mov .Lsr_info_created(%rip),%rax
    mov %rax,.Lsr_created(%rip)
    mov .Lsr_info_broker(%rip),%rax
    mov %rax,.Lsr_broker(%rip)
    lea .Lsr_uri(%rip),%rdi
    lea .Lsr_info_uri(%rip),%rsi
    mov $256,%edx
    call session_copy_z
    call mcp_json_begin
    lea .Lsr_expected_uri(%rip),%rdi
    call mcp_json_z
    lea .Lsr_uri(%rip),%rdi
    call mcp_json_quote_z
    lea .Lsr_expected_id(%rip),%rdi
    call mcp_json_z
    mov .Lsr_id(%rip),%rdi
    call mcp_json_u64
    lea .Lsr_expected_created(%rip),%rdi
    call mcp_json_z
    mov .Lsr_created(%rip),%rdi
    call mcp_json_u64
    lea .Lsr_expected_broker(%rip),%rdi
    call mcp_json_z
    mov .Lsr_broker(%rip),%rdi
    call mcp_json_u64
    mov $125,%edi
    call mcp_json_byte
    mov mcp_json_output_length(%rip),%rcx
    cmp $1023,%rcx
    ja .Lsr_info_bad
    lea mcp_json_output(%rip),%rsi
    lea .Lsr_expected(%rip),%rdi
    rep movsb
    movb $0,(%rdi)
.Lsr_info_ok:
    xor %eax,%eax
    jmp .Lsr_info_return
.Lsr_info_bad:
    mov $-22,%eax
.Lsr_info_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

# No child is alive here. Offline bytes are discarded, not replayed into the
# remote shell after reconnection. Ctrl+] cancels; ordinary terminal signals
# remain active, including Ctrl+C. Waiting consumes no polling CPU.
.Lsr_delay:
    push %rbx
    push %r12
    sub $8,%rsp
    mov .Lsr_attempt(%rip),%ebx
    cmp $SR_MAX_RETRIES,%ebx
    jae .Lsr_exhausted
    lea .Lsr_delays(%rip),%rax
    mov (%rax,%rbx,4),%r12d
    inc %ebx
    mov %ebx,.Lsr_attempt(%rip)
    call mcp_json_begin
    lea .Lsr_retry_message(%rip),%rdi
    call mcp_json_z
    mov %ebx,%edi
    call mcp_json_u64
    lea .Lsr_retry_middle(%rip),%rdi
    call mcp_json_z
    mov %r12d,%edi
    call mcp_json_u64
    lea .Lsr_retry_tail(%rip),%rdi
    call mcp_json_z
    cmpb $0,.Lsr_tty(%rip)
    je 1f
    lea .Lsr_termios(%rip),%rsi
    lea .Lsr_wait_termios(%rip),%rdi
    mov $8,%ecx
    rep movsq
    andl $-11,.Lsr_wait_termios+12(%rip) # disable ICANON and ECHO; keep ISIG
    movb $0,.Lsr_wait_termios+22(%rip)
    movb $1,.Lsr_wait_termios+23(%rip)
    mov $16,%eax
    xor %edi,%edi
    mov $0x5402,%esi
    lea .Lsr_wait_termios(%rip),%rdx
    syscall
    mov $16,%eax
    xor %edi,%edi
    mov $0x540b,%esi
    xor %edx,%edx
    syscall
1:  mov .Lsr_sigfd(%rip),%eax
    mov %eax,.Lsr_poll(%rip)
    movl $1,.Lsr_poll+4(%rip)
    movl $-1,.Lsr_poll+8(%rip)
    cmpb $0,.Lsr_tty(%rip)
    je 2f
    movl $0,.Lsr_poll+8(%rip)
2:  movl $1,.Lsr_poll+12(%rip)
    # Publish the prompt only after the offline input mode and flush are ready.
    mov $2,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
    call monotonic_ms
    imul $1000,%r12,%r12
    add %rax,%r12
.Lsr_delay_loop:
    call .Lsr_signals
    cmpl $0,.Lsr_cancel(%rip)
    jne .Lsr_delay_cancel
    call monotonic_ms
    mov %r12,%rdx
    sub %rax,%rdx
    jle .Lsr_delay_done
    mov $7,%eax
    lea .Lsr_poll(%rip),%rdi
    mov $2,%esi
    syscall
    test %eax,%eax
    jle .Lsr_delay_loop
    testw $0x18,.Lsr_poll+14(%rip)
    jnz .Lsr_delay_detach
    testw $1,.Lsr_poll+14(%rip)
    jz .Lsr_delay_loop
    xor %eax,%eax
    xor %edi,%edi
    lea .Lsr_wait_input(%rip),%rsi
    mov $64,%edx
    syscall
    test %rax,%rax
    jle .Lsr_delay_detach
    xor %ecx,%ecx
3:  cmpb $29,(%rsi,%rcx)
    je .Lsr_delay_detach
    inc %rcx
    cmp %rax,%rcx
    jb 3b
    jmp .Lsr_delay_loop
.Lsr_delay_done:
    xor %ebx,%ebx
    jmp .Lsr_delay_return
.Lsr_delay_detach:
    # A nonzero internal sentinel stops retry; the caller turns it into exit 0.
    movl $256,.Lsr_cancel(%rip)
.Lsr_delay_cancel:
    mov .Lsr_cancel(%rip),%ebx
    jmp .Lsr_delay_return
.Lsr_exhausted:
    mov $2,%edi
    lea .Lsr_exhausted_message(%rip),%rsi
    mov $.Lsr_exhausted_end-.Lsr_exhausted_message,%edx
    call write_all
    mov $255,%ebx
.Lsr_delay_return:
    call .Lsr_restore_tty
    mov %ebx,%eax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

.section .rodata.cold.ssh_transport,"a",@progbits
.Lsr_mask: .quad 0x08014007 # HUP,INT,QUIT,TERM,CHLD,WINCH
.Lsr_devnull: .asciz "/dev/null"
.Lsr_id_key: .asciz "id"
.Lsr_created_key: .asciz "created_at"
.Lsr_broker_key: .asciz "broker_pid"
.Lsr_uri_key: .asciz "uri"
.Lsr_running_key: .asciz "running"
.Lsr_exit_key: .asciz "exit_code"
.Lsr_expected_uri: .asciz "{\"uri\":"
.Lsr_expected_id: .asciz ",\"id\":"
.Lsr_expected_created: .asciz ",\"created_at\":"
.Lsr_expected_broker: .asciz ",\"broker_pid\":"
.Lsr_identity_error: .ascii "ztty: remote session identity changed or its response was invalid; reconnect stopped\n"
.Lsr_identity_error_end:
.Lsr_retry_message: .asciz "ztty: disconnected; retry "
.Lsr_retry_middle: .asciz "/8 in "
.Lsr_retry_tail: .asciz "s (Ctrl+] cancels; offline input is discarded)\r\n"
.Lsr_exhausted_message: .ascii "ztty: reconnect stopped after 8 attempts; run ztty ssh again when the host is reachable\n"
.Lsr_exhausted_end:
.Lsr_delays: .long 1,2,4,8,10,10,10,10
.section .bss.ssh_transport,"aw",@nobits
.balign 4096
.Lsr_previous_mask: .skip 8
.Lsr_mask_active: .skip 4
.Lsr_sigfd: .skip 4
.Lsr_cancel: .skip 4
.Lsr_cancel_signal: .skip 4
.Lsr_child_pid: .skip 4
.Lsr_wait_status: .skip 4
.Lsr_pipe: .skip 8
.Lsr_poll: .skip 16
.Lsr_siginfo: .skip 128
.Lsr_capture: .skip 4
.Lsr_capture_bad: .skip 4
.Lsr_attempt: .skip 4
.Lsr_identity_set: .skip 4
.Lsr_remote_exit: .skip 4
.Lsr_tty: .skip 4
.Lsr_termios: .skip 64
.Lsr_wait_termios: .skip 64
.Lsr_wait_input: .skip 64
.Lsr_winsize: .skip 8
ssh_transport_geometry: .skip 32
.balign 8
.Lsr_kill_deadline: .skip 8
.Lsr_attach_started: .skip 8
.Lsr_output_len: .skip 8
.Lsr_id: .skip 8
.Lsr_created: .skip 8
.Lsr_broker: .skip 8
.Lsr_info_id: .skip 8
.Lsr_info_created: .skip 8
.Lsr_info_broker: .skip 8
.Lsr_uri: .skip 256
.Lsr_info_uri: .skip 256
.Lsr_expected: .skip 1024
.Lsr_output: .skip SR_CAPTURE_LIMIT
.balign 4096
.section .note.GNU-stack,"",@progbits
