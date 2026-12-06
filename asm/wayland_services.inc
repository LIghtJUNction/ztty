# Native clipboard/PRIMARY and text-input-v3 services. Included by wayland.s.
# Incoming text4MiB, immutable source payloads8MiB total, outgoing streams16.
.section .text
.extern frontend_preedit,frontend_preedit_len,frontend_preedit_begin,frontend_preedit_end
.extern term_view_wrap_columns

.Lw_services_create:
    cmpl $0,.Lw_seat(%rip)
    je 9f
    cmpl $0,.Lw_data_manager(%rip)
    je 1f
    mov $WT_DATA_DEVICE,%edi
    call .Lw_object
    mov %eax,.Lw_data_device(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_seat(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_data_manager(%rip),%edi
    mov $1,%esi
    mov $16,%edx
    call .Lw_request_emit
1:  cmpl $0,.Lw_primary_manager(%rip)
    je 2f
    mov $WT_PRIMARY_DEVICE,%edi
    call .Lw_object
    mov %eax,.Lw_primary_device(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_seat(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_primary_manager(%rip),%edi
    mov $1,%esi
    mov $16,%edx
    call .Lw_request_emit
2:  cmpl $0,.Lw_text_manager(%rip)
    je 9f
    mov $WT_TEXT_INPUT,%edi
    call .Lw_object
    mov %eax,.Lw_text_input(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_seat(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_text_manager(%rip),%edi
    mov $1,%esi
    mov $16,%edx
    call .Lw_request_emit
9:  ret

# A checked protocol string beginning with its length at rdi, limit rsi.
# Returns rax bytes pointer,ecx byte length excluding NUL,rdx aligned next.
.Lw_string:
    lea 4(%rdi),%rax
    cmp %rsi,%rax
    ja 8f
    mov (%rdi),%ecx
    lea 4(%rdi,%rcx),%rdx
    cmp %rsi,%rdx
    ja 8f
    test %ecx,%ecx
    jz 2f
    cmpb $0,-1(%rdx)
    jne 8f
    dec %ecx
    xor %r8d,%r8d
1:  cmp %ecx,%r8d
    jae 2f
    cmpb $0,(%rax,%r8)
    je 8f
    inc %r8d
    jmp 1b
2:  add $3,%rdx
    and $-4,%rdx
    cmp %rsi,%rdx
    ja 8f
    ret
8:  mov $-71,%rax
    ret

.Lw_mime: # rax string,ecx length -> eax rank (3UTF8,2plain,1UTF8_STRING,0other)
    mov %rax,%rsi
    cmp $24,%ecx
    jne 1f
    lea .Lw_mime_utf8(%rip),%rdi
    repe cmpsb
    jne 8f
    mov $3,%eax
    ret
1:  cmp $10,%ecx
    jne 2f
    lea .Lw_mime_plain(%rip),%rdi
    repe cmpsb
    jne 8f
    mov $2,%eax
    ret
2:  cmp $11,%ecx
    jne 8f
    lea .Lw_mime_xutf8(%rip),%rdi
    repe cmpsb
    jne 8f
    mov $1,%eax
    ret
8:  xor %eax,%eax
    ret

.Lw_offer_find: # eax server object -> rdi record/0
    lea .Lw_offers(%rip),%rdi
    mov $64,%ecx
1:  cmp (%rdi),%eax
    je 2f
    add $16,%rdi
    loop 1b
    xor %edi,%edi
2:  ret

.Lw_offer_event:
    mov (%r12),%eax
    call .Lw_offer_find
    test %rdi,%rdi
    jz .Lw_protocol
    test %ebp,%ebp
    jnz 9f # data_offer action/source_actions, valid v3 events
    push %rbx
    mov %rdi,%rbx
    lea 8(%r12),%rdi
    lea (%r12,%r13),%rsi
    call .Lw_string
    test %rax,%rax
    js 8f
    call .Lw_mime
    cmp 8(%rbx),%eax
    jbe 7f
    mov %eax,8(%rbx)
7:  pop %rbx
9:  ret
8:  call .Lw_protocol
    pop %rbx
    ret

.Lw_offer_new: # edi kind(0clipboard/1primary), event new_id at8
    cmp $12,%r13d
    jb .Lw_protocol
    mov %edi,%edx
    mov 8(%r12),%eax
    cmp $0xff000000,%eax
    jb .Lw_protocol
    lea .Lw_offers(%rip),%rdi
    mov $64,%ecx
1:  cmpl $0,(%rdi)
    je 2f
    add $16,%rdi
    loop 1b
    jmp .Lw_protocol
2:  mov %eax,(%rdi)
    mov %edx,4(%rdi)
    movl $0,8(%rdi)
    movl $0,12(%rdi)
    ret

.Lw_offer_selection: # edi kind
    push %rbx
    push %r14
    cmp $12,%r13d
    jb 8f
    mov %edi,%r14d
    lea .Lw_selected_offer(%rip),%rbx
    mov (%rbx,%r14,4),%eax
    cmp 8(%r12),%eax
    je 9f
    test %eax,%eax
    jz 2f
    call .Lw_offer_find
    test %rdi,%rdi
    jz 2f
    mov %rdi,.Lw_offer_to_clear(%rip)
    mov (%rdi),%edi
    mov $2,%esi
    test %r14d,%r14d
    jz 1f
    mov $1,%esi
1:  mov $8,%edx
    call .Lw_request_emit
    mov .Lw_offer_to_clear(%rip),%rdi
    movq $0,(%rdi)
    movq $0,8(%rdi)
2:  mov 8(%r12),%eax
    mov %eax,(%rbx,%r14,4)
    test %eax,%eax
    jz 9f
    call .Lw_offer_find
    test %rdi,%rdi
    jz 8f
    cmp 4(%rdi),%r14d
    jne 8f
    movl $1,12(%rdi)
    jmp 9f
8:  call .Lw_protocol
9:  pop %r14
    pop %rbx
    ret

.Lw_service_event:
    mov (%r12),%eax
    cmp .Lw_data_device(%rip),%eax
    je 1f
    cmp .Lw_primary_device(%rip),%eax
    je 2f
    cmp .Lw_text_input(%rip),%eax
    je .Lw_ime_event
    jmp .Lw_source_event
1:  test %ebp,%ebp
    jnz 11f
    xor %edi,%edi
    jmp .Lw_offer_new
11: cmp $5,%ebp
    jne 9f
    xor %edi,%edi
    jmp .Lw_offer_selection
2:  test %ebp,%ebp
    jnz 21f
    mov $1,%edi
    jmp .Lw_offer_new
21: cmp $1,%ebp
    jne .Lw_protocol
    mov $1,%edi
    jmp .Lw_offer_selection
9:  ret

# Preserve complete grapheme bytes and soft-wrap boundaries in a selection.
.Lw_extract:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov frontend_selection_lo(%rip),%eax
    xor %edx,%edx
    divl term_cols(%rip)
    mov %eax,%r12d
    mov %edx,.Lw_first_col(%rip)
    mov frontend_selection_hi(%rip),%eax
    xor %edx,%edx
    divl term_cols(%rip)
    mov %eax,.Lw_last_row(%rip)
    mov %edx,.Lw_last_col(%rip)
    lea .Lw_selection_bytes(%rip),%r15
1:  mov %r12d,%edi
    call term_view_row
    mov %rax,%r13
    mov %r12d,%edi
    call term_view_wrap_columns
    mov %eax,.Lw_row_wrap(%rip)
    mov .Lw_first_col(%rip),%ebx
    mov term_cols(%rip),%r14d
    test %eax,%eax
    jz 2f
    cmp %eax,%r14d
    cmova %eax,%r14d
2:  dec %r14d
    cmp .Lw_last_row(%rip),%r12d
    jne 21f
    mov .Lw_last_col(%rip),%eax
    cmp %eax,%r14d
    cmova %eax,%r14d
21: cmpl $0,.Lw_row_wrap(%rip)
    jne 3f
22: cmp %ebx,%r14d
    jl 4f
    imul $24,%r14,%rax
    lea (%r13,%rax),%rdi
    cmpb $0,22(%rdi)
    je 23f
    testw $0x8000,20(%rdi)
    jnz 3f
    cmpl $32,(%rdi)
    jne 3f
    cmpq $0,4(%rdi)
    jne 3f
23: dec %r14d
    jmp 22b
3:  cmp %r14d,%ebx
    jg 4f
    imul $24,%rbx,%rax
    lea (%r13,%rax),%rdi
    lea .Lw_selection_bytes+WL_CLIP_CAP(%rip),%rdx
    sub %r15,%rdx
    cmp $256,%rdx
    jb 8f
    mov %r15,%rsi
    call term_cell_utf8
    test %rax,%rax
    js 8f
    add %rax,%r15
    inc %ebx
    jmp 3b
4:  cmp .Lw_last_row(%rip),%r12d
    je 6f
    cmpl $0,.Lw_row_wrap(%rip)
    jne 5f
    lea .Lw_selection_bytes+WL_CLIP_CAP(%rip),%rax
    cmp %rax,%r15
    jae 8f
    movb $10,(%r15)
    inc %r15
5:  inc %r12d
    movl $0,.Lw_first_col(%rip)
    jmp 1b
6:  lea .Lw_selection_bytes(%rip),%rax
    sub %rax,%r15
    mov %r15d,%eax
    jmp 9f
8:  mov $-7,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Source record48: id0,kind4,ptr8,len16,mapsize20,writers24,selected28.
.Lw_source_reap: # rdi source; delete when neither selected nor writing.
    cmpl $0,24(%rdi)
    jne 9f
    cmpl $0,28(%rdi)
    jne 9f
    push %rbx
    mov %rdi,%rbx
    mov (%rbx),%edi
    test %edi,%edi
    jz 1f
    mov $1,%esi
    mov $8,%edx
    call .Lw_request_emit
1:  mov 8(%rbx),%rdi
    test %rdi,%rdi
    jz 2f
    mov 20(%rbx),%esi
    sub %esi,.Lw_source_bytes(%rip)
    mov $11,%eax
    syscall
2:  mov %rbx,%rdi
    xor %eax,%eax
    mov $6,%ecx
    rep stosq
    pop %rbx
9:  ret

.Lw_copy: # edi kind
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %edi,%r12d
    cmpl $0,.Lw_clip_external(%rip)
    jne 101f
    cmpl $0,frontend_selection_valid(%rip)
    je 8f
101: cmpl $0,.Lw_serial(%rip)
    je 8f
    lea .Lw_data_device(%rip),%rdi
    cmp $1,%r12d
    jne 1f
    lea .Lw_primary_device(%rip),%rdi
1:  cmpl $0,(%rdi)
    je 8f
    cmpl $0,.Lw_clip_external(%rip)
    je 102f
    mov .Lw_clip_external_length(%rip),%eax
    jmp 103f
102: call .Lw_extract
103: movl $0,.Lw_clip_external(%rip)
    test %rax,%rax
    js 81f
    mov %eax,%r13d
    lea .Lw_sources(%rip),%rbx
    mov $16,%ecx
2:  cmpl $0,(%rbx)
    je 3f
    add $48,%rbx
    loop 2b
    jmp 8f
3:  lea 4095(%r13),%r14d
    and $-4096,%r14d
    test %r14d,%r14d
    jnz 31f
    mov $4096,%r14d
31: mov .Lw_source_bytes(%rip),%eax
    add %r14d,%eax
    cmp $8388608,%eax
    ja 8f
    mov $9,%eax
    xor %edi,%edi
    mov %r14,%rsi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js 81f
    mov %rax,8(%rbx)
    mov %r13d,16(%rbx)
    mov %r14d,20(%rbx)
    add %r14d,.Lw_source_bytes(%rip)
    mov %r12d,4(%rbx)
    mov %rax,%rdi
    lea .Lw_selection_bytes(%rip),%rsi
    mov %r13d,%ecx
    rep movsb
    mov $10,%eax
    mov 8(%rbx),%rdi
    mov %r14,%rsi
    mov $1,%edx
    syscall
    mov $WT_DATA_SOURCE,%edi
    test %r12d,%r12d
    jz 4f
    mov $WT_PRIMARY_SOURCE,%edi
4:  call .Lw_object
    test %rax,%rax
    js 81f
    mov %eax,(%rbx)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_data_manager(%rip),%edi
    test %r12d,%r12d
    jz 41f
    mov .Lw_primary_manager(%rip),%edi
41: xor %esi,%esi
    mov $12,%edx
    call .Lw_request_emit
    mov (%rbx),%edi
    xor %esi,%esi
    lea .Lw_mime_utf8(%rip),%rdx
    call .Lw_string_request
    mov (%rbx),%edi
    xor %esi,%esi
    lea .Lw_mime_plain(%rip),%rdx
    call .Lw_string_request
    mov (%rbx),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_serial(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_data_device(%rip),%edi
    mov $1,%esi
    test %r12d,%r12d
    jz 5f
    mov .Lw_primary_device(%rip),%edi
    xor %esi,%esi
5:  mov $16,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 81f
    movl $1,28(%rbx)
    lea .Lw_current_source(%rip),%rdi
    mov (%rdi,%r12,8),%r13
    mov %rbx,(%rdi,%r12,8)
    test %r13,%r13
    jz 7f
    movl $0,28(%r13)
    mov %r13,%rdi
    call .Lw_source_reap
7:  xor %eax,%eax
    jmp 9f
8:  mov $-11,%rax
81: mov %eax,wayland_clipboard_status(%rip)
9:  movl $0,.Lw_clip_external(%rip)
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_source_event:
    push %rbx
    push %r14
    lea .Lw_sources(%rip),%rbx
    mov $16,%ecx
    mov (%r12),%eax
1:  cmp (%rbx),%eax
    je 2f
    add $48,%rbx
    loop 1b
    # A destroyed source can still have an earlier queued send. Consume and
    # close its descriptor so it cannot be mistaken for a later keymap FD.
    mov (%r12),%eax
    cmp $WL_OBJECTS,%eax
    jae 9f
    lea .Lw_types(%rip),%rdi
    movzwl (%rdi,%rax,2),%eax
    cmp $WT_DATA_SOURCE,%eax
    jne 11f
    cmp $1,%ebp
    jne 9f
    jmp 12f
11: cmp $WT_PRIMARY_SOURCE,%eax
    jne 9f
    test %ebp,%ebp
    jnz 9f
12: call .Lw_take_fd
    test %rax,%rax
    js 8f
    mov %eax,%edi
    mov $3,%eax
    syscall
    jmp 9f
2:  mov %ebp,%eax
    add 4(%rbx),%eax
    cmp $2,%eax
    je 7f
    cmp $1,%eax
    jne 9f
    call .Lw_take_fd
    test %rax,%rax
    js 8f
    mov %eax,%r14d
    lea 8(%r12),%rdi
    lea (%r12,%r13),%rsi
    call .Lw_string
    test %rax,%rax
    js 6f
    call .Lw_mime
    test %eax,%eax
    jz 6f
    lea .Lw_writers(%rip),%rdi
    mov $16,%ecx
3:  cmpq $0,8(%rdi)
    je 4f
    add $32,%rdi
    loop 3b
    jmp 6f
4:  mov %rdi,.Lw_writer_slot(%rip)
    mov $72,%eax
    mov %r14d,%edi
    mov $3,%esi
    xor %edx,%edx
    syscall
    test %rax,%rax
    js 6f
    or $0x800,%eax
    mov %eax,%edx
    mov $72,%eax
    mov %r14d,%edi
    mov $4,%esi
    syscall
    test %rax,%rax
    js 6f
    call .Lw_clock
    add $2000,%rax
    mov .Lw_writer_slot(%rip),%rdi
    mov %r14d,(%rdi)
    movl $0,4(%rdi)
    mov %rbx,8(%rdi)
    mov %rax,16(%rdi)
    incl 24(%rbx)
    movl $1,wayland_transfer_pending(%rip)
    jmp 9f
6:  mov $3,%eax
    mov %r14d,%edi
    syscall
    jmp 9f
7:  movl $0,28(%rbx)
    mov 4(%rbx),%eax
    lea .Lw_current_source(%rip),%rdi
    cmp (%rdi,%rax,8),%rbx
    jne 71f
    movq $0,(%rdi,%rax,8)
71: mov %rbx,%rdi
    call .Lw_source_reap
    jmp 9f
8:  call .Lw_protocol
9:  pop %r14
    pop %rbx
    ret

# Guard an individual pipe write against SIGPIPE without changing the PTY
# owner's signal policy or consuming a SIGPIPE that was already pending.
.Lw_pipe_write:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rsi,%r12
    mov %rdx,%r13
    mov $14,%eax
    xor %edi,%edi
    lea .Lw_sigpipe_mask(%rip),%rsi
    lea .Lw_old_mask(%rip),%rdx
    mov $8,%r10d
    syscall
    test %rax,%rax
    js 9f
    mov $127,%eax
    lea .Lw_pending_mask(%rip),%rdi
    mov $8,%esi
    syscall
    mov $1,%eax
    mov %ebx,%edi
    mov %r12,%rsi
    mov %r13,%rdx
    syscall
    mov %rax,%rbx
    cmp $-32,%rax
    jne 1f
    testq $4096,.Lw_pending_mask(%rip)
    jnz 1f
    mov $128,%eax
    lea .Lw_sigpipe_mask(%rip),%rdi
    xor %esi,%esi
    lea .Lw_zero_time(%rip),%rdx
    mov $8,%r10d
    syscall
1:  mov $14,%eax
    mov $2,%edi
    lea .Lw_old_mask(%rip),%rsi
    xor %edx,%edx
    mov $8,%r10d
    syscall
    mov %rbx,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_paste:
    push %rbx
    push %r12
    push %r13
    mov %edi,%r12d
    cmpl $0,frontend_read_only(%rip)
    jne 8f
    cmpl $0,wayland_paste_pending(%rip)
    jne 8f
    cmpl $0,.Lw_receiving(%rip)
    jne 8f
    call .Lw_cancel_receive
    lea .Lw_selected_offer(%rip),%rdi
    mov (%rdi,%r12,4),%eax
    test %eax,%eax
    jz 8f
    call .Lw_offer_find
    test %rdi,%rdi
    jz 8f
    cmpl $0,8(%rdi)
    je 8f
    mov (%rdi),%ebx
    mov 8(%rdi),%r13d
    mov $293,%eax
    lea .Lw_pipe(%rip),%rdi
    mov $0x80000,%esi
    syscall
    test %rax,%rax
    js 81f
    mov $72,%eax
    mov .Lw_pipe(%rip),%edi
    mov $4,%esi
    mov $0x800,%edx
    syscall
    test %rax,%rax
    js 7f
    lea .Lw_mime_utf8(%rip),%rsi
    cmp $3,%r13d
    je 1f
    lea .Lw_mime_plain(%rip),%rsi
    cmp $2,%r13d
    je 1f
    lea .Lw_mime_xutf8(%rip),%rsi
1:  lea .Lw_request+12(%rip),%rdi
    xor %ecx,%ecx
2:  movzbl (%rsi,%rcx),%eax
    mov %al,(%rdi,%rcx)
    inc %ecx
    test %eax,%eax
    jnz 2b
    mov %ecx,.Lw_request+8(%rip)
    add $3,%ecx
    and $-4,%ecx
    add $12,%ecx
    mov %ebx,.Lw_request(%rip)
    mov %ecx,%eax
    shl $16,%eax
    test %r12d,%r12d
    jnz 3f
    or $1,%eax
3:  mov %eax,.Lw_request+4(%rip)
    lea .Lw_request(%rip),%rdi
    mov %ecx,%esi
    mov .Lw_pipe+4(%rip),%edx
    call .Lw_emit
    test %rax,%rax
    js 7f
    mov .Lw_pipe(%rip),%eax
    mov %eax,.Lw_receive_fd(%rip)
    movl $1,.Lw_receiving(%rip)
    movl $0,.Lw_paste_length(%rip)
    call .Lw_clock
    add $2000,%rax
    mov %rax,.Lw_receive_deadline(%rip)
    movl $1,wayland_transfer_pending(%rip)
    xor %eax,%eax
    jmp 9f
7:  mov $3,%eax
    mov .Lw_pipe(%rip),%edi
    syscall
    mov $3,%eax
    mov .Lw_pipe+4(%rip),%edi
    syscall
8:  mov $-11,%rax
81: mov %eax,wayland_clipboard_status(%rip)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_cancel_receive:
    cmpl $0,.Lw_receiving(%rip)
    je 1f
    mov $3,%eax
    mov .Lw_receive_fd(%rip),%edi
    syscall
1:  movl $0,.Lw_receiving(%rip)
    movl $0,.Lw_paste_length(%rip)
    ret

.Lw_paste_ready:
    cmpl $0,.Lw_clip_api_active(%rip)
    jne .Lw_clip_api_ready
    lea .Lw_paste_bytes(%rip),%rsi
    mov %rsi,%rdi
    mov .Lw_paste_length(%rip),%ecx
    lea (%rsi,%rcx),%rdx
1:  cmp %rdx,%rsi
    jae 5f
    movzbl (%rsi),%eax
    inc %rsi
    cmp $13,%eax
    jne 2f
    mov $10,%eax
    cmp %rdx,%rsi
    jae 4f
    cmpb $10,(%rsi)
    jne 4f
    inc %rsi
    jmp 4f
2:  cmp $32,%eax
    jae 3f
    cmp $9,%eax
    je 4f
    cmp $10,%eax
    je 4f
    jmp 1b
3:  cmp $127,%eax
    je 1b
4:  mov %al,(%rdi)
    inc %rdi
    jmp 1b
5:  lea .Lw_paste_bytes(%rip),%rax
    sub %rax,%rdi
    mov %edi,.Lw_paste_length(%rip)
    movl $0,.Lw_paste_offset(%rip)
    movl $0,.Lw_paste_started(%rip)
    movl $0,.Lw_paste_bracket(%rip)
    test %edi,%edi
    jz 6f
    movl $1,wayland_paste_pending(%rip)
6:  ret

.Lw_input_drain:
    push %rbx
    push %r12
    cmpl $0,frontend_read_only(%rip)
    je 1f
    call .Lw_cancel_receive
    movl $0,.Lw_ime_queue_len(%rip)
    movl $0,.Lw_paste_length(%rip)
    movl $0,.Lw_paste_offset(%rip)
    movl $0,wayland_paste_pending(%rip)
    jmp 9f
1:  # IME commits are ordered before subsequent clipboard chunks, and are never
    # interpreted as clipboard data or wrapped in bracketed-paste markers.
    mov .Lw_ime_queue_len(%rip),%ebx
    test %ebx,%ebx
    jz 2f
    mov wayland_input_budget(%rip),%eax
    sub wayland_input_len(%rip),%eax
    sub $32,%eax
    jle 9f
    cmp %eax,%ebx
    cmova %eax,%ebx
    lea .Lw_ime_queue(%rip),%rdi
    mov %ebx,%esi
    call .Lw_append
    lea .Lw_ime_queue(%rip),%rdi
    lea (%rdi,%rbx),%rsi
    mov .Lw_ime_queue_len(%rip),%ecx
    sub %ebx,%ecx
    mov %ecx,.Lw_ime_queue_len(%rip)
    rep movsb
2:  cmpl $0,.Lw_receiving(%rip)
    jne 9f
    mov .Lw_paste_length(%rip),%eax
    cmp .Lw_paste_offset(%rip),%eax
    jbe 8f
    mov wayland_input_budget(%rip),%ebx
    sub wayland_input_len(%rip),%ebx
    sub $44,%ebx
    jle 9f
    cmpl $0,.Lw_paste_started(%rip)
    jne 3f
    movl $1,.Lw_paste_started(%rip)
    testl $64,term_modes(%rip)
    jz 3f
    movl $1,.Lw_paste_bracket(%rip)
    lea .Lw_bracket_begin(%rip),%rdi
    mov $6,%esi
    call .Lw_append
3:  mov .Lw_paste_length(%rip),%r12d
    sub .Lw_paste_offset(%rip),%r12d
    cmp %ebx,%r12d
    cmova %ebx,%r12d
    lea .Lw_paste_bytes(%rip),%rdi
    mov .Lw_paste_offset(%rip),%eax
    add %rax,%rdi
    mov %r12d,%esi
    call .Lw_append
    add %r12d,.Lw_paste_offset(%rip)
    mov .Lw_paste_offset(%rip),%eax
    cmp .Lw_paste_length(%rip),%eax
    jb 9f
    cmpl $0,.Lw_paste_bracket(%rip)
    je 4f
    lea .Lw_bracket_end(%rip),%rdi
    mov $6,%esi
    call .Lw_append
4:  movl $0,.Lw_paste_length(%rip)
    movl $0,.Lw_paste_offset(%rip)
8:  movl $0,wayland_paste_pending(%rip)
    cmpl $0,.Lw_ime_queue_len(%rip)
    je 9f
    movl $1,wayland_paste_pending(%rip)
9:  pop %r12
    pop %rbx
    ret

.Lw_service_tick:
    push %rbx
    push %r12
    push %r13
    call .Lw_clock
    mov %rax,%r12
    movl $0,wayland_transfer_pending(%rip)
    lea .Lw_writers(%rip),%rbx
    mov $16,%r13d
1:  mov 8(%rbx),%rdi
    test %rdi,%rdi
    jz 4f
    cmp 16(%rbx),%r12
    jae 3f
    mov 16(%rdi),%edx
    sub 4(%rbx),%edx
    jz 3f
    cmp $4096,%edx
    jbe 11f
    mov $4096,%edx
11: mov 8(%rdi),%rsi
    mov 4(%rbx),%eax
    add %rax,%rsi
    mov (%rbx),%edi
    call .Lw_pipe_write
    test %rax,%rax
    jg 2f
    cmp $-11,%rax
    je 21f
    cmp $-4,%rax
    je 21f
    jmp 3f
2:  add %eax,4(%rbx)
    lea 2000(%r12),%rax
    mov %rax,16(%rbx)
    mov 8(%rbx),%rdi
    mov 4(%rbx),%eax
    cmp 16(%rdi),%eax
    jae 3f
21: movl $1,wayland_transfer_pending(%rip)
    jmp 4f
3:  mov $3,%eax
    mov (%rbx),%edi
    syscall
    mov 8(%rbx),%rdi
    decl 24(%rdi)
    movq $0,8(%rbx)
    call .Lw_source_reap
4:  add $32,%rbx
    dec %r13d
    jnz 1b
    cmpl $0,.Lw_receiving(%rip)
    je 8f
    cmp .Lw_receive_deadline(%rip),%r12
    jae 7f
    mov .Lw_paste_length(%rip),%ebx
    lea .Lw_paste_bytes(%rip),%rsi
    add %rbx,%rsi
    mov $WL_CLIP_CAP+1,%edx
    sub %ebx,%edx
    cmp $65536,%edx
    jbe 5f
    mov $65536,%edx
5:  xor %eax,%eax
    mov .Lw_receive_fd(%rip),%edi
    syscall
    test %rax,%rax
    jg 6f
    jz 61f
    cmp $-11,%rax
    je 62f
    cmp $-4,%rax
    je 62f
    jmp 71f
6:  add %eax,.Lw_paste_length(%rip)
    cmpl $WL_CLIP_CAP,.Lw_paste_length(%rip)
    ja 72f
    lea 2000(%r12),%rax
    mov %rax,.Lw_receive_deadline(%rip)
    jmp 62f
61: mov $3,%eax
    mov .Lw_receive_fd(%rip),%edi
    syscall
    movl $0,.Lw_receiving(%rip)
    call .Lw_paste_ready
    jmp 8f
62: movl $1,wayland_transfer_pending(%rip)
    jmp 8f
7:  mov $-110,%eax
    jmp 71f
72: mov $-27,%eax
71: mov %eax,wayland_clipboard_status(%rip)
    call .Lw_cancel_receive
8:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_ime_commit_state:
    incl .Lw_ime_serial(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $7,%esi
    mov $8,%edx
    jmp .Lw_request_emit

.Lw_ime_sync:
    cmpl $0,.Lw_text_input(%rip)
    je 9f
    mov frontend_ui_mode(%rip),%eax
    test %eax,%eax
    jnz 101f
    cmpl $0,frontend_read_only(%rip)
    jne .Lw_ime_disable
101: mov .Lw_ime_entered(%rip),%eax
    and .Lw_focus(%rip),%eax
    test %eax,%eax
    jz .Lw_ime_disable
    cmpl $0,.Lw_ime_enabled(%rip)
    je 1f
    mov frontend_ui_mode(%rip),%eax
    cmp .Lw_ime_mode(%rip),%eax
    jne 102f
    mov frontend_context_id(%rip),%rax
    cmp .Lw_ime_context(%rip),%rax
    jne 102f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lw_ime_owner(%rip),%rax
    jne 102f
    mov frontend_context_generation(%rip),%rax
    cmp .Lw_ime_generation(%rip),%rax
    je 9f
102: call .Lw_ime_disable
1:  mov frontend_ui_mode(%rip),%eax
    mov %eax,.Lw_ime_mode(%rip)
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lw_ime_context(%rip)
    mov frontend_owner_epoch(%rip),%rax
    mov %rax,.Lw_ime_owner(%rip)
    mov frontend_context_generation(%rip),%rax
    mov %rax,.Lw_ime_generation(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $1,%esi
    mov $8,%edx
    call .Lw_request_emit
    movl $1,.Lw_request+8(%rip)
    movl $0,.Lw_request+12(%rip)
    movl $0,.Lw_request+16(%rip)
    movl $0,.Lw_request+20(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $3,%esi
    mov $24,%edx
    call .Lw_request_emit # No shell edit buffer is disclosed as surrounding text.
    movl $1,.Lw_request+8(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $4,%esi
    mov $12,%edx
    call .Lw_request_emit
    movl $0,.Lw_request+8(%rip)
    mov $13,%eax
    cmpl $0,.Lw_ime_mode(%rip)
    je 2f
    xor %eax,%eax # Normal text purpose for a local search/palette field.
2:  mov %eax,.Lw_request+12(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $5,%esi
    mov $16,%edx
    call .Lw_request_emit
    movl $1,.Lw_ime_enabled(%rip)
    call .Lw_ime_rect_compute
    call .Lw_ime_cursor_request
    call .Lw_ime_commit_state
    mov .Lw_ime_serial(%rip),%eax
    mov %eax,.Lw_ime_context_serial(%rip)
9:  ret

.Lw_ime_disable:
    cmpl $0,.Lw_ime_enabled(%rip)
    je 9f
    mov .Lw_text_input(%rip),%edi
    mov $2,%esi
    mov $8,%edx
    call .Lw_request_emit
    movl $0,.Lw_ime_enabled(%rip)
    movl $0,.Lw_ime_commit_len(%rip)
    movl $0,.Lw_ime_preedit_len(%rip)
    movl $0,.Lw_ime_invalid(%rip)
    movl $0,.Lw_ime_queue_len(%rip)
    movl $0,frontend_preedit_len(%rip)
    movb $0,frontend_preedit(%rip)
    call .Lw_ime_commit_state
    orl $WL_REDRAW,.Lw_flags(%rip)
9:  ret

.Lw_ime_rect_compute:
    push %rbx
    lea .Lw_ime_rect(%rip),%rdi
    call frontend_ui_ime_rect
    test %eax,%eax
    jnz 3f
    mov term_cursor_x(%rip),%eax
    imul frontend_cell_width(%rip),%eax
    add frontend_padding(%rip),%eax
    mov %eax,.Lw_ime_rect(%rip)
    mov term_cursor_y(%rip),%eax
    imul frontend_cell_height(%rip),%eax
    add frontend_padding(%rip),%eax
    mov %eax,.Lw_ime_rect+4(%rip)
    mov frontend_cell_width(%rip),%eax
    mov %eax,.Lw_ime_rect+8(%rip)
    mov frontend_cell_height(%rip),%eax
    mov %eax,.Lw_ime_rect+12(%rip)
    mov frontend_ime_rect_hook(%rip),%rax
    test %rax,%rax
    jz 3f
    lea .Lw_ime_rect(%rip),%rdi
    call *%rax
3:  mov frontend_preedit_begin(%rip),%esi
    test %esi,%esi
    jle 4f
    cmp frontend_preedit_len(%rip),%esi
    ja 4f
    lea frontend_preedit(%rip),%rdi
    call frontend_measure_text
    add %eax,.Lw_ime_rect(%rip)
4:  pop %rbx
    ret

.Lw_ime_cursor_request:
    mov .Lw_ime_rect(%rip),%rax
    mov %rax,.Lw_ime_cursor_x(%rip)
    mov %rax,.Lw_request+8(%rip)
    mov .Lw_ime_rect+8(%rip),%rax
    mov %rax,.Lw_ime_cursor_w(%rip)
    mov %rax,.Lw_request+16(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $6,%esi
    mov $24,%edx
    jmp .Lw_request_emit

.Lw_ime_cursor:
    cmpl $0,.Lw_ime_enabled(%rip)
    je 9f
    mov .Lw_ime_serial(%rip),%eax
    cmp .Lw_ime_acked(%rip),%eax
    jne 9f
    call .Lw_ime_rect_compute
    mov .Lw_ime_rect(%rip),%rax
    cmp .Lw_ime_cursor_x(%rip),%rax
    jne 1f
    mov .Lw_ime_rect+8(%rip),%rax
    cmp .Lw_ime_cursor_w(%rip),%rax
    je 9f
1:  movl $0,.Lw_request+8(%rip)
    mov .Lw_text_input(%rip),%edi
    mov $4,%esi
    mov $12,%edx
    call .Lw_request_emit
    call .Lw_ime_cursor_request
    call .Lw_ime_commit_state
9:  ret

# Validate bounded compositor UTF-8 while preserving protocol parser outputs.
.Lw_ime_utf8:
    push %rbx
    push %r12
    push %r13
    push %rcx
    push %rdx
    mov %rax,%r12
    lea (%rax,%rcx),%r13
    mov %rax,%rbx
1:  cmp %r13,%r12
    jae 3f
    mov %r12,%rdi
    mov %r13,%rsi
    call frontend_decode
    test %eax,%eax
    js 4f
    mov %rdi,%r12
    jmp 1b
3:  mov %rbx,%rax
    jmp 5f
4:  mov $-22,%rax
5:  pop %rdx
    pop %rcx
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lw_ime_event:
    cmp $0,%ebp
    je 1f
    cmp $1,%ebp
    je 2f
    cmp $2,%ebp
    je 3f
    cmp $3,%ebp
    je 3f
    cmp $4,%ebp
    je 4f
    cmp $5,%ebp
    je 5f
    jmp .Lw_protocol
1:  cmp $12,%r13d
    jb .Lw_protocol
    mov .Lw_surface(%rip),%eax
    cmp 8(%r12),%eax
    sete %al
    movzbl %al,%eax
    mov %eax,.Lw_ime_entered(%rip)
    jmp .Lw_ime_sync
2:  movl $0,.Lw_ime_entered(%rip)
    jmp .Lw_ime_sync
3:  lea 8(%r12),%rdi
    lea (%r12,%r13),%rsi
    call .Lw_string
    test %rax,%rax
    js .Lw_protocol
    cmp $4095,%ecx
    ja 31f
    call .Lw_ime_utf8
    test %rax,%rax
    js 31f
    mov %rax,%rsi
    lea .Lw_ime_commit(%rip),%rdi
    cmp $3,%ebp
    jne 32f
    mov %ecx,.Lw_ime_commit_len(%rip)
    jmp 33f
32: lea 8(%rdx),%rax
    lea (%r12,%r13),%rdi
    cmp %rdi,%rax
    ja .Lw_protocol
    mov (%rdx),%eax
    cmp $-1,%eax
    jl 31f
    cmp $-1,%eax
    je 320f
    cmp %ecx,%eax
    ja 31f
    je 320f
    movzbl (%rsi,%rax),%edi
    and $0xc0,%edi
    cmp $0x80,%edi
    je 31f
320: mov %eax,.Lw_ime_begin(%rip)
    mov 4(%rdx),%eax
    cmp $-1,%eax
    jl 31f
    cmp $-1,%eax
    je 321f
    cmp %ecx,%eax
    ja 31f
    je 321f
    movzbl (%rsi,%rax),%edi
    and $0xc0,%edi
    cmp $0x80,%edi
    je 31f
321: mov %eax,.Lw_ime_end(%rip)
    mov %ecx,.Lw_ime_preedit_len(%rip)
    lea .Lw_ime_preedit(%rip),%rdi
33: rep movsb
    movb $0,(%rdi)
    ret
31: movl $1,.Lw_ime_invalid(%rip)
    ret
4:  cmp $16,%r13d
    jb .Lw_protocol
    mov 8(%r12),%eax
    or 12(%r12),%eax
    jz 9f
    movl $1,.Lw_ime_invalid(%rip)
    ret
5:  cmp $12,%r13d
    jb .Lw_protocol
    # The protocol requires applying edits even for an older done serial.
    # A changed local destination resets this pending batch before delivery.
    call .Lw_ime_sync
    cmpl $0,.Lw_ime_enabled(%rip)
    je 7f
    cmpl $0,.Lw_ime_invalid(%rip)
    jne 7f
    mov frontend_ui_text@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 501f
    lea .Lw_ime_commit(%rip),%rdi
    mov .Lw_ime_commit_len(%rip),%esi
    call *%rax
    test %eax,%eax
    jnz 51f
501:
    mov .Lw_ime_queue_len(%rip),%eax
    add .Lw_ime_commit_len(%rip),%eax
    cmp $65536,%eax
    ja 8f
    lea .Lw_ime_queue(%rip),%rdi
    mov .Lw_ime_queue_len(%rip),%edx
    add %rdx,%rdi
    lea .Lw_ime_commit(%rip),%rsi
    mov .Lw_ime_commit_len(%rip),%ecx
    rep movsb
    mov %eax,.Lw_ime_queue_len(%rip)
    test %eax,%eax
    jz 51f
    movl $1,wayland_paste_pending(%rip)
51: lea .Lw_ime_preedit(%rip),%rsi
    lea frontend_preedit(%rip),%rdi
    mov .Lw_ime_preedit_len(%rip),%ecx
    mov %ecx,frontend_preedit_len(%rip)
    inc %ecx
    rep movsb
    mov .Lw_ime_begin(%rip),%eax
    mov %eax,frontend_preedit_begin(%rip)
    mov .Lw_ime_end(%rip),%eax
    mov %eax,frontend_preedit_end(%rip)
    orl $WL_REDRAW,.Lw_flags(%rip)
7:  movl $0,.Lw_ime_commit_len(%rip)
    movl $0,.Lw_ime_preedit_len(%rip)
    movl $0,.Lw_ime_invalid(%rip)
    mov .Lw_ime_serial(%rip),%eax
    cmp 8(%r12),%eax
    jne 9f
    mov %eax,.Lw_ime_acked(%rip)
    call .Lw_ime_cursor
    ret
8:  movl $1,.Lw_event_blocked(%rip)
9:  ret

.Lw_services_close:
    push %rbx
    push %r12
    call .Lw_cancel_receive
    lea .Lw_writers(%rip),%rbx
    mov $16,%r12d
1:  cmpq $0,8(%rbx)
    je 2f
    mov $3,%eax
    mov (%rbx),%edi
    syscall
2:  add $32,%rbx
    dec %r12d
    jnz 1b
    lea .Lw_sources(%rip),%rbx
    mov $16,%r12d
3:  mov 8(%rbx),%rdi
    test %rdi,%rdi
    jz 4f
    mov 20(%rbx),%esi
    mov $11,%eax
    syscall
4:  add $48,%rbx
    dec %r12d
    jnz 3b
    lea .Lw_service_reset_begin(%rip),%rdi
    lea .Lw_service_reset_end(%rip),%rcx
    sub %rdi,%rcx
    xor %eax,%eax
    rep stosb
    movl $0,wayland_paste_pending(%rip)
    movl $0,wayland_transfer_pending(%rip)
    movl $0,frontend_preedit_len(%rip)
    pop %r12
    pop %rbx
    ret

.section .rodata
.Lw_mime_utf8: .asciz "text/plain;charset=utf-8"
.Lw_mime_plain: .asciz "text/plain"
.Lw_mime_xutf8: .asciz "UTF8_STRING"
.Lw_bracket_begin: .ascii "\033[200~"
.Lw_bracket_end: .ascii "\033[201~"
.balign 8
.Lw_sigpipe_mask: .quad 4096
.Lw_zero_time: .quad 0,0
.section .bss
.balign 16
.Lw_service_reset_begin:
.Lw_data_device: .skip 4
.Lw_primary_device: .skip 4
.Lw_text_input: .skip 4
.Lw_selected_offer: .skip 8
.Lw_source_bytes: .skip 4
.Lw_receiving: .skip 4
.Lw_receive_fd: .skip 4
.Lw_paste_length: .skip 4
.Lw_paste_offset: .skip 4
.Lw_paste_started: .skip 4
.Lw_paste_bracket: .skip 4
.Lw_first_col: .skip 4
.Lw_last_col: .skip 4
.Lw_last_row: .skip 4
.Lw_row_wrap: .skip 4
.Lw_event_blocked: .skip 4
.Lw_ime_entered: .skip 4
.Lw_ime_enabled: .skip 4
.Lw_ime_serial: .skip 4
.Lw_ime_acked: .skip 4
.Lw_ime_cursor_x: .skip 4
.Lw_ime_cursor_y: .skip 4
.Lw_ime_cursor_w: .skip 4
.Lw_ime_cursor_h: .skip 4
.Lw_ime_rect: .skip 16
.Lw_ime_mode: .skip 4
.Lw_ime_context_serial: .skip 4
.balign 8
.Lw_ime_context: .skip 8
.Lw_ime_owner: .skip 8
.Lw_ime_generation: .skip 8
.Lw_ime_commit_len: .skip 4
.Lw_ime_preedit_len: .skip 4
.Lw_ime_invalid: .skip 4
.Lw_ime_begin: .skip 4
.Lw_ime_end: .skip 4
.Lw_ime_queue_len: .skip 4
.balign 8
.Lw_current_source: .skip 16
.Lw_offer_to_clear: .skip 8
.Lw_writer_slot: .skip 8
.Lw_receive_deadline: .skip 8
.Lw_offers: .skip 64*16
.Lw_sources: .skip 16*48
.Lw_writers: .skip 16*32
.Lw_service_reset_end:
.Lw_old_mask: .skip 8
.Lw_pending_mask: .skip 8
.Lw_pipe: .skip 8
.Lw_ime_commit: .skip 4096
.Lw_ime_preedit: .skip 4096
.Lw_ime_queue: .skip 65536

.weak frontend_ui_text,frontend_ui_mode
.Lw_selection_bytes: .skip WL_CLIP_CAP
.Lw_paste_bytes: .skip WL_CLIP_CAP+1
