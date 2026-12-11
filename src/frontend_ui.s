.include "theme.inc"
# Bounded view-local command palette, history search and native actions.
# Only explicit view actions invoke clipboard/plugin/opener operations. The
# terminal model never treats UI labels or OSC8 strings as shell commands.
.include "actions.inc"
.include "raster.inc"
.equ U_ITEM,224
.equ U_ITEMS,256
.equ U_QUERY,1024
.section .text
.weak config_plugin_count,config_plugin_get,config_action_name,config_key_action
.weak plugin_job_start,plugin_job_step,plugin_job_cancel
.weak plugin_result,plugin_result_length,plugin_error
.weak frontend_scene_key,frontend_scene_pointer,frontend_scene_paint
.globl frontend_local_action,frontend_ui_key,frontend_ui_text
.globl frontend_ui_pointer,frontend_ui_tick,frontend_ui_paint,frontend_ui_close
.globl frontend_decode,frontend_ui_status,frontend_visible_text
.globl frontend_ui_invalidate
.set frontend_ui_invalidate,.Lu_dirty

# Strict UTF-8 decoder. rdi cursor, rsi end -> eax scalar or -EINVAL, advances
# rdi only over the attempted sequence. Every caller supplies a bounded span.
frontend_decode:
    cmp %rsi,%rdi
    jae 8f
    movzbl (%rdi),%eax
    inc %rdi
    cmp $128,%eax
    jb 9f
    cmp $0xc2,%eax
    jb 8f
    cmp $0xf4,%eax
    ja 8f
    mov $1,%ecx
    mov $128,%r8d
    mov %eax,%edx
    and $31,%eax
    cmp $0xe0,%edx
    jb 1f
    and $15,%eax
    inc %ecx
    mov $2048,%r8d
    cmp $0xf0,%edx
    jb 1f
    and $7,%eax
    inc %ecx
    mov $65536,%r8d
1:  lea (%rdi,%rcx),%rdx
    cmp %rsi,%rdx
    ja 8f
2:  movzbl (%rdi),%edx
    inc %rdi
    sub $128,%edx
    cmp $63,%edx
    ja 8f
    shl $6,%eax
    or %edx,%eax
    loop 2b
    cmp %r8d,%eax
    jb 8f
    cmp $0x10ffff,%eax
    ja 8f
    lea -0xd800(%rax),%edx
    cmp $0x7ff,%edx
    jbe 8f
9:  ret
8:  mov $-22,%eax
    ret

.Lu_dirty:
    incl frontend_overlay_generation(%rip)
    movl $1,.Lu_dirty_flag(%rip)
    lea term_dirty(%rip),%rdi
    mov $256,%ecx
    mov $1,%al
    rep stosb
    jmp frontend_wake

frontend_ui_status: # bounded NUL message; copied, never kept as external ptr
    push %rbx
    mov %rdi,%rsi
    lea .Lu_status(%rip),%rdi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    test %eax,%eax
    jz 2f
    cmp $255,%ecx
    jae 2f
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 1b
2:  movb $0,(%rdi,%rcx)
    mov %ecx,.Lu_status_len(%rip)
    call monotonic_ms
    add $3500,%rax
    mov %rax,.Lu_status_until(%rip)
    call .Lu_dirty
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lu_reset_query:
    movl $0,.Lu_query_len(%rip)
    movb $0,.Lu_query(%rip)
    movl $0,.Lu_selected(%rip)
    movl $0,.Lu_first(%rip)
    jmp frontend_input_reset

.popsection # remaining optional function placement
frontend_ui_close:
    push %rbx
    movl $0,frontend_ui_mode(%rip)
    movl $0,frontend_preedit_len(%rip)
    movl $0,.Lu_mouse_down(%rip)
    movl $-1,.Lum_press(%rip)
    call frontend_input_reset
    call .Lu_dirty
    pop %rbx
    ret

frontend_local_action:
    push %rbx
    mov %edi,%ebx
    cmp $ACTION_SEARCH,%ebx
    je .Lu_open_search
    cmp $ACTION_PALETTE,%ebx
    je .Lu_open_palette
    cmp $ACTION_SESSIONS,%ebx
    je .Lu_open_sessions
    cmp $ACTION_FONT_INCREASE,%ebx
    je .Lu_zoom_in
    cmp $ACTION_FONT_DECREASE,%ebx
    je .Lu_zoom_out
    cmp $ACTION_FONT_RESET,%ebx
    je .Lu_zoom_reset
    cmp $ACTION_PREVIOUS_COMMAND,%ebx
    je .Lu_shell_action
    cmp $ACTION_NEXT_COMMAND,%ebx
    je .Lu_shell_action
    cmp $ACTION_COPY_COMMAND_OUTPUT,%ebx
    je .Lu_shell_action
    xor %eax,%eax
    pop %rbx
    ret
.Lu_open_search:
    movl $1,frontend_ui_mode(%rip)
    call .Lu_reset_query
    movq $-1,.Lu_search_target(%rip)
    call .Lu_search # Reset the normalized query and counts before first paint.
    jmp .Lu_action_done
.Lu_open_palette:
    movl $2,frontend_ui_mode(%rip)
    call .Lu_reset_query
    call .Lu_items_build
    jmp .Lu_action_done
.Lu_open_sessions:
    mov frontend_session_list_hook(%rip),%rax
    test %rax,%rax
    jz .Lu_no_sessions
    lea .Lu_sessions(%rip),%rdi
    mov $64,%esi
    call *%rax
    test %rax,%rax
    js .Lu_no_sessions
    cmp $64,%rax
    ja .Lu_no_sessions
    mov %eax,.Lu_session_count(%rip)
    movl $3,frontend_ui_mode(%rip)
    call .Lu_reset_query
    call .Lu_items_build
    jmp .Lu_action_done
.Lu_no_sessions:
    lea .Lu_sessions_unavailable(%rip),%rdi
    call frontend_ui_status
    jmp .Lu_action_done
.Lu_zoom_in:
    mov frontend_font_pixels(%rip),%eax
    inc %eax
    cmp $256,%eax
    ja .Lu_action_done
    jmp .Lu_zoom
.Lu_zoom_out:
    mov frontend_font_pixels(%rip),%eax
    dec %eax
    cmp $4,%eax
    jb .Lu_action_done
    jmp .Lu_zoom
.Lu_zoom_reset:
    mov frontend_font_base_pixels(%rip),%eax
.Lu_zoom:
    mov frontend_font_pixels(%rip),%ebx
    mov %eax,frontend_font_pixels(%rip)
    call frontend_font_reload
    test %rax,%rax
    jns .Lu_action_done
    mov %ebx,frontend_font_pixels(%rip)
    lea .Lu_font_failed(%rip),%rdi
    call frontend_ui_status
    jmp .Lu_action_done
.Lu_shell_action:
    mov %ebx,%edi
    call .Lu_shell
.Lu_action_done:
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lu_context(%rip)
    call .Lu_dirty
    mov $1,%eax
    pop %rbx
    ret

# Every query word must occur in the item label (ASCII-insensitive). UTF-8
# bytes above ASCII compare exactly; history search uses Unicode lowercase.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lu_matches: # rdi NUL label -> bool
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    lea .Lu_query(%rip),%r12
1:  movzbl (%r12),%eax
    test %eax,%eax
    jz 8f
    cmp $32,%eax
    ja 2f
    inc %r12
    jmp 1b
2:  mov %r12,%r13
3:  movzbl (%r13),%eax
    cmp $32,%eax
    jbe 4f
    inc %r13
    jmp 3b
4:  mov %rbx,%rdi
5:  cmpb $0,(%rdi)
    je 9f
    mov %rdi,%rsi
    mov %r12,%rdx
6:  cmp %r13,%rdx
    jae 7f
    movzbl (%rsi),%eax
    test %eax,%eax
    jz 61f
    lea -65(%rax),%ecx
    cmp $25,%ecx
    ja 601f
    add $32,%eax
601: movzbl (%rdx),%ecx
    lea -65(%rcx),%r8d
    cmp $25,%r8d
    ja 602f
    add $32,%ecx
602: cmp %ecx,%eax
    jne 61f
    inc %rsi
    inc %rdx
    jmp 6b
61: inc %rdi
    jmp 5b
7:  mov %r13,%r12
    jmp 1b
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r13
    pop %r12
    pop %rbx
    ret

.Lu_add_item: # edi kind,esi action/index,rdx data64,rcx NUL label
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%r12d
    mov %esi,%r13d
    mov %rdx,%r14
    mov %rcx,%r15
    mov %rcx,%rdi
    call .Lu_matches
    test %eax,%eax
    jz 9f
    mov .Lu_item_count(%rip),%eax
    cmp $U_ITEMS,%eax
    jae 9f
    imul $U_ITEM,%rax,%rax
    lea .Lu_items(%rip),%rbx
    add %rax,%rbx
    mov %r12d,(%rbx)
    mov %r13d,4(%rbx)
    mov %r14,8(%rbx)
    movl $0,212(%rbx)
    movq $0,216(%rbx)
    xor %ecx,%ecx
1:  movzbl (%r15,%rcx),%eax
    cmp $191,%ecx
    jae 2f
    test %eax,%eax
    jz 2f
    mov %al,16(%rbx,%rcx)
    inc %ecx
    jmp 1b
2:  movb $0,16(%rbx,%rcx)
    mov %ecx,208(%rbx)
    incl .Lu_item_count(%rip)
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lu_items_build:
    push %rbx
    push %r12
    push %r13
    movl $0,.Lu_item_count(%rip)
    cmpl $3,frontend_ui_mode(%rip)
    je 5f
    cmpl $4,frontend_ui_mode(%rip)
    jne 0f
    call .Lum_build
    jmp 3f
0:  mov $1,%ebx
1:  cmp $ACTION_NONE,%ebx
    jae 3f
    cmp $ACTION_TAKE_CONTROL,%ebx
    ja 12f
    cmpl $0,frontend_workspace(%rip)
    je 2f
12: lea .Lu_labels(%rip),%rax
    lea -1(%rbx),%edx
    movslq (%rax,%rdx,4),%rcx
    add %rax,%rcx
    mov $1,%edi
    mov %ebx,%esi
    xor %edx,%edx
    call .Lu_add_item
2:  inc %ebx
    jmp 1b
3:  mov config_plugin_count@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 8f
    call *%rax
    mov %eax,%r12d
    xor %ebx,%ebx
31: cmp %r12d,%ebx
    jae 8f
    mov config_plugin_get@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 8f
    mov %ebx,%edi
    call *%rax
    test %rax,%rax
    jz 4f
    mov %rax,%r13
    lea .Lu_plugin_label(%rip),%rdi
    lea .Lu_copy_using(%rip),%rsi
    mov $11,%ecx
    rep movsb
    xor %ecx,%ecx
32: cmp $39,%ecx
    jae 33f
    movzbl (%r13,%rcx),%eax
    test %eax,%eax
    jz 33f
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 32b
33: movb $0,(%rdi,%rcx)
    mov $2,%edi
    mov %ebx,%esi
    xor %edx,%edx
    lea .Lu_plugin_label(%rip),%rcx
    call .Lu_add_item
4:  inc %ebx
    jmp 31b
5:  xor %ebx,%ebx
51: cmp .Lu_session_count(%rip),%ebx
    jae 8f
    mov %ebx,%eax
    shl $7,%eax
    lea .Lu_sessions(%rip),%r13
    add %rax,%r13
    mov $3,%edi
    mov %ebx,%esi
    mov (%r13),%rdx
    lea 8(%r13),%rcx
    call .Lu_add_item
    inc %ebx
    jmp 51b
8:  mov .Lu_item_count(%rip),%eax
    test %eax,%eax
    jz 81f
    dec %eax
81: cmp %eax,.Lu_selected(%rip)
    jbe 9f
    mov %eax,.Lu_selected(%rip)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lu_query_changed:
    cmpl $1,frontend_ui_mode(%rip)
    jne 1f
    movq $-1,.Lu_search_target(%rip)
.Lu_refresh_search:
    sub $8,%rsp
    call .Lu_search
    add $8,%rsp
    jmp .Lu_dirty
1:  movl $0,.Lu_selected(%rip)
    movl $0,.Lu_first(%rip)
    call .Lu_items_build
    jmp .Lu_dirty

.popsection # remaining optional function placement
frontend_ui_text: # UTF-8 commit -> bool consumed; no child input when active
    push %rbx
    push %r12
    push %r13
    cmpl $0,frontend_ui_mode(%rip)
    je 9f
    cmpl $4,frontend_ui_mode(%rip)
    je 8f
    mov %rdi,%rbx
    mov %rsi,%r12
    mov .Lu_query_len(%rip),%eax
    add %r12,%rax
    cmp $U_QUERY,%rax
    ja 8f
    lea (%rbx,%r12),%r13
1:  cmp %r13,%rdi
    jae 2f
    mov %r13,%rsi
    call frontend_decode
    test %eax,%eax
    js 8f
    cmp $32,%eax
    jb 8f
    lea -0x7f(%rax),%edx
    cmp $32,%edx
    jbe 8f
    jmp 1b
2:  lea .Lu_query(%rip),%rdi
    mov .Lu_query_len(%rip),%eax
    add %rax,%rdi
    mov %rbx,%rsi
    mov %r12,%rcx
    rep movsb
    movb $0,(%rdi)
    add %r12d,.Lu_query_len(%rip)
    call .Lu_query_changed
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r13
    pop %r12
    pop %rbx
    ret

# An overlay owns key press/release pairs until Escape or selection completes.
frontend_ui_key:
    cmpb $0,.Lu_key_bypass(%rip)
    jne .Lu_key_no
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    cmpl $0,frontend_ui_mode(%rip)
    jne 1f
    test %r14d,%r14d
    jnz .Lu_key_scene
    cmp .Lu_swallow_key(%rip),%ebx
    jne .Lu_key_scene
    movl $0,.Lu_swallow_key(%rip)
    jmp .Lu_key_yes
.Lu_key_scene: mov frontend_scene_key@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lu_key_passthrough
    call *%rax
    jmp .Lu_key_return
1:  test %r14d,%r14d
    jz .Lu_key_yes
    mov %ebx,.Lu_swallow_key(%rip)
    cmp $0xff1b,%ebx
    je .Lu_key_escape
    cmp $0xff08,%ebx
    je .Lu_key_backspace
    cmp $0xff0d,%ebx
    je .Lu_key_enter
    cmp $0xff8d,%ebx
    je .Lu_key_enter
    cmp $0xff52,%ebx
    je .Lu_key_up
    cmp $0xff54,%ebx
    je .Lu_key_down
    cmp $0xff55,%ebx
    je .Lu_key_page_up
    cmp $0xff56,%ebx
    je .Lu_key_page_down
    cmpl $4,frontend_ui_mode(%rip)
    je .Lu_key_menu
    test $4,%r13d
    jz 2f
    mov %ebx,%eax
    or $32,%eax
    cmp $97,%eax
    je .Lu_key_clear
    cmp $117,%eax
    je .Lu_key_clear
    cmp $99,%eax
    jne .Lu_key_yes
    cmpq $0,frontend_copy_hook(%rip)
    je .Lu_key_yes
    call *frontend_copy_hook(%rip)
    jmp .Lu_key_yes
2:  test $2,%r13d
    jz 3f
    mov %ebx,%eax
    or $32,%eax
    cmp $99,%eax
    jne .Lu_key_yes
    cmpl $1,frontend_ui_mode(%rip)
    jne .Lu_key_yes
    xorl $1,frontend_search_case(%rip)
    call .Lu_query_changed
    jmp .Lu_key_yes
3:  test $56,%r13d
    jnz .Lu_key_yes
    cmp $32,%r12d
    jae 31f
    lea -0xfe50(%rbx),%eax
    cmp $31,%eax
    ja .Lu_key_yes
31: # Reuse the native dead-key composer with protocols/modifier escapes off.
    mov term_keyboard_flags(%rip),%eax
    mov %eax,.Lu_saved_keyboard(%rip)
    mov frontend_read_only(%rip),%eax
    mov %eax,.Lu_saved_readonly(%rip)
    movl $0,term_keyboard_flags(%rip)
    movl $0,frontend_read_only(%rip)
    movb $1,.Lu_key_bypass(%rip)
    mov %ebx,%edi
    mov %r12d,%esi
    xor %edx,%edx
    mov %r14d,%ecx
    lea .Lu_key_bytes(%rip),%r8
    mov $128,%r9d
    call frontend_key
    mov %rax,%r15
    movb $0,.Lu_key_bypass(%rip)
    mov .Lu_saved_keyboard(%rip),%eax
    mov %eax,term_keyboard_flags(%rip)
    mov .Lu_saved_readonly(%rip),%eax
    mov %eax,frontend_read_only(%rip)
    test %r15,%r15
    jle .Lu_key_yes
    lea .Lu_key_bytes(%rip),%rdi
    mov %r15,%rsi
    call frontend_ui_text
    jmp .Lu_key_yes
.Lu_key_menu:
    mov %ebx,%edi
    mov %r13d,%esi
    call .Lum_shortcut
    test %eax,%eax
    js .Lu_key_yes
    cmp $1,%r14d
    jne .Lu_key_yes
    cmp $1,%eax
    jne 1f
    cmpl $0,frontend_read_only(%rip)
    jne .Lu_key_yes
1:  mov %eax,.Lu_selected(%rip)
    call .Lu_activate
    jmp .Lu_key_yes
.Lu_key_escape:
    call frontend_ui_close
    jmp .Lu_key_yes
.Lu_key_clear:
    call .Lu_reset_query
    call .Lu_query_changed
    jmp .Lu_key_yes
.Lu_key_backspace:
    mov .Lu_query_len(%rip),%eax
    test %eax,%eax
    jz .Lu_key_yes
    lea .Lu_query(%rip),%rdi
4:  dec %eax
    movzbl (%rdi,%rax),%edx
    and $0xc0,%edx
    cmp $0x80,%edx
    jne 5f
    test %eax,%eax
    jnz 4b
5:  mov %eax,.Lu_query_len(%rip)
    movb $0,(%rdi,%rax)
    call .Lu_query_changed
    jmp .Lu_key_yes
.Lu_key_enter:
    cmpl $1,frontend_ui_mode(%rip)
    jne 6f
    test $1,%r13d
    jnz .Lu_key_up
    jmp .Lu_key_down
6:  cmp $1,%r14d
    jne .Lu_key_yes
    call .Lu_activate
    jmp .Lu_key_yes
.Lu_key_up:
    mov $-1,%edi
    jmp .Lu_key_move
.Lu_key_down:
    mov $1,%edi
    jmp .Lu_key_move
.Lu_key_page_up:
    mov $-8,%edi
    jmp .Lu_key_move
.Lu_key_page_down:
    mov $8,%edi
.Lu_key_move:
    call .Lu_move
    jmp .Lu_key_yes
.Lu_key_passthrough:
    xor %eax,%eax
    jmp .Lu_key_return
.Lu_key_yes:
    mov $1,%eax
.Lu_key_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lu_key_no:
    xor %eax,%eax
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lu_move:
    cmpl $1,frontend_ui_mode(%rip)
    jne 2f
    cmpq $0,frontend_search_count(%rip)
    je 9f
    mov frontend_search_ordinal(%rip),%rax
    test %edi,%edi
    js 1f
    inc %rax
    cmp frontend_search_count(%rip),%rax
    jb 11f
    xor %eax,%eax
    jmp 11f
1:  test %rax,%rax
    jnz 10f
    mov frontend_search_count(%rip),%rax
10: dec %rax
11: mov %rax,.Lu_search_target(%rip)
    jmp .Lu_refresh_search
2:  mov .Lu_item_count(%rip),%ecx
    test %ecx,%ecx
    jz 9f
    mov .Lu_selected(%rip),%eax
    add %edi,%eax
    test %eax,%eax
    jns 3f
    lea -1(%rcx),%eax
    jmp 4f
3:  cmp %ecx,%eax
    jb 4f
    xor %eax,%eax
4:  mov %eax,.Lu_selected(%rip)
    cmpl $4,frontend_ui_mode(%rip)
    jne 5f
    cmpl $0,frontend_read_only(%rip)
    je 5f
    cmp $1,%eax
    jne 5f
    xor %eax,%eax
    test %edi,%edi
    js 41f
    mov $2,%eax
41: mov %eax,.Lu_selected(%rip)
5:  jmp .Lu_dirty
9:  ret

.Lu_activate:
    push %rbx
    push %r12
    push %r13
    cmpl $4,frontend_ui_mode(%rip)
    jne 0f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lum_epoch(%rip),%rax
    jne 8f
    mov frontend_context_id(%rip),%rax
    cmp .Lu_context(%rip),%rax
    jne 8f
    cmpl $0,frontend_read_only(%rip)
    je 0f
    cmpl $1,.Lu_selected(%rip)
    je 9f
0:  mov .Lu_selected(%rip),%eax
    cmp .Lu_item_count(%rip),%eax
    jae 9f
    imul $U_ITEM,%rax,%rax
    lea .Lu_items(%rip),%rbx
    add %rax,%rbx
    mov (%rbx),%r12d
    mov 4(%rbx),%r13d
    mov 8(%rbx),%rbx
    call frontend_ui_close
    cmp $2,%r12d
    je 5f
    cmp $3,%r12d
    je 6f
    cmp $ACTION_COPY,%r13d
    je 1f
    cmp $ACTION_PASTE,%r13d
    je 2f
    cmp $ACTION_PASTE_PRIMARY,%r13d
    je 3f
    mov %r13d,%edi
    xor %esi,%esi
    xor %edx,%edx
    call frontend_local_action
    test %eax,%eax
    jnz 9f
    mov %r13d,frontend_action(%rip)
    movl $0,frontend_action_arg(%rip)
    jmp 9f
1:  mov frontend_copy_hook(%rip),%rax
    test %rax,%rax
    jz 9f
    call *%rax
    jmp 9f
2:  xor %edi,%edi
    jmp 4f
3:  mov $1,%edi
4:  cmpl $0,frontend_read_only(%rip)
    jne 9f
    mov frontend_paste_hook(%rip),%rax
    test %rax,%rax
    jz 9f
    call *%rax
    jmp 9f
5:  mov %r13d,%edi
    call .Lu_plugin_start
    jmp 9f
6:  mov frontend_session_activate_hook(%rip),%rax
    test %rax,%rax
    jz 9f
    mov %rbx,%rdi
    call *%rax
    test %rax,%rax
    jns 9f
    lea .Lu_session_failed(%rip),%rdi
    call frontend_ui_status
    jmp 9f
8:  call frontend_ui_close
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
.include "frontend_search.inc"
.include "frontend_ui_services.inc"
.include "frontend_ui_menu.inc"
.include "frontend_ui_paint.inc"

.section .data
.globl frontend_ui_mode,frontend_ui_tick_ms,frontend_search_case
.globl frontend_search_count,frontend_search_ordinal
frontend_ui_mode: .long 0
frontend_ui_tick_ms: .long 0
frontend_search_case: .long 0 #0 Unicode-insensitive,1 exact
.balign 8
frontend_search_count: .quad 0
frontend_search_ordinal: .quad 0
.section .bss
.balign 16
.pushsection .bss.hot,"aw",@nobits
.balign 16
.Lhot_ui_context_begin:
.Lu_context: .skip 8
.Lu_dirty_flag: .skip 4
.Lu_query_len: .skip 4
.Lhot_ui_context_end:
.popsection
.skip .Lhot_ui_context_end-.Lhot_ui_context_begin
.Lu_query: .skip U_QUERY+1
.balign 8
.Lu_key_bypass: .skip 1
.balign 4
.Lu_saved_keyboard: .skip 4
.Lu_saved_readonly: .skip 4
.Lu_swallow_key: .skip 4
.Lu_mouse_down: .skip 4
.Lu_key_bytes: .skip 128
.Lu_selected: .skip 4
.Lu_first: .skip 4
.Lu_item_count: .skip 4
.Lu_session_count: .skip 4
.Lu_items: .skip U_ITEM*U_ITEMS
.Lu_sessions: .skip 128*64
.Lu_plugin_label: .skip 64
.Lu_status_len: .skip 4
.Lu_status: .skip 256
.balign 8
.Lu_status_until: .skip 8
.Lu_search_target: .skip 8
.section .rodata
.Lu_copy_using: .asciz "Copy using "
.Lu_sessions_unavailable: .asciz "Session list is unavailable"
.Lu_session_failed: .asciz "Could not activate that session"
.Lu_font_failed: .asciz "Could not load the requested font size"
.include "frontend_ui_labels.inc"
.section .note.GNU-stack,"",@progbits

.section .text
.globl frontend_ui_ime_rect
# Returns1 and surface coordinates for the overlay caret, or0 for terminal.
frontend_ui_ime_rect:
    cmpl $0,frontend_ui_mode(%rip)
    je 9f
    cmpl $4,frontend_ui_mode(%rip)
    je 9f
    push %rbx
    mov %rdi,%rbx
    lea .Lu_query(%rip),%rdi
    mov .Lu_query_len(%rip),%esi
    call frontend_measure_text
    mov frontend_surface_width(%rip),%edx
    sub $32,%edx
    mov $680,%ecx
    cmp %ecx,%edx
    cmova %ecx,%edx
    mov frontend_surface_width(%rip),%ecx
    sub %edx,%ecx
    shr $1,%ecx
    add $20,%ecx
    add %ecx,%eax
    mov %eax,(%rbx)
    mov frontend_cell_height(%rip),%eax
    add $50,%eax
    mov %eax,4(%rbx)
    mov frontend_cell_width(%rip),%eax
    mov %eax,8(%rbx)
    mov frontend_cell_height(%rip),%eax
    mov %eax,12(%rbx)
    pop %rbx
    mov $1,%eax
    ret
9:  xor %eax,%eax
    ret

.section .text
.globl frontend_ui_rows_clear
.hidden frontend_ui_rows_clear
# A status notification is drawable even while no modal UI is active.
frontend_ui_rows_clear:
    xor %eax,%eax
    cmpl $0,frontend_ui_mode(%rip)
    jne 1f
    cmpl $0,.Lu_status_len(%rip)
    jne 1f
    inc %eax
1:  ret
