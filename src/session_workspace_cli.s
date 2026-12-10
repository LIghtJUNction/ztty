.include "session.inc"
.include "session_view.inc"
.include "session_workspace.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_native_view_cli,session_workspace_restore_cli
.globl session_workspace_target_prepare,session_workspace_target_join
.macro wc_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm

# Internal fresh frontend entry. It attaches existing workers; no command is
# accepted here, so moving a pane can never replay its original shell command.
session_native_view_cli:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r13d
    cmp $8,%rdi
    je 91f
    cmp $10,%rdi
    jne .Lwc_bad
91:
    mov %rsi,%rbx
    cmp $10,%r13d
    jne 92f
    mov 64(%rbx),%rdi
    call session_parse_u64
    cmp $100000,%rax
    ja .Lwc_bad
    cmpb $0,(%rdx)
    jne .Lwc_bad
    mov %eax,session_view_initial_history(%rip)
    mov 72(%rbx),%rdi
    call session_parse_u64
    cmp $-1,%rax
    je .Lwc_bad
    cmpb $0,(%rdx)
    jne .Lwc_bad
    mov %rax,session_view_initial_anchor(%rip)
92:
    mov 24(%rbx),%rdi
    call parse_uint
    test %rax,%rax
    js .Lwc_bad
    cmpb $0,(%rdx)
    jne .Lwc_bad
    test $~(VF_LAUNCHED|VF_OBSERVE),%rax
    jne .Lwc_bad
    mov %eax,%r12d
    mov 32(%rbx),%rdi
    call parse_uint
    cmp $2,%rax
    ja .Lwc_bad
    cmpb $0,(%rdx)
    jne .Lwc_bad
    mov %eax,backend_choice(%rip)
    mov 48(%rbx),%rax
    cmpb $0,(%rax)
    je 1f
    mov %rax,display_name(%rip)
    movl $1,display_explicit(%rip)
1:  mov 56(%rbx),%rax
    cmpb $0,(%rax)
    je 2f
    mov %rax,config_cli_font(%rip)
2:  mov 40(%rbx),%rdi
    cmpb $0,(%rdi)
    jne 3f
    xor %edi,%edi
3:  call config_load
    test %eax,%eax
    js .Lwc_bad
    call frontend_prepare
    test %eax,%eax
    js .Lwc_bad
    mov 16(%rbx),%rdi
    mov %r12d,%esi
    call session_view_run
    jmp .Lwc_return
.Lwc_bad:
    mov $1,%eax
.Lwc_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

session_workspace_restore_cli:
    push %rbx
    push %r12
    push %r13
    cmp $3,%rdi
    jne .Lwc_restore_bad
    mov 16(%rsi),%rdi
    mov $0x80000,%esi
    xor %edx,%edx
    mov $2,%eax
    syscall
    test %rax,%rax
    js .Lwc_restore_bad
    mov %eax,%ebx
    xor %r12d,%r12d
1:  mov %ebx,%edi
    lea .Lwc_layout_input(%rip),%rsi
    add %r12,%rsi
    mov $WM_REQUEST_CAPACITY+1,%edx
    sub %r12,%rdx
    jz 4f
    xor %eax,%eax
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    js 4f
    je 2f
    add %rax,%r12
    jmp 1b
2:  mov %ebx,%edi
    mov $3,%eax
    syscall
    cmp $WM_REQUEST_CAPACITY,%r12
    ja .Lwc_restore_bad
    lea .Lwc_layout_input(%rip),%rdi
    mov %r12,%rsi
    call mcp_json_parse
    test %rax,%rax
    je .Lwc_restore_bad
    cmpl $J_OBJECT,J_TYPE(%rax)
    jne .Lwc_restore_bad
    mov %rax,%r13
    call mcp_json_begin
    wc_text .Lwc_restore_request
    mov %r13,%rdi
    call mcp_json_emit
    xor %edi,%edi
    call .Lwc_exchange
    mov %rax,%rdi
    call session_cli_print
    jmp 5f
4:  mov %ebx,%edi
    mov $3,%eax
    syscall
.Lwc_restore_bad:
    mov $2,%edi
    lea .Lwc_error(%rip),%rsi
    mov $.Lwc_error_end-.Lwc_error,%edx
    call write_all
    mov $1,%eax
5:  pop %r13
    pop %r12
    pop %rbx
    ret

# Validate the target's existing native view before creating a related child.
session_workspace_target_prepare:
    push %rbx
    cmpq $0,session_target(%rip)
    je 3f
    cmpl $2,run_mode(%rip)
    je 4f
    call mcp_json_begin
    wc_text .Lwc_view_request
    mov session_target(%rip),%rdi
    call mcp_json_quote_z
    xor %edi,%edi
    call .Lwc_exchange
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    je 4f
    mov %rax,%rbx
    mov %rax,%rdi
    lea .Lwc_attached_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz 4f
    test %eax,%eax
    jz 4f
    mov %rbx,%rdi
    lea .Lwc_display_key(%rip),%rsi
    call mcp_json_get
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz 4f
    mov %rax,%rbx
    call session_workspace_display_key
    cmp %rbx,%rax
    jne 4f
3:  xor %eax,%eax
    pop %rbx
    ret
4:  mov $-22,%eax
    pop %rbx
    ret

# rdi=new immutable session ID,rsi=URI. A failed grouping closes only the
# just-created child, never the pre-existing target or its input owner.
session_workspace_target_join:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    lea .Lwc_created_uri(%rip),%rdi
    mov $256,%edx
    call session_copy_z
    lea .Lwc_created_uri(%rip),%rdi
    mov %r12,%rsi
    call session_launch_wait_prepare
    test %eax,%eax
    js .Lwc_join_setup_error
    call mcp_json_begin
    wc_text .Lwc_add_request
    mov session_target(%rip),%rdi
    call mcp_json_quote_z
    wc_text .Lwc_pane_field
    mov %r12,%rdi
    call mcp_json_u64
    wc_text .Lwc_layout_field
    mov session_layout(%rip),%eax
    cmp $1,%eax
    je 1f
    cmp $2,%eax
    je 2f
    lea .Lwc_down(%rip),%rdi
    jmp 3f
1:  lea .Lwc_tab(%rip),%rdi; jmp 3f
2:  lea .Lwc_right(%rip),%rdi
3:  call mcp_json_quote_z
    wc_text .Lwc_flags_field
    mov $VF_LAUNCHED,%edi
    cmpl $0,session_observe(%rip)
    je 4f
    or $VF_OBSERVE,%edi
4:  call mcp_json_u64
    xor %edi,%edi
    call .Lwc_exchange
    mov %rax,%rbx
    mov %rax,%rdi
    call session_rpc_result
    test %rax,%rax
    jz 5f
    mov %rax,%rdi
    call session_launch_wait
    jmp 6f
5:  mov %rbx,%rdi
    call session_cli_print
.Lwc_join_setup_error:
    call session_launch_wait_close
    call mcp_json_begin
    wc_text .Lwc_close_request
    lea .Lwc_created_uri(%rip),%rdi
    call mcp_json_quote_z
    xor %edi,%edi
    call .Lwc_exchange
    mov $1,%eax
6:  pop %r13
    pop %r12
    pop %rbx
    ret
.Lwc_exchange:
    call session_rpc_context
    mov $125,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rdi
    mov mcp_json_output_length(%rip),%rsi
    jmp session_exchange
.section .rodata
.Lwc_error: .ascii "ztty: invalid or unavailable workspace layout\n"
.Lwc_error_end:
.Lwc_restore_request: .asciz "{\"op\":\"restore-layout\",\"layout\":"
.Lwc_view_request: .asciz "{\"op\":\"__view\",\"session\":"
.Lwc_add_request: .asciz "{\"op\":\"__workspace-add\",\"session\":"
.Lwc_close_request: .asciz "{\"op\":\"close\",\"session\":"
.Lwc_pane_field: .asciz ",\"pane\":"
.Lwc_flags_field: .asciz ",\"flags\":"
.Lwc_layout_field: .asciz ",\"layout\":"
.Lwc_attached_key: .asciz "attached"
.Lwc_display_key: .asciz "view_display"
.Lwc_tab: .asciz "tab"
.Lwc_right: .asciz "right"
.Lwc_down: .asciz "down"
.section .bss
.Lwc_layout_input: .skip WM_REQUEST_CAPACITY+1
.Lwc_created_uri: .skip 256
.section .note.GNU-stack,"",@progbits
