.include "mcp.inc"
.include "mcp-wire/id.inc"
.include "mcp-wire/json.inc"
.include "mcp_http.inc"
.section .text
.globl mcp_http_request

mcp_http_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    movl $0,.Lhr_locked(%rip)
    movl $0,.Lhr_body_ready(%rip)
    movl $200,.Lhr_status(%rip)
    movq $0,.Lhr_session(%rip)
    movq $0,.Lhr_reply_sid(%rip)
    movl $-1,.Lhr_version(%rip)
    movl $0,.Lhr_tool_pid(%rip)
    call mcp_http_read_request
    test %eax,%eax
    jnz .Lhr_status_reply
    mov mcp_http_read_only(%rip),%eax
    mov %eax,.Lhr_readonly(%rip)
    mov mcp_http_token(%rip),%rax
    or mcp_http_observer_token(%rip),%rax
    jz .Lhr_host
    mov mcp_http_headers+HH_AUTH(%rip),%r12
    test %r12,%r12
    je .Lhr_unauthorized
    mov %r12,%rdi
    call str_len
    cmp $8,%rax
    jb .Lhr_unauthorized
    cmp $4103,%rax
    ja .Lhr_unauthorized
    mov %r12,%rdi
    lea .Lhr_bearer(%rip),%rsi
    mov $7,%ecx
1:  movzbl (%rdi),%eax
    or $32,%eax
    cmp (%rsi),%al
    jne .Lhr_unauthorized
    inc %rdi
    inc %rsi
    loop 1b
    lea 7(%r12),%r12
    mov mcp_http_token(%rip),%rdi
    mov %r12,%rsi
    call .Lhr_token_equal
    test %eax,%eax
    jnz .Lhr_host
    mov mcp_http_observer_token(%rip),%rdi
    mov %r12,%rsi
    call .Lhr_token_equal
    test %eax,%eax
    jz .Lhr_unauthorized
    movl $1,.Lhr_readonly(%rip)
.Lhr_host:
    mov mcp_http_headers+HH_HOST(%rip),%r12
    test %r12,%r12
    je .Lhr_bad
    xor %ebx,%ebx
1:  cmp mcp_http_authority_count(%rip),%ebx
    jae .Lhr_forbidden
    lea mcp_http_authorities(%rip),%rax
    mov (%rax,%rbx,8),%rsi
    mov %r12,%rdi
    call mcp_http_case_equal
    test %eax,%eax
    jnz 2f
    inc %ebx
    jmp 1b
2:  mov mcp_http_headers+HH_ORIGIN(%rip),%rdi
    test %rdi,%rdi
    je .Lhr_path
    cmpl $0x70747468,(%rdi)
    jne .Lhr_forbidden
    cmpw $0x2f3a,4(%rdi)
    jne 3f
    cmpb $47,6(%rdi)
    jne .Lhr_forbidden
    add $7,%rdi
    jmp 4f
3:  cmpb $115,4(%rdi)
    jne .Lhr_forbidden
    cmpw $0x2f3a,5(%rdi)
    jne .Lhr_forbidden
    cmpb $47,7(%rdi)
    jne .Lhr_forbidden
    add $8,%rdi
4:  mov %r12,%rsi
    call mcp_http_case_equal
    test %eax,%eax
    jz .Lhr_forbidden
.Lhr_path:
    mov mcp_http_target(%rip),%rdi
    lea .Lhr_endpoint(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lhr_missing
    mov mcp_http_headers+HH_VERSION(%rip),%r12
    test %r12,%r12
    je .Lhr_method
    xor %ebx,%ebx
1:  lea .Lhr_versions(%rip),%rax
    mov (%rax,%rbx,8),%rsi
    mov %r12,%rdi
    call str_eq
    test %eax,%eax
    jnz 2f
    inc %ebx
    cmp $3,%ebx
    jb 1b
    jmp .Lhr_bad
2:  mov %ebx,.Lhr_version(%rip)
.Lhr_method:
    cmpl $3,mcp_http_method(%rip)
    je .Lhr_method_error
    cmpl $2,mcp_http_method(%rip)
    je .Lhr_lock
    mov mcp_http_headers+HH_TYPE(%rip),%rdi
    lea .Lhr_json_type(%rip),%rsi
    call .Lhr_media_single
    test %eax,%eax
    jz .Lhr_media_error
    mov mcp_http_headers+HH_ACCEPT(%rip),%rdi
    lea .Lhr_json_type(%rip),%rsi
    call .Lhr_accepts
    test %eax,%eax
    jz .Lhr_accept_error
    mov mcp_http_headers+HH_ACCEPT(%rip),%rdi
    lea .Lhr_sse_type(%rip),%rsi
    call .Lhr_accepts
    test %eax,%eax
    jz .Lhr_accept_error
    lea mcp_http_body(%rip),%rdi
    mov mcp_http_body_length(%rip),%rsi
    call mcp_json_parse
    mov %rax,.Lhr_root(%rip)
    test %rax,%rax
    jnz .Lhr_lock
    call mcp_id_null
    mov $-32700,%edi
    lea .Lhr_parse_error(%rip),%rsi
    call mcp_error
    movl $1,.Lhr_body_ready(%rip)
    jmp .Lhr_bad
.Lhr_lock:
    mov mcp_http_registry(%rip),%rdi
    call session_lock
    test %eax,%eax
    js .Lhr_unavailable
    movl $1,.Lhr_locked(%rip)
    mov mcp_http_headers+HH_SESSION(%rip),%r12
    test %r12,%r12
    je .Lhr_no_session
    mov %r12,%rdi
    call str_len
    cmp $48,%rax
    jne .Lhr_missing
    mov mcp_http_registry(%rip),%rbx
    add $HR_SESSIONS,%rbx
    mov $HTTP_SESSIONS,%r13d
1:  cmpl $1,HS_USED(%rbx)
    jne 2f
    lea HS_ID(%rbx),%rdi
    mov %r12,%rsi
    call str_eq
    test %eax,%eax
    jnz .Lhr_found_session
2:  add $HS_SIZE,%rbx
    dec %r13d
    jnz 1b
    jmp .Lhr_missing
.Lhr_found_session:
    call monotonic_ms
    mov %rax,%rdx
    sub HS_TOUCHED(%rbx),%rdx
    cmp $1800000,%rdx
    jbe 1f
    movl $0,HS_USED(%rbx)
    jmp .Lhr_missing
1:  mov %rax,HS_TOUCHED(%rbx)
    mov .Lhr_readonly(%rip),%eax
    cmp HS_RPC+MCP_READ_ONLY(%rbx),%eax
    jne .Lhr_forbidden
    mov .Lhr_version(%rip),%eax
    cmp $-1,%eax
    je 2f
    cmp HS_RPC+MCP_VERSION(%rbx),%eax
    jne .Lhr_bad
2:  mov %rbx,.Lhr_session(%rip)
    lea HS_ID(%rbx),%rax
    mov %rax,.Lhr_reply_sid(%rip)
    cmpl $2,mcp_http_method(%rip)
    je .Lhr_delete
    jmp .Lhr_dispatch
.Lhr_no_session:
    cmpl $2,mcp_http_method(%rip)
    je .Lhr_bad
    # Validate the JSON-RPC envelope before applying the HTTP initialization
    # rule. An uninitialized private state cannot dispatch a broker tool, and
    # malformed envelopes must carry the same -32600 reply as stdio requests.
    lea .Lhr_probe_state(%rip),%rdi
    xor %eax,%eax
    mov $MCP_STATE_SIZE/8,%ecx
    rep stosq
    mov .Lhr_root(%rip),%rdi
    lea .Lhr_probe_state(%rip),%rsi
    call mcp_dispatch
    cmpl $0,mcp_invalid_envelope(%rip)
    je 0f
    movl $1,.Lhr_body_ready(%rip)
    jmp .Lhr_bad
0:
    mov .Lhr_root(%rip),%rdi
    lea .Lhr_key_method(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    lea .Lhr_initialize(%rip),%rsi
    call mcp_json_string_equal
    test %eax,%eax
    jz .Lhr_bad
    mov .Lhr_root(%rip),%rdi
    lea .Lhr_key_id(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_id_prepare
    test %eax,%eax
    jz .Lhr_bad
    mov mcp_http_registry(%rip),%rbx
    add $HR_SESSIONS,%rbx
    mov $HTTP_SESSIONS,%r13d
1:  cmpl $0,HS_USED(%rbx)
    je 2f
    add $HS_SIZE,%rbx
    dec %r13d
    jnz 1b
    jmp .Lhr_unavailable
2:  lea HS_RPC(%rbx),%rdi
    mov .Lhr_readonly(%rip),%esi
    call mcp_state_init
    test %eax,%eax
    js .Lhr_unavailable
    mov %rbx,.Lhr_session(%rip)
    call .Lhr_sid_create
    test %eax,%eax
    js .Lhr_unavailable
    mov mcp_http_registry(%rip),%rax
    mov HR_GENERATION(%rax),%rdx
    mov %rdx,HS_GENERATION(%rbx)
    incq HR_GENERATION(%rax)
    call monotonic_ms
    mov %rax,HS_TOUCHED(%rbx)
.Lhr_dispatch:
    lea mcp_http_origin(%rip),%rax
    mov %rax,mcp_transport_origin(%rip)
    mov .Lhr_root(%rip),%rdi
    lea HS_RPC(%rbx),%rsi
    call mcp_dispatch
    mov %eax,%r15d
    cmpl $0,HS_RPC+MCP_INITIALIZED(%rbx)
    je 1f
    movl $1,HS_USED(%rbx)
    lea HS_ID(%rbx),%rax
    mov %rax,.Lhr_reply_sid(%rip)
1:  cmp $3,%r15d
    je .Lhr_cancel
    test %r15d,%r15d
    jz .Lhr_accepted
    call .Lhr_find_pending
    test %rax,%rax
    jnz .Lhr_duplicate
    cmp $2,%r15d
    je .Lhr_tool
    movl $1,.Lhr_body_ready(%rip)
    cmpl $0,mcp_invalid_envelope(%rip)
    jne .Lhr_bad
    jmp .Lhr_reply
.Lhr_duplicate:
    mov $-32600,%edi
    lea .Lhr_duplicate_error(%rip),%rsi
    call mcp_error
    movl $1,.Lhr_body_ready(%rip)
    jmp .Lhr_reply
.Lhr_tool:
    mov mcp_http_registry(%rip),%r12
    cmpl $0,mcp_request_wait(%rip)
    je 1f
    cmpl $HTTP_WAIT_MAX,HR_WAITING(%r12)
    jb 1f
    # Disconnected request supervisors release their slots asynchronously.
    # Give those already-readable EOFs a bounded scheduling turn before
    # refusing a replacement wait; management requests never enter this gate.
    mov HS_GENERATION(%rbx),%rax
    mov %rax,.Lhr_quota_generation(%rip)
    call monotonic_ms
    add $100,%rax
    mov %rax,.Lhr_quota_deadline(%rip)
.Lhr_quota_retry:
    call .Lhr_unlock
    lea HR_WAITING(%r12),%rdi
    xor %esi,%esi
    mov $HTTP_WAIT_MAX,%edx
    lea .Lhr_quota_slice(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    mov %r12,%rdi
    call session_lock
    test %eax,%eax
    js .Lhr_unavailable
    movl $1,.Lhr_locked(%rip)
    cmpl $1,HS_USED(%rbx)
    jne .Lhr_missing
    mov .Lhr_quota_generation(%rip),%rax
    cmp HS_GENERATION(%rbx),%rax
    jne .Lhr_missing
    call .Lhr_find_pending
    test %rax,%rax
    jnz .Lhr_duplicate
    cmpl $HTTP_WAIT_MAX,HR_WAITING(%r12)
    jb 1f
    call monotonic_ms
    cmp .Lhr_quota_deadline(%rip),%rax
    jb .Lhr_quota_retry
    jmp .Lhr_overflow
1:  mov mcp_http_handler_index(%rip),%eax
    shl $6,%rax
    lea HR_PENDING(%r12,%rax),%r13
    mov $39,%eax
    syscall
    mov %eax,HP_PID(%r13)
    mov mcp_request_wait(%rip),%eax
    mov %eax,HP_WAIT(%r13)
    add %eax,HR_WAITING(%r12)
    mov %rbx,HP_SESSION(%r13)
    mov HS_GENERATION(%rbx),%rax
    mov %rax,HP_GENERATION(%r13)
    mov mcp_id_key_length(%rip),%ecx
    mov %ecx,HP_KEYLEN(%r13)
    mov mcp_http_handler_index(%rip),%eax
    shl $20,%rax
    lea HR_KEYS(%r12,%rax),%rdi
    lea mcp_id_key(%rip),%rsi
    rep movsb
    call .Lhr_unlock
    call .Lhr_run_tool
    jmp .Lhr_return
.Lhr_overflow:
    mov $-32000,%edi
    lea .Lhr_limit_error(%rip),%rsi
    call mcp_error
    movl $1,.Lhr_body_ready(%rip)
    jmp .Lhr_reply
.Lhr_cancel:
    call .Lhr_find_pending
    test %rax,%rax
    jz .Lhr_accepted
    mov HP_PID(%rax),%r12d
    mov %edx,%edi
    call mcp_http_pending_clear
    mov %r12d,%edi
    mov $15,%esi
    mov $62,%eax
    syscall
    jmp .Lhr_accepted
.Lhr_delete:
    movl $0,HS_USED(%rbx)
    xor %r13d,%r13d
1:  mov mcp_http_registry(%rip),%rax
    mov %r13d,%edx
    shl $6,%rdx
    lea HR_PENDING(%rax,%rdx),%r14
    cmpl $0,HP_PID(%r14)
    je 2f
    cmp HP_SESSION(%r14),%rbx
    jne 2f
    mov HS_GENERATION(%rbx),%rax
    cmp HP_GENERATION(%r14),%rax
    jne 2f
    mov HP_PID(%r14),%r12d
    mov %r13d,%edi
    call mcp_http_pending_clear
    mov %r12d,%edi
    mov $15,%esi
    mov $62,%eax
    syscall
2:  inc %r13d
    cmp $HTTP_CLIENTS,%r13d
    jb 1b
    movq $0,.Lhr_reply_sid(%rip)
    jmp .Lhr_reply
.Lhr_accepted:
    mov $202,%eax
    jmp .Lhr_status_reply
.Lhr_bad:
    mov $400,%eax
    jmp .Lhr_status_reply
.Lhr_unauthorized:
    mov $401,%eax
    jmp .Lhr_status_reply
.Lhr_forbidden:
    mov $403,%eax
    jmp .Lhr_status_reply
.Lhr_missing:
    mov $404,%eax
    jmp .Lhr_status_reply
.Lhr_method_error:
    mov $405,%eax
    jmp .Lhr_status_reply
.Lhr_accept_error:
    mov $406,%eax
    jmp .Lhr_status_reply
.Lhr_media_error:
    mov $415,%eax
    jmp .Lhr_status_reply
.Lhr_unavailable:
    mov $503,%eax
.Lhr_status_reply:
    mov %eax,.Lhr_status(%rip)
.Lhr_reply:
    call .Lhr_unlock
    mov .Lhr_status(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    cmpl $0,.Lhr_body_ready(%rip)
    je 1f
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
1:  mov .Lhr_reply_sid(%rip),%rcx
    call mcp_http_send_response
.Lhr_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lhr_unlock:
    cmpl $0,.Lhr_locked(%rip)
    je 1f
    movl $0,.Lhr_locked(%rip)
    mov mcp_http_registry(%rip),%rdi
    jmp session_unlock
1:  ret

# Registry lock held; returns matched pending record + slot index in edx.
.Lhr_find_pending:
    mov mcp_http_registry(%rip),%r8
    lea HR_PENDING(%r8),%r9
    xor %edx,%edx
1:  cmpl $0,HP_PID(%r9)
    je 2f
    cmp HP_SESSION(%r9),%rbx
    jne 2f
    mov HS_GENERATION(%rbx),%rax
    cmp HP_GENERATION(%r9),%rax
    jne 2f
    mov mcp_id_key_length(%rip),%ecx
    test %ecx,%ecx
    jz 2f
    cmp HP_KEYLEN(%r9),%ecx
    jne 2f
    mov %edx,%eax
    shl $20,%rax
    lea HR_KEYS(%r8,%rax),%rdi
    lea mcp_id_key(%rip),%rsi
    repe cmpsb
    je 3f
2:  add $HP_SIZE,%r9
    inc %edx
    cmp $HTTP_CLIENTS,%edx
    jb 1b
    xor %eax,%eax
    ret
3:  mov %r9,%rax
    ret

.Lhr_run_tool:
    push %rbx
    push %r12
    push %r13
    sub $16,%rsp
    mov $39,%eax
    syscall
    mov %eax,.Lhr_tool_parent(%rip)
    mov $293,%eax
    mov %rsp,%rdi
    mov $0x80000,%esi
    syscall
    test %rax,%rax
    js .Lhr_tool_return
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lhr_tool_fork_failed
    jz .Lhr_tool_child
    mov %eax,.Lhr_tool_pid(%rip)
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
    mov (%rsp),%ebx
    mov %ebx,%edi
    mov $72,%eax
    mov $4,%esi
    mov $2048,%edx
    syscall
    movq $0,.Lhr_response_length(%rip)
    movl $0,.Lhr_input_closed(%rip)
    cmpl $0,mcp_http_sse(%rip)
    je 1f
    mov .Lhr_reply_sid(%rip),%rdi
    call mcp_http_stream_start
    test %eax,%eax
    js .Lhr_tool_cancel
1:  call monotonic_ms
    add $5000,%rax
    mov %rax,.Lhr_heartbeat_at(%rip)
.Lhr_tool_poll:
    mov %ebx,.Lhr_poll(%rip)
    movl $1,.Lhr_poll+4(%rip)
    mov mcp_http_fd(%rip),%eax
    mov %eax,.Lhr_poll+8(%rip)
    movl $0x2001,.Lhr_poll+12(%rip)
    cmpl $0,.Lhr_input_closed(%rip)
    je 2f
    movl $-1,.Lhr_poll+8(%rip)
2:  mov $-1,%r12d
    cmpl $0,mcp_http_sse(%rip)
    je 3f
    call monotonic_ms
    mov .Lhr_heartbeat_at(%rip),%r12
    sub %rax,%r12
    jg 3f
    call mcp_http_heartbeat
    test %eax,%eax
    js .Lhr_tool_cancel
    call monotonic_ms
    add $5000,%rax
    mov %rax,.Lhr_heartbeat_at(%rip)
    mov $5000,%r12d
3:  mov $7,%eax
    lea .Lhr_poll(%rip),%rdi
    mov $2,%esi
    mov %r12d,%edx
    syscall
    cmp $-4,%rax
    je .Lhr_tool_poll
    test %rax,%rax
    js .Lhr_tool_cancel
    testw $0x2039,.Lhr_poll+14(%rip)
    je 4f
    mov $45,%eax
    mov mcp_http_fd(%rip),%edi
    lea .Lhr_peek(%rip),%rsi
    mov $1,%edx
    mov $0x42,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    cmp $-11,%rax
    je 4f
    cmp $-4,%rax
    je 4f
    test %rax,%rax
    jne .Lhr_tool_cancel
    cmpl $0,mcp_request_wait(%rip)
    jne .Lhr_tool_cancel
    movl $1,.Lhr_input_closed(%rip)
4:  testw $0x39,.Lhr_poll+6(%rip)
    je .Lhr_tool_poll
    xor %eax,%eax
    mov %ebx,%edi
    lea .Lhr_response(%rip),%rsi
    add .Lhr_response_length(%rip),%rsi
    mov $4194304,%edx
    sub .Lhr_response_length(%rip),%rdx
    cmp $65536,%rdx
    jbe 5f
    mov $65536,%edx
5:  test %rdx,%rdx
    jz .Lhr_tool_cancel
    syscall
    test %rax,%rax
    jg 6f
    cmp $-11,%rax
    je .Lhr_tool_poll
    cmp $-4,%rax
    je .Lhr_tool_poll
    test %rax,%rax
    js .Lhr_tool_cancel
    cmpq $0,.Lhr_response_length(%rip)
    je .Lhr_tool_cancel
    mov $200,%edi
    lea .Lhr_response(%rip),%rsi
    mov .Lhr_response_length(%rip),%rdx
    mov .Lhr_reply_sid(%rip),%rcx
    call mcp_http_send_response
    jmp .Lhr_tool_reap
6:  add %rax,.Lhr_response_length(%rip)
    jmp .Lhr_tool_poll
.Lhr_tool_cancel:
    # Free the wait quota as soon as EOF is observed, before waiting for the
    # private broker helper to terminate. Its exit status is still reaped here.
    mov mcp_http_registry(%rip),%rdi
    call session_lock
    test %eax,%eax
    js 1f
    mov mcp_http_handler_index(%rip),%edi
    call mcp_http_pending_clear
    mov mcp_http_registry(%rip),%rdi
    call session_unlock
1:
    mov .Lhr_tool_pid(%rip),%edi
    mov $15,%esi
    mov $62,%eax
    syscall
.Lhr_tool_reap:
    mov $61,%eax
    mov .Lhr_tool_pid(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    xor %r10d,%r10d
    syscall
    cmp $-4,%rax
    je .Lhr_tool_reap
    mov %ebx,%edi
    mov $3,%eax
    syscall
    movl $0,.Lhr_tool_pid(%rip)
    jmp .Lhr_tool_return
.Lhr_tool_fork_failed:
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    mov 4(%rsp),%edi
    mov $3,%eax
    syscall
    jmp .Lhr_tool_return
.Lhr_tool_child:
    mov 4(%rsp),%r12d
    mov (%rsp),%edi
    mov $3,%eax
    syscall
    mov mcp_http_fd(%rip),%edi
    mov $3,%eax
    syscall
    mov $157,%eax
    mov $1,%edi
    mov $15,%esi
    syscall
    mov $110,%eax
    syscall
    cmp .Lhr_tool_parent(%rip),%eax
    jne 1f
    call mcp_tool_execute
    mov %r12d,%edi
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    call write_all
1:  xor %edi,%edi
    mov $60,%eax
    syscall
    ud2
.Lhr_tool_return:
    add $16,%rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lhr_sid_create:
    mov $318,%eax
    lea .Lhr_random(%rip),%rdi
    mov $24,%esi
    xor %edx,%edx
    syscall
    cmp $24,%rax
    jne 3f
    lea .Lhr_hex(%rip),%r8
    lea .Lhr_random(%rip),%r9
    xor %ecx,%ecx
1:  movzbl (%r9,%rcx),%eax
    mov %eax,%edx
    shr $4,%eax
    and $15,%edx
    mov (%r8,%rax),%al
    mov %al,HS_ID(%rbx,%rcx,2)
    mov (%r8,%rdx),%al
    mov %al,HS_ID+1(%rbx,%rcx,2)
    inc %ecx
    cmp $24,%ecx
    jb 1b
    movb $0,HS_ID+48(%rbx)
    xor %eax,%eax
    ret
3:  mov $-1,%eax
    ret
.Lhr_token_equal:
    test %rdi,%rdi
    jz 5f
    xor %ecx,%ecx
1:  cmpb $0,(%rdi,%rcx)
    je 2f
    inc %ecx
    jmp 1b
2:  xor %edx,%edx
3:  cmpb $0,(%rsi,%rdx)
    je 4f
    inc %edx
    jmp 3b
4:  cmp %ecx,%edx
    jne 5f
    xor %edx,%edx
    xor %r8d,%r8d
6:  test %ecx,%ecx
    jz 7f
    dec %ecx
    movzbl (%rdi,%rcx),%eax
    xor (%rsi,%rcx),%al
    or %eax,%r8d
    jmp 6b
7:  xor %eax,%eax
    test %r8d,%r8d
    sete %al
    ret
5:  xor %eax,%eax
    ret

# Media type matching trims OWS and ignores parameters in Content-Type.
.Lhr_media_single:
    test %rdi,%rdi
    je 5f
    xor %ecx,%ecx
1:  cmpb $32,(%rdi)
    je 11f
    cmpb $9,(%rdi)
    jne 2f
11: inc %rdi
    jmp 1b
2:  movzbl (%rdi,%rcx),%eax
    test %eax,%eax
    jz 3f
    cmp $59,%eax
    je 3f
    cmp $127,%ecx
    jae 5f
    lea .Lhr_media(%rip),%rdx
    mov %al,(%rdx,%rcx)
    inc %ecx
    jmp 2b
3:  test %ecx,%ecx
    je 5f
    lea .Lhr_media(%rip),%rdi
4:  cmpb $32,-1(%rdi,%rcx)
    je 41f
    cmpb $9,-1(%rdi,%rcx)
    jne 42f
41: dec %ecx
    jz 5f
    jmp 4b
42: movb $0,(%rdi,%rcx)
    jmp mcp_http_case_equal
5:  xor %eax,%eax
    ret
.Lhr_accepts:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
    test %rbx,%rbx
    jz 9f
1:  cmpb $0,(%rbx)
    je 9f
    lea .Lhr_accept_item(%rip),%rdi
    xor %ecx,%ecx
2:  movzbl (%rbx),%eax
    test %eax,%eax
    je 3f
    cmp $44,%eax
    je 3f
    cmp $1023,%ecx
    jae 9f
    mov %al,(%rdi,%rcx)
    inc %ecx
    inc %rbx
    jmp 2b
3:  movb $0,(%rdi,%rcx)
    cmpb $44,(%rbx)
    jne 31f
    inc %rbx
31: mov %rdi,%r13
    mov %r12,%rsi
    call .Lhr_media_single
    test %eax,%eax
    jz 1b
    # q=0 excludes a listed type; reject malformed q-values instead of
    # accepting a zero-quality type through a substring match.
    mov %r13,%rdi
4:  movzbl (%rdi),%eax
    test %eax,%eax
    je 8f
    inc %rdi
    cmp $59,%eax
    jne 4b
5:  cmpb $32,(%rdi)
    je 51f
    cmpb $9,(%rdi)
    jne 6f
51: inc %rdi
    jmp 5b
6:  movzbl (%rdi),%eax
    or $32,%eax
    cmp $113,%eax
    jne 4b
    cmpb $61,1(%rdi)
    jne 4b
    add $2,%rdi
    movzbl (%rdi),%eax
    sub $48,%eax
    cmp $1,%eax
    ja 1b
    mov %eax,%edx
    mov %eax,%r8d
    inc %rdi
    cmpb $46,(%rdi)
    jne 72f
    inc %rdi
    xor %ecx,%ecx
7:  movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 71f
    test %r8d,%r8d
    je 70f
    test %eax,%eax
    jnz 1b
70: or %eax,%edx
    inc %rdi
    inc %ecx
    cmp $3,%ecx
    ja 1b
    jmp 7b
71: test %ecx,%ecx
    jz 1b
72: test %edx,%edx
    jz 1b
    movzbl (%rdi),%eax
    test %eax,%eax
    jz 8f
    cmp $32,%eax
    je 4b
    cmp $59,%eax
    je 4b
    jmp 1b
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lhr_bearer: .ascii "bearer "
.Lhr_endpoint: .asciz "/mcp"
.Lhr_json_type: .asciz "application/json"
.Lhr_sse_type: .asciz "text/event-stream"
.Lhr_v0: .asciz "2025-11-25"
.Lhr_v1: .asciz "2025-06-18"
.Lhr_v2: .asciz "2025-03-26"
.Lhr_versions: .quad .Lhr_v0,.Lhr_v1,.Lhr_v2
.Lhr_key_method: .asciz "method"
.Lhr_key_id: .asciz "id"
.Lhr_initialize: .asciz "initialize"
.Lhr_parse_error: .asciz "Parse error"
.Lhr_duplicate_error: .asciz "JSON-RPC ID is already pending"
.Lhr_limit_error: .asciz "Pending request limit reached"
.Lhr_hex: .ascii "0123456789abcdef"
.balign 8
.Lhr_quota_slice: .quad 0,10000000
.section .bss
.balign 16
.Lhr_locked: .skip 4
.Lhr_status: .skip 4
.Lhr_readonly: .skip 4
.Lhr_version: .skip 4
.Lhr_body_ready: .skip 4
.Lhr_tool_pid: .skip 4
.Lhr_tool_parent: .skip 4
.Lhr_input_closed: .skip 4
.Lhr_session: .skip 8
.Lhr_root: .skip 8
.Lhr_reply_sid: .skip 8
.Lhr_heartbeat_at: .skip 8
.Lhr_response_length: .skip 8
.Lhr_quota_generation: .skip 8
.Lhr_quota_deadline: .skip 8
.Lhr_poll: .skip 16
.Lhr_peek: .skip 8
.Lhr_random: .skip 24
.Lhr_media: .skip 128
.Lhr_accept_item: .skip 1024
.Lhr_response: .skip 4194304
.Lhr_probe_state: .skip MCP_STATE_SIZE
.section .note.GNU-stack,"",@progbits
