.include "mcp_http.inc"
.section .text
.globl mcp_http_read_request,mcp_http_send_response,mcp_http_case_equal
.globl mcp_http_stream_start,mcp_http_stream_finish,mcp_http_heartbeat
.globl mcp_http_fd,mcp_http_method,mcp_http_target,mcp_http_headers
.globl mcp_http_body,mcp_http_body_length,mcp_http_streaming
.macro ht label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

mcp_http_case_equal:
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%eax
    movzbl (%rsi,%rcx),%edx
    cmp $65,%eax
    jb 2f
    cmp $90,%eax
    ja 2f
    or $32,%eax
2:  cmp $65,%edx
    jb 3f
    cmp $90,%edx
    ja 3f
    or $32,%edx
3:  cmp %eax,%edx
    jne 5f
    test %eax,%eax
    jz 4f
    inc %rcx
    jmp 1b
4:  mov $1,%eax
    ret
5:  xor %eax,%eax
    ret

# Blocking only inside an isolated request process, with an absolute 10s
# request deadline and fixed 16KiB headers / 1MiB decoded body bounds.
mcp_http_read_request:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,mcp_http_fd(%rip)
    call monotonic_ms
    add $10000,%rax
    mov %rax,.Lhi_deadline(%rip)
    movq $0,.Lhi_length(%rip)
    movq $0,.Lhi_offset(%rip)
    movq $0,mcp_http_body_length(%rip)
    movl $0,.Lhi_chunks(%rip)
    lea mcp_http_headers(%rip),%rdi
    xor %eax,%eax
    mov $HH_SIZE/8,%ecx
    rep stosq
.Lhi_head_loop:
    lea .Lhi_buffer(%rip),%r12
    mov .Lhi_length(%rip),%r13
    xor %ebx,%ebx
1:  lea 4(%rbx),%rax
    cmp %r13,%rax
    ja .Lhi_more_header
    cmpl $0x0a0d0a0d,(%r12,%rbx)
    je .Lhi_head_found
    inc %rbx
    jmp 1b
.Lhi_more_header:
    cmp $HTTP_HEAD_MAX,%r13
    jae .Lhi_header_large
    call .Lhi_read_more
    test %rax,%rax
    jle .Lhi_timeout
    jmp .Lhi_head_loop
.Lhi_head_found:
    lea 4(%rbx),%rax
    cmp $HTTP_HEAD_MAX,%rax
    ja .Lhi_header_large
    mov %rax,.Lhi_offset(%rip)
    mov %rax,%rcx
    mov %r12,%rsi
    lea .Lhi_head_storage(%rip),%rdi
    rep movsb
    lea .Lhi_head_storage(%rip),%r12
    lea 2(%r12,%rbx),%r15
    mov %r12,%r14
    # Request line: a token, a target and the exact HTTP/1.1 marker.
    mov %r12,%rdi
1:  movzbl (%rdi),%eax
    cmp $32,%eax
    je 2f
    cmp $65,%eax
    jb .Lhi_bad
    cmp $90,%eax
    ja .Lhi_bad
    inc %rdi
    cmp %r15,%rdi
    jae .Lhi_bad
    jmp 1b
2:  movb $0,(%rdi)
    inc %rdi
    mov %rdi,mcp_http_target(%rip)
3:  movzbl (%rdi),%eax
    cmp $32,%eax
    je 4f
    cmp $33,%eax
    jb .Lhi_bad
    cmp $127,%eax
    jae .Lhi_bad
    inc %rdi
    cmp %r15,%rdi
    jae .Lhi_bad
    jmp 3b
4:  movb $0,(%rdi)
    inc %rdi
    lea 10(%rdi),%rax
    cmp %r15,%rax
    ja .Lhi_bad
    movabs $0x312e312f50545448,%rax
    cmp %rax,(%rdi)
    jne .Lhi_bad
    cmpw $0x0a0d,8(%rdi)
    jne .Lhi_bad
    lea 10(%rdi),%r14
    movl $3,mcp_http_method(%rip)
    mov %r12,%rdi
    lea .Lhi_post(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 5f
    movl $1,mcp_http_method(%rip)
5:  mov %r12,%rdi
    lea .Lhi_delete(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lhi_header_line
    movl $2,mcp_http_method(%rip)
.Lhi_header_line:
    cmp %r15,%r14
    jae .Lhi_headers_done
    cmpw $0x0a0d,(%r14)
    je .Lhi_headers_done
    mov %r14,%r12
    mov %r14,%rdi
1:  movzbl (%rdi),%eax
    cmp $58,%eax
    je 2f
    cmp $33,%eax
    jb .Lhi_bad
    cmp $127,%eax
    jae .Lhi_bad
    cmp $65,%eax
    jb 11f
    cmp $90,%eax
    ja 11f
    or $32,%eax
    mov %al,(%rdi)
11: inc %rdi
    cmp %r15,%rdi
    jae .Lhi_bad
    jmp 1b
2:  cmp %r12,%rdi
    je .Lhi_bad
    movb $0,(%rdi)
    inc %rdi
3:  cmpb $32,(%rdi)
    je 31f
    cmpb $9,(%rdi)
    jne 4f
31: inc %rdi
    jmp 3b
4:  mov %rdi,%r13
5:  cmp %r15,%rdi
    jae .Lhi_bad
    movzbl (%rdi),%eax
    cmp $13,%eax
    je 6f
    cmp $9,%eax
    je 51f
    cmp $32,%eax
    jb .Lhi_bad
    cmp $127,%eax
    je .Lhi_bad
51: inc %rdi
    jmp 5b
6:  cmpb $10,1(%rdi)
    jne .Lhi_bad
    lea 2(%rdi),%r14
7:  cmp %r13,%rdi
    je 8f
    cmpb $32,-1(%rdi)
    je 71f
    cmpb $9,-1(%rdi)
    jne 8f
71: dec %rdi
    jmp 7b
8:  movb $0,(%rdi)
    xor %ebx,%ebx
9:  lea .Lhi_header_names(%rip),%rax
    mov (%rax,%rbx,8),%rsi
    mov %r12,%rdi
    call str_eq
    test %eax,%eax
    jnz 10f
    inc %ebx
    cmp $9,%ebx
    jb 9b
    jmp .Lhi_header_line
10: lea mcp_http_headers(%rip),%rax
    cmpq $0,(%rax,%rbx,8)
    jne .Lhi_bad
    mov %r13,(%rax,%rbx,8)
    jmp .Lhi_header_line
.Lhi_headers_done:
    mov mcp_http_headers+HH_LENGTH(%rip),%rdi
    mov mcp_http_headers+HH_TRANSFER(%rip),%r12
    test %rdi,%rdi
    jz 1f
    test %r12,%r12
    jnz .Lhi_bad
    call parse_uint
    cmp $HTTP_BODY_MAX,%rax
    ja .Lhi_body_large
    cmpb $0,(%rdx)
    jne .Lhi_bad
    mov %rax,mcp_http_body_length(%rip)
    mov %rax,%rsi
    lea mcp_http_body(%rip),%rdi
    call .Lhi_exact
    test %eax,%eax
    js .Lhi_timeout
    jmp .Lhi_good
1:  test %r12,%r12
    jnz .Lhi_chunked
    cmpl $1,mcp_http_method(%rip)
    je .Lhi_length_required
    jmp .Lhi_good
.Lhi_chunked:
    mov %r12,%rdi
    lea .Lhi_chunked_value(%rip),%rsi
    call mcp_http_case_equal
    test %eax,%eax
    jz .Lhi_bad
.Lhi_chunk_next:
    incl .Lhi_chunks(%rip)
    cmpl $16384,.Lhi_chunks(%rip)
    ja .Lhi_body_large
    mov $1024,%edi
    xor %esi,%esi
    call .Lhi_line
    cmp $-110,%rax
    je .Lhi_timeout
    test %rax,%rax
    js .Lhi_bad
    lea .Lhi_linebuf(%rip),%rdi
    xor %r12d,%r12d
    xor %ecx,%ecx
1:  movzbl (%rdi),%eax
    test %eax,%eax
    jz 3f
    cmp $59,%eax
    je 3f
    sub $48,%eax
    cmp $9,%eax
    jbe 2f
    movzbl (%rdi),%eax
    or $32,%eax
    sub $97,%eax
    cmp $5,%eax
    ja .Lhi_bad
    add $10,%eax
2:  shl $4,%r12
    add %rax,%r12
    cmp $HTTP_BODY_MAX,%r12
    ja .Lhi_body_large
    inc %rdi
    inc %ecx
    cmp $16,%ecx
    ja .Lhi_bad
    jmp 1b
3:  test %ecx,%ecx
    jz .Lhi_bad
    test %r12,%r12
    jz .Lhi_trailers
    mov mcp_http_body_length(%rip),%rax
    lea (%rax,%r12),%rdx
    cmp $HTTP_BODY_MAX,%rdx
    ja .Lhi_body_large
    lea mcp_http_body(%rip),%rdi
    add %rax,%rdi
    mov %r12,%rsi
    call .Lhi_exact
    test %eax,%eax
    js .Lhi_timeout
    add %r12,mcp_http_body_length(%rip)
    lea .Lhi_crlf(%rip),%rdi
    mov $2,%esi
    call .Lhi_exact
    test %eax,%eax
    js .Lhi_timeout
    cmpw $0x0a0d,.Lhi_crlf(%rip)
    jne .Lhi_bad
    jmp .Lhi_chunk_next
.Lhi_trailers:
    xor %r12d,%r12d
1:  mov $HTTP_HEAD_MAX-2,%edi
    sub %r12d,%edi
    js .Lhi_header_large
    mov $1,%esi
    call .Lhi_line
    cmp $-110,%rax
    je .Lhi_timeout
    cmp $-7,%rax
    je .Lhi_header_large
    test %rax,%rax
    js .Lhi_bad
    test %rax,%rax
    je .Lhi_good
    add %rax,%r12
    add $2,%r12
    cmp $HTTP_HEAD_MAX,%r12
    ja .Lhi_header_large
    # Trailer names cannot alter authenticated framing or routing metadata.
    lea .Lhi_linebuf(%rip),%rdi
    mov %rdi,%rsi
2:  movzbl (%rdi),%eax
    test %eax,%eax
    je .Lhi_bad
    cmp $58,%eax
    je 3f
    cmp $33,%eax
    jb .Lhi_bad
    cmp $127,%eax
    jae .Lhi_bad
    inc %rdi
    jmp 2b
3:  cmp %rsi,%rdi
    je .Lhi_bad
    movb $0,(%rdi)
    xor %ebx,%ebx
4:  lea .Lhi_trailer_blocked(%rip),%rax
    mov (%rax,%rbx,8),%rsi
    lea .Lhi_linebuf(%rip),%rdi
    call mcp_http_case_equal
    test %eax,%eax
    jnz .Lhi_bad
    inc %ebx
    cmp $7,%ebx
    jb 4b
    jmp 1b
.Lhi_good:
    xor %eax,%eax
    jmp .Lhi_return
.Lhi_bad:
    mov $400,%eax
    jmp .Lhi_return
.Lhi_timeout:
    mov $408,%eax
    jmp .Lhi_return
.Lhi_header_large:
    mov $431,%eax
    jmp .Lhi_return
.Lhi_body_large:
    mov $413,%eax
    jmp .Lhi_return
.Lhi_length_required:
    mov $411,%eax
.Lhi_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Refill after consumption; all callers keep their persistent cursors in BSS.
.Lhi_read_more:
    push %rbx
    mov .Lhi_length(%rip),%rbx
    mov .Lhi_offset(%rip),%rdx
    test %rdx,%rdx
    jz 1f
    sub %rdx,%rbx
    lea .Lhi_buffer(%rip),%rdi
    lea (%rdi,%rdx),%rsi
    mov %rbx,%rcx
    rep movsb
    mov %rbx,.Lhi_length(%rip)
    movq $0,.Lhi_offset(%rip)
1:  call monotonic_ms
    mov .Lhi_deadline(%rip),%rdx
    sub %rax,%rdx
    jle 4f
    mov mcp_http_fd(%rip),%eax
    mov %eax,.Lhi_poll(%rip)
    movl $1,.Lhi_poll+4(%rip)
    mov $7,%eax
    lea .Lhi_poll(%rip),%rdi
    mov $1,%esi
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 4f
    mov $45,%eax
    mov mcp_http_fd(%rip),%edi
    lea .Lhi_buffer(%rip),%rsi
    add %rbx,%rsi
    mov $65536,%edx
    sub %rbx,%rdx
    jz 4f
    mov $64,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    cmp $-11,%rax
    je 1b
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 5f
    add %rax,.Lhi_length(%rip)
    jmp 5f
4:  mov $-110,%rax
5:  pop %rbx
    ret
.Lhi_exact:
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    je 4f
    mov .Lhi_length(%rip),%rcx
    sub .Lhi_offset(%rip),%rcx
    jnz 2f
    call .Lhi_read_more
    test %rax,%rax
    jle 5f
    jmp 1b
2:  cmp %r12,%rcx
    cmova %r12,%rcx
    mov %rcx,%rdx
    lea .Lhi_buffer(%rip),%rsi
    add .Lhi_offset(%rip),%rsi
    mov %rbx,%rdi
    rep movsb
    add %rdx,%rbx
    sub %rdx,%r12
    add %rdx,.Lhi_offset(%rip)
    jmp 1b
4:  xor %eax,%eax
    jmp 6f
5:  mov $-1,%eax
6:  pop %r12
    pop %rbx
    ret
.Lhi_line:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov %esi,%r13d
    xor %ebx,%ebx
1:  lea .Lhi_linebuf(%rip),%rdi
    add %rbx,%rdi
    mov $1,%esi
    call .Lhi_exact
    test %eax,%eax
    js 6f
    lea .Lhi_linebuf(%rip),%rax
    cmpb $13,(%rax,%rbx)
    je 2f
    cmpb $127,(%rax,%rbx)
    je 4f
    cmpb $32,(%rax,%rbx)
    jae 11f
    test %r13d,%r13d
    je 4f
    cmpb $9,(%rax,%rbx)
    jne 4f
11:
    inc %ebx
    cmp %r12d,%ebx
    ja 7f
    jmp 1b
2:  lea .Lhi_linebuf(%rip),%rdi
    add %rbx,%rdi
    movb $0,(%rdi)
    lea .Lhi_crlf(%rip),%rdi
    mov $1,%esi
    call .Lhi_exact
    test %eax,%eax
    js 6f
    cmpb $10,.Lhi_crlf(%rip)
    jne 4f
    mov %ebx,%eax
    jmp 5f
4:  mov $-22,%rax
    jmp 5f
6:  mov $-110,%rax
    jmp 5f
7:  mov $-7,%rax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

# status, body, length, optional session ID ->0/error. A private copy prevents
# header formatting from overwriting the caller's JSON output buffer.
mcp_http_send_response:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rdx,%r12
    mov %rcx,%r13
    cmp $4194304,%rdx
    ja .Lho_failure
    lea .Lho_body(%rip),%rdi
    mov %rdx,%rcx
    rep movsb
    cmp $200,%ebx
    jne 1f
    test %r12,%r12
    je 1f
    cmpl $0,mcp_http_sse(%rip)
    je 1f
    mov %r13,%rdi
    call mcp_http_stream_start
    test %eax,%eax
    js .Lho_return
    lea .Lho_body(%rip),%rdi
    mov %r12,%rsi
    call mcp_http_stream_finish
    jmp .Lho_return
1:  call .Lho_begin
    ht .Lho_http
    mov %ebx,%edi
    call mcp_json_u64
    ht .Lho_status_end
    mov %r12,%rdi
    call mcp_json_u64
    ht .Lho_normal_headers
    cmp $405,%ebx
    jne 2f
    ht .Lho_allow
2:  cmp $401,%ebx
    jne 3f
    ht .Lho_authenticate
3:  test %r13,%r13
    je 4f
    ht .Lho_sid
    mov %r13,%rdi
    call mcp_json_z
    ht .Lho_crlf
4:  ht .Lho_crlf
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call .Lho_write
    test %eax,%eax
    js .Lho_return
    lea .Lho_body(%rip),%rdi
    mov %r12,%rsi
    call .Lho_write
    jmp .Lho_return
.Lho_failure:
    mov $-1,%eax
.Lho_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

mcp_http_stream_start:
    push %rbx
    mov %rdi,%rbx
    cmpl $0,mcp_http_streaming(%rip)
    jne 3f
    call .Lho_begin
    ht .Lho_sse_headers
    test %rbx,%rbx
    je 1f
    ht .Lho_sid
    mov %rbx,%rdi
    call mcp_json_z
    ht .Lho_crlf
1:  ht .Lho_crlf
    ht .Lho_prime
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call .Lho_write
    test %eax,%eax
    js 4f
    movl $1,mcp_http_streaming(%rip)
3:  xor %eax,%eax
4:  pop %rbx
    ret
mcp_http_stream_finish:
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %rsi,%r12
    call .Lho_begin
    lea 23(%r12),%rdi
    call .Lho_hex
    ht .Lho_crlf
    ht .Lho_event
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    call .Lho_write
    test %eax,%eax
    js 1f
    mov %rbx,%rdi
    mov %r12,%rsi
    call .Lho_write
    test %eax,%eax
    js 1f
    lea .Lho_finish(%rip),%rdi
    mov $.Lho_finish_end-.Lho_finish,%esi
    call .Lho_write
1:  pop %r12
    pop %rbx
    ret
mcp_http_heartbeat:
    call .Lho_begin
    lea .Lho_heartbeat(%rip),%rdi
    mov $.Lho_heartbeat_end-.Lho_heartbeat,%esi
    jmp .Lho_write
.Lho_begin:
    call monotonic_ms
    add $10000,%rax
    mov %rax,.Lho_deadline(%rip)
    jmp mcp_json_begin
.Lho_hex:
    lea .Lho_hexbuf+32(%rip),%rsi
    xor %ecx,%ecx
    lea .Lho_digits(%rip),%r8
1:  mov %edi,%eax
    and $15,%eax
    mov (%r8,%rax),%al
    dec %rsi
    mov %al,(%rsi)
    inc %ecx
    shr $4,%rdi
    jnz 1b
    mov %rsi,%rdi
    mov %ecx,%esi
    jmp mcp_json_put
.Lho_write:
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    je 4f
    mov $44,%eax
    mov mcp_http_fd(%rip),%edi
    mov %rbx,%rsi
    mov %r12,%rdx
    mov $0x4040,%r10d
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    jg 3f
    cmp $-4,%rax
    je 1b
    cmp $-11,%rax
    jne 5f
    call monotonic_ms
    mov .Lho_deadline(%rip),%rdx
    sub %rax,%rdx
    jle 6f
    mov mcp_http_fd(%rip),%eax
    mov %eax,.Lho_poll(%rip)
    movl $4,.Lho_poll+4(%rip)
    mov $7,%eax
    lea .Lho_poll(%rip),%rdi
    mov $1,%esi
    syscall
    test %rax,%rax
    jg 1b
    cmp $-4,%rax
    je 1b
    jmp 6f
3:  add %rax,%rbx
    sub %rax,%r12
    jmp 1b
4:  xor %eax,%eax
    jmp 5f
6:  mov $-110,%eax
5:  pop %r12
    pop %rbx
    ret

.section .rodata
.Lhi_post: .asciz "POST"
.Lhi_delete: .asciz "DELETE"
.Lhi_host: .asciz "host"
.Lhi_type: .asciz "content-type"
.Lhi_accept: .asciz "accept"
.Lhi_origin: .asciz "origin"
.Lhi_auth: .asciz "authorization"
.Lhi_session: .asciz "mcp-session-id"
.Lhi_version: .asciz "mcp-protocol-version"
.Lhi_content_length: .asciz "content-length"
.Lhi_transfer: .asciz "transfer-encoding"
.Lhi_chunked_value: .asciz "chunked"
.Lhi_header_names: .quad .Lhi_host,.Lhi_type,.Lhi_accept,.Lhi_origin,.Lhi_auth,.Lhi_session,.Lhi_version,.Lhi_content_length,.Lhi_transfer
.Lhi_trailer_blocked: .quad .Lhi_host,.Lhi_content_length,.Lhi_transfer,.Lhi_auth,.Lhi_origin,.Lhi_session,.Lhi_version
.Lho_http: .asciz "HTTP/1.1 "
.Lho_status_end: .asciz " Response\r\nContent-Length: "
.Lho_normal_headers: .asciz "\r\nConnection: close\r\nCache-Control: no-store\r\nContent-Type: application/json\r\n"
.Lho_allow: .asciz "Allow: POST, DELETE\r\n"
.Lho_authenticate: .asciz "WWW-Authenticate: Bearer\r\n"
.Lho_sid: .asciz "Mcp-Session-Id: "
.Lho_crlf: .asciz "\r\n"
.Lho_sse_headers: .asciz "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nConnection: close\r\nCache-Control: no-store\r\n"
.Lho_prime: .asciz "8\r\n: ztty\n\n\r\n"
.Lho_event: .asciz "event: message\ndata: "
.Lho_finish: .ascii "\n\n\r\n0\r\n\r\n"
.Lho_finish_end:
.Lho_heartbeat: .ascii "d\r\n: keepalive\n\n\r\n"
.Lho_heartbeat_end:
.Lho_digits: .ascii "0123456789abcdef"
.section .bss
.balign 16
mcp_http_fd: .skip 4
mcp_http_method: .skip 4
mcp_http_streaming: .skip 4
.balign 8
mcp_http_target: .skip 8
mcp_http_headers: .skip HH_SIZE
mcp_http_body_length: .skip 8
.Lhi_deadline: .skip 8
.Lhi_length: .skip 8
.Lhi_offset: .skip 8
.Lhi_poll: .skip 8
.Lhi_crlf: .skip 4
.Lhi_linebuf: .skip HTTP_HEAD_MAX+2
.Lhi_chunks: .skip 4
.Lhi_buffer: .skip 65536
.Lhi_head_storage: .skip HTTP_HEAD_MAX
mcp_http_body: .skip HTTP_BODY_MAX
.Lho_deadline: .skip 8
.Lho_poll: .skip 8
.Lho_hexbuf: .skip 32
.Lho_body: .skip 4194304
.section .note.GNU-stack,"",@progbits
