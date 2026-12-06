# Render model cells into a bounded VT row. This is a projection, so child
# device queries and OSC side effects are never replayed into a viewer's TTY.
.include "terminal.inc"
.section .text
.global session_vt_row
# rdi=first cell or0, esi=actual columns, edx=view columns, rcx=output,
# r8=capacity -> byte length or negative errno. UTF8 clusters are indivisible.
session_vt_row:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %rcx,svt_start(%rip)
    mov %rcx,svt_at(%rip)
    add %r8,%rcx
    jc .Lvt_bad
    mov %rcx,svt_end(%rip)
    movl $0,svt_error(%rip)
    movl $0,svt_style_valid(%rip)
    movq $0,svt_previous_link(%rip)
    cmp $512,%r12d
    ja .Lvt_bad
    cmp $512,%r13d
    ja .Lvt_bad
    test %r13d,%r13d
    jz .Lvt_bad
    xor %r14d,%r14d
.Lvt_cell:
    lea svt_blank(%rip),%r15
    test %rbx,%rbx
    jz 1f
    cmp %r12d,%r14d
    jae 1f
    imul $TERM_CELL_SIZE,%r14,%rax
    lea (%rbx,%rax),%r15
1:  cmpb $0,TERM_CELL_WIDTH(%r15)
    je .Lvt_next
    movzwl TERM_CELL_ATTR(%r15),%eax
    and $511,%eax
    mov %eax,svt_current_flags(%rip)
    cmpl $0,svt_style_valid(%rip)
    je .Lvt_style
    cmp svt_flags(%rip),%eax
    jne .Lvt_style
    mov TERM_CELL_FG(%r15),%eax
    cmp svt_fg(%rip),%eax
    jne .Lvt_style
    mov TERM_CELL_BG(%r15),%eax
    cmp svt_bg(%rip),%eax
    je .Lvt_link
.Lvt_style:
    movl $1,svt_style_valid(%rip)
    mov svt_current_flags(%rip),%eax
    mov %eax,svt_flags(%rip)
    lea svt_sgr_begin(%rip),%rdi
    call svt_string
    movl $0,(%rsp)
2:  mov (%rsp),%eax
    lea svt_styles(%rip),%rdx
    movzwl (%rdx,%rax,4),%ecx
    test svt_flags(%rip),%ecx
    jz 3f
    movzbl 2(%rdx,%rax,4),%eax
    mov %eax,4(%rsp)
    mov $';',%edi
    call svt_byte
    mov 4(%rsp),%edi
    call svt_byte
3:  incl (%rsp)
    cmpl $9,(%rsp)
    jb 2b
    lea svt_foreground(%rip),%rdi
    call svt_string
    mov TERM_CELL_FG(%r15),%edi
    mov %edi,svt_fg(%rip)
    call svt_rgb
    lea svt_background(%rip),%rdi
    call svt_string
    mov TERM_CELL_BG(%r15),%edi
    mov %edi,svt_bg(%rip)
    call svt_rgb
    mov $'m',%edi
    call svt_byte
.Lvt_link:
    movl $0,svt_clipped(%rip)
    cmpb $2,TERM_CELL_WIDTH(%r15)
    jne 4f
    lea 1(%r14),%eax
    cmp %r13d,%eax
    jb 4f
    movl $1,svt_clipped(%rip)
    xor %eax,%eax
    jmp 5f
4:  mov %r15,%rdi
    call term_cell_link
    mov %rax,%rdi
    call svt_safe_link
5:  mov %rax,svt_current_link(%rip)
    cmp svt_previous_link(%rip),%rax
    je .Lvt_text
    lea svt_link_begin(%rip),%rdi
    call svt_string
    mov svt_current_link(%rip),%rdi
    test %rdi,%rdi
    jz 6f
    call svt_string
6:  lea svt_st(%rip),%rdi
    call svt_string
    mov svt_current_link(%rip),%rax
    mov %rax,svt_previous_link(%rip)
.Lvt_text:
    cmpl $0,svt_clipped(%rip)
    jne .Lvt_space
    mov %r15,%rdi
    lea svt_cluster(%rip),%rsi
    mov $264,%edx
    call term_cell_utf8
    test %rax,%rax
    js .Lvt_bad
    mov %rax,%rsi
    lea svt_cluster(%rip),%rdi
    call svt_text
    jmp .Lvt_next
.Lvt_space:
    mov $' ',%edi
    call svt_byte
.Lvt_next:
    cmpl $0,svt_error(%rip)
    jne .Lvt_bad
    inc %r14d
    cmp %r13d,%r14d
    jb .Lvt_cell
    cmpq $0,svt_previous_link(%rip)
    je 7f
    lea svt_link_close(%rip),%rdi
    call svt_string
7:  lea svt_reset(%rip),%rdi
    call svt_string
    cmpl $0,svt_error(%rip)
    jne .Lvt_bad
    mov svt_at(%rip),%rax
    sub svt_start(%rip),%rax
    jmp .Lvt_return
.Lvt_bad:
    mov $-75,%rax
.Lvt_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

svt_byte:
    mov svt_at(%rip),%rax
    cmp svt_end(%rip),%rax
    jae 1f
    mov %dil,(%rax)
    incq svt_at(%rip)
    ret
1:  movl $1,svt_error(%rip)
    ret
svt_string:
    push %rbx
    mov %rdi,%rbx
1:  movzbl (%rbx),%edi
    test %edi,%edi
    jz 2f
    call svt_byte
    inc %rbx
    jmp 1b
2:  pop %rbx
    ret
svt_number:
    sub $24,%rsp
    lea 24(%rsp),%r8
    mov %edi,%eax
    mov $10,%ecx
1:  xor %edx,%edx
    div %ecx
    add $'0',%dl
    dec %r8
    mov %dl,(%r8)
    test %eax,%eax
    jnz 1b
2:  lea 24(%rsp),%rax
    cmp %rax,%r8
    jae 3f
    movzbl (%r8),%edi
    call svt_byte
    inc %r8
    jmp 2b
3:  add $24,%rsp
    ret
svt_rgb:
    push %rbx
    mov %edi,%ebx
    shr $16,%edi
    and $255,%edi
    call svt_number
    mov $';',%edi
    call svt_byte
    mov %ebx,%edi
    shr $8,%edi
    and $255,%edi
    call svt_number
    mov $';',%edi
    call svt_byte
    mov %ebx,%edi
    and $255,%edi
    call svt_number
    pop %rbx
    ret

# Valid URI or NULL. An outer OSC string must not contain a nested control.
svt_safe_link:
    xor %eax,%eax
    test %rdi,%rdi
    jz 5f
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%edx
    test %edx,%edx
    jz 4f
    cmp $4096,%ecx
    jae 5f
    cmp $32,%edx
    jb 5f
    cmp $127,%edx
    je 5f
    cmp $0xc2,%edx
    jne 3f
    movzbl 1(%rdi,%rcx),%edx
    sub $0x80,%edx
    cmp $31,%edx
    jbe 5f
3:  inc %ecx
    jmp 1b
4:  mov %rdi,%rax
5:  ret

# Core strings are UTF8, but restored/control scalars are guarded again here.
svt_text:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    jz 5f
    movzbl (%rbx),%edi
    cmp $32,%edi
    jb 3f
    cmp $127,%edi
    je 3f
    cmp $0xc2,%edi
    jne 4f
    cmp $2,%r12
    jb 4f
    movzbl 1(%rbx),%eax
    sub $0x80,%eax
    cmp $31,%eax
    ja 4f
    inc %rbx
    dec %r12
3:  mov $' ',%edi
4:  call svt_byte
    inc %rbx
    dec %r12
    jmp 1b
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

.section .rodata
svt_blank:
    .long 32,0,0,TERM_DEFAULT_FG,TERM_DEFAULT_BG
    .word 0
    .byte 1,0
svt_sgr_begin: .asciz "\033[0"
svt_foreground: .asciz ";38;2;"
svt_background: .asciz ";48;2;"
svt_link_begin: .asciz "\033]8;;"
svt_link_close: .asciz "\033]8;;\033\\"
svt_st: .asciz "\033\\"
svt_reset: .asciz "\033[0m"
svt_styles:
    .word 1; .byte '1',0
    .word 2; .byte '2',0
    .word 4; .byte '3',0
    .word 8; .byte '4',0
    .word 16; .byte '5',0
    .word 256; .byte '6',0
    .word 32; .byte '7',0
    .word 64; .byte '8',0
    .word 128; .byte '9',0
.section .bss
.balign 8
svt_start: .skip 8
svt_at: .skip 8
svt_end: .skip 8
svt_previous_link: .skip 8
svt_current_link: .skip 8
svt_style_valid: .skip 4
svt_flags: .skip 4
svt_fg: .skip 4
svt_bg: .skip 4
svt_current_flags: .skip 4
svt_clipped: .skip 4
svt_error: .skip 4
svt_cluster: .skip 272
.section .note.GNU-stack,"",@progbits
