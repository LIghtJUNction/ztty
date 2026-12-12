# ztty terminal model. Linux x86-64, SysV ABI, no runtime libraries.
# Parser state survives every term_feed call. All allocation is bounded.
.include "terminal.inc"
.section .data
.balign 8
.global term_cols, term_rows, term_cursor_x, term_cursor_y, term_origin
.global term_cells, term_dirty, term_cursor_visible, term_alt_active
.global term_modes, term_title, term_status, term_sync_active
.global term_view_offset
.global term_frame_view_offset, term_frame_history_count
.global term_fg, term_bg, term_attr, term_wrap, term_top, term_bottom
.global term_csi, term_csi_count, term_csi_private, term_csi_invalid
.global term_osc, term_osc_len, term_osc_overflow
.global term_osc_clipboard
.global term_storage, term_screen_bytes, term_hist, term_hist_bytes
.global term_hist_capacity, term_hist_count, term_hist_start
.global term_main_origin, term_alt_origin, term_main_x, term_main_y
.global term_main_fg, term_main_bg, term_main_attr
.global term_main_wrap, term_main_top, term_main_bottom, term_main_origin_mode
.global term_alt_x, term_alt_y, term_alt_wrap, term_alt_top, term_alt_bottom
.global term_alt_origin_mode, term_saved_x, term_saved_y, term_saved_wrap
.global term_main_saved_state, term_alt_saved_state
.global term_last_char
.global term_core_data_start, term_core_data_size, term_core_bss_start, term_core_bss_size
.global term_state, term_utf_left, term_utf_cp, term_utf_min, term_charset, term_g0, term_g1, term_shift
.global term_csi_colon, term_saved_fg, term_saved_bg, term_saved_attr, term_saved_charset
.global term_saved_origin, term_saved_g0, term_saved_g1, term_saved_shift, term_saved_link
.global term_saved_underline, term_saved_graphics_fg, term_saved_underline_raw
.global term_main_link, term_main_underline, term_main_graphics_fg, term_main_underline_raw
.global term_default_fg, term_default_bg, term_palette
.global term_color_source, term_color_word, term_saved_color_source, term_main_color_source
term_core_data_start:
term_cols: .long 0
term_rows: .long 0
term_cursor_x: .long 0
term_cursor_y: .long 0
term_origin: .long 0
term_cursor_visible: .long 1
term_alt_active: .long 0
term_modes: .long TERM_MODE_WRAP
term_sync_active: .long 0
term_view_offset: .long 0
term_frame_view_offset: .long 0
term_frame_history_count: .long 0
term_last_char: .long 32
term_fg: .long TERM_DEFAULT_FG
term_bg: .long TERM_DEFAULT_BG
term_attr: .long 0
term_wrap: .long 0
term_top: .long 0
term_bottom: .long 0
term_saved_x: .long 0
term_saved_y: .long 0
term_saved_fg: .long TERM_DEFAULT_FG
term_saved_bg: .long TERM_DEFAULT_BG
term_saved_attr: .long 0
term_saved_charset: .long 0
term_saved_wrap: .long 0
term_saved_origin: .long 0
term_saved_g0: .long 0
term_saved_g1: .long 0
term_saved_shift: .long 0
term_saved_link: .long 0
term_saved_underline: .long 0
term_saved_graphics_fg: .long 0
term_saved_underline_raw: .long 0
term_saved_color_source: .long 19
term_main_x: .long 0
term_main_y: .long 0
term_main_fg: .long TERM_DEFAULT_FG
term_main_bg: .long TERM_DEFAULT_BG
term_main_attr: .long 0
term_main_link: .long 0
term_main_underline: .long 0
term_main_graphics_fg: .long 0
term_main_underline_raw: .long 0
term_main_color_source: .long 19
term_main_origin: .long 0
term_alt_origin: .long 0
term_alt_x: .long 0
term_alt_y: .long 0
term_main_wrap: .long 0
term_alt_wrap: .long 0
term_main_top: .long 0
term_main_bottom: .long 0
term_alt_top: .long 0
term_alt_bottom: .long 0
term_main_origin_mode: .long 0
term_alt_origin_mode: .long 0
.global term_alt_switch_mode, term_alt_clear_requested
term_alt_switch_mode: .long 1049
term_alt_clear_requested: .long 0
term_charset: .long 0
term_g0: .long 0
term_g1: .long 0
term_shift: .long 0
term_state: .long 0
term_utf_left: .long 0
term_utf_cp: .long 0
term_utf_min: .long 0
term_csi_count: .long 0
term_csi_private: .long 0
term_csi_invalid: .long 0
term_csi_colon: .long 0
term_osc_len: .long 0
term_osc_overflow: .long 0
term_osc_clipboard: .long 0
term_hist_capacity: .long 0
term_hist_count: .long 0
term_hist_start: .long 0
term_default_fg: .long TERM_DEFAULT_FG
term_default_bg: .long TERM_DEFAULT_BG
term_color_source: .long 19
term_color_word: .long 0x13000000
term_palette:
    ZTTY_DEFAULT_PALETTE
.balign 8
.set term_core_data_size, .-term_core_data_start
term_cells: .quad 0
term_storage: .quad 0
term_screen_bytes: .quad 0
term_hist: .quad 0
term_hist_bytes: .quad 0

.section .bss
.balign 16
term_core_bss_start:
term_dirty: .skip 256
term_title: .skip 256
term_status: .skip 64
term_csi: .skip 128
term_osc: .skip 4096
term_response: .skip 64
term_main_saved_state: .skip 64
term_alt_saved_state: .skip 64
.set term_core_bss_size, .-term_core_bss_start

# Physical storage state, deliberately outside the versioned checkpoint ranges.
# 0=both materialized, 1=primary blank pending, 2=alternate blank pending.
.balign 8
.global term_lazy_colors, term_lazy_screen
term_lazy_colors: .skip 8
term_lazy_screen: .skip 4
.balign 8
.global term_model_generation
# Process-local cache invalidation epoch; never part of a checkpoint.
term_model_generation: .skip 8

.section .text
.global term_init, term_resize, term_reset, term_feed, term_row
.global term_view_row, term_scroll_view
.global term_graphics_history
.global term_mark_all, term_color, term_param, term_decimal, term_put_cp
.global term_clear_cells, term_clear_row, term_clear_history, term_clamp_cursor
.global term_materialize_screen
.global term_set_alt, term_save_cursor, term_restore_cursor
.global term_erase_range, term_lf, term_lf_advance, term_put_sized, term_scroll_up
.global term_scroll_up_history
.global term_clipboard_end
.global term_cell_color_sources, term_set_color_source, term_set_fg_source, term_set_bg_source
.weak clipboard_osc_begin, clipboard_osc_data, clipboard_osc_end

# y -> cell pointer; invalid y returns NULL.
.include "terminal_primary.inc"

term_row:
    cmpl term_rows(%rip), %edi
    jae .Lrow_bad
    movl %edi, %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lrow_index
    subl term_rows(%rip), %eax
.Lrow_index:
    cmpl $0, term_alt_active(%rip)
    jne .Lrow_address
    pushq %rdx
    leaq term_primary_rows(%rip), %rdx
    cmpb $0, (%rdx,%rax)
    popq %rdx
    je .Lprimary_write_physical
.Lrow_address:
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_cells(%rip), %rax
    ret
.Lrow_bad:
    xorl %eax, %eax
    ret

term_view_row:
    cmpl term_rows(%rip), %edi
    jae .Lrow_bad
    cmpl $0, term_alt_active(%rip)
    jne term_row_read
    movl %edi, %eax
    subl term_view_offset(%rip), %eax
    jns .Lview_live
    addl term_hist_count(%rip), %eax
    js .Lrow_bad
    addl term_hist_start(%rip), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lview_hist
    subl term_hist_capacity(%rip), %eax
.Lview_hist:
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    addq term_hist(%rip), %rax
    ret
.Lview_live:
    movl %eax, %edi
    jmp term_row_read

# Native mouse selection owns complete cells. A hit on a wide-cell continuation
# snaps to its lead without changing application mouse-report coordinates.
# edi=linear visible index -> eax=lead index; invalid/orphan indices unchanged.
.pushsection .ztty.optional_text.selection,"ax",@progbits
.global term_view_cell_start
term_view_cell_start:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    mov term_cols(%rip),%ecx
    test %ecx,%ecx
    jz .Lview_cell_done
    mov %edi,%eax
    xor %edx,%edx
    div %ecx
    test %edx,%edx
    jz .Lview_cell_done
    cmp term_rows(%rip),%eax
    jae .Lview_cell_done
    mov %edx,%r12d
    mov %eax,%edi
    call term_view_row
    test %rax,%rax
    jz .Lview_cell_done
    imul $TERM_CELL_SIZE,%r12,%r12
    cmpb $0,TERM_CELL_WIDTH(%rax,%r12)
    jne .Lview_cell_done
    cmpb $2,TERM_CELL_WIDTH-TERM_CELL_SIZE(%rax,%r12)
    jne .Lview_cell_done
    dec %ebx
.Lview_cell_done:
    mov %ebx,%eax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.popsection

# Flattened broker frames retain source coordinates for image anchors while
# their text rows are already materialized at viewport positions.
term_graphics_history:
    movl term_view_offset(%rip), %eax
    addl term_frame_view_offset(%rip), %eax
    ret

term_scroll_view:
    cmpl $0, term_alt_active(%rip)
    jne .Lscroll_view_done
    movslq term_view_offset(%rip), %rax
    addq %rdi, %rax
    jns .Lscroll_view_max
    xorl %eax, %eax
.Lscroll_view_max:
    movl term_hist_count(%rip), %edx
    cmpq %rdx, %rax
    cmovaq %rdx, %rax
    movl %eax, term_view_offset(%rip)
    incq term_model_generation(%rip)
    jmp term_mark_all
.Lscroll_view_done:
    ret

term_mark_all:
    leaq term_dirty(%rip), %rdi
    movl term_rows(%rip), %ecx
    movb $1, %al
    rep stosb
    ret

# Fill count cells using current erase colors. The caller bounds the range.
term_clear_cells:
    movq term_fg(%rip), %rdx
    movl term_color_word(%rip), %eax
    orl $0x10000, %eax
    testq %rsi, %rsi
    jz .Lclear_cells_done
    cmpq $4, %rsi
    jb .Lclear_cells_loop
    # Two cells are48 bytes. Build three16-byte vectors once, then erase
    # whole pairs with three stores. Short boundary repairs stay scalar.
    movq %rdx, %xmm1
    pslldq $4, %xmm1
    movd %eax, %xmm2
    pslldq $12, %xmm2
    por %xmm2, %xmm1
    movdqa %xmm1, %xmm0
    pslldq $8, %xmm0
    movl $32, %ecx
    movd %ecx, %xmm3
    por %xmm3, %xmm0
    movdqa %xmm1, %xmm2
    psrldq $8, %xmm2
    pslldq $8, %xmm3
    por %xmm3, %xmm2
.Lclear_cells_pairs:
    movdqu %xmm0, (%rdi)
    movdqu %xmm2, 16(%rdi)
    movdqu %xmm1, 32(%rdi)
    addq $48, %rdi
    subq $2, %rsi
    cmpq $2, %rsi
    jae .Lclear_cells_pairs
    testq %rsi, %rsi
    jz .Lclear_cells_done
.Lclear_cells_loop:
    movq $32, 0(%rdi)
    movl $0, 8(%rdi)
    movq %rdx, 12(%rdi)
    movl %eax, 20(%rdi)
    addq $24, %rdi
    decq %rsi
    jnz .Lclear_cells_loop
.Lclear_cells_done:
    ret

# Materialize the canonical blank omitted by a visible-frame import. The RGB
# pair belongs to that imported model, not the current erase rendition.
# Preserve rdi/rsi/rdx for the guarded model operations; no allocation can fail.
term_materialize_screen:
    movl term_lazy_screen(%rip), %eax
    testl %eax, %eax
    jz .Lmaterialize_done
    decl %eax
    imulq term_screen_bytes(%rip), %rax
    addq term_storage(%rip), %rax
    movq term_lazy_colors(%rip), %r8
    movl term_cols(%rip), %ecx
    imull term_rows(%rip), %ecx
.Lmaterialize_cells:
    movq $32, (%rax)
    movl $0, 8(%rax)
    movq %r8, 12(%rax)
    movl $0x13010000, 20(%rax)
    addq $24, %rax
    decl %ecx
    jnz .Lmaterialize_cells
    cmpl $1, term_lazy_screen(%rip)
    jne .Lmaterialize_sidecar_ready
    pushq %rdi
    leaq term_primary_rows(%rip), %rdi
    movl $32, %ecx
    movabsq $0x0101010101010101, %rax
    rep stosq
    movl $1, term_primary_dense(%rip)
    popq %rdi
.Lmaterialize_sidecar_ready:
    movl $0, term_lazy_screen(%rip)
    xorl %eax, %eax
.Lmaterialize_done:
    ret

term_clear_row:
    cmpl term_rows(%rip), %edi
    jae .Lrow_bad
    pushq %rbx
    movl %edi, %ebx
    xorl %esi, %esi
    call term_set_row_wrap
    xorl %edi, %edi
    movl %ebx, %esi
    movl term_cols(%rip), %edx
    movl $1, %ecx
    call term_notify_write
    movl %ebx, %edi
    call term_row_for_erase
    testq %rax, %rax
    jz .Lclear_row_dirty
    movq %rax, %rdi
    movl term_cols(%rip), %esi
    call term_clear_cells
.Lclear_row_dirty:
    leaq term_dirty(%rip), %rax
    movb $1, (%rax,%rbx)
.Lclear_row_done:
    popq %rbx
    ret

term_init:
    pushq %rbx
    call term_resize
    testq %rax, %rax
    jnz .Linit_done
    call term_reset
    xorl %eax, %eax
.Linit_done:
    popq %rbx
    ret

# Allocate both screens before touching the old state; resize retains cells.
term_resize:
    testl %edi, %edi
    jle .Lresize_invalid
    cmpl $512, %edi
    ja .Lresize_invalid
    testl %esi, %esi
    jle .Lresize_invalid
    cmpl $256, %esi
    ja .Lresize_invalid
    cmpq $0, term_storage(%rip)
    je .Lresize_allocate_initial
    cmpl term_cols(%rip), %edi
    jne term_reflow_resize
    cmpl term_rows(%rip), %esi
    jne term_reflow_resize
    xorl %eax, %eax
    ret
.Lresize_allocate_initial:
    pushq %rbp
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8, %rsp
    movl %edi, %r12d
    movl %esi, %r13d
    movl %edi, %r14d
    imulq %rsi, %r14
    imulq $24, %r14, %r14
    leaq (%r14,%r14), %rsi
    xorl %edi, %edi
    movl $3, %edx
    movl $0x22, %r10d
    movq $-1, %r8
    xorl %r9d, %r9d
    movl $9, %eax
    syscall
    cmpq $-4095, %rax
    jae .Lresize_exit
    movq %rax, %r15
    # Keep the new primary sparse only for an exact default erase rendition.
    leaq (%rax,%r14), %rdi
    movl %r12d, %esi
    imulq %r13, %rsi
    call term_clear_cells
    xorl %ebx, %ebx
    cmpl $0x13000000, term_color_word(%rip)
    jne .Lresize_initial_dense
    movq term_fg(%rip), %rax
    cmpq term_default_fg(%rip), %rax
    je .Lresize_initial_ready
.Lresize_initial_dense:
    movq %r15, %rdi
    movl %r12d, %esi
    imulq %r13, %rsi
    call term_clear_cells
    movl $1, %ebx
.Lresize_initial_ready:
    cmpq $0, term_storage(%rip)
    je .Lresize_install
    movl term_origin(%rip), %eax
    cmpl $0, term_alt_active(%rip)
    jne .Lresize_alt_origin
    movl %eax, term_main_origin(%rip)
    jmp .Lresize_copy_start
.Lresize_alt_origin:
    movl %eax, term_alt_origin(%rip)
.Lresize_copy_start:
    xorl %ebx, %ebx
.Lresize_screen:
    xorl %ebp, %ebp
.Lresize_row:
    cmpl %r13d, %ebp
    jae .Lresize_next_screen
    cmpl term_rows(%rip), %ebp
    jae .Lresize_next_screen
    movl term_main_origin(%rip), %eax
    testl %ebx, %ebx
    jz .Lresize_source_row
    movl term_alt_origin(%rip), %eax
.Lresize_source_row:
    addl %ebp, %eax
    cmpl term_rows(%rip), %eax
    jb .Lresize_source_offset
    subl term_rows(%rip), %eax
.Lresize_source_offset:
    imull term_cols(%rip), %eax
    imulq $24, %rax, %rax
    movq term_screen_bytes(%rip), %rsi
    imulq %rbx, %rsi
    addq %rax, %rsi
    addq term_storage(%rip), %rsi
    movl %ebp, %eax
    imulq %r12, %rax
    imulq $24, %rax, %rdi
    movq %r14, %rax
    imulq %rbx, %rax
    addq %rax, %rdi
    addq %r15, %rdi
    movl term_cols(%rip), %ecx
    cmpl %r12d, %ecx
    cmoval %r12d, %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    # A narrowed row must not end in an orphan wide-character head.
    movl %ebp, %eax
    imulq %r12, %rax
    addq %r12, %rax
    imulq $24, %rax, %rdi
    addq %r15, %rdi
    movq %r14, %rax
    imulq %rbx, %rax
    addq %rax, %rdi
    subq $24, %rdi
    cmpb $2, 22(%rdi)
    jne .Lresize_row_next
    movl $32, (%rdi)
    movl $0, 4(%rdi)
    movl $0, 8(%rdi)
    movb $1, 22(%rdi)
.Lresize_row_next:
    incl %ebp
    jmp .Lresize_row
.Lresize_next_screen:
    incl %ebx
    cmpl $2, %ebx
    jb .Lresize_screen
    movq term_storage(%rip), %rdi
    movq term_screen_bytes(%rip), %rsi
    addq %rsi, %rsi
    movl $11, %eax
    syscall
.Lresize_install:
    movq %r15, term_storage(%rip)
    movl $0, term_lazy_screen(%rip)
    incq term_model_generation(%rip)
    movq %r14, term_screen_bytes(%rip)
    cmpl $0, term_alt_active(%rip)
    je .Lresize_active
    addq %r14, %r15
.Lresize_active:
    movq %r15, term_cells(%rip)
    movl %r12d, term_cols(%rip)
    movl %r13d, term_rows(%rip)
    movl $0, term_origin(%rip)
    movl $0, term_main_origin(%rip)
    movl $0, term_alt_origin(%rip)
    movl $0, term_top(%rip)
    movl %r13d, %eax
    decl %eax
    movl %eax, term_bottom(%rip)
    cmpl %eax, term_cursor_y(%rip)
    jbe .Lresize_x
    movl %eax, term_cursor_y(%rip)
.Lresize_x:
    movl %r12d, %eax
    decl %eax
    cmpl %eax, term_cursor_x(%rip)
    jbe .Lresize_finish
    movl %eax, term_cursor_x(%rip)
.Lresize_finish:
    call term_primary_reset
    testl %ebx, %ebx
    jz .Lresize_primary_ready
    call term_primary_mark_all
.Lresize_primary_ready:
    movl $0, term_wrap(%rip)
    call term_clear_history
    call term_mark_all
    xorl %eax, %eax
.Lresize_exit:
    addq $8, %rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    popq %rbp
    ret
.Lresize_invalid:
    movq $-22, %rax
    ret

term_clear_history:
    movq term_hist(%rip), %rdi
    testq %rdi, %rdi
    jz .Lhistory_cleared
    movq term_hist_bytes(%rip), %rsi
    movl $11, %eax
    syscall
.Lhistory_cleared:
    movq $0, term_hist(%rip)
    movq $0, term_hist_bytes(%rip)
    movq $0, term_hist_wraps(%rip)
    movl $0, term_hist_capacity(%rip)
    movl $0, term_hist_count(%rip)
    movl $0, term_hist_start(%rip)
    movl $0, term_view_offset(%rip)
    incq term_model_generation(%rip)
    ret

term_reset:
    pushq %rbx
    movl $1, %edi
    xorl %esi, %esi
    call term_clipboard_end
    call term_protocol_reset
    call term_grapheme_reset
    call term_reflow_reset
    movl $0, term_frame_view_offset(%rip)
    movl $0, term_frame_history_count(%rip)
    movl $0, term_main_x(%rip)
    movl $0, term_main_y(%rip)
    movq term_default_fg(%rip), %rax
    movq %rax, term_main_fg(%rip)
    movl $0, term_main_attr(%rip)
    movl $0, term_main_link(%rip)
    movl $0, term_main_underline(%rip)
    movl $0, term_main_graphics_fg(%rip)
    movl $0, term_main_underline_raw(%rip)
    movl $19, term_main_color_source(%rip)
    movl $19, term_color_source(%rip)
    movl $0x13000000, term_color_word(%rip)
    movl $32, term_last_char(%rip)
    movl $0, term_alt_x(%rip)
    movl $0, term_alt_y(%rip)
    movl $0, term_main_wrap(%rip)
    movl $0, term_alt_wrap(%rip)
    movl $0, term_main_top(%rip)
    movl $0, term_alt_top(%rip)
    movl $0, term_main_origin_mode(%rip)
    movl $0, term_alt_origin_mode(%rip)
    movl $0, term_cursor_x(%rip)
    movl $0, term_cursor_y(%rip)
    movl $0, term_saved_x(%rip)
    movl $0, term_saved_y(%rip)
    movl $0, term_origin(%rip)
    movl $0, term_main_origin(%rip)
    movl $0, term_alt_origin(%rip)
    movl $0, term_alt_active(%rip)
    movl $TERM_MODE_WRAP, term_modes(%rip)
    movl $1, term_cursor_visible(%rip)
    movl $0, term_sync_active(%rip)
    movl $0, term_state(%rip)
    movl $0, term_utf_left(%rip)
    movl $0, term_wrap(%rip)
    movl $0, term_charset(%rip)
    movl $0, term_g0(%rip)
    movl $0, term_g1(%rip)
    movl $0, term_shift(%rip)
    movl $0, term_top(%rip)
    movl term_rows(%rip), %eax
    decl %eax
    movl %eax, term_bottom(%rip)
    movl %eax, term_main_bottom(%rip)
    movl %eax, term_alt_bottom(%rip)
    movq term_default_fg(%rip), %rax
    movq %rax, term_fg(%rip)
    movl $0, term_attr(%rip)
    movq %rax, term_saved_fg(%rip)
    movl $0, term_saved_attr(%rip)
    movl $0, term_saved_charset(%rip)
    movl $0, term_saved_wrap(%rip)
    movl $0, term_saved_origin(%rip)
    movl $0, term_saved_g0(%rip)
    movl $0, term_saved_g1(%rip)
    movl $0, term_saved_shift(%rip)
    movl $0, term_saved_link(%rip)
    movl $0, term_saved_underline(%rip)
    movl $0, term_saved_graphics_fg(%rip)
    movl $0, term_saved_underline_raw(%rip)
    movl $19, term_saved_color_source(%rip)
    leaq term_saved_x(%rip), %rsi
    leaq term_main_saved_state(%rip), %rdi
    movl $8, %ecx
    rep movsq
    leaq term_saved_x(%rip), %rsi
    leaq term_alt_saved_state(%rip), %rdi
    movl $8, %ecx
    rep movsq
    movb $0, term_title(%rip)
    movb $0, term_status(%rip)
    movq term_storage(%rip), %rdi
    movq %rdi, term_cells(%rip)
    addq term_screen_bytes(%rip), %rdi
    movl term_cols(%rip), %esi
    imull term_rows(%rip), %esi
    call term_clear_cells
    call term_primary_reset
    movl $0, term_lazy_screen(%rip)
    incq term_model_generation(%rip)
    call term_clear_history
    call term_mark_all
    popq %rbx
    ret

# Save a row of main-screen history. Lazy allocation is bounded to 8 MiB.
term_history_push:
    cmpl $0, term_alt_active(%rip)
    jne .Lhist_done
    pushq %rbx
    incq term_primary_line(%rip)
    call term_history_ensure
    testq %rax, %rax
    jnz .Lhist_pop
    cmpl $0, term_hist_capacity(%rip)
    je .Lhist_pop
.Lhist_allocated:
    movl term_hist_count(%rip), %ebx
    cmpl term_hist_capacity(%rip), %ebx
    jb .Lhist_append
    movl term_hist_start(%rip), %ebx
    leal 1(%rbx), %eax
    cmpl term_hist_capacity(%rip), %eax
    jb .Lhist_start_valid
    xorl %eax, %eax
.Lhist_start_valid:
    movl %eax, term_hist_start(%rip)
    jmp .Lhist_copy
.Lhist_append:
    incl term_hist_count(%rip)
    addl term_hist_start(%rip), %ebx
    cmpl term_hist_capacity(%rip), %ebx
    jb .Lhist_copy
    subl term_hist_capacity(%rip), %ebx
.Lhist_copy:
    xorl %edi, %edi
    call term_row_wrap_columns
    movq term_hist_wraps(%rip), %rdx
    movw %ax, (%rdx,%rbx,2)
    xorl %edi, %edi
    call term_row_read
    movq %rax, %rsi
    movl %ebx, %edi
    imull term_cols(%rip), %edi
    imulq $24, %rdi, %rdi
    addq term_hist(%rip), %rdi
    movl term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    cmpl $0, term_view_offset(%rip)
    je .Lhist_pop
    movl term_view_offset(%rip), %eax
    incl %eax
    cmpl term_hist_count(%rip), %eax
    jbe .Lhist_view
    movl term_hist_count(%rip), %eax
.Lhist_view:
    movl %eax, term_view_offset(%rip)
.Lhist_pop:
    popq %rbx
.Lhist_done:
    ret

# Scroll current margins upward by one row. Full-screen scrolling rotates.
term_scroll_up:
    movl $0, term_scroll_history(%rip)
    jmp .Lscroll_up_entry
term_scroll_up_history:
    movl $1, term_scroll_history(%rip)
.Lscroll_up_entry:
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movl $1, %edi
    call term_wrap_scroll
    cmpl $0, term_top(%rip)
    jne .Lscroll_up_partial
    movl term_rows(%rip), %eax
    decl %eax
    cmpl term_bottom(%rip), %eax
    jne .Lscroll_up_partial
    cmpl $0, term_scroll_history(%rip)
    je .Lscroll_up_rotate
    call term_history_push
.Lscroll_up_rotate:
    movl term_origin(%rip), %eax
    incl %eax
    cmpl term_rows(%rip), %eax
    jb .Lscroll_up_origin
    xorl %eax, %eax
.Lscroll_up_origin:
    movl %eax, term_origin(%rip)
    jmp .Lscroll_up_clear
.Lscroll_up_partial:
    call term_primary_materialize_active
    # A region that does not cross the physical ring boundary is one move.
    movl term_top(%rip), %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lscroll_up_physical
    subl term_rows(%rip), %eax
.Lscroll_up_physical:
    movl term_bottom(%rip), %edx
    subl term_top(%rip), %edx
    addl %edx, %eax
    cmpl term_rows(%rip), %eax
    jae .Lscroll_up_fragmented
    movl term_top(%rip), %edi
    call term_row
    movq %rax, %rdi
    movl term_cols(%rip), %ecx
    imulq $24, %rcx, %rcx
    leaq (%rax,%rcx), %rsi
    movl term_bottom(%rip), %ecx
    subl term_top(%rip), %ecx
    imull term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    jmp .Lscroll_up_clear
.Lscroll_up_fragmented:
    movl term_top(%rip), %ebx
.Lscroll_up_rows:
    cmpl term_bottom(%rip), %ebx
    jae .Lscroll_up_clear
    movl %ebx, %edi
    call term_row
    movq %rax, %r12
    leal 1(%rbx), %edi
    call term_row
    movq %rax, %rsi
    movq %r12, %rdi
    movl term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    incl %ebx
    jmp .Lscroll_up_rows
.Lscroll_up_clear:
    movl term_bottom(%rip), %edi
    call term_clear_row
    call term_mark_all
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret

term_scroll_down:
    movl $0, term_scroll_history(%rip)
    pushq %rbx
    pushq %r12
    subq $8, %rsp
    movl $-1, %edi
    call term_wrap_scroll
    call term_primary_materialize_active
    movl term_top(%rip), %eax
    addl term_origin(%rip), %eax
    cmpl term_rows(%rip), %eax
    jb .Lscroll_down_physical
    subl term_rows(%rip), %eax
.Lscroll_down_physical:
    movl term_bottom(%rip), %edx
    subl term_top(%rip), %edx
    addl %edx, %eax
    cmpl term_rows(%rip), %eax
    jae .Lscroll_down_fragmented
    movl term_bottom(%rip), %edi
    call term_row
    movl term_cols(%rip), %ecx
    imulq $24, %rcx, %rcx
    leaq -8(%rax,%rcx), %rdi
    leaq -8(%rax), %rsi
    movl term_bottom(%rip), %ecx
    subl term_top(%rip), %ecx
    imull term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    std
    rep movsq
    cld
    jmp .Lscroll_down_clear
.Lscroll_down_fragmented:
    movl term_bottom(%rip), %ebx
.Lscroll_down_rows:
    cmpl term_top(%rip), %ebx
    jbe .Lscroll_down_clear
    movl %ebx, %edi
    call term_row
    movq %rax, %r12
    leal -1(%rbx), %edi
    call term_row
    movq %rax, %rsi
    movq %r12, %rdi
    movl term_cols(%rip), %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    decl %ebx
    jmp .Lscroll_down_rows
.Lscroll_down_clear:
    movl term_top(%rip), %edi
    call term_clear_row
    call term_mark_all
    addq $8, %rsp
    popq %r12
    popq %rbx
    ret

term_lf:
    subq $8, %rsp
    movl term_cursor_y(%rip), %edi
    xorl %esi, %esi
    call term_set_row_wrap
    addq $8, %rsp
term_lf_advance:
    movl $0, term_wrap(%rip)
    testl $TERM_MODE_NEWLINE, term_modes(%rip)
    jz .Llf_position
    movl $0, term_cursor_x(%rip)
.Llf_position:
    movl term_cursor_y(%rip), %eax
    cmpl term_bottom(%rip), %eax
    je term_scroll_up_history
    incl %eax
    cmpl term_rows(%rip), %eax
    jae .Llf_done
    movl %eax, term_cursor_y(%rip)
.Llf_done:
    ret

term_reverse_index:
    movl $0, term_wrap(%rip)
    movl term_cursor_y(%rip), %eax
    cmpl term_top(%rip), %eax
    je term_scroll_down
    testl %eax, %eax
    jz .Llf_done
    decl %eax
    movl %eax, term_cursor_y(%rip)
    ret

# Repair a row after shifts, erases or narrow overwrites.
term_repair_row:
    pushq %rbx
    movl %edi, %ebx
    call term_row
    testq %rax, %rax
    jz .Lrepair_done
    movq %rax, %rdi
    movl term_cols(%rip), %ecx
    xorl %edx, %edx
.Lrepair_loop:
    movzbl 22(%rdi), %eax
    cmpl $2, %eax
    je .Lrepair_wide
    testl %eax, %eax
    jnz .Lrepair_regular
    testl %edx, %edx
    jnz .Lrepair_regular
    movq $32, (%rdi)
    movl $0, 8(%rdi)
    movb $1, 22(%rdi)
.Lrepair_regular:
    xorl %edx, %edx
    jmp .Lrepair_next
.Lrepair_wide:
    cmpl $1, %ecx
    jbe .Lrepair_bad_wide
    cmpb $0, 46(%rdi)
    jne .Lrepair_bad_wide
    movl $1, %edx
    jmp .Lrepair_next
.Lrepair_bad_wide:
    movq $32, (%rdi)
    movl $0, 8(%rdi)
    movb $1, 22(%rdi)
    xorl %edx, %edx
.Lrepair_next:
    addq $24, %rdi
    decl %ecx
    jnz .Lrepair_loop
    leaq term_dirty(%rip), %rax
    movb $1, (%rax,%rbx)
.Lrepair_done:
    popq %rbx
    ret

# cp -> width. Combining, variation and common East Asian ranges.
term_width:
    jmp term_unicode_width

# Printable codepoint slow path; protects wide-cell boundaries.
term_put_cp:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movl %edi, %r12d
    call term_grapheme_extend
    testl %eax, %eax
    jnz .Lput_done
    movl %edx, %r13d
.Lput_sized_body:
    movl %r13d, %eax
    testl %eax, %eax
    jz .Lput_done
    cmpl $0, term_wrap(%rip)
    je .Lput_space
    testl $TERM_MODE_WRAP, term_modes(%rip)
    jz .Lput_space
    movl term_cols(%rip), %edi
    call term_soft_wrap
.Lput_space:
    movl $0, term_wrap(%rip)
    cmpl $2, %r13d
    jne .Lput_insert
    cmpl $1, term_cols(%rip)
    jne .Lput_wide_fit
    testl $TERM_MODE_WRAP, term_modes(%rip)
    jnz .Lput_single_column
    movl $0xfffd, %r12d
.Lput_single_column:
    movl $1, %r13d
    jmp .Lput_insert
.Lput_wide_fit:
    movl term_cursor_x(%rip), %eax
    incl %eax
    cmpl term_cols(%rip), %eax
    jb .Lput_insert
    testl $TERM_MODE_WRAP, term_modes(%rip)
    jz .Lput_wide_replace
    movl term_cursor_x(%rip), %edi
    movl term_cols(%rip), %esi
    call term_erase_range
    movl term_cols(%rip), %edi
    decl %edi
    call term_soft_wrap
    jmp .Lput_insert
.Lput_wide_replace:
    movl $0xfffd, %r12d
    movl $1, %r13d
.Lput_insert:
    testl $TERM_MODE_INSERT, term_modes(%rip)
    jz .Lput_address
    movl %r13d, %edi
    call term_insert_chars
.Lput_address:
    movl term_cursor_y(%rip), %edi
    call term_row
    movq %rax, %rbx
    movl term_cursor_x(%rip), %eax
    imulq $24, %rax, %rax
    addq %rax, %rbx
    cmpb $0, 22(%rbx)
    jne .Lput_write
    cmpl $0, term_cursor_x(%rip)
    je .Lput_write
    leaq -24(%rbx), %rdi
    movl $1, %esi
    call term_clear_cells
.Lput_write:
    movl term_cursor_x(%rip), %edi
    leal (%rdi,%r13), %esi
    xorl %edx, %edx
    call term_note_span
    movl %r12d, term_last_char(%rip)
    movl %r12d, (%rbx)
    movq $0, 4(%rbx)
    movq term_fg(%rip), %rax
    movq %rax, 12(%rbx)
    cmpl $0x10eeee, %r12d
    jne .Lput_regular_color
    movl term_graphics_fg(%rip), %eax
    movl %eax, 12(%rbx)
.Lput_regular_color:
    movl term_color_word(%rip), %eax
    cmpl $0x10eeee, %r12d
    jne .Lput_color_source_ready
    movl term_color_source(%rip), %eax
    xorl %edx, %edx
    movl $18, %ecx
    divl %ecx
    movl %edx, %eax
    shll $24, %eax
.Lput_color_source_ready:
    orl term_attr(%rip), %eax
    movl %eax, 20(%rbx)
    movb %r13b, 22(%rbx)
    cmpl $2, %r13d
    jne .Lput_advance
    movq $0, 24(%rbx)
    movl $0, 32(%rbx)
    movq term_fg(%rip), %rax
    movq %rax, 36(%rbx)
    movl term_color_word(%rip), %eax
    movl %eax, 44(%rbx)
.Lput_advance:
    # Only the far boundary can retain an orphaned old wide-cell tail.
    movl term_cursor_x(%rip), %eax
    addl %r13d, %eax
    cmpl term_cols(%rip), %eax
    jae .Lput_dirty
    imulq $24, %r13, %rax
    leaq (%rbx,%rax), %rdi
    cmpb $0, 22(%rdi)
    jne .Lput_dirty
    movl $1, %esi
    call term_clear_cells
.Lput_dirty:
    movq %rbx, %rdi
    call term_grapheme_store
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
    movl term_cursor_x(%rip), %eax
    addl %r13d, %eax
    cmpl term_cols(%rip), %eax
    jb .Lput_cursor
    movl term_cols(%rip), %eax
    decl %eax
    xorl %edx, %edx
    testl $TERM_MODE_WRAP, term_modes(%rip)
    setne %dl
    movl %edx, term_wrap(%rip)
.Lput_cursor:
    movl %eax, term_cursor_x(%rip)
    jmp .Lput_done
.Lput_combining:
    movl term_cursor_x(%rip), %r14d
    cmpl $0, term_wrap(%rip)
    jne .Lput_comb_row
    testl %r14d, %r14d
    jz .Lput_done
    decl %r14d
.Lput_comb_row:
    movl term_cursor_y(%rip), %edi
    call term_row
    imulq $24, %r14, %r14
    addq %r14, %rax
    cmpb $0, 22(%rax)
    jne .Lput_comb_store
    testl %r14d, %r14d
    jz .Lput_done
    subq $24, %rax
.Lput_comb_store:
    cmpl $0, 4(%rax)
    jne .Lput_comb_second
    movl %r12d, 4(%rax)
    jmp .Lput_comb_dirty
.Lput_comb_second:
    movl %r12d, 8(%rax)
.Lput_comb_dirty:
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
.Lput_done:
    movq %rbx, %rax
    addq $8, %rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

# Internal width override used when an existing cluster changes presentation.
term_put_sized:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8, %rsp
    movl %edi, %r12d
    movl %esi, %r13d
    jmp .Lput_sized_body

# ASCII run fast path: row-level state checks and direct cell stores.
term_print_ascii:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %r12
    movq %rsi, %r13
    testq %r13, %r13
    jz .Lascii_done
    cmpl $0, term_grapheme_valid(%rip)
    je .Lascii_next
    movzbl (%r12), %edi
    call term_grapheme_extend
    testl %eax, %eax
    jz .Lascii_next
    incq %r12
    decq %r13
.Lascii_next:
    testq %r13, %r13
    jz .Lascii_done
    cmpl $0, term_charset(%rip)
    jne .Lascii_slow
    testl $TERM_MODE_INSERT, term_modes(%rip)
    jnz .Lascii_slow
    testl $TERM_MODE_WRAP, term_modes(%rip)
    jz .Lascii_slow
    movl term_active_link(%rip), %eax
    orl term_underline_color(%rip), %eax
    jnz .Lascii_slow
    cmpl $0, term_wrap(%rip)
    je .Lascii_address
    testl $TERM_MODE_WRAP, term_modes(%rip)
    jz .Lascii_no_wrap
    movl term_cols(%rip), %edi
    call term_soft_wrap
    jmp .Lascii_address
.Lascii_no_wrap:
    movzbl (%r12), %edi
    call term_put_cp
    incq %r12
    decq %r13
    jmp .Lascii_next
.Lascii_address:
    movl $0, term_wrap(%rip)
    movl term_cursor_y(%rip), %edi
    call term_row
    movq %rax, %rbx
    movl term_cursor_x(%rip), %eax
    imulq $24, %rax, %rax
    addq %rax, %rbx
    cmpb $0, 22(%rbx)
    jne .Lascii_count
    cmpl $0, term_cursor_x(%rip)
    je .Lascii_count
    leaq -24(%rbx), %rdi
    movl $1, %esi
    call term_clear_cells
.Lascii_count:
    movl term_cols(%rip), %r14d
    subl term_cursor_x(%rip), %r14d
    cmpq %r13, %r14
    cmovaq %r13, %r14
    movl term_cursor_x(%rip), %edi
    leal (%rdi,%r14), %esi
    xorl %edx, %edx
    call term_note_span
    movq %r14, %r15
    movq term_fg(%rip), %rdx
    movl term_attr(%rip), %r8d
    orl term_color_word(%rip), %r8d
    orl $0x10000, %r8d
    # Store each 24-byte cell as three naturally aligned qwords. The
    # two metadata words stay constant for this run, including provenance.
    movq %rdx, %r9
    shlq $32, %r9
    movq %rdx, %r10
    shrq $32, %r10
    movq %r8, %r11
    shlq $32, %r11
    orq %r11, %r10
.Lascii_fill:
    movzbl (%r12), %eax
    movq %rax, (%rbx)
    movq %r9, 8(%rbx)
    movq %r10, 16(%rbx)
    incq %r12
    addq $24, %rbx
    decq %r15
    jnz .Lascii_fill
    movl %eax, term_last_char(%rip)
    subq %r14, %r13
    addl %r14d, term_cursor_x(%rip)
    movl term_cursor_x(%rip), %eax
    cmpl term_cols(%rip), %eax
    jae .Lascii_dirty
    cmpb $0, 22(%rbx)
    jne .Lascii_dirty
    movq %rbx, %rdi
    movl $1, %esi
    call term_clear_cells
.Lascii_dirty:
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
    movl %eax, %esi
    movl term_cursor_x(%rip), %edi
    decl %edi
    movl %r14d, %edx
    call term_grapheme_ascii
    movl term_cursor_x(%rip), %eax
    cmpl term_cols(%rip), %eax
    jb .Lascii_next
    decl %eax
    movl %eax, term_cursor_x(%rip)
    movl $1, term_wrap(%rip)
    jmp .Lascii_next
.Lascii_slow:
    movzbl (%r12), %edi
    cmpl $0, term_charset(%rip)
    je .Lascii_slow_put
    cmpl $0x60, %edi
    jb .Lascii_slow_put
    cmpl $0x7e, %edi
    ja .Lascii_slow_put
    subl $0x60, %edi
    leaq term_dec_graphics(%rip), %rax
    movl (%rax,%rdi,4), %edi
.Lascii_slow_put:
    call term_put_cp
    incq %r12
    decq %r13
    jmp .Lascii_next
.Lascii_done:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

.section .rodata
.balign 4
term_dec_graphics:
    .long 0x25c6,0x2592,0x2409,0x240c,0x240d,0x240a,0xb0,0xb1
    .long 0x2424,0x240b,0x2518,0x2510,0x250c,0x2514,0x253c,0x23ba
    .long 0x23bb,0x2500,0x23bc,0x23bd,0x251c,0x2524,0x2534,0x252c
    .long 0x2502,0x2264,0x2265,0x3c0,0x2260,0xa3,0xb7

.section .note.GNU-stack,"",@progbits

.section .text
term_save_cursor:
    movl term_cursor_x(%rip), %eax
    movl %eax, term_saved_x(%rip)
    movl term_cursor_y(%rip), %eax
    movl %eax, term_saved_y(%rip)
    movl term_fg(%rip), %eax
    movl %eax, term_saved_fg(%rip)
    movl term_bg(%rip), %eax
    movl %eax, term_saved_bg(%rip)
    movl term_attr(%rip), %eax
    movl %eax, term_saved_attr(%rip)
    movl term_charset(%rip), %eax
    movl %eax, term_saved_charset(%rip)
    movl term_wrap(%rip), %eax
    movl %eax, term_saved_wrap(%rip)
    movl term_modes(%rip), %eax
    andl $TERM_MODE_ORIGIN, %eax
    movl %eax, term_saved_origin(%rip)
    movl term_g0(%rip), %eax
    movl %eax, term_saved_g0(%rip)
    movl term_g1(%rip), %eax
    movl %eax, term_saved_g1(%rip)
    movl term_shift(%rip), %eax
    movl %eax, term_saved_shift(%rip)
    movl term_active_link(%rip), %eax
    movl %eax, term_saved_link(%rip)
    movl term_underline_color(%rip), %eax
    movl %eax, term_saved_underline(%rip)
    movl term_graphics_fg(%rip), %eax
    movl %eax, term_saved_graphics_fg(%rip)
    movl term_underline_raw(%rip), %eax
    movl %eax, term_saved_underline_raw(%rip)
    movl term_color_source(%rip), %eax
    movl %eax, term_saved_color_source(%rip)
    ret

term_restore_cursor:
    subq $8, %rsp
    movl term_saved_x(%rip), %eax
    movl %eax, term_cursor_x(%rip)
    movl term_saved_y(%rip), %eax
    movl %eax, term_cursor_y(%rip)
    movl term_saved_fg(%rip), %eax
    movl %eax, term_fg(%rip)
    movl term_saved_bg(%rip), %eax
    movl %eax, term_bg(%rip)
    movl term_saved_attr(%rip), %eax
    movl %eax, term_attr(%rip)
    movl term_saved_charset(%rip), %eax
    movl %eax, term_charset(%rip)
    # Margins may have changed since DECSC. Clamp in the restored mode.
    andl $~TERM_MODE_ORIGIN, term_modes(%rip)
    movl term_saved_origin(%rip), %eax
    orl %eax, term_modes(%rip)
    call term_clamp_cursor
    movl term_saved_wrap(%rip), %eax
    movl %eax, term_wrap(%rip)
    movl term_saved_g0(%rip), %eax
    movl %eax, term_g0(%rip)
    movl term_saved_g1(%rip), %eax
    movl %eax, term_g1(%rip)
    movl term_saved_shift(%rip), %eax
    movl %eax, term_shift(%rip)
    movl term_saved_link(%rip), %eax
    movl %eax, term_active_link(%rip)
    movl term_saved_underline(%rip), %eax
    movl %eax, term_underline_color(%rip)
    movl term_saved_graphics_fg(%rip), %eax
    movl %eax, term_graphics_fg(%rip)
    movl term_saved_underline_raw(%rip), %eax
    movl %eax, term_underline_raw(%rip)
    movl term_saved_color_source(%rip), %edi
    call term_set_color_source
    addq $8, %rsp
    ret

# edi != 0 selects the scrolling region's home row. Both DECOM and
# DECSTBM cancel a pending right-margin wrap when they home the cursor.
term_home_cursor:
    xorl %eax, %eax
    movl %eax, term_cursor_x(%rip)
    movl %eax, term_wrap(%rip)
    testl %edi, %edi
    cmovnel term_top(%rip), %eax
    movl %eax, term_cursor_y(%rip)
    ret

term_clamp_cursor:
    movl $0, term_wrap(%rip)
    movl term_cols(%rip), %eax
    decl %eax
    cmpl %eax, term_cursor_x(%rip)
    jbe .Lclamp_y
    movl %eax, term_cursor_x(%rip)
.Lclamp_y:
    movl term_rows(%rip), %eax
    decl %eax
    testl $TERM_MODE_ORIGIN, term_modes(%rip)
    jz .Lclamp_bottom
    movl term_top(%rip), %eax
    cmpl %eax, term_cursor_y(%rip)
    jb .Lclamp_set_y
    movl term_bottom(%rip), %eax
.Lclamp_bottom:
    cmpl %eax, term_cursor_y(%rip)
    jbe .Lclamp_done
.Lclamp_set_y:
    movl %eax, term_cursor_y(%rip)
.Lclamp_done:
    jmp term_mark_all

term_insert_chars:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r12d
    movl term_cols(%rip), %eax
    subl term_cursor_x(%rip), %eax
    cmpl %eax, %r12d
    cmoval %eax, %r12d
    testl %r12d, %r12d
    jz .Linsert_done
    movl term_cursor_x(%rip), %edi
    movl term_cols(%rip), %esi
    movl $1, %edx
    call term_note_span
    movl term_cursor_y(%rip), %edi
    call term_row
    movq %rax, %rbx
    movl term_cols(%rip), %eax
    movl %eax, %ecx
    subl term_cursor_x(%rip), %ecx
    subl %r12d, %ecx
    imulq $24, %rax, %rax
    leaq -8(%rbx,%rax), %rdi
    imulq $24, %r12, %rax
    movq %rdi, %rsi
    subq %rax, %rsi
    leaq (%rcx,%rcx,2), %rcx
    std
    rep movsq
    cld
    movl term_cursor_x(%rip), %eax
    imulq $24, %rax, %rax
    leaq (%rbx,%rax), %rdi
    movl %r12d, %esi
    call term_clear_cells
    movl term_cursor_y(%rip), %edi
    call term_repair_row
.Linsert_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

term_delete_chars:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r12d
    movl term_cols(%rip), %eax
    subl term_cursor_x(%rip), %eax
    cmpl %eax, %r12d
    cmoval %eax, %r12d
    testl %r12d, %r12d
    jz .Ldelete_done
    movl term_cursor_x(%rip), %edi
    movl term_cols(%rip), %esi
    movl $1, %edx
    call term_note_span
    movl term_cursor_y(%rip), %edi
    call term_row
    movq %rax, %rbx
    movl term_cursor_x(%rip), %eax
    imulq $24, %rax, %rax
    leaq (%rbx,%rax), %rdi
    imulq $24, %r12, %rax
    leaq (%rdi,%rax), %rsi
    movl term_cols(%rip), %ecx
    subl term_cursor_x(%rip), %ecx
    subl %r12d, %ecx
    leaq (%rcx,%rcx,2), %rcx
    rep movsq
    movl %r12d, %esi
    call term_clear_cells
    movl term_cursor_y(%rip), %edi
    call term_repair_row
.Ldelete_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

# Current row, columns [start,end), with post-erase wide-cell repair.
term_erase_range:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %ebx
    movl %esi, %r12d
    cmpl term_cols(%rip), %r12d
    jbe .Lerase_range_bound
    movl term_cols(%rip), %r12d
.Lerase_range_bound:
    cmpl %r12d, %ebx
    jae .Lerase_range_done
    movl %ebx, %edi
    movl %r12d, %esi
    movl $1, %edx
    call term_note_span
    movl term_cursor_y(%rip), %edi
    call term_row_for_erase
    testq %rax, %rax
    jz .Lerase_range_dirty
    movq %rax, %r13
    imulq $24, %rbx, %rax
    leaq (%r13,%rax), %rdi
    testl %ebx, %ebx
    jz .Lerase_range_fill
    cmpb $0, 22(%rdi)
    jne .Lerase_range_fill
    subq $24, %rdi
    movl $1, %esi
    call term_clear_cells
.Lerase_range_fill:
    movl %r12d, %esi
    subl %ebx, %esi
    call term_clear_cells
    cmpl term_cols(%rip), %r12d
    jae .Lerase_range_dirty
    cmpb $0, 22(%rdi)
    jne .Lerase_range_dirty
    movl $1, %esi
    call term_clear_cells
.Lerase_range_dirty:
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
.Lerase_range_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

term_erase_line:
    cmpl $1, %edi
    je .Lel_start
    cmpl $2, %edi
    je .Lel_all
    testl %edi, %edi
    jnz .Lel_done
    movl term_cursor_x(%rip), %edi
    movl term_cols(%rip), %esi
    jmp term_erase_range
.Lel_start:
    movl term_cursor_x(%rip), %esi
    incl %esi
    xorl %edi, %edi
    jmp term_erase_range
.Lel_all:
    xorl %edi, %edi
    movl term_cols(%rip), %esi
    jmp term_erase_range
.Lel_done:
    ret

term_erase_display:
    pushq %rbx
    cmpl $3, %edi
    je .Led_history
    cmpl $2, %edi
    je .Led_all
    cmpl $1, %edi
    je .Led_before
    testl %edi, %edi
    jnz .Led_done
    call term_erase_line
    movl term_cursor_y(%rip), %ebx
    incl %ebx
    jmp .Led_rows
.Led_before:
    call term_erase_line
    xorl %edi, %edi
    call term_break_before
    xorl %ebx, %ebx
.Led_before_loop:
    cmpl term_cursor_y(%rip), %ebx
    jae .Led_done
    movl %ebx, %edi
    call term_clear_row
    incl %ebx
    jmp .Led_before_loop
.Led_all:
    xorl %edi, %edi
    call term_break_before
    xorl %ebx, %ebx
.Led_rows:
    cmpl term_rows(%rip), %ebx
    jae .Led_done
    movl %ebx, %edi
    call term_clear_row
    incl %ebx
    jmp .Led_rows
.Led_history:
    call term_clear_history
    call term_mark_all
.Led_done:
    popq %rbx
    ret

term_set_alt:
    pushq %rbx
    movl $0, term_alt_clear_requested(%rip)
    cmpl term_alt_active(%rip), %edi
    je .Lalt_done
    call term_materialize_screen
    testl %edi, %edi
    jz .Lalt_leave
    movl $1, %edi
    call term_saved_swap
    movl term_cursor_x(%rip), %eax
    movl %eax, term_main_x(%rip)
    movl term_cursor_y(%rip), %eax
    movl %eax, term_main_y(%rip)
    movl term_origin(%rip), %eax
    movl %eax, term_main_origin(%rip)
    movl term_fg(%rip), %eax
    movl term_wrap(%rip), %edx
    movl %edx, term_main_wrap(%rip)
    movl term_top(%rip), %edx
    movl %edx, term_main_top(%rip)
    movl term_bottom(%rip), %edx
    movl %edx, term_main_bottom(%rip)
    movl term_modes(%rip), %edx
    andl $TERM_MODE_ORIGIN, %edx
    movl %edx, term_main_origin_mode(%rip)
    movl %eax, term_main_fg(%rip)
    movl term_bg(%rip), %eax
    movl %eax, term_main_bg(%rip)
    movl term_attr(%rip), %eax
    movl %eax, term_main_attr(%rip)
    movl term_active_link(%rip), %eax
    movl %eax, term_main_link(%rip)
    movl term_underline_color(%rip), %eax
    movl %eax, term_main_underline(%rip)
    movl term_graphics_fg(%rip), %eax
    movl %eax, term_main_graphics_fg(%rip)
    movl term_underline_raw(%rip), %eax
    movl %eax, term_main_underline_raw(%rip)
    movl term_color_source(%rip), %eax
    movl %eax, term_main_color_source(%rip)
    movq term_storage(%rip), %rax
    addq term_screen_bytes(%rip), %rax
    movq %rax, term_cells(%rip)
    movl $1, term_alt_active(%rip)
    cmpl $1049, term_alt_switch_mode(%rip)
    je .Lalt_enter_clear
    movl term_alt_x(%rip), %eax
    movl %eax, term_cursor_x(%rip)
    movl term_alt_y(%rip), %eax
    movl %eax, term_cursor_y(%rip)
    movl term_alt_origin(%rip), %eax
    movl %eax, term_origin(%rip)
    movl term_alt_wrap(%rip), %eax
    movl %eax, term_wrap(%rip)
    movl term_alt_top(%rip), %eax
    movl %eax, term_top(%rip)
    movl term_alt_bottom(%rip), %eax
    movl %eax, term_bottom(%rip)
    andl $~TERM_MODE_ORIGIN, term_modes(%rip)
    movl term_alt_origin_mode(%rip), %eax
    orl %eax, term_modes(%rip)
    jmp .Lalt_finish
.Lalt_enter_clear:
    movl $1, term_alt_clear_requested(%rip)
    movl $0, term_cursor_x(%rip)
    movl $0, term_cursor_y(%rip)
    movl $0, term_origin(%rip)
    movl $0, term_wrap(%rip)
    movl $0, term_top(%rip)
    movl term_rows(%rip), %edx
    decl %edx
    movl %edx, term_bottom(%rip)
    andl $~TERM_MODE_ORIGIN, term_modes(%rip)
    movq term_cells(%rip), %rax
    movq %rax, %rdi
    movl term_cols(%rip), %esi
    imull term_rows(%rip), %esi
    call term_clear_cells
    jmp .Lalt_finish
.Lalt_leave:
    xorl %edi, %edi
    call term_saved_swap
    cmpl $1047, term_alt_switch_mode(%rip)
    jne .Lalt_leave_save
    movl $1, term_alt_clear_requested(%rip)
    movq term_cells(%rip), %rdi
    movl term_cols(%rip), %esi
    imull term_rows(%rip), %esi
    call term_clear_cells
.Lalt_leave_save:
    movl term_cursor_x(%rip), %eax
    movl %eax, term_alt_x(%rip)
    movl term_cursor_y(%rip), %eax
    movl %eax, term_alt_y(%rip)
    movl term_origin(%rip), %eax
    movl %eax, term_alt_origin(%rip)
    movl term_wrap(%rip), %eax
    movl %eax, term_alt_wrap(%rip)
    movl term_top(%rip), %eax
    movl %eax, term_alt_top(%rip)
    movl term_bottom(%rip), %eax
    movl %eax, term_alt_bottom(%rip)
    movl term_modes(%rip), %eax
    andl $TERM_MODE_ORIGIN, %eax
    movl %eax, term_alt_origin_mode(%rip)
    movq term_storage(%rip), %rax
    movq %rax, term_cells(%rip)
    movl $0, term_alt_active(%rip)
    movl term_main_x(%rip), %eax
    movl %eax, term_cursor_x(%rip)
    movl term_main_y(%rip), %eax
    movl %eax, term_cursor_y(%rip)
    movl term_main_origin(%rip), %eax
    movl %eax, term_origin(%rip)
    movl term_main_wrap(%rip), %eax
    movl %eax, term_wrap(%rip)
    movl term_main_top(%rip), %eax
    movl %eax, term_top(%rip)
    movl term_main_bottom(%rip), %eax
    movl %eax, term_bottom(%rip)
    andl $~TERM_MODE_ORIGIN, term_modes(%rip)
    movl term_main_origin_mode(%rip), %eax
    orl %eax, term_modes(%rip)
    cmpl $1049, term_alt_switch_mode(%rip)
    jne .Lalt_finish
    movl term_main_fg(%rip), %eax
    movl %eax, term_fg(%rip)
    movl term_main_bg(%rip), %eax
    movl %eax, term_bg(%rip)
    movl term_main_attr(%rip), %eax
    movl %eax, term_attr(%rip)
    movl term_main_link(%rip), %eax
    movl %eax, term_active_link(%rip)
    movl term_main_underline(%rip), %eax
    movl %eax, term_underline_color(%rip)
    movl term_main_graphics_fg(%rip), %eax
    movl %eax, term_graphics_fg(%rip)
    movl term_main_underline_raw(%rip), %eax
    movl %eax, term_underline_raw(%rip)
    movl term_main_color_source(%rip), %edi
    call term_set_color_source
.Lalt_finish:
    # Saved screens were already bounded. Preserve their pending wrap state.
    incq term_model_generation(%rip)
    call term_mark_all
    call term_protocol_alt
.Lalt_done:
    popq %rbx
    ret

term_saved_swap:
    leaq term_main_saved_state(%rip), %r8
    leaq term_alt_saved_state(%rip), %r9
    testl %edi, %edi
    jnz .Lsaved_swap_copy
    xchgq %r8, %r9
.Lsaved_swap_copy:
    leaq term_saved_x(%rip), %rsi
    movq %r8, %rdi
    movl $8, %ecx
    rep movsq
    movq %r9, %rsi
    leaq term_saved_x(%rip), %rdi
    movl $8, %ecx
    rep movsq
    ret

# Parameter(index, default): omitted and zero use the supplied default.
term_param:
    movl %esi, %eax
    cmpl term_csi_count(%rip), %edi
    ja .Lparam_done
    leaq term_csi(%rip), %rdx
    movl (%rdx,%rdi,4), %edx
    testl %edx, %edx
    cmovnel %edx, %eax
.Lparam_done:
    ret

term_set_modes:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r12d
    xorl %ebx, %ebx
.Lmodes_loop:
    leaq term_csi(%rip), %rax
    movl (%rax,%rbx,4), %eax
    movl %eax, %edi
    movl %r12d, %esi
    call term_protocol_mode
    testl %eax, %eax
    jnz .Lmodes_next
    leaq term_csi(%rip), %rax
    movl (%rax,%rbx,4), %eax
    cmpl $1, term_csi_private(%rip)
    je .Lmodes_private
    cmpl $4, %eax
    jne .Lmodes_next
    movl $TERM_MODE_INSERT, %r13d
    jmp .Lmodes_bit
.Lmodes_private:
    cmpl $1, %eax
    je .Lmode_cursor
    cmpl $6, %eax
    je .Lmode_origin
    cmpl $7, %eax
    je .Lmode_wrap
    cmpl $25, %eax
    je .Lmode_visible
    cmpl $47, %eax
    je .Lmode_alt
    cmpl $1047, %eax
    je .Lmode_alt
    cmpl $1048, %eax
    je .Lmode_save
    cmpl $1049, %eax
    je .Lmode_alt
    cmpl $1000, %eax
    je .Lmode_mouse_button
    cmpl $1002, %eax
    je .Lmode_mouse_drag
    cmpl $1003, %eax
    je .Lmode_mouse_any
    cmpl $1006, %eax
    je .Lmode_mouse_sgr
    cmpl $2004, %eax
    je .Lmode_paste
    cmpl $2026, %eax
    je .Lmode_sync
    jmp .Lmodes_next
.Lmode_cursor:
    movl $TERM_MODE_APP_CURSOR, %r13d
    jmp .Lmodes_bit
.Lmode_origin:
    movl %r12d, %edi
    call term_home_cursor
    movl $TERM_MODE_ORIGIN, %r13d
    jmp .Lmodes_bit
.Lmode_wrap:
    movl $0, term_wrap(%rip)
    movl $TERM_MODE_WRAP, %r13d
    jmp .Lmodes_bit
.Lmode_visible:
    movl %r12d, term_cursor_visible(%rip)
    call term_mark_all
    jmp .Lmodes_next
.Lmode_alt:
    movl %eax, term_alt_switch_mode(%rip)
    movl %r12d, %edi
    call term_set_alt
    jmp .Lmodes_next
.Lmode_save:
    testl %r12d, %r12d
    jz .Lmode_restore
    call term_save_cursor
    jmp .Lmodes_next
.Lmode_restore:
    call term_restore_cursor
    jmp .Lmodes_next
.Lmode_mouse_button:
    movl $TERM_MODE_MOUSE_BUTTON, %r13d
    jmp .Lmodes_bit
.Lmode_mouse_drag:
    movl $TERM_MODE_MOUSE_DRAG, %r13d
    jmp .Lmodes_bit
.Lmode_mouse_any:
    movl $TERM_MODE_MOUSE_ANY, %r13d
    jmp .Lmodes_bit
.Lmode_mouse_sgr:
    movl $TERM_MODE_MOUSE_SGR, %r13d
    jmp .Lmodes_bit
.Lmode_paste:
    movl $TERM_MODE_BRACKET_PASTE, %r13d
    jmp .Lmodes_bit
.Lmode_sync:
    cmpl term_sync_active(%rip), %r12d
    je .Lmodes_next
    testl %r12d, %r12d
    jz .Lmode_sync_release
    call term_present
    movl $1, term_sync_active(%rip)
    jmp .Lmodes_next
.Lmode_sync_release:
    movl $0, term_sync_active(%rip)
    call term_present
    jmp .Lmodes_next
.Lmodes_bit:
    testl %r12d, %r12d
    jz .Lmodes_unset
    orl %r13d, term_modes(%rip)
    jmp .Lmodes_next
.Lmodes_unset:
    notl %r13d
    andl %r13d, term_modes(%rip)
.Lmodes_next:
    incl %ebx
    cmpl term_csi_count(%rip), %ebx
    jbe .Lmodes_loop
    popq %r13
    popq %r12
    popq %rbx
    ret

.section .text
# Compact provenance preserves explicit RGB even when it equals a theme color.
# code=fg_source*18+bg_source;0 literal,1 default,2..17 ANSI palette0..15.
term_cell_color_sources:
    movzbl 23(%rdi), %eax
    movzwl 20(%rdi), %edx
    andl $TERM_ATTR_COLOR_SOURCE, %edx
    shrl $6, %edx
    orl %edx, %eax
    ret
term_set_color_source:
    cmpl $323, %edi
    ja .Lcolor_source_invalid
    movl %edi, term_color_source(%rip)
    movl %edi, %eax
    shll $24, %eax
    movl %edi, %edx
    andl $256, %edx
    shll $6, %edx
    orl %edx, %eax
    movl %eax, term_color_word(%rip)
    xorl %eax, %eax
    ret
term_set_fg_source:
    cmpl $17, %edi
    ja .Lcolor_source_invalid
    imull $18, %edi, %ecx
    movl term_color_source(%rip), %eax
    xorl %edx, %edx
    movl $18, %r8d
    divl %r8d
    leal (%rcx,%rdx), %edi
    jmp term_set_color_source
term_set_bg_source:
    cmpl $17, %edi
    ja .Lcolor_source_invalid
    movl %edi, %ecx
    movl term_color_source(%rip), %eax
    xorl %edx, %edx
    movl $18, %r8d
    divl %r8d
    imull $18, %eax, %eax
    leal (%rax,%rcx), %edi
    jmp term_set_color_source
.Lcolor_source_invalid:
    movq $-22, %rax
    ret

# 256-color index to RGB; clamped before callers enter.
term_color:
    cmpl $16, %edi
    jae .Lcolor_cube
    leaq term_palette(%rip), %rax
    movl (%rax,%rdi,4), %eax
    ret
.Lcolor_cube:
    cmpl $232, %edi
    jae .Lcolor_gray
    leal -16(%rdi), %eax
    xorl %edx, %edx
    movl $36, %ecx
    divl %ecx
    movl %eax, %r8d
    movl %edx, %eax
    xorl %edx, %edx
    movl $6, %ecx
    divl %ecx
    testl %r8d, %r8d
    jz .Lcolor_green
    imull $40, %r8d, %r8d
    addl $55, %r8d
.Lcolor_green:
    testl %eax, %eax
    jz .Lcolor_blue
    imull $40, %eax, %eax
    addl $55, %eax
.Lcolor_blue:
    testl %edx, %edx
    jz .Lcolor_pack
    imull $40, %edx, %edx
    addl $55, %edx
.Lcolor_pack:
    shll $16, %r8d
    shll $8, %eax
    orl %r8d, %eax
    orl %edx, %eax
    ret
.Lcolor_gray:
    leal -232(%rdi), %eax
    imull $10, %eax, %eax
    addl $8, %eax
    imull $0x10101, %eax, %eax
    ret

term_sgr:
    jmp term_protocol_sgr

term_csi_dispatch:
    pushq %rbx
    pushq %r12
    pushq %r13
    movl %edi, %r12d
    cmpl $'m', %edi
    je .Lcsi_cluster_kept
    movl $0, term_grapheme_valid(%rip)
.Lcsi_cluster_kept:
    cmpl $0, term_csi_invalid(%rip)
    jne .Lcsi_done
    movl term_csi_private(%rip), %eax
    orl term_csi_intermediate(%rip), %eax
    orl term_csi_colon(%rip), %eax
    jnz .Lcsi_protocol
    # The common non-private operations need no extended-protocol dispatch
    # or colon compaction. Their existing handlers retain all mode semantics.
    cmpl $'m', %r12d
    je .Lcsi_sgr
    cmpl $'H', %r12d
    je .Lcsi_fast_position
    cmpl $'K', %r12d
    je .Lcsi_erase_line
    cmpl $'r', %r12d
    je .Lcsi_fast_position
.Lcsi_protocol:
    call term_protocol_csi
    testl %eax, %eax
    jnz .Lcsi_done
    cmpl $0, term_csi_intermediate(%rip)
    jne .Lcsi_done
    xorl %edi, %edi
    movl $1, %esi
    call term_param
    movl %eax, %ebx
    cmpl $'m', %r12d
    je .Lcsi_sgr
    cmpl $'h', %r12d
    je .Lcsi_set
    cmpl $'l', %r12d
    je .Lcsi_unset
    cmpl $'n', %r12d
    je .Lcsi_query
    cmpl $'c', %r12d
    je .Lcsi_da
    cmpl $0, term_csi_private(%rip)
    jne .Lcsi_done
    cmpl $'A', %r12d
    je .Lcsi_up
    cmpl $'B', %r12d
    je .Lcsi_down
    cmpl $'e', %r12d
    je .Lcsi_down
    cmpl $'C', %r12d
    je .Lcsi_right
    cmpl $'a', %r12d
    je .Lcsi_right
    cmpl $'D', %r12d
    je .Lcsi_left
    cmpl $'E', %r12d
    je .Lcsi_nextline
    cmpl $'F', %r12d
    je .Lcsi_prevline
    cmpl $'G', %r12d
    je .Lcsi_column
    cmpl $'`', %r12d
    je .Lcsi_column
    cmpl $'H', %r12d
    je .Lcsi_position
    cmpl $'f', %r12d
    je .Lcsi_position
    cmpl $'d', %r12d
    je .Lcsi_row
    cmpl $'J', %r12d
    je .Lcsi_erase_display
    cmpl $'K', %r12d
    je .Lcsi_erase_line
    cmpl $'X', %r12d
    je .Lcsi_erase_chars
    cmpl $'@', %r12d
    je .Lcsi_insert_chars
    cmpl $'P', %r12d
    je .Lcsi_delete_chars
    cmpl $'L', %r12d
    je .Lcsi_insert_lines
    cmpl $'M', %r12d
    je .Lcsi_delete_lines
    cmpl $'S', %r12d
    je .Lcsi_scroll_up
    cmpl $'T', %r12d
    je .Lcsi_scroll_down
    cmpl $'r', %r12d
    je .Lcsi_margins
    cmpl $'s', %r12d
    je .Lcsi_save
    cmpl $'u', %r12d
    je .Lcsi_restore
    cmpl $'I', %r12d
    je .Lcsi_tab_forward
    cmpl $'Z', %r12d
    je .Lcsi_tab_back
    jmp .Lcsi_done
.Lcsi_fast_position:
    movl term_csi(%rip), %ebx
    testl %ebx, %ebx
    jnz .Lcsi_fast_parameter_ready
    incl %ebx
.Lcsi_fast_parameter_ready:
    cmpl $'r', %r12d
    je .Lcsi_margins
    jmp .Lcsi_position
.Lcsi_sgr:
    cmpl $0, term_csi_private(%rip)
    jne .Lcsi_done
    call term_sgr
    jmp .Lcsi_done
.Lcsi_set:
    movl $1, %edi
    call term_set_modes
    jmp .Lcsi_done
.Lcsi_unset:
    xorl %edi, %edi
    call term_set_modes
    jmp .Lcsi_done
.Lcsi_up:
    movl term_cursor_y(%rip), %eax
    subl %ebx, %eax
    jns .Lcsi_store_y
    xorl %eax, %eax
    jmp .Lcsi_store_y
.Lcsi_nextline:
    movl $0, term_cursor_x(%rip)
.Lcsi_down:
    movl term_cursor_y(%rip), %eax
    addl %ebx, %eax
    jmp .Lcsi_store_y
.Lcsi_prevline:
    movl $0, term_cursor_x(%rip)
    jmp .Lcsi_up
.Lcsi_right:
    movl term_cursor_x(%rip), %eax
    addl %ebx, %eax
    jmp .Lcsi_store_x
.Lcsi_left:
    movl term_cursor_x(%rip), %eax
    subl %ebx, %eax
    jns .Lcsi_store_x
    xorl %eax, %eax
    jmp .Lcsi_store_x
.Lcsi_column:
    leal -1(%rbx), %eax
    jmp .Lcsi_store_x
.Lcsi_row:
    leal -1(%rbx), %eax
    testl $TERM_MODE_ORIGIN, term_modes(%rip)
    jz .Lcsi_store_y
    addl term_top(%rip), %eax
    jmp .Lcsi_store_y
.Lcsi_position:
    decl %ebx
    testl $TERM_MODE_ORIGIN, term_modes(%rip)
    jz .Lcsi_position_y
    addl term_top(%rip), %ebx
.Lcsi_position_y:
    movl %ebx, term_cursor_y(%rip)
    movl $1, %edi
    movl $1, %esi
    call term_param
    decl %eax
.Lcsi_store_x:
    movl %eax, term_cursor_x(%rip)
    call term_clamp_cursor
    jmp .Lcsi_done
.Lcsi_store_y:
    movl %eax, term_cursor_y(%rip)
    call term_clamp_cursor
    jmp .Lcsi_done
.Lcsi_erase_display:
    call term_shell_invalidate
    movl term_csi(%rip), %edi
    call term_erase_display
    jmp .Lcsi_done
.Lcsi_erase_line:
    call term_shell_invalidate
    movl term_csi(%rip), %edi
    call term_erase_line
    jmp .Lcsi_done
.Lcsi_erase_chars:
    call term_shell_invalidate
    movl term_cursor_x(%rip), %edi
    leal (%rdi,%rbx), %esi
    call term_erase_range
    jmp .Lcsi_done
.Lcsi_insert_chars:
    call term_shell_invalidate
    movl %ebx, %edi
    call term_insert_chars
    jmp .Lcsi_done
.Lcsi_delete_chars:
    call term_shell_invalidate
    movl %ebx, %edi
    call term_delete_chars
    jmp .Lcsi_done
.Lcsi_insert_lines:
    movl $1, %r12d
    jmp .Lcsi_lines
.Lcsi_delete_lines:
    xorl %r12d, %r12d
.Lcsi_lines:
    movl term_cursor_y(%rip), %eax
    cmpl term_top(%rip), %eax
    jb .Lcsi_done
    cmpl term_bottom(%rip), %eax
    ja .Lcsi_done
    movl term_top(%rip), %r13d
    movl %eax, term_top(%rip)
    movl term_bottom(%rip), %edx
    subl %eax, %edx
    incl %edx
    cmpl %edx, %ebx
    cmoval %edx, %ebx
.Lcsi_lines_loop:
    testl %r12d, %r12d
    jz .Lcsi_lines_up
    call term_scroll_down
    jmp .Lcsi_lines_next
.Lcsi_lines_up:
    call term_scroll_up
.Lcsi_lines_next:
    decl %ebx
    jnz .Lcsi_lines_loop
    movl %r13d, term_top(%rip)
    movl $0, term_wrap(%rip)
    jmp .Lcsi_done
.Lcsi_scroll_up:
    xorl %r12d, %r12d
    jmp .Lcsi_scroll
.Lcsi_scroll_down:
    movl $1, %r12d
.Lcsi_scroll:
    movl term_bottom(%rip), %eax
    subl term_top(%rip), %eax
    incl %eax
    cmpl %eax, %ebx
    cmoval %eax, %ebx
.Lcsi_scroll_loop:
    testl %r12d, %r12d
    jz .Lcsi_scroll_do_up
    call term_scroll_down
    jmp .Lcsi_scroll_next
.Lcsi_scroll_do_up:
    call term_scroll_up
.Lcsi_scroll_next:
    decl %ebx
    jnz .Lcsi_scroll_loop
    jmp .Lcsi_done
.Lcsi_margins:
    movl $1, %edi
    movl term_rows(%rip), %esi
    call term_param
    cmpl term_rows(%rip), %eax
    ja .Lcsi_done
    cmpl %eax, %ebx
    jae .Lcsi_done
    decl %eax
    decl %ebx
    movl %eax, term_bottom(%rip)
    movl %ebx, term_top(%rip)
    movl term_modes(%rip), %edi
    andl $TERM_MODE_ORIGIN, %edi
    call term_home_cursor
    jmp .Lcsi_done
.Lcsi_save:
    call term_save_cursor
    jmp .Lcsi_done
.Lcsi_restore:
    call term_restore_cursor
    jmp .Lcsi_done
.Lcsi_tab_forward:
    movl term_cursor_x(%rip), %eax
    andl $~7, %eax
    leal (%rax,%rbx,8), %eax
    jmp .Lcsi_store_x
.Lcsi_tab_back:
    movl term_cursor_x(%rip), %eax
    decl %eax
    andl $~7, %eax
    decl %ebx
    shll $3, %ebx
    subl %ebx, %eax
    jns .Lcsi_store_x
    xorl %eax, %eax
    jmp .Lcsi_store_x
.Lcsi_query:
    cmpl $5, %ebx
    jne .Lcsi_query_cursor
    cmpl $0, term_csi_private(%rip)
    jne .Lcsi_done
    leaq term_reply_ok(%rip), %rdi
    movl $4, %esi
    call term_reply
    jmp .Lcsi_done
.Lcsi_query_cursor:
    cmpl $6, %ebx
    jne .Lcsi_done
    leaq term_response(%rip), %rdi
    movw $0x5b1b, (%rdi)
    addq $2, %rdi
    cmpl $1, term_csi_private(%rip)
    jne .Lcsi_query_y
    movb $'?', (%rdi)
    incq %rdi
.Lcsi_query_y:
    movl term_cursor_y(%rip), %eax
    testl $TERM_MODE_ORIGIN, term_modes(%rip)
    jz .Lcsi_query_y_value
    subl term_top(%rip), %eax
.Lcsi_query_y_value:
    incl %eax
    call term_decimal
    movb $';', (%rdi)
    incq %rdi
    movl term_cursor_x(%rip), %eax
    incl %eax
    call term_decimal
    movb $'R', (%rdi)
    incq %rdi
    movq %rdi, %rsi
    leaq term_response(%rip), %rdi
    subq %rdi, %rsi
    call term_reply
    jmp .Lcsi_done
.Lcsi_da:
    cmpl $0, term_csi(%rip)
    jne .Lcsi_done
    cmpl $2, term_csi_private(%rip)
    je .Lcsi_secondary_da
    cmpl $0, term_csi_private(%rip)
    jne .Lcsi_done
    leaq term_reply_da(%rip), %rdi
    movl $8, %esi
    call term_reply
    jmp .Lcsi_done
.Lcsi_secondary_da:
    leaq term_reply_da2(%rip), %rdi
    movl $9, %esi
    call term_reply
.Lcsi_done:
    popq %r13
    popq %r12
    popq %rbx
    ret

# Append a positive number in eax at rdi; returns rdi after the digits.
term_decimal:
    subq $16, %rsp
    xorl %ecx, %ecx
    movl $10, %r8d
.Ldecimal_divide:
    xorl %edx, %edx
    divl %r8d
    addb $'0', %dl
    movb %dl, (%rsp,%rcx)
    incl %ecx
    testl %eax, %eax
    jnz .Ldecimal_divide
.Ldecimal_copy:
    decl %ecx
    movb (%rsp,%rcx), %al
    movb %al, (%rdi)
    incq %rdi
    testl %ecx, %ecx
    jnz .Ldecimal_copy
    addq $16, %rsp
    ret

.section .rodata
term_reply_ok: .ascii "\033[0n"
term_reply_da: .ascii "\033[?62;4c"
term_reply_da2: .ascii "\033[>0;1;0c"

.section .text
term_osc_dispatch:
    cmpl $0, term_osc_overflow(%rip)
    jne .Losc_dispatch_done
    subq $8, %rsp
    call term_protocol_osc
    addq $8, %rsp
    testl %eax, %eax
    jnz .Losc_dispatch_done
    leaq term_osc(%rip), %rsi
    movl term_osc_len(%rip), %ecx
    xorl %eax, %eax
.Losc_id:
    testl %ecx, %ecx
    jz .Losc_dispatch_done
    movzbl (%rsi), %edx
    incq %rsi
    decl %ecx
    cmpl $';', %edx
    je .Losc_payload
    subl $'0', %edx
    cmpl $9, %edx
    ja .Losc_dispatch_done
    imull $10, %eax, %eax
    addl %edx, %eax
    cmpl $99999, %eax
    ja .Losc_dispatch_done
    jmp .Losc_id
.Losc_payload:
    testl %eax, %eax
    jz .Losc_title
    cmpl $2, %eax
    je .Losc_title
    cmpl $7501, %eax
    je .Losc_status
    ret
.Losc_title:
    leaq term_title(%rip), %rdi
    cmpl $255, %ecx
    jbe .Losc_title_copy
    movl %ecx, %edx
    movl $255, %ecx
    # Look back at most three bytes for a scalar crossing the limit.
.Losc_title_boundary:
    movzbl (%rsi,%rcx), %eax
    andl $0xc0, %eax
    cmpl $0x80, %eax
    jne .Losc_title_candidate
    decl %ecx
    cmpl $(255-3), %ecx
    ja .Losc_title_boundary
.Losc_title_candidate:
    cmpl $255, %ecx
    je .Losc_title_copy
    # A stray continuation after a complete scalar must not remove it.
    pushq %rdi
    pushq %rsi
    pushq %rcx
    leaq (%rsi,%rcx), %rdi
    subl %ecx, %edx
    movl %edx, %esi
    call mcp_json_utf8_decode
    popq %rax                       # candidate start
    popq %rsi
    popq %rdi
    testl %ecx, %ecx                # valid scalar?
    movl $255, %ecx
    jz .Losc_title_copy
    addl %eax, %edx                 # end of scalar
    cmpl %ecx, %edx
    cmova %eax, %ecx
.Losc_title_copy:
    rep movsb
    movb $0, (%rdi)
    ret
.Losc_status:
    # Retain only the explicit program state; no title/output heuristics.
    cmpl $6, %ecx
    jb .Losc_dispatch_done
    cmpl $0x74617473, (%rsi)
    jne .Losc_status_next
    cmpw $0x3d65, 4(%rsi)
    jne .Losc_status_next
    addq $6, %rsi
    subl $6, %ecx
    leaq term_status(%rip), %rdi
    movl $63, %edx
.Losc_status_copy:
    testl %ecx, %ecx
    jz .Losc_status_end
    cmpb $':', (%rsi)
    je .Losc_status_end
    testl %edx, %edx
    jz .Losc_status_end
    movsb
    decl %ecx
    decl %edx
    jmp .Losc_status_copy
.Losc_status_end:
    movb $0, (%rdi)
    ret
.Losc_status_next:
    testl %ecx, %ecx
    jz .Losc_dispatch_done
    movb (%rsi), %al
    incq %rsi
    decl %ecx
    cmpb $':', %al
    jne .Losc_status_next
    jmp .Losc_status
.Losc_dispatch_done:
    ret

# C0 controls. The parser state is retained unless ESC/CAN/SUB changes it.
term_control:
    cmpl $0x1b, %edi
    je .Lcontrol_escape
    movl $0, term_grapheme_valid(%rip)
    cmpl $0x18, %edi
    je .Lcontrol_cancel
    cmpl $0x1a, %edi
    je .Lcontrol_cancel
    cmpl $13, %edi
    je .Lcontrol_cr
    cmpl $10, %edi
    je term_lf
    cmpl $11, %edi
    je term_lf
    cmpl $12, %edi
    je term_lf
    cmpl $8, %edi
    je .Lcontrol_bs
    cmpl $9, %edi
    je .Lcontrol_tab
    cmpl $14, %edi
    je .Lcontrol_so
    cmpl $15, %edi
    je .Lcontrol_si
    ret
.Lcontrol_escape:
    movl $1, term_state(%rip)
    ret
.Lcontrol_cancel:
    movl $0, term_state(%rip)
    ret
.Lcontrol_cr:
    movl $0, term_cursor_x(%rip)
    movl $0, term_wrap(%rip)
    ret
.Lcontrol_bs:
    movl $0, term_wrap(%rip)
    cmpl $0, term_cursor_x(%rip)
    je .Lcontrol_done
    decl term_cursor_x(%rip)
.Lcontrol_done:
    ret
.Lcontrol_tab:
    movl $1, %edi
    jmp term_tab_move
.Lcontrol_so:
    movl $1, term_shift(%rip)
    movl term_g1(%rip), %eax
    movl %eax, term_charset(%rip)
    ret
.Lcontrol_si:
    movl $0, term_shift(%rip)
    movl term_g0(%rip), %eax
    movl %eax, term_charset(%rip)
    ret

term_feed:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    movq %rdi, %r12
    leaq (%rdi,%rsi), %r13
    cmpq $0, term_cells(%rip)
    je .Lfeed_done
    testq %rsi, %rsi
    jz .Lfeed_revision_ready
    incq term_model_generation(%rip)
.Lfeed_revision_ready:
    # Cursor-only controls must invalidate both the old and final row.
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
.Lfeed_next:
    cmpq %r13, %r12
    jae .Lfeed_done
    movzbl (%r12), %edi
    incq %r12
    movl term_state(%rip), %eax
    testl %eax, %eax
    jz .Lfeed_ground
    cmpl $2, %eax
    je .Lfeed_csi_byte
    cmpl $3, %eax
    je .Lfeed_osc
    cmpl $4, %eax
    je .Lfeed_osc_escape
    cmpl $5, %eax
    je .Lfeed_ignore
    cmpl $6, %eax
    je .Lfeed_ignore_escape
    cmpl $10, %eax
    je .Lfeed_graphics
    cmpl $11, %eax
    je .Lfeed_graphics_escape
    cmpl $0x20, %edi
    jb .Lfeed_control
    cmpl $0x7f, %edi
    je .Lfeed_next
    cmpl $1, %eax
    je .Lfeed_escape
    cmpl $2, %eax
    je .Lfeed_csi
    cmpl $7, %eax
    je .Lfeed_charset_g0
    cmpl $8, %eax
    je .Lfeed_charset_g1
    cmpl $9, %eax
    je .Lfeed_hash
    movl $0, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_ground:
    cmpl $0, term_utf_left(%rip)
    jne .Lfeed_utf_cont
    cmpl $0x20, %edi
    jb .Lfeed_control
    cmpl $0x7f, %edi
    je .Lfeed_next
    cmpl $0x80, %edi
    jae .Lfeed_utf_lead
    leaq -1(%r12), %rbx
    # SSE2 is part of the x86-64 baseline. Biasing by0x60 maps printable
    # ASCII into signed bytes[-128,-34], so one comparison finds controls,
    # DEL and UTF-8 bytes. Every vector load is bounded by the input end.
    leaq 16(%r12), %rax
    cmpq %r13, %rax
    ja .Lfeed_ascii_scan
    movdqa term_ascii_bias(%rip), %xmm1
    movdqa term_ascii_limit(%rip), %xmm2
.Lfeed_ascii_vector:
    movdqu (%r12), %xmm0
    paddb %xmm1, %xmm0
    pcmpgtb %xmm2, %xmm0
    pmovmskb %xmm0, %eax
    testl %eax, %eax
    jnz .Lfeed_ascii_vector_end
    addq $16, %r12
    leaq 16(%r12), %rax
    cmpq %r13, %rax
    jbe .Lfeed_ascii_vector
    jmp .Lfeed_ascii_scan
.Lfeed_ascii_vector_end:
    bsfl %eax, %eax
    addq %rax, %r12
    jmp .Lfeed_ascii_run
.Lfeed_ascii_scan:
    cmpq %r13, %r12
    jae .Lfeed_ascii_run
    movzbl (%r12), %eax
    subl $0x20, %eax
    cmpl $0x5e, %eax
    ja .Lfeed_ascii_run
    incq %r12
    jmp .Lfeed_ascii_scan
.Lfeed_ascii_run:
    movq %rbx, %rdi
    movq %r12, %rsi
    subq %rbx, %rsi
    call term_print_ascii
    jmp .Lfeed_next
.Lfeed_control:
    call term_control
    jmp .Lfeed_next
.Lfeed_utf_lead:
    cmpl $0xc2, %edi
    jb .Lfeed_replacement
    cmpl $0xdf, %edi
    jbe .Lfeed_utf_two
    cmpl $0xef, %edi
    jbe .Lfeed_utf_three
    cmpl $0xf4, %edi
    ja .Lfeed_replacement
    andl $7, %edi
    movl %edi, term_utf_cp(%rip)
    movl $3, term_utf_left(%rip)
    movl $0x10000, term_utf_min(%rip)
    jmp .Lfeed_next
.Lfeed_utf_two:
    andl $31, %edi
    movl %edi, term_utf_cp(%rip)
    movl $1, term_utf_left(%rip)
    movl $0x80, term_utf_min(%rip)
    jmp .Lfeed_next
.Lfeed_utf_three:
    andl $15, %edi
    movl %edi, term_utf_cp(%rip)
    movl $2, term_utf_left(%rip)
    movl $0x800, term_utf_min(%rip)
    jmp .Lfeed_next
.Lfeed_utf_cont:
    movl %edi, %eax
    andl $0xc0, %eax
    cmpl $0x80, %eax
    jne .Lfeed_utf_bad_cont
    movl term_utf_cp(%rip), %eax
    shll $6, %eax
    andl $0x3f, %edi
    orl %edi, %eax
    movl %eax, term_utf_cp(%rip)
    decl term_utf_left(%rip)
    jnz .Lfeed_next
    cmpl term_utf_min(%rip), %eax
    jb .Lfeed_replacement
    cmpl $0x10ffff, %eax
    ja .Lfeed_replacement
    cmpl $0xd800, %eax
    jb .Lfeed_utf_emit
    cmpl $0xdfff, %eax
    jbe .Lfeed_replacement
.Lfeed_utf_emit:
    movl %eax, %edi
    call term_put_cp
    jmp .Lfeed_next
.Lfeed_utf_bad_cont:
    movl $0, term_utf_left(%rip)
    decq %r12
.Lfeed_replacement:
    movl $0xfffd, %edi
    call term_put_cp
    jmp .Lfeed_next
.Lfeed_escape:
    movl $0, term_state(%rip)
    cmpl $'[', %edi
    je .Lfeed_csi_start
    movl $0, term_grapheme_valid(%rip)
    cmpl $']', %edi
    je .Lfeed_osc_start
    cmpl $'P', %edi
    je .Lfeed_dcs_start
    cmpl $'^', %edi
    je .Lfeed_ignore_start
    cmpl $'_', %edi
    je .Lfeed_apc_start
    cmpl $'X', %edi
    je .Lfeed_ignore_start
    cmpl $'(', %edi
    je .Lfeed_g0_start
    cmpl $')', %edi
    je .Lfeed_g1_start
    cmpl $'#', %edi
    je .Lfeed_hash_start
    cmpl $'7', %edi
    je .Lfeed_save
    cmpl $'8', %edi
    je .Lfeed_restore
    cmpl $'D', %edi
    je .Lfeed_lf
    cmpl $'E', %edi
    je .Lfeed_nel
    cmpl $'M', %edi
    je .Lfeed_ri
    cmpl $'c', %edi
    je .Lfeed_reset
    cmpl $'H', %edi
    je .Lfeed_set_tab
    cmpl $'=', %edi
    je .Lfeed_keypad_app
    cmpl $'>', %edi
    je .Lfeed_keypad_normal
    jmp .Lfeed_next
.Lfeed_csi_start:
    movl $2, term_state(%rip)
    movl $0, term_csi_count(%rip)
    movl $0, term_csi_private(%rip)
    movl $0, term_csi_invalid(%rip)
    movl $0, term_csi_colon(%rip)
    movl $0, term_csi_intermediate(%rip)
    movl $0, term_csi_started(%rip)
    # Only parameters up to csi_count are observable. Initialize each slot
    # when it becomes live instead of clearing the whole maximum-size array.
    movb $0, term_csi_sep(%rip)
    movl $0, term_csi(%rip)
    jmp .Lfeed_csi_next
.Lfeed_osc_start:
    movl $3, term_state(%rip)
    movl $0, term_osc_len(%rip)
    movl $0, term_osc_overflow(%rip)
    movl $0, term_osc_clipboard(%rip)
    jmp .Lfeed_next
.Lfeed_ignore_start:
    movl $5, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_dcs_start:
    movl $2, %edi
    jmp .Lfeed_graphics_start
.Lfeed_apc_start:
    movl $1, %edi
.Lfeed_graphics_start:
    movl $10, term_state(%rip)
    call term_string_begin
    jmp .Lfeed_next
.Lfeed_set_tab:
    movl term_cursor_x(%rip), %eax
    leaq term_tabs(%rip), %rdx
    movb $1, (%rdx,%rax)
    jmp .Lfeed_next
.Lfeed_keypad_app:
    orl $TERM_MODE_APP_KEYPAD, term_modes(%rip)
    jmp .Lfeed_next
.Lfeed_keypad_normal:
    andl $~TERM_MODE_APP_KEYPAD, term_modes(%rip)
    jmp .Lfeed_next
.Lfeed_g0_start:
    movl $7, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_g1_start:
    movl $8, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_hash_start:
    movl $9, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_save:
    call term_save_cursor
    jmp .Lfeed_next
.Lfeed_restore:
    call term_restore_cursor
    jmp .Lfeed_next
.Lfeed_nel:
    movl $0, term_cursor_x(%rip)
.Lfeed_lf:
    call term_lf
    jmp .Lfeed_next
.Lfeed_ri:
    call term_reverse_index
    jmp .Lfeed_next
.Lfeed_reset:
    call term_reset
    jmp .Lfeed_next
.Lfeed_charset_g0:
    xorl %eax, %eax
    cmpl $'0', %edi
    sete %al
    movl %eax, term_g0(%rip)
    cmpl $0, term_shift(%rip)
    jne .Lfeed_charset_done
    movl %eax, term_charset(%rip)
    jmp .Lfeed_charset_done
.Lfeed_charset_g1:
    xorl %eax, %eax
    cmpl $'0', %edi
    sete %al
    movl %eax, term_g1(%rip)
    cmpl $0, term_shift(%rip)
    je .Lfeed_charset_done
    movl %eax, term_charset(%rip)
.Lfeed_charset_done:
    movl $0, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_hash:
    movl $0, term_state(%rip)
    cmpl $'8', %edi
    jne .Lfeed_next
    xorl %ebx, %ebx
.Lfeed_alignment_row:
    movl %ebx, %edi
    xorl %esi, %esi
    call term_set_row_wrap
    movl %ebx, %edi
    call term_row
    movl term_cols(%rip), %ecx
.Lfeed_alignment_cell:
    movq $'E', (%rax)
    movl $0, 8(%rax)
    andw $~TERM_ATTR_EXTENDED, 20(%rax)
    movb $1, 22(%rax)
    addq $24, %rax
    decl %ecx
    jnz .Lfeed_alignment_cell
    incl %ebx
    cmpl term_rows(%rip), %ebx
    jb .Lfeed_alignment_row
    call term_mark_all
    jmp .Lfeed_next
.Lfeed_csi_next:
    cmpq %r13, %r12
    jae .Lfeed_done
    movzbl (%r12), %edi
    incq %r12
.Lfeed_csi_byte:
    cmpl $0x20, %edi
    jb .Lfeed_control
    cmpl $0x7f, %edi
    je .Lfeed_csi_next
.Lfeed_csi:
    cmpl $0x40, %edi
    jb .Lfeed_csi_param
    cmpl $0x7e, %edi
    ja .Lfeed_csi_invalid
    movl $0, term_state(%rip)
    call term_csi_dispatch
    jmp .Lfeed_next
.Lfeed_csi_param:
    cmpl $0, term_csi_intermediate(%rip)
    jne .Lfeed_csi_invalid
    cmpl $'0', %edi
    jb .Lfeed_csi_separator
    cmpl $'9', %edi
    ja .Lfeed_csi_separator
    movl term_csi_count(%rip), %edx
    leaq term_csi(%rip), %rcx
    movl (%rcx,%rdx,4), %eax
    imull $10, %eax, %eax
    leal -48(%rax,%rdi), %eax
    cmpl $65535, %eax
    ja .Lfeed_csi_invalid
    movl %eax, (%rcx,%rdx,4)
    movl $1, term_csi_started(%rip)
    jmp .Lfeed_csi_next
.Lfeed_csi_separator:
    cmpl $' ', %edi
    je .Lfeed_csi_intermediate
    cmpl $'$', %edi
    je .Lfeed_csi_intermediate
    cmpl $':', %edi
    jne .Lfeed_csi_semicolon
    movl $1, term_csi_colon(%rip)
    jmp .Lfeed_csi_new_param
.Lfeed_csi_semicolon:
    cmpl $';', %edi
    je .Lfeed_csi_new_param
    cmpl $'?', %edi
    je .Lfeed_csi_private
    cmpl $'>', %edi
    je .Lfeed_csi_secondary
    cmpl $'<', %edi
    je .Lfeed_csi_less
    cmpl $'=', %edi
    je .Lfeed_csi_equal
    jmp .Lfeed_csi_invalid
.Lfeed_csi_new_param:
    cmpl $31, term_csi_count(%rip)
    jae .Lfeed_csi_invalid
    incl term_csi_count(%rip)
    movl term_csi_count(%rip), %eax
    leaq term_csi_sep(%rip), %rdx
    movb %dil, (%rdx,%rax)
    leaq term_csi(%rip), %rdx
    movl $0, (%rdx,%rax,4)
    movl $1, term_csi_started(%rip)
    jmp .Lfeed_csi_next
.Lfeed_csi_intermediate:
    movl %edi, term_csi_intermediate(%rip)
    jmp .Lfeed_csi_next
.Lfeed_csi_private:
    movl $1, %eax
    jmp .Lfeed_csi_marker
.Lfeed_csi_secondary:
    movl $2, %eax
    jmp .Lfeed_csi_marker
.Lfeed_csi_less:
    movl $3, %eax
    jmp .Lfeed_csi_marker
.Lfeed_csi_equal:
    movl $4, %eax
.Lfeed_csi_marker:
    cmpl $0, term_csi_started(%rip)
    jne .Lfeed_csi_invalid
    cmpl $0, term_csi_private(%rip)
    jne .Lfeed_csi_invalid
    movl %eax, term_csi_private(%rip)
    jmp .Lfeed_csi_next
.Lfeed_csi_invalid:
    movl $1, term_csi_invalid(%rip)
    jmp .Lfeed_csi_next
.Lfeed_osc:
    cmpl $7, %edi
    je .Lfeed_osc_end
    cmpl $0x1b, %edi
    je .Lfeed_osc_esc
    cmpl $0x18, %edi
    je .Lfeed_string_cancel
    cmpl $0x1a, %edi
    je .Lfeed_string_cancel
    cmpl $0x20, %edi
    jb .Lfeed_next
    cmpl $0x7f, %edi
    je .Lfeed_next
    cmpl $0, term_osc_clipboard(%rip)
    jne .Lfeed_clipboard_data
    movl term_osc_len(%rip), %eax
    cmpl $4095, %eax
    jae .Lfeed_osc_full
    leaq term_osc(%rip), %rdx
    movb %dil, (%rdx,%rax)
    incl term_osc_len(%rip)
    cmpl $3, term_osc_len(%rip)
    jne .Lfeed_next
    cmpw $0x3235, term_osc(%rip)
    jne .Lfeed_next
    cmpb $';', term_osc+2(%rip)
    jne .Lfeed_next
    movq clipboard_osc_begin@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lfeed_next
    movq clipboard_osc_data@GOTPCREL(%rip), %rdx
    testq %rdx, %rdx
    jz .Lfeed_next
    movq clipboard_osc_end@GOTPCREL(%rip), %rcx
    testq %rcx, %rcx
    jz .Lfeed_next
    movl $1, term_osc_clipboard(%rip)
    call *%rax
    leaq term_osc(%rip), %rdi
    movl $3, %esi
    call *clipboard_osc_data@GOTPCREL(%rip)
    jmp .Lfeed_next
.Lfeed_clipboard_data:
    leaq -1(%r12), %rbx
.Lfeed_clipboard_scan:
    cmpq %r13, %r12
    jae .Lfeed_clipboard_chunk
    movzbl (%r12), %eax
    cmpl $32, %eax
    jb .Lfeed_clipboard_chunk
    cmpl $127, %eax
    je .Lfeed_clipboard_chunk
    incq %r12
    jmp .Lfeed_clipboard_scan
.Lfeed_clipboard_chunk:
    movq %rbx, %rdi
    movq %r12, %rsi
    subq %rbx, %rsi
    call *clipboard_osc_data@GOTPCREL(%rip)
    jmp .Lfeed_next
.Lfeed_osc_full:
    movl $1, term_osc_overflow(%rip)
    jmp .Lfeed_next
.Lfeed_osc_esc:
    movl $4, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_osc_escape:
    cmpl $'\\', %edi
    je .Lfeed_osc_end
    movl $1, %edi
    xorl %esi, %esi
    call term_clipboard_end
    movl $1, term_state(%rip)
    decq %r12
    jmp .Lfeed_next
.Lfeed_osc_end:
    movl $0, term_state(%rip)
    xorl %eax, %eax
    cmpl $7, %edi
    sete %al
    movl %eax, term_osc_bell(%rip)
    cmpl $0, term_osc_clipboard(%rip)
    je .Lfeed_osc_regular_end
    movl %eax, %esi
    xorl %edi, %edi
    call term_clipboard_end
    jmp .Lfeed_next
.Lfeed_osc_regular_end:
    call term_osc_dispatch
    jmp .Lfeed_next
.Lfeed_ignore:
    cmpl $0x1b, %edi
    je .Lfeed_ignore_esc
    cmpl $0x18, %edi
    je .Lfeed_string_cancel
    cmpl $0x1a, %edi
    je .Lfeed_string_cancel
    jmp .Lfeed_next
.Lfeed_ignore_esc:
    movl $6, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_ignore_escape:
    cmpl $'\\', %edi
    je .Lfeed_string_cancel
    cmpl $0x1b, %edi
    je .Lfeed_next
    movl $5, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_string_cancel:
    movl $1, %edi
    xorl %esi, %esi
    call term_clipboard_end
    movl $0, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_graphics:
    cmpl $0x1b, %edi
    je .Lfeed_graphics_esc
    cmpl $0x18, %edi
    je .Lfeed_graphics_cancel
    cmpl $0x1a, %edi
    je .Lfeed_graphics_cancel
    call term_string_byte
    jmp .Lfeed_next
.Lfeed_graphics_esc:
    movl $11, term_state(%rip)
    jmp .Lfeed_next
.Lfeed_graphics_escape:
    cmpl $'\\', %edi
    je .Lfeed_graphics_end
    movl $1, %edi
    call term_string_end
    movl $1, term_state(%rip)
    decq %r12
    jmp .Lfeed_next
.Lfeed_graphics_cancel:
    movl $1, %edi
    jmp .Lfeed_graphics_finish
.Lfeed_graphics_end:
    xorl %edi, %edi
.Lfeed_graphics_finish:
    call term_string_end
    movl $0, term_state(%rip)
    jmp .Lfeed_next

# edi cancelled,esi BEL terminator. The callback only owns the transfer; all
# clipboard authorization and native I/O belong to the session/frontend layer.
term_clipboard_end:
    cmpl $0, term_osc_clipboard(%rip)
    je .Lclipboard_end_done
    movl $0, term_osc_clipboard(%rip)
    movq clipboard_osc_end@GOTPCREL(%rip), %rax
    testq %rax, %rax
    jz .Lclipboard_end_done
    jmp *%rax
.Lclipboard_end_done:
    ret

.Lfeed_done:
    cmpl $0, term_rows(%rip)
    je .Lfeed_pop
    movl term_cursor_y(%rip), %eax
    leaq term_dirty(%rip), %rdx
    movb $1, (%rdx,%rax)
.Lfeed_pop:
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

.global term_finish
term_finish:
    cmpl $0, term_utf_left(%rip)
    je .Lfinish_done
    incq term_model_generation(%rip)
    movl $0, term_utf_left(%rip)
    movl $0xfffd, %edi
    jmp term_put_cp
.Lfinish_done:
    ret

.section .rodata
.balign 16
term_ascii_bias: .fill 16,1,0x60
term_ascii_limit: .fill 16,1,0xde
