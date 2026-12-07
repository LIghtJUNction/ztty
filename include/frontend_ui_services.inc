.section .text
.globl frontend_ui_model_pointer,frontend_open_link
.globl frontend_ui_shutdown
frontend_ui_shutdown:
    push %rbx
    cmpl $0,.Lu_plugin_active(%rip)
    je 1f
    mov plugin_job_cancel@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
1:  movl $0,.Lu_plugin_active(%rip)
    movl $0,frontend_ui_mode(%rip)
    movl $0,.Lu_status_len(%rip)
    movl $0,.Lu_swallow_mouse(%rip)
    movl $0,.Lum_buttons(%rip)
    movl $-1,.Lum_press(%rip)
    movl $0,.Lu_swallow_key(%rip)
    call .Lu_openers_reap
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
frontend_visible_text: # out,capacity -> byte length/-ENOSPC
    mov %rdi,.Luc_out(%rip)
    mov %rsi,.Luc_capacity(%rip)
    movl $0,.Luc_mode(%rip)
    movl $0,.Luc_first(%rip)
    movl $0,.Luc_first_x(%rip)
    mov term_rows(%rip),%eax
    dec %eax
    mov %eax,.Luc_last(%rip)
    mov term_cols(%rip),%eax
    dec %eax
    mov %eax,.Luc_last_x(%rip)
    jmp .Lu_copy_rows

.Lu_copy_rows:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov .Luc_out(%rip),%r15
    mov .Luc_first(%rip),%r12d
1:  cmp .Luc_last(%rip),%r12d
    ja 7f
    mov %r12d,%edi
    cmpl $0,.Luc_mode(%rip)
    jne 11f
    call term_view_row
    mov %rax,%r13
    mov %r12d,%edi
    call term_view_wrap_columns
    mov %eax,%edx
    jmp 12f
11: call .Lu_history_row
    mov %rax,%r13
12: mov %edx,.Luc_wrap(%rip)
    mov .Luc_first_x(%rip),%ebx
    mov term_cols(%rip),%r14d
    test %edx,%edx
    jz 13f
    cmp %edx,%r14d
    cmova %edx,%r14d
13: dec %r14d
    cmp .Luc_last(%rip),%r12d
    jne 14f
    mov .Luc_last_x(%rip),%eax
    cmp %eax,%r14d
    cmova %eax,%r14d
14: cmpl $0,.Luc_wrap(%rip)
    jne 3f
2:  cmp %ebx,%r14d
    jl 5f
    imul $24,%r14,%rax
    lea (%r13,%rax),%rdi
    cmpb $0,22(%rdi)
    je 21f
    cmpl $32,(%rdi)
    jne 3f
    testw $0x8000,20(%rdi)
    jnz 3f
    cmpq $0,4(%rdi)
    jne 3f
21: dec %r14d
    jmp 2b
3:  cmp %r14d,%ebx
    jg 5f
    imul $24,%rbx,%rax
    lea (%r13,%rax),%rdi
    lea .Luc_cell(%rip),%rsi
    mov $256,%edx
    call term_cell_utf8
    test %rax,%rax
    js 8f
    mov %r15,%rdx
    sub .Luc_out(%rip),%rdx
    add %rax,%rdx
    cmp .Luc_capacity(%rip),%rdx
    ja 8f
    mov %rax,%rcx
    lea .Luc_cell(%rip),%rsi
    mov %r15,%rdi
    rep movsb
    mov %rdi,%r15
    inc %ebx
    jmp 3b
5:  cmp .Luc_last(%rip),%r12d
    je 7f
    cmpl $0,.Luc_wrap(%rip)
    jne 6f
    mov %r15,%rax
    sub .Luc_out(%rip),%rax
    cmp .Luc_capacity(%rip),%rax
    jae 8f
    movb $10,(%r15)
    inc %r15
6:  inc %r12d
    movl $0,.Luc_first_x(%rip)
    jmp 1b
7:  mov %r15,%rax
    sub .Luc_out(%rip),%rax
    jmp 9f
8:  mov $-28,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lu_plugin_start:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    cmpl $0,frontend_read_only(%rip)
    jne 81f
    cmpl $0,.Lu_plugin_active(%rip)
    jne 82f
    mov config_plugin_get@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 8f
    call *%rax
    test %rax,%rax
    jz 8f
    lea 40(%rax),%r12
    mov frontend_selection_text_hook(%rip),%rax
    test %rax,%rax
    jz 1f
    lea .Lu_plugin_input(%rip),%rdi
    mov $1048576,%esi
    call *%rax
    test %rax,%rax
    js 83f
    jnz 2f
1:  lea .Lu_plugin_input(%rip),%rdi
    mov $1048576,%esi
    call frontend_visible_text
    test %rax,%rax
    js 83f
2:  mov %rax,%r13
    mov plugin_job_start@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 8f
    mov %r12,%rdi
    mov $1,%esi
    lea .Lu_plugin_input(%rip),%rdx
    mov %r13,%rcx
    call *%rax
    test %eax,%eax
    js 8f
    movl $1,.Lu_plugin_active(%rip)
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lu_plugin_context(%rip)
    mov frontend_owner_epoch(%rip),%rax
    mov %rax,.Lu_plugin_epoch(%rip)
    mov frontend_context_generation(%rip),%rax
    mov %rax,.Lu_plugin_generation(%rip)
    lea .Lu_plugin_running(%rip),%rdi
    call frontend_ui_status
    jmp 9f
81: lea .Lu_readonly(%rip),%rdi
    jmp 84f
82: lea .Lu_plugin_busy(%rip),%rdi
    jmp 84f
83: lea .Lu_copy_large(%rip),%rdi
    jmp 84f
8:  mov plugin_error@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 85f
    mov (%rax),%rdi
    test %rdi,%rdi
    jnz 84f
85: lea .Lu_plugin_failed(%rip),%rdi
84: call frontend_ui_status
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
.Lu_plugin_tick:
    cmpl $0,.Lu_plugin_active(%rip)
    je 9f
    push %rbx
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    mov frontend_context_id(%rip),%rax
    cmp .Lu_plugin_context(%rip),%rax
    jne 7f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lu_plugin_epoch(%rip),%rax
    jne 7f
    mov frontend_context_generation(%rip),%rax
    cmp .Lu_plugin_generation(%rip),%rax
    jne 7f
    mov plugin_job_step@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 7f
    call *%rax
    test %eax,%eax
    js 8f
    jz 6f
    movl $0,.Lu_plugin_active(%rip)
    mov frontend_set_clipboard_hook(%rip),%rbx
    test %rbx,%rbx
    jz 8f
    mov plugin_result@GOTPCREL(%rip),%rax
    mov (%rax),%rsi
    mov plugin_result_length@GOTPCREL(%rip),%rax
    mov (%rax),%rdx
    xor %edi,%edi
    call *%rbx
    test %rax,%rax
    js 8f
    lea .Lu_plugin_copied(%rip),%rdi
    call frontend_ui_status
    jmp 10f
6:  movl $10,frontend_ui_tick_ms(%rip)
    jmp 10f
7:  mov plugin_job_cancel@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 71f
    call *%rax
71: movl $0,.Lu_plugin_active(%rip)
    lea .Lu_plugin_canceled(%rip),%rdi
    call frontend_ui_status
    jmp 10f
8:  movl $0,.Lu_plugin_active(%rip)
    mov plugin_error@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 81f
    mov (%rax),%rdi
    test %rdi,%rdi
    jnz 82f
81: lea .Lu_plugin_failed(%rip),%rdi
82: call frontend_ui_status
10: pop %rbx
9:  ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lu_shell:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    mov frontend_search_source_hook(%rip),%rax
    test %rax,%rax
    jz 1f
    call *%rax
    test %rax,%rax
    js 8f
1:  mov term_shell_count(%rip),%ebx
    test %ebx,%ebx
    jz 8f
    cmp $ACTION_NEXT_COMMAND,%r12d
    je 4f
2:  test %ebx,%ebx
    jz 8f
    dec %ebx
    mov %ebx,%edi
    call term_shell_record
    test %rax,%rax
    jz 8f
    cmpl $0,80(%rax)
    je 2b
    mov (%rax),%rdx
    cmp $ACTION_COPY_COMMAND_OUTPUT,%r12d
    je 21f
    cmpq $0,.Lu_command_id(%rip)
    je 5f
    cmp .Lu_command_id(%rip),%rdx
    jae 2b
    jmp 5f
21: cmpl $0,52(%rax)
    je 2b
    cmpq $0,.Lu_command_id(%rip)
    je 6f
    cmp .Lu_command_id(%rip),%rdx
    jne 2b
    jmp 6f
4:  xor %ebx,%ebx
41: cmp term_shell_count(%rip),%ebx
    jae 8f
    mov %ebx,%edi
    call term_shell_record
    inc %ebx
    cmpl $0,80(%rax)
    je 41b
    mov (%rax),%rdx
    cmp .Lu_command_id(%rip),%rdx
    jbe 41b
5:  cmpl $0,20(%rax)
    je 8f
    mov (%rax),%rdx
    mov %rdx,.Lu_command_id(%rip)
    mov 8(%rax),%rdi
    mov frontend_search_scroll_hook(%rip),%rax
    test %rax,%rax
    jz 51f
    call *%rax
    jmp 9f
51: mov term_primary_line(%rip),%rax
    sub %rdi,%rax
    jns 52f
    xor %eax,%eax
52: mov term_hist_count(%rip),%edx
    cmp %rdx,%rax
    cmova %rdx,%rax
    sub term_view_offset(%rip),%eax
    mov %eax,%edi
    call term_scroll_view
    jmp 9f
6:  cmpl $0,68(%rax)
    je 8f
    mov %rax,%r13
    mov term_primary_line(%rip),%rdx
    mov term_hist_count(%rip),%ecx
    sub %rcx,%rdx
    mov 40(%r13),%rax
    sub %rdx,%rax
    js 8f
    mov %eax,.Luc_first(%rip)
    mov 48(%r13),%eax
    mov %eax,.Luc_first_x(%rip)
    mov 56(%r13),%rax
    sub %rdx,%rax
    js 8f
    mov 64(%r13),%ecx
    test %ecx,%ecx
    jnz 61f
    test %eax,%eax
    jz 8f
    dec %eax
    mov term_cols(%rip),%ecx
61: dec %ecx
    mov %eax,.Luc_last(%rip)
    mov %ecx,.Luc_last_x(%rip)
    mov term_hist_count(%rip),%ecx
    add term_rows(%rip),%ecx
    cmp %ecx,%eax
    jae 8f
    movl $1,.Luc_mode(%rip)
    lea .Lu_plugin_input(%rip),%rax
    mov %rax,.Luc_out(%rip)
    movq $65536,.Luc_capacity(%rip)
    call .Lu_copy_rows
    test %rax,%rax
    js 81f
    mov frontend_set_clipboard_hook(%rip),%rbx
    test %rbx,%rbx
    jz 8f
    # Explicit copy is allowed for an observing view. The backend's external
    # setter otherwise rejects readonly OSC52/plugin requests.
    mov frontend_read_only(%rip),%r12d
    movl $0,frontend_read_only(%rip)
    xor %edi,%edi
    lea .Lu_plugin_input(%rip),%rsi
    mov %rax,%rdx
    call *%rbx
    mov %r12d,frontend_read_only(%rip)
    test %rax,%rax
    js 8f
    lea .Lu_command_copied(%rip),%rdi
    call frontend_ui_status
    jmp 9f
81: lea .Lu_command_large(%rip),%rdi
    jmp 82f
8:  lea .Lu_command_missing(%rip),%rdi
82: call frontend_ui_status
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Active overlays capture pointer events before workspace hit testing.
.popsection # remaining optional function placement
frontend_ui_pointer:
    cmpl $4,frontend_ui_mode(%rip)
    je .Lum_pointer
    cmpl $0,.Lum_buttons(%rip)
    jne .Lum_pointer
    cmpl $0,frontend_ui_mode(%rip)
    jne 100f
    mov %esi,.Lum_anchor_x(%rip)
    mov %edx,.Lum_anchor_y(%rip)
    jmp 9f
100:
    push %rbx
    mov %edi,%ebx
    cmp $2,%edi
    jne 101f
    # The overlay itself consumed the opening context-menu release. Do not
    # leave a release latch that would swallow the next scene gesture.
    movl $0,.Lu_swallow_mouse(%rip)
101: cmp $4,%edi
    je 5f
    cmp $3,%edi
    je 8f
    cmp $1,%edi
    jne 6f
    movl $1,.Lu_mouse_down(%rip)
    cmp .Lu_panel_x(%rip),%esi
    jl 7f
    cmp .Lu_panel_y(%rip),%edx
    jl 7f
    mov .Lu_panel_x(%rip),%eax
    add .Lu_panel_w(%rip),%eax
    cmp %eax,%esi
    jge 7f
    mov .Lu_panel_y(%rip),%eax
    add .Lu_panel_h(%rip),%eax
    cmp %eax,%edx
    jge 7f
    cmpl $1,frontend_ui_mode(%rip)
    je 8f
    cmp $1,%ecx
    jne 8f
    sub .Lu_list_y(%rip),%edx
    js 8f
    mov %edx,%eax
    xor %edx,%edx
    divl .Lu_line_h(%rip)
    cmp .Lu_visible_items(%rip),%eax
    jae 8f
    add .Lu_first(%rip),%eax
    cmp .Lu_item_count(%rip),%eax
    jae 8f
    mov %eax,.Lu_selected(%rip)
    movl $2,.Lu_mouse_down(%rip)
    call .Lu_dirty
    jmp 8f
5:  mov %ecx,%edi
    neg %edi
    call .Lu_move
    jmp 8f
6:  cmpl $2,.Lu_mouse_down(%rip)
    jne 8f
    movl $0,.Lu_mouse_down(%rip)
    call .Lu_activate
    jmp 8f
7:  call frontend_ui_close
    movl $1,.Lu_swallow_mouse(%rip)
8:  mov $1,%eax
    pop %rbx
    ret
9:  xor %eax,%eax
    ret

# Pane-local pointer: explicit configured mouse actions, ZUI, links and menus.
frontend_ui_model_pointer:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %edi,%ebx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    mov %r8d,%r15d
    cmp $2,%ebx
    jne 1f
    cmpl $0,.Lu_swallow_mouse(%rip)
    je 1f
    movl $0,.Lu_swallow_mouse(%rip)
    jmp 8f
1:  mov frontend_scene_pointer@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 11f
    call *%rax
    test %eax,%eax
    jnz 8f
11: cmp $1,%ebx
    je 12f
    cmp $4,%ebx
    jne 9f
12: mov config_key_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 3f
    mov %r14d,%edi
    cmp $4,%ebx
    jne 13f
    mov $4,%edi
    test %r14d,%r14d
    jns 13f
    inc %edi
13: add $0x10000000,%edi
    mov %r15d,%esi
    and $5,%esi
    test $2,%r15d
    jz 14f
    or $8,%esi
14: test $8,%r15d
    jz 15f
    or $64,%esi
15: call *%rax
    test %eax,%eax
    jz 3f
    movl $1,.Lu_item_count(%rip)
    movl $0,.Lu_selected(%rip)
    movl $1,.Lu_items(%rip)
    mov %eax,.Lu_items+4(%rip)
    call .Lu_activate
    cmp $1,%ebx
    jne 8f
    movl $1,.Lu_swallow_mouse(%rip)
    jmp 8f
3:  cmp $1,%ebx
    jne 9f
    cmp $3,%r14d
    je 5f
    cmp $1,%r14d
    jne 9f
    test $4,%r15d
    jz 9f
    mov %r12d,%eax
    sub frontend_padding(%rip),%eax
    js 9f
    xor %edx,%edx
    divl frontend_cell_width(%rip)
    cmp term_cols(%rip),%eax
    jae 9f
    mov %eax,%r12d
    mov %r13d,%eax
    sub frontend_padding(%rip),%eax
    js 9f
    xor %edx,%edx
    divl frontend_cell_height(%rip)
    cmp term_rows(%rip),%eax
    jae 9f
    mov %eax,%edi
    call term_view_row
    imul $24,%r12,%rdx
    lea (%rax,%rdx),%rdi
    cmpb $0,22(%rdi)
    jne 31f
    test %r12d,%r12d
    jz 9f
    sub $24,%rdi
31: call term_cell_link
    test %rax,%rax
    jz 9f
    mov %rax,%rdi
    call frontend_open_link
    movl $1,.Lu_swallow_mouse(%rip)
    jmp 8f
5:  cmpl $0,frontend_read_only(%rip)
    jne 51f
    test $1,%r15d
    jnz 51f
    cmpl $0,term_mouse_tracking(%rip)
    jne 9f
51: movl $4,frontend_ui_mode(%rip)
    call .Lu_reset_query
    call .Lu_items_build
    movl $-1,.Lu_selected(%rip)
    movl $-1,.Lum_press(%rip)
    movl $0,.Lu_panel_w(%rip)
    movl $0,.Lu_panel_h(%rip)
    movl $4,.Lum_buttons(%rip)
    movl $0,.Lu_swallow_mouse(%rip)
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lu_context(%rip)
    mov frontend_owner_epoch(%rip),%rax
    mov %rax,.Lum_epoch(%rip)
    call .Lu_dirty
8:  mov $1,%eax
    jmp 10f
9:  xor %eax,%eax
10: pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# A manually clicked, bounded http(s)/mailto URI is passed as one argv element.
# The desktop opener never receives a shell program or terminal-owned fds.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
frontend_open_link:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    xor %r12d,%r12d
1:  movzbl (%rbx,%r12),%eax
    test %eax,%eax
    jz 2f
    cmp $8192,%r12d
    jae 8f
    cmp $32,%eax
    jb 8f
    cmp $127,%eax
    je 8f
    inc %r12d
    jmp 1b
2:  cmp $7,%r12d
    jb 8f
    cmpl $0x70747468,(%rbx)
    jne 21f
    cmpl $0x2f2f3a73,4(%rbx)
    je 3f
    cmpw $0x2f3a,4(%rbx)
    jne 8f
    cmpb $47,6(%rbx)
    je 3f
    jmp 8f
21: cmpl $0x6c69616d,(%rbx)
    jne 8f
    cmpw $0x6f74,4(%rbx)
    jne 8f
    cmpb $58,6(%rbx)
    jne 8f
3:  mov %rbx,%rdi
    lea (%rbx,%r12),%rsi
31: cmp %rsi,%rdi
    jae 4f
    push %rsi
    call frontend_decode
    pop %rsi
    test %eax,%eax
    js 8f
    lea -0x7f(%rax),%edx
    cmp $32,%edx
    jbe 8f
    jmp 31b
4:  call .Lu_openers_reap
    lea .Lu_openers(%rip),%r13
    mov $32,%ecx
41: cmpl $0,(%r13)
    je 5f
    add $4,%r13
    loop 41b
    jmp 8f
5:  lea .Lu_link(%rip),%rdi
    mov %rbx,%rsi
    lea 1(%r12),%ecx
    rep movsb
    mov $57,%eax
    syscall
    test %eax,%eax
    js 8f
    jz .Lu_opener_child
    mov %eax,(%r13)
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret
.Lu_opener_child:
    mov $14,%eax
    mov $2,%edi
    lea .Lu_empty_sigset(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov $436,%eax # close_range, all inherited terminal/broker/X sockets
    mov $3,%edi
    mov $-1,%esi
    xor %edx,%edx
    syscall
    mov $57,%eax
    syscall
    test %eax,%eax
    jnz .Lu_opener_exit
    mov $112,%eax # setsid
    syscall
    mov $257,%eax
    mov $-100,%edi
    lea .Lu_devnull(%rip),%rsi
    mov $2,%edx
    xor %r10d,%r10d
    syscall
    test %eax,%eax
    js 6f
    mov %eax,%ebx
    xor %r12d,%r12d
51: mov $33,%eax
    mov %ebx,%edi
    mov %r12d,%esi
    syscall
    inc %r12d
    cmp $3,%r12d
    jb 51b
    cmp $3,%ebx
    jb 6f
    mov $3,%eax
    mov %ebx,%edi
    syscall
6:  lea .Lu_env_path(%rip),%rdi
    call env_get
    test %rax,%rax
    jnz 61f
    lea .Lu_default_path(%rip),%rax
61: mov %rax,%r12
7:  lea .Lu_open_path(%rip),%rdi
    xor %ecx,%ecx
71: movzbl (%r12),%eax
    test %eax,%eax
    jz 72f
    inc %r12
    cmp $58,%eax
    je 72f
    cmp $4080,%ecx
    jae .Lu_opener_exit
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 71b
72: mov %eax,%ebx
    test %ecx,%ecx
    jz 73f
    movb $47,(%rdi,%rcx)
    inc %ecx
73: add %rcx,%rdi
    lea .Lu_opener(%rip),%rsi
    mov $9,%ecx
    rep movsb
    lea .Lu_opener(%rip),%rax
    mov %rax,.Lu_open_argv(%rip)
    lea .Lu_link(%rip),%rax
    mov %rax,.Lu_open_argv+8(%rip)
    mov $59,%eax
    lea .Lu_open_path(%rip),%rdi
    lea .Lu_open_argv(%rip),%rsi
    mov process_env(%rip),%rdx
    syscall
    test %ebx,%ebx
    jnz 7b
.Lu_opener_exit:
    mov $60,%eax
    xor %edi,%edi
    syscall
    ud2

.popsection # remaining optional function placement
.Lu_openers_reap:
    lea .Lu_openers(%rip),%r8
    mov $32,%r9d
1:  mov (%r8),%edi
    test %edi,%edi
    jz 3f
    mov $61,%eax
    xor %esi,%esi
    mov $1,%edx
    xor %r10d,%r10d
    syscall
    test %rax,%rax
    jz 2f
    cmp $-4,%rax
    je 2f
    movl $0,(%r8)
    jmp 3f
2:  movl $10,frontend_ui_tick_ms(%rip)
3:  add $4,%r8
    dec %r9d
    jnz 1b
    ret

frontend_ui_tick:
    push %rbx
    movl $0,frontend_ui_tick_ms(%rip)
    mov frontend_context_id(%rip),%rax
    cmp .Lu_context(%rip),%rax
    je 1f
    mov %rax,.Lu_context(%rip)
    movq $0,.Lu_command_id(%rip)
    cmpl $0,frontend_ui_mode(%rip)
    je 1f
    call frontend_ui_close
1:  call .Lu_plugin_tick
    call .Lu_openers_reap
    cmpl $0,.Lu_status_len(%rip)
    je 4f
    call monotonic_ms
    cmp .Lu_status_until(%rip),%rax
    jb 3f
    movl $0,.Lu_status_len(%rip)
    call .Lu_dirty
    jmp 4f
3:  mov .Lu_status_until(%rip),%rdx
    sub %rax,%rdx
    cmpl $0,frontend_ui_tick_ms(%rip)
    je 31f
    cmp frontend_ui_tick_ms(%rip),%edx
    jae 4f
31: mov %edx,frontend_ui_tick_ms(%rip)
4:  mov .Lu_dirty_flag(%rip),%eax
    movl $0,.Lu_dirty_flag(%rip)
    pop %rbx
    ret

.section .rodata
.Lu_plugin_running: .asciz "Transforming selection..."
.Lu_plugin_busy: .asciz "A text transform is already running"
.Lu_plugin_failed: .asciz "Text transform failed"
.Lu_plugin_canceled: .asciz "Text transform canceled after control changed"
.Lu_plugin_copied: .asciz "Transformed text copied to clipboard"
.Lu_readonly: .asciz "This view does not own input control"
.Lu_copy_large: .asciz "Selected text exceeds the 1 MiB transform limit"
.Lu_command_missing: .asciz "No retained command here; enable shell integration"
.Lu_command_large: .asciz "Command output exceeds the 64 KiB copy limit"
.Lu_command_copied: .asciz "Command output copied to clipboard"
.Lu_env_path: .asciz "PATH"
.Lu_default_path: .asciz "/usr/bin:/bin"
.Lu_devnull: .asciz "/dev/null"
.Lu_opener: .asciz "xdg-open"
.balign 8
.Lu_empty_sigset: .quad 0
.section .bss
.balign 16
.Luc_out: .skip 8
.Luc_capacity: .skip 8
.Luc_mode: .skip 4
.Luc_first: .skip 4
.Luc_last: .skip 4
.Luc_first_x: .skip 4
.Luc_last_x: .skip 4
.Luc_wrap: .skip 4
.Luc_cell: .skip 256
.pushsection .bss.hot,"aw",@nobits
.balign 8
.Lhot_ui_plugin_begin:
.Lu_plugin_active: .skip 4
.Lu_swallow_mouse: .skip 4
.balign 8
.Lu_plugin_context: .skip 8
.Lu_plugin_epoch: .skip 8
.Lu_plugin_generation: .skip 8
.Lu_command_id: .skip 8
.Lhot_ui_plugin_end:
.popsection
.skip .Lhot_ui_plugin_end-.Lhot_ui_plugin_begin
.Lu_plugin_input: .skip 1048576
.Lu_link: .skip 8193
.balign 8
.Lu_open_argv: .skip 24
.Lu_open_path: .skip 4096
.Lu_openers: .skip 32*4
