.include "session.inc"
.include "reload.inc"
.include "session_view.inc"
.section .text
.global rl_snapshot_header,rl_decode,session_reload_internal

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
rl_snapshot_header: # kind1broker/2worker/3native view ->sealed FD/-errno
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %edi,%r12d
    mov %rsi,%r13
    lea rl_header(%rip),%rdi
    xor %eax,%eax
    mov $RL_HEADER/8,%ecx
    rep stosq
    movabs $0x3130444c5254545a,%rax
    mov %rax,rl_header(%rip)
    mov %r12d,rl_header+RL_KIND(%rip)
    movl $RL_HEADER,rl_header+12(%rip)
    mov $39,%eax
    syscall
    mov %eax,rl_header+RL_PID(%rip)
    mov session_registry_fd(%rip),%eax
    mov %eax,rl_header+RL_REGISTRY(%rip)
    mov session_registry(%rip),%rax
    mov R_PID(%rax),%eax
    mov %eax,rl_header+RL_BROKER(%rip)
    movl $-1,rl_header+RL_LISTENER(%rip)
    movl $-1,rl_header+RL_SLOT(%rip)
    cmp $1,%r12d
    jne 1f
    mov session_listener(%rip),%eax
    mov %eax,rl_header+RL_LISTENER(%rip)
    mov session_broker_signal_fd(%rip),%eax
    mov %eax,rl_header+RL_SIGNAL(%rip)
    jmp 2f
1:  cmp $3,%r12d
    je .Lrs_view_header
    mov %r13,%rax
    sub session_registry(%rip),%rax
    sub $REGISTRY_HEADER,%rax
    shr $20,%rax
    cmp $SESSION_MAX,%rax
    jae .Lrs_bad
    mov %eax,rl_header+RL_SLOT(%rip)
    mov pty_signal_fd(%rip),%eax
    mov %eax,rl_header+RL_SIGNAL(%rip)
    mov term_ui_host_enabled(%rip),%eax
    mov %eax,rl_header+RL_UI_HOST(%rip)
    mov S_ID(%r13),%rax
    mov %rax,rl_header+RL_ID(%rip)
    movq $RL_HEADER,rl_header+80(%rip)
    jmp 2f
.Lrs_view_header:
    mov session_workspace_fd(%rip),%eax
    mov %eax,rl_header+RL_LISTENER(%rip)
    movl $-1,rl_header+RL_SIGNAL(%rip)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,rl_header+RL_ID(%rip)
    movq $RL_HEADER,rl_header+80(%rip)
2:  mov $319,%eax
    lea rl_snapshot_name(%rip),%rdi
    mov $3,%esi
    syscall
    test %eax,%eax
    js .Lrs_return
    mov %eax,%ebx
    mov %eax,%edi
    lea rl_header(%rip),%rsi
    mov $RL_HEADER,%edx
    call write_all
    test %eax,%eax
    js .Lrs_close
    cmp $1,%r12d
    je 3f
    cmp $3,%r12d
    je .Lrs_view_body
    mov %ebx,%edi
    call pty_state_write
    test %eax,%eax
    js .Lrs_close
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    test %rax,%rax
    js .Lrs_close
    mov %rax,rl_header+RL_TERM_OFFSET(%rip)
    mov %ebx,%edi
    call term_checkpoint_export
    test %rax,%rax
    js .Lrs_close
    jmp 3f
.Lrs_view_body:
    mov %ebx,%edi
    call config_state_write
    test %eax,%eax
    js .Lrs_close
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    test %rax,%rax
    js .Lrs_close
    mov %rax,rl_header+RL_TERM_OFFSET(%rip)
    mov %ebx,%edi
    call session_workspace_state_write
    test %eax,%eax
    js .Lrs_close
3:  mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    test %rax,%rax
    js .Lrs_close
    cmp $RL_MAX_BYTES,%rax
    ja .Lrs_large
    mov %rax,rl_header+RL_TOTAL(%rip)
    mov $18,%eax
    mov %ebx,%edi
    lea rl_header(%rip),%rsi
    mov $RL_HEADER,%edx
    xor %r10d,%r10d
    syscall
    cmp $RL_HEADER,%eax
    jne .Lrs_io
    mov %ebx,%edi
    call rl_seal
    test %eax,%eax
    js .Lrs_close
    mov %ebx,%eax
    jmp .Lrs_return
.Lrs_large:
    mov $-27,%eax
    jmp .Lrs_close
.Lrs_io:
    mov $-5,%eax
.Lrs_close:
    mov %eax,%r14d
    mov %ebx,%edi
    mov $3,%eax
    syscall
    mov %r14d,%eax
    jmp .Lrs_return
.Lrs_bad:
    mov $-22,%eax
.Lrs_return:
    add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Decode a complete sealed checkpoint before a validator emits its receipt.
# Actual restore also verifies the original kernel process identity.
rl_decode: # checkpointfd,restore0/1 ->kind1/2 ornegative
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $160,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    mov $72,%eax
    mov $1034,%esi
    syscall
    test %eax,%eax
    js .Lrd_bad
    and $15,%eax
    cmp $15,%eax
    jne .Lrd_bad
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $2,%edx
    syscall
    cmp $RL_HEADER,%rax
    jb .Lrd_bad
    cmp $RL_MAX_BYTES,%rax
    ja .Lrd_bad
    mov %rax,%r13
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    xor %edx,%edx
    syscall
    mov %ebx,%edi
    lea rl_header(%rip),%rsi
    mov $RL_HEADER,%edx
    call rl_read_exact
    test %eax,%eax
    js .Lrd_bad
    movabs $0x3130444c5254545a,%rax
    cmp rl_header(%rip),%rax
    jne .Lrd_bad
    cmpl $RL_HEADER,rl_header+12(%rip)
    jne .Lrd_bad
    cmp rl_header+RL_TOTAL(%rip),%r13
    jne .Lrd_bad
    cmpl $0,rl_header+52(%rip)
    jne .Lrd_bad
    cmpq $0,rl_header+64(%rip)
    jne .Lrd_bad
    cmpq $0,rl_header+72(%rip)
    jne .Lrd_bad
    lea rl_header+96(%rip),%rdi
    mov $4,%ecx
1:  cmpq $0,(%rdi)
    jne .Lrd_bad
    add $8,%rdi
    dec %ecx
    jnz 1b
    mov rl_header+RL_KIND(%rip),%r15d
    lea -1(%r15),%eax
    cmp $2,%eax
    ja .Lrd_bad
    mov $39,%eax
    test %r12d,%r12d
    jnz 2f
    mov $110,%eax
2:  syscall
    cmp rl_header+RL_PID(%rip),%eax
    jne .Lrd_bad
    cmpl $3,rl_header+RL_REGISTRY(%rip)
    jl .Lrd_bad
    mov rl_header+RL_REGISTRY(%rip),%edi
    mov %edi,session_registry_fd(%rip)
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %eax,%eax
    js .Lrd_bad
    cmpq $REGISTRY_SIZE,48(%rsp)
    jne .Lrd_bad
    mov $9,%eax
    xor %edi,%edi
    mov $REGISTRY_SIZE,%esi
    mov $1,%edx
    test %r12d,%r12d
    jz 3f
    mov $3,%edx
3:  mov $1,%r10d
    mov session_registry_fd(%rip),%r8d
    xor %r9d,%r9d
    syscall
    cmp $-4095,%rax
    jae .Lrd_bad
    mov %rax,%r14
    mov %rax,session_registry(%rip)
    movabs $0x315353455954545a,%rdx
    cmp R_MAGIC(%r14),%rdx
    jne .Lrd_bad
    cmpl $1,R_VERSION(%r14)
    jne .Lrd_bad
    mov rl_header+RL_BROKER(%rip),%eax
    cmp R_PID(%r14),%eax
    jne .Lrd_bad
    cmpl $1,rl_header+RL_UI_HOST(%rip)
    ja .Lrd_bad
    cmp $1,%r15d
    je .Lrd_broker
    cmp $3,%r15d
    je .Lrd_view
    cmpl $-1,rl_header+RL_LISTENER(%rip)
    jne .Lrd_bad
    mov rl_header+RL_SLOT(%rip),%eax
    cmp $SESSION_MAX,%eax
    jae .Lrd_bad
    shl $20,%rax
    lea REGISTRY_HEADER(%r14,%rax),%r14
    mov %r14,session_worker_slot(%rip)
    cmpl $2,S_USED(%r14)
    jne .Lrd_bad
    mov rl_header+RL_PID(%rip),%eax
    cmp S_WORKER(%r14),%eax
    jne .Lrd_bad
    mov rl_header+RL_ID(%rip),%rax
    cmp S_ID(%r14),%rax
    jne .Lrd_bad
    mov %r14,%rdi
    call session_completion_restore
    test %eax,%eax
    js .Lrd_bad
    cmpq $RL_HEADER,rl_header+80(%rip)
    jne .Lrd_bad
    mov %ebx,%edi
    call pty_state_read
    test %eax,%eax
    js .Lrd_bad
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    cmp rl_header+RL_TERM_OFFSET(%rip),%rax
    jne .Lrd_bad
    mov child_pid(%rip),%eax
    cmp S_CHILD(%r14),%eax
    jne .Lrd_bad
    mov pty_signal_fd(%rip),%eax
    cmp rl_header+RL_SIGNAL(%rip),%eax
    jne .Lrd_bad
    mov $2,%edi
    mov $2,%esi
    call term_init
    test %eax,%eax
    js .Lrd_bad
    mov %ebx,%edi
    call term_checkpoint_import
    test %eax,%eax
    js .Lrd_bad
    mov rl_header+RL_UI_HOST(%rip),%eax
    mov %eax,term_ui_host_enabled(%rip)
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    cmp rl_header+RL_TOTAL(%rip),%rax
    jne .Lrd_bad
    jmp .Lrd_success
.Lrd_view:
    cmpl $-1,rl_header+RL_SLOT(%rip)
    jne .Lrd_bad
    cmpl $-1,rl_header+RL_SIGNAL(%rip)
    jne .Lrd_bad
    cmpl $3,rl_header+RL_LISTENER(%rip)
    jl .Lrd_bad
    cmpq $RL_HEADER,rl_header+80(%rip)
    jne .Lrd_bad
    mov rl_header+RL_PID(%rip),%edi
    call session_process_start
    cmp rl_header+RL_ID(%rip),%rax
    jne .Lrd_bad
    mov %ebx,%edi
    call config_state_read
    test %eax,%eax
    js .Lrd_bad
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    cmp rl_header+RL_TERM_OFFSET(%rip),%rax
    jne .Lrd_bad
    mov %ebx,%edi
    mov %r12d,%esi
    call session_workspace_state_read
    test %eax,%eax
    js .Lrd_bad
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    mov $1,%edx
    syscall
    cmp rl_header+RL_TOTAL(%rip),%rax
    jne .Lrd_bad
    jmp .Lrd_success
.Lrd_broker:
    cmpq $RL_HEADER,rl_header+RL_TOTAL(%rip)
    jne .Lrd_bad
    cmpq $0,rl_header+RL_TERM_OFFSET(%rip)
    jne .Lrd_bad
    cmpq $0,rl_header+80(%rip)
    jne .Lrd_bad
    cmpl $-1,rl_header+RL_SLOT(%rip)
    jne .Lrd_bad
    mov rl_header+RL_PID(%rip),%eax
    cmp R_PID(%r14),%eax
    jne .Lrd_bad
    mov rl_header+RL_LISTENER(%rip),%eax
    cmp $3,%eax
    jl .Lrd_bad
    cmp R_LISTEN_FD(%r14),%eax
    jne .Lrd_bad
    mov %eax,session_listener(%rip)
    mov rl_header+RL_SIGNAL(%rip),%eax
    cmp $3,%eax
    jl .Lrd_bad
    mov %eax,session_broker_signal_fd(%rip)
.Lrd_success:
    mov %r15d,%eax
    jmp .Lrd_return
.Lrd_bad:
    mov $-22,%eax
.Lrd_return:
    add $160,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Intercept internal entry points before normal command or display setup.
.popsection # optional function placement
session_reload_internal:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    cmp $2,%r12
    jb .Lrx_unhandled
    mov 8(%r13),%rdi
    lea rx_probe(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lrx_probe
    mov 8(%r13),%rdi
    lea rx_validate(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lrx_validate
    mov 8(%r13),%rdi
    lea rx_restore(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lrx_unhandled
    cmp $3,%r12
    jne .Lrx_bad
    mov 16(%r13),%rdi
    call rx_fd
    test %eax,%eax
    js .Lrx_bad
    mov %eax,%ebx
    mov %eax,%edi
    mov $1,%esi
    call rl_decode
    test %eax,%eax
    js .Lrx_bad
    mov %eax,%r15d
    mov session_registry_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrx_bad
    cmp $1,%r15d
    je .Lrx_broker
    cmp $3,%r15d
    je .Lrx_view
    mov session_worker_slot(%rip),%r12
    mov %ebx,S_RELOAD_FD(%r12)
    movl $-1,S_RELOAD_TARGET(%r12)
    movl $-1,S_FRAME_FD(%r12)
    movl $-1,S_CHECKPOINT_FD(%r12)
    mov S_COMPLETION_FD(%r12),%edi
    cmp $3,%edi
    jl 3f
    mov $1,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrx_bad
3:
    movl $2,S_RELOAD_PHASE(%r12)
    mov %ebx,%edi
    mov $1,%esi
    call rl_fd_flag
    mov %r12,%rdi
    xor %esi,%esi
    call session_worker_complete
    call session_reload_worker_gate
    call pty_resume
    mov session_worker_slot(%rip),%rbx
    jmp session_worker_finish
.Lrx_view:
    call session_address_init
    test %eax,%eax
    js .Lrx_bad
    mov %ebx,%edi
    call session_reload_view_restored
    jmp .Lrx_return
.Lrx_broker:
    mov session_listener(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_broker_signal_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov %ebx,%edi
    mov $3,%eax
    syscall
    call session_address_init
    test %eax,%eax
    js .Lrx_bad
    call session_reload_broker_restored
    jmp session_broker_resume
.Lrx_probe:
    cmp $4,%r12
    jne .Lrx_bad
    mov 16(%r13),%rdi
    call rx_fd
    test %eax,%eax
    js .Lrx_bad
    mov %eax,%ebx
    mov 24(%r13),%r14
    jmp .Lrx_receipt
.Lrx_validate:
    cmp $5,%r12
    jne .Lrx_bad
    mov 16(%r13),%rdi
    call rx_fd
    test %eax,%eax
    js .Lrx_bad
    mov %eax,%r15d
    mov 24(%r13),%rdi
    call rx_fd
    test %eax,%eax
    js .Lrx_bad
    mov %eax,%ebx
    cmp %r15d,%ebx
    je .Lrx_bad
    mov 32(%r13),%r14
    mov %r15d,%edi
    xor %esi,%esi
    call rl_decode
    test %eax,%eax
    js .Lrx_bad
.Lrx_receipt:
    mov %r14,%rdi
    call str_len
    cmp $32,%rax
    jne .Lrx_bad
    xor %ecx,%ecx
1:  movzbl (%r14,%rcx),%eax
    sub $'0',%eax
    cmp $9,%eax
    jbe 2f
    sub $49,%eax
    cmp $5,%eax
    ja .Lrx_bad
2:  inc %ecx
    cmp $32,%ecx
    jb 1b
    lea rx_receipt(%rip),%rdi
    lea rx_validated(%rip),%rsi
    mov $8,%ecx
    rep movsb
    mov %r14,%rsi
    mov $32,%ecx
    rep movsb
    mov %ebx,%edi
    lea rx_receipt(%rip),%rsi
    mov $40,%edx
    call write_all
    test %eax,%eax
    js .Lrx_bad
    xor %eax,%eax
    jmp .Lrx_return
.Lrx_bad:
    mov $1,%eax
    jmp .Lrx_return
.Lrx_unhandled:
    mov $-1,%eax
.Lrx_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
rx_fd:
    sub $8,%rsp
    call parse_uint
    cmp $3,%rax
    jb 1f
    cmp $2147483647,%rax
    ja 1f
    cmpb $0,(%rdx)
    jne 1f
    add $8,%rsp
    ret
1:  mov $-22,%eax
    add $8,%rsp
    ret
.popsection # optional function placement
.section .rodata
rl_snapshot_name: .asciz "ztty-reload-state"
rx_probe: .asciz "__reload-probe"
rx_validate: .asciz "__reload-validate"
rx_restore: .asciz "__reload-restore"
rx_validated: .ascii "ZTYVAL01"
.section .bss
rx_receipt: .skip 40
.section .note.GNU-stack,"",@progbits
