# Script preprocessing changes only the transient glyph stream. Cell Unicode,
# byte offsets and the application-facing terminal model remain authoritative.
.section .text

# Move one complete glyph record from edi to esi without losing any metadata.
# Moved ranges share their minimum source cluster, keeping caret/copy mapping
# coherent when a displayed vowel precedes its logically earlier base.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
sh_move_record:
    cmpl %esi,%edi
    je .Lsmove_done
    pushq %rbx
    pushq %rbp
    pushq %r12
    subq $64,%rsp
    movl %edi,%ebx
    movl %esi,%ebp
    cmpl %esi,%edi
    jbe .Lsmove_merge
    xchgl %edi,%esi
.Lsmove_merge:
    call sh_merge_lig_clusters
    leaq sh_records(%rip),%r12
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rsi
    movq %rsp,%rdi
    movl $8,%ecx
    rep movsq
    cmpl %ebp,%ebx
    jb .Lsmove_forward
    movl %ebx,%ecx
    subl %ebp,%ecx
    shlq $6,%rcx
    leaq -1(%r12,%rax),%rsi
    leaq 64(%rsi),%rdi
    std
    rep movsb
    cld
    jmp .Lsmove_restore
.Lsmove_forward:
    movl %ebp,%ecx
    subl %ebx,%ecx
    shlq $6,%rcx
    leaq (%r12,%rax),%rdi
    leaq 64(%rdi),%rsi
    rep movsb
.Lsmove_restore:
    movl %ebp,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%rdi
    movq %rsp,%rsi
    movl $8,%ecx
    rep movsq
    addq $64,%rsp
    popq %r12
    popq %rbp
    popq %rbx
.Lsmove_done:
    ret

# Thai/Lao SARA AM is a display decomposition: NIKHAHIT, then SARA AA.
# The new above-base component precedes intervening above vowels/tone marks.
.popsection # remaining optional function placement
sh_thai_preprocess:
    pushq %rbx
    pushq %rbp
    pushq %r12
    pushq %r13
    pushq %r14
    leaq sh_records(%rip),%r12
    xorl %ebx,%ebx
.Lsthai_loop:
    cmpl sh_count(%rip),%ebx
    jae .Lsthai_done
    movl %ebx,%eax
    shlq $6,%rax
    leaq (%r12,%rax),%r13
    movl 24(%r13),%ebp
    movl %ebp,%eax
    andl $-129,%eax
    cmpl $0xe33,%eax
    jne .Lsthai_next
    leal 1(%rbx),%edi
    movl $1,%esi
    call sh_insert
    cmpl $0,sh_error(%rip)
    jne .Lsthai_done
    leaq 64(%r13),%rdi
    movq %r13,%rsi
    movl $8,%ecx
    rep movsq
    leal -1(%rbp),%edi
    movl %edi,88(%r13)
    call sh_properties
    movl %eax,92(%r13)
    leal 0x1a(%rbp),%edi
    movl %edi,24(%r13)
    call sh_properties
    movl %eax,28(%r13)
    movl %ebx,%r14d
.Lsthai_back:
    testl %r14d,%r14d
    jz .Lsthai_reorder
    leal -1(%r14),%eax
    shlq $6,%rax
    movl 24(%r12,%rax),%eax
    andl $-129,%eax
    cmpl $0xe31,%eax
    je .Lsthai_back_one
    leal -0xe34(%rax),%edx
    cmpl $3,%edx
    jbe .Lsthai_back_one
    subl $0xe47,%eax
    cmpl $7,%eax
    ja .Lsthai_reorder
.Lsthai_back_one:
    decl %r14d
    jmp .Lsthai_back
.Lsthai_reorder:
    movl %ebx,%edi
    movl %r14d,%esi
    call sh_move_record
    incl %ebx
.Lsthai_next:
    incl %ebx
    jmp .Lsthai_loop
.Lsthai_done:
    popq %r14
    popq %r13
    popq %r12
    popq %rbp
    popq %rbx
    ret

# Syriac Alaph has additional non-connecting final and medial forms. The
# joining-group cases below augment the common U/R/L/D/C/T connection pass.
sh_syriac_forms:
    leaq sh_records(%rip),%r8
    movl sh_count(%rip),%r9d
    xorl %ecx,%ecx
    movl $-1,%r10d
.Lssyr_loop:
    cmpl %r9d,%ecx
    jae .Lssyr_done
    movl %ecx,%eax
    shlq $6,%rax
    leaq (%r8,%rax),%r11
    movl 28(%r11),%edx
    shrl $5,%edx
    andl $7,%edx
    cmpl $5,%edx
    je .Lssyr_next
    cmpl $-1,%r10d
    je .Lssyr_remember
    movl %r10d,%eax
    shlq $6,%rax
    leaq (%r8,%rax),%rdi
    movl 36(%rdi),%eax
    cmpl 36(%r11),%eax
    jne .Lssyr_remember
    movl 28(%rdi),%eax
    andl $0xff0000,%eax
    jz .Lssyr_same_script
    movl 28(%r11),%esi
    andl $0xff0000,%esi
    jz .Lssyr_same_script
    cmpl %esi,%eax
    jne .Lssyr_remember
.Lssyr_same_script:
    cmpl $0x710,24(%rdi)
    jne .Lssyr_current
    testl %edx,%edx
    jz .Lssyr_current
    cmpl $2,%edx
    je .Lssyr_current
    cmpl $8,32(%rdi)
    jne .Lssyr_previous_final2
    movl $64,32(%rdi)
    jmp .Lssyr_current
.Lssyr_previous_final2:
    testl $48,32(%rdi)
    jz .Lssyr_current
    movl $1,32(%rdi)
.Lssyr_current:
    cmpl $0x710,24(%r11)
    jne .Lssyr_remember
    movl 28(%rdi),%eax
    shrl $5,%eax
    andl $7,%eax
    cmpl $1,%eax
    jne .Lssyr_remember
    movl $16,32(%r11)
    movl 24(%rdi),%eax
    cmpl $0x715,%eax
    je .Lssyr_final3
    cmpl $0x716,%eax
    je .Lssyr_final3
    cmpl $0x72a,%eax
    je .Lssyr_final3
    cmpl $0x72f,%eax
    jne .Lssyr_remember
.Lssyr_final3:
    movl $32,32(%r11)
.Lssyr_remember:
    movl %ecx,%r10d
.Lssyr_next:
    incl %ecx
    jmp .Lssyr_loop
.Lssyr_done:
    ret
