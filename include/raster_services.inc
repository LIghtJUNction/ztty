# Appearance reload and cursor timing shared by both native frontends.
.section .text
.globl frontend_font_reload,frontend_config_changed,frontend_tick
.extern monotonic_ms,term_cursor_blink
# A notification-only fork must not retain private font snapshots or bitmap
# caches. Unlike reload, this never opens a font, changes metrics or wakes UI.
.globl frontend_fork_discard
.hidden frontend_fork_discard
frontend_fork_discard:
    push %rbx
    mov frontend_font_face(%rip),%rdi
    call font_close
    movq $0,frontend_font_face(%rip)
    xor %ebx,%ebx
1:  cmp .Lr_fallback_count(%rip),%ebx
    jae 2f
    lea .Lr_fallbacks(%rip),%rax
    mov (%rax,%rbx,8),%rdi
    call font_close
    inc %ebx
    jmp 1b
2:  movl $0,.Lr_fallback_count(%rip)
    movl $0,.Lr_cjk_tried(%rip)
    movl $0,.Lr_emoji_tried(%rip)
    movq $0,.Lr_emoji_face(%rip) # Aliases of entries in .Lr_fallbacks.
    movq $0,.Lr_cjk_face(%rip)
    pop %rbx
    ret

frontend_font_reload:
    cmpq $0,frontend_font_face(%rip)
    jne 1f
    xor %eax,%eax # Initial config is data only; opening a display loads fonts.
    ret
1:  push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov frontend_font_face(%rip),%rbx
    mov frontend_cell_width(%rip),%r12d
    mov frontend_cell_height(%rip),%r13d
    mov frontend_ascent(%rip),%r14d
    movq $0,frontend_font_face(%rip)
    call frontend_init
    test %rax,%rax
    js 5f
    mov %rbx,%rdi
    call font_close
    xor %r15d,%r15d
2:  cmp .Lr_fallback_count(%rip),%r15d
    jae 3f
    lea .Lr_fallbacks(%rip),%rax
    mov (%rax,%r15,8),%rdi
    call font_close
    inc %r15d
    jmp 2b
3:  movl $0,.Lr_fallback_count(%rip)
    movl $0,.Lr_cjk_tried(%rip)
    movq $0,.Lr_cjk_face(%rip)
    movl $0,.Lr_emoji_tried(%rip)
    movq $0,.Lr_emoji_face(%rip)
    lea .Lr_resolved(%rip),%rdi
    xor %eax,%eax
    mov $4096*2,%ecx
    rep stosq
    call frontend_config_changed
    xor %eax,%eax
    jmp 9f
5:  mov %rax,%r15
    mov frontend_font_face(%rip),%rdi
    test %rdi,%rdi
    jz 6f
    call font_close
6:  mov %rbx,frontend_font_face(%rip)
    mov %r12d,frontend_cell_width(%rip)
    mov %r13d,frontend_cell_height(%rip)
    mov %r14d,frontend_ascent(%rip)
    mov %r15,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
frontend_config_changed:
    incl frontend_generation(%rip)
    FRONTEND_ROWS_FONT_CHANGED
    lea term_dirty(%rip),%rdi
    mov $256,%ecx
    mov $1,%al
    rep stosb
    movq $0,.Lr_blink_deadline(%rip)
    movl $1,frontend_blink_visible(%rip)
    jmp frontend_wake
.globl frontend_wake
frontend_wake:
    mov frontend_wake_hook(%rip),%rax
    test %rax,%rax
    jz 1f
    jmp *%rax
1:  ret
frontend_tick:
    push %rbx
    call .Lr_cursor_tick
    mov %eax,%ebx
    mov frontend_ui_tick@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    call *%rax
    or %eax,%ebx
    mov frontend_ui_tick_ms@GOTPCREL(%rip),%rax
    mov (%rax),%eax
    test %eax,%eax
    jz 9f
    cmpl $0,frontend_tick_ms(%rip)
    je 1f
    cmp frontend_tick_ms(%rip),%eax
    jae 9f
1:  mov %eax,frontend_tick_ms(%rip)
9:  mov %ebx,%eax
    pop %rbx
    ret
.weak frontend_ui_tick,frontend_ui_tick_ms
.Lr_cursor_tick:
    push %rbx
    movl $0,frontend_tick_ms(%rip)
    mov frontend_cursor_blink_ms(%rip),%ebx
    test %ebx,%ebx
    jnz 100f
    cmpl $1,term_cursor_blink(%rip)
    jne 100f
    mov $500,%ebx
100:
    cmpl $0,term_cursor_blink(%rip)
    je 6f
    cmpl $0,term_cursor_visible(%rip)
    je 6f
    cmpl $0,term_view_offset(%rip)
    jne 6f
    test %ebx,%ebx
    jz 6f
    cmp $50,%ebx
    jae 1f
    mov $50,%ebx
1:  call monotonic_ms
    mov term_cursor_x(%rip),%edx
    cmp .Lr_blink_x(%rip),%edx
    jne 2f
    mov term_cursor_y(%rip),%edx
    cmp .Lr_blink_y(%rip),%edx
    jne 2f
    cmpq $0,.Lr_blink_deadline(%rip)
    je 2f
    cmp .Lr_blink_deadline(%rip),%rax
    jb 4f
    xorl $1,frontend_blink_visible(%rip)
    lea (%rax,%rbx),%rdx
    mov %rdx,.Lr_blink_deadline(%rip)
    mov %ebx,frontend_tick_ms(%rip)
    mov $1,%eax
    pop %rbx
    ret
2:  mov term_cursor_x(%rip),%edx
    mov %edx,.Lr_blink_x(%rip)
    mov term_cursor_y(%rip),%edx
    mov %edx,.Lr_blink_y(%rip)
    movl $1,frontend_blink_visible(%rip)
    lea (%rax,%rbx),%rdx
    mov %rdx,.Lr_blink_deadline(%rip)
4:  mov .Lr_blink_deadline(%rip),%rdx
    sub %rax,%rdx
    mov %edx,frontend_tick_ms(%rip)
    xor %eax,%eax
    pop %rbx
    ret
6:  mov frontend_blink_visible(%rip),%eax
    xor $1,%eax
    movl $1,frontend_blink_visible(%rip)
    movq $0,.Lr_blink_deadline(%rip)
    pop %rbx
    ret

# eax straightRGB,ecx alpha -> eax native premultipliedARGB.
frontend_premultiply:
    mov %eax,%r8d
    mov %ecx,%r9d
    shl $24,%r9d
    xor %esi,%esi
    mov %ecx,%r10d
    xor %ecx,%ecx
1:  mov %r8d,%eax
    and $255,%eax
    imul %r10d,%eax
    add $128,%eax
    mov %eax,%edx
    shr $8,%edx
    add %edx,%eax
    shr $8,%eax
    shl %cl,%eax
    or %eax,%r9d
    shr $8,%r8d
    add $8,%ecx
    cmp $24,%ecx
    jb 1b
    mov %r9d,%eax
    ret
.section .data
.globl frontend_font_ready,frontend_generation,frontend_selection_fg,frontend_selection_bg
.globl frontend_cursor_color,frontend_cursor_shape,frontend_cursor_blink_ms
.globl frontend_opacity,frontend_blur,frontend_tick_ms,frontend_blink_visible
frontend_font_ready: .long 0
frontend_generation: .long 0
frontend_selection_fg: .long ZTTY_THEME_SELECTION_FG
frontend_selection_bg: .long ZTTY_THEME_SELECTION_BG
frontend_cursor_color: .long ZTTY_THEME_ACCENT
frontend_cursor_shape: .long 3
frontend_cursor_blink_ms: .long 0
frontend_opacity: .long 255
frontend_blur: .long 0
frontend_tick_ms: .long 0
frontend_blink_visible: .long 1
.Lr_rect_alpha: .long 255
.section .bss
.balign 8
.Lr_blink_deadline: .skip 8
.Lr_blink_x: .skip 4
.Lr_blink_y: .skip 4
.Lr_emoji_tried: .skip 4
.balign 8
.Lr_emoji_face: .skip 8

.section .text
.globl frontend_emoji_resolve
frontend_emoji_resolve:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %edi,%ebx
    cmpl $0,.Lr_emoji_tried(%rip)
    jne 2f
    cmpl $62,.Lr_fallback_count(%rip)
    jae 8f
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jz .Lr_emoji_open
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jmp 8f
.Lr_emoji_open:
    movl $1,.Lr_emoji_tried(%rip)
    lea .Lr_emoji_paths(%rip),%r12
1:  mov (%r12),%rdi
    test %rdi,%rdi
    jz 8f
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    jns 11f
    add $8,%r12
    jmp 1b
11:
    mov %rax,.Lr_emoji_face(%rip)
    mov .Lr_fallback_count(%rip),%edx
    lea .Lr_fallbacks(%rip),%rdi
    mov %rax,(%rdi,%rdx,8)
    incl .Lr_fallback_count(%rip)
    FRONTEND_ROWS_FONT_CHANGED
2:  mov .Lr_emoji_face(%rip),%rdi
    test %rdi,%rdi
    jz 8f
    mov %ebx,%esi
    call font_glyph
    test %eax,%eax
    jz 8f
    mov %eax,%edx
    mov .Lr_emoji_face(%rip),%rax
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
8:  xor %eax,%eax
    xor %edx,%edx
    add $8,%rsp
    pop %r12
    pop %rbx
    ret
.section .rodata
.balign 8
.Lr_emoji_paths: .quad .Lr_emoji_debian,.Lr_emoji_arch,.Lr_emoji_fedora,.Lr_emoji_ttf,0
.Lr_emoji_debian: .asciz "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf"
.Lr_emoji_arch: .asciz "/usr/share/fonts/noto/NotoColorEmoji.ttf"
.Lr_emoji_fedora: .asciz "/usr/share/fonts/google-noto-emoji/NotoColorEmoji.ttf"
.Lr_emoji_ttf: .asciz "/usr/share/fonts/TTF/NotoColorEmoji.ttf"
