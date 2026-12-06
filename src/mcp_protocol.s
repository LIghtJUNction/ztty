.include "mcp_json.inc"
.include "mcp.inc"
.section .text
.globl mcp_dispatch,mcp_tool_execute,mcp_state_init,mcp_error,mcp_prefix
.globl mcp_request_wait,mcp_transport_origin,mcp_current_state,mcp_tool_index
.globl mcp_invalid_envelope
.macro mt label
    lea \label(%rip),%rdi
    call json_z
.endm
.macro mg reg,label
    mov \reg,%rdi
    lea \label(%rip),%rsi
    call json_get
.endm
.macro method label,target
    mov .Lmp_method(%rip),%rdi
    lea \label(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jne \target
.endm

# Initializes one RPC transport actor; actor identity is separate from HTTP auth.
mcp_state_init:
    push %rbx
    mov %rdi,%rbx
    movl $0,MCP_INITIALIZED(%rbx)
    movl $0,MCP_READY(%rbx)
    mov %esi,MCP_READ_ONLY(%rbx)
    movl $0,MCP_VERSION(%rbx)
    movl $0x3a70636d,MCP_ACTOR(%rbx)
    mov $318,%eax
    lea .Lmp_random(%rip),%rdi
    mov $24,%esi
    xor %edx,%edx
    syscall
    cmp $24,%rax
    jne 3f
    xor %ecx,%ecx
    lea .Lmp_hex(%rip),%r8
1:  movzbl .Lmp_random(%rcx),%eax
    mov %eax,%edx
    shr $4,%eax
    and $15,%edx
    mov (%r8,%rax),%al
    mov %al,MCP_ACTOR+4(%rbx,%rcx,2)
    mov (%r8,%rdx),%al
    mov %al,MCP_ACTOR+5(%rbx,%rcx,2)
    inc %ecx
    cmp $24,%ecx
    jb 1b
    movb $0,MCP_ACTOR+52(%rbx)
    xor %eax,%eax
    pop %rbx
    ret
3:  mov $-5,%eax
    pop %rbx
    ret

# root,state ->0 ignored,1 response ready,2 validated broker request,3 cancel ID.
mcp_dispatch:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rsi,mcp_current_state(%rip)
    mov %rsi,%r15
    movl $0,mcp_request_wait(%rip)
    movl $0,mcp_invalid_envelope(%rip)
    call mcp_id_null
    test %rbx,%rbx
    jz .Lmp_invalid_request
    cmpl $J_OBJECT,J_TYPE(%rbx)
    jne .Lmp_invalid_request
    mg %rbx,.Lkey_jsonrpc
    mov %rax,%rdi
    lea .Lversion2(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz .Lmp_invalid_request
    mg %rbx,.Lkey_id
    mov %rax,%r12
    test %rax,%rax
    je 1f
    mov %rax,%rdi
    call mcp_id_prepare
    test %eax,%eax
    jz .Lmp_invalid_request
1:  mg %rbx,.Lkey_method
    mov %rax,.Lmp_method(%rip)
    test %rax,%rax
    je .Lmp_unsolicited
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_request
    mg %rbx,.Lkey_result
    test %rax,%rax
    jnz .Lmp_invalid_request
    mg %rbx,.Lkey_error
    test %rax,%rax
    jnz .Lmp_invalid_request
    mg %rbx,.Lkey_params
    test %rax,%rax
    jne 2f
    lea .Lempty_object(%rip),%rax
2:  mov %rax,%r13
    cmpl $J_OBJECT,J_TYPE(%rax)
    je 3f
    test %r12,%r12
    jz .Lmp_ignore
    jmp .Lmp_invalid_params
3:  test %r12,%r12
    je .Lmp_notification
    method .Lmethod_initialize,.Lmp_initialize
    method .Lmethod_ping,.Lmp_ping
    cmpl $0,MCP_INITIALIZED(%r15)
    je .Lmp_not_ready
    cmpl $0,MCP_READY(%r15)
    je .Lmp_not_ready
    method .Lmethod_list,.Lmp_tools_list
    method .Lmethod_call,.Lmp_tools_call
    mov $-32601,%edi
    lea .Lerr_method(%rip),%rsi
    jmp .Lmp_protocol_error
.Lmp_notification:
    method .Lmethod_ready,.Lmp_ready
    method .Lmethod_cancel,.Lmp_cancel
    jmp .Lmp_ignore
.Lmp_ready:
    cmpl $0,MCP_INITIALIZED(%r15)
    je .Lmp_ignore
    movl $1,MCP_READY(%r15)
    jmp .Lmp_ignore
.Lmp_cancel:
    cmpl $0,MCP_READY(%r15)
    je .Lmp_ignore
    mg %r13,.Lkey_reason
    test %rax,%rax
    je 1f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_ignore
1:  mg %r13,.Lkey_request_id
    mov %rax,%rdi
    call mcp_id_prepare
    test %eax,%eax
    jz .Lmp_ignore
    mov $3,%eax
    jmp .Lmp_return
.Lmp_unsolicited:
    mg %rbx,.Lkey_params
    test %rax,%rax
    jnz .Lmp_invalid_request
    mg %rbx,.Lkey_result
    mov %rax,%r13
    mg %rbx,.Lkey_error
    test %rax,%rax
    jnz 2f
    test %r12,%r12
    jz .Lmp_invalid_request
    test %r13,%r13
    jz .Lmp_invalid_request
    cmpl $J_OBJECT,J_TYPE(%r13)
    jne .Lmp_invalid_request
    jmp .Lmp_ignore
2:  test %r13,%r13
    jnz .Lmp_invalid_request
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lmp_invalid_request
    mov %rax,%r13
    mg %r13,.Lkey_message
    test %rax,%rax
    je .Lmp_invalid_request
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_request
    mg %r13,.Lkey_code
    test %rax,%rax
    je .Lmp_invalid_request
    cmpl $J_NUMBER,J_TYPE(%rax)
    jne .Lmp_invalid_request
    mov %rax,%rdi
    call mcp_id_prepare
    test %eax,%eax
    jz .Lmp_invalid_request
    jmp .Lmp_ignore
.Lmp_initialize:
    cmpl $0,MCP_INITIALIZED(%r15)
    jne .Lmp_already_initialized
    mg %r13,.Lkey_protocol
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_params
    mov %rax,%r14
    mg %r13,.Lkey_capabilities
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lmp_invalid_params
    mg %r13,.Lkey_client_info
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lmp_invalid_params
    mov %rax,%r12
    mg %r12,.Lkey_name
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_params
    mg %r12,.Lkey_version
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_params
    movl $0,MCP_VERSION(%r15)
    mov %r14,%rdi
    lea .Lprotocol1(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz 1f
    movl $1,MCP_VERSION(%r15)
1:  mov %r14,%rdi
    lea .Lprotocol2(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz 2f
    movl $2,MCP_VERSION(%r15)
2:  movl $1,MCP_INITIALIZED(%r15)
    call mcp_prefix
    mt .Linit_prefix
    mov MCP_VERSION(%r15),%eax
    lea .Lprotocol_table(%rip),%rdx
    mov (%rdx,%rax,8),%rdi
    call json_quote_z
    mt .Linit_suffix
    jmp .Lmp_response
.Lmp_ping:
    call mcp_prefix
    mt .Lempty_result
    jmp .Lmp_response
.Lmp_tools_list:
    mg %r13,.Lkey_cursor
    test %rax,%rax
    jnz .Lmp_invalid_params
    call mcp_prefix
    mt .Ltools_prefix
    xor %r12d,%r12d
    xor %r13d,%r13d
1:  cmpl $0,MCP_READ_ONLY(%r15)
    je 2f
    cmp $1,%r12d
    jb 4f
    cmp $4,%r12d
    ja 4f
2:  test %r13d,%r13d
    jz 3f
    mov $44,%edi
    call json_byte
3:  mov $1,%r13d
    lea mcp_tool_schema_table(%rip),%rax
    mov (%rax,%r12,8),%rdi
    call json_z
4:  inc %r12d
    cmp $9,%r12d
    jb 1b
    mt .Ltools_suffix
    jmp .Lmp_response
.Lmp_tools_call:
    mg %r13,.Lkey_name
    test %rax,%rax
    je .Lmp_invalid_params
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lmp_invalid_params
    mov %rax,%r14
    xor %r12d,%r12d
1:  lea mcp_tool_name_table(%rip),%rax
    mov (%rax,%r12,8),%rsi
    mov %r14,%rdi
    call json_string_equal
    test %eax,%eax
    jnz 2f
    inc %r12d
    cmp $9,%r12d
    jb 1b
    jmp .Lmp_invalid_params
2:  mov %r12d,mcp_tool_index(%rip)
    mg %r13,.Lkey_arguments
    test %rax,%rax
    jne 3f
    lea .Lempty_object(%rip),%rax
3:  mov %rax,.Lmp_arguments(%rip)
    mov %rax,%rdi
    call .Lmp_validate_arguments
    test %eax,%eax
    jz 4f
    mov $-32602,%edi
    mov .Lmp_validation_error(%rip),%rsi
    jmp .Lmp_protocol_error
4:  cmpl $0,MCP_READ_ONLY(%r15)
    je 5f
    cmp $1,%r12d
    jb .Lmp_read_only
    cmp $4,%r12d
    ja .Lmp_read_only
5:  call json_begin
    mt .Lbroker_op
    lea .Loperation_table(%rip),%rax
    mov (%rax,%r12,8),%rdi
    call json_quote_z
    mov .Lmp_arguments(%rip),%rax
    mov J_CHILD(%rax),%r13
6:  test %r13,%r13
    jz 7f
    mov $44,%edi
    call json_byte
    mov %r13,%rdi
    call json_emit
    mov $58,%edi
    call json_byte
    mov J_CHILD(%r13),%rdi
    call json_emit
    mov J_NEXT(%r13),%r13
    jmp 6b
7:  test %r12d,%r12d
    jne 8f
    mov .Lmp_arguments(%rip),%rdi
    lea .Lkey_cwd(%rip),%rsi
    call json_get
    test %rax,%rax
    jnz 8f
    mov $79,%eax
    lea .Lmp_cwd(%rip),%rdi
    mov $4096,%esi
    syscall
    test %rax,%rax
    js .Lmp_invalid_params
    mt .Lcwd_field
    lea .Lmp_cwd(%rip),%rdi
    call json_quote_z
8:  lea MCP_ACTOR(%r15),%rax
    mov %rax,session_client_actor(%rip)
    mov mcp_transport_origin(%rip),%rax
    mov %rax,session_client_origin(%rip)
    xor %edi,%edi
    test %r12d,%r12d
    sete %dil
    call session_rpc_context
    mov $125,%edi
    call json_byte
    mov $2,%eax
    jmp .Lmp_return
.Lmp_invalid_request:
    movl $1,mcp_invalid_envelope(%rip)
    call mcp_id_null
    mov $-32600,%edi
    lea .Lerr_request(%rip),%rsi
    jmp .Lmp_protocol_error
.Lmp_invalid_params:
    mov $-32602,%edi
    lea .Lerr_params(%rip),%rsi
    jmp .Lmp_protocol_error
.Lmp_not_ready:
    mov $-32000,%edi
    lea .Lerr_ready(%rip),%rsi
    jmp .Lmp_protocol_error
.Lmp_already_initialized:
    mov $-32600,%edi
    lea .Lerr_initialized(%rip),%rsi
    jmp .Lmp_protocol_error
.Lmp_read_only:
    mov $-32001,%edi
    lea .Lerr_observer(%rip),%rsi
.Lmp_protocol_error:
    call mcp_error
.Lmp_response:
    mov $1,%eax
    jmp .Lmp_return
.Lmp_ignore:
    xor %eax,%eax
.Lmp_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

mcp_prefix:
    call json_begin
    mt .Lrpc_prefix
    lea mcp_id_wire(%rip),%rdi
    mov mcp_id_wire_length(%rip),%esi
    jmp json_put
mcp_error:
    push %rbx
    push %r12
    movslq %edi,%rbx
    mov %rsi,%r12
    call mcp_prefix
    mt .Lerror_prefix
    mov %rbx,%rdi
    call json_i64
    mt .Lerror_message
    mov %r12,%rdi
    call json_quote_z
    mt .Ldouble_end
    pop %r12
    pop %rbx
    ret

# Execute only after the parent has admitted a bounded pending request.
mcp_tool_execute:
    push %rbx
    push %r12
    lea json_output(%rip),%rdi
    mov json_output_length(%rip),%rsi
    call session_exchange
    mov %rax,%rbx
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jz 1f
    mov %rax,%r12
    movl $0,.Lmp_tool_failed(%rip)
    call json_begin
    mov %r12,%rdi
    call json_emit
    jmp 3f
1:  movl $1,.Lmp_tool_failed(%rip)
    mov %rbx,%rdi
    lea .Lkey_error(%rip),%rsi
    call json_get
    mov %rax,%r12
    call json_begin
    mt .Ltool_error
    test %r12,%r12
    je 2f
    cmpl $J_STRING,J_TYPE(%r12)
    jne 2f
    mov %r12,%rdi
    call json_emit
    jmp 21f
2:  lea .Lerr_transport(%rip),%rdi
    call json_quote_z
21: mov $125,%edi
    call json_byte
3:  mov json_output_length(%rip),%r12
    cmp $JSON_LIMIT,%r12
    ja 6f
    mov %r12,.Lmp_tool_bytes(%rip)
    lea json_output(%rip),%rsi
    lea .Lmp_tool_json(%rip),%rdi
    mov %r12,%rcx
    rep movsb
    call mcp_prefix
    mt .Ltool_result
    lea .Lmp_tool_json(%rip),%rdi
    mov %r12,%rsi
    call json_put
    mt .Ltool_content
    lea .Lmp_tool_json(%rip),%rdi
    mov %r12,%rsi
    call json_quote
    mt .Ltool_error_flag
    mov .Lmp_tool_failed(%rip),%edi
    call json_true
    mt .Ldouble_end
    xor %eax,%eax
    jmp 7f
6:  mov $-32603,%edi
    lea .Lerr_transport(%rip),%rsi
    call mcp_error
7:  pop %r12
    pop %rbx
    ret

.Lmp_validate_arguments:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    lea .Lerr_params(%rip),%rax
    mov %rax,.Lmp_validation_error(%rip)
    cmpl $J_OBJECT,J_TYPE(%rdi)
    jne .Lva_bad
    mov J_CHILD(%rdi),%rbx
    xor %r14d,%r14d
    mov mcp_tool_index(%rip),%eax
    lea .Lallowed(%rip),%rdx
    mov (%rdx,%rax,4),%r15d
.Lva_member:
    test %rbx,%rbx
    jz .Lva_required
    xor %r12d,%r12d
2:  lea .Largument_keys(%rip),%rax
    mov (%rax,%r12,8),%rsi
    mov %rbx,%rdi
    call json_string_equal
    test %eax,%eax
    jnz 3f
    inc %r12d
    cmp $16,%r12d
    jb 2b
    jmp .Lva_bad
3:  bt %r12d,%r15d
    jnc .Lva_bad
    bts %r12d,%r14d
    mov J_CHILD(%rbx),%r13
    cmp $1,%r12d
    je .Lva_command
    cmp $10,%r12d
    je .Lva_expected
    cmp $13,%r12d
    je .Lva_bool
    cmp $3,%r12d
    jb .Lva_string
    cmp $5,%r12d
    jbe .Lva_numeric
    cmp $7,%r12d
    jb .Lva_string
    cmp $9,%r12d
    jbe .Lva_numeric
    cmp $14,%r12d
    je .Lva_numeric
.Lva_string:
    cmpl $J_STRING,J_TYPE(%r13)
    jne .Lva_bad
    mov J_LENGTH(%r13),%eax
    cmp $11,%r12d
    je 5f
    test %eax,%eax
    jz .Lva_bad
    cmp $6,%r12d
    jne 4f
    cmp $4096,%eax
    ja .Lva_bad
4:  cmp $2,%r12d
    ja 6f
    mov J_DATA(%r13),%rdi
    call str_len
    cmp J_LENGTH(%r13),%eax
    jne .Lva_bad
    jmp .Lva_next
5:  cmp $65536,%eax
    ja .Lva_bad
    jmp .Lva_next
6:  cmp $12,%r12d
    jne 7f
    mov %r13,%rdi
    lea .Lacquire(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jnz .Lva_next
    mov %r13,%rdi
    lea .Lrelease(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz .Lva_bad
    jmp .Lva_next
7:  cmp $15,%r12d
    jne .Lva_next
    mov %r13,%rdi
    lea .Linput(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jnz .Lva_next
    mov %r13,%rdi
    lea .Loutput(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz .Lva_bad
    jmp .Lva_next
.Lva_numeric:
    mov %r13,%rdi
    call json_uint
    test %edx,%edx
    jz .Lva_bad
    lea .Largument_min(%rip),%rdx
    cmp (%rdx,%r12,8),%rax
    jb .Lva_bad
    lea .Largument_max(%rip),%rdx
    cmp (%rdx,%r12,8),%rax
    ja .Lva_bad
    cmp $9,%r12d
    jne .Lva_next
    test %rax,%rax
    setne %al
    movzbl %al,%eax
    mov %eax,mcp_request_wait(%rip)
    jmp .Lva_next
.Lva_bool:
    cmpl $J_BOOL,J_TYPE(%r13)
    jne .Lva_bad
    jmp .Lva_next
.Lva_command:
    cmpl $J_ARRAY,J_TYPE(%r13)
    jne .Lva_bad
    cmpl $1,J_LENGTH(%r13)
    jb .Lva_bad
    cmpl $256,J_LENGTH(%r13)
    ja .Lva_bad
    mov J_CHILD(%r13),%r13
    cmpl $0,J_LENGTH(%r13)
    je .Lva_bad
1:  test %r13,%r13
    jz .Lva_next
    cmpl $J_STRING,J_TYPE(%r13)
    jne .Lva_bad
    mov J_DATA(%r13),%rdi
    call str_len
    cmp J_LENGTH(%r13),%eax
    jne .Lva_bad
    mov J_NEXT(%r13),%r13
    jmp 1b
.Lva_expected:
    lea .Lerr_expected(%rip),%rax
    mov %rax,.Lmp_validation_error(%rip)
    cmpl $J_OBJECT,J_TYPE(%r13)
    jne .Lva_bad
    cmpl $4,J_LENGTH(%r13)
    jne .Lva_bad
    mg %r13,.Lkey_uri
    test %rax,%rax
    je .Lva_bad
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lva_bad
    mov J_LENGTH(%rax),%ecx
    cmp $10,%ecx
    jb .Lva_bad
    cmp $2048,%ecx
    ja .Lva_bad
    mov J_DATA(%rax),%rdi
    lea .Luri_prefix(%rip),%rsi
    mov $7,%ecx
    repe cmpsb
    jne .Lva_bad
    mov J_LENGTH(%rax),%ecx
    sub $7,%ecx
    xor %edx,%edx
    cmpb $47,(%rdi)
    je .Lva_bad
1:  movzbl (%rdi),%eax
    cmp $32,%eax
    jbe .Lva_bad
    cmp $127,%eax
    je .Lva_bad
    cmp $47,%eax
    jne 2f
    cmp $1,%ecx
    je .Lva_bad
    mov $1,%edx
2:  inc %rdi
    loop 1b
    test %edx,%edx
    jz .Lva_bad
    mg %r13,.Lkey_id
    mov %rax,%rdi
    call json_uint
    test %edx,%edx
    jz .Lva_bad
    test %rax,%rax
    jz .Lva_bad
    mg %r13,.Lkey_created
    mov %rax,%rdi
    call json_uint
    test %edx,%edx
    jz .Lva_bad
    test %rax,%rax
    jz .Lva_bad
    mg %r13,.Lkey_broker_pid
    mov %rax,%rdi
    call json_uint
    test %edx,%edx
    jz .Lva_bad
    test %rax,%rax
    jz .Lva_bad
    mov $0xffffffff,%edx
    cmp %rdx,%rax
    ja .Lva_bad
    lea .Lerr_params(%rip),%rax
    mov %rax,.Lmp_validation_error(%rip)
.Lva_next:
    mov J_NEXT(%rbx),%rbx
    jmp .Lva_member
.Lva_required:
    mov mcp_tool_index(%rip),%eax
    lea .Lrequired(%rip),%rdx
    mov (%rdx,%rax,4),%eax
    mov %r14d,%edx
    and %eax,%edx
    cmp %eax,%edx
    jne .Lva_bad
    bt $13,%r14d
    jnc .Lva_good
    mov .Lmp_arguments(%rip),%rdi
    lea .Lkey_action(%rip),%rsi
    call json_get
    mov %rax,%rdi
    lea .Lacquire(%rip),%rsi
    call json_string_equal
    test %eax,%eax
    jz .Lva_bad
.Lva_good:
    xor %eax,%eax
    jmp .Lva_return
.Lva_bad:
    mov $-1,%eax
.Lva_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lempty_object: .long J_OBJECT,0
    .quad 0,0,0,0,0
.Lkey_jsonrpc: .asciz "jsonrpc"
.Lkey_id: .asciz "id"
.Lkey_method: .asciz "method"
.Lkey_result: .asciz "result"
.Lkey_error: .asciz "error"
.Lkey_params: .asciz "params"
.Lkey_reason: .asciz "reason"
.Lkey_request_id: .asciz "requestId"
.Lkey_message: .asciz "message"
.Lkey_code: .asciz "code"
.Lkey_protocol: .asciz "protocolVersion"
.Lkey_capabilities: .asciz "capabilities"
.Lkey_client_info: .asciz "clientInfo"
.Lkey_name: .asciz "name"
.Lkey_version: .asciz "version"
.Lkey_cursor: .asciz "cursor"
.Lkey_arguments: .asciz "arguments"
.Lkey_command: .asciz "command"
.Lkey_cwd: .asciz "cwd"
.Lkey_cols: .asciz "cols"
.Lkey_rows: .asciz "rows"
.Lkey_history: .asciz "history"
.Lkey_session: .asciz "session"
.Lkey_max: .asciz "max_bytes"
.Lkey_wait: .asciz "wait_ms"
.Lkey_expected: .asciz "expected_session"
.Lkey_data: .asciz "data"
.Lkey_action: .asciz "action"
.Lkey_takeover: .asciz "takeover"
.Lkey_command_id: .asciz "command_id"
.Lkey_part: .asciz "part"
.Lkey_uri: .asciz "uri"
.Lkey_created: .asciz "created_at"
.Lkey_broker_pid: .asciz "broker_pid"
.Lmethod_initialize: .asciz "initialize"
.Lmethod_ping: .asciz "ping"
.Lmethod_list: .asciz "tools/list"
.Lmethod_call: .asciz "tools/call"
.Lmethod_ready: .asciz "notifications/initialized"
.Lmethod_cancel: .asciz "notifications/cancelled"
.Lversion2: .asciz "2.0"
.Lprotocol0: .asciz "2025-11-25"
.Lprotocol1: .asciz "2025-06-18"
.Lprotocol2: .asciz "2025-03-26"
.Lorigin_stdio: .asciz "mcp/stdio"
.Lrpc_prefix: .asciz "{\"jsonrpc\":\"2.0\",\"id\":"
.Linit_prefix: .asciz ",\"result\":{\"protocolVersion\":"
.Linit_suffix: .asciz ",\"capabilities\":{\"tools\":{\"listChanged\":false}},\"serverInfo\":{\"name\":\"ztty\",\"version\":\"0.6.6\"}}}"
.Lempty_result: .asciz ",\"result\":{}}"
.Ltools_prefix: .asciz ",\"result\":{\"tools\":["
.Ltools_suffix: .asciz "]}}"
.Lerror_prefix: .asciz ",\"error\":{\"code\":"
.Lerror_message: .asciz ",\"message\":"
.Ldouble_end: .asciz "}}"
.Lbroker_op: .asciz "{\"op\":"
.Lcwd_field: .asciz ",\"cwd\":"
.Ltool_error: .asciz "{\"error\":"
.Ltool_result: .asciz ",\"result\":{\"structuredContent\":"
.Ltool_content: .asciz ",\"content\":[{\"type\":\"text\",\"text\":"
.Ltool_error_flag: .asciz "}],\"isError\":"
.Lerr_request: .asciz "Invalid Request"
.Lerr_params: .asciz "Invalid tool arguments or params"
.Lerr_method: .asciz "Method not found"
.Lerr_ready: .asciz "Initialize the session and send notifications/initialized first"
.Lerr_initialized: .asciz "Session is already initialized"
.Lerr_observer: .asciz "Observer access does not permit this tool"
.Lerr_transport: .asciz "Cannot complete the session broker request"
.Lerr_expected: .asciz "expected_session requires valid uri, id, created_at and broker_pid"
.Lacquire: .asciz "acquire"
.Lrelease: .asciz "release"
.Linput: .asciz "input"
.Loutput: .asciz "output"
.Luri_prefix: .ascii "ztty://"
.Lmp_hex: .ascii "0123456789abcdef"
.Lop_create: .asciz "create"
.Lop_list: .asciz "list"
.Lop_commands: .asciz "commands"
.Lop_command_read: .asciz "command-read"
.Lop_read: .asciz "read"
.Lop_write: .asciz "write"
.Lop_resize: .asciz "resize"
.Lop_control: .asciz "control"
.Lop_close: .asciz "close"
.balign 8
.Lprotocol_table: .quad .Lprotocol0,.Lprotocol1,.Lprotocol2
.Loperation_table: .quad .Lop_create,.Lop_list,.Lop_commands,.Lop_command_read,.Lop_read,.Lop_write,.Lop_resize,.Lop_control,.Lop_close
.Largument_keys: .quad .Lkey_name,.Lkey_command,.Lkey_cwd,.Lkey_cols,.Lkey_rows,.Lkey_history,.Lkey_session,.Lkey_cursor,.Lkey_max,.Lkey_wait,.Lkey_expected,.Lkey_data,.Lkey_action,.Lkey_takeover,.Lkey_command_id,.Lkey_part
.Lallowed: .long 0x3f,0,0x40,0xc140,0x7c0,0xc40,0x458,0x3440,0x440
.Lrequired: .long 0,0,0x40,0x4040,0x40,0x840,0x58,0x1040,0x40
.balign 8
.Largument_min: .quad 0,0,0,2,2,0,0,0,1,0,0,0,0,0,1,0
.Largument_max: .quad -1,-1,-1,512,256,100000,-1,-1,65536,30000,-1,-1,-1,-1,-1,-1
.section .data
mcp_transport_origin: .quad .Lorigin_stdio
.section .bss
.balign 16
mcp_current_state: .skip 8
mcp_request_wait: .skip 4
mcp_tool_index: .skip 4
mcp_invalid_envelope: .skip 4
.Lmp_method: .skip 8
.Lmp_arguments: .skip 8
.Lmp_validation_error: .skip 8
.Lmp_tool_bytes: .skip 8
.Lmp_tool_failed: .skip 4
.Lmp_random: .skip 24
.Lmp_cwd: .skip 4096
.Lmp_tool_json: .skip JSON_LIMIT
.section .note.GNU-stack,"",@progbits
