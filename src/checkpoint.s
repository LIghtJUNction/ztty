# Versioned, pointer-free terminal snapshots. Import is transactional: the
# complete text model is validated and allocated before the optional graphics
# importer runs. No allocation or validation can fail after graphics commits.
# Frame snapshots contain only visible rows and densely remapped metadata.
.include "terminal.inc"
.equ CK_HEADER, 128
.equ CK_MAX_PAYLOAD, 33554432
.equ CK_POOL_ALLOCATION, 4456448
.equ CK_LINK_ALLOCATION, 2375680
.section .data.rel.ro.checkpoint_ranges,"aw",@progbits
.balign 8
ck_ranges:
    .quad term_core_data_start, term_core_data_size
    .quad term_core_bss_start, term_core_bss_size
    .quad term_protocol_data_start, term_protocol_data_size
    .quad term_protocol_bss_start, term_protocol_bss_size
    .quad term_grapheme_data_start, term_grapheme_data_size
    .quad term_reflow_data_start, term_reflow_data_size
    .quad term_screen_wraps, 1024
    .quad 0, 0

# Inclusive unsigned ranges; values whose only valid signed negative value is
# -1 are checked separately. Dependent bounds are checked after this table.
.macro CK_RANGE name, low, high
    .quad \name
    .long \low, \high
.endm
ck_scalar_ranges:
    CK_RANGE term_cols,1,512
    CK_RANGE term_rows,1,256
    CK_RANGE term_cursor_visible,0,1
    CK_RANGE term_alt_active,0,1
    CK_RANGE term_modes,0,4095
    CK_RANGE term_sync_active,0,1
    CK_RANGE term_frame_view_offset,0,100000
    CK_RANGE term_frame_history_count,0,100000
    CK_RANGE term_fg,0,0xffffff
    CK_RANGE term_bg,0,0xffffff
    CK_RANGE term_attr,0,511
    CK_RANGE term_default_fg,0,0xffffff
    CK_RANGE term_default_bg,0,0xffffff
    CK_RANGE term_color_source,0,323
    CK_RANGE term_main_color_source,0,323
    CK_RANGE term_saved_color_source,0,323
    CK_RANGE term_wrap,0,1
    CK_RANGE term_saved_fg,0,0xffffff
    CK_RANGE term_saved_bg,0,0xffffff
    CK_RANGE term_saved_attr,0,511
    CK_RANGE term_saved_charset,0,1
    CK_RANGE term_saved_wrap,0,1
    CK_RANGE term_saved_origin,0,256
    CK_RANGE term_saved_g0,0,1
    CK_RANGE term_saved_g1,0,1
    CK_RANGE term_saved_shift,0,1
    CK_RANGE term_saved_underline,0,0x1ffffff
    CK_RANGE term_saved_graphics_fg,0,0xffffff
    CK_RANGE term_saved_underline_raw,0,0xffffff
    CK_RANGE term_main_fg,0,0xffffff
    CK_RANGE term_main_bg,0,0xffffff
    CK_RANGE term_main_attr,0,511
    CK_RANGE term_main_underline,0,0x1ffffff
    CK_RANGE term_main_graphics_fg,0,0xffffff
    CK_RANGE term_main_underline_raw,0,0xffffff
    CK_RANGE term_main_wrap,0,1
    CK_RANGE term_alt_wrap,0,1
    CK_RANGE term_main_origin_mode,0,256
    CK_RANGE term_alt_origin_mode,0,256
    CK_RANGE term_alt_switch_mode,47,1049
    CK_RANGE term_alt_clear_requested,0,1
    CK_RANGE term_charset,0,1
    CK_RANGE term_g0,0,1
    CK_RANGE term_g1,0,1
    CK_RANGE term_shift,0,1
    CK_RANGE term_state,0,11
    CK_RANGE term_utf_left,0,3
    CK_RANGE term_utf_cp,0,0x1fffff
    CK_RANGE term_utf_min,0,0x10000
    CK_RANGE term_csi_count,0,31
    CK_RANGE term_csi_private,0,4
    CK_RANGE term_csi_invalid,0,1
    CK_RANGE term_csi_colon,0,1
    CK_RANGE term_osc_len,0,4095
    CK_RANGE term_osc_overflow,0,1
    CK_RANGE term_osc_clipboard,0,1
    CK_RANGE term_keyboard_flags,0,31
    CK_RANGE term_focus_events,0,1
    CK_RANGE term_cursor_shape,0,3
    CK_RANGE term_sixel_display,0,1
    CK_RANGE term_sixel_private,0,1
    CK_RANGE term_sixel_right,0,1
    CK_RANGE term_cell_width,1,65535
    CK_RANGE term_cell_height,1,65535
    CK_RANGE term_underline_color,0,0x1ffffff
    CK_RANGE term_graphics_fg,0,0xffffff
    CK_RANGE term_underline_raw,0,0xffffff
    CK_RANGE term_csi_intermediate,0,255
    CK_RANGE term_csi_started,0,1
    CK_RANGE term_osc_bell,0,1
    CK_RANGE term_string_kind,0,2
    CK_RANGE term_string_len,0,4095
    CK_RANGE term_string_total,0,0x7fffffff
    CK_RANGE term_string_query,0,2
    CK_RANGE term_string_query_overflow,0,1
    CK_RANGE term_link_count,0,1024
    CK_RANGE term_link_bytes,0,2375680
    CK_RANGE term_shell_phase,0,3
    CK_RANGE term_shell_count,0,128
    CK_RANGE term_shell_first,0,127
    CK_RANGE term_grapheme_valid,0,1
    CK_RANGE term_grapheme_overflow,0,1
    CK_RANGE term_cluster_count,0,16384
    CK_RANGE term_cluster_bytes,0,1048576
    CK_RANGE term_cluster_free,0,16384
    CK_RANGE term_history_limit,0,100000
    CK_RANGE term_history_budget,0,8388608
    CK_RANGE term_scroll_history,0,1
    .quad 0,0
# Default shared test links keep relocatable tables in writable RELRO.
# The static executable collects only the preceding immutable range tables.
.section .data.rel.ro
.balign 8
ck_x_fields:
    .quad term_cursor_x,term_saved_x,term_main_x,term_alt_x,0
ck_y_fields:
    .quad term_cursor_y,term_saved_y,term_main_y,term_alt_y
    .quad term_origin,term_main_origin,term_alt_origin
    .quad term_top,term_bottom,term_main_top,term_main_bottom,term_alt_top,term_alt_bottom,0
ck_link_fields:
    .quad term_active_link,term_saved_link,term_main_link,0
ck_frame_zero:
    .quad term_origin,term_main_origin,term_alt_origin,term_view_offset
    .quad term_hist_count,term_hist_capacity,term_hist_start,term_state,term_utf_left
    .quad term_utf_cp,term_utf_min,term_csi_count,term_csi_private,term_csi_invalid
    .quad term_csi_colon,term_osc_len,term_osc_overflow,term_osc_clipboard,term_string_kind,term_string_len
    .quad term_string_total,term_string_query,term_string_query_overflow
    .quad term_grapheme_valid,term_grapheme_overflow,term_cluster_free
    .quad term_active_link,term_saved_link,term_main_link
    .quad term_shell_count,term_shell_first,term_shell_phase,0

.section .bss
.balign 16
    .skip 496 # Complete state span lives in .data.hot_zero.
ck_cluster_map: .skip 65536
ck_link_map: .skip 4096

.weak graphics_checkpoint_write, graphics_checkpoint_read
.weak frontend_rows_prepare,frontend_rows_commit
.section .text
.global term_checkpoint_export, term_checkpoint_import, term_frame_export, term_frame_import

# Exact syscall I/O, leaves FD offset at the next record. EINTR is retried;
# EOF/zero writes are EIO. Raw Linux error numbers are returned unchanged.
ck_read_all:
    movl $0, %r8d
    jmp ck_io_all
ck_write_all:
    movl $1, %r8d
ck_io_all:
    testq %rdx,%rdx
    jz .Lck_io_ok
.Lck_io_loop:
    movl %r8d,%eax
    syscall
    cmpq $-4,%rax
    je .Lck_io_loop
    testq %rax,%rax
    js .Lck_io_return
    jz .Lck_io_short
    addq %rax,%rsi
    subq %rax,%rdx
    jnz .Lck_io_loop
.Lck_io_ok:
    xorl %eax,%eax
.Lck_io_return:
    ret
.Lck_io_short:
    movq $-5,%rax
    ret

# mmap(size rsi), NULL for an empty block. Pointers are never serialized.
ck_allocate:
    testq %rsi,%rsi
    jz .Lck_allocate_empty
    xorl %edi,%edi
    movl $3,%edx
    movl $0x22,%r10d
    movq $-1,%r8
    xorl %r9d,%r9d
    movl $9,%eax
    syscall
    ret
.Lck_allocate_empty:
    xorl %eax,%eax
    ret

ck_initialize:
    movl %edi,%r9d
    movl %esi,%r10d
    leaq ck_work_start(%rip),%rdi
    movl $(ck_work_end-ck_work_start),%ecx
    xorl %eax,%eax
    rep stosb
    movl %r9d,ck_fd(%rip)
    movl %r10d,ck_kind(%rip)
    leaq ck_ranges(%rip),%rdx
.Lck_size_loop:
    cmpq $0,(%rdx)
    je .Lck_size_done
    addq 8(%rdx),%rax
    addq $16,%rdx
    jmp .Lck_size_loop
.Lck_size_done:
    movq %rax,ck_fixed(%rip)
    ret

# Live static address rdi -> corresponding staged address. All callers use a
# link-time symbol present in the descriptor list; NULL means a programming bug.
ck_pointer:
    leaq ck_ranges(%rip),%r8
    movq ck_payload(%rip),%rax
.Lck_pointer_loop:
    movq (%r8),%rdx
    testq %rdx,%rdx
    jz .Lck_pointer_none
    movq %rdi,%rcx
    subq %rdx,%rcx
    movq 8(%r8),%rdx
    cmpq %rdx,%rcx
    jb .Lck_pointer_found
    addq %rdx,%rax
    addq $16,%r8
    jmp .Lck_pointer_loop
.Lck_pointer_found:
    addq %rcx,%rax
    ret
.Lck_pointer_none:
    xorl %eax,%eax
    ret

# Stable FNV-1a64 checksum detects torn/truncated/mixed records. Validation
# below remains necessary; this unkeyed checksum is not authentication.
ck_hash:
    movabsq $0xcbf29ce484222325,%rax
    movabsq $0x100000001b3,%r8
    testq %rsi,%rsi
    jz .Lck_hash_done
.Lck_hash_loop:
    movzbl (%rdi),%edx
    xorq %rdx,%rax
    imulq %r8,%rax
    incq %rdi
    decq %rsi
    jnz .Lck_hash_loop
.Lck_hash_done:
    ret

term_checkpoint_export:
    pushq %rdi
    call term_materialize_screen
    popq %rdi
    xorl %esi,%esi
    jmp ck_export
term_frame_export:
    movl $1,%esi
ck_export:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $8,%rsp
    call ck_initialize
    movq $-22,%r15
    cmpl $1,term_cols(%rip)
    jb .Lck_export_return
    cmpq $0,term_storage(%rip)
    je .Lck_export_return
    leaq ck_header(%rip),%rdi
    movl $16,%ecx
    xorl %eax,%eax
    rep stosq
    movabsq $0x31504b435954545a,%rax
    movq %rax,ck_header(%rip) # ZTTYCKP1
    movl $1,ck_header+8(%rip)
    movl ck_kind(%rip),%eax
    movl %eax,ck_header+12(%rip)
    movl $CK_HEADER,ck_header+16(%rip)
    movl ck_fixed(%rip),%eax
    movl %eax,ck_header+20(%rip)
    movl term_cols(%rip),%eax
    movl %eax,ck_header+24(%rip)
    movl term_rows(%rip),%eax
    movl %eax,ck_header+28(%rip)
    movq term_screen_bytes(%rip),%rax
    movq %rax,ck_header+48(%rip)
    cmpl $0,ck_kind(%rip)
    jne .Lck_export_frame_plan
    addq %rax,%rax
    movq %rax,ck_header+48(%rip)
    movl term_hist_count(%rip),%eax
    movl %eax,ck_header+32(%rip)
    movl term_hist_capacity(%rip),%eax
    movl %eax,ck_header+36(%rip)
    movq term_hist_bytes(%rip),%rax
    movq %rax,ck_header+56(%rip)
    movl term_cluster_count(%rip),%eax
    movl %eax,ck_pool_count(%rip)
    movl term_link_count(%rip),%eax
    movl %eax,ck_link_count(%rip)
    jmp .Lck_export_sizes
.Lck_export_frame_plan:
    call ck_frame_plan
.Lck_export_sizes:
    movl ck_pool_count(%rip),%eax
    movl %eax,ck_header+40(%rip)
    imulq $272,%rax,%rax
    movq %rax,ck_header+64(%rip)
    movl ck_link_count(%rip),%eax
    movl %eax,ck_header+44(%rip)
    imulq $2320,%rax,%rax
    movq %rax,ck_header+72(%rip)
    addq ck_header+64(%rip),%rax
    addq ck_header+56(%rip),%rax
    addq ck_header+48(%rip),%rax
    addq ck_fixed(%rip),%rax
    movq %rax,ck_payload_size(%rip)
    movq %rax,ck_header+80(%rip)
    movq %rax,%rsi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_export_error
    movq %rax,ck_payload(%rip)
    movq %rax,%rdi
    leaq ck_ranges(%rip),%rbx
.Lck_export_fixed:
    movq (%rbx),%rsi
    testq %rsi,%rsi
    jz .Lck_export_copy_dynamic
    movq 8(%rbx),%rcx
    rep movsb
    addq $16,%rbx
    jmp .Lck_export_fixed
.Lck_export_copy_dynamic:
    call ck_dynamic_addresses
    cmpl $0,ck_kind(%rip)
    jne .Lck_export_copy_frame
    # A full checkpoint stores physical ring rows, not the visible order.
    movq ck_screen(%rip),%r12
    xorl %ebx,%ebx
.Lck_export_primary_rows:
    movl %ebx,%edi
    call term_primary_row_read
    movq %rax,%rsi
    movq %r12,%rdi
    movl term_cols(%rip),%ecx
    leaq (%rcx,%rcx,2),%rcx
    rep movsq
    movq %rdi,%r12
    incl %ebx
    cmpl term_rows(%rip),%ebx
    jb .Lck_export_primary_rows
    movq term_storage(%rip),%rsi
    addq term_screen_bytes(%rip),%rsi
    movq term_screen_bytes(%rip),%rcx
    rep movsb
    movq term_hist(%rip),%rsi
    movq ck_header+56(%rip),%rcx
    rep movsb
    movq term_cluster_pool(%rip),%rsi
    movq ck_header+64(%rip),%rcx
    rep movsb
    movq term_links(%rip),%rsi
    movq ck_header+72(%rip),%rcx
    rep movsb
    jmp .Lck_export_mask_pointers
.Lck_export_copy_frame:
    call ck_frame_copy
.Lck_export_mask_pointers:
    leaq term_links(%rip),%rdi
    call ck_pointer
    movq $0,(%rax)
    leaq term_cluster_pool(%rip),%rdi
    call ck_pointer
    movq $0,(%rax)
    leaq term_hist_wraps(%rip),%rdi
    call ck_pointer
    movq $0,(%rax)
    movq ck_payload(%rip),%rdi
    movq ck_payload_size(%rip),%rsi
    call ck_hash
    movq %rax,ck_header+88(%rip)
    movl ck_fd(%rip),%edi
    leaq ck_header(%rip),%rsi
    movl $CK_HEADER,%edx
    call ck_write_all
    testq %rax,%rax
    jnz .Lck_export_error
    movl ck_fd(%rip),%edi
    movq ck_payload(%rip),%rsi
    movq ck_payload_size(%rip),%rdx
    call ck_write_all
    testq %rax,%rax
    jnz .Lck_export_error
    cmpl $0,ck_kind(%rip)
    jne .Lck_export_error
    movq graphics_checkpoint_write@GOTPCREL(%rip),%rax
    testq %rax,%rax
    jz .Lck_export_error
    movl ck_fd(%rip),%edi
    call *%rax
.Lck_export_error:
    movq %rax,%r15
    call ck_cleanup
.Lck_export_return:
    movq %r15,%rax
    addq $8,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

ck_dynamic_addresses:
    movq ck_payload(%rip),%rax
    addq ck_fixed(%rip),%rax
    movq %rax,ck_screen(%rip)
    addq ck_header+48(%rip),%rax
    movq %rax,ck_history(%rip)
    addq ck_header+56(%rip),%rax
    movq %rax,ck_pool(%rip)
    addq ck_header+64(%rip),%rax
    movq %rax,ck_links(%rip)
    ret

# Enumerate only records used by visible cells. Mapping arrays are bounded and
# reusable; no terminal state is mutated while taking a frame snapshot.
ck_frame_plan:
    # ck_initialize zeroed the planned counts. Both live pools must be empty:
    # an unused OSC8 link is still visited by ck_frame_copy.
    movl term_cluster_count(%rip),%eax
    orl term_link_count(%rip),%eax
    jz .Lck_plan_done
    pushq %rbx
    pushq %r12
    pushq %r13
    leaq ck_cluster_map(%rip),%rdi
    movl $8704,%ecx
    xorl %eax,%eax
    rep stosq
    xorl %r12d,%r12d
.Lck_plan_row:
    movl %r12d,%edi
    call term_view_row
    movq %rax,%rbx
    movl term_cols(%rip),%r13d
.Lck_plan_cell:
    testw $TERM_ATTR_EXTENDED,20(%rbx)
    jz .Lck_plan_next
    movl 8(%rbx),%eax
    testl %eax,%eax
    jz .Lck_plan_next
    cmpl term_cluster_count(%rip),%eax
    ja .Lck_plan_next
    decl %eax
    leaq ck_cluster_map(%rip),%rdx
    cmpl $0,(%rdx,%rax,4)
    jne .Lck_plan_next
    movl ck_pool_count(%rip),%ecx
    incl %ecx
    movl %ecx,ck_pool_count(%rip)
    movl %ecx,(%rdx,%rax,4)
    imulq $272,%rax,%rax
    addq term_cluster_pool(%rip),%rax
    movl 8(%rax),%eax
    testl %eax,%eax
    jz .Lck_plan_next
    decl %eax
    leaq ck_link_map(%rip),%rdx
    cmpl $0,(%rdx,%rax,4)
    jne .Lck_plan_next
    movl ck_link_count(%rip),%ecx
    incl %ecx
    movl %ecx,ck_link_count(%rip)
    movl %ecx,(%rdx,%rax,4)
.Lck_plan_next:
    addq $24,%rbx
    decl %r13d
    jnz .Lck_plan_cell
    incl %r12d
    cmpl term_rows(%rip),%r12d
    jb .Lck_plan_row
    popq %r13
    popq %r12
    popq %rbx
.Lck_plan_done:
    ret

ck_frame_copy:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    leaq term_frame_view_offset(%rip),%rdi
    call ck_pointer
    movl term_view_offset(%rip),%edx
    addl term_frame_view_offset(%rip),%edx
    movl %edx,(%rax)
    leaq term_frame_history_count(%rip),%rdi
    call ck_pointer
    movl term_hist_count(%rip),%edx
    addl term_frame_history_count(%rip),%edx
    movl %edx,(%rax)
    leaq ck_frame_zero(%rip),%rbx
.Lck_frame_zero_loop:
    movq (%rbx),%rdi
    testq %rdi,%rdi
    jz .Lck_frame_set_counts
    call ck_pointer
    movl $0,(%rax)
    addq $8,%rbx
    jmp .Lck_frame_zero_loop
.Lck_frame_set_counts:
    leaq term_shell_records(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    leaq term_protocol_bss_end(%rip),%rcx
    leaq term_shell_records(%rip),%rdx
    subq %rdx,%rcx
    xorl %eax,%eax
    rep stosb
    leaq term_csi(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    movl $(128+4096+64),%ecx
    xorl %eax,%eax
    rep stosb
    leaq term_cluster_count(%rip),%rdi
    call ck_pointer
    movl ck_pool_count(%rip),%edx
    movl %edx,(%rax)
    leaq term_link_count(%rip),%rdi
    call ck_pointer
    movl ck_link_count(%rip),%edx
    movl %edx,(%rax)
    leaq term_main_saved_state+44(%rip),%rdi
    call ck_pointer
    movl $0,(%rax)
    leaq term_alt_saved_state+44(%rip),%rdi
    call ck_pointer
    movl $0,(%rax)
    cmpl $0,term_view_offset(%rip)
    je .Lck_frame_wraps
    leaq term_cursor_visible(%rip),%rdi
    call ck_pointer
    movl $0,(%rax)
.Lck_frame_wraps:
    leaq term_screen_wraps(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    movq %rax,%r13
    movl $128,%ecx
    xorl %eax,%eax
    rep stosq
    movl term_alt_active(%rip),%eax
    shll $9,%eax
    addq %rax,%r13
    movq ck_screen(%rip),%rbx
    xorl %r12d,%r12d
.Lck_frame_rows:
    movl %r12d,%edi
    call term_view_wrap_columns
    movw %ax,(%r13,%r12,2)
    movl %r12d,%edi
    call term_view_row
    movq %rax,%rsi
    movq %rbx,%rdi
    movl term_cols(%rip),%ecx
    leal (%rcx,%rcx,2),%ecx
    rep movsq
    movl term_cols(%rip),%ebp
.Lck_frame_cells:
    testw $TERM_ATTR_EXTENDED,20(%rbx)
    jz .Lck_frame_next_cell
    movl 8(%rbx),%eax
    decl %eax
    leaq ck_cluster_map(%rip),%rdx
    movl (%rdx,%rax,4),%eax
    movl %eax,8(%rbx)
.Lck_frame_next_cell:
    addq $24,%rbx
    decl %ebp
    jnz .Lck_frame_cells
    incl %r12d
    cmpl term_rows(%rip),%r12d
    jb .Lck_frame_rows
    xorl %ebx,%ebx
.Lck_frame_pool:
    cmpl term_cluster_count(%rip),%ebx
    jae .Lck_frame_links_start
    leaq ck_cluster_map(%rip),%rdx
    movl (%rdx,%rbx,4),%eax
    testl %eax,%eax
    jz .Lck_frame_pool_next
    decl %eax
    imulq $272,%rax,%rax
    addq ck_pool(%rip),%rax
    movq %rax,%r12
    movq %rax,%rdi
    imulq $272,%rbx,%rsi
    addq term_cluster_pool(%rip),%rsi
    movl $34,%ecx
    rep movsq
    movl 8(%r12),%eax
    testl %eax,%eax
    jz .Lck_frame_pool_next
    decl %eax
    leaq ck_link_map(%rip),%rdx
    movl (%rdx,%rax,4),%eax
    movl %eax,8(%r12)
.Lck_frame_pool_next:
    incl %ebx
    jmp .Lck_frame_pool
.Lck_frame_links_start:
    xorl %ebx,%ebx
.Lck_frame_links:
    cmpl term_link_count(%rip),%ebx
    jae .Lck_frame_copy_done
    leaq ck_link_map(%rip),%rdx
    movl (%rdx,%rbx,4),%eax
    testl %eax,%eax
    jz .Lck_frame_link_next
    decl %eax
    imulq $2320,%rax,%rdi
    addq ck_links(%rip),%rdi
    imulq $2320,%rbx,%rsi
    addq term_links(%rip),%rsi
    movl $290,%ecx
    rep movsq
.Lck_frame_link_next:
    incl %ebx
    jmp .Lck_frame_links
.Lck_frame_copy_done:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

term_checkpoint_import:
    xorl %esi,%esi
    jmp ck_import
term_frame_import:
    movl $1,%esi
ck_import:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $72,%rsp
    call ck_initialize
    movl ck_fd(%rip),%edi
    leaq ck_header(%rip),%rsi
    movl $CK_HEADER,%edx
    call ck_read_all
    testq %rax,%rax
    jnz .Lck_import_error
    call ck_validate_header
    testq %rax,%rax
    jnz .Lck_import_error
    movq ck_payload_size(%rip),%rsi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_import_error
    movq %rax,ck_payload(%rip)
    movq %rax,%rsi
    movl ck_fd(%rip),%edi
    movq ck_payload_size(%rip),%rdx
    call ck_read_all
    testq %rax,%rax
    jnz .Lck_import_error
    movq ck_payload(%rip),%rdi
    movq ck_payload_size(%rip),%rsi
    call ck_hash
    cmpq ck_header+88(%rip),%rax
    jne .Lck_import_invalid
    call ck_dynamic_addresses
    call ck_validate_payload
    testq %rax,%rax
    jnz .Lck_import_error
    call ck_prepare_storage
    testq %rax,%rax
    jnz .Lck_import_error
    cmpl $0,ck_kind(%rip)
    jne .Lck_import_commit
    movq graphics_checkpoint_read@GOTPCREL(%rip),%rax
    testq %rax,%rax
    jz .Lck_import_commit
    movl ck_fd(%rip),%edi
    call *%rax
    testq %rax,%rax
    jnz .Lck_import_error
.Lck_import_commit:
    call ck_rows_commit
    xorl %eax,%eax
    jmp .Lck_import_error
.Lck_import_invalid:
    movq $-22,%rax
.Lck_import_error:
    movq %rax,%r15
    call ck_cleanup
    movq %r15,%rax
    addq $72,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

ck_validate_header:
    movabsq $0x31504b435954545a,%rax
    cmpq ck_header(%rip),%rax
    jne .Lck_invalid
    cmpl $1,ck_header+8(%rip)
    jne .Lck_invalid
    movl ck_kind(%rip),%eax
    cmpl ck_header+12(%rip),%eax
    jne .Lck_invalid
    cmpl $CK_HEADER,ck_header+16(%rip)
    jne .Lck_invalid
    movl ck_fixed(%rip),%eax
    cmpl ck_header+20(%rip),%eax
    jne .Lck_invalid
    movl ck_header+24(%rip),%eax
    decl %eax
    cmpl $511,%eax
    ja .Lck_invalid
    movl ck_header+28(%rip),%eax
    decl %eax
    cmpl $255,%eax
    ja .Lck_invalid
    incl %eax
    imull ck_header+24(%rip),%eax
    imulq $24,%rax,%rax
    leaq (%rax,%rax),%rdx
    movq %rdx,ck_alloc_screen_size(%rip)
    cmpl $0,ck_kind(%rip)
    cmoveq %rdx,%rax
    cmpq ck_header+48(%rip),%rax
    jne .Lck_invalid
    movl ck_header+36(%rip),%ecx
    cmpl $100000,%ecx
    ja .Lck_invalid
    cmpl %ecx,ck_header+32(%rip)
    ja .Lck_invalid
    movl ck_header+24(%rip),%eax
    imull $24,%eax,%eax
    addl $2,%eax
    imulq %rcx,%rax
    cmpq $8388608,%rax
    ja .Lck_invalid
    cmpq ck_header+56(%rip),%rax
    jne .Lck_invalid
    cmpl $0,ck_kind(%rip)
    je .Lck_header_pool
    testq %rax,%rax
    jnz .Lck_invalid
.Lck_header_pool:
    movl ck_header+40(%rip),%eax
    cmpl $16384,%eax
    ja .Lck_invalid
    imulq $272,%rax,%rax
    cmpq ck_header+64(%rip),%rax
    jne .Lck_invalid
    movl ck_header+44(%rip),%eax
    cmpl $1024,%eax
    ja .Lck_invalid
    imulq $2320,%rax,%rax
    cmpq ck_header+72(%rip),%rax
    jne .Lck_invalid
    addq ck_header+64(%rip),%rax
    addq ck_header+56(%rip),%rax
    addq ck_header+48(%rip),%rax
    addq ck_fixed(%rip),%rax
    cmpq ck_header+80(%rip),%rax
    jne .Lck_invalid
    cmpq $CK_MAX_PAYLOAD,%rax
    ja .Lck_invalid
    movq %rax,ck_payload_size(%rip)
    movq ck_header+96(%rip),%rax
    orq ck_header+104(%rip),%rax
    orq ck_header+112(%rip),%rax
    orq ck_header+120(%rip),%rax
    jnz .Lck_invalid
    xorl %eax,%eax
    ret
.Lck_invalid:
    movq $-22,%rax
    ret

# Fixed-state validation is deliberately independent of the checksum. Every
# dynamic count and saved index that will be dereferenced after import has a
# checked bound before the existing model can be replaced.
ck_validate_payload:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    subq $8,%rsp
    leaq ck_scalar_ranges(%rip),%rbx
.Lck_validate_scalars:
    movq (%rbx),%rdi
    testq %rdi,%rdi
    jz .Lck_validate_dimensions
    call ck_pointer
    movl (%rax),%eax
    cmpl 8(%rbx),%eax
    jb .Lck_payload_bad
    cmpl 12(%rbx),%eax
    ja .Lck_payload_bad
    addq $16,%rbx
    jmp .Lck_validate_scalars
.Lck_validate_dimensions:
    leaq term_color_source(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    movl %edx,%ecx
    shll $24,%ecx
    andl $256,%edx
    shll $6,%edx
    orl %ecx,%edx
    cmpl 4(%rax),%edx
    jne .Lck_payload_bad
    leaq term_palette(%rip),%rdi
    call ck_pointer
    movl $16,%ecx
.Lck_validate_palette:
    cmpl $0xffffff,(%rax)
    ja .Lck_payload_bad
    addq $4,%rax
    loop .Lck_validate_palette
    leaq term_cols(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl ck_header+24(%rip),%edx
    jne .Lck_payload_bad
    movl 4(%rax),%edx
    cmpl ck_header+28(%rip),%edx
    jne .Lck_payload_bad
    leaq term_hist_capacity(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl ck_header+36(%rip),%edx
    jne .Lck_payload_bad
    movl 4(%rax),%ecx
    cmpl ck_header+32(%rip),%ecx
    jne .Lck_payload_bad
    movl 8(%rax),%eax
    testl %edx,%edx
    jnz .Lck_validate_hist_start
    testl %eax,%eax
    jnz .Lck_payload_bad
    jmp .Lck_validate_view
.Lck_validate_hist_start:
    cmpl %edx,%eax
    jae .Lck_payload_bad
.Lck_validate_view:
    leaq term_view_offset(%rip),%rdi
    call ck_pointer
    movl (%rax),%eax
    cmpl ck_header+32(%rip),%eax
    ja .Lck_payload_bad
    leaq term_frame_view_offset(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl 4(%rax),%edx
    ja .Lck_payload_bad
    leaq term_primary_line(%rip),%rdi
    call ck_pointer
    movl ck_header+32(%rip),%edx
    cmpq %rdx,(%rax)
    jb .Lck_payload_bad
    leaq term_cluster_count(%rip),%rdi
    call ck_pointer
    movl (%rax),%eax
    cmpl ck_header+40(%rip),%eax
    jne .Lck_payload_bad
    leaq term_link_count(%rip),%rdi
    call ck_pointer
    movl (%rax),%eax
    cmpl ck_header+44(%rip),%eax
    jne .Lck_payload_bad
    leaq term_links(%rip),%rdi
    call ck_pointer
    cmpq $0,(%rax)
    jne .Lck_payload_bad
    leaq term_cluster_pool(%rip),%rdi
    call ck_pointer
    cmpq $0,(%rax)
    jne .Lck_payload_bad
    leaq term_hist_wraps(%rip),%rdi
    call ck_pointer
    cmpq $0,(%rax)
    jne .Lck_payload_bad
    leaq ck_x_fields(%rip),%rdi
    movl ck_header+24(%rip),%esi
    decl %esi
    call ck_validate_field_list
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq ck_y_fields(%rip),%rdi
    movl ck_header+28(%rip),%esi
    decl %esi
    call ck_validate_field_list
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq ck_link_fields(%rip),%rdi
    movl ck_header+44(%rip),%esi
    call ck_validate_field_list
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_top(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl 4(%rax),%edx
    ja .Lck_payload_bad
    leaq term_main_top(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl 4(%rax),%edx
    ja .Lck_payload_bad
    leaq term_alt_top(%rip),%rdi
    call ck_pointer
    movl (%rax),%edx
    cmpl 4(%rax),%edx
    ja .Lck_payload_bad
    leaq term_cursor_blink(%rip),%rdi
    call ck_pointer
    movl (%rax),%eax
    incl %eax
    cmpl $2,%eax
    ja .Lck_payload_bad
    leaq term_mouse_tracking(%rip),%rdi
    call ck_pointer
    movl (%rax),%eax
    testl %eax,%eax
    jz .Lck_validate_saved
    cmpl $9,%eax
    je .Lck_validate_saved
    cmpl $1000,%eax
    je .Lck_validate_saved
    cmpl $1002,%eax
    je .Lck_validate_saved
    cmpl $1003,%eax
    jne .Lck_payload_bad
.Lck_validate_saved:
    leaq term_saved_x(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    call ck_validate_saved
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_main_saved_state(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    call ck_validate_saved
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_alt_saved_state(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    call ck_validate_saved
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_title(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    movl $256,%ecx
    call ck_validate_nul
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_status(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    movl $64,%ecx
    call ck_validate_nul
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_cwd(%rip),%rdi
    call ck_pointer
    movq %rax,%rdi
    movl $2049,%ecx
    call ck_validate_nul
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_csi(%rip),%rdi
    call ck_pointer
    movl $32,%ecx
.Lck_validate_csi:
    cmpl $65535,(%rax)
    ja .Lck_payload_bad
    addq $4,%rax
    loop .Lck_validate_csi
    leaq term_csi_sep(%rip),%rdi
    call ck_pointer
    movl $32,%ecx
.Lck_validate_sep:
    movzbl (%rax),%edx
    testl %edx,%edx
    jz .Lck_validate_sep_next
    cmpl $':',%edx
    je .Lck_validate_sep_next
    cmpl $';',%edx
    jne .Lck_payload_bad
.Lck_validate_sep_next:
    incq %rax
    loop .Lck_validate_sep
    leaq term_tabs(%rip),%rdi
    call ck_pointer
    movl $512,%ecx
.Lck_validate_tabs:
    cmpb $1,(%rax)
    ja .Lck_payload_bad
    incq %rax
    loop .Lck_validate_tabs
    leaq term_keyboards(%rip),%rdi
    call ck_pointer
    movq %rax,%rbx
    movl $2,%ebp
.Lck_validate_keyboard:
    cmpl $31,(%rbx)
    ja .Lck_payload_bad
    cmpl $32,4(%rbx)
    ja .Lck_payload_bad
    leaq 8(%rbx),%rax
    movl $32,%ecx
.Lck_validate_keys:
    cmpb $31,(%rax)
    ja .Lck_payload_bad
    incq %rax
    loop .Lck_validate_keys
    addq $40,%rbx
    decl %ebp
    jnz .Lck_validate_keyboard
    leaq term_screen_wraps(%rip),%rdi
    call ck_pointer
    movl $512,%ecx
    movl ck_header+24(%rip),%edx
.Lck_validate_wraps:
    movzwl (%rax),%esi
    cmpl %edx,%esi
    ja .Lck_payload_bad
    addq $2,%rax
    loop .Lck_validate_wraps
    leaq term_shell_records(%rip),%rdi
    call ck_pointer
    movq %rax,%rbx
    movl $128,%ebp
.Lck_validate_shell:
    leaq 8(%rbx),%rax
    movl $4,%ecx
.Lck_validate_shell_position:
    cmpl $512,8(%rax)
    ja .Lck_payload_bad
    cmpl $1,12(%rax)
    ja .Lck_payload_bad
    addq $16,%rax
    loop .Lck_validate_shell_position
    cmpl $1,76(%rbx)
    ja .Lck_payload_bad
    cmpl $1,80(%rbx)
    ja .Lck_payload_bad
    addq $96,%rbx
    decl %ebp
    jnz .Lck_validate_shell
    call ck_validate_records
    testq %rax,%rax
    jnz .Lck_payload_bad
    movq ck_screen(%rip),%rdi
    movl ck_header+28(%rip),%esi
    cmpl $0,ck_kind(%rip)
    jne .Lck_validate_screen_cells
    addl %esi,%esi
.Lck_validate_screen_cells:
    call ck_validate_rows
    testq %rax,%rax
    jnz .Lck_payload_bad
    leaq term_hist_start(%rip),%rdi
    call ck_pointer
    movl (%rax),%ebx
    movl ck_header+32(%rip),%ebp
.Lck_validate_history:
    testl %ebp,%ebp
    jz .Lck_payload_ok
    movl ck_header+24(%rip),%eax
    imulq $24,%rax,%r12
    imulq %rbx,%rax
    imulq $24,%rax,%rax
    addq ck_history(%rip),%rax
    movq %rax,%rdi
    movl $1,%esi
    call ck_validate_rows
    testq %rax,%rax
    jnz .Lck_payload_bad
    movl ck_header+36(%rip),%eax
    imulq %r12,%rax
    addq ck_history(%rip),%rax
    movzwl (%rax,%rbx,2),%eax
    cmpl ck_header+24(%rip),%eax
    ja .Lck_payload_bad
    incl %ebx
    cmpl ck_header+36(%rip),%ebx
    jb .Lck_validate_history_next
    xorl %ebx,%ebx
.Lck_validate_history_next:
    decl %ebp
    jmp .Lck_validate_history
.Lck_payload_ok:
    xorl %eax,%eax
    jmp .Lck_payload_return
.Lck_payload_bad:
    movq $-22,%rax
.Lck_payload_return:
    addq $8,%rsp
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

ck_validate_field_list:
    pushq %rbx
    pushq %r12
    subq $8,%rsp
    movq %rdi,%rbx
    movl %esi,%r12d
.Lck_fields_loop:
    movq (%rbx),%rdi
    testq %rdi,%rdi
    jz .Lck_fields_ok
    call ck_pointer
    cmpl %r12d,(%rax)
    ja .Lck_fields_bad
    addq $8,%rbx
    jmp .Lck_fields_loop
.Lck_fields_ok:
    xorl %eax,%eax
    jmp .Lck_fields_return
.Lck_fields_bad:
    movq $-22,%rax
.Lck_fields_return:
    addq $8,%rsp
    popq %r12
    popq %rbx
    ret

ck_validate_saved:
    movl (%rdi),%eax
    cmpl ck_header+24(%rip),%eax
    jae .Lck_invalid
    movl 4(%rdi),%eax
    cmpl ck_header+28(%rip),%eax
    jae .Lck_invalid
    cmpl $0xffffff,8(%rdi)
    ja .Lck_invalid
    cmpl $0xffffff,12(%rdi)
    ja .Lck_invalid
    cmpl $511,16(%rdi)
    ja .Lck_invalid
    cmpl $1,20(%rdi)
    ja .Lck_invalid
    cmpl $1,24(%rdi)
    ja .Lck_invalid
    testl $~256,28(%rdi)
    jnz .Lck_invalid
    cmpl $1,32(%rdi)
    ja .Lck_invalid
    cmpl $1,36(%rdi)
    ja .Lck_invalid
    cmpl $1,40(%rdi)
    ja .Lck_invalid
    movl 44(%rdi),%eax
    cmpl ck_header+44(%rip),%eax
    ja .Lck_invalid
    cmpl $0x1ffffff,48(%rdi)
    ja .Lck_invalid
    cmpl $0xffffff,52(%rdi)
    ja .Lck_invalid
    cmpl $0xffffff,56(%rdi)
    ja .Lck_invalid
    cmpl $323,60(%rdi)
    ja .Lck_invalid
    xorl %eax,%eax
    ret

ck_validate_nul:
    xorl %eax,%eax
    repne scasb
    jne .Lck_invalid
    ret

# Strict UTF8 on a bounded, nonempty metadata string. C0/C1 controls and NUL
# are never emitted into cell text or cleaned OSC8 link fields by the parser.
ck_validate_utf8:
    movq %rdi,%r8
    leaq (%rdi,%rsi),%r9
.Lck_utf_next:
    cmpq %r9,%r8
    jae .Lck_utf_ok
    movzbl (%r8),%eax
    movl $1,%edx
    testb $0x80,%al
    jz .Lck_utf_scalar
    cmpl $0xc2,%eax
    jb .Lck_invalid
    cmpl $0xdf,%eax
    ja .Lck_utf_three
    andl $31,%eax
    movl $2,%edx
    movl $0x80,%r10d
    jmp .Lck_utf_cont
.Lck_utf_three:
    cmpl $0xef,%eax
    ja .Lck_utf_four
    andl $15,%eax
    movl $3,%edx
    movl $0x800,%r10d
    jmp .Lck_utf_cont
.Lck_utf_four:
    cmpl $0xf4,%eax
    ja .Lck_invalid
    andl $7,%eax
    movl $4,%edx
    movl $0x10000,%r10d
.Lck_utf_cont:
    leaq (%r8,%rdx),%rcx
    cmpq %r9,%rcx
    ja .Lck_invalid
    movl $1,%ecx
.Lck_utf_cont_loop:
    movzbl (%r8,%rcx),%edi
    movl %edi,%r11d
    andl $0xc0,%edi
    cmpl $0x80,%edi
    jne .Lck_invalid
    andl $63,%r11d
    shll $6,%eax
    orl %r11d,%eax
    incl %ecx
    cmpl %edx,%ecx
    jb .Lck_utf_cont_loop
    cmpl %r10d,%eax
    jb .Lck_invalid
    cmpl $0x10ffff,%eax
    ja .Lck_invalid
    cmpl $0xd800,%eax
    jb .Lck_utf_scalar
    cmpl $0xdfff,%eax
    jbe .Lck_invalid
.Lck_utf_scalar:
    cmpl $32,%eax
    jb .Lck_invalid
    cmpl $127,%eax
    jb .Lck_utf_advance
    cmpl $159,%eax
    jbe .Lck_invalid
.Lck_utf_advance:
    addq %rdx,%r8
    jmp .Lck_utf_next
.Lck_utf_ok:
    xorl %eax,%eax
    ret

ck_validate_records:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movq ck_links(%rip),%rbx
    movl ck_header+44(%rip),%ebp
.Lck_link_validate:
    testl %ebp,%ebp
    jz .Lck_pool_validate_start
    movzwl (%rbx),%r12d
    cmpl $256,%r12d
    ja .Lck_records_bad
    movzwl 2(%rbx),%r13d
    testl %r13d,%r13d
    jz .Lck_records_bad
    cmpl $2048,%r13d
    ja .Lck_records_bad
    cmpb $0,4(%rbx,%r12)
    jne .Lck_records_bad
    cmpb $0,264(%rbx,%r13)
    jne .Lck_records_bad
    leaq 4(%rbx),%rdi
    movl %r12d,%esi
    call ck_validate_utf8
    testq %rax,%rax
    jnz .Lck_records_bad
    leaq 264(%rbx),%rdi
    movl %r13d,%esi
    call ck_validate_utf8
    testq %rax,%rax
    jnz .Lck_records_bad
    addq $2320,%rbx
    decl %ebp
    jmp .Lck_link_validate
.Lck_pool_validate_start:
    movq ck_pool(%rip),%rbx
    movl ck_header+40(%rip),%ebp
    xorl %r14d,%r14d
.Lck_pool_validate:
    testl %ebp,%ebp
    jz .Lck_records_ok
    movzwl 4(%rbx),%r12d
    testl %r12d,%r12d
    jz .Lck_pool_validate_next
    cmpl $256,%r12d
    ja .Lck_records_bad
    cmpw $0,6(%rbx)
    jne .Lck_records_bad
    leal 16(%r12,%r14),%r14d
    cmpl $1048576,%r14d
    ja .Lck_records_bad
    movl 8(%rbx),%eax
    cmpl ck_header+44(%rip),%eax
    ja .Lck_records_bad
    cmpl $0x1ffffff,12(%rbx)
    ja .Lck_records_bad
    leaq 16(%rbx),%rdi
    movl %r12d,%esi
    call ck_validate_utf8
    testq %rax,%rax
    jnz .Lck_records_bad
    # Recompute the immutable record hash after dense frame link remapping.
    movl $2166136261,%eax
    xorl %ecx,%ecx
.Lck_record_hash:
    movzbl 16(%rbx,%rcx),%edx
    xorl %edx,%eax
    imull $16777619,%eax,%eax
    incl %ecx
    cmpl %r12d,%ecx
    jb .Lck_record_hash
    xorl 8(%rbx),%eax
    imull $16777619,%eax,%eax
    xorl 12(%rbx),%eax
    imull $16777619,%eax,%eax
    movl %eax,(%rbx)
.Lck_pool_validate_next:
    addq $272,%rbx
    decl %ebp
    jmp .Lck_pool_validate
.Lck_records_ok:
    xorl %eax,%eax
    jmp .Lck_records_return
.Lck_records_bad:
    movq $-22,%rax
.Lck_records_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Validate complete rows, including exact wide-head/tail adjacency. The caller
# supplies only bounds already checked against the allocated payload lengths.
ck_validate_rows:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movq %rdi,%rbx
    movl %esi,%ebp
.Lck_rows_loop:
    testl %ebp,%ebp
    jz .Lck_rows_ok
    xorl %r12d,%r12d
    xorl %r13d,%r13d
.Lck_rows_cell:
    cmpl $0xffffff,12(%rbx)
    ja .Lck_rows_bad
    cmpl $0xffffff,16(%rbx)
    ja .Lck_rows_bad
    testw $~0xc1ff,20(%rbx)
    jnz .Lck_rows_bad
    movq %rbx,%rdi
    call term_cell_color_sources
    cmpl $323,%eax
    ja .Lck_rows_bad
    movzbl 22(%rbx),%r14d
    cmpl $2,%r14d
    ja .Lck_rows_bad
    testl %r14d,%r14d
    jnz .Lck_rows_head
    cmpl $2,%r13d
    jne .Lck_rows_bad
    movq (%rbx),%rax
    movl 8(%rbx),%edx
    orq %rdx,%rax
    jnz .Lck_rows_bad
    testw $~TERM_ATTR_COLOR_SOURCE,20(%rbx)
    jnz .Lck_rows_bad
    jmp .Lck_rows_advance
.Lck_rows_head:
    cmpl $2,%r13d
    je .Lck_rows_bad
    movl (%rbx),%eax
    call ck_validate_scalar
    testq %rax,%rax
    jnz .Lck_rows_bad
    movl 4(%rbx),%eax
    call ck_validate_scalar
    testq %rax,%rax
    jnz .Lck_rows_bad
    testw $TERM_ATTR_EXTENDED,20(%rbx)
    jnz .Lck_rows_record
    movl 8(%rbx),%eax
    call ck_validate_scalar
    testq %rax,%rax
    jnz .Lck_rows_bad
    jmp .Lck_rows_advance
.Lck_rows_record:
    movl 8(%rbx),%eax
    testl %eax,%eax
    jz .Lck_rows_bad
    cmpl ck_header+40(%rip),%eax
    ja .Lck_rows_bad
    decl %eax
    imulq $272,%rax,%rax
    addq ck_pool(%rip),%rax
    cmpw $0,4(%rax)
    je .Lck_rows_bad
    leaq 16(%rax),%rdi
    call term_utf8_decode
    cmpl (%rbx),%eax
    jne .Lck_rows_bad
.Lck_rows_advance:
    movl %r14d,%r13d
    addq $24,%rbx
    incl %r12d
    cmpl ck_header+24(%rip),%r12d
    jb .Lck_rows_cell
    cmpl $2,%r13d
    je .Lck_rows_bad
    decl %ebp
    jmp .Lck_rows_loop
.Lck_rows_ok:
    xorl %eax,%eax
    jmp .Lck_rows_return
.Lck_rows_bad:
    movq $-22,%rax
.Lck_rows_return:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
ck_validate_scalar:
    cmpl $0x10ffff,%eax
    ja .Lck_invalid
    cmpl $0xd800,%eax
    jb .Lck_scalar_ok
    cmpl $0xdfff,%eax
    jbe .Lck_invalid
.Lck_scalar_ok:
    xorl %eax,%eax
    ret

ck_prepare_storage:
    pushq %rbx
    movq ck_alloc_screen_size(%rip),%rsi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_prepare_return
    movq %rax,ck_new_storage(%rip)
    cmpl $0,ck_kind(%rip)
    je .Lck_prepare_primary
    leaq term_alt_active(%rip),%rdi
    call ck_pointer
    cmpl $0,(%rax)
    je .Lck_prepare_primary
    # Alternate-only frame: the pending primary remains entirely implicit.
    movq ck_new_storage(%rip),%rdi
    addq ck_header+48(%rip),%rdi
    movq ck_screen(%rip),%rsi
    movq ck_header+48(%rip),%rcx
    rep movsb
    jmp .Lck_prepare_history
.Lck_prepare_primary:
    call ck_copy_primary
    cmpl $0,ck_kind(%rip)
    jne .Lck_prepare_history
    movq ck_header+48(%rip),%rcx
    shrq $1,%rcx
    movq ck_new_storage(%rip),%rdi
    addq %rcx,%rdi
    movq ck_screen(%rip),%rsi
    addq %rcx,%rsi
    rep movsb
.Lck_prepare_history:
    movq ck_header+56(%rip),%rsi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_prepare_return
    movq %rax,ck_new_history(%rip)
    movq %rax,%rdi
    movq ck_history(%rip),%rsi
    movq ck_header+56(%rip),%rcx
    rep movsb
    cmpq $0,ck_header+64(%rip)
    je .Lck_prepare_links
    movl $CK_POOL_ALLOCATION,%esi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_prepare_return
    movq %rax,ck_new_pool(%rip)
    movq %rax,%rdi
    movq ck_pool(%rip),%rsi
    movq ck_header+64(%rip),%rcx
    rep movsb
.Lck_prepare_links:
    cmpq $0,ck_header+72(%rip)
    je .Lck_prepare_ok
    movl $CK_LINK_ALLOCATION,%esi
    call ck_allocate
    cmpq $-4095,%rax
    jae .Lck_prepare_return
    movq %rax,ck_new_links(%rip)
    movq %rax,%rdi
    movq ck_links(%rip),%rsi
    movq ck_header+72(%rip),%rcx
    rep movsb
.Lck_prepare_ok:
    xorl %eax,%eax
.Lck_prepare_return:
    popq %rbx
    ret

# Copy only noncanonical primary rows into a fresh zero allocation. Every
# predicate uses the staged model; failed validation/allocation/graphics import
# must leave the live bitmap and default-blank template byte-for-byte intact.
ck_copy_primary:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    movq ck_new_storage(%rip),%r12
    movq ck_screen(%rip),%r13
    leaq term_default_fg(%rip),%rdi
    call ck_pointer
    movq (%rax),%r14
    movl ck_header+24(%rip),%ebp
    xorl %ebx,%ebx
.Lck_copy_primary_row:
    movq %r13,%rdi
    movl %ebp,%esi
    movq %r14,%rdx
    call term_primary_cells_blank
    testl %eax,%eax
    jnz .Lck_copy_primary_next
    movq %r12,%rdi
    movq %r13,%rsi
    leaq (%rbp,%rbp,2),%rcx
    rep movsq
    leaq ck_new_primary_rows(%rip),%rax
    movb $1,(%rax,%rbx)
.Lck_copy_primary_next:
    imull $24,%ebp,%eax
    addq %rax,%r12
    addq %rax,%r13
    incl %ebx
    cmpl ck_header+28(%rip),%ebx
    jb .Lck_copy_primary_row
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

ck_commit:
    pushq %rbx
    # Clipboard authorization is a frontend transaction, not terminal model
    # state. Successful reload cancels an old transfer and discards any
    # imported partial OSC52 until its terminator; failures never reach here.
    movl $1,%edi
    xorl %esi,%esi
    call term_clipboard_end
    leaq term_osc_clipboard(%rip),%rdi
    call ck_pointer
    cmpl $0,(%rax)
    je .Lck_commit_release
    movl $0,(%rax)
    leaq term_osc_overflow(%rip),%rdi
    call ck_pointer
    movl $1,(%rax)
.Lck_commit_release:
    movq term_storage(%rip),%rdi
    movq term_screen_bytes(%rip),%rsi
    addq %rsi,%rsi
    call ck_unmap
    movq term_hist(%rip),%rdi
    movq term_hist_bytes(%rip),%rsi
    call ck_unmap
    movq term_cluster_pool(%rip),%rdi
    movl $CK_POOL_ALLOCATION,%esi
    call ck_unmap
    movq term_links(%rip),%rdi
    movl $CK_LINK_ALLOCATION,%esi
    call ck_unmap
    movq ck_payload(%rip),%rsi
    leaq ck_ranges(%rip),%rbx
.Lck_commit_fixed:
    movq (%rbx),%rdi
    testq %rdi,%rdi
    jz .Lck_commit_dynamic
    movq 8(%rbx),%rcx
    leaq term_protocol_bss_start(%rip),%rax
    cmpq %rax,%rdi
    je .Lck_commit_protocol
    # This independent 1024-byte range often stays zero across frames. Reuse
    # the exact compare/copy loop; nonzero-to-zero imports must still write.
    leaq term_screen_wraps(%rip),%rax
    cmpq %rax,%rdi
    je .Lck_commit_tail_vector
    rep movsb
.Lck_commit_fixed_next:
    addq $16,%rbx
    jmp .Lck_commit_fixed
.Lck_commit_protocol:
    leaq term_shell_records(%rip),%rcx
    subq %rdi,%rcx
    rep movsb
    # Full checkpoints retain every opaque byte. Frames normally have a zero
    # shell table, but old/noncanonical frames may contain valid nonzero tails.
    cmpl $0,ck_kind(%rip)
    je .Lck_commit_shell_copy
    movq %rsi,%rdi
    movl $(12288/8),%ecx
    xorl %eax,%eax
    repe scasq
    leaq term_shell_records(%rip),%rdi
    jne .Lck_commit_shell_copy
    cmpl $0,term_shell_records_dirty(%rip)
    je .Lck_commit_shell_skip
    movl $(12288/8),%ecx
    rep stosq
    movl $0,term_shell_records_dirty(%rip)
    addq $12288,%rsi
    jmp .Lck_commit_protocol_tail
.Lck_commit_shell_skip:
    addq $12288,%rdi
    addq $12288,%rsi
    jmp .Lck_commit_protocol_tail
.Lck_commit_shell_copy:
    movl $1,term_shell_records_dirty(%rip)
    movl $12288,%ecx
    rep movsb
.Lck_commit_protocol_tail:
    leaq term_protocol_bss_end(%rip),%rcx
    subq %rdi,%rcx
    # Frames usually carry zero here. Preserve every opaque byte, including
    # padding and full-checkpoint partial strings, without privately writing
    # an already equal zero page. Both addresses may be unaligned.
    cmpq $16,%rcx
    jb .Lck_commit_tail_qword
.Lck_commit_tail_vector:
    movdqu (%rsi),%xmm0
    movdqu (%rdi),%xmm1
    pcmpeqb %xmm0,%xmm1
    pmovmskb %xmm1,%eax
    cmpl $65535,%eax
    je .Lck_commit_tail_vector_next
    movdqu %xmm0,(%rdi)
.Lck_commit_tail_vector_next:
    addq $16,%rsi
    addq $16,%rdi
    subq $16,%rcx
    cmpq $16,%rcx
    jae .Lck_commit_tail_vector
.Lck_commit_tail_qword:
    cmpq $8,%rcx
    jb .Lck_commit_tail_bytes
    movq (%rsi),%rax
    cmpq (%rdi),%rax
    je .Lck_commit_tail_qword_next
    movq %rax,(%rdi)
.Lck_commit_tail_qword_next:
    addq $8,%rsi
    addq $8,%rdi
    subq $8,%rcx
.Lck_commit_tail_bytes:
    testq %rcx,%rcx
    jz .Lck_commit_fixed_next
.Lck_commit_tail_byte:
    movzbl (%rsi),%eax
    cmpb (%rdi),%al
    je .Lck_commit_tail_byte_next
    movb %al,(%rdi)
.Lck_commit_tail_byte_next:
    incq %rsi
    incq %rdi
    decq %rcx
    jnz .Lck_commit_tail_byte
    jmp .Lck_commit_fixed_next
.Lck_commit_dynamic:
    movq ck_new_storage(%rip),%rax
    movq %rax,term_storage(%rip)
    movq ck_alloc_screen_size(%rip),%rdx
    shrq $1,%rdx
    movq %rdx,term_screen_bytes(%rip)
    cmpl $0,term_alt_active(%rip)
    je .Lck_commit_cells
    addq %rdx,%rax
.Lck_commit_cells:
    movq %rax,term_cells(%rip)
    movq ck_new_history(%rip),%rax
    movq %rax,term_hist(%rip)
    testq %rax,%rax
    jz .Lck_commit_history_wraps
    movl term_cols(%rip),%edx
    imull term_hist_capacity(%rip),%edx
    imulq $24,%rdx,%rdx
    addq %rdx,%rax
.Lck_commit_history_wraps:
    movq %rax,term_hist_wraps(%rip)
    movq ck_header+56(%rip),%rax
    movq %rax,term_hist_bytes(%rip)
    movq ck_new_pool(%rip),%rax
    movq %rax,term_cluster_pool(%rip)
    movq ck_new_links(%rip),%rax
    movq %rax,term_links(%rip)
    movq $0,ck_new_storage(%rip)
    movq $0,ck_new_history(%rip)
    movq $0,ck_new_pool(%rip)
    movq $0,ck_new_links(%rip)
    # Publish the sidecar only with the successfully installed model. A failed
    # import leaves the old storage and its pending blank exactly as they were.
    movl $0,term_lazy_screen(%rip)
    cmpl $0,ck_kind(%rip)
    je .Lck_commit_materialized
    movq term_default_fg(%rip),%rax
    movq %rax,term_lazy_colors(%rip)
    movl term_alt_active(%rip),%eax
    xorl $1,%eax
    incl %eax
    movl %eax,term_lazy_screen(%rip)
.Lck_commit_materialized:
    leaq ck_new_primary_rows(%rip),%rsi
    leaq term_primary_rows(%rip),%rdi
    movl $32,%ecx
    rep movsq
    movl $0,term_primary_dense(%rip)
    call term_primary_blank_refresh
    call term_cluster_collect
    incq term_model_generation(%rip)
    call term_mark_all
    popq %rbx
    ret

ck_unmap:
    testq %rdi,%rdi
    jz .Lck_unmap_done
    movl $11,%eax
    syscall
.Lck_unmap_done:
    ret
ck_cleanup:
    subq $8,%rsp
    movq ck_new_storage(%rip),%rdi
    movq ck_alloc_screen_size(%rip),%rsi
    call ck_unmap
    movq ck_new_history(%rip),%rdi
    movq ck_header+56(%rip),%rsi
    call ck_unmap
    movq ck_new_pool(%rip),%rdi
    movl $CK_POOL_ALLOCATION,%esi
    call ck_unmap
    movq ck_new_links(%rip),%rdi
    movl $CK_LINK_ALLOCATION,%esi
    call ck_unmap
    movq ck_payload(%rip),%rdi
    movq ck_payload_size(%rip),%rsi
    call ck_unmap
    addq $8,%rsp
    ret
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_checkpoint_begin:
.skip 496 # Preserve the original hot BSS reservation.
.Lhot_extra_checkpoint_end:
.if .Lhot_extra_checkpoint_end-.Lhot_extra_checkpoint_begin != 496
.error "hot checkpoint span changed"
.endif

# This complete work span shares the already writable data page.
.pushsection .data.hot_zero,"aw",@progbits
.balign 16
ck_header: .skip CK_HEADER
ck_work_start:
ck_fd: .skip 4
ck_kind: .skip 4
ck_fixed: .skip 8
ck_payload: .skip 8
ck_payload_size: .skip 8
ck_screen: .skip 8
ck_history: .skip 8
ck_pool: .skip 8
ck_links: .skip 8
ck_new_storage: .skip 8
ck_new_primary_rows: .skip 256
ck_new_history: .skip 8
ck_new_pool: .skip 8
ck_new_links: .skip 8
ck_alloc_screen_size: .skip 8
ck_pool_count: .skip 4
ck_link_count: .skip 4
ck_work_end:
.popsection

.section .text
# Keep the validated import's original instruction layout. The only staging
# lives in its caller-owned 48-byte stack area, not checkpoint wire/BSS state.
ck_rows_commit:
    pushq %rbx
    leaq 16(%rsp),%rbx
    movl $0,40(%rbx)
    # Optional frontend observation is staged on this import stack. Workers and
    # non-X11 users keep the observer disabled; it owns no serialized state.
    xorl %r9d,%r9d
    cmpl $1,ck_kind(%rip)
    jne .Lck_rows_kind_ready
    leaq term_alt_active(%rip),%rdi
    call ck_pointer
    movl (%rax),%r9d
.Lck_rows_kind_ready:
    movq frontend_rows_prepare@GOTPCREL(%rip),%rax
    testq %rax,%rax
    jz .Lck_rows_prepared
    movq %rbx,%rdi
    movl ck_kind(%rip),%esi
    movq ck_screen(%rip),%rdx
    movl ck_header+24(%rip),%ecx
    movl ck_header+28(%rip),%r8d
    call *%rax
.Lck_rows_prepared:
    call ck_commit
    movq frontend_rows_commit@GOTPCREL(%rip),%rax
    testq %rax,%rax
    jz .Lck_rows_published
    movq %rbx,%rdi
    call *%rax
.Lck_rows_published:
    popq %rbx
    ret
