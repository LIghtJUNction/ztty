# Optional pre-clear I/O hints after a successful X11 idle-frame release.
# A synchronous <=8 KiB output-queue loan holds complete shape results. No
# pointer into that loan escapes to a cache, bitmap, queued request or callback.
.equ FP_RUNS,16
.equ FP_TEXT_BYTES,1024
.equ FP_GLYPHS,256
.equ FP_MODEL,0
.equ FP_STORAGE,8
.equ FP_GENERATION,16
.equ FP_EPOCH,24
.equ FP_RUN_COUNT,32
.equ FP_TEXT_USED,36
.equ FP_GLYPH_USED,40
.equ FP_PAGES,44
.equ FP_ROW,48
.equ FP_COLOR_FALLBACK,56
.equ FP_RECORDS,64
.equ FP_RECORD_BYTES,48
.equ FP_TEXT,FP_RECORDS+FP_RUNS*FP_RECORD_BYTES
.equ FP_GLYPH_DATA,FP_TEXT+FP_TEXT_BYTES
.if FP_GLYPH_DATA+FP_GLYPHS*24 > 8192
.error "shape handoff exceeds the two-page queue loan"
.endif

.section .text
.globl frontend_rows_prefetch_arm,frontend_rows_prefetch_cancel
.globl frontend_rows_prefetch
.hidden frontend_rows_prefetch_arm,frontend_rows_prefetch_cancel
.hidden frontend_rows_prefetch
.extern font_hint_glyph

# Leaf revoke preserves every GPR/XMM lane, including the caller's live args.
# ACTIVE remains set until its producer unwinds; STOP prevents it from turning
# into a real paint or publishing a stale loan after a future callback revoke.
frontend_rows_prefetch_cancel:
    testl $(FR_PREFETCH_ARMED|FR_PREFETCH_ACTIVE|FR_PREFETCH_READY),.Lrows_flags(%rip)
    jz .Lpf_return_leaf
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jz .Lpf_cancel_ready
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
.Lpf_cancel_ready:
    andl $~(FR_PREFETCH_ARMED|FR_PREFETCH_READY),.Lrows_flags(%rip)
    movq $0,.Lrows_prefetch(%rip)
.Lpf_return_leaf:
    ret

# rdi = two complete, empty, owned queue pages; X11 is the only caller.
frontend_rows_prefetch_arm:
    testl $FR_OPEN,.Lrows_flags(%rip)
    jz .Lpf_return_leaf
    testl $(FR_TX|FR_PAINT),.Lrows_flags(%rip)
    jnz .Lpf_return_leaf
    test $4095,%edi
    jnz .Lpf_return_leaf
    test %rdi,%rdi
    jz .Lpf_return_leaf
    mov %rdi,.Lrows_prefetch(%rip)
    orl $FR_PREFETCH_ARMED,.Lrows_flags(%rip)
    ret

# rdi = the single validated root surface, after import and before populate.
# The optional budgets restrict hints, never the normal renderer or capacity.
frontend_rows_prefetch:
    testl $FR_PREFETCH_ARMED,.Lrows_flags(%rip)
    jnz .Lpf_run_armed
    xor %eax,%eax
    ret

# The ordinary unarmed paint returns in the hot wrapper. Keep the complete
# armed attempt, including its balanced failure cleanup, in the feature body.
.pushsection .ztty.optional_text.prefetch,"ax",@progbits
.Lpf_run_armed:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov .Lrows_scratch(%rip),%rdi
    lea FR_TEMP_CONTEXT(%rdi),%rdi
    mov %r12,%rsi
    call .Lrows_capture
    test %eax,%eax
    jz .Lpf_cancel
    mov .Lrows_prefetch(%rip),%rbx
    test %rbx,%rbx
    jz .Lpf_done
    # A color primary can retain a different text-presentation face in the
    # scalar cache. Such history-dependent choices keep the normal path.
    mov frontend_font_face(%rip),%rax
    cmpq $0,F_CBDT(%rax)
    jne .Lpf_cancel
    cmpq $0,F_SBIX(%rax)
    jne .Lpf_cancel
    cmpq $0,F_COLR(%rax)
    jne .Lpf_cancel
    mov term_cols(%rip),%eax
    dec %eax
    cmp $255,%eax
    ja .Lpf_cancel
    xor %r15d,%r15d
    testl $FR_FULL,.Lrows_flags(%rip)
    jnz .Lpf_full
    mov term_model_generation(%rip),%rax
    cmp .Lrows_model_generation(%rip),%rax
    jne .Lpf_full
    mov .Lrows_pending(%rip),%rax
    or .Lrows_pending+8(%rip),%rax
    or .Lrows_pending+16(%rip),%rax
    or .Lrows_pending+24(%rip),%rax
    jz .Lpf_cancel
    jmp .Lpf_init
.Lpf_full:
    inc %r15d
.Lpf_init:
    mov %rbx,%rdi
    xor %eax,%eax
    mov $64/8,%ecx
    rep stosq
    mov term_model_generation(%rip),%rax
    mov %rax,FP_MODEL(%rbx)
    mov term_storage(%rip),%rax
    mov %rax,FP_STORAGE(%rbx)
    mov frontend_generation(%rip),%eax
    mov %eax,FP_GENERATION(%rbx)
    mov .Lrows_font_epoch(%rip),%rax
    mov %rax,FP_EPOCH(%rbx)
    movl $8,FP_PAGES(%rbx)
    xor %ecx,%ecx
    lea .Lr_fallbacks(%rip),%rdx
.Lpf_color_faces:
    cmp .Lr_fallback_count(%rip),%ecx
    jae .Lpf_faces_done
    mov (%rdx,%rcx,8),%rax
    cmpq $0,F_CBDT(%rax)
    jne .Lpf_has_color
    cmpq $0,F_SBIX(%rax)
    jne .Lpf_has_color
    cmpq $0,F_COLR(%rax)
    jne .Lpf_has_color
    inc %ecx
    jmp .Lpf_color_faces
.Lpf_has_color:
    movl $1,FP_COLOR_FALLBACK(%rbx)
.Lpf_faces_done:
    andl $~(FR_PREFETCH_ARMED|FR_PREFETCH_READY|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    orl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    mov %r12,.Lr_surface(%rip)
    # Inactive search may still have the previous frame's highlight count.
    # Run its exact empty-mode prepare before asking the normal color helper.
    mov frontend_search_prepare@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lpf_rows_begin
    mov %r12,%rdi
    call *%rax
.Lpf_rows_begin:
    mov $256,%r13d
    xor %r14d,%r14d
.Lpf_row:
    cmp .Lrows_prefetch(%rip),%rbx
    jne .Lpf_done
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lpf_ready
    cmp term_rows(%rip),%r14d
    jae .Lpf_ready
    test %r15d,%r15d
    jnz .Lpf_row_selected
    lea .Lrows_pending(%rip),%rax
    bt %r14,(%rax)
    jnc .Lpf_next_row
.Lpf_row_selected:
    mov term_cols(%rip),%eax
    cmp %r13d,%eax
    ja .Lpf_ready
    sub %eax,%r13d
    mov %r14d,%edi
    call term_view_row
    test %rax,%rax
    jz .Lpf_ready
    mov %rax,%rdi
    mov term_cols(%rip),%ecx
.Lpf_check_row:
    testw $32768,20(%rax)
    jnz .Lpf_next_row # Extended clusters keep the unchanged full path.
    add $24,%rax
    dec %ecx
    jnz .Lpf_check_row
    mov %r14d,FP_ROW(%rbx)
    mov %r14d,%esi
    call .Lrs_row
.Lpf_next_row:
    inc %r14d
    jmp .Lpf_row
.Lpf_ready:
    cmp .Lrows_prefetch(%rip),%rbx
    jne .Lpf_done
    cmpl $0,FP_RUN_COUNT(%rbx)
    je .Lpf_cancel
    orl $FR_PREFETCH_READY,.Lrows_flags(%rip)
    jmp .Lpf_done
.Lpf_cancel:
    call frontend_rows_prefetch_cancel
.Lpf_done:
    andl $~(FR_PREFETCH_ACTIVE|FR_PREFETCH_STOP),.Lrows_flags(%rip)
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
.Lpf_return_zero:
    xor %eax,%eax
    ret

# Read the original resolver, then accept only a stable presentation domain.
# For a single scalar: an existing covering default-emoji face is preferred
# before scalar-cache lookup; otherwise a covering noncolor primary is stable.
# A positive fallback choice is stable under append only if all current faces
# are noncolor. Ambiguous presentation history never produces an I/O hint.
.Lpf_resolve:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %esi,%r13d
    cmp $4,%esi
    ja .Lpf_resolve_stop
    call term_utf8_decode
    cmp %r13d,%edx
    jne .Lpf_resolve_stop
    mov %eax,%ebx
    mov %r12,%rdi
    mov %r13d,%esi
    call .Lrs_resolve_original
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lpf_resolve_stop
    mov %rax,%r12
    mov %ebx,%edi
    call term_unicode_properties
    and $0x310,%eax
    cmp $0x210,%eax
    je .Lpf_resolve_emoji
    lea -0x1f1e6(%rbx),%eax
    cmp $25,%eax
    ja .Lpf_resolve_primary
.Lpf_resolve_emoji:
    mov .Lr_emoji_face(%rip),%rdi
    test %rdi,%rdi
    jz .Lpf_resolve_primary
    mov %ebx,%esi
    call font_glyph
    test %eax,%eax
    jz .Lpf_resolve_primary
    cmp .Lr_emoji_face(%rip),%r12
    jne .Lpf_resolve_stop
    jmp .Lpf_resolve_done
.Lpf_resolve_primary:
    mov frontend_font_face(%rip),%rdi
    mov %ebx,%esi
    call font_glyph
    test %eax,%eax
    jz .Lpf_resolve_fallback
    cmp frontend_font_face(%rip),%r12
    jne .Lpf_resolve_stop
    jmp .Lpf_resolve_done
.Lpf_resolve_fallback:
    mov .Lrows_prefetch(%rip),%rax
    test %rax,%rax
    jz .Lpf_resolve_stop
    cmpl $0,FP_COLOR_FALLBACK(%rax)
    jne .Lpf_resolve_stop
    mov %r12,%rdi
    mov %ebx,%esi
    call font_glyph
    test %eax,%eax
    jz .Lpf_resolve_stop
.Lpf_resolve_done:
    mov %r12,%rax
    jmp .Lpf_resolve_return
.Lpf_resolve_stop:
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    xor %eax,%eax
.Lpf_resolve_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

# Called by the original row builder at a complete run boundary, instead of
# painting. Cache reads and shaping are real; neither cache publishes early.
.Lpf_store_run:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov .Lrows_prefetch(%rip),%rbx
    test %rbx,%rbx
    jz .Lpf_store_done
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lpf_store_done
    mov FP_RUN_COUNT(%rbx),%eax
    cmp $FP_RUNS,%eax
    jae .Lpf_store_stop
    mov FP_TEXT_USED(%rbx),%eax
    add .Lrs_run_len(%rip),%eax
    cmp $FP_TEXT_BYTES,%eax
    ja .Lpf_store_stop
    mov .Lrs_run_face(%rip),%rdi
    lea .Lrs_run_text(%rip),%rsi
    mov .Lrs_run_len(%rip),%edx
    call .Lrs_shape
    cmp .Lrows_prefetch(%rip),%rbx
    jne .Lpf_store_done
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lpf_store_done
    test %rax,%rax
    js .Lpf_store_stop
    mov %edx,%r14d
    mov FP_GLYPH_USED(%rbx),%ecx
    add %edx,%ecx
    cmp $FP_GLYPHS,%ecx
    ja .Lpf_store_stop
    mov %rax,%rsi
    mov FP_GLYPH_USED(%rbx),%eax
    imul $24,%eax,%eax
    lea FP_GLYPH_DATA(%rbx,%rax),%r13
    mov %r13,%rdi
    lea (%r14,%r14,2),%ecx
    rep movsq
    mov FP_RUN_COUNT(%rbx),%eax
    imul $FP_RECORD_BYTES,%eax,%eax
    lea FP_RECORDS(%rbx,%rax),%r12
    mov .Lrs_run_face(%rip),%rax
    mov %rax,0(%r12)
    mov FP_ROW(%rbx),%eax
    mov %eax,8(%r12)
    mov .Lrs_run_len(%rip),%eax
    mov %eax,12(%r12)
    mov FP_TEXT_USED(%rbx),%eax
    mov %eax,16(%r12)
    lea FP_TEXT(%rbx,%rax),%rdi
    lea .Lrs_run_text(%rip),%rsi
    mov .Lrs_run_len(%rip),%ecx
    add %ecx,FP_TEXT_USED(%rbx)
    rep movsb
    mov FP_GLYPH_USED(%rbx),%eax
    mov %eax,20(%r12)
    mov %r14d,24(%r12)
    add %r14d,FP_GLYPH_USED(%rbx)
    mov .Lrs_run_attr(%rip),%eax
    mov %eax,28(%r12)
    mov .Lrs_run_fg(%rip),%eax
    mov %eax,32(%r12)
    mov frontend_font_pixels(%rip),%eax
    mov %eax,36(%r12)
    incl FP_RUN_COUNT(%rbx)
    xor %r15d,%r15d
.Lpf_hint:
    cmp .Lrows_prefetch(%rip),%rbx
    jne .Lpf_store_done
    cmp %r14d,%r15d
    jae .Lpf_store_done
    cmpl $0,FP_PAGES(%rbx)
    je .Lpf_store_stop
    imul $24,%r15d,%eax
    mov (%r13,%rax),%esi
    # Each equal gid in this run has the same face/size/style/foreground key.
    # Skip duplicates even though the hint deliberately inserts no bitmap.
    mov %r13,%rdx
    xor %ecx,%ecx
.Lpf_hint_seen:
    cmp %r15d,%ecx
    jae .Lpf_hint_records
    cmp (%rdx),%esi
    je .Lpf_hint_next
    add $24,%rdx
    inc %ecx
    jmp .Lpf_hint_seen
.Lpf_hint_records:
    lea FP_RECORDS(%rbx),%r10
.Lpf_hint_record:
    cmp %r12,%r10
    jae .Lpf_hint_call
    mov 0(%r10),%rax
    cmp 0(%r12),%rax
    jne .Lpf_hint_record_next
    mov 28(%r10),%rax # Exact attribute + foreground keys.
    cmp 28(%r12),%rax
    jne .Lpf_hint_record_next
    mov 36(%r10),%eax
    cmp 36(%r12),%eax
    jne .Lpf_hint_record_next
    mov 20(%r10),%eax
    imul $24,%eax,%eax
    lea FP_GLYPH_DATA(%rbx,%rax),%rdx
    mov 24(%r10),%ecx
.Lpf_hint_prior_glyph:
    test %ecx,%ecx
    jz .Lpf_hint_record_next
    cmp (%rdx),%esi
    je .Lpf_hint_next
    add $24,%rdx
    dec %ecx
    jmp .Lpf_hint_prior_glyph
.Lpf_hint_record_next:
    add $FP_RECORD_BYTES,%r10
    jmp .Lpf_hint_record
.Lpf_hint_call:
    mov 0(%r12),%rdi
    mov 36(%r12),%edx
    mov 28(%r12),%ecx
    mov 32(%r12),%r8d
    mov FP_PAGES(%rbx),%r9d
    call font_hint_glyph
    cmp .Lrows_prefetch(%rip),%rbx
    jne .Lpf_store_done
    cmp FP_PAGES(%rbx),%eax
    ja .Lpf_store_stop
    sub %eax,FP_PAGES(%rbx)
.Lpf_hint_next:
    inc %r15d
    jmp .Lpf_hint
.Lpf_store_stop:
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
.Lpf_store_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# A repeated complete run in the same preflight reuses its earlier result.
# This is a read-only lookup by the shaper's inputs, not the row/raster keys;
# a differently styled occurrence still receives its own record and hint key.
.Lpf_prepared:
    mov .Lrows_prefetch(%rip),%r8
    test %r8,%r8
    jz .Lpf_prepared_none
    mov FP_RUN_COUNT(%r8),%r9d
    lea FP_RECORDS(%r8),%r10
.Lpf_prepared_record:
    test %r9d,%r9d
    jz .Lpf_prepared_none
    cmp (%r10),%r12
    jne .Lpf_prepared_next
    cmp 12(%r10),%r14d
    jne .Lpf_prepared_next
    mov frontend_font_pixels(%rip),%eax
    cmp 36(%r10),%eax
    jne .Lpf_prepared_next
    mov 16(%r10),%eax
    lea FP_TEXT(%r8,%rax),%rdi
    mov %r13,%rsi
    mov %r14d,%ecx
    repe cmpsb
    jne .Lpf_prepared_next
    mov 20(%r10),%eax
    imul $24,%eax,%eax
    lea FP_GLYPH_DATA(%r8,%rax),%rax
    mov 24(%r10),%edx
    ret
.Lpf_prepared_next:
    add $FP_RECORD_BYTES,%r10
    dec %r9d
    jmp .Lpf_prepared_record
.Lpf_prepared_none:
    mov $-1,%rax
    ret

# Actual cache miss only. Inputs remain the original .Lrs_shape r12/r13/r14.
# Full bytes and every shaping/raster key are checked, then copied to the
# existing scratch before returning; later publication follows original order.
.Lpf_take:
    testl $FR_PAINT,.Lrows_flags(%rip)
    jz .Lpf_take_none
    mov .Lrows_prefetch(%rip),%r8
    test %r8,%r8
    jz .Lpf_take_none
    mov term_model_generation(%rip),%rax
    cmp FP_MODEL(%r8),%rax
    jne .Lpf_take_revoke
    mov term_storage(%rip),%rax
    cmp FP_STORAGE(%r8),%rax
    jne .Lpf_take_revoke
    mov frontend_generation(%rip),%eax
    cmp FP_GENERATION(%r8),%eax
    jne .Lpf_take_revoke
    mov .Lrows_font_epoch(%rip),%rax
    cmp FP_EPOCH(%r8),%rax
    jne .Lpf_take_revoke
    mov FP_RUN_COUNT(%r8),%r9d
    lea FP_RECORDS(%r8),%r10
.Lpf_take_record:
    test %r9d,%r9d
    jz .Lpf_take_none
    cmp (%r10),%r12
    jne .Lpf_take_next
    mov .Lrows_current(%rip),%eax
    cmp 8(%r10),%eax
    jne .Lpf_take_next
    cmp 12(%r10),%r14d
    jne .Lpf_take_next
    mov .Lrs_run_attr(%rip),%eax
    cmp 28(%r10),%eax
    jne .Lpf_take_next
    mov .Lrs_run_fg(%rip),%eax
    cmp 32(%r10),%eax
    jne .Lpf_take_next
    mov frontend_font_pixels(%rip),%eax
    cmp 36(%r10),%eax
    jne .Lpf_take_next
    mov 16(%r10),%eax
    lea FP_TEXT(%r8,%rax),%rdi
    mov %r13,%rsi
    mov %r14d,%ecx
    repe cmpsb
    jne .Lpf_take_next
    mov 20(%r10),%eax
    imul $24,%eax,%eax
    lea FP_GLYPH_DATA(%r8,%rax),%rsi
    lea .Lrs_uncached(%rip),%rdi
    mov 24(%r10),%eax
    lea (%rax,%rax,2),%ecx
    rep movsq
    ret
.Lpf_take_next:
    add $FP_RECORD_BYTES,%r10
    dec %r9d
    jmp .Lpf_take_record
.Lpf_take_revoke:
    call frontend_rows_prefetch_cancel
.Lpf_take_none:
    mov $-1,%eax
    ret

.popsection # complete armed preflight and its private helpers
