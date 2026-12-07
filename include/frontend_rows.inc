# Private X11 upload certificate. Full CPU painting is unchanged.
# Definitions precede raster code; implementation is emitted at its end.
.equ FR_ENABLED,1
.equ FR_VALID,2
.equ FR_TX,4
.equ FR_FULL,8
.equ FR_POST_FULL,16
.equ FR_OPEN,32
.equ FR_PAINT,64
.equ FR_FORCE,128
.equ FR_UNRELIABLE,256
.equ FR_SEED,512
# The output-queue loan is synchronous, and never part of a row certificate.
.equ FR_PREFETCH_ARMED,1024
.equ FR_PREFETCH_ACTIVE,2048
.equ FR_PREFETCH_READY,4096
.equ FR_PREFETCH_STOP,8192
.equ FR_COMPARE_BYTES,96
.equ FR_CONTEXT_BYTES,128
.equ FR_STATE_BYTES,1280
.equ FR_OLD_INK,0
.equ FR_RENDER_MASK,1024
.equ FR_TEMP_CONTEXT,1056

.macro FRONTEND_ROWS_STORAGE
.Lrows_state:
.Lrows_ink: .skip 1024
.Lrows_pending: .skip 32
.Lrows_post: .skip 32
.Lrows_model_generation: .skip 8
.Lrows_context: .skip FR_CONTEXT_BYTES
.Lrows_font_epoch: .skip 8
.Lrows_flags: .skip 4
.Lrows_current: .skip 4
.Lrows_scratch: .skip 8
.Lrows_root: .skip 8
.Lrows_depth: .skip 4
.Lrows_paints: .skip 4
.Lrows_reserved:
.Lrows_prefetch: .skip 8
.skip 8
.Lrows_state_end:
.if .Lrows_state_end-.Lrows_state != FR_STATE_BYTES
.error "row upload state exceeds its owned reservation"
.endif
.endm

# Inline hooks do not change the pixel loop or any XMM lane. Their temporary
# GPRs are dead at the specified call sites.
.macro FRONTEND_ROWS_RECT
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_rect_done\@
    mov .Lrows_current(%rip),%eax
    test %eax,%eax
    js .Lrows_rect_done\@
    lea .Lrows_ink(%rip),%r10
    lea (%r10,%rax,4),%r10
    cmp (%r10),%si
    jae .Lrows_rect_bottom\@
    mov %si,(%r10)
.Lrows_rect_bottom\@:
    lea (%rsi,%rcx),%eax
    cmp 2(%r10),%ax
    jbe .Lrows_rect_done\@
    mov %ax,2(%r10)
.Lrows_rect_done\@:
.endm

.macro FRONTEND_ROWS_ERROR
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_error_done\@
    orl $(FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
.Lrows_error_done\@:
.endm

.macro FRONTEND_ROWS_MISS
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_miss_done\@
    mov .Lrows_current(%rip),%eax
    test %eax,%eax
    js .Lrows_miss_done\@
    mov .Lrows_scratch(%rip),%r11
    bt %rax,FR_RENDER_MASK(%r11)
    jc .Lrows_miss_done\@
    orl $FR_FORCE,.Lrows_flags(%rip)
.Lrows_miss_done\@:
.endm

.macro FRONTEND_ROWS_IMPLEMENTATION
.section .text
.globl frontend_rows_enable,frontend_rows_disable,frontend_rows_invalidate
.globl frontend_rows_prepare,frontend_rows_commit
.globl frontend_rows_open,frontend_rows_begin,frontend_rows_end,frontend_rows_finish
.globl frontend_rows_ack,frontend_rows_abort,frontend_rows_cursor
.hidden frontend_rows_enable,frontend_rows_disable,frontend_rows_invalidate
.hidden frontend_rows_prepare,frontend_rows_commit
.hidden frontend_rows_open,frontend_rows_begin,frontend_rows_end,frontend_rows_finish
.hidden frontend_rows_ack,frontend_rows_abort,frontend_rows_cursor
.weak session_workspace_rows_context,frontend_ui_rows_clear
.weak gfx_scenes,gfx_virtual_seen,graphics_next_deadline,term_ui_state

frontend_rows_enable:
    call frontend_rows_prefetch_cancel
    movq $0,.Lrows_prefetch(%rip)
    andl $(FR_PREFETCH_ACTIVE|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    orl $(FR_ENABLED|FR_FULL),.Lrows_flags(%rip)
    mov term_model_generation(%rip),%rax
    mov %rax,.Lrows_model_generation(%rip)
    ret
frontend_rows_disable:
    call frontend_rows_prefetch_cancel
    cmpl $0,.Lrows_flags(%rip)
    je .Lrows_return
    andl $(FR_PREFETCH_ACTIVE|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    ret
frontend_rows_invalidate:
frontend_rows_abort:
    call frontend_rows_prefetch_cancel
    testl $FR_ENABLED,.Lrows_flags(%rip)
    jz .Lrows_return
    andl $(FR_PREFETCH_ACTIVE|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    orl $(FR_ENABLED|FR_FULL),.Lrows_flags(%rip)
    movl $-1,.Lrows_current(%rip)
.Lrows_return:
    ret

# rdi=48-byte stack staging, esi=kind, rdx=new row cells,
# ecx=columns, r8d=rows, r9d=active side. Reads live cells, writes staging only.
frontend_rows_prepare:
    movl $0,40(%rdi)
    testl $FR_ENABLED,.Lrows_flags(%rip)
    jz .Lrows_return
    movl $3,40(%rdi) # valid + conservative full
    mov term_model_generation(%rip),%rax
    mov %rax,32(%rdi)
    cmp .Lrows_model_generation(%rip),%rax
    jne .Lrows_return
    cmp $1,%esi
    jne .Lrows_return
    cmpq $0,term_storage(%rip)
    je .Lrows_return
    cmp term_cols(%rip),%ecx
    jne .Lrows_return
    cmp term_rows(%rip),%r8d
    jne .Lrows_return
    cmp term_alt_active(%rip),%r9d
    jne .Lrows_return
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    mov %rdi,%rbx
    imul $24,%ecx,%r12d
    mov %r8d,%ebp
    mov %rdx,%r13
    movq $0,0(%rbx)
    movq $0,8(%rbx)
    movq $0,16(%rbx)
    movq $0,24(%rbx)
    xor %r15d,%r15d
.Lrows_compare_row:
    mov %r15d,%edi
    call term_view_row
    test %rax,%rax
    jz .Lrows_compare_return
    mov %rax,%r14
    xor %ecx,%ecx
.Lrows_compare_cell:
    mov 16(%r14,%rcx),%rax
    cmp 16(%r13,%rcx),%rax
    jne .Lrows_compare_dirty
    bt $47,%rax # EXTENDED metadata is not covered by a raw cell comparison.
    jc .Lrows_compare_dirty
    mov 0(%r14,%rcx),%rax
    cmp 0(%r13,%rcx),%rax
    jne .Lrows_compare_dirty
    mov 8(%r14,%rcx),%rax
    cmp 8(%r13,%rcx),%rax
    jne .Lrows_compare_dirty
    add $24,%ecx
    cmp %r12d,%ecx
    jb .Lrows_compare_cell
    jmp .Lrows_compare_next
.Lrows_compare_dirty:
    bts %r15,0(%rbx)
.Lrows_compare_next:
    add %r12,%r13
    inc %r15d
    cmp %ebp,%r15d
    jb .Lrows_compare_row
    movl $1,40(%rbx)
.Lrows_compare_return:
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# Publish only after successful ck_commit. ACK never writes this generation.
frontend_rows_commit:
    testl $FR_ENABLED,.Lrows_flags(%rip)
    jz .Lrows_return
    testl $1,40(%rdi)
    jz .Lrows_return
    mov term_model_generation(%rip),%rax
    mov %rax,.Lrows_model_generation(%rip)
    testl $2,40(%rdi)
    jnz .Lrows_commit_full
    xor %ecx,%ecx
.Lrows_commit_mask:
    mov (%rdi,%rcx),%rax
    lea .Lrows_pending(%rip),%rdx
    or %rax,(%rdx,%rcx)
    testl $FR_TX,.Lrows_flags(%rip)
    jz .Lrows_commit_next
    lea .Lrows_post(%rip),%rdx
    or %rax,(%rdx,%rcx)
.Lrows_commit_next:
    add $8,%ecx
    cmp $32,%ecx
    jb .Lrows_commit_mask
    ret
.Lrows_commit_full:
    orl $FR_FULL,.Lrows_flags(%rip)
    testl $FR_TX,.Lrows_flags(%rip)
    jz .Lrows_return
    orl $FR_POST_FULL,.Lrows_flags(%rip)
    ret

# rdi=root surface, rsi=2048-byte iov reservation, edx=X11 depth.
# No ink is changed before an actual model paint occurs.
frontend_rows_open:
    call frontend_rows_prefetch_cancel
    testl $FR_ENABLED,.Lrows_flags(%rip)
    jz .Lrows_return
    andl $(FR_ENABLED|FR_VALID|FR_FULL|FR_PREFETCH_ACTIVE|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    orl $FR_OPEN,.Lrows_flags(%rip)
    mov %rdi,.Lrows_root(%rip)
    mov %rsi,.Lrows_scratch(%rip)
    mov %edx,.Lrows_depth(%rip)
    movl $0,.Lrows_paints(%rip)
    movl $-1,.Lrows_current(%rip)
    ret

# Context is exact values, not a hash. The first96 bytes are invariants; cursor
# changes are handled by always uploading its acknowledged/painted owner rows.
.Lrows_capture: # rdi=context destination, rsi=actual root surface -> bool
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
    mov .Lrows_root(%rip),%rdi
    mov $5,%ecx
    repe cmpsq
    jne .Lrows_capture_no
    cmpl $120,.Lrd_scale(%rip)
    jne .Lrows_capture_no
    cmpl $0,frontend_selection_valid(%rip)
    jne .Lrows_capture_no
    cmpl $0,frontend_preedit_len(%rip)
    jne .Lrows_capture_no
    cmpl $1,frontend_paint_active(%rip)
    jne .Lrows_capture_no
    mov frontend_ui_rows_clear@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lrows_capture_no
    call *%rax
    test %eax,%eax
    jz .Lrows_capture_no
    mov session_workspace_rows_context@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lrows_capture_no
    mov %rbx,%rdi
    mov %r12,%rsi
    call *%rax
    test %eax,%eax
    jz .Lrows_capture_no
    mov frontend_generation(%rip),%eax
    mov %eax,24(%rbx)
    mov frontend_font_face(%rip),%rax
    test %rax,%rax
    jz .Lrows_capture_no
    mov %rax,32(%rbx)
    mov .Lrows_font_epoch(%rip),%rax
    mov %rax,40(%rbx)
    mov R_WIDTH(%r12),%eax
    mov %eax,48(%rbx)
    mov R_HEIGHT(%r12),%eax
    mov %eax,52(%rbx)
    mov R_STRIDE(%r12),%eax
    mov %eax,56(%rbx)
    mov term_cols(%rip),%eax
    mov %ax,60(%rbx)
    mov term_rows(%rip),%eax
    mov %ax,62(%rbx)
    mov R_CELL_W(%r12),%eax
    cmp $65535,%eax
    ja .Lrows_capture_no
    test %eax,%eax
    jz .Lrows_capture_no
    mov %ax,64(%rbx)
    mov R_CELL_H(%r12),%eax
    cmp $65535,%eax
    ja .Lrows_capture_no
    test %eax,%eax
    jz .Lrows_capture_no
    mov %ax,66(%rbx)
    mov frontend_ascent(%rip),%eax
    mov %eax,68(%rbx)
    mov R_PAD_X(%r12),%eax
    cmp $65535,%eax
    ja .Lrows_capture_no
    mov %ax,72(%rbx)
    mov R_PAD_Y(%r12),%eax
    cmp $65535,%eax
    ja .Lrows_capture_no
    mov %ax,74(%rbx)
    mov frontend_font_pixels(%rip),%eax
    mov %eax,76(%rbx)
    mov frontend_foreground(%rip),%eax
    mov %eax,80(%rbx)
    mov frontend_background(%rip),%eax
    mov %eax,84(%rbx)
    mov $255,%eax
    cmpl $32,.Lrows_depth(%rip)
    jne .Lrows_capture_alpha
    mov frontend_opacity(%rip),%eax
.Lrows_capture_alpha:
    mov %ax,88(%rbx)
    mov .Lrows_depth(%rip),%eax
    mov %ax,90(%rbx)
    mov .Lrd_scale(%rip),%eax
    mov %eax,92(%rbx)
    mov term_model_generation(%rip),%rax
    mov %rax,96(%rbx)
    mov term_cursor_x(%rip),%eax
    mov %ax,104(%rbx)
    mov term_cursor_y(%rip),%eax
    mov %ax,106(%rbx)
    xor %eax,%eax
    cmpl $0,term_cursor_visible(%rip)
    je .Lrows_capture_cursor
    cmpl $0,frontend_blink_visible(%rip)
    je .Lrows_capture_cursor
    cmpl $0,term_view_offset(%rip)
    jne .Lrows_capture_cursor
    mov $1,%eax
.Lrows_capture_cursor:
    mov term_alt_active(%rip),%edx
    shl $1,%edx
    or %edx,%eax
    mov %eax,108(%rbx)
    mov frontend_cursor_color(%rip),%eax
    mov %eax,112(%rbx)
    mov term_cursor_shape(%rip),%eax
    test %eax,%eax
    jnz .Lrows_capture_style
    mov frontend_cursor_shape(%rip),%eax
.Lrows_capture_style:
    mov %eax,116(%rbx)
    mov term_view_offset(%rip),%eax
    mov %eax,120(%rbx)
    mov term_frame_view_offset(%rip),%eax
    mov %eax,124(%rbx)
    mov $1,%eax
    jmp .Lrows_capture_return
.Lrows_capture_no:
    xor %eax,%eax
.Lrows_capture_return:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

frontend_rows_begin: # rdi=actual painted surface; after workspace refresh
    testl $FR_OPEN,.Lrows_flags(%rip)
    jz .Lrows_return
    incl .Lrows_paints(%rip)
    cmpl $1,.Lrows_paints(%rip)
    jne .Lrows_begin_bad
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%r12
    mov .Lrows_scratch(%rip),%rbx
    lea FR_TEMP_CONTEXT(%rbx),%rdi
    mov %r12,%rsi
    call .Lrows_capture
    test %eax,%eax
    jz .Lrows_begin_reject
    mov term_model_generation(%rip),%rax
    cmp .Lrows_model_generation(%rip),%rax
    je .Lrows_begin_generation
    orl $FR_FULL,.Lrows_flags(%rip)
    mov %rax,.Lrows_model_generation(%rip)
.Lrows_begin_generation:
    lea .Lrows_pending(%rip),%rsi
    lea FR_RENDER_MASK(%rbx),%rdi
    mov $4,%ecx
    rep movsq
    testl $FR_VALID,.Lrows_flags(%rip)
    jz .Lrows_begin_full
    lea .Lrows_context(%rip),%rsi
    lea FR_TEMP_CONTEXT(%rbx),%rdi
    mov $FR_COMPARE_BYTES/8,%ecx
    repe cmpsq
    jne .Lrows_begin_full
    mov .Lrows_context+120(%rip),%rax
    cmp FR_TEMP_CONTEXT+120(%rbx),%rax
    jne .Lrows_begin_full
    mov .Lrows_context+108(%rip),%eax
    xor FR_TEMP_CONTEXT+108(%rbx),%eax
    test $2,%eax # active side is invariant; cursor visibility is not
    jnz .Lrows_begin_full
    testl $FR_FULL,.Lrows_flags(%rip)
    jnz .Lrows_begin_full
    lea .Lrows_ink(%rip),%rsi
    mov %rbx,%rdi
    movzwl FR_TEMP_CONTEXT+62(%rbx),%ecx
    rep movsl
    jmp .Lrows_begin_cursor
.Lrows_begin_full:
    orl $FR_FORCE,.Lrows_flags(%rip)
.Lrows_begin_cursor:
    testl $FR_VALID,.Lrows_flags(%rip)
    jz .Lrows_begin_install
    testl $1,.Lrows_context+108(%rip)
    jz .Lrows_begin_install
    movzwl .Lrows_context+106(%rip),%eax
    cmp $256,%eax
    jae .Lrows_begin_install
    bts %rax,FR_RENDER_MASK(%rbx)
.Lrows_begin_install:
    lea FR_TEMP_CONTEXT(%rbx),%rsi
    lea .Lrows_context(%rip),%rdi
    mov $FR_CONTEXT_BYTES/8,%ecx
    rep movsq
    lea .Lrows_ink(%rip),%rdi
    movzwl .Lrows_context+62(%rip),%ecx
    mov $65535,%eax
    rep stosl
    lea .Lrows_post(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    andl $~(FR_POST_FULL|FR_SEED|FR_VALID),.Lrows_flags(%rip)
    orl $(FR_TX|FR_PAINT),.Lrows_flags(%rip)
    movl $-1,.Lrows_current(%rip)
    jmp .Lrows_begin_done
.Lrows_begin_reject:
    andl $~(FR_VALID|FR_PAINT),.Lrows_flags(%rip)
    orl $(FR_FULL|FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
.Lrows_begin_done:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.Lrows_begin_bad:
    andl $~(FR_VALID|FR_PAINT),.Lrows_flags(%rip)
    orl $(FR_FULL|FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
    movl $-1,.Lrows_current(%rip)
    ret

frontend_rows_cursor:
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_return
    movl $-1,.Lrows_current(%rip)
    # The full renderer reads these same values immediately after this hook.
    mov term_cursor_x(%rip),%eax
    mov %ax,.Lrows_context+104(%rip)
    mov term_cursor_y(%rip),%eax
    mov %ax,.Lrows_context+106(%rip)
    andl $~1,.Lrows_context+108(%rip)
    cmpl $0,term_cursor_visible(%rip)
    je .Lrows_return
    cmpl $0,frontend_blink_visible(%rip)
    je .Lrows_return
    cmpl $0,term_view_offset(%rip)
    jne .Lrows_return
    cmp term_rows(%rip),%eax
    jae .Lrows_cursor_bad
    mov %eax,.Lrows_current(%rip)
    orl $1,.Lrows_context+108(%rip)
    mov .Lrows_scratch(%rip),%rdx
    bts %rax,FR_RENDER_MASK(%rdx)
    ret
.Lrows_cursor_bad:
    orl $(FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
    ret
frontend_rows_end:
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_return
    movl $-1,.Lrows_current(%rip)
    ret

# Add one clipped [esi,edx) interval. Merge overlap/adjacency only.
# Returns -1 on capacity exhaustion; no writes outside the existing rect table.
.Lrows_interval:
    test %esi,%esi
    jns .Lrows_interval_low
    xor %esi,%esi
.Lrows_interval_low:
    cmp .Lrows_context+52(%rip),%edx
    cmovg .Lrows_context+52(%rip),%edx
    cmp %esi,%edx
    jle .Lrows_interval_empty
    mov frontend_damage_count(%rip),%r8d
    lea frontend_damage_rects(%rip),%rdi
    xor %ecx,%ecx
.Lrows_interval_find:
    cmp %r8d,%ecx
    jae .Lrows_interval_insert
    mov 4(%rdi),%eax
    add 12(%rdi),%eax
    cmp %esi,%eax
    jae .Lrows_interval_found
    add $16,%rdi
    inc %ecx
    jmp .Lrows_interval_find
.Lrows_interval_found:
    cmp %edx,4(%rdi)
    jg .Lrows_interval_insert
    mov 4(%rdi),%eax
    cmp %esi,%eax
    cmovl %eax,%esi
    mov %ecx,%r9d
    mov %rdi,%r10
.Lrows_interval_merge:
    mov 4(%r10),%eax
    add 12(%r10),%eax
    cmp %edx,%eax
    cmovg %eax,%edx
    inc %r9d
    add $16,%r10
    cmp %r8d,%r9d
    jae .Lrows_interval_compact
    cmp %edx,4(%r10)
    jle .Lrows_interval_merge
.Lrows_interval_compact:
    mov %rdi,%r11
    add $16,%r11
.Lrows_interval_copy_down:
    cmp %r8d,%r9d
    jae .Lrows_interval_compacted
    mov 0(%r10),%rax
    mov %rax,0(%r11)
    mov 8(%r10),%rax
    mov %rax,8(%r11)
    add $16,%r10
    add $16,%r11
    inc %r9d
    jmp .Lrows_interval_copy_down
.Lrows_interval_compacted:
    lea frontend_damage_rects(%rip),%rax
    sub %rax,%r11
    shr $4,%r11
    mov %r11d,frontend_damage_count(%rip)
    jmp .Lrows_interval_store
.Lrows_interval_insert:
    cmp $FRONTEND_DAMAGE_CAPACITY,%r8d
    jae .Lrows_interval_full
    mov %r8d,%r9d
    shl $4,%r9d
    lea frontend_damage_rects(%rip),%r10
    add %r9,%r10
.Lrows_interval_shift:
    cmp %rdi,%r10
    jbe .Lrows_interval_inserted
    mov -16(%r10),%rax
    mov %rax,0(%r10)
    mov -8(%r10),%rax
    mov %rax,8(%r10)
    sub $16,%r10
    jmp .Lrows_interval_shift
.Lrows_interval_inserted:
    incl frontend_damage_count(%rip)
.Lrows_interval_store:
    movl $0,0(%rdi)
    mov %esi,4(%rdi)
    mov .Lrows_context+48(%rip),%eax
    mov %eax,8(%rdi)
    sub %esi,%edx
    mov %edx,12(%rdi)
.Lrows_interval_empty:
    xor %eax,%eax
    ret
.Lrows_interval_full:
    mov $-1,%eax
    ret

.Lrows_full_rect:
    movq $0,frontend_damage_rects(%rip)
    mov .Lrows_context+48(%rip),%rax
    mov %rax,frontend_damage_rects+8(%rip)
    movl $1,frontend_damage_count(%rip)
    ret

frontend_rows_finish:
    call frontend_rows_prefetch_cancel
    testl $FR_OPEN,.Lrows_flags(%rip)
    jz .Lrows_return
    cmpl $0,.Lrows_paints(%rip)
    jne .Lrows_finish_painted
    # A pure CopyArea did not change pixels or consume any model generation.
    cmpl $0,frontend_damage_count(%rip)
    je .Lrows_return
    jmp frontend_rows_abort
.Lrows_finish_painted:
    cmpl $1,.Lrows_paints(%rip)
    jne frontend_rows_abort
    testl $FR_TX,.Lrows_flags(%rip)
    jz frontend_rows_abort
    push %rbx
    push %r12
    push %r13
    mov .Lrows_scratch(%rip),%rbx
    andl $~FR_PAINT,.Lrows_flags(%rip)
    # Only a fully painted root can be narrowed. Original prefault/clear and
    # frontend damage semantics have already completed unchanged.
    cmpl $1,frontend_damage_count(%rip)
    jne .Lrows_finish_unreliable
    cmpq $0,frontend_damage_rects(%rip)
    jne .Lrows_finish_unreliable
    mov .Lrows_context+48(%rip),%rax
    cmp frontend_damage_rects+8(%rip),%rax
    jne .Lrows_finish_unreliable
    lea FR_TEMP_CONTEXT(%rbx),%rdi
    mov .Lrows_root(%rip),%rsi
    call .Lrows_capture
    test %eax,%eax
    jz .Lrows_finish_unreliable
    lea FR_TEMP_CONTEXT(%rbx),%rdi
    lea .Lrows_context(%rip),%rsi
    mov $FR_COMPARE_BYTES/8,%ecx
    repe cmpsq
    jne .Lrows_finish_unreliable
    testl $FR_UNRELIABLE,.Lrows_flags(%rip)
    jnz .Lrows_finish_done
    orl $FR_SEED,.Lrows_flags(%rip)
    testl $FR_FORCE,.Lrows_flags(%rip)
    jnz .Lrows_finish_done
    movl $0,frontend_damage_count(%rip)
    xor %r12d,%r12d
.Lrows_finish_row:
    movzwl .Lrows_context+62(%rip),%eax
    cmp %eax,%r12d
    jae .Lrows_finish_done
    bt %r12,FR_RENDER_MASK(%rbx)
    jnc .Lrows_finish_next
    # Nominal backgrounds are mandatory, including space/empty-cell erasure.
    movzwl .Lrows_context+66(%rip),%edx
    mov %r12d,%esi
    imul %edx,%esi
    movzwl .Lrows_context+74(%rip),%eax
    add %eax,%esi
    add %esi,%edx
    movzwl (%rbx,%r12,4),%eax
    movzwl 2(%rbx,%r12,4),%ecx
    cmp %eax,%ecx
    jbe .Lrows_finish_new_ink
    cmp %esi,%eax
    cmovl %eax,%esi
    cmp %edx,%ecx
    cmovg %ecx,%edx
.Lrows_finish_new_ink:
    lea .Lrows_ink(%rip),%r13
    movzwl (%r13,%r12,4),%eax
    movzwl 2(%r13,%r12,4),%ecx
    cmp %eax,%ecx
    jbe .Lrows_finish_insert
    cmp %esi,%eax
    cmovl %eax,%esi
    cmp %edx,%ecx
    cmovg %ecx,%edx
.Lrows_finish_insert:
    call .Lrows_interval
    test %eax,%eax
    js .Lrows_finish_capacity
.Lrows_finish_next:
    inc %r12d
    jmp .Lrows_finish_row
.Lrows_finish_capacity:
    call .Lrows_full_rect
    jmp .Lrows_finish_done
.Lrows_finish_unreliable:
    andl $~(FR_VALID|FR_SEED),.Lrows_flags(%rip)
    orl $(FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
.Lrows_finish_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_rows_ack:
    testl $FR_TX,.Lrows_flags(%rip)
    jz .Lrows_ack_no_model
    lea .Lrows_post(%rip),%rsi
    lea .Lrows_pending(%rip),%rdi
    mov $4,%ecx
    rep movsq
    andl $~(FR_VALID|FR_FULL),.Lrows_flags(%rip)
    testl $FR_POST_FULL,.Lrows_flags(%rip)
    jz .Lrows_ack_seed
    orl $FR_FULL,.Lrows_flags(%rip)
.Lrows_ack_seed:
    testl $FR_SEED,.Lrows_flags(%rip)
    jz .Lrows_ack_invalid
    orl $FR_VALID,.Lrows_flags(%rip)
    jmp .Lrows_ack_no_model
.Lrows_ack_invalid:
    orl $FR_FULL,.Lrows_flags(%rip)
.Lrows_ack_no_model:
    andl $(FR_ENABLED|FR_VALID|FR_FULL),.Lrows_flags(%rip)
    ret
.endm

# left/top/width/height are 32-bit operands; surface is an unchanged pointer.
# Uses only rax,rcx,r8-r11, all dead at the two bitmap setup boundaries.
.macro FRONTEND_ROWS_BITMAP left,top,width,height,surface
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lrows_bitmap_done\@
    mov .Lrows_current(%rip),%eax
    test %eax,%eax
    js .Lrows_bitmap_done\@
    movslq \left,%r8
    movslq \width,%r9
    test %r9,%r9
    jz .Lrows_bitmap_done\@
    js .Lrows_bitmap_bad\@
    add %r8,%r9
    cmp $2147483647,%r9
    jg .Lrows_bitmap_bad\@
    test %r9,%r9
    jle .Lrows_bitmap_done\@
    movslq R_WIDTH(\surface),%rax
    cmp %rax,%r8
    jge .Lrows_bitmap_done\@
    movslq \top,%r10
    movslq \height,%r11
    test %r11,%r11
    jz .Lrows_bitmap_done\@
    js .Lrows_bitmap_bad\@
    add %r10,%r11
    cmp $2147483647,%r11
    jg .Lrows_bitmap_bad\@
    test %r11,%r11
    jle .Lrows_bitmap_done\@
    xor %ecx,%ecx
    test %r10,%r10
    cmovs %rcx,%r10
    movslq R_HEIGHT(\surface),%rax
    cmp %rax,%r11
    cmovg %rax,%r11
    cmp %r10,%r11
    jle .Lrows_bitmap_done\@
    mov .Lrows_current(%rip),%eax
    lea .Lrows_ink(%rip),%r8
    lea (%r8,%rax,4),%r8
    cmp (%r8),%r10w
    jae .Lrows_bitmap_bottom\@
    mov %r10w,(%r8)
.Lrows_bitmap_bottom\@:
    cmp 2(%r8),%r11w
    jbe .Lrows_bitmap_done\@
    mov %r11w,2(%r8)
    jmp .Lrows_bitmap_done\@
.Lrows_bitmap_bad\@:
    orl $(FR_FORCE|FR_UNRELIABLE),.Lrows_flags(%rip)
.Lrows_bitmap_done\@:
.endm

.macro FRONTEND_ROWS_FONT_CHANGED
    testl $FR_ENABLED,.Lrows_flags(%rip)
    jz .Lrows_font_changed_done\@
    incq .Lrows_font_epoch(%rip)
.Lrows_font_changed_done\@:
.endm
