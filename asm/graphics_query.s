# Echo only options consumed by the requested Kitty action. Feature queries
# are observational and never cancel an in-progress image transfer.
.include "graphics.inc"
.section .text
.global gfx_feature_query
gfx_feature_query:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    cmpl $0,gfx_cmd+GC_q(%rip)
    jne .Lgq_return
    mov gfx_cmd+GC_i(%rip),%edi
    test %edi,%edi
    jz .Lgq_return
    lea gq_buffer(%rip),%rbx
    movl $0x69475f1b,(%rbx)
    movb $'=',4(%rbx)
    lea 5(%rbx),%rsi
    call gfx_decimal
    mov %rax,%r12
    mov gfx_cmd+GC_e(%rip),%r13d
    lea gq_actions(%rip),%rdx
1:  movzbl (%rdx),%eax
    test %eax,%eax
    jz .Lgq_finish
    inc %rdx
    cmp %r13d,%eax
    jne 1b
    movw $0x652c,(%r12)
    movb $'=',2(%r12)
    mov %r13b,3(%r12)
    add $4,%r12
    mov $'A',%r14d
.Lgq_field:
    lea gfx_seen(%rip),%rax
    cmpb $0,(%rax,%r14)
    je .Lgq_next
    lea gfx_cmd(%rip),%rax
    mov (%rax,%r14,4),%r15d
    mov %r14d,%edi
    mov %r15d,%esi
    mov %r13d,%edx
    call gq_supported
    test %eax,%eax
    jz .Lgq_next
    movb $',',(%r12)
    mov %r14b,1(%r12)
    movb $'=',2(%r12)
    add $3,%r12
    cmp $'t',%r14d
    je .Lgq_character
    cmp $'o',%r14d
    je .Lgq_character
    cmp $'d',%r14d
    je .Lgq_character
    cmp $'z',%r14d
    je 2f
    cmp $'H',%r14d
    je 2f
    cmp $'V',%r14d
    jne 3f
2:  test %r15d,%r15d
    jns 3f
    movb $'-',(%r12)
    inc %r12
    neg %r15d
3:  mov %r15d,%edi
    mov %r12,%rsi
    call gfx_decimal
    mov %rax,%r12
    jmp .Lgq_next
.Lgq_character:
    mov %r15b,(%r12)
    inc %r12
.Lgq_next:
    inc %r14d
    cmp $'z',%r14d
    jbe .Lgq_field
.Lgq_finish:
    movl $0x1b4b4f3b,(%r12)
    movb $'\\',4(%r12)
    lea 5(%r12),%rsi
    sub %rbx,%rsi
    mov %rbx,%rdi
    call term_reply
.Lgq_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

gq_supported:
    cmp $'t',%edx
    je .Lgq_transfer
    cmp $'T',%edx
    je .Lgq_transfer
    cmp $'q',%edx
    je .Lgq_transfer
    cmp $'f',%edx
    jne .Lgq_action
.Lgq_transfer:
    cmp $'f',%edi
    jne 1f
    cmp $24,%esi
    je .Lgq_yes
    cmp $100,%esi
    je .Lgq_yes
    jmp .Lgq_no
1:  cmp $'t',%edi
    jne 2f
    cmp $'f',%esi
    je .Lgq_yes
    cmp $'t',%esi
    je .Lgq_yes
    cmp $'s',%esi
    je .Lgq_yes
    jmp .Lgq_no
2:  cmp $'o',%edi
    jne 3f
    cmp $'z',%esi
    je .Lgq_yes
    jmp .Lgq_no
3:  cmp $'s',%edi
    je .Lgq_nonzero
    cmp $'v',%edi
    je .Lgq_nonzero
    cmp $'S',%edi
    je .Lgq_nonzero
    cmp $'O',%edi
    je .Lgq_nonzero
.Lgq_action:
    cmp $'T',%edx
    je .Lgq_place
    cmp $'p',%edx
    je .Lgq_place
    cmp $'f',%edx
    je .Lgq_frame
    cmp $'a',%edx
    je .Lgq_animation
    cmp $'c',%edx
    je .Lgq_compose
    cmp $'d',%edx
    je .Lgq_delete
    jmp .Lgq_no
.Lgq_place:
    cmp $'C',%edi
    je .Lgq_one
    cmp $'U',%edi
    je .Lgq_one
    lea gq_place_keys(%rip),%rdx
    jmp .Lgq_match
.Lgq_frame:
    cmp $'X',%edi
    je .Lgq_one
    lea gq_frame_keys(%rip),%rdx
    jmp .Lgq_match
.Lgq_animation:
    cmp $'s',%edi
    jne 1f
    cmp $1,%esi
    jb .Lgq_no
    cmp $3,%esi
    jbe .Lgq_yes
    jmp .Lgq_no
1:  lea gq_animation_keys(%rip),%rdx
    jmp .Lgq_match
.Lgq_compose:
    cmp $'C',%edi
    je .Lgq_one
    lea gq_compose_keys(%rip),%rdx
    jmp .Lgq_match
.Lgq_delete:
    cmp $'d',%edi
    jne 2f
    cmp $'a',%esi
    je .Lgq_no
    or $32,%esi
    lea gq_delete_selectors(%rip),%rdx
1:  movzbl (%rdx),%eax
    test %eax,%eax
    jz .Lgq_no
    inc %rdx
    cmp %esi,%eax
    jne 1b
    jmp .Lgq_yes
2:  lea gq_delete_keys(%rip),%rdx
.Lgq_match:
    movzbl (%rdx),%eax
    test %eax,%eax
    jz .Lgq_no
    inc %rdx
    cmp %edi,%eax
    jne .Lgq_match
.Lgq_nonzero:
    test %esi,%esi
    setne %al
    movzbl %al,%eax
    ret
.Lgq_one:
    cmp $1,%esi
    sete %al
    movzbl %al,%eax
    ret
.Lgq_no:
    xor %eax,%eax
    ret
.Lgq_yes:
    mov $1,%eax
    ret
.section .rodata
gq_actions: .asciz "tTqpdfac"
gq_place_keys: .asciz "pxywhXYcrPQzHV"
gq_frame_keys: .asciz "xycrYz"
gq_animation_keys: .asciz "vcrz"
gq_compose_keys: .asciz "crxywhXY"
gq_delete_keys: .asciz "pxyrz"
gq_delete_selectors: .asciz "aincpqrxyzf"
.section .bss
gq_buffer: .skip 1024
.section .note.GNU-stack,"",@progbits
