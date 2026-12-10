.include "session.inc"
.include "mcp-wire/json.inc"
.section .text
.globl session_create_request
.globl session_worker_finish
.macro creq label
    mov session_request_root(%rip),%rdi
    lea \label(%rip),%rsi
    call mcp_json_get
.endm
session_create_request:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    call session_theme_parse
    test %eax,%eax
    js .Lsc_invalid
    movl $0,.Lsc_ui_host(%rip)
    creq .Lsc_ui_key
    test %rax,%rax
    jz 90f
    mov %rax,%rdi
    call mcp_json_bool
    test %edx,%edx
    jz .Lsc_invalid
    mov %eax,.Lsc_ui_host(%rip)
90:
    movq $0,.Lsc_name(%rip)
    movq $0,.Lsc_cwd(%rip)
    movl $120,.Lsc_cols(%rip)
    movl $32,.Lsc_rows(%rip)
    movl $2000,.Lsc_history(%rip)
    creq .Lsc_key_name
    test %rax,%rax
    je 1f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsc_invalid
    mov J_DATA(%rax),%rdi
    mov %rdi,.Lsc_name(%rip)
    mov J_LENGTH(%rax),%esi
    mov $64,%edx
    call session_valid_actor
    test %eax,%eax
    jz .Lsc_invalid
1:  creq .Lsc_key_cols
    test %rax,%rax
    je 2f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsc_invalid
    cmp $2,%rax
    jb .Lsc_invalid
    cmp $512,%rax
    ja .Lsc_invalid
    mov %eax,.Lsc_cols(%rip)
2:  creq .Lsc_key_rows
    test %rax,%rax
    je 3f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsc_invalid
    cmp $2,%rax
    jb .Lsc_invalid
    cmp $256,%rax
    ja .Lsc_invalid
    mov %eax,.Lsc_rows(%rip)
3:  creq .Lsc_key_history
    test %rax,%rax
    je 31f
    mov %rax,%rdi
    call mcp_json_uint
    test %edx,%edx
    jz .Lsc_invalid
    cmp $100000,%rax
    ja .Lsc_invalid
    mov %eax,.Lsc_history(%rip)
31: creq .Lsc_key_cwd
    test %rax,%rax
    je 4f
    cmpl $J_STRING,J_TYPE(%rax)
    jne .Lsc_invalid
    mov J_LENGTH(%rax),%r12d
    cmp $4095,%r12d
    ja .Lsc_invalid
    mov J_DATA(%rax),%rdi
    mov %rdi,.Lsc_cwd(%rip)
    call str_len
    cmp %r12,%rax
    jne .Lsc_invalid
4:  creq .Lsc_key_command
    movl $0,.Lsc_default(%rip)
    test %rax,%rax
    je .Lsc_default_command
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lsc_invalid
    cmpl $1,J_LENGTH(%rax)
    jb .Lsc_invalid
    cmpl $256,J_LENGTH(%rax)
    ja .Lsc_invalid
    mov J_CHILD(%rax),%rbx
    lea .Lsc_argv(%rip),%r13
5:  test %rbx,%rbx
    jz 6f
    cmpl $J_STRING,J_TYPE(%rbx)
    jne .Lsc_invalid
    mov J_DATA(%rbx),%rdi
    call str_len
    cmp J_LENGTH(%rbx),%eax
    jne .Lsc_invalid
    mov J_DATA(%rbx),%rax
    mov %rax,(%r13)
    add $8,%r13
    mov J_NEXT(%rbx),%rbx
    jmp 5b
6:  movq $0,(%r13)
    mov .Lsc_argv(%rip),%rax
    cmpb $0,(%rax)
    je .Lsc_invalid
    jmp .Lsc_environment
.Lsc_default_command:
    movl $1,.Lsc_default(%rip)
.Lsc_environment:
    creq .Lsc_key_env
    test %rax,%rax
    je .Lsc_allocate
    cmpl $J_ARRAY,J_TYPE(%rax)
    jne .Lsc_invalid
    cmpl $1020,J_LENGTH(%rax)
    ja .Lsc_invalid
    mov J_CHILD(%rax),%rbx
    lea .Lsc_env(%rip),%r13
1:  test %rbx,%rbx
    jz 3f
    cmpl $J_STRING,J_TYPE(%rbx)
    jne .Lsc_invalid
    mov J_DATA(%rbx),%rdi
    call str_len
    cmp J_LENGTH(%rbx),%eax
    jne .Lsc_invalid
    mov J_DATA(%rbx),%rax
    mov %rax,(%r13)
    add $8,%r13
    mov J_NEXT(%rbx),%rbx
    jmp 1b
3:  movq $0,(%r13)
    lea .Lsc_env(%rip),%rax
    mov %rax,process_env(%rip)
.Lsc_allocate:
    cmpl $0,.Lsc_default(%rip)
    je 90f
    lea .Lsc_shell_env(%rip),%rdi
    call env_get
    test %rax,%rax
    je 91f
    cmpb $47,(%rax)
    je 92f
91: lea .Lsc_shell(%rip),%rax
92: mov %rax,.Lsc_argv(%rip)
    movq $0,.Lsc_argv+8(%rip)
90:
    mov session_registry(%rip),%r15
    lea R_LOCK(%r15),%rdi
    call session_lock
    movslq %eax,%rax # The create API returns a pointer or a signed 64-bit error.
    test %eax,%eax
    js .Lsc_return
    lea REGISTRY_HEADER(%r15),%rbx
    mov $SESSION_MAX,%r12d
    xor %r14d,%r14d
1:  cmpl $0,S_USED(%rbx)
    jne 2f
    test %r14,%r14
    cmovz %rbx,%r14
    jmp 4f
2:  cmpl $2,S_USED(%rbx)
    ja 4f
    cmpq $0,.Lsc_name(%rip)
    je 4f
    lea S_ORIGIN(%rbx),%rdi
    mov session_origin(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 4f
    lea S_NAME(%rbx),%rdi
    mov .Lsc_name(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lsc_unlock_invalid
4:  add $SESSION_SIZE,%rbx
    dec %r12d
    jne 1b
    test %r14,%r14
    jz .Lsc_unlock_invalid
    mov %r14,%rbx
    mov %rbx,%rdi
    xor %eax,%eax
    # Payload producers publish lengths; only the control prefix needs reset.
    mov $S_SCREEN/8,%ecx
    rep stosq
    movl $1,S_USED(%rbx)
    movl $-1,S_FRAME_FD(%rbx)
    movl $-1,S_CHECKPOINT_FD(%rbx)
    movl $-1,S_EXIT(%rbx)
    movl $-1,S_COMPLETION_FD(%rbx)
    mov R_NEXT_ID(%r15),%rax
    incq R_NEXT_ID(%r15)
    mov %rax,S_ID(%rbx)
    cmpq $0,.Lsc_name(%rip)
    jne 5f
    movabs $0x2d6e6f6973736573,%rax
    mov %rax,S_NAME(%rbx)
    mov S_ID(%rbx),%rax
    mov %rax,%rdi
    lea S_NAME+8(%rbx),%rsi
    call session_decimal
    jmp 6f
5:  lea S_NAME(%rbx),%rdi
    mov .Lsc_name(%rip),%rsi
    mov $65,%edx
    call session_copy_z
6:  lea S_OWNER(%rbx),%rdi
    mov session_actor(%rip),%rsi
    mov $129,%edx
    call session_copy_z
    lea S_ORIGIN(%rbx),%rdi
    mov session_origin(%rip),%rsi
    mov $129,%edx
    call session_copy_z
    lea S_ORIGIN(%rbx),%rdi
    lea .Lsc_local(%rip),%rsi
    call str_eq
    xor $1,%eax
    mov %eax,S_PERSISTENT(%rbx)
    lea S_URI(%rbx),%rdi
    lea .Lsc_uri_prefix(%rip),%rsi
    mov $7,%ecx
    rep movsb
    mov session_origin(%rip),%rsi
7:  mov (%rsi),%al
    test %al,%al
    jz 8f
    mov %al,(%rdi)
    inc %rdi
    inc %rsi
    jmp 7b
8:  movb $47,(%rdi)
    inc %rdi
    lea S_NAME(%rbx),%rsi
    mov $65,%edx
    call session_copy_z
    mov .Lsc_cols(%rip),%eax
    mov %eax,S_COLS(%rbx)
    mov .Lsc_rows(%rip),%eax
    mov %eax,S_ROWS(%rbx)
    mov $228,%eax
    xor %edi,%edi
    lea .Lsc_time(%rip),%rsi
    syscall
    mov .Lsc_time(%rip),%rdi
    imul $1000,%rdi,%rdi
    mov .Lsc_time+8(%rip),%rax
    xor %edx,%edx
    mov $1000000,%ecx
    div %rcx
    add %rdi,%rax
    mov %rax,S_CREATED(%rbx)
    mov %rbx,%rdi
    mov session_request_root(%rip),%rsi
    call session_ssh_store
    test %eax,%eax
    js .Lsc_fork_error
    mov %rbx,%rdi
    mov process_env(%rip),%rsi
    call session_environment_store
    test %eax,%eax
    js .Lsc_fork_error
    mov $57,%eax
    syscall
    test %rax,%rax
    js .Lsc_fork_error
    jz .Lsc_worker
    mov %eax,S_WORKER(%rbx)
    lea R_LOCK(%r15),%rdi
    call session_unlock
    call monotonic_ms
    lea 5000(%rax),%r12
1:  cmpl $2,S_USED(%rbx)
    je .Lsc_success
    cmpl $1,S_USED(%rbx)
    jne .Lsc_boot_error
    lea S_CHANGE(%rbx),%rdi
    mov S_CHANGE(%rbx),%edx
    xor %esi,%esi
    lea .Lsc_wait(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    mov $202,%eax
    syscall
    call monotonic_ms
    cmp %r12,%rax
    jb 1b
.Lsc_boot_error:
    cmpl $4,S_USED(%rbx)
    jne 1f
    lea R_LOCK(%r15),%rdi
    call session_lock
    test %eax,%eax
    js 2f
    movl $0,S_USED(%rbx)
    lea R_LOCK(%r15),%rdi
    call session_unlock
    jmp 2f
1:
    mov S_WORKER(%rbx),%edi
    test %edi,%edi
    jle 2f
    mov $15,%esi
    mov $62,%eax
    syscall
2:  mov $-5,%rax
    jmp .Lsc_return
.Lsc_success:
    mov %rbx,%rax
    jmp .Lsc_return
.Lsc_fork_error:
    movl $0,S_USED(%rbx)
.Lsc_unlock_invalid:
    lea R_LOCK(%r15),%rdi
    call session_unlock
.Lsc_invalid:
    mov $-22,%rax
.Lsc_return:
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

.Lsc_worker:
    # Release the inherited request socket, but retain the shared registry fd.
    mov $3,%eax
    mov session_client_fd(%rip),%edi
    syscall
    mov $112,%eax
    syscall
    mov %rbx,session_worker_slot(%rip)
    mov $39,%eax
    syscall
    mov %eax,S_WORKER(%rbx)
    mov .Lsc_cwd(%rip),%rdi
    test %rdi,%rdi
    je 1f
    mov $80,%eax
    syscall
    test %rax,%rax
    js .Lsc_worker_failed
1:  mov $79,%eax
    lea S_CWD(%rbx),%rdi
    mov $4096,%esi
    syscall
    mov .Lsc_cols(%rip),%edi
    mov .Lsc_rows(%rip),%esi
    call term_init
    test %rax,%rax
    js .Lsc_worker_failed
    mov .Lsc_ui_host(%rip),%edi
    call term_ui_set_host
    call session_theme_initial
    call term_defer_initial_alternate
    mov .Lsc_history(%rip),%edi
    call term_history_rows
    test %rax,%rax
    js .Lsc_worker_failed
    # JSON parsing later reuses its string arena (including ZUI from the PTY).
    # Reload must keep the launch environment owned by this worker identity.
    mov %rbx,%rdi
    lea .Lsc_env(%rip),%rsi
    call session_environment_bind
    test %eax,%eax
    js .Lsc_worker_failed
    lea .Lsc_env(%rip),%rax
    mov %rax,process_env(%rip)
    lea .Lsc_argv(%rip),%rax
    mov %rax,child_argv(%rip)
    movl $2,run_mode(%rip)
    movl $1,geometry_explicit(%rip)
    call pty_run
session_worker_finish:
    movl $0,S_RUNNING(%rbx)
    call session_completion_publish
    cmpl $1,S_USED(%rbx)
    je .Lsc_worker_failed
    lea S_LOCK(%rbx),%rdi
    call session_lock
    test %eax,%eax
    js .Lsc_worker_failed
    mov session_registry(%rip),%rdi
    add $R_LOCK,%rdi
    call session_lock
    test %eax,%eax
    js .Lsc_worker_failed
    # Both locks exclude payload readers and slot reuse. Keep the metadata and
    # SSH profile available to lockless list/observer paths after retirement.
    lea S_SCREEN(%rbx),%rdi
    mov $(S_SSH-S_SCREEN),%esi
    mov $9,%edx                         # MADV_REMOVE: release shared memfd pages.
    mov $28,%eax
    syscall
    movl $0,S_USED(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    lea S_LOCK(%rbx),%rdi
    call session_unlock
    mov session_registry(%rip),%rdi
    add $R_LOCK,%rdi
    call session_unlock
    xor %edi,%edi
    mov $231,%eax
    syscall
.Lsc_worker_failed:
    movl $4,S_USED(%rbx)
    lock incl S_CHANGE(%rbx)
    lea S_CHANGE(%rbx),%rdi
    call session_wake
    mov $1,%edi
    mov $231,%eax
    syscall
.section .rodata
.Lsc_ui_key: .asciz "_ui_host"
.Lsc_key_name: .asciz "name"
.Lsc_local: .asciz "local"
.Lsc_key_cols: .asciz "cols"
.Lsc_key_rows: .asciz "rows"
.Lsc_key_history: .asciz "history"
.Lsc_key_cwd: .asciz "cwd"
.Lsc_key_command: .asciz "command"
.Lsc_key_env: .asciz "_env"
.Lsc_shell_env: .asciz "SHELL"
.Lsc_shell: .asciz "/bin/sh"
.Lsc_uri_prefix: .ascii "ztty://"
.Lsc_wait: .quad 0,100000000
.section .bss
.Lsc_ui_host: .skip 4
.balign 16
.Lsc_name: .skip 8
.Lsc_cwd: .skip 8
.Lsc_cols: .skip 4
.Lsc_rows: .skip 4
.Lsc_history: .skip 4
.Lsc_time: .skip 16
.Lsc_argv: .skip 257*8
.Lsc_env: .skip 1021*8
    .skip 4 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 4
.Lhot_extra_create_default_begin:
.Lsc_default: .skip 4
.Lhot_extra_create_default_end:
.if .Lhot_extra_create_default_end-.Lhot_extra_create_default_begin != 4
.error "hot create_default span changed"
.endif
