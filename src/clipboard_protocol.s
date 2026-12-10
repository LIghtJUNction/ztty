# OSC52 has a streaming decoder so its encoded representation is never retained.
# The host owns permission, attachment identity, queue capacity and asynchronous IO.
.equ CLIP_LIMIT,4194304
.equ CLIP_ENCODED,5592408
.section .text
.global clipboard_osc_begin,clipboard_osc_data,clipboard_osc_end
.global clipboard_response,clipboard_validate_utf8
.weak term_clipboard_request

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
clipboard_osc_begin:
    lea cp_state(%rip),%rdi
    mov $cp_state_end-cp_state,%ecx
    xor %eax,%eax
    rep stosb
    ret

# Complete OSC body, including "52;", in arbitrary fragments.
clipboard_osc_data:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
.Lcp_byte:
    test %r12,%r12
    jz .Lcp_data_end
    movzbl (%rbx),%r13d
    inc %rbx
    dec %r12
    cmpl $0,cp_drop(%rip)
    jne .Lcp_byte
    mov cp_prefix(%rip),%eax
    cmp $3,%eax
    jae .Lcp_selector
    lea cp_prefix_text(%rip),%rdx
    cmpb (%rdx,%rax),%r13b
    jne .Lcp_drop
    incl cp_prefix(%rip)
    jmp .Lcp_byte
.Lcp_selector:
    cmpl $0,cp_payload(%rip)
    jne .Lcp_encoded
    cmp $';',%r13d
    je .Lcp_payload_start
    incl cp_selector_bytes(%rip)
    cmpl $16,cp_selector_bytes(%rip)
    ja .Lcp_drop
    cmp $'c',%r13d
    je .Lcp_selector_valid
    cmp $'p',%r13d
    je .Lcp_selector_valid
    cmp $'q',%r13d
    je .Lcp_selector_valid
    cmp $'s',%r13d
    je .Lcp_selector_valid
    lea -'0'(%r13),%eax
    cmp $7,%eax
    ja .Lcp_drop
.Lcp_selector_valid:
    mov cp_count(%rip),%ecx
    lea cp_selectors(%rip),%rdx
    xor %eax,%eax
1:  cmp %ecx,%eax
    jae 2f
    cmpb (%rdx,%rax),%r13b
    je .Lcp_byte
    inc %eax
    jmp 1b
2:  mov %r13b,(%rdx,%rcx)
    incl cp_count(%rip)
    jmp .Lcp_byte
.Lcp_payload_start:
    movl $1,cp_payload(%rip)
    cmpl $0,cp_count(%rip)
    jne .Lcp_byte
    movw $0x3073,cp_selectors(%rip)
    movl $2,cp_count(%rip)
    jmp .Lcp_byte
.Lcp_encoded:
    mov cp_encoded_length(%rip),%eax
    test %eax,%eax
    jnz 3f
    mov %r13d,cp_first(%rip)
3:  inc %eax
    mov %eax,cp_encoded_length(%rip)
    cmp $CLIP_ENCODED,%eax
    ja .Lcp_drop
    mov cp_last(%rip),%edx
    mov %edx,cp_previous(%rip)
    mov %r13d,cp_last(%rip)
    cmpl $0,cp_invalid(%rip)
    jne .Lcp_byte
    cmpl $0,cp_finished(%rip)
    jne .Lcp_invalid
    mov cp_quartet_count(%rip),%eax
    lea cp_quartet(%rip),%rdx
    mov %r13b,(%rdx,%rax)
    inc %eax
    mov %eax,cp_quartet_count(%rip)
    cmp $4,%eax
    jne .Lcp_byte
    call cp_decode_quartet
    test %eax,%eax
    js .Lcp_invalid
    movl $0,cp_quartet_count(%rip)
    jmp .Lcp_byte
.Lcp_invalid:
    movl $1,cp_invalid(%rip)
    jmp .Lcp_byte
.Lcp_drop:
    movl $1,cp_drop(%rip)
    jmp .Lcp_byte
.Lcp_data_end:
    pop %r13
    pop %r12
    pop %rbx
    ret

cp_digit: # edi ASCII ->eax sextet or -1
    lea -'A'(%rdi),%eax
    cmp $25,%eax
    jbe 5f
    lea -'a'(%rdi),%eax
    cmp $25,%eax
    jbe 1f
    lea -'0'(%rdi),%eax
    cmp $9,%eax
    jbe 2f
    mov $62,%eax
    cmp $'+',%edi
    je 5f
    mov $63,%eax
    cmp $'/',%edi
    je 5f
    mov $-1,%eax
    ret
1:  add $26,%eax
    ret
2:  add $52,%eax
5:  ret

cp_decode_quartet:
    push %rbx
    push %r12
    push %r13
    movzbl cp_quartet(%rip),%edi
    call cp_digit
    test %eax,%eax
    js 8f
    mov %eax,%ebx
    shl $18,%ebx
    movzbl cp_quartet+1(%rip),%edi
    call cp_digit
    test %eax,%eax
    js 8f
    mov %eax,%r12d
    shl $12,%eax
    or %eax,%ebx
    mov $1,%r13d
    movzbl cp_quartet+2(%rip),%edi
    cmp $'=',%edi
    jne 1f
    cmpb $'=',cp_quartet+3(%rip)
    jne 8f
    test $15,%r12d
    jnz 8f
    jmp 3f
1:  call cp_digit
    test %eax,%eax
    js 8f
    mov %eax,%r12d
    shl $6,%eax
    or %eax,%ebx
    mov $2,%r13d
    movzbl cp_quartet+3(%rip),%edi
    cmp $'=',%edi
    jne 2f
    test $3,%r12d
    jnz 8f
    jmp 3f
2:  call cp_digit
    test %eax,%eax
    js 8f
    or %eax,%ebx
    mov $3,%r13d
    jmp 4f
3:  movl $1,cp_finished(%rip)
4:  mov cp_decoded_length(%rip),%eax
    lea (%rax,%r13),%edx
    cmp $CLIP_LIMIT,%edx
    ja 8f
    mov %edx,cp_decoded_length(%rip)
    lea cp_decoded(%rip),%rdi
    add %rax,%rdi
    mov %ebx,%eax
    shr $16,%eax
    mov %al,(%rdi)
    cmp $1,%r13d
    je 7f
    mov %ebx,%eax
    shr $8,%eax
    mov %al,1(%rdi)
    cmp $2,%r13d
    je 7f
    mov %bl,2(%rdi)
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# edi=cancelled, esi=BEL terminated. Invalid base64 clears (xterm semantics),
# but oversized, malformed selectors, NUL and invalid UTF8 are ignored.
clipboard_osc_end:
    push %rbx
    mov %esi,%ebx
    test %edi,%edi
    jnz .Lcp_end_done
    cmpl $0,cp_drop(%rip)
    jne .Lcp_end_done
    cmpl $1,cp_payload(%rip)
    jne .Lcp_end_done
    mov cp_encoded_length(%rip),%eax
    cmp $1,%eax
    jne .Lcp_set
    cmpl $'?',cp_first(%rip)
    je .Lcp_get
.Lcp_set:
    test $3,%eax
    jnz .Lcp_clear
    shr $2,%eax
    lea (%rax,%rax,2),%eax
    cmpl $'=',cp_last(%rip)
    jne 1f
    dec %eax
    cmpl $'=',cp_previous(%rip)
    jne 1f
    dec %eax
1:  cmp $CLIP_LIMIT,%eax
    ja .Lcp_end_done
    cmpl $0,cp_invalid(%rip)
    jne .Lcp_clear
    lea cp_decoded(%rip),%rdi
    mov cp_decoded_length(%rip),%esi
    call clipboard_validate_utf8
    test %eax,%eax
    js .Lcp_end_done
    jmp .Lcp_write
.Lcp_clear:
    movl $0,cp_decoded_length(%rip)
.Lcp_write:
    mov $1,%edx
    jmp .Lcp_request
.Lcp_get:
    xor %edx,%edx
.Lcp_request:
    mov %edx,cp_operation(%rip)
    mov term_clipboard_request@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lcp_unavailable
    lea cp_selectors(%rip),%rdi
    mov cp_count(%rip),%esi
    lea cp_decoded(%rip),%rcx
    mov cp_decoded_length(%rip),%r8d
    mov %ebx,%r9d
    call *%rax
    test %eax,%eax
    jns .Lcp_end_done
.Lcp_unavailable:
    cmpl $0,cp_operation(%rip)
    jne .Lcp_end_done
    movzbl cp_selectors(%rip),%edi
    xor %esi,%esi
    xor %edx,%edx
    mov %ebx,%ecx
    call clipboard_response
.Lcp_end_done:
    pop %rbx
    ret

# A complete UTF8 string with no NUL. Empty is valid. No other policy implied.
.popsection # remaining optional function placement
clipboard_validate_utf8:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    jz 3f
    cmpb $0,(%rbx)
    je 4f
    mov %rbx,%rdi
    mov %r12,%rsi
    call mcp_json_utf8_decode
    test %ecx,%ecx
    jz 4f
    add %rdx,%rbx
    sub %rdx,%r12
    jmp 1b
3:  xor %eax,%eax
    jmp 5f
4:  mov $-22,%eax
5:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

# edi=ASCII selector,rsi=raw UTF8,rdx=length,ecx=BEL. One bounded queue write
# keeps the encoded response atomic with respect to ordinary user input.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
clipboard_response:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r14d
    mov %rsi,%rbx
    mov %rdx,%r12
    mov %ecx,%r13d
    cmp $CLIP_LIMIT,%r12
    ja 1f
    mov %rbx,%rdi
    mov %r12,%rsi
    call clipboard_validate_utf8
    test %eax,%eax
    jns 2f
1:  xor %r12d,%r12d
2:  lea cp_response(%rip),%r15
    movl $0x32355d1b,(%r15)
    movb $';',4(%r15)
    mov %r14b,5(%r15)
    movb $';',6(%r15)
    add $7,%r15
    lea cp_alphabet(%rip),%r14
3:  cmp $3,%r12
    jb 4f
    movzbl (%rbx),%eax
    shl $16,%eax
    movzbl 1(%rbx),%edx
    shl $8,%edx
    or %edx,%eax
    movzbl 2(%rbx),%edx
    or %edx,%eax
    call cp_encode24
    add $3,%rbx
    sub $3,%r12
    jmp 3b
4:  test %r12,%r12
    jz 6f
    movzbl (%rbx),%eax
    shl $16,%eax
    cmp $2,%r12
    jb 5f
    movzbl 1(%rbx),%edx
    shl $8,%edx
    or %edx,%eax
5:  call cp_encode24
    movb $'=',-1(%r15)
    cmp $1,%r12
    jne 6f
    movb $'=',-2(%r15)
6:  test %r13d,%r13d
    jz 7f
    movb $7,(%r15)
    inc %r15
    jmp 8f
7:  movw $0x5c1b,(%r15)
    add $2,%r15
8:  lea cp_response(%rip),%rdi
    mov %r15,%rsi
    sub %rdi,%rsi
    call term_reply
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
cp_encode24: # eax 24 bits, r14 alphabet, r15 destination
    mov %eax,%edx
    shr $18,%edx
    movzbl (%r14,%rdx),%edx
    mov %dl,(%r15)
    mov %eax,%edx
    shr $12,%edx
    and $63,%edx
    movzbl (%r14,%rdx),%edx
    mov %dl,1(%r15)
    mov %eax,%edx
    shr $6,%edx
    and $63,%edx
    movzbl (%r14,%rdx),%edx
    mov %dl,2(%r15)
    and $63,%eax
    movzbl (%r14,%rax),%eax
    mov %al,3(%r15)
    add $4,%r15
    ret

.popsection # remaining optional function placement
.section .rodata
cp_prefix_text: .ascii "52;"
cp_alphabet: .ascii "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
.section .bss
.balign 16
cp_state:
cp_prefix: .skip 4
cp_drop: .skip 4
cp_payload: .skip 4
cp_selector_bytes: .skip 4
cp_count: .skip 4
cp_selectors: .skip 16
cp_encoded_length: .skip 4
cp_decoded_length: .skip 4
cp_invalid: .skip 4
cp_finished: .skip 4
cp_quartet_count: .skip 4
cp_quartet: .skip 4
cp_first: .skip 4
cp_last: .skip 4
cp_previous: .skip 4
cp_operation: .skip 4
cp_state_end:
.balign 16
cp_decoded: .skip CLIP_LIMIT
cp_response: .skip CLIP_ENCODED+16
.section .note.GNU-stack,"",@progbits
