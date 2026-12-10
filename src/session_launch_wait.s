# A grouped launcher waits on its original native attachment without acquiring
# an input lease, a window, a worker mutex or a second copy of terminal state.
.include "session.inc"
.include "session_completion.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_launch_wait_prepare,session_launch_wait,session_launch_wait_close
.macro lw_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
.macro lw_field label
    mov %rbx,%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Llw_prepare_bad
.endm

# rdi=stable URI, rsi=immutable ID. Map before grouping so a fast child exit
# cannot lose the exit status between the add acknowledgement and the wait.
session_launch_wait_prepare:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,.Llw_id(%rip)
    movl $-1,.Llw_fd(%rip)
    movq $0,.Llw_map(%rip)
    movq $0,.Llw_slot(%rip)
    movq $0,.Llw_completion(%rip)
    call mcp_json_begin
    lw_text .Llw_view
    mov %r12,%rdi
    call mcp_json_quote_z
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jz .Llw_prepare_bad
    mov %rax,%rbx
    lw_field .Llw_worker_key
    test %rax,%rax
    jz .Llw_prepare_bad
    cmp $2147483647,%rax
    ja .Llw_prepare_bad
    mov %eax,.Llw_worker(%rip)
    lw_field .Llw_completion_key
    cmp $3,%rax
    jb .Llw_prepare_bad
    cmp $2147483647,%rax
    ja .Llw_prepare_bad
    mov %eax,.Llw_completion_fd(%rip)
    lw_field .Llw_id_key
    cmp .Llw_id(%rip),%rax
    jne .Llw_prepare_bad
    lw_field .Llw_pid_key
    test %rax,%rax
    jz .Llw_prepare_bad
    cmp $2147483647,%rax
    ja .Llw_prepare_bad
    mov %eax,.Llw_broker(%rip)
    lw_field .Llw_fd_key
    cmp $2147483647,%rax
    ja .Llw_prepare_bad
    mov %eax,%r13d
    lw_field .Llw_offset_key
    cmp $REGISTRY_HEADER,%rax
    jb .Llw_prepare_bad
    cmp $REGISTRY_SIZE-SESSION_SIZE,%rax
    ja .Llw_prepare_bad
    mov %rax,%r12
    sub $REGISTRY_HEADER,%rax
    test $SESSION_SIZE-1,%eax
    jnz .Llw_prepare_bad
    mov .Llw_broker(%rip),%edi
    call session_process_start
    test %rax,%rax
    jz .Llw_prepare_bad
    mov %rax,.Llw_broker_start(%rip)
    mov .Llw_broker(%rip),%edi
    mov %r13d,%esi
    xor %edx,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Llw_prepare_bad
    mov %eax,.Llw_fd(%rip)
    mov %eax,%r8d
    xor %edi,%edi
    mov $REGISTRY_SIZE,%esi
    mov $1,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Llw_prepare_bad
    mov %rax,.Llw_map(%rip)
    movabs $0x315353455954545a,%rdx
    cmp %rdx,R_MAGIC(%rax)
    jne .Llw_prepare_bad
    cmpl $1,R_VERSION(%rax)
    jne .Llw_prepare_bad
    mov .Llw_broker(%rip),%edx
    cmp R_PID(%rax),%edx
    jne .Llw_prepare_bad
    add %r12,%rax
    mov %rax,.Llw_slot(%rip)
    mov .Llw_id(%rip),%rdx
    cmp S_ID(%rax),%rdx
    jne .Llw_prepare_bad
    cmpl $2,S_USED(%rax)
    jne .Llw_prepare_bad
    mov S_CREATED(%rax),%rdx
    mov %rdx,.Llw_created(%rip)
    mov .Llw_fd(%rip),%edi
    mov $3,%eax
    syscall
    movl $-1,.Llw_fd(%rip)
    mov .Llw_worker(%rip),%edi
    mov .Llw_completion_fd(%rip),%esi
    xor %edx,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Llw_prepare_bad
    mov %eax,.Llw_fd(%rip)
    # Size and grow/shrink seals make a read-only mapping safe from a later
    # truncation. Completion belongs to the original worker, not a reused slot.
    mov %eax,%edi
    mov $72,%eax
    mov $1034,%esi
    syscall
    test %eax,%eax
    js .Llw_prepare_bad
    and $7,%eax
    cmp $7,%eax
    jne .Llw_prepare_bad
    sub $144,%rsp
    mov $5,%eax
    mov .Llw_fd(%rip),%edi
    mov %rsp,%rsi
    syscall
    mov 48(%rsp),%rdx
    add $144,%rsp
    test %eax,%eax
    js .Llw_prepare_bad
    cmp $COMPLETION_MAPPING,%rdx
    jne .Llw_prepare_bad
    mov .Llw_fd(%rip),%r8d
    xor %edi,%edi
    mov $COMPLETION_MAPPING,%esi
    mov $1,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Llw_prepare_bad
    mov %rax,.Llw_completion(%rip)
    movabs $COMPLETION_MAGIC,%rdx
    cmp CP_MAGIC(%rax),%rdx
    jne .Llw_prepare_bad
    cmpl $1,CP_VERSION(%rax)
    jne .Llw_prepare_bad
    cmpl $COMPLETION_BYTES,CP_SIZE(%rax)
    jne .Llw_prepare_bad
    mov .Llw_id(%rip),%rdx
    cmp CP_ID(%rax),%rdx
    jne .Llw_prepare_bad
    mov .Llw_created(%rip),%rdx
    cmp CP_CREATED(%rax),%rdx
    jne .Llw_prepare_bad
    mov .Llw_fd(%rip),%edi
    mov $3,%eax
    syscall
    movl $-1,.Llw_fd(%rip)
    xor %eax,%eax
    jmp .Llw_prepare_return
.Llw_prepare_bad:
    call session_launch_wait_close
    mov $-22,%eax
.Llw_prepare_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

# rdi=successful add result. The original token is kept across runtime exec;
# an explicit detach or transfer completes this launcher with status zero.
session_launch_wait:
    push %rbx
    push %r12
    push %r13
    lea .Llw_attachment_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    xor %r12d,%r12d
    test %edx,%edx
    cmovne %rax,%r12
    mov .Llw_slot(%rip),%rbx
    test %rbx,%rbx
    jz .Llw_failure
    movq $0,.Llw_check_deadline(%rip)
.Llw_loop:
    mov S_CHANGE(%rbx),%r13d
    # A completed child can be retired and its registry slot reused while
    # this launcher is descheduled. The pinned completion page keeps its code.
    mov .Llw_completion(%rip),%rax
    test %rax,%rax
    jz .Llw_failure
    cmpl $0,CP_EOF(%rax)
    je 2f
    mov CP_EXIT(%rax),%eax
    test %eax,%eax
    jns .Llw_status
2:
    mov .Llw_id(%rip),%rax
    cmp S_ID(%rbx),%rax
    jne .Llw_finished
    mov .Llw_created(%rip),%rax
    cmp S_CREATED(%rbx),%rax
    jne .Llw_finished
    cmpl $2,S_USED(%rbx)
    jne .Llw_finished
    cmpl $0,S_ATTACH(%rbx)
    je .Llw_finished
    cmp S_VIEW_TOKEN(%rbx),%r12
    jne .Llw_finished
    call monotonic_ms
    cmp .Llw_check_deadline(%rip),%rax
    jb .Llw_sleep
    add $1000,%rax
    mov %rax,.Llw_check_deadline(%rip)
    mov .Llw_broker(%rip),%edi
    call session_process_start
    cmp .Llw_broker_start(%rip),%rax
    jne .Llw_failure
    mov S_VIEW_PID(%rbx),%edi
    call session_process_start
    test %rax,%rax
    jz .Llw_finished
    cmp S_VIEW_START(%rbx),%rax
    jne .Llw_finished
.Llw_sleep:
    mov $202,%eax
    lea S_CHANGE(%rbx),%rdi
    xor %esi,%esi
    mov %r13d,%edx
    lea .Llw_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    cmp $-4,%rax
    je .Llw_loop
    cmp $-11,%rax
    je .Llw_loop
    cmp $-110,%rax
    je .Llw_loop
    test %rax,%rax
    jz .Llw_loop
    jmp .Llw_failure
.Llw_finished:
    # Completion is published before retirement. Recheck after observing a
    # replaced identity/token so a transition between the first read and the
    # registry check cannot turn a real exit status into a detach result.
    mov .Llw_completion(%rip),%rax
    test %rax,%rax
    jz 1f
    cmpl $0,CP_EOF(%rax)
    je 1f
    mov CP_EXIT(%rax),%eax
    test %eax,%eax
    jns .Llw_status
1:
    xor %eax,%eax
    jmp .Llw_status
.Llw_failure:
    mov $1,%eax
.Llw_status:
    mov %eax,%r12d
    call session_launch_wait_close
    mov %r12d,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

session_launch_wait_close:
    mov .Llw_fd(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
    movl $-1,.Llw_fd(%rip)
1:  mov .Llw_completion(%rip),%rdi
    test %rdi,%rdi
    jz 3f
    mov $11,%eax
    mov $COMPLETION_MAPPING,%esi
    syscall
    movq $0,.Llw_completion(%rip)
3:  mov .Llw_map(%rip),%rdi
    test %rdi,%rdi
    jz 2f
    mov $11,%eax
    mov $REGISTRY_SIZE,%esi
    syscall
    movq $0,.Llw_map(%rip)
    movq $0,.Llw_slot(%rip)
2:  ret

.section .rodata
.Llw_view: .asciz "{\"op\":\"__view\",\"_completion\":true,\"session\":"
.Llw_id_key: .asciz "id"
.Llw_pid_key: .asciz "broker_pid"
.Llw_fd_key: .asciz "shared_fd"
.Llw_offset_key: .asciz "offset"
.Llw_attachment_key: .asciz "attachment"
.Llw_worker_key: .asciz "worker_pid"
.Llw_completion_key: .asciz "completion_fd"
.Llw_timeout: .quad 1,0
.section .data
.Llw_fd: .long -1
.section .bss
.balign 8
.Llw_map: .skip 8
.Llw_slot: .skip 8
.Llw_id: .skip 8
.Llw_created: .skip 8
.Llw_broker_start: .skip 8
.Llw_check_deadline: .skip 8
.Llw_completion: .skip 8
.Llw_broker: .skip 4
.Llw_worker: .skip 4
.Llw_completion_fd: .skip 4
.section .note.GNU-stack,"",@progbits
