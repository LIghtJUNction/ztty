# Preserve a selected ELF plugin's ordinary RUNPATH/RPATH dependencies while
# loading its pinned file descriptor. $ORIGIN is a separately pinned directory,
# not a user path interpreted as LD_PRELOAD's colon/space-separated syntax.
.section .text
.global plugin_loader_prepare,plugin_loader_environment
plugin_loader_prepare: # fd, absolute path -> directory fd / -EINVAL
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $144,%rsp
    mov %edi,%r12d
    mov %rsi,%r13
    movq $0,plugin_loader_environment(%rip)
    movq $0,pl_strtab(%rip)
    movq $0,pl_strsz(%rip)
    movq $-1,pl_runpath(%rip)
    movq $-1,pl_rpath(%rip)
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lpl_bad
    mov 48(%rsp),%r15
    cmp $64,%r15
    jb .Lpl_bad
    lea pl_header(%rip),%rsi
    mov $64,%edx
    xor %r10d,%r10d
    call pl_pread
    test %eax,%eax
    js .Lpl_bad
    lea pl_header(%rip),%rbx
    cmpl $0x464c457f,(%rbx)
    jne .Lpl_bad
    cmpw $0x0102,4(%rbx)
    jne .Lpl_bad
    cmpb $1,6(%rbx)
    jne .Lpl_bad
    cmpl $0x003e0003,16(%rbx)
    jne .Lpl_bad
    cmpl $1,20(%rbx)
    jne .Lpl_bad
    cmpw $64,52(%rbx)
    jne .Lpl_bad
    cmpw $56,54(%rbx)
    jne .Lpl_bad
    movzwl 56(%rbx),%r14d
    test %r14d,%r14d
    jz .Lpl_bad
    cmp $128,%r14d
    ja .Lpl_bad
    imul $56,%r14,%rdx
    mov 32(%rbx),%r10
    mov %r10,%rax
    add %rdx,%rax
    jc .Lpl_bad
    cmp %r15,%rax
    ja .Lpl_bad
    lea pl_phdr(%rip),%rsi
    call pl_pread
    test %eax,%eax
    js .Lpl_bad
    lea pl_phdr(%rip),%rbx
    mov %r14d,%ecx
    xor %r10d,%r10d
    xor %edx,%edx
1:  cmpl $2,(%rbx)
    jne 2f
    test %rdx,%rdx
    jnz .Lpl_bad
    mov 8(%rbx),%r10
    mov 32(%rbx),%rdx
    cmp $16,%rdx
    jb .Lpl_bad
    cmp $65536,%rdx
    ja .Lpl_bad
    test $15,%dl
    jnz .Lpl_bad
    mov %r10,%rax
    add %rdx,%rax
    jc .Lpl_bad
    cmp %r15,%rax
    ja .Lpl_bad
2:  add $56,%rbx
    dec %ecx
    jnz 1b
    test %rdx,%rdx
    jz .Lpl_bad
    mov %rdx,pl_dynamic_size(%rip)
    lea pl_dynamic(%rip),%rsi
    call pl_pread
    test %eax,%eax
    js .Lpl_bad
    lea pl_dynamic(%rip),%rbx
    mov pl_dynamic_size(%rip),%rcx
3:  mov (%rbx),%rax
    mov 8(%rbx),%rdx
    test %rax,%rax
    jz .Lpl_dynamic_end
    cmp $5,%rax
    jne 4f
    mov %rdx,pl_strtab(%rip)
4:  cmp $10,%rax
    jne 5f
    mov %rdx,pl_strsz(%rip)
5:  cmp $29,%rax
    jne 6f
    mov %rdx,pl_runpath(%rip)
6:  cmp $15,%rax
    jne 7f
    mov %rdx,pl_rpath(%rip)
7:  add $16,%rbx
    sub $16,%rcx
    jnz 3b
    jmp .Lpl_bad
.Lpl_dynamic_end:
    movb $0,pl_path(%rip)
    mov pl_runpath(%rip),%rax
    cmp $-1,%rax
    jne 8f
    mov pl_rpath(%rip),%rax
    cmp $-1,%rax
    je .Lpl_environment
8:  mov pl_strsz(%rip),%rdx
    cmp %rdx,%rax
    jae .Lpl_bad
    sub %rax,%rdx
    cmp $16385,%rdx
    jbe 9f
    mov $16385,%edx
9:  add pl_strtab(%rip),%rax
    jc .Lpl_bad
    lea pl_phdr(%rip),%rbx
    mov %r14d,%ecx
10: cmpl $1,(%rbx)
    jne 11f
    mov %rax,%r10
    sub 16(%rbx),%r10
    jc 11f
    cmp 32(%rbx),%r10
    jae 11f
    mov 32(%rbx),%r8
    sub %r10,%r8
    cmp %r8,%rdx
    cmova %r8,%rdx
    add 8(%rbx),%r10
    jc .Lpl_bad
    mov %r10,%r8
    add %rdx,%r8
    jc .Lpl_bad
    cmp %r15,%r8
    ja .Lpl_bad
    mov %rdx,pl_path_size(%rip)
    lea pl_path(%rip),%rsi
    call pl_pread
    test %eax,%eax
    js .Lpl_bad
    lea pl_path(%rip),%rbx
    mov pl_path_size(%rip),%rcx
12: cmpb $0,(%rbx)
    je .Lpl_environment
    inc %rbx
    dec %rcx
    jnz 12b
    jmp .Lpl_bad
11: add $56,%rbx
    dec %ecx
    jnz 10b
    jmp .Lpl_bad
.Lpl_environment:
    xor %r14d,%r14d
    mov process_env(%rip),%rbx
    mov $8192,%r15d
13: mov (%rbx),%rdi
    test %rdi,%rdi
    jz 15f
    lea pl_env_prefix(%rip),%rsi
    mov $16,%ecx
    repe cmpsb
    jne 14f
    mov %rdi,%r14
    mov %rdi,%rsi
    xor %ecx,%ecx
16: cmpb $0,(%rsi)
    je 15f
    inc %rsi
    inc %ecx
    cmp $32768,%ecx
    ja .Lpl_bad
    jmp 16b
14: add $8,%rbx
    dec %r15d
    jnz 13b
    jmp .Lpl_bad
15: lea pl_env_buffer(%rip),%rdi
    lea pl_env_prefix(%rip),%rsi
    mov $16,%ecx
    rep movsb
    lea pl_env_buffer+65535(%rip),%r15
    cmpq $-1,pl_runpath(%rip)
    je .Lpl_rpath_first
    mov %r14,%rsi
    call pl_append_plain
    test %eax,%eax
    js .Lpl_bad
    call pl_separator
    lea pl_path(%rip),%rsi
    call pl_append_origin
    test %eax,%eax
    js .Lpl_bad
    jmp .Lpl_environment_done
.Lpl_rpath_first:
    lea pl_path(%rip),%rsi
    call pl_append_origin
    test %eax,%eax
    js .Lpl_bad
    call pl_separator
    mov %r14,%rsi
    call pl_append_plain
    test %eax,%eax
    js .Lpl_bad
.Lpl_environment_done:
    # A separator was only a join, not an added current-directory search entry.
    lea pl_env_buffer+16(%rip),%rax
    cmp %rax,%rdi
    je 18f
    cmpb $':',-1(%rdi)
    jne 17f
    # Preserve an explicit trailing colon in either source. Remove only a
    # separator inserted when the following source was absent.
    cmpq $-1,pl_runpath(%rip)
    je 19f
    cmpb $0,pl_path(%rip)
    jne 17f
    jmp 20f
19: test %r14,%r14
    jz 20f
    cmpb $0,(%r14)
    jne 17f
20: dec %rdi
17: movb $0,(%rdi)
    lea pl_env_buffer(%rip),%rax
    mov %rax,plugin_loader_environment(%rip)
18: # Pin the original directory, including paths with spaces and colons.
    lea pl_directory(%rip),%rdi
    xor %ecx,%ecx
    xor %edx,%edx
21: movzbl (%r13,%rcx),%eax
    test %al,%al
    jz 23f
    cmp $4096,%ecx
    jae .Lpl_bad
    mov %al,(%rdi,%rcx)
    cmp $'/',%al
    jne 22f
    mov %ecx,%edx
22: inc %ecx
    jmp 21b
23: test %edx,%edx
    jnz 24f
    mov $1,%edx
24: movb $0,(%rdi,%rdx)
    mov %rdi,%rsi
    mov $-100,%edi
    mov $0x90000,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    jmp .Lpl_return
.Lpl_bad:
    mov $-22,%eax
.Lpl_return:
    add $144,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

pl_pread: # r12 fd, rsi buffer, rdx count, r10 offset; bounds checked by caller
1:  test %rdx,%rdx
    jz 3f
    mov %r12d,%edi
    mov $17,%eax
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 2f
    add %rax,%rsi
    add %rax,%r10
    sub %rax,%rdx
    jmp 1b
2:  mov $-22,%eax
    ret
3:  xor %eax,%eax
    ret

pl_separator:
    lea pl_env_buffer+16(%rip),%rax
    cmp %rax,%rdi
    je 1f
    cmp %r15,%rdi
    jae 1f
    movb $':',(%rdi)
    inc %rdi
1:  ret
pl_append_plain:
    test %rsi,%rsi
    jz 3f
1:  movzbl (%rsi),%eax
    test %al,%al
    jz 3f
    cmp %r15,%rdi
    jae 2f
    stosb
    inc %rsi
    jmp 1b
2:  mov $-22,%eax
    ret
3:  xor %eax,%eax
    ret
pl_append_origin:
1:  movzbl (%rsi),%eax
    test %al,%al
    jz 5f
    cmp $'$',%al
    jne 3f
    cmpl $0x49524f24,(%rsi)
    jne 2f
    cmpl $0x4e494749,3(%rsi)
    jne 3f
    add $7,%rsi
    jmp 6f
2:  cmpl $0x524f7b24,(%rsi)
    jne 3f
    cmpl $0x4e494749,4(%rsi)
    jne 3f
    cmpb $'}',8(%rsi)
    jne 3f
    add $9,%rsi
6:  lea 15(%rdi),%rax
    cmp %r15,%rax
    ja 4f
    movabs $0x65732f636f72702f,%rax
    stosq
    movl $0x662f666c,(%rdi)
    movw $0x2f64,4(%rdi)
    movb $'5',6(%rdi)
    add $7,%rdi
    jmp 1b
3:  cmp %r15,%rdi
    jae 4f
    stosb
    inc %rsi
    jmp 1b
4:  mov $-22,%eax
    ret
5:  xor %eax,%eax
    ret

.section .rodata
pl_env_prefix: .asciz "LD_LIBRARY_PATH="
.section .bss
.balign 8
plugin_loader_environment: .skip 8
pl_dynamic_size: .skip 8
pl_path_size: .skip 8
pl_strtab: .skip 8
pl_strsz: .skip 8
pl_runpath: .skip 8
pl_rpath: .skip 8
pl_header: .skip 64
pl_phdr: .skip 7168
pl_dynamic: .skip 65536
pl_path: .skip 16393
pl_env_buffer: .skip 65536
pl_directory: .skip 4097
.section .note.GNU-stack,"",@progbits
