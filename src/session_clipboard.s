# OSC52 requests cross the worker/frontend boundary without giving background
# workers access to native selections. The queue is bounded by count and bytes;
# every native action and answer is guarded by attachment and ownership epoch.
.include "session.inc"
.include "session_view.inc"
.include "session_clipboard.inc"
.section .text
.globl term_clipboard_request,session_clipboard_worker,session_clipboard_tick
.globl session_clipboard_deadline,session_clipboard_view_poll
.globl session_clipboard_view_close,session_clipboard_reset
.weak frontend_clipboard_callback

term_clipboard_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rcx,%r13
    mov %r8,%r14
    mov session_worker_slot(%rip),%rbx
    test %rbx,%rbx
    je .Lcq_deny
    cmpl $CLIP_QUEUE,.Lcq_count(%rip)
    jae .Lcq_full
    cmp $CLIP_BYTES,%r14
    ja .Lcq_full
    mov .Lcq_bytes(%rip),%eax
    add %r14,%rax
    cmp $CLIP_BYTES,%rax
    ja .Lcq_full
    test %esi,%esi
    jz .Lcq_deny
    cmp $16,%esi
    ja .Lcq_deny
    cmp $1,%edx
    ja .Lcq_deny
    mov %esi,.Lcq_new_count(%rip)
    mov %edx,.Lcq_new_op(%rip)
    mov %r9d,.Lcq_new_bell(%rip)
    call .Lcq_allowed
    test %eax,%eax
    jz .Lcq_deny
    mov .Lcq_head(%rip),%eax
    add .Lcq_count(%rip),%eax
    and $CLIP_QUEUE-1,%eax
    imul $CQ_SIZE,%eax,%eax
    lea .Lcq_records(%rip),%r15
    add %rax,%r15
    mov %r15,%rdi
    xor %eax,%eax
    mov $CQ_SIZE/8,%ecx
    rep stosq
    incq .Lcq_next(%rip)
    mov .Lcq_next(%rip),%rax
    mov %rax,CQ_ID(%r15)
    mov S_CONTROL_EPOCH(%rbx),%rax
    mov %rax,CQ_EPOCH(%r15)
    mov S_VIEW_TOKEN(%rbx),%rax
    mov %rax,CQ_ATTACHMENT(%r15)
    mov .Lcq_new_count(%rip),%eax
    mov %eax,CQ_COUNT(%r15)
    mov .Lcq_new_op(%rip),%eax
    mov %eax,CQ_OP(%r15)
    mov .Lcq_new_bell(%rip),%eax
    mov %eax,CQ_BELL(%r15)
    mov %r14d,CQ_LENGTH(%r15)
    lea CQ_SELECTORS(%r15),%rdi
    mov %r12,%rsi
    mov CQ_COUNT(%r15),%ecx
    rep movsb
    mov $319,%eax
    lea .Lcq_memfd(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    js .Lcq_full
    mov %eax,CQ_FD(%r15)
    mov %eax,%edi
    mov %r13,%rsi
    mov %r14,%rdx
    test %rdx,%rdx
    je 1f
    call write_all
    test %rax,%rax
    js .Lcq_create_fail
1:  call monotonic_ms
    add $2000,%rax
    mov %rax,CQ_DEADLINE(%r15)
    call .Lcq_allowed
    test %eax,%eax
    je .Lcq_create_fail
    mov S_CONTROL_EPOCH(%rbx),%rax
    cmp CQ_EPOCH(%r15),%rax
    jne .Lcq_create_fail
    incl .Lcq_count(%rip)
    add %r14d,.Lcq_bytes(%rip)
    call .Lcq_publish
    xor %eax,%eax
    jmp .Lcq_return
.Lcq_create_fail:
    mov CQ_FD(%r15),%edi
    mov $3,%eax
    syscall
.Lcq_deny:
    mov $-13,%eax
    jmp .Lcq_return
.Lcq_full:
    mov $-105,%eax
.Lcq_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# rbx slot; no worker ever acquires the command mutex held by its caller.
.Lcq_allowed:
    xor %eax,%eax
    cmpl $1,S_ATTACH(%rbx)
    jne 1f
    cmpl $0,S_VIEW_READONLY(%rbx)
    jne 1f
    cmpl $0,S_VIEW_OBSERVE(%rbx)
    jne 1f
    cmpl $0,S_EOF(%rbx)
    jne 1f
    cmpl $0x61636f6c,S_OWNER(%rbx)
    jne 1f
    cmpw $0x006c,S_OWNER+4(%rbx)
    jne 1f
    mov $1,%eax
1:  ret
.Lcq_head_record:
    mov .Lcq_head(%rip),%eax
    imul $CQ_SIZE,%eax,%eax
    lea .Lcq_records(%rip),%r15
    add %rax,%r15
    ret
.Lcq_publish:
    mov .Lcq_count(%rip),%eax
    mov %eax,S_CLIP_COUNT(%rbx)
    movq $0,S_CLIP_ID(%rbx)
    movq $0,session_clipboard_deadline(%rip)
    test %eax,%eax
    je 1f
    call .Lcq_head_record
    mov CQ_ID(%r15),%rax
    mov %rax,S_CLIP_ID(%rbx)
    mov CQ_DEADLINE(%r15),%rax
    mov %rax,session_clipboard_deadline(%rip)
1:  lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    jmp session_wake
.Lcq_pop:
    mov CQ_FD(%r15),%edi
    mov $3,%eax
    syscall
    mov CQ_LENGTH(%r15),%eax
    sub %eax,.Lcq_bytes(%rip)
    incl .Lcq_head(%rip)
    andl $CLIP_QUEUE-1,.Lcq_head(%rip)
    decl .Lcq_count(%rip)
    jmp .Lcq_publish

# Called by the PTY loop; deadline contributes to its poll timeout.
session_clipboard_tick:
    push %rbx
    push %r12
    push %r15
    mov session_worker_slot(%rip),%rbx
    test %rbx,%rbx
    jz 7f
    mov %rdi,%r12
1:  cmpl $0,.Lcq_count(%rip)
    je 7f
    call .Lcq_head_record
    call .Lcq_allowed
    test %eax,%eax
    je 6f
    mov S_CONTROL_EPOCH(%rbx),%rax
    cmp CQ_EPOCH(%r15),%rax
    jne 6f
    mov S_VIEW_TOKEN(%rbx),%rax
    cmp CQ_ATTACHMENT(%r15),%rax
    jne 6f
    cmp CQ_DEADLINE(%r15),%r12
    jb 7f
    cmpl $0,CQ_OP(%r15)
    jne 6f
    movzbl CQ_SELECTORS(%r15),%edi
    xor %esi,%esi
    xor %edx,%edx
    mov CQ_BELL(%r15),%ecx
    call clipboard_response
    cmp $-105,%eax
    jne 6f
    lea 100(%r12),%rax
    mov %rax,session_clipboard_deadline(%rip)
    jmp 7f
6:  call .Lcq_pop
    jmp 1b
7:  mov session_clipboard_deadline(%rip),%rax
    pop %r15
    pop %r12
    pop %rbx
    ret

session_clipboard_reset:
    push %rbx
    push %r15
    sub $8,%rsp
    mov session_worker_slot(%rip),%rbx
    test %rbx,%rbx
    je 2f
1:  cmpl $0,.Lcq_count(%rip)
    je 2f
    call .Lcq_head_record
    call .Lcq_pop
    jmp 1b
2:  add $8,%rsp
    pop %r15
    pop %rbx
    ret

# S_ARG0=0 peek or1 acknowledge; ARG1=id, INPUT=epoch,attachment,
# S_LENGTH=selected ASCII response. Payload is a separate bounded memfd.
session_clipboard_worker:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    call monotonic_ms
    mov %rax,%rdi
    call session_clipboard_tick
    cmpl $0,.Lcq_count(%rip)
    je .Lcw_missing
    call .Lcq_head_record
    cmpq $0,S_ARG0(%rbx)
    jne .Lcw_ack
    lea S_RESPONSE(%rbx),%rdi
    mov %r15,%rsi
    mov $CQ_SIZE,%ecx
    rep movsb
    movl $CQ_SIZE,S_RESPONSE_LEN(%rbx)
    xor %eax,%eax
    jmp .Lcw_return
.Lcw_ack:
    cmpq $1,S_ARG0(%rbx)
    jne .Lcw_missing
    mov S_ARG1(%rbx),%rax
    cmp CQ_ID(%r15),%rax
    jne .Lcw_missing
    mov S_INPUT(%rbx),%rax
    cmp CQ_EPOCH(%r15),%rax
    jne .Lcw_missing
    mov S_INPUT+8(%rbx),%rax
    cmp CQ_ATTACHMENT(%r15),%rax
    jne .Lcw_missing
    cmpl $1,CQ_OP(%r15)
    je .Lcw_pop
    mov CQ_FD(%r15),%edi
    lea .Lcq_stat(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lcw_missing
    mov .Lcq_stat+48(%rip),%r13
    cmp $CLIP_BYTES,%r13
    ja .Lcw_missing
    xor %r14d,%r14d
    test %r13,%r13
    je 2f
    xor %edi,%edi
    mov %r13,%rsi
    mov $1,%edx
    mov $2,%r10d
    mov CQ_FD(%r15),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lcw_missing
    mov %rax,%r14
2:  mov S_LENGTH(%rbx),%edi
    mov %r14,%rsi
    mov %r13,%rdx
    mov CQ_BELL(%r15),%ecx
    call clipboard_response
    mov %eax,%r12d
    test %r14,%r14
    je 3f
    mov $11,%eax
    mov %r14,%rdi
    mov %r13,%rsi
    syscall
3:  cmp $-105,%r12d
    je 4f
.Lcw_pop:
    call .Lcq_pop
    call flush_input
    xor %eax,%eax
    jmp .Lcw_return
4:  mov %r12d,%eax
    jmp .Lcw_return
.Lcw_missing:
    mov $-2,%eax
.Lcw_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Frontend owns a separate file description, so payload I/O cannot disturb
# the worker's descriptor offsets. Callback only stages; broker locks are taken
# after backend handling returns, including synchronous backend completions.
session_clipboard_view_poll:
    push %rbx
    push %r12
    push %r13
    mov session_view_state+V_SLOT(%rip),%rbx
    test %rbx,%rbx
    je .Lcv_return
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne .Lcv_cancel
    cmpl $0,S_CLIP_COUNT(%rbx)
    je .Lcv_cancel
    mov S_CLIP_ID(%rbx),%rax
    cmp .Lcv_request+CQ_ID(%rip),%rax
    je .Lcv_existing
    call .Lcv_cancel_request
    call session_view_lock
    test %eax,%eax
    js .Lcv_return
    movq $0,S_ARG0(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CLIPBOARD,%esi
    call session_request
    test %eax,%eax
    js .Lcv_unlock
    lea S_RESPONSE(%rbx),%rsi
    lea .Lcv_request(%rip),%rdi
    mov $CQ_SIZE,%ecx
    rep movsb
    mov S_WORKER(%rbx),%edi
    mov .Lcv_request+CQ_FD(%rip),%esi
    mov $2,%edx
    call session_open_proc_fd
    test %rax,%rax
    js .Lcv_unlock
    mov %eax,.Lcv_fd(%rip)
    movl $0,.Lcv_index(%rip)
    movl $0,.Lcv_ready(%rip)
    mov %rbx,.Lcv_slot(%rip)
    lea .Lcv_callback(%rip),%rax
    lea frontend_clipboard_callback(%rip),%rdx
    test %rdx,%rdx
    je 1f
    mov %rax,(%rdx)
1:  cmpl $0,.Lcv_request+CQ_OP(%rip)
    je .Lcv_query_locked
    xor %r12d,%r12d
    mov .Lcv_request+CQ_LENGTH(%rip),%r13d
    test %r13,%r13
    je 2f
    xor %edi,%edi
    mov %r13,%rsi
    mov $1,%edx
    mov $2,%r10d
    mov .Lcv_fd(%rip),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lcv_unlock
    mov %rax,%r12
2:  movl $0,.Lcv_seen(%rip)
3:  mov .Lcv_index(%rip),%eax
    cmp .Lcv_request+CQ_COUNT(%rip),%eax
    jae 6f
    lea .Lcv_request+CQ_SELECTORS(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    incl .Lcv_index(%rip)
    call .Lcv_kind
    test %eax,%eax
    js 3b
    mov %eax,%ecx
    mov $1,%edx
    shl %cl,%edx
    test .Lcv_seen(%rip),%edx
    jne 3b
    or %edx,.Lcv_seen(%rip)
    mov %eax,%edi
    mov %r12,%rsi
    mov %r13,%rdx
    mov active_backend(%rip),%r11
    call *48(%r11)
    jmp 3b
6:  test %r12,%r12
    je 7f
    mov $11,%eax
    mov %r12,%rdi
    mov %r13,%rsi
    syscall
7:  movl $1,.Lcv_ready(%rip)
    jmp .Lcv_ack_locked
.Lcv_query_locked:
    call .Lcv_query_next
    jmp .Lcv_unlock
.Lcv_existing:
    cmpl $0,.Lcv_ready(%rip)
    je .Lcv_return
    call session_view_lock
    test %eax,%eax
    js .Lcv_return
    cmpl $0,.Lcv_status(%rip)
    jge .Lcv_ack_locked
    movl $0,.Lcv_ready(%rip)
    call .Lcv_query_next
    cmpl $0,.Lcv_ready(%rip)
    je .Lcv_unlock
.Lcv_ack_locked:
    mov .Lcv_request+CQ_ID(%rip),%rax
    mov %rax,S_ARG1(%rbx)
    movq $1,S_ARG0(%rbx)
    mov .Lcv_request+CQ_EPOCH(%rip),%rax
    mov %rax,S_INPUT(%rbx)
    mov .Lcv_request+CQ_ATTACHMENT(%rip),%rax
    mov %rax,S_INPUT+8(%rbx)
    mov .Lcv_request+CQ_REPLY_SELECTOR(%rip),%eax
    mov %eax,S_LENGTH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_CLIPBOARD,%esi
    call session_request
    cmp $-105,%eax
    je .Lcv_unlock
    call .Lcv_close_fd
.Lcv_unlock:
    call session_view_unlock
    jmp .Lcv_return
.Lcv_cancel:
    call .Lcv_cancel_request
.Lcv_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lcv_query_next:
    push %rbx
1:  mov .Lcv_index(%rip),%eax
    cmp .Lcv_request+CQ_COUNT(%rip),%eax
    jae 4f
    lea .Lcv_request+CQ_SELECTORS(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    mov %edi,.Lcv_request+CQ_REPLY_SELECTOR(%rip)
    incl .Lcv_index(%rip)
    call .Lcv_kind
    test %eax,%eax
    js 1b
    mov %eax,%edi
    mov .Lcv_request+CQ_ID(%rip),%rsi
    mov active_backend(%rip),%r11
    call *40(%r11)
    test %eax,%eax
    js 1b
    pop %rbx
    ret
4:  movzbl .Lcv_request+CQ_SELECTORS(%rip),%eax
    mov %eax,.Lcv_request+CQ_REPLY_SELECTOR(%rip)
    mov .Lcv_fd(%rip),%edi
    xor %esi,%esi
    mov $77,%eax
    syscall
    movl $1,.Lcv_ready(%rip)
    movl $0,.Lcv_status(%rip)
    pop %rbx
    ret
.Lcv_kind:
    xor %eax,%eax
    cmp $'c',%edi
    je 1f
    inc %eax
    cmp $'p',%edi
    je 1f
    cmp $'s',%edi
    je 1f
    mov $-1,%eax
1:  ret
.Lcv_callback:
    push %rbx
    push %r12
    push %r13
    cmp .Lcv_request+CQ_ID(%rip),%rdi
    jne 5f
    mov session_view_state+V_SLOT(%rip),%rax
    cmp .Lcv_slot(%rip),%rax
    jne 5f
    mov %rdx,%r12
    mov %rcx,%r13
    mov %r8d,.Lcv_status(%rip)
    test %r8d,%r8d
    js 4f
    cmp $CLIP_BYTES,%r13
    ja 4f
    mov .Lcv_fd(%rip),%ebx
    test %ebx,%ebx
    js 5f
    mov $77,%eax
    mov %ebx,%edi
    xor %esi,%esi
    syscall
    mov $8,%eax
    mov %ebx,%edi
    xor %esi,%esi
    xor %edx,%edx
    syscall
    test %r13,%r13
    je 4f
    mov %ebx,%edi
    mov %r12,%rsi
    mov %r13,%rdx
    call write_all
    test %rax,%rax
    jns 4f
    mov $77,%eax
    mov %ebx,%edi
    xor %esi,%esi
    syscall
4:  movl $1,.Lcv_ready(%rip)
5:  pop %r13
    pop %r12
    pop %rbx
    ret
session_clipboard_view_close:
.Lcv_cancel_request:
    sub $8,%rsp
    cmpq $0,.Lcv_request+CQ_ID(%rip)
    je 1f
    mov active_backend(%rip),%r11
    mov 56(%r11),%rax
    test %rax,%rax
    je 1f
    mov .Lcv_request+CQ_ID(%rip),%rdi
    call *%rax
1:  call .Lcv_close_fd
    add $8,%rsp
    ret
.Lcv_close_fd:
    mov .Lcv_fd(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
1:  movl $-1,.Lcv_fd(%rip)
    movl $0,.Lcv_ready(%rip)
    movq $0,.Lcv_request+CQ_ID(%rip)
    ret
.section .rodata
.Lcq_memfd: .asciz "ztty-osc52"
.section .data
.Lcv_fd: .long -1
.section .bss
.balign 8
session_clipboard_deadline: .skip 8
.Lcq_next: .skip 8
.Lcq_count: .skip 4
.Lcq_head: .skip 4
.Lcq_bytes: .skip 4
.Lcq_new_count: .skip 4
.Lcq_new_op: .skip 4
.Lcq_new_bell: .skip 4
.Lcq_records: .skip CLIP_QUEUE*CQ_SIZE
.Lcq_stat: .skip 144
    .skip 96 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_extra_clipboard_view_begin:
.Lcv_request: .skip CQ_SIZE
.Lcv_slot: .skip 8
.Lcv_index: .skip 4
.Lcv_seen: .skip 4
.Lcv_ready: .skip 4
.Lcv_status: .skip 4
.Lhot_extra_clipboard_view_end:
.if .Lhot_extra_clipboard_view_end-.Lhot_extra_clipboard_view_begin != 96
.error "hot clipboard_view span changed"
.endif
