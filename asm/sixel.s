# Bounded DEC Sixel decoder. Two passes calculate exact storage, then paint
# color indices; final palette conversion preserves in-image register changes.
# z_sixel_decode(body,len,result32,bgRGB,aspect,flags)->0/-errno.
# flags bit0 transparent, bit1 private palette. result PNG layout + scale_y:u32.
.section .text
.global z_sixel_decode
z_sixel_decode:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    mov %rdx,%rbx
    movq $0,(%rbx)
    movq $0,8(%rbx)
    movq $0,16(%rbx)
    movl $1,24(%rbx)
    movq $0,sx_indices(%rip)
    movq $0,sx_pixels(%rip)
    cmp $16777216,%rsi
    ja .Lsixel_bad
    mov %rdi,sx_begin(%rip)
    add %rdi,%rsi
    mov %rsi,sx_end(%rip)
    mov %r9d,sx_flags(%rip)
    mov %ecx,%eax
    and $0xff00,%ecx
    mov %eax,%edx
    and $255,%edx
    shl $16,%edx
    or %edx,%ecx
    shr $16,%eax
    and $255,%eax
    or %ecx,%eax
    or $0xff000000,%eax
    mov %eax,sx_background(%rip)
    mov $2,%eax
    cmp $2,%r8d
    jne 1f
    mov $5,%eax
1:  cmp $3,%r8d
    je 2f
    cmp $4,%r8d
    jne 3f
2:  mov $3,%eax
3:  cmp $7,%r8d
    jb 4f
    cmp $9,%r8d
    ja 4f
    mov $1,%eax
4:  mov %eax,sx_initial_scale(%rip)
    cmpl $0,sx_shared_ready(%rip)
    jne .Lsixel_choose_palette
    lea sx_shared(%rip),%rdi
    mov $256,%ecx
    mov $0xff000000,%eax
    rep stosl
    lea sx_default(%rip),%rsi
    lea sx_shared(%rip),%rdi
    mov $16,%ecx
    rep movsl
    movl $1,sx_shared_ready(%rip)
.Lsixel_choose_palette:
    lea sx_shared(%rip),%rsi
    lea sx_seed(%rip),%rdi
    mov $256,%ecx
    rep movsl
    testl $2,sx_flags(%rip)
    jz .Lsixel_measure
    lea sx_seed(%rip),%rdi
    mov $256,%ecx
    mov $0xff000000,%eax
    rep stosl
    lea sx_default(%rip),%rsi
    lea sx_seed(%rip),%rdi
    mov $16,%ecx
    rep movsl
.Lsixel_measure:
    call sx_run
    test %eax,%eax
    js .Lsixel_bad
    mov sx_width(%rip),%eax
    mov %eax,sx_alloc_width(%rip)
    mov sx_height(%rip),%edx
    mov %edx,sx_alloc_height(%rip)
    imul %rdx,%rax
    mov %rax,sx_count(%rip)
    test %rax,%rax
    jz .Lsixel_empty
    lea (%rax,%rax),%rsi
    mov %rsi,sx_index_bytes(%rip)
    call sx_mmap
    test %rax,%rax
    js .Lsixel_nomem
    mov %rax,sx_indices(%rip)
    mov %rax,%rdi
    mov sx_count(%rip),%rcx
    mov $257,%eax
    testl $1,sx_flags(%rip)
    jz 1f
    mov $256,%eax
1:  rep stosw
    call sx_run
    test %eax,%eax
    js .Lsixel_bad
    mov sx_count(%rip),%rsi
    shl $2,%rsi
    mov %rsi,sx_pixel_bytes(%rip)
    call sx_mmap
    test %rax,%rax
    js .Lsixel_nomem
    mov %rax,sx_pixels(%rip)
    mov %rax,%rdi
    mov sx_indices(%rip),%rsi
    mov sx_count(%rip),%rcx
    lea sx_palette(%rip),%rdx
.Lsixel_convert:
    movzwl (%rsi),%eax
    add $2,%rsi
    cmp $256,%eax
    jae .Lsixel_empty_color
    mov (%rdx,%rax,4),%eax
    jmp .Lsixel_store
.Lsixel_empty_color:
    mov sx_background(%rip),%eax
    cmpw $256,-2(%rsi)
    jne .Lsixel_store
    xor %eax,%eax
.Lsixel_store:
    stosl
    dec %rcx
    jnz .Lsixel_convert
.Lsixel_empty:
    testl $2,sx_flags(%rip)
    jnz .Lsixel_result
    lea sx_palette(%rip),%rsi
    lea sx_shared(%rip),%rdi
    mov $256,%ecx
    rep movsl
.Lsixel_result:
    mov sx_pixels(%rip),%rax
    mov %rax,(%rbx)
    mov sx_count(%rip),%rax
    shl $2,%rax
    mov %rax,8(%rbx)
    mov sx_width(%rip),%eax
    mov %eax,16(%rbx)
    mov sx_height(%rip),%eax
    mov %eax,20(%rbx)
    mov sx_scale(%rip),%eax
    mov %eax,24(%rbx)
    movq $0,sx_pixels(%rip)
    xor %ebp,%ebp
    jmp .Lsixel_cleanup
.Lsixel_nomem:
    mov $-12,%ebp
    jmp .Lsixel_cleanup
.Lsixel_bad:
    mov $-22,%ebp
.Lsixel_cleanup:
    mov sx_indices(%rip),%rdi
    test %rdi,%rdi
    jz 1f
    mov sx_index_bytes(%rip),%rsi
    mov $11,%eax
    syscall
1:  mov sx_pixels(%rip),%rdi
    test %rdi,%rdi
    jz 2f
    mov sx_pixel_bytes(%rip),%rsi
    mov $11,%eax
    syscall
2:  movslq %ebp,%rax
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret
sx_mmap:
    xor %edi,%edi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    ret

sx_run:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    mov sx_begin(%rip),%r12
    mov sx_end(%rip),%r13
    movl $0,sx_x(%rip)
    movl $0,sx_y(%rip)
    movl $0,sx_width(%rip)
    movl $0,sx_height(%rip)
    movl $0,sx_started(%rip)
    movq $0,sx_work(%rip)
    movl $15,sx_color(%rip)
    mov sx_initial_scale(%rip),%eax
    mov %eax,sx_scale(%rip)
    lea sx_seed(%rip),%rsi
    lea sx_palette(%rip),%rdi
    mov $256,%ecx
    rep movsl
.Lsx_byte:
    cmp %r13,%r12
    jae .Lsx_success
    movzbl (%r12),%eax
    inc %r12
    cmp $63,%eax
    jb .Lsx_control
    cmp $126,%eax
    ja .Lsx_byte
    mov $1,%ebx
    jmp .Lsx_paint
.Lsx_control:
    cmp $'!',%eax
    je .Lsx_repeat
    cmp $'#',%eax
    je .Lsx_color
    cmp $'"',%eax
    je .Lsx_raster
    cmp $'$',%eax
    je .Lsx_carriage
    cmp $'-',%eax
    jne .Lsx_byte
    addl $6,sx_y(%rip)
    cmpl $8198,sx_y(%rip)
    ja .Lsx_bad
.Lsx_carriage:
    movl $0,sx_x(%rip)
    jmp .Lsx_byte
.Lsx_repeat:
    mov $1,%edi
    call sx_numbers
    test %eax,%eax
    js .Lsx_bad
    cmp %r13,%r12
    jae .Lsx_bad
    movzbl (%r12),%eax
    inc %r12
    cmp $63,%eax
    jb .Lsx_bad
    cmp $126,%eax
    ja .Lsx_bad
    mov sx_params(%rip),%ebx
    test %ebx,%ebx
    jnz .Lsx_paint
    inc %ebx
.Lsx_paint:
    movl $1,sx_started(%rip)
    sub $63,%eax
    mov %eax,%r14d
    mov sx_x(%rip),%ebp
    lea (%rbp,%rbx),%rdx
    cmp $8192,%rdx
    ja .Lsx_bad
    mov %edx,sx_x(%rip)
    test %r14d,%r14d
    jz .Lsx_byte
    cmp sx_width(%rip),%edx
    jbe 1f
    mov %edx,sx_width(%rip)
1:  bsr %r14d,%eax
    inc %eax
    add sx_y(%rip),%eax
    cmp sx_height(%rip),%eax
    jbe 2f
    mov %eax,sx_height(%rip)
2:  call sx_check_size
    test %eax,%eax
    js .Lsx_bad
    xor %r15d,%r15d
.Lsx_bit:
    bt %r15d,%r14d
    jnc .Lsx_next_bit
    mov sx_work(%rip),%rax
    add %rbx,%rax
    cmp $268435456,%rax
    ja .Lsx_bad
    mov %rax,sx_work(%rip)
    mov sx_indices(%rip),%rdi
    test %rdi,%rdi
    jz .Lsx_next_bit
    mov sx_y(%rip),%eax
    add %r15d,%eax
    imul sx_alloc_width(%rip),%eax
    add %ebp,%eax
    lea (%rdi,%rax,2),%rdi
    mov sx_color(%rip),%eax
    mov %ebx,%ecx
    rep stosw
.Lsx_next_bit:
    inc %r15d
    cmp $6,%r15d
    jb .Lsx_bit
    jmp .Lsx_byte
.Lsx_color:
    mov $5,%edi
    call sx_numbers
    test %eax,%eax
    js .Lsx_bad
    mov sx_params(%rip),%edx
    cmp $255,%edx
    ja .Lsx_bad
    mov %edx,sx_color(%rip)
    cmp $1,%eax
    je .Lsx_byte
    cmp $5,%eax
    jne .Lsx_bad
    mov sx_params+8(%rip),%edi
    mov sx_params+12(%rip),%esi
    mov sx_params+16(%rip),%edx
    cmpl $1,sx_params+4(%rip)
    je .Lsx_hls
    cmpl $2,sx_params+4(%rip)
    jne .Lsx_bad
    mov %edx,%r14d
    mov %esi,%r15d
    mov %edi,%eax
    call sx_percent
    mov %eax,%ebp
    mov %r15d,%eax
    call sx_percent
    shl $8,%eax
    or %eax,%ebp
    mov %r14d,%eax
    call sx_percent
    shl $16,%eax
    or %ebp,%eax
    or $0xff000000,%eax
    jmp .Lsx_set_color
.Lsx_hls:
    call sx_hls
.Lsx_set_color:
    mov sx_color(%rip),%edx
    lea sx_palette(%rip),%rcx
    mov %eax,(%rcx,%rdx,4)
    jmp .Lsx_byte
.Lsx_raster:
    cmpl $0,sx_started(%rip)
    jne .Lsx_bad
    mov $4,%edi
    call sx_numbers
    cmp $2,%eax
    jl .Lsx_bad
    mov sx_params(%rip),%eax
    mov sx_params+4(%rip),%ecx
    mov $1,%edx
    test %eax,%eax
    cmovz %edx,%eax
    test %ecx,%ecx
    cmovz %edx,%ecx
    mov %ecx,%edx
    shr $1,%edx
    add %rdx,%rax
    xor %edx,%edx
    div %rcx
    cmp $64,%eax
    ja .Lsx_bad
    test %eax,%eax
    jnz 1f
    inc %eax
1:  mov %eax,sx_scale(%rip)
    mov sx_params+8(%rip),%eax
    cmp sx_width(%rip),%eax
    jbe 2f
    mov %eax,sx_width(%rip)
2:  mov sx_params+12(%rip),%eax
    cmp sx_height(%rip),%eax
    jbe 3f
    mov %eax,sx_height(%rip)
3:  call sx_check_size
    test %eax,%eax
    js .Lsx_bad
    jmp .Lsx_byte
.Lsx_success:
    xor %eax,%eax
    jmp .Lsx_return
.Lsx_bad:
    mov $-22,%eax
.Lsx_return:
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# Parse up to edi numeric parameters from r12..r13; embedded C0 is ignored.
sx_numbers:
    mov %edi,%r8d
    lea sx_params(%rip),%r9
    xor %eax,%eax
    mov %rax,(%r9)
    mov %rax,8(%r9)
    mov %eax,16(%r9)
    xor %r10d,%r10d
.Lnum_loop:
    cmp %r13,%r12
    jae .Lnum_done
    movzbl (%r12),%edx
    cmp $32,%edx
    jb .Lnum_ignore
    cmp $127,%edx
    jae .Lnum_ignore
    cmp $';',%edx
    je .Lnum_next
    sub $'0',%edx
    cmp $9,%edx
    ja .Lnum_done
    mov (%r9,%r10,4),%eax
    imul $10,%rax,%rax
    add %rdx,%rax
    mov $0xffffffff,%ecx
    cmp %rcx,%rax
    ja .Lnum_bad
    mov %eax,(%r9,%r10,4)
.Lnum_ignore:
    inc %r12
    jmp .Lnum_loop
.Lnum_next:
    inc %r10d
    cmp %r8d,%r10d
    jae .Lnum_bad
    inc %r12
    jmp .Lnum_loop
.Lnum_done:
    lea 1(%r10),%eax
    ret
.Lnum_bad:
    mov $-22,%eax
    ret
sx_check_size:
    mov sx_width(%rip),%eax
    cmp $8192,%eax
    ja .Lsize_bad
    mov sx_height(%rip),%edx
    mov %edx,%ecx
    mov sx_scale(%rip),%r8d
    imul %r8,%rcx
    cmp $8192,%rcx
    ja .Lsize_bad
    imul %rdx,%rax
    cmp $8388608,%rax
    ja .Lsize_bad
    xor %eax,%eax
    ret
.Lsize_bad:
    mov $-22,%eax
    ret
sx_percent:
    mov $100,%ecx
    cmp %ecx,%eax
    cmova %ecx,%eax
    imul $255,%eax,%eax
    add $50,%eax
    xor %edx,%edx
    div %ecx
    ret

# DEC HLS uses blue at zero degrees. Fixed-point math avoids FP/runtime calls.
sx_hls:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov $360,%eax
    cmp %eax,%edi
    cmova %eax,%edi
    mov $100,%eax
    cmp %eax,%esi
    cmova %eax,%esi
    cmp %eax,%edx
    cmova %eax,%edx
    lea -100(%rsi,%rsi),%eax
    mov %eax,%ecx
    neg %ecx
    cmovs %eax,%ecx
    mov $100,%ebx
    sub %ecx,%ebx
    imul %edx,%ebx
    imul $100,%esi,%ebp
    mov %ebx,%eax
    shr $1,%eax
    sub %eax,%ebp
    lea 240(%rdi),%eax
    xor %edx,%edx
    mov $360,%ecx
    div %ecx
    mov %edx,%r12d
    mov %edx,%eax
    xor %edx,%edx
    mov $120,%ecx
    div %ecx
    sub $60,%edx
    mov %edx,%eax
    neg %eax
    cmovs %edx,%eax
    mov $60,%ecx
    sub %eax,%ecx
    mov %ebx,%eax
    mul %ecx
    mov $60,%ecx
    div %ecx
    mov %eax,%r13d
    mov %r12d,%eax
    xor %edx,%edx
    div %ecx
    # Channels use lookup selectors 0=zero,1=chroma,2=secondary.
    lea sx_hls_sectors(%rip),%rdi
    lea (%rax,%rax,2),%rax
    add %rax,%rdi
    xor %r14d,%r14d
    xor %r12d,%r12d
.Lhls_component:
    movzbl (%rdi),%eax
    inc %rdi
    cmp $1,%eax
    je .Lhls_chroma
    cmp $2,%eax
    je .Lhls_secondary
    xor %eax,%eax
    jmp .Lhls_scale
.Lhls_chroma:
    mov %ebx,%eax
    jmp .Lhls_scale
.Lhls_secondary:
    mov %r13d,%eax
.Lhls_scale:
    add %ebp,%eax
    imul $255,%eax,%eax
    add $5000,%eax
    xor %edx,%edx
    mov $10000,%ecx
    div %ecx
    mov %r12d,%ecx
    shl %cl,%eax
    or %eax,%r14d
    add $8,%r12d
    cmp $24,%r12d
    jb .Lhls_component
    mov %r14d,%eax
    or $0xff000000,%eax
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

.section .rodata
sx_hls_sectors: .byte 1,2,0, 2,1,0, 0,1,2, 0,2,1, 2,0,1, 1,0,2
sx_default:
    .long 0xff000000,0xffcc3333,0xff2121cc,0xff33cc33
    .long 0xffcc33cc,0xffcccc33,0xff33cccc,0xff878787
    .long 0xff424242,0xff995454,0xff424299,0xff549954
    .long 0xff995499,0xff999954,0xff549999,0xffcccccc
.section .bss
.balign 16
sx_begin: .skip 8
sx_end: .skip 8
sx_indices: .skip 8
sx_pixels: .skip 8
sx_count: .skip 8
sx_index_bytes: .skip 8
sx_pixel_bytes: .skip 8
sx_work: .skip 8
sx_flags: .skip 4
sx_background: .skip 4
sx_initial_scale: .skip 4
sx_scale: .skip 4
sx_width: .skip 4
sx_height: .skip 4
sx_alloc_width: .skip 4
sx_alloc_height: .skip 4
sx_x: .skip 4
sx_y: .skip 4
sx_color: .skip 4
sx_started: .skip 4
sx_params: .skip 20
sx_shared_ready: .skip 4
sx_shared: .skip 1024
sx_seed: .skip 1024
sx_palette: .skip 1024
.section .note.GNU-stack,"",@progbits
