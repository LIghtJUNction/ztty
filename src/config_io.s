.include "config.inc"
.section .text
.global config_load,config_reload,config_poll,config_commit,config_cli_plugin
.global config_report_error
.global cfi_explicit,cfi_watch_setup
.weak frontend_font_config,frontend_font_reload,frontend_config_changed,term_apply_theme
.weak frontend_foreground,frontend_background,frontend_padding,frontend_opacity
.weak frontend_blur,frontend_cursor_color,frontend_cursor_blink_ms,frontend_cursor_shape
.weak frontend_selection_fg,frontend_selection_bg

config_cli_plugin:
    mov cfg_cli_plugin_count(%rip),%eax
    cmp $64,%eax
    jae 1f
    lea cfg_cli_plugins(%rip),%rdx
    mov %rdi,(%rdx,%rax,8)
    incl cfg_cli_plugin_count(%rip)
    xor %eax,%eax
    ret
1:  mov $-7,%eax
    ret

config_report_error:
    sub $8,%rsp
    call mcp_json_begin
    lea cfi_error(%rip),%rdi
    call mcp_json_z
    lea config_path(%rip),%rdi
    call mcp_json_quote_z
    mov $':',%edi
    call mcp_json_byte
    mov config_error_line(%rip),%rdi
    call mcp_json_u64
    lea cfi_errno(%rip),%rdi
    call mcp_json_z
    movslq config_error_code(%rip),%rdi
    neg %rdi
    call mcp_json_u64
    mov $10,%edi
    call mcp_json_byte
    lea mcp_json_output(%rip),%rsi
    mov mcp_json_output_length(%rip),%rdx
    mov $2,%edi
    call write_all
    add $8,%rsp
    ret
config_load: # path or NULL for XDG/HOME default; successful result is atomic
    push %rbx
    movl $0,cfi_explicit(%rip)
    movb $0,config_path(%rip)
    test %rdi,%rdi
    jz 1f
    movl $1,cfi_explicit(%rip)
    mov %rdi,%rbx
    call str_len
    cmp $4095,%rax
    ja .Lcfi_invalid
    test %rax,%rax
    jz .Lcfi_invalid
    mov %rbx,%rsi
    lea 1(%rax),%rcx
    lea config_path(%rip),%rdi
    rep movsb
    jmp 3f
1:  lea cfi_xdg(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 2f
    cmpb $'/',(%rax)
    jne 2f
    mov %rax,%rbx
    lea cfi_xdg_suffix(%rip),%rax
    mov %rax,cfi_suffix(%rip)
    jmp 21f
2:  lea cfi_home(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 3f
    cmpb $'/',(%rax)
    jne 3f
    mov %rax,%rbx
    lea cfi_home_suffix(%rip),%rax
    mov %rax,cfi_suffix(%rip)
21: mov %rbx,%rdi
    call str_len
    cmp $4068,%rax
    ja .Lcfi_invalid
    mov %rbx,%rsi
    mov %rax,%rcx
    lea config_path(%rip),%rdi
    rep movsb
    mov cfi_suffix(%rip),%rsi
22: lodsb
    stosb
    test %al,%al
    jnz 22b
3:  call cfi_load
    test %eax,%eax
    js .Lcfi_load_return
    call cfi_watch_setup
    xor %eax,%eax
    jmp .Lcfi_load_return
.Lcfi_invalid:
    mov $-22,%eax
    mov %eax,config_error_code(%rip)
.Lcfi_load_return:
    pop %rbx
    ret

config_reload:
    jmp cfi_load

cfi_load:
    push %rbx
    push %r12
    sub $8,%rsp
    movq $0,config_error_line(%rip)
    movl $0,config_error_code(%rip)
    cmpb $0,config_path(%rip)
    je 2f
    call cfi_read
    test %rax,%rax
    jns 1f
    cmp $-2,%rax
    jne .Lcfi_failure
    cmpl $0,cfi_explicit(%rip)
    jne .Lcfi_failure
    jmp 2f
1:  lea cfg_file(%rip),%rdi
    mov %rax,%rsi
    call config_parse
    test %eax,%eax
    js .Lcfi_failure
    jmp 3f
2:  call cfg_defaults
3:  mov config_cli_font(%rip),%rsi
    test %rsi,%rsi
    jz 4f
    lea cfi_font(%rip),%rdi
    call cfg_set
    test %eax,%eax
    js .Lcfi_failure
4:  xor %ebx,%ebx
5:  cmp cfg_cli_plugin_count(%rip),%ebx
    jae 7f
    lea cfg_cli_plugins(%rip),%rax
    mov (%rax,%rbx,8),%r12
    mov %r12,%rdi
    call str_len
    cmp $4140,%rax
    ja .Lcfi_bad
    lea 1(%rax),%rcx
    mov %r12,%rsi
    lea cfi_plugin_buffer(%rip),%rdi
    rep movsb
    lea cfi_plugin_buffer(%rip),%rdi
    call cfg_plugin
    test %eax,%eax
    js .Lcfi_failure
    inc %ebx
    jmp 5b
7:  call config_commit
    jmp .Lcfi_load_done
.Lcfi_bad:
    mov $-22,%eax
.Lcfi_failure:
    mov %eax,config_error_code(%rip)
.Lcfi_load_done:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

cfi_read:
    push %rbx
    push %r12
    sub $152,%rsp
    mov $257,%eax
    mov $-100,%edi
    lea config_path(%rip),%rsi
    mov $0x80800,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    js .Lcfi_read_return
    mov %eax,%ebx
    mov %eax,%edi
    mov $5,%eax
    mov %rsp,%rsi
    syscall
    test %rax,%rax
    js .Lcfi_read_close
    mov 24(%rsp),%eax
    and $0xf000,%eax
    cmp $0x8000,%eax
    jne .Lcfi_read_invalid
    cmpq $CFG_FILE_LIMIT,48(%rsp)
    ja .Lcfi_read_large
    xor %r12d,%r12d
1:  lea cfg_file(%rip),%rsi
    add %r12,%rsi
    mov $CFG_FILE_LIMIT+1,%edx
    sub %r12,%rdx
    mov %ebx,%edi
    xor %eax,%eax
    syscall
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    js .Lcfi_read_close
    jz 2f
    add %rax,%r12
    cmp $CFG_FILE_LIMIT,%r12
    ja .Lcfi_read_large
    jmp 1b
2:  lea cfg_file(%rip),%rax
    movb $0,(%rax,%r12)
    mov %r12,%rax
    jmp .Lcfi_read_close
.Lcfi_read_invalid:
    mov $-22,%rax
    jmp .Lcfi_read_close
.Lcfi_read_large:
    mov $-27,%rax
.Lcfi_read_close:
    mov %rax,%r12
    mov %ebx,%edi
    mov $3,%eax
    syscall
    mov %r12,%rax
.Lcfi_read_return:
    add $152,%rsp
    pop %r12
    pop %rbx
    ret

# Font preparation is the only fallible side effect. Restore the previous font
# on failure before publishing any color, binding or registration change.
config_commit:
    push %rbx
    # Include the old live extent so removing plugins clears every old slot.
    mov cfg_stage+CFG_PLUGIN_COUNT(%rip),%ebx
    mov config_state+CFG_PLUGIN_COUNT(%rip),%eax
    cmp %eax,%ebx
    cmovb %eax,%ebx
    mov cfg_stage_full(%rip),%eax
    or cfg_state_full(%rip),%eax
    jnz .Lcfi_commit_full
    cmp $8,%ebx
    jbe .Lcfi_commit_extent
.Lcfi_commit_full:
    mov $8,%ebx
.Lcfi_commit_extent:
    imul $CFG_PLUGIN_SIZE,%ebx,%ebx
    add $CFG_PLUGINS,%ebx
    # Keep the whole prefix when either side owns bindings. With both arrays
    # empty, the untouched tails are canonical zero on both sides.
    cmp $CFG_PLUGINS,%ebx
    jne 1f
    mov cfg_stage+CFG_BINDING_COUNT(%rip),%eax
    or config_state+CFG_BINDING_COUNT(%rip),%eax
    jnz 1f
    mov $CFG_BINDINGS,%ebx
1:
    lea cfg_stage(%rip),%rsi
    lea config_state(%rip),%rdi
    mov %ebx,%ecx
    repe cmpsb
    je .Lcfi_commit_ok
    mov frontend_font_config@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lcfi_commit_values
    lea cfg_stage+CFG_FONT(%rip),%rdi
    call *%rax
    test %eax,%eax
    js .Lcfi_commit_return
    mov frontend_font_reload@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lcfi_commit_values
    call *%rax
    test %eax,%eax
    jns .Lcfi_commit_values
    mov %eax,%ebx
    cmpq $0,config_generation(%rip)
    je 1f
    lea config_state+CFG_FONT(%rip),%rdi
    call frontend_font_config
    call frontend_font_reload
1:  mov %ebx,%eax
    jmp .Lcfi_commit_return
.Lcfi_commit_values:
    lea cfg_stage(%rip),%rsi
    lea config_state(%rip),%rdi
    mov %ebx,%ecx
    rep movsb
    mov cfg_stage_full(%rip),%eax
    mov %eax,cfg_state_full(%rip)
    incq config_generation(%rip)
.macro cfi_store symbol,offset
    mov \symbol@GOTPCREL(%rip),%rdx
    test %rdx,%rdx
    jz 8f
    mov config_state+\offset(%rip),%eax
    mov %eax,(%rdx)
8:
.endm
    cfi_store frontend_foreground,CFG_FG
    cfi_store frontend_background,CFG_BG
    cfi_store frontend_padding,CFG_PADDING
    cfi_store frontend_blur,CFG_BLUR
    cfi_store frontend_cursor_color,CFG_CURSOR_COLOR
    cfi_store frontend_cursor_shape,CFG_CURSOR_SHAPE
    cfi_store frontend_selection_fg,CFG_SELECTION_FG
    cfi_store frontend_selection_bg,CFG_SELECTION_BG
    mov frontend_opacity@GOTPCREL(%rip),%rsi
    test %rsi,%rsi
    jz 2f
    mov config_state+CFG_OPACITY(%rip),%eax
    imul $255,%eax,%eax
    add $50,%eax
    xor %edx,%edx
    mov $100,%ecx
    div %ecx
    mov %eax,(%rsi)
2:  mov frontend_cursor_blink_ms@GOTPCREL(%rip),%rdx
    test %rdx,%rdx
    jz 3f
    xor %eax,%eax
    cmpl $0,config_state+CFG_CURSOR_BLINK(%rip)
    je 21f
    mov config_state+CFG_CURSOR_MS(%rip),%eax
21: mov %eax,(%rdx)
3:  mov term_apply_theme@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 4f
    mov config_state+CFG_FG(%rip),%edi
    mov config_state+CFG_BG(%rip),%esi
    lea config_state+CFG_PALETTE(%rip),%rdx
    call *%rax
4:  mov frontend_config_changed@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lcfi_commit_ok
    call *%rax
.Lcfi_commit_ok:
    xor %eax,%eax
.Lcfi_commit_return:
    mov %eax,config_error_code(%rip)
    pop %rbx
    ret

cfi_watch_setup:
    push %rbx
    mov config_watch_fd(%rip),%edi
    test %edi,%edi
    js 1f
    mov $3,%eax
    syscall
1:  movl $-1,config_watch_fd(%rip)
    cmpb $0,config_path(%rip)
    je .Lcfi_watch_fail
    lea config_path(%rip),%rsi
    lea cfi_directory(%rip),%rdi
    xor %ebx,%ebx
2:  lodsb
    stosb
    test %al,%al
    jz 3f
    cmp $'/',%al
    jne 2b
    lea -1(%rdi),%rbx
    jmp 2b
3:  test %rbx,%rbx
    jnz 4f
    movw $'.',cfi_directory(%rip)
    jmp 5f
4:  lea cfi_directory(%rip),%rax
    cmp %rbx,%rax
    jne 41f
    inc %rbx
41: movb $0,(%rbx)
5:  mov $294,%eax
    mov $0x80800,%edi
    syscall
    test %eax,%eax
    js .Lcfi_watch_fail
    mov %eax,%ebx
    mov %eax,%edi
    mov $254,%eax
    lea cfi_directory(%rip),%rsi
    mov $0xf88,%edx
    syscall
    test %eax,%eax
    js 6f
    mov %ebx,config_watch_fd(%rip)
    xor %eax,%eax
    pop %rbx
    ret
6:  mov %ebx,%edi
    mov $3,%eax
    syscall
.Lcfi_watch_fail:
    mov $-1,%eax
    pop %rbx
    ret

# Drain nonblocking inotify. Parent-directory watching also observes atomic
# replacement. A one-second retry discovers a configuration directory made later.
config_poll:
    push %rbx
    push %r12
    sub $8,%rsp
    mov config_generation(%rip),%r12
    mov config_watch_fd(%rip),%edi
    test %edi,%edi
    jns 2f
    call monotonic_ms
    cmp cfi_retry(%rip),%rax
    jb .Lcfi_poll_idle
    add $1000,%rax
    mov %rax,cfi_retry(%rip)
    call cfi_watch_setup
    test %eax,%eax
    js .Lcfi_poll_idle
    jmp .Lcfi_poll_load
2:  xor %ebx,%ebx
3:  mov config_watch_fd(%rip),%edi
    lea cfi_events(%rip),%rsi
    mov $16384,%edx
    xor %eax,%eax
    syscall
    cmp $-4,%eax
    je 3b
    test %rax,%rax
    jle 5f
    mov $1,%ebx
    lea cfi_events(%rip),%rdx
    lea (%rdx,%rax),%rcx
4:  lea 16(%rdx),%rax
    cmp %rcx,%rax
    ja 3b
    testl $0x8c00,4(%rdx)
    jnz .Lcfi_poll_rewatch
    mov 12(%rdx),%eax
    lea 16(%rdx,%rax),%rdx
    cmp %rcx,%rdx
    jb 4b
    jmp 3b
5:  test %ebx,%ebx
    jz .Lcfi_poll_idle
    jmp .Lcfi_poll_load
.Lcfi_poll_rewatch:
    call cfi_watch_setup
.Lcfi_poll_load:
    call cfi_load
    test %eax,%eax
    js .Lcfi_poll_done
    xor %eax,%eax
    cmp config_generation(%rip),%r12
    setne %al
    jmp .Lcfi_poll_done
.Lcfi_poll_idle:
    xor %eax,%eax
.Lcfi_poll_done:
    add $8,%rsp
    pop %r12
    pop %rbx
    ret

.section .rodata
cfi_xdg: .asciz "XDG_CONFIG_HOME"
cfi_home: .asciz "HOME"
cfi_xdg_suffix: .asciz "/ztty/ztty.conf"
cfi_home_suffix: .asciz "/.config/ztty/ztty.conf"
cfi_font: .asciz "font"
cfi_error: .asciz "ztty: could not apply configuration "
cfi_errno: .asciz "; error "
.section .bss
.balign 16
    .skip 20 # Complete state span lives in .bss.hot_extra.
# Watch setup runs after parse/commit; inline settings own their data.
# inotify_add_watch consumes the directory synchronously.
.set cfi_directory,cfg_file
    .skip 4096 # Preserve later plugin/event buffer offsets.
cfi_plugin_buffer: .skip 4144
cfi_events: .skip 16384
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_config_watch_begin:
cfi_explicit: .skip 4
cfi_suffix: .skip 8
cfi_retry: .skip 8
.Lhot_extra_config_watch_end:
.if .Lhot_extra_config_watch_end-.Lhot_extra_config_watch_begin != 20
.error "hot config_watch span changed"
.endif
