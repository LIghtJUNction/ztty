.section .text
.globl session_detach_feed,session_detach_flush,session_detach_pending
.globl session_process_start,session_parse_u64

# Streaming mux detach recognizer. Binary bytes are never decoded/re-encoded.
# Caller supplies at least input_length+128 bytes in the destination.
# rdi=input,rsi=length,rdx=destination ->rax=bytes,edx=detach.
session_detach_feed:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    mov %rdx,%rbx
    mov %rdx,%r14
1:  cmp %r13,%r12
    jae 8f
    movzbl (%r12),%edx
    inc %r12
    cmp $29,%edx
    je 7f
    mov session_detach_pending(%rip),%eax
    test %eax,%eax
    jz 4f
    cmp $128,%eax
    jae 4f
    cmp $1,%eax
    jne 2f
    cmp $91,%edx
    jne 4f
    jmp 3f
2:  cmp $117,%edx
    je 3f
    cmp $58,%edx
    je 3f
    cmp $59,%edx
    je 3f
    cmp $48,%edx
    jb 4f
    cmp $57,%edx
    ja 4f
3:  lea .Ldi_escape(%rip),%rcx
    mov %dl,(%rcx,%rax)
    incl session_detach_pending(%rip)
    cmp $117,%edx
    jne 1b
    call .Ldi_kitty
    test %eax,%eax
    jnz 71f
    mov %r14,%rdi
    call session_detach_flush
    add %rax,%r14
    jmp 1b
4:  push %rdx
    mov %r14,%rdi
    call session_detach_flush
    add %rax,%r14
    pop %rdx
    cmp $27,%edx
    jne 5f
    movb $27,.Ldi_escape(%rip)
    movl $1,session_detach_pending(%rip)
    jmp 1b
5:  mov %dl,(%r14)
    inc %r14
    jmp 1b
7:  mov %r14,%rdi
    call session_detach_flush
    add %rax,%r14
71: movl $0,session_detach_pending(%rip)
    mov $1,%edx
    jmp 9f
8:  xor %edx,%edx
9:  mov %r14,%rax
    sub %rbx,%rax
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
session_detach_flush:
    mov session_detach_pending(%rip),%eax
    mov %eax,%ecx
    lea .Ldi_escape(%rip),%rsi
    rep movsb
    movl $0,session_detach_pending(%rip)
    ret
.Ldi_kitty:
    push %rbx
    push %r12
    mov session_detach_pending(%rip),%eax
    lea .Ldi_escape(%rip),%rbx
    movb $0,-1(%rbx,%rax)
    lea 2(%rbx),%rdi
    call parse_uint
    cmp $93,%rax
    jne 9f
    mov %rdx,%rdi
    cmpb $58,(%rdi)
    jne 3f
    inc %rdi
    cmpb $58,(%rdi)
    je 2f
    call .Ldi_scalar
    test %eax,%eax
    js 9f
    mov %rdx,%rdi
    cmpb $58,(%rdi)
    jne 3f
2:  inc %rdi
    call .Ldi_scalar
    test %eax,%eax
    js 9f
    mov %rdx,%rdi
3:  cmpb $59,(%rdi)
    jne 9f
    inc %rdi
    call parse_uint
    test %rax,%rax
    jle 9f
    dec %eax
    and $-193,%eax
    cmp $4,%eax
    jne 9f
    mov %rdx,%rdi
    cmpb $58,(%rdi)
    jne 4f
    inc %rdi
    call parse_uint
    cmp $1,%rax
    jb 9f
    cmp $2,%rax
    ja 9f
    mov %rdx,%rdi
4:  cmpb $0,(%rdi)
    je 8f
    cmpb $59,(%rdi)
    jne 9f
5:  inc %rdi
    call .Ldi_scalar
    test %eax,%eax
    js 9f
    mov %rdx,%rdi
    cmpb $58,(%rdi)
    je 5b
    cmpb $0,(%rdi)
    jne 9f
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: mov session_detach_pending(%rip),%ecx
    movb $117,-1(%rbx,%rcx)
    pop %r12
    pop %rbx
    ret
.Ldi_scalar:
    call parse_uint
    cmp $0x10ffff,%rax
    ja 2f
    cmp $0xd800,%rax
    jb 1f
    cmp $0xdfff,%rax
    jbe 2f
1:  xor %eax,%eax
    ret
2:  mov $-1,%eax
    ret

# u64 decimal prefix, rax value / -1 invalid, rdx=end (unlike parse_uint u32).
session_parse_u64:
    mov %rdi,%rdx
    xor %eax,%eax
    xor %r8d,%r8d
    movabs $1844674407370955161,%r9
1:  movzbl (%rdx),%ecx
    sub $48,%ecx
    cmp $9,%ecx
    ja 2f
    cmp %r9,%rax
    ja 3f
    jb 11f
    cmp $5,%ecx
    ja 3f
11: imul $10,%rax,%rax
    add %rcx,%rax
    inc %rdx
    inc %r8d
    jmp 1b
2:  test %r8d,%r8d
    jz 3f
    ret
3:  mov $-1,%rax
    ret

# Process start time protects automatic abandoned-mux-owner reclamation from
# PID reuse. Only public /proc/<pid>/stat is read; no process memory is opened.
session_process_start:
    push %rbx
    push %r12
    mov %edi,%ebx
    lea .Lps_path(%rip),%rdi
    lea .Lps_proc(%rip),%rsi
    mov $6,%ecx
    rep movsb
    mov %rdi,%rsi
    mov %ebx,%edi
    call session_decimal
    lea .Lps_path+6(%rip),%rdi
    add %rax,%rdi
    lea .Lps_stat(%rip),%rsi
    mov $6,%ecx
    rep movsb
    mov $2,%eax
    lea .Lps_path(%rip),%rdi
    mov $0x80000,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js 8f
    mov %eax,%ebx
    mov %eax,%edi
    xor %eax,%eax
    lea .Lps_buffer(%rip),%rsi
    mov $1023,%edx
    syscall
    mov %rax,%r12
    mov %ebx,%edi
    mov $3,%eax
    syscall
    test %r12,%r12
    jle 8f
    lea .Lps_buffer(%rip),%rdi
    movb $0,(%rdi,%r12)
    xor %edx,%edx
    xor %ecx,%ecx
1:  cmpb $41,(%rdi,%rcx)
    jne 2f
    lea 1(%rdi,%rcx),%rdx
2:  inc %ecx
    cmp %r12,%rcx
    jb 1b
    test %rdx,%rdx
    jz 8f
    cmpb $'Z',1(%rdx)
    je 8f
    cmpb $'X',1(%rdx)
    je 8f
    mov %rdx,%rdi
    mov $19,%r8d
3:  cmpb $32,(%rdi)
    jne 4f
    inc %rdi
    jmp 3b
4:  test %r8d,%r8d
    jz 7f
5:  movzbl (%rdi),%eax
    test %eax,%eax
    jz 8f
    cmp $32,%eax
    je 6f
    inc %rdi
    jmp 5b
6:  dec %r8d
    jmp 3b
7:  call session_parse_u64
    cmp $-1,%rax
    jne 9f
8:  xor %eax,%eax
9:  pop %r12
    pop %rbx
    ret
.section .rodata
.Lps_proc: .ascii "/proc/"
.Lps_stat: .asciz "/stat"
.section .bss
.balign 8
session_detach_pending: .skip 4
.Ldi_escape: .skip 128
    .skip 1072 # Complete state span lives in .bss.hot_extra.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_extra_session_process_begin:
.Lps_path: .skip 48
.Lps_buffer: .skip 1024
.Lhot_extra_session_process_end:
.if .Lhot_extra_session_process_end-.Lhot_extra_session_process_begin != 1072
.error "hot session_process span changed"
.endif
