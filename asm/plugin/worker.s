# A disposable assembly-only plugin worker. It has no DT_NEEDED entries. The
# system ELF interpreter maps only the explicitly selected library and whatever
# that library itself requires. No plugin is mapped into the terminal process.
.section .text
.global plugin_worker_start
plugin_worker_start:
    xor %ebp,%ebp
    cld
    mov %rsp,pw_stack(%rip)
    mov %rdx,pw_rtld_fini(%rip)
    and $-16,%rsp
    lea pw_libc_start(%rip),%rdi
    call pw_find_symbol
    test %rax,%rax
    jz 1f
    lea pw_main(%rip),%rdi
    mov pw_stack(%rip),%rcx
    mov (%rcx),%rsi
    lea 8(%rcx),%rdx
    xor %ecx,%ecx
    xor %r8d,%r8d
    mov pw_rtld_fini(%rip),%r9
    sub $16,%rsp
    mov pw_stack(%rip),%r10
    mov %r10,(%rsp)
    call *%rax
    ud2
1:  mov pw_stack(%rip),%rax
    mov (%rax),%rdi
    lea 8(%rax),%rsi
    call pw_main
    mov %eax,%edi
    mov $231,%eax
    syscall
    ud2

pw_main:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    mov $3,%edi
    mov $3,%eax
    syscall
    mov $4,%edi
    mov $3,%eax
    syscall
    mov $5,%edi
    mov $3,%eax
    syscall
    cmp $3,%r12
    jne .Lpw_request_bad
    mov 16(%r13),%rdi
    call pw_uint
    test %eax,%eax
    jle .Lpw_request_bad
    mov %eax,%ebx
    mov $110,%eax
    syscall
    cmp %ebx,%eax
    jne .Lpw_request_bad
    mov 8(%r13),%rax
    cmpb $'1',(%rax)
    sete %al
    movzbl %al,%eax
    mov %eax,pw_run(%rip)
    lea pw_input_header(%rip),%rsi
    mov $8,%edx
    call pw_read
    test %eax,%eax
    js .Lpw_request_bad
    cmpl $0x3150545a,pw_input_header(%rip)
    jne .Lpw_request_bad
    mov pw_input_header+4(%rip),%edx
    cmp $1048576,%edx
    ja .Lpw_request_bad
    mov %edx,pw_input_size(%rip)
    lea pw_input(%rip),%rsi
    call pw_read
    test %eax,%eax
    js .Lpw_request_bad
    lea pw_input(%rip),%rdi
    mov pw_input_size(%rip),%esi
    call pw_utf8
    test %eax,%eax
    js .Lpw_request_bad
    lea pw_entry_name(%rip),%rdi
    call pw_find_symbol
    test %rax,%rax
    jz .Lpw_load_bad
    call *%rax
    test %rax,%rax
    jz .Lpw_load_bad
    test $7,%al
    jnz .Lpw_load_bad
    mov %rax,%rbx
    movabs $0x315f4e4947554c50,%rdx
    cmp (%rbx),%rdx
    jne .Lpw_load_bad
    cmpw $1,8(%rbx)
    jne .Lpw_load_bad
    cmpl $56,12(%rbx)
    jb .Lpw_load_bad
    testl $1,28(%rbx)
    jz .Lpw_load_bad
    cmpq $0,48(%rbx)
    je .Lpw_load_bad
    mov %rbx,pw_descriptor(%rip)
    mov 32(%rbx),%r12d
    test %r12d,%r12d
    jz .Lpw_interface_bad
    cmp $4096,%r12d
    ja .Lpw_interface_bad
    mov 40(%rbx),%r13
    test %r13,%r13
    jz .Lpw_interface_bad
    test $7,%r13b
    jnz .Lpw_interface_bad
1:  mov (%r13),%r14
    test %r14,%r14
    jz .Lpw_interface_bad
    test $7,%r14b
    jnz .Lpw_interface_bad
    cmpl $56,(%r14)
    jb .Lpw_interface_bad
    cmpq $pw_id_end-pw_id,16(%r14)
    jne 2f
    mov 8(%r14),%rdi
    lea pw_id(%rip),%rsi
    mov $pw_id_end-pw_id,%ecx
    repe cmpsb
    je 3f
2:  add $8,%r13
    dec %r12d
    jnz 1b
    jmp .Lpw_interface_bad
3:  cmpl $1,4(%r14)
    jne .Lpw_interface_bad
    cmpl $1,24(%r14)
    jne .Lpw_interface_bad
    mov 32(%r14),%r15
    test %r15,%r15
    jz .Lpw_interface_bad
    test $7,%r15b
    jnz .Lpw_interface_bad
    cmpq $pw_signature_end-pw_signature,8(%r15)
    jne .Lpw_interface_bad
    mov (%r15),%rdi
    lea pw_signature(%rip),%rsi
    mov $pw_signature_end-pw_signature,%ecx
    repe cmpsb
    jne .Lpw_interface_bad
    cmpq $0,16(%r15)
    je .Lpw_interface_bad
    cmpq $0,40(%r14)
    je .Lpw_interface_bad
    cmpq $0,48(%r14)
    je .Lpw_interface_bad
    lea pw_object(%rip),%rdi
    call *40(%r14)
    test %eax,%eax
    jne .Lpw_interface_bad
    mov pw_object(%rip),%rdi
    test %rdi,%rdi
    jz .Lpw_interface_bad
    cmpl $0,pw_run(%rip)
    je .Lpw_destroy
    lea pw_input(%rip),%rax
    mov %rax,pw_args(%rip)
    mov pw_input_size(%rip),%eax
    mov %rax,pw_args+8(%rip)
    lea pw_output(%rip),%rax
    mov %rax,pw_args+16(%rip)
    movq $1048576,pw_args+24(%rip)
    lea pw_args(%rip),%rsi
    lea pw_output_size(%rip),%rdx
    call *16(%r15)
    test %eax,%eax
    jne .Lpw_method_bad
    cmpq $1048576,pw_output_size(%rip)
    ja .Lpw_output_large
    lea pw_output(%rip),%rdi
    mov pw_output_size(%rip),%rsi
    call pw_utf8
    test %eax,%eax
    js .Lpw_output_utf8
    jmp .Lpw_destroy
.Lpw_method_bad:
    lea pw_failed(%rip),%rdx
    cmp $-5,%eax
    jne 4f
    lea pw_panicked(%rip),%rdx
4:  mov %rdx,pw_failure(%rip)
    jmp .Lpw_destroy
.Lpw_output_large:
    lea pw_large(%rip),%rax
    mov %rax,pw_failure(%rip)
    jmp .Lpw_destroy
.Lpw_output_utf8:
    lea pw_bad_utf8(%rip),%rax
    mov %rax,pw_failure(%rip)
.Lpw_destroy:
    mov pw_object(%rip),%rdi
    call *48(%r14)
    test %eax,%eax
    jne .Lpw_unload_bad
    mov pw_descriptor(%rip),%rbx
    call *48(%rbx)
    test %eax,%eax
    jne .Lpw_unload_bad
    mov pw_failure(%rip),%rdi
    test %rdi,%rdi
    jnz .Lpw_error
    cmpl $0,pw_run(%rip)
    jne .Lpw_success
    lea pw_output(%rip),%r15
    lea pw_metadata(%rip),%rsi
    call pw_append
    mov 16(%rbx),%eax
    call pw_number
    movb $',',(%r15)
    inc %r15
    mov 20(%rbx),%eax
    call pw_number
    movb $',',(%r15)
    inc %r15
    mov 24(%rbx),%eax
    call pw_number
    lea pw_metadata_end(%rip),%rsi
    call pw_append
    lea pw_output(%rip),%rax
    sub %rax,%r15
    mov %r15,pw_output_size(%rip)
.Lpw_success:
    movl $0,pw_header+4(%rip)
    lea pw_output(%rip),%r12
    mov pw_output_size(%rip),%r13
    jmp .Lpw_respond
.Lpw_request_bad:
    lea pw_invalid_request(%rip),%rdi
    jmp .Lpw_error
.Lpw_load_bad:
    lea pw_load_error(%rip),%rdi
    jmp .Lpw_error
.Lpw_interface_bad:
    lea pw_interface_error(%rip),%rdi
    jmp .Lpw_error
.Lpw_unload_bad:
    lea pw_unload_error(%rip),%rdi
.Lpw_error:
    movl $1,pw_header+4(%rip)
    mov %rdi,%r12
    xor %r13d,%r13d
1:  cmpb $0,(%r12,%r13)
    je .Lpw_respond
    inc %r13
    jmp 1b
.Lpw_respond:
    mov %r13d,pw_header+8(%rip)
    lea pw_header(%rip),%rsi
    mov $12,%edx
    call pw_write
    test %eax,%eax
    js .Lpw_main_bad
    mov %r12,%rsi
    mov %r13,%rdx
    call pw_write
    test %eax,%eax
    js .Lpw_main_bad
    xor %eax,%eax
    jmp .Lpw_main_return
.Lpw_main_bad:
    mov $1,%eax
.Lpw_main_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

pw_read:
    test %rdx,%rdx
    jz 3f
1:  xor %eax,%eax
    xor %edi,%edi
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 4f
    add %rax,%rsi
    sub %rax,%rdx
    jnz 1b
3:  xor %eax,%eax
    ret
4:  mov $-5,%eax
    ret
pw_write:
    test %rdx,%rdx
    jz 3f
1:  mov $1,%eax
    mov $1,%edi
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jle 4f
    add %rax,%rsi
    sub %rax,%rdx
    jnz 1b
3:  xor %eax,%eax
    ret
4:  mov $-5,%eax
    ret
pw_uint:
    xor %eax,%eax
1:  movzbl (%rdi),%edx
    test %edx,%edx
    jz 3f
    sub $'0',%edx
    cmp $9,%edx
    ja 2f
    cmp $214748364,%eax
    ja 2f
    imul $10,%eax,%eax
    add %edx,%eax
    test %eax,%eax
    js 2f
    inc %rdi
    jmp 1b
2:  mov $-1,%eax
3:  ret
pw_append:
1:  lodsb
    test %al,%al
    jz 2f
    mov %al,(%r15)
    inc %r15
    jmp 1b
2:  ret
pw_number:
    sub $24,%rsp
    lea 24(%rsp),%r8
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
    mov (%r8),%al
    mov %al,(%r15)
    inc %r8
    inc %r15
    jmp 2b
3:  add $24,%rsp
    ret

# Strict UTF8 including embedded NUL (a text transform operates on Rust strings).
pw_utf8:
    lea (%rdi,%rsi),%rsi
1:  cmp %rsi,%rdi
    jae 7f
    movzbl (%rdi),%eax
    inc %rdi
    cmp $128,%eax
    jb 1b
    cmp $0xc2,%eax
    jb 8f
    cmp $0xf4,%eax
    ja 8f
    mov %eax,%r8d
    mov $1,%ecx
    cmp $0xe0,%eax
    jb 2f
    inc %ecx
    cmp $0xf0,%eax
    jb 2f
    inc %ecx
2:  lea (%rdi,%rcx),%rdx
    cmp %rsi,%rdx
    ja 8f
    movzbl (%rdi),%eax
    cmp $0xe0,%r8d
    jne 3f
    cmp $0xa0,%eax
    jb 8f
3:  cmp $0xed,%r8d
    jne 4f
    cmp $0xa0,%eax
    jae 8f
4:  cmp $0xf0,%r8d
    jne 5f
    cmp $0x90,%eax
    jb 8f
5:  cmp $0xf4,%r8d
    jne 6f
    cmp $0x90,%eax
    jae 8f
6:  movzbl (%rdi),%eax
    sub $0x80,%eax
    cmp $63,%eax
    ja 8f
    inc %rdi
    dec %ecx
    jnz 6b
    jmp 1b
7:  xor %eax,%eax
    ret
8:  mov $-22,%eax
    ret

# Resolve a symbol using the ELF loader's public DT_DEBUG/link_map metadata.
# GNU/SysV hash tables avoid scanning unrelated executable memory.
pw_find_symbol:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    mov %rdi,%r12
    mov $5381,%eax
1:  movzbl (%rdi),%edx
    test %edx,%edx
    jz 2f
    imul $33,%eax,%eax
    add %edx,%eax
    inc %rdi
    jmp 1b
2:  mov %eax,24(%rsp)
    lea _DYNAMIC(%rip),%rbx
3:  mov (%rbx),%rax
    test %rax,%rax
    jz .Lpw_symbol_missing
    cmp $21,%rax
    je 4f
    add $16,%rbx
    jmp 3b
4:  mov 8(%rbx),%rax
    test %rax,%rax
    jz .Lpw_symbol_missing
    mov 8(%rax),%rbx
    mov $4096,%r15d
.Lpw_map:
    test %rbx,%rbx
    jz .Lpw_symbol_missing
    dec %r15d
    jz .Lpw_symbol_missing
    mov 16(%rbx),%rdx
    movq $0,(%rsp)
    movq $0,8(%rsp)
    movq $0,16(%rsp)
    xor %r13d,%r13d
    xor %r14d,%r14d
    mov $4096,%ecx
.Lpw_dynamic:
    dec %ecx
    jz .Lpw_next_map
    mov (%rdx),%rax
    test %rax,%rax
    jz .Lpw_hash
    mov 8(%rdx),%r8
    cmp (%rbx),%r8
    jae 5f
    add (%rbx),%r8
5:  cmp $5,%rax
    je .Lpw_strtab
    cmp $6,%rax
    je .Lpw_symtab
    cmp $4,%rax
    je .Lpw_sysv
    cmp $0x6ffffef5,%rax
    jne 6f
    mov %r8,(%rsp)
    jmp 6f
.Lpw_strtab:
    mov %r8,%r13
    jmp 6f
.Lpw_symtab:
    mov %r8,%r14
    jmp 6f
.Lpw_sysv:
    mov %r8,8(%rsp)
6:  add $16,%rdx
    jmp .Lpw_dynamic
.Lpw_hash:
    test %r13,%r13
    jz .Lpw_next_map
    test %r14,%r14
    jz .Lpw_next_map
    mov (%rsp),%rdx
    test %rdx,%rdx
    jz .Lpw_sysv_scan
    mov (%rdx),%ecx
    test %ecx,%ecx
    jz .Lpw_next_map
    cmp $1048576,%ecx
    ja .Lpw_next_map
    mov 8(%rdx),%eax
    cmp $1048576,%eax
    ja .Lpw_next_map
    lea 16(%rdx,%rax,8),%r8
    mov %rdx,16(%rsp)
    mov 24(%rsp),%eax
    xor %edx,%edx
    div %ecx
    mov (%r8,%rdx,4),%r9d
    mov 16(%rsp),%rdx
    cmp 4(%rdx),%r9d
    jb .Lpw_next_map
    lea (%r8,%rcx,4),%r10
    mov %r9d,%eax
    sub 4(%rdx),%eax
    lea (%r10,%rax,4),%r10
.Lpw_gnu_chain:
    cmp $2097152,%r9d
    jae .Lpw_next_map
    mov (%r10),%eax
    mov 24(%rsp),%edx
    or $1,%eax
    or $1,%edx
    cmp %edx,%eax
    jne 7f
    call pw_symbol_equal
    test %rax,%rax
    jnz .Lpw_symbol_return
7:  testl $1,(%r10)
    jnz .Lpw_next_map
    add $4,%r10
    inc %r9d
    jmp .Lpw_gnu_chain
.Lpw_sysv_scan:
    mov 8(%rsp),%rdx
    test %rdx,%rdx
    jz .Lpw_next_map
    mov 4(%rdx),%r10d
    cmp $2097152,%r10d
    ja .Lpw_next_map
    mov $1,%r9d
8:  cmp %r10d,%r9d
    jae .Lpw_next_map
    call pw_symbol_equal
    test %rax,%rax
    jnz .Lpw_symbol_return
    inc %r9d
    jmp 8b
.Lpw_next_map:
    mov 24(%rbx),%rbx
    jmp .Lpw_map
.Lpw_symbol_missing:
    xor %eax,%eax
.Lpw_symbol_return:
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
pw_symbol_equal: # index r9; preserves the map/hash iteration registers
    imul $24,%r9,%rdx
    add %r14,%rdx
    cmpw $0,6(%rdx)
    je 4f
    movzbl 4(%rdx),%eax
    and $15,%eax
    cmp $2,%eax
    jne 4f
    mov (%rdx),%eax
    lea (%r13,%rax),%rdi
    mov %r12,%rsi
1:  movzbl (%rdi),%eax
    cmpb (%rsi),%al
    jne 4f
    test %al,%al
    jz 2f
    inc %rdi
    inc %rsi
    jmp 1b
2:  mov 8(%rdx),%rax
    add (%rbx),%rax
    ret
4:  xor %eax,%eax
    ret

.section .rodata
pw_libc_start: .asciz "__libc_start_main"
pw_entry_name: .asciz "zplugin_entry_v1"
pw_id: .ascii "dev.project-z.ztty.text"
pw_id_end:
pw_signature: .ascii "v1:transform:mut(utf8,bytes_mut)->result<u64>"
pw_signature_end:
pw_metadata: .asciz "{\"interface\":\"dev.project-z.ztty.text\",\"interface_version\":1,\"plugin_version\":["
pw_metadata_end: .asciz "],\"unloaded\":true}\n"
pw_invalid_request: .asciz "invalid extension request"
pw_load_error: .asciz "cannot load extension"
pw_interface_error: .asciz "extension interface rejected"
pw_unload_error: .asciz "extension refused unload"
pw_failed: .asciz "extension failed"
pw_panicked: .asciz "extension failed: Panicked"
pw_large: .asciz "extension output exceeds 1 MiB"
pw_bad_utf8: .asciz "extension returned invalid UTF-8"
.section .data
pw_header: .long 0x3150545a,0,0
.section .bss
.balign 16
pw_stack: .skip 8
pw_rtld_fini: .skip 8
pw_descriptor: .skip 8
pw_failure: .skip 8
pw_object: .skip 8
pw_output_size: .skip 8
pw_args: .skip 32
pw_run: .skip 4
pw_input_size: .skip 4
pw_input_header: .skip 8
pw_input: .skip 1048576
pw_output: .skip 1048576
.section .note.GNU-stack,"",@progbits
