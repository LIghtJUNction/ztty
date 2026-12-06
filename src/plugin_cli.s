.section .text
.global plugin_cli
plugin_cli:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    cmp $2,%r12
    jb .Lpc_unhandled
    mov 8(%r13),%rdi
    lea pc_name(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lpc_unhandled
    cmp $3,%r12
    jne 1f
    mov 16(%r13),%rdi
    lea pc_help_opt(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lpc_help
    mov 16(%r13),%rdi
    lea pc_help_short(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lpc_help
1:  cmp $4,%r12
    jne .Lpc_usage
    mov 16(%r13),%rdi
    lea pc_check(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lpc_check
    mov 16(%r13),%rdi
    lea pc_run(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lpc_usage
    movl $1,pc_mode(%rip)
    xor %ebx,%ebx
.Lpc_read:
    lea pc_input(%rip),%rsi
    add %rbx,%rsi
    mov $1048577,%edx
    sub %rbx,%rdx
    xor %eax,%eax
    xor %edi,%edi
    syscall
    cmp $-4,%rax
    je .Lpc_read
    test %rax,%rax
    js .Lpc_read_error
    jz .Lpc_start
    add %rax,%rbx
    cmp $1048576,%rbx
    jbe .Lpc_read
    lea pc_too_large(%rip),%rax
    mov %rax,plugin_error(%rip)
    jmp .Lpc_error
.Lpc_check:
    movl $0,pc_mode(%rip)
    xor %ebx,%ebx
.Lpc_start:
    mov 24(%r13),%rdi
    mov pc_mode(%rip),%esi
    lea pc_input(%rip),%rdx
    mov %rbx,%rcx
    call plugin_job_start
    test %eax,%eax
    js .Lpc_error
.Lpc_progress:
    call plugin_job_step
    test %eax,%eax
    js .Lpc_error
    jnz .Lpc_success
    mov plugin_job_fd(%rip),%eax
    mov %eax,pc_poll(%rip)
    mov plugin_job_events(%rip),%eax
    mov %ax,pc_poll+4(%rip)
    movw $0,pc_poll+6(%rip)
    mov $7,%eax
    lea pc_poll(%rip),%rdi
    mov $1,%esi
    mov $10,%edx
    syscall
    jmp .Lpc_progress
.Lpc_success:
    mov $1,%edi
    mov plugin_result(%rip),%rsi
    mov plugin_result_length(%rip),%rdx
    call write_all
    test %eax,%eax
    setne %al
    movzbl %al,%eax
    jmp .Lpc_return
.Lpc_read_error:
    lea pc_read_error(%rip),%rax
    mov %rax,plugin_error(%rip)
.Lpc_error:
    lea pc_prefix(%rip),%rsi
    mov $6,%edx
    mov $2,%edi
    call write_all
    mov plugin_error(%rip),%rdi
    test %rdi,%rdi
    jnz 2f
    lea pc_generic_error(%rip),%rdi
2:  mov %rdi,%rbx
    call str_len
    mov %rax,%rdx
    mov %rbx,%rsi
    mov $2,%edi
    call write_all
    lea pc_lf(%rip),%rsi
    mov $1,%edx
    mov $2,%edi
    call write_all
    mov $1,%eax
    jmp .Lpc_return
.Lpc_usage:
    mov $2,%edi
    lea pc_help(%rip),%rsi
    mov $pc_help_end-pc_help,%edx
    call write_all
    mov $2,%eax
    jmp .Lpc_return
.Lpc_help:
    mov $1,%edi
    lea pc_help(%rip),%rsi
    mov $pc_help_end-pc_help,%edx
    call write_all
    xor %eax,%eax
    jmp .Lpc_return
.Lpc_unhandled:
    mov $-1,%eax
.Lpc_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .rodata
pc_name: .asciz "plugin"
pc_run: .asciz "run"
pc_check: .asciz "check"
pc_help_opt: .asciz "--help"
pc_help_short: .asciz "-h"
pc_prefix: .ascii "ztty: "
pc_lf: .byte 10
pc_too_large: .asciz "extension input exceeds 1 MiB"
pc_read_error: .asciz "cannot read extension input"
pc_generic_error: .asciz "extension failed"
pc_help: .ascii "Usage: ztty plugin check|run /absolute/library.so\ncheck validates the zplugin v1 interface and cooperative lifecycle.\nrun transforms UTF-8 stdin and writes stdout (1 MiB each, 2 seconds).\nNative plugins run as your user in a disposable worker process.\n"
pc_help_end:
.section .bss
.balign 8
pc_mode: .skip 4
pc_poll: .skip 8
pc_input: .skip 1048577
.section .note.GNU-stack,"",@progbits
