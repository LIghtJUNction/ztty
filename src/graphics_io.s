# Kitty external transports pin an inode with O_PATH before opening it for
# I/O. Only regular files are read; device/proc/sys paths never reach read().
.include "graphics.inc"
.section .text
.global gfx_external_read
gfx_external_read:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdx,%r12
    mov $-1,%r13d
    mov $-1,%r14d
    movq $-9,(%rsp)
    mov gfx_cmd+GC_t(%rip),%ebx
    cmp $'f',%ebx
    je 1f
    cmp $'t',%ebx
    je 1f
    cmp $'s',%ebx
    jne .Lgio_close
1:  cmp $5464,%rsi
    ja .Lgio_close
    lea gi_name(%rip),%rdx
    mov $4095,%ecx
    xor %r8d,%r8d
    call gfx_base64
    test %rax,%rax
    jle .Lgio_close
    mov %rax,%r15
    lea gi_name(%rip),%rdi
    xor %ecx,%ecx
2:  cmpb $0,(%rdi,%rcx)
    je .Lgio_close
    inc %rcx
    cmp %r15,%rcx
    jb 2b
    movb $0,(%rdi,%r15)
    cmp $'s',%ebx
    je .Lgio_shm
    cmpb $'/',(%rdi)
    jne .Lgio_close
    mov %rdi,%rsi
    lea gi_path(%rip),%rdi
    lea 1(%r15),%rcx
    rep movsb
    jmp .Lgio_path_ready
.Lgio_shm:
    mov %rdi,%rsi
    cmpb $'/',(%rsi)
    jne 3f
    inc %rsi
    dec %r15
3:  test %r15,%r15
    jz .Lgio_close
    cmp $255,%r15
    ja .Lgio_close
    cmpb $'.',(%rsi)
    jne 4f
    cmp $1,%r15
    je .Lgio_close
    cmp $2,%r15
    jne 4f
    cmpb $'.',1(%rsi)
    je .Lgio_close
4:  xor %ecx,%ecx
5:  cmpb $'/',(%rsi,%rcx)
    je .Lgio_close
    inc %rcx
    cmp %r15,%rcx
    jb 5b
    lea gi_path(%rip),%rdi
    movabs $0x6d68732f7665642f,%rax
    mov %rax,(%rdi)
    movb $'/',8(%rdi)
    add $9,%rdi
    lea 1(%r15),%rcx
    rep movsb
.Lgio_path_ready:
    lea gi_path(%rip),%rdi
    call gi_sensitive
    test %eax,%eax
    jnz .Lgio_close
    mov $-100,%edi
    lea gi_path(%rip),%rsi
    mov $0x280000,%edx
    cmp $'s',%ebx
    jne 6f
    or $0x20000,%edx
6:  xor %r10d,%r10d
    mov $257,%eax
    syscall
    test %rax,%rax
    js .Lgio_close
    mov %eax,%r13d
    mov %eax,%edi
    lea gi_stat(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lgio_close
    mov gi_stat+24(%rip),%eax
    and $0xf000,%eax
    cmp $0x8000,%eax
    jne .Lgio_close
    cmpq $0,gi_stat+48(%rip)
    jl .Lgio_close
    lea gi_descriptor(%rip),%rdi
    lea gi_proc_prefix(%rip),%rsi
    mov $14,%ecx
    rep movsb
    mov %rdi,%rsi
    mov %r13d,%edi
    call gfx_decimal
    movb $0,(%rax)
    lea gi_descriptor(%rip),%rdi
    lea gi_resolved(%rip),%rsi
    mov $4096,%edx
    mov $89,%eax
    syscall
    test %rax,%rax
    jle .Lgio_close
    cmp $4096,%rax
    jae .Lgio_close
    lea gi_resolved(%rip),%rdi
    movb $0,(%rdi,%rax)
    call gi_sensitive
    test %eax,%eax
    jnz .Lgio_close
    mov gi_stat+48(%rip),%rax
    mov gfx_cmd+GC_O(%rip),%edx
    sub %rdx,%rax
    jc .Lgio_close
    mov gfx_cmd+GC_S(%rip),%r15d
    test %r15,%r15
    jnz 7f
    mov %rax,%r15
7:  cmp %rax,%r15
    ja .Lgio_close
    cmp $G_MAX_TRANSFER,%r15
    ja .Lgio_close
    mov $-100,%edi
    lea gi_descriptor(%rip),%rsi
    mov $0x80800,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    test %rax,%rax
    js .Lgio_close
    mov %eax,%r14d
    mov %eax,%edi
    lea gi_check(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lgio_close
    call gi_same
    test %eax,%eax
    jz .Lgio_close
    xor %ebx,%ebx
    movl $0,8(%rsp)
.Lgio_read:
    cmp %r15,%rbx
    jae .Lgio_read_done
    mov %r14d,%edi
    lea (%r12,%rbx),%rsi
    mov %r15,%rdx
    sub %rbx,%rdx
    cmp $65536,%rdx
    jbe 8f
    mov $65536,%edx
8:  mov gfx_cmd+GC_O(%rip),%r10d
    add %rbx,%r10
    mov $17,%eax
    syscall
    test %rax,%rax
    jg 9f
    cmp $-4,%rax
    jne .Lgio_close
    incl 8(%rsp)
    cmpl $32,8(%rsp)
    ja .Lgio_close
    jmp .Lgio_read
9:  add %rax,%rbx
    jmp .Lgio_read
.Lgio_read_done:
    mov %r15,(%rsp)
    cmpl $'t',gfx_cmd+GC_t(%rip)
    je .Lgio_temp_cleanup
    cmpl $'s',gfx_cmd+GC_t(%rip)
    jne .Lgio_close
    call gi_unlink_shm
    jmp .Lgio_close
.Lgio_temp_cleanup:
    call gi_unlink_temp
.Lgio_close:
    test %r14d,%r14d
    js 1f
    mov %r14d,%edi
    mov $3,%eax
    syscall
1:  test %r13d,%r13d
    js 2f
    mov %r13d,%edi
    mov $3,%eax
    syscall
2:  mov (%rsp),%rax
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Returns one for sensitive path roots, zero for ordinary files/dev-shm.
gi_sensitive:
    cmpl $0x6f72702f,(%rdi)
    jne 2f
    cmpb $'c',4(%rdi)
    jne 4f
    cmpb $0,5(%rdi)
    je 9f
    cmpb $'/',5(%rdi)
    je 9f
    jmp 4f
2:  cmpl $0x7379732f,(%rdi)
    jne 3f
    cmpb $0,4(%rdi)
    je 9f
    cmpb $'/',4(%rdi)
    je 9f
    jmp 4f
3:  cmpl $0x7665642f,(%rdi)
    jne 4f
    cmpb $0,4(%rdi)
    je 9f
    cmpb $'/',4(%rdi)
    jne 4f
    cmpl $0x6d68732f,4(%rdi)
    jne 9f
    cmpb $'/',8(%rdi)
    jne 9f
4:  xor %eax,%eax
    ret
9:  mov $1,%eax
    ret
gi_same:
    mov gi_stat(%rip),%rax
    cmp gi_check(%rip),%rax
    jne 1f
    mov gi_stat+8(%rip),%rax
    cmp gi_check+8(%rip),%rax
    jne 1f
    mov gi_check+24(%rip),%eax
    and $0xf000,%eax
    cmp $0x8000,%eax
    sete %al
    movzbl %al,%eax
    ret
1:  xor %eax,%eax
    ret

# Shared-memory unlink requires the same user and the still-matching name.
gi_unlink_shm:
    push %rbx
    mov $107,%eax
    syscall
    cmp gi_stat+28(%rip),%eax
    jne 3f
    mov $-100,%edi
    lea gi_path(%rip),%rsi
    lea gi_check(%rip),%rdx
    mov $0x100,%r10d
    mov $262,%eax
    syscall
    test %rax,%rax
    js 3f
    call gi_same
    test %eax,%eax
    jz 3f
    mov $-100,%edi
    lea gi_path(%rip),%rsi
    xor %edx,%edx
    mov $263,%eax
    syscall
3:  pop %rbx
    ret

# A temporary file is unlinked only in a protected temp directory with a
# protocol marker in its leaf name. Symlinks and unrelated files remain.
gi_unlink_temp:
    push %rbx
    push %r12
    push %r13
    lea gi_path(%rip),%rdi
    lea gi_resolved(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Ltemp_done
    lea gi_path(%rip),%rbx
    xor %r12d,%r12d
    xor %ecx,%ecx
1:  movzbl (%rbx,%rcx),%eax
    test %eax,%eax
    jz 2f
    cmp $'/',%eax
    jne 11f
    lea (%rbx,%rcx),%r12
11: inc %ecx
    jmp 1b
2:  test %r12,%r12
    jz .Ltemp_done
    lea 1(%r12),%r13
    mov %r13,%rdi
3:  cmpb $0,(%rdi)
    je .Ltemp_done
    xor %ecx,%ecx
    lea gi_temp_marker(%rip),%rdx
4:  movzbl (%rdx,%rcx),%eax
    test %eax,%eax
    jz 5f
    cmp (%rdi,%rcx),%al
    jne 41f
    inc %ecx
    jmp 4b
41: inc %rdi
    jmp 3b
5:  cmpl $0x706d742f,(%rbx)
    jne 6f
    cmpb $'/',4(%rbx)
    je .Ltemp_parent
6:  movabs $0x706d742f7261762f,%rax
    cmp (%rbx),%rax
    jne 7f
    cmpb $'/',8(%rbx)
    je .Ltemp_parent
7:  movabs $0x6d68732f7665642f,%rax
    cmp (%rbx),%rax
    jne 8f
    cmpb $'/',8(%rbx)
    je .Ltemp_parent
8:  lea gi_tmpdir(%rip),%rdi
    call env_get
    test %rax,%rax
    jz .Ltemp_done
    cmpb $'/',(%rax)
    jne .Ltemp_done
    xor %ecx,%ecx
9:  movzbl (%rax,%rcx),%edx
    test %edx,%edx
    jz 91f
    cmp (%rbx,%rcx),%dl
    jne .Ltemp_done
    inc %ecx
    cmp $4095,%ecx
    jb 9b
    jmp .Ltemp_done
91: cmpb $'/',(%rbx,%rcx)
    jne .Ltemp_done
.Ltemp_parent:
    movb $0,(%r12)
    mov $-100,%edi
    mov %rbx,%rsi
    mov $0x2b0000,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    movb $'/',(%r12)
    test %rax,%rax
    js .Ltemp_done
    mov %eax,%ebx
    mov %eax,%edi
    lea gi_directory(%rip),%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Ltemp_close
    mov $107,%eax
    syscall
    cmp gi_stat+28(%rip),%eax
    jne .Ltemp_close
    cmpq $1,gi_stat+16(%rip)
    jne .Ltemp_close
    cmp gi_directory+28(%rip),%eax
    jne 1f
    testl $0x3f,gi_directory+24(%rip)
    jz 2f
1:  cmpl $0,gi_directory+28(%rip)
    jne .Ltemp_close
    testl $0x200,gi_directory+24(%rip)
    jz .Ltemp_close
2:  mov %ebx,%edi
    mov %r13,%rsi
    lea gi_check(%rip),%rdx
    mov $0x100,%r10d
    mov $262,%eax
    syscall
    test %rax,%rax
    js .Ltemp_close
    call gi_same
    test %eax,%eax
    jz .Ltemp_close
    mov %ebx,%edi
    mov %r13,%rsi
    xor %edx,%edx
    mov $263,%eax
    syscall
.Ltemp_close:
    mov %ebx,%edi
    mov $3,%eax
    syscall
.Ltemp_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
gi_proc_prefix: .ascii "/proc/self/fd/"
gi_temp_marker: .asciz "tty-graphics-protocol"
gi_tmpdir: .asciz "TMPDIR"
.section .bss
.balign 16
gi_name: .skip 4096
gi_path: .skip 4096
gi_resolved: .skip 4096
gi_descriptor: .skip 64
gi_stat: .skip 144
gi_check: .skip 144
gi_directory: .skip 144
.section .note.GNU-stack,"",@progbits
