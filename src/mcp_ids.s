.include "mcp_json.inc"
.include "mcp.inc"
.section .text
.globl mcp_id_prepare,mcp_id_null,mcp_id_wire,mcp_id_wire_length
.globl mcp_id_key,mcp_id_key_length

mcp_id_null:
    movl $0x6c6c756e,mcp_id_wire(%rip)
    movl $4,mcp_id_wire_length(%rip)
    movl $0,mcp_id_key_length(%rip)
    ret

# Preserve the response token, and separately canonicalize its exact identity.
# Decimal exponents are added as strings; no float or bounded integer rounding.
mcp_id_prepare:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    test %rdi,%rdi
    jz .Lid_invalid
    cmpl $J_STRING,J_TYPE(%rdi)
    je .Lid_string
    cmpl $J_NUMBER,J_TYPE(%rdi)
    jne .Lid_invalid
    mov J_DATA(%rbx),%r12
    mov J_LENGTH(%rbx),%r13d
    cmp $MCP_ID_LIMIT-32,%r13d
    ja .Lid_invalid
    lea mcp_id_wire(%rip),%rdi
    mov %r12,%rsi
    mov %r13d,%ecx
    rep movsb
    mov %r13d,mcp_id_wire_length(%rip)
    add %r12,%r13
    movl $0,.Lid_negative(%rip)
    cmpb $45,(%r12)
    jne 1f
    movl $1,.Lid_negative(%rip)
    inc %r12
1:  lea .Lid_digits(%rip),%rbx
    xor %r14d,%r14d
    xor %r15d,%r15d
    xor %r8d,%r8d
2:  cmp %r13,%r12
    jae 4f
    movzbl (%r12),%eax
    inc %r12
    cmp $46,%eax
    jne 21f
    mov $1,%r8d
    jmp 2b
21: cmp $101,%eax
    je 4f
    cmp $69,%eax
    je 4f
    mov %al,(%rbx,%r14)
    inc %r14
    add %r8,%r15
    jmp 2b
4:  mov %r12,.Lid_exp_start(%rip)
    mov %r13,.Lid_exp_end(%rip)
    xor %r12d,%r12d
5:  cmp %r14,%r12
    jae .Lid_zero
    cmpb $48,(%rbx,%r12)
    jne 6f
    inc %r12
    jmp 5b
6:  lea -1(%r14),%r13
7:  cmpb $48,(%rbx,%r13)
    jne 8f
    dec %r13
    jmp 7b
8:  sub %r13,%r14
    dec %r14
    sub %r15,%r14
    mov %r14,.Lid_shift(%rip)
    lea mcp_id_key(%rip),%rdi
    movb $78,(%rdi)
    inc %rdi
    cmpl $0,.Lid_negative(%rip)
    je 9f
    movb $45,(%rdi)
    inc %rdi
9:  lea (%rbx,%r12),%rsi
    mov %r13,%rcx
    sub %r12,%rcx
    inc %rcx
    rep movsb
    movb $101,(%rdi)
    inc %rdi
    mov %rdi,.Lid_exp_destination(%rip)
    mov .Lid_exp_start(%rip),%r12
    mov .Lid_exp_end(%rip),%r13
    xor %r15d,%r15d
    cmp %r13,%r12
    jae .Lid_exp_zero
    cmpb $43,(%r12)
    je 10f
    cmpb $45,(%r12)
    jne 11f
    mov $1,%r15d
10: inc %r12
11: lea 1(%r12),%rax
    cmp %r13,%rax
    jae 12f
    cmpb $48,(%r12)
    jne 12f
    inc %r12
    jmp 11b
12: mov %r13,%r14
    sub %r12,%r14
    lea .Lid_exponent(%rip),%rbx
    xor %ecx,%ecx
13: dec %r13
    movzbl (%r13),%eax
    sub $48,%eax
    mov %al,(%rbx,%rcx)
    inc %rcx
    cmp %r12,%r13
    ja 13b
    test %r15d,%r15d
    jz .Lid_exp_adjust
    cmp $7,%r14
    ja .Lid_invalid
    xor %eax,%eax
    mov %r14,%rcx
14: dec %rcx
    imul $10,%rax,%rax
    movzbl (%rbx,%rcx),%edx
    add %rdx,%rax
    test %rcx,%rcx
    jnz 14b
    mov .Lid_shift(%rip),%rdx
    sub %rax,%rdx
    js .Lid_invalid
    mov %rdx,%rax
    xor %r14d,%r14d
    mov $10,%r8d
15: xor %edx,%edx
    div %r8
    mov %dl,(%rbx,%r14)
    inc %r14
    test %rax,%rax
    jnz 15b
    jmp .Lid_exp_finish
.Lid_exp_zero:
    lea .Lid_exponent(%rip),%rbx
    movb $0,(%rbx)
    mov $1,%r14d
.Lid_exp_adjust:
    mov .Lid_shift(%rip),%r15
    test %r15,%r15
    js .Lid_subtract
    xor %r12d,%r12d
    mov $10,%r8d
1:  test %r15,%r15
    jz .Lid_exp_finish
    xor %eax,%eax
    cmp %r14,%r12
    jb 2f
    inc %r14
    movb $0,(%rbx,%r12)
2:  movzbl (%rbx,%r12),%eax
    add %r15,%rax
    xor %edx,%edx
    div %r8
    mov %dl,(%rbx,%r12)
    mov %rax,%r15
    inc %r12
    jmp 1b
.Lid_subtract:
    neg %r15
    xor %r12d,%r12d
    mov $10,%r8d
1:  test %r15,%r15
    jz .Lid_trim_exp
    cmp %r14,%r12
    jae .Lid_invalid
    mov %r15,%rax
    xor %edx,%edx
    div %r8
    mov %rax,%r15
    movzbl (%rbx,%r12),%eax
    sub %edx,%eax
    jns 2f
    add $10,%eax
    inc %r15
2:  mov %al,(%rbx,%r12)
    inc %r12
    jmp 1b
.Lid_trim_exp:
    cmp $1,%r14
    jbe .Lid_exp_finish
    cmpb $0,-1(%rbx,%r14)
    jne .Lid_exp_finish
    dec %r14
    jmp .Lid_trim_exp
.Lid_exp_finish:
    mov .Lid_exp_destination(%rip),%rdi
1:  dec %r14
    movzbl (%rbx,%r14),%eax
    add $48,%eax
    mov %al,(%rdi)
    inc %rdi
    test %r14,%r14
    jnz 1b
    lea mcp_id_key(%rip),%rax
    sub %rax,%rdi
    mov %edi,mcp_id_key_length(%rip)
    mov $1,%eax
    jmp .Lid_return
.Lid_zero:
    movw $0x304e,mcp_id_key(%rip)
    movl $2,mcp_id_key_length(%rip)
    mov $1,%eax
    jmp .Lid_return
.Lid_string:
    mov J_LENGTH(%rbx),%r12d
    cmp $MCP_ID_LIMIT-32,%r12d
    ja .Lid_invalid
    movb $83,mcp_id_key(%rip)
    lea mcp_id_key+1(%rip),%rdi
    mov J_DATA(%rbx),%rsi
    mov %r12d,%ecx
    rep movsb
    lea 1(%r12),%eax
    mov %eax,mcp_id_key_length(%rip)
    call json_begin
    mov %rbx,%rdi
    call json_emit
    mov json_output_length(%rip),%rcx
    cmp $MCP_ID_LIMIT,%rcx
    ja .Lid_invalid
    mov %ecx,mcp_id_wire_length(%rip)
    lea json_output(%rip),%rsi
    lea mcp_id_wire(%rip),%rdi
    rep movsb
    mov $1,%eax
    jmp .Lid_return
.Lid_invalid:
    xor %eax,%eax
.Lid_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .bss
.balign 16
mcp_id_wire_length: .skip 4
mcp_id_key_length: .skip 4
.Lid_negative: .skip 4
.balign 8
.Lid_shift: .skip 8
.Lid_exp_start: .skip 8
.Lid_exp_end: .skip 8
.Lid_exp_destination: .skip 8
mcp_id_wire: .skip MCP_ID_LIMIT+64
mcp_id_key: .skip MCP_ID_LIMIT+64
.Lid_digits: .skip MCP_ID_LIMIT+64
.Lid_exponent: .skip MCP_ID_LIMIT+64
.section .note.GNU-stack,"",@progbits
