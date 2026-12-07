.pushsection .ztty.optional_text,"ax",@progbits
.Lr_select_family:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $1824,%rsp
    lea .Lr_family(%rip),%r12
    mov %rsp,%r15
    xor %r13d,%r13d
.Lr_select_next:
    movzbl (%r12),%eax
    test %eax,%eax
    jz .Lr_select_scan
    inc %r12
    cmp $32,%eax
    je .Lr_select_next
    cmp $9,%eax
    je .Lr_select_next
    cmp $44,%eax
    je .Lr_select_next
    dec %r12
    mov %r15,%r14
.Lr_select_copy:
    movzbl (%r12),%eax
    test %eax,%eax
    jz .Lr_select_trim
    inc %r12
    cmp $44,%eax
    je .Lr_select_trim
    mov %al,(%r15)
    inc %r15
    jmp .Lr_select_copy
.Lr_select_trim:
    cmp %r14,%r15
    je .Lr_select_next
    movzbl -1(%r15),%eax
    cmp $32,%eax
    je .Lr_select_trim_one
    cmp $9,%eax
    jne .Lr_select_token
.Lr_select_trim_one:
    dec %r15
    jmp .Lr_select_trim
.Lr_select_token:
    movb $0,(%r15)
    inc %r15
    mov %r14,%rdi
    lea .Lr_monospace(%rip),%rsi
    mov $10,%ecx
    repe cmpsb
    je .Lr_select_scan
    mov %r14,256(%rsp,%r13,8)
    inc %r13d
    jmp .Lr_select_next
.Lr_select_scan:
    xor %r14d,%r14d
    test %r13d,%r13d
    jz .Lr_select_missing
    call .Lr_catalog_init
    lea 256(%rsp),%r12
    xor %ebx,%ebx
.Lr_select_catalog:
    cmp .Lr_catalog_count(%rip),%ebx
    jae .Lr_select_paths
    lea .Lr_catalog_offsets(%rip),%rax
    mov (%rax,%rbx,4),%eax
    lea .Lr_catalog(%rip),%r15
    add %rax,%r15
    lea 1312(%rsp),%rdi
    xor %eax,%eax
    mov $64,%ecx
    rep stosq
.Lr_select_probe:
    mov %r15,%rdi
    mov %r12,%rsi
    mov %r13d,%edx
    lea 1312(%rsp),%rcx
    call .Lr_probe_family
    test %rax,%rax
    js .Lr_select_advance
    mov %rax,1280(%rsp)
    mov %rdx,1296(%rsp)
    mov %edx,%esi
    mov %r15,%rdi
    call font_open_mapped
    test %rax,%rax
    js .Lr_select_reject
    mov %rax,1288(%rsp)
    mov %rax,%rdi
    mov 1280(%rsp),%rcx
    mov (%r12,%rcx,8),%rsi
    call .Lr_family_match
    test %eax,%eax
    jnz .Lr_select_found
    mov 1288(%rsp),%rdi
    call font_close
.Lr_select_reject:
    mov 1296(%rsp),%rcx
    bts %rcx,1312(%rsp)
    jmp .Lr_select_probe
.Lr_select_found:
    test %r14,%r14
    jz .Lr_select_keep
    mov %r14,%rdi
    call font_close
.Lr_select_keep:
    mov 1288(%rsp),%r14
    mov 1280(%rsp),%r13
    test %r13d,%r13d
    jz .Lr_select_selected
.Lr_select_advance:
    inc %ebx
    jmp .Lr_select_catalog
.Lr_select_paths:
    xor %ebx,%ebx
.Lr_select_path:
    cmp %r13d,%ebx
    jae .Lr_select_selected
    mov (%r12,%rbx,8),%rdi
    inc %ebx
    cmpb $47,(%rdi)
    jne .Lr_select_path
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    js .Lr_select_path
    mov %rax,%r15
    test %r14,%r14
    jz .Lr_select_path_done
    mov %r14,%rdi
    call font_close
.Lr_select_path_done:
    mov %r15,%rax
    jmp .Lr_select_done
.Lr_select_selected:
    mov %r14,%rax
    test %rax,%rax
    jnz .Lr_select_done
.Lr_select_missing:
    mov $-2,%rax
.Lr_select_done:
    add $1824,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lr_probe_read:
    mov $17,%eax
    syscall
    cmp $-4,%rax
    je .Lr_probe_read
    ret

.Lr_probe_family:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16896,%rsp
    mov %rcx,248(%rsp)
    mov %rdx,208(%rsp)
    movq $-1,216(%rsp)
    movq $0,224(%rsp)
    mov %rsi,%r12
    mov %rdi,%rsi
    mov $-100,%edi
    mov $0x80000,%edx
    xor %r10d,%r10d
    mov $257,%eax
    syscall
    test %rax,%rax
    js .Lr_probe_no_fd
    mov %eax,%ebx
    mov %eax,%edi
    mov %rsp,%rsi
    mov $5,%eax
    syscall
    test %rax,%rax
    js .Lr_probe_missing
    mov 48(%rsp),%r13
    cmp $12,%r13
    jb .Lr_probe_missing
    cmp $FONT_MAX_FILE,%r13
    ja .Lr_probe_missing
    mov %ebx,%edi
    lea 512(%rsp),%rsi
    mov $4096,%edx
    cmp %rdx,%r13
    cmovb %r13,%rdx
    xor %r10d,%r10d
    call .Lr_probe_read
    cmp $12,%rax
    jl .Lr_probe_missing
    mov %rax,240(%rsp)
    movl $0,160(%rsp)
    mov $1,%r15d
    xor %r14d,%r14d
    cmpl $0x66637474,512(%rsp)
    jne .Lr_probe_face
    mov 520(%rsp),%r15d
    bswap %r15d
    test %r15d,%r15d
    jz .Lr_probe_missing
    cmp $4096,%r15d
    ja .Lr_probe_missing
    lea 12(,%r15,4),%rax
    cmp %r13,%rax
    ja .Lr_probe_missing
    movl $1,160(%rsp)
.Lr_probe_face:
    mov 248(%rsp),%rax
    test %rax,%rax
    jz .Lr_probe_face_read
    bt %r14,(%rax)
    jc .Lr_probe_next
.Lr_probe_face_read:
    xor %r10d,%r10d
    cmpl $0,160(%rsp)
    je .Lr_probe_inline_header
    mov %ebx,%edi
    lea 164(%rsp),%rsi
    mov $4,%edx
    lea 12(,%r14,4),%r10
    call .Lr_probe_read
    cmp $4,%rax
    jne .Lr_probe_missing
    mov 164(%rsp),%r10d
    bswap %r10d
.Lr_probe_header:
    lea 12(%r10),%rax
    cmp %r13,%rax
    ja .Lr_probe_next
    mov %r10d,164(%rsp)
    mov %ebx,%edi
    lea 512(%rsp),%rsi
    mov %r13,%rdx
    sub %r10,%rdx
    mov $4096,%eax
    cmp %rax,%rdx
    cmova %rax,%rdx
    call .Lr_probe_read
    cmp $12,%rax
    jl .Lr_probe_next
    mov %rax,240(%rsp)
    jmp .Lr_probe_copy_header
.Lr_probe_inline_header:
    movl $0,164(%rsp)
.Lr_probe_copy_header:
    mov 512(%rsp),%rax
    mov %rax,144(%rsp)
    mov 520(%rsp),%eax
    mov %eax,152(%rsp)
    mov 144(%rsp),%eax
    cmp $0x00000100,%eax
    je .Lr_probe_directory
    cmp $0x4f54544f,%eax
    je .Lr_probe_directory
    cmp $0x65757274,%eax
    jne .Lr_probe_next
.Lr_probe_directory:
    movzwl 148(%rsp),%edx
    rol $8,%dx
    test %edx,%edx
    jz .Lr_probe_next
    cmp $1024,%edx
    ja .Lr_probe_next
    shl $4,%edx
    mov %rdx,192(%rsp)
    mov 164(%rsp),%r10d
    add $12,%r10
    lea (%r10,%rdx),%rax
    cmp %r13,%rax
    ja .Lr_probe_next
    lea 12(%rdx),%rax
    cmp 240(%rsp),%rax
    jbe .Lr_probe_inline_directory
    mov %ebx,%edi
    lea 512(%rsp),%rsi
    call .Lr_probe_read
    cmp 192(%rsp),%rax
    jne .Lr_probe_next
    lea 512(%rsp),%rsi
    jmp .Lr_probe_directory_end
.Lr_probe_inline_directory:
    lea 524(%rsp),%rsi
.Lr_probe_directory_end:
    mov 192(%rsp),%rax
    lea (%rsi,%rax),%rcx
.Lr_probe_table:
    cmp %rcx,%rsi
    jae .Lr_probe_next
    cmpl $0x656d616e,(%rsi)
    je .Lr_probe_name
    add $16,%rsi
    jmp .Lr_probe_table
.Lr_probe_name:
    mov 8(%rsi),%eax
    bswap %eax
    mov %rax,168(%rsp)
    mov 12(%rsi),%edx
    bswap %edx
    cmp $6,%edx
    jb .Lr_probe_next
    mov %rdx,176(%rsp)
    add %rdx,%rax
    cmp %r13,%rax
    ja .Lr_probe_next
    movq $0,184(%rsp)
    cmp $16384,%rdx
    ja .Lr_probe_large_name
    lea 512(%rsp),%rax
    jmp .Lr_probe_load_name
.Lr_probe_large_name:
    xor %edi,%edi
    mov %rdx,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    test %rax,%rax
    js .Lr_probe_missing
    mov %rax,184(%rsp)
.Lr_probe_load_name:
    mov %rax,F_NAME(%rsp)
    mov 176(%rsp),%rdx
    mov %rdx,F_NAME+8(%rsp)
    mov %ebx,%edi
    mov %rax,%rsi
    mov 176(%rsp),%rdx
    mov 168(%rsp),%r10
    call .Lr_probe_read
    cmp 176(%rsp),%rax
    jne .Lr_probe_unmap
    movq $0,232(%rsp)
.Lr_probe_candidates:
    mov 232(%rsp),%rcx
    cmp 208(%rsp),%rcx
    jae .Lr_probe_unmap
    mov %rsp,%rdi
    mov (%r12,%rcx,8),%rsi
    call .Lr_family_match
    test %eax,%eax
    jnz .Lr_probe_match
    incq 232(%rsp)
    jmp .Lr_probe_candidates
.Lr_probe_match:
    mov 232(%rsp),%rax
    mov %rax,208(%rsp)
    mov %rax,216(%rsp)
    mov %r14,224(%rsp)
.Lr_probe_unmap:
    mov 184(%rsp),%rdi
    test %rdi,%rdi
    jz .Lr_probe_match_done
    mov 176(%rsp),%rsi
    mov $11,%eax
    syscall
.Lr_probe_match_done:
    cmpq $0,208(%rsp)
    je .Lr_probe_close
.Lr_probe_next:
    inc %r14d
    cmp %r15d,%r14d
    jb .Lr_probe_face
.Lr_probe_missing:
.Lr_probe_close:
    mov %ebx,%edi
    mov $3,%eax
    syscall
    mov 216(%rsp),%rax
    mov 224(%rsp),%rdx
    jmp .Lr_probe_done
.Lr_probe_no_fd:
    mov $-1,%rax
.Lr_probe_done:
    add $16896,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lr_scan_user_fonts:
    push %rbx
    mov env_get@GOTPCREL(%rip),%rbx
    test %rbx,%rbx
    jz .Lr_user_done
    lea .Lr_env_data_home(%rip),%rdi
    call *%rbx
    test %rax,%rax
    jz .Lr_user_default
    cmpb $47,(%rax)
    jne .Lr_user_default
    mov %rax,%rdi
    lea .Lr_fonts_suffix(%rip),%rsi
    call .Lr_scan_user_path
    jmp .Lr_user_legacy
.Lr_user_default:
    lea .Lr_env_home(%rip),%rdi
    call *%rbx
    test %rax,%rax
    jz .Lr_user_done
    mov %rax,%rdi
    lea .Lr_data_fonts_suffix(%rip),%rsi
    call .Lr_scan_user_path
.Lr_user_legacy:
    lea .Lr_env_home(%rip),%rdi
    call *%rbx
    test %rax,%rax
    jz .Lr_user_done
    mov %rax,%rdi
    lea .Lr_legacy_fonts_suffix(%rip),%rsi
    call .Lr_scan_user_path
.Lr_user_done:
    pop %rbx
    ret

.Lr_scan_user_path:
    push %rbx
    push %r12
    sub $4104,%rsp
    mov %rsi,%r12
    xor %ebx,%ebx
.Lr_user_base:
    cmp $4095,%ebx
    jae .Lr_user_path_done
    movzbl (%rdi,%rbx),%eax
    test %eax,%eax
    jz .Lr_user_suffix
    mov %al,(%rsp,%rbx)
    inc %ebx
    jmp .Lr_user_base
.Lr_user_suffix:
    test %ebx,%ebx
    jz .Lr_user_path_done
.Lr_user_suffix_byte:
    cmp $4095,%ebx
    jae .Lr_user_path_done
    movzbl (%r12),%eax
    inc %r12
    mov %al,(%rsp,%rbx)
    inc %ebx
    test %eax,%eax
    jnz .Lr_user_suffix_byte
    mov %rsp,%rdi
    xor %esi,%esi
    call .Lr_scan_dir
.Lr_user_path_done:
    add $4104,%rsp
    pop %r12
    pop %rbx
    ret
.popsection

.pushsection .rodata
.Lr_env_data_home: .asciz "XDG_DATA_HOME"
.Lr_env_home: .asciz "HOME"
.Lr_fonts_suffix: .asciz "/fonts"
.Lr_data_fonts_suffix: .asciz "/.local/share/fonts"
.Lr_legacy_fonts_suffix: .asciz "/.fonts"
.popsection
