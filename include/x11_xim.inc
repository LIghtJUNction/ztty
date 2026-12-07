# Native XIM 1.0 over the existing X11 connection. All request/reply progress
# is asynchronous. IM-server failure cancels only the IM, never the terminal.
# XIM root-window preedit/status style matches the original Linux frontend.
.section .text
.weak ct_utf8,config_key_action

.Lxim_clear:
    lea .Lxim_state_begin(%rip),%rdi
    xor %eax,%eax
    mov $(.Lxim_state_end-.Lxim_state_begin)/8,%ecx
    rep stosq
    ret

.Lxim_init:
    push %rbx
    push %r12
    call .Lxim_clear
    lea .Lxim_default_locale(%rip),%rax
    mov %rax,.Lxim_locale(%rip)
    cmpq $0,process_env(%rip)
    je 3f
    lea .Lxim_env_modifiers(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 2f
    mov %rax,%r12
    xor %ebx,%ebx
1:  cmp $1024,%ebx
    jae 9f
    cmpb $0,(%r12,%rbx)
    je 2f
    cmpl $0x3d6d6940,(%r12,%rbx) # @im=
    je 11f
    inc %ebx
    jmp 1b
11: lea 4(%r12,%rbx),%rsi
    cmpl $0x656e6f6e,(%rsi)
    jne 12f
    cmpb $0,4(%rsi)
    je 9f
    cmpb $64,4(%rsi)
    je 9f
12: lea .Lxim_server_name(%rip),%rdi
    movabs $0x3d72657672657340,%rax # @server=
    mov %rax,(%rdi)
    add $8,%rdi
    xor %ecx,%ecx
13: movzbl (%rsi,%rcx),%eax
    test %eax,%eax
    jz 14f
    cmp $64,%eax
    je 14f
    cmp $240,%ecx
    jae 9f
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 13b
14: movb $0,(%rdi,%rcx)
    test %ecx,%ecx
    jz 9f
    lea .Lxim_server_name(%rip),%rdi
    call .Latom
    test %eax,%eax
    jle 9f
    mov %eax,.Lxim_selection(%rip)
    movl $1,.Lxim_explicit(%rip)
2:  lea .Lxim_env_lc_all(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 21f
    cmpb $0,(%rax)
    jne 23f
21: lea .Lxim_env_lc_ctype(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 22f
    cmpb $0,(%rax)
    jne 23f
22: lea .Lxim_env_lang(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 3f
23: cmpb $0,(%rax)
    je 3f
    mov %rax,.Lxim_locale(%rip)
3:  lea .Lxim_atom_names(%rip),%r12
    lea .Lxim_atoms(%rip),%rbx
31: mov (%r12),%rdi
    test %rdi,%rdi
    jz 4f
    call .Latom
    test %eax,%eax
    jle 9f
    mov %eax,(%rbx)
    add $8,%r12
    add $4,%rbx
    jmp 31b
4:  # A private, unmapped InputOnly communication window avoids disturbing
    # window-manager properties or application focus while the IM connects.
    lea .Lxim_wire(%rip),%rdi
    xor %eax,%eax
    mov $40,%ecx
    rep stosb
    movl $0x00090001,.Lxim_wire(%rip)
    mov .Lrid_base(%rip),%eax
    or $7,%eax
    mov %eax,.Lxim_client(%rip)
    mov %eax,.Lxim_wire+4(%rip)
    mov .Lroot(%rip),%eax
    mov %eax,.Lxim_wire+8(%rip)
    movl $0x00010001,.Lxim_wire+16(%rip)
    movw $2,.Lxim_wire+22(%rip)
    movl $0x800,.Lxim_wire+28(%rip)
    movl $0x420000,.Lxim_wire+32(%rip)
    lea .Lxim_wire(%rip),%rdi
    mov $36,%esi
    call .Lemit
    test %eax,%eax
    js 9f
    movl $0x00040002,.Lxim_wire(%rip)
    mov .Lroot(%rip),%eax
    mov %eax,.Lxim_wire+4(%rip)
    movl $0x800,.Lxim_wire+8(%rip)
    movl $0x400000,.Lxim_wire+12(%rip)
    lea .Lxim_wire(%rip),%rdi
    mov $16,%esi
    call .Lemit
    movl $1,.Lxim_enabled(%rip)
    movl $1,.Lxim_focused(%rip)
    call .Lxim_discover
9:  pop %r12
    pop %rbx
    ret

.Lxim_deadline:
    call monotonic_ms
    add $5000,%rax
    mov %rax,.Lxim_deadline_ms(%rip)
    ret

.Lxim_query_owner:
    movl $0x00020017,.Lxim_wire(%rip)
    mov .Lxim_selection(%rip),%eax
    mov %eax,.Lxim_wire+4(%rip)
    lea .Lxim_wire(%rip),%rdi
    mov $8,%esi
    call .Lemit
    test %eax,%eax
    js .Lxim_abort
    mov .Lsequence(%rip),%ax
    mov %ax,.Lxim_query_sequence(%rip)
    movl $2,.Lxim_query_kind(%rip)
    jmp .Lxim_deadline

.Lxim_discover:
    cmpl $0,.Lxim_enabled(%rip)
    je 9f
    cmpl $0,.Lxim_query_kind(%rip)
    jne 9f
    movl $1,.Lxim_state(%rip)
    cmpl $0,.Lxim_explicit(%rip)
    jne 1f
    movl $0,.Lxim_selection(%rip)
1:  cmpl $0,.Lxim_selection(%rip)
    jne .Lxim_query_owner
    mov .Lroot(%rip),%edi
    mov .Lxim_atom_servers(%rip),%esi
    xor %edx,%edx
    mov $64,%ecx
    xor %r8d,%r8d
    call .Lxim_get_property
    movl $1,.Lxim_query_kind(%rip)
    call .Lxim_deadline
9:  ret

# GetProperty(window,atom,long_offset,long_length,delete). Reply ownership is
# tracked independently from clipboard/XKB and uses their shared X sequence.
.Lxim_get_property:
    movl $0x00060014,.Lxim_wire(%rip)
    mov %r8b,.Lxim_wire+1(%rip)
    mov %edi,.Lxim_wire+4(%rip)
    mov %esi,.Lxim_wire+8(%rip)
    movl $0,.Lxim_wire+12(%rip)
    mov %edx,.Lxim_wire+16(%rip)
    mov %ecx,.Lxim_wire+20(%rip)
    lea .Lxim_wire(%rip),%rdi
    mov $24,%esi
    call .Lemit
    test %eax,%eax
    js .Lxim_abort
    mov .Lsequence(%rip),%ax
    mov %ax,.Lxim_query_sequence(%rip)
    ret

# edi destination,esi atom,edx format,r8 payload20 -> SendEvent.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lxim_client_message:
    movl $0x000b0019,.Lxim_wire(%rip)
    mov %edi,.Lxim_wire+4(%rip)
    movl $0,.Lxim_wire+8(%rip)
    movl $33,.Lxim_wire+12(%rip)
    mov %dl,.Lxim_wire+13(%rip)
    mov %edi,.Lxim_wire+16(%rip)
    mov %esi,.Lxim_wire+20(%rip)
    lea .Lxim_wire+24(%rip),%rdi
    mov %r8,%rsi
    mov $20,%ecx
    rep movsb
    lea .Lxim_wire(%rip),%rdi
    mov $44,%esi
    jmp .Lemit

.Lxim_connect_transport:
    movl $0x00040002,.Lxim_wire(%rip)
    mov .Lxim_owner(%rip),%eax
    mov %eax,.Lxim_wire+4(%rip)
    movl $0x800,.Lxim_wire+8(%rip)
    movl $0x20000,.Lxim_wire+12(%rip)
    lea .Lxim_wire(%rip),%rdi
    mov $16,%esi
    call .Lemit
    lea .Lxim_cm(%rip),%rdi
    xor %eax,%eax
    mov $5,%ecx
    rep stosl
    mov .Lxim_client(%rip),%eax
    mov %eax,.Lxim_cm(%rip)
    mov .Lxim_owner(%rip),%edi
    mov .Lxim_atom_connect(%rip),%esi
    mov $32,%edx
    lea .Lxim_cm(%rip),%r8
    call .Lxim_client_message
    movl $2,.Lxim_state(%rip)
    jmp .Lxim_deadline

# Every outgoing IM packet fits512 bytes. e.g. FORWARD_EVENT is44 bytes.
# All six standard X transport versions use the same immutable packet.
.Lxim_send: # esi total padded packet bytes, .Lxim_out
    push %rbx
    push %r12
    push %r13
    mov %esi,%r12d
    cmp $4,%esi
    jb 8f
    cmp $512,%esi
    ja 8f
    mov .Lxim_transport_major(%rip),%eax
    cmp $1,%eax
    je 4f
    cmp $20,%esi
    jbe 1f
    cmpl $1,.Lxim_transport_minor(%rip)
    jne .Lxim_send_multi_choice
    test %eax,%eax
    jz 1f
.Lxim_send_multi_choice: cmpl $0,.Lxim_transport_minor(%rip)
    je 4f
    cmp .Lxim_transport_limit(%rip),%esi
    ja 4f
1:  xor %ebx,%ebx
11: lea .Lxim_cm(%rip),%rdi
    xor %eax,%eax
    mov $5,%ecx
    rep stosl
    mov %r12d,%r13d
    sub %ebx,%r13d
    mov $20,%eax
    cmp %eax,%r13d
    cmova %eax,%r13d
    lea .Lxim_out(%rip),%rsi
    add %rbx,%rsi
    lea .Lxim_cm(%rip),%rdi
    mov %r13d,%ecx
    rep movsb
    add %r13d,%ebx
    mov .Lxim_atom_protocol(%rip),%esi
    cmp %r12d,%ebx
    jae 12f
    mov .Lxim_atom_more(%rip),%esi
12: mov .Lxim_server(%rip),%edi
    mov $8,%edx
    lea .Lxim_cm(%rip),%r8
    call .Lxim_client_message
    test %eax,%eax
    js 9f
    cmp %r12d,%ebx
    jb 11b
    jmp 9f
4:  movl $0x00000212,.Lxim_wire(%rip) # ChangeProperty Append
    lea 24(%r12),%eax
    shr $2,%eax
    mov %ax,.Lxim_wire+2(%rip)
    mov .Lxim_server(%rip),%eax
    mov %eax,.Lxim_wire+4(%rip)
    mov .Lxim_atom_client(%rip),%eax
    mov %eax,.Lxim_wire+8(%rip)
    movl $31,.Lxim_wire+12(%rip)
    movl $8,.Lxim_wire+16(%rip)
    mov %r12d,.Lxim_wire+20(%rip)
    lea .Lxim_wire+24(%rip),%rdi
    lea .Lxim_out(%rip),%rsi
    mov %r12d,%ecx
    rep movsb
    lea .Lxim_wire(%rip),%rdi
    lea 24(%r12),%esi
    call .Lemit
    test %eax,%eax
    js 9f
    cmpl $0,.Lxim_transport_major(%rip)
    jne 9f
    lea .Lxim_cm(%rip),%rdi
    xor %eax,%eax
    mov $5,%ecx
    rep stosl
    mov %r12d,.Lxim_cm(%rip)
    mov .Lxim_atom_client(%rip),%eax
    mov %eax,.Lxim_cm+4(%rip)
    mov .Lxim_server(%rip),%edi
    mov .Lxim_atom_protocol(%rip),%esi
    mov $32,%edx
    lea .Lxim_cm(%rip),%r8
    call .Lxim_client_message
    jmp 9f
8:  mov $-22,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lxim_send_ids: # edi opcode, current IM and IC;8 bytes
    mov %edi,.Lxim_out(%rip)
    movw $1,.Lxim_out+2(%rip)
    mov .Lxim_im(%rip),%ax
    mov %ax,.Lxim_out+4(%rip)
    mov .Lxim_ic(%rip),%ax
    mov %ax,.Lxim_out+6(%rip)
    mov $8,%esi
    jmp .Lxim_send

.Lxim_send_open:
    movl $30,.Lxim_out(%rip)
    mov .Lxim_locale(%rip),%rsi
    xor %ecx,%ecx
1:  movzbl (%rsi,%rcx),%eax
    test %eax,%eax
    jz 2f
    cmp $250,%ecx
    jae .Lxim_abort
    lea .Lxim_out+5(%rip),%rdi
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 1b
2:  mov %cl,.Lxim_out+4(%rip)
    lea 8(%rcx),%eax
    and $-4,%eax
    mov %eax,%esi
    lea .Lxim_out(%rip),%rdi
    movl $0,5(%rdi,%rcx)
    sub $4,%eax
    shr $2,%eax
    mov %ax,.Lxim_out+2(%rip)
    call .Lxim_send
    movl $4,.Lxim_state(%rip)
    jmp .Lxim_deadline

.Lxim_encoding:
    movl $0x00090026,.Lxim_out(%rip)
    mov .Lxim_im(%rip),%ax
    mov %ax,.Lxim_out+4(%rip)
    movw $26,.Lxim_out+6(%rip)
    lea .Lxim_encodings(%rip),%rsi
    lea .Lxim_out+8(%rip),%rdi
    mov $26,%ecx
    rep movsb
    movq $0,.Lxim_out+34(%rip)
    mov $40,%esi
    call .Lxim_send
    movl $5,.Lxim_state(%rip)
    jmp .Lxim_deadline

.popsection # remaining optional function placement
.Lxim_snapshot_context:
    mov frontend_context_id(%rip),%rax
    mov %rax,.Lxim_context(%rip)
    mov frontend_owner_epoch(%rip),%rax
    mov %rax,.Lxim_epoch(%rip)
    mov frontend_context_generation(%rip),%rax
    mov %rax,.Lxim_generation(%rip)
    mov frontend_ui_mode(%rip),%eax
    mov %eax,.Lxim_ui_mode(%rip)
    mov frontend_read_only(%rip),%eax
    mov %eax,.Lxim_read_only(%rip)
    ret
.Lxim_context_current:
    mov frontend_context_id(%rip),%rax
    cmp .Lxim_context(%rip),%rax
    jne 8f
    mov frontend_owner_epoch(%rip),%rax
    cmp .Lxim_epoch(%rip),%rax
    jne 8f
    mov frontend_context_generation(%rip),%rax
    cmp .Lxim_generation(%rip),%rax
    jne 8f
    mov frontend_ui_mode(%rip),%eax
    cmp .Lxim_ui_mode(%rip),%eax
    jne 8f
    mov frontend_read_only(%rip),%eax
    cmp .Lxim_read_only(%rip),%eax
    jne 8f
    mov $1,%eax
    ret
8:  xor %eax,%eax
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lxim_create_ic:
    call .Lxim_snapshot_context
    movl $0x00070032,.Lxim_out(%rip)
    mov .Lxim_im(%rip),%ax
    mov %ax,.Lxim_out+4(%rip)
    movw $24,.Lxim_out+6(%rip)
    mov .Lxim_attr_style(%rip),%ax
    mov %ax,.Lxim_out+8(%rip)
    movw $4,.Lxim_out+10(%rip)
    movl $0x408,.Lxim_out+12(%rip)
    mov .Lxim_attr_client(%rip),%ax
    mov %ax,.Lxim_out+16(%rip)
    movw $4,.Lxim_out+18(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lxim_out+20(%rip)
    mov %eax,.Lxim_out+28(%rip)
    mov .Lxim_attr_focus(%rip),%ax
    mov %ax,.Lxim_out+24(%rip)
    movw $4,.Lxim_out+26(%rip)
    mov $32,%esi
    call .Lxim_send
    movl $6,.Lxim_state(%rip)
    jmp .Lxim_deadline

.popsection # remaining optional function placement
.Lxim_abort:
    movl $0,.Lxim_state(%rip)
    movl $0,.Lxim_query_kind(%rip)
    movl $0,.Lxim_server(%rip)
    movl $0,.Lxim_owner(%rip)
    movl $0,.Lxim_ic(%rip)
    movl $0,.Lxim_active(%rip)
    movl $0,.Lxim_transport_count(%rip)
    movl $0,.Lxim_transport_head(%rip)
    movl $0,.Lxim_rx_used(%rip)
    movl $0,.Lxim_waiting(%rip)
    movl $0,.Lxim_focus_sent(%rip)
    movl $0,.Lxim_trigger_on_count(%rip)
    movl $0,.Lxim_trigger_off_count(%rip)
    movl $0,.Lxim_key_count(%rip)
    movl $0,.Lxim_key_head(%rip)
    movl $0,.Lxim_sent_count(%rip)
    movl $0,.Lxim_sent_head(%rip)
    movl $0,.Lxim_input_used(%rip)
    movl $0,.Lxim_input_pos(%rip)
    movq $0,.Lxim_deadline_ms(%rip)
    ret

# One queued transport record:kind(8,32,28),atom,expected length,data20.
.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lxim_enqueue: # rdi event, eax kind
    mov .Lxim_transport_count(%rip),%ecx
    cmp $256,%ecx
    jae .Lxim_abort
    add .Lxim_transport_head(%rip),%ecx
    and $255,%ecx
    shl $5,%ecx
    lea .Lxim_transport_queue(%rip),%rdx
    add %rcx,%rdx
    mov %eax,(%rdx)
    mov 8(%rdi),%ecx
    mov %ecx,4(%rdx)
    cmp $28,%eax
    je 1f
    mov 12(%rdi),%rax
    mov %rax,8(%rdx)
    mov 20(%rdi),%rax
    mov %rax,16(%rdx)
    mov 28(%rdi),%eax
    mov %eax,24(%rdx)
1:  incl .Lxim_transport_count(%rip)
    movl $1,x11_pending(%rip)
    ret
.Lxim_pop:
    cmpl $0,.Lxim_transport_count(%rip)
    je 9f
    incl .Lxim_transport_head(%rip)
    andl $255,.Lxim_transport_head(%rip)
    decl .Lxim_transport_count(%rip)
9:  ret

# Event dispatch owns only this private communication window/server resource.
.popsection # remaining optional function placement
.Lxim_event: # event -> bool consumed
    push %rbx
    mov %rdi,%rbx
    cmpl $0,.Lxim_enabled(%rip)
    je 8f
    movzbl (%rdi),%eax
    and $127,%eax
    cmp $17,%eax
    je 4f
    cmp $28,%eax
    je 3f
    cmp $33,%eax
    jne 8f
    mov .Lxim_client(%rip),%eax
    cmp 4(%rdi),%eax
    jne 8f
    mov 8(%rdi),%eax
    cmp .Lxim_atom_connect(%rip),%eax
    je 2f
    cmp .Lxim_atom_protocol(%rip),%eax
    je 1f
    cmp .Lxim_atom_more(%rip),%eax
    jne 8f
1:  cmpl $2,.Lxim_state(%rip)
    jbe 7f
    movzbl 1(%rdi),%eax
    cmp $8,%eax
    je 11f
    cmp $32,%eax
    jne 7f
11: call .Lxim_enqueue
    # A following physical key in the same X read must observe an earlier
    # SET_EVENT_MASK/trigger reply, rather than bypassing a newly enabled IM.
    call .Lxim_transport_drain
    jmp 7f
2:  cmpl $2,.Lxim_state(%rip)
    jne 7f
    cmpb $32,1(%rdi)
    jne 6f
    mov 12(%rdi),%eax
    test %eax,%eax
    jz 6f
    mov %eax,.Lxim_server(%rip)
    mov 16(%rdi),%eax
    cmp $2,%eax
    ja 6f
    mov %eax,.Lxim_transport_major(%rip)
    mov 20(%rdi),%edx
    cmp $2,%edx
    ja 6f
    test %eax,%eax
    jz 21f
    cmp $1,%eax
    jne 20f
    test %edx,%edx
    jnz 6f
20: cmp $1,%edx
    ja 6f
21: mov %edx,.Lxim_transport_minor(%rip)
    mov 24(%rdi),%eax
    mov %eax,.Lxim_transport_limit(%rip)
    movl $0x00020001,.Lxim_out(%rip)
    movl $0x0001006c,.Lxim_out+4(%rip)
    movl $0,.Lxim_out+8(%rip)
    mov $12,%esi
    call .Lxim_send
    movl $3,.Lxim_state(%rip)
    call .Lxim_deadline
    jmp 7f
3:  mov .Lroot(%rip),%eax
    cmp 4(%rdi),%eax
    jne 31f
    mov .Lxim_atom_servers(%rip),%eax
    cmp 8(%rdi),%eax
    jne 8f
    cmpl $0,.Lxim_state(%rip)
    jne 7f
    call .Lxim_discover
    jmp 7f
31: mov .Lxim_client(%rip),%eax
    cmp 4(%rdi),%eax
    jne 8f
    cmpb $0,16(%rdi)
    jne 7f
    cmpl $0,.Lxim_transport_major(%rip)
    je 7f
    mov $28,%eax
    call .Lxim_enqueue
    call .Lxim_transport_drain
    jmp 7f
4:  mov 8(%rdi),%eax
    cmp .Lxim_server(%rip),%eax
    je 6f
    cmp .Lxim_owner(%rip),%eax
    jne 8f
6:  call .Lxim_abort
7:  mov $1,%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %rbx
    ret

.Lxim_error: # X error ->bool owned
    movzwl 2(%rdi),%eax
    cmp .Lxim_query_sequence(%rip),%ax
    jne 1f
    cmpl $0,.Lxim_query_kind(%rip)
    jne 2f
1:  mov 4(%rdi),%eax
    test %eax,%eax
    jz 8f
    cmp .Lxim_server(%rip),%eax
    je 2f
    cmp .Lxim_owner(%rip),%eax
    jne 8f
2:  call .Lxim_abort
    mov $1,%eax
    ret
8:  xor %eax,%eax
    ret

# Serial-matched X replies for discovery and transport properties. A property
# is read in16KiB chunks, so native X events never need a larger read buffer.
.Lxim_reply:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%rbx
    cmpl $0,.Lxim_query_kind(%rip)
    je 8f
    movzwl 2(%rdi),%eax
    cmp .Lxim_query_sequence(%rip),%ax
    jne 8f
    mov .Lxim_query_kind(%rip),%eax
    movl $0,.Lxim_query_kind(%rip)
    cmp $1,%eax
    je 1f
    cmp $2,%eax
    je 2f
    cmp $3,%eax
    je 3f
    jmp 7f
1:  cmpb $32,1(%rbx)
    jne 6f
    cmpl $4,8(%rbx)
    jne 6f
    mov 16(%rbx),%ecx
    test %ecx,%ecx
    jz 6f
    cmp $64,%ecx
    ja 6f
    mov 4(%rbx),%eax
    cmp %ecx,%eax
    jb 6f
    lea 32(%rbx),%rsi
    lea .Lxim_candidates(%rip),%rdi
    mov %ecx,.Lxim_candidate_count(%rip)
    movl $0,.Lxim_candidate_index(%rip)
    rep movsl
    mov .Lxim_candidates(%rip),%eax
    mov %eax,.Lxim_selection(%rip)
    call .Lxim_query_owner
    jmp 7f
2:  mov 8(%rbx),%eax
    test %eax,%eax
    jz 21f
    mov %eax,.Lxim_owner(%rip)
    call .Lxim_connect_transport
    jmp 7f
21: incl .Lxim_candidate_index(%rip)
    mov .Lxim_candidate_index(%rip),%eax
    cmp .Lxim_candidate_count(%rip),%eax
    jae 6f
    lea .Lxim_candidates(%rip),%rdi
    mov (%rdi,%rax,4),%eax
    mov %eax,.Lxim_selection(%rip)
    call .Lxim_query_owner
    jmp 7f
3:  cmpb $8,1(%rbx)
    jne 31f
    cmpl $31,8(%rbx)
    jne 6f
    mov 16(%rbx),%r12d
    cmp $16384,%r12d
    ja 6f
    mov 4(%rbx),%eax
    shl $2,%eax
    cmp %eax,%r12d
    ja 6f
    mov .Lxim_rx_used(%rip),%eax
    lea (%rax,%r12),%edx
    cmp $262144,%edx
    ja 6f
    mov %edx,.Lxim_rx_used(%rip)
    lea .Lxim_rx(%rip),%rdi
    add %rax,%rdi
    lea 32(%rbx),%rsi
    mov %r12d,%ecx
    rep movsb
    add %r12d,.Lxim_property_received(%rip)
    mov 12(%rbx),%eax
    mov %eax,.Lxim_property_after(%rip)
    cmpl $0,.Lxim_property_expected(%rip)
    je 32f
    mov .Lxim_property_received(%rip),%eax
    cmp .Lxim_property_expected(%rip),%eax
    ja 6f
    je 33f
32: cmpl $0,.Lxim_property_after(%rip)
    je 33f
    test %r12d,%r12d
    jz 6f
    test $3,%r12d
    jnz 6f
    shr $2,%r12d
    add %r12d,.Lxim_property_offset(%rip)
    call .Lxim_property_read
    jmp 7f
31: cmpb $0,1(%rbx)
    jne 6f
    cmpl $0,.Lxim_rx_used(%rip)
    jne 6f
    # PropertyNotify and a protocol ClientMessage may both advertise data.
    call .Lxim_pop
    jmp 7f
33: cmpl $0,.Lxim_property_after(%rip)
    je 34f
    shr $2,%r12d
    add %r12d,.Lxim_property_offset(%rip)
    jmp 35f
34: movl $0,.Lxim_property_offset(%rip)
35: call .Lxim_packets
    test %eax,%eax
    js 6f
    call .Lxim_pop
    jmp 7f
6:  call .Lxim_abort
7:  mov $1,%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lxim_property_read:
    mov .Lxim_property_expected(%rip),%ecx
    test %ecx,%ecx
    jz 1f
    sub .Lxim_property_received(%rip),%ecx
    add $3,%ecx
    shr $2,%ecx
    cmp $4096,%ecx
    jbe 2f
1:  mov $4096,%ecx
2:  mov .Lxim_client(%rip),%edi
    mov .Lxim_property_atom(%rip),%esi
    mov .Lxim_property_offset(%rip),%edx
    mov $1,%r8d
    call .Lxim_get_property
    movl $3,.Lxim_query_kind(%rip)
    jmp .Lxim_deadline

.Lxim_transport_drain:
    push %rbx
    push %r12
    mov $64,%r12d
1:  cmpl $0,.Lxim_transport_count(%rip)
    je 9f
    cmpl $0,.Lxim_query_kind(%rip)
    jne 9f
    cmpl $786432,.Lxim_input_used(%rip)
    ja 9f
    mov .Lxim_transport_head(%rip),%eax
    shl $5,%eax
    lea .Lxim_transport_queue(%rip),%rbx
    add %rax,%rbx
    cmpl $8,(%rbx)
    jne 3f
    mov .Lxim_rx_used(%rip),%eax
    test %eax,%eax
    jnz 11f
    movzwl 10(%rbx),%edx
    lea 4(,%rdx,4),%edx
    cmp $262144,%edx
    ja 8f
    mov %edx,.Lxim_rx_expected(%rip)
11: mov .Lxim_rx_expected(%rip),%ecx
    sub %eax,%ecx
    jbe 8f
    cmp $20,%ecx
    jbe 12f
    mov $20,%ecx
12: lea .Lxim_rx(%rip),%rdi
    add %rax,%rdi
    lea 8(%rbx),%rsi
    add %ecx,.Lxim_rx_used(%rip)
    rep movsb
    mov .Lxim_rx_used(%rip),%eax
    cmp .Lxim_rx_expected(%rip),%eax
    jne 2f
    mov 4(%rbx),%eax
    cmp .Lxim_atom_protocol(%rip),%eax
    jne 8f
    call .Lxim_packets
    test %eax,%eax
    js 8f
    jmp 21f
2:  mov 4(%rbx),%eax
    cmp .Lxim_atom_more(%rip),%eax
    jne 8f
21: call .Lxim_pop
    dec %r12d
    jnz 1b
    movl $1,x11_pending(%rip)
    jmp 9f
3:  cmpl $0,.Lxim_rx_used(%rip)
    jne 8f
    mov 4(%rbx),%eax
    xor %edx,%edx
    cmpl $28,(%rbx)
    je 31f
    mov 8(%rbx),%edx
    cmp $262144,%edx
    ja 8f
    test $3,%edx
    jnz 8f
    mov 12(%rbx),%eax
31: cmp .Lxim_property_atom(%rip),%eax
    je 32f
    movl $0,.Lxim_property_offset(%rip)
32: mov %eax,.Lxim_property_atom(%rip)
    mov %edx,.Lxim_property_expected(%rip)
    movl $0,.Lxim_property_received(%rip)
    call .Lxim_property_read
    jmp 9f
8:  call .Lxim_abort
9:  pop %r12
    pop %rbx
    ret

.pushsection .ztty.optional_text,"ax",@progbits # remaining optional function placement
.Lxim_packets:
    push %rbx
    push %r12
    push %r13
    lea .Lxim_rx(%rip),%rbx
    mov .Lxim_rx_used(%rip),%r12d
1:  test %r12d,%r12d
    jz 7f
    cmp $4,%r12d
    jb 8f
    movzwl 2(%rbx),%r13d
    lea 4(,%r13,4),%r13d
    cmp %r12d,%r13d
    ja 8f
    mov %rbx,%rdi
    mov %r13d,%esi
    call .Lxim_packet
    test %eax,%eax
    js 8f
    add %r13,%rbx
    sub %r13d,%r12d
    jmp 1b
7:  movl $0,.Lxim_rx_used(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-71,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

.Lxim_name_equal: # rdi bytes,esi length,rdx C-string
    xor %ecx,%ecx
1:  cmp %esi,%ecx
    jae 2f
    movzbl (%rdi,%rcx),%eax
    cmp (%rdx,%rcx),%al
    jne 8f
    inc %ecx
    jmp 1b
2:  cmpb $0,(%rdx,%rcx)
    jne 8f
    mov $1,%eax
    ret
8:  xor %eax,%eax
    ret

.Lxim_open_reply: # packet rbx,length r12d
    cmpl $4,.Lxim_state(%rip)
    jne .Lxim_packet_bad
    cmp $12,%r12d
    jb .Lxim_packet_bad
    movzwl 4(%rbx),%eax
    test %eax,%eax
    jz .Lxim_packet_bad
    mov %eax,.Lxim_im(%rip)
    movzwl 6(%rbx),%eax
    lea 12(%rax),%edx
    cmp %r12d,%edx
    ja .Lxim_packet_bad
    movzwl 8(%rbx,%rax),%ecx
    lea 12(%rbx,%rax),%r13
    add %edx,%ecx
    cmp %r12d,%ecx
    ja .Lxim_packet_bad
    lea (%rbx,%rcx),%r14
    movl $0,.Lxim_attributes_found(%rip)
1:  cmp %r14,%r13
    jae 7f
    lea 6(%r13),%rax
    cmp %r14,%rax
    ja .Lxim_packet_bad
    movzwl 4(%r13),%r15d
    lea 9(%r15),%eax
    and $-4,%eax
    lea (%r13,%rax),%rdx
    cmp %r14,%rdx
    ja .Lxim_packet_bad
    lea 6(%r13),%rdi
    mov %r15d,%esi
    lea .Lxim_name_style(%rip),%rdx
    call .Lxim_name_equal
    test %eax,%eax
    jz 2f
    movzwl (%r13),%eax
    mov %eax,.Lxim_attr_style(%rip)
    orl $1,.Lxim_attributes_found(%rip)
2:  lea 6(%r13),%rdi
    mov %r15d,%esi
    lea .Lxim_name_client(%rip),%rdx
    call .Lxim_name_equal
    test %eax,%eax
    jz 3f
    movzwl (%r13),%eax
    mov %eax,.Lxim_attr_client(%rip)
    orl $2,.Lxim_attributes_found(%rip)
3:  lea 6(%r13),%rdi
    mov %r15d,%esi
    lea .Lxim_name_focus(%rip),%rdx
    call .Lxim_name_equal
    test %eax,%eax
    jz 4f
    movzwl (%r13),%eax
    mov %eax,.Lxim_attr_focus(%rip)
    orl $4,.Lxim_attributes_found(%rip)
4:  lea 9(%r15),%eax
    and $-4,%eax
    add %rax,%r13
    jmp 1b
7:  cmpl $7,.Lxim_attributes_found(%rip)
    jne .Lxim_packet_bad
    call .Lxim_encoding
    jmp .Lxim_packet_ok

.Lxim_trigger_registration:
    cmp $16,%r12d
    jb .Lxim_packet_bad
    mov 8(%rbx),%eax
    cmp $768,%eax
    ja .Lxim_packet_bad
    lea 16(%rax),%edx
    cmp %r12d,%edx
    ja .Lxim_packet_bad
    mov 12(%rbx,%rax),%edx
    cmp $768,%edx
    ja .Lxim_packet_bad
    lea 16(%rax,%rdx),%ecx
    cmp %r12d,%ecx
    ja .Lxim_packet_bad
    mov %edx,%r13d
    xor %edx,%edx
    mov $12,%ecx
    div %ecx
    test %edx,%edx
    jnz .Lxim_packet_bad
    mov %eax,.Lxim_trigger_on_count(%rip)
    mov %r13d,%eax
    xor %edx,%edx
    div %ecx
    test %edx,%edx
    jnz .Lxim_packet_bad
    mov %eax,.Lxim_trigger_off_count(%rip)
    mov 8(%rbx),%ecx
    lea 12(%rbx),%rsi
    lea .Lxim_trigger_on(%rip),%rdi
    rep movsb
    add $4,%rsi
    lea .Lxim_trigger_off(%rip),%rdi
    mov %r13d,%ecx
    rep movsb
    jmp .Lxim_packet_ok

.Lxim_packet: # complete protocol packet, padded length
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %esi,%r12d
    cmpb $0,1(%rbx)
    jne .Lxim_packet_bad
    movzbl (%rbx),%eax
    cmp $2,%eax
    je .Lxim_connect_reply
    cmp $31,%eax
    je .Lxim_open_reply
    cmp $34,%eax
    je .Lxim_trigger_registration
    cmp $20,%eax
    je .Lxim_packet_bad
    cmp $8,%r12d
    jb .Lxim_packet_bad
    movzwl 4(%rbx),%edx
    cmp .Lxim_im(%rip),%edx
    jne .Lxim_packet_bad
    cmp $39,%eax
    je .Lxim_encoding_reply
    cmp $51,%eax
    je .Lxim_create_reply
    cmp $37,%eax
    je .Lxim_event_mask
    movzwl 6(%rbx),%edx
    cmp .Lxim_ic(%rip),%edx
    jne .Lxim_packet_ok # Old context messages must never enter a new pane.
    cmp $53,%eax
    je .Lxim_destroy_reply
    cmp $36,%eax
    je .Lxim_sync_reply
    cmp $61,%eax
    je .Lxim_sync_request
    cmp $62,%eax
    je .Lxim_sync_reply
    cmp $60,%eax
    je .Lxim_forward_reply
    cmp $63,%eax
    je .Lxim_commit
    # Root style has no application preedit callbacks. Unknown extension
    # messages are not interpreted as text or executable actions.
    jmp .Lxim_packet_ok
.Lxim_connect_reply:
    cmpl $3,.Lxim_state(%rip)
    jne .Lxim_packet_bad
    cmp $8,%r12d
    jb .Lxim_packet_bad
    cmpw $1,4(%rbx)
    ja .Lxim_packet_bad
    call .Lxim_send_open
    jmp .Lxim_packet_ok
.Lxim_encoding_reply:
    cmpl $5,.Lxim_state(%rip)
    jne .Lxim_packet_bad
    cmp $12,%r12d
    jb .Lxim_packet_bad
    cmpw $0,6(%rbx)
    jne .Lxim_packet_bad
    movzwl 8(%rbx),%eax
    cmp $1,%eax
    ja .Lxim_packet_bad
    mov %eax,.Lxim_encoding_index(%rip)
    call .Lxim_create_ic
    jmp .Lxim_packet_ok
.Lxim_create_reply:
    cmpl $6,.Lxim_state(%rip)
    jne .Lxim_packet_bad
    movzwl 6(%rbx),%eax
    test %eax,%eax
    jz .Lxim_packet_bad
    mov %eax,.Lxim_ic(%rip)
    movl $7,.Lxim_state(%rip)
    movl $1,.Lxim_active(%rip)
    movq $0,.Lxim_deadline_ms(%rip)
    call .Lxim_focus_sync
    jmp .Lxim_packet_ok
.Lxim_destroy_reply:
    cmpl $8,.Lxim_state(%rip)
    jne .Lxim_packet_ok
    movl $0,.Lxim_ic(%rip)
    call .Lxim_create_ic
    jmp .Lxim_packet_ok
.Lxim_event_mask:
    cmp $16,%r12d
    jb .Lxim_packet_bad
    movzwl 6(%rbx),%eax
    test %eax,%eax
    jz 1f
    cmp .Lxim_ic(%rip),%eax
    jne .Lxim_packet_ok
1:  mov 8(%rbx),%eax
    mov %eax,.Lxim_forward_mask(%rip)
    mov 12(%rbx),%eax
    mov %eax,.Lxim_sync_mask(%rip)
    jmp .Lxim_packet_ok
.Lxim_sync_request:
    mov $62,%edi
    call .Lxim_send_ids
    jmp .Lxim_packet_ok
.Lxim_sync_reply:
    movl $0,.Lxim_waiting(%rip)
    cmpl $7,.Lxim_state(%rip)
    jne .Lxim_packet_ok
    movq $0,.Lxim_deadline_ms(%rip)
    jmp .Lxim_packet_ok
.Lxim_forward_reply:
    cmp $44,%r12d
    jb .Lxim_packet_bad
    call .Lxim_context_current
    test %eax,%eax
    jz .Lxim_packet_sync
    movzbl 12(%rbx),%eax
    and $127,%eax
    sub $2,%eax
    cmp $1,%eax
    ja .Lxim_packet_bad
    lea 12(%rbx),%rdi
    call .Lxim_return_action
    mov %eax,.Lxim_bypass_action(%rip)
    movl $1,.Lxim_bypass(%rip)
    movl $1,.Lxim_capture(%rip)
    lea 12(%rbx),%rdi
    call .Lkey_event
    movl $0,.Lxim_capture(%rip)
    movl $0,.Lxim_bypass(%rip)
    jmp .Lxim_packet_sync
.Lxim_commit:
    cmp $12,%r12d
    jb .Lxim_packet_bad
    call .Lxim_context_current
    test %eax,%eax
    jz .Lxim_packet_sync
    movzwl 8(%rbx),%eax
    and $6,%eax
    cmp $2,%eax
    je 1f
    cmp $6,%eax
    je 2f
    cmp $4,%eax
    jne .Lxim_packet_bad
    cmp $16,%r12d
    jb .Lxim_packet_bad
    mov 12(%rbx),%edi
    call xkb_keysym_unicode
    mov %eax,%esi
    mov 12(%rbx),%edi
    xor %edx,%edx
    mov $1,%ecx
    lea .Lkeybytes(%rip),%r8
    mov $128,%r9d
    call frontend_key
    test %eax,%eax
    jle .Lxim_packet_sync
    mov %eax,%esi
    lea .Lkeybytes(%rip),%rdi
    call .Lxim_append
    jmp .Lxim_packet_sync
1:  movzwl 10(%rbx),%r13d
    lea 12(%rbx),%r14
    lea 12(%r13),%eax
    jmp 3f
2:  cmp $20,%r12d
    jb .Lxim_packet_bad
    movzwl 16(%rbx),%r13d
    lea 18(%rbx),%r14
    lea 18(%r13),%eax
3:  cmp %r12d,%eax
    ja .Lxim_packet_bad
    cmpl $0,.Lxim_encoding_index(%rip)
    je 4f
    mov ct_utf8@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lxim_packet_bad
    mov %r14,%rdi
    mov %r13d,%esi
    lea .Lxim_commit_text(%rip),%rdx
    mov $262144,%ecx
    call *%rax
    test %rax,%rax
    js .Lxim_packet_bad
    mov %eax,%r13d
    lea .Lxim_commit_text(%rip),%r14
    jmp 6f
4:  mov %r14,%rdi
    lea (%r14,%r13),%r15
41: cmp %r15,%rdi
    jae 6f
    mov %r15,%rsi
    call frontend_decode
    test %eax,%eax
    js .Lxim_packet_bad
    jmp 41b
6:  mov %r14,%rdi
    mov %r13d,%esi
    call frontend_ui_text
    test %eax,%eax
    jnz .Lxim_packet_sync
    cmpl $0,frontend_read_only(%rip)
    jne .Lxim_packet_sync
    mov %r14,%rdi
    mov %r13d,%esi
    call .Lxim_append
    test %eax,%eax
    js .Lxim_packet_bad
.Lxim_packet_sync:
    testb $1,8(%rbx)
    jz .Lxim_packet_ok
    mov $62,%edi
    call .Lxim_send_ids
.Lxim_packet_ok:
    xor %eax,%eax
    jmp .Lxim_packet_return
.Lxim_packet_bad:
    mov $-71,%eax
.Lxim_packet_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lxim_append: # bounded raw input staging; source never aliases queue
    push %rbx
    push %r12
    mov %rdi,%rbx
    mov %esi,%r12d
    mov .Lxim_input_used(%rip),%eax
    add %esi,%eax
    cmp $1048576,%eax
    jbe 1f
    mov .Lxim_input_pos(%rip),%eax
    test %eax,%eax
    jz 8f
    lea .Lxim_input(%rip),%rdi
    lea (%rdi,%rax),%rsi
    mov .Lxim_input_used(%rip),%ecx
    sub %eax,%ecx
    mov %ecx,.Lxim_input_used(%rip)
    rep movsb
    movl $0,.Lxim_input_pos(%rip)
    mov .Lxim_input_used(%rip),%eax
    add %r12d,%eax
    cmp $1048576,%eax
    ja 8f
1:  lea .Lxim_input(%rip),%rdi
    mov .Lxim_input_used(%rip),%eax
    add %rax,%rdi
    mov %rbx,%rsi
    mov %r12d,%ecx
    rep movsb
    add %r12d,.Lxim_input_used(%rip)
    movl $1,x11_pending(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-28,%eax
9:  pop %r12
    pop %rbx
    ret

.popsection # remaining optional function placement
.Lxim_drain_input:
    cmpl $0,frontend_read_only(%rip)
    jne 7f
    call .Lxim_context_current
    test %eax,%eax
    jz 7f
    mov .Lxim_input_used(%rip),%esi
    sub .Lxim_input_pos(%rip),%esi
    jz 7f
    mov x11_input_budget(%rip),%eax
    sub x11_input_len(%rip),%eax
    jle 9f
    cmp %eax,%esi
    cmova %eax,%esi
    mov $4096,%eax
    sub x11_input_len(%rip),%eax
    cmp %eax,%esi
    cmova %eax,%esi
    test %esi,%esi
    jz 9f
    lea .Lxim_input(%rip),%rdi
    mov .Lxim_input_pos(%rip),%eax
    add %rax,%rdi
    add %esi,.Lxim_input_pos(%rip)
    call .Lappend
    mov .Lxim_input_pos(%rip),%eax
    cmp .Lxim_input_used(%rip),%eax
    jne 9f
7:  movl $0,.Lxim_input_pos(%rip)
    movl $0,.Lxim_input_used(%rip)
9:  ret

.Lxim_focus_sync:
    cmpl $7,.Lxim_state(%rip)
    jne 9f
    mov .Lxim_focused(%rip),%eax
    cmpl $0,frontend_ui_mode(%rip)
    jne 1f
    cmpl $0,frontend_read_only(%rip)
    je 1f
    xor %eax,%eax
1:  cmp .Lxim_focus_sent(%rip),%eax
    je 9f
    mov %eax,.Lxim_focus_sent(%rip)
    mov $58,%edi
    test %eax,%eax
    jnz 2f
    mov $59,%edi
2:  call .Lxim_send_ids
9:  ret
.Lxim_focus_event: # edi X event type9/10
    xor %eax,%eax
    cmp $9,%edi
    sete %al
    mov %eax,.Lxim_focused(%rip)
    jmp .Lxim_focus_sync

.Lxim_filter: # rdi raw X key,esi keysym,edx canonical mods,ecx action ->bool
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi,%rbx
    mov %esi,%r12d
    mov %edx,%r13d
    mov %ecx,%r14d
    cmpl $0,.Lxim_bypass(%rip)
    jne 8f
    cmpl $7,.Lxim_state(%rip)
    jne 8f
    cmpl $0,frontend_ui_mode(%rip)
    jne 1f
    cmpl $0,frontend_read_only(%rip)
    jne 8f
    call frontend_scene_has_focus
    test %eax,%eax
    jnz 8f
1:  call .Lxim_context_current
    test %eax,%eax
    jz 8f
    mov config_key_action@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 2f
    mov %r12d,%edi
    movzwl 28(%rbx),%esi
    and $77,%esi # Shift,Control,Mod1,Mod4; lock/group never alter shortcuts.
    call *%rax
    test %eax,%eax
    jnz 8f
2:  # Registered dynamic triggers toggle conversion before ordinary forwards.
    cmpl $0,.Lxim_transport_count(%rip)
    jne 31f
    cmpl $3,.Lxim_query_kind(%rip)
    je 31f
    test %r14d,%r14d
    jz 3f
    mov .Lxim_trigger_on_count(%rip),%ecx
    lea .Lxim_trigger_on(%rip),%rdi
    xor %r8d,%r8d
    testl $1,.Lxim_forward_mask(%rip)
    jz 21f
    mov .Lxim_trigger_off_count(%rip),%ecx
    lea .Lxim_trigger_off(%rip),%rdi
    mov $1,%r8d
21: xor %edx,%edx
22: cmp %ecx,%edx
    jae 3f
    cmp (%rdi),%r12d
    jne 23f
    movzwl 28(%rbx),%eax
    and 8(%rdi),%eax
    cmp 4(%rdi),%eax
    je 24f
23: add $12,%rdi
    inc %edx
    jmp 22b
24: movl $0x00040023,.Lxim_out(%rip)
    mov .Lxim_im(%rip),%ax
    mov %ax,.Lxim_out+4(%rip)
    mov .Lxim_ic(%rip),%ax
    mov %ax,.Lxim_out+6(%rip)
    mov %r8d,.Lxim_out+8(%rip)
    mov %edx,.Lxim_out+12(%rip)
    movl $0x62804f,.Lxim_out+16(%rip)
    mov $20,%esi
    call .Lxim_send
    movl $1,.Lxim_waiting(%rip)
    call .Lxim_deadline
    jmp 7f
3:  movzbl (%rbx),%ecx
    and $127,%ecx
    sub $2,%ecx
    mov $1,%eax
    shl %cl,%eax
    test .Lxim_forward_mask(%rip),%eax
    jz 8f
31:
    mov .Lxim_key_count(%rip),%eax
    cmp $512,%eax
    jae 8f # Event loop reserves slots before accepting another physical key.
    add .Lxim_key_head(%rip),%eax
    and $511,%eax
    shl $5,%eax
    lea .Lxim_keys(%rip),%rdi
    add %rax,%rdi
    mov %rbx,%rsi
    mov $4,%ecx
    rep movsq
    lea 1(%r14),%eax
    mov %al,-1(%rdi) # Internal copy's unused X padding retains press/repeat/release.
    incl .Lxim_key_count(%rip)
    call .Lxim_send_keys
7:  mov $1,%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lxim_send_keys:
    push %rbx
    push %r12
    mov $64,%r12d
1:  cmpl $7,.Lxim_state(%rip)
    jne 9f
    cmpl $0,.Lxim_transport_count(%rip)
    jne 9f
    cmpl $3,.Lxim_query_kind(%rip)
    je 9f
    cmpl $0,.Lxim_waiting(%rip)
    jne 9f
    cmpl $0,.Lxim_key_count(%rip)
    je 9f
    mov .Lxim_key_head(%rip),%eax
    shl $5,%eax
    lea .Lxim_keys(%rip),%rbx
    add %rax,%rbx
    movzbl (%rbx),%ecx
    and $127,%ecx
    sub $2,%ecx
    mov $1,%eax
    shl %cl,%eax
    test .Lxim_forward_mask(%rip),%eax
    jz 3f
    movl $0x000a003c,.Lxim_out(%rip)
    mov .Lxim_im(%rip),%dx
    mov %dx,.Lxim_out+4(%rip)
    mov .Lxim_ic(%rip),%dx
    mov %dx,.Lxim_out+6(%rip)
    movl $2,.Lxim_out+8(%rip)
    test .Lxim_sync_mask(%rip),%eax
    jz 2f
    orw $1,.Lxim_out+8(%rip)
    movl $1,.Lxim_waiting(%rip)
    call .Lxim_deadline
2:  lea .Lxim_out+12(%rip),%rdi
    mov %rbx,%rsi
    mov $4,%ecx
    rep movsq
    movb $0,.Lxim_out+43(%rip)
    mov %rbx,%rdi
    call .Lxim_record_key
    mov $44,%esi
    call .Lxim_send
    test %eax,%eax
    js 8f
    jmp 4f
3:  movl $1,.Lxim_bypass(%rip)
    movzbl 31(%rbx),%eax
    dec %eax
    mov %eax,.Lxim_bypass_action(%rip)
    movl $1,.Lxim_capture(%rip)
    mov %rbx,%rdi
    call .Lkey_event
    movl $0,.Lxim_capture(%rip)
    movl $0,.Lxim_bypass(%rip)
4:  incl .Lxim_key_head(%rip)
    andl $511,.Lxim_key_head(%rip)
    decl .Lxim_key_count(%rip)
    dec %r12d
    jnz 1b
    movl $1,x11_pending(%rip)
    jmp 9f
8:  call .Lxim_abort
9:  pop %r12
    pop %rbx
    ret

# A forwarded event is translated only once as a physical key. Remember its
# action in a bounded ring; a server's unhandled-event reply reuses that action
# without mutating the current hardware-down state (which may already differ).
.Lxim_record_key:
    mov .Lxim_sent_head(%rip),%eax
    mov %eax,%ecx
    shl $4,%ecx
    lea .Lxim_sent_keys(%rip),%rdx
    add %rcx,%rdx
    movzwl (%rdi),%ecx
    and $0xff7f,%ecx
    mov %ecx,(%rdx)
    mov 4(%rdi),%ecx
    mov %ecx,4(%rdx)
    movzbl 31(%rdi),%ecx
    dec %ecx
    mov %ecx,8(%rdx)
    movl $1,12(%rdx)
    inc %eax
    and $511,%eax
    mov %eax,.Lxim_sent_head(%rip)
    cmpl $512,.Lxim_sent_count(%rip)
    jae 1f
    incl .Lxim_sent_count(%rip)
1:  ret
.Lxim_return_action:
    movzwl (%rdi),%r8d
    and $0xff7f,%r8d
    mov 4(%rdi),%r9d
    mov .Lxim_sent_count(%rip),%ecx
    mov .Lxim_sent_head(%rip),%edx
1:  test %ecx,%ecx
    jz 3f
    dec %edx
    and $511,%edx
    mov %edx,%eax
    shl $4,%eax
    lea .Lxim_sent_keys(%rip),%r10
    add %rax,%r10
    cmpl $0,12(%r10)
    je 2f
    cmp (%r10),%r8d
    jne 2f
    cmp 4(%r10),%r9d
    jne 2f
    movl $0,12(%r10)
    mov 8(%r10),%eax
    ret
2:  dec %ecx
    jmp 1b
3:  xor %eax,%eax
    and $127,%r8d
    cmp $2,%r8d
    sete %al
    ret

.Lxim_tick:
    cmpl $0,.Lxim_enabled(%rip)
    je 9f
    cmpl $7,.Lxim_state(%rip)
    jne 2f
    call .Lxim_context_current
    test %eax,%eax
    jnz 1f
    movl $0,.Lxim_key_count(%rip)
    movl $0,.Lxim_key_head(%rip)
    movl $0,.Lxim_sent_count(%rip)
    movl $0,.Lxim_sent_head(%rip)
    movl $0,.Lxim_input_pos(%rip)
    movl $0,.Lxim_input_used(%rip)
    movl $0,.Lxim_waiting(%rip)
    movl $0,.Lxim_focus_sent(%rip)
    mov $52,%edi
    call .Lxim_send_ids
    movl $8,.Lxim_state(%rip)
    call .Lxim_deadline
    jmp 2f
1:  call .Lxim_focus_sync
2:  cmpl $7,.Lxim_state(%rip)
    jne 201f
    mov .Lxim_query_kind(%rip),%eax
    or .Lxim_waiting(%rip),%eax
    jnz 201f
    movq $0,.Lxim_deadline_ms(%rip)
201: cmpq $0,.Lxim_deadline_ms(%rip)
    je 3f
    call monotonic_ms
    cmp .Lxim_deadline_ms(%rip),%rax
    jb 3f
    cmpl $0,.Lxim_active(%rip)
    je 21f
    lea .Lxim_timeout_notice(%rip),%rdi
    call frontend_ui_status
21: call .Lxim_abort
3:  call .Lxim_transport_drain
    call .Lxim_send_keys
    call .Lxim_drain_input
    mov $100,%edx
    cmpq $0,.Lxim_deadline_ms(%rip)
    jne 5f
    mov .Lxim_input_used(%rip),%eax
    sub .Lxim_input_pos(%rip),%eax
    or .Lxim_transport_count(%rip),%eax
    or .Lxim_key_count(%rip),%eax
    jz 9f
    mov $10,%edx
    movl $1,x11_pending(%rip)
5:  mov x11_tick_ms(%rip),%eax
    test %eax,%eax
    jz 6f
    cmp %edx,%eax
    jbe 9f
6:  mov %edx,x11_tick_ms(%rip)
9:  ret

.section .rodata
.Lxim_env_modifiers: .asciz "XMODIFIERS"
.Lxim_env_lc_all: .asciz "LC_ALL"
.Lxim_env_lc_ctype: .asciz "LC_CTYPE"
.Lxim_env_lang: .asciz "LANG"
.Lxim_default_locale: .asciz "C.UTF-8"
.Lxim_servers_name: .asciz "XIM_SERVERS"
.Lxim_connect_name: .asciz "_XIM_XCONNECT"
.Lxim_protocol_name: .asciz "_XIM_PROTOCOL"
.Lxim_more_name: .asciz "_XIM_MOREDATA"
.Lxim_client_name: .asciz "_client_ztty"
.Lxim_name_style: .asciz "inputStyle"
.Lxim_name_client: .asciz "clientWindow"
.Lxim_name_focus: .asciz "focusWindow"
.Lxim_timeout_notice: .asciz "Input method timed out; ordinary keyboard input restored"
.Lxim_encodings: .byte 11
    .ascii "UTF8_STRING"
    .byte 13
    .ascii "COMPOUND_TEXT"
.balign 8
.Lxim_atom_names: .quad .Lxim_servers_name,.Lxim_connect_name,.Lxim_protocol_name,.Lxim_more_name,.Lxim_client_name,0
.section .bss
.balign 8
.Lxim_state_begin:
.Lxim_state: .skip 4
.Lxim_enabled: .skip 4
.Lxim_active: .skip 4
.Lxim_client: .skip 4
.Lxim_server: .skip 4
.Lxim_owner: .skip 4
.Lxim_selection: .skip 4
.Lxim_explicit: .skip 4
.Lxim_candidate_count: .skip 4
.Lxim_candidate_index: .skip 4
.Lxim_candidates: .skip 256
.Lxim_atoms:
.Lxim_atom_servers: .skip 4
.Lxim_atom_connect: .skip 4
.Lxim_atom_protocol: .skip 4
.Lxim_atom_more: .skip 4
.Lxim_atom_client: .skip 4
.Lxim_transport_major: .skip 4
.Lxim_transport_minor: .skip 4
.Lxim_transport_limit: .skip 4
.Lxim_transport_head: .skip 4
.Lxim_transport_count: .skip 4
.Lxim_query_kind: .skip 4
.Lxim_query_sequence: .skip 4
.Lxim_property_atom: .skip 4
.Lxim_property_offset: .skip 4
.Lxim_property_expected: .skip 4
.Lxim_property_received: .skip 4
.Lxim_property_after: .skip 4
.Lxim_rx_used: .skip 4
.Lxim_rx_expected: .skip 4
.Lxim_im: .skip 4
.Lxim_ic: .skip 4
.Lxim_encoding_index: .skip 4
.Lxim_attr_style: .skip 4
.Lxim_attr_client: .skip 4
.Lxim_attr_focus: .skip 4
.Lxim_attributes_found: .skip 4
.Lxim_forward_mask: .skip 4
.Lxim_sync_mask: .skip 4
.Lxim_waiting: .skip 4
.Lxim_bypass: .skip 4
.Lxim_bypass_action: .skip 4
.Lxim_capture: .skip 4
.Lxim_focused: .skip 4
.Lxim_focus_sent: .skip 4
.Lxim_key_count: .skip 4
.Lxim_key_head: .skip 4
.Lxim_sent_count: .skip 4
.Lxim_sent_head: .skip 4
.Lxim_input_used: .skip 4
.Lxim_input_pos: .skip 4
.Lxim_trigger_on_count: .skip 4
.Lxim_trigger_off_count: .skip 4
.Lxim_ui_mode: .skip 4
.Lxim_read_only: .skip 4
.balign 8
.Lxim_deadline_ms: .skip 8
.Lxim_locale: .skip 8
.Lxim_context: .skip 8
.Lxim_epoch: .skip 8
.Lxim_generation: .skip 8
.Lxim_server_name: .skip 256
.balign 8
.Lxim_state_end:
.Lxim_cm: .skip 24
.Lxim_out: .skip 512
.Lxim_wire: .skip 1024
.Lxim_transport_queue: .skip 8192
.Lxim_keys: .skip 16384
.Lxim_sent_keys: .skip 8192
.Lxim_trigger_on: .skip 768
.Lxim_trigger_off: .skip 768
.Lxim_rx: .skip 262144
.Lxim_commit_text: .skip 262144
.Lxim_input: .skip 1048576
