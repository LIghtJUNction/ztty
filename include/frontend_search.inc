# Streaming KMP over full grapheme UTF-8 and soft-wrapped terminal rows. Working
# storage is bounded by one query, independent of history size and line length.
.section .text
.globl frontend_search_set,frontend_search_prepare,frontend_search_cell

# Normalize UTF-8 by Unicode character lowercase, retaining exact mode. The
# maximum expansion of this pinned table fits 3x the input byte count.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lu_normalize: # ptr,len,out,capacity -> length or negative
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    mov %rdx,%r14
    lea (%rdx,%rcx),%r15
    mov %rdx,8(%rsp)
1:  cmp %r13,%r12
    jae 7f
    mov %r12,%rdi
    mov %r13,%rsi
    call frontend_decode
    test %eax,%eax
    js 8f
    mov %rdi,%r12
    mov %eax,(%rsp)
    movl $0,4(%rsp)
    mov %rsp,%rbx
    cmpl $0,frontend_search_case(%rip)
    jne 4f
    xor %r8d,%r8d
    mov $US_LOWER_COUNT,%r9d
    lea .Lus_lower(%rip),%r10
2:  cmp %r9d,%r8d
    jae 4f
    lea (%r8,%r9),%ecx
    shr $1,%ecx
    mov %ecx,%edx
    shl $4,%edx
    cmp (%r10,%rdx),%eax
    jb 21f
    ja 22f
    lea 4(%r10,%rdx),%rbx
    jmp 4f
21: mov %ecx,%r9d
    jmp 2b
22: lea 1(%rcx),%r8d
    jmp 2b
4:  xor %ecx,%ecx
    mov %ecx,.Lus_lower_i(%rip)
5:  mov .Lus_lower_i(%rip),%ecx
    cmp $3,%ecx
    jae 1b
    mov (%rbx,%rcx,4),%eax
    test %eax,%eax
    jz 1b
    lea 4(%r14),%rdx
    cmp %r15,%rdx
    ja 81f
    mov %r14,%rdi
    call frontend_utf8
    add %rax,%r14
    incl .Lus_lower_i(%rip)
    jmp 5b
7:  mov %r14,%rax
    sub 8(%rsp),%rax
    jmp 9f
8:  mov $-22,%rax
    jmp 9f
81: mov $-28,%rax
9:  add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_search_set: # ptr,len,case0fold/1exact; testable UI action API
    push %rbx
    cmp $U_QUERY,%rsi
    ja 8f
    cmp $1,%edx
    ja 8f
    mov %edx,frontend_search_case(%rip)
    mov %rsi,%rcx
    mov %rdi,%rsi
    lea .Lu_query(%rip),%rdi
    mov %ecx,.Lu_query_len(%rip)
    rep movsb
    movb $0,(%rdi)
    movl $1,frontend_ui_mode(%rip)
    movq $-1,.Lu_search_target(%rip)
    call .Lu_search
    test %rax,%rax
    js 9f
    mov frontend_search_count(%rip),%rax
    jmp 9f
8:  mov $-22,%rax
9:  pop %rbx
    ret

.Lus_prefix_build:
    lea .Lu_query(%rip),%rdi
    mov .Lu_query_len(%rip),%esi
    lea .Lus_query(%rip),%rdx
    mov $4096,%ecx
    sub $8,%rsp
    call .Lu_normalize
    add $8,%rsp
    test %rax,%rax
    js 9f
    mov %eax,.Lus_query_len(%rip)
    test %eax,%eax
    jz 9f
    lea .Lus_prefix(%rip),%rdi
    movl $0,(%rdi)
    mov $1,%ecx
    xor %edx,%edx
    lea .Lus_query(%rip),%rsi
1:  cmp .Lus_query_len(%rip),%ecx
    jae 8f
    movzbl (%rsi,%rcx),%eax
2:  cmp (%rsi,%rdx),%al
    je 3f
    test %edx,%edx
    jz 4f
    mov -4(%rdi,%rdx,4),%edx
    jmp 2b
3:  inc %edx
4:  mov %edx,(%rdi,%rcx,4)
    inc %ecx
    jmp 1b
8:  xor %eax,%eax
9:  ret

# Chronological retained row -> rax cells, edx used soft-wrap columns or0.
.Lu_history_row:
    push %rbx
    cmp term_hist_count(%rip),%edi
    jae 2f
    mov %edi,%eax
    add term_hist_start(%rip),%eax
    cmp term_hist_capacity(%rip),%eax
    jb 1f
    sub term_hist_capacity(%rip),%eax
1:  mov term_hist_wraps(%rip),%rdx
    movzwl (%rdx,%rax,2),%edx
    imul term_cols(%rip),%eax
    imul $24,%rax,%rax
    add term_hist(%rip),%rax
    pop %rbx
    ret
2:  sub term_hist_count(%rip),%edi
    mov %edi,%ebx
    call term_row_read
    mov %ebx,%edi
    mov %rax,%rbx
    call term_row_wrap_columns
    mov %eax,%edx
    mov %rbx,%rax
    pop %rbx
    ret

.Lu_search:
    push %rbx
    movq $0,frontend_search_count(%rip)
    movq $0,frontend_search_ordinal(%rip)
    movl $0,.Lus_hit_valid(%rip)
    call .Lus_prefix_build
    test %rax,%rax
    js 8f
    cmpl $0,.Lus_query_len(%rip)
    je 9f
    mov frontend_search_source_hook(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
    test %rax,%rax
    js 8f
1:  movl $0,.Lus_visible(%rip)
    mov term_primary_line(%rip),%rax
    mov term_hist_count(%rip),%edx
    sub %rdx,%rax
    mov %rax,.Lus_base(%rip)
    mov term_hist_count(%rip),%eax
    add term_rows(%rip),%eax
    mov %eax,.Lus_rows(%rip)
    call .Lus_scan
    cmpl $0,.Lus_hit_valid(%rip)
    je 9f
    mov .Lus_hit_start(%rip),%rdi
    mov frontend_search_scroll_hook(%rip),%rax
    test %rax,%rax
    jz 2f
    call *%rax
    jmp 9f
2:  mov term_primary_line(%rip),%rax
    sub %rdi,%rax
    jns 3f
    xor %eax,%eax
3:  mov term_hist_count(%rip),%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
    sub term_view_offset(%rip),%eax
    mov %eax,%edi
    call term_scroll_view
9:  xor %eax,%eax
    pop %rbx
    ret
8:  mov %rax,%rbx
    movl $0,.Lus_query_len(%rip)
    lea .Lus_search_failed(%rip),%rdi
    call frontend_ui_status
    mov %rbx,%rax
    pop %rbx
    ret

.Lus_scan:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    movl $0,.Lus_matched(%rip)
    movl $0,.Lus_ring(%rip)
    xor %r12d,%r12d
1:  cmp .Lus_rows(%rip),%r12d
    jae 9f
    mov %r12d,%edi
    cmpl $0,.Lus_visible(%rip)
    jne 11f
    call .Lu_history_row
    jmp 12f
11: call term_view_row
    mov %rax,%rbx
    mov %r12d,%edi
    call term_view_wrap_columns
    mov %eax,%edx
    mov %rbx,%rax
12: mov %rax,%rbx
    mov %edx,.Lus_wrap(%rip)
    mov term_cols(%rip),%r14d
    test %edx,%edx
    jz 13f
    cmp %edx,%r14d
    cmova %edx,%r14d
13: mov .Lus_base(%rip),%rax
    add %r12,%rax
    mov %rax,.Lus_line(%rip)
    xor %r13d,%r13d
2:  cmp %r14d,%r13d
    jae 5f
    cmpb $0,22(%rbx)
    je 4f
    mov %r13d,.Lus_column(%rip)
    movzbl 22(%rbx),%eax
    add %r13d,%eax
    dec %eax
    mov %eax,.Lus_end_column(%rip)
    mov %rbx,%rdi
    lea .Lus_cell(%rip),%rsi
    mov $256,%edx
    call term_cell_utf8
    test %rax,%rax
    jle 4f
    lea .Lus_cell(%rip),%rdi
    mov %rax,%rsi
    lea .Lus_normal(%rip),%rdx
    mov $784,%ecx
    call .Lu_normalize
    test %rax,%rax
    jle 4f
    mov %eax,.Lus_normal_len(%rip)
    xor %r15d,%r15d
3:  cmp .Lus_normal_len(%rip),%r15d
    jae 4f
    lea .Lus_normal(%rip),%rax
    movzbl (%rax,%r15),%edi
    call .Lus_byte
    inc %r15d
    jmp 3b
4:  add $24,%rbx
    inc %r13d
    jmp 2b
5:  cmpl $0,.Lus_wrap(%rip)
    jne 6f
    movl $0,.Lus_matched(%rip)
6:  inc %r12d
    jmp 1b
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lus_byte:
    mov .Lus_ring(%rip),%eax
    shl $4,%eax
    lea .Lus_positions(%rip),%rsi
    add %rax,%rsi
    mov .Lus_line(%rip),%rax
    mov %rax,(%rsi)
    mov .Lus_column(%rip),%eax
    mov %eax,8(%rsi)
    mov .Lus_end_column(%rip),%eax
    mov %eax,12(%rsi)
    mov .Lus_ring(%rip),%eax
    inc %eax
    cmp .Lus_query_len(%rip),%eax
    jb 1f
    xor %eax,%eax
1:  mov %eax,.Lus_ring(%rip)
    mov .Lus_matched(%rip),%ecx
    lea .Lus_query(%rip),%rdx
    lea .Lus_prefix(%rip),%r8
2:  cmp (%rdx,%rcx),%dil
    je 3f
    test %ecx,%ecx
    jz 5f
    mov -4(%r8,%rcx,4),%ecx
    jmp 2b
3:  inc %ecx
    cmp .Lus_query_len(%rip),%ecx
    jne 5f
    mov -4(%r8,%rcx,4),%ecx
    mov %ecx,.Lus_matched(%rip)
    mov .Lus_ring(%rip),%eax
    shl $4,%eax
    lea .Lus_positions(%rip),%rdi
    add %rax,%rdi
    cmpl $0,.Lus_visible(%rip)
    jne .Lus_highlight
    mov frontend_search_count(%rip),%rax
    incq frontend_search_count(%rip)
    cmpq $-1,.Lu_search_target(%rip)
    je 4f
    cmp .Lu_search_target(%rip),%rax
    jne 9f
4:  mov %rax,frontend_search_ordinal(%rip)
    mov (%rdi),%rax
    mov %rax,.Lus_hit_start(%rip)
    mov 8(%rdi),%eax
    mov %eax,.Lus_hit_x(%rip)
    mov .Lus_line(%rip),%rax
    mov %rax,.Lus_hit_end(%rip)
    mov .Lus_end_column(%rip),%eax
    mov %eax,.Lus_hit_end_x(%rip)
    movl $1,.Lus_hit_valid(%rip)
    ret
5:  mov %ecx,.Lus_matched(%rip)
9:  ret

# Walk matched bytes backwards from the next ring slot. Only recorded cells
# belong to a match, excluding row padding before a wrapped wide grapheme.
# A previously painted slot ends the new suffix of an overlapping match.
# .Lus_byte replaces its column on reuse, so each byte is painted at most once.
.Lus_highlight:
    lea .Lus_highlights(%rip),%rsi
    lea .Lus_positions(%rip),%r8
    mov .Lus_query_len(%rip),%ecx
    mov %ecx,%r9d
    shl $4,%r9d
    add %r8,%r9
.Lus_previous_byte:
    cmp %r8,%rdi
    jne 1f
    mov %r9,%rdi
1:  sub $16,%rdi
    cmpl $-1,8(%rdi)
    je 9f
    mov (%rdi),%rax
    sub .Lus_base(%rip),%rax
    imul term_cols(%rip),%eax
    mov %eax,%edx
    add 8(%rdi),%eax
    add 12(%rdi),%edx
    movl $-1,8(%rdi)
2:  cmp %edx,%eax
    ja 3f
    cmp .Lus_highlight_cells(%rip),%eax
    jae 9f
    bts %eax,(%rsi)
    inc %eax
    jmp 2b
3:  dec %ecx
    jnz .Lus_previous_byte
9:  ret

.popsection # remaining optional function placement
frontend_search_prepare:
    push %rbx
    # Inactive search has no valid bitmap. Leave its unused capacity untouched.
    movl $0,.Lus_highlight_cells(%rip)
    cmpl $0,frontend_paint_active(%rip)
    je 9f
    cmpl $1,frontend_ui_mode(%rip)
    jne 9f
    cmpl $0,.Lus_query_len(%rip)
    je 9f
    # Only visible cells can be marked or queried. Clear that rounded prefix;
    # a later larger viewport clears its newly reachable bits before scanning.
    mov term_rows(%rip),%eax
    mov term_cols(%rip),%ecx
    imul %rcx,%rax
    mov $131072,%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
    mov %eax,.Lus_highlight_cells(%rip)
    lea 63(%rax),%ecx
    shr $6,%ecx
    lea .Lus_highlights(%rip),%rdi
    xor %eax,%eax
    rep stosq
    movl $1,.Lus_visible(%rip)
    mov term_primary_line(%rip),%rax
    mov term_view_offset(%rip),%edx
    sub %rdx,%rax
    mov term_frame_view_offset(%rip),%edx
    sub %rdx,%rax
    mov %rax,.Lus_base(%rip)
    mov term_rows(%rip),%eax
    mov %eax,.Lus_rows(%rip)
    call .Lus_scan
9:  pop %rbx
    ret
frontend_search_cell: # visible linear cell index -> bool
    xor %eax,%eax
    cmp .Lus_highlight_cells(%rip),%edi
    jae 1f
    lea .Lus_highlights(%rip),%rsi
    bt %edi,(%rsi)
    setc %al
1:  ret

.section .bss
.balign 16
.Lus_query: .skip 4096
.Lus_prefix: .skip 4096*4
.Lus_positions: .skip 4096*16
.Lus_highlights: .skip 16384
.Lus_cell: .skip 256
.Lus_normal: .skip 784
.Lus_normal_len: .skip 4
.Lus_query_len: .skip 4
.Lus_matched: .skip 4
.Lus_ring: .skip 4
.Lus_lower_i: .skip 4
.Lus_rows: .skip 4
.Lus_visible: .skip 4
.pushsection .bss.hot,"aw",@nobits
.balign 4
.Lhot_search_count_begin:
.Lus_highlight_cells: .skip 4
.Lhot_search_count_end:
.popsection
.skip .Lhot_search_count_end-.Lhot_search_count_begin
.Lus_wrap: .skip 4
.Lus_column: .skip 4
.Lus_end_column: .skip 4
.Lus_hit_valid: .skip 4
.Lus_hit_x: .skip 4
.Lus_hit_end_x: .skip 4
.balign 8
.Lus_base: .skip 8
.Lus_line: .skip 8
.Lus_hit_start: .skip 8
.Lus_hit_end: .skip 8
.section .rodata
.Lus_search_failed: .asciz "Could not read terminal history"
.include "search_lowercase.inc"
