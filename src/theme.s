# Recolor only cells which retain default/ANSI palette provenance. Literal RGB
# remains unchanged even when it happens to equal a previous theme color.
.include "terminal.inc"
.section .text
.global term_apply_theme
term_apply_theme: # edi=foreground,esi=background,rdx=16 RGB palette values
    push %rbx
    push %r12
    push %r13
    incq term_model_generation(%rip)
    and $0xffffff,%edi
    and $0xffffff,%esi
    mov %edi,term_default_fg(%rip)
    mov %esi,term_default_bg(%rip)
    # An omitted screen is an exact default/provenance blank. Recolor its
    # value without faulting its backing pages; physical rows follow below.
    cmpl $0,term_lazy_screen(%rip)
    je .Ltheme_lazy_ready
    movq term_default_fg(%rip),%rax
    movq %rax,term_lazy_colors(%rip)
.Ltheme_lazy_ready:
    test %rdx,%rdx
    jz 1f
    lea term_palette(%rip),%rdi
    mov %rdx,%rsi
    mov $16,%ecx
    rep movsl
1:  mov term_color_source(%rip),%edi
    lea term_fg(%rip),%rsi
    call theme_pair
    mov term_saved_color_source(%rip),%edi
    lea term_saved_fg(%rip),%rsi
    call theme_pair
    mov term_main_color_source(%rip),%edi
    lea term_main_fg(%rip),%rsi
    call theme_pair
    mov term_main_saved_state+60(%rip),%edi
    lea term_main_saved_state+8(%rip),%rsi
    call theme_pair
    mov term_alt_saved_state+60(%rip),%edi
    lea term_alt_saved_state+8(%rip),%rsi
    call theme_pair
    call term_primary_blank_refresh
    mov term_storage(%rip),%rdi
    test %rdi,%rdi
    jz 4f
    xor %ebx,%ebx
.Ltheme_primary_rows:
    cmp term_rows(%rip),%ebx
    jae .Ltheme_alternate
    lea term_primary_rows(%rip),%rax
    cmpb $0,(%rax,%rbx)
    je .Ltheme_primary_next
    mov %ebx,%edi
    call term_primary_row_read
    mov %rax,%rdi
    mov term_cols(%rip),%esi
    call theme_cells
.Ltheme_primary_next:
    inc %ebx
    jmp .Ltheme_primary_rows
.Ltheme_alternate:
    cmpl $2,term_lazy_screen(%rip)
    je .Ltheme_history
    mov term_storage(%rip),%rdi
    add term_screen_bytes(%rip),%rdi
    mov term_cols(%rip),%esi
    imul term_rows(%rip),%esi
    call theme_cells
.Ltheme_history:
    mov term_hist_count(%rip),%r12d
    mov term_primary_line(%rip),%r13
    sub %r12,%r13
    xor %ebx,%ebx
2:  cmp %r12d,%ebx
    jae 4f
    lea (%r13,%rbx),%rdi
    call term_retained_row
    test %rax,%rax
    jz 3f
    mov %rax,%rdi
    mov term_cols(%rip),%esi
    call theme_cells
3:  inc %ebx
    jmp 2b
4:  call term_mark_all
    xor %eax,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret

theme_cells:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %rdi,%rbx
    mov %rsi,%r12
1:  test %r12,%r12
    jz 2f
    mov %rbx,%rdi
    call term_cell_color_sources
    mov %eax,%edi
    lea TERM_CELL_FG(%rbx),%rsi
    call theme_pair
    add $TERM_CELL_SIZE,%rbx
    dec %r12
    jmp 1b
2:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

theme_pair: # edi=source code,rsi=two adjacent RGB words
    cmp $323,%edi
    ja 5f
    mov %edi,%eax
    xor %edx,%edx
    mov $18,%ecx
    div %ecx
    lea term_palette(%rip),%r8
    test %eax,%eax
    jz 2f
    cmp $1,%eax
    je 1f
    mov -8(%r8,%rax,4),%eax
    jmp 11f
1:  mov term_default_fg(%rip),%eax
11: mov %eax,(%rsi)
2:  test %edx,%edx
    jz 5f
    cmp $1,%edx
    je 3f
    mov -8(%r8,%rdx,4),%eax
    jmp 4f
3:  mov term_default_bg(%rip),%eax
4:  mov %eax,4(%rsi)
5:  ret
.section .note.GNU-stack,"",@progbits
