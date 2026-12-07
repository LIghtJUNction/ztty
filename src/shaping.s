# Bounded standalone OpenType shaping. The terminal's Unicode segmentation is
# shared with the model; font tables are read directly without a font library.
.include "sfnt/font.inc"
.include "shaping.inc"
.equ SH_RECORD,64
.equ SH_MAX_LOOKUPS,4096
.equ SH_WORK_BUDGET,2000000
.equ SH_CHANGED,1
.equ SH_VARIANT,2
.section .bss
.balign 16
sh_face: .skip 8
sh_input: .skip 8
sh_input_len: .skip 8
sh_output: .skip 8
sh_capacity: .skip 8
sh_pixels: .skip 4
sh_count: .skip 4
sh_record_limit: .skip 4
sh_error: .skip 4
sh_budget: .skip 4
sh_file_start: .skip 8
sh_file_end: .skip 8
sh_layout: .skip 8
sh_layout_end: .skip 8
sh_lookup_list: .skip 8
sh_feature_list: .skip 8
sh_language: .skip 8
sh_lookup_count: .skip 4
sh_table_kind: .skip 4
sh_layout_phase: .skip 4
sh_run_start: .skip 4
sh_run_end: .skip 4
sh_run_script: .skip 4
sh_run_level: .skip 4
sh_stage: .skip 4
sh_form_mask: .skip 4
sh_gpos_kern: .skip 4
sh_prefix_len: .skip 4
sh_cluster_byte: .skip 4
sh_gdef_class: .skip 8
sh_gdef_attach: .skip 8
sh_gdef_sets: .skip 8
sh_gdef_end: .skip 8
sh_bidi_printable: .skip 4 # Fill the existing pad before the aligned state.
# Small per-call state shares the already active header page. The large
# shaping, contextual, and Indic scratch arrays remain demand allocated.
.balign 8
sh_match_base: .skip 8
sh_match_store: .skip 8
sh_match_flags: .skip 4
sh_match_set: .skip 4
sh_context_active: .skip 4
sh_bidi_base: .skip 4
sh_indic_active: .skip 4
sh_indic_modern: .skip 4
sh_indic_virama: .skip 4
sh_indic_ra: .skip 4
sh_indic_reph_mode: .skip 4
sh_indic_base: .skip 4
sh_indic_reph: .skip 4
sh_indic_halant_gid: .skip 4
sh_records: .skip SHAPE_MAX_GLYPHS*SH_RECORD
sh_temporary: .skip SHAPE_MAX_GLYPHS*SH_RECORD
sh_cps: .skip SHAPE_MAX_GLYPHS*4
sh_levels: .skip SHAPE_MAX_GLYPHS
sh_order: .skip SHAPE_MAX_GLYPHS*4
sh_mapping: .skip SHAPE_MAX_GLYPHS*4
sh_lookup_masks: .skip SH_MAX_LOOKUPS*4
sh_prefix: .skip 264

.section .text
.global font_shape
.weak font_glyph_variant
font_shape:
    testq %rdi,%rdi
    jz .Lshape_invalid
    cmpq $16384,%rdx
    ja .Lshape_too_big
    testl %ecx,%ecx
    jz .Lshape_invalid
    cmpl $1024,%ecx
    ja .Lshape_invalid
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $24,%rsp
    movq %rdi,sh_face(%rip)
    movq %rsi,sh_input(%rip)
    movq %rdx,sh_input_len(%rip)
    movq %r8,sh_output(%rip)
    movq %r9,sh_capacity(%rip)
    movl %ecx,sh_pixels(%rip)
    movl $0,sh_count(%rip)
    movl $SHAPE_MAX_GLYPHS,sh_record_limit(%rip)
    movl $0,sh_context_active(%rip)
    movl $0,sh_run_end(%rip)
    movl $0,sh_error(%rip)
    movl $SH_WORK_BUDGET,sh_budget(%rip)
    movl $0,sh_prefix_len(%rip)
    movl $0,sh_cluster_byte(%rip)
    movq F_DATA(%rdi),%rax
    testq %rax,%rax
    jz .Lshape_public_invalid
    movq %rax,sh_file_start(%rip)
    movq F_SIZE(%rdi),%rdx
    cmpq $FONT_MAX_FILE,%rdx
    ja .Lshape_public_invalid
    addq %rdx,%rax
    jc .Lshape_public_invalid
    movq %rax,sh_file_end(%rip)
    movl F_UPM(%rdi),%eax
    decl %eax
    cmpl $65534,%eax
    ja .Lshape_public_invalid
    movl F_GLYPHS(%rdi),%eax
    decl %eax
    cmpl $65534,%eax
    ja .Lshape_public_invalid
    xorl %ebx,%ebx
    leaq sh_records(%rip),%r12
.Lshape_decode_loop:
    cmpq sh_input_len(%rip),%rbx
    jae .Lshape_decode_done
    movq sh_input(%rip),%rdi
    addq %rbx,%rdi
    movq sh_input_len(%rip),%rsi
    subq %rbx,%rsi
    call sh_decode
    movl %eax,%r13d
    movl %edx,%r14d
    cmpl $0,sh_prefix_len(%rip)
    je .Lshape_new_cluster
    leaq sh_prefix(%rip),%rdi
    movl sh_prefix_len(%rip),%esi
    movl %r13d,%edx
    call term_grapheme_boundary
    testl %eax,%eax
    jz .Lshape_append_prefix
.Lshape_new_cluster:
    movl %ebx,sh_cluster_byte(%rip)
    movl $0,sh_prefix_len(%rip)
.Lshape_append_prefix:
    leaq sh_prefix(%rip),%rsi
    movl sh_prefix_len(%rip),%eax
    addq %rax,%rsi
    movl %r13d,%edi
    call term_utf8_encode
    addl sh_prefix_len(%rip),%eax
    cmpl $256,%eax
    ja .Lshape_prefix_overflow
    movl %eax,sh_prefix_len(%rip)
    jmp .Lshape_record
.Lshape_prefix_overflow:
    movl %ebx,sh_cluster_byte(%rip)
    leaq sh_prefix(%rip),%rsi
    movl %r13d,%edi
    call term_utf8_encode
    movl %eax,sh_prefix_len(%rip)
.Lshape_record:
    movq %r12,%rdi
    xorl %eax,%eax
    movl $8,%ecx
    rep stosq
    movl sh_cluster_byte(%rip),%eax
    movl %eax,4(%r12)
    movl %r13d,24(%r12)
    movl %r13d,%edi
    call sh_properties
    movl %eax,28(%r12)
    movl $-1,44(%r12)
    addq %r14,%rbx
    addq $SH_RECORD,%r12
    incl sh_count(%rip)
    jmp .Lshape_decode_loop
.Lshape_decode_done:
    call sh_thai_preprocess
    call sh_khmer_preprocess
    call sh_normalize
    call sh_hangul_prepare
    cmpl $0,sh_error(%rip)
    jne .Lshape_public_error
    call sh_apply_bidi
    call sh_joining
    call sh_gdef_initialize
    movl $0,sh_layout_phase(%rip)
    movl $0,sh_run_start(%rip)
.Lshape_run_loop:
    movl sh_run_start(%rip),%eax
    cmpl sh_count(%rip),%eax
    jae .Lshape_finish_layout
    call sh_find_run
    movl $0,sh_table_kind(%rip)
    call sh_layout_run
    cmpl $0,sh_error(%rip)
    jne .Lshape_public_error
    movl sh_run_start(%rip),%ebx
.Lshape_advances:
    cmpl sh_run_end(%rip),%ebx
    jae .Lshape_position
    movl %ebx,%eax
    shlq $6,%rax
    leaq sh_records(%rip),%r12
    addq %rax,%r12
    movq sh_face(%rip),%rdi
    movl (%r12),%esi
    call font_advance
    movl %eax,0(%rsp)
    testl $0x1000000,28(%r12)
    jz .Lshape_mark_advance
    testl $SH_CHANGED,60(%r12)
    jz .Lshape_zero_advance
.Lshape_mark_advance:
    # Sinhala follows the USE mark-width convention: zero GDEF marks before
    # GPOS, even when the font gives their alternate a nonzero hmtx advance.
    # Other Indic script models retain their nominal mark widths.
    cmpl $10,sh_indic_active(%rip)
    je .Lshape_gdef_mark_advance
    cmpl $0,sh_indic_active(%rip)
    jne .Lshape_nominal_advance
.Lshape_gdef_mark_advance:
    movq sh_gdef_class(%rip),%rdi
    movl (%r12),%esi
    call sh_class
    cmpl $3,%eax
    je .Lshape_zero_advance
    testl %eax,%eax
    jnz .Lshape_nominal_advance
    testl $0x2000000,28(%r12)
    jz .Lshape_nominal_advance
    testl $SH_CHANGED,60(%r12)
    jnz .Lshape_nominal_advance
.Lshape_zero_advance:
    xorl %eax,%eax
    jmp .Lshape_store_advance
.Lshape_nominal_advance:
    movl 0(%rsp),%eax
.Lshape_store_advance:
    movslq %eax,%rdi
    call sh_scale
    movl %eax,8(%r12)
    incl %ebx
    jmp .Lshape_advances
.Lshape_position:
    movl sh_run_end(%rip),%eax
    movl %eax,sh_run_start(%rip)
    jmp .Lshape_run_loop
.Lshape_finish_layout:
    movl $1,sh_layout_phase(%rip)
    movl $0,sh_run_start(%rip)
.Lshape_position_loop:
    movl sh_run_start(%rip),%eax
    cmpl sh_count(%rip),%eax
    jae .Lshape_finish_position
    call sh_find_run
    movl $0,sh_gpos_kern(%rip)
    movl $1,sh_table_kind(%rip)
    call sh_layout_run
    call sh_legacy_kern
    cmpl $0,sh_error(%rip)
    jne .Lshape_public_error
    movl sh_run_end(%rip),%eax
    movl %eax,sh_run_start(%rip)
    jmp .Lshape_position_loop
.Lshape_finish_position:
    call sh_visual_order
    call sh_output_glyphs
    jmp .Lshape_public_return
.Lshape_public_invalid:
    movq $-22,%rax
    jmp .Lshape_public_return
.Lshape_public_error:
    movslq sh_error(%rip),%rax
.Lshape_public_return:
    addq $24,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lshape_invalid:
    movq $-22,%rax
    ret
.Lshape_too_big:
    movq $-7,%rax
    ret

# Decode one bounded UTF8 scalar. Ill-formed bytes become U+FFFD one byte at a
# time; valid input from term_cell_utf8 never takes the recovery path.
sh_decode:
    movzbl (%rdi),%eax
    movl $1,%edx
    cmpl $128,%eax
    jb .Lsh_decode_done
    cmpl $0xc2,%eax
    jb .Lsh_decode_bad
    cmpl $0xdf,%eax
    ja .Lsh_decode_three
    andl $31,%eax
    movl $2,%edx
    movl $128,%r8d
    jmp .Lsh_decode_cont
.Lsh_decode_three:
    cmpl $0xef,%eax
    ja .Lsh_decode_four
    andl $15,%eax
    movl $3,%edx
    movl $0x800,%r8d
    jmp .Lsh_decode_cont
.Lsh_decode_four:
    cmpl $0xf4,%eax
    ja .Lsh_decode_bad
    andl $7,%eax
    movl $4,%edx
    movl $0x10000,%r8d
.Lsh_decode_cont:
    cmpq %rdx,%rsi
    jb .Lsh_decode_bad
    movl $1,%ecx
.Lsh_decode_cont_loop:
    movzbl (%rdi,%rcx),%r9d
    movl %r9d,%r10d
    andl $0xc0,%r10d
    cmpl $0x80,%r10d
    jne .Lsh_decode_bad
    andl $63,%r9d
    shll $6,%eax
    orl %r9d,%eax
    incl %ecx
    cmpl %edx,%ecx
    jb .Lsh_decode_cont_loop
    cmpl %r8d,%eax
    jb .Lsh_decode_bad
    cmpl $0x10ffff,%eax
    ja .Lsh_decode_bad
    cmpl $0xd800,%eax
    jb .Lsh_decode_done
    cmpl $0xdfff,%eax
    jbe .Lsh_decode_bad
.Lsh_decode_done:
    ret
.Lsh_decode_bad:
    movl $0xfffd,%eax
    movl $1,%edx
    ret

# Every OpenType scalar read is checked against the immutable mmap bounds and
# consumes a shared work budget. Subtable headers add tighter semantic limits.
sh_u16:
    cmpq sh_file_start(%rip),%rdi
    jb sh_bad
    movq sh_file_end(%rip),%rax
    subq $2,%rax
    cmpq %rax,%rdi
    ja sh_bad
    decl sh_budget(%rip)
    js sh_exhausted
    movzwl (%rdi),%eax
    rolw $8,%ax
    ret
sh_s16:
    subq $8,%rsp
    call sh_u16
    movswl %ax,%eax
    addq $8,%rsp
    ret
sh_u32:
    cmpq sh_file_start(%rip),%rdi
    jb sh_bad
    movq sh_file_end(%rip),%rax
    subq $4,%rax
    cmpq %rax,%rdi
    ja sh_bad
    decl sh_budget(%rip)
    js sh_exhausted
    movl (%rdi),%eax
    bswap %eax
    ret
sh_bad:
    movl $-22,sh_error(%rip)
    xorl %eax,%eax
    ret
sh_exhausted:
    movl $-7,sh_error(%rip)
    xorl %eax,%eax
    ret

# Glyph coverage lookup: pointer rdi,gid esi -> index or -1.
sh_coverage:
    pushq %rbx
    pushq %r12
    pushq %r13
    pushq %r14
    subq $8,%rsp
    movq %rdi,%rbx
    movl %esi,%r12d
    call sh_u16
    movl %eax,%r14d
    leaq 2(%rbx),%rdi
    call sh_u16
    movl %eax,%r13d
    xorl %r8d,%r8d
.Lsh_coverage_search:
    cmpl %r13d,%r8d
    jae .Lsh_coverage_none
    leal (%r8,%r13),%r9d
    shrl $1,%r9d
    cmpl $1,%r14d
    je .Lsh_coverage_one
    cmpl $2,%r14d
    jne .Lsh_coverage_none
    leaq (%r9,%r9,2),%rax
    leaq 4(%rbx,%rax,2),%r10
    movq %r10,%rdi
    call sh_u16
    cmpl %eax,%r12d
    jb .Lsh_coverage_lower
    movl %eax,%r11d
    leaq 2(%r10),%rdi
    call sh_u16
    cmpl %eax,%r12d
    ja .Lsh_coverage_upper
    leaq 4(%r10),%rdi
    call sh_u16
    addl %r12d,%eax
    subl %r11d,%eax
    jmp .Lsh_coverage_return
.Lsh_coverage_one:
    leaq 4(%rbx,%r9,2),%rdi
    call sh_u16
    cmpl %eax,%r12d
    jb .Lsh_coverage_lower
    ja .Lsh_coverage_upper
    movl %r9d,%eax
    jmp .Lsh_coverage_return
.Lsh_coverage_lower:
    movl %r9d,%r13d
    jmp .Lsh_coverage_search
.Lsh_coverage_upper:
    leal 1(%r9),%r8d
    jmp .Lsh_coverage_search
.Lsh_coverage_none:
    movl $-1,%eax
.Lsh_coverage_return:
    addq $8,%rsp
    popq %r14
    popq %r13
    popq %r12
    popq %rbx
    ret

# ClassDef formats1/2; unspecified glyphs are class0.
sh_class:
    testq %rdi,%rdi
    jz .Lsh_class_zero
    pushq %rbx
    pushq %r12
    pushq %r13
    movq %rdi,%rbx
    movl %esi,%r12d
    call sh_u16
    cmpl $1,%eax
    je .Lsh_class_one
    cmpl $2,%eax
    jne .Lsh_class_none
    leaq 2(%rbx),%rdi
    call sh_u16
    movl %eax,%r13d
    xorl %r8d,%r8d
.Lsh_class_search:
    cmpl %r13d,%r8d
    jae .Lsh_class_none
    leal (%r8,%r13),%r9d
    shrl $1,%r9d
    leaq (%r9,%r9,2),%rax
    leaq 4(%rbx,%rax,2),%r10
    movq %r10,%rdi
    call sh_u16
    cmpl %eax,%r12d
    jb .Lsh_class_lower
    leaq 2(%r10),%rdi
    call sh_u16
    cmpl %eax,%r12d
    ja .Lsh_class_upper
    leaq 4(%r10),%rdi
    call sh_u16
    jmp .Lsh_class_return
.Lsh_class_lower:
    movl %r9d,%r13d
    jmp .Lsh_class_search
.Lsh_class_upper:
    leal 1(%r9),%r8d
    jmp .Lsh_class_search
.Lsh_class_one:
    leaq 2(%rbx),%rdi
    call sh_u16
    subl %eax,%r12d
    js .Lsh_class_none
    leaq 4(%rbx),%rdi
    call sh_u16
    cmpl %eax,%r12d
    jae .Lsh_class_none
    leaq 6(%rbx,%r12,2),%rdi
    call sh_u16
    jmp .Lsh_class_return
.Lsh_class_none:
    xorl %eax,%eax
.Lsh_class_return:
    popq %r13
    popq %r12
    popq %rbx
    ret
.Lsh_class_zero:
    xorl %eax,%eax
    ret

.include "shaping_pipeline.inc"
.include "shaping_layout.inc"
.include "shaping_gsub.inc"
.include "shaping_gpos.inc"
.include "shaping_kern.inc"
.include "shaping_scripts.inc"
.include "shaping_indic.inc"
.include "shaping_seasia.inc"
.include "shaping_hangul.inc"
.section .note.GNU-stack,"",@progbits

.section .text
.globl font_shape_trim_scratch
.hidden font_shape_trim_scratch
# font_shape copies its result to the caller before returning. No public
# result or persistent cache refers to these per-call shaping work arrays.
font_shape_trim_scratch:
    lea sh_records(%rip),%rdi
    add $4095,%rdi
    and $-4096,%rdi
    lea sh_probe_backup+256*SH_RECORD(%rip),%rsi
    and $-4096,%rsi
    sub %rdi,%rsi
    jbe 1f
    mov $4,%edx
    mov $28,%eax
    syscall
1:  xor %eax,%eax
    ret
