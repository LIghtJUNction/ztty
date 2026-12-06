.include "mcp.inc"
.section .text
.globl mcp_cli,mcp_http_host,mcp_http_port,mcp_http_token
.globl mcp_http_observer_token,mcp_http_read_only,mcp_http_sse
.globl mcp_http_allowed,mcp_http_allowed_count
.weak mcp_http
.macro option label,target
    mov %r14,%rdi
    lea \label(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne \target
.endm

mcp_cli:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    lea .Lmc_token_env(%rip),%rdi
    call env_get
    mov %rax,mcp_http_token(%rip)
    lea .Lmc_observer_env(%rip),%rdi
    call env_get
    mov %rax,mcp_http_observer_token(%rip)
    mov $2,%ebx
.Lmc_loop:
    cmp %r12,%rbx
    jae .Lmc_run
    mov (%r13,%rbx,8),%r14
    option .Lmc_help,.Lmc_print_help
    option .Lmc_help_short,.Lmc_print_help
    option .Lmc_stdio,.Lmc_set_stdio
    option .Lmc_http,.Lmc_set_http
    option .Lmc_readonly,.Lmc_set_readonly
    inc %rbx
    cmp %r12,%rbx
    jae .Lmc_bad
    mov (%r13,%rbx,8),%r15
    option .Lmc_transport,.Lmc_set_transport
    movl $1,.Lmc_http_options(%rip)
    option .Lmc_host,.Lmc_set_host
    option .Lmc_port,.Lmc_set_port
    option .Lmc_token,.Lmc_set_token
    option .Lmc_observer,.Lmc_set_observer
    option .Lmc_allow_host,.Lmc_set_allow
    option .Lmc_response,.Lmc_set_response
    jmp .Lmc_bad
.Lmc_set_stdio:
    movl $0,.Lmc_transport_value(%rip)
    jmp .Lmc_next
.Lmc_set_http:
    movl $1,.Lmc_transport_value(%rip)
    jmp .Lmc_next
.Lmc_set_readonly:
    movl $1,mcp_http_read_only(%rip)
    jmp .Lmc_next
.Lmc_set_transport:
    mov %r15,%rdi
    lea .Lmc_stdio_value(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne .Lmc_set_stdio
    mov %r15,%rdi
    lea .Lmc_http_value(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne .Lmc_set_http
    mov %r15,%rdi
    lea .Lmc_streamable(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne .Lmc_set_http
    jmp .Lmc_bad
.Lmc_set_host:
    cmpb $0,(%r15)
    je .Lmc_bad
    mov %r15,mcp_http_host(%rip)
    jmp .Lmc_next
.Lmc_set_port:
    mov %r15,%rdi
    call parse_uint
    cmp $65535,%rax
    ja .Lmc_bad
    cmpb $0,(%rdx)
    jne .Lmc_bad
    mov %eax,mcp_http_port(%rip)
    jmp .Lmc_next
.Lmc_set_token:
    mov %r15,mcp_http_token(%rip)
    jmp .Lmc_next
.Lmc_set_observer:
    mov %r15,mcp_http_observer_token(%rip)
    jmp .Lmc_next
.Lmc_set_allow:
    mov %r15,%rdi
    call str_len
    cmp $3,%rax
    jb .Lmc_bad
    cmp $255,%rax
    ja .Lmc_bad
    xor %edx,%edx
    mov %r15,%rdi
1:  movzbl (%rdi),%ecx
    test %ecx,%ecx
    jz 2f
    cmp $32,%ecx
    jbe .Lmc_bad
    cmp $127,%ecx
    jae .Lmc_bad
    cmp $47,%ecx
    je .Lmc_bad
    cmp $58,%ecx
    jne 11f
    mov $1,%edx
11: inc %rdi
    jmp 1b
2:  test %edx,%edx
    je .Lmc_bad
    mov mcp_http_allowed_count(%rip),%eax
    cmp $32,%eax
    jae .Lmc_bad
    lea mcp_http_allowed(%rip),%rdx
    mov %r15,(%rdx,%rax,8)
    incl mcp_http_allowed_count(%rip)
    jmp .Lmc_next
.Lmc_set_response:
    mov %r15,%rdi
    lea .Lmc_json_value(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 1f
    movl $0,mcp_http_sse(%rip)
    jmp .Lmc_next
1:  mov %r15,%rdi
    lea .Lmc_sse_value(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lmc_bad
    movl $1,mcp_http_sse(%rip)
.Lmc_next:
    inc %rbx
    jmp .Lmc_loop
.Lmc_run:
    mov mcp_http_token(%rip),%rdi
    call .Lmc_validate_token
    test %eax,%eax
    js .Lmc_bad_token
    mov mcp_http_observer_token(%rip),%rdi
    call .Lmc_validate_token
    test %eax,%eax
    js .Lmc_bad_token
    mov mcp_http_token(%rip),%rdi
    mov mcp_http_observer_token(%rip),%rsi
    test %rdi,%rdi
    je 1f
    test %rsi,%rsi
    je 1f
    call str_eq
    test %eax,%eax
    jnz .Lmc_bad_token
1:  cmpl $0,.Lmc_transport_value(%rip)
    jne .Lmc_http_run
    cmpl $0,.Lmc_http_options(%rip)
    jne .Lmc_bad
    lea .Lmc_state(%rip),%rdi
    mov mcp_http_read_only(%rip),%esi
    call mcp_state_init
    test %eax,%eax
    js .Lmc_bad
    lea .Lmc_state(%rip),%rdi
    call mcp_stdio
    jmp .Lmc_return
.Lmc_http_run:
    lea mcp_http(%rip),%rax
    test %rax,%rax
    jz .Lmc_bad
    call *%rax
    jmp .Lmc_return
.Lmc_print_help:
    lea .Lmc_help_text(%rip),%rsi
    mov $.Lmc_help_end-.Lmc_help_text,%edx
    mov $1,%edi
    call write_all
    xor %eax,%eax
    jmp .Lmc_return
.Lmc_bad_token:
    lea .Lmc_token_error(%rip),%rsi
    mov $.Lmc_token_error_end-.Lmc_token_error,%edx
    jmp .Lmc_error
.Lmc_bad:
    lea .Lmc_error_text(%rip),%rsi
    mov $.Lmc_error_end-.Lmc_error_text,%edx
.Lmc_error:
    mov $2,%edi
    call write_all
    mov $2,%eax
.Lmc_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lmc_validate_token:
    test %rdi,%rdi
    jz 3f
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%eax
    test %eax,%eax
    je 2f
    cmp $32,%eax
    jbe 4f
    cmp $127,%eax
    jae 4f
    inc %ecx
    cmp $4096,%ecx
    ja 4f
    jmp 1b
2:  test %ecx,%ecx
    je 4f
3:  xor %eax,%eax
    ret
4:  mov $-1,%eax
    ret
.section .rodata
.Lmc_token_env: .asciz "ZTTY_MCP_TOKEN"
.Lmc_observer_env: .asciz "ZTTY_MCP_OBSERVER_TOKEN"
.Lmc_help: .asciz "--help"
.Lmc_help_short: .asciz "-h"
.Lmc_stdio: .asciz "--stdio"
.Lmc_http: .asciz "--http"
.Lmc_readonly: .asciz "--read-only"
.Lmc_transport: .asciz "--transport"
.Lmc_host: .asciz "--host"
.Lmc_port: .asciz "--port"
.Lmc_token: .asciz "--token"
.Lmc_observer: .asciz "--observer-token"
.Lmc_allow_host: .asciz "--allow-host"
.Lmc_response: .asciz "--http-response"
.Lmc_stdio_value: .asciz "stdio"
.Lmc_http_value: .asciz "http"
.Lmc_streamable: .asciz "streamable-http"
.Lmc_json_value: .asciz "json"
.Lmc_sse_value: .asciz "sse"
.Lmc_default_host: .asciz "127.0.0.1"
.Lmc_error_text: .ascii "Invalid MCP options; run ztty mcp --help. HTTP options require --transport http.\n"
.Lmc_error_end:
.Lmc_token_error: .ascii "MCP bearer tokens must be different and contain 1..4096 visible ASCII bytes.\n"
.Lmc_token_error_end:
.Lmc_help_text: .ascii "Usage: ztty mcp [--transport stdio|http] [--host HOST] [--port PORT]\n                [--read-only] [--token TOKEN] [--observer-token TOKEN]\n                [--allow-host AUTHORITY] [--http-response json|sse]\n\nDefaults: stdio; HTTP host 127.0.0.1, port 8732, endpoint /mcp.\nZTTY_MCP_TOKEN supplies an operator token; ZTTY_MCP_OBSERVER_TOKEN an observer token.\nNon-loopback HTTP requires a token. --port 0 chooses a free port.\nMCP versions: 2025-11-25, 2025-06-18, 2025-03-26.\n"
.Lmc_help_end:
.section .data
mcp_http_host: .quad .Lmc_default_host
mcp_http_port: .long 8732
.section .bss
.balign 16
mcp_http_token: .skip 8
mcp_http_observer_token: .skip 8
mcp_http_read_only: .skip 4
mcp_http_sse: .skip 4
mcp_http_allowed_count: .skip 4
.Lmc_http_options: .skip 4
.Lmc_transport_value: .skip 4
.balign 8
mcp_http_allowed: .skip 32*8
.Lmc_state: .skip MCP_STATE_SIZE
.section .note.GNU-stack,"",@progbits
