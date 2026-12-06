# PNG to straight-alpha RGBA8. Supports all PNG color/depth combinations and
# Adam7 interlace, validates chunk order/CRC/zlib checksum, bounds all storage.
# z_png_decode(data,len,result[24]) -> 0 or -EINVAL/-ENOMEM.
# result: pixels:u64, byte_count:u64, width:u32, height:u32. Caller munmaps pixels.
.section .text
.global z_png_decode
z_png_decode:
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
    movq $0,pg_comp(%rip)
    movq $0,pg_raw(%rip)
    movq $0,pg_pixels(%rip)
    movl $0,pg_flags(%rip)
    movl $0,pg_palette_count(%rip)
    movq $0,pg_comp_size(%rip)
    cmp $45,%rsi
    jb .Lpng_bad
    cmp $33554432,%rsi
    ja .Lpng_bad
    movabs $0x0a1a0a0d474e5089,%rax
    cmp (%rdi),%rax
    jne .Lpng_bad
    mov %rsi,pg_source_size(%rip)
    lea (%rdi,%rsi),%r13
    lea 8(%rdi),%r12
    call pg_mmap
    test %rax,%rax
    js .Lpng_nomem
    mov %rax,pg_comp(%rip)
    lea pg_palette(%rip),%rdi
    mov $256,%ecx
    mov $0xff000000,%eax
    rep stosl
.Lpng_chunk:
    lea 12(%r12),%rax
    cmp %r13,%rax
    ja .Lpng_bad
    mov (%r12),%r14d
    bswap %r14d
    cmp $33554432,%r14d
    ja .Lpng_bad
    lea 12(%r12,%r14),%rax
    cmp %r13,%rax
    ja .Lpng_bad
    lea 4(%r12),%rdi
    lea 4(%r14),%rsi
    call z_crc32
    mov 8(%r12,%r14),%edx
    bswap %edx
    cmp %edx,%eax
    jne .Lpng_bad
    mov 4(%r12),%r15d
    cmpl $0,pg_flags(%rip)
    jne .Lpng_after_header
    cmp $0x52444849,%r15d
    jne .Lpng_bad
    cmp $13,%r14d
    jne .Lpng_bad
    mov 8(%r12),%eax
    bswap %eax
    test %eax,%eax
    jz .Lpng_bad
    cmp $8192,%eax
    ja .Lpng_bad
    mov %eax,pg_width(%rip)
    mov 12(%r12),%edx
    bswap %edx
    test %edx,%edx
    jz .Lpng_bad
    cmp $8192,%edx
    ja .Lpng_bad
    mov %edx,pg_height(%rip)
    imul %rdx,%rax
    shl $2,%rax
    cmp $33554432,%rax
    ja .Lpng_bad
    mov %rax,pg_pixel_bytes(%rip)
    movzbl 16(%r12),%eax
    cmp $16,%eax
    ja .Lpng_bad
    test %eax,%eax
    jz .Lpng_bad
    lea -1(%rax),%edx
    test %eax,%edx
    jnz .Lpng_bad
    mov %eax,pg_depth(%rip)
    movzbl 17(%r12),%edx
    mov %edx,pg_type(%rip)
    mov $1,%ecx
    cmp $0,%edx
    je .Lpng_header_channels
    cmp $3,%edx
    jne .Lpng_color_high_depth
    cmp $8,%eax
    ja .Lpng_bad
    jmp .Lpng_header_channels
.Lpng_color_high_depth:
    cmp $8,%eax
    jb .Lpng_bad
    mov $3,%ecx
    cmp $2,%edx
    je .Lpng_header_channels
    mov $2,%ecx
    cmp $4,%edx
    je .Lpng_header_channels
    mov $4,%ecx
    cmp $6,%edx
    jne .Lpng_bad
.Lpng_header_channels:
    mov %ecx,pg_channels(%rip)
    imul %ecx,%eax
    add $7,%eax
    shr $3,%eax
    mov %eax,pg_bpp(%rip)
    cmpw $0,18(%r12)
    jne .Lpng_bad
    movzbl 20(%r12),%eax
    cmp $1,%eax
    ja .Lpng_bad
    mov %eax,pg_interlace(%rip)
    movl $1,pg_flags(%rip)
    jmp .Lpng_next
.Lpng_after_header:
    cmp $0x52444849,%r15d
    je .Lpng_bad
    cmp $0x54414449,%r15d
    je .Lpng_idat
    testl $4,pg_flags(%rip)
    jz .Lpng_non_idat
    orl $8,pg_flags(%rip)
.Lpng_non_idat:
    cmp $0x45544c50,%r15d
    je .Lpng_plte
    cmp $0x534e5274,%r15d
    je .Lpng_trns
    cmp $0x444e4549,%r15d
    je .Lpng_iend
    # Unknown critical chunks and invalid reserved type bits are rejected.
    test $0x20,%r15d
    jz .Lpng_bad
    test $0x00200000,%r15d
    jnz .Lpng_bad
    jmp .Lpng_next
.Lpng_plte:
    testl $6,pg_flags(%rip)
    jnz .Lpng_bad
    cmpl $0,pg_type(%rip)
    je .Lpng_bad
    cmpl $4,pg_type(%rip)
    je .Lpng_bad
    test %r14d,%r14d
    jz .Lpng_bad
    cmp $768,%r14d
    ja .Lpng_bad
    mov %r14d,%eax
    xor %edx,%edx
    mov $3,%ecx
    div %ecx
    test %edx,%edx
    jnz .Lpng_bad
    cmpl $3,pg_type(%rip)
    jne .Lpng_palette_copy
    mov pg_depth(%rip),%ecx
    mov $1,%edx
    shl %cl,%edx
    cmp %edx,%eax
    ja .Lpng_bad
.Lpng_palette_copy:
    mov %eax,pg_palette_count(%rip)
    mov %eax,%ecx
    lea 8(%r12),%rsi
    lea pg_palette(%rip),%rdi
.Lpng_palette_loop:
    mov (%rsi),%ax
    mov %ax,(%rdi)
    mov 2(%rsi),%al
    mov %al,2(%rdi)
    add $3,%rsi
    add $4,%rdi
    dec %ecx
    jnz .Lpng_palette_loop
    orl $2,pg_flags(%rip)
    jmp .Lpng_next
.Lpng_trns:
    testl $20,pg_flags(%rip)
    jnz .Lpng_bad
    mov pg_type(%rip),%eax
    cmp $3,%eax
    je .Lpng_palette_alpha
    cmp $0,%eax
    jne .Lpng_rgb_alpha
    cmp $2,%r14d
    jne .Lpng_bad
    movzwl 8(%r12),%eax
    rol $8,%ax
    mov %eax,pg_key_red(%rip)
    jmp .Lpng_trns_done
.Lpng_rgb_alpha:
    cmp $2,%eax
    jne .Lpng_bad
    cmp $6,%r14d
    jne .Lpng_bad
    movzwl 8(%r12),%eax
    rol $8,%ax
    mov %eax,pg_key_red(%rip)
    movzwl 10(%r12),%eax
    rol $8,%ax
    mov %eax,pg_key_green(%rip)
    movzwl 12(%r12),%eax
    rol $8,%ax
    mov %eax,pg_key_blue(%rip)
    jmp .Lpng_trns_done
.Lpng_palette_alpha:
    testl $2,pg_flags(%rip)
    jz .Lpng_bad
    cmp pg_palette_count(%rip),%r14d
    ja .Lpng_bad
    test %r14d,%r14d
    jz .Lpng_bad
    xor %ecx,%ecx
    lea pg_palette(%rip),%rdi
.Lpng_palette_alpha_loop:
    mov 8(%r12,%rcx),%al
    mov %al,3(%rdi,%rcx,4)
    inc %ecx
    cmp %r14d,%ecx
    jb .Lpng_palette_alpha_loop
.Lpng_trns_done:
    orl $16,pg_flags(%rip)
    jmp .Lpng_next
.Lpng_idat:
    testl $8,pg_flags(%rip)
    jnz .Lpng_bad
    cmpl $3,pg_type(%rip)
    jne .Lpng_idat_copy
    testl $2,pg_flags(%rip)
    jz .Lpng_bad
.Lpng_idat_copy:
    mov pg_comp_size(%rip),%rax
    mov pg_comp(%rip),%rdi
    add %rax,%rdi
    add %r14,%rax
    cmp pg_source_size(%rip),%rax
    ja .Lpng_bad
    mov %rax,pg_comp_size(%rip)
    lea 8(%r12),%rsi
    mov %r14,%rcx
    rep movsb
    orl $4,pg_flags(%rip)
    jmp .Lpng_next
.Lpng_iend:
    test %r14d,%r14d
    jnz .Lpng_bad
    lea 12(%r12),%rax
    cmp %r13,%rax
    jne .Lpng_bad
    testl $4,pg_flags(%rip)
    jz .Lpng_bad
    jmp .Lpng_decode
.Lpng_next:
    lea 12(%r12,%r14),%r12
    jmp .Lpng_chunk
.Lpng_decode:
    movl $0,pg_first_pass(%rip)
    movl $7,pg_last_pass(%rip)
    cmpl $0,pg_interlace(%rip)
    jne .Lpng_pass_count
    movl $7,pg_first_pass(%rip)
    movl $8,pg_last_pass(%rip)
.Lpng_pass_count:
    xor %r14d,%r14d
    mov pg_first_pass(%rip),%r12d
.Lpng_size_loop:
    mov %r12d,%edi
    call pg_pass
    test %eax,%eax
    jz .Lpng_size_next
    mov pg_rowbytes(%rip),%eax
    inc %rax
    mov pg_pass_height(%rip),%edx
    imul %rdx,%rax
    add %rax,%r14
    cmp $67239936,%r14
    ja .Lpng_bad
.Lpng_size_next:
    inc %r12d
    cmp pg_last_pass(%rip),%r12d
    jb .Lpng_size_loop
    test %r14,%r14
    jz .Lpng_bad
    mov %r14,pg_raw_size(%rip)
    mov %r14,%rsi
    call pg_mmap
    test %rax,%rax
    js .Lpng_nomem
    mov %rax,pg_raw(%rip)
    mov pg_comp(%rip),%rdi
    mov pg_comp_size(%rip),%rsi
    mov %rax,%rdx
    mov %r14,%rcx
    call z_inflate
    cmp %r14,%rax
    jne .Lpng_bad
    mov pg_pixel_bytes(%rip),%rsi
    call pg_mmap
    test %rax,%rax
    js .Lpng_nomem
    mov %rax,pg_pixels(%rip)
    mov pg_raw(%rip),%r14
    mov pg_first_pass(%rip),%r12d
.Lpng_render_pass:
    mov %r12d,%edi
    call pg_pass
    test %eax,%eax
    jz .Lpng_render_next
    movq $0,pg_previous(%rip)
    movl $0,pg_row(%rip)
.Lpng_row:
    movzbl (%r14),%r8d
    cmp $4,%r8d
    ja .Lpng_bad
    inc %r14
    mov %r14,%rdi
    mov pg_rowbytes(%rip),%esi
    mov pg_bpp(%rip),%edx
    mov pg_previous(%rip),%rcx
    call pg_unfilter
    xor %r13d,%r13d
.Lpng_pixel_loop:
    mov %r14,%rdi
    mov %r13d,%esi
    call pg_pixel
    test %rax,%rax
    js .Lpng_bad
    mov %eax,%r15d
    mov pg_row(%rip),%eax
    imul pg_dy(%rip),%eax
    add pg_sy(%rip),%eax
    imul pg_width(%rip),%eax
    mov %r13d,%edx
    imul pg_dx(%rip),%edx
    add pg_sx(%rip),%edx
    add %edx,%eax
    mov pg_pixels(%rip),%rdi
    mov %r15d,(%rdi,%rax,4)
    inc %r13d
    cmp pg_pass_width(%rip),%r13d
    jb .Lpng_pixel_loop
    mov %r14,pg_previous(%rip)
    mov pg_rowbytes(%rip),%eax
    add %rax,%r14
    incl pg_row(%rip)
    mov pg_row(%rip),%eax
    cmp pg_pass_height(%rip),%eax
    jb .Lpng_row
.Lpng_render_next:
    inc %r12d
    cmp pg_last_pass(%rip),%r12d
    jb .Lpng_render_pass
    mov pg_pixels(%rip),%rax
    mov %rax,(%rbx)
    mov pg_pixel_bytes(%rip),%rax
    mov %rax,8(%rbx)
    mov pg_width(%rip),%eax
    mov %eax,16(%rbx)
    mov pg_height(%rip),%eax
    mov %eax,20(%rbx)
    movq $0,pg_pixels(%rip)
    xor %ebp,%ebp
    jmp .Lpng_cleanup
.Lpng_nomem:
    mov $-12,%ebp
    jmp .Lpng_cleanup
.Lpng_bad:
    mov $-22,%ebp
.Lpng_cleanup:
    mov pg_comp(%rip),%rdi
    mov pg_source_size(%rip),%rsi
    test %rdi,%rdi
    jz .Lpng_free_raw
    mov $11,%eax
    syscall
.Lpng_free_raw:
    mov pg_raw(%rip),%rdi
    mov pg_raw_size(%rip),%rsi
    test %rdi,%rdi
    jz .Lpng_free_pixels
    mov $11,%eax
    syscall
.Lpng_free_pixels:
    mov pg_pixels(%rip),%rdi
    mov pg_pixel_bytes(%rip),%rsi
    test %rdi,%rdi
    jz .Lpng_return
    mov $11,%eax
    syscall
.Lpng_return:
    movslq %ebp,%rax
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

pg_mmap:
    xor %edi,%edi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    ret

# Configure one Adam7/noninterlaced pass. Returns 0 for an empty pass.
pg_pass:
    lea pg_passes(%rip),%r8
    shl $2,%edi
    movzbl (%r8,%rdi),%eax
    mov %eax,pg_sx(%rip)
    movzbl 1(%r8,%rdi),%ecx
    mov %ecx,pg_sy(%rip)
    movzbl 2(%r8,%rdi),%r9d
    mov %r9d,pg_dx(%rip)
    movzbl 3(%r8,%rdi),%r10d
    mov %r10d,pg_dy(%rip)
    mov pg_width(%rip),%edx
    sub %eax,%edx
    jle .Lpass_empty
    lea -1(%rdx,%r9),%eax
    xor %edx,%edx
    div %r9d
    mov %eax,pg_pass_width(%rip)
    imul pg_channels(%rip),%eax
    imul pg_depth(%rip),%eax
    add $7,%eax
    shr $3,%eax
    mov %eax,pg_rowbytes(%rip)
    mov pg_height(%rip),%eax
    sub %ecx,%eax
    jle .Lpass_empty
    lea -1(%rax,%r10),%eax
    xor %edx,%edx
    div %r10d
    mov %eax,pg_pass_height(%rip)
    mov $1,%eax
    ret
.Lpass_empty:
    xor %eax,%eax
    ret

# In-place row unfilter: row,len,bpp,previous,filter. Previous may be NULL.
pg_unfilter:
    test %r8d,%r8d
    jz .Lfilter_done
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %rdi,%r12
    mov %esi,%r13d
    mov %edx,%r14d
    mov %rcx,%rbp
    xor %ebx,%ebx
.Lfilter_loop:
    xor %r9d,%r9d
    xor %r10d,%r10d
    xor %r11d,%r11d
    cmp %r14d,%ebx
    jb .Lfilter_up
    mov %ebx,%eax
    sub %r14d,%eax
    movzbl (%r12,%rax),%r9d
.Lfilter_up:
    test %rbp,%rbp
    jz .Lfilter_predict
    movzbl (%rbp,%rbx),%r10d
    cmp %r14d,%ebx
    jb .Lfilter_predict
    mov %ebx,%eax
    sub %r14d,%eax
    movzbl (%rbp,%rax),%r11d
.Lfilter_predict:
    mov %r9d,%eax
    cmp $1,%r8d
    je .Lfilter_store
    mov %r10d,%eax
    cmp $2,%r8d
    je .Lfilter_store
    lea (%r9,%r10),%eax
    cmp $3,%r8d
    jne .Lfilter_paeth
    shr $1,%eax
    jmp .Lfilter_store
.Lfilter_paeth:
    sub %r11d,%eax
    mov %eax,%edx
    sub %r9d,%edx
    mov %edx,%ecx
    neg %ecx
    cmovs %edx,%ecx
    mov %eax,%esi
    sub %r10d,%esi
    mov %esi,%edi
    neg %edi
    cmovs %esi,%edi
    sub %r11d,%eax
    mov %eax,%edx
    neg %edx
    cmovs %eax,%edx
    mov %r9d,%eax
    cmp %edi,%ecx
    ja .Lfilter_paeth_bc
    cmp %edx,%ecx
    jbe .Lfilter_store
.Lfilter_paeth_bc:
    mov %r10d,%eax
    cmp %edx,%edi
    jbe .Lfilter_store
    mov %r11d,%eax
.Lfilter_store:
    add %al,(%r12,%rbx)
    inc %ebx
    cmp %r13d,%ebx
    jb .Lfilter_loop
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
.Lfilter_done:
    ret

# Return the raw sample at a channel index. All callers bound their indices.
pg_sample:
    mov pg_depth(%rip),%ecx
    cmp $8,%ecx
    je .Lsample_byte
    cmp $16,%ecx
    je .Lsample_word
    mov %esi,%eax
    imul %ecx,%eax
    mov %eax,%edx
    and $7,%edx
    shr $3,%eax
    movzbl (%rdi,%rax),%eax
    mov $8,%r8d
    sub %edx,%r8d
    sub %ecx,%r8d
    mov $1,%edx
    shl %cl,%edx
    dec %edx
    mov %r8d,%ecx
    shr %cl,%eax
    and %edx,%eax
    ret
.Lsample_byte:
    movzbl (%rdi,%rsi),%eax
    ret
.Lsample_word:
    movzwl (%rdi,%rsi,2),%eax
    rol $8,%ax
    ret
pg_scale:
    mov pg_depth(%rip),%ecx
    cmp $8,%ecx
    je .Lscale_done
    cmp $16,%ecx
    jne .Lscale_low
    shr $8,%eax
    ret
.Lscale_low:
    mov $1,%edx
    shl %cl,%edx
    lea -1(%rdx),%ecx
    imul $255,%eax,%eax
    xor %edx,%edx
    div %ecx
.Lscale_done:
    ret

pg_pixel:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    mov %rdi,%r12
    mov %esi,%r13d
    imul pg_channels(%rip),%r13d
    mov %r13d,%esi
    call pg_sample
    mov %eax,%r14d
    mov pg_type(%rip),%eax
    cmp $3,%eax
    je .Lpixel_index
    mov $255,%ebp
    cmp $0,%eax
    je .Lpixel_gray
    cmp $4,%eax
    je .Lpixel_gray_alpha
    mov %r12,%rdi
    lea 1(%r13),%esi
    call pg_sample
    mov %eax,%r15d
    mov %r12,%rdi
    lea 2(%r13),%esi
    call pg_sample
    mov %eax,%ebx
    cmpl $6,pg_type(%rip)
    je .Lpixel_rgba
    testl $16,pg_flags(%rip)
    jz .Lpixel_rgb_scale
    cmp pg_key_red(%rip),%r14d
    jne .Lpixel_rgb_scale
    cmp pg_key_green(%rip),%r15d
    jne .Lpixel_rgb_scale
    cmp pg_key_blue(%rip),%ebx
    jne .Lpixel_rgb_scale
    xor %ebp,%ebp
    jmp .Lpixel_rgb_scale
.Lpixel_rgba:
    mov %r12,%rdi
    lea 3(%r13),%esi
    call pg_sample
    call pg_scale
    mov %eax,%ebp
.Lpixel_rgb_scale:
    mov %r14d,%eax
    call pg_scale
    mov %eax,%r14d
    mov %r15d,%eax
    call pg_scale
    mov %eax,%r15d
    mov %ebx,%eax
    call pg_scale
    mov %eax,%ebx
    jmp .Lpixel_pack
.Lpixel_gray_alpha:
    mov %r12,%rdi
    lea 1(%r13),%esi
    call pg_sample
    call pg_scale
    mov %eax,%ebp
    jmp .Lpixel_gray_scale
.Lpixel_gray:
    testl $16,pg_flags(%rip)
    jz .Lpixel_gray_scale
    cmp pg_key_red(%rip),%r14d
    jne .Lpixel_gray_scale
    xor %ebp,%ebp
.Lpixel_gray_scale:
    mov %r14d,%eax
    call pg_scale
    mov %eax,%r14d
    mov %eax,%r15d
    mov %eax,%ebx
.Lpixel_pack:
    mov %ebp,%eax
    shl $8,%eax
    or %ebx,%eax
    shl $8,%eax
    or %r15d,%eax
    shl $8,%eax
    or %r14d,%eax
    jmp .Lpixel_return
.Lpixel_index:
    cmp pg_palette_count(%rip),%r14d
    jae .Lpixel_bad
    lea pg_palette(%rip),%rdx
    mov (%rdx,%r14,4),%eax
    jmp .Lpixel_return
.Lpixel_bad:
    mov $-22,%rax
.Lpixel_return:
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

.section .rodata
pg_passes: .byte 0,0,8,8, 4,0,8,8, 0,4,4,8, 2,0,4,4
           .byte 0,2,2,4, 1,0,2,2, 0,1,1,2, 0,0,1,1
.section .bss
.balign 16
pg_comp: .skip 8
pg_comp_size: .skip 8
pg_source_size: .skip 8
pg_raw: .skip 8
pg_raw_size: .skip 8
pg_pixels: .skip 8
pg_pixel_bytes: .skip 8
pg_previous: .skip 8
pg_flags: .skip 4
pg_width: .skip 4
pg_height: .skip 4
pg_type: .skip 4
pg_depth: .skip 4
pg_channels: .skip 4
pg_bpp: .skip 4
pg_interlace: .skip 4
pg_palette_count: .skip 4
pg_key_red: .skip 4
pg_key_green: .skip 4
pg_key_blue: .skip 4
pg_first_pass: .skip 4
pg_last_pass: .skip 4
pg_sx: .skip 4
pg_sy: .skip 4
pg_dx: .skip 4
pg_dy: .skip 4
pg_pass_width: .skip 4
pg_pass_height: .skip 4
pg_rowbytes: .skip 4
pg_row: .skip 4
pg_palette: .skip 1024
.section .note.GNU-stack,"",@progbits
