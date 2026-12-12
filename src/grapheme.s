# Complete bounded extended graphemes. Unicode tables are checked in; neither
# generation nor a Unicode library is required to build or run ztty.
.include "terminal.inc"
.include "unicode_data.inc"
.equ CLUSTER_RECORD, 272
.equ CLUSTER_CAPACITY, 16384
.equ CLUSTER_BUDGET, 1048576
.section .data
.balign 8
.global term_grapheme_data_start, term_grapheme_data_end
.global term_grapheme_data_size
term_grapheme_data_start:
.global term_grapheme_valid, term_grapheme_x, term_grapheme_y, term_grapheme_overflow
.global term_cluster_pool, term_cluster_count, term_cluster_bytes, term_cluster_free
term_grapheme_valid: .long 0
term_grapheme_x: .long 0
term_grapheme_y: .long 0
term_grapheme_overflow: .long 0
term_grapheme_writes: .quad 0
term_grapheme_collect_after: .quad 0
term_cluster_pool: .quad 0
term_cluster_count: .long 0
term_cluster_bytes: .long 0
term_cluster_free: .long 0
term_grapheme_data_end:
.set term_grapheme_data_size, .-term_grapheme_data_start
.section .bss
.balign 16
.global term_cluster_hash
term_cluster_hash: .skip 131072
term_cluster_marks: .skip 16384
term_cluster_text: .skip 264
# This tracks the local hash table, independently of imported pool state.
.Lcluster_hash_dirty: .skip 4

.section .text
.global term_unicode_properties, term_unicode_width, term_utf8_encode, term_utf8_decode
.global term_grapheme_boundary, term_cluster_width
.global term_cell_utf8, term_cell_link, term_cell_link_id, term_cell_underline
.global term_grapheme_reset, term_grapheme_extend, term_grapheme_store
.global term_grapheme_ascii, term_cluster_intern, term_cluster_collect

# Property flags: GCB0..3, ExtendedPictographic4, InCB consonant/linker/extend5..7,
# scalar width8..9, registered emoji/text presentation base10.
term_unicode_properties:
    cmpl $256, %edi
    jb .Lunicode_latin1
    # These are exact uniform ranges from the generated Unicode table.
    leal -TERM_UNICODE_HAN_FIRST(%rdi), %eax
    cmpl $(TERM_UNICODE_HAN_LAST-TERM_UNICODE_HAN_FIRST), %eax
    jbe .Lunicode_cjk
    leal -TERM_UNICODE_COMBINING_FIRST(%rdi), %eax
    cmpl $(TERM_UNICODE_COMBINING_LAST-TERM_UNICODE_COMBINING_FIRST), %eax
    jbe .Lunicode_combining
    cmpl $0xac00, %edi
    jb .Lunicode_search
    cmpl $0xd7a3, %edi
    ja .Lunicode_search
    leal -0xac00(%rdi), %eax
    xorl %edx, %edx
    movl $28, %ecx
    divl %ecx
    movl $0x20c, %eax
    testl %edx, %edx
    jz .Lunicode_return
    incl %eax
    ret
.Lunicode_search:
    xorl %r8d, %r8d
    movl $TERM_UNICODE_RANGE_COUNT, %r9d
    leaq term_unicode_ranges(%rip), %r10
.Lunicode_loop:
    cmpl %r9d, %r8d
    jae .Lunicode_default
    leal (%r8,%r9), %eax
    shrl $1, %eax
    leaq (%rax,%rax,4), %rdx
    leaq (%r10,%rdx,2), %rdx
    cmpl (%rdx), %edi
    jb .Lunicode_lower
    cmpl 4(%rdx), %edi
    ja .Lunicode_upper
    movzwl 8(%rdx), %eax
.Lunicode_return:
    ret
.Lunicode_lower:
    movl %eax, %r9d
    jmp .Lunicode_loop
.Lunicode_upper:
    leal 1(%rax), %r8d
    jmp .Lunicode_loop
.Lunicode_default:
    movl $256, %eax
    ret
.Lunicode_latin1:
    movl %edi, %eax
    leaq term_unicode_latin1(%rip), %rdx
    movzwl (%rdx,%rax,2), %eax
    ret
.Lunicode_cjk:
    movl $TERM_UNICODE_HAN_VALUE, %eax
    ret
.Lunicode_combining:
    movl $TERM_UNICODE_COMBINING_VALUE, %eax
    ret

term_unicode_width:
    subq $8, %rsp
    call term_unicode_properties
    shrl $8, %eax
    andl $3, %eax
    addq $8, %rsp
    ret

# Valid scalar edi -> UTF8 at rsi; eax byte count. No NUL is added.
term_utf8_encode:
    movl %edi, %eax
    cmpl $0x80, %eax
    jae .Lencode_two
    movb %al, (%rsi)
    movl $1, %eax
    ret
.Lencode_two:
    cmpl $0x800, %eax
    jae .Lencode_three
    movl %eax, %edx
    shrl $6, %edx
    orl $0xc0, %edx
    movb %dl, (%rsi)
    andl $63, %eax
    orl $0x80, %eax
    movb %al, 1(%rsi)
    movl $2, %eax
    ret
.Lencode_three:
    cmpl $0x10000, %eax
    jae .Lencode_four
    movl %eax, %edx
    shrl $12, %edx
    orl $0xe0, %edx
    movb %dl, (%rsi)
    movl %eax, %edx
    shrl $6, %edx
    andl $63, %edx
    orl $0x80, %edx
    movb %dl, 1(%rsi)
    andl $63, %eax
    orl $0x80, %eax
    movb %al, 2(%rsi)
    movl $3, %eax
    ret
.Lencode_four:
    movl %eax, %edx
    shrl $18, %edx
    orl $0xf0, %edx
    movb %dl, (%rsi)
    movl %eax, %edx
    shrl $12, %edx
    andl $63, %edx
    orl $0x80, %edx
    movb %dl, 1(%rsi)
    movl %eax, %edx
    shrl $6, %edx
    andl $63, %edx
    orl $0x80, %edx
    movb %dl, 2(%rsi)
    andl $63, %eax
    orl $0x80, %eax
    movb %al, 3(%rsi)
    movl $4, %eax
    ret

# Decode trusted internal UTF8 at rdi. Returns eax scalar, edx bytes.
term_utf8_decode:
    movzbl (%rdi), %eax
    movl $1, %edx
    cmpl $0x80, %eax
    jb .Ldecode_done
    cmpl $0xe0, %eax
    jae .Ldecode_three
    andl $31, %eax
    movl $2, %edx
    jmp .Ldecode_continue
.Ldecode_three:
    cmpl $0xf0, %eax
    jae .Ldecode_four
    andl $15, %eax
    movl $3, %edx
    jmp .Ldecode_continue
.Ldecode_four:
    andl $7, %eax
    movl $4, %edx
.Ldecode_continue:
    movl $1, %ecx
.Ldecode_loop:
    movzbl (%rdi,%rcx), %r8d
    andl $63, %r8d
    shll $6, %eax
    orl %r8d, %eax
    incl %ecx
    cmpl %edx, %ecx
    jb .Ldecode_loop
.Ldecode_done:
    ret

# Prefix UTF8 rdi,len rsi,new scalar edx. Implements UAX29 GB3..GB999, including
# GB9c Indic conjuncts, GB11 emoji ZWJ and regional-indicator parity.
term_grapheme_boundary:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24, %rsp
    movq %rdi, %r12
    leaq (%rdi,%rsi), %r13
    movl %edx, %edi
    call term_unicode_properties
    movl %eax, %r15d
    xorl %ebx, %ebx
    xorl %ebp, %ebp
    xorl %r14d, %r14d
    movl $0, (%rsp)
    movl $0, 4(%rsp)
    cmpq %r13, %r12
    jae .Lboundary_yes
.Lboundary_prefix:
    movq %r12, %rdi
    call term_utf8_decode
    addq %rdx, %r12
    movl %eax, %edi
    call term_unicode_properties
    movl %eax, 4(%rsp)
    movl %eax, %ebx
    andl $15, %ebx
    # RI parity only spans immediately consecutive regional indicators.
    cmpl $6, %ebx
    jne .Lboundary_not_ri
    incl %r14d
    jmp .Lboundary_ep
.Lboundary_not_ri:
    xorl %r14d, %r14d
.Lboundary_ep:
    testl $16, %eax
    jnz .Lboundary_ep_start
    cmpl $4, %ebx
    jne .Lboundary_ep_zwj
    cmpl $1, %ebp
    je .Lboundary_incb
    jmp .Lboundary_ep_clear
.Lboundary_ep_zwj:
    cmpl $5, %ebx
    jne .Lboundary_ep_clear
    cmpl $1, %ebp
    jne .Lboundary_ep_clear
    movl $2, %ebp
    jmp .Lboundary_incb
.Lboundary_ep_start:
    movl $1, %ebp
    jmp .Lboundary_incb
.Lboundary_ep_clear:
    xorl %ebp, %ebp
.Lboundary_incb:
    testl $32, %eax
    jnz .Lboundary_incb_start
    cmpl $0, (%rsp)
    je .Lboundary_prefix_next
    testl $64, %eax
    jnz .Lboundary_incb_link
    testl $128, %eax
    jnz .Lboundary_prefix_next
    movl $0, (%rsp)
    jmp .Lboundary_prefix_next
.Lboundary_incb_start:
    movl $1, (%rsp)
    jmp .Lboundary_prefix_next
.Lboundary_incb_link:
    movl $2, (%rsp)
.Lboundary_prefix_next:
    cmpq %r13, %r12
    jb .Lboundary_prefix
    movl %r15d, %edx
    andl $15, %edx
    cmpl $1, %ebx
    jne .Lboundary_controls
    cmpl $2, %edx
    je .Lboundary_no
.Lboundary_controls:
    testl %ebx, %ebx
    jz .Lboundary_new_control
    cmpl $3, %ebx
    jbe .Lboundary_yes
.Lboundary_new_control:
    testl %edx, %edx
    jz .Lboundary_hangul
    cmpl $3, %edx
    jbe .Lboundary_yes
.Lboundary_hangul:
    cmpl $9, %ebx
    jne .Lboundary_hangul_v
    cmpl $9, %edx
    je .Lboundary_no
    cmpl $10, %edx
    je .Lboundary_no
    cmpl $12, %edx
    je .Lboundary_no
    cmpl $13, %edx
    je .Lboundary_no
.Lboundary_hangul_v:
    cmpl $10, %ebx
    je .Lboundary_v_follow
    cmpl $12, %ebx
    jne .Lboundary_hangul_t
.Lboundary_v_follow:
    cmpl $10, %edx
    je .Lboundary_no
    cmpl $11, %edx
    je .Lboundary_no
.Lboundary_hangul_t:
    cmpl $11, %ebx
    je .Lboundary_t_follow
    cmpl $13, %ebx
    jne .Lboundary_extenders
.Lboundary_t_follow:
    cmpl $11, %edx
    je .Lboundary_no
.Lboundary_extenders:
    cmpl $4, %edx
    je .Lboundary_no
    cmpl $5, %edx
    je .Lboundary_no
    cmpl $8, %edx
    je .Lboundary_no
    cmpl $7, %ebx
    je .Lboundary_no
    testl $32, %r15d
    jz .Lboundary_emoji
    cmpl $2, (%rsp)
    je .Lboundary_no
.Lboundary_emoji:
    testl $16, %r15d
    jz .Lboundary_ri
    cmpl $2, %ebp
    je .Lboundary_no
.Lboundary_ri:
    cmpl $6, %ebx
    jne .Lboundary_yes
    cmpl $6, %edx
    jne .Lboundary_yes
    testl $1, %r14d
    jnz .Lboundary_no
.Lboundary_yes:
    movl $1, %eax
    jmp .Lboundary_return
.Lboundary_no:
    xorl %eax, %eax
.Lboundary_return:
    addq $24, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Cell presentation is at most2 columns. Combining scalar widths are added;
# registered VS15/VS16 pairs replace the preceding base's contribution.
term_cluster_width:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movq %rdi, %r12
    leaq (%rdi,%rsi), %r13
    xorl %ebx, %ebx
    xorl %ebp, %ebp
    xorl %r14d, %r14d
.Lcluster_width_next:
    cmpq %r13, %r12
    jae .Lcluster_width_done
    movq %r12, %rdi
    call term_utf8_decode
    addq %rdx, %r12
    cmpl $0xfe0e, %eax
    je .Lcluster_vs15
    cmpl $0xfe0f, %eax
    je .Lcluster_vs16
    cmpl $0x20e3, %eax
    je .Lcluster_keycap
    movl %eax, %edi
    call term_unicode_properties
    movl %eax, %ebp
    shrl $8, %eax
    andl $3, %eax
    movl %eax, %r14d
    addl %eax, %ebx
    jmp .Lcluster_width_next
.Lcluster_vs15:
    testl $1024, %ebp
    jz .Lcluster_width_next
    subl %r14d, %ebx
    incl %ebx
    movl $1, %r14d
    jmp .Lcluster_width_next
.Lcluster_vs16:
    testl $1024, %ebp
    jz .Lcluster_width_next
    subl %r14d, %ebx
    addl $2, %ebx
    movl $2, %r14d
    jmp .Lcluster_width_next
.Lcluster_keycap:
    cmpl $2, %ebx
    jae .Lcluster_width_next
    movl $2, %ebx
    jmp .Lcluster_width_next
.Lcluster_width_done:
    movl %ebx, %eax
    movl $2, %edx
    cmpl %edx, %eax
    cmoval %edx, %eax
    testl %eax, %eax
    jnz .Lcluster_width_return
    incl %eax
.Lcluster_width_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Returns record pointer orNULL, independently validating the public cell ID.
term_cell_record:
    testw $TERM_ATTR_EXTENDED, 20(%rdi)
    jz .Lcell_record_none
    movl 8(%rdi), %eax
    testl %eax, %eax
    jz .Lcell_record_none
    cmpl term_cluster_count(%rip), %eax
    ja .Lcell_record_none
    decl %eax
    imulq $CLUSTER_RECORD, %rax, %rax
    addq term_cluster_pool(%rip), %rax
    cmpw $0, 4(%rax)
    je .Lcell_record_none
    cmpw $256, 4(%rax)
    ja .Lcell_record_none
    ret
.Lcell_record_none:
    xorl %eax, %eax
    ret

term_cell_utf8:
    cmpb $0, 22(%rdi)
    je .Lcell_utf8_empty
    pushq %rbx
    pushq %r12
    pushq %r13
    subq $16, %rsp
    movq %rdi, %rbx
    movq %rsi, %r12
    movq %rdx, %r13
    call term_cell_record
    testq %rax, %rax
    jz .Lcell_utf8_inline
    movzwl 4(%rax), %ecx
    cmpq %r13, %rcx
    ja .Lcell_utf8_nospace
    leaq 16(%rax), %rsi
    movq %r12, %rdi
    movl %ecx, %edx
    rep movsb
    movl %edx, %eax
    jmp .Lcell_utf8_return
.Lcell_utf8_inline:
    movl (%rbx), %edi
    testl %edi, %edi
    jnz .Lcell_utf8_base
    movl $32, %edi
.Lcell_utf8_base:
    movq %rsp, %rsi
    call term_utf8_encode
    movl %eax, %r9d
    movl 4(%rbx), %edi
    testl %edi, %edi
    jz .Lcell_utf8_copy_inline
    leaq (%rsp,%r9), %rsi
    call term_utf8_encode
    addl %eax, %r9d
    testw $TERM_ATTR_EXTENDED, 20(%rbx)
    jnz .Lcell_utf8_copy_inline
    movl 8(%rbx), %edi
    testl %edi, %edi
    jz .Lcell_utf8_copy_inline
    leaq (%rsp,%r9), %rsi
    call term_utf8_encode
    addl %eax, %r9d
.Lcell_utf8_copy_inline:
    cmpq %r13, %r9
    ja .Lcell_utf8_nospace
    movq %rsp, %rsi
    movq %r12, %rdi
    movq %r9, %rcx
    rep movsb
    movl %r9d, %eax
    jmp .Lcell_utf8_return
.Lcell_utf8_nospace:
    movq $-28, %rax
.Lcell_utf8_return:
    addq $16, %rsp
    popq %r13
    popq %r12
    popq %rbx
    ret
.Lcell_utf8_empty:
    xorl %eax, %eax
    ret

term_cell_link_id:
    cmpl $0x10eeee, (%rdi)
    je .Lcell_record_none
    subq $8, %rsp
    call term_cell_record
    testq %rax, %rax
    jz .Lcell_link_id_done
    movl 8(%rax), %eax
.Lcell_link_id_done:
    addq $8, %rsp
    ret
term_cell_link:
    subq $8, %rsp
    call term_cell_link_id
    movl %eax, %edi
    addq $8, %rsp
    jmp term_link_uri
term_cell_underline:
    subq $8, %rsp
    call term_cell_record
    testq %rax, %rax
    jz .Lcell_underline_done
    movl 12(%rax), %eax
.Lcell_underline_done:
    addq $8, %rsp
    ret

.global term_cell_placeholder
term_cell_placeholder:
    cmpl $0x10eeee, (%rdi)
    jne .Lplaceholder_none
    pushq %rbx
    movl 12(%rdi), %ebx
    call term_cell_underline
    movl %eax, %edx
    andl $0xffffff, %edx
    movl %ebx, %eax
    andl $0xffffff, %eax
    popq %rbx
    ret
.Lplaceholder_none:
    xorl %eax, %eax
    xorl %edx, %edx
    ret

.section .note.GNU-stack,"",@progbits

.section .text
term_grapheme_reset:
    movl $0, term_grapheme_valid(%rip)
    movl $0, term_grapheme_overflow(%rip)
    movq $0, term_grapheme_writes(%rip)
    movq $0, term_grapheme_collect_after(%rip)
    movl $0, term_cluster_count(%rip)
    movl $0, term_cluster_bytes(%rip)
    movl $0, term_cluster_free(%rip)
.Lcluster_hash_reset:
    cmpl $0, .Lcluster_hash_dirty(%rip)
    je .Lcluster_hash_clean
    leaq term_cluster_hash(%rip), %rdi
    movl $16384, %ecx
    xorl %eax, %eax
    rep stosq
    movl $0, .Lcluster_hash_dirty(%rip)
.Lcluster_hash_clean:
    ret

# Hash immutable text, hyperlink and underline color together; cell copies
# retain stable IDs. The pool is capped at16384 records and1MiB live text+headers.
# rdi=text,rsi=len,edx=link,ecx=underline -> eax ID,0 on bounded exhaustion.
term_cluster_intern:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24, %rsp
    movq %rdi, %r12
    movl %esi, %r13d
    movl %edx, %r14d
    movl %ecx, %r15d
    testl %r13d, %r13d
    jz .Lintern_fail
    cmpl $256, %r13d
    ja .Lintern_fail
    movl $2166136261, %ebp
    xorl %ecx, %ecx
.Lintern_hash_loop:
    movzbl (%r12,%rcx), %eax
    xorl %eax, %ebp
    imull $16777619, %ebp, %ebp
    incl %ecx
    cmpl %r13d, %ecx
    jb .Lintern_hash_loop
    xorl %r14d, %ebp
    imull $16777619, %ebp, %ebp
    xorl %r15d, %ebp
    imull $16777619, %ebp, %ebp
    cmpq $0, term_cluster_pool(%rip)
    jne .Lintern_search_start
    xorl %edi, %edi
    movl $(CLUSTER_RECORD*CLUSTER_CAPACITY), %esi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lintern_fail
    movq %rax, term_cluster_pool(%rip)
.Lintern_search_start:
    movl $0, 0(%rsp)
.Lintern_search_retry:
    movl %ebp, %ebx
    andl $32767, %ebx
.Lintern_search:
    leaq term_cluster_hash(%rip), %rdx
    movl (%rdx,%rbx,4), %eax
    testl %eax, %eax
    jz .Lintern_create
    movl %eax, 4(%rsp)
    decl %eax
    imulq $CLUSTER_RECORD, %rax, %rax
    addq term_cluster_pool(%rip), %rax
    cmpl (%rax), %ebp
    jne .Lintern_probe
    cmpw 4(%rax), %r13w
    jne .Lintern_probe
    cmpl 8(%rax), %r14d
    jne .Lintern_probe
    cmpl 12(%rax), %r15d
    jne .Lintern_probe
    leaq 16(%rax), %rdi
    movq %r12, %rsi
    movl %r13d, %ecx
    repe cmpsb
    jne .Lintern_probe
    movl 4(%rsp), %eax
    jmp .Lintern_return
.Lintern_probe:
    incl %ebx
    andl $32767, %ebx
    jmp .Lintern_search
.Lintern_create:
    movl term_cluster_bytes(%rip), %eax
    leal 16(%rax,%r13), %eax
    cmpl $CLUSTER_BUDGET, %eax
    ja .Lintern_collect
    cmpl $0, term_cluster_free(%rip)
    jne .Lintern_use_free
    movl term_cluster_count(%rip), %eax
    cmpl $CLUSTER_CAPACITY, %eax
    jae .Lintern_collect
    incl %eax
    movl %eax, term_cluster_count(%rip)
    movl %eax, 4(%rsp)
    decl %eax
    imulq $CLUSTER_RECORD, %rax, %rax
    addq term_cluster_pool(%rip), %rax
    jmp .Lintern_store
.Lintern_use_free:
    movl term_cluster_free(%rip), %eax
    movl %eax, 4(%rsp)
    decl %eax
    imulq $CLUSTER_RECORD, %rax, %rax
    addq term_cluster_pool(%rip), %rax
    movl (%rax), %edx
    movl %edx, term_cluster_free(%rip)
.Lintern_store:
    movl %ebp, (%rax)
    movw %r13w, 4(%rax)
    movw $0, 6(%rax)
    movl %r14d, 8(%rax)
    movl %r15d, 12(%rax)
    leaq 16(%rax), %rdi
    movq %r12, %rsi
    movl %r13d, %ecx
    rep movsb
    leal 16(%r13), %eax
    addl %eax, term_cluster_bytes(%rip)
    movl 4(%rsp), %eax
    leaq term_cluster_hash(%rip), %rdx
    movl %eax, (%rdx,%rbx,4)
    movl $1, .Lcluster_hash_dirty(%rip)
    jmp .Lintern_return
.Lintern_collect:
    cmpl $0, 0(%rsp)
    jne .Lintern_fail
    movq term_grapheme_writes(%rip), %rax
    cmpq term_grapheme_collect_after(%rip), %rax
    jb .Lintern_fail
    addq $4096, %rax
    movq %rax, term_grapheme_collect_after(%rip)
    movl $1, 0(%rsp)
    call term_cluster_collect
    jmp .Lintern_search_retry
.Lintern_fail:
    xorl %eax, %eax
.Lintern_return:
    addq $24, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Mark stored screens and all allocated history slots. Unused mmap rows are
# zero, and every overwritten slot is a complete row. An omitted frame-import
# blank has no cluster references and must not be faulted in by collection.
term_cluster_collect:
    cmpl $0, term_cluster_count(%rip)
    je .Lcollect_empty
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    leaq term_cluster_marks(%rip), %rdi
    movl $2048, %ecx
    xorl %eax, %eax
    rep stosq
    # Omitted primary rows may still contain stale backing bytes after a
    # reset. Only rows owned by the physical-row sidecar can hold references.
    xorl %ebx, %ebx
.Lcollect_primary_rows:
    cmpl term_rows(%rip), %ebx
    jae .Lcollect_alternate
    leaq term_primary_rows(%rip), %rax
    cmpb $0, (%rax,%rbx)
    je .Lcollect_primary_next
    movl %ebx, %edi
    call term_primary_row_read
    movq %rax, %rdi
    movl term_cols(%rip), %esi
    call term_cluster_mark_cells
.Lcollect_primary_next:
    incl %ebx
    jmp .Lcollect_primary_rows
.Lcollect_alternate:
    cmpl $2, term_lazy_screen(%rip)
    je .Lcollect_history
    movq term_storage(%rip), %rdi
    addq term_screen_bytes(%rip), %rdi
    movl term_cols(%rip), %esi
    imull term_rows(%rip), %esi
    call term_cluster_mark_cells
.Lcollect_history:
    movq term_hist(%rip), %rdi
    movl term_hist_capacity(%rip), %esi
    imull term_cols(%rip), %esi
    call term_cluster_mark_cells
    call .Lcluster_hash_reset
    movl $0, term_cluster_bytes(%rip)
    movl $0, term_cluster_free(%rip)
    movq term_cluster_pool(%rip), %r12
    xorl %ebx, %ebx
.Lcollect_records:
    cmpl term_cluster_count(%rip), %ebx
    jae .Lcollect_done
    leaq term_cluster_marks(%rip), %rdx
    cmpb $0, (%rdx,%rbx)
    je .Lcollect_free
    movzwl 4(%r12), %eax
    testl %eax, %eax
    jz .Lcollect_free
    addl $16, %eax
    addl %eax, term_cluster_bytes(%rip)
    movl (%r12), %eax
    andl $32767, %eax
    leaq term_cluster_hash(%rip), %rdx
.Lcollect_hash_probe:
    cmpl $0, (%rdx,%rax,4)
    je .Lcollect_hash_store
    incl %eax
    andl $32767, %eax
    jmp .Lcollect_hash_probe
.Lcollect_hash_store:
    leal 1(%rbx), %ecx
    movl %ecx, (%rdx,%rax,4)
    movl $1, .Lcluster_hash_dirty(%rip)
    jmp .Lcollect_next
.Lcollect_free:
    movl term_cluster_free(%rip), %eax
    movl %eax, (%r12)
    movw $0, 4(%r12)
    leal 1(%rbx), %eax
    movl %eax, term_cluster_free(%rip)
.Lcollect_next:
    incl %ebx
    addq $CLUSTER_RECORD, %r12
    jmp .Lcollect_records
.Lcollect_done:
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret
.Lcollect_empty:
    movl $0, term_cluster_bytes(%rip)
    movl $0, term_cluster_free(%rip)
    # An ASCII import can replace a nonempty pool; clear its stale IDs once.
    jmp .Lcluster_hash_reset

term_cluster_mark_cells:
    testq %rdi, %rdi
    jz .Lmark_cells_done
    testq %rsi, %rsi
    jz .Lmark_cells_done
    leaq term_cluster_marks(%rip), %rdx
.Lmark_cells_loop:
    testw $TERM_ATTR_EXTENDED, 20(%rdi)
    jz .Lmark_cells_next
    movl 8(%rdi), %eax
    testl %eax, %eax
    jz .Lmark_cells_next
    cmpl term_cluster_count(%rip), %eax
    ja .Lmark_cells_next
    decl %eax
    movb $1, (%rdx,%rax)
.Lmark_cells_next:
    addq $24, %rdi
    decq %rsi
    jnz .Lmark_cells_loop
.Lmark_cells_done:
    ret

# New scalar cell at rdi. Retain non-text metadata in the same immutable pool.
term_grapheme_store:
    pushq %rbx
    subq $16, %rsp
    movq %rdi, %rbx
    movl term_active_link(%rip), %eax
    movl term_underline_color(%rip), %edx
    cmpl $0x10eeee, (%rbx)
    jne .Lstore_metadata_values
    xorl %eax, %eax
    movl term_underline_raw(%rip), %edx
.Lstore_metadata_values:
    movl %eax, 8(%rsp)
    movl %edx, 12(%rsp)
    orl %edx, %eax
    jz .Lstore_remember
    movl (%rbx), %edi
    movq %rsp, %rsi
    call term_utf8_encode
    movq %rsp, %rdi
    movl %eax, %esi
    movl 8(%rsp), %edx
    movl 12(%rsp), %ecx
    call term_cluster_intern
    testl %eax, %eax
    jz .Lstore_remember
    movl %eax, 8(%rbx)
    orw $TERM_ATTR_EXTENDED, 20(%rbx)
.Lstore_remember:
    movl term_cursor_x(%rip), %eax
    movl %eax, term_grapheme_x(%rip)
    movl term_cursor_y(%rip), %eax
    movl %eax, term_grapheme_y(%rip)
    movl $1, term_grapheme_valid(%rip)
    movl $0, term_grapheme_overflow(%rip)
    incq term_grapheme_writes(%rip)
    addq $16, %rsp
    popq %rbx
    ret

# ASCII-run endpoint (x,y,count) is remembered without per-cell calls.
term_grapheme_ascii:
    movl %edi, term_grapheme_x(%rip)
    movl %esi, term_grapheme_y(%rip)
    movl $1, term_grapheme_valid(%rip)
    movl $0, term_grapheme_overflow(%rip)
    addq %rdx, term_grapheme_writes(%rip)
    ret

# Try to append one scalar to the last emitted cluster. Cursor controls break
# positive-width continuation; zero-width input can still address the previous
# cell. The caller falls through to ordinary output on a confirmed boundary.
term_grapheme_extend:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $120, %rsp
    movl %edi, %r12d
    movl $0, 36(%rsp)
    call term_unicode_properties
    movl %eax, 64(%rsp)
    shrl $8, %eax
    andl $3, %eax
    movl %eax, 60(%rsp)
    movl term_cursor_x(%rip), %eax
    movl %eax, 24(%rsp)
    movl term_cursor_y(%rip), %eax
    movl %eax, 28(%rsp)
    movl term_wrap(%rip), %eax
    movl %eax, 32(%rsp)
    cmpl $0, term_grapheme_valid(%rip)
    je .Lextend_addressed
    movl term_grapheme_x(%rip), %r13d
    movl term_grapheme_y(%rip), %r14d
    cmpl term_cols(%rip), %r13d
    jae .Lextend_invalidate
    cmpl term_rows(%rip), %r14d
    jae .Lextend_invalidate
    movl %r14d, %edi
    call term_row
    imulq $24, %r13, %rdx
    leaq (%rax,%rdx), %rbx
    movzbl 22(%rbx), %r15d
    testl %r15d, %r15d
    jz .Lextend_invalidate
    cmpl term_cursor_y(%rip), %r14d
    jne .Lextend_invalidate
    leal (%r13,%r15), %eax
    xorl %edx, %edx
    cmpl term_cols(%rip), %eax
    jb .Lextend_expected
    movl term_cols(%rip), %eax
    decl %eax
    testl $TERM_MODE_WRAP, term_modes(%rip)
    setne %dl
.Lextend_expected:
    cmpl term_cursor_x(%rip), %eax
    jne .Lextend_invalidate
    cmpl term_wrap(%rip), %edx
    jne .Lextend_invalidate
    jmp .Lextend_candidate
.Lextend_invalidate:
    movl $0, term_grapheme_valid(%rip)
.Lextend_addressed:
    cmpl $0, 60(%rsp)
    jne .Lextend_no
    movl $1, 36(%rsp)
    movl $0, term_grapheme_overflow(%rip)
    movl term_cursor_x(%rip), %r13d
    movl term_cursor_y(%rip), %r14d
    cmpl $0, term_wrap(%rip)
    jne .Lextend_address_row
    testl %r13d, %r13d
    jz .Lextend_no
    decl %r13d
.Lextend_address_row:
    movl %r14d, %edi
    call term_row
    imulq $24, %r13, %rdx
    leaq (%rax,%rdx), %rbx
    cmpb $0, 22(%rbx)
    jne .Lextend_address_width
    testl %r13d, %r13d
    jz .Lextend_no
    decl %r13d
    subq $24, %rbx
.Lextend_address_width:
    movzbl 22(%rbx), %r15d
    testl %r15d, %r15d
    jz .Lextend_no
.Lextend_candidate:
    cmpl $0, term_grapheme_overflow(%rip)
    je .Lextend_check_ascii
    cmpl $0, 60(%rsp)
    je .Lextend_yes
    jmp .Lextend_no
.Lextend_check_ascii:
    cmpl $128, %r12d
    jae .Lextend_load
    cmpl $128, (%rbx)
    jb .Lextend_no
.Lextend_load:
    # For GCB=Other outside Indic consonants, only Prepend (GB9b) or
    # a ZWJ before an extended pictograph (GB11) can prevent a break.
    # Check the inline tail before encoding and rescanning the prefix.
    testw $TERM_ATTR_EXTENDED, 20(%rbx)
    jnz .Lextend_load_text
    testl $(15|32), 64(%rsp)
    jnz .Lextend_inline_mark
    movl 8(%rbx), %edi
    testl %edi, %edi
    jnz .Lextend_inline_last
    movl 4(%rbx), %edi
    testl %edi, %edi
    jnz .Lextend_inline_last
    movl (%rbx), %edi
.Lextend_inline_last:
    call term_unicode_properties
    andl $15, %eax
    cmpl $7, %eax
    je .Lextend_load_text
    cmpl $5, %eax
    jne .Lextend_no
    testl $16, 64(%rsp)
    jz .Lextend_no
    jmp .Lextend_load_text
.Lextend_inline_mark:
    # Common combining marks fit the two inline slots and contribute zero
    # columns. Selectors and keycaps may change presentation and use the full
    # path. GB4 still breaks after an inline control scalar.
    movl 64(%rsp), %eax
    andl $0x30f, %eax
    cmpl $4, %eax
    jne .Lextend_load_text
    cmpl $0xfe0e, %r12d
    je .Lextend_load_text
    cmpl $0xfe0f, %r12d
    je .Lextend_load_text
    cmpl $0x20e3, %r12d
    je .Lextend_load_text
    cmpl $0, 8(%rbx)
    jne .Lextend_load_text
    movl 4(%rbx), %edi
    testl %edi, %edi
    jnz .Lextend_mark_last
    movl (%rbx), %edi
.Lextend_mark_last:
    call term_unicode_properties
    andl $15, %eax
    testl %eax, %eax
    jz .Lextend_inline_append
    cmpl $3, %eax
    jbe .Lextend_no
.Lextend_inline_append:
    movl %r13d, %edi
    leal (%r13,%r15), %esi
    movl $1, %edx
    call term_note_span
    cmpl $0, 4(%rbx)
    jne .Lextend_inline_second
    movl %r12d, 4(%rbx)
    jmp .Lextend_inline_remember
.Lextend_inline_second:
    movl %r12d, 8(%rbx)
.Lextend_inline_remember:
    movl (%rbx), %eax
    movl %eax, term_last_char(%rip)
    movl %r13d, term_grapheme_x(%rip)
    movl %r14d, term_grapheme_y(%rip)
    movl $1, term_grapheme_valid(%rip)
    movl $0, term_grapheme_overflow(%rip)
    incq term_grapheme_writes(%rip)
    leaq term_dirty(%rip), %rax
    movb $1, (%rax,%r14)
    jmp .Lextend_yes
.Lextend_load_text:
    movq %rbx, %rdi
    leaq term_cluster_text(%rip), %rsi
    movl $256, %edx
    call term_cell_utf8
    testq %rax, %rax
    jle .Lextend_no
    movl %eax, 80(%rsp)
    leaq term_cluster_text(%rip), %rdi
    movl %eax, %esi
    movl %r12d, %edx
    call term_grapheme_boundary
    testl %eax, %eax
    jnz .Lextend_no
    movq (%rbx), %rax
    movq %rax, (%rsp)
    movq 8(%rbx), %rax
    movq %rax, 8(%rsp)
    movq 16(%rbx), %rax
    movq %rax, 16(%rsp)
    movq %rbx, %rdi
    call term_cell_link_id
    movl %eax, 88(%rsp)
    movq %rbx, %rdi
    call term_cell_underline
    movl %eax, 92(%rsp)
    movl %r12d, %edi
    movl 80(%rsp), %eax
    leaq term_cluster_text(%rip), %rsi
    addq %rax, %rsi
    call term_utf8_encode
    addl 80(%rsp), %eax
    movl %eax, 80(%rsp)
    cmpl $256, %eax
    ja .Lextend_overflow
    leaq term_cluster_text(%rip), %rdi
    movl %eax, %esi
    call term_cluster_width
    movl %eax, %ebp
    cmpl term_cols(%rip), %ebp
    jbe .Lextend_rewrite
    movl term_cols(%rip), %ebp
    jmp .Lextend_rewrite
.Lextend_overflow:
    movl %r15d, %ebp
    movl $0xfffd, (%rsp)
    movl $0, 80(%rsp)
.Lextend_rewrite:
    movl term_color_source(%rip), %eax
    movl %eax, 104(%rsp)
    movq %rbx, %rdi
    call term_cell_color_sources
    movl %eax, %edi
    call term_set_color_source
    movl term_graphics_fg(%rip), %eax
    movl %eax, 96(%rsp)
    movl term_underline_raw(%rip), %eax
    movl %eax, 100(%rsp)
    movl 12(%rsp), %eax
    movl %eax, term_graphics_fg(%rip)
    movl 92(%rsp), %eax
    andl $0xffffff, %eax
    movl %eax, term_underline_raw(%rip)
    movq term_fg(%rip), %rax
    movq %rax, 40(%rsp)
    movl term_attr(%rip), %eax
    movl %eax, 48(%rsp)
    movl term_active_link(%rip), %eax
    movl %eax, 52(%rsp)
    movl term_underline_color(%rip), %eax
    movl %eax, 56(%rsp)
    movq 12(%rsp), %rax
    movq %rax, term_fg(%rip)
    movzwl 20(%rsp), %eax
    andl $511, %eax
    movl %eax, term_attr(%rip)
    movl 88(%rsp), %eax
    movl %eax, term_active_link(%rip)
    movl 92(%rsp), %eax
    movl %eax, term_underline_color(%rip)
    movl %r13d, term_cursor_x(%rip)
    movl %r14d, term_cursor_y(%rip)
    movl $0, term_wrap(%rip)
    movl $0, term_grapheme_valid(%rip)
    movl %r13d, %edi
    leal (%r13,%r15), %esi
    call term_erase_range
    movl (%rsp), %edi
    movl %ebp, %esi
    call term_put_sized
    movq %rax, %rbx
    cmpl $0, 80(%rsp)
    je .Lextend_mark_overflow
    movl 88(%rsp), %eax
    orl 92(%rsp), %eax
    jnz .Lextend_intern_text
    # Preserve the compact legacy representation when all text fits in the
    # three scalar slots and there is no separate hyperlink/underline metadata.
    leaq term_cluster_text(%rip), %rdi
    call term_utf8_decode
    movl %eax, (%rbx)
    movl %edx, 84(%rsp)
    addq %rdx, %rdi
    call term_utf8_decode
    movl %eax, 4(%rbx)
    addl %edx, 84(%rsp)
    addq %rdx, %rdi
    movl 84(%rsp), %eax
    cmpl 80(%rsp), %eax
    jae .Lextend_inline_two
    call term_utf8_decode
    movl %eax, 8(%rbx)
    addl %edx, 84(%rsp)
    movl 84(%rsp), %eax
    cmpl 80(%rsp), %eax
    jb .Lextend_intern_text
    jmp .Lextend_restore_style
.Lextend_inline_two:
    movl $0, 8(%rbx)
    jmp .Lextend_restore_style
.Lextend_intern_text:
    leaq term_cluster_text(%rip), %rdi
    movl 80(%rsp), %esi
    movl 88(%rsp), %edx
    movl 92(%rsp), %ecx
    call term_cluster_intern
    testl %eax, %eax
    jz .Lextend_pool_overflow
    movl %eax, 8(%rbx)
    orw $TERM_ATTR_EXTENDED, 20(%rbx)
    movl (%rsp), %eax
    movl %eax, (%rbx)
    leaq term_cluster_text(%rip), %rdi
    call term_utf8_decode
    addq %rdx, %rdi
    call term_utf8_decode
    movl %eax, 4(%rbx)
    jmp .Lextend_restore_style
.Lextend_pool_overflow:
    movl $0xfffd, (%rbx)
    movq $0, 4(%rbx)
    andw $~TERM_ATTR_EXTENDED, 20(%rbx)
.Lextend_mark_overflow:
    movl $1, term_grapheme_overflow(%rip)
.Lextend_restore_style:
    movl 104(%rsp), %edi
    call term_set_color_source
    movl 96(%rsp), %eax
    movl %eax, term_graphics_fg(%rip)
    movl 100(%rsp), %eax
    movl %eax, term_underline_raw(%rip)
    movq 40(%rsp), %rax
    movq %rax, term_fg(%rip)
    movl 48(%rsp), %eax
    movl %eax, term_attr(%rip)
    movl 52(%rsp), %eax
    movl %eax, term_active_link(%rip)
    movl 56(%rsp), %eax
    movl %eax, term_underline_color(%rip)
    cmpl $0, 36(%rsp)
    je .Lextend_yes
    movzbl 22(%rbx), %eax
    cmpl %r15d, %eax
    jne .Lextend_yes
    cmpl term_cursor_y(%rip), %r14d
    jne .Lextend_yes
    movl 24(%rsp), %eax
    movl %eax, term_cursor_x(%rip)
    movl 28(%rsp), %eax
    movl %eax, term_cursor_y(%rip)
    movl 32(%rsp), %eax
    movl %eax, term_wrap(%rip)
.Lextend_yes:
    movl $1, %eax
    jmp .Lextend_return
.Lextend_no:
    movl 60(%rsp), %edx
    xorl %eax, %eax
.Lextend_return:
    addq $120, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
