# Bounded RFC 1950/1951 decoder. Handwritten x86-64, no library calls.
# z_inflate(src,len,dst,capacity) -> decoded byte count or -EINVAL.
# The image pipeline is single-threaded; scratch tables are reused per decode.
.section .text
.global z_inflate, z_adler32, z_crc32
z_inflate:
    push %rbp
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    cmp $6,%rsi
    jb .Lz_bad
    mov %rdx,zi_output(%rip)
    mov %rdx,zi_write(%rip)
    add %rcx,%rdx
    jc .Lz_bad
    mov %rdx,zi_limit(%rip)
    lea -4(%rdi,%rsi),%rax
    mov %rax,zi_end(%rip)
    mov (%rax),%eax
    bswap %eax
    mov %eax,zi_adler(%rip)
    movzbl (%rdi),%eax
    mov %eax,%ecx
    and $15,%ecx
    cmp $8,%ecx
    jne .Lz_bad
    cmp $0x78,%eax
    ja .Lz_bad
    mov %eax,%ecx
    shr $4,%ecx
    add $8,%ecx
    mov $1,%edx
    shl %cl,%edx
    mov %edx,zi_window(%rip)
    shl $8,%eax
    movzbl 1(%rdi),%ecx
    test $0x20,%ecx
    jnz .Lz_bad
    or %ecx,%eax
    xor %edx,%edx
    mov $31,%ecx
    div %ecx
    test %edx,%edx
    jnz .Lz_bad
    add $2,%rdi
    mov %rdi,zi_read(%rip)
    movq $0,zi_hold(%rip)
    movl $0,zi_bits(%rip)
.Lz_block:
    mov $1,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    mov %eax,zi_final(%rip)
    mov $2,%edi
    call zi_getbits
    cmp $0,%eax
    je .Lz_stored
    cmp $1,%eax
    je .Lz_fixed
    cmp $2,%eax
    je .Lz_dynamic
    jmp .Lz_bad
.Lz_stored:
    movl $0,zi_bits(%rip)
    movq $0,zi_hold(%rip)
    mov zi_read(%rip),%rsi
    lea 4(%rsi),%rax
    cmp zi_end(%rip),%rax
    ja .Lz_bad
    movzwl (%rsi),%ecx
    movzwl 2(%rsi),%eax
    xor $65535,%eax
    cmp %eax,%ecx
    jne .Lz_bad
    add $4,%rsi
    lea (%rsi,%rcx),%rax
    cmp zi_end(%rip),%rax
    ja .Lz_bad
    mov %rax,zi_read(%rip)
    mov zi_write(%rip),%rdi
    lea (%rdi,%rcx),%rax
    cmp zi_limit(%rip),%rax
    ja .Lz_bad
    mov %rax,zi_write(%rip)
    rep movsb
    jmp .Lz_block_done
.Lz_fixed:
    lea zi_lengths(%rip),%rdi
    mov $144,%ecx
    mov $8,%al
    rep stosb
    mov $112,%ecx
    mov $9,%al
    rep stosb
    mov $24,%ecx
    mov $7,%al
    rep stosb
    mov $8,%ecx
    mov $8,%al
    rep stosb
    mov $32,%ecx
    mov $5,%al
    rep stosb
    movl $288,zi_nlit(%rip)
    movl $32,zi_ndist(%rip)
    jmp .Lz_build_tables
.Lz_dynamic:
    mov $5,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add $257,%eax
    cmp $286,%eax
    ja .Lz_bad
    mov %eax,zi_nlit(%rip)
    mov $5,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    inc %eax
    mov %eax,zi_ndist(%rip)
    mov $4,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    lea 4(%rax),%ebp
    lea zi_code_lengths(%rip),%rdi
    xor %eax,%eax
    mov $24,%ecx
    rep stosb
    xor %ebx,%ebx
.Lz_code_lengths:
    mov $3,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    lea zi_order(%rip),%rcx
    movzbl (%rcx,%rbx),%edx
    lea zi_code_lengths(%rip),%rcx
    mov %al,(%rcx,%rdx)
    inc %ebx
    cmp %ebp,%ebx
    jb .Lz_code_lengths
    lea zi_code_lengths(%rip),%rdi
    mov $19,%esi
    lea zi_codes(%rip),%rdx
    call zi_build
    test %eax,%eax
    jne .Lz_bad
    xor %ebx,%ebx
    mov zi_nlit(%rip),%ebp
    add zi_ndist(%rip),%ebp
    lea zi_lengths(%rip),%r12
.Lz_lengths:
    lea zi_codes(%rip),%rdi
    call zi_decode
    test %eax,%eax
    js .Lz_bad
    cmp $15,%eax
    ja .Lz_length_repeat
    mov %al,(%r12,%rbx)
    inc %ebx
    jmp .Lz_lengths_next
.Lz_length_repeat:
    cmp $16,%eax
    jne .Lz_zero_repeat
    test %ebx,%ebx
    jz .Lz_bad
    movzbl -1(%r12,%rbx),%r13d
    mov $2,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add $3,%eax
    jmp .Lz_repeat_emit
.Lz_zero_repeat:
    xor %r13d,%r13d
    cmp $17,%eax
    jne .Lz_long_repeat
    mov $3,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add $3,%eax
    jmp .Lz_repeat_emit
.Lz_long_repeat:
    cmp $18,%eax
    jne .Lz_bad
    mov $7,%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add $11,%eax
.Lz_repeat_emit:
    lea (%rbx,%rax),%edx
    cmp %ebp,%edx
    ja .Lz_bad
    mov %eax,%ecx
    lea (%r12,%rbx),%rdi
    mov %r13b,%al
    rep stosb
    mov %edx,%ebx
.Lz_lengths_next:
    cmp %ebp,%ebx
    jb .Lz_lengths
    cmpb $0,256(%r12)
    je .Lz_bad
.Lz_build_tables:
    lea zi_lengths(%rip),%rdi
    mov zi_nlit(%rip),%esi
    lea zi_lit(%rip),%rdx
    call zi_build
    test %eax,%eax
    js .Lz_bad
    jz .Lz_build_distance
    cmpw $1,zi_lit+2(%rip)
    jne .Lz_bad
    movzwl zi_lit(%rip),%eax
    inc %eax
    cmp zi_nlit(%rip),%eax
    jne .Lz_bad
.Lz_build_distance:
    lea zi_lengths(%rip),%rdi
    mov zi_nlit(%rip),%eax
    add %rax,%rdi
    mov zi_ndist(%rip),%esi
    lea zi_dist(%rip),%rdx
    call zi_build
    test %eax,%eax
    js .Lz_bad
    jz .Lz_symbols
    cmpw $1,zi_dist+2(%rip)
    jne .Lz_empty_distance
    movzwl zi_dist(%rip),%eax
    inc %eax
    cmp zi_ndist(%rip),%eax
    je .Lz_symbols
    jmp .Lz_bad
.Lz_empty_distance:
    movzwl zi_dist(%rip),%eax
    cmp zi_ndist(%rip),%eax
    jne .Lz_bad
.Lz_symbols:
    lea zi_lit(%rip),%rdi
    call zi_decode
    cmp $256,%eax
    je .Lz_block_done
    ja .Lz_match
    test %eax,%eax
    js .Lz_bad
    mov zi_write(%rip),%rdi
    cmp zi_limit(%rip),%rdi
    jae .Lz_bad
    mov %al,(%rdi)
    inc %rdi
    mov %rdi,zi_write(%rip)
    jmp .Lz_symbols
.Lz_match:
    sub $257,%eax
    cmp $28,%eax
    ja .Lz_bad
    lea zi_lenbase(%rip),%rdx
    movzwl (%rdx,%rax,2),%r14d
    lea zi_lenextra(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add %eax,%r14d
    lea zi_dist(%rip),%rdi
    call zi_decode
    cmp $29,%eax
    ja .Lz_bad
    lea zi_distbase(%rip),%rdx
    movzwl (%rdx,%rax,2),%r15d
    lea zi_distextra(%rip),%rdx
    movzbl (%rdx,%rax),%edi
    call zi_getbits
    test %eax,%eax
    js .Lz_bad
    add %eax,%r15d
    cmp zi_window(%rip),%r15d
    ja .Lz_bad
    mov zi_write(%rip),%rdi
    mov %rdi,%rax
    sub zi_output(%rip),%rax
    cmp %r15,%rax
    jb .Lz_bad
    lea (%rdi,%r14),%rax
    cmp zi_limit(%rip),%rax
    ja .Lz_bad
    mov %rax,zi_write(%rip)
    mov %rdi,%rsi
    sub %r15,%rsi
    mov %r14d,%ecx
    rep movsb
    jmp .Lz_symbols
.Lz_block_done:
    cmpl $0,zi_final(%rip)
    je .Lz_block
    mov zi_read(%rip),%rax
    cmp zi_end(%rip),%rax
    jne .Lz_bad
    mov zi_write(%rip),%r12
    sub zi_output(%rip),%r12
    mov zi_output(%rip),%rdi
    mov %r12,%rsi
    call z_adler32
    cmp zi_adler(%rip),%eax
    jne .Lz_bad
    mov %r12,%rax
    jmp .Lz_return
.Lz_bad:
    mov $-22,%rax
.Lz_return:
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    pop %rbp
    ret

# Read up to 16 little-endian packed bits; returns -EINVAL on truncation.
zi_getbits:
    mov zi_bits(%rip),%ecx
    mov zi_hold(%rip),%rax
    mov zi_read(%rip),%r8
.Lbits_fill:
    cmp %edi,%ecx
    jae .Lbits_ready
    cmp zi_end(%rip),%r8
    jae .Lbits_bad
    movzbl (%r8),%edx
    inc %r8
    shl %cl,%rdx
    or %rdx,%rax
    add $8,%ecx
    jmp .Lbits_fill
.Lbits_ready:
    mov %r8,zi_read(%rip)
    mov %ecx,%edx
    sub %edi,%edx
    mov %edx,zi_bits(%rip)
    mov %edi,%ecx
    mov %rax,%rdx
    shr %cl,%rdx
    mov %rdx,zi_hold(%rip)
    mov $1,%edx
    shl %cl,%edx
    dec %edx
    and %edx,%eax
    ret
.Lbits_bad:
    mov $-22,%eax
    ret

# Build canonical Huffman count/symbol tables, lengths<=15, symbols<=288.
# Returns remaining code space (0 complete) or -EINVAL if oversubscribed.
zi_build:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %esi,%r13d
    mov %rdx,%rbx
    mov %rdx,%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    xor %ecx,%ecx
.Lbuild_count:
    cmp %r13d,%ecx
    jae .Lbuild_space
    movzbl (%r12,%rcx),%eax
    cmp $15,%eax
    ja .Lbuild_bad
    incw (%rbx,%rax,2)
    inc %ecx
    jmp .Lbuild_count
.Lbuild_space:
    mov $1,%eax
    mov $1,%ecx
.Lbuild_space_loop:
    shl $1,%eax
    movzwl (%rbx,%rcx,2),%edx
    sub %edx,%eax
    js .Lbuild_bad
    inc %ecx
    cmp $16,%ecx
    jb .Lbuild_space_loop
    mov %eax,%r11d
    lea zi_offsets(%rip),%r8
    xor %edx,%edx
    mov $1,%ecx
.Lbuild_offsets:
    mov %dx,(%r8,%rcx,2)
    movzwl (%rbx,%rcx,2),%eax
    add %eax,%edx
    inc %ecx
    cmp $16,%ecx
    jb .Lbuild_offsets
    xor %ecx,%ecx
.Lbuild_symbols:
    cmp %r13d,%ecx
    jae .Lbuild_done
    movzbl (%r12,%rcx),%edx
    test %edx,%edx
    jz .Lbuild_next
    movzwl (%r8,%rdx,2),%eax
    incw (%r8,%rdx,2)
    mov %cx,32(%rbx,%rax,2)
.Lbuild_next:
    inc %ecx
    jmp .Lbuild_symbols
.Lbuild_done:
    mov %r11d,%eax
    jmp .Lbuild_return
.Lbuild_bad:
    mov $-22,%eax
.Lbuild_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

zi_decode:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    xor %ebx,%ebx
    xor %r13d,%r13d
    xor %r14d,%r14d
    mov $1,%r15d
.Ldecode_loop:
    mov $1,%edi
    call zi_getbits
    test %eax,%eax
    js .Ldecode_bad
    or %eax,%ebx
    movzwl (%r12,%r15,2),%edx
    mov %ebx,%eax
    sub %r13d,%eax
    cmp %edx,%eax
    jb .Ldecode_found
    add %edx,%r14d
    add %edx,%r13d
    shl $1,%r13d
    shl $1,%ebx
    inc %r15d
    cmp $15,%r15d
    jbe .Ldecode_loop
.Ldecode_bad:
    mov $-22,%eax
    jmp .Ldecode_return
.Ldecode_found:
    add %r14d,%eax
    movzwl 32(%r12,%rax,2),%eax
.Ldecode_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

z_adler32:
    mov $1,%eax
    xor %edx,%edx
    test %rsi,%rsi
    jz .Ladler_end
.Ladler_loop:
    movzbl (%rdi),%ecx
    inc %rdi
    add %ecx,%eax
    cmp $65521,%eax
    jb .Ladler_s1
    sub $65521,%eax
.Ladler_s1:
    add %eax,%edx
    cmp $65521,%edx
    jb .Ladler_s2
    sub $65521,%edx
.Ladler_s2:
    dec %rsi
    jnz .Ladler_loop
.Ladler_end:
    shl $16,%edx
    or %edx,%eax
    ret

# CRC32 IEEE (PNG), table generated on the first call and then retained.
z_crc32:
    lea zi_crc_table(%rip),%r8
    cmpl $0,zi_crc_ready(%rip)
    jne .Lcrc_run
    xor %ecx,%ecx
.Lcrc_table:
    mov %ecx,%eax
    mov $8,%edx
.Lcrc_bit:
    shr $1,%eax
    jnc .Lcrc_no_xor
    xor $0xedb88320,%eax
.Lcrc_no_xor:
    dec %edx
    jnz .Lcrc_bit
    mov %eax,(%r8,%rcx,4)
    inc %ecx
    cmp $256,%ecx
    jb .Lcrc_table
    movl $1,zi_crc_ready(%rip)
.Lcrc_run:
    mov $-1,%eax
    test %rsi,%rsi
    jz .Lcrc_done
.Lcrc_byte:
    movzbl (%rdi),%edx
    inc %rdi
    xor %eax,%edx
    and $255,%edx
    shr $8,%eax
    xor (%r8,%rdx,4),%eax
    dec %rsi
    jnz .Lcrc_byte
.Lcrc_done:
    not %eax
    ret

.section .rodata
zi_order: .byte 16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
zi_lenbase: .word 3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258
zi_lenextra: .byte 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0
zi_distbase: .word 1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577
zi_distextra: .byte 0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
.section .bss
.balign 16
zi_read: .skip 8
zi_end: .skip 8
zi_output: .skip 8
zi_write: .skip 8
zi_limit: .skip 8
zi_hold: .skip 8
zi_bits: .skip 4
zi_final: .skip 4
zi_adler: .skip 4
zi_nlit: .skip 4
zi_ndist: .skip 4
zi_window: .skip 4
zi_offsets: .skip 32
zi_lengths: .skip 320
zi_code_lengths: .skip 24
.balign 8
zi_lit: .skip 608
zi_dist: .skip 608
zi_codes: .skip 608
zi_crc_ready: .skip 4
zi_crc_table: .skip 1024
.section .note.GNU-stack,"",@progbits
