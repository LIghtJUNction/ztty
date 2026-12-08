# Keep no-link painting in the shared hot text. Only confirmed candidates,
# explicit-link metadata and user clicks enter optional code.
# Native URL affordance. Scan the visible model once per paint, outside the
# glyph/shaping loop; only a confirmed http(s) prefix touches the URI buffer.
# Detection and Ctrl+click share this scanner. OSC8 remains authoritative.
.pushsection .ztty.optional_text.links,"ax",@progbits
.globl frontend_link_at
frontend_link_at: # edi=column, esi=view row -> explicit/automatic URI or NULL
    cmp term_cols(%rip),%edi
    jae .Lrl_none
    cmp term_rows(%rip),%esi
    jae .Lrl_none
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    mov %esi,%edi
    call term_view_row
    test %rax,%rax
    jz .Lrl_at_none
    imul $24,%rbx,%rdx
    lea (%rax,%rdx),%rdi
    cmpb $0,22(%rdi)
    jne .Lrl_at_explicit
    test %ebx,%ebx
    jz .Lrl_at_none
    sub $24,%rdi
.Lrl_at_explicit:
    call term_cell_link
    test %rax,%rax
    jnz .Lrl_at_done
    mov %r12d,%edi
    call term_view_wrap_columns
    test %eax,%eax
    jz .Lrl_at_scan
    cmp %eax,%ebx
    jae .Lrl_at_none
.Lrl_at_scan:
    imul term_cols(%rip),%r12d
    lea (%r12,%rbx),%esi
    lea .Lrl_hit(%rip),%rdi
    call .Lrl_scan
    jmp .Lrl_at_done
.Lrl_at_none:
    xor %eax,%eax
.Lrl_at_done:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.popsection
.Lrl_none:
    xor %eax,%eax
    ret
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_hit: # start,end,URI,target -> URI iff target is in the accepted range
    cmp %edi,%ecx
    jb .Lrl_none
    cmp %esi,%ecx
    jae .Lrl_none
    mov %rdx,%rax
    ret

.popsection

# rdi=callback(start,end,URI,context), rsi=context; nonzero callback stops.
# ASCII HTTP(S) only: other schemes and non-ASCII candidates require OSC8.
# Quotes/angle brackets/whitespace terminate; balanced brackets remain part of
# the URI. Strip prose punctuation, but keep query/fragment ? ! : ; values.
# A trailing period/comma is ambiguous in bare prose; OSC8 names it exactly.
# A candidate exceeding 8192 bytes is rejected whole, never silently clipped.
.Lrl_scan:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    sub $72,%rsp
    mov %rdi,0(%rsp)
    mov %rsi,8(%rsp)
    xor %r12d,%r12d # row
    xor %r15d,%r15d # 0=idle,1..7=prefix,8=body,-1=rejected token
    mov $1,%ebp # beginning of a token
    xor %ebx,%ebx # URI bytes, after confirmed prefix only
.Lrl_row:
    cmp term_rows(%rip),%r12d
    jae .Lrl_scan_none
    mov %r12d,%edi
    call term_view_row
    mov %rax,%r13
    test %rax,%rax
    jz .Lrl_scan_none
    mov %r12d,%edi
    call term_view_wrap_columns
    mov %eax,32(%rsp)
    mov term_cols(%rip),%edx
    test %eax,%eax
    jz .Lrl_row_limit
    cmp %eax,%edx
    cmova %eax,%edx
.Lrl_row_limit:
    mov %edx,28(%rsp)
    xor %r14d,%r14d
.Lrl_cell:
    cmp 28(%rsp),%r14d
    jae .Lrl_row_end
    mov %r12d,%edx
    imul term_cols(%rip),%edx
    add %r14d,%edx
    mov %edx,20(%rsp)
    mov (%r13),%eax
    cmpb $1,22(%r13)
    jne .Lrl_non_ascii
    cmp $127,%eax
    ja .Lrl_non_ascii
    # A combining/extended cluster is not an ASCII byte. For extended cells,
    # metadata can coexist with a one-byte base, so use the public accessor.
    testw $32768,20(%r13)
    jnz .Lrl_extended
    cmpq $0,4(%r13)
    jne .Lrl_non_ascii
    jmp .Lrl_character
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_extended:
    mov %r13,%rdi
    lea 56(%rsp),%rsi
    mov $8,%edx
    call term_cell_utf8
    cmp $1,%eax
    jne .Lrl_non_ascii
    movzbl 56(%rsp),%eax
    jmp .Lrl_character
.popsection
.Lrl_non_ascii:
    mov $128,%eax
.Lrl_character:
    cmp $32,%eax
    jbe .Lrl_delimiter
    cmp $127,%eax
    je .Lrl_delimiter
    cmp $34,%eax # double quote
    je .Lrl_delimiter
    cmp $39,%eax # single quote
    je .Lrl_delimiter
    cmp $60,%eax
    je .Lrl_delimiter
    cmp $62,%eax
    je .Lrl_delimiter
    cmp $96,%eax
    je .Lrl_delimiter
    cmp $128,%eax
    je .Lrl_reject_unicode
    cmp $8,%r15d
    je .Lrl_body
    test %r15d,%r15d
    js .Lrl_next
    jz .Lrl_idle
    cmp $4,%r15d
    je .Lrl_prefix_scheme
    cmp $5,%r15d
    je .Lrl_prefix_colon
    cmp $6,%r15d
    jae .Lrl_prefix_slash
    lea .Lrl_https(%rip),%rdx
    cmpb (%rdx,%r15),%al
    jne .Lrl_prefix_fail
    inc %r15d
    jmp .Lrl_next
.Lrl_prefix_scheme:
    cmp $115,%eax
    jne .Lrl_prefix_colon
    movl $8,24(%rsp)
    inc %r15d
    jmp .Lrl_next
.Lrl_prefix_colon:
    cmp $58,%eax
    jne .Lrl_prefix_fail
    mov $6,%r15d
    jmp .Lrl_next
.Lrl_prefix_slash:
    cmp $47,%eax
    jne .Lrl_prefix_fail
    inc %r15d
    cmp $8,%r15d
    jne .Lrl_next
    jmp .Lrl_prefix_confirmed
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_prefix_confirmed:
    lea .Lrl_uri(%rip),%rdi
    lea .Lrl_https(%rip),%rsi
    mov 24(%rsp),%ebx
    cmp $8,%ebx
    je .Lrl_prefix_copy
    lea .Lrl_http(%rip),%rsi
.Lrl_prefix_copy:
    mov %ebx,%ecx
    rep movsb
    movl $0,36(%rsp)
    movl $0,40(%rsp)
    movl $0,44(%rsp)
    movl $0,48(%rsp) # retained body end, excludes trailing punctuation
    xor %ebp,%ebp # no query/fragment yet
    jmp .Lrl_next
.popsection
.Lrl_prefix_fail:
    xor %r15d,%r15d
    xor %ebp,%ebp
.Lrl_idle:
    cmp $104,%eax
    jne .Lrl_boundary
    test %ebp,%ebp
    jz .Lrl_next
    mov $1,%r15d
    mov 20(%rsp),%edx
    mov %edx,16(%rsp)
    movl $7,24(%rsp)
    xor %ebp,%ebp
    jmp .Lrl_next
.Lrl_boundary:
    xor %ebp,%ebp
    mov %eax,%edx
    or $32,%edx
    sub $97,%edx
    cmp $25,%edx
    jbe .Lrl_next
    lea -48(%rax),%edx
    cmp $9,%edx
    jbe .Lrl_next
    cmp $95,%eax
    je .Lrl_next
    cmp $43,%eax
    je .Lrl_next
    cmp $45,%eax
    je .Lrl_next
    cmp $46,%eax
    je .Lrl_next
    cmp $47,%eax
    je .Lrl_next
    mov $1,%ebp
    jmp .Lrl_next
.Lrl_reject_unicode:
    test %r15d,%r15d
    jz .Lrl_unicode_boundary
    mov $-1,%r15d
    jmp .Lrl_next
.Lrl_unicode_boundary:
    mov $1,%ebp
    jmp .Lrl_next
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_body:
    cmp $92,%eax # A literal backslash is not an accepted URI character.
    je .Lrl_reject
    cmp 24(%rsp),%ebx
    jne .Lrl_brackets
    # Require a nonempty authority; '[' permits a bracketed IPv6 host.
    mov %eax,%edx
    or $32,%edx
    sub $97,%edx
    cmp $25,%edx
    jbe .Lrl_brackets
    lea -48(%rax),%edx
    cmp $9,%edx
    jbe .Lrl_brackets
    cmp $91,%eax
    jne .Lrl_reject
.Lrl_brackets:
    cmp $40,%eax
    je .Lrl_open_paren
    cmp $91,%eax
    je .Lrl_open_square
    cmp $123,%eax
    je .Lrl_open_brace
    cmp $41,%eax
    je .Lrl_close_paren
    cmp $93,%eax
    je .Lrl_close_square
    cmp $125,%eax
    je .Lrl_close_brace
    jmp .Lrl_append
.Lrl_open_paren:
    incl 36(%rsp)
    jmp .Lrl_append
.Lrl_open_square:
    incl 40(%rsp)
    jmp .Lrl_append
.Lrl_open_brace:
    incl 44(%rsp)
    jmp .Lrl_append
.Lrl_close_paren:
    cmpl $0,36(%rsp)
    je .Lrl_delimiter
    decl 36(%rsp)
    jmp .Lrl_append
.Lrl_close_square:
    cmpl $0,40(%rsp)
    je .Lrl_delimiter
    decl 40(%rsp)
    jmp .Lrl_append
.Lrl_close_brace:
    cmpl $0,44(%rsp)
    je .Lrl_delimiter
    decl 44(%rsp)
.Lrl_append:
    cmp $8192,%ebx
    jae .Lrl_reject
    lea .Lrl_uri(%rip),%rdx
    mov %al,(%rdx,%rbx)
    inc %ebx
    cmp $46,%eax
    je .Lrl_next
    cmp $44,%eax
    je .Lrl_next
    cmp $63,%eax
    je .Lrl_query
    cmp $35,%eax
    je .Lrl_query
    test %ebp,%ebp
    jnz .Lrl_keep
    cmp $58,%eax
    je .Lrl_next
    cmp $59,%eax
    je .Lrl_next
    cmp $33,%eax
    je .Lrl_next
.Lrl_keep:
    mov %ebx,48(%rsp)
    mov 20(%rsp),%eax
    inc %eax
    mov %eax,52(%rsp)
    jmp .Lrl_next
.Lrl_query:
    mov $1,%ebp
    jmp .Lrl_keep
.Lrl_reject:
    mov $-1,%r15d
    jmp .Lrl_next
.popsection
.Lrl_delimiter:
    call .Lrl_finish
    test %rax,%rax
    jnz .Lrl_scan_done
    xor %r15d,%r15d
    mov $1,%ebp
.Lrl_next:
    add $24,%r13
    inc %r14d
    jmp .Lrl_cell
.Lrl_row_end:
    cmpl $0,32(%rsp)
    jne .Lrl_soft_wrap
    call .Lrl_finish
    test %rax,%rax
    jnz .Lrl_scan_done
    xor %r15d,%r15d
    mov $1,%ebp
.Lrl_soft_wrap:
    inc %r12d
    jmp .Lrl_row
.Lrl_scan_none:
    xor %eax,%eax
.Lrl_scan_done:
    add $72,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# Called only by the scanner; its stack fields are eight bytes higher here.
.Lrl_finish:
    cmp $8,%r15d
    jne .Lrl_none
    jmp .Lrl_finish_candidate
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_finish_candidate:
    mov 56(%rsp),%eax
    cmp 32(%rsp),%eax
    jbe .Lrl_none
    lea .Lrl_uri(%rip),%rdx
    movb $0,(%rdx,%rax)
    mov 24(%rsp),%edi
    mov 60(%rsp),%esi
    mov 16(%rsp),%rcx
    sub $8,%rsp
    call *16(%rsp)
    add $8,%rsp
    ret

.popsection

# The previous/current owner rows are always uploaded. This also erases an
# underline on unchanged continuation rows when another row loses its prefix.
# Multi-pane/inexact contexts already take frontend_rows' full repaint path.
.Lrl_paint:
    push %rbx
    xor %ecx,%ecx
    lea .Lrl_rows(%rip),%rdi
.Lrl_old_rows:
    mov (%rdi,%rcx),%rax
    test %rax,%rax
    jz .Lrl_next_row_word
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrl_clear_row_word
    mov .Lrows_scratch(%rip),%rdx
    or %rax,FR_RENDER_MASK(%rdx,%rcx)
.Lrl_clear_row_word:
    movq $0,(%rdi,%rcx)
.Lrl_next_row_word:
    add $8,%ecx
    cmp $32,%ecx
    jb .Lrl_old_rows
    lea .Lrl_draw(%rip),%rdi
    xor %esi,%esi
    call .Lrl_scan
    pop %rbx
    ret
.pushsection .ztty.optional_text.links,"ax",@progbits
.Lrl_draw: # start,end,URI,unused
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %esi,%ebx
    mov %edi,%r12d
.Lrl_draw_row:
    mov %r12d,%eax
    xor %edx,%edx
    divl term_cols(%rip)
    mov %eax,%r13d
    mov %edx,%r14d
    mov %eax,%edi
    call term_view_row
    imul $24,%r14,%rdx
    lea (%rax,%rdx),%r15
    mov %r13d,%edi
    call term_view_wrap_columns
    mov term_cols(%rip),%edx
    test %eax,%eax
    jz .Lrl_draw_limit
    cmp %eax,%edx
    cmova %eax,%edx
.Lrl_draw_limit:
    mov %edx,0(%rsp)
    lea .Lrl_rows(%rip),%rax
    bts %r13,(%rax)
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrl_draw_cell
    mov .Lrows_scratch(%rip),%rax
    bts %r13,FR_RENDER_MASK(%rax)
    mov %r13d,.Lrows_current(%rip)
.Lrl_draw_cell:
    mov %r15,%rdi
    mov %r12d,%esi
    call .Lr_colors
    test $(64|8),%ecx
    jnz .Lrl_draw_next
    mov %eax,8(%rsp)
    mov %r15,%rdi
    call term_cell_link_id
    test %eax,%eax
    jnz .Lrl_draw_next
    # Preserve explicit decoration ownership, including SGR58/underline style
    # metadata. Automatic lines use the final selected/searched cell color.
    mov 8(%rsp),%r8d
    mov .Lr_surface(%rip),%rax
    mov %r14d,%edi
    imul R_CELL_W(%rax),%edi
    add R_PAD_X(%rax),%edi
    mov %r13d,%esi
    imul R_CELL_H(%rax),%esi
    add R_PAD_Y(%rax),%esi
    add frontend_ascent(%rip),%esi
    inc %esi
    mov R_CELL_W(%rax),%edx
    mov $1,%ecx
    call .Lr_rect
.Lrl_draw_next:
    inc %r12d
    inc %r14d
    add $24,%r15
    cmp %ebx,%r12d
    jae .Lrl_draw_done
    cmp 0(%rsp),%r14d
    jb .Lrl_draw_cell
    mov term_cols(%rip),%eax
    sub %r14d,%eax
    add %eax,%r12d
    cmp %ebx,%r12d
    jb .Lrl_draw_row
.Lrl_draw_done:
    xor %eax,%eax
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection
.section .rodata
.Lrl_http: .ascii "http://"
.Lrl_https: .ascii "https://"
.section .bss
.balign 4096
.Lrl_uri: .skip 8193
.section .text
