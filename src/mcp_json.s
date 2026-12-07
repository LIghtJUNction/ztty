# Strict, bounded JSON used by broker and MCP transports. No allocator or libc.
.include "mcp_json.inc"
.section .text
.globl json_parse,json_get,json_string_equal,json_uint,json_bool
.globl json_begin,json_put,json_z,json_byte,json_u64,json_i64,json_quote,json_true
.globl json_base64,json_output,json_output_length,json_output_error
.globl json_emit,json_quote_z
.globl json_utf8_decode
.set json_utf8_decode,.Lutf8_decode

# One-shot startup release after every borrowed tree/string/output is consumed.
# A worker calls only after forking its PTY child, which owns a separate private
# copy of argv strings. Do not call from json_parse/session_exchange themselves.
# Controls live separately from the page-aligned, private zero-fill arenas.
# Advice is best effort; a second call and a failed advice need no special state.
.globl json_discard_scratch
json_discard_scratch:
    lea .Ljp_tree+4095(%rip),%rdi
    and $-4096,%rdi
    lea .Ljp_text+JSON_LIMIT(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx                         # MADV_DONTNEED, private zero-fill BSS.
    mov $28,%eax
    syscall
1:
# A forked daemon can drop an inherited outgoing document without invalidating
# the independent parser arenas or any input/decoded-string borrowers.
.globl json_discard_output_scratch
json_discard_output_scratch:
    lea json_output+4095(%rip),%rdi
    and $-4096,%rdi
    lea json_output+JSON_OUTPUT_LIMIT(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 2f
    mov $4,%edx
    mov $28,%eax
    syscall
2:  xor %eax,%eax
    ret

# rdi/esi=input. A complete document returns its root; malformed/oversized ->0.
json_parse:
    push %rbx
    cmp $JSON_LIMIT,%rsi
    ja .Ljp_fail
    mov %rdi,.Ljp_pos(%rip)
    add %rsi,%rdi
    mov %rdi,.Ljp_end(%rip)
    movl $0,.Ljp_nodes(%rip)
    movl $0,.Ljp_strings(%rip)
    movl $0,.Ljp_depth(%rip)
    call .Ljp_value
    mov %rax,%rbx
    test %rax,%rax
    jz .Ljp_fail
    call .Ljp_space
    mov .Ljp_pos(%rip),%rax
    cmp .Ljp_end(%rip),%rax
    jne .Ljp_fail
    mov %rbx,%rax
    pop %rbx
    ret
.Ljp_fail:
    xor %eax,%eax
    pop %rbx
    ret
.Ljp_space:
    mov .Ljp_pos(%rip),%rdi
1:  cmp .Ljp_end(%rip),%rdi
    jae 3f
    movzbl (%rdi),%eax
    cmp $32,%eax
    je 2f
    cmp $9,%eax
    je 2f
    cmp $10,%eax
    je 2f
    cmp $13,%eax
    jne 3f
2:  inc %rdi
    jmp 1b
3:  mov %rdi,.Ljp_pos(%rip)
    ret
.Ljp_node:
    mov .Ljp_nodes(%rip),%eax
    cmp $8192,%eax
    jae 1f
    incl .Ljp_nodes(%rip)
    imul $J_SIZE,%rax,%rax
    lea .Ljp_tree(%rip),%rdx
    add %rdx,%rax
    movq $0,(%rax)
    movq $0,8(%rax)
    movq $0,16(%rax)
    movq $0,24(%rax)
    movq $0,32(%rax)
    movq $0,40(%rax)
    ret
1:  xor %eax,%eax
    ret
.Ljp_value:
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    incl .Ljp_depth(%rip)
    cmpl $64,.Ljp_depth(%rip)
    ja .Ljp_bad
    call .Ljp_space
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    call .Ljp_node
    test %rax,%rax
    jz .Ljp_bad
    mov %rax,%rbx
    mov .Ljp_pos(%rip),%rdi
    movzbl (%rdi),%eax
    cmp $34,%eax
    je .Ljp_string
    cmp $123,%eax
    je .Ljp_object
    cmp $91,%eax
    je .Ljp_array
    cmp $110,%eax
    je .Ljp_null
    cmp $116,%eax
    je .Ljp_true
    cmp $102,%eax
    je .Ljp_false
    jmp .Ljp_number
.Ljp_null:
    lea .Lnull(%rip),%rsi
    mov $4,%edx
    jmp .Ljp_literal
.Ljp_true:
    movl $J_BOOL,J_TYPE(%rbx)
    movq $1,J_NUMBER_VALUE(%rbx)
    lea .Ltrue(%rip),%rsi
    mov $4,%edx
    jmp .Ljp_literal
.Ljp_false:
    movl $J_BOOL,J_TYPE(%rbx)
    lea .Lfalse(%rip),%rsi
    mov $5,%edx
.Ljp_literal:
    lea (%rdi,%rdx),%rax
    cmp .Ljp_end(%rip),%rax
    ja .Ljp_bad
    mov %edx,%ecx
    repe cmpsb
    jne .Ljp_bad
    mov %rax,.Ljp_pos(%rip)
    jmp .Ljp_good
.Ljp_string:
    call .Ljp_read_string
    test %rax,%rax
    js .Ljp_bad
    movl $J_STRING,J_TYPE(%rbx)
    mov %eax,J_LENGTH(%rbx)
    mov %rdx,J_DATA(%rbx)
    jmp .Ljp_good
.Ljp_array:
    movl $J_ARRAY,J_TYPE(%rbx)
    mov $93,%r14d
    jmp .Ljp_container
.Ljp_object:
    movl $J_OBJECT,J_TYPE(%rbx)
    mov $125,%r14d
.Ljp_container:
    incq .Ljp_pos(%rip)
    xor %r12d,%r12d
    call .Ljp_space
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    cmp (%rdi),%r14b
    je .Ljp_end_container
.Ljp_next_member:
    cmpl $J_ARRAY,J_TYPE(%rbx)
    je .Ljp_array_value
    call .Ljp_space
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    cmpb $34,(%rdi)
    jne .Ljp_bad
    call .Ljp_node
    test %rax,%rax
    jz .Ljp_bad
    mov %rax,%r13
    movl $J_STRING,J_TYPE(%r13)
    call .Ljp_read_string
    test %rax,%rax
    js .Ljp_bad
    mov %eax,J_LENGTH(%r13)
    mov %rdx,J_DATA(%r13)
    # Duplicate keys are rejected before any command interprets the object.
    mov J_CHILD(%rbx),%r8
1:  test %r8,%r8
    jz 3f
    cmp J_LENGTH(%r8),%eax
    jne 2f
    mov J_DATA(%r8),%rdi
    mov %rdx,%rsi
    mov %eax,%ecx
    repe cmpsb
    je .Ljp_bad
2:  mov J_NEXT(%r8),%r8
    jmp 1b
3:  call .Ljp_space
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    cmpb $58,(%rdi)
    jne .Ljp_bad
    incq .Ljp_pos(%rip)
    call .Ljp_value
    test %rax,%rax
    jz .Ljp_bad
    mov %rax,J_CHILD(%r13)
    mov %r13,%rax
    jmp .Ljp_link_member
.Ljp_array_value:
    call .Ljp_value
    test %rax,%rax
    jz .Ljp_bad
.Ljp_link_member:
    test %r12,%r12
    jz 1f
    mov %rax,J_NEXT(%r12)
    jmp 2f
1:  mov %rax,J_CHILD(%rbx)
2:  mov %rax,%r12
    incl J_LENGTH(%rbx)
    call .Ljp_space
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    cmp (%rdi),%r14b
    je .Ljp_end_container
    cmpb $44,(%rdi)
    jne .Ljp_bad
    incq .Ljp_pos(%rip)
    jmp .Ljp_next_member
.Ljp_end_container:
    incq .Ljp_pos(%rip)
    jmp .Ljp_good
.Ljp_number:
    mov %rdi,%r12
    xor %r13d,%r13d
    cmpb $45,(%rdi)
    jne 1f
    inc %rdi
    mov $1,%r13d
1:  cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    movzbl (%rdi),%eax
    cmp $48,%eax
    jb .Ljp_bad
    cmp $57,%eax
    ja .Ljp_bad
    inc %rdi
    cmp $48,%eax
    je 3f
2:  cmp .Ljp_end(%rip),%rdi
    jae 7f
    movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 3f
    inc %rdi
    jmp 2b
3:  cmp .Ljp_end(%rip),%rdi
    jae 7f
    cmpb $46,(%rdi)
    jne 5f
    mov $1,%r13d
    inc %rdi
    xor %r14d,%r14d
4:  cmp .Ljp_end(%rip),%rdi
    jae 41f
    movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 41f
    inc %r14d
    inc %rdi
    jmp 4b
41: test %r14d,%r14d
    jz .Ljp_bad
5:  cmp .Ljp_end(%rip),%rdi
    jae 7f
    movzbl (%rdi),%eax
    or $32,%eax
    cmp $101,%eax
    jne 7f
    mov $1,%r13d
    inc %rdi
    cmp .Ljp_end(%rip),%rdi
    jae .Ljp_bad
    movzbl (%rdi),%eax
    cmp $43,%eax
    je 51f
    cmp $45,%eax
    jne 52f
51: inc %rdi
52: xor %r14d,%r14d
6:  cmp .Ljp_end(%rip),%rdi
    jae 61f
    movzbl (%rdi),%eax
    sub $48,%eax
    cmp $9,%eax
    ja 61f
    inc %r14d
    inc %rdi
    jmp 6b
61: test %r14d,%r14d
    jz .Ljp_bad
7:  mov %rdi,.Ljp_pos(%rip)
    movl $J_NUMBER,J_TYPE(%rbx)
    mov %r12,J_DATA(%rbx)
    sub %r12,%rdi
    mov %edi,J_LENGTH(%rbx)
    test %r13d,%r13d
    jnz .Ljp_good
    xor %eax,%eax
    movabs $1844674407370955161,%r8
8:  cmp .Ljp_pos(%rip),%r12
    jae 9f
    cmp %r8,%rax
    ja .Ljp_good
    movzbl (%r12),%edx
    sub $48,%edx
    cmp %r8,%rax
    jne 81f
    cmp $5,%edx
    ja .Ljp_good
81: imul $10,%rax,%rax
    add %rdx,%rax
    inc %r12
    jmp 8b
9:  mov %rax,J_NUMBER_VALUE(%rbx)
    movl $J_UNSIGNED,J_FLAGS(%rbx)
.Ljp_good:
    mov %rbx,%rax
    jmp .Ljp_return
.Ljp_bad:
    xor %eax,%eax
.Ljp_return:
    decl .Ljp_depth(%rip)
    add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Parse and decode one quoted string; rax=len / -1, rdx=arena pointer.
.Ljp_read_string:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov .Ljp_pos(%rip),%rbx
    inc %rbx
    mov .Ljp_strings(%rip),%r12d
    lea .Ljp_text(%rip),%r13
    add %r12,%r13
    mov %r13,%r14
1:  cmp .Ljp_end(%rip),%rbx
    jae 9f
    lea .Ljp_text+JSON_LIMIT-5(%rip),%rax
    cmp %rax,%r14
    jae 9f
    movzbl (%rbx),%eax
    inc %rbx
    cmp $34,%eax
    je 8f
    cmp $32,%eax
    jb 9f
    cmp $92,%eax
    je 2f
    cmp $128,%eax
    jae 15f
    mov %al,(%r14)
    inc %r14
    jmp 1b
15: lea -1(%rbx),%rdi
    mov .Ljp_end(%rip),%rsi
    sub %rdi,%rsi
    call .Lutf8_decode
    test %ecx,%ecx
    jz 9f
    dec %rbx
    mov %edx,%ecx
16: mov (%rbx),%al
    mov %al,(%r14)
    inc %rbx
    inc %r14
    loop 16b
    jmp 1b
2:  cmp .Ljp_end(%rip),%rbx
    jae 9f
    movzbl (%rbx),%eax
    inc %rbx
    cmp $34,%eax
    je 7f
    cmp $92,%eax
    je 7f
    cmp $47,%eax
    je 7f
    cmp $98,%eax
    jne 21f
    mov $8,%eax
    jmp 7f
21: cmp $102,%eax
    jne 22f
    mov $12,%eax
    jmp 7f
22: cmp $110,%eax
    jne 23f
    mov $10,%eax
    jmp 7f
23: cmp $114,%eax
    jne 24f
    mov $13,%eax
    jmp 7f
24: cmp $116,%eax
    jne 25f
    mov $9,%eax
    jmp 7f
25: cmp $117,%eax
    jne 9f
    call .Ljp_hex4
    test %eax,%eax
    js 9f
    cmp $0xd800,%eax
    jb 4f
    cmp $0xdfff,%eax
    ja 4f
    cmp $0xdc00,%eax
    jae 9f
    mov %eax,%r12d
    lea 2(%rbx),%rax
    cmp .Ljp_end(%rip),%rax
    ja 9f
    cmpw $0x755c,(%rbx)
    jne 9f
    add $2,%rbx
    call .Ljp_hex4
    cmp $0xdc00,%eax
    jb 9f
    cmp $0xdfff,%eax
    ja 9f
    sub $0xd800,%r12d
    shl $10,%r12d
    add %r12d,%eax
    add $0x2400,%eax
4:  mov %r14,%rdi
    call .Lutf8_encode
    mov %rdi,%r14
    jmp 1b
7:  mov %al,(%r14)
    inc %r14
    jmp 1b
8:  movb $0,(%r14)
    mov %r14,%rax
    sub %r13,%rax
    lea .Ljp_text(%rip),%rdx
    inc %r14
    sub %rdx,%r14
    mov %r14d,.Ljp_strings(%rip)
    mov %rbx,.Ljp_pos(%rip)
    mov %r13,%rdx
    jmp 10f
9:  mov $-1,%rax
10: pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Ljp_hex4:
    lea 4(%rbx),%rax
    cmp .Ljp_end(%rip),%rax
    ja 4f
    xor %eax,%eax
    mov $4,%ecx
1:  movzbl (%rbx),%edx
    inc %rbx
    sub $48,%edx
    cmp $9,%edx
    jbe 2f
    add $48,%edx
    or $32,%edx
    sub $97,%edx
    cmp $5,%edx
    ja 4f
    add $10,%edx
2:  shl $4,%eax
    or %edx,%eax
    loop 1b
    ret
4:  mov $-1,%eax
    ret

# Object/key -> child value; no coercion and embedded-NUL keys cannot alias.
json_get:
    test %rdi,%rdi
    jz 5f
    cmpl $J_OBJECT,J_TYPE(%rdi)
    jne 5f
    mov J_CHILD(%rdi),%r8
    xor %edx,%edx
1:  cmpb $0,(%rsi,%rdx)
    je 2f
    inc %edx
    jmp 1b
2:  mov %rsi,%r9
3:  test %r8,%r8
    jz 5f
    cmp J_LENGTH(%r8),%edx
    jne 4f
    mov J_DATA(%r8),%rdi
    mov %r9,%rsi
    mov %edx,%ecx
    repe cmpsb
    jne 4f
    mov J_CHILD(%r8),%rax
    ret
4:  mov J_NEXT(%r8),%r8
    jmp 3b
5:  xor %eax,%eax
    ret
# node, NUL-terminated expected string ->0/1.
json_string_equal:
    test %rdi,%rdi
    jz 3f
    cmpl $J_STRING,J_TYPE(%rdi)
    jne 3f
    mov J_LENGTH(%rdi),%edx
    mov J_DATA(%rdi),%rdi
    xor %ecx,%ecx
1:  cmp %edx,%ecx
    jae 2f
    mov (%rdi,%rcx),%al
    cmp (%rsi,%rcx),%al
    jne 3f
    cmpb $0,(%rsi,%rcx)
    je 3f
    inc %ecx
    jmp 1b
2:  cmpb $0,(%rsi,%rcx)
    sete %al
    movzbl %al,%eax
    ret
3:  xor %eax,%eax
    ret
# node ->rax integer, edx=valid. Distinguishes zero from absent/invalid.
json_uint:
    xor %edx,%edx
    test %rdi,%rdi
    jz 1f
    cmpl $J_NUMBER,J_TYPE(%rdi)
    jne 1f
    testl $J_UNSIGNED,J_FLAGS(%rdi)
    jz 1f
    mov J_NUMBER_VALUE(%rdi),%rax
    mov $1,%edx
    ret
1:  xor %eax,%eax
    ret
json_bool:
    xor %edx,%edx
    test %rdi,%rdi
    jz 1f
    cmpl $J_BOOL,J_TYPE(%rdi)
    jne 1f
    mov J_NUMBER_VALUE(%rdi),%rax
    mov $1,%edx
    ret
1:  xor %eax,%eax
    ret

json_begin:
    movq $0,json_output_length(%rip)
    movl $0,json_output_error(%rip)
    ret
json_put:
    mov json_output_length(%rip),%rax
    lea (%rax,%rsi),%rdx
    cmp $JSON_OUTPUT_LIMIT,%rdx
    ja 1f
    mov %rdx,json_output_length(%rip)
    mov %rsi,%rcx
    mov %rdi,%rsi
    lea json_output(%rip),%rdi
    add %rax,%rdi
    rep movsb
    xor %eax,%eax
    ret
1:  movl $-75,json_output_error(%rip)
    mov $-75,%rax
    ret
json_z:
    xor %esi,%esi
1:  cmpb $0,(%rdi,%rsi)
    je json_put
    inc %rsi
    jmp 1b
json_byte:
    mov json_output_length(%rip),%rax
    cmp $JSON_OUTPUT_LIMIT,%rax
    jae 1f
    lea json_output(%rip),%rdx
    mov %dil,(%rdx,%rax)
    incq json_output_length(%rip)
    ret
1:  movl $-75,json_output_error(%rip)
    ret
json_u64:
    sub $40,%rsp
    lea 32(%rsp),%rsi
    mov %rdi,%rax
    mov $10,%r8d
    xor %ecx,%ecx
1:  xor %edx,%edx
    div %r8
    add $48,%edx
    dec %rsi
    mov %dl,(%rsi)
    inc %ecx
    test %rax,%rax
    jnz 1b
    mov %rsi,%rdi
    mov %ecx,%esi
    call json_put
    add $40,%rsp
    ret
json_i64:
    test %rdi,%rdi
    jns json_u64
    push %rdi
    mov $45,%edi
    call json_byte
    pop %rdi
    neg %rdi
    jmp json_u64
json_true:
    test %edi,%edi
    lea .Lfalse(%rip),%rdi
    je json_z
    lea .Ltrue(%rip),%rdi
    jmp json_z
json_quote_z:
    xor %esi,%esi
1:  cmpb $0,(%rdi,%rsi)
    je json_quote
    inc %rsi
    jmp 1b
# Serialize a parsed tree without changing its ownership or scalar spelling.
json_emit:
    push %rbx
    push %r12
    mov %rdi,%rbx
    test %rdi,%rdi
    jz 8f
    mov J_TYPE(%rdi),%eax
    cmp $J_STRING,%eax
    jne 1f
    mov J_LENGTH(%rbx),%esi
    mov J_DATA(%rbx),%rdi
    call json_quote
    jmp 9f
1:  cmp $J_NUMBER,%eax
    jne 2f
    mov J_LENGTH(%rbx),%esi
    mov J_DATA(%rbx),%rdi
    call json_put
    jmp 9f
2:  cmp $J_BOOL,%eax
    jne 3f
    mov J_NUMBER_VALUE(%rbx),%edi
    call json_true
    jmp 9f
3:  cmp $J_ARRAY,%eax
    je 4f
    cmp $J_OBJECT,%eax
    jne 8f
    mov $123,%edi
    jmp 5f
4:  mov $91,%edi
5:  call json_byte
    mov J_CHILD(%rbx),%r12
51: test %r12,%r12
    jz 7f
    mov %r12,%rdi
    call json_emit
    cmpl $J_OBJECT,J_TYPE(%rbx)
    jne 6f
    mov $58,%edi
    call json_byte
    mov J_CHILD(%r12),%rdi
    call json_emit
6:  mov J_NEXT(%r12),%r12
    test %r12,%r12
    jz 7f
    mov $44,%edi
    call json_byte
    jmp 51b
7:  mov $93,%edi
    cmpl $J_ARRAY,J_TYPE(%rbx)
    je 71f
    mov $125,%edi
71: call json_byte
    jmp 9f
8:  lea .Lnull(%rip),%rdi
    call json_z
9:  pop %r12
    pop %rbx
    ret
# Quote raw bytes, preserving NUL and replacing malformed UTF-8 like Rust lossy.
json_quote:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
    mov $34,%edi
    call json_byte
1:  test %r12,%r12
    jz 8f
    movzbl (%rbx),%eax
    cmp $128,%eax
    jae 5f
    inc %rbx
    dec %r12
    cmp $34,%eax
    je 3f
    cmp $92,%eax
    je 3f
    cmp $32,%eax
    jb 4f
    mov %eax,%edi
    call json_byte
    jmp 1b
3:  mov %eax,%r13d
    mov $92,%edi
    call json_byte
    mov %r13d,%edi
    call json_byte
    jmp 1b
4:  mov %eax,%r13d
    lea .Lescape00(%rip),%rdi
    call json_z
    mov %r13d,%eax
    shr $4,%eax
    lea .Lhex(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    call json_byte
    and $15,%r13d
    lea .Lhex(%rip),%rdx
    movzbl (%rdx,%r13),%edi
    call json_byte
    jmp 1b
5:  mov %rbx,%rdi
    mov %r12,%rsi
    call .Lutf8_decode
    mov %edx,%r13d
    test %ecx,%ecx
    jz 6f
    mov %rbx,%rdi
    mov %r13,%rsi
    call json_put
    jmp 7f
6:  lea .Lreplacement(%rip),%rdi
    mov $3,%esi
    call json_put
7:  add %r13,%rbx
    sub %r13,%r12
    jmp 1b
8:  mov $34,%edi
    call json_byte
    pop %r13
    pop %r12
    pop %rbx
    ret

# UTF-8 decoder rdi/length ->eax scalar, edx consumed, ecx valid.
# Invalid continuation retains the following byte; incomplete suffix is one error.
.Lutf8_decode:
    movzbl (%rdi),%eax
    mov $1,%edx
    mov $1,%ecx
    cmp $128,%eax
    jb 9f
    cmp $0xc2,%eax
    jb 8f
    cmp $0xf4,%eax
    ja 8f
    mov %eax,%r8d
    mov $2,%r9d
    mov $0x80,%r10d
    and $31,%eax
    cmp $0xe0,%r8d
    jb 1f
    mov $3,%r9d
    mov $0x800,%r10d
    and $15,%eax
    cmp $0xf0,%r8d
    jb 1f
    mov $4,%r9d
    mov $0x10000,%r10d
    and $7,%eax
1:  cmp %r9d,%edx
    jae 5f
    cmp %rsi,%rdx
    jae 8f
    movzbl (%rdi,%rdx),%r11d
    cmp $0x80,%r11d
    jb 8f
    cmp $0xbf,%r11d
    ja 8f
    cmp $1,%edx
    jne 4f
    cmp $0xe0,%r8d
    jne 2f
    cmp $0xa0,%r11d
    jb 8f
2:  cmp $0xed,%r8d
    jne 3f
    cmp $0xa0,%r11d
    jae 8f
3:  cmp $0xf0,%r8d
    jne 31f
    cmp $0x90,%r11d
    jb 8f
31: cmp $0xf4,%r8d
    jne 4f
    cmp $0x90,%r11d
    jae 8f
4:  shl $6,%eax
    and $63,%r11d
    or %r11d,%eax
    inc %edx
    jmp 1b
5:  cmp %r10d,%eax
    jb 8f
    cmp $0x10ffff,%eax
    ja 8f
    ret
8:  xor %ecx,%ecx
    mov $0xfffd,%eax
9:  ret
.Lutf8_encode:
    cmp $0x80,%eax
    jae 1f
    mov %al,(%rdi)
    inc %rdi
    ret
1:  mov %eax,%edx
    cmp $0x800,%eax
    jae 2f
    shr $6,%eax
    or $0xc0,%al
    mov %al,(%rdi)
    inc %rdi
    jmp 4f
2:  cmp $0x10000,%eax
    jae 3f
    shr $12,%eax
    or $0xe0,%al
    mov %al,(%rdi)
    inc %rdi
    jmp 31f
3:  shr $18,%eax
    or $0xf0,%al
    mov %al,(%rdi)
    inc %rdi
    mov %edx,%eax
    shr $12,%eax
    and $63,%al
    or $0x80,%al
    mov %al,(%rdi)
    inc %rdi
31: mov %edx,%eax
    shr $6,%eax
    and $63,%al
    or $0x80,%al
    mov %al,(%rdi)
    inc %rdi
4:  and $63,%dl
    or $0x80,%dl
    mov %dl,(%rdi)
    inc %rdi
    ret

# Standard padded Base64 string, original bytes never go through UTF-8 decoding.
json_base64:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    mov %rsi,%r12
    mov $34,%edi
    call json_byte
1:  test %r12,%r12
    jz 6f
    movzbl (%rbx),%r13d
    shl $16,%r13d
    cmp $1,%r12
    jbe 2f
    movzbl 1(%rbx),%eax
    shl $8,%eax
    or %eax,%r13d
    cmp $2,%r12
    jbe 2f
    movzbl 2(%rbx),%eax
    or %eax,%r13d
2:  mov %r13d,%eax
    shr $18,%eax
    lea .Lbase64(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    call json_byte
    mov %r13d,%eax
    shr $12,%eax
    and $63,%eax
    lea .Lbase64(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    call json_byte
    mov $61,%edi
    cmp $1,%r12
    jbe 3f
    mov %r13d,%eax
    shr $6,%eax
    and $63,%eax
    lea .Lbase64(%rip),%rdx
    movzbl (%rdx,%rax),%edi
3:  call json_byte
    mov $61,%edi
    cmp $2,%r12
    jbe 4f
    and $63,%r13d
    lea .Lbase64(%rip),%rdx
    movzbl (%rdx,%r13),%edi
4:  call json_byte
    cmp $3,%r12
    jbe 6f
    sub $3,%r12
    add $3,%rbx
    jmp 1b
6:  mov $34,%edi
    call json_byte
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lnull: .asciz "null"
.Ltrue: .asciz "true"
.Lfalse: .asciz "false"
.Lescape00: .asciz "\\u00"
.Lhex: .ascii "0123456789abcdef"
.Lreplacement: .byte 0xef,0xbf,0xbd
.Lbase64: .ascii "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
# Controls remain valid across the explicit scratch-release boundary. Initial
# values are zero just as in BSS; every parse/begin resets its own live state.
.section .data
.balign 8
.Ljp_pos: .quad 0
.Ljp_end: .quad 0
.Ljp_nodes: .long 0
.Ljp_strings: .long 0
.Ljp_depth: .long 0
.balign 8
json_output_length: .quad 0
json_output_error: .long 0
.balign 8

# All three fixed capacities are complete pages. No control field shares
# their first or last page, including in shared-library test links.
.section .bss
.balign 4096
.Ljp_tree: .skip 8192*J_SIZE
.Ljp_text: .skip JSON_LIMIT
json_output: .skip JSON_OUTPUT_LIMIT
.section .note.GNU-stack,"",@progbits
