# Primary-screen storage sidecars. Neither is part of the versioned cell or
# checkpoint ABI. A zero byte denotes an exact default blank physical row;
# stale bytes in that row's backing allocation must never be inspected.
.section .bss
.balign 8
.global term_primary_rows
term_primary_rows: .skip 256
# Conservative certificate: every live primary row has backing bytes. It is
# invalidated by reset/import; individual writes need no per-row accounting.
.global term_primary_dense
term_primary_dense: .skip 4
# Share the already-written control page at ordinary widths. Keep the full
# template capacity and move the old alignment padding to its trailing edge.
.balign 16
.global term_primary_blank
term_primary_blank: .skip 512*24
.balign 4096

.section .text
.global term_row_read, term_primary_row_read, term_primary_blank_refresh
.global term_primary_reset, term_primary_mark_all, term_primary_materialize
.global term_primary_materialize_active, term_row_for_erase
.global term_primary_cells_blank

# Logical active-screen row, read-only. Preserve the old row accessor's
# register footprint: only rax and flags change. Returned blank storage is
# immutable to callers and is valid until a model/theme/geometry change.
term_row_read:
    cmpl term_rows(%rip), %edi
    jae .Lprimary_row_none
    movl %edi, %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lprimary_read_index
    subl term_rows(%rip), %eax
.Lprimary_read_index:
    cmpl $0, term_alt_active(%rip)
    jne .Lprimary_read_active_address
    pushq %rdx
    leaq term_primary_rows(%rip), %rdx
    cmpb $0, (%rdx,%rax)
    popq %rdx
    je .Lprimary_read_blank
.Lprimary_read_active_address:
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_cells(%rip), %rax
    ret

# Physical primary row; independent of active screen and either ring origin.
# Preserve rdx: term_retained_row returns its wrap metadata in edx.
term_primary_row_read:
    cmpl term_rows(%rip), %edi
    jae .Lprimary_row_none
    movl %edi, %eax
    pushq %rdx
    leaq term_primary_rows(%rip), %rdx
    cmpb $0, (%rdx,%rax)
    popq %rdx
    je .Lprimary_read_blank
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_storage(%rip), %rax
    ret
.Lprimary_read_blank:
    leaq term_primary_blank(%rip), %rax
    ret
.Lprimary_row_none:
    xorl %eax, %eax
    ret

# Slow tail of term_row: eax is the physical primary row. First writes copy
# the default blank, never the current SGR erase rendition. Preserve every
# register the original leaf accessor preserved, including caller-saved ones.
.Lprimary_write_physical:
    pushq %rcx
    pushq %rdi
    pushq %rsi
    pushq %rdx
    movl %eax, %edx
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_storage(%rip), %rax
    movq %rax, %rdi
    leaq term_primary_blank(%rip), %rsi
    movl term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    leaq term_primary_rows(%rip), %rdi
    movb $1, (%rdi,%rdx)
    popq %rdx
    popq %rsi
    popq %rdi
    popq %rcx
    ret

term_primary_reset:
    movl $0, term_primary_dense(%rip)
    pushq %rdi
    leaq term_primary_rows(%rip), %rdi
    movl $32, %ecx
    xorl %eax, %eax
    rep stosq
    popq %rdi
    jmp term_primary_blank_refresh

# Worker-only startup optimization, immediately after successful term_init
# and its first theme: no input has reached either screen. The primary is
# wholly implicit; the alternate is the same canonical default blank. Retire
# their whole private allocation, including the shared boundary/tail pages.
# The guards protect against accidental reuse after primary writes. Advice is
# best effort: a materialized blank is also a valid lazy representation.
.global term_defer_initial_alternate
term_defer_initial_alternate:
    cmpq $0, term_storage(%rip)
    je .Linitial_alternate_done
    cmpl $0, term_alt_active(%rip)
    jne .Linitial_alternate_done
    cmpl $0, term_lazy_screen(%rip)
    jne .Linitial_alternate_done
    movl term_rows(%rip), %ecx
    testl %ecx, %ecx
    jz .Linitial_alternate_done
    leaq term_primary_rows(%rip), %rdi
    xorl %eax, %eax
    repe scasb
    jne .Linitial_alternate_done
    movq term_default_fg(%rip), %rax
    movq %rax, term_lazy_colors(%rip)
    movl $2, term_lazy_screen(%rip)
    movq term_storage(%rip), %rdi
    movq term_screen_bytes(%rip), %rsi
    addq %rsi, %rsi
    movl $4, %edx                 # MADV_DONTNEED
    movl $28, %eax
    syscall
.Linitial_alternate_done:
    xorl %eax, %eax
    ret

# Current defaults have already been installed. Only actual columns are
# initialized, so an 80-column template occupies one anonymous page.
# Preserve rdi/rsi/rdx for cold model operations which still hold arguments.
term_primary_blank_refresh:
    leaq term_primary_blank(%rip), %rax
    movq term_default_fg(%rip), %r8
    movl term_cols(%rip), %ecx
    testl %ecx, %ecx
    jz .Lprimary_blank_done
.Lprimary_blank_fill:
    movq $32, (%rax)
    movl $0, 8(%rax)
    movq %r8, 12(%rax)
    movl $0x13010000, 20(%rax)
    addq $24, %rax
    decl %ecx
    jnz .Lprimary_blank_fill
.Lprimary_blank_done:
    ret

term_primary_mark_all:
    movl $1, term_primary_dense(%rip)
    pushq %rdi
    leaq term_primary_rows(%rip), %rdi
    movl $32, %ecx
    movabsq $0x0101010101010101, %rax
    rep stosq
    popq %rdi
    ret

# Conservative fallback for existing raw range copies and reflow. This changes
# storage only, so it deliberately does not advance term_model_generation.
term_primary_materialize_active:
    cmpl $0, term_alt_active(%rip)
    jne .Lprimary_materialize_return
term_primary_materialize:
    cmpl $0, term_primary_dense(%rip)
    jne .Lprimary_materialize_return
    pushq %rdi
    pushq %rsi
    pushq %rdx
    pushq %rcx
    pushq %r8
    pushq %r9
    movq term_storage(%rip), %r8
    movl term_cols(%rip), %r9d
    leaq (%r9,%r9,2), %r9
    xorl %edx, %edx
.Lprimary_materialize_row:
    cmpl term_rows(%rip), %edx
    jae .Lprimary_materialize_done
    leaq term_primary_rows(%rip), %rdi
    cmpb $0, (%rdi,%rdx)
    jne .Lprimary_materialize_next
    movq %r8, %rdi
    leaq term_primary_blank(%rip), %rsi
    movq %r9, %rcx
    rep movsq
    leaq term_primary_rows(%rip), %rdi
    movb $1, (%rdi,%rdx)
.Lprimary_materialize_next:
    leaq (%r8,%r9,8), %r8
    incl %edx
    jmp .Lprimary_materialize_row
.Lprimary_materialize_done:
    movl $1, term_primary_dense(%rip)
    cmpl $1, term_lazy_screen(%rip)
    jne .Lprimary_materialize_restore
    movl $0, term_lazy_screen(%rip)
.Lprimary_materialize_restore:
    popq %r9
    popq %r8
    popq %rcx
    popq %rdx
    popq %rsi
    popq %rdi
.Lprimary_materialize_return:
    ret

# Logical row for a clear operation: zero means the implicit row is already
# precisely the requested erase color/provenance. Dirty/wrap metadata remains
# the caller's responsibility. Other rows retain the writable term_row ABI.
term_row_for_erase:
    pushq %rdi
    call term_row_read
    popq %rdi
    leaq term_primary_blank(%rip), %rdx
    cmpq %rdx, %rax
    jne term_row
    movq term_fg(%rip), %rax
    cmpq term_default_fg(%rip), %rax
    jne term_row
    cmpl $0x13000000, term_color_word(%rip)
    jne term_row
    xorl %eax, %eax
    ret

# rdi=cells, esi=columns, rdx=the incoming model's default RGB pair.
# Exact 24B equality includes provenance; literal or palette RGB that happens
# to equal the default is not a default blank. This reads no live model state.
term_primary_cells_blank:
    movq %rdi, %r8
    movl %esi, %ecx
    testl %ecx, %ecx
    jz .Lprimary_cells_blank_yes
.Lprimary_cells_blank_test:
    cmpq $32, (%r8)
    jne .Lprimary_cells_blank_no
    cmpl $0, 8(%r8)
    jne .Lprimary_cells_blank_no
    cmpq %rdx, 12(%r8)
    jne .Lprimary_cells_blank_no
    cmpl $0x13010000, 20(%r8)
    jne .Lprimary_cells_blank_no
    addq $24, %r8
    decl %ecx
    jnz .Lprimary_cells_blank_test
.Lprimary_cells_blank_yes:
    movl $1, %eax
    ret
.Lprimary_cells_blank_no:
    xorl %eax, %eax
    ret
