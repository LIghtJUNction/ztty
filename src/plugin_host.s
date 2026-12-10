# Nonblocking, bounded supervision of an opt-in native text plugin. The process
# group, byte framing and deadline belong to the host, outside plugin code.
.section .text
.global plugin_job_start,plugin_job_step,plugin_job_cancel,plugin_utf8
.global plugin_job_fd,plugin_job_events,plugin_job_deadline
.global plugin_result,plugin_result_length,plugin_error

plugin_utf8:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    jz 3f
    mov %rbx,%rdi
    mov %r12,%rsi
    call mcp_json_utf8_decode
    test %ecx,%ecx
    jz 4f
    add %rdx,%rbx
    sub %rdx,%r12
    jmp 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

plugin_job_start: # path, operation0check/1run, input, inputlength ->0/-errno
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $160,%rsp
    cmpl $0,ph_pid(%rip)
    jne .Lph_busy
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %rdx,%r13
    mov %rcx,%r14
    movl $0,ph_state(%rip)
    movq $0,plugin_result(%rip)
    movq $0,plugin_result_length(%rip)
    movq $0,plugin_error(%rip)
    movq $0,ph_received(%rip)
    movq $0,ph_written(%rip)
    movl $0,ph_eof(%rip)
    movl $0,ph_shutdown(%rip)
    movl $-1,ph_library_fd(%rip)
    movl $-1,ph_worker_fd(%rip)
    movl $-1,ph_peer_fd(%rip)
    movl $-1,ph_null_fd(%rip)
    movl $-1,ph_directory_fd(%rip)
    movl $-1,plugin_job_fd(%rip)
    cmp $1,%r12d
    ja .Lph_argument
    cmp $1048576,%r14
    ja .Lph_input_large
    mov %r13,%rdi
    mov %r14,%rsi
    call plugin_utf8
    test %eax,%eax
    js .Lph_input_utf8
    test %rbx,%rbx
    jz .Lph_argument
    cmpb $'/',(%rbx)
    jne .Lph_argument
    mov %rbx,%rdi
    call str_len
    cmp $4096,%rax
    ja .Lph_argument
    mov %rax,%r15
    mov %rbx,%rdi
    mov %r15,%rsi
    call plugin_utf8
    test %eax,%eax
    js .Lph_argument
    xor %ecx,%ecx
1:  cmp %r15,%rcx
    jae 2f
    movzbl (%rbx,%rcx),%eax
    cmp $32,%eax
    jb .Lph_argument
    cmp $127,%eax
    je .Lph_argument
    cmp $0xc2,%eax
    jne 11f
    movzbl 1(%rbx,%rcx),%eax
    sub $0x80,%eax
    cmp $31,%eax
    jbe .Lph_argument
11: inc %rcx
    jmp 1b
2:  mov $257,%eax
    mov $-100,%edi
    mov %rbx,%rsi
    mov $0x80800,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    js .Lph_load_error
    mov %eax,%edi
    call ph_above
    test %eax,%eax
    js .Lph_start_system
    mov %eax,ph_library_fd(%rip)
    mov %eax,%edi
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %eax,%eax
    js .Lph_load_error
    mov 24(%rsp),%eax
    and $0xf000,%eax
    cmp $0x8000,%eax
    jne .Lph_load_error
    mov ph_library_fd(%rip),%edi
    mov %rbx,%rsi
    call plugin_loader_prepare
    test %eax,%eax
    js .Lph_load_error
    mov %eax,%edi
    call ph_above
    test %eax,%eax
    js .Lph_start_system
    mov %eax,ph_directory_fd(%rip)
    mov $319,%eax
    lea ph_memfd_name(%rip),%rdi
    mov $3,%esi
    syscall
    test %eax,%eax
    js .Lph_start_system
    mov %eax,%edi
    call ph_above
    test %eax,%eax
    js .Lph_start_system
    mov %eax,ph_worker_fd(%rip)
    mov %eax,%edi
    lea plugin_worker_bytes(%rip),%rsi
    lea plugin_worker_end(%rip),%rdx
    sub %rsi,%rdx
    call write_all
    test %eax,%eax
    js .Lph_start_system
    mov ph_worker_fd(%rip),%edi
    mov $1033,%esi
    mov $15,%edx
    mov $72,%eax
    syscall
    test %eax,%eax
    js .Lph_start_system
    mov $53,%eax
    mov $1,%edi
    mov $0x80001,%esi
    xor %edx,%edx
    lea ph_sockets(%rip),%r10
    syscall
    test %eax,%eax
    js .Lph_start_system
    mov ph_sockets(%rip),%edi
    call ph_above
    mov %eax,plugin_job_fd(%rip)
    mov ph_sockets+4(%rip),%edi
    call ph_above
    mov %eax,ph_peer_fd(%rip)
    cmpl $0,plugin_job_fd(%rip)
    jl .Lph_start_system
    test %eax,%eax
    js .Lph_start_system
    mov plugin_job_fd(%rip),%edi
    mov $4,%esi
    mov $0x800,%edx
    mov $72,%eax
    syscall
    test %eax,%eax
    js .Lph_start_system
    mov $257,%eax
    mov $-100,%edi
    lea ph_devnull(%rip),%rsi
    mov $0x80002,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    js .Lph_start_system
    mov %eax,%edi
    call ph_above
    test %eax,%eax
    js .Lph_start_system
    mov %eax,ph_null_fd(%rip)
    lea ph_input+8(%rip),%rdi
    mov %r13,%rsi
    mov %r14,%rcx
    rep movsb
    movl $0x3150545a,ph_input(%rip)
    mov %r14d,ph_input+4(%rip)
    add $8,%r14
    mov %r14,ph_input_length(%rip)
    # Inherit ordinary user environment, excluding loader-control overrides.
    lea ph_preload(%rip),%rax
    mov %rax,ph_environment(%rip)
    mov process_env(%rip),%rbx
    lea ph_environment+8(%rip),%r13
    xor %r14d,%r14d
    mov plugin_loader_environment(%rip),%rax
    test %rax,%rax
    jz 3f
    mov %rax,(%r13)
    add $8,%r13
    inc %r14d
3:  mov (%rbx),%rax
    test %rax,%rax
    jz 5f
    add $8,%rbx
    cmpw $0x444c,(%rax)
    jne 4f
    cmpb $'_',2(%rax)
    je 3b
4:  cmp $8190,%r14d
    jae .Lph_argument
    mov %rax,(%r13)
    add $8,%r13
    inc %r14d
    jmp 3b
5:  movq $0,(%r13)
    lea ph_worker_name(%rip),%rax
    mov %rax,ph_argv(%rip)
    lea ph_check(%rip),%rax
    test %r12d,%r12d
    jz 6f
    lea ph_run(%rip),%rax
6:  mov %rax,ph_argv+8(%rip)
    mov $39,%eax
    syscall
    mov %eax,ph_parent_pid(%rip)
    lea ph_parent_text+15(%rip),%rsi
    movb $0,(%rsi)
    mov $10,%ecx
7:  xor %edx,%edx
    div %ecx
    add $'0',%dl
    dec %rsi
    mov %dl,(%rsi)
    test %eax,%eax
    jnz 7b
    mov %rsi,ph_argv+16(%rip)
    movq $0,ph_argv+24(%rip)
    call monotonic_ms
    add $2000,%rax
    mov %rax,plugin_job_deadline(%rip)
    mov $57,%eax
    syscall
    test %eax,%eax
    js .Lph_start_system
    jz ph_child
    mov %eax,ph_pid(%rip)
    mov %eax,%edi
    mov %eax,%esi
    mov $109,%eax
    syscall
    lea ph_peer_fd(%rip),%rdi
    call ph_close
    lea ph_library_fd(%rip),%rdi
    call ph_close
    lea ph_worker_fd(%rip),%rdi
    call ph_close
    lea ph_null_fd(%rip),%rdi
    call ph_close
    lea ph_directory_fd(%rip),%rdi
    call ph_close
    movl $5,plugin_job_events(%rip)
    movl $1,ph_state(%rip)
    xor %eax,%eax
    jmp .Lph_start_return
.Lph_busy:
    mov $-16,%eax
    jmp .Lph_start_return
.Lph_argument:
    lea ph_argument_error(%rip),%rax
    jmp .Lph_start_error
.Lph_input_large:
    lea ph_input_large_error(%rip),%rax
    jmp .Lph_start_error
.Lph_input_utf8:
    lea ph_input_utf8_error(%rip),%rax
    jmp .Lph_start_error
.Lph_load_error:
    lea ph_load_message(%rip),%rax
    jmp .Lph_start_error
.Lph_start_system:
    lea ph_system_error(%rip),%rax
.Lph_start_error:
    mov %rax,plugin_error(%rip)
    call ph_close_prepared
    mov $-22,%eax
.Lph_start_return:
    add $160,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Fork child; all limits apply before executing library constructors.
ph_child:
    xor %edi,%edi
    xor %esi,%esi
    mov $109,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov $157,%eax
    mov $1,%edi
    mov $9,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    xor %r8d,%r8d
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov $110,%eax
    syscall
    cmp ph_parent_pid(%rip),%eax
    jne .Lph_child_fail
    mov $14,%eax
    mov $2,%edi
    lea ph_empty_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $13,%eax
    mov $14,%edi
    lea ph_default_action(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $37,%eax
    mov $3,%edi
    syscall
    lea ph_limits(%rip),%rbx
    mov $4,%r12d
1:  mov (%rbx),%edi
    lea 8(%rbx),%rsi
    mov $160,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    add $24,%rbx
    dec %r12d
    jnz 1b
    mov ph_peer_fd(%rip),%edi
    xor %esi,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov ph_peer_fd(%rip),%edi
    mov $1,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov ph_null_fd(%rip),%edi
    mov $2,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov ph_library_fd(%rip),%edi
    mov $3,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov ph_worker_fd(%rip),%edi
    mov $4,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov $4,%edi
    mov $2,%esi
    mov $1,%edx
    mov $72,%eax
    syscall
    mov ph_directory_fd(%rip),%edi
    mov $5,%esi
    mov $33,%eax
    syscall
    test %eax,%eax
    js .Lph_child_fail
    mov $436,%eax
    mov $6,%edi
    mov $-1,%esi
    xor %edx,%edx
    syscall
    cmp $-38,%eax
    je .Lph_close_fallback
    test %eax,%eax
    js .Lph_child_fail
    jmp .Lph_exec
.Lph_close_fallback:
    mov $6,%ebx
2:  mov %ebx,%edi
    mov $3,%eax
    syscall
    inc %ebx
    cmp $65536,%ebx
    jb 2b
.Lph_exec:
    mov $322,%eax
    mov $4,%edi
    lea ph_empty(%rip),%rsi
    lea ph_argv(%rip),%rdx
    lea ph_environment(%rip),%r10
    mov $0x1000,%r8d
    syscall
.Lph_child_fail:
    mov $231,%eax
    mov $126,%edi
    syscall
    ud2

ph_above: # Move each prepared FD above stdio and fixed launch descriptors.
    push %rbx
    mov %edi,%ebx
    mov $72,%eax
    mov $1030,%esi
    mov $10,%edx
    syscall
    push %rax
    mov %ebx,%edi
    mov $3,%eax
    syscall
    pop %rax
    pop %rbx
    ret
ph_close:
    mov (%rdi),%eax
    movl $-1,(%rdi)
    test %eax,%eax
    js 1f
    mov %eax,%edi
    mov $3,%eax
    syscall
1:  ret
ph_close_prepared:
    sub $8,%rsp
    lea plugin_job_fd(%rip),%rdi
    call ph_close
    lea ph_peer_fd(%rip),%rdi
    call ph_close
    lea ph_library_fd(%rip),%rdi
    call ph_close
    lea ph_worker_fd(%rip),%rdi
    call ph_close
    lea ph_null_fd(%rip),%rdi
    call ph_close
    lea ph_directory_fd(%rip),%rdi
    call ph_close
    add $8,%rsp
    ret

plugin_job_step:
    push %rbx
    cmpl $1,ph_state(%rip)
    jne .Lph_finished
    call monotonic_ms
    cmp plugin_job_deadline(%rip),%rax
    jae .Lph_timeout
.Lph_send:
    mov ph_written(%rip),%rax
    mov ph_input_length(%rip),%rdx
    sub %rax,%rdx
    jz .Lph_half_close
    lea ph_input(%rip),%rsi
    add %rax,%rsi
    mov plugin_job_fd(%rip),%edi
    mov $0x4040,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $44,%eax
    syscall
    cmp $-4,%rax
    je .Lph_send
    cmp $-11,%rax
    je .Lph_receive
    test %rax,%rax
    jle .Lph_abnormal
    add %rax,ph_written(%rip)
    jmp .Lph_send
.Lph_half_close:
    cmpl $0,ph_shutdown(%rip)
    jne .Lph_receive
    mov $48,%eax
    mov plugin_job_fd(%rip),%edi
    mov $1,%esi
    syscall
    movl $1,ph_shutdown(%rip)
    movl $1,plugin_job_events(%rip)
.Lph_receive:
    cmpl $0,ph_eof(%rip)
    jne .Lph_wait
    lea ph_output(%rip),%rsi
    mov ph_received(%rip),%rax
    add %rax,%rsi
    mov $1048589,%edx
    sub %rax,%rdx
    jz .Lph_protocol_bad
    mov plugin_job_fd(%rip),%edi
    mov $0x40,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $45,%eax
    syscall
    cmp $-4,%rax
    je .Lph_receive
    cmp $-11,%rax
    je .Lph_wait
    test %rax,%rax
    js .Lph_abnormal
    jz .Lph_eof
    add %rax,ph_received(%rip)
    cmpq $12,ph_received(%rip)
    jb .Lph_receive
    cmpl $0x3150545a,ph_output(%rip)
    jne .Lph_protocol_bad
    mov ph_output+8(%rip),%eax
    cmp $1048576,%eax
    ja .Lph_protocol_bad
    add $12,%rax
    cmp ph_received(%rip),%rax
    jb .Lph_protocol_bad
    jmp .Lph_receive
.Lph_eof:
    movl $1,ph_eof(%rip)
    lea plugin_job_fd(%rip),%rdi
    call ph_close
    movl $0,plugin_job_events(%rip)
.Lph_wait:
    movl $0,ph_siginfo+16(%rip)
    mov $247,%eax
    mov $1,%edi
    mov ph_pid(%rip),%esi
    lea ph_siginfo(%rip),%rdx
    mov $0x1000005,%r10d
    xor %r8d,%r8d
    syscall
    cmp $-4,%eax
    je .Lph_wait
    test %eax,%eax
    js .Lph_abnormal
    cmpl $0,ph_siginfo+16(%rip)
    je .Lph_pending
    cmpl $0,ph_eof(%rip)
    je .Lph_pending
    cmpl $1,ph_siginfo+8(%rip)
    jne .Lph_abnormal
    cmpl $0,ph_siginfo+24(%rip)
    jne .Lph_abnormal
    cmpq $12,ph_received(%rip)
    jb .Lph_protocol_bad
    cmpl $0x3150545a,ph_output(%rip)
    jne .Lph_protocol_bad
    mov ph_output+8(%rip),%eax
    add $12,%rax
    cmp ph_received(%rip),%rax
    jne .Lph_protocol_bad
    mov ph_output+8(%rip),%esi
    lea ph_output+12(%rip),%rdi
    call plugin_utf8
    test %eax,%eax
    js .Lph_protocol_bad
    cmpl $0,ph_output+4(%rip)
    jne .Lph_worker_error
    lea ph_output+12(%rip),%rax
    mov %rax,plugin_result(%rip)
    mov ph_output+8(%rip),%eax
    mov %rax,plugin_result_length(%rip)
    movl $2,ph_state(%rip)
    call ph_retire
    mov $1,%eax
    jmp .Lph_step_return
.Lph_worker_error:
    mov ph_output+8(%rip),%eax
    cmp $512,%eax
    ja .Lph_protocol_bad
    lea ph_output+12(%rip),%rdx
    movb $0,(%rdx,%rax)
    mov %rdx,plugin_error(%rip)
    jmp .Lph_step_fail
.Lph_timeout:
    lea ph_timeout_error(%rip),%rax
    jmp .Lph_step_error
.Lph_abnormal:
    lea ph_abnormal_error(%rip),%rax
    jmp .Lph_step_error
.Lph_protocol_bad:
    lea ph_protocol_error(%rip),%rax
.Lph_step_error:
    mov %rax,plugin_error(%rip)
.Lph_step_fail:
    movl $3,ph_state(%rip)
    call ph_retire
    mov $-5,%eax
    jmp .Lph_step_return
.Lph_pending:
    xor %eax,%eax
    jmp .Lph_step_return
.Lph_finished:
    mov $1,%eax
    cmpl $2,ph_state(%rip)
    je .Lph_step_return
    mov $-5,%eax
.Lph_step_return:
    pop %rbx
    ret

plugin_job_cancel:
    sub $8,%rsp
    lea ph_cancel_error(%rip),%rax
    mov %rax,plugin_error(%rip)
    movl $3,ph_state(%rip)
    call ph_retire
    add $8,%rsp
    ret

ph_retire:
    push %rbx
    mov ph_pid(%rip),%ebx
    test %ebx,%ebx
    jle 3f
    # Keep the unreaped leader identity until its whole process group is stopped.
    mov %ebx,%edi
    neg %edi
    mov $9,%esi
    mov $62,%eax
    syscall
    mov %ebx,%edi
    mov $9,%esi
    mov $62,%eax
    syscall
1:  mov $61,%eax
    mov %ebx,%edi
    lea ph_wait_status(%rip),%rsi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp $-4,%eax
    je 1b
3:  movl $0,ph_pid(%rip)
    lea plugin_job_fd(%rip),%rdi
    call ph_close
    movl $0,plugin_job_events(%rip)
    movq $0,plugin_job_deadline(%rip)
    pop %rbx
    ret

.section .rodata
ph_memfd_name: .asciz "ztty-text-worker"
ph_devnull: .asciz "/dev/null"
ph_worker_name: .asciz "ztty-plugin-worker"
ph_check: .asciz "0"
ph_run: .asciz "1"
ph_preload: .asciz "LD_PRELOAD=/proc/self/fd/3"
ph_empty: .asciz ""
ph_argument_error: .asciz "extension needs an absolute UTF-8 library path"
ph_input_large_error: .asciz "extension input exceeds 1 MiB"
ph_input_utf8_error: .asciz "extension input must be UTF-8"
ph_load_message: .asciz "cannot load extension"
ph_system_error: .asciz "cannot prepare extension worker"
ph_timeout_error: .asciz "extension timed out"
ph_abnormal_error: .asciz "extension exited abnormally"
ph_protocol_error: .asciz "invalid extension response"
ph_cancel_error: .asciz "extension cancelled"
.balign 8
ph_empty_mask: .quad 0
ph_default_action: .quad 0,0,0,0
ph_limits:
    .quad 0,1,1
    .quad 4,0,0
    .quad 7,64,64
    .quad 9,268435456,268435456
.section .data
plugin_job_fd: .long -1
ph_library_fd: .long -1
ph_worker_fd: .long -1
ph_peer_fd: .long -1
ph_null_fd: .long -1
ph_directory_fd: .long -1
.section .bss
.balign 16
plugin_job_events: .skip 4
ph_pid: .skip 4
ph_parent_pid: .skip 4
ph_state: .skip 4
ph_eof: .skip 4
ph_shutdown: .skip 4
ph_sockets: .skip 8
ph_wait_status: .skip 4
.balign 8
plugin_job_deadline: .skip 8
plugin_result: .skip 8
plugin_result_length: .skip 8
plugin_error: .skip 8
ph_input_length: .skip 8
ph_written: .skip 8
ph_received: .skip 8
ph_argv: .skip 32
ph_parent_text: .skip 16
ph_siginfo: .skip 128
ph_environment: .skip 65536
ph_input: .skip 1048584
ph_output: .skip 1048590
.section .note.GNU-stack,"",@progbits
