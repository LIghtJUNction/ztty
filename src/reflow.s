# Logical-line metadata and bounded primary-screen reflow.
.include "terminal.inc"
.section .data
.balign 8
.global term_history_limit, term_history_budget, term_hist_wraps
.global term_scroll_history
.global term_reflow_data_start, term_reflow_data_size
term_reflow_data_start:
term_history_limit: .long 100000
term_history_budget: .long 8388608
term_hist_wraps: .quad 0
term_scroll_history: .long 0
.set term_reflow_data_size, .-term_reflow_data_start
.section .bss
.balign 16
.global term_screen_wraps
# A nonzero word is the used column count at an actual soft line break.
# Physical row-ring order; alternate metadata begins at byte512.
term_screen_wraps: .skip 1024

.section .text
.global term_reflow_reset, term_row_wrap_columns, term_view_wrap_columns
.global term_row_wrapped, term_view_row_wrapped, term_set_row_wrap
.global term_soft_wrap, term_wrap_scroll, term_break_before
.global term_history_ensure, term_history_rows, term_notify_write
.weak term_graphics_event

term_reflow_reset:
    leaq term_screen_wraps(%rip), %rdi
    # The table is 16-byte aligned. Four independent reductions inspect its
    # complete 1024 bytes without privately writing an already empty page.
    pxor %xmm0, %xmm0
    pxor %xmm1, %xmm1
    pxor %xmm2, %xmm2
    pxor %xmm3, %xmm3
    movl $16, %ecx
.Lreflow_reset_scan:
    por 0(%rdi), %xmm0
    por 16(%rdi), %xmm1
    por 32(%rdi), %xmm2
    por 48(%rdi), %xmm3
    addq $64, %rdi
    decl %ecx
    jnz .Lreflow_reset_scan
    por %xmm1, %xmm0
    por %xmm3, %xmm2
    por %xmm2, %xmm0
    pxor %xmm1, %xmm1
    pcmpeqb %xmm1, %xmm0
    pmovmskb %xmm0, %eax
    cmpl $65535, %eax
    je .Lreflow_reset_done
    leaq term_screen_wraps(%rip), %rdi
    movl $128, %ecx
    xorl %eax, %eax
    rep stosq
.Lreflow_reset_done:
    xorl %eax, %eax
    ret

term_row_wrap_pointer:
    cmpl term_rows(%rip), %edi
    jae .Lwrap_pointer_none
    movl %edi, %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lwrap_pointer_screen
    subl term_rows(%rip), %eax
.Lwrap_pointer_screen:
    movl term_alt_active(%rip), %edx
    shll $8, %edx
    addl %edx, %eax
    leaq term_screen_wraps(%rip), %rdx
    leaq (%rdx,%rax,2), %rax
    ret
.Lwrap_pointer_none:
    xorl %eax, %eax
    ret

term_row_wrap_columns:
    subq $8, %rsp
    call term_row_wrap_pointer
    testq %rax, %rax
    jz .Lrow_wrap_done
    movzwl (%rax), %eax
.Lrow_wrap_done:
    addq $8, %rsp
    ret
term_row_wrapped:
    subq $8, %rsp
    call term_row_wrap_columns
    testl %eax, %eax
    setne %al
    movzbl %al, %eax
    addq $8, %rsp
    ret
term_view_wrap_columns:
    cmpl term_rows(%rip), %edi
    jae .Lwrap_pointer_none
    cmpl $0, term_alt_active(%rip)
    jne term_row_wrap_columns
    movl %edi, %eax
    subl term_view_offset(%rip), %eax
    jns .Lview_wrap_live
    addl term_hist_count(%rip), %eax
    js .Lwrap_pointer_none
    addl term_hist_start(%rip), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lview_wrap_history
    subl term_hist_capacity(%rip), %eax
.Lview_wrap_history:
    movq term_hist_wraps(%rip), %rdx
    testq %rdx, %rdx
    jz .Lwrap_pointer_none
    movzwl (%rdx,%rax,2), %eax
    ret
.Lview_wrap_live:
    movl %eax, %edi
    jmp term_row_wrap_columns
term_view_row_wrapped:
    subq $8, %rsp
    call term_view_wrap_columns
    testl %eax, %eax
    setne %al
    movzbl %al, %eax
    addq $8, %rsp
    ret

term_set_row_wrap:
    pushq %rbx
    movl %esi, %ebx
    call term_row_wrap_pointer
    testq %rax, %rax
    jz .Lset_wrap_done
    cmpl term_cols(%rip), %ebx
    jbe .Lset_wrap_store
    xorl %ebx, %ebx
.Lset_wrap_store:
    cmpw %bx, (%rax)
    je .Lset_wrap_done
    movw %bx, (%rax)
.Lset_wrap_done:
    popq %rbx
    ret

term_soft_wrap:
    subq $8, %rsp
    movl %edi, %esi
    movl term_cursor_y(%rip), %edi
    call term_set_row_wrap
    call term_lf_advance
    movl $0, term_cursor_x(%rip)
    addq $8, %rsp
    ret

term_break_before:
    testl %edi, %edi
    jz .Lbreak_history
    decl %edi
    xorl %esi, %esi
    jmp term_set_row_wrap
.Lbreak_history:
    cmpl $0, term_alt_active(%rip)
    jne .Lbreak_done
    movl term_hist_count(%rip), %eax
    testl %eax, %eax
    jz .Lbreak_done
    decl %eax
    addl term_hist_start(%rip), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lbreak_history_address
    subl term_hist_capacity(%rip), %eax
.Lbreak_history_address:
    movq term_hist_wraps(%rip), %rdx
    testq %rdx, %rdx
    jz .Lbreak_done
    movw $0, (%rdx,%rax,2)
.Lbreak_done:
    ret

# Keep wrap metadata in exactly the same logical move as the cell row ring.
term_wrap_scroll:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r13d
    movq term_graphics_event@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lwrap_scroll_model
    movl %edi, %ecx
    movl $2, %edi
    movl term_top(%rip), %esi
    movl term_bottom(%rip), %edx
    call *%rax
.Lwrap_scroll_model:
    cmpl $1, %r13d
    jne .Lwrap_scroll_break
    cmpl $0, term_top(%rip)
    jne .Lwrap_scroll_break
    cmpl $0, term_scroll_history(%rip)
    jne .Lwrap_scroll_up_full_test
.Lwrap_scroll_break:
    movl term_top(%rip), %edi
    call term_break_before
    call term_shell_invalidate
.Lwrap_scroll_up_full_test:
    cmpl $1, %r13d
    jne .Lwrap_scroll_down
    cmpl $0, term_top(%rip)
    jne .Lwrap_scroll_up_partial
    movl term_rows(%rip), %eax
    decl %eax
    cmpl term_bottom(%rip), %eax
    jne .Lwrap_scroll_up_partial
    cmpl $0, term_scroll_history(%rip)
    jne .Lwrap_scroll_done
    movl term_bottom(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
    jmp .Lwrap_scroll_done
.Lwrap_scroll_up_partial:
    call term_shell_invalidate
    movl term_top(%rip), %ebx
    # The common physical span is contiguous. Move its two-byte wrap records
    # together instead of recomputing the ring address for every single row.
    movl %ebx, %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lwrap_scroll_up_physical
    subl term_rows(%rip), %eax
.Lwrap_scroll_up_physical:
    movl term_bottom(%rip), %ecx
    subl %ebx, %ecx
    addl %ecx, %eax
    cmpl term_rows(%rip), %eax
    jae .Lwrap_scroll_up_loop
    movl %ebx, %edi
    call term_row_wrap_pointer
    movq %rax, %rdi
    leaq 2(%rax), %rsi
    # This forward move overlaps by one word. Copy complete bounded vectors;
    # a short scalar tail avoids REP setup for the remaining zero to seven rows.
    cmp $8,%ecx
    jb .Lwrap_scroll_up_word_tail
.Lwrap_scroll_up_word_vector:
    movdqu (%rsi),%xmm0
    movdqu %xmm0,(%rdi)
    add $16,%rsi
    add $16,%rdi
    sub $8,%ecx
    cmp $8,%ecx
    jae .Lwrap_scroll_up_word_vector
.Lwrap_scroll_up_word_tail:
    test %ecx,%ecx
    jz .Lwrap_scroll_up_clear
.Lwrap_scroll_up_word_scalar:
    movzwl (%rsi),%eax
    movw %ax,(%rdi)
    add $2,%rsi
    add $2,%rdi
    dec %ecx
    jnz .Lwrap_scroll_up_word_scalar
    jmp .Lwrap_scroll_up_clear
.Lwrap_scroll_up_loop:
    cmpl term_bottom(%rip), %ebx
    jae .Lwrap_scroll_up_clear
    leal 1(%rbx), %edi
    call term_row_wrap_columns
    movl %eax, %esi
    movl %ebx, %edi
    call term_set_row_wrap
    incl %ebx
    jmp .Lwrap_scroll_up_loop
.Lwrap_scroll_up_clear:
    movl term_bottom(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
    cmpl $0, term_scroll_history(%rip)
    jne .Lwrap_scroll_done
    movl term_bottom(%rip), %edi
    cmpl term_top(%rip), %edi
    jbe .Lwrap_scroll_done
    decl %edi
    xorl %esi, %esi
    call term_set_row_wrap
    jmp .Lwrap_scroll_done
.Lwrap_scroll_down:
    movl term_bottom(%rip), %ebx
.Lwrap_scroll_down_loop:
    cmpl term_top(%rip), %ebx
    jbe .Lwrap_scroll_down_clear
    leal -1(%rbx), %edi
    call term_row_wrap_columns
    movl %eax, %esi
    movl %ebx, %edi
    call term_set_row_wrap
    decl %ebx
    jmp .Lwrap_scroll_down_loop
.Lwrap_scroll_down_clear:
    movl term_top(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
    movl term_bottom(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
.Lwrap_scroll_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

# Destructive edits make any intersected command range explicitly unavailable.
.global term_shell_invalidate
term_shell_invalidate:
    cmpl $0, term_shell_count(%rip)
    je .Lshell_invalidate_done
    cmpl $0, term_alt_active(%rip)
    jne .Lshell_invalidate_done
    leaq term_shell_records(%rip), %rdi
    movl $128, %ecx
    movq term_primary_line(%rip), %rdx
.Lshell_invalidate_loop:
    cmpq $0, (%rdi)
    je .Lshell_invalidate_next
    cmpl $0, 68(%rdi)
    je .Lshell_invalidate_mark
    cmpq %rdx, 56(%rdi)
    jb .Lshell_invalidate_next
    jne .Lshell_invalidate_mark
    cmpl $0, 64(%rdi)
    je .Lshell_invalidate_next
.Lshell_invalidate_mark:
    movl $0, 80(%rdi)
.Lshell_invalidate_next:
    addq $96, %rdi
    decl %ecx
    jnz .Lshell_invalidate_loop
.Lshell_invalidate_done:
    ret

# Span x,y,width,height -> graphics erase/write event. Text-only applications
# pay just the weak-symbol test; spans are batched by the ASCII row path.
term_notify_write:
    movq term_graphics_event@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lnotify_write_done
    shll $16, %esi
    orl %edi, %esi
    shll $16, %ecx
    orl %ecx, %edx
    movl $3, %edi
    xorl %ecx, %ecx
    jmp *%rax
.Lnotify_write_done:
    ret

.global term_note_span
term_note_span:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %ebx
    movl %esi, %r12d
    movl %edx, %r13d
    testl %edx, %edx
    jz .Lnote_span_wrap
    testl %ebx, %ebx
    jnz .Lnote_span_wrap
    cmpl term_cols(%rip), %r12d
    jb .Lnote_span_wrap
    movl term_cursor_y(%rip), %edi
    call term_break_before
.Lnote_span_wrap:
    movl term_cursor_y(%rip), %edi
    call term_row_wrap_columns
    testl %eax, %eax
    jz .Lnote_span_notify
    cmpl %eax, %r12d
    jb .Lnote_span_notify
    ja .Lnote_span_clear
    testl %r13d, %r13d
    jz .Lnote_span_notify
.Lnote_span_clear:
    movl term_cursor_y(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
.Lnote_span_notify:
    movl %ebx, %edi
    movl term_cursor_y(%rip), %esi
    movl %r12d, %edx
    subl %ebx, %edx
    movl $1, %ecx
    call term_notify_write
    popq %r13
    popq %r12
    popq %rbx
    ret

term_history_ensure:
    cmpq $0, term_hist(%rip)
    jne .Lhistory_ensure_done
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movl term_cols(%rip), %ebx
    imull $24, %ebx, %ebx
    leal 2(%rbx), %ecx
    movl term_history_budget(%rip), %eax
    xorl %edx, %edx
    divl %ecx
    cmpl term_history_limit(%rip), %eax
    jbe .Lhistory_ensure_capacity
    movl term_history_limit(%rip), %eax
.Lhistory_ensure_capacity:
    movl %eax, %r12d
    testl %eax, %eax
    jz .Lhistory_ensure_none
    imulq %rax, %rcx
    movq %rcx, %rsi
    movq %rcx, (%rsp)
    xorl %edi, %edi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lhistory_ensure_return
    movq %rax, term_hist(%rip)
    imulq %r12, %rbx
    addq %rax, %rbx
    movq %rbx, term_hist_wraps(%rip)
    movq (%rsp), %rax
    movq %rax, term_hist_bytes(%rip)
    movl %r12d, term_hist_capacity(%rip)
.Lhistory_ensure_none:
    xorl %eax, %eax
.Lhistory_ensure_return:
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret
.Lhistory_ensure_done:
    xorl %eax, %eax
    ret

# Resize the history cap without changing screen text. All allocation occurs
# before releasing old storage, and only the newest retained rows are copied.
term_history_rows:
    cmpl $100000, %edi
    ja .Lhistory_limit_invalid
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40, %rsp
    movl %edi, 0(%rsp)
    movl term_cols(%rip), %r12d
    imull $24, %r12d, %r12d
    leal 2(%r12), %ecx
    movl term_history_budget(%rip), %eax
    xorl %edx, %edx
    divl %ecx
    cmpl %edi, %eax
    cmoval %edi, %eax
    movl %eax, %r13d
    movl term_hist_count(%rip), %r14d
    cmpl %eax, %r14d
    cmoval %eax, %r14d
    xorl %r15d, %r15d
    movq $0, 8(%rsp)
    movq $0, 16(%rsp)
    testl %r14d, %r14d
    jz .Lhistory_limit_install
    imulq %rax, %rcx
    movq %rcx, 8(%rsp)
    movq %rcx, %rsi
    xorl %edi, %edi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lhistory_limit_return
    movq %rax, %r15
    movq %r12, %rax
    imulq %r13, %rax
    addq %r15, %rax
    movq %rax, 16(%rsp)
    movl term_hist_count(%rip), %ebp
    subl %r14d, %ebp
    addl term_hist_start(%rip), %ebp
    cmpl term_hist_capacity(%rip), %ebp
    jb .Lhistory_limit_copy_start
    subl term_hist_capacity(%rip), %ebp
.Lhistory_limit_copy_start:
    xorl %ebx, %ebx
.Lhistory_limit_copy:
    movl %ebp, %esi
    imulq %r12, %rsi
    addq term_hist(%rip), %rsi
    movl %ebx, %edi
    imulq %r12, %rdi
    addq %r15, %rdi
    movq %r12, %rcx
    shrl $3, %ecx
    rep movsq
    movq term_hist_wraps(%rip), %rax
    movzwl (%rax,%rbp,2), %eax
    movq 16(%rsp), %rdx
    movw %ax, (%rdx,%rbx,2)
    incl %ebp
    cmpl term_hist_capacity(%rip), %ebp
    jb .Lhistory_limit_copy_next
    xorl %ebp, %ebp
.Lhistory_limit_copy_next:
    incl %ebx
    cmpl %r14d, %ebx
    jb .Lhistory_limit_copy
.Lhistory_limit_install:
    movq term_hist(%rip), %rdi
    testq %rdi, %rdi
    jz .Lhistory_limit_store
    movq term_hist_bytes(%rip), %rsi
    movl $11, %eax
    syscall
.Lhistory_limit_store:
    movl 0(%rsp), %eax
    movl %eax, term_history_limit(%rip)
    movq %r15, term_hist(%rip)
    movq 8(%rsp), %rax
    movq %rax, term_hist_bytes(%rip)
    movq 16(%rsp), %rax
    movq %rax, term_hist_wraps(%rip)
    testq %r15, %r15
    jnz .Lhistory_limit_capacity
    xorl %r13d, %r13d
.Lhistory_limit_capacity:
    movl %r13d, term_hist_capacity(%rip)
    movl %r14d, term_hist_count(%rip)
    movl $0, term_hist_start(%rip)
    cmpl %r14d, term_view_offset(%rip)
    jbe .Lhistory_limit_dirty
    movl %r14d, term_view_offset(%rip)
.Lhistory_limit_dirty:
    incq term_model_generation(%rip)
    call term_mark_all
    xorl %eax, %eax
.Lhistory_limit_return:
    addq $40, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lhistory_limit_invalid:
    movq $-22, %rax
    ret

.section .note.GNU-stack,"",@progbits

.section .bss
.balign 16
rf_width: .skip 4
rf_height: .skip 4
rf_stride: .skip 8
rf_mode: .skip 4
rf_origin: .skip 4
rf_alt_origin: .skip 4
rf_alt_x: .skip 4
rf_alt_y: .skip 4
rf_alt_drop: .skip 4
rf_alt_wrap: .skip 4
rf_primary_x: .skip 4
rf_primary_y: .skip 4
rf_primary_wrap: .skip 4
rf_input_rows: .skip 4
rf_mark_count: .skip 4
rf_mark_index: .skip 4
rf_emit_mode: .skip 4
rf_x: .skip 4
rf_y: .skip 4
rf_total: .skip 4
rf_first_screen: .skip 4
rf_first_retained: .skip 4
rf_history_count: .skip 4
rf_history_capacity: .skip 4
rf_cursor_x: .skip 4
rf_cursor_y: .skip 4
rf_saved_x: .skip 4
rf_saved_y: .skip 4
rf_saved_wrap: .skip 4
rf_view_y: .skip 4
.balign 8
rf_oldest: .skip 8
rf_screen: .skip 8
rf_screen_bytes: .skip 8
rf_history: .skip 8
rf_history_bytes: .skip 8
rf_history_wraps: .skip 8
rf_saved_source: .skip 8
rf_graphics_count: .skip 4
.balign 16
rf_marks: .skip (1540*32)
rf_sort_temp: .skip 32
rf_graphics_temp: .skip 24
rf_row: .skip (512*24)
rf_wraps: .skip 1024
rf_utf8: .skip 256

.section .text
.weak graphics_reflow_count, graphics_reflow_get, graphics_reflow_apply
.global term_reflow_resize

# Bounded sparse mark: oldrow,oldcol,newrow,newcol,valid,flags|kind<<8,target.
# kind0 cursor,1saved,2last cluster,3shell,4viewport,5primary image,6alt image.
rf_add_mark:
    movl rf_mark_count(%rip), %eax
    cmpl $1540, %eax
    jae .Lrf_mark_full
    incl rf_mark_count(%rip)
    shlq $5, %rax
    leaq rf_marks(%rip), %r9
    addq %r9, %rax
    movl %edi, (%rax)
    movl %esi, 4(%rax)
    movq $0, 8(%rax)
    movl $0, 16(%rax)
    shll $8, %ecx
    orl %ecx, %edx
    movl %edx, 20(%rax)
    movq %r8, 24(%rax)
    ret
.Lrf_mark_full:
    xorl %eax, %eax
    ret

rf_sort_marks:
    movl $1, %r8d
    leaq rf_marks(%rip), %r10
    leaq rf_sort_temp(%rip), %r11
.Lrf_sort_outer:
    cmpl rf_mark_count(%rip), %r8d
    jae .Lrf_sort_done
    movl %r8d, %eax
    shlq $5, %rax
    leaq (%r10,%rax), %rsi
    movq %r11, %rdi
    movl $4, %ecx
    rep movsq
    movl %r8d, %r9d
.Lrf_sort_inner:
    testl %r9d, %r9d
    jz .Lrf_sort_insert
    leal -1(%r9), %eax
    shlq $5, %rax
    leaq (%r10,%rax), %rsi
    movl (%rsi), %eax
    cmpl (%r11), %eax
    jb .Lrf_sort_insert
    ja .Lrf_sort_shift
    movl 4(%rsi), %eax
    cmpl 4(%r11), %eax
    jbe .Lrf_sort_insert
.Lrf_sort_shift:
    leaq 32(%rsi), %rdi
    movl $4, %ecx
    rep movsq
    decl %r9d
    jmp .Lrf_sort_inner
.Lrf_sort_insert:
    movl %r9d, %eax
    shlq $5, %rax
    leaq (%r10,%rax), %rdi
    movq %r11, %rsi
    movl $4, %ecx
    rep movsq
    incl %r8d
    jmp .Lrf_sort_outer
.Lrf_sort_done:
    ret

rf_build_marks:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movl $0, rf_mark_count(%rip)
    movl term_hist_count(%rip), %edi
    addl rf_primary_y(%rip), %edi
    movl rf_primary_x(%rip), %esi
    addl rf_primary_wrap(%rip), %esi
    movl $1, %edx
    xorl %ecx, %ecx
    xorl %r8d, %r8d
    call rf_add_mark
    movq rf_saved_source(%rip), %rax
    movl term_hist_count(%rip), %edi
    addl 4(%rax), %edi
    movl (%rax), %esi
    addl 24(%rax), %esi
    movl $1, %edx
    movl $1, %ecx
    movq %rax, %r8
    call rf_add_mark
    cmpl $0, term_alt_active(%rip)
    jne .Lrf_marks_view
    cmpl $0, term_grapheme_valid(%rip)
    je .Lrf_marks_view
    movl term_hist_count(%rip), %edi
    addl term_grapheme_y(%rip), %edi
    movl term_grapheme_x(%rip), %esi
    movl $2, %edx
    movl $2, %ecx
    xorl %r8d, %r8d
    call rf_add_mark
.Lrf_marks_view:
    cmpl $0, term_view_offset(%rip)
    je .Lrf_marks_shell_start
    movl term_hist_count(%rip), %edi
    subl term_view_offset(%rip), %edi
    xorl %esi, %esi
    movl $2, %edx
    movl $4, %ecx
    xorl %r8d, %r8d
    call rf_add_mark
.Lrf_marks_shell_start:
    leaq term_shell_records(%rip), %rbx
    movl $128, %r12d
.Lrf_marks_shell_record:
    cmpq $0, (%rbx)
    je .Lrf_marks_shell_next
    leaq 8(%rbx), %r13
    movl $4, %r14d
.Lrf_marks_shell_position:
    cmpl $0, 12(%r13)
    je .Lrf_marks_shell_position_next
    movq (%r13), %rdi
    subq rf_oldest(%rip), %rdi
    movl term_hist_count(%rip), %eax
    addl term_rows(%rip), %eax
    cmpq %rax, %rdi
    jb .Lrf_marks_shell_valid
    movl $-1, %edi
.Lrf_marks_shell_valid:
    movl 8(%r13), %esi
    movl $1, %edx
    movl $3, %ecx
    movq %r13, %r8
    call rf_add_mark
.Lrf_marks_shell_position_next:
    addq $16, %r13
    decl %r14d
    jnz .Lrf_marks_shell_position
.Lrf_marks_shell_next:
    addq $96, %rbx
    decl %r12d
    jnz .Lrf_marks_shell_record
    movq graphics_reflow_count@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lrf_marks_sort
    call *%rax
    cmpl $1024, %eax
    jbe .Lrf_marks_graphics_count
    movl $1024, %eax
.Lrf_marks_graphics_count:
    movl %eax, rf_graphics_count(%rip)
    xorl %ebx, %ebx
.Lrf_marks_graphics_loop:
    cmpl rf_graphics_count(%rip), %ebx
    jae .Lrf_marks_sort
    movq graphics_reflow_get@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lrf_marks_sort
    movl %ebx, %edi
    leaq rf_graphics_temp(%rip), %rsi
    call *%rax
    testl %eax, %eax
    jnz .Lrf_marks_graphics_next
    movl rf_graphics_temp(%rip), %esi
    cmpl $0, rf_graphics_temp+8(%rip)
    jne .Lrf_marks_graphics_alt
    movslq rf_graphics_temp+4(%rip), %rdi
    movl term_hist_count(%rip), %eax
    addq %rax, %rdi
    addl term_rows(%rip), %eax
    cmpq %rax, %rdi
    jae .Lrf_marks_graphics_lost
    cmpl term_cols(%rip), %esi
    jae .Lrf_marks_graphics_lost
    jmp .Lrf_marks_graphics_add
.Lrf_marks_graphics_lost:
    movl $-1, %edi
.Lrf_marks_graphics_add:
    movl $3, %edx
    movl $5, %ecx
    movl rf_graphics_temp+12(%rip), %r8d
    call rf_add_mark
    jmp .Lrf_marks_graphics_next
.Lrf_marks_graphics_alt:
    movl $-1, %edi
    movl $3, %edx
    movl $6, %ecx
    movl rf_graphics_temp+12(%rip), %r8d
    call rf_add_mark
    movl rf_graphics_temp+4(%rip), %edx
    movl %edx, 8(%rax)
    movl rf_graphics_temp(%rip), %edx
    movl %edx, 12(%rax)
    movl $1, 16(%rax)
.Lrf_marks_graphics_next:
    incl %ebx
    jmp .Lrf_marks_graphics_loop
.Lrf_marks_sort:
    call rf_sort_marks
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

# Retained primary row index -> cells rax, wrap columns edx.
rf_old_row:
    cmpl term_hist_count(%rip), %edi
    jae .Lrf_old_live
    movl %edi, %eax
    addl term_hist_start(%rip), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lrf_old_history_address
    subl term_hist_capacity(%rip), %eax
.Lrf_old_history_address:
    movq term_hist_wraps(%rip), %rdx
    movzwl (%rdx,%rax,2), %edx
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_hist(%rip), %rax
    ret
.Lrf_old_live:
    movl %edi, %eax
    subl term_hist_count(%rip), %eax
    addl rf_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lrf_old_live_address
    subl term_rows(%rip), %eax
.Lrf_old_live_address:
    leaq term_screen_wraps(%rip), %rdx
    movzwl (%rdx,%rax,2), %edx
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_storage(%rip), %rax
    ret

# Exact default blank comparison includes styling; colored spaces are content.
rf_cell_blank:
    cmpl $32, (%rdi)
    jne .Lrf_not_blank
    cmpq $0, 4(%rdi)
    jne .Lrf_not_blank
    movl term_default_fg(%rip), %eax
    cmpl %eax, 12(%rdi)
    jne .Lrf_not_blank
    movl term_default_bg(%rip), %eax
    cmpl %eax, 16(%rdi)
    jne .Lrf_not_blank
    cmpl $0x13010000, 20(%rdi)
    jne .Lrf_not_blank
    movl $1, %eax
    ret
.Lrf_not_blank:
    xorl %eax, %eax
    ret

rf_fill_blank:
    testq %rsi, %rsi
    jz .Lrf_blank_done
    movq term_default_fg(%rip), %rax
.Lrf_blank_loop:
    movq $32, (%rdi)
    movl $0, 8(%rdi)
    movq %rax, 12(%rdi)
    movl $0x13010000, 20(%rdi)
    addq $24, %rdi
    decq %rsi
    jnz .Lrf_blank_loop
.Lrf_blank_done:
    ret
rf_clear_row:
    movl $0, rf_x(%rip)
    leaq rf_row(%rip), %rdi
    movl rf_width(%rip), %esi
    jmp rf_fill_blank

# Emit one row; the first pass only counts, the second copies the bounded retained
# suffix. No joined logical line or per-cell coordinate map is allocated.
rf_emit_row:
    pushq %rbx
    movl %edi, %ebx
    cmpl $0, rf_emit_mode(%rip)
    je .Lrf_emit_next
    movl rf_y(%rip), %eax
    cmpl rf_first_retained(%rip), %eax
    jb .Lrf_emit_next
    cmpl rf_first_screen(%rip), %eax
    jae .Lrf_emit_screen
    subl rf_first_retained(%rip), %eax
    movq rf_history_wraps(%rip), %rdx
    movw %bx, (%rdx,%rax,2)
    imulq rf_stride(%rip), %rax
    addq rf_history(%rip), %rax
    jmp .Lrf_emit_copy
.Lrf_emit_screen:
    subl rf_first_screen(%rip), %eax
    cmpl rf_height(%rip), %eax
    jae .Lrf_emit_next
    leal 1(%rax), %edx
    cmpl rf_height(%rip), %edx
    jb .Lrf_emit_screen_wrap
    xorl %ebx, %ebx
.Lrf_emit_screen_wrap:
    leaq rf_wraps(%rip), %rdx
    movw %bx, (%rdx,%rax,2)
    imulq rf_stride(%rip), %rax
    addq rf_screen(%rip), %rax
.Lrf_emit_copy:
    movq %rax, %rdi
    leaq rf_row(%rip), %rsi
    movl rf_width(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
.Lrf_emit_next:
    incl rf_y(%rip)
    call rf_clear_row
    popq %rbx
    ret

rf_walk:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40, %rsp
    movl $0, rf_y(%rip)
    movl $0, rf_mark_index(%rip)
    call rf_clear_row
    xorl %r12d, %r12d
.Lrf_walk_row:
    cmpl rf_input_rows(%rip), %r12d
    jae .Lrf_walk_done
    movl %r12d, %edi
    call rf_old_row
    movq %rax, %r13
    movl %edx, %ebx
    cmpl $0, rf_mode(%rip)
    je .Lrf_walk_grid
    movl term_cols(%rip), %r14d
    testl %ebx, %ebx
    jz .Lrf_walk_trim
    cmpl %r14d, %ebx
    cmovbl %ebx, %r14d
    jmp .Lrf_walk_cells_start
.Lrf_walk_trim:
    testl %r14d, %r14d
    jz .Lrf_walk_preserve_marks
    leal -1(%r14), %eax
    imulq $24, %rax, %rax
    leaq (%r13,%rax), %rdi
    call rf_cell_blank
    testl %eax, %eax
    jz .Lrf_walk_preserve_marks
    decl %r14d
    jmp .Lrf_walk_trim
.Lrf_walk_preserve_marks:
    movl rf_mark_index(%rip), %ecx
    leaq rf_marks(%rip), %rdx
.Lrf_walk_mark_limits:
    cmpl rf_mark_count(%rip), %ecx
    jae .Lrf_walk_cells_start
    movl %ecx, %eax
    shlq $5, %rax
    cmpl (%rdx,%rax), %r12d
    jne .Lrf_walk_cells_start
    testl $1, 20(%rdx,%rax)
    jz .Lrf_walk_mark_limit_next
    movl 4(%rdx,%rax), %esi
    testl $2, 20(%rdx,%rax)
    jz .Lrf_walk_mark_boundary
    incl %esi
.Lrf_walk_mark_boundary:
    cmpl %r14d, %esi
    cmoval %esi, %r14d
    cmpl term_cols(%rip), %r14d
    jbe .Lrf_walk_mark_limit_next
    movl term_cols(%rip), %r14d
.Lrf_walk_mark_limit_next:
    incl %ecx
    jmp .Lrf_walk_mark_limits
.Lrf_walk_cells_start:
    xorl %r15d, %r15d
.Lrf_walk_cell:
    cmpl %r14d, %r15d
    jae .Lrf_walk_row_end
    imulq $24, %r15, %rax
    leaq (%r13,%rax), %rbp
    movzbl 22(%rbp), %eax
    testl %eax, %eax
    jnz .Lrf_walk_consumed
    movl $1, %eax
.Lrf_walk_consumed:
    movl %r14d, %edx
    subl %r15d, %edx
    cmpl %edx, %eax
    cmoval %edx, %eax
    movl %eax, 0(%rsp)
    movl %eax, 4(%rsp)
    cmpl $1, term_cols(%rip)
    jne .Lrf_walk_width_clamp
    cmpl $1, rf_width(%rip)
    jbe .Lrf_walk_width_clamp
    movq %rbp, %rdi
    leaq rf_utf8(%rip), %rsi
    movl $256, %edx
    call term_cell_utf8
    leaq rf_utf8(%rip), %rdi
    movl %eax, %esi
    call term_cluster_width
    movl %eax, 4(%rsp)
.Lrf_walk_width_clamp:
    movl 4(%rsp), %eax
    cmpl rf_width(%rip), %eax
    jbe .Lrf_walk_width_ready
    movl rf_width(%rip), %eax
    movl %eax, 4(%rsp)
.Lrf_walk_width_ready:
    addl rf_x(%rip), %eax
    cmpl rf_width(%rip), %eax
    jbe .Lrf_walk_map_cell
    movl rf_x(%rip), %edi
    call rf_emit_row
.Lrf_walk_map_cell:
    movl rf_mark_index(%rip), %eax
    cmpl rf_mark_count(%rip), %eax
    jae .Lrf_walk_copy_cell
    shlq $5, %rax
    leaq rf_marks(%rip), %rdx
    addq %rax, %rdx
    cmpl (%rdx), %r12d
    jne .Lrf_walk_copy_cell
    movl %r15d, %eax
    addl 0(%rsp), %eax
    cmpl %eax, 4(%rdx)
    jae .Lrf_walk_copy_cell
    movl 4(%rdx), %eax
    subl %r15d, %eax
    jns .Lrf_walk_mark_delta
    xorl %eax, %eax
.Lrf_walk_mark_delta:
    movl 4(%rsp), %ecx
    testl $2, 20(%rdx)
    jz .Lrf_walk_mark_delta_bound
    decl %ecx
.Lrf_walk_mark_delta_bound:
    cmpl %ecx, %eax
    cmoval %ecx, %eax
    addl rf_x(%rip), %eax
    movl %eax, 12(%rdx)
    movl rf_y(%rip), %eax
    movl %eax, 8(%rdx)
    movl $1, 16(%rdx)
    incl rf_mark_index(%rip)
    jmp .Lrf_walk_map_cell
.Lrf_walk_copy_cell:
    movl rf_x(%rip), %eax
    imulq $24, %rax, %rax
    leaq rf_row(%rip), %rdi
    addq %rax, %rdi
    movq (%rbp), %rax
    movq %rax, (%rdi)
    movq 8(%rbp), %rax
    movq %rax, 8(%rdi)
    movq 16(%rbp), %rax
    movq %rax, 16(%rdi)
    movl 4(%rsp), %eax
    movb %al, 22(%rdi)
    cmpl $2, %eax
    jne .Lrf_walk_cell_next
    movq $0, 24(%rdi)
    movl $0, 32(%rdi)
    movq 12(%rdi), %rax
    movq %rax, 36(%rdi)
    movl $0, 44(%rdi)
.Lrf_walk_cell_next:
    movl 0(%rsp), %eax
    addl %eax, %r15d
    movl 4(%rsp), %eax
    addl %eax, rf_x(%rip)
    jmp .Lrf_walk_cell
.Lrf_walk_row_end:
    movl rf_mark_index(%rip), %eax
    cmpl rf_mark_count(%rip), %eax
    jae .Lrf_walk_row_emit_test
    shlq $5, %rax
    leaq rf_marks(%rip), %rdx
    addq %rax, %rdx
    cmpl (%rdx), %r12d
    jne .Lrf_walk_row_emit_test
    testl $2, 20(%rdx)
    jz .Lrf_walk_end_mark
    testl %ebx, %ebx
    jnz .Lrf_walk_end_mark_skip
    movl rf_x(%rip), %eax
    cmpl rf_width(%rip), %eax
    jae .Lrf_walk_end_mark_skip
.Lrf_walk_end_mark:
    movl rf_y(%rip), %eax
    movl %eax, 8(%rdx)
    movl rf_x(%rip), %eax
    movl %eax, 12(%rdx)
    movl $1, 16(%rdx)
.Lrf_walk_end_mark_skip:
    incl rf_mark_index(%rip)
    jmp .Lrf_walk_row_end
.Lrf_walk_row_emit_test:
    testl %ebx, %ebx
    jz .Lrf_walk_hard_end
    leal 1(%r12), %eax
    cmpl rf_input_rows(%rip), %eax
    jb .Lrf_walk_next_row
.Lrf_walk_hard_end:
    xorl %edi, %edi
    call rf_emit_row
.Lrf_walk_next_row:
    incl %r12d
    jmp .Lrf_walk_row
.Lrf_walk_grid:
    movq %r13, %rsi
    leaq rf_row(%rip), %rdi
    movl term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
.Lrf_walk_grid_marks:
    movl rf_mark_index(%rip), %eax
    cmpl rf_mark_count(%rip), %eax
    jae .Lrf_walk_grid_emit
    shlq $5, %rax
    leaq rf_marks(%rip), %rdx
    addq %rax, %rdx
    cmpl (%rdx), %r12d
    jne .Lrf_walk_grid_emit
    movl %r12d, 8(%rdx)
    movl 4(%rdx), %eax
    movl %eax, 12(%rdx)
    movl $1, 16(%rdx)
    incl rf_mark_index(%rip)
    jmp .Lrf_walk_grid_marks
.Lrf_walk_grid_emit:
    movl %ebx, %edi
    call rf_emit_row
    jmp .Lrf_walk_next_row
.Lrf_walk_done:
    movl rf_y(%rip), %eax
    addq $40, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

rf_find_input_end:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movl term_rows(%rip), %eax
    cmpl $0, rf_mode(%rip)
    je .Lrf_input_end_count
    movl rf_primary_y(%rip), %r14d
    movq rf_saved_source(%rip), %rax
    movl 4(%rax), %eax
    cmpl %r14d, %eax
    cmoval %eax, %r14d
    xorl %ebx, %ebx
.Lrf_input_live_row:
    cmpl term_rows(%rip), %ebx
    jae .Lrf_input_marks
    movl %ebx, %edi
    addl term_hist_count(%rip), %edi
    call rf_old_row
    movq %rax, %r12
    xorl %r13d, %r13d
.Lrf_input_live_cell:
    cmpl term_cols(%rip), %r13d
    jae .Lrf_input_live_next
    movq %r12, %rdi
    call rf_cell_blank
    testl %eax, %eax
    jz .Lrf_input_nonblank
    incl %r13d
    addq $24, %r12
    jmp .Lrf_input_live_cell
.Lrf_input_nonblank:
    cmpl %r14d, %ebx
    cmoval %ebx, %r14d
.Lrf_input_live_next:
    incl %ebx
    jmp .Lrf_input_live_row
.Lrf_input_marks:
    leaq rf_marks(%rip), %rdx
    movl rf_mark_count(%rip), %ecx
.Lrf_input_mark_loop:
    testl %ecx, %ecx
    jz .Lrf_input_end_live
    movl (%rdx), %eax
    subl term_hist_count(%rip), %eax
    js .Lrf_input_mark_next
    cmpl term_rows(%rip), %eax
    jae .Lrf_input_mark_next
    cmpl %r14d, %eax
    cmoval %eax, %r14d
.Lrf_input_mark_next:
    addq $32, %rdx
    decl %ecx
    jmp .Lrf_input_mark_loop
.Lrf_input_end_live:
    leal 1(%r14), %eax
    cmpl term_rows(%rip), %eax
    jbe .Lrf_input_end_count
    movl term_rows(%rip), %eax
.Lrf_input_end_count:
    addl term_hist_count(%rip), %eax
    movl %eax, rf_input_rows(%rip)
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

rf_copy_alternate:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    movl rf_alt_y(%rip), %eax
    incl %eax
    subl rf_height(%rip), %eax
    jns .Lrf_alt_drop_ready
    xorl %eax, %eax
.Lrf_alt_drop_ready:
    movl %eax, rf_alt_drop(%rip)
    movl term_rows(%rip), %r14d
    subl %eax, %r14d
    cmpl rf_height(%rip), %r14d
    jbe .Lrf_alt_rows_ready
    movl rf_height(%rip), %r14d
.Lrf_alt_rows_ready:
    movl term_cols(%rip), %r15d
    cmpl rf_width(%rip), %r15d
    jbe .Lrf_alt_cols_ready
    movl rf_width(%rip), %r15d
.Lrf_alt_cols_ready:
    xorl %ebx, %ebx
.Lrf_alt_copy_row:
    cmpl %r14d, %ebx
    jae .Lrf_alt_copy_done
    movl %ebx, %ebp
    addl rf_alt_drop(%rip), %ebp
    addl rf_alt_origin(%rip), %ebp
    cmpl term_rows(%rip), %ebp
    jb .Lrf_alt_source_row
    subl term_rows(%rip), %ebp
.Lrf_alt_source_row:
    movl %ebp, %eax
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_storage(%rip), %rax
    addq term_screen_bytes(%rip), %rax
    movq %rax, %rsi
    movl %ebx, %eax
    imulq rf_stride(%rip), %rax
    addq rf_screen(%rip), %rax
    addq rf_screen_bytes(%rip), %rax
    movq %rax, %r12
    movq %rax, %rdi
    movl %r15d, %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    leal -1(%r15), %eax
    imulq $24, %rax, %rax
    leaq (%r12,%rax), %rdi
    cmpb $2, 22(%rdi)
    jne .Lrf_alt_copy_wrap
    movl $1, %esi
    call rf_fill_blank
.Lrf_alt_copy_wrap:
    leaq term_screen_wraps+512(%rip), %rax
    movzwl (%rax,%rbp,2), %eax
    cmpl rf_width(%rip), %eax
    ja .Lrf_alt_copy_next
    leal 1(%rbx), %edx
    cmpl %r14d, %edx
    jae .Lrf_alt_copy_next
    leaq rf_wraps+512(%rip), %rdx
    movw %ax, (%rdx,%rbx,2)
.Lrf_alt_copy_next:
    incl %ebx
    jmp .Lrf_alt_copy_row
.Lrf_alt_copy_done:
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

rf_commit_marks:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    leaq rf_marks(%rip), %rbx
    movl rf_mark_count(%rip), %r12d
    movl $0, rf_view_y(%rip)
    cmpl $0, term_alt_active(%rip)
    jne .Lrf_commit_mark_loop
    movl $0, term_grapheme_valid(%rip)
.Lrf_commit_mark_loop:
    testl %r12d, %r12d
    jz .Lrf_commit_mark_done
    movl 20(%rbx), %r13d
    shrl $8, %r13d
    cmpl $6, %r13d
    je .Lrf_commit_alt_image
    cmpl $0, 16(%rbx)
    je .Lrf_commit_lost
    movl 8(%rbx), %eax
    cmpl rf_first_retained(%rip), %eax
    jb .Lrf_commit_lost
    movl rf_first_screen(%rip), %edx
    addl rf_height(%rip), %edx
    cmpl %edx, %eax
    jae .Lrf_commit_lost
    testl %r13d, %r13d
    jz .Lrf_commit_cursor
    cmpl $1, %r13d
    je .Lrf_commit_saved
    cmpl $2, %r13d
    je .Lrf_commit_grapheme
    cmpl $3, %r13d
    je .Lrf_commit_shell
    cmpl $4, %r13d
    je .Lrf_commit_view
    cmpl $5, %r13d
    je .Lrf_commit_image
    jmp .Lrf_commit_mark_next
.Lrf_commit_cursor:
    subl rf_first_screen(%rip), %eax
    movl %eax, rf_cursor_y(%rip)
    movl 12(%rbx), %eax
    movl %eax, rf_cursor_x(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_saved:
    subl rf_first_screen(%rip), %eax
    jns .Lrf_saved_visible
    xorl %eax, %eax
.Lrf_saved_visible:
    movl %eax, rf_saved_y(%rip)
    movl 12(%rbx), %eax
    movl %eax, rf_saved_x(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_grapheme:
    subl rf_first_screen(%rip), %eax
    js .Lrf_commit_mark_next
    movl %eax, term_grapheme_y(%rip)
    movl 12(%rbx), %eax
    movl %eax, term_grapheme_x(%rip)
    movl $1, term_grapheme_valid(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_shell:
    movq 24(%rbx), %rdx
    addq rf_oldest(%rip), %rax
    movq %rax, (%rdx)
    movl 12(%rbx), %eax
    movl %eax, 8(%rdx)
    jmp .Lrf_commit_mark_next
.Lrf_commit_view:
    movl rf_first_screen(%rip), %edx
    subl %eax, %edx
    jns .Lrf_view_nonnegative
    xorl %edx, %edx
.Lrf_view_nonnegative:
    cmpl rf_history_count(%rip), %edx
    jbe .Lrf_view_store
    movl rf_history_count(%rip), %edx
.Lrf_view_store:
    movl %edx, rf_view_y(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_image:
    movl 12(%rbx), %esi
    subl rf_first_screen(%rip), %eax
    movl %eax, %edx
    jmp .Lrf_commit_apply_image
.Lrf_commit_alt_image:
    movl 8(%rbx), %edx
    cmpl term_rows(%rip), %edx
    jae .Lrf_commit_image_lost
    subl rf_alt_drop(%rip), %edx
    js .Lrf_commit_image_lost
    cmpl rf_height(%rip), %edx
    jae .Lrf_commit_image_lost
    movl 12(%rbx), %esi
    cmpl term_cols(%rip), %esi
    jae .Lrf_commit_image_lost
    cmpl rf_width(%rip), %esi
    jae .Lrf_commit_image_lost
    jmp .Lrf_commit_apply_image
.Lrf_commit_lost:
    cmpl $1, %r13d
    je .Lrf_commit_saved_lost
    cmpl $3, %r13d
    je .Lrf_commit_shell_lost
    cmpl $4, %r13d
    je .Lrf_commit_view_lost
    cmpl $5, %r13d
    je .Lrf_commit_image_lost
    jmp .Lrf_commit_mark_next
.Lrf_commit_saved_lost:
    movl $0, rf_saved_y(%rip)
    movq rf_saved_source(%rip), %rax
    movl (%rax), %eax
    movl rf_width(%rip), %edx
    decl %edx
    cmpl %edx, %eax
    cmoval %edx, %eax
    movl %eax, rf_saved_x(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_shell_lost:
    movq 24(%rbx), %rdi
    leaq term_shell_records(%rip), %r14
    movq %rdi, %rax
    subq %r14, %rax
    xorl %edx, %edx
    movl $96, %ecx
    divq %rcx
    imulq $96, %rax, %rax
    movl $0, 80(%r14,%rax)
    cmpq $8, %rdx
    je .Lrf_commit_mark_next
    movl $0, 12(%rdi)
    jmp .Lrf_commit_mark_next
.Lrf_commit_view_lost:
    movl rf_history_count(%rip), %eax
    movl %eax, rf_view_y(%rip)
    jmp .Lrf_commit_mark_next
.Lrf_commit_image_lost:
    movl $-1, %esi
    movl $0x80000000, %edx
.Lrf_commit_apply_image:
    movq graphics_reflow_apply@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lrf_commit_mark_next
    movl 24(%rbx), %edi
    call *%rax
.Lrf_commit_mark_next:
    addq $32, %rbx
    decl %r12d
    jmp .Lrf_commit_mark_loop
.Lrf_commit_mark_done:
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

term_reflow_resize:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $40, %rsp
    movl %edi, rf_width(%rip)
    movl %esi, rf_height(%rip)
    call term_materialize_screen
    call term_primary_materialize
    movl %edi, %eax
    imulq $24, %rax, %rax
    movq %rax, rf_stride(%rip)
    imulq %rsi, %rax
    movq %rax, rf_screen_bytes(%rip)
    xorl %eax, %eax
    cmpl term_cols(%rip), %edi
    setne %al
    movl %eax, rf_mode(%rip)
    movq $0, rf_screen(%rip)
    movq $0, rf_history(%rip)
    movq $0, rf_history_wraps(%rip)
    movq $0, rf_history_bytes(%rip)
    movl $0, rf_emit_mode(%rip)
    movl $0, rf_history_capacity(%rip)
    movq term_primary_line(%rip), %rax
    movl term_hist_count(%rip), %edx
    subq %rdx, %rax
    movq %rax, rf_oldest(%rip)
    movl term_cursor_x(%rip), %eax
    movl term_cursor_y(%rip), %edx
    movl term_wrap(%rip), %ecx
    movl term_origin(%rip), %edi
    cmpl $0, term_alt_active(%rip)
    jne .Lrf_setup_alt_active
    movl %eax, rf_primary_x(%rip)
    movl %edx, rf_primary_y(%rip)
    movl %ecx, rf_primary_wrap(%rip)
    movl %edi, rf_origin(%rip)
    movl term_alt_origin(%rip), %eax
    movl %eax, rf_alt_origin(%rip)
    movl term_alt_x(%rip), %eax
    movl %eax, rf_alt_x(%rip)
    movl term_alt_y(%rip), %eax
    movl %eax, rf_alt_y(%rip)
    movl term_alt_wrap(%rip), %eax
    movl %eax, rf_alt_wrap(%rip)
    leaq term_saved_x(%rip), %rax
    movq %rax, rf_saved_source(%rip)
    jmp .Lrf_setup_marks
.Lrf_setup_alt_active:
    movl %eax, rf_alt_x(%rip)
    movl %edx, rf_alt_y(%rip)
    movl %ecx, rf_alt_wrap(%rip)
    movl %edi, rf_alt_origin(%rip)
    movl term_main_x(%rip), %eax
    movl %eax, rf_primary_x(%rip)
    movl term_main_y(%rip), %eax
    movl %eax, rf_primary_y(%rip)
    movl term_main_wrap(%rip), %eax
    movl %eax, rf_primary_wrap(%rip)
    movl term_main_origin(%rip), %eax
    movl %eax, rf_origin(%rip)
    leaq term_main_saved_state(%rip), %rax
    movq %rax, rf_saved_source(%rip)
.Lrf_setup_marks:
    call rf_build_marks
    call rf_find_input_end
    call rf_walk
    movl %eax, rf_total(%rip)
    cmpl $0, rf_mode(%rip)
    je .Lrf_fixed_first_screen
    subl rf_height(%rip), %eax
    jns .Lrf_first_nonnegative
    xorl %eax, %eax
.Lrf_first_nonnegative:
    leaq rf_marks(%rip), %rdx
    movl rf_mark_count(%rip), %ecx
.Lrf_find_cursor:
    movl 20(%rdx), %esi
    shrl $8, %esi
    testl %esi, %esi
    jz .Lrf_found_cursor
    addq $32, %rdx
    decl %ecx
    jnz .Lrf_find_cursor
    movq $-22, %rax
    jmp .Lrf_resize_return
.Lrf_found_cursor:
    cmpl 8(%rdx), %eax
    cmoval 8(%rdx), %eax
    jmp .Lrf_first_screen_ready
.Lrf_fixed_first_screen:
    movl rf_primary_y(%rip), %eax
    incl %eax
    subl rf_height(%rip), %eax
    jns .Lrf_fixed_drop_ready
    xorl %eax, %eax
.Lrf_fixed_drop_ready:
    addl term_hist_count(%rip), %eax
.Lrf_first_screen_ready:
    movl %eax, rf_first_screen(%rip)
    movq rf_stride(%rip), %rcx
    addl $2, %ecx
    movl term_history_budget(%rip), %eax
    xorl %edx, %edx
    divl %ecx
    cmpl term_history_limit(%rip), %eax
    jbe .Lrf_capacity_ready
    movl term_history_limit(%rip), %eax
.Lrf_capacity_ready:
    movl %eax, rf_history_capacity(%rip)
    cmpl rf_first_screen(%rip), %eax
    jbe .Lrf_history_count_ready
    movl rf_first_screen(%rip), %eax
.Lrf_history_count_ready:
    movl %eax, rf_history_count(%rip)
    movl rf_first_screen(%rip), %edx
    subl %eax, %edx
    movl %edx, rf_first_retained(%rip)
    movq rf_screen_bytes(%rip), %rsi
    addq %rsi, %rsi
    xorl %edi, %edi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lrf_resize_return
    movq %rax, rf_screen(%rip)
    movq %rax, %rdi
    movl rf_width(%rip), %esi
    imull rf_height(%rip), %esi
    addl %esi, %esi
    call rf_fill_blank
    leaq rf_wraps(%rip), %rdi
    movl $128, %ecx
    xorl %eax, %eax
    rep stosq
    cmpl $0, rf_history_count(%rip)
    je .Lrf_allocate_history_none
    movq rf_stride(%rip), %rsi
    addq $2, %rsi
    movl rf_history_capacity(%rip), %eax
    imulq %rax, %rsi
    movq %rsi, rf_history_bytes(%rip)
    xorl %edi, %edi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lrf_resize_alloc_fail
    movq %rax, rf_history(%rip)
    movl rf_history_capacity(%rip), %edx
    imulq rf_stride(%rip), %rdx
    addq %rax, %rdx
    movq %rdx, rf_history_wraps(%rip)
    jmp .Lrf_build_second_pass
.Lrf_allocate_history_none:
    movl $0, rf_history_capacity(%rip)
.Lrf_build_second_pass:
    movl $1, rf_emit_mode(%rip)
    call rf_walk
    call rf_copy_alternate
    call rf_commit_marks
    # No failure is possible below this point. All model/image anchor mappings
    # are final; release old storage only after both bounded passes succeeded.
    movq term_storage(%rip), %rdi
    movq term_screen_bytes(%rip), %rsi
    addq %rsi, %rsi
    movl $11, %eax
    syscall
    movq term_hist(%rip), %rdi
    testq %rdi, %rdi
    jz .Lrf_install
    movq term_hist_bytes(%rip), %rsi
    movl $11, %eax
    syscall
.Lrf_install:
    movl term_cols(%rip), %eax
    movl term_rows(%rip), %edx
    shll $16, %edx
    orl %edx, %eax
    movl %eax, 0(%rsp)
    movl term_cols(%rip), %ecx
    leaq term_tabs(%rip), %rdx
.Lrf_grow_tabs:
    cmpl rf_width(%rip), %ecx
    jae .Lrf_install_arrays
    testl $7, %ecx
    jnz .Lrf_grow_tabs_next
    movb $1, (%rdx,%rcx)
.Lrf_grow_tabs_next:
    incl %ecx
    jmp .Lrf_grow_tabs
.Lrf_install_arrays:
    movq rf_screen(%rip), %rax
    movq %rax, term_storage(%rip)
    movl $0, term_lazy_screen(%rip)
    movq rf_screen_bytes(%rip), %rdx
    movq %rdx, term_screen_bytes(%rip)
    cmpl $0, term_alt_active(%rip)
    je .Lrf_install_active
    addq %rdx, %rax
.Lrf_install_active:
    movq %rax, term_cells(%rip)
    movq rf_history(%rip), %rax
    movq %rax, term_hist(%rip)
    movq rf_history_bytes(%rip), %rax
    movq %rax, term_hist_bytes(%rip)
    movq rf_history_wraps(%rip), %rax
    movq %rax, term_hist_wraps(%rip)
    movl rf_history_capacity(%rip), %eax
    movl %eax, term_hist_capacity(%rip)
    movl rf_history_count(%rip), %eax
    movl %eax, term_hist_count(%rip)
    movl $0, term_hist_start(%rip)
    movl rf_view_y(%rip), %eax
    movl %eax, term_view_offset(%rip)
    movl rf_first_screen(%rip), %eax
    addq rf_oldest(%rip), %rax
    movq %rax, term_primary_line(%rip)
    movl rf_width(%rip), %eax
    movl %eax, term_cols(%rip)
    movl rf_height(%rip), %eax
    movl %eax, term_rows(%rip)
    call term_primary_mark_all
    call term_primary_blank_refresh
    movl $0, term_origin(%rip)
    movl $0, term_main_origin(%rip)
    movl $0, term_alt_origin(%rip)
    leaq rf_wraps(%rip), %rsi
    leaq term_screen_wraps(%rip), %rdi
    movl $128, %ecx
    rep movsq
    # Primary cursor and saved boundary retain the deferred right-margin wrap.
    movl rf_cursor_x(%rip), %eax
    xorl %edx, %edx
    cmpl term_cols(%rip), %eax
    jb .Lrf_primary_x_ready
    movl term_cols(%rip), %eax
    decl %eax
    testl $TERM_MODE_WRAP, term_modes(%rip)
    setne %dl
.Lrf_primary_x_ready:
    movl %eax, term_main_x(%rip)
    movl rf_cursor_y(%rip), %ecx
    movl %ecx, term_main_y(%rip)
    movl %edx, term_main_wrap(%rip)
    cmpl $0, term_alt_active(%rip)
    jne .Lrf_primary_saved
    movl %eax, term_cursor_x(%rip)
    movl %ecx, term_cursor_y(%rip)
    movl %edx, term_wrap(%rip)
.Lrf_primary_saved:
    movq rf_saved_source(%rip), %rdi
    movl rf_saved_x(%rip), %eax
    xorl %edx, %edx
    cmpl term_cols(%rip), %eax
    jb .Lrf_saved_x_ready
    movl term_cols(%rip), %eax
    decl %eax
    testl $TERM_MODE_WRAP, term_modes(%rip)
    setne %dl
.Lrf_saved_x_ready:
    movl %eax, (%rdi)
    movl rf_saved_y(%rip), %eax
    movl %eax, 4(%rdi)
    movl %edx, 24(%rdi)
    # Alternate screens use fixed-grid clipping, including cached saved cursor.
    movl rf_alt_x(%rip), %eax
    movl term_cols(%rip), %edx
    decl %edx
    cmpl %edx, %eax
    cmoval %edx, %eax
    movl %eax, term_alt_x(%rip)
    movl rf_alt_y(%rip), %ecx
    subl rf_alt_drop(%rip), %ecx
    jns .Lrf_alt_y_nonnegative
    xorl %ecx, %ecx
.Lrf_alt_y_nonnegative:
    movl term_rows(%rip), %edx
    decl %edx
    cmpl %edx, %ecx
    cmoval %edx, %ecx
    movl %ecx, term_alt_y(%rip)
    movl rf_alt_wrap(%rip), %edx
    cmpl $0, rf_mode(%rip)
    je .Lrf_alt_wrap_ready
    xorl %edx, %edx
.Lrf_alt_wrap_ready:
    movl %edx, term_alt_wrap(%rip)
    cmpl $0, term_alt_active(%rip)
    je .Lrf_alt_saved_inactive
    movl %eax, term_cursor_x(%rip)
    movl %ecx, term_cursor_y(%rip)
    movl %edx, term_wrap(%rip)
    leaq term_saved_x(%rip), %rdi
    movl $0, term_grapheme_valid(%rip)
    jmp .Lrf_alt_saved_resize
.Lrf_alt_saved_inactive:
    leaq term_alt_saved_state(%rip), %rdi
.Lrf_alt_saved_resize:
    movl term_cols(%rip), %edx
    decl %edx
    movl (%rdi), %eax
    cmpl %edx, %eax
    cmoval %edx, %eax
    movl %eax, (%rdi)
    movl 4(%rdi), %eax
    subl rf_alt_drop(%rip), %eax
    jns .Lrf_alt_saved_nonnegative
    xorl %eax, %eax
.Lrf_alt_saved_nonnegative:
    movl term_rows(%rip), %edx
    decl %edx
    cmpl %edx, %eax
    cmoval %edx, %eax
    movl %eax, 4(%rdi)
    cmpl $0, rf_mode(%rip)
    je .Lrf_reset_margins
    movl $0, 24(%rdi)
.Lrf_reset_margins:
    movl $0, term_top(%rip)
    movl $0, term_main_top(%rip)
    movl $0, term_alt_top(%rip)
    movl term_rows(%rip), %eax
    decl %eax
    movl %eax, term_bottom(%rip)
    movl %eax, term_main_bottom(%rip)
    movl %eax, term_alt_bottom(%rip)
    # Keep the redundant active-screen cache canonical too. It is overwritten
    # on a normal screen switch, but checkpoints validate every saved cursor.
    leaq term_main_saved_state(%rip), %rdi
    cmpl $0, term_alt_active(%rip)
    je .Lrf_saved_cache_ready
    leaq term_alt_saved_state(%rip), %rdi
.Lrf_saved_cache_ready:
    leaq term_saved_x(%rip), %rsi
    movl $8, %ecx
    rep movsq
    incq term_model_generation(%rip)
    call term_mark_all
    movq term_graphics_event@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lrf_resize_success
    movl $5, %edi
    movl 0(%rsp), %esi
    movl term_rows(%rip), %edx
    shll $16, %edx
    orl term_cols(%rip), %edx
    xorl %ecx, %ecx
    call *%rax
.Lrf_resize_success:
    xorl %eax, %eax
    jmp .Lrf_resize_return
.Lrf_resize_alloc_fail:
    movq %rax, %rbx
    movq rf_screen(%rip), %rdi
    movq rf_screen_bytes(%rip), %rsi
    addq %rsi, %rsi
    movl $11, %eax
    syscall
    movq %rbx, %rax
.Lrf_resize_return:
    addq $40, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Stable primary/history absolute line -> row pointer and soft-wrap columns.
.global term_retained_row, term_command_text
term_retained_row:
    movq term_primary_line(%rip), %rax
    cmpq %rax, %rdi
    jae .Lretained_live
    movl term_hist_count(%rip), %edx
    subq %rdx, %rax
    cmpq %rax, %rdi
    jb .Lretained_none
    subq %rax, %rdi
    movl %edi, %eax
    addl term_hist_start(%rip), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lretained_history_address
    subl term_hist_capacity(%rip), %eax
.Lretained_history_address:
    movq term_hist_wraps(%rip), %rdx
    movzwl (%rdx,%rax,2), %edx
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_hist(%rip), %rax
    ret
.Lretained_live:
    subq %rax, %rdi
    movl term_rows(%rip), %eax
    cmpq %rax, %rdi
    jae .Lretained_none
    cmpl $1, term_lazy_screen(%rip)
    jne .Lretained_primary_ready
    subq $8, %rsp
    call term_materialize_screen
    call term_primary_materialize
    addq $8, %rsp
.Lretained_primary_ready:
    movl term_origin(%rip), %eax
    cmpl $0, term_alt_active(%rip)
    je .Lretained_live_origin
    movl term_main_origin(%rip), %eax
.Lretained_live_origin:
    addl %edi, %eax
    cmpl term_rows(%rip), %eax
    jb .Lretained_live_address
    subl term_rows(%rip), %eax
.Lretained_live_address:
    leaq term_screen_wraps(%rip), %rdx
    movzwl (%rdx,%rax,2), %edx
    movl %eax, %edi
    jmp term_primary_row_read
.Lretained_none:
    xorl %eax, %eax
    xorl %edx, %edx
    ret

.section .bss
term_command_buffer: .skip 256
.section .text
# id,kind(0input/1output),buffer,capacity,flags[truncated u32,complete u32].
# Returns bytes or-ENOENT; text is read from retained cells, never a VT replay.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
term_command_text:
    testq %r8, %r8
    jz .Lcommand_invalid
    cmpq $1, %rsi
    ja .Lcommand_invalid
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $88, %rsp
    movq %r8, 0(%rsp)
    movq $0, (%r8)
    movq %rdx, %r14
    movq %rcx, %r13
    cmpq $65536, %r13
    jbe .Lcommand_limit_ready
    movl $65536, %r13d
.Lcommand_limit_ready:
    xorl %r15d, %r15d
    leaq term_shell_records(%rip), %rbx
    movl $128, %ecx
.Lcommand_find:
    cmpq (%rbx), %rdi
    je .Lcommand_record_found
    addq $96, %rbx
    decl %ecx
    jnz .Lcommand_find
    movq $-2, %rax
    jmp .Lcommand_return
.Lcommand_record_found:
    testq %rdi, %rdi
    jz .Lcommand_missing
    movq %rsi, %rax
    shlq $4, %rax
    leaq 24(%rbx,%rax), %rdx
    cmpl $0, 12(%rdx)
    je .Lcommand_missing
    movq (%rdx), %rax
    movq %rax, 32(%rsp)
    movl 8(%rdx), %eax
    movl %eax, 28(%rsp)
    addq $16, %rdx
    cmpl $0, 12(%rdx)
    je .Lcommand_open_end
    movq (%rdx), %rax
    movq %rax, 16(%rsp)
    movl 8(%rdx), %eax
    movl %eax, 24(%rsp)
    movl $1, 4(%r8)
    jmp .Lcommand_range
.Lcommand_open_end:
    movl term_cursor_y(%rip), %eax
    movl term_cursor_x(%rip), %edx
    addl term_wrap(%rip), %edx
    cmpl $0, term_alt_active(%rip)
    je .Lcommand_end_primary
    movl term_main_y(%rip), %eax
    movl term_main_x(%rip), %edx
    addl term_main_wrap(%rip), %edx
.Lcommand_end_primary:
    addq term_primary_line(%rip), %rax
    movq %rax, 16(%rsp)
    movl %edx, 24(%rsp)
.Lcommand_range:
    cmpl $0, 80(%rbx)
    je .Lcommand_truncated
    movq 16(%rsp), %rax
    cmpq 32(%rsp), %rax
    jb .Lcommand_truncated
    jne .Lcommand_bounds
    movl 24(%rsp), %eax
    cmpl 28(%rsp), %eax
    jb .Lcommand_truncated
.Lcommand_bounds:
    movq term_primary_line(%rip), %rax
    movl term_hist_count(%rip), %edx
    subq %rdx, %rax
    movq 32(%rsp), %r12
    cmpq %rax, %r12
    jae .Lcommand_oldest_ready
    movq %rax, %r12
    movl $1, (%r8)
.Lcommand_oldest_ready:
    movq term_primary_line(%rip), %rax
    movl term_rows(%rip), %edx
    decl %edx
    addq %rdx, %rax
    cmpq 16(%rsp), %rax
    jae .Lcommand_end_bound
    movl $1, (%r8)
    jmp .Lcommand_last_ready
.Lcommand_end_bound:
    movq 16(%rsp), %rax
.Lcommand_last_ready:
    movq %rax, 8(%rsp)
    movl $0, 40(%rsp)
.Lcommand_line:
    cmpq 8(%rsp), %r12
    ja .Lcommand_done
    movq %r12, %rdi
    call term_retained_row
    testq %rax, %rax
    jz .Lcommand_truncated
    movq %rax, 56(%rsp)
    movl $0, 44(%rsp)
    testl %edx, %edx
    jz .Lcommand_not_joined
    cmpq 16(%rsp), %r12
    jae .Lcommand_not_joined
    movl $1, 44(%rsp)
.Lcommand_not_joined:
    xorl %ebp, %ebp
    cmpq 32(%rsp), %r12
    jne .Lcommand_start_col
    movl 28(%rsp), %ebp
.Lcommand_start_col:
    movl term_cols(%rip), %eax
    cmpl $0, 44(%rsp)
    je .Lcommand_end_col
    movl %edx, %eax
.Lcommand_end_col:
    cmpq 16(%rsp), %r12
    jne .Lcommand_columns_bound
    movl 24(%rsp), %eax
.Lcommand_columns_bound:
    movq 0(%rsp), %r8
    cmpl term_cols(%rip), %ebp
    jbe .Lcommand_start_bounded
    movl term_cols(%rip), %ebp
    movl $1, (%r8)
.Lcommand_start_bounded:
    cmpl term_cols(%rip), %eax
    jbe .Lcommand_end_bounded
    movl term_cols(%rip), %eax
    movl $1, (%r8)
.Lcommand_end_bounded:
    cmpl %ebp, %eax
    cmovbl %ebp, %eax
    movl %eax, 48(%rsp)
.Lcommand_cell:
    cmpl 48(%rsp), %ebp
    jae .Lcommand_line_end
    imulq $24, %rbp, %rdi
    addq 56(%rsp), %rdi
    cmpb $0, 22(%rdi)
    je .Lcommand_cell_next
    leaq term_command_buffer(%rip), %rsi
    movl $256, %edx
    call term_cell_utf8
    testq %rax, %rax
    js .Lcommand_truncated
    movl %eax, %ebx
    cmpl $1, %eax
    jne .Lcommand_append
    cmpb $32, term_command_buffer(%rip)
    jne .Lcommand_append
    incl 40(%rsp)
    jmp .Lcommand_cell_next
.Lcommand_append:
    movq %r13, %rax
    subq %r15, %rax
    movl 40(%rsp), %ecx
    cmpq %rax, %rcx
    jbe .Lcommand_append_spaces
    movq %rax, %rcx
.Lcommand_append_spaces:
    leaq (%r14,%r15), %rdi
    movq %rcx, %rdx
    movb $32, %al
    rep stosb
    addq %rdx, %r15
    cmpl 40(%rsp), %edx
    jne .Lcommand_truncated
    movl $0, 40(%rsp)
    movq %r13, %rax
    subq %r15, %rax
    cmpq %rax, %rbx
    ja .Lcommand_truncated
    leaq term_command_buffer(%rip), %rsi
    movq %rbx, %rcx
    rep movsb
    addq %rbx, %r15
.Lcommand_cell_next:
    incl %ebp
    jmp .Lcommand_cell
.Lcommand_line_end:
    cmpl $0, 44(%rsp)
    jne .Lcommand_next_line
    movl $0, 40(%rsp)
    cmpq 16(%rsp), %r12
    jae .Lcommand_next_line
    cmpq %r13, %r15
    jae .Lcommand_truncated
    movb $10, (%r14,%r15)
    incq %r15
.Lcommand_next_line:
    incq %r12
    jmp .Lcommand_line
.Lcommand_truncated:
    movq 0(%rsp), %rax
    movl $1, (%rax)
.Lcommand_done:
    movq %r15, %rax
    jmp .Lcommand_return
.Lcommand_missing:
    movq $-2, %rax
.Lcommand_return:
    addq $88, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lcommand_invalid:
    movq $-22, %rax
    ret
.popsection # remaining optional function placement
