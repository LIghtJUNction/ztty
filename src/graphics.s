# Bounded Kitty/Sixel image scenes. Wire parsing, allocations and composition
# use only assembly/Linux syscalls; no image or display libraries are linked.
.include "graphics.inc"
.section .text
.global term_graphics_begin,term_graphics_data,term_graphics_end,term_graphics_event
.global gfx_paint,gfx_dump_json,graphics_next_deadline
.global graphics_checkpoint_write,graphics_checkpoint_read
.global gfx_images,gfx_placements,gfx_revision,gfx_scenes,gfx_cmd,gfx_seen
.global gfx_scene,gfx_map,gfx_abort,gfx_reply,gfx_decimal,gfx_base64
.global gfx_decoded,gfx_resolved_id,gfx_next_id,gfx_generation
.global gfx_ok,gfx_invalid,gfx_large,gfx_space,gfx_missing,gfx_unsupported,gfx_bad_file
.global gfx_command,gfx_free_decoded
.global gfx_release_control,gfx_control,gfx_control_length,gfx_control_kind,gfx_control_error
.weak term_ui_apply
.global term_ui_cancel_pending

term_ui_cancel_pending:
    cmpl $1,gfx_control_kind(%rip)
    jne 1f
    sub $8,%rsp
    call term_string_flush
    add $8,%rsp
    mov gfx_control(%rip),%rax
    test %rax,%rax
    jz 1f
    cmpq $0,gfx_control_length(%rip)
    je 1f
    cmpb $'Z',(%rax)
    jne 1f
    movl $1,gfx_control_error(%rip)
1:  ret

.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
term_graphics_begin:
    push %rbx
    mov %edi,%ebx
    call gfx_release_control
    mov %ebx,gfx_control_kind(%rip)
    movq $0,gfx_control_length(%rip)
    movl $0,gfx_control_error(%rip)
    pop %rbx
    ret
term_graphics_data:
    cmpl $0,gfx_control_error(%rip)
    jne .Lg_data_return
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %rsi,%r13
    mov gfx_control_length(%rip),%rbx
    add %rsi,%rbx
    jc .Lg_data_bad
    cmp $G_MAX_CONTROL,%rbx
    ja .Lg_data_bad
    mov gfx_control(%rip),%rax
    test %rax,%rax
    jnz .Lg_data_copy
    mov $G_MAX_CONTROL,%rsi
    call gfx_map
    test %rax,%rax
    js .Lg_data_bad
    mov %rax,gfx_control(%rip)
.Lg_data_copy:
    add gfx_control_length(%rip),%rax
    mov %rax,%rdi
    mov %r12,%rsi
    mov %r13,%rcx
    rep movsb
    mov %rbx,gfx_control_length(%rip)
    jmp .Lg_data_done
.Lg_data_bad:
    movl $1,gfx_control_error(%rip)
.Lg_data_done:
    pop %r13
    pop %r12
    pop %rbx
.Lg_data_return:
    ret
term_graphics_end:
    push %rbx
    test %edi,%edi
    jnz .Lg_end_cancel
    cmpl $0,gfx_control_error(%rip)
    jne .Lg_end_cancel
    mov gfx_control(%rip),%rdi
    mov gfx_control_length(%rip),%rsi
    test %rsi,%rsi
    jz .Lg_end_done
    cmpl $1,gfx_control_kind(%rip)
    je .Lg_end_kitty
    cmpl $2,gfx_control_kind(%rip)
    jne .Lg_end_done
    call gfx_sixel
    jmp .Lg_end_done
.Lg_end_kitty:
    cmp $6,%rsi
    jb 1f
    cmpl $0x3b49555a,(%rdi)
    jne 1f
    cmpw $0x3b31,4(%rdi)
    jne .Lg_end_done
    mov term_ui_apply@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz .Lg_end_done
    add $6,%rdi
    sub $6,%rsi
    call *%rax
    jmp .Lg_end_done
1:
    cmpb $'G',(%rdi)
    jne .Lg_end_done
    call gfx_parse
    test %eax,%eax
    js .Lg_end_cancel
    call gfx_command
    jmp .Lg_end_done
.Lg_end_cancel:
    # A cancelled UI or unknown APC must not abort an interleaved Kitty upload.
    cmpl $1,gfx_control_kind(%rip)
    jne 1f
    mov gfx_control(%rip),%rax
    test %rax,%rax
    jz .Lg_end_done
    cmpq $0,gfx_control_length(%rip)
    je .Lg_end_done
    cmpb $'G',(%rax)
    jne .Lg_end_done
1:
    call gfx_scene
    mov %rax,%rdi
    call gfx_abort
.Lg_end_done:
    call gfx_release_control
    pop %rbx
    ret
.popsection # optional function placement
gfx_release_control:
    mov gfx_control(%rip),%rdi
    test %rdi,%rdi
    jz 1f
    mov $G_MAX_CONTROL,%esi
    mov $11,%eax
    syscall
    movq $0,gfx_control(%rip)
1:  movq $0,gfx_control_length(%rip)
    movl $0,gfx_control_kind(%rip)
    movl $0,gfx_control_error(%rip)
    ret
gfx_map:
    xor %edi,%edi
    mov $3,%edx
    mov $0x22,%r10d
    mov $-1,%r8
    xor %r9d,%r9d
    mov $9,%eax
    syscall
    ret
gfx_scene:
    mov term_alt_active(%rip),%eax
    and $1,%eax
    imul $G_SCENE_SIZE,%rax,%rax
    lea gfx_scenes(%rip),%rdx
    add %rdx,%rax
    ret
# Free a scene's in-progress transfer, keeping decoded images unchanged.
gfx_abort:
    push %rbx
    mov %rdi,%rbx
    mov G_SCENE_PENDING(%rbx),%rdi
    test %rdi,%rdi
    jnz .Lgfx_abort_release
    # An empty transfer already satisfies the postcondition. Avoid privately
    # writing the shared zero page when a text-only terminal resets.
    cmpq $0,G_SCENE_PENDING_LEN(%rbx)
    je .Lgfx_abort_done
    jmp 1f
.Lgfx_abort_release:
    mov $G_MAX_TRANSFER,%esi
    mov $11,%eax
    syscall
1:  movq $0,G_SCENE_PENDING(%rbx)
    movq $0,G_SCENE_PENDING_LEN(%rbx)
.Lgfx_abort_done:
    pop %rbx
    ret

# Parse the bounded control header; retain only validated scalar fields.
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_parse:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    cmpb $'G',(%rdi)
    jne .Lg_parse_bad
    mov %rdi,%r12
    add %rsi,%rdi
    mov %rdi,%r13
    inc %r12
    mov %r12,%r14
    lea gfx_cmd(%rip),%rdi
    xor %eax,%eax
    mov $80,%ecx
    rep stosq
    movl $0,gfx_unknown(%rip)
    movl $'t',gfx_cmd+4*97(%rip)
    movl $'d',gfx_cmd+4*116(%rip)
    movl $32,gfx_cmd+4*102(%rip)
    movl $'a',gfx_cmd+4*100(%rip)
    movl $1,gfx_continuation(%rip)
    cmp %r13,%r12
    jae .Lg_header_empty
    cmpb $';',(%r12)
    je .Lg_header_empty
.Lg_header_field:
    mov %r12,%rax
    sub %r14,%rax
    cmp $511,%rax
    ja .Lg_parse_bad
    cmp %r13,%r12
    jae .Lg_header_done
    movzbl (%r12),%ebx
    cmp $';',%ebx
    je .Lg_header_done
    cmp $',',%ebx
    jne 1f
    inc %r12
    jmp .Lg_header_field
1:  mov %ebx,%eax
    or $32,%eax
    sub $'a',%eax
    cmp $25,%eax
    ja .Lg_parse_bad
    lea gfx_seen(%rip),%rdi
    cmpb $0,(%rdi,%rbx)
    jne .Lg_parse_bad
    movb $1,(%rdi,%rbx)
    inc %r12
    cmp %r13,%r12
    jae .Lg_parse_bad
    cmpb $'=',(%r12)
    jne .Lg_parse_bad
    inc %r12
    cmp %r13,%r12
    jae .Lg_parse_bad
    cmp $'a',%ebx
    je .Lg_header_character
    cmp $'e',%ebx
    je .Lg_header_character
    cmp $'t',%ebx
    je .Lg_header_character
    cmp $'o',%ebx
    je .Lg_header_character
    cmp $'d',%ebx
    je .Lg_header_character
    xor %r15d,%r15d
    cmpb $'-',(%r12)
    jne .Lg_header_unsigned
    cmp $'z',%ebx
    je 2f
    cmp $'H',%ebx
    je 2f
    cmp $'V',%ebx
    jne .Lg_parse_bad
2:  inc %r12
    mov $1,%r15d
.Lg_header_unsigned:
    xor %eax,%eax
    xor %r9d,%r9d
.Lg_header_digits:
    cmp %r13,%r12
    jae .Lg_header_number_end
    movzbl (%r12),%edx
    sub $'0',%edx
    cmp $9,%edx
    ja .Lg_header_number_end
    imul $10,%rax,%rax
    add %rdx,%rax
    mov $0xffffffff,%edx
    cmp %rdx,%rax
    ja .Lg_parse_bad
    inc %r12
    inc %r9d
    jmp .Lg_header_digits
.Lg_header_number_end:
    test %r9d,%r9d
    jz .Lg_parse_bad
    test %r15d,%r15d
    jnz 21f
    cmp $'z',%ebx
    je 20f
    cmp $'H',%ebx
    je 20f
    cmp $'V',%ebx
    jne .Lg_header_value
20: cmp $0x7fffffff,%rax
    ja .Lg_parse_bad
    jmp .Lg_header_value
21:
    mov $0x80000000,%edx
    cmp %rdx,%rax
    ja .Lg_parse_bad
    neg %eax
    jmp .Lg_header_value
.Lg_header_character:
    movzbl (%r12),%eax
    cmp $'-',%eax
    je 31f
    cmp $'0',%eax
    jb .Lg_parse_bad
    cmp $'9',%eax
    jbe 31f
    mov %eax,%edx
    or $32,%edx
    sub $'a',%edx
    cmp $25,%edx
    ja .Lg_parse_bad
31:
    inc %r12
.Lg_header_value:
    lea gfx_cmd(%rip),%rdi
    mov %eax,(%rdi,%rbx,4)
    lea gfx_known_keys(%rip),%rdi
22: movzbl (%rdi),%eax
    test %eax,%eax
    jz 23f
    inc %rdi
    cmp %ebx,%eax
    jne 22b
    jmp 24f
23: movl $1,gfx_unknown(%rip)
24:
    cmp $'m',%ebx
    je 3f
    cmp $'q',%ebx
    je 3f
    cmp $'a',%ebx
    je 3f
    movl $0,gfx_continuation(%rip)
3:  cmp %r13,%r12
    jae .Lg_header_done
    cmpb $';',(%r12)
    je .Lg_header_done
    cmpb $',',(%r12)
    jne .Lg_parse_bad
    inc %r12
    jmp .Lg_header_field
.Lg_header_empty:
    movl $0,gfx_continuation(%rip)
.Lg_header_done:
    mov %r12,%rax
    sub %r14,%rax
    cmp $511,%rax
    ja .Lg_parse_bad
    cmp %r13,%r12
    jae 4f
    inc %r12
4:  mov %r12,gfx_payload(%rip)
    sub %r12,%r13
    mov %r13,gfx_payload_len(%rip)
    cmpl $1,gfx_cmd+4*109(%rip)
    ja .Lg_parse_bad
    cmpl $2,gfx_cmd+4*113(%rip)
    ja .Lg_parse_bad
    mov gfx_cmd+4*105(%rip),%eax
    mov %eax,gfx_resolved_id(%rip)
    xor %eax,%eax
    jmp .Lg_parse_done
.Lg_parse_bad:
    mov $-22,%eax
.Lg_parse_done:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Strict base64, including unpadded final groups. Nonfinal chunks need full
# unpadded groups. rdi=source,rsi=len,rdx=out,rcx=capacity,r8=nonfinal.
gfx_base64:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    lea (%rdi,%rsi),%r13
    mov %rdx,%r14
    lea (%rdx,%rcx),%r15
    mov %rdx,%rbx
    xor %r9d,%r9d
    xor %r10d,%r10d
    xor %r11d,%r11d
.Lb64_next:
    cmp %r13,%r12
    jae .Lb64_end
    movzbl (%r12),%eax
    inc %r12
    cmp $'=',%eax
    je .Lb64_pad
    test %r11d,%r11d
    jnz .Lb64_bad
    cmp $'A',%eax
    jb .Lb64_symbols
    cmp $'Z',%eax
    ja .Lb64_lower
    sub $'A',%eax
    jmp .Lb64_value
.Lb64_lower:
    cmp $'a',%eax
    jb .Lb64_bad
    cmp $'z',%eax
    ja .Lb64_bad
    sub $'a'-26,%eax
    jmp .Lb64_value
.Lb64_symbols:
    cmp $'0',%eax
    jb .Lb64_plus
    cmp $'9',%eax
    ja .Lb64_bad
    add $52-'0',%eax
    jmp .Lb64_value
.Lb64_plus:
    cmp $'+',%eax
    jne .Lb64_slash
    mov $62,%eax
    jmp .Lb64_value
.Lb64_slash:
    cmp $'/',%eax
    jne .Lb64_bad
    mov $63,%eax
.Lb64_value:
    shl $6,%r9d
    or %eax,%r9d
    add $6,%r10d
    cmp $8,%r10d
    jb .Lb64_next
    sub $8,%r10d
    mov %r9d,%eax
    mov %r10d,%ecx
    shr %cl,%eax
    cmp %r15,%r14
    jae .Lb64_bad
    mov %al,(%r14)
    inc %r14
    mov $1,%eax
    shl %cl,%eax
    dec %eax
    and %eax,%r9d
    jmp .Lb64_next
.Lb64_pad:
    test %r8d,%r8d
    jnz .Lb64_bad
    inc %r11d
    cmp $2,%r11d
    ja .Lb64_bad
    jmp .Lb64_next
.Lb64_end:
    cmp $6,%r10d
    je .Lb64_bad
    test %r9d,%r9d
    jnz .Lb64_bad
    test %r8d,%r8d
    jz .Lb64_final
    test %r10d,%r10d
    jnz .Lb64_bad
.Lb64_final:
    test %r11d,%r11d
    jz .Lb64_ok
    cmp $4,%r10d
    jne 1f
    cmp $2,%r11d
    jne .Lb64_bad
    jmp .Lb64_ok
1:  cmp $2,%r10d
    jne .Lb64_bad
    cmp $1,%r11d
    jne .Lb64_bad
.Lb64_ok:
    mov %r14,%rax
    sub %rbx,%rax
    jmp .Lb64_return
.Lb64_bad:
    mov $-22,%rax
.Lb64_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Minimal decimal append for protocol replies, returning the next byte.
gfx_decimal:
    sub $24,%rsp
    lea 24(%rsp),%r8
    mov %edi,%eax
    mov $10,%ecx
1:  xor %edx,%edx
    div %ecx
    add $'0',%dl
    dec %r8
    mov %dl,(%r8)
    test %eax,%eax
    jnz 1b
2:  cmp %rsp,%r8
    jb 3f
    lea 24(%rsp),%rax
    cmp %rax,%r8
    jae 3f
    mov (%r8),%al
    mov %al,(%rsi)
    inc %r8
    inc %rsi
    jmp 2b
3:  mov %rsi,%rax
    add $24,%rsp
    ret
gfx_reply:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    cmpl $2,gfx_cmd+4*113(%rip)
    je .Lg_reply_done
    cmpl $1,gfx_cmd+4*113(%rip)
    jne 1f
    cmpw $0x4b4f,(%r12)
    je .Lg_reply_done
1:  mov gfx_cmd+4*105(%rip),%eax
    or gfx_cmd+4*73(%rip),%eax
    jz .Lg_reply_done
    lea gfx_response(%rip),%rbx
    movl $0x69475f1b,(%rbx)
    movb $'=',4(%rbx)
    lea 5(%rbx),%rsi
    mov gfx_resolved_id(%rip),%edi
    call gfx_decimal
    mov %rax,%r13
    cmpl $0,gfx_cmd+4*73(%rip)
    je 2f
    movw $0x492c,(%r13)
    movb $'=',2(%r13)
    lea 3(%r13),%rsi
    mov gfx_cmd+4*73(%rip),%edi
    call gfx_decimal
    mov %rax,%r13
2:  cmpl $0,gfx_cmd+4*112(%rip)
    je 3f
    movw $0x702c,(%r13)
    movb $'=',2(%r13)
    lea 3(%r13),%rsi
    mov gfx_cmd+4*112(%rip),%edi
    call gfx_decimal
    mov %rax,%r13
3:  movb $';',(%r13)
    inc %r13
4:  movzbl (%r12),%eax
    inc %r12
    test %eax,%eax
    jz 5f
    mov %al,(%r13)
    inc %r13
    jmp 4b
5:  movw $0x5c1b,(%r13)
    lea 2(%r13),%rsi
    sub %rbx,%rsi
    mov %rbx,%rdi
    call term_reply
.Lg_reply_done:
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .text
# Complete one command. Chunk state belongs to the screen that received it;
# ordinary terminal text between chunks never enters this buffer.
.popsection # optional function placement
.pushsection .ztty.optional_text,"ax",@progbits # optional function placement
gfx_command:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    call gfx_scene
    mov %rax,%rbx
    cmpl $'q',gfx_cmd+GC_a(%rip)
    jne 1f
    cmpl $0,gfx_cmd+GC_e(%rip)
    jne .Lcommand_feature
1:  cmpq $0,G_SCENE_PENDING(%rbx)
    je .Lcommand_new
    cmpl $0,gfx_continuation(%rip)
    je .Lcommand_new
    cmpb $0,gfx_seen+97(%rip)
    je 2f
    mov gfx_cmd+GC_a(%rip),%eax
    cmp G_SCENE_COMMAND+GC_a(%rbx),%eax
    jne .Lcommand_new
2:  mov gfx_cmd+GC_m(%rip),%r12d
    mov gfx_cmd+GC_q(%rip),%r13d
    movzbl gfx_seen+113(%rip),%r14d
    lea G_SCENE_COMMAND(%rbx),%rsi
    lea gfx_cmd(%rip),%rdi
    mov $64,%ecx
    rep movsq
    mov %r12d,gfx_cmd+GC_m(%rip)
    test %r14d,%r14d
    jz 3f
    mov %r13d,gfx_cmd+GC_q(%rip)
3:  mov gfx_cmd+GC_i(%rip),%eax
    mov %eax,gfx_resolved_id(%rip)
    jmp .Lcommand_decode_chunk
.Lcommand_new:
    mov %rbx,%rdi
    call gfx_abort
    cmpl $0,gfx_unknown(%rip)
    jne .Lcommand_unsupported
    cmpl $0,gfx_cmd+GC_i(%rip)
    je 11f
    cmpl $0,gfx_cmd+GC_I(%rip)
    jne .Lcommand_invalid
11:
    cmpl $1,gfx_cmd+GC_C(%rip)
    ja .Lcommand_invalid
    cmpl $1,gfx_cmd+GC_U(%rip)
    ja .Lcommand_invalid
    mov gfx_cmd+GC_a(%rip),%eax
    cmp $'p',%eax
    je .Lcommand_place
    cmp $'d',%eax
    je .Lcommand_delete
    cmp $'a',%eax
    je .Lcommand_animation
    cmp $'c',%eax
    je .Lcommand_compose
    cmp $'t',%eax
    je .Lcommand_transfer
    cmp $'T',%eax
    je .Lcommand_transfer
    cmp $'q',%eax
    je .Lcommand_transfer
    cmp $'f',%eax
    jne .Lcommand_unsupported
.Lcommand_transfer:
    mov gfx_cmd+GC_f(%rip),%eax
    cmp $100,%eax
    je 5f
    cmp $24,%eax
    je 4f
    cmp $32,%eax
    jne .Lcommand_unsupported
4:  mov gfx_cmd+GC_s(%rip),%eax
    dec %eax
    cmp $8191,%eax
    ja .Lcommand_large
    mov gfx_cmd+GC_v(%rip),%eax
    dec %eax
    cmp $8191,%eax
    ja .Lcommand_large
    mov gfx_cmd+GC_s(%rip),%eax
    mov gfx_cmd+GC_v(%rip),%edx
    imul %rdx,%rax
    shl $2,%rax
    cmp $G_MAX_IMAGE,%rax
    ja .Lcommand_large
5:  mov gfx_cmd+GC_o(%rip),%eax
    test %eax,%eax
    jz 6f
    cmp $'z',%eax
    jne .Lcommand_unsupported
6:  mov $G_MAX_TRANSFER,%esi
    call gfx_map
    test %rax,%rax
    js .Lcommand_space
    mov %rax,G_SCENE_PENDING(%rbx)
    cmpl $'d',gfx_cmd+GC_t(%rip)
    jne .Lcommand_external
.Lcommand_decode_chunk:
    mov G_SCENE_PENDING(%rbx),%rdx
    add G_SCENE_PENDING_LEN(%rbx),%rdx
    mov $G_MAX_TRANSFER,%ecx
    sub G_SCENE_PENDING_LEN(%rbx),%rcx
    mov gfx_payload(%rip),%rdi
    mov gfx_payload_len(%rip),%rsi
    mov gfx_cmd+GC_m(%rip),%r8d
    call gfx_base64
    test %rax,%rax
    js .Lcommand_invalid
    add %rax,G_SCENE_PENDING_LEN(%rbx)
    cmpl $0,gfx_cmd+GC_m(%rip)
    je .Lcommand_finish
    lea gfx_cmd(%rip),%rsi
    lea G_SCENE_COMMAND(%rbx),%rdi
    mov $64,%ecx
    rep movsq
    jmp .Lcommand_return
.Lcommand_external:
    cmpl $0,gfx_cmd+GC_m(%rip)
    jne .Lcommand_file_error
    mov gfx_payload(%rip),%rdi
    mov gfx_payload_len(%rip),%rsi
    mov G_SCENE_PENDING(%rbx),%rdx
    call gfx_external_read
    test %rax,%rax
    js .Lcommand_file_error
    mov %rax,G_SCENE_PENDING_LEN(%rbx)
.Lcommand_finish:
    mov G_SCENE_PENDING(%rbx),%rdi
    mov G_SCENE_PENDING_LEN(%rbx),%rsi
    call gfx_decode_image
    test %eax,%eax
    jns 7f
    cmpl $'d',gfx_cmd+GC_t(%rip)
    jne .Lcommand_file_error
    jmp .Lcommand_invalid
7:  cmpl $'q',gfx_cmd+GC_a(%rip)
    je .Lcommand_success
    cmpl $'f',gfx_cmd+GC_a(%rip)
    je .Lcommand_frame
    cmpl $'T',gfx_cmd+GC_a(%rip)
    jne .Lcommand_install
    mov gfx_decoded+16(%rip),%edi
    mov gfx_decoded+20(%rip),%esi
    call gfx_prepare
    test %eax,%eax
    js .Lcommand_invalid
    # Prove a placement slot survives replacement before dropping old pixels.
    mov gfx_cmd+GC_i(%rip),%edi
    xor %esi,%esi
    call gfx_find
    mov %eax,%r12d
    mov term_alt_active(%rip),%eax
    and $1,%eax
    shl $9,%eax
    imul $GP_SIZE,%rax,%rax
    lea gfx_placements(%rip),%rdx
    add %rax,%rdx
    mov $512,%ecx
8:  cmpl $0,GP_USED(%rdx)
    je .Lcommand_install
    cmp GP_IMAGE(%rdx),%r12d
    je .Lcommand_install
    add $GP_SIZE,%rdx
    dec %ecx
    jnz 8b
    jmp .Lcommand_space
.Lcommand_install:
    lea gfx_decoded(%rip),%rdi
    mov gfx_cmd+GC_i(%rip),%esi
    mov gfx_cmd+GC_I(%rip),%edx
    call gfx_install
    test %eax,%eax
    js .Lcommand_space
    mov %eax,%r12d
    imul $GI_SIZE,%r12,%rdx
    lea gfx_images(%rip),%rdi
    mov gfx_cmd+GC_i(%rip),%eax
    or gfx_cmd+GC_I(%rip),%eax
    sete %al
    movzbl %al,%eax
    mov %eax,GI_ANONYMOUS(%rdi,%rdx)
    cmpl $'T',gfx_cmd+GC_a(%rip)
    jne .Lcommand_success
    mov %r12d,%edi
    mov $1,%esi
    call gfx_place
    test %eax,%eax
    js .Lcommand_space
    jmp .Lcommand_success
.Lcommand_place:
    mov gfx_cmd+GC_i(%rip),%edi
    mov gfx_cmd+GC_I(%rip),%esi
    call gfx_find
    test %eax,%eax
    js .Lcommand_missing
    mov %eax,%r12d
    imul $GI_SIZE,%r12,%rdx
    lea gfx_images(%rip),%rax
    add %rdx,%rax
    mov GI_ID(%rax),%edx
    mov %edx,gfx_resolved_id(%rip)
    mov GI_WIDTH(%rax),%edi
    mov GI_HEIGHT(%rax),%esi
    call gfx_prepare
    test %eax,%eax
    js .Lcommand_invalid
    mov %r12d,%edi
    mov $1,%esi
    call gfx_place
    test %eax,%eax
    js .Lcommand_space
    jmp .Lcommand_success
.Lcommand_delete:
    call gfx_delete
    test %eax,%eax
    js .Lcommand_unsupported
    jmp .Lcommand_cleanup
.Lcommand_animation:
    call gfx_animation_control
    jmp .Lcommand_extension_result
.Lcommand_compose:
    call gfx_animation_compose
    jmp .Lcommand_extension_result
.Lcommand_frame:
    call gfx_animation_frame
.Lcommand_extension_result:
    test %eax,%eax
    js .Lcommand_invalid
    jmp .Lcommand_success
.Lcommand_feature:
    call gfx_feature_query
    jmp .Lcommand_return
.Lcommand_large:
    lea gfx_large(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_file_error:
    lea gfx_bad_file(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_space:
    lea gfx_space(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_missing:
    lea gfx_missing(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_unsupported:
    lea gfx_unsupported(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_invalid:
    lea gfx_invalid(%rip),%rdi
    jmp .Lcommand_reply
.Lcommand_success:
    lea gfx_ok(%rip),%rdi
.Lcommand_reply:
    call gfx_reply
.Lcommand_cleanup:
    call gfx_free_decoded
    mov %rbx,%rdi
    call gfx_abort
.Lcommand_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

gfx_free_decoded:
    mov gfx_decoded(%rip),%rdi
    test %rdi,%rdi
    jz 1f
    mov gfx_decoded+8(%rip),%rsi
    mov $11,%eax
    syscall
    movq $0,gfx_decoded(%rip)
1:  ret

# Decode bytes after direct or external transmission. Compression and raw
# pixel lengths are checked before an existing image can be touched.
gfx_decode_image:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    xor %r14d,%r14d
    lea gfx_decoded(%rip),%rdi
    xor %eax,%eax
    mov $4,%ecx
    rep stosq
    cmpl $'z',gfx_cmd+GC_o(%rip)
    jne 1f
    mov $G_MAX_IMAGE,%esi
    call gfx_map
    test %rax,%rax
    js .Ldecode_fail
    mov %rax,%r14
    mov %r12,%rdi
    mov %r13,%rsi
    mov %rax,%rdx
    mov $G_MAX_IMAGE,%ecx
    call z_inflate
    test %rax,%rax
    js .Ldecode_fail
    mov %r14,%r12
    mov %rax,%r13
1:  cmpl $100,gfx_cmd+GC_f(%rip)
    jne 2f
    mov %r12,%rdi
    mov %r13,%rsi
    lea gfx_decoded(%rip),%rdx
    call z_png_decode
    mov %eax,%ebx
    jmp .Ldecode_cleanup
2:  mov gfx_cmd+GC_s(%rip),%eax
    mov gfx_cmd+GC_v(%rip),%edx
    mov %eax,gfx_decoded+16(%rip)
    mov %edx,gfx_decoded+20(%rip)
    imul %rdx,%rax
    mov %rax,%r15
    mov gfx_cmd+GC_f(%rip),%ecx
    shr $3,%ecx
    imul %rcx,%rax
    cmp %r13,%rax
    jne .Ldecode_fail
    lea (,%r15,4),%rsi
    mov %rsi,gfx_decoded+8(%rip)
    call gfx_map
    test %rax,%rax
    js .Ldecode_fail
    mov %rax,gfx_decoded(%rip)
    mov %rax,%rdi
    mov %r12,%rsi
    cmpl $32,gfx_cmd+GC_f(%rip)
    jne 3f
    mov %r13,%rcx
    rep movsb
    jmp 5f
3:  movw (%rsi),%ax
    movw %ax,(%rdi)
    movb 2(%rsi),%al
    movb %al,2(%rdi)
    movb $255,3(%rdi)
    add $3,%rsi
    add $4,%rdi
    dec %r15
    jnz 3b
5:  xor %ebx,%ebx
    jmp .Ldecode_cleanup
.Ldecode_fail:
    mov $-22,%ebx
.Ldecode_cleanup:
    test %r14,%r14
    jz 6f
    mov %r14,%rdi
    mov $G_MAX_IMAGE,%esi
    mov $11,%eax
    syscall
6:  mov %ebx,%eax
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.popsection # optional function placement
.section .rodata
gfx_known_keys: .asciz "aeftosvSOiIpmqCxywhcrXYzdUPQHVN"
gfx_ok: .asciz "OK"
gfx_invalid: .asciz "EINVAL:invalid image or geometry"
gfx_large: .asciz "E2BIG:image limit exceeded"
gfx_space: .asciz "ENOSPC:image storage limit reached"
gfx_missing: .asciz "ENOENT:image not found"
gfx_unsupported: .asciz "ENOTSUP:unsupported graphics option"
gfx_bad_file: .asciz "EBADF:Failed to read image file"
.section .data
.balign 8
gfx_next_id: .long 1
gfx_generation: .long 1
graphics_next_deadline: .quad 0
gfx_revision: .quad 0
.section .bss
.balign 16
# Keep all remaining cold storage at its existing offset.
.skip 24
.pushsection .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_graphics_control_begin:
gfx_control: .skip 8
gfx_control_length: .skip 8
gfx_control_kind: .skip 4
gfx_control_error: .skip 4
.Lhot_graphics_control_end:
.if (.Lhot_graphics_control_end-.Lhot_graphics_control_begin) != 24
.error "hot graphics_control span changed"
.endif
.popsection
gfx_payload: .skip 8
gfx_payload_len: .skip 8
gfx_continuation: .skip 4
gfx_resolved_id: .skip 4
gfx_cmd: .skip 512
gfx_seen: .skip 128
gfx_unknown: .skip 4
gfx_response: .skip 256
gfx_decoded: .skip 32
gfx_temp: .skip 8
gfx_temp_size: .skip 8
# Keep all remaining cold storage at its existing offset.
.skip 1088
.pushsection .bss.hot_extra,"aw",@nobits
.balign 8
.Lhot_graphics_scenes_begin:
gfx_scenes: .skip 1088
.Lhot_graphics_scenes_end:
.if (.Lhot_graphics_scenes_end-.Lhot_graphics_scenes_begin) != 1088
.error "hot graphics_scenes span changed"
.endif
.popsection
gfx_images: .skip 20480
gfx_placements: .skip 98304
.section .note.GNU-stack,"",@progbits
