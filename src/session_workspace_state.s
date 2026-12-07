# Versioned native-view handoff. Cached frames and backend connections are
# recreated; semantic worker identity, forest, leases and pending input persist.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.equ WR_HEADER,128
.equ WR_FOREST,W_SIZE+WORKSPACE_NODES*N_SIZE+WORKSPACE_TABS*4+WORKSPACE_PANES*P_SIZE
.equ WR_FIXED,WR_HEADER+WR_FOREST
.equ WR_LIMIT,WR_FIXED+WORKSPACE_PANES*VIEW_INPUT_CAPACITY
.equ WR_NODES,WR_HEADER+W_SIZE
.equ WR_TABS,WR_NODES+WORKSPACE_NODES*N_SIZE
.equ WR_PANES,WR_TABS+WORKSPACE_TABS*4
.section .text
.globl session_workspace_state_write,session_workspace_state_read
.globl session_workspace_restore_width,session_workspace_restore_height

session_workspace_state_write:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    cmpl $1,session_workspace_model+W_ENABLED(%rip)
    jne .Lwr_write_bad
    call session_workspace_save
    lea .Lwr_record(%rip),%rdi
    xor %eax,%eax
    mov $WR_HEADER/8,%ecx
    rep stosq
    movabs $0x315253575954545a,%rax
    mov %rax,.Lwr_record(%rip)
    movl $1,.Lwr_record+8(%rip)
    movl $WR_HEADER,.Lwr_record+12(%rip)
    mov session_view_state+V_PID(%rip),%eax
    mov %eax,.Lwr_record+24(%rip)
    mov session_registry(%rip),%rax
    mov R_PID(%rax),%eax
    mov %eax,.Lwr_record+28(%rip)
    mov session_view_state+V_START(%rip),%rax
    mov %rax,.Lwr_record+32(%rip)
    mov session_view_state+V_REGFD(%rip),%eax
    mov %eax,.Lwr_record+40(%rip)
    movl $-1,.Lwr_record+44(%rip)
    mov backend_choice(%rip),%eax
    mov %eax,.Lwr_record+48(%rip)
    mov session_workspace_model+W_WIDTH(%rip),%eax
    mov %eax,.Lwr_record+56(%rip)
    mov session_workspace_model+W_HEIGHT(%rip),%eax
    mov %eax,.Lwr_record+60(%rip)
    movq $REGISTRY_SIZE,.Lwr_record+64(%rip)
    movl $WR_FOREST,.Lwr_record+72(%rip)
    movl $P_SIZE,.Lwr_record+76(%rip)
    movl $V_SIZE,.Lwr_record+80(%rip)
    mov session_workspace_model+W_COUNT(%rip),%eax
    mov %eax,.Lwr_record+84(%rip)
    mov session_view_state+V_RESULT(%rip),%eax
    mov %eax,.Lwr_record+88(%rip)
    mov session_view_state+V_SAVED_MASK(%rip),%rax
    mov %rax,.Lwr_record+96(%rip)
    mov session_workspace_fd(%rip),%eax
    mov %eax,.Lwr_record+104(%rip)
    movl $WM_SIZE,.Lwr_record+108(%rip)
    lea .Lwr_record+WR_HEADER(%rip),%rdi
    lea session_workspace_model(%rip),%rsi
    mov $WR_FOREST/8,%ecx
    rep movsq
    mov $WR_FIXED,%r12d
    xor %r13d,%r13d
    lea .Lwr_record+WR_PANES(%rip),%r14
1:  lea session_workspace_children(%rip),%rax
    mov (%rax,%r13,4),%eax
    mov %eax,P_REAP_PID(%r14)
    cmpl $0,P_USED(%r14)
    je 4f
    mov V_SLOT(%r14),%r15
    mov %r15,%rax
    sub session_registry(%rip),%rax
    cmp $REGISTRY_HEADER,%rax
    jb .Lwr_write_bad
    cmp $REGISTRY_SIZE-SESSION_SIZE,%rax
    ja .Lwr_write_bad
    mov %rax,V_SLOT(%r14)
    sub $REGISTRY_HEADER,%rax
    test $SESSION_SIZE-1,%eax
    jne .Lwr_write_bad
    mov V_ID(%r14),%rax
    cmp S_ID(%r15),%rax
    jne .Lwr_write_bad
    mov S_CONTROL_EPOCH(%r15),%rax
    mov %rax,P_SAVED_EPOCH(%r14)
    mov V_INPUTLEN(%r14),%ecx
    sub V_INPUTOFF(%r14),%ecx
    cmp $VIEW_INPUT_CAPACITY,%ecx
    ja .Lwr_write_bad
    mov %ecx,%r8d
    mov %r13d,%eax
    imul $VIEW_INPUT_CAPACITY,%eax,%eax
    lea session_workspace_input_buffers(%rip),%rsi
    add %rax,%rsi
    mov V_INPUTOFF(%r14),%eax
    add %rax,%rsi
    lea .Lwr_record(%rip),%rdi
    add %r12,%rdi
    rep movsb
    add %r8,%r12
    mov %r8d,V_INPUTLEN(%r14)
    movl $0,V_INPUTOFF(%r14)
    movl $-1,P_CACHEFD(%r14)
    movl $0,P_CACHEBYTES(%r14)
    movl $1,P_DIRTY(%r14)
    movl $1,V_DIRTY(%r14)
    movl $0,V_VALID(%r14)
    movq $-1,V_LASTREV(%r14)
    movq $0,V_LASTGFX(%r14)
4:  add $P_SIZE,%r14
    inc %r13d
    cmp $WORKSPACE_PANES,%r13d
    jb 1b
    mov %r12,.Lwr_record+16(%rip)
    lea .Lwr_record(%rip),%rdi
    mov %r12,%rsi
    call .Lwr_checksum
    mov %rax,.Lwr_record+120(%rip)
    mov %ebx,%edi
    lea .Lwr_record(%rip),%rsi
    mov %r12,%rdx
    call write_all
    jmp .Lwr_write_return
.Lwr_write_bad:
    mov $-22,%eax
.Lwr_write_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Caller is a fresh image: no active view is replaced on an import failure.
# The inherited registry/mailbox FDs keep their numbers across exec.
session_workspace_state_read:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    cmp $1,%esi
    ja .Lwr_read_invalid_entry
    mov %esi,.Lwr_restore_mode(%rip)
    movl $0,.Lwr_owns_registry(%rip)
    movl $0,.Lwr_owns_mailbox(%rip)
    xor %r13d,%r13d
    xor %r14d,%r14d
    cmpl $0,session_workspace_model+W_ENABLED(%rip)
    jne .Lwr_read_bad
    lea .Lwr_record(%rip),%rsi
    mov $WR_HEADER,%edx
    call .Lwr_read_exact
    test %rax,%rax
    js .Lwr_read_return
    movabs $0x315253575954545a,%rax
    cmp .Lwr_record(%rip),%rax
    jne .Lwr_read_bad
    cmpl $1,.Lwr_record+8(%rip)
    jne .Lwr_read_bad
    cmpl $WR_HEADER,.Lwr_record+12(%rip)
    jne .Lwr_read_bad
    mov .Lwr_record+16(%rip),%r12
    cmp $WR_FIXED,%r12
    jb .Lwr_read_bad
    cmp $WR_LIMIT,%r12
    ja .Lwr_read_bad
    cmpl $WR_FOREST,.Lwr_record+72(%rip)
    jne .Lwr_read_bad
    cmpl $P_SIZE,.Lwr_record+76(%rip)
    jne .Lwr_read_bad
    cmpl $V_SIZE,.Lwr_record+80(%rip)
    jne .Lwr_read_bad
    cmpq $REGISTRY_SIZE,.Lwr_record+64(%rip)
    jne .Lwr_read_bad
    cmpl $WM_SIZE,.Lwr_record+108(%rip)
    jne .Lwr_read_bad
    cmpl $2,.Lwr_record+48(%rip)
    ja .Lwr_read_bad
    cmpl $3,.Lwr_record+40(%rip)
    jl .Lwr_read_bad
    cmpl $3,.Lwr_record+104(%rip)
    jl .Lwr_read_bad
    mov .Lwr_record+40(%rip),%eax
    cmp .Lwr_record+104(%rip),%eax
    je .Lwr_read_bad
    mov %ebx,%edi
    lea .Lwr_record+WR_HEADER(%rip),%rsi
    lea -WR_HEADER(%r12),%rdx
    call .Lwr_read_exact
    test %rax,%rax
    js .Lwr_read_return
    mov .Lwr_record+120(%rip),%r15
    movq $0,.Lwr_record+120(%rip)
    lea .Lwr_record(%rip),%rdi
    mov %r12,%rsi
    call .Lwr_checksum
    cmp %r15,%rax
    jne .Lwr_read_bad
    mov %r15,.Lwr_record+120(%rip)
    cmpl $0,.Lwr_record+52(%rip)
    jne .Lwr_read_bad
    cmpl $0,.Lwr_record+92(%rip)
    jne .Lwr_read_bad
    cmpq $0,.Lwr_record+112(%rip)
    jne .Lwr_read_bad
    mov .Lwr_record+56(%rip),%eax
    test %eax,%eax
    je .Lwr_read_bad
    cmp $32767,%eax
    ja .Lwr_read_bad
    mov .Lwr_record+60(%rip),%edx
    test %edx,%edx
    je .Lwr_read_bad
    cmp $32767,%edx
    ja .Lwr_read_bad
    imul %rdx,%rax
    cmp $67108864,%rax
    ja .Lwr_read_bad
    mov .Lwr_record+24(%rip),%edi
    mov $39,%eax
    cmpl $0,.Lwr_restore_mode(%rip)
    jne 90f
    mov $110,%eax
90: syscall
    cmp .Lwr_record+24(%rip),%eax
    jne .Lwr_read_bad
    mov %eax,%edi
    call session_process_start
    test %rax,%rax
    je .Lwr_read_bad
    cmp .Lwr_record+32(%rip),%rax
    jne .Lwr_read_bad
    mov .Lwr_record+40(%rip),%edi
    lea .Lwr_stat(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lwr_read_return
    cmpq $REGISTRY_SIZE,.Lwr_stat+48(%rip)
    jne .Lwr_read_bad
    mov session_registry(%rip),%r13
    test %r13,%r13
    jne 91f
    xor %edi,%edi
    mov $REGISTRY_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    mov .Lwr_record+40(%rip),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lwr_read_return
    mov %rax,%r13
    movl $1,.Lwr_owns_registry(%rip)
91:
    movabs $0x315353455954545a,%rax
    cmp R_MAGIC(%r13),%rax
    jne .Lwr_read_bad
    cmpl $1,R_VERSION(%r13)
    jne .Lwr_read_bad
    mov .Lwr_record+28(%rip),%eax
    cmp R_PID(%r13),%eax
    jne .Lwr_read_bad
    mov .Lwr_record+104(%rip),%edi
    lea .Lwr_stat(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lwr_read_bad
    cmpq $WM_SIZE,.Lwr_stat+48(%rip)
    jne .Lwr_read_bad
    mov session_workspace_mailbox(%rip),%r14
    test %r14,%r14
    jne 92f
    xor %edi,%edi
    mov $WM_SIZE,%esi
    mov $3,%edx
    mov $1,%r10d
    mov .Lwr_record+104(%rip),%r8d
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    cmp $-4095,%rax
    jae .Lwr_read_bad
    mov %rax,%r14
    movl $1,.Lwr_owns_mailbox(%rip)
92:
    movabs $0x315653575954545a,%rax
    cmp WM_MAGIC(%r14),%rax
    jne .Lwr_read_bad
    mov .Lwr_record+24(%rip),%eax
    cmp WM_PID(%r14),%eax
    jne .Lwr_read_bad
    mov .Lwr_record+32(%rip),%rax
    cmp WM_START(%r14),%rax
    jne .Lwr_read_bad
    xor %r15d,%r15d
    mov $WR_FIXED,%ebx
    movl $0,.Lwr_used(%rip)
    lea .Lwr_record+WR_PANES(%rip),%r8
.Lwr_check_pane:
    cmpl $0,P_REAP_PID(%r8)
    jl .Lwr_read_bad
    mov V_INPUTLEN(%r8),%eax
    lea .Lwr_lengths(%rip),%rdx
    mov %eax,(%rdx,%r15,4)
    cmpl $0,P_USED(%r8)
    je .Lwr_next_pane
    cmpl $1,P_USED(%r8)
    jne .Lwr_read_bad
    incl .Lwr_used(%rip)
    testl $~(VF_OBSERVE|VF_LAUNCHED),V_FLAGS(%r8)
    jne .Lwr_read_bad
    cmpl $0,V_INPUTOFF(%r8)
    jne .Lwr_read_bad
    cmp $VIEW_INPUT_CAPACITY,%eax
    ja .Lwr_read_bad
    add %rax,%rbx
    cmp %r12,%rbx
    ja .Lwr_read_bad
    mov V_SLOT(%r8),%rax
    cmp $REGISTRY_HEADER,%rax
    jb .Lwr_read_bad
    cmp $REGISTRY_SIZE-SESSION_SIZE,%rax
    ja .Lwr_read_bad
    mov %rax,%rdx
    sub $REGISTRY_HEADER,%edx
    test $SESSION_SIZE-1,%edx
    jne .Lwr_read_bad
    add %r13,%rax
    mov %rax,V_SLOT(%r8)
    cmpl $2,S_USED(%rax)
    jne .Lwr_read_bad
    cmpl $1,S_ATTACH(%rax)
    jne .Lwr_read_bad
    mov V_ID(%r8),%rdx
    cmp S_ID(%rax),%rdx
    jne .Lwr_read_bad
    xor %ecx,%ecx
    lea .Lwr_record+WR_PANES(%rip),%r9
93: cmp %r15d,%ecx
    jae 94f
    cmpl $0,P_USED(%r9)
    je 95f
    cmp V_ID(%r9),%rdx
    je .Lwr_read_bad
95: add $P_SIZE,%r9
    inc %ecx
    jmp 93b
94:
    mov P_CREATED(%r8),%rdx
    cmp S_CREATED(%rax),%rdx
    jne .Lwr_read_bad
    mov V_ATTACHMENT(%r8),%rdx
    test %rdx,%rdx
    je .Lwr_read_bad
    cmp S_VIEW_TOKEN(%rax),%rdx
    jne .Lwr_read_bad
    mov .Lwr_record+24(%rip),%edx
    cmp S_VIEW_PID(%rax),%edx
    jne .Lwr_read_bad
    mov .Lwr_record+32(%rip),%rdx
    cmp S_VIEW_START(%rax),%rdx
    jne .Lwr_read_bad
    mov %rax,%r10
    lea P_URI(%r8),%rdi
    lea S_URI(%rax),%rsi
    mov $256,%ecx
    repe cmpsb
    jne .Lwr_read_bad
    mov %r10,%rax
    cmpl $2,V_COLS(%r8)
    jb .Lwr_read_bad
    cmpl $512,V_COLS(%r8)
    ja .Lwr_read_bad
    cmpl $2,V_ROWS(%r8)
    jb .Lwr_read_bad
    cmpl $256,V_ROWS(%r8)
    ja .Lwr_read_bad
    mov P_SAVED_EPOCH(%r8),%rdx
    cmp S_CONTROL_EPOCH(%rax),%rdx
    je 1f
    movl $0,V_INPUTLEN(%r8)
1:  movl $-1,P_CACHEFD(%r8)
    movl $0,P_CACHEBYTES(%r8)
    movl $1,P_DIRTY(%r8)
    movl $1,V_DIRTY(%r8)
    movl $0,V_VALID(%r8)
    movq $-1,V_LASTREV(%r8)
    movq $0,V_LASTGFX(%r8)
.Lwr_next_pane:
    add $P_SIZE,%r8
    inc %r15d
    cmp $WORKSPACE_PANES,%r15d
    jb .Lwr_check_pane
    cmp %r12,%rbx
    jne .Lwr_read_bad
    mov .Lwr_used(%rip),%eax
    test %eax,%eax
    jz .Lwr_read_bad
    cmp .Lwr_record+84(%rip),%eax
    jne .Lwr_read_bad
    cmp .Lwr_record+WR_HEADER+W_COUNT(%rip),%eax
    jne .Lwr_read_bad
    call .Lwr_validate_tree
    test %eax,%eax
    js .Lwr_read_bad
    cmpl $0,.Lwr_restore_mode(%rip)
    je .Lwr_validated
    call session_workspace_model_forget
    # Everything has validated. Publish mappings, forest and input atomically
    # with respect to this single-threaded frontend's resume entry.
    call workspace_tree_reset
    mov %r13,session_registry(%rip)
    mov %r14,session_workspace_mailbox(%rip)
    mov .Lwr_record+104(%rip),%eax
    mov %eax,session_workspace_fd(%rip)
    # The wire still carries all 64 pane records. Publish only the topology
    # here; unused records never own descriptors or viewport state.
    lea session_workspace_model(%rip),%rdi
    lea .Lwr_record+WR_HEADER(%rip),%rsi
    mov $(WR_PANES-WR_HEADER)/8,%ecx
    rep movsq
    movl $1,session_workspace_model+W_ENABLED(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    movq $0,session_workspace_cache_bytes(%rip)
    lea session_view_state(%rip),%rdi
    xor %eax,%eax
    mov $V_SIZE/8,%ecx
    rep stosq
    movl $-1,session_view_state+V_WATCHFD(%rip)
    movl $-1,session_view_state+V_SIGFD(%rip)
    movl $-1,session_view_state+V_FRAMEFD(%rip)
    movl $-1,session_view_state+V_STDIN_FLAGS(%rip)
    movl $-1,session_view_state+V_STDOUT_FLAGS(%rip)
    mov .Lwr_record+24(%rip),%eax
    mov %eax,session_view_state+V_PID(%rip)
    mov .Lwr_record+28(%rip),%eax
    mov %eax,session_view_state+V_SHARED_PID(%rip)
    mov .Lwr_record+32(%rip),%rax
    mov %rax,session_view_state+V_START(%rip)
    mov .Lwr_record+40(%rip),%eax
    mov %eax,session_view_state+V_REGFD(%rip)
    movl $1,session_view_state+V_REGOWN(%rip)
    mov .Lwr_record+48(%rip),%eax
    mov %eax,backend_choice(%rip)
    mov .Lwr_record+56(%rip),%eax
    mov %eax,session_workspace_restore_width(%rip)
    mov .Lwr_record+60(%rip),%eax
    mov %eax,session_workspace_restore_height(%rip)
    mov .Lwr_record+88(%rip),%eax
    mov %eax,session_view_state+V_RESULT(%rip)
    mov .Lwr_record+96(%rip),%rax
    mov %rax,session_view_state+V_SAVED_MASK(%rip)
    xor %r15d,%r15d
    lea .Lwr_record+WR_FIXED(%rip),%rbx
    lea session_workspace_panes(%rip),%r12
1:  imul $P_SIZE,%r15d,%eax
    lea .Lwr_record+WR_PANES(%rip),%rsi
    add %rax,%rsi
    lea session_workspace_children(%rip),%rax
    mov P_REAP_PID(%rsi),%edx
    mov %edx,(%rax,%r15,4)
    cmpl $0,P_USED(%rsi)
    je 2f
    mov %r12,%rdi
    mov $P_SIZE/8,%ecx
    rep movsq
    bts %r15,workspace_tree_pane_mask(%rip)
    mov %r15d,%eax
    imul $VIEW_INPUT_CAPACITY,%eax,%eax
    lea session_workspace_input_buffers(%rip),%rdi
    add %rax,%rdi
    mov %rbx,%rsi
    mov V_INPUTLEN(%r12),%ecx
    rep movsb
    lea .Lwr_lengths(%rip),%r8
    mov (%r8,%r15,4),%eax
    add %rax,%rbx
2:  add $P_SIZE,%r12
    inc %r15d
    cmp $WORKSPACE_PANES,%r15d
    jb 1b
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call session_workspace_load
    lea .Lwr_local(%rip),%rax
    mov %rax,session_client_actor(%rip)
    mov %rax,session_client_origin(%rip)
    lea session_view_actor(%rip),%rdi
    mov %rax,%rsi
    mov $6,%ecx
    rep movsb
    xor %eax,%eax
    jmp .Lwr_read_return
.Lwr_read_bad:
    movl $-22,.Lwr_read_status(%rip)
    jmp .Lwr_unmap
.Lwr_validated:
    movl $0,.Lwr_read_status(%rip)
.Lwr_unmap:
    cmpl $0,.Lwr_owns_mailbox(%rip)
    je 7f
    test %r14,%r14
    je 7f
    mov %r14,%rdi
    mov $WM_SIZE,%esi
    mov $11,%eax
    syscall
7:  cmpl $0,.Lwr_owns_registry(%rip)
    je 8f
    test %r13,%r13
    je 8f
    mov %r13,%rdi
    mov $REGISTRY_SIZE,%esi
    mov $11,%eax
    syscall
8:  mov .Lwr_read_status(%rip),%eax
    jmp .Lwr_read_return
.Lwr_read_invalid_entry:
    mov $-22,%eax
.Lwr_read_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lwr_validate_tree:
    push %rbx
    push %r12
    sub $8,%rsp
    lea .Lwr_seen(%rip),%rdi
    xor %eax,%eax
    mov $WORKSPACE_NODES,%ecx
    rep stosb
    movl $0,.Lwr_leaves(%rip)
    movl $0,.Lwr_focus_seen(%rip)
    mov .Lwr_record+WR_HEADER+W_TABCOUNT(%rip),%r12d
    test %r12d,%r12d
    je 8f
    cmp $WORKSPACE_TABS,%r12d
    ja 8f
    mov .Lwr_record+WR_HEADER+W_ACTIVE(%rip),%eax
    cmp %r12d,%eax
    jae 8f
    cmpl $1,.Lwr_record+WR_HEADER+W_MAXIMIZED(%rip)
    ja 8f
    xor %ebx,%ebx
1:  xor %eax,%eax
    cmp .Lwr_record+WR_HEADER+W_ACTIVE(%rip),%ebx
    sete %al
    mov %eax,.Lwr_walk_active(%rip)
    lea .Lwr_record+WR_TABS(%rip),%r8
    mov (%r8,%rbx,4),%edi
    mov $1,%esi
    mov $-1,%edx
    call .Lwr_visit
    test %eax,%eax
    js 8f
    inc %ebx
    cmp %r12d,%ebx
    jb 1b
    cmpl $1,.Lwr_focus_seen(%rip)
    jne 8f
    mov .Lwr_leaves(%rip),%eax
    cmp .Lwr_used(%rip),%eax
    jne 8f
    xor %ecx,%ecx
    lea .Lwr_record+WR_NODES(%rip),%r8
    lea .Lwr_seen(%rip),%r9
2:  cmpl $-1,N_KIND(%r8)
    je 3f
    cmpb $1,(%r9,%rcx)
    jne 8f
3:  add $N_SIZE,%r8
    inc %ecx
    cmp $WORKSPACE_NODES,%ecx
    jb 2b
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%eax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
.Lwr_visit:
    push %rbx
    push %r12
    sub $8,%rsp
    cmp $WORKSPACE_NODES,%edi
    jae 8f
    cmp $64,%esi
    ja 8f
    lea .Lwr_seen(%rip),%rax
    cmpb $0,(%rax,%rdi)
    jne 8f
    movb $1,(%rax,%rdi)
    mov %esi,%r12d
    mov %edi,0(%rsp)
    imul $N_SIZE,%edi,%edi
    lea .Lwr_record+WR_NODES(%rip),%rbx
    add %rdi,%rbx
    cmp N_PARENT(%rbx),%edx
    jne 8f
    cmpl $0,N_KIND(%rbx)
    je 3f
    cmpl $2,N_KIND(%rbx)
    ja 8f
    cmpl $100,N_RATIO(%rbx)
    jb 8f
    cmpl $900,N_RATIO(%rbx)
    ja 8f
    mov N_FIRST(%rbx),%edi
    lea 1(%r12),%esi
    mov 0(%rsp),%edx
    call .Lwr_visit
    test %eax,%eax
    js 8f
    mov N_SECOND(%rbx),%edi
    lea 1(%r12),%esi
    mov 0(%rsp),%edx
    call .Lwr_visit
    jmp 9f
3:  mov N_PANE(%rbx),%eax
    cmp $WORKSPACE_PANES,%eax
    jae 8f
    cmp .Lwr_record+WR_HEADER+W_FOCUS(%rip),%eax
    jne 4f
    cmpl $0,.Lwr_walk_active(%rip)
    je 8f
    incl .Lwr_focus_seen(%rip)
4:  imul $P_SIZE,%eax,%eax
    lea .Lwr_record+WR_PANES(%rip),%r8
    cmpl $1,P_USED(%r8,%rax)
    jne 8f
    mov 0(%rsp),%edx
    cmp P_NODE(%r8,%rax),%edx
    jne 8f
    incl .Lwr_leaves(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%eax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

.Lwr_checksum:
    movabs $0xcbf29ce484222325,%rax
    movabs $0x100000001b3,%r8
1:  test %rsi,%rsi
    je 2f
    movzbl (%rdi),%edx
    xor %rdx,%rax
    imul %r8,%rax
    inc %rdi
    dec %rsi
    jmp 1b
2:  ret
.Lwr_read_exact:
1:  test %rdx,%rdx
    jz 3f
    xor %eax,%eax
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jne 4f
    mov $-5,%rax
    ret
2:  add %rax,%rsi
    sub %rax,%rdx
    jmp 1b
3:  xor %eax,%eax
4:  ret
.section .rodata
.Lwr_local: .asciz "local"
.section .bss
.balign 16
.Lwr_record: .skip WR_LIMIT
.Lwr_stat: .skip 144
.Lwr_lengths: .skip WORKSPACE_PANES*4
.Lwr_seen: .skip WORKSPACE_NODES
.balign 4
.Lwr_used: .skip 4
.Lwr_leaves: .skip 4
.Lwr_focus_seen: .skip 4
.Lwr_walk_active: .skip 4
.Lwr_restore_mode: .skip 4
.Lwr_owns_registry: .skip 4
.Lwr_owns_mailbox: .skip 4
.Lwr_read_status: .skip 4
session_workspace_restore_width: .skip 4
session_workspace_restore_height: .skip 4
.section .note.GNU-stack,"",@progbits
