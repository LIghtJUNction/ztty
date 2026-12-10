# Restore a validated forest by transferring existing native attachment leases.
# Workers, PTYs, command history and process identities are never recreated.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.equ REST_FOREST,W_SIZE+WORKSPACE_NODES*N_SIZE+WORKSPACE_TABS*4
.section .text
.globl session_workspace_restore
.macro rest_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

session_workspace_restore:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    call session_workspace_model_forget
    xor %esi,%esi
    call workspace_snapshot_validate
    test %eax,%eax
    js .Lrest_return
    mov workspace_snapshot_model+W_WIDTH(%rip),%eax
    cmp $8192,%eax
    ja .Lrest_bad
    mov workspace_snapshot_model+W_HEIGHT(%rip),%edx
    cmp $8192,%edx
    ja .Lrest_bad
    imul %rdx,%rax
    cmp $16777216,%rax
    ja .Lrest_bad
    call session_workspace_save
    movl $0,.Lrest_extra_count(%rip)
    xor %r12d,%r12d
    # Lock and recheck every immutable identity before any topology changes.
1:  cmp workspace_snapshot_model+W_COUNT(%rip),%r12d
    jae 3f
    lea workspace_snapshot_slots(%rip),%rax
    mov (%rax,%r12,8),%rbx
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lrest_return
    call .Lrest_identity
    mov %eax,%r13d
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    test %r13d,%r13d
    js .Lrest_bad
    inc %r12d
    jmp 1b
3:  xor %r12d,%r12d
    lea session_workspace_panes(%rip),%rbx
4:  cmpl $0,P_USED(%rbx)
    je 7f
    xor %ecx,%ecx
    mov V_ID(%rbx),%rax
    lea workspace_snapshot_ids(%rip),%rdx
5:  cmp workspace_snapshot_model+W_COUNT(%rip),%ecx
    jae 6f
    cmp (%rdx,%rcx,8),%rax
    je 7f
    inc %ecx
    jmp 5b
6:  mov V_INPUTLEN(%rbx),%eax
    cmp V_INPUTOFF(%rbx),%eax
    jne .Lrest_bad
    mov .Lrest_extra_count(%rip),%eax
    lea .Lrest_extras(%rip),%rdx
    mov %r12d,(%rdx,%rax,4)
    incl .Lrest_extra_count(%rip)
7:  add $P_SIZE,%rbx
    inc %r12d
    cmp $WORKSPACE_PANES,%r12d
    jb 4b
    cmpl $0,.Lrest_extra_count(%rip)
    je .Lrest_adopt
    # Export the residual forest without changing any live attachment. Save
    # and restore the pure forest and leaf node indices around this traversal.
    lea .Lrest_old_forest(%rip),%rdi
    lea session_workspace_model(%rip),%rsi
    mov $REST_FOREST/8,%ecx
    rep movsq
    lea session_workspace_panes(%rip),%rbx
    lea .Lrest_old_nodes(%rip),%rdi
    mov $WORKSPACE_PANES,%ecx
8:  mov P_NODE(%rbx),%eax
    stosl
    add $P_SIZE,%rbx
    loop 8b
    xor %r12d,%r12d
9:  cmp workspace_snapshot_model+W_COUNT(%rip),%r12d
    jae 11f
    lea workspace_snapshot_ids(%rip),%rax
    mov (%rax,%r12,8),%rdi
    call session_workspace_find
    test %eax,%eax
    js 10f
    mov %eax,%edi
    call workspace_tree_remove
10: inc %r12d
    jmp 9b
11: call mcp_json_begin
    call session_workspace_export
    mov %eax,%r13d
    mov mcp_json_output_length(%rip),%rcx
    cmp $WM_REQUEST_CAPACITY,%rcx
    ja 12f
    mov %ecx,.Lrest_residual_length(%rip)
    lea .Lrest_residual(%rip),%rdi
    lea mcp_json_output(%rip),%rsi
    rep movsb
    jmp 13f
12: mov $-22,%r13d
13: lea session_workspace_model(%rip),%rdi
    lea .Lrest_old_forest(%rip),%rsi
    mov $REST_FOREST/8,%ecx
    rep movsq
    lea session_workspace_panes(%rip),%rbx
    lea .Lrest_old_nodes(%rip),%rsi
    mov $WORKSPACE_PANES,%ecx
14: lodsl
    mov %eax,P_NODE(%rbx)
    add $P_SIZE,%rbx
    loop 14b
    test %r13d,%r13d
    js .Lrest_bad
    # Unselected panes keep their residual tabs/splits in a separate window.
    # Transfer rather than close: shell/PTY lifetime and UI scenes stay intact.
    mov .Lrest_extras(%rip),%edi
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%rdx
    mov V_SLOT(%rdx,%rax),%rax
    mov %rax,.Lrest_residual_slot(%rip)
    call session_workspace_popout
    test %eax,%eax
    js .Lrest_return
    mov $1,%r12d
15: cmp .Lrest_extra_count(%rip),%r12d
    jae 18f
    lea .Lrest_extras(%rip),%rax
    mov (%rax,%r12,4),%edi
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%rdx
    mov V_SLOT(%rdx,%rax),%r14
    mov V_FLAGS(%rdx,%rax),%r15d
    mov $3,%esi
    call session_workspace_drop
    test %eax,%eax
    js .Lrest_return
    call mcp_json_begin
    rest_text .Lrest_add
    mov .Lrest_residual_slot(%rip),%rax
    lea S_URI(%rax),%rdi
    call mcp_json_quote_z
    rest_text .Lrest_pane
    mov S_ID(%r14),%rdi
    call mcp_json_u64
    rest_text .Lrest_flags
    mov %r15d,%edi
    and $(VF_OBSERVE|VF_LAUNCHED),%edi
    call mcp_json_u64
    rest_text .Lrest_right
    call .Lrest_exchange
    test %rax,%rax
    je .Lrest_reclaim_extra
    inc %r12d
    jmp 15b
.Lrest_reclaim_extra:
    mov %r14,%rdi
    mov %r15d,%esi
    mov $2,%edx
    call session_workspace_add_slot
    jmp .Lrest_bad
18: call mcp_json_begin
    rest_text .Lrest_restore
    lea .Lrest_residual(%rip),%rdi
    mov .Lrest_residual_length(%rip),%esi
    call mcp_json_put
    call .Lrest_exchange
    test %rax,%rax
    je .Lrest_bad
.Lrest_adopt:
    xor %r12d,%r12d
19: cmp workspace_snapshot_model+W_COUNT(%rip),%r12d
    jae .Lrest_commit
    lea workspace_snapshot_ids(%rip),%rax
    mov (%rax,%r12,8),%rdi
    call session_workspace_find
    test %eax,%eax
    jns 21f
    lea workspace_snapshot_slots(%rip),%rax
    mov (%rax,%r12,8),%rbx
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lrest_return
    call .Lrest_identity
    mov %eax,%r13d
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    test %r13d,%r13d
    js .Lrest_bad
    mov %rbx,%rdi
    xor %esi,%esi
    mov $2,%edx
    call session_workspace_add_slot
    test %eax,%eax
    js .Lrest_return
    lea workspace_snapshot_ids(%rip),%rax
    mov (%rax,%r12,8),%rdi
    call session_workspace_find
    test %eax,%eax
    js .Lrest_bad
21: lea .Lrest_map(%rip),%rdx
    mov %eax,(%rdx,%r12,4)
    inc %r12d
    jmp 19b
.Lrest_commit:
    call session_workspace_save
    lea session_workspace_model(%rip),%rdi
    lea workspace_snapshot_model(%rip),%rsi
    mov $W_SIZE/8,%ecx
    rep movsq
    lea session_workspace_nodes(%rip),%rdi
    lea workspace_snapshot_nodes(%rip),%rsi
    mov $WORKSPACE_NODES*N_SIZE/8,%ecx
    rep movsq
    lea session_workspace_tabs(%rip),%rdi
    lea workspace_snapshot_tabs(%rip),%rsi
    mov $WORKSPACE_TABS/2,%ecx
    rep movsq
    mov session_workspace_model+W_FOCUS(%rip),%eax
    lea .Lrest_map(%rip),%rdx
    mov (%rdx,%rax,4),%eax
    mov %eax,session_workspace_model+W_FOCUS(%rip)
    movl $1,session_workspace_model+W_ENABLED(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    movl $-1,session_workspace_model+W_LOADED(%rip)
    xor %r12d,%r12d
    lea session_workspace_nodes(%rip),%rbx
22: cmpl $0,N_KIND(%rbx)
    jne 23f
    mov N_PANE(%rbx),%eax
    lea .Lrest_map(%rip),%rdx
    mov (%rdx,%rax,4),%eax
    mov %eax,N_PANE(%rbx)
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%rdx
    mov %r12d,P_NODE(%rdx,%rax)
    movl $1,P_DIRTY(%rdx,%rax)
23: add $N_SIZE,%rbx
    inc %r12d
    cmp $WORKSPACE_NODES,%r12d
    jb 22b
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    call session_workspace_refresh
    test %eax,%eax
    js .Lrest_return
    mov session_workspace_model+W_WIDTH(%rip),%edi
    mov session_workspace_model+W_HEIGHT(%rip),%esi
    call session_view_present_size
    test %eax,%eax
    js .Lrest_return
    call session_workspace_save
    xor %eax,%eax
    jmp .Lrest_return
.Lrest_bad:
    mov $-22,%eax
.Lrest_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# rbx slot, r12 staged ordinal, slot locked. Exact identity and same display.
.Lrest_identity:
    cmpl $2,S_USED(%rbx)
    jne 3f
    lea workspace_snapshot_ids(%rip),%rax
    mov (%rax,%r12,8),%rax
    cmp S_ID(%rbx),%rax
    jne 3f
    lea workspace_snapshot_created(%rip),%rax
    mov (%rax,%r12,8),%rax
    cmp S_CREATED(%rbx),%rax
    jne 3f
    cmpl $1,S_ATTACH(%rbx)
    jne 3f
    mov session_workspace_display(%rip),%rax
    cmp S_VIEW_DISPLAY(%rbx),%rax
    jne 3f
    sub $8,%rsp
    mov S_VIEW_PID(%rbx),%edi
    call session_process_start
    add $8,%rsp
    test %rax,%rax
    je 3f
    cmp S_VIEW_START(%rbx),%rax
    jne 3f
    xor %eax,%eax
    ret
3:  mov $-116,%eax
    ret
.Lrest_exchange:
    sub $8,%rsp
    xor %edi,%edi
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rdi
    call session_rpc_result
    add $8,%rsp
    ret
.section .rodata
.Lrest_add: .asciz "{\"op\":\"__workspace-add\",\"session\":"
.Lrest_pane: .asciz ",\"pane\":"
.Lrest_flags: .asciz ",\"flags\":"
.Lrest_right: .asciz ",\"layout\":\"right\""
.Lrest_restore: .asciz "{\"op\":\"restore-layout\",\"layout\":"
.section .bss
.balign 8
.Lrest_extra_count: .skip 4
.Lrest_residual_length: .skip 4
.Lrest_residual_slot: .skip 8
.Lrest_extras: .skip WORKSPACE_PANES*4
.Lrest_old_nodes: .skip WORKSPACE_PANES*4
.Lrest_map: .skip WORKSPACE_PANES*4
.Lrest_old_forest: .skip REST_FOREST
.Lrest_residual: .skip WM_REQUEST_CAPACITY
.section .note.GNU-stack,"",@progbits
