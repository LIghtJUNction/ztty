# Self-contained graphics checkpoints and incremental visible-frame records.
# Imports validate and stage all allocations before moving any live ownership.
.include "graphics.inc"
.equ CK_IMAGES,0
.equ CK_PLACEMENTS,20480
.equ CK_FRAMES,118784
.equ CK_SCENES,151552
.equ CK_CONTENT,152640
.equ CK_REUSE,154688
.equ CK_BIRTH,154944
.equ CK_SIZE,159744
.section .text
.global graphics_checkpoint_write,graphics_checkpoint_read
.global graphics_frame_write,graphics_frame_read,gfx_content_revision
.weak ui_checkpoint_write,ui_checkpoint_prepare,ui_checkpoint_commit

graphics_checkpoint_write:
    xor %esi,%esi
    xor %edx,%edx
    jmp gck_write
graphics_frame_write:
    push %rbx
    push %r12
    push %r13
    mov %edi,%ebx
    mov %rsi,%r12
    movabs $0x313030524647545a,%rax
    mov %rax,gck_frame_header(%rip)
    mov gfx_revision(%rip),%rax
    mov %rax,gck_frame_header+8(%rip)
    mov $1,%r13d
    test %r12,%r12
    jz 1f
    cmp %rax,%r12
    jne 1f
    xor %r13d,%r13d
1:  mov %r13d,gck_frame_header+16(%rip)
    movl $0,gck_frame_header+20(%rip)
    lea gck_frame_header(%rip),%rsi
    mov $24,%edx
    call write_all
    test %eax,%eax
    js 2f
    test %r13d,%r13d
    jz 2f
    mov %ebx,%edi
    mov $1,%esi
    mov %r12,%rdx
    call gck_write
2:  pop %r13
    pop %r12
    pop %rbx
    ret

# edi fd, esi frame-mode, rdx last known graphics revision.
gck_write:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $16,%rsp
    mov %edi,%ebx
    mov %esi,%r12d
    mov %rdx,%r13
    lea gck_header(%rip),%rdi
    xor %eax,%eax
    mov $8,%ecx
    rep stosq
    movabs $0x323030584647545a,%rax
    mov %rax,gck_header(%rip)
    mov gfx_revision(%rip),%rax
    mov %rax,gck_header+8(%rip)
    mov gfx_next_id(%rip),%rax
    mov %rax,gck_header+16(%rip)
    lea gfx_images(%rip),%rdi
    mov $256,%ecx
1:  cmpl $0,GI_USED(%rdi)
    je 2f
    incl gck_header+24(%rip)
    mov GI_FRAME_COUNT(%rdi),%eax
    test %eax,%eax
    jnz 11f
    inc %eax
11: add %eax,gck_header+32(%rip)
2:  add $GI_SIZE,%rdi
    dec %ecx
    jnz 1b
    lea gfx_placements(%rip),%rdi
    mov $1024,%ecx
3:  cmpl $0,GP_USED(%rdi)
    je 4f
    incl gck_header+28(%rip)
4:  add $GP_SIZE,%rdi
    dec %ecx
    jnz 3b
    test %r12d,%r12d
    jnz 5f
    mov gfx_scenes+G_SCENE_PENDING_LEN(%rip),%eax
    mov %eax,gck_header+36(%rip)
    mov gfx_scenes+G_SCENE_SIZE+G_SCENE_PENDING_LEN(%rip),%eax
    mov %eax,gck_header+40(%rip)
    mov gfx_control_kind(%rip),%eax
    mov %eax,gck_header+44(%rip)
    mov gfx_control_length(%rip),%rax
    mov %rax,gck_header+48(%rip)
    mov gfx_control_error(%rip),%eax
    mov %eax,gck_header+56(%rip)
5:  mov gfx_virtual_seen(%rip),%eax
    test %r12d,%r12d
    jnz 51f
    cmpq $0,gfx_scenes+G_SCENE_PENDING(%rip)
    je 50f
    or $2,%eax
50: cmpq $0,gfx_scenes+G_SCENE_SIZE+G_SCENE_PENDING(%rip)
    je 51f
    or $4,%eax
51:
    mov ui_checkpoint_write@GOTPCREL(%rip),%rdx
    test %rdx,%rdx
    jz 52f
    or $8,%eax
52:
    mov %eax,gck_header+60(%rip)
    mov %ebx,%edi
    lea gck_header(%rip),%rsi
    mov $64,%edx
    call write_all
    test %eax,%eax
    js .Lck_write_return
    xor %r14d,%r14d
.Lck_write_image:
    cmp $256,%r14d
    jae .Lck_write_placements
    imul $GI_SIZE,%r14,%rax
    lea gfx_images(%rip),%r15
    add %rax,%r15
    cmpl $0,GI_USED(%r15)
    je .Lck_write_image_next
    lea gck_record(%rip),%rdi
    xor %eax,%eax
    mov $12,%ecx
    rep stosq
    mov %r14d,gck_record(%rip)
.macro ckw out,src
    mov \src(%r15),%eax
    mov %eax,gck_record+\out(%rip)
.endm
    ckw 4,GI_ID
    ckw 8,GI_NUMBER
    ckw 12,GI_WIDTH
    ckw 16,GI_HEIGHT
    ckw 20,GI_GENERATION
    ckw 24,GI_SCENE
    ckw 28,GI_ANONYMOUS
    ckw 32,GI_FRAME_COUNT
    ckw 36,GI_CURRENT_FRAME
    ckw 40,GI_ANIMATION
    ckw 44,GI_LOOP_LIMIT
    ckw 48,GI_LOOPS
    testl $2,GI_ANONYMOUS(%r15)
    jnz 1f
    ckw 52,GI_FIRST_FRAME
1:  mov GI_DEADLINE(%r15),%rax
    mov %rax,gck_record+56(%rip)
    mov GI_BYTES(%r15),%rax
    mov %rax,gck_record+64(%rip)
    lea gfx_content_revision(%rip),%rdx
    mov (%rdx,%r14,8),%rax
    mov %rax,gck_record+72(%rip)
    lea gfx_identity_generation(%rip),%rdx
    mov (%rdx,%r14,4),%edx
    mov %edx,gck_record+88(%rip)
    test %r12d,%r12d
    jz 2f
    test %r13,%r13
    jz 2f
    cmp %r13,%rax
    ja 2f
    movl $1,gck_record+80(%rip)
2:  mov gck_record+80(%rip),%eax
    mov %eax,(%rsp)
    mov %ebx,%edi
    lea gck_record(%rip),%rsi
    mov $96,%edx
    call write_all
    test %eax,%eax
    js .Lck_write_return
    movl $0,4(%rsp)
.Lck_write_frame:
    mov 4(%rsp),%eax
    mov %eax,gck_frame_meta+4(%rip)
    cmpl $0,GI_FRAME_COUNT(%r15)
    jne 3f
    mov GI_PIXELS(%r15),%rax
    mov %rax,8(%rsp)
    movl $0,gck_frame_meta(%rip)
    jmp 4f
3:  mov %r14d,%edi
    mov 4(%rsp),%esi
    call gfx_frame_find
    mov GF_PIXELS(%rax),%rdx
    mov %rdx,8(%rsp)
    mov GF_GAP(%rax),%eax
    mov %eax,gck_frame_meta(%rip)
4:  mov %ebx,%edi
    lea gck_frame_meta(%rip),%rsi
    mov $8,%edx
    call write_all
    test %eax,%eax
    js .Lck_write_return
    cmpl $0,(%rsp)
    jne 5f
    mov %ebx,%edi
    mov 8(%rsp),%rsi
    mov GI_BYTES(%r15),%rdx
    call write_all
    test %eax,%eax
    js .Lck_write_return
5:  incl 4(%rsp)
    mov 4(%rsp),%eax
    cmp GI_FRAME_COUNT(%r15),%eax
    jb .Lck_write_frame
.Lck_write_image_next:
    inc %r14d
    jmp .Lck_write_image
.Lck_write_placements:
    xor %r14d,%r14d
    lea gfx_placements(%rip),%r15
6:  cmpl $0,GP_USED(%r15)
    je 7f
    lea gck_record(%rip),%rdi
    mov %r14d,(%rdi)
    movl $0,4(%rdi)
    add $8,%rdi
    mov %r15,%rsi
    mov $GP_SIZE/8,%ecx
    rep movsq
    mov %ebx,%edi
    lea gck_record(%rip),%rsi
    mov $104,%edx
    call write_all
    test %eax,%eax
    js .Lck_write_return
7:  add $GP_SIZE,%r15
    inc %r14d
    cmp $1024,%r14d
    jb 6b
    test %r12d,%r12d
    jnz .Lck_write_ok
    lea gfx_scenes(%rip),%r15
    mov $2,%r14d
8:  cmpq $0,G_SCENE_PENDING(%r15)
    je 9f
    mov %ebx,%edi
    lea G_SCENE_COMMAND(%r15),%rsi
    mov $512,%edx
    call write_all
    test %eax,%eax
    js .Lck_write_return
    mov %ebx,%edi
    mov G_SCENE_PENDING(%r15),%rsi
    mov G_SCENE_PENDING_LEN(%r15),%rdx
    call write_all
    test %eax,%eax
    js .Lck_write_return
9:  add $G_SCENE_SIZE,%r15
    dec %r14d
    jnz 8b
    mov gfx_control_length(%rip),%rdx
    test %rdx,%rdx
    jz .Lck_write_ok
    mov %ebx,%edi
    mov gfx_control(%rip),%rsi
    call write_all
    test %eax,%eax
    js .Lck_write_return
.Lck_write_ok:
    xor %eax,%eax
    mov ui_checkpoint_write@GOTPCREL(%rip),%rdx
    test %rdx,%rdx
    jz .Lck_write_return
    mov %ebx,%edi
    call *%rdx
.Lck_write_return:
    add $16,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Shared FD helper; a truncated record is an error, never a partial import.
gck_read_exact:
    test %rdx,%rdx
    jz 3f
1:  xor %eax,%eax
    syscall
    test %rax,%rax
    jg 2f
    cmp $-4,%rax
    je 1b
    test %rax,%rax
    jnz 4f
    mov $-5,%rax
    ret
2:  add %rax,%rsi
    sub %rax,%rdx
    jnz 1b
3:  xor %eax,%eax
4:  ret

graphics_frame_read:
    push %rbx
    mov %edi,%ebx
    lea gck_frame_header(%rip),%rsi
    mov $24,%edx
    call gck_read_exact
    test %eax,%eax
    js 3f
    movabs $0x313030524647545a,%rax
    cmp gck_frame_header(%rip),%rax
    jne 2f
    cmpl $0,gck_frame_header+20(%rip)
    jne 2f
    cmpl $1,gck_frame_header+16(%rip)
    ja 2f
    je 1f
    mov gck_frame_header+8(%rip),%rax
    cmp gfx_revision(%rip),%rax
    jne 2f
    xor %eax,%eax
    jmp 3f
1:  mov %ebx,%edi
    mov gck_frame_header+8(%rip),%rsi
    mov $1,%edx
    call gck_read
    jmp 3f
2:  mov $-22,%eax
3:  pop %rbx
    ret
graphics_checkpoint_read:
    xor %esi,%esi
    xor %edx,%edx
    jmp gck_read

gck_read:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $48,%rsp
    mov %edi,%ebx
    mov %rsi,gck_expected(%rip)
    mov %edx,gck_import_mode(%rip)
    movq $0,gck_stage(%rip)
    movq $0,gck_control(%rip)
    movl $-22,gck_status(%rip)
    movl $0,gck_frame_next(%rip)
    movl $512,gck_frame_next+4(%rip)
    movl $0,gck_frames_read(%rip)
    lea gck_header(%rip),%rsi
    mov $64,%edx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    movabs $0x323030584647545a,%rax
    cmp gck_header(%rip),%rax
    jne .Lck_read_bad
    cmpl $0,gck_import_mode(%rip)
    je 1f
    mov gck_expected(%rip),%rax
    cmp gck_header+8(%rip),%rax
    jne .Lck_read_bad
1:  cmpl $256,gck_header+24(%rip)
    ja .Lck_read_bad
    cmpl $1024,gck_header+28(%rip)
    ja .Lck_read_bad
    cmpl $1024,gck_header+32(%rip)
    ja .Lck_read_bad
    mov gck_header+24(%rip),%eax
    cmp gck_header+32(%rip),%eax
    ja .Lck_read_bad
    cmpl $G_MAX_TRANSFER,gck_header+36(%rip)
    ja .Lck_read_bad
    cmpl $G_MAX_TRANSFER,gck_header+40(%rip)
    ja .Lck_read_bad
    cmpl $2,gck_header+44(%rip)
    ja .Lck_read_bad
    cmpq $G_MAX_CONTROL,gck_header+48(%rip)
    ja .Lck_read_bad
    cmpl $1,gck_header+56(%rip)
    ja .Lck_read_bad
    cmpl $15,gck_header+60(%rip)
    ja .Lck_read_bad
    testl $2,gck_header+60(%rip)
    jnz 2f
    cmpl $0,gck_header+36(%rip)
    jne .Lck_read_bad
2:  testl $4,gck_header+60(%rip)
    jnz 3f
    cmpl $0,gck_header+40(%rip)
    jne .Lck_read_bad
3:  cmpl $0,gck_header+44(%rip)
    jne 4f
    cmpq $0,gck_header+48(%rip)
    jne .Lck_read_bad
4:  mov $CK_SIZE,%esi
    call gfx_map
    test %rax,%rax
    js .Lck_read_io
    mov %rax,gck_stage(%rip)
    mov %rax,%r12
    xor %r13d,%r13d
.Lck_read_image:
    cmp gck_header+24(%rip),%r13d
    jae .Lck_read_placements
    mov %ebx,%edi
    lea gck_record(%rip),%rsi
    mov $96,%edx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    mov gck_record(%rip),%r14d
    cmp $256,%r14d
    jae .Lck_read_bad
    imul $GI_SIZE,%r14,%rax
    lea CK_IMAGES(%r12,%rax),%r15
    cmpl $0,GI_USED(%r15)
    jne .Lck_read_bad
    mov %r14d,%eax
    shr $7,%eax
    cmp gck_record+24(%rip),%eax
    jne .Lck_read_bad
    cmpl $0,gck_record+4(%rip)
    je .Lck_read_bad
    cmpl $3,gck_record+28(%rip)
    ja .Lck_read_bad
    cmpl $512,gck_record+32(%rip)
    ja .Lck_read_bad
    cmpl $1,gck_record+52(%rip)
    ja .Lck_read_bad
    cmpl $1,gck_record+80(%rip)
    ja .Lck_read_bad
    cmpl $0,gck_record+84(%rip)
    jne .Lck_read_bad
    cmpl $0,gck_record+92(%rip)
    jne .Lck_read_bad
    mov gck_record+88(%rip),%eax
    mov %eax,CK_BIRTH(%r12,%r14,4)
    mov gck_record+72(%rip),%rax
    cmp gck_header+8(%rip),%rax
    ja .Lck_read_bad
    mov %rax,CK_CONTENT(%r12,%r14,8)
    mov gck_record+12(%rip),%eax
    dec %eax
    cmp $8191,%eax
    ja .Lck_read_bad
    mov gck_record+16(%rip),%eax
    dec %eax
    cmp $8191,%eax
    ja .Lck_read_bad
    mov gck_record+12(%rip),%eax
    mov gck_record+16(%rip),%edx
    imul %rdx,%rax
    shl $2,%rax
    cmp $G_MAX_IMAGE,%rax
    ja .Lck_read_bad
    cmp gck_record+64(%rip),%rax
    jne .Lck_read_bad
    mov %rax,GI_BYTES(%r15)
    mov gck_record+32(%rip),%ecx
    test %ecx,%ecx
    jnz 5f
    mov gck_record+36(%rip),%eax
    or gck_record+40(%rip),%eax
    or gck_record+52(%rip),%eax
    jnz .Lck_read_bad
    inc %ecx
    jmp 6f
5:  cmp gck_record+36(%rip),%ecx
    jbe .Lck_read_bad
    mov gck_record+40(%rip),%eax
    dec %eax
    cmp $2,%eax
    ja .Lck_read_bad
    testl $2,gck_record+28(%rip)
    jnz .Lck_read_bad
6:  mov %ecx,8(%rsp)
    add %ecx,gck_frames_read(%rip)
    mov gck_frames_read(%rip),%eax
    cmp gck_header+32(%rip),%eax
    ja .Lck_read_bad
    mov GI_BYTES(%r15),%rax
    imul %rcx,%rax
    mov gck_record+24(%rip),%edx
    imul $G_SCENE_SIZE,%rdx,%rdx
    lea CK_SCENES(%r12,%rdx),%rdx
    add %rax,G_SCENE_BYTES(%rdx)
    cmpq $G_MAX_IMAGE,G_SCENE_BYTES(%rdx)
    ja .Lck_read_bad
    incl G_SCENE_COUNT(%rdx)
    testl $2,gck_record+28(%rip)
    jz 61f
    incl G_SCENE_SIXELS(%rdx)
61: mov gck_record+24(%rip),%eax
    shl $7,%eax
    imul $GI_SIZE,%rax,%rax
    lea CK_IMAGES(%r12,%rax),%rdx
    mov $128,%ecx
    mov gck_record+4(%rip),%eax
7:  cmpl $0,GI_USED(%rdx)
    je 8f
    cmp GI_ID(%rdx),%eax
    je .Lck_read_bad
8:  add $GI_SIZE,%rdx
    dec %ecx
    jnz 7b
.macro ckr out,src
    mov gck_record+\src(%rip),%eax
    mov %eax,\out(%r15)
.endm
    ckr GI_ID,4
    ckr GI_NUMBER,8
    ckr GI_WIDTH,12
    ckr GI_HEIGHT,16
    ckr GI_GENERATION,20
    ckr GI_SCENE,24
    ckr GI_ANONYMOUS,28
    ckr GI_FRAME_COUNT,32
    ckr GI_CURRENT_FRAME,36
    ckr GI_ANIMATION,40
    ckr GI_LOOP_LIMIT,44
    ckr GI_LOOPS,48
    ckr GI_FIRST_FRAME,52
    mov gck_record+56(%rip),%rax
    mov %rax,GI_DEADLINE(%r15)
    movl $1,GI_USED(%r15)
    cmpl $0,gck_record+80(%rip)
    je .Lck_read_image_frames
    cmpl $1,gck_import_mode(%rip)
    jne .Lck_read_bad
    imul $GI_SIZE,%r14,%rax
    lea gfx_images(%rip),%rdx
    add %rax,%rdx
    cmpl $1,GI_USED(%rdx)
    jne .Lck_read_bad
    mov GI_ID(%rdx),%rax
    cmp GI_ID(%r15),%rax
    jne .Lck_read_bad
    mov GI_WIDTH(%rdx),%rax
    cmp GI_WIDTH(%r15),%rax
    jne .Lck_read_bad
    mov GI_BYTES(%rdx),%rax
    cmp GI_BYTES(%r15),%rax
    jne .Lck_read_bad
    mov GI_FRAME_COUNT(%rdx),%eax
    cmp GI_FRAME_COUNT(%r15),%eax
    jne .Lck_read_bad
    lea gfx_content_revision(%rip),%rdx
    mov (%rdx,%r14,8),%rax
    cmp CK_CONTENT(%r12,%r14,8),%rax
    jne .Lck_read_bad
    movb $1,CK_REUSE(%r12,%r14)
.Lck_read_image_frames:
    movl $0,4(%rsp)
.Lck_read_frame:
    mov %ebx,%edi
    lea gck_frame_meta(%rip),%rsi
    mov $8,%edx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    mov 4(%rsp),%eax
    cmp gck_frame_meta+4(%rip),%eax
    jne .Lck_read_bad
    cmpl $0,GI_FRAME_COUNT(%r15)
    jne 1f
    cmpl $0,gck_frame_meta(%rip)
    jne .Lck_read_bad
1:  mov GI_SCENE(%r15),%ecx
    lea gck_frame_next(%rip),%rdx
    mov (%rdx,%rcx,4),%eax
    mov %ecx,%edi
    inc %edi
    shl $9,%edi
    cmp %edi,%eax
    jae .Lck_read_bad
    incl (%rdx,%rcx,4)
    imul $GF_SIZE,%rax,%rax
    lea CK_FRAMES(%r12,%rax),%rax
    mov %rax,16(%rsp)
    mov %r14d,GF_IMAGE(%rax)
    mov 4(%rsp),%edx
    mov %edx,GF_ORDER(%rax)
    mov gck_frame_meta(%rip),%edx
    mov %edx,GF_GAP(%rax)
    cmpb $0,CK_REUSE(%r12,%r14)
    jne .Lck_borrow_frame
    mov GI_BYTES(%r15),%rsi
    call gfx_map
    test %rax,%rax
    js .Lck_read_io
    mov 16(%rsp),%rdx
    mov %rax,GF_PIXELS(%rdx)
    mov $1,%ecx
    cmpl $0,GI_FRAME_COUNT(%r15)
    jne 2f
    inc %ecx
2:  mov %ecx,GF_USED(%rdx)
    mov %ebx,%edi
    mov %rax,%rsi
    mov GI_BYTES(%r15),%rdx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    jmp .Lck_frame_pixels_ready
.Lck_borrow_frame:
    cmpl $0,GI_FRAME_COUNT(%r15)
    jne 3f
    imul $GI_SIZE,%r14,%rax
    lea gfx_images(%rip),%rdx
    mov GI_PIXELS(%rdx,%rax),%rax
    mov $3,%ecx
    jmp 4f
3:  mov %r14d,%edi
    mov 4(%rsp),%esi
    call gfx_frame_find
    test %rax,%rax
    jz .Lck_read_bad
    mov GF_PIXELS(%rax),%rax
    mov $4,%ecx
4:  test %rax,%rax
    jz .Lck_read_bad
    mov 16(%rsp),%rdx
    mov %rax,GF_PIXELS(%rdx)
    mov %ecx,GF_USED(%rdx)
.Lck_frame_pixels_ready:
    mov 4(%rsp),%eax
    cmp GI_CURRENT_FRAME(%r15),%eax
    jne 5f
    mov 16(%rsp),%rdx
    mov GF_PIXELS(%rdx),%rax
    mov %rax,GI_PIXELS(%r15)
5:  incl 4(%rsp)
    mov 4(%rsp),%eax
    cmp 8(%rsp),%eax
    jb .Lck_read_frame
    testl $2,GI_ANONYMOUS(%r15)
    jz .Lck_read_image_done
    mov GI_PIXELS(%r15),%rdi
    mov GI_BYTES(%r15),%rcx
    shr $2,%rcx
    xor %edx,%edx
6:  cmpb $0,3(%rdi)
    je 7f
    inc %edx
7:  add $4,%rdi
    dec %ecx
    jnz 6b
    mov %edx,GI_FIRST_FRAME(%r15)
.Lck_read_image_done:
    inc %r13d
    jmp .Lck_read_image

.Lck_read_placements:
    mov gck_frames_read(%rip),%eax
    cmp gck_header+32(%rip),%eax
    jne .Lck_read_bad
    xor %r13d,%r13d
.Lck_read_placement:
    cmp gck_header+28(%rip),%r13d
    jae .Lck_read_dependencies
    mov %ebx,%edi
    lea gck_record(%rip),%rsi
    mov $104,%edx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    mov gck_record(%rip),%r14d
    cmp $1024,%r14d
    jae .Lck_read_bad
    cmpl $0,gck_record+4(%rip)
    jne .Lck_read_bad
    lea gck_record+8(%rip),%r15
    cmpl $1,GP_USED(%r15)
    jne .Lck_read_bad
    mov GP_IMAGE(%r15),%eax
    cmp $256,%eax
    jae .Lck_read_bad
    imul $GI_SIZE,%rax,%rax
    lea CK_IMAGES(%r12,%rax),%rdi
    cmpl $1,GI_USED(%rdi)
    jne .Lck_read_bad
    mov %r14d,%eax
    shr $9,%eax
    cmp GP_SCENE(%r15),%eax
    jne .Lck_read_bad
    cmp GI_SCENE(%rdi),%eax
    jne .Lck_read_bad
    mov GP_SW(%r15),%eax
    test %eax,%eax
    jz .Lck_read_bad
    mov GP_SX(%r15),%edx
    add %rdx,%rax
    mov GI_WIDTH(%rdi),%edx
    cmp %rdx,%rax
    ja .Lck_read_bad
    mov GP_SH(%r15),%eax
    test %eax,%eax
    jz .Lck_read_bad
    mov GP_SY(%r15),%edx
    add %rdx,%rax
    mov GI_HEIGHT(%rdi),%edx
    cmp %rdx,%rax
    ja .Lck_read_bad
    cmpl $65535,GP_COLS(%r15)
    ja .Lck_read_bad
    cmpl $65535,GP_ROWS(%r15)
    ja .Lck_read_bad
    cmpl $8191,GP_XOFF(%r15)
    ja .Lck_read_bad
    cmpl $8191,GP_YOFF(%r15)
    ja .Lck_read_bad
    cmpl $7,GP_FLAGS(%r15)
    ja .Lck_read_bad
    cmpl $0,92(%r15)
    jne .Lck_read_bad
    mov GP_SCALE_Y(%r15),%eax
    dec %eax
    cmp $8191,%eax
    ja .Lck_read_bad
    testl $1,GP_FLAGS(%r15)
    jz 1f
    cmpl $1,GP_FLAGS(%r15)
    jne .Lck_read_bad
    testl $2,GI_ANONYMOUS(%rdi)
    jz .Lck_read_bad
    jmp 2f
1:  testl $2,GI_ANONYMOUS(%rdi)
    jnz .Lck_read_bad
    cmpl $1,GP_SCALE_Y(%r15)
    jne .Lck_read_bad
2:  cmpl $0,GP_PARENT_IMAGE(%r15)
    jne 3f
    mov GP_PARENT_PLACEMENT(%r15),%eax
    or GP_HORIZONTAL(%r15),%eax
    or GP_VERTICAL(%r15),%eax
    jnz .Lck_read_bad
    testl $4,GP_FLAGS(%r15)
    jnz .Lck_read_bad
    jmp 4f
3:  testl $4,GP_FLAGS(%r15)
    jz .Lck_read_bad
    testl $2,GP_FLAGS(%r15)
    jnz .Lck_read_bad
4:  testl $2,GP_FLAGS(%r15)
    jz 5f
    orl $1,gck_header+60(%rip)
5:  imul $GP_SIZE,%r14,%rax
    lea CK_PLACEMENTS(%r12,%rax),%rdi
    cmpl $0,GP_USED(%rdi)
    jne .Lck_read_bad
    mov %r15,%rsi
    mov $GP_SIZE/8,%ecx
    rep movsq
    inc %r13d
    jmp .Lck_read_placement

.Lck_read_dependencies:
    lea CK_PLACEMENTS(%r12),%r15
    mov $1024,%r13d
1:  cmpl $0,GP_USED(%r15)
    je 5f
    mov %r15,%r14
    movl $16,12(%rsp)
2:  mov GP_PARENT_IMAGE(%r14),%edi
    test %edi,%edi
    jz 5f
    cmpl $0,12(%rsp)
    je .Lck_read_bad
    decl 12(%rsp)
    mov GP_PARENT_PLACEMENT(%r14),%esi
    mov GP_SCENE(%r14),%edx
    call gck_find_parent
    test %rax,%rax
    jz .Lck_read_bad
    mov %rax,%r14
    jmp 2b
5:  add $GP_SIZE,%r15
    dec %r13d
    jnz 1b
    xor %r13d,%r13d
.Lck_read_pending:
    mov $2,%eax
    mov %r13d,%ecx
    shl %cl,%eax
    test gck_header+60(%rip),%eax
    jz .Lck_read_pending_next
    imul $G_SCENE_SIZE,%r13,%rax
    lea CK_SCENES(%r12,%rax),%r15
    lea gck_header+36(%rip),%rax
    mov (%rax,%r13,4),%eax
    mov %rax,G_SCENE_PENDING_LEN(%r15)
    mov $G_MAX_TRANSFER,%esi
    call gfx_map
    test %rax,%rax
    js .Lck_read_io
    mov %rax,G_SCENE_PENDING(%r15)
    mov %ebx,%edi
    lea G_SCENE_COMMAND(%r15),%rsi
    mov $512,%edx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
    lea G_SCENE_COMMAND(%r15),%rdi
    call gck_pending_valid
    test %eax,%eax
    js .Lck_read_bad
    mov %ebx,%edi
    mov G_SCENE_PENDING(%r15),%rsi
    mov G_SCENE_PENDING_LEN(%r15),%rdx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
.Lck_read_pending_next:
    inc %r13d
    cmp $2,%r13d
    jb .Lck_read_pending
    cmpq $0,gck_header+48(%rip)
    je .Lck_read_commit
    mov $G_MAX_CONTROL,%esi
    call gfx_map
    test %rax,%rax
    js .Lck_read_io
    mov %rax,gck_control(%rip)
    mov %ebx,%edi
    mov %rax,%rsi
    mov gck_header+48(%rip),%rdx
    call gck_read_exact
    test %eax,%eax
    js .Lck_read_io
.Lck_read_commit:
    # Validate the complete UI transaction before releasing any live graphics.
    mov ui_checkpoint_prepare@GOTPCREL(%rip),%rax
    test %rax,%rax
    jnz 8f
    testl $8,gck_header+60(%rip)
    jnz .Lck_read_bad
    jmp 9f
8:  mov $-1,%edi
    testl $8,gck_header+60(%rip)
    jz 7f
    mov %ebx,%edi
7:  call *%rax
    test %eax,%eax
    js .Lck_read_io
9:
    # Only this point mutates live ownership. Borrowed frame pointers are
    # detached before old images are released, then installed from staging.
    xor %r13d,%r13d
1:  cmpb $0,CK_REUSE(%r12,%r13)
    je 4f
    imul $GI_SIZE,%r13,%rax
    lea gfx_images(%rip),%rdx
    movq $0,GI_PIXELS(%rdx,%rax)
    lea gfx_frames(%rip),%rdi
    mov $1024,%ecx
2:  cmp GF_IMAGE(%rdi),%r13d
    jne 3f
    movq $0,GF_PIXELS(%rdi)
3:  add $GF_SIZE,%rdi
    dec %ecx
    jnz 2b
4:  mov %r13d,%edi
    call gfx_clear_image
    inc %r13d
    cmp $256,%r13d
    jb 1b
    lea gfx_scenes(%rip),%rdi
    call gfx_abort
    lea gfx_scenes+G_SCENE_SIZE(%rip),%rdi
    call gfx_abort
    call gfx_release_control
    lea CK_FRAMES(%r12),%rdi
    mov $1024,%ecx
5:  mov GF_USED(%rdi),%eax
    cmp $4,%eax
    jne 6f
    movl $1,GF_USED(%rdi)
    jmp 7f
6:  cmp $1,%eax
    jbe 7f
    movq $0,GF_PIXELS(%rdi)
    movl $0,GF_USED(%rdi)
7:  add $GF_SIZE,%rdi
    dec %ecx
    jnz 5b
    # Old live records have been released above. An empty staged scene has
    # no owned records to install; leave unused image/placement/frame storage
    # untouched so a text-only view does not fault 148 KiB of zero pages.
    mov gck_header+24(%rip),%eax
    or gck_header+28(%rip),%eax
    or gck_header+32(%rip),%eax
    jz .Lck_read_copy_scenes
    lea CK_IMAGES(%r12),%rsi
    lea gfx_images(%rip),%rdi
    mov $20480/8,%ecx
    rep movsq
    lea CK_PLACEMENTS(%r12),%rsi
    lea gfx_placements(%rip),%rdi
    mov $98304/8,%ecx
    rep movsq
    lea CK_FRAMES(%r12),%rsi
    lea gfx_frames(%rip),%rdi
    mov $32768/8,%ecx
    rep movsq
.Lck_read_copy_scenes:
    lea CK_SCENES(%r12),%rsi
    lea gfx_scenes(%rip),%rdi
    mov $1088/8,%ecx
    rep movsq
    lea CK_CONTENT(%r12),%rsi
    lea gfx_content_revision(%rip),%rdi
    mov $2048/8,%ecx
    rep movsq
    lea CK_BIRTH(%r12),%rsi
    lea gfx_identity_generation(%rip),%rdi
    mov $1024/8,%ecx
    rep movsq
    mov gck_header+8(%rip),%rax
    mov %rax,gfx_revision(%rip)
    mov gck_header+16(%rip),%rax
    mov %rax,gfx_next_id(%rip)
    mov gck_control(%rip),%rax
    mov %rax,gfx_control(%rip)
    movq $0,gck_control(%rip)
    mov gck_header+44(%rip),%eax
    mov %eax,gfx_control_kind(%rip)
    mov gck_header+48(%rip),%rax
    mov %rax,gfx_control_length(%rip)
    mov gck_header+56(%rip),%eax
    mov %eax,gfx_control_error(%rip)
    mov gck_header+60(%rip),%eax
    and $1,%eax
    mov %eax,gfx_virtual_seen(%rip)
    movq $0,graphics_next_deadline(%rip)
    mov ui_checkpoint_commit@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 9f
    call *%rax
9:
    call gfx_placeholder_invalidate
    call gfx_paint_invalidate
    call term_mark_all
    mov %r12,%rdi
    mov $CK_SIZE,%esi
    mov $11,%eax
    syscall
    movq $0,gck_stage(%rip)
    xor %eax,%eax
    jmp .Lck_read_return
.Lck_read_io:
    mov %eax,gck_status(%rip)
.Lck_read_bad:
    call gck_discard
    mov gck_status(%rip),%eax
.Lck_read_return:
    add $48,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Staged graph lookup never consults a live scene during validation.
gck_find_parent:
    mov gck_stage(%rip),%r8
    lea CK_PLACEMENTS(%r8),%rax
    mov $1024,%ecx
1:  cmpl $0,GP_USED(%rax)
    je 2f
    cmp GP_SCENE(%rax),%edx
    jne 2f
    cmp GP_ID(%rax),%esi
    jne 2f
    mov GP_IMAGE(%rax),%r9d
    imul $GI_SIZE,%r9,%r9
    cmp CK_IMAGES+GI_ID(%r8,%r9),%edi
    je 3f
2:  add $GP_SIZE,%rax
    dec %ecx
    jnz 1b
    xor %eax,%eax
3:  ret

gck_pending_valid:
    cmpl $'d',GC_t(%rdi)
    jne 9f
    cmpl $1,GC_m(%rdi)
    jne 9f
    cmpl $2,GC_q(%rdi)
    ja 9f
    cmpl $1,GC_C(%rdi)
    ja 9f
    cmpl $1,GC_U(%rdi)
    ja 9f
    mov GC_a(%rdi),%eax
    cmp $'t',%eax
    je 1f
    cmp $'T',%eax
    je 1f
    cmp $'q',%eax
    je 1f
    cmp $'f',%eax
    jne 9f
1:  mov GC_o(%rdi),%eax
    test %eax,%eax
    jz 2f
    cmp $'z',%eax
    jne 9f
2:  mov GC_i(%rdi),%eax
    test %eax,%eax
    jz 3f
    cmpl $0,GC_I(%rdi)
    jne 9f
3:  mov GC_f(%rdi),%eax
    cmp $100,%eax
    je 8f
    cmp $24,%eax
    je 4f
    cmp $32,%eax
    jne 9f
4:  mov GC_s(%rdi),%eax
    dec %eax
    cmp $8191,%eax
    ja 9f
    mov GC_v(%rdi),%eax
    dec %eax
    cmp $8191,%eax
    ja 9f
    mov GC_s(%rdi),%eax
    mov GC_v(%rdi),%edx
    imul %rdx,%rax
    shl $2,%rax
    cmp $G_MAX_IMAGE,%rax
    ja 9f
8:  xor %eax,%eax
    ret
9:  mov $-22,%eax
    ret

# Failure cleanup releases only newly owned mappings, never borrowed pixels.
gck_discard:
    push %rbx
    push %r12
    push %r13
    mov gck_stage(%rip),%r12
    test %r12,%r12
    jz 6f
    lea CK_FRAMES(%r12),%rbx
    mov $1024,%r13d
1:  mov GF_USED(%rbx),%eax
    dec %eax
    cmp $1,%eax
    ja 3f
    mov GF_IMAGE(%rbx),%eax
    imul $GI_SIZE,%rax,%rax
    mov CK_IMAGES+GI_BYTES(%r12,%rax),%rsi
    mov GF_PIXELS(%rbx),%rdi
    test %rdi,%rdi
    jz 3f
    mov $11,%eax
    syscall
3:  add $GF_SIZE,%rbx
    dec %r13d
    jnz 1b
    lea CK_SCENES(%r12),%rdi
    call gfx_abort
    lea CK_SCENES+G_SCENE_SIZE(%r12),%rdi
    call gfx_abort
    mov %r12,%rdi
    mov $CK_SIZE,%esi
    mov $11,%eax
    syscall
    movq $0,gck_stage(%rip)
6:  mov gck_control(%rip),%rdi
    test %rdi,%rdi
    jz 7f
    mov $G_MAX_CONTROL,%esi
    mov $11,%eax
    syscall
    movq $0,gck_control(%rip)
7:  pop %r13
    pop %r12
    pop %rbx
    ret

.section .bss
.balign 16
# Keep all remaining cold storage at its existing offset.
.skip 2300
.pushsection .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_graphics_checkpoint_begin:
gfx_content_revision: .skip 2048
.skip 64 # gck_header shares the existing writable data page.
gck_record: .skip 112
gck_frame_header: .skip 24
gck_frame_meta: .skip 8
gck_stage: .skip 8
gck_control: .skip 8
gck_expected: .skip 8
gck_import_mode: .skip 4
gck_status: .skip 4
gck_frame_next: .skip 8
gck_frames_read: .skip 4
.Lhot_graphics_checkpoint_end:
.if (.Lhot_graphics_checkpoint_end-.Lhot_graphics_checkpoint_begin) != 2300
.error "hot graphics_checkpoint span changed"
.endif
.popsection
.section .note.GNU-stack,"",@progbits

.pushsection .data.hot_zero,"aw",@progbits
.balign 8
gck_header: .skip 64
.popsection
