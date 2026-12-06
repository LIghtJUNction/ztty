# Versioned executable handoff uses sealed memfds and an explicit validation
# receipt. A zero exit from an unrelated executable is never accepted.
.include "session.inc"
.include "reload.inc"
.section .text
.global rl_pin_image,rl_probe,rl_exec,rl_read_exact,rl_fd_flag,rl_error_code
.global rl_header,rl_nonce,rl_seal,rl_snapshot_header,rl_decode

rl_fd_flag: # fd, FD_CLOEXEC value
    mov %esi,%edx
    mov $2,%esi
    mov $72,%eax
    syscall
    ret
rl_seal:
    mov $1033,%esi
    mov $15,%edx
    mov $72,%eax
    syscall
    ret
rl_read_exact:
    test %rdx,%rdx
    jz 3f
1:  xor %eax,%eax
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%eax
    je 1b
    test %eax,%eax
    jnz 4f
    mov $-5,%eax
    ret
2:  add %rax,%rsi
    sub %rax,%rdx
    jnz 1b
3:  xor %eax,%eax
4:  ret
rl_pin_image: # absolute path ->sealed executable memfd/-errno
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $152,%rsp
    mov $-1,%ebx
    mov $-1,%r12d
    movl $1,rl_error_code(%rip)
    test %rdi,%rdi
    jz .Lri_bad
    cmpb $'/',(%rdi)
    jne .Lri_bad
    mov %rdi,%r13
    call str_len
    cmp $4095,%rax
    ja .Lri_bad
    mov $257,%eax
    mov $-100,%edi
    mov %r13,%rsi
    mov $0x80800,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    js .Lri_return
    mov %eax,%ebx
    movl $2,rl_error_code(%rip)
    mov %eax,%edi
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %eax,%eax
    js .Lri_bad
    mov 24(%rsp),%eax
    and $0xf000,%eax
    cmp $0x8000,%eax
    jne .Lri_bad
    mov 48(%rsp),%r14
    cmp $64,%r14
    jb .Lri_bad
    cmp $16777216,%r14
    ja .Lri_bad
    movl $3,rl_error_code(%rip)
    testl $0111,24(%rsp)
    jz .Lri_bad
    movl $2,rl_error_code(%rip)
    mov %ebx,%edi
    lea rl_copy_buffer(%rip),%rsi
    mov $64,%edx
    call rl_read_exact
    test %eax,%eax
    js .Lri_bad
    lea rl_copy_buffer(%rip),%rdi
    cmpl $0x464c457f,(%rdi)
    jne .Lri_bad
    cmpw $0x0102,4(%rdi)
    jne .Lri_bad
    cmpb $1,6(%rdi)
    jne .Lri_bad
    cmpw $62,18(%rdi)
    jne .Lri_bad
    movzwl 16(%rdi),%eax
    sub $2,%eax
    cmp $1,%eax
    ja .Lri_bad
    cmpw $64,52(%rdi)
    jne .Lri_bad
    cmpw $56,54(%rdi)
    jne .Lri_bad
    mov $319,%eax
    lea rl_image_name(%rip),%rdi
    mov $3,%esi
    syscall
    test %eax,%eax
    js .Lri_bad
    mov %eax,%r12d
    mov %eax,%edi
    lea rl_copy_buffer(%rip),%rsi
    mov $64,%edx
    call write_all
    test %eax,%eax
    js .Lri_bad
    sub $64,%r14
1:  test %r14,%r14
    jz 3f
    mov %r14,%r13
    cmp $65536,%r13
    jbe 2f
    mov $65536,%r13d
2:  mov %ebx,%edi
    lea rl_copy_buffer(%rip),%rsi
    mov %r13,%rdx
    call rl_read_exact
    test %eax,%eax
    js .Lri_bad
    mov %r12d,%edi
    lea rl_copy_buffer(%rip),%rsi
    mov %r13,%rdx
    call write_all
    test %eax,%eax
    js .Lri_bad
    sub %r13,%r14
    jmp 1b
3:  mov %r12d,%edi
    call rl_seal
    test %eax,%eax
    js .Lri_bad
    mov %ebx,%edi
    mov $3,%eax
    syscall
    mov %r12d,%eax
    jmp .Lri_return
.Lri_bad:
    cmp $0,%ebx
    jl 4f
    mov %ebx,%edi
    mov $3,%eax
    syscall
4:  cmp $0,%r12d
    jl 5f
    mov %r12d,%edi
    mov $3,%eax
    syscall
5:  mov $-22,%eax
.Lri_return:
    add $152,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# execveat keeps the exact sealed image selected by the coordinator.
rl_exec: # imagefd,mode0probe/1validate/2restore,checkpointfd,replyfd,nonce*
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8,%r15
    lea rl_program(%rip),%rax
    mov %rax,rl_argv(%rip)
    movq $0,rl_argv+16(%rip)
    movq $0,rl_argv+24(%rip)
    movq $0,rl_argv+32(%rip)
    movq $0,rl_argv+40(%rip)
    lea rl_probe_name(%rip),%rax
    test %r12d,%r12d
    jz 1f
    lea rl_validate_name(%rip),%rax
    cmp $1,%r12d
    je 1f
    lea rl_restore_name(%rip),%rax
1:  mov %rax,rl_argv+8(%rip)
    test %r12d,%r12d
    jz 2f
    mov %r13d,%edi
    lea rl_fd_text(%rip),%rsi
    call session_decimal
    lea rl_fd_text(%rip),%rax
    mov %rax,rl_argv+16(%rip)
    cmp $2,%r12d
    je 4f
    mov %r14d,%edi
    lea rl_fd_text+24(%rip),%rsi
    call session_decimal
    lea rl_fd_text+24(%rip),%rax
    mov %rax,rl_argv+24(%rip)
    mov %r15,rl_argv+32(%rip)
    jmp 4f
2:  mov %r14d,%edi
    lea rl_fd_text(%rip),%rsi
    call session_decimal
    lea rl_fd_text(%rip),%rax
    mov %rax,rl_argv+16(%rip)
    mov %r15,rl_argv+24(%rip)
4:  mov %ebx,%edi
    lea rl_empty(%rip),%rsi
    lea rl_argv(%rip),%rdx
    mov process_env(%rip),%r10
    mov $4096,%r8d
    mov $322,%eax
    syscall
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

rl_probe: # sealed image FD, sealed checkpoint FD or -1 ->0/-EINVAL
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov %edi,%r12d
    mov %esi,%r13d
    mov $318,%eax
    lea rl_random(%rip),%rdi
    mov $16,%esi
    xor %edx,%edx
    syscall
    cmp $16,%eax
    jne .Lrp_bad
    lea rl_random(%rip),%rdi
    lea rl_nonce(%rip),%rsi
    lea rl_digits(%rip),%r8
    mov $16,%ecx
1:  movzbl (%rdi),%eax
    mov %eax,%edx
    shr $4,%eax
    and $15,%edx
    mov (%r8,%rax),%al
    mov %al,(%rsi)
    mov (%r8,%rdx),%al
    mov %al,1(%rsi)
    inc %rdi
    add $2,%rsi
    dec %ecx
    jnz 1b
    movb $0,(%rsi)
    mov $293,%eax
    mov %rsp,%rdi
    mov $0x80800,%esi
    syscall
    test %eax,%eax
    js .Lrp_bad
    mov $57,%eax
    syscall
    test %eax,%eax
    js .Lrp_pipe_fail
    jz .Lrp_child
    mov %eax,%ebx
    mov %eax,%edi
    mov %eax,%esi
    mov $109,%eax
    syscall
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
    mov (%rsp),%eax
    mov %eax,8(%rsp)
    movl $1,12(%rsp)
    mov $7,%eax
    lea 8(%rsp),%rdi
    mov $1,%esi
    mov $2500,%edx
    syscall
    test %eax,%eax
    jle .Lrp_kill
    mov (%rsp),%edi
    lea rl_receipt(%rip),%rsi
    mov $40,%edx
    call rl_read_exact
    test %eax,%eax
    js .Lrp_kill
    movabs $0x31304c415659545a,%rax
    cmp rl_receipt(%rip),%rax
    jne .Lrp_kill
    lea rl_receipt+8(%rip),%rdi
    lea rl_nonce(%rip),%rsi
    mov $32,%ecx
    repe cmpsb
    jne .Lrp_kill
    call monotonic_ms
    lea 1000(%rax),%r14
2:  mov $61,%eax
    mov %ebx,%edi
    lea 16(%rsp),%rsi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    cmp %ebx,%eax
    je 3f
    test %eax,%eax
    js .Lrp_kill
    call monotonic_ms
    cmp %r14,%rax
    jae .Lrp_kill
    mov $5,%edi
    call session_sleep_ms
    jmp 2b
3:  cmpl $0,16(%rsp)
    jne .Lrp_close_bad
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    xor %eax,%eax
    jmp .Lrp_return
.Lrp_kill:
    mov %ebx,%edi
    neg %edi
    mov $9,%esi
    mov $62,%eax
    syscall
    mov %ebx,%edi
    mov $9,%esi
    mov $62,%eax
    syscall
    mov $61,%eax
    mov %ebx,%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
.Lrp_close_bad:
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    jmp .Lrp_bad
.Lrp_pipe_fail:
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
    jmp .Lrp_close_bad
.Lrp_child:
    xor %edi,%edi
    xor %esi,%esi
    mov $109,%eax
    syscall
    mov $37,%eax
    mov $3,%edi
    syscall
    # Per-child CLOEXEC table update; no unrelated terminal descriptors escape.
    mov $436,%eax
    mov $3,%edi
    mov $-1,%esi
    mov $4,%edx
    syscall
    test %eax,%eax
    js .Lrp_child_exit
    mov 4(%rsp),%edi
    xor %esi,%esi
    call rl_fd_flag
    cmp $0,%r13d
    jl 1f
    mov %r13d,%edi
    xor %esi,%esi
    call rl_fd_flag
    mov session_registry_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov session_worker_slot(%rip),%rax
    test %rax,%rax
    jz 2f
    mov S_COMPLETION_FD(%rax),%edi
    cmp $3,%edi
    jl 2f
    xor %esi,%esi
    call rl_fd_flag
2:
    mov session_workspace_fd(%rip),%edi
    cmp $3,%edi
    jl 1f
    xor %esi,%esi
    call rl_fd_flag
1:  mov %r12d,%edi
    xor %esi,%esi
    cmp $0,%r13d
    setge %sil
    mov %r13d,%edx
    mov 4(%rsp),%ecx
    lea rl_nonce(%rip),%r8
    call rl_exec
.Lrp_child_exit:
    mov $127,%edi
    mov $231,%eax
    syscall
    ud2
.Lrp_bad:
    mov $-22,%eax
.Lrp_return:
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
rl_image_name: .asciz "ztty-reload-image"
rl_program: .asciz "ztty"
rl_probe_name: .asciz "__reload-probe"
rl_validate_name: .asciz "__reload-validate"
rl_restore_name: .asciz "__reload-restore"
rl_digits: .ascii "0123456789abcdef"
rl_empty: .byte 0
.section .bss
.balign 16
rl_copy_buffer: .skip 65536
rl_random: .skip 16
rl_nonce: .skip 33
rl_receipt: .skip 40
rl_fd_text: .skip 48
rl_argv: .skip 48
rl_error_code: .skip 4
.balign 16
rl_header: .skip RL_HEADER
.section .note.GNU-stack,"",@progbits
