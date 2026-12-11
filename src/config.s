# Bounded appearance parsing, atomic application and directory-watch reload.
.include "config.inc"
.include "actions.inc"
.section .text
.global config_load,config_reload,config_poll,config_parse,config_commit
.global config_state,config_generation,config_error_line,config_error_code
.global config_cli_font,config_cli_plugin,config_key_action,config_action_name
.global config_plugin_count,config_plugin_get,config_path,config_watch_fd
.global cfg_stage,cfg_trim,cfg_canonical
.global cfg_stage_full,cfg_state_full
.hidden cfg_stage_full,cfg_state_full
.global cfg_set,cfg_defaults,cfg_file,cfg_cli_plugins,cfg_cli_plugin_count
.weak term_apply_theme
.weak frontend_foreground,frontend_background,frontend_padding,frontend_opacity
.weak frontend_blur,frontend_cursor_color,frontend_cursor_blink_ms
.weak frontend_selection_fg,frontend_selection_bg,frontend_config_changed

# Trim ASCII configuration whitespace in place. UTF8 is validated before parsing.
cfg_trim:
1:  movzbl (%rdi),%eax
    cmp $32,%eax
    je 2f
    cmp $9,%eax
    jb 3f
    cmp $13,%eax
    ja 3f
2:  inc %rdi
    jmp 1b
3:  mov %rdi,%rdx
4:  cmpb $0,(%rdx)
    je 5f
    inc %rdx
    jmp 4b
5:  cmp %rdi,%rdx
    jbe 8f
    movzbl -1(%rdx),%eax
    cmp $32,%eax
    je 7f
    cmp $9,%eax
    jb 8f
    cmp $13,%eax
    ja 8f
7:  dec %rdx
    movb $0,(%rdx)
    jmp 5b
8:  ret

cfg_defaults:
    # Only registered plugin slots can have been written by the parser.
    # A full handoff may contain opaque unused bytes, so clear all of it.
    mov cfg_stage+CFG_PLUGIN_COUNT(%rip),%ecx
    mov $8,%eax
    cmpl $0,cfg_stage_full(%rip)
    cmovne %eax,%ecx
    cmp %eax,%ecx
    cmova %eax,%ecx
    imul $CFG_PLUGIN_SIZE,%ecx,%ecx
    add $CFG_PLUGINS,%ecx
    # Empty parsed arrays are already canonical zero. Full handoff records
    # still clear their entire opaque extent above.
    cmp $CFG_PLUGINS,%ecx
    jne 1f
    cmpl $0,cfg_stage+CFG_BINDING_COUNT(%rip)
    jne 1f
    mov $CFG_BINDINGS,%ecx
1:
    lea cfg_stage(%rip),%rdi
    xor %eax,%eax
    rep stosb
    movl $0,cfg_stage_full(%rip)
    lea cfg_default_font(%rip),%rsi
    lea cfg_stage+CFG_FONT(%rip),%rdi
    mov $18,%ecx
    rep movsb
    movl $ZTTY_THEME_FG,cfg_stage+CFG_FG(%rip)
    movl $ZTTY_THEME_BG,cfg_stage+CFG_BG(%rip)
    movl $16,cfg_stage+CFG_PADDING(%rip)
    movl $100,cfg_stage+CFG_OPACITY(%rip)
    movl $0,cfg_stage+CFG_BLUR(%rip)
    movl $ZTTY_THEME_ACCENT,cfg_stage+CFG_CURSOR_COLOR(%rip)
    movl $3,cfg_stage+CFG_CURSOR_SHAPE(%rip)
    movl $0,cfg_stage+CFG_CURSOR_BLINK(%rip)
    movl $500,cfg_stage+CFG_CURSOR_MS(%rip)
    movl $ZTTY_THEME_SELECTION_FG,cfg_stage+CFG_SELECTION_FG(%rip)
    movl $ZTTY_THEME_SELECTION_BG,cfg_stage+CFG_SELECTION_BG(%rip)
    lea cfg_default_palette(%rip),%rsi
    lea cfg_stage+CFG_PALETTE(%rip),%rdi
    mov $16,%ecx
    rep movsl
    ret

# Parse bytes into a private snapshot. Input is never modified. No IO or effects.
config_parse:
    push %rbx
    push %r12
    push %r13
    movq $0,config_error_line(%rip)
    movl $0,config_error_code(%rip)
    cmp $CFG_FILE_LIMIT,%rsi
    ja .Lcfg_parse_bad
    mov %rdi,%rbx
    mov %rsi,%r12
    call clipboard_validate_utf8
    test %eax,%eax
    js .Lcfg_parse_bad
    mov %rbx,%rsi
    mov %r12,%rcx
    lea cfg_file(%rip),%rdi
    rep movsb
    movb $0,(%rdi)
    call cfg_defaults
    lea cfg_file(%rip),%rbx
    mov $1,%r13d
.Lcfg_line:
    mov %r13,config_error_line(%rip)
    mov %rbx,%r12
1:  cmpb $0,(%r12)
    je 2f
    cmpb $10,(%r12)
    je 2f
    inc %r12
    jmp 1b
2:  movzbl (%r12),%eax
    mov %eax,cfg_line_more(%rip)
    movb $0,(%r12)
    inc %r12
    mov %rbx,%rdi
    call cfg_trim
    mov %rdi,%rbx
    cmpb $0,(%rdi)
    je .Lcfg_next_line
    cmpb $'#',(%rdi)
    je .Lcfg_next_line
3:  movzbl (%rdi),%eax
    test %eax,%eax
    jz .Lcfg_parse_bad
    cmp $'=',%eax
    je 4f
    inc %rdi
    jmp 3b
4:  movb $0,(%rdi)
    inc %rdi
    call cfg_trim
    mov %rdi,cfg_value(%rip)
    mov %rbx,%rdi
    call cfg_trim
    mov cfg_value(%rip),%rsi
    call cfg_set
    test %eax,%eax
    js .Lcfg_parse_error
.Lcfg_next_line:
    cmpl $0,cfg_line_more(%rip)
    je .Lcfg_parse_ok
    mov %r12,%rbx
    inc %r13
    jmp .Lcfg_line
.Lcfg_parse_ok:
    xor %eax,%eax
    mov %rax,config_error_line(%rip)
    jmp .Lcfg_parse_return
.Lcfg_parse_bad:
    mov $-22,%eax
.Lcfg_parse_error:
    mov %eax,config_error_code(%rip)
.Lcfg_parse_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

# rdi=staging slot, rsi=value, rcx=checked length excluding NUL.
# cfg_defaults zeroes each slot. A shorter override must erase the old
# suffix, since config_commit compares the entire slot, including padding.
.global cfg_stage_string
.hidden cfg_stage_string
cfg_stage_string:
    rep movsb
    xor %eax,%eax
1:  cmpb $0,(%rdi)
    je 2f
    stosb
    jmp 1b
2:  ret

# rdi=key,rsi=value. Names are exact; unknown options fail visibly.
cfg_set:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    lea cfg_key_table(%rip),%rbx
1:  cmpl $0,(%rbx)
    je .Lcfg_set_bad
    movslq (%rbx),%rsi
    lea cfg_key_table(%rip),%rax
    add %rax,%rsi
    mov %r12,%rdi
    call str_eq
    test %eax,%eax
    jnz 2f
    add $20,%rbx
    jmp 1b
2:  mov %r13,%rdi
    mov 4(%rbx),%eax
    cmp $1,%eax
    je .Lcfg_font
    cmp $2,%eax
    je .Lcfg_renderer
    cmp $3,%eax
    je .Lcfg_color
    cmp $4,%eax
    je .Lcfg_number
    cmp $5,%eax
    je .Lcfg_boolean
    cmp $6,%eax
    je .Lcfg_shape
    cmp $7,%eax
    je .Lcfg_palette
    cmp $8,%eax
    je .Lcfg_key
    cmp $9,%eax
    je .Lcfg_mouse
    call cfg_plugin
    jmp .Lcfg_set_return
.Lcfg_key:
    xor %esi,%esi
    call cfg_binding
    jmp .Lcfg_set_return
.Lcfg_mouse:
    mov $1,%esi
    call cfg_binding
    jmp .Lcfg_set_return
.Lcfg_font:
    call str_len
    test %rax,%rax
    jz .Lcfg_set_bad
    cmp $1024,%rax
    ja .Lcfg_set_bad
    mov %rax,%rcx
    mov %r13,%rsi
    lea cfg_stage+CFG_FONT(%rip),%rdi
    call cfg_stage_string
    jmp .Lcfg_set_return
.Lcfg_renderer:
    lea cfg_auto(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lcfg_renderer_auto
    mov %r13,%rdi
    lea cfg_software(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lcfg_set_bad
    mov $2,%eax
    jmp .Lcfg_store
.Lcfg_renderer_auto:
    xor %eax,%eax
    jmp .Lcfg_store
.Lcfg_color:
    call cfg_rgb
    test %eax,%eax
    js .Lcfg_set_return
    jmp .Lcfg_store
.Lcfg_number:
    call parse_uint
    cmpb $0,(%rdx)
    jne .Lcfg_set_bad
    cmp 12(%rbx),%eax
    jb .Lcfg_set_bad
    cmp 16(%rbx),%eax
    ja .Lcfg_set_bad
    jmp .Lcfg_store
.Lcfg_boolean:
    lea cfg_true(%rip),%rsi
    call str_eq
    test %eax,%eax
    jnz .Lcfg_store
    mov %r13,%rdi
    lea cfg_false(%rip),%rsi
    call str_eq
    test %eax,%eax
    jz .Lcfg_set_bad
    xor %eax,%eax
    jmp .Lcfg_store
.Lcfg_shape:
    lea cfg_block(%rip),%rsi
    call str_eq
    mov $1,%edx
    test %eax,%eax
    jnz 3f
    mov %r13,%rdi
    lea cfg_underline(%rip),%rsi
    call str_eq
    mov $2,%edx
    test %eax,%eax
    jnz 3f
    mov %r13,%rdi
    lea cfg_bar(%rip),%rsi
    call str_eq
    mov $3,%edx
    test %eax,%eax
    jz .Lcfg_set_bad
3:  mov %edx,%eax
    jmp .Lcfg_store
.Lcfg_palette:
    call parse_uint
    cmp $15,%rax
    ja .Lcfg_set_bad
    mov %eax,%r12d
    mov %rdx,%rdi
    call cfg_trim
    cmpb $'=',(%rdi)
    jne .Lcfg_set_bad
    inc %rdi
    call cfg_trim
    call cfg_rgb
    test %eax,%eax
    js .Lcfg_set_return
    lea cfg_stage+CFG_PALETTE(%rip),%rdx
    mov %eax,(%rdx,%r12,4)
    jmp .Lcfg_set_ok
.Lcfg_store:
    mov 8(%rbx),%edx
    lea cfg_stage(%rip),%rcx
    mov %eax,(%rcx,%rdx)
.Lcfg_set_ok:
    xor %eax,%eax
    jmp .Lcfg_set_return
.Lcfg_set_bad:
    mov $-22,%eax
.Lcfg_set_return:
    pop %r13
    pop %r12
    pop %rbx
    ret

cfg_rgb:
    cmpb $'#',(%rdi)
    jne 5f
    inc %rdi
    xor %eax,%eax
    xor %ecx,%ecx
1:  movzbl (%rdi,%rcx),%edx
    sub $'0',%edx
    cmp $9,%edx
    jbe 3f
    add $'0',%edx
    or $32,%edx
    sub $'a',%edx
    cmp $5,%edx
    ja 5f
    add $10,%edx
3:  shl $4,%eax
    or %edx,%eax
    inc %ecx
    cmp $6,%ecx
    jb 1b
    cmpb $0,6(%rdi)
    jne 5f
    ret
5:  mov $-22,%eax
    ret

# Stable action identifiers are shared with window and workspace event dispatch.
config_action_name:
    lea -1(%rdi),%eax
    cmp $ACTION_COUNT,%eax
    jae 1f
    lea config_action_table(%rip),%rdx
    movslq (%rdx,%rax,4),%rax
    add %rdx,%rax
    ret
1:  xor %eax,%eax
    ret

cfg_canonical:
    lea -'A'(%rdi),%eax
    cmp $25,%eax
    ja 1f
    add $32,%edi
1:  cmp $'+',%edi
    jne 2f
    mov $'=',%edi
2:  cmp $'_',%edi
    jne 3f
    mov $'-',%edi
3:  cmp $0xfe20,%edi
    jne 4f
    mov $0xff09,%edi
4:  ret

config_key_action:
    push %rbx
    push %r12
    sub $8,%rsp
    mov %esi,%r12d
    and $77,%r12d
    call cfg_canonical
    mov %rdi,%rbx
    lea config_state+CFG_BINDINGS(%rip),%rdx
    mov config_state+CFG_BINDING_COUNT(%rip),%ecx
1:  test %ecx,%ecx
    jz 3f
    dec %ecx
    mov %ecx,%eax
    shl $4,%eax
    cmp (%rdx,%rax),%rbx
    jne 1b
    cmp 8(%rdx,%rax),%r12d
    jne 1b
    mov 12(%rdx,%rax),%eax
    jmp 6f
3:  lea config_default_bindings(%rip),%rdx
    mov config_default_binding_count(%rip),%ecx
4:  test %ecx,%ecx
    jz 5f
    cmp (%rdx),%rbx
    jne 41f
    cmp 8(%rdx),%r12d
    jne 41f
    mov 12(%rdx),%eax
    jmp 6f
41: add $16,%rdx
    dec %ecx
    jmp 4b
5:  xor %eax,%eax
6:  add $8,%rsp
    pop %r12
    pop %rbx
    ret

config_plugin_count:
    mov config_state+CFG_PLUGIN_COUNT(%rip),%eax
    ret
config_plugin_get:
    cmp config_state+CFG_PLUGIN_COUNT(%rip),%edi
    jae 1f
    imul $CFG_PLUGIN_SIZE,%rdi,%rax
    lea config_state+CFG_PLUGINS(%rip),%rdx
    add %rdx,%rax
    ret
1:  xor %eax,%eax
    ret

.section .rodata
.macro cfg_entry label,type,offset,min=0,max=0
    .long \label-cfg_key_table,\type,\offset,\min,\max
.endm
cfg_key_table:
    cfg_entry cfg_font,1,CFG_FONT
    cfg_entry cfg_renderer,2,CFG_RENDERER
    cfg_entry cfg_foreground,3,CFG_FG
    cfg_entry cfg_background,3,CFG_BG
    cfg_entry cfg_padding,4,CFG_PADDING,0,128
    cfg_entry cfg_opacity,4,CFG_OPACITY,0,100
    cfg_entry cfg_blur,5,CFG_BLUR
    cfg_entry cfg_cursor_color,3,CFG_CURSOR_COLOR
    cfg_entry cfg_cursor_shape,6,CFG_CURSOR_SHAPE
    cfg_entry cfg_cursor_blink,5,CFG_CURSOR_BLINK
    cfg_entry cfg_cursor_ms,4,CFG_CURSOR_MS,100,5000
    cfg_entry cfg_selection_fg,3,CFG_SELECTION_FG
    cfg_entry cfg_selection_bg,3,CFG_SELECTION_BG
    cfg_entry cfg_palette,7,CFG_PALETTE
    cfg_entry cfg_keybind,8,0
    cfg_entry cfg_mousebind,9,0
    cfg_entry cfg_text_plugin,10,0
    .long 0,0,0,0,0
cfg_font: .asciz "font"
cfg_renderer: .asciz "renderer"
cfg_foreground: .asciz "foreground"
cfg_background: .asciz "background"
cfg_padding: .asciz "window-padding"
cfg_opacity: .asciz "background-opacity"
cfg_blur: .asciz "background-blur"
cfg_cursor_color: .asciz "cursor-color"
cfg_cursor_shape: .asciz "cursor-shape"
cfg_cursor_blink: .asciz "cursor-blink"
cfg_cursor_ms: .asciz "cursor-blink-interval"
cfg_selection_fg: .asciz "selection-foreground"
cfg_selection_bg: .asciz "selection-background"
cfg_palette: .asciz "palette"
cfg_keybind: .asciz "keybind"
cfg_mousebind: .asciz "mousebind"
cfg_text_plugin: .asciz "text-plugin"
cfg_auto: .asciz "auto"
cfg_software: .asciz "software"
cfg_true: .asciz "true"
cfg_false: .asciz "false"
cfg_block: .asciz "block"
cfg_underline: .asciz "underline"
cfg_bar: .asciz "bar"
cfg_default_font: .asciz "monospace:size=11"
cfg_default_palette:
    ZTTY_DEFAULT_PALETTE
.section .data
config_watch_fd: .long -1
.section .bss
.balign 16
config_state: .skip CFG_SIZE
cfg_stage: .skip CFG_SIZE
cfg_stage_full: .skip 4
cfg_state_full: .skip 4
config_generation: .skip 8
config_error_line: .skip 8
config_error_code: .skip 4
cfg_line_more: .skip 4
cfg_value: .skip 8
config_cli_font: .skip 8
cfg_cli_plugins: .skip 512
cfg_cli_plugin_count: .skip 4
config_path: .skip 4096
cfg_file: .skip CFG_FILE_LIMIT+1
.section .note.GNU-stack,"",@progbits
