# Native views join the validated executable transaction before worker locks
# are taken. The original PID/leases survive; display connections are reopened.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "reload.inc"
.section .text
.global rl_views_prepare,rl_views_commit,rl_views_abort,rl_views_finish
.global session_reload_view_tick,session_reload_view_restored,session_reload_view_ready

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
rv_maps_close:
    push %rbx
    xor %ebx,%ebx
1:  cmp rv_count(%rip),%ebx
    jae 2f
    lea rv_maps(%rip),%rax
    mov (%rax,%rbx,8),%rdi
    mov $WM_SIZE,%esi
    mov $11,%eax
    syscall
    inc %ebx
    jmp 1b
2:  movl $0,rv_count(%rip)
    pop %rbx
    ret

rv_collect:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $144,%rsp
    call rv_maps_close
    mov session_registry(%rip),%r12
    add $REGISTRY_HEADER,%r12
    mov $SESSION_MAX,%r13d
1:  cmpl $2,S_USED(%r12)
    jne .Lvc_next
    cmpl $0,S_ATTACH(%r12)
    je .Lvc_next
    cmpl $3,S_WORKSPACE_FD(%r12)
    jl .Lvc_next
    mov S_VIEW_PID(%r12),%r14d
    test %r14d,%r14d
    jle .Lvc_next
    xor %ecx,%ecx
    lea rv_maps(%rip),%rdx
2:  cmp rv_count(%rip),%ecx
    jae 3f
    mov (%rdx,%rcx,8),%rax
    cmp WM_PID(%rax),%r14d
    je .Lvc_next
    inc %ecx
    jmp 2b
3:  mov %r14d,%edi
    call session_process_start
    cmp S_VIEW_START(%r12),%rax
    jne .Lvc_next
    mov %rax,%r15
    mov %r14d,%edi
    mov S_WORKSPACE_FD(%r12),%esi
    call rl_proc_path
    mov %rax,%rsi
    mov $-100,%edi
    mov $0x80002,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    test %eax,%eax
    js .Lvc_bad
    mov %eax,%ebx
    mov %eax,%edi
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %eax,%eax
    js .Lvc_close_bad
    cmpq $WM_SIZE,48(%rsp)
    jne .Lvc_close_bad
    xor %edi,%edi
    mov $WM_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    mov %ebx,%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    mov %rax,(%rsp)
    mov %ebx,%edi
    mov $3,%eax
    syscall
    mov (%rsp),%rax
    cmp $-4095,%rax
    jae .Lvc_bad
    movabs $0x315653575954545a,%rdx
    cmp WM_MAGIC(%rax),%rdx
    jne .Lvc_unmap_bad
    cmp WM_PID(%rax),%r14d
    jne .Lvc_unmap_bad
    cmp WM_START(%rax),%r15
    jne .Lvc_unmap_bad
    mov rv_count(%rip),%ecx
    lea rv_maps(%rip),%rdx
    mov %rax,(%rdx,%rcx,8)
    incl rv_count(%rip)
.Lvc_next:
    add $SESSION_SIZE,%r12
    dec %r13d
    jnz 1b
    xor %eax,%eax
    jmp .Lvc_return
.Lvc_unmap_bad:
    mov %rax,%rdi
    mov $WM_SIZE,%esi
    mov $11,%eax
    syscall
    jmp .Lvc_bad
.Lvc_close_bad:
    mov %ebx,%edi
    mov $3,%eax
    syscall
.Lvc_bad:
    mov $-22,%eax
.Lvc_return:
    add $144,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

rv_request: # mailbox, command ->0/-errno
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov WV_DONE(%rbx),%r12d
    movl $0,WV_STATUS(%rbx)
    mov %esi,WV_COMMAND(%rbx)
    lea WV_COMMAND(%rbx),%rdi
    call session_wake
    call monotonic_ms
    lea 6000(%rax),%r13
1:  cmp WV_DONE(%rbx),%r12d
    jne 2f
    lea WV_DONE(%rbx),%rdi
    xor %esi,%esi
    mov %r12d,%edx
    lea rv_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb 1b
    mov $-110,%eax
    jmp 3f
2:  mov WV_STATUS(%rbx),%eax
3:  pop %r13
    pop %r12
    pop %rbx
    ret

rv_image_owner: # mailbox in rbx, image FD in edi
    mov %edi,WV_IMAGE_FD(%rbx)
    mov $39,%eax
    syscall
    mov %eax,WV_IMAGE_PID(%rbx)
    mov %eax,%edi
    sub $8,%rsp
    call session_process_start
    add $8,%rsp
    mov %rax,WV_IMAGE_START(%rbx)
    ret

rl_views_prepare:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r13d
    call rv_collect
    test %eax,%eax
    js 3f
    xor %r12d,%r12d
1:  cmp rv_count(%rip),%r12d
    jae 2f
    lea rv_maps(%rip),%rax
    mov (%rax,%r12,8),%rbx
    mov %r13d,%edi
    call rv_image_owner
    mov %rbx,%rdi
    mov $1,%esi
    call rv_request
    test %eax,%eax
    js 3f
    inc %r12d
    jmp 1b
2:  xor %eax,%eax
3:  pop %r13
    pop %r12
    pop %rbx
    ret
rl_views_commit:
    push %rbx
    xor %ebx,%ebx
1:  cmp rv_count(%rip),%ebx
    jae 2f
    lea rv_maps(%rip),%rax
    mov (%rax,%rbx,8),%rdi
    mov $2,%esi
    call rv_request
    test %eax,%eax
    js 3f
    inc %ebx
    jmp 1b
2:  xor %eax,%eax
3:  pop %rbx
    ret
rl_views_abort: # sealed previous-image FD, after all worker locks are released
    push %rbx
    push %r12
    push %r13
    mov %edi,%r13d
    xor %r12d,%r12d
1:  cmp rv_count(%rip),%r12d
    jae 4f
    lea rv_maps(%rip),%rax
    mov (%rax,%r12,8),%rbx
    cmpl $2,WV_PHASE(%rbx)
    jne 2f
    cmp $3,%r13d
    jl 2f
    mov %r13d,%edi
    call rv_image_owner
    mov %rbx,%rdi
    mov $2,%esi
    call rv_request
2:  cmpl $1,WV_PHASE(%rbx)
    jb 3f
    cmpl $2,WV_PHASE(%rbx)
    ja 3f
    mov %rbx,%rdi
    mov $3,%esi
    call rv_request
3:  inc %r12d
    jmp 1b
4:  call rv_maps_close
    pop %r13
    pop %r12
    pop %rbx
    ret

rl_views_finish:
    push %rbx
    push %r12
    push %r13
    call rv_collect
    test %eax,%eax
    js 5f
    call monotonic_ms
    lea 6000(%rax),%r13
    xor %r12d,%r12d
1:  cmp rv_count(%rip),%r12d
    jae 4f
    lea rv_maps(%rip),%rax
    mov (%rax,%r12,8),%rbx
2:  cmpl $3,WV_PHASE(%rbx)
    je 3f
    cmpl $2,WV_PHASE(%rbx)
    jne 6f
    call monotonic_ms
    cmp %r13,%rax
    jae 6f
    mov $5,%edi
    call session_sleep_ms
    jmp 2b
3:  mov session_registry(%rip),%rax
    incl R_RELOAD_VIEWS(%rax)
    inc %r12d
    jmp 1b
4:  xor %ebx,%ebx
    jmp 7f
6:  mov $-5,%ebx
7:  call rv_maps_close
    mov %ebx,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

rv_ack: # mailbox in rbx; status eax
    mov %eax,WV_STATUS(%rbx)
    movl $0,WV_COMMAND(%rbx)
    lock incl WV_DONE(%rbx)
    lea WV_DONE(%rbx),%rdi
    jmp session_wake
rv_cleanup:
    sub $8,%rsp
    lea rv_checkpoint(%rip),%rdi
    call rl_close_word
    lea rv_target(%rip),%rdi
    call rl_close_word
    add $8,%rsp
    ret
rv_target_open: # mailbox in rbx
    push %r12
    mov WV_IMAGE_PID(%rbx),%edi
    call session_process_start
    cmp WV_IMAGE_START(%rbx),%rax
    jne 1f
    mov WV_IMAGE_PID(%rbx),%edi
    mov WV_IMAGE_FD(%rbx),%esi
    call rl_proc_path
    mov %rax,%rdi
    call rl_open_pinned
    jmp 2f
1:  mov $-22,%eax
2:  pop %r12
    ret

.popsection # optional function placement
session_reload_view_tick:
    push %rbx
    mov session_workspace_mailbox(%rip),%rbx
    test %rbx,%rbx
    je .Lrv_tick_done
    cmpl $1,WV_COMMAND(%rbx)
    jne .Lrv_tick_done
    cmpl $2,WV_PHASE(%rbx)
    je .Lrv_tick_done
    call rv_cleanup
    movl $0,WV_PHASE(%rbx)
    call rv_target_open
    test %eax,%eax
    js .Lrv_prepare_bad
    mov %eax,rv_target(%rip)
    mov $3,%edi
    xor %esi,%esi
    call rl_snapshot_header
    test %eax,%eax
    js .Lrv_prepare_bad
    mov %eax,rv_checkpoint(%rip)
    mov %eax,WV_CHECKPOINT(%rbx)
    mov %eax,%esi
    mov rv_target(%rip),%edi
    call rl_probe
    test %eax,%eax
    js .Lrv_prepare_bad
    movl $1,WV_PHASE(%rbx)
    xor %eax,%eax
    call rv_ack
    call rv_gate
    jmp .Lrv_tick_done
.Lrv_prepare_bad:
    call rv_cleanup
    mov $-22,%eax
    call rv_ack
.Lrv_tick_done:
    xor %eax,%eax
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
rv_gate:
    push %rbx
    push %r12
    push %r13
    mov session_workspace_mailbox(%rip),%rbx
    call monotonic_ms
    lea 35000(%rax),%r13
.Lrv_gate_loop:
    mov WV_COMMAND(%rbx),%eax
    cmp $2,%eax
    je .Lrv_exec
    cmp $3,%eax
    je .Lrv_abort
    mov session_registry(%rip),%rax
    cmpl $0,R_RELOAD(%rax)
    je .Lrv_gate_done
    lea WV_COMMAND(%rbx),%rdi
    xor %esi,%esi
    xor %edx,%edx
    lea rv_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r13,%rax
    jb .Lrv_gate_loop
    jmp .Lrv_gate_done
.Lrv_exec:
    cmpl $2,WV_PHASE(%rbx)
    jne 1f
    call rv_target_open
    test %eax,%eax
    js .Lrv_exec_failed
    mov %eax,rv_target(%rip)
1:  mov session_registry_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov session_workspace_fd(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    mov rv_checkpoint(%rip),%edi
    xor %esi,%esi
    call rl_fd_flag
    cmpl $1,WV_PHASE(%rbx)
    jne 2f
    call session_view_reload_close
2:  mov rv_target(%rip),%edi
    mov $2,%esi
    mov rv_checkpoint(%rip),%edx
    xor %ecx,%ecx
    xor %r8d,%r8d
    call rl_exec
    mov session_registry_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_workspace_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov rv_checkpoint(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
.Lrv_exec_failed:
    movl $2,WV_PHASE(%rbx)
    mov $-5,%eax
    call rv_ack
    jmp .Lrv_gate_loop
.Lrv_abort:
    xor %eax,%eax
    call rv_ack
.Lrv_gate_done:
    cmpl $2,WV_PHASE(%rbx)
    je 3f
    call rv_cleanup
    movl $0,WV_PHASE(%rbx)
3:  pop %r13
    pop %r12
    pop %rbx
    ret

session_reload_view_restored: # inherited sealed checkpoint FD
    push %rbx
    mov %edi,rv_checkpoint(%rip)
    mov $1,%esi
    call rl_fd_flag
    mov session_workspace_fd(%rip),%edi
    mov $1,%esi
    call rl_fd_flag
    mov session_workspace_mailbox(%rip),%rbx
    movl $2,WV_PHASE(%rbx)
    xor %eax,%eax
    call rv_ack
    call rv_gate
    pop %rbx
    jmp session_view_resume

.popsection # optional function placement
session_reload_view_ready:
    push %rbx
    mov session_workspace_mailbox(%rip),%rbx
    test %rbx,%rbx
    je 2f
    cmpl $2,WV_PHASE(%rbx)
    jne 2f
    mov %edi,WV_STATUS(%rbx)
    test %edi,%edi
    js 1f
    call rv_cleanup
    movl $3,WV_PHASE(%rbx)
    jmp 2f
1:  movl $4,WV_PHASE(%rbx)
2:  pop %rbx
    ret
.section .rodata
rv_wait: .quad 0,100000000
.section .data
rv_checkpoint: .long -1
rv_target: .long -1
.section .bss
.balign 8
rv_count: .skip 4
.balign 8
rv_maps: .skip 64*8
.section .note.GNU-stack,"",@progbits
