# Version2 workspace snapshots. Parsing and topology validation are staged;
# this module never attaches, starts, closes or changes a live session.
.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.section .text
.globl workspace_snapshot_validate,session_workspace_export
.globl workspace_snapshot_model,workspace_snapshot_nodes,workspace_snapshot_tabs
.globl workspace_snapshot_slots,workspace_snapshot_ids,workspace_snapshot_created
.globl workspace_snapshot_node_count

.macro ws_get key
    movq %r12,%rdi
    leaq \key(%rip),%rsi
    call mcp_json_get
.endm
.macro ws_uint key
    ws_get \key
    movq %rax,%rdi
    call mcp_json_uint
    testl %edx,%edx
    jz .Lws_validate_bad
.endm
.macro ws_text label
    leaq \label(%rip),%rdi
    call mcp_json_z
.endm

# JSON node / flags (bit0 trusted detached restore) ->0 or negative errno.
# Successful publication replaces all staged arrays together. Any failure
# leaves the previous published snapshot and the entire live forest intact.
workspace_snapshot_validate:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40,%rsp
    movq %rdi,%r12
    testl $-2,%esi
    jnz .Lws_validate_bad
    movl %esi,.Lws_flags(%rip)
    call .Lws_clear
    testq %r12,%r12
    jz .Lws_validate_bad
    cmpl $J_OBJECT,J_TYPE(%r12)
    jne .Lws_validate_bad
    cmpl $8,J_LENGTH(%r12)
    jne .Lws_validate_bad
    ws_uint .Lws_version
    cmpq $2,%rax
    jne .Lws_validate_bad
    ws_uint .Lws_width
    cmpq $1,%rax
    jb .Lws_validate_bad
    cmpq $32767,%rax
    ja .Lws_validate_bad
    movl %eax,.Lws_model+W_WIDTH(%rip)
    ws_uint .Lws_height
    cmpq $1,%rax
    jb .Lws_validate_bad
    cmpq $32767,%rax
    ja .Lws_validate_bad
    movl %eax,.Lws_model+W_HEIGHT(%rip)
    movl .Lws_model+W_WIDTH(%rip),%edx
    imulq %rdx,%rax
    cmpq $67108864,%rax
    ja .Lws_validate_bad
    ws_get .Lws_tabs_key
    testq %rax,%rax
    jz .Lws_validate_bad
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lws_validate_bad
    movl J_LENGTH(%rax),%edx
    cmpl $1,%edx
    jb .Lws_validate_bad
    cmpl $WORKSPACE_TABS,%edx
    ja .Lws_validate_bad
    movl %edx,.Lws_model+W_TABCOUNT(%rip)
    movq J_CHILD(%rax),%rax
    movq %rax,.Lws_tabs_json(%rip)
    ws_uint .Lws_active
    movl .Lws_model+W_TABCOUNT(%rip),%edx
    cmpq %rdx,%rax
    jae .Lws_validate_bad
    movl %eax,.Lws_model+W_ACTIVE(%rip)
    ws_get .Lws_maximized
    movq %rax,%rdi
    call mcp_json_bool
    testl %edx,%edx
    jz .Lws_validate_bad
    cmpq $1,%rax
    ja .Lws_validate_bad
    movl %eax,.Lws_model+W_MAXIMIZED(%rip)
    ws_get .Lws_focused
    movq %rax,.Lws_focus_json(%rip)
    movq %rax,%rdi
    call .Lws_uri_node
    testl %eax,%eax
    js .Lws_validate_return
    ws_get .Lws_nodes_key
    testq %rax,%rax
    jz .Lws_validate_bad
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lws_validate_bad
    movl J_LENGTH(%rax),%edx
    cmpl $1,%edx
    jb .Lws_validate_bad
    cmpl $WORKSPACE_NODES,%edx
    ja .Lws_validate_bad
    movl %edx,.Lws_node_count(%rip)
    movq J_CHILD(%rax),%r12
    xorl %ebx,%ebx
.Lws_validate_nodes:
    cmpl .Lws_node_count(%rip),%ebx
    jae .Lws_validate_tabs_start
    testq %r12,%r12
    jz .Lws_validate_bad
    cmpl $J_OBJECT,J_TYPE(%r12)
    jne .Lws_validate_bad
    cmpl $4,J_LENGTH(%r12)
    jne .Lws_validate_bad
    imull $N_SIZE,%ebx,%eax
    leaq .Lws_nodes(%rip),%r13
    addq %rax,%r13
    ws_get .Lws_pane
    testq %rax,%rax
    jz .Lws_validate_split
    movq %rax,%r14
    movq %rax,%rdi
    call .Lws_uri_node
    testl %eax,%eax
    js .Lws_validate_return
    movl .Lws_model+W_COUNT(%rip),%ebp
    cmpl $WORKSPACE_PANES,%ebp
    jae .Lws_validate_bad
    ws_uint .Lws_id
    testq %rax,%rax
    jz .Lws_validate_bad
    movq %rax,0(%rsp)
    ws_uint .Lws_created
    testq %rax,%rax
    jz .Lws_validate_bad
    movq %rax,8(%rsp)
    ws_uint .Lws_broker
    testq %rax,%rax
    jz .Lws_validate_bad
    movl %eax,%edx
    cmpq %rdx,%rax
    jne .Lws_validate_bad
    movl %eax,.Lws_broker_pid(%rip)
    xorl %ecx,%ecx
    leaq .Lws_ids(%rip),%rdx
    movq 0(%rsp),%rax
.Lws_validate_unique_id:
    cmpl %ebp,%ecx
    jae .Lws_validate_resolve
    cmpq (%rdx,%rcx,8),%rax
    je .Lws_validate_bad
    incl %ecx
    jmp .Lws_validate_unique_id
.Lws_validate_resolve:
    movq J_DATA(%r14),%rdi
    call session_workspace_resolve
    testq %rax,%rax
    jz .Lws_validate_stale
    movq %rax,%r15
    movq %rax,%rdi
    movq 0(%rsp),%rsi
    movq 8(%rsp),%rdx
    call .Lws_slot
    testl %eax,%eax
    js .Lws_validate_return
    movq %r14,%rdi
    leaq S_URI(%r15),%rsi
    movl $(S_TITLE-S_URI),%edx
    call .Lws_equal_bounded
    testl %eax,%eax
    jz .Lws_validate_stale
    xorl %ecx,%ecx
    leaq .Lws_slots(%rip),%rdx
.Lws_validate_unique_slot:
    cmpl %ebp,%ecx
    jae .Lws_validate_leaf_store
    cmpq (%rdx,%rcx,8),%r15
    je .Lws_validate_bad
    incl %ecx
    jmp .Lws_validate_unique_slot
.Lws_validate_leaf_store:
    movq %r15,(%rdx,%rbp,8)
    leaq .Lws_ids(%rip),%rdx
    movq 0(%rsp),%rax
    movq %rax,(%rdx,%rbp,8)
    leaq .Lws_created_values(%rip),%rdx
    movq 8(%rsp),%rax
    movq %rax,(%rdx,%rbp,8)
    movl $0,N_KIND(%r13)
    movl %ebp,N_PANE(%r13)
    movl $500,N_RATIO(%r13)
    leaq .Lws_depth(%rip),%rdx
    movb $1,(%rdx,%rbx)
    movq .Lws_focus_json(%rip),%rdi
    movq J_DATA(%r14),%rsi
    call mcp_json_string_equal
    leaq .Lws_has_focus(%rip),%rdx
    movb %al,(%rdx,%rbx)
    testl %eax,%eax
    jz .Lws_validate_leaf_done
    movl %ebp,.Lws_model+W_FOCUS(%rip)
.Lws_validate_leaf_done:
    incl .Lws_model+W_COUNT(%rip)
    jmp .Lws_validate_next
.Lws_validate_split:
    ws_get .Lws_axis
    movq %rax,%r14
    movq %rax,%rdi
    leaq .Lws_vertical(%rip),%rsi
    call mcp_json_string_equal
    movl $1,%ebp
    testl %eax,%eax
    jnz .Lws_validate_axis
    movq %r14,%rdi
    leaq .Lws_horizontal(%rip),%rsi
    call mcp_json_string_equal
    testl %eax,%eax
    jz .Lws_validate_bad
    movl $2,%ebp
.Lws_validate_axis:
    movl %ebp,N_KIND(%r13)
    ws_uint .Lws_ratio
    cmpq $100,%rax
    jb .Lws_validate_bad
    cmpq $900,%rax
    ja .Lws_validate_bad
    movl %eax,N_RATIO(%r13)
    ws_uint .Lws_first
    cmpq %rbx,%rax
    jae .Lws_validate_bad
    movl %eax,N_FIRST(%r13)
    movl %eax,%r14d
    ws_uint .Lws_second
    cmpq %rbx,%rax
    jae .Lws_validate_bad
    cmpl %r14d,%eax
    je .Lws_validate_bad
    movl %eax,N_SECOND(%r13)
    movl %eax,%r15d
    leaq .Lws_consumed(%rip),%rdx
    cmpb $0,(%rdx,%r14)
    jne .Lws_validate_bad
    cmpb $0,(%rdx,%r15)
    jne .Lws_validate_bad
    movb $1,(%rdx,%r14)
    movb $1,(%rdx,%r15)
    leaq .Lws_depth(%rip),%rdx
    movzbl (%rdx,%r14),%eax
    movzbl (%rdx,%r15),%ecx
    cmpl %ecx,%eax
    cmovbl %ecx,%eax
    incl %eax
    cmpl $64,%eax
    ja .Lws_validate_bad
    movb %al,(%rdx,%rbx)
    leaq .Lws_has_focus(%rip),%rdx
    movb (%rdx,%r14),%al
    orb (%rdx,%r15),%al
    movb %al,(%rdx,%rbx)
    imull $N_SIZE,%r14d,%eax
    leaq .Lws_nodes(%rip),%rdx
    movl %ebx,N_PARENT(%rdx,%rax)
    imull $N_SIZE,%r15d,%eax
    movl %ebx,N_PARENT(%rdx,%rax)
.Lws_validate_next:
    movq J_NEXT(%r12),%r12
    incl %ebx
    jmp .Lws_validate_nodes
.Lws_validate_tabs_start:
    testq %r12,%r12
    jnz .Lws_validate_bad
    movq .Lws_tabs_json(%rip),%r12
    xorl %ebx,%ebx
.Lws_validate_tabs:
    cmpl .Lws_model+W_TABCOUNT(%rip),%ebx
    jae .Lws_validate_finish
    testq %r12,%r12
    jz .Lws_validate_bad
    movq %r12,%rdi
    call mcp_json_uint
    testl %edx,%edx
    jz .Lws_validate_bad
    movl .Lws_node_count(%rip),%edx
    cmpq %rdx,%rax
    jae .Lws_validate_bad
    leaq .Lws_consumed(%rip),%rdx
    cmpb $0,(%rdx,%rax)
    jne .Lws_validate_bad
    movb $1,(%rdx,%rax)
    leaq .Lws_tabs(%rip),%rdx
    movl %eax,(%rdx,%rbx,4)
    cmpl .Lws_model+W_ACTIVE(%rip),%ebx
    jne .Lws_validate_tab_next
    leaq .Lws_has_focus(%rip),%rdx
    cmpb $1,(%rdx,%rax)
    jne .Lws_validate_bad
.Lws_validate_tab_next:
    movq J_NEXT(%r12),%r12
    incl %ebx
    jmp .Lws_validate_tabs
.Lws_validate_finish:
    testq %r12,%r12
    jnz .Lws_validate_bad
    cmpl $0,.Lws_model+W_COUNT(%rip)
    je .Lws_validate_bad
    cmpl $-1,.Lws_model+W_FOCUS(%rip)
    je .Lws_validate_bad
    xorl %ecx,%ecx
    leaq .Lws_consumed(%rip),%rdx
.Lws_validate_reachable:
    cmpl .Lws_node_count(%rip),%ecx
    jae .Lws_validate_publish
    cmpb $1,(%rdx,%rcx)
    jne .Lws_validate_bad
    incl %ecx
    jmp .Lws_validate_reachable
.Lws_validate_publish:
    leaq .Lws_model(%rip),%rsi
    leaq workspace_snapshot_model(%rip),%rdi
    movl $(.Lws_published_size/8),%ecx
    rep movsq
    movl .Lws_node_count(%rip),%eax
    movl %eax,workspace_snapshot_node_count(%rip)
    xorl %eax,%eax
    jmp .Lws_validate_return
.Lws_validate_stale:
    movl $-116,%eax
    jmp .Lws_validate_return
.Lws_validate_bad:
    movl $-22,%eax
.Lws_validate_return:
    movslq %eax,%rax
    addq $40,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Scratch initialization is isolated from the published result.
.Lws_clear:
    leaq .Lws_model(%rip),%rdi
    xorl %eax,%eax
    movl $(.Lws_scratch_size/8),%ecx
    rep stosq
    movl $-1,.Lws_model+W_FOCUS(%rip)
    movl $-1,.Lws_model+W_LOADED(%rip)
    movl $1,.Lws_model+W_ENABLED(%rip)
    movl $1,.Lws_model+W_REPAINT(%rip)
    leaq .Lws_nodes(%rip),%rdi
    movl $-1,%eax
    movl $(WORKSPACE_NODES*N_SIZE/4+WORKSPACE_TABS),%ecx
    rep stosl
    ret

# Enforce the URI syntax and Unicode whitespace/control restrictions before
# invoking any resolver. Strings must be complete ztty://origin/session URIs.
.Lws_uri_node:
    testq %rdi,%rdi
    jz .Lws_uri_bad
    cmpl $J_STRING,J_TYPE(%rdi)
    jne .Lws_uri_bad
    movl J_LENGTH(%rdi),%esi
    movq J_DATA(%rdi),%rdi
.Lws_uri_bytes:
    cmpl $10,%esi
    jb .Lws_uri_bad
    cmpl $2048,%esi
    ja .Lws_uri_bad
    cmpl $0x7974747a,(%rdi)
    jne .Lws_uri_bad
    cmpw $0x2f3a,4(%rdi)
    jne .Lws_uri_bad
    cmpb $47,6(%rdi)
    jne .Lws_uri_bad
    cmpb $47,7(%rdi)
    je .Lws_uri_bad
    movl $7,%ecx
.Lws_uri_slash:
    cmpl %esi,%ecx
    jae .Lws_uri_bad
    cmpb $47,(%rdi,%rcx)
    je .Lws_uri_name
    incl %ecx
    jmp .Lws_uri_slash
.Lws_uri_name:
    incl %ecx
    cmpl %esi,%ecx
    jae .Lws_uri_bad
    pushq %rbx
    pushq %rbp
    subq $8,%rsp
    movq %rdi,%rbx
    movl %esi,%ebp
.Lws_uri_scan:
    testl %ebp,%ebp
    jz .Lws_uri_good
    movq %rbx,%rdi
    movl %ebp,%esi
    call mcp_json_utf8_decode
    testl %ecx,%ecx
    jz .Lws_uri_scan_bad
    cmpl $32,%eax
    jbe .Lws_uri_scan_bad
    leal -0x7f(%rax),%ecx
    cmpl $0x21,%ecx
    jbe .Lws_uri_scan_bad
    cmpl $0x1680,%eax
    je .Lws_uri_scan_bad
    leal -0x2000(%rax),%ecx
    cmpl $10,%ecx
    jbe .Lws_uri_scan_bad
    leal -0x2028(%rax),%ecx
    cmpl $1,%ecx
    jbe .Lws_uri_scan_bad
    cmpl $0x202f,%eax
    je .Lws_uri_scan_bad
    cmpl $0x205f,%eax
    je .Lws_uri_scan_bad
    cmpl $0x3000,%eax
    je .Lws_uri_scan_bad
    addq %rdx,%rbx
    subl %edx,%ebp
    jmp .Lws_uri_scan
.Lws_uri_good:
    xorl %eax,%eax
    jmp .Lws_uri_scan_return
.Lws_uri_scan_bad:
    movl $-22,%eax
.Lws_uri_scan_return:
    addq $8,%rsp
    popq %rbp
    popq %rbx
    ret
.Lws_uri_bad:
    movl $-22,%eax
    ret

# JSON string / fixed-size NUL-terminated field / capacity ->exact equality.
.Lws_equal_bounded:
    testq %rdi,%rdi
    jz .Lws_equal_no
    cmpl $J_STRING,J_TYPE(%rdi)
    jne .Lws_equal_no
    movl J_LENGTH(%rdi),%ecx
    cmpl %edx,%ecx
    jae .Lws_equal_no
    cmpb $0,(%rsi,%rcx)
    jne .Lws_equal_no
    movq J_DATA(%rdi),%rdi
    repe cmpsb
    sete %al
    movzbl %al,%eax
    ret
.Lws_equal_no:
    xorl %eax,%eax
    ret

# Registry slot / saved id / saved creation ->0/-ESTALE. Pointer alignment
# and all immutable identities are checked before reading attachment state.
.Lws_slot:
    pushq %rbx
    movq %rdi,%rbx
    movq session_registry(%rip),%r8
    testq %r8,%r8
    jz .Lws_slot_bad
    leaq REGISTRY_HEADER(%r8),%rax
    subq %rax,%rdi
    cmpq $(SESSION_MAX*SESSION_SIZE),%rdi
    jae .Lws_slot_bad
    testq $(SESSION_SIZE-1),%rdi
    jnz .Lws_slot_bad
    testq %rsi,%rsi
    jz .Lws_slot_bad
    testq %rdx,%rdx
    jz .Lws_slot_bad
    cmpl $2,S_USED(%rbx)
    jne .Lws_slot_bad
    cmpq S_ID(%rbx),%rsi
    jne .Lws_slot_bad
    cmpq S_CREATED(%rbx),%rdx
    jne .Lws_slot_bad
    movl .Lws_broker_pid(%rip),%eax
    testl %eax,%eax
    jz .Lws_slot_bad
    cmpl R_PID(%r8),%eax
    jne .Lws_slot_bad
    cmpl $1,S_ATTACH(%rbx)
    je .Lws_slot_attached
    cmpl $0,S_ATTACH(%rbx)
    jne .Lws_slot_bad
    testl $1,.Lws_flags(%rip)
    jz .Lws_slot_bad
    jmp .Lws_slot_good
.Lws_slot_attached:
    movq session_workspace_display(%rip),%rax
    cmpq S_VIEW_DISPLAY(%rbx),%rax
    jne .Lws_slot_bad
    movl S_VIEW_PID(%rbx),%edi
    testl %edi,%edi
    jz .Lws_slot_bad
    call session_process_start
    testq %rax,%rax
    jz .Lws_slot_bad
    cmpq S_VIEW_START(%rbx),%rax
    jne .Lws_slot_bad
.Lws_slot_good:
    xorl %eax,%eax
    popq %rbx
    ret
.Lws_slot_bad:
    movl $-116,%eax
    popq %rbx
    ret

# Export gathers and validates a postorder snapshot before appending JSON.
# The caller's envelope prefix survives any identity, topology or output error.
session_workspace_export:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movq mcp_json_output_length(%rip),%rax
    movq %rax,0(%rsp)
    movl mcp_json_output_error(%rip),%eax
    movl %eax,8(%rsp)
    testl %eax,%eax
    js .Lws_export_return
    movl $0,.Lws_flags(%rip)
    call .Lws_clear
    leaq session_workspace_model(%rip),%r12
    movl W_WIDTH(%r12),%eax
    cmpl $1,%eax
    jb .Lws_export_bad
    cmpl $32767,%eax
    ja .Lws_export_bad
    movl %eax,.Lws_model+W_WIDTH(%rip)
    movl W_HEIGHT(%r12),%edx
    cmpl $1,%edx
    jb .Lws_export_bad
    cmpl $32767,%edx
    ja .Lws_export_bad
    movl %edx,.Lws_model+W_HEIGHT(%rip)
    imulq %rdx,%rax
    cmpq $67108864,%rax
    ja .Lws_export_bad
    movl W_TABCOUNT(%r12),%eax
    cmpl $1,%eax
    jb .Lws_export_bad
    cmpl $WORKSPACE_TABS,%eax
    ja .Lws_export_bad
    movl %eax,.Lws_model+W_TABCOUNT(%rip)
    movl W_ACTIVE(%r12),%edx
    cmpl %eax,%edx
    jae .Lws_export_bad
    movl %edx,.Lws_model+W_ACTIVE(%rip)
    movl W_MAXIMIZED(%r12),%eax
    cmpl $1,%eax
    ja .Lws_export_bad
    movl %eax,.Lws_model+W_MAXIMIZED(%rip)
    movl W_FOCUS(%r12),%eax
    cmpl $WORKSPACE_PANES,%eax
    jae .Lws_export_bad
    movl %eax,.Lws_export_focus(%rip)
    movq session_registry(%rip),%rax
    testq %rax,%rax
    jz .Lws_export_stale
    movl R_PID(%rax),%eax
    testl %eax,%eax
    jz .Lws_export_stale
    movl %eax,.Lws_broker_pid(%rip)
    xorl %ebx,%ebx
.Lws_export_tabs:
    cmpl .Lws_model+W_TABCOUNT(%rip),%ebx
    jae .Lws_export_collected
    leaq session_workspace_tabs(%rip),%rdx
    movl (%rdx,%rbx,4),%edi
    movl $1,%esi
    movl $-1,%edx
    call .Lws_export_node
    testl %eax,%eax
    js .Lws_export_rollback
    leaq .Lws_tabs(%rip),%rdx
    movl %eax,(%rdx,%rbx,4)
    cmpl .Lws_model+W_ACTIVE(%rip),%ebx
    jne .Lws_export_tab_next
    leaq .Lws_has_focus(%rip),%rdx
    cmpb $1,(%rdx,%rax)
    jne .Lws_export_bad
.Lws_export_tab_next:
    incl %ebx
    jmp .Lws_export_tabs
.Lws_export_collected:
    movl .Lws_model+W_COUNT(%rip),%eax
    testl %eax,%eax
    jz .Lws_export_bad
    cmpl W_COUNT(%r12),%eax
    jne .Lws_export_bad
    cmpl $-1,.Lws_model+W_FOCUS(%rip)
    je .Lws_export_bad
    xorl %ecx,%ecx
    leaq session_workspace_nodes(%rip),%rdx
    leaq .Lws_visited(%rip),%r8
.Lws_export_orphans:
    cmpl $WORKSPACE_NODES,%ecx
    jae .Lws_export_json
    cmpl $-1,N_KIND(%rdx)
    je .Lws_export_orphan_next
    cmpb $1,(%r8,%rcx)
    jne .Lws_export_bad
.Lws_export_orphan_next:
    incl %ecx
    addq $N_SIZE,%rdx
    jmp .Lws_export_orphans
.Lws_export_json:
    ws_text .Lws_json_start
    movl .Lws_model+W_WIDTH(%rip),%edi
    call mcp_json_u64
    ws_text .Lws_json_height
    movl .Lws_model+W_HEIGHT(%rip),%edi
    call mcp_json_u64
    ws_text .Lws_json_tabs
    xorl %ebx,%ebx
.Lws_export_json_tabs:
    cmpl .Lws_model+W_TABCOUNT(%rip),%ebx
    jae .Lws_export_json_focus
    testl %ebx,%ebx
    jz .Lws_export_json_tab_value
    movl $44,%edi
    call mcp_json_byte
.Lws_export_json_tab_value:
    leaq .Lws_tabs(%rip),%rax
    movl (%rax,%rbx,4),%edi
    call mcp_json_u64
    incl %ebx
    jmp .Lws_export_json_tabs
.Lws_export_json_focus:
    ws_text .Lws_json_active
    movl .Lws_model+W_ACTIVE(%rip),%edi
    call mcp_json_u64
    ws_text .Lws_json_focused
    movl .Lws_model+W_FOCUS(%rip),%eax
    shlq $8,%rax
    leaq .Lws_uris(%rip),%rdi
    addq %rax,%rdi
    call mcp_json_quote_z
    ws_text .Lws_json_maximized
    movl .Lws_model+W_MAXIMIZED(%rip),%edi
    call mcp_json_true
    ws_text .Lws_json_nodes
    xorl %ebx,%ebx
.Lws_export_json_node:
    cmpl .Lws_node_count(%rip),%ebx
    jae .Lws_export_json_end
    testl %ebx,%ebx
    jz .Lws_export_json_node_value
    movl $44,%edi
    call mcp_json_byte
.Lws_export_json_node_value:
    imull $N_SIZE,%ebx,%eax
    leaq .Lws_nodes(%rip),%r13
    addq %rax,%r13
    cmpl $0,N_KIND(%r13)
    jne .Lws_export_json_split
    movl N_PANE(%r13),%ebp
    ws_text .Lws_json_pane
    movl %ebp,%eax
    shlq $8,%rax
    leaq .Lws_uris(%rip),%rdi
    addq %rax,%rdi
    call mcp_json_quote_z
    ws_text .Lws_json_id
    leaq .Lws_ids(%rip),%rax
    movq (%rax,%rbp,8),%rdi
    call mcp_json_u64
    ws_text .Lws_json_created
    leaq .Lws_created_values(%rip),%rax
    movq (%rax,%rbp,8),%rdi
    call mcp_json_u64
    ws_text .Lws_json_broker
    movl .Lws_broker_pid(%rip),%edi
    call mcp_json_u64
    jmp .Lws_export_json_close_node
.Lws_export_json_split:
    ws_text .Lws_json_axis
    leaq .Lws_vertical(%rip),%rdi
    cmpl $1,N_KIND(%r13)
    je .Lws_export_json_axis_value
    leaq .Lws_horizontal(%rip),%rdi
.Lws_export_json_axis_value:
    call mcp_json_quote_z
    ws_text .Lws_json_ratio
    movl N_RATIO(%r13),%edi
    call mcp_json_u64
    ws_text .Lws_json_first
    movl N_FIRST(%r13),%edi
    call mcp_json_u64
    ws_text .Lws_json_second
    movl N_SECOND(%r13),%edi
    call mcp_json_u64
.Lws_export_json_close_node:
    movl $125,%edi
    call mcp_json_byte
    incl %ebx
    jmp .Lws_export_json_node
.Lws_export_json_end:
    ws_text .Lws_json_end
    movl mcp_json_output_error(%rip),%eax
    testl %eax,%eax
    js .Lws_export_rollback
    xorl %eax,%eax
    jmp .Lws_export_return
.Lws_export_stale:
    movl $-116,%eax
    jmp .Lws_export_rollback
.Lws_export_bad:
    movl $-22,%eax
.Lws_export_rollback:
    movq 0(%rsp),%rdx
    movq %rdx,mcp_json_output_length(%rip)
    movl 8(%rsp),%edx
    movl %edx,mcp_json_output_error(%rip)
.Lws_export_return:
    movslq %eax,%rax
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Native forest node / depth / expected parent -> new postorder index/error.
.Lws_export_node:
    cmpl $WORKSPACE_NODES,%edi
    jae .Lws_node_bad_early
    cmpl $64,%esi
    ja .Lws_node_bad_early
    leaq .Lws_visited(%rip),%rax
    cmpb $0,(%rax,%rdi)
    jne .Lws_node_bad_early
    movb $1,(%rax,%rdi)
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movl %edi,%r14d
    movl %esi,%r15d
    imull $N_SIZE,%edi,%eax
    leaq session_workspace_nodes(%rip),%r12
    addq %rax,%r12
    cmpl N_PARENT(%r12),%edx
    jne .Lws_node_bad
    cmpl $0,N_KIND(%r12)
    jne .Lws_node_split
    movl N_PANE(%r12),%ebp
    cmpl $WORKSPACE_PANES,%ebp
    jae .Lws_node_bad
    imull $P_SIZE,%ebp,%eax
    leaq session_workspace_panes(%rip),%r13
    addq %rax,%r13
    cmpl $0,P_USED(%r13)
    je .Lws_node_bad
    cmpl P_NODE(%r13),%r14d
    jne .Lws_node_bad
    movl .Lws_model+W_COUNT(%rip),%ebx
    cmpl $WORKSPACE_PANES,%ebx
    jae .Lws_node_bad
    movq V_SLOT(%r13),%rdi
    movq V_ID(%r13),%rsi
    movq P_CREATED(%r13),%rdx
    call .Lws_slot
    testl %eax,%eax
    js .Lws_node_return
    leaq P_URI(%r13),%rdi
    xorl %esi,%esi
.Lws_node_uri_length:
    cmpl $256,%esi
    jae .Lws_node_bad
    cmpb $0,(%rdi,%rsi)
    je .Lws_node_uri_check
    incl %esi
    jmp .Lws_node_uri_length
.Lws_node_uri_check:
    movl %esi,0(%rsp)
    call .Lws_uri_bytes
    testl %eax,%eax
    js .Lws_node_return
    movq V_SLOT(%r13),%rax
    leaq S_URI(%rax),%rsi
    leaq P_URI(%r13),%rdi
    movl 0(%rsp),%ecx
    incl %ecx
    repe cmpsb
    jne .Lws_node_stale
    xorl %ecx,%ecx
    movq V_ID(%r13),%rax
    leaq .Lws_ids(%rip),%rdx
.Lws_node_duplicates:
    cmpl %ebx,%ecx
    jae .Lws_node_copy_leaf
    cmpq (%rdx,%rcx,8),%rax
    je .Lws_node_bad
    movl %ecx,4(%rsp)
    movl %ecx,%eax
    shlq $8,%rax
    leaq .Lws_uris(%rip),%rsi
    addq %rax,%rsi
    leaq P_URI(%r13),%rdi
    movl 0(%rsp),%ecx
    incl %ecx
    repe cmpsb
    je .Lws_node_bad
    movl 4(%rsp),%ecx
    incl %ecx
    movq V_ID(%r13),%rax
    jmp .Lws_node_duplicates
.Lws_node_copy_leaf:
    movq %rax,(%rdx,%rbx,8)
    leaq .Lws_created_values(%rip),%rdx
    movq P_CREATED(%r13),%rax
    movq %rax,(%rdx,%rbx,8)
    leaq .Lws_slots(%rip),%rdx
    movq V_SLOT(%r13),%rax
    movq %rax,(%rdx,%rbx,8)
    movl %ebx,%eax
    shlq $8,%rax
    leaq .Lws_uris(%rip),%rdi
    addq %rax,%rdi
    leaq P_URI(%r13),%rsi
    movl 0(%rsp),%ecx
    incl %ecx
    rep movsb
    movl .Lws_node_count(%rip),%eax
    cmpl $WORKSPACE_NODES,%eax
    jae .Lws_node_bad
    imull $N_SIZE,%eax,%edx
    leaq .Lws_nodes(%rip),%rdi
    addq %rdx,%rdi
    movl $0,N_KIND(%rdi)
    movl %ebx,N_PANE(%rdi)
    movl $500,N_RATIO(%rdi)
    xorl %edx,%edx
    cmpl .Lws_export_focus(%rip),%ebp
    jne .Lws_node_leaf_no_focus
    movl %ebx,.Lws_model+W_FOCUS(%rip)
    movl $1,%edx
.Lws_node_leaf_no_focus:
    leaq .Lws_has_focus(%rip),%rcx
    movb %dl,(%rcx,%rax)
    incl .Lws_model+W_COUNT(%rip)
    incl .Lws_node_count(%rip)
    jmp .Lws_node_return
.Lws_node_split:
    movl N_KIND(%r12),%eax
    cmpl $1,%eax
    jb .Lws_node_bad
    cmpl $2,%eax
    ja .Lws_node_bad
    movl N_RATIO(%r12),%eax
    cmpl $100,%eax
    jb .Lws_node_bad
    cmpl $900,%eax
    ja .Lws_node_bad
    movl N_FIRST(%r12),%edi
    cmpl N_SECOND(%r12),%edi
    je .Lws_node_bad
    leal 1(%r15),%esi
    movl %r14d,%edx
    call .Lws_export_node
    testl %eax,%eax
    js .Lws_node_return
    movl %eax,%ebx
    movl N_SECOND(%r12),%edi
    leal 1(%r15),%esi
    movl %r14d,%edx
    call .Lws_export_node
    testl %eax,%eax
    js .Lws_node_return
    movl %eax,%ebp
    movl .Lws_node_count(%rip),%eax
    cmpl $WORKSPACE_NODES,%eax
    jae .Lws_node_bad
    leaq .Lws_has_focus(%rip),%rdx
    movb (%rdx,%rbx),%cl
    orb (%rdx,%rbp),%cl
    movb %cl,(%rdx,%rax)
    imull $N_SIZE,%eax,%edx
    leaq .Lws_nodes(%rip),%rdi
    leaq (%rdi,%rdx),%rsi
    movl N_KIND(%r12),%edx
    movl %edx,N_KIND(%rsi)
    movl N_RATIO(%r12),%edx
    movl %edx,N_RATIO(%rsi)
    movl %ebx,N_FIRST(%rsi)
    movl %ebp,N_SECOND(%rsi)
    imull $N_SIZE,%ebx,%edx
    movl %eax,N_PARENT(%rdi,%rdx)
    imull $N_SIZE,%ebp,%edx
    movl %eax,N_PARENT(%rdi,%rdx)
    incl .Lws_node_count(%rip)
    jmp .Lws_node_return
.Lws_node_stale:
    movl $-116,%eax
    jmp .Lws_node_return
.Lws_node_bad:
    movl $-22,%eax
.Lws_node_return:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lws_node_bad_early:
    movl $-22,%eax
    ret

.section .rodata
.Lws_version: .asciz "version"
.Lws_width: .asciz "width"
.Lws_height: .asciz "height"
.Lws_tabs_key: .asciz "tabs"
.Lws_active: .asciz "active_tab"
.Lws_focused: .asciz "focused"
.Lws_maximized: .asciz "maximized"
.Lws_nodes_key: .asciz "nodes"
.Lws_pane: .asciz "pane"
.Lws_id: .asciz "id"
.Lws_created: .asciz "created_at"
.Lws_broker: .asciz "broker_pid"
.Lws_axis: .asciz "axis"
.Lws_ratio: .asciz "ratio"
.Lws_first: .asciz "first"
.Lws_second: .asciz "second"
.Lws_horizontal: .asciz "horizontal"
.Lws_vertical: .asciz "vertical"
.Lws_json_start: .asciz "{\"version\":2,\"width\":"
.Lws_json_height: .asciz ",\"height\":"
.Lws_json_tabs: .asciz ",\"tabs\":["
.Lws_json_active: .asciz "],\"active_tab\":"
.Lws_json_focused: .asciz ",\"focused\":"
.Lws_json_maximized: .asciz ",\"maximized\":"
.Lws_json_nodes: .asciz ",\"nodes\":["
.Lws_json_pane: .asciz "{\"pane\":"
.Lws_json_id: .asciz ",\"id\":"
.Lws_json_created: .asciz ",\"created_at\":"
.Lws_json_broker: .asciz ",\"broker_pid\":"
.Lws_json_axis: .asciz "{\"axis\":"
.Lws_json_ratio: .asciz ",\"ratio\":"
.Lws_json_first: .asciz ",\"first\":"
.Lws_json_second: .asciz ",\"second\":"
.Lws_json_end: .asciz "]}"

.section .bss
.balign 8
workspace_snapshot_model: .skip W_SIZE
workspace_snapshot_nodes: .skip WORKSPACE_NODES*N_SIZE
workspace_snapshot_tabs: .skip WORKSPACE_TABS*4
workspace_snapshot_slots: .skip WORKSPACE_PANES*8
workspace_snapshot_ids: .skip WORKSPACE_PANES*8
workspace_snapshot_created: .skip WORKSPACE_PANES*8
.set .Lws_published_size,.-workspace_snapshot_model
workspace_snapshot_node_count: .skip 4
.Lws_flags: .skip 4
.Lws_broker_pid: .skip 4
.Lws_export_focus: .skip 4
.Lws_tabs_json: .skip 8
.Lws_focus_json: .skip 8
.balign 8
.Lws_model: .skip W_SIZE
.Lws_nodes: .skip WORKSPACE_NODES*N_SIZE
.Lws_tabs: .skip WORKSPACE_TABS*4
.Lws_slots: .skip WORKSPACE_PANES*8
.Lws_ids: .skip WORKSPACE_PANES*8
.Lws_created_values: .skip WORKSPACE_PANES*8
.Lws_node_count: .skip 4
.Lws_depth: .skip WORKSPACE_NODES
.Lws_has_focus: .skip WORKSPACE_NODES
.Lws_consumed: .skip WORKSPACE_NODES
.Lws_visited: .skip WORKSPACE_NODES
.Lws_uris: .skip WORKSPACE_PANES*256
.balign 8
.set .Lws_scratch_size,.-.Lws_model
.section .note.GNU-stack,"",@progbits
