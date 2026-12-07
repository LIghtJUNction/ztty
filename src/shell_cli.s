# Shell integration is emitted byte-for-byte from the reviewed shell scripts.
# It is never sourced by the terminal process or installed into startup files.
.section .text
.global shell_cli
shell_cli:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%r12
    mov %rsi,%rbx
    cmp $2,%r12
    jb 8f
    mov 8(%rbx),%rdi
    lea sc_command(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 8f
    cmp $3,%r12
    jne 7f
.macro sc_option label,data,end
    mov 16(%rbx),%rdi
    lea \label(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz 1f
    lea \data(%rip),%rsi
    mov $\end-\data,%edx
    jmp 6f
1:
.endm
    sc_option sc_bash,sc_bash_data,sc_bash_end
    sc_option sc_zsh,sc_zsh_data,sc_zsh_end
    sc_option sc_fish,sc_fish_data,sc_fish_end
    sc_option sc_nu,sc_nu_data,sc_nu_end
    sc_option sc_nushell,sc_nu_data,sc_nu_end
    jmp 7f
6:  mov $1,%edi
    call write_all
    test %eax,%eax
    sets %al
    movzbl %al,%eax
    jmp 9f
7:  mov $2,%edi
    lea sc_usage(%rip),%rsi
    mov $sc_usage_end-sc_usage,%edx
    call write_all
    mov $2,%eax
    jmp 9f
8:  mov $-1,%eax
9:  add $8,%rsp
    pop %r12
    pop %rbx
    ret
.section .rodata
sc_command: .asciz "shell-integration"
sc_bash: .asciz "bash"
sc_zsh: .asciz "zsh"
sc_fish: .asciz "fish"
sc_nu: .asciz "nu"
sc_nushell: .asciz "nushell"
sc_usage: .ascii "usage: ztty shell-integration bash|zsh|fish|nu\n"
sc_usage_end:
.pushsection .rodata.cold.shell_scripts,"a",@progbits
sc_bash_data: .incbin "shell/ztty.bash"
sc_bash_end:
sc_zsh_data: .incbin "shell/ztty.zsh"
sc_zsh_end:
sc_fish_data: .incbin "shell/ztty.fish"
sc_fish_end:
sc_nu_data: .incbin "shell/ztty.nu"
sc_nu_end:
.popsection
.section .note.GNU-stack,"",@progbits
