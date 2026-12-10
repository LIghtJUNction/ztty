# ZUI/1 is bounded declarative data. Parsing never executes terminal-supplied
# actions; only an authorized host may request an intent for a captured hit.
.include "ui.inc"
.include "mcp-wire/json.inc"
.section .text
.global term_ui_apply,term_ui_set_host,term_ui_reset,term_ui_scene,term_ui_node
.global term_ui_action,term_ui_action_length,term_ui_state,term_ui_revision
.global term_ui_host_enabled,ui_checkpoint_write,ui_checkpoint_prepare,ui_checkpoint_commit
.weak gfx_revision,term_ui_cancel_pending
.set term_ui_revision,term_ui_state+UI_CHANGE

term_ui_scene:
    xor %eax,%eax
    cmpl $0,term_ui_host_enabled(%rip)
    je 1f
    cmpl $0,term_ui_state+UI_PRESENT(%rip)
    je 1f
    lea term_ui_state(%rip),%rax
1:  ret
term_ui_node:
    sub $8,%rsp
    call term_ui_scene
    add $8,%rsp
    test %rax,%rax
    jz 3f
    mov UI_COUNT(%rax),%ecx
    add $UI_HEADER,%rax
1:  test %ecx,%ecx
    jz 2f
    cmp UI_NODE_ID(%rax),%edi
    je 3f
    add $UI_NODE_SIZE,%rax
    dec %ecx
    jmp 1b
2:  xor %eax,%eax
3:  ret
term_ui_set_host:
    and $1,%edi
    cmp term_ui_host_enabled(%rip),%edi
    je 1f
    mov %edi,term_ui_host_enabled(%rip)
    test %edi,%edi
    jnz 1f
    sub $8,%rsp
    call term_ui_reset
    mov term_ui_cancel_pending@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 2f
    call *%rax
2:  add $8,%rsp
1:  ret
term_ui_reset:
    cmpl $0,term_ui_state+UI_PRESENT(%rip)
    je 1f
    lea term_ui_state(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    movl $0,term_ui_state+UI_TEXT_BYTES(%rip)
    cmpq $-1,term_ui_revision(%rip)
    je ui_changed
    incq term_ui_revision(%rip)
    jmp ui_changed
1:  ret
ui_changed:
    mov gfx_revision@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    incq (%rax)
1:  jmp term_mark_all

# Reject unknown keys. The shared parser already rejects duplicate keys.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
ui_keys: # object, table of {key*,bit} ->mask/-1
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    test %rdi,%rdi
    jz 8f
    cmpl $J_OBJECT,J_TYPE(%rdi)
    jne 8f
    mov J_CHILD(%rdi),%rbx
    mov %rsi,%r12
    xor %r13d,%r13d
1:  test %rbx,%rbx
    jz 7f
    mov %r12,%r14
2:  mov (%r14),%rsi
    test %rsi,%rsi
    jz 8f
    mov %rbx,%rdi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 3f
    add $16,%r14
    jmp 2b
3:  mov 8(%r14),%eax
    or %eax,%r13d
    mov J_NEXT(%rbx),%rbx
    jmp 1b
7:  mov %r13d,%eax
    jmp 9f
8:  mov $-1,%eax
9:  add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
ui_uint:
    sub $8,%rsp
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    add $8,%rsp
    ret

# Exactly one complete UTF-8 JSON frame, excluding APC framing and namespace.
term_ui_apply:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    cmp $65536,%rsi
    ja .Lui_bad
    call mcp_json_parse
    test %rax,%rax
    jz .Lui_bad
    mov %rax,%r12
    mov %rax,%rdi
    lea ui_command_keys(%rip),%rsi
    call ui_keys
    test %eax,%eax
    js .Lui_bad
    mov %eax,%r13d
    mov %r12,%rdi
    lea uk_v(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    cmp $1,%rax
    jne .Lui_bad
    mov %r12,%rdi
    lea uk_op(%rip),%rsi
    call mcp_json_get
    mov %rax,%rbx
    lea ui_operation_names(%rip),%r14
    xor %r15d,%r15d
1:  mov %rbx,%rdi
    mov (%r14,%r15,8),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 2f
    inc %r15d
    cmp $4,%r15d
    jb 1b
    jmp .Lui_bad
2:  mov %r15d,ui_operation(%rip)
    lea ui_command_required(%rip),%rax
    mov (%rax,%r15,4),%ebx
    mov %r13d,%eax
    and %ebx,%eax
    cmp %ebx,%eax
    jne .Lui_bad
    lea ui_command_allowed(%rip),%rax
    mov (%rax,%r15,4),%eax
    not %eax
    test %r13d,%eax
    jnz .Lui_bad
    cmp $3,%r15d
    je .Lui_capabilities
    cmpl $0,term_ui_host_enabled(%rip)
    je .Lui_bad
    cmpq $-1,term_ui_revision(%rip)
    je .Lui_bad
    lea ui_stage(%rip),%rdi
    lea term_ui_state(%rip),%rsi
    mov $UI_HEADER/8,%ecx
    rep movsq
    mov %r12,%rdi
    lea uk_surface(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    test %rax,%rax
    jz .Lui_bad
    mov %rax,ui_stage+UI_SURFACE(%rip)
    mov %r12,%rdi
    lea uk_rev(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    cmp term_ui_state+UI_LAST_REV(%rip),%rax
    jbe .Lui_bad
    mov %rax,ui_stage+UI_REVISION(%rip)
    mov %rax,ui_stage+UI_LAST_REV(%rip)
    incq ui_stage+UI_CHANGE(%rip)
    movl $0,ui_child_used(%rip)
    lea ui_updated(%rip),%rdi
    xor %eax,%eax
    mov $32,%ecx
    rep stosq
    test %r15d,%r15d
    jz .Lui_replace
    cmpl $1,term_ui_state+UI_PRESENT(%rip)
    jne .Lui_bad
    mov ui_stage+UI_SURFACE(%rip),%rax
    cmp term_ui_state+UI_SURFACE(%rip),%rax
    jne .Lui_bad
    mov %r12,%rdi
    lea uk_base_rev(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    cmp term_ui_state+UI_REVISION(%rip),%rax
    jne .Lui_bad
    cmp $2,%r15d
    je .Lui_clear
    lea term_ui_state(%rip),%rdi
    call ui_unpack
    test %eax,%eax
    js .Lui_bad
    mov %r12,%rdi
    lea uk_set(%rip),%rsi
    call mcp_json_get
    jmp .Lui_entries
.Lui_replace:
    movl $1,ui_stage+UI_PRESENT(%rip)
    movl $0,ui_stage+UI_EVENTS(%rip)
    movl $0,ui_work_count(%rip)
    mov %r12,%rdi
    lea uk_root(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    test %rax,%rax
    jz .Lui_bad
    mov %eax,%edx
    cmp %rdx,%rax
    jne .Lui_bad
    mov %eax,ui_stage+UI_ROOT(%rip)
    test $64,%r13d
    jz 1f
    mov %r12,%rdi
    lea uk_events(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lui_bad
    mov %eax,ui_stage+UI_EVENTS(%rip)
1:  mov %r12,%rdi
    lea uk_nodes(%rip),%rsi
    call mcp_json_get
.Lui_entries:
    test %rax,%rax
    jz .Lui_bad
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lui_bad
    cmpl $1,J_LENGTH(%rax)
    jb .Lui_bad
    cmpl $256,J_LENGTH(%rax)
    ja .Lui_bad
    mov J_CHILD(%rax),%r14
.Lui_entry:
    test %r14,%r14
    jz .Lui_validate
    mov %r14,%rdi
    lea uk_id(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lui_bad
    test %rax,%rax
    jz .Lui_bad
    mov %eax,%edx
    cmp %rdx,%rax
    jne .Lui_bad
    mov %eax,%ebx
    cmpl $0,ui_operation(%rip)
    jne 2f
    mov ui_work_count(%rip),%eax
    cmp $256,%eax
    jae .Lui_bad
    imul $UI_NODE_SIZE,%rax,%rax
    lea ui_work_nodes(%rip),%r15
    add %rax,%r15
    mov %r15,%rdi
    xor %eax,%eax
    mov $UI_NODE_SIZE/8,%ecx
    rep stosq
    mov %ebx,UI_NODE_ID(%r15)
    lea ui_empty(%rip),%rax
    mov %rax,UI_NODE_TEXT(%r15)
    mov %rax,UI_NODE_ACTION(%r15)
    mov %rax,UI_NODE_CHILDREN(%r15)
    incl ui_work_count(%rip)
    jmp 3f
2:  mov %ebx,%edi
    call ui_find_work
    test %rax,%rax
    jz .Lui_bad
    lea ui_updated(%rip),%rcx
    cmpb $0,(%rcx,%rdx)
    jne .Lui_bad
    movb $1,(%rcx,%rdx)
    mov %rax,%r15
3:  mov %r14,%rdi
    mov %r15,%rsi
    call ui_parse_node
    test %eax,%eax
    js .Lui_bad
    mov J_NEXT(%r14),%r14
    jmp .Lui_entry
.Lui_validate:
    call ui_validate_work
    test %eax,%eax
    js .Lui_bad
    call ui_pack
    test %eax,%eax
    js .Lui_bad
    jmp .Lui_commit
.Lui_clear:
    lea ui_stage(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    movl $0,ui_stage+UI_TEXT_BYTES(%rip)
.Lui_commit:
    call ui_checkpoint_commit
    call ui_changed
    xor %eax,%eax
    jmp .Lui_return
.Lui_capabilities:
    call ui_capabilities
    xor %eax,%eax
    jmp .Lui_return
.Lui_bad:
    mov $-22,%eax
.Lui_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

ui_parse_node: # object, working record ->0/-EINVAL
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%r12
    mov %rsi,%rbx
    lea ui_node_keys(%rip),%rsi
    call ui_keys
    test %eax,%eax
    js .Lun_bad
    mov %eax,%r13d
    test $1,%r13d
    jz .Lun_bad
    cmpl $0,ui_operation(%rip)
    jne .Lun_existing
    test $2,%r13d
    jz .Lun_bad
    mov %r12,%rdi
    lea uk_type(%rip),%rsi
    call mcp_json_get
    mov %rax,%r14
    lea ui_type_names(%rip),%r15
    xor %ecx,%ecx
    mov %ecx,(%rsp)
1:  mov %r14,%rdi
    mov (%rsp),%ecx
    mov (%r15,%rcx,8),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 2f
    incl (%rsp)
    cmpl $6,(%rsp)
    jb 1b
    jmp .Lun_bad
2:  mov (%rsp),%eax
    lea 1(%rax),%ecx
    mov %ecx,UI_NODE_TYPE(%rbx)
    lea ui_node_required(%rip),%rdx
    mov (%rdx,%rax,4),%ecx
    mov %r13d,%edx
    and %ecx,%edx
    cmp %ecx,%edx
    jne .Lun_bad
    cmp $4,%eax
    jne 3f
    movl $1,UI_NODE_ENABLED(%rbx)
3:  cmp $5,%eax
    jne .Lun_allowed
    movl $16,UI_NODE_COLS(%rbx)
    movl $8,UI_NODE_ROWS(%rbx)
    jmp .Lun_allowed
.Lun_existing:
    test $2,%r13d
    jnz .Lun_bad
    cmp $1,%r13d
    je .Lun_bad
    mov UI_NODE_TYPE(%rbx),%eax
    dec %eax
.Lun_allowed:
    cmp $5,%eax
    ja .Lun_bad
    lea ui_node_allowed(%rip),%rdx
    mov (%rdx,%rax,4),%eax
    not %eax
    test %r13d,%eax
    jnz .Lun_bad
    test $4,%r13d
    jz .Lun_text
    mov %r12,%rdi
    lea uk_children(%rip),%rsi
    call mcp_json_get
    test %rax,%rax
    jz .Lun_bad
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lun_bad
    mov J_LENGTH(%rax),%edx
    mov ui_child_used(%rip),%ecx
    add %edx,%ecx
    cmp $255,%ecx
    ja .Lun_bad
    mov J_CHILD(%rax),%r14
    mov %edx,UI_NODE_CHILD_COUNT(%rbx)
    mov ui_child_used(%rip),%eax
    lea ui_parse_children(%rip),%r15
    lea (%r15,%rax,4),%r15
    mov %r15,UI_NODE_CHILDREN(%rbx)
    mov %ecx,ui_child_used(%rip)
1:  test %r14,%r14
    jz .Lun_text
    mov %r14,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lun_bad
    mov %eax,%edx
    cmp %rdx,%rax
    jne .Lun_bad
    test %eax,%eax
    jz .Lun_bad
    mov %eax,(%r15)
    add $4,%r15
    mov J_NEXT(%r14),%r14
    jmp 1b
.Lun_text:
    lea uk_text(%rip),%rsi
    test $8,%r13d
    jnz 1f
    lea uk_label(%rip),%rsi
    test $64,%r13d
    jnz 1f
    lea uk_alt(%rip),%rsi
    test $2048,%r13d
    jz 2f
1:  mov %r12,%rdi
    call mcp_json_get
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lun_bad
    mov J_DATA(%rax),%rdx
    mov %rdx,UI_NODE_TEXT(%rbx)
    mov J_LENGTH(%rax),%eax
    cmp $4096,%eax
    ja .Lun_bad
    mov %eax,UI_NODE_TEXT_LEN(%rbx)
2:  test $128,%r13d
    jz .Lun_style
    mov %r12,%rdi
    lea uk_action(%rip),%rsi
    call mcp_json_get
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lun_bad
    mov J_DATA(%rax),%rdx
    mov %rdx,UI_NODE_ACTION(%rbx)
    mov J_LENGTH(%rax),%eax
    cmp $64,%eax
    ja .Lun_bad
    mov %eax,UI_NODE_ACTION_LEN(%rbx)
.Lun_style:
    test $16,%r13d
    jz .Lun_numbers
    mov %r12,%rdi
    lea uk_style(%rip),%rsi
    call mcp_json_get
    mov %rax,%r14
    lea ui_style_names(%rip),%r15
    movl $0,(%rsp)
1:  mov %r14,%rdi
    mov (%rsp),%eax
    mov (%r15,%rax,8),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jnz 2f
    incl (%rsp)
    cmpl $4,(%rsp)
    jb 1b
    jmp .Lun_bad
2:  mov (%rsp),%eax
    mov %eax,UI_NODE_STYLE(%rbx)
.Lun_numbers:
.macro ui_number bit,key,field,minimum,maximum
    test $\bit,%r13d
    jz 1f
    mov %r12,%rdi
    lea \key(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lun_bad
    cmp $\minimum,%rax
    jb .Lun_bad
    mov $\maximum,%edx
    cmp %rdx,%rax
    ja .Lun_bad
    mov %eax,\field(%rbx)
1:
.endm
    ui_number 32,uk_value,UI_NODE_VALUE,0,10000
    ui_number 512,uk_image_id,UI_NODE_IMAGE,1,0xffffffff
    ui_number 4096,uk_cols,UI_NODE_COLS,1,1024
    ui_number 8192,uk_rows,UI_NODE_ROWS,1,1024
    test $1024,%r13d
    jz 1f
    mov %r12,%rdi
    lea uk_generation(%rip),%rsi
    call ui_uint
    test %edx,%edx
    jz .Lun_bad
    mov %rax,UI_NODE_GENERATION(%rbx)
    movl $1,UI_NODE_GENERATION_PRESENT(%rbx)
1:  test $256,%r13d
    jz 2f
    mov %r12,%rdi
    lea uk_enabled(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lun_bad
    mov %eax,UI_NODE_ENABLED(%rbx)
2:  xor %eax,%eax
    jmp .Lun_return
.Lun_bad:
    mov $-22,%eax
.Lun_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

ui_find_work: # id ->record/index, NULL if absent
    lea ui_work_nodes(%rip),%rax
    xor %edx,%edx
1:  cmp ui_work_count(%rip),%edx
    jae 2f
    cmp UI_NODE_ID(%rax),%edi
    je 3f
    add $UI_NODE_SIZE,%rax
    inc %edx
    jmp 1b
2:  xor %eax,%eax
3:  ret
ui_valid_text: # pointer,length ->0/-EINVAL; LF and TAB are ordinary content
    push %rbx
    push %r12
    sub $8,%rsp
    cmp $4096,%rsi
    ja 4f
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    jz 3f
    mov %rbx,%rdi
    mov %r12,%rsi
    call mcp_json_utf8_decode
    test %ecx,%ecx
    jz 4f
    cmp $9,%eax
    je 2f
    cmp $10,%eax
    je 2f
    cmp $32,%eax
    jb 4f
    cmp $127,%eax
    jb 2f
    cmp $159,%eax
    jbe 4f
2:  add %rdx,%rbx
    sub %rdx,%r12
    jmp 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
ui_validate_work:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov ui_work_count(%rip),%eax
    dec %eax
    cmp $255,%eax
    ja .Luv_bad
    xor %r12d,%r12d
    xor %r13d,%r13d
    xor %r14d,%r14d
    lea ui_work_nodes(%rip),%rbx
.Luv_next:
    cmp ui_work_count(%rip),%r12d
    jae .Luv_graph
    cmpl $0,UI_NODE_ID(%rbx)
    je .Luv_bad
    mov UI_NODE_ID(%rbx),%edi
    call ui_find_work
    cmp %r12d,%edx
    jne .Luv_bad
    mov UI_NODE_TYPE(%rbx),%eax
    dec %eax
    cmp $5,%eax
    ja .Luv_bad
    cmpl $3,UI_NODE_STYLE(%rbx)
    ja .Luv_bad
    cmpl $1,UI_NODE_ENABLED(%rbx)
    ja .Luv_bad
    cmpl $1,UI_NODE_GENERATION_PRESENT(%rbx)
    ja .Luv_bad
    cmpl $10000,UI_NODE_VALUE(%rbx)
    ja .Luv_bad
    cmpl $0,UI_NODE_TEXT_LEN+4(%rbx)
    jne .Luv_bad
    cmpl $0,UI_NODE_ACTION_LEN+4(%rbx)
    jne .Luv_bad
    cmpq $0,88(%rbx)
    jne .Luv_bad
    mov UI_NODE_CHILD_COUNT(%rbx),%eax
    cmp $255,%eax
    ja .Luv_bad
    add %eax,%r14d
    cmp $255,%r14d
    ja .Luv_bad
    cmpl $2,UI_NODE_TYPE(%rbx)
    jbe 1f
    test %eax,%eax
    jnz .Luv_bad
1:  mov UI_NODE_TEXT(%rbx),%rdi
    mov UI_NODE_TEXT_LEN(%rbx),%esi
    add %esi,%r13d
    call ui_valid_text
    test %eax,%eax
    js .Luv_bad
    mov UI_NODE_ACTION_LEN(%rbx),%ecx
    add %ecx,%r13d
    cmp $32768,%r13d
    ja .Luv_bad
    cmpl $5,UI_NODE_TYPE(%rbx)
    je .Luv_action
    test %ecx,%ecx
    jnz .Luv_bad
    cmpl $6,UI_NODE_TYPE(%rbx)
    jne .Luv_advance
    cmpl $0,UI_NODE_IMAGE(%rbx)
    je .Luv_bad
    mov UI_NODE_COLS(%rbx),%eax
    dec %eax
    cmp $1023,%eax
    ja .Luv_bad
    mov UI_NODE_ROWS(%rbx),%eax
    dec %eax
    cmp $1023,%eax
    ja .Luv_bad
    jmp .Luv_advance
.Luv_action:
    dec %ecx
    cmp $63,%ecx
    ja .Luv_bad
    inc %ecx
    mov UI_NODE_ACTION(%rbx),%rsi
1:  movzbl (%rsi),%eax
    cmp $'.',%eax
    je 2f
    cmp $'_',%eax
    je 2f
    cmp $':',%eax
    je 2f
    cmp $'-',%eax
    je 2f
    lea -'0'(%rax),%edx
    cmp $9,%edx
    jbe 2f
    or $32,%eax
    sub $'a',%eax
    cmp $25,%eax
    ja .Luv_bad
2:  inc %rsi
    dec %ecx
    jnz 1b
.Luv_advance:
    add $UI_NODE_SIZE,%rbx
    inc %r12d
    jmp .Luv_next
.Luv_graph:
    mov %r13d,ui_text_bytes(%rip)
    lea ui_visited(%rip),%rdi
    xor %eax,%eax
    mov $32,%ecx
    rep stosq
    movl $0,ui_visited_count(%rip)
    mov ui_stage+UI_ROOT(%rip),%edi
    mov $1,%esi
    call ui_visit
    test %eax,%eax
    js .Luv_bad
    mov ui_visited_count(%rip),%eax
    cmp ui_work_count(%rip),%eax
    jne .Luv_bad
    xor %eax,%eax
    jmp .Luv_return
.Luv_bad:
    mov $-22,%eax
.Luv_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
ui_visit: # node ID, depth
    push %rbx
    push %r12
    push %r13
    cmp $8,%esi
    ja 4f
    mov %esi,%r12d
    call ui_find_work
    test %rax,%rax
    jz 4f
    lea ui_visited(%rip),%rcx
    cmpb $0,(%rcx,%rdx)
    jne 4f
    movb $1,(%rcx,%rdx)
    incl ui_visited_count(%rip)
    mov UI_NODE_CHILDREN(%rax),%rbx
    mov UI_NODE_CHILD_COUNT(%rax),%r13d
1:  test %r13d,%r13d
    jz 3f
    mov (%rbx),%edi
    lea 1(%r12),%esi
    call ui_visit
    test %eax,%eax
    js 4f
    add $4,%rbx
    dec %r13d
    jmp 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

# Expand verified/bounded offsets into temporary pointers. No pointer from a
# serialized scene is ever dereferenced before its byte range is checked.
ui_unpack: # scene base ->0/-EINVAL
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %rdi,%rbx
    mov UI_COUNT(%rbx),%eax
    dec %eax
    cmp $255,%eax
    ja .Luu_bad
    inc %eax
    mov %eax,ui_work_count(%rip)
    mov %eax,%r14d
    lea UI_HEADER(%rbx),%r12
    lea ui_work_nodes(%rip),%r13
.Luu_node:
    mov %r12,%rsi
    mov %r13,%rdi
    mov $UI_NODE_SIZE/8,%ecx
    rep movsq
.macro ui_unpack_string field,length
    mov \field(%r13),%rax
    cmp $UI_TEXT,%rax
    jb .Luu_bad
    cmp $UI_SIZE,%rax
    jae .Luu_bad
    mov \length(%r13),%edx
    cmp $4096,%edx
    ja .Luu_bad
    add %rax,%rdx
    cmp $UI_SIZE,%rdx
    jae .Luu_bad
    cmpb $0,(%rbx,%rdx)
    jne .Luu_bad
    add %rbx,%rax
    mov %rax,\field(%r13)
.endm
    ui_unpack_string UI_NODE_TEXT,UI_NODE_TEXT_LEN
    ui_unpack_string UI_NODE_ACTION,UI_NODE_ACTION_LEN
    mov UI_NODE_CHILDREN(%r13),%rax
    cmp $UI_CHILDREN,%rax
    jb .Luu_bad
    cmp $UI_TEXT,%rax
    ja .Luu_bad
    test $3,%eax
    jnz .Luu_bad
    mov UI_NODE_CHILD_COUNT(%r13),%edx
    cmp $255,%edx
    ja .Luu_bad
    lea (%rax,%rdx,4),%rdx
    cmp $UI_TEXT,%rdx
    ja .Luu_bad
    add %rbx,%rax
    mov %rax,UI_NODE_CHILDREN(%r13)
    add $UI_NODE_SIZE,%r12
    add $UI_NODE_SIZE,%r13
    dec %r14d
    jnz .Luu_node
    xor %eax,%eax
    jmp .Luu_return
.Luu_bad:
    mov $-22,%eax
.Luu_return:
    add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
ui_pack:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    lea ui_stage+UI_HEADER(%rip),%rdi
    xor %eax,%eax
    mov $(UI_SIZE-UI_HEADER)/8,%ecx
    rep stosq
    mov ui_work_count(%rip),%eax
    mov %eax,ui_stage+UI_COUNT(%rip)
    mov %eax,%r15d
    mov ui_text_bytes(%rip),%eax
    mov %eax,ui_stage+UI_TEXT_BYTES(%rip)
    movl $0,ui_stage+60(%rip)
    lea ui_work_nodes(%rip),%rbx
    lea ui_stage+UI_HEADER(%rip),%r12
    mov $UI_TEXT,%r13d
    mov $UI_CHILDREN,%r14d
.Lup_node:
    mov %rbx,%rsi
    mov %r12,%rdi
    mov $UI_NODE_SIZE/8,%ecx
    rep movsq
.macro ui_pack_string field,length
    mov %r13,\field(%r12)
    lea ui_stage(%rip),%rdi
    add %r13,%rdi
    mov \field(%rbx),%rsi
    mov \length(%rbx),%ecx
    add %rcx,%r13
    inc %r13
    cmp $UI_SIZE,%r13
    ja .Lup_bad
    rep movsb
    movb $0,(%rdi)
.endm
    ui_pack_string UI_NODE_TEXT,UI_NODE_TEXT_LEN
    ui_pack_string UI_NODE_ACTION,UI_NODE_ACTION_LEN
    mov %r14,UI_NODE_CHILDREN(%r12)
    lea ui_stage(%rip),%rdi
    add %r14,%rdi
    mov UI_NODE_CHILDREN(%rbx),%rsi
    mov UI_NODE_CHILD_COUNT(%rbx),%ecx
    lea (%r14,%rcx,4),%r14
    cmp $UI_TEXT,%r14
    ja .Lup_bad
    rep movsl
    add $UI_NODE_SIZE,%rbx
    add $UI_NODE_SIZE,%r12
    dec %r15d
    jnz .Lup_node
    xor %eax,%eax
    jmp .Lup_return
.Lup_bad:
    mov $-22,%eax
.Lup_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

ui_capabilities:
    sub $8,%rsp
    call mcp_json_begin
    lea ui_prefix(%rip),%rdi
    call mcp_json_z
    cmpl $0,term_ui_host_enabled(%rip)
    je 1f
    lea ui_caps_yes(%rip),%rdi
    call mcp_json_z
    mov term_ui_state+UI_LAST_REV(%rip),%rdi
    call mcp_json_u64
    lea ui_caps_limits(%rip),%rdi
    call mcp_json_z
    jmp 2f
1:  lea ui_caps_no(%rip),%rdi
    call mcp_json_z
2:  lea ui_suffix(%rip),%rdi
    call mcp_json_z
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call term_reply
    add $8,%rsp
    ret
term_ui_action: # node ID, captured surface, captured revision ->APC*/NULL
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rsi,%r12
    mov %rdx,%r13
    movq $0,term_ui_action_length(%rip)
    cmpl $1,term_ui_state+UI_EVENTS(%rip)
    jne .Lua_bad
    cmp term_ui_state+UI_SURFACE(%rip),%r12
    jne .Lua_bad
    cmp term_ui_state+UI_REVISION(%rip),%r13
    jne .Lua_bad
    cmpq $-1,term_ui_state+UI_EVENT_ID(%rip)
    je .Lua_bad
    call term_ui_node
    test %rax,%rax
    jz .Lua_bad
    cmpl $5,UI_NODE_TYPE(%rax)
    jne .Lua_bad
    cmpl $1,UI_NODE_ENABLED(%rax)
    jne .Lua_bad
    mov %rax,%rbx
    call mcp_json_begin
    lea ui_prefix(%rip),%rdi
    call mcp_json_z
    lea ui_action_start(%rip),%rdi
    call mcp_json_z
    mov %r12,%rdi
    call mcp_json_u64
    lea ui_action_rev(%rip),%rdi
    call mcp_json_z
    mov %r13,%rdi
    call mcp_json_u64
    lea ui_action_node(%rip),%rdi
    call mcp_json_z
    mov UI_NODE_ID(%rbx),%edi
    call mcp_json_u64
    lea ui_action_name(%rip),%rdi
    call mcp_json_z
    lea term_ui_state(%rip),%rdi
    add UI_NODE_ACTION(%rbx),%rdi
    mov UI_NODE_ACTION_LEN(%rbx),%esi
    call mcp_json_quote
    lea ui_action_event(%rip),%rdi
    call mcp_json_z
    mov term_ui_state+UI_EVENT_ID(%rip),%rdi
    inc %rdi
    call mcp_json_u64
    mov $'}',%edi
    call mcp_json_byte
    lea ui_suffix(%rip),%rdi
    call mcp_json_z
    cmpl $0,mcp_json_output_error(%rip)
    jne .Lua_bad
    incq term_ui_state+UI_EVENT_ID(%rip)
    mov gfx_revision@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    incq (%rax)
1:  mov mcp_json_output_length(%rip),%rax
    mov %rax,term_ui_action_length(%rip)
    lea mcp_json_output(%rip),%rax
    jmp .Lua_return
.Lua_bad:
    xor %eax,%eax
.Lua_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
ui_checkpoint_write: # fd. Pointer-free record, includes revision/event floors.
    push %rbx
    mov %edi,%ebx
    movabs $0x313030545349555a,%rax
    mov %rax,ui_io_header(%rip)
    movl $UI_HEADER,ui_io_header+8(%rip)
    cmpl $0,term_ui_state+UI_PRESENT(%rip)
    je 1f
    movl $UI_SIZE,ui_io_header+8(%rip)
1:  movl $0,ui_io_header+12(%rip)
    lea ui_io_header(%rip),%rsi
    mov $16,%edx
    call write_all
    test %eax,%eax
    js 2f
    mov %ebx,%edi
    lea term_ui_state(%rip),%rsi
    mov ui_io_header+8(%rip),%edx
    call write_all
2:  pop %rbx
    ret
ui_read_exact:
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
ui_checkpoint_prepare: # fd or -1 for an absent record; no live-state mutation
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    lea ui_stage(%rip),%rdi
    xor %eax,%eax
    # Absent records contain only the header. ui_pack initializes the full
    # body when a present record passes validation.
    mov $UI_HEADER/8,%ecx
    rep stosq
    cmp $-1,%ebx
    je .Luc_good
    mov %ebx,%edi
    lea ui_io_header(%rip),%rsi
    mov $16,%edx
    call ui_read_exact
    test %eax,%eax
    js .Luc_return
    movabs $0x313030545349555a,%rax
    cmp ui_io_header(%rip),%rax
    jne .Luc_bad
    cmpl $0,ui_io_header+12(%rip)
    jne .Luc_bad
    mov ui_io_header+8(%rip),%edx
    cmp $UI_SIZE,%edx
    je 1f
    cmp $UI_HEADER,%edx
    jne .Luc_bad
1:  mov %ebx,%edi
    # An absent record owns only a header; validate it directly in scratch.
    # Present scenes still need separate input while ui_pack builds stage.
    lea ui_incoming(%rip),%r12
    cmp $UI_HEADER,%edx
    jne 2f
    lea ui_stage(%rip),%r12
2:  mov %r12,%rsi
    call ui_read_exact
    test %eax,%eax
    js .Luc_return
    cmpl $0,60(%r12)
    jne .Luc_bad
    cmpl $1,UI_EVENTS(%r12)
    ja .Luc_bad
    cmpl $1,UI_PRESENT(%r12)
    ja .Luc_bad
    je .Luc_present
    cmpl $UI_HEADER,ui_io_header+8(%rip)
    jne .Luc_bad
    mov (%r12),%rax
    or 8(%r12),%rax
    or 16(%r12),%rax
    or 24(%r12),%rax
    jne .Luc_bad
    cmpl $0,UI_TEXT_BYTES(%r12)
    jne .Luc_bad
    lea ui_stage(%rip),%rdi
    mov %r12,%rsi
    mov $UI_HEADER/8,%ecx
    rep movsq
    jmp .Luc_good
.Luc_present:
    cmpl $UI_SIZE,ui_io_header+8(%rip)
    jne .Luc_bad
    cmpq $0,UI_SURFACE(%r12)
    je .Luc_bad
    cmpq $0,UI_REVISION(%r12)
    je .Luc_bad
    cmpq $0,UI_CHANGE(%r12)
    je .Luc_bad
    mov UI_LAST_REV(%r12),%rax
    cmp UI_REVISION(%r12),%rax
    jne .Luc_bad
    lea ui_stage(%rip),%rdi
    mov %r12,%rsi
    mov $UI_HEADER/8,%ecx
    rep movsq
    mov %r12,%rdi
    call ui_unpack
    test %eax,%eax
    js .Luc_bad
    call ui_validate_work
    test %eax,%eax
    js .Luc_bad
    mov ui_text_bytes(%rip),%eax
    cmp UI_TEXT_BYTES(%r12),%eax
    jne .Luc_bad
    call ui_pack
    jmp .Luc_return
.Luc_good:
    xor %eax,%eax
    jmp .Luc_return
.Luc_bad:
    mov $-22,%eax
.Luc_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
ui_checkpoint_commit:
    lea term_ui_state(%rip),%rdi
    lea ui_stage(%rip),%rsi
    mov $UI_HEADER/8,%ecx
    cmpl $0,UI_PRESENT(%rsi)
    jne 1f
    # An absent header still owns revision/event floors and every header byte.
    # Skip only an exact match; prepare and present-node handling stay intact.
    repe cmpsq
    je 2f
    lea term_ui_state(%rip),%rdi
    lea ui_stage(%rip),%rsi
    mov $UI_HEADER/8,%ecx
    rep movsq
    cmpl $0,%ecx # Preserve the original absent-branch condition flags.
    ret
1:  mov $UI_SIZE/8,%ecx
    rep movsq
2:  ret

.section .rodata
ui_empty: .byte 0
ui_prefix: .asciz "\033_ZUI;1;"
ui_suffix: .asciz "\033\\"
ui_caps_no: .asciz "{\"v\":1,\"type\":\"capabilities\",\"supported\":false,\"events\":false,\"components\":[]}"
ui_caps_yes: .asciz "{\"v\":1,\"type\":\"capabilities\",\"supported\":true,\"last_rev\":"
ui_caps_limits: .asciz ",\"max_frame\":65536,\"max_nodes\":256,\"max_depth\":8,\"max_text\":32768,\"max_string\":4096,\"max_action\":64,\"surfaces\":1,\"events\":true,\"components\":[\"column\",\"row\",\"text\",\"progress\",\"button\",\"image\"]}"
ui_action_start: .asciz "{\"v\":1,\"type\":\"action\",\"surface\":"
ui_action_rev: .asciz ",\"rev\":"
ui_action_node: .asciz ",\"node\":"
ui_action_name: .asciz ",\"action\":"
ui_action_event: .asciz ",\"event_id\":"
uk_v: .asciz "v"
uk_op: .asciz "op"
uk_surface: .asciz "surface"
uk_rev: .asciz "rev"
uk_base_rev: .asciz "base_rev"
uk_root: .asciz "root"
uk_events: .asciz "events"
uk_nodes: .asciz "nodes"
uk_set: .asciz "set"
uk_id: .asciz "id"
uk_type: .asciz "type"
uk_children: .asciz "children"
uk_text: .asciz "text"
uk_style: .asciz "style"
uk_value: .asciz "value"
uk_label: .asciz "label"
uk_action: .asciz "action"
uk_enabled: .asciz "enabled"
uk_image_id: .asciz "image_id"
uk_generation: .asciz "generation"
uk_alt: .asciz "alt"
uk_cols: .asciz "cols"
uk_rows: .asciz "rows"
uo_replace: .asciz "replace"
uo_update: .asciz "update"
uo_clear: .asciz "clear"
uo_capabilities: .asciz "capabilities"
ut_column: .asciz "column"
ut_row: .asciz "row"
ut_text: .asciz "text"
ut_progress: .asciz "progress"
ut_button: .asciz "button"
ut_image: .asciz "image"
us_body: .asciz "body"
us_heading: .asciz "heading"
us_muted: .asciz "muted"
us_code: .asciz "code"
.balign 8
ui_command_keys:
    .quad uk_v,1,uk_op,2,uk_surface,4,uk_rev,8,uk_base_rev,16
    .quad uk_root,32,uk_events,64,uk_nodes,128,uk_set,256,0,0
ui_node_keys:
    .quad uk_id,1,uk_type,2,uk_children,4,uk_text,8,uk_style,16
    .quad uk_value,32,uk_label,64,uk_action,128,uk_enabled,256
    .quad uk_image_id,512,uk_generation,1024,uk_alt,2048,uk_cols,4096,uk_rows,8192,0,0
ui_operation_names: .quad uo_replace,uo_update,uo_clear,uo_capabilities
ui_type_names: .quad ut_column,ut_row,ut_text,ut_progress,ut_button,ut_image
ui_style_names: .quad us_body,us_heading,us_muted,us_code
ui_command_required: .long 175,287,31,3
ui_command_allowed: .long 239,287,31,3
ui_node_required: .long 7,7,11,35,195,515
ui_node_allowed: .long 7,7,27,99,451,15875
.section .bss
.balign 16
term_ui_state: .skip UI_SIZE
    .skip 16 # Control fields live in .bss.hot; retain scratch offsets.
ui_stage: .skip UI_SIZE
ui_incoming: .skip UI_SIZE
ui_work_nodes: .skip 256*UI_NODE_SIZE
ui_parse_children: .skip 1024
ui_work_count: .skip 4
ui_child_used: .skip 4
ui_text_bytes: .skip 4
ui_visited_count: .skip 4
ui_updated: .skip 256
ui_visited: .skip 256
    .skip 16 # I/O header lives in .data.hot_zero; retain following module offsets.
.section .bss.hot,"aw",@nobits
.balign 8
    .skip 4 # Host opt-in lives in .data; retain every following BSS offset.
ui_operation: .skip 4
term_ui_action_length: .skip 8
.skip 16 # ui_io_header shares the already writable data page.
.section .note.GNU-stack,"",@progbits

.pushsection .data.hot_zero,"aw",@progbits
.balign 8
ui_io_header: .skip 16
.popsection

# Fill the natural four-byte DATA gap before the existing eight-aligned header.
# This independent flag has no bulk-clear or wire-layout adjacency contract.
.pushsection .data,"aw",@progbits
.balign 4
term_ui_host_enabled: .long 0
.popsection
