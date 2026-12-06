# Optional fractional-scale-v1 + viewporter. Surface coordinates, xdg configure,
# pointer events, IME rectangles and grid metrics remain logical. wl_buffer and
# damage_buffer dimensions are physical; wl_surface.buffer_scale remains 1.
# Protocol sources: wayland-protocols/staging/fractional-scale/
# fractional-scale-v1.xml and stable/viewporter/viewporter.xml.
.section .text
.weak frontend_overlay_generation
.Lw_scale_create:
    cmpl $0,.Lw_viewporter(%rip)
    je 8f
    cmpl $0,.Lw_fractional_manager(%rip)
    je 8f
    sub $8,%rsp
    mov $WT_VIEWPORT,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_viewport(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_surface(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_viewporter(%rip),%edi
    mov $1,%esi
    mov $16,%edx
    call .Lw_request_emit
    test %rax,%rax
    js 9f
    mov $WT_FRACTIONAL_SCALE,%edi
    call .Lw_object
    test %rax,%rax
    js 9f
    mov %eax,.Lw_fractional_scale(%rip)
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_surface(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov .Lw_fractional_manager(%rip),%edi
    mov $1,%esi
    mov $16,%edx
    call .Lw_request_emit
9:  add $8,%rsp
    ret
8:  xor %eax,%eax
    ret

.Lw_fractional_event:
    test %ebp,%ebp
    jnz .Lw_handle_protocol
    cmp $12,%r13d
    jne .Lw_handle_protocol
    mov 8(%r12),%eax
    test %eax,%eax
    jz .Lw_handle_protocol
    cmp wayland_scale120(%rip),%eax
    je .Lw_event_next
    mov %eax,wayland_scale120(%rip)
    # A density change does not resize the terminal or alter font preferences.
    # Invalidate retained pane/shape state even when rounded buffer sizes match.
    # Workspace painting keys retained panes on the overlay generation.
    mov frontend_overlay_generation@GOTPCREL(%rip),%rax
    test %rax,%rax
    jz 1f
    incl (%rax)
1:  call frontend_config_changed
    movl $1,.Lw_needs_render(%rip)
    orl $WL_REDRAW,.Lw_flags(%rip)
    jmp .Lw_event_next

.Lw_scale_size:
    mov wayland_scale120(%rip),%ecx
    mov .Lw_width(%rip),%eax
    imul %rcx,%rax
    add $60,%rax
    xor %edx,%edx
    mov $120,%esi
    div %rsi
    test %rax,%rax
    jz 8f
    cmp $16384,%rax
    ja 8f
    mov %eax,wayland_buffer_width(%rip)
    mov .Lw_height(%rip),%eax
    imul %rcx,%rax
    add $60,%rax
    xor %edx,%edx
    div %rsi
    test %rax,%rax
    jz 8f
    cmp $16384,%rax
    ja 8f
    mov %eax,wayland_buffer_height(%rip)
    mov wayland_buffer_width(%rip),%edx
    imul %rdx,%rax
    cmp $16777216,%rax
    ja 8f
    xor %eax,%eax
    ret
8:  mov $-12,%rax
    ret

.Lw_viewport_size:
    mov .Lw_viewport(%rip),%edi
    test %edi,%edi
    jz 1f
    mov .Lw_width(%rip),%eax
    mov %eax,.Lw_request+8(%rip)
    mov .Lw_height(%rip),%eax
    mov %eax,.Lw_request+12(%rip)
    mov $2,%esi
    mov $16,%edx
    jmp .Lw_request_emit
1:  xor %eax,%eax
    ret
