# Bounded X11 COMPOUND_TEXT conversion, with no runtime codec libraries.
# Specification: https://xorg.freedesktop.org/archive/current/doc/xorg-docs/ctext/ctext.html
# ct_utf8(src,len,dst,cap) -> byte count or negative errno. No output NUL.
# All input is validated before any destination byte is changed. Source and
# destination ranges must not overlap. Input<=256KiB, capacity<=1MiB.
# Errors: -84 malformed/unmappable, -95 unsupported set/mandatory extension,
# -28 insufficient output, -7 configured bound, -22 invalid/overlapping ranges.
.include "compound_text_data.inc"
.equ CT_INPUT_MAX,262144
.equ CT_OUTPUT_MAX,1048576
.equ CT_SRC,0
.equ CT_END,8
.equ CT_DST,16
.equ CT_CAP,24
.equ CT_GL,32
.equ CT_GR,36
.equ CT_UTF8,40
.equ CT_DEPTH,44
.equ CT_DIRECTED,48
.equ CT_GRAPHIC,52
.equ CT_IGNORE,56
.equ CT_OUTER_END,64
.equ CT_FIXED,72
.equ CT_SEGMENT_START,80

.section .text
.global ct_utf8
.type ct_utf8,@function
ct_utf8:
    testq %rsi,%rsi
    jz .Lct_empty
    cmpq $CT_INPUT_MAX,%rsi
    ja .Lct_big_direct
    cmpq $CT_OUTPUT_MAX,%rcx
    ja .Lct_big_direct
    testq %rdi,%rdi
    jz .Lct_invalid_direct
    movq %rdi,%rax
    addq %rsi,%rax
    jc .Lct_invalid_direct
    movq %rdx,%r8
    addq %rcx,%r8
    jc .Lct_invalid_direct
    testq %rcx,%rcx
    jz .Lct_ranges_ok
    testq %rdx,%rdx
    jz .Lct_invalid_direct
    cmpq %r8,%rdi
    jae .Lct_ranges_ok
    cmpq %rax,%rdx
    jb .Lct_invalid_direct
.Lct_ranges_ok:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    pushq %r15
    subq $104,%rsp
    movq %rsp,%rbp
    movq %rdi,CT_SRC(%rbp)
    movq %rax,CT_END(%rbp)
    movq %rdx,CT_DST(%rbp)
    movq %rcx,CT_CAP(%rbp)
    xorl %r15d,%r15d
    call .Lct_parse
    testq %rax,%rax
    js .Lct_return
    cmpq CT_CAP(%rbp),%rax
    ja .Lct_no_space
    testq %rax,%rax
    jz .Lct_return
    movq CT_DST(%rbp),%r15
    call .Lct_parse
.Lct_return:
    addq $104,%rsp
    popq %r15
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret
.Lct_no_space:
    movq $-28,%rax
    jmp .Lct_return
.Lct_empty:
    xorl %eax,%eax
    ret
.Lct_big_direct:
    movq $-7,%rax
    ret
.Lct_invalid_direct:
    movq $-22,%rax
    ret

# Internal parser context uses rbp, source r12/end r13, count r14 and optional
# output base r15. Helpers preserve that context except their stated outputs.
.Lct_parse:
    subq $8,%rsp
    movq CT_SRC(%rbp),%r12
    movq CT_END(%rbp),%r13
    xorl %r14d,%r14d
    movl $0,CT_GL(%rbp)
    movl $16,CT_GR(%rbp)
    movq $0,CT_UTF8(%rbp)
    movq $0,CT_DIRECTED(%rbp)
    movl $0,CT_IGNORE(%rbp)
.Lct_next:
    cmpq %r13,%r12
    jae .Lct_finish_directions
    movzbl (%r12),%eax
    cmpb $27,%al
    je .Lct_escape
    cmpl $0,CT_UTF8(%rbp)
    jne .Lct_utf_scalar
    incq %r12
    cmpb $9,%al
    je .Lct_control_emit
    cmpb $10,%al
    je .Lct_control_emit
    cmpb $0x9b,%al
    je .Lct_direction
    cmpb $32,%al
    jb .Lct_unknown_control
    cmpb $127,%al
    je .Lct_unknown_control
    cmpb $128,%al
    jb .Lct_gl
    cmpb $160,%al
    jb .Lct_unknown_control
    movl CT_GR(%rbp),%ebx
    movl $128,%r11d
    jmp .Lct_charset
.Lct_gl:
    movl CT_GL(%rbp),%ebx
    xorl %r11d,%r11d
.Lct_charset:
    cmpl $64,%ebx
    jae .Lct_multibyte
    cmpl $16,%ebx
    jae .Lct_iso
    subl %r11d,%eax
    cmpl $32,%eax
    jne .Lct_single_lower
    testl %r11d,%r11d
    jz .Lct_graphic_emit
    jmp .Lct_bad
.Lct_single_lower:
    cmpl $33,%eax
    jb .Lct_bad
    cmpl $126,%eax
    ja .Lct_bad
    testl %ebx,%ebx
    jz .Lct_graphic_emit
    cmpl $1,%ebx
    jne .Lct_katakana
    cmpl $0x5c,%eax
    jne .Lct_roman_overline
    movl $0xa5,%eax
    jmp .Lct_graphic_emit
.Lct_roman_overline:
    cmpl $0x7e,%eax
    jne .Lct_graphic_emit
    movl $0x203e,%eax
    jmp .Lct_graphic_emit
.Lct_katakana:
    cmpl $0x5f,%eax
    ja .Lct_bad
    addl $(0xff61-0x21),%eax
    jmp .Lct_graphic_emit
.Lct_iso:
    cmpl $31,%ebx
    ja .Lct_bad
    subl $160,%eax
    cmpl $95,%eax
    ja .Lct_bad
    subl $16,%ebx
    imull $96,%ebx,%ebx
    addl %ebx,%eax
    leaq ct_iso_tables(%rip),%rdx
    movzwl (%rdx,%rax,2),%eax
    testl %eax,%eax
    jz .Lct_bad
    jmp .Lct_graphic_emit
.Lct_multibyte:
    subl %r11d,%eax
    subl $33,%eax
    cmpl $93,%eax
    ja .Lct_bad
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%ecx
    incq %r12
    subl %r11d,%ecx
    subl $33,%ecx
    cmpl $93,%ecx
    ja .Lct_bad
    subl $64,%ebx
    cmpl $3,%ebx
    ja .Lct_bad
    leaq ct_multibyte_tables(%rip),%rdx
    movslq (%rdx,%rbx,4),%r8
    addq %rdx,%r8
    leaq (%r8,%rax,4),%rdx
    movzbl (%rdx),%eax
    subl %eax,%ecx
    movzbl 1(%rdx),%eax
    cmpl %eax,%ecx
    jae .Lct_bad
    movzwl 2(%rdx),%eax
    addl %ecx,%eax
    movzwl (%r8,%rax,2),%eax
    testl %eax,%eax
    jz .Lct_bad
    jmp .Lct_graphic_emit
.Lct_utf_scalar:
    call .Lct_decode_utf8
    testl %eax,%eax
    js .Lct_parse_return
    cmpb $9,%al
    jne .Lct_utf_newline
    cmpl $9,%eax
    je .Lct_control_emit
.Lct_utf_newline:
    cmpl $10,%eax
    je .Lct_control_emit
.Lct_graphic_emit:
    cmpl $0,CT_DIRECTED(%rbp)
    je .Lct_graphic_ready
    cmpl $0,CT_DEPTH(%rbp)
    je .Lct_bad
.Lct_graphic_ready:
    movl $1,CT_GRAPHIC(%rbp)
.Lct_control_emit:
    call .Lct_emit
    testl %eax,%eax
    js .Lct_parse_return
    jmp .Lct_next

.Lct_escape:
    incq %r12
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    cmpl $'(',%eax
    je .Lct_designate_gl
    cmpl $')',%eax
    je .Lct_designate_gr
    cmpl $'-',%eax
    je .Lct_designate_iso
    cmpl $'$',%eax
    je .Lct_designate_multi
    cmpl $'%',%eax
    je .Lct_percent
    cmpl $'#',%eax
    je .Lct_version
    jmp .Lct_unknown_escape
.Lct_designate_gl:
    movl $CT_GL,%ebx
    jmp .Lct_designate_single
.Lct_designate_gr:
    movl $CT_GR,%ebx
.Lct_designate_single:
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    xorl %edx,%edx
    cmpl $'B',%eax
    je .Lct_set_charset
    incl %edx
    cmpl $'J',%eax
    je .Lct_set_charset
    incl %edx
    cmpl $'I',%eax
    je .Lct_set_charset
    jmp .Lct_unknown_escape
.Lct_set_charset:
    movl %edx,(%rbp,%rbx)
    movl $0,CT_UTF8(%rbp)
    jmp .Lct_next
.Lct_designate_iso:
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    cmpl $127,%eax
    jae .Lct_bad
    leaq ct_iso_final(%rip),%rdx
    movzbl (%rdx,%rax),%edx
    cmpl $255,%edx
    je .Lct_unknown_escape
    movl $CT_GR,%ebx
    jmp .Lct_set_charset
.Lct_designate_multi:
    leaq 2(%r12),%rax
    cmpq %r13,%rax
    ja .Lct_bad
    movzbl (%r12),%eax
    movl $CT_GL,%ebx
    cmpl $'(',%eax
    je .Lct_multi_final
    movl $CT_GR,%ebx
    cmpl $')',%eax
    je .Lct_multi_final
    incq %r12
    jmp .Lct_unknown_escape
.Lct_multi_final:
    movzbl 1(%r12),%eax
    addq $2,%r12
    leal -'A'(%rax),%edx
    cmpl $3,%edx
    ja .Lct_unknown_escape
    addl $64,%edx
    jmp .Lct_set_charset

.Lct_percent:
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    cmpl $'G',%eax
    je .Lct_utf8_begin
    cmpl $'@',%eax
    je .Lct_utf8_end
    cmpl $'/',%eax
    je .Lct_extended
    jmp .Lct_unknown_escape
.Lct_utf8_begin:
    movl $1,CT_UTF8(%rbp)
    jmp .Lct_next
.Lct_utf8_end:
    movl $0,CT_UTF8(%rbp)
    jmp .Lct_next
.Lct_extended:
    leaq 3(%r12),%rax
    cmpq %r13,%rax
    ja .Lct_bad
    movzbl (%r12),%ebx
    subl $'0',%ebx
    cmpl $15,%ebx
    ja .Lct_bad
    movzbl 1(%r12),%eax
    movzbl 2(%r12),%edx
    subl $128,%eax
    subl $128,%edx
    cmpl $127,%eax
    ja .Lct_bad
    cmpl $127,%edx
    ja .Lct_bad
    shll $7,%eax
    orl %edx,%eax
    addq $3,%r12
    leaq (%r12,%rax),%r8
    cmpq %r13,%r8
    ja .Lct_bad
    movq %r8,CT_SEGMENT_START(%rbp)
    cmpl $4,%ebx
    ja .Lct_unsupported_segment
    movl %ebx,CT_FIXED(%rbp)
    movq %r12,%rdi
    xorl %ecx,%ecx
.Lct_segment_name:
    cmpq %r8,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    cmpl $2,%eax
    je .Lct_segment_named
    cmpl $32,%eax
    jb .Lct_bad
    cmpl $127,%eax
    je .Lct_bad
    cmpl $'*',%eax
    je .Lct_bad
    cmpl $'?',%eax
    je .Lct_bad
    incl %ecx
    cmpl $255,%ecx
    ja .Lct_bad
    jmp .Lct_segment_name
.Lct_segment_named:
    testl %ecx,%ecx
    jz .Lct_bad
    leaq ct_utf8_name(%rip),%rsi
    cmpl $5,%ecx
    je .Lct_name_compare
    leaq ct_utf8_short(%rip),%rsi
    cmpl $4,%ecx
    je .Lct_name_compare
    leaq ct_utf8_string(%rip),%rsi
    cmpl $11,%ecx
    jne .Lct_unsupported_segment
.Lct_name_compare:
    movzbl (%rdi),%eax
    leal -'A'(%rax),%edx
    cmpl $('Z'-'A'),%edx
    ja .Lct_name_lower
    orl $32,%eax
.Lct_name_lower:
    cmpb (%rsi),%al
    jne .Lct_unsupported_segment
    incq %rdi
    incq %rsi
    decl %ecx
    jnz .Lct_name_compare
    movq %r13,CT_OUTER_END(%rbp)
    movq CT_SEGMENT_START(%rbp),%r13
.Lct_segment_utf8:
    cmpq %r13,%r12
    jae .Lct_segment_done
    movq %r12,%rbx
    call .Lct_decode_utf8
    testl %eax,%eax
    js .Lct_parse_return
    cmpl $0,CT_FIXED(%rbp)
    je .Lct_segment_width_ready
    movq %r12,%rdx
    subq %rbx,%rdx
    cmpl CT_FIXED(%rbp),%edx
    jne .Lct_bad
.Lct_segment_width_ready:
    cmpl $0,CT_DIRECTED(%rbp)
    je .Lct_segment_emit
    cmpl $0,CT_DEPTH(%rbp)
    je .Lct_bad
.Lct_segment_emit:
    movl $1,CT_GRAPHIC(%rbp)
    call .Lct_emit
    testl %eax,%eax
    js .Lct_parse_return
    jmp .Lct_segment_utf8
.Lct_segment_done:
    movq CT_OUTER_END(%rbp),%r13
    jmp .Lct_next
.Lct_unsupported_segment:
    cmpl $0,CT_IGNORE(%rbp)
    je .Lct_unsupported
    movq CT_SEGMENT_START(%rbp),%r12
    jmp .Lct_next

.Lct_version:
    movq CT_SRC(%rbp),%rax
    addq $2,%rax
    cmpq %rax,%r12
    jne .Lct_bad
    leaq 2(%r12),%rax
    cmpq %r13,%rax
    ja .Lct_bad
    movzbl (%r12),%edx
    subl $32,%edx
    cmpl $15,%edx
    ja .Lct_bad
    movzbl 1(%r12),%eax
    addq $2,%r12
    cmpl $'0',%eax
    je .Lct_ignore_extensions
    cmpl $'1',%eax
    jne .Lct_bad
    testl %edx,%edx
    jnz .Lct_unsupported
    jmp .Lct_next
.Lct_ignore_extensions:
    movl $1,CT_IGNORE(%rbp)
    jmp .Lct_next
.Lct_unknown_control:
    cmpl $0,CT_IGNORE(%rbp)
    je .Lct_bad
    jmp .Lct_next
.Lct_unknown_escape:
    cmpl $0,CT_IGNORE(%rbp)
    je .Lct_unsupported
.Lct_skip_escape:
    cmpl $0x30,%eax
    jae .Lct_escape_final
    cmpl $0x20,%eax
    jb .Lct_bad
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    jmp .Lct_skip_escape
.Lct_escape_final:
    cmpl $0x7e,%eax
    ja .Lct_bad
    jmp .Lct_next

.Lct_direction:
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    cmpl $']',%eax
    je .Lct_direction_pop
    cmpl $'1',%eax
    je .Lct_direction_push
    cmpl $'2',%eax
    jne .Lct_unknown_csi
.Lct_direction_push:
    cmpq %r13,%r12
    jae .Lct_bad
    cmpb $']',(%r12)
    jne .Lct_unknown_csi
    incq %r12
    cmpl $0,CT_DIRECTED(%rbp)
    jne .Lct_direction_nest
    cmpl $0,CT_GRAPHIC(%rbp)
    jne .Lct_bad
.Lct_direction_nest:
    cmpl $125,CT_DEPTH(%rbp)
    jae .Lct_big
    incl CT_DEPTH(%rbp)
    movl $1,CT_DIRECTED(%rbp)
    addl $(0x202a-'1'),%eax
    jmp .Lct_control_emit
.Lct_direction_pop:
    cmpl $0,CT_DEPTH(%rbp)
    je .Lct_bad
    decl CT_DEPTH(%rbp)
    movl $0x202c,%eax
    jmp .Lct_control_emit
.Lct_unknown_csi:
    cmpl $0,CT_IGNORE(%rbp)
    je .Lct_unsupported
    xorl %ebx,%ebx
.Lct_skip_csi:
    cmpl $0x40,%eax
    jae .Lct_escape_final
    cmpl $0x30,%eax
    jb .Lct_skip_csi_intermediate
    testl %ebx,%ebx
    jnz .Lct_bad
    jmp .Lct_skip_csi_next
.Lct_skip_csi_intermediate:
    cmpl $0x20,%eax
    jb .Lct_bad
    movl $1,%ebx
.Lct_skip_csi_next:
    cmpq %r13,%r12
    jae .Lct_bad
    movzbl (%r12),%eax
    incq %r12
    jmp .Lct_skip_csi
.Lct_finish_directions:
    cmpl $0,CT_DEPTH(%rbp)
    je .Lct_success
    decl CT_DEPTH(%rbp)
    movl $0x202c,%eax
    call .Lct_emit
    testl %eax,%eax
    js .Lct_parse_return
    jmp .Lct_finish_directions
.Lct_success:
    movq %r14,%rax
    jmp .Lct_parse_return
.Lct_bad:
    movq $-84,%rax
    jmp .Lct_parse_return
.Lct_unsupported:
    movq $-95,%rax
    jmp .Lct_parse_return
.Lct_big:
    movq $-7,%rax
.Lct_parse_return:
    addq $8,%rsp
    ret

# Read one strict UTF-8 scalar from r12..r13. Advance only within that range.
.Lct_decode_utf8:
    movzbl (%r12),%eax
    incq %r12
    cmpl $128,%eax
    jb .Lct_decode_done
    cmpl $0xc2,%eax
    jb .Lct_decode_bad
    cmpl $0xe0,%eax
    jb .Lct_decode_two
    cmpl $0xf0,%eax
    jb .Lct_decode_three
    cmpl $0xf4,%eax
    ja .Lct_decode_bad
    movl $3,%ecx
    movl $0x10000,%r9d
    andl $7,%eax
    jmp .Lct_decode_bound
.Lct_decode_three:
    movl $2,%ecx
    movl $0x800,%r9d
    andl $15,%eax
    jmp .Lct_decode_bound
.Lct_decode_two:
    movl $1,%ecx
    movl $0x80,%r9d
    andl $31,%eax
.Lct_decode_bound:
    leaq (%r12,%rcx),%rdx
    cmpq %r13,%rdx
    ja .Lct_decode_bad
.Lct_decode_cont:
    movzbl (%r12),%edx
    subl $128,%edx
    cmpl $63,%edx
    ja .Lct_decode_bad
    shll $6,%eax
    orl %edx,%eax
    incq %r12
    decl %ecx
    jnz .Lct_decode_cont
    cmpl %r9d,%eax
    jb .Lct_decode_bad
    cmpl $0x10ffff,%eax
    ja .Lct_decode_bad
    leal -0xd800(%rax),%edx
    cmpl $0x7ff,%edx
    jbe .Lct_decode_bad
.Lct_decode_done:
    ret
.Lct_decode_bad:
    movq $-84,%rax
    ret

# Emit scalar eax, or merely count it during the first pass. Never overstore.
.Lct_emit:
    movl $1,%ecx
    cmpl $128,%eax
    jb .Lct_emit_length
    incl %ecx
    cmpl $0x800,%eax
    jb .Lct_emit_length
    incl %ecx
    cmpl $0x10000,%eax
    jb .Lct_emit_length
    incl %ecx
.Lct_emit_length:
    leaq (%r14,%rcx),%rdx
    cmpq $CT_OUTPUT_MAX,%rdx
    ja .Lct_emit_big
    testq %r15,%r15
    jz .Lct_emit_counted
    leaq (%r15,%r14),%rdi
    cmpl $1,%ecx
    je .Lct_emit_one
    movl %eax,%r8d
    andl $63,%r8d
    orl $128,%r8d
    movb %r8b,-1(%rdi,%rcx)
    shrl $6,%eax
    cmpl $2,%ecx
    je .Lct_emit_two_head
    movl %eax,%r8d
    andl $63,%r8d
    orl $128,%r8d
    movb %r8b,-2(%rdi,%rcx)
    shrl $6,%eax
    cmpl $3,%ecx
    je .Lct_emit_three_head
    movl %eax,%r8d
    andl $63,%r8d
    orl $128,%r8d
    movb %r8b,1(%rdi)
    shrl $6,%eax
    orl $0xf0,%eax
    jmp .Lct_emit_one
.Lct_emit_three_head:
    orl $0xe0,%eax
    jmp .Lct_emit_one
.Lct_emit_two_head:
    orl $0xc0,%eax
.Lct_emit_one:
    movb %al,(%rdi)
.Lct_emit_counted:
    movq %rdx,%r14
    xorl %eax,%eax
    ret
.Lct_emit_big:
    movq $-7,%rax
    ret

.section .rodata
ct_utf8_name: .ascii "utf-8"
ct_utf8_short: .ascii "utf8"
ct_utf8_string: .ascii "utf8_string"
.section .note.GNU-stack,"",@progbits
