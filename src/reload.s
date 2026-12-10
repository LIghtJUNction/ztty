.include "session.inc"
.include "reload.inc"
.include "mcp-wire/json.inc"
.section .text
.global session_reload_cli,session_reload_request,session_reload_broker_tick
.global session_reload_worker_command,session_reload_worker_gate,session_reload_broker_restored
.global rl_proc_path,rl_open_pinned,rl_close_word

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
session_reload_cli:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rsi,%rbx
    xor %r12d,%r12d
    cmp $2,%rdi
    je 1f
    cmp $4,%rdi
    jne .Lrc_bad
    mov 16(%rbx),%rdi
    lea rc_binary_option(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lrc_bad
    mov 24(%rbx),%r12
    cmpb $'/',(%r12)
    jne .Lrc_bad
1:  call mcp_json_begin
    lea rc_request(%rip),%rdi
    call mcp_json_z
    test %r12,%r12
    jz 2f
    lea rc_binary_field(%rip),%rdi
    call mcp_json_z
    mov %r12,%rdi
    call mcp_json_quote_z
2:  xor %edi,%edi
    call session_rpc_context
    mov $'}',%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    test %rax,%rax
    jz .Lrc_bad
    mov %rax,%rdi
    call session_cli_print
    jmp .Lrc_return
.Lrc_bad:
    mov $2,%edi
    lea rc_usage(%rip),%rsi
    mov $rc_usage_end-rc_usage,%edx
    call write_all
    mov $1,%eax
.Lrc_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

session_reload_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov $-1,%r12d
    lea rc_binary_key(%rip),%rsi
    call mcp_json_get
    lea rc_self(%rip),%rdi
    test %rax,%rax
    jz 1f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lrr_invalid
    mov J_DATA(%rax),%rdi
    mov J_LENGTH(%rax),%esi
    cmp $4095,%esi
    ja .Lrr_invalid
    xor %ecx,%ecx
0:  cmp %esi,%ecx
    jae 1f
    cmpb $0,(%rdi,%rcx)
    je .Lrr_invalid
    inc %ecx
    jmp 0b
1:  call rl_pin_image
    test %eax,%eax
    js .Lrr_pin_error
    mov %eax,%r12d
    mov session_registry(%rip),%rbx
    lea R_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lrr_busy
    cmpl $0,R_RELOAD(%rbx)
    jne .Lrr_locked_busy
    mov $39,%eax
    syscall
    mov %eax,R_RELOAD_IMAGE_PID(%rbx)
    mov %eax,%edi
    call session_process_start
    test %rax,%rax
    jle .Lrr_locked_busy
    mov %rax,R_RELOAD_IMAGE_START(%rbx)
    mov %r12d,R_RELOAD_IMAGE_FD(%rbx)
    mov R_RELOAD_DONE(%rbx),%r13d
    movl $0,R_RELOAD_ERROR(%rbx)
    movl $0,R_RELOAD_STATUS(%rbx)
    movl $1,R_RELOAD(%rbx)
    lea R_LOCK(%rbx),%rdi
    call session_unlock
    mov R_PID(%rbx),%edi
    mov $12,%esi
    mov $62,%eax
    syscall
    test %eax,%eax
    js .Lrr_busy
    call monotonic_ms
    lea 30000(%rax),%r14
2:  cmp R_RELOAD_DONE(%rbx),%r13d
    jne .Lrr_completed
    lea R_RELOAD_DONE(%rbx),%rdi
    xor %esi,%esi
    mov %r13d,%edx
    lea rc_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r14,%rax
    jb 2b
    jmp .Lrr_busy
.Lrr_completed:
    cmpl $0,R_RELOAD_STATUS(%rbx)
    js .Lrr_shared_error
    call mcp_json_begin
    lea rc_success(%rip),%rdi
    call mcp_json_z
    mov R_PID(%rbx),%edi
    call mcp_json_u64
    lea rc_sessions(%rip),%rdi
    call mcp_json_z
    mov R_RELOAD_COUNT(%rbx),%edi
    call mcp_json_u64
    lea rc_views(%rip),%rdi
    call mcp_json_z
    mov R_RELOAD_VIEWS(%rbx),%edi
    call mcp_json_u64
    lea rc_success_end(%rip),%rdi
    call mcp_json_z
    jmp .Lrr_close
.Lrr_shared_error:
    mov R_RELOAD_ERROR(%rbx),%edi
    jmp .Lrr_error
.Lrr_locked_busy:
    lea R_LOCK(%rbx),%rdi
    call session_unlock
.Lrr_busy:
    mov $5,%edi
    jmp .Lrr_error
.Lrr_invalid:
    mov $2,%edi
    jmp .Lrr_error
.Lrr_pin_error:
    mov rl_error_code(%rip),%edi
.Lrr_error:
    call rl_error_json
.Lrr_close:
    cmp $3,%r12d
    jl 3f
    mov %r12d,%edi
    mov $3,%eax
    syscall
3:  xor %eax,%eax
    add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
rl_error_json:
    push %rbx
    cmp $1,%edi
    jb 1f
    cmp $9,%edi
    jbe 2f
1:  mov $6,%edi
2:  lea rc_errors(%rip),%rax
    mov (%rax,%rdi,8),%rbx
    call mcp_json_begin
    lea rc_error_prefix(%rip),%rdi
    call mcp_json_z
    mov %rbx,%rdi
    call mcp_json_quote_z
    mov $'}',%edi
    call mcp_json_byte
    pop %rbx
    ret

rl_proc_path: # PID,FD ->rl_path*
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    lea rl_path(%rip),%rdi
    lea rc_proc(%rip),%rsi
    mov $6,%ecx
    rep movsb
    mov %ebx,%edi
    lea rl_path+6(%rip),%rsi
    call session_decimal
    lea rl_path+6(%rip),%rdi
    add %rax,%rdi
    movl $0x2f64662f,(%rdi)
    lea 4(%rdi),%rsi
    mov %r12d,%edi
    call session_decimal
    lea rl_path(%rip),%rax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
rl_open_pinned: # path ->sealed read-only imageFD/-errno
    push %rbx
    mov %rdi,%rsi
    mov $-100,%edi
    mov $0x80800,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    test %eax,%eax
    js 2f
    mov %eax,%ebx
    mov %eax,%edi
    mov $1034,%esi
    mov $72,%eax
    syscall
    test %eax,%eax
    js 1f
    and $15,%eax
    cmp $15,%eax
    jne 1f
    mov %ebx,%eax
    jmp 2f
1:  mov %ebx,%edi
    mov $3,%eax
    syscall
    mov $-22,%eax
2:  pop %rbx
    ret

# Called only by the original listener process after SIGUSR2.
session_reload_broker_tick:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov session_registry(%rip),%rbx
    cmpl $1,R_RELOAD(%rbx)
    jne .Lrb_return
    lea R_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lrb_return
    cmpl $1,R_RELOAD(%rbx)
    jne .Lrb_unlock
    movl $2,R_RELOAD(%rbx)
    movl $-1,rb_image(%rip)
    movl $-1,rb_old_image(%rip)
    movl $-1,rb_snapshot(%rip)
    movl $0,R_RELOAD_COUNT(%rbx)
    movl $0,R_RELOAD_VIEWS(%rbx)
    movl $0,rb_locked_count(%rip)
    movl $4,R_RELOAD_ERROR(%rbx)
    mov R_RELOAD_IMAGE_PID(%rbx),%edi
    call session_process_start
    cmp R_RELOAD_IMAGE_START(%rbx),%rax
    jne .Lrb_fail
    mov R_RELOAD_IMAGE_PID(%rbx),%edi
    mov R_RELOAD_IMAGE_FD(%rbx),%esi
    call rl_proc_path
    mov %rax,%rdi
    call rl_open_pinned
    test %eax,%eax
    js .Lrb_fail
    mov %eax,rb_image(%rip)
    mov %eax,%edi
    mov $-1,%esi
    call rl_probe
    test %eax,%eax
    js .Lrb_fail
    lea rc_self(%rip),%rdi
    call rl_pin_image
    test %eax,%eax
    js .Lrb_fail
    mov %eax,rb_old_image(%rip)
    mov rb_image(%rip),%edi
    call rl_views_prepare
    test %eax,%eax
    js .Lrb_fail
    mov $39,%eax
    syscall
    mov %eax,%edi
    mov rb_image(%rip),%esi
    call rl_proc_path
    lea rb_image_path(%rip),%rdi
    mov %rax,%rsi
    mov $64,%edx
    call session_copy_z
    mov $39,%eax
    syscall
    mov %eax,%edi
    mov rb_old_image(%rip),%esi
    call rl_proc_path
    lea rb_old_path(%rip),%rdi
    mov %rax,%rsi
    mov $64,%edx
    call session_copy_z
    call monotonic_ms
    add $20000,%rax
    mov %rax,rb_deadline(%rip)
    movl $6,R_RELOAD_ERROR(%rbx)
    xor %r12d,%r12d
.Lrb_prepare:
    cmp $SESSION_MAX,%r12d
    jae .Lrb_validate_broker
    mov %r12,%rax
    shl $20,%rax
    lea REGISTRY_HEADER(%rbx,%rax),%r13
    cmpl $2,S_USED(%r13)
    jne .Lrb_prepare_next
    call monotonic_ms
    cmp rb_deadline(%rip),%rax
    jae .Lrb_fail
    lea S_LOCK(%r13),%rdi
    call session_lock
    test %eax,%eax
    js .Lrb_fail
    cmpl $2,S_USED(%r13)
    jne .Lrb_unlock_unused
    mov rb_locked_count(%rip),%eax
    lea rb_locked(%rip),%rdx
    mov %r13,(%rdx,%rax,8)
    incl rb_locked_count(%rip)
    incl R_RELOAD_COUNT(%rbx)
    lea S_INPUT(%r13),%rdi
    lea rb_image_path(%rip),%rsi
    mov $64,%edx
    call session_copy_z
    mov %eax,S_LENGTH(%r13)
    movq $0,S_ARG0(%r13)
    mov %r13,%rdi
    mov $SESSION_CMD_RELOAD_PREPARE,%esi
    call rl_worker_request
    test %eax,%eax
    js .Lrb_fail
    jmp .Lrb_prepare_next
.Lrb_unlock_unused:
    lea S_LOCK(%r13),%rdi
    call session_unlock
.Lrb_prepare_next:
    inc %r12d
    jmp .Lrb_prepare
.Lrb_validate_broker:
    mov $1,%edi
    xor %esi,%esi
    call rl_snapshot_header
    test %eax,%eax
    js .Lrb_fail
    mov %eax,rb_snapshot(%rip)
    mov %eax,%esi
    mov rb_image(%rip),%edi
    call rl_probe
    test %eax,%eax
    js .Lrb_fail
    movl $3,R_RELOAD(%rbx)
    xor %r12d,%r12d
.Lrb_commit_worker:
    cmp rb_locked_count(%rip),%r12d
    jae .Lrb_exec
    lea rb_locked(%rip),%rax
    mov (%rax,%r12,8),%r13
    mov %r13,%rdi
    mov $SESSION_CMD_RELOAD_COMMIT,%esi
    call rl_worker_request
    test %eax,%eax
    js .Lrb_rollback
    inc %r12d
    jmp .Lrb_commit_worker
.Lrb_exec:
    call rl_views_commit
    test %eax,%eax
    js .Lrb_rollback
    movl $4,R_RELOAD(%rbx)
    mov session_registry_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrb_rollback
    mov session_listener(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrb_rollback
    mov session_broker_signal_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrb_rollback
    mov rb_snapshot(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrb_rollback
    mov rb_image(%rip),%edi
    mov $2,%esi
    mov rb_snapshot(%rip),%edx
    xor %ecx,%ecx
    xor %r8d,%r8d
    call rl_exec
.Lrb_rollback:
    movl $7,R_RELOAD_ERROR(%rbx)
    mov session_registry_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_listener(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_broker_signal_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    xor %r12d,%r12d
1:  cmp rb_locked_count(%rip),%r12d
    jae .Lrb_fail
    lea rb_locked(%rip),%rax
    mov (%rax,%r12,8),%r13
    cmpl $2,S_RELOAD_PHASE(%r13)
    jne 2f
    lea S_INPUT(%r13),%rdi
    lea rb_old_path(%rip),%rsi
    mov $64,%edx
    call session_copy_z
    mov %eax,S_LENGTH(%r13)
    movq $1,S_ARG0(%r13)
    mov %r13,%rdi
    mov $SESSION_CMD_RELOAD_COMMIT,%esi
    call rl_worker_request
2:  inc %r12d
    jmp 1b
.Lrb_fail:
    xor %r12d,%r12d
1:  cmp rb_locked_count(%rip),%r12d
    jae 3f
    lea rb_locked(%rip),%rax
    mov (%rax,%r12,8),%r13
    cmpl $0,S_RELOAD_PHASE(%r13)
    je 2f
    mov %r13,%rdi
    mov $SESSION_CMD_RELOAD_ABORT,%esi
    call rl_worker_request
2:  lea S_LOCK(%r13),%rdi
    call session_unlock
    inc %r12d
    jmp 1b
3:  mov rb_old_image(%rip),%edi
    call rl_views_abort
    movl $-22,R_RELOAD_STATUS(%rbx)
    movl $0,R_RELOAD(%rbx)
    lock incl R_RELOAD_DONE(%rbx)
    lea R_RELOAD_DONE(%rbx),%rdi
    call session_wake
    lea rb_image(%rip),%rdi
    call rl_close_word
    lea rb_old_image(%rip),%rdi
    call rl_close_word
    lea rb_snapshot(%rip),%rdi
    call rl_close_word
.Lrb_unlock:
    lea R_LOCK(%rbx),%rdi
    call session_unlock
.Lrb_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

session_reload_broker_restored:
    push %rbx
    push %r12
    push %r13
    mov session_registry(%rip),%rbx
    movl $0,R_RELOAD_STATUS(%rbx)
    movl $0,R_RELOAD_ERROR(%rbx)
    movl $0,R_RELOAD(%rbx)
    lea REGISTRY_HEADER(%rbx),%r12
    mov $SESSION_MAX,%r13d
1:  cmpl $0,S_RELOAD_PHASE(%r12)
    je 2f
    lea S_LOCK(%r12),%rdi
    call session_unlock
    lea S_CMD(%r12),%rdi
    call session_wake
2:  add $SESSION_SIZE,%r12
    dec %r13d
    jnz 1b
    lea R_LOCK(%rbx),%rdi
    call session_unlock
    call rl_views_finish
    test %eax,%eax
    jns 3f
    movl $-5,R_RELOAD_STATUS(%rbx)
    movl $9,R_RELOAD_ERROR(%rbx)
3:
    lock incl R_RELOAD_DONE(%rbx)
    lea R_RELOAD_DONE(%rbx),%rdi
    call session_wake
    pop %r13
    pop %r12
    pop %rbx
    ret

# Same protocol as session_request, plus a futex wake for a deliberately parked
# worker whose signalfd is not consumed until the transaction commits.
rl_worker_request:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov S_DONE(%rbx),%r12d
    mov %esi,S_CMD(%rbx)
    lea S_CMD(%rbx),%rdi
    call session_wake
    mov S_WORKER(%rbx),%edi
    mov $10,%esi
    mov $62,%eax
    syscall
    test %eax,%eax
    js 4f
    call monotonic_ms
    lea 5000(%rax),%r13
1:  cmp S_DONE(%rbx),%r12d
    jne 3f
    lea S_DONE(%rbx),%rdi
    xor %esi,%esi
    mov %r12d,%edx
    lea rc_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb 1b
    mov $-110,%eax
    jmp 4f
3:  mov S_STATUS(%rbx),%eax
4:  pop %r13
    pop %r12
    pop %rbx
    ret

session_reload_worker_command:
    push %rbx
    push %r12
    sub $8,%rsp
    mov session_worker_slot(%rip),%rbx
    test %rbx,%rbx
    jz .Lrw_bad
    cmp $SESSION_CMD_RELOAD_PREPARE,%edi
    je .Lrw_prepare
    cmp $SESSION_CMD_RELOAD_COMMIT,%edi
    je .Lrw_commit
    cmp $SESSION_CMD_RELOAD_ABORT,%edi
    jne .Lrw_bad
    call rl_worker_cleanup
    xor %eax,%eax
    jmp .Lrw_return
.Lrw_prepare:
    cmpl $0,S_RELOAD_PHASE(%rbx)
    jne .Lrw_bad
    cmpl $0,S_CLIP_COUNT(%rbx)
    jne .Lrw_busy
    movl $-1,S_RELOAD_FD(%rbx)
    movl $-1,S_RELOAD_TARGET(%rbx)
    call rl_worker_open_target
    test %eax,%eax
    js .Lrw_bad
    mov %eax,S_RELOAD_TARGET(%rbx)
    mov $2,%edi
    mov %rbx,%rsi
    call rl_snapshot_header
    test %eax,%eax
    js .Lrw_cleanup_bad
    mov %eax,S_RELOAD_FD(%rbx)
    mov %eax,%esi
    mov S_RELOAD_TARGET(%rbx),%edi
    call rl_probe
    test %eax,%eax
    js .Lrw_cleanup_bad
    movl $1,S_RELOAD_PHASE(%rbx)
    xor %eax,%eax
    jmp .Lrw_return
.Lrw_commit:
    cmpl $0,S_RELOAD_PHASE(%rbx)
    je .Lrw_bad
    cmpq $0,S_ARG0(%rbx)
    je 1f
    call rl_worker_open_target
    test %eax,%eax
    js .Lrw_bad
    mov %eax,%r12d
    lea S_RELOAD_TARGET(%rbx),%rdi
    call rl_close_word
    mov %r12d,S_RELOAD_TARGET(%rbx)
1:  mov S_RELOAD_FD(%rbx),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov session_registry_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov master_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov pty_signal_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov S_COMPLETION_FD(%rbx),%edi
    cmp $3,%edi
    jl 2f
    xor %esi,%esi
    call rl_fd_flag
    test %eax,%eax
    js .Lrw_exec_failed
2:
    mov S_RELOAD_TARGET(%rbx),%edi
    mov $2,%esi
    mov S_RELOAD_FD(%rbx),%edx
    xor %ecx,%ecx
    xor %r8d,%r8d
    call rl_exec
.Lrw_exec_failed:
    mov S_RELOAD_FD(%rbx),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_registry_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov master_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov pty_signal_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov S_COMPLETION_FD(%rbx),%edi
    cmp $3,%edi
    jl 3f
    mov $1,%esi
    call rl_fd_flag
3:
    jmp .Lrw_bad
.Lrw_cleanup_bad:
    call rl_worker_cleanup
.Lrw_bad:
    mov $-22,%eax
    jmp .Lrw_return
.Lrw_busy:
    mov $-16,%eax
.Lrw_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
rl_worker_open_target:
    cmpl $1,S_LENGTH(%rbx)
    jb 1f
    cmpl $63,S_LENGTH(%rbx)
    ja 1f
    mov S_LENGTH(%rbx),%eax
    cmpb $0,S_INPUT(%rbx,%rax)
    jne 1f
    lea S_INPUT(%rbx),%rdi
    jmp rl_open_pinned
1:  mov $-22,%eax
    ret
rl_close_word:
    mov (%rdi),%eax
    movl $-1,(%rdi)
    cmp $3,%eax
    jl 1f
    mov %eax,%edi
    mov $3,%eax
    syscall
1:  ret
rl_worker_cleanup:
    push %rbx
    mov session_worker_slot(%rip),%rbx
    lea S_RELOAD_FD(%rbx),%rdi
    call rl_close_word
    lea S_RELOAD_TARGET(%rbx),%rdi
    call rl_close_word
    movl $0,S_RELOAD_PHASE(%rbx)
    pop %rbx
    ret

.popsection # optional function placement
session_reload_worker_gate:
    push %rbx
    push %r12
    push %r13
    mov session_worker_slot(%rip),%rbx
    test %rbx,%rbx
    jz .Lrg_done
    cmpl $0,S_RELOAD_PHASE(%rbx)
    je .Lrg_done
    call monotonic_ms
    lea 35000(%rax),%r13
.Lrg_loop:
    mov session_registry(%rip),%r12
    cmpl $0,R_RELOAD(%r12)
    je .Lrg_release
    cmpl $0,S_RELOAD_PHASE(%rbx)
    je .Lrg_done
    mov S_CMD(%rbx),%edi
    cmp $SESSION_CMD_RELOAD_COMMIT,%edi
    je 1f
    cmp $SESSION_CMD_RELOAD_ABORT,%edi
    je 1f
    test %edi,%edi
    jz 2f
    mov $-16,%esi
    mov %rbx,%rdi
    call session_worker_complete
    jmp 2f
1:  call session_reload_worker_command
    mov %eax,%esi
    mov %rbx,%rdi
    call session_worker_complete
    jmp .Lrg_loop
2:  lea S_CMD(%rbx),%rdi
    xor %esi,%esi
    xor %edx,%edx
    lea rc_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb .Lrg_loop
    # A crashed coordinator must not strand a live PTY indefinitely.
.Lrg_release:
    call rl_worker_cleanup
.Lrg_done:
    xor %eax,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
rc_binary_option: .asciz "--binary"
rc_binary_key: .asciz "binary"
rc_request: .asciz "{\"op\":\"reload\""
rc_binary_field: .asciz ",\"binary\":"
rc_success: .asciz "{\"ok\":true,\"result\":{\"reloaded\":true,\"broker_pid\":"
rc_sessions: .asciz ",\"sessions\":"
rc_views: .asciz ",\"views_reloaded\":"
rc_success_end: .asciz ",\"views_preserved\":true}}"
rc_error_prefix: .asciz "{\"ok\":false,\"error\":"
rc_self: .asciz "/proc/self/exe"
rc_proc: .ascii "/proc/"
rc_usage: .ascii "ztty: usage: ztty reload [--binary /absolute/path/to/ztty]\n"
rc_usage_end:
rc_err_open: .asciz "ztty: cannot open reload executable"
rc_err_native: .asciz "ztty: reload target must be a native ztty executable"
rc_err_exec: .asciz "ztty: reload target is not executable"
rc_err_probe: .asciz "ztty: new executable does not support validated runtime reload"
rc_err_busy: .asciz "ztty: runtime reload is busy or its coordinator did not respond"
rc_err_checkpoint: .asciz "ztty: reload checkpoint validation failed; existing sessions retained"
rc_err_restore: .asciz "ztty: executable handoff failed; prior workers were restored"
rc_err_clipboard: .asciz "ztty: finish the active clipboard transaction before runtime reload"
rc_err_view: .asciz "ztty: PTYs reloaded but a native window could not reopen; its sessions remain available"
.balign 8
rc_errors: .quad rc_err_checkpoint,rc_err_open,rc_err_native,rc_err_exec,rc_err_probe,rc_err_busy,rc_err_checkpoint,rc_err_restore,rc_err_clipboard,rc_err_view
rc_wait: .quad 0,100000000
.section .bss
.balign 16
rl_path: .skip 64
rb_image_path: .skip 64
rb_old_path: .skip 64
rb_image: .skip 4
rb_old_image: .skip 4
rb_snapshot: .skip 4
rb_locked_count: .skip 4
rb_locked: .skip 64*8
rb_deadline: .skip 8
.section .note.GNU-stack,"",@progbits
