# Small process-local helpers. All exported functions follow the SysV ABI.
.section .text
.globl str_len
.type str_len,@function
str_len:
    xor %eax,%eax
1:  cmpb $0,(%rdi,%rax)
    je 2f
    inc %rax
    jmp 1b
2:  ret
.size str_len,.-str_len

.globl str_eq
.type str_eq,@function
str_eq:
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%eax
    cmpb (%rsi,%rcx),%al
    jne 3f
    test %al,%al
    je 2f
    inc %rcx
    jmp 1b
2:  mov $1,%eax
    ret
3:  xor %eax,%eax
    ret
.size str_eq,.-str_eq

# env_get(name) -> value or NULL; environment is never copied or logged.
.globl env_get
.type env_get,@function
env_get:
    mov process_env(%rip),%r8
1:  mov (%r8),%r9
    test %r9,%r9
    je 5f
    xor %ecx,%ecx
2:  movzbl (%rdi,%rcx),%eax
    test %al,%al
    je 3f
    cmpb (%r9,%rcx),%al
    jne 4f
    inc %rcx
    jmp 2b
3:  cmpb $'=',(%r9,%rcx)
    jne 4f
    lea 1(%r9,%rcx),%rax
    ret
4:  add $8,%r8
    jmp 1b
5:  xor %eax,%eax
    ret
.size env_get,.-env_get

# Decimal prefix parser. rax=value, rdx=end; -1 for absent/overflowing value.
.globl parse_uint
.type parse_uint,@function
parse_uint:
    mov %rdi,%rdx
    xor %eax,%eax
    xor %r8d,%r8d
1:  movzbl (%rdx),%ecx
    sub $'0',%ecx
    cmp $9,%ecx
    ja 2f
    cmp $429496729,%rax
    ja 3f
    imul $10,%rax,%rax
    add %rcx,%rax
    mov $0xffffffff,%r9d
    cmp %r9,%rax
    ja 3f
    inc %rdx
    inc %r8d
    jmp 1b
2:  test %r8d,%r8d
    je 3f
    ret
3:  mov $-1,%rax
    ret
.size parse_uint,.-parse_uint

# write_all(fd,bytes,len), retries EINTR and returns 0 or negative errno.
.globl write_all
.type write_all,@function
write_all:
    test %rdx,%rdx
    je 3f
1:  mov $1,%eax
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jne 4f
    mov $-5,%rax
4:  ret
2:  add %rax,%rsi
    sub %rax,%rdx
    jne 1b
3:  xor %eax,%eax
    ret
.size write_all,.-write_all

# millisecond monotonic time (signed errors produce zero).
.globl monotonic_ms
.type monotonic_ms,@function
monotonic_ms:
    sub $24,%rsp
    mov $228,%eax
    mov $1,%edi
    mov %rsp,%rsi
    syscall
    test %rax,%rax
    js 1f
    mov 8(%rsp),%rax
    xor %edx,%edx
    mov $1000000,%ecx
    div %rcx
    imul $1000,(%rsp),%rcx
    add %rcx,%rax
    add $24,%rsp
    ret
1:  xor %eax,%eax
    add $24,%rsp
    ret
.size monotonic_ms,.-monotonic_ms

# Buffered stdout used for dumps; append_byte consumes edi (low byte).
.globl append_byte
.type append_byte,@function
append_byte:
    push %rdi
    mov out_length(%rip),%eax
    cmp $65536,%eax
    jb 1f
    call out_flush
    xor %eax,%eax
1:  pop %rdi
    lea out_buffer(%rip),%rdx
    mov %dil,(%rdx,%rax)
    inc %eax
    mov %eax,out_length(%rip)
    ret
.size append_byte,.-append_byte

.globl append_string
.type append_string,@function
append_string:
    push %rbx
    mov %rdi,%rbx
1:  movzbl (%rbx),%edi
    test %dil,%dil
    je 2f
    call append_byte
    inc %rbx
    jmp 1b
2:  pop %rbx
    ret
.size append_string,.-append_string

.globl append_number
.type append_number,@function
append_number:
    push %rbx
    sub $32,%rsp
    mov %rdi,%rax
    lea 31(%rsp),%rbx
    movb $0,(%rbx)
    mov $10,%ecx
1:  xor %edx,%edx
    div %rcx
    add $'0',%dl
    dec %rbx
    mov %dl,(%rbx)
    test %rax,%rax
    jne 1b
    mov %rbx,%rdi
    call append_string
    add $32,%rsp
    pop %rbx
    ret
.size append_number,.-append_number

.globl append_utf8
.type append_utf8,@function
append_utf8:
    push %rbx
    mov %edi,%ebx
    cmp $0x80,%ebx
    jb 4f
    cmp $0x800,%ebx
    jb 2f
    cmp $0x10000,%ebx
    jb 3f
    shr $18,%edi
    or $0xf0,%edi
    call append_byte
    mov %ebx,%edi
    shr $12,%edi
    and $0x3f,%edi
    or $0x80,%edi
    jmp 5f
3:  shr $12,%edi
    or $0xe0,%edi
5:  call append_byte
    mov %ebx,%edi
    shr $6,%edi
    and $0x3f,%edi
    or $0x80,%edi
    jmp 6f
2:  shr $6,%edi
    or $0xc0,%edi
6:  call append_byte
    mov %ebx,%edi
    and $0x3f,%edi
    or $0x80,%edi
4:  call append_byte
    pop %rbx
    ret
.size append_utf8,.-append_utf8

# Append a Unicode scalar as a valid JSON string fragment.
.globl append_json_char
.type append_json_char,@function
append_json_char:
    push %rbx
    mov %edi,%ebx
    cmp $34,%edi
    je 1f
    cmp $92,%edi
    je 1f
    cmp $32,%edi
    jb 2f
    call append_utf8
    jmp 3f
1:  mov $92,%edi
    call append_byte
    mov %ebx,%edi
    call append_byte
    jmp 3f
2:  lea json_zero_prefix(%rip),%rdi
    call append_string
    lea hex_digits(%rip),%rdx
    mov %ebx,%eax
    shr $4,%eax
    movzbl (%rdx,%rax),%edi
    call append_byte
    lea hex_digits(%rip),%rdx
    and $15,%ebx
    movzbl (%rdx,%rbx),%edi
    call append_byte
3:  pop %rbx
    ret
.size append_json_char,.-append_json_char

# Decode untrusted UTF-8 text before JSON escaping. Invalid byte sequences
# become replacement scalars, so OSC strings cannot corrupt the snapshot.
.globl append_json_cstring
.type append_json_cstring,@function
append_json_cstring:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
1:  movzbl (%rbx),%edi
    test %edi,%edi
    je 9f
    cmp $128,%edi
    jae 2f
    call append_json_char
    inc %rbx
    jmp 1b
2:  cmp $0xc2,%edi
    jb 8f
    cmp $0xf4,%edi
    ja 8f
    mov %edi,%r12d
    mov $1,%r13d
    mov $0x80,%r14d
    cmp $0xe0,%edi
    jae 3f
    and $31,%r12d
    jmp 5f
3:  inc %r13d
    mov $0x800,%r14d
    cmp $0xf0,%edi
    jae 4f
    and $15,%r12d
    jmp 5f
4:  inc %r13d
    mov $0x10000,%r14d
    and $7,%r12d
5:  lea 1(%rbx),%r15
6:  movzbl (%r15),%eax
    sub $128,%eax
    cmp $63,%eax
    ja 7f
    shl $6,%r12d
    or %eax,%r12d
    inc %r15
    dec %r13d
    jne 6b
    cmp %r14d,%r12d
    jb 8f
    cmp $0x10ffff,%r12d
    ja 8f
    mov %r12d,%eax
    sub $0xd800,%eax
    cmp $0x7ff,%eax
    jbe 8f
    mov %r12d,%edi
    call append_json_char
    mov %r15,%rbx
    jmp 1b
7:  mov %r15,%rbx
    mov $0xfffd,%edi
    call append_json_char
    jmp 1b
8:  inc %rbx
    mov $0xfffd,%edi
    call append_json_char
    jmp 1b
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.size append_json_cstring,.-append_json_cstring

.globl out_flush
.type out_flush,@function
out_flush:
    sub $8,%rsp
    mov $1,%edi
    lea out_buffer(%rip),%rsi
    mov out_length(%rip),%edx
    call write_all
    movl $0,out_length(%rip)
    test %rax,%rax
    jns 1f
    movl $1,output_error(%rip)
1:  add $8,%rsp
    ret
.size out_flush,.-out_flush

.section .rodata
json_zero_prefix: .asciz "\\u00"
hex_digits: .ascii "0123456789abcdef"
.section .bss
.align 16
out_buffer: .skip 65536
out_length: .skip 4
.globl output_error
output_error: .skip 4
.section .note.GNU-stack,"",@progbits
