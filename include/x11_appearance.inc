# Optional ARGB visual and desktop appearance hints, using core X11 requests.
.section .text
.Lchoose_argb:
    cmpl $0,.Limage_byte_order(%rip)
    jne 9f
    mov .Largb_visual(%rip),%eax
    test %eax,%eax
    jz 9f
    mov .Limage_formats(%rip),%rdi
    mov .Limage_formats_count(%rip),%ecx
1:  test %ecx,%ecx
    jz 9f
    cmpb $32,(%rdi)
    jne 2f
    cmpb $32,1(%rdi)
    jne 2f
    cmpb $32,2(%rdi)
    jne 2f
    mov %eax,.Lvisual(%rip)
    movl $32,.Ldepth(%rip)
    movl $1,.Limage_format_ok(%rip)
    ret
2:  add $8,%rdi
    dec %ecx
    jmp 1b
9:  ret

.Lappearance_setup:
    lea .Lopacity_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js 9f
    mov %eax,.Lopacity_atom(%rip)
    lea .Lblur_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js 9f
    mov %eax,.Lblur_atom(%rip)
    lea .Luser_time_name(%rip),%rdi
    call .Latom
    test %rax,%rax
    js 9f
    mov %eax,.Luser_time_atom(%rip)
    cmpl $0,frontend_read_only(%rip)
    je .Lappearance_apply
    # EWMH timestamp0 asks the WM not to focus an observer window on mapping.
    mov %eax,%edi
    mov $6,%esi
    mov $32,%edx
    mov $1,%ecx
    lea .Lzero_word(%rip),%r8
    call .Lproperty
.Lappearance_apply:
    mov frontend_opacity(%rip),%eax
    imul $0x01010101,%eax,%eax
    cmpl $32,.Ldepth(%rip)
    jne 1f
    mov $-1,%eax # ARGB framebuffer carries background alpha per pixel.
1:  mov %eax,.Lopacity_word(%rip)
    mov .Lopacity_atom(%rip),%edi
    mov $6,%esi
    mov $32,%edx
    mov $1,%ecx
    lea .Lopacity_word(%rip),%r8
    call .Lproperty
    test %rax,%rax
    js 9f
    cmpl $0,frontend_blur(%rip)
    je 2f
    mov .Lblur_atom(%rip),%edi
    mov $6,%esi
    mov $32,%edx
    xor %ecx,%ecx
    lea .Lzero_word(%rip),%r8
    jmp .Lproperty # Empty CARDINAL region requests whole-window KWin blur.
2:  movl $0x00030013,.Lrequest(%rip)
    mov .Lwindow(%rip),%eax
    mov %eax,.Lrequest+4(%rip)
    mov .Lblur_atom(%rip),%eax
    mov %eax,.Lrequest+8(%rip)
    lea .Lrequest(%rip),%rdi
    mov $12,%esi
    jmp .Lemit
9:  ret
.section .rodata
.Lopacity_name: .asciz "_NET_WM_WINDOW_OPACITY"
.Lblur_name: .asciz "_KDE_NET_WM_BLUR_BEHIND_REGION"
.Luser_time_name: .asciz "_NET_WM_USER_TIME"
.Lzero_word: .long 0
.section .bss
.Largb_visual: .skip 4
.Lroot_visual_valid: .skip 4
.Lcolormap: .skip 4
.Lopacity_atom: .skip 4
.Lblur_atom: .skip 4
.Luser_time_atom: .skip 4
.Lopacity_word: .skip 4
