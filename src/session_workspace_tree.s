# Bounded workspace topology. No terminal model or operating-system objects are
# owned by this forest; removing a leaf cannot close or recreate its PTY.
.include "session_workspace.inc"
.section .text
.globl workspace_tree_reset,workspace_tree_add,workspace_tree_remove
.globl workspace_tree_focus,workspace_tree_tab,workspace_tree_cycle
.globl workspace_tree_adjust,workspace_tree_place,workspace_tree_list
.globl workspace_tree_direction
.globl session_workspace_model,session_workspace_nodes,session_workspace_tabs
.globl session_workspace_panes,workspace_tree_order,workspace_tree_order_count
.globl workspace_tree_pane_mask

workspace_tree_reset:
    # Never-used records remain zero BSS. Only initialized slots can contain
    # local state from an earlier forest; resource release belongs to callers.
    mov workspace_tree_pane_mask(%rip),%r8
    movq $0,workspace_tree_pane_mask(%rip)
    lea session_workspace_panes(%rip),%r9
.Lwt_reset_pane:
    test %r8,%r8
    jz .Lwt_reset_model
    bsf %r8,%rdx
    btr %rdx,%r8
    imul $P_SIZE,%rdx,%rdi
    add %r9,%rdi
    xor %eax,%eax
    mov $P_SIZE/8,%ecx
    rep stosq
    jmp .Lwt_reset_pane
.Lwt_reset_model:
    lea session_workspace_model(%rip),%rdi
    xor %eax,%eax
    mov $W_SIZE/8,%ecx
    rep stosq
    movl $-1,session_workspace_model+W_FOCUS(%rip)
    movl $-1,session_workspace_model+W_LOADED(%rip)
    lea session_workspace_nodes(%rip),%rdi
    mov $-1,%eax
    mov $WORKSPACE_NODES*N_SIZE/4,%ecx
    rep stosl
    lea session_workspace_tabs(%rip),%rdi
    mov $WORKSPACE_TABS,%ecx
    rep stosl
    ret

# eax=node index or -1; reserves it as a leaf before returning.
.Lwt_alloc:
    lea session_workspace_nodes(%rip),%r8
    xor %eax,%eax
1:  cmpl $-1,N_KIND(%r8)
    je 2f
    inc %eax
    add $N_SIZE,%r8
    cmp $WORKSPACE_NODES,%eax
    jb 1b
    mov $-1,%eax
    ret
2:  movl $0,N_KIND(%r8)
    movl $-1,N_PARENT(%r8)
    movl $500,N_RATIO(%r8)
    ret

# edi=pane index0..63, esi=1 tab,2 right,3 down. Failure leaves tree unchanged.
workspace_tree_add:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    mov %esi,%r13d
    cmp $WORKSPACE_PANES,%edi
    jae .Lwt_add_invalid
    cmp $1,%esi
    jb .Lwt_add_invalid
    cmp $3,%esi
    ja .Lwt_add_invalid
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%rbx
    add %rax,%rbx
    # Lifecycle adoption already owns any live fields in this record. Set
    # only the two empty-slot sentinels on its first topology insertion.
    bt %r12,workspace_tree_pane_mask(%rip)
    jc .Lwt_add_initialized
    bts %r12,workspace_tree_pane_mask(%rip)
    movl $-1,P_CACHEFD(%rbx)
    movl $-1,P_NODE(%rbx)
.Lwt_add_initialized:
    cmpl $-1,P_NODE(%rbx)
    jne .Lwt_add_invalid
    cmpl $WORKSPACE_PANES,session_workspace_model+W_COUNT(%rip)
    jae .Lwt_add_full
    cmpl $0,session_workspace_model+W_TABCOUNT(%rip)
    je .Lwt_add_tab
    cmp $1,%r13d
    je .Lwt_add_tab
    mov session_workspace_model+W_FOCUS(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae .Lwt_add_invalid
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r14
    add %rax,%r14
    mov P_NODE(%r14),%r15d
    cmp $WORKSPACE_NODES,%r15d
    jae .Lwt_add_invalid
    call .Lwt_alloc
    test %eax,%eax
    js .Lwt_add_full
    mov %eax,.Lwt_first(%rip)
    call .Lwt_alloc
    test %eax,%eax
    js .Lwt_add_rollback
    mov %eax,P_NODE(%rbx)
    mov %r12d,N_PANE(%r8)
    mov %r15d,N_PARENT(%r8)
    mov %eax,%r10d
    imul $N_SIZE,%r15d,%eax
    lea session_workspace_nodes(%rip),%r9
    add %rax,%r9
    mov .Lwt_first(%rip),%eax
    mov %eax,N_FIRST(%r9)
    imul $N_SIZE,%eax,%ecx
    lea session_workspace_nodes(%rip),%r8
    add %rcx,%r8
    mov N_PANE(%r9),%edx
    mov %edx,N_PANE(%r8)
    mov %r15d,N_PARENT(%r8)
    mov %eax,P_NODE(%r14)
    mov %r10d,N_SECOND(%r9)
    dec %r13d
    mov %r13d,N_KIND(%r9)
    movl $500,N_RATIO(%r9)
    jmp .Lwt_added
.Lwt_add_tab:
    mov session_workspace_model+W_TABCOUNT(%rip),%r14d
    cmp $WORKSPACE_TABS,%r14d
    jae .Lwt_add_full
    call .Lwt_alloc
    test %eax,%eax
    js .Lwt_add_full
    mov %r12d,N_PANE(%r8)
    mov %eax,P_NODE(%rbx)
    lea session_workspace_tabs(%rip),%r8
    mov %eax,(%r8,%r14,4)
    mov %r14d,session_workspace_model+W_ACTIVE(%rip)
    incl session_workspace_model+W_TABCOUNT(%rip)
.Lwt_added:
    incl session_workspace_model+W_COUNT(%rip)
    mov %r12d,session_workspace_model+W_FOCUS(%rip)
    movl $0,session_workspace_model+W_MAXIMIZED(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    xor %eax,%eax
    jmp .Lwt_add_return
.Lwt_add_rollback:
    mov .Lwt_first(%rip),%eax
    imul $N_SIZE,%eax,%eax
    lea session_workspace_nodes(%rip),%r8
    movl $-1,(%r8,%rax)
.Lwt_add_full:
    mov $-28,%eax
    jmp .Lwt_add_return
.Lwt_add_invalid:
    mov $-22,%eax
.Lwt_add_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# edi=pane. Locate the root by parent links and make its tab active.
workspace_tree_focus:
    cmp $WORKSPACE_PANES,%edi
    jae .Lwt_focus_bad
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%r8
    mov P_NODE(%r8,%rax),%eax
    cmp $WORKSPACE_NODES,%eax
    jae .Lwt_focus_bad
    lea session_workspace_nodes(%rip),%r8
    imul $N_SIZE,%eax,%edx
    # A never-used record has P_NODE=0; that is not ownership of node zero.
    cmpl $0,N_KIND(%r8,%rdx)
    jne .Lwt_focus_bad
    cmp %edi,N_PANE(%r8,%rdx)
    jne .Lwt_focus_bad
    mov $WORKSPACE_NODES,%ecx
1:  cmp $WORKSPACE_NODES,%eax
    jae .Lwt_focus_bad
    mov %eax,%r9d
    imul $N_SIZE,%eax,%edx
    mov N_PARENT(%r8,%rdx),%eax
    cmp $-1,%eax
    je 2f
    loop 1b
    jmp .Lwt_focus_bad
2:  lea session_workspace_tabs(%rip),%r8
    xor %eax,%eax
3:  cmp session_workspace_model+W_TABCOUNT(%rip),%eax
    jae .Lwt_focus_bad
    cmp (%r8,%rax,4),%r9d
    je 4f
    inc %eax
    jmp 3b
4:  mov %eax,session_workspace_model+W_ACTIVE(%rip)
    mov %edi,session_workspace_model+W_FOCUS(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    xor %eax,%eax
    ret
.Lwt_focus_bad:
    mov $-22,%eax
    ret

# eax=root index -> eax=first leaf's pane.
.Lwt_first_pane:
    lea session_workspace_nodes(%rip),%r8
1:  imul $N_SIZE,%eax,%ecx
    cmpl $0,N_KIND(%r8,%rcx)
    je 2f
    mov N_FIRST(%r8,%rcx),%eax
    jmp 1b
2:  mov N_PANE(%r8,%rcx),%eax
    ret

workspace_tree_remove:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    cmp $WORKSPACE_PANES,%edi
    jae .Lwt_remove_bad
    imul $P_SIZE,%edi,%eax
    lea session_workspace_panes(%rip),%rbx
    add %rax,%rbx
    mov P_NODE(%rbx),%r13d
    cmp $WORKSPACE_NODES,%r13d
    jae .Lwt_remove_bad
    lea session_workspace_nodes(%rip),%r8
    imul $N_SIZE,%r13d,%eax
    lea (%r8,%rax),%r9
    cmpl $0,N_KIND(%r9)
    jne .Lwt_remove_bad
    cmp N_PANE(%r9),%r12d
    jne .Lwt_remove_bad
    mov N_PARENT(%r9),%eax
    cmp $-1,%eax
    je .Lwt_remove_root
    imul $N_SIZE,%eax,%edx
    lea (%r8,%rdx),%r10
    mov N_FIRST(%r10),%ecx
    cmp %r13d,%ecx
    jne 1f
    mov N_SECOND(%r10),%ecx
1:  imul $N_SIZE,%ecx,%ecx
    lea (%r8,%rcx),%r11
    # Keep the parent's index and parent link; promote its surviving child.
    mov (%r11),%rcx
    mov %rcx,(%r10)
    mov N_SECOND(%r11),%ecx
    mov %ecx,N_SECOND(%r10)
    mov N_PANE(%r11),%rcx
    mov %rcx,N_PANE(%r10)
    movl $-1,N_KIND(%r11)
    cmpl $0,N_KIND(%r10)
    jne 2f
    imul $P_SIZE,N_PANE(%r10),%edx
    lea session_workspace_panes(%rip),%r8
    mov %eax,P_NODE(%r8,%rdx)
    jmp .Lwt_removed
2:  imul $N_SIZE,N_FIRST(%r10),%edx
    mov %eax,N_PARENT(%r8,%rdx)
    imul $N_SIZE,N_SECOND(%r10),%edx
    mov %eax,N_PARENT(%r8,%rdx)
    jmp .Lwt_removed
.Lwt_remove_root:
    lea session_workspace_tabs(%rip),%r10
    xor %ecx,%ecx
3:  cmp session_workspace_model+W_TABCOUNT(%rip),%ecx
    jae .Lwt_remove_bad
    cmp (%r10,%rcx,4),%r13d
    je 4f
    inc %ecx
    jmp 3b
4:  cmp session_workspace_model+W_ACTIVE(%rip),%ecx
    jae 5f
    decl session_workspace_model+W_ACTIVE(%rip)
5:  decl session_workspace_model+W_TABCOUNT(%rip)
6:  cmp session_workspace_model+W_TABCOUNT(%rip),%ecx
    jae .Lwt_removed
    mov 4(%r10,%rcx,4),%edx
    mov %edx,(%r10,%rcx,4)
    inc %ecx
    jmp 6b
.Lwt_removed:
    movl $-1,N_KIND(%r9)
    movl $-1,P_NODE(%rbx)
    decl session_workspace_model+W_COUNT(%rip)
    movl $0,session_workspace_model+W_MAXIMIZED(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
    mov session_workspace_model+W_TABCOUNT(%rip),%edx
    test %edx,%edx
    jz 8f
    dec %edx
    cmp session_workspace_model+W_ACTIVE(%rip),%edx
    jae 7f
    mov %edx,session_workspace_model+W_ACTIVE(%rip)
7:  cmp session_workspace_model+W_FOCUS(%rip),%r12d
    jne 9f
    mov session_workspace_model+W_ACTIVE(%rip),%eax
    lea session_workspace_tabs(%rip),%r8
    mov (%r8,%rax,4),%eax
    call .Lwt_first_pane
    mov %eax,session_workspace_model+W_FOCUS(%rip)
    jmp 9f
8:  movl $-1,session_workspace_model+W_FOCUS(%rip)
9:  xor %eax,%eax
    jmp .Lwt_remove_return
.Lwt_remove_bad:
    mov $-22,%eax
.Lwt_remove_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

# edi=+1/-1, preserves exact original wrap behavior.
workspace_tree_tab:
    push %rbx
    mov session_workspace_model+W_TABCOUNT(%rip),%ecx
    test %ecx,%ecx
    jz 3f
    mov session_workspace_model+W_ACTIVE(%rip),%eax
    add %edi,%eax
    test %eax,%eax
    jns 1f
    lea -1(%rcx),%eax
1:  cmp %ecx,%eax
    jb 2f
    xor %eax,%eax
2:  mov %eax,session_workspace_model+W_ACTIVE(%rip)
    lea session_workspace_tabs(%rip),%r8
    mov (%r8,%rax,4),%eax
    call .Lwt_first_pane
    mov %eax,session_workspace_model+W_FOCUS(%rip)
    movl $0,session_workspace_model+W_MAXIMIZED(%rip)
    movl $1,session_workspace_model+W_REPAINT(%rip)
3:  xor %eax,%eax
    pop %rbx
    ret

# Flatten active tab in stable visual order. Internal valid forest only.
workspace_tree_list:
    movl $0,workspace_tree_order_count(%rip)
    cmpl $0,session_workspace_model+W_TABCOUNT(%rip)
    je 2f
    mov session_workspace_model+W_ACTIVE(%rip),%eax
    lea session_workspace_tabs(%rip),%r8
    mov (%r8,%rax,4),%edi
    jmp .Lwt_collect
2:  ret
.Lwt_collect:
    push %rbx
    imul $N_SIZE,%edi,%edi
    lea session_workspace_nodes(%rip),%rbx
    add %rdi,%rbx
    cmpl $0,N_KIND(%rbx)
    je 1f
    mov N_FIRST(%rbx),%edi
    call .Lwt_collect
    mov N_SECOND(%rbx),%edi
    call .Lwt_collect
    jmp 2f
1:  mov workspace_tree_order_count(%rip),%eax
    mov N_PANE(%rbx),%edx
    lea workspace_tree_order(%rip),%r8
    mov %edx,(%r8,%rax,4)
    incl workspace_tree_order_count(%rip)
2:  pop %rbx
    ret

# edi=+1/-1, esi=swap instead of focus.
workspace_tree_cycle:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    call workspace_tree_list
    mov workspace_tree_order_count(%rip),%ecx
    test %ecx,%ecx
    jz 5f
    lea workspace_tree_order(%rip),%r8
    mov session_workspace_model+W_FOCUS(%rip),%edx
    xor %eax,%eax
1:  cmp (%r8,%rax,4),%edx
    je 2f
    inc %eax
    cmp %ecx,%eax
    jb 1b
    xor %eax,%eax
2:  add %ebx,%eax
    test %eax,%eax
    jns 3f
    lea -1(%rcx),%eax
3:  cmp %ecx,%eax
    jb 4f
    xor %eax,%eax
4:  mov (%r8,%rax,4),%eax
    test %r12d,%r12d
    je 41f
    imul $P_SIZE,%eax,%ecx
    imul $P_SIZE,%edx,%esi
    lea session_workspace_panes(%rip),%r8
    mov P_NODE(%r8,%rcx),%r9d
    mov P_NODE(%r8,%rsi),%r10d
    mov %r10d,P_NODE(%r8,%rcx)
    mov %r9d,P_NODE(%r8,%rsi)
    imul $N_SIZE,%r9d,%r9d
    imul $N_SIZE,%r10d,%r10d
    lea session_workspace_nodes(%rip),%r8
    mov %edx,N_PANE(%r8,%r9)
    mov %eax,N_PANE(%r8,%r10)
    jmp 42f
41: mov %eax,session_workspace_model+W_FOCUS(%rip)
42: movl $1,session_workspace_model+W_REPAINT(%rip)
5:  xor %eax,%eax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

# edi=signed ratio change for nearest parent, clamped100..900.
workspace_tree_adjust:
    mov session_workspace_model+W_FOCUS(%rip),%eax
    cmp $WORKSPACE_PANES,%eax
    jae 3f
    imul $P_SIZE,%eax,%eax
    lea session_workspace_panes(%rip),%r8
    mov P_NODE(%r8,%rax),%eax
    cmp $WORKSPACE_NODES,%eax
    jae 3f
    imul $N_SIZE,%eax,%ecx
    lea session_workspace_nodes(%rip),%r8
    mov N_PARENT(%r8,%rcx),%ecx
    cmp $-1,%ecx
    je 3f
    imul $N_SIZE,%ecx,%ecx
    cmp N_FIRST(%r8,%rcx),%eax
    je 1f
    neg %edi
1:  add N_RATIO(%r8,%rcx),%edi
    mov $100,%eax
    cmp %eax,%edi
    cmovl %eax,%edi
    mov $900,%eax
    cmp %eax,%edi
    cmovg %eax,%edi
    mov %edi,N_RATIO(%r8,%rcx)
    movl $1,session_workspace_model+W_REPAINT(%rip)
3:  xor %eax,%eax
    ret

# edi=width,esi=height,edx=tab bar height. Native renderer clips tiny panes.
workspace_tree_place:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov %esi,%r13d
    mov %edx,%ebx
    mov %edi,session_workspace_model+W_WIDTH(%rip)
    mov %esi,session_workspace_model+W_HEIGHT(%rip)
    mov %edx,session_workspace_model+W_BAR(%rip)
    lea session_workspace_panes(%rip),%r8
    mov $WORKSPACE_PANES,%ecx
1:  cmpl $0,P_VISIBLE(%r8)
    je 2f
    movl $0,P_VISIBLE(%r8)
2:  add $P_SIZE,%r8
    loop 1b
    cmpl $0,session_workspace_model+W_TABCOUNT(%rip)
    je 5f
    xor %esi,%esi
    mov %ebx,%edx
    mov %r12d,%ecx
    mov %r13d,%r8d
    sub %ebx,%r8d
    mov $1,%eax
    cmp %eax,%ecx
    cmovl %eax,%ecx
    cmp %eax,%r8d
    cmovl %eax,%r8d
    cmpl $0,session_workspace_model+W_MAXIMIZED(%rip)
    je 3f
    mov session_workspace_model+W_FOCUS(%rip),%edi
    call .Lwt_rect_leaf
    jmp 5f
3:  mov session_workspace_model+W_ACTIVE(%rip),%eax
    lea session_workspace_tabs(%rip),%r9
    mov (%r9,%rax,4),%edi
    call .Lwt_rect
5:  pop %r13
    pop %r12
    pop %rbx
    ret
# edi=node,esi=x,edx=y,ecx=width,r8d=height. Recursion bounded64 levels.
.Lwt_rect:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8d,%r15d
    imul $N_SIZE,%edi,%edi
    lea session_workspace_nodes(%rip),%rbx
    add %rdi,%rbx
    cmpl $0,N_KIND(%rbx)
    je 4f
    mov %r14d,%ecx
    cmpl $1,N_KIND(%rbx)
    je 1f
    mov %r15d,%ecx
1:  xor %r9d,%r9d
    cmp $4,%ecx
    jb 2f
    mov $2,%r9d
    sub $2,%ecx
2:  mov $2,%eax
    cmp %eax,%ecx
    cmovl %eax,%ecx
    mov %ecx,0(%rsp)
    mov %r9d,4(%rsp)
    mov %ecx,%eax
    mov N_RATIO(%rbx),%r9d
    imul %r9,%rax
    xor %edx,%edx
    mov $1000,%r9d
    div %r9
    mov $1,%edx
    cmp %edx,%eax
    cmovl %edx,%eax
    dec %ecx
    cmp %ecx,%eax
    cmovg %ecx,%eax
    mov %eax,8(%rsp)
    mov N_FIRST(%rbx),%edi
    mov %r12d,%esi
    mov %r13d,%edx
    mov %r14d,%ecx
    mov %r15d,%r8d
    cmpl $1,N_KIND(%rbx)
    jne 21f
    mov %eax,%ecx
    jmp 22f
21: mov %eax,%r8d
22: call .Lwt_rect
    mov N_SECOND(%rbx),%edi
    mov %r12d,%esi
    mov %r13d,%edx
    mov %r14d,%ecx
    mov %r15d,%r8d
    mov 0(%rsp),%r9d
    sub 8(%rsp),%r9d
    mov 8(%rsp),%eax
    add 4(%rsp),%eax
    cmpl $1,N_KIND(%rbx)
    jne 3f
    add %eax,%esi
    mov %r9d,%ecx
    jmp 31f
3:  add %eax,%edx
    mov %r9d,%r8d
31: call .Lwt_rect
    jmp 5f
4:  mov N_PANE(%rbx),%edi
    call .Lwt_rect_leaf
5:  add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lwt_rect_leaf:
    imul $P_SIZE,%edi,%edi
    lea session_workspace_panes(%rip),%r9
    add %rdi,%r9
    mov %esi,P_X(%r9)
    mov %edx,P_Y(%r9)
    mov %ecx,P_WIDTH(%r9)
    mov %r8d,P_HEIGHT(%r9)
    movl $1,P_VISIBLE(%r9)
    mov session_workspace_model+W_ACTIVE(%rip),%eax
    mov %eax,P_TAB(%r9)
    ret

# Nearest visible pane center in the requested half-plane. No wrapping across
# a window edge; hidden tabs and maximized-away panes are never candidates.
workspace_tree_direction:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    cmp $3,%edi
    ja 8f
    mov %edi,%r12d
    mov session_workspace_model+W_FOCUS(%rip),%ebx
    cmp $WORKSPACE_PANES,%ebx
    jae 8f
    imul $P_SIZE,%ebx,%eax
    lea session_workspace_panes(%rip),%r8
    add %rax,%r8
    mov P_X(%r8),%r13d
    add %r13d,%r13d
    add P_WIDTH(%r8),%r13d
    mov P_Y(%r8),%r14d
    add %r14d,%r14d
    add P_HEIGHT(%r8),%r14d
    mov $-1,%r15
    xor %r9d,%r9d
    lea session_workspace_panes(%rip),%r8
1:  cmpl $0,P_VISIBLE(%r8)
    je 6f
    cmpl $-1,P_NODE(%r8)
    je 6f
    cmp session_workspace_model+W_FOCUS(%rip),%r9d
    je 6f
    mov P_X(%r8),%edx
    add %edx,%edx
    add P_WIDTH(%r8),%edx
    sub %r13d,%edx
    mov P_Y(%r8),%ecx
    add %ecx,%ecx
    add P_HEIGHT(%r8),%ecx
    sub %r14d,%ecx
    cmp $2,%r12d
    jae 3f
    test %edx,%edx
    je 6f
    cmp $0,%r12d
    jne 2f
    test %edx,%edx
    jns 6f
    jmp 5f
2:  test %edx,%edx
    js 6f
    jmp 5f
3:  test %ecx,%ecx
    je 6f
    cmp $2,%r12d
    jne 4f
    test %ecx,%ecx
    jns 6f
    jmp 5f
4:  test %ecx,%ecx
    js 6f
5:  movslq %edx,%rax
    imul %rax,%rax
    movslq %ecx,%rdx
    imul %rdx,%rdx
    add %rdx,%rax
    cmp %r15,%rax
    jae 6f
    mov %rax,%r15
    mov %r9d,%ebx
6:  add $P_SIZE,%r8
    inc %r9d
    cmp $WORKSPACE_PANES,%r9d
    jb 1b
    mov %ebx,session_workspace_model+W_FOCUS(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%eax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .bss
.balign 16
# Keep process-local bookkeeping beside the hot model, outside its wire range.
workspace_tree_pane_mask: .skip 8
.balign 16
session_workspace_model: .skip W_SIZE
session_workspace_nodes: .skip WORKSPACE_NODES*N_SIZE
session_workspace_tabs: .skip WORKSPACE_TABS*4
session_workspace_panes: .skip WORKSPACE_PANES*P_SIZE
workspace_tree_order: .skip WORKSPACE_PANES*4
workspace_tree_order_count: .skip 4
.Lwt_first: .skip 4
.section .note.GNU-stack,"",@progbits
