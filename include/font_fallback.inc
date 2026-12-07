# Prefer a regular CJK face for missing East Asian glyphs before a previously
# loaded symbol/serif face. The configured primary always gets the first try.
# File snapshots retain sfnt's immutability contract; no fontconfig is required.
.pushsection .ztty.optional_text,"ax",@progbits
.Lr_cjk_resolve: # scalar -> rax face/0, edx glyph/0
    lea -0x2e80(%rdi),%eax
    cmp $0x717f,%eax
    jbe .Lr_cjk_needed
    lea -0xf900(%rdi),%eax
    cmp $0x1ff,%eax
    jbe .Lr_cjk_needed
    lea -0xfe10(%rdi),%eax
    cmp $0x5f,%eax
    jbe .Lr_cjk_needed
    lea -0xff00(%rdi),%eax
    cmp $0xef,%eax
    jbe .Lr_cjk_needed
    lea -0x20000(%rdi),%eax
    cmp $0x123af,%eax
    ja .Lr_cjk_none
.Lr_cjk_needed:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    cmpl $0,.Lr_cjk_tried(%rip)
    jne .Lr_cjk_lookup
    cmpl $62,.Lr_fallback_count(%rip)
    jae .Lr_cjk_empty
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jz .Lr_cjk_discover
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jmp .Lr_cjk_empty
.Lr_cjk_discover:
    movl $1,.Lr_cjk_tried(%rip)
    lea .Lr_cjk_candidates(%rip),%r12
.Lr_cjk_candidate:
    mov (%r12),%rdi
    test %rdi,%rdi
    jz .Lr_cjk_empty
    xor %esi,%esi
    cmpq $0,8(%r12)
    je .Lr_cjk_open
    # TTC face order varies by package. Select SC from the actual name table.
    lea 8(%r12),%rsi
    mov $1,%edx
    xor %ecx,%ecx
    call .Lr_probe_family
    test %rax,%rax
    js .Lr_cjk_next
    mov %edx,%esi
    mov (%r12),%rdi
.Lr_cjk_open:
    call font_open_mapped
    test %rax,%rax
    js .Lr_cjk_next
    mov %rax,%r13
    mov 8(%r12),%rsi
    test %rsi,%rsi
    jz .Lr_cjk_keep
    mov %rax,%rdi
    call .Lr_family_match
    test %eax,%eax
    jnz .Lr_cjk_keep
    mov %r13,%rdi
    call font_close
.Lr_cjk_next:
    add $16,%r12
    jmp .Lr_cjk_candidate
.Lr_cjk_keep:
    mov %r13,.Lr_cjk_face(%rip)
    mov .Lr_fallback_count(%rip),%edx
    lea .Lr_fallbacks(%rip),%rax
    mov %r13,(%rax,%rdx,8)
    incl .Lr_fallback_count(%rip)
    FRONTEND_ROWS_FONT_CHANGED
.Lr_cjk_lookup:
    mov .Lr_cjk_face(%rip),%rdi
    test %rdi,%rdi
    jz .Lr_cjk_empty
    mov %ebx,%esi
    call font_glyph
    test %eax,%eax
    jz .Lr_cjk_empty
    mov %eax,%edx
    mov .Lr_cjk_face(%rip),%rax
    jmp .Lr_cjk_return
.Lr_cjk_empty:
    xor %eax,%eax
    xor %edx,%edx
.Lr_cjk_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lr_cjk_none:
    xor %eax,%eax
    xor %edx,%edx
    ret
.popsection

.pushsection .rodata
.balign 8
.Lr_cjk_candidates:
    .quad .Lr_cjk_sourcehan,0
    .quad .Lr_cjk_arch,.Lr_cjk_sc_family
    .quad .Lr_cjk_debian,.Lr_cjk_sc_family
    .quad 0,0
.Lr_cjk_sourcehan: .asciz "/usr/share/fonts/adobe-source-han-sans/SourceHanSansCN-Regular.otf"
.Lr_cjk_arch: .asciz "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc"
.Lr_cjk_debian: .asciz "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
.Lr_cjk_sc_family: .asciz "Noto Sans CJK SC"
.popsection

.pushsection .bss
.balign 8
.Lr_cjk_face: .skip 8 # Alias owned by .Lr_fallbacks; cleared on reload/fork.
.popsection
