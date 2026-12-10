# Native ZUI actions are allocated by the authoritative worker. A rendered
# surface/revision and the input-control epoch must still match at dispatch.
.include "session.inc"
.include "session_view.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_ui_host_locked,session_ui_worker_action,session_ui_view_action
.globl session_ui_request

session_ui_host_locked:
    mov %esi,S_ARG0(%rdi)
    mov $SESSION_CMD_UI_HOST,%esi
    jmp session_request

# Caller holds S_LOCK; validation is repeated in the worker after notification.
session_ui_worker_action:
    push %rbx
    mov %rdi,%rbx
    cmpl $40,S_LENGTH(%rbx)
    jne .Lsui_invalid
    cmpl $0,S_RUNNING(%rbx)
    je .Lsui_denied
    cmpl $0,S_ATTACH(%rbx)
    je .Lsui_denied
    cmpl $0,S_VIEW_READONLY(%rbx)
    jne .Lsui_denied
    cmpl $0,S_VIEW_OBSERVE(%rbx)
    jne .Lsui_denied
    lea S_OWNER(%rbx),%rdi
    lea .Lsui_local(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lsui_denied
    mov S_INPUT+24(%rbx),%rax
    cmp S_CONTROL_EPOCH(%rbx),%rax
    jne .Lsui_denied
    mov S_INPUT+32(%rbx),%rax
    test %rax,%rax
    jz .Lsui_denied
    cmp S_VIEW_TOKEN(%rbx),%rax
    jne .Lsui_denied
    mov S_INPUT(%rbx),%edi
    mov S_INPUT+8(%rbx),%rsi
    mov S_INPUT+16(%rbx),%rdx
    call term_ui_action
    test %rax,%rax
    je .Lsui_invalid
    mov %rax,%rdi
    mov term_ui_action_length(%rip),%rsi
    call term_reply
    test %rax,%rax
    js 1f
    call session_worker_queue
    xor %eax,%eax
1:  pop %rbx
    ret
.Lsui_invalid:
    mov $-22,%eax
    pop %rbx
    ret
.Lsui_denied:
    mov $-13,%eax
    pop %rbx
    ret

# frontend callback(node,surface,revision), all three captured by hit testing.
session_ui_view_action:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rsi,%r12
    mov %rdx,%r13
    cmpl $0,session_view_state+V_READONLY(%rip)
    jne 8f
    mov session_view_state+V_ID(%rip),%rax
    cmp frontend_context_id(%rip),%rax
    jne 8f
    call session_view_lock
    test %eax,%eax
    js 9f
    mov session_view_state+V_SLOT(%rip),%rdi
    mov frontend_owner_epoch(%rip),%rax
    cmp S_CONTROL_EPOCH(%rdi),%rax
    jne 7f
    mov %ebx,S_INPUT(%rdi)
    movl $0,S_INPUT+4(%rdi)
    mov %r12,S_INPUT+8(%rdi)
    mov %r13,S_INPUT+16(%rdi)
    mov %rax,S_INPUT+24(%rdi)
    mov session_view_state+V_ATTACHMENT(%rip),%rax
    mov %rax,S_INPUT+32(%rdi)
    movl $40,S_LENGTH(%rdi)
    mov $SESSION_CMD_UI_ACTION,%esi
    call session_request
    mov %eax,%ebx
    call session_view_unlock
    mov %ebx,%eax
    jmp 9f
7:  call session_view_unlock
8:  mov $-13,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Private broker operation. Existing actor gate applies before this function;
# epoch and attachment are mandatory, preventing stale remote/native events.
session_ui_request:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    lea .Lsui_keys(%rip),%r12
    lea S_INPUT(%rbx),%r13
    mov $5,%ecx
    mov %ecx,.Lsui_left(%rip)
1:  mov session_request_root(%rip),%rdi
    mov (%r12),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz 4f
    cmpl $5,.Lsui_left(%rip)
    jne 2f
    mov $0xffffffff,%edx
    cmp %rdx,%rax
    ja 4f
2:  mov %rax,(%r13)
    add $8,%r12
    add $8,%r13
    decl .Lsui_left(%rip)
    jne 1b
    movl $40,S_LENGTH(%rbx)
    mov %rbx,%rdi
    mov $SESSION_CMD_UI_ACTION,%esi
    call session_request
    test %eax,%eax
    js 5f
    call mcp_json_begin
    lea .Lsui_ok(%rip),%rdi
    call mcp_json_z
    xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
.Lsui_local: .asciz "local"
.Lsui_node: .asciz "node"
.Lsui_surface: .asciz "surface"
.Lsui_revision: .asciz "revision"
.Lsui_epoch: .asciz "_control_epoch"
.Lsui_attachment: .asciz "_attachment"
.Lsui_keys: .quad .Lsui_node,.Lsui_surface,.Lsui_revision,.Lsui_epoch,.Lsui_attachment
.Lsui_ok: .asciz "{\"ok\":true,\"result\":{\"queued\":true}}"
.section .bss
    .skip 4 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 4
.Lhot_extra_session_ui_begin:
.Lsui_left: .skip 4
.Lhot_extra_session_ui_end:
.if .Lhot_extra_session_ui_end-.Lhot_extra_session_ui_begin != 4
.error "hot session_ui span changed"
.endif
