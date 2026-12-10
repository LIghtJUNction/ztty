# Native palette/search providers operate on the authoritative worker. A frame
# contains only the viewport, so history search first imports a full checkpoint.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_workspace_providers,session_workspace_session_list
.globl session_workspace_session_activate,session_workspace_search_source
.globl session_workspace_search_scroll

session_workspace_providers:
    lea session_workspace_session_list(%rip),%rax
    mov %rax,frontend_session_list_hook(%rip)
    lea session_workspace_session_activate(%rip),%rax
    mov %rax,frontend_session_activate_hook(%rip)
    lea session_workspace_search_source(%rip),%rax
    mov %rax,frontend_search_source_hook(%rip)
    lea session_workspace_search_scroll(%rip),%rax
    mov %rax,frontend_search_scroll_hook(%rip)
    ret

# records128 {id:u64,name[96]@8,flags:u32@104}; flags attached1/read-only2/live4.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
session_workspace_session_list:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    cmp $64,%r13
    jbe 0f
    mov $64,%r13d
0:  xor %r14d,%r14d
    mov session_registry(%rip),%rbx
    test %rbx,%rbx
    je 6f
    add $REGISTRY_HEADER,%rbx
    mov $SESSION_MAX,%r15d
1:  cmp %r13,%r14
    jae 6f
    cmpl $2,S_USED(%rbx)
    jne 5f
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js 5f
    cmpl $2,S_USED(%rbx)
    jne 4f
    mov %r12,%rdi
    xor %eax,%eax
    mov $16,%ecx
    rep stosq
    mov S_ID(%rbx),%rax
    mov %rax,0(%r12)
    lea 8(%r12),%rdi
    lea S_NAME(%rbx),%rsi
    mov $65,%ecx
    rep movsb
    xor %eax,%eax
    cmpl $0,S_ATTACH(%rbx)
    je 2f
    or $1,%eax
2:  cmpl $0,S_VIEW_READONLY(%rbx)
    je 3f
    or $2,%eax
3:  cmpl $0,S_RUNNING(%rbx)
    je 31f
    or $4,%eax
31: mov %eax,104(%r12)
    add $128,%r12
    inc %r14d
4:  lea S_LOCK(%rbx),%rdi
    call session_unlock
5:  add $SESSION_SIZE,%rbx
    dec %r15d
    jne 1b
6:  mov %r14,%rax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

session_workspace_session_activate:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%r12
    call session_workspace_find
    test %eax,%eax
    js 1f
    mov %eax,%edi
    call session_workspace_switch
    jmp 6f
1:  mov session_registry(%rip),%rbx
    add $REGISTRY_HEADER,%rbx
    mov $SESSION_MAX,%ecx
2:  cmpl $2,S_USED(%rbx)
    jne 3f
    cmp S_ID(%rbx),%r12
    je 4f
3:  add $SESSION_SIZE,%rbx
    loop 2b
    mov $-2,%eax
    jmp 6f
4:  cmpl $0,S_ATTACH(%rbx)
    jne 5f
    mov %rbx,%rdi
    xor %esi,%esi
    mov $1,%edx
    call session_workspace_add_slot
    jmp 6f
5:  call mcp_json_begin
    lea .Lwp_focus_request(%rip),%rdi
    call mcp_json_z
    lea S_URI(%rbx),%rdi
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
    jz 51f
    xor %eax,%eax
    jmp 6f
51: mov $-5,%eax
6:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

session_workspace_search_source:
    push %rbx
    push %r12
    sub $8,%rsp
    call session_view_lock
    test %eax,%eax
    js 5f
    mov session_view_state+V_SLOT(%rip),%rbx
    mov %rbx,%rdi
    mov $SESSION_CMD_CHECKPOINT,%esi
    call session_request
    test %eax,%eax
    js 4f
    mov S_WORKER(%rbx),%edi
    mov S_CHECKPOINT_FD(%rbx),%esi
    xor %edx,%edx
    call session_open_proc_fd
    test %rax,%rax
    js 4f
    mov %eax,%r12d
    mov %eax,%edi
    call term_checkpoint_import
    mov %eax,%ebx
    mov %r12d,%edi
    mov $3,%eax
    syscall
    call session_view_unlock
    # Search scans this checkpoint synchronously. The next viewport render
    # imports its private frame again, keeping history out of pane snapshots.
    movl $0,session_view_state+V_VALID(%rip)
    mov %ebx,%eax
    jmp 5f
4:  mov %eax,%ebx
    call session_view_unlock
    mov %ebx,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

session_workspace_search_scroll:
    push %rbx
    mov %rdi,session_view_state+V_ANCHOR(%rip)
    movl $1,session_view_state+V_HISTORY(%rip)
    cmp term_primary_line(%rip),%rdi
    jb 1f
    movl $0,session_view_state+V_HISTORY(%rip)
1:  movl $0,session_view_state+V_VALID(%rip)
    call session_view_frame
    test %eax,%eax
    js 2f
    movl $1,session_view_state+V_DIRTY(%rip)
    call session_workspace_save
    xor %eax,%eax
2:  pop %rbx
    ret
.popsection # remaining optional function placement
.section .rodata
.Lwp_focus_request: .asciz "{\"op\":\"__workspace-focus\",\"session\":"
.section .note.GNU-stack,"",@progbits
