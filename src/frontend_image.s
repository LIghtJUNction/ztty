# UI image references share the terminal graphics store and its straight RGBA
# buffers. This bounded rectangle path clips to the supplied pane/panel surface.
.include "graphics.inc"
.section .text
.globl frontend_draw_image
frontend_draw_image: # surface,id,generation(-1 any),rect{x,y,w,h} -> paintedbool
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%rbx
    mov %rdx,%r13
    mov %rcx,%r14
    mov %esi,%edi
    xor %esi,%esi
    call gfx_find
    test %eax,%eax
    js .Lfi_none
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%r12
    add %rax,%r12
    cmp $-1,%r13
    je 1f
    mov GI_GENERATION(%r12),%eax
    cmp %r13,%rax
    jne .Lfi_none
1:  mov 8(%r14),%eax
    test %eax,%eax
    jle .Lfi_none
    cmp $16384,%eax
    ja .Lfi_none
    mov 12(%r14),%edx
    test %edx,%edx
    jle .Lfi_none
    cmp $16384,%edx
    ja .Lfi_none
    mov GI_WIDTH(%r12),%ecx
    mov GI_HEIGHT(%r12),%esi
    test %ecx,%ecx
    jz .Lfi_none
    test %esi,%esi
    jz .Lfi_none
    mov %rax,%r8
    imul %rsi,%r8
    mov %rdx,%r9
    imul %rcx,%r9
    cmp %r9,%r8
    ja 2f
    mov %eax,.Lfi_width(%rip)
    mov %r8,%rax
    xor %edx,%edx
    div %rcx
    mov $1,%edx
    test %eax,%eax
    cmovz %edx,%eax
    mov %eax,.Lfi_height(%rip)
    jmp 3f
2:  mov %edx,.Lfi_height(%rip)
    mov %r9,%rax
    xor %edx,%edx
    div %rsi
    mov $1,%edx
    test %eax,%eax
    cmovz %edx,%eax
    mov %eax,.Lfi_width(%rip)
3:  mov (%r14),%eax
    mov %eax,.Lfi_x(%rip)
    mov 4(%r14),%edx
    mov %edx,.Lfi_y(%rip)
    mov %rbx,%rdi
    lea .Lfi_x(%rip),%rsi
    call frontend_device_rect
    mov %rbx,%rdi
    lea .Lfi_surface(%rip),%rsi
    call frontend_device_surface
    mov %rax,%rbx
    mov .Lfi_x(%rip),%eax
    mov .Lfi_y(%rip),%edx
    xor %ecx,%ecx
    test %eax,%eax
    cmovs %ecx,%eax
    test %edx,%edx
    cmovs %ecx,%edx
    mov %eax,.Lfi_left(%rip)
    mov %edx,.Lfi_top(%rip)
    mov .Lfi_x(%rip),%eax
    add .Lfi_width(%rip),%eax
    test %eax,%eax
    jle .Lfi_none
    cmp GS_WIDTH(%rbx),%eax
    cmova GS_WIDTH(%rbx),%eax
    mov %eax,.Lfi_right(%rip)
    mov .Lfi_y(%rip),%edx
    add .Lfi_height(%rip),%edx
    test %edx,%edx
    jle .Lfi_none
    cmp GS_HEIGHT(%rbx),%edx
    cmova GS_HEIGHT(%rbx),%edx
    mov %edx,.Lfi_bottom(%rip)
    cmp .Lfi_left(%rip),%eax
    jle .Lfi_none
    cmp .Lfi_top(%rip),%edx
    jle .Lfi_none
    sub .Lfi_left(%rip),%eax
    cmp $16384,%eax
    ja .Lfi_none
    mov %eax,.Lfi_columns(%rip)
    movl $0,.Lfi_filter(%rip)
    mov GI_WIDTH(%r12),%eax
    cmp .Lfi_width(%rip),%eax
    jne .Lfi_filter_enable
    mov GI_HEIGHT(%r12),%eax
    cmp .Lfi_height(%rip),%eax
    je .Lfi_filter_ready
.Lfi_filter_enable:
    movl $1,.Lfi_filter(%rip)
.Lfi_filter_ready:
    lea .Lfi_xmap(%rip),%rdi
    xor %r8d,%r8d
4:  cmp .Lfi_columns(%rip),%r8d
    jae 5f
    mov .Lfi_left(%rip),%eax
    add %r8d,%eax
    sub .Lfi_x(%rip),%eax
    cmpl $0,.Lfi_filter(%rip)
    je .Lfi_map_store
    push %rdi
    push %r8
    mov %eax,%edi
    mov GI_WIDTH(%r12),%esi
    mov .Lfi_width(%rip),%edx
    call gfx_filter_axis
    pop %r8
    pop %rdi
.Lfi_map_store:
    mov %eax,(%rdi,%r8,4)
    inc %r8d
    jmp 4b
5:  mov .Lfi_top(%rip),%r13d
.Lfi_row:
    cmp .Lfi_bottom(%rip),%r13d
    jae .Lfi_done
    mov %r13d,%eax
    sub .Lfi_y(%rip),%eax
    cmpl $0,.Lfi_filter(%rip)
    je .Lfi_row_direct
    mov %eax,%edi
    mov GI_HEIGHT(%r12),%esi
    mov .Lfi_height(%rip),%edx
    call gfx_filter_axis
    mov %eax,%edx
    shr $16,%edx
    mov %edx,.Lfi_filter_y(%rip)
    and $65535,%eax
    lea 1(%rax),%ecx
    cmp GI_HEIGHT(%r12),%ecx
    cmovae %eax,%ecx
    mov GI_WIDTH(%r12),%edx
    imul %rdx,%rcx
    imul %rdx,%rax
    mov GI_PIXELS(%r12),%rdi
    lea (%rdi,%rcx,4),%rcx
    lea (%rdi,%rax,4),%r15
    mov %rcx,.Lfi_filter_row1(%rip)
    jmp .Lfi_row_ready
.Lfi_row_direct:
    mov GI_WIDTH(%r12),%ecx
    imul %rcx,%rax
    mov GI_PIXELS(%r12),%r15
    lea (%r15,%rax,4),%r15
.Lfi_row_ready:
    mov %r13d,%eax
    mov GS_STRIDE(%rbx),%ecx
    imul %rcx,%rax
    mov .Lfi_left(%rip),%ecx
    lea (%rax,%rcx,4),%rax
    add GS_PIXELS(%rbx),%rax
    mov %rax,%r14
    lea .Lfi_xmap(%rip),%rsi
    xor %r10d,%r10d
.Lfi_pixel:
    cmpl $0,.Lfi_filter(%rip)
    je .Lfi_pixel_direct
    push %rsi
    push %r10
    mov %r15,%rdi
    mov (%rsi,%r10,4),%edx
    mov .Lfi_filter_row1(%rip),%rsi
    mov GI_WIDTH(%r12),%ecx
    mov .Lfi_filter_y(%rip),%r8d
    call gfx_filter_sample
    mov %r14,%rdi
    mov %eax,%esi
    call gfx_filter_blend
    pop %r10
    pop %rsi
    jmp .Lfi_next
.Lfi_pixel_direct:
    mov (%rsi,%r10,4),%eax
    mov (%r15,%rax,4),%edx
    mov %edx,%edi
    shr $24,%edi
    test %edi,%edi
    jz .Lfi_next
    cmp $255,%edi
    je .Lfi_opaque
    mov $255,%r11d
    sub %edi,%r11d
    movzbl %dl,%eax
    imul %edi,%eax
    movzbl 2(%r14),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,2(%r14)
    mov %edx,%eax
    shr $8,%eax
    and $255,%eax
    imul %edi,%eax
    movzbl 1(%r14),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,1(%r14)
    mov %edx,%eax
    shr $16,%eax
    and $255,%eax
    imul %edi,%eax
    movzbl (%r14),%ecx
    imul %r11d,%ecx
    add %ecx,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    mov %al,(%r14)
    movzbl 3(%r14),%eax
    imul %r11d,%eax
    add $128,%eax
    mov %eax,%ecx
    shr $8,%ecx
    add %ecx,%eax
    shr $8,%eax
    add %edi,%eax
    mov %al,3(%r14)
    jmp .Lfi_next
.Lfi_opaque:
    bswap %edx
    shr $8,%edx
    or $0xff000000,%edx
    mov %edx,(%r14)
.Lfi_next:
    add $4,%r14
    inc %r10d
    cmp .Lfi_columns(%rip),%r10d
    jb .Lfi_pixel
    inc %r13d
    jmp .Lfi_row
.Lfi_none:
    xor %eax,%eax
    jmp .Lfi_return
.Lfi_done:
    mov $1,%eax
.Lfi_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.section .bss
.balign 16
.Lfi_surface: .skip 40
.Lfi_filter_row1: .skip 8
.Lfi_filter_y: .skip 4
.Lfi_filter: .skip 4
.Lfi_xmap: .skip 16384*4
.Lfi_x: .skip 4
.Lfi_y: .skip 4
.Lfi_width: .skip 4
.Lfi_height: .skip 4
.Lfi_left: .skip 4
.Lfi_top: .skip 4
.Lfi_right: .skip 4
.Lfi_bottom: .skip 4
.Lfi_columns: .skip 4
.section .note.GNU-stack,"",@progbits
