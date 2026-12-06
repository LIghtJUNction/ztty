# Bounded parser for serialized XKB_V1 maps supplied by a Wayland compositor.
# Resolves real/virtual modifiers, named key types, levels/groups, and keysyms.
# The XKB text is data; no library is loaded and no keymap code is executed.
.section .text
.globl xkb_load,xkb_update,xkb_key,xkb_repeats,xkb_keysym_unicode
.equ K_STRIDE,160
.equ K_TYPESIZE,848

.Lk_next:
    mov .Lk_src(%rip),%rsi
    mov .Lk_end(%rip),%r8
    decl .Lk_budget(%rip)
    js .Lk_lexbad
1:  cmp %r8,%rsi
    jae .Lk_eof
    movzbl (%rsi),%eax
    cmp $32,%eax
    ja 2f
    inc %rsi
    jmp 1b
2:  cmp $47,%eax
    jne 4f
    lea 1(%rsi),%rdx
    cmp %r8,%rdx
    jae 4f
    cmpb $47,1(%rsi)
    jne 21f
3:  inc %rsi
    cmp %r8,%rsi
    jae .Lk_eof
    cmpb $10,(%rsi)
    jne 3b
    jmp 1b
21: cmpb $42,1(%rsi)
    jne 4f
    add $2,%rsi
22: lea 1(%rsi),%rax
    cmp %r8,%rax
    jae .Lk_lexbad
    cmpw $0x2f2a,(%rsi)
    je 23f
    inc %rsi
    jmp 22b
23: add $2,%rsi
    jmp 1b
4:  lea .Lk_token(%rip),%rdi
    xor %ecx,%ecx
    cmp $34,%eax
    je 6f
    cmp $48,%eax
    jb 8f
    cmp $57,%eax
    jbe 5f
    cmp $65,%eax
    jb 8f
    cmp $90,%eax
    jbe 5f
    cmp $95,%eax
    je 5f
    cmp $97,%eax
    jb 8f
    cmp $122,%eax
    ja 8f
5:  cmp $127,%ecx
    jae .Lk_lexbad
    mov %al,(%rdi,%rcx)
    inc %ecx
    inc %rsi
    cmp %r8,%rsi
    jae 51f
    movzbl (%rsi),%eax
    cmp $48,%eax
    jb 51f
    cmp $57,%eax
    jbe 5b
    cmp $65,%eax
    jb 51f
    cmp $90,%eax
    jbe 5b
    cmp $95,%eax
    je 5b
    cmp $97,%eax
    jb 51f
    cmp $122,%eax
    jbe 5b
51: movb $0,(%rdi,%rcx)
    mov %rsi,.Lk_src(%rip)
    movl $256,.Lk_kind(%rip)
    mov $256,%eax
    ret
6:  inc %rsi
61: cmp %r8,%rsi
    jae .Lk_lexbad
    movzbl (%rsi),%eax
    inc %rsi
    cmp $34,%eax
    je 7f
    cmp $92,%eax
    jne 62f
    cmp %r8,%rsi
    jae .Lk_lexbad
    movzbl (%rsi),%eax
    inc %rsi
62: cmp $127,%ecx
    jae .Lk_lexbad
    mov %al,(%rdi,%rcx)
    inc %ecx
    jmp 61b
7:  movb $0,(%rdi,%rcx)
    mov %rsi,.Lk_src(%rip)
    movl $257,.Lk_kind(%rip)
    mov $257,%eax
    ret
8:  mov %al,(%rdi)
    movb $0,1(%rdi)
    inc %rsi
    mov %rsi,.Lk_src(%rip)
    mov %eax,.Lk_kind(%rip)
    ret
.Lk_eof:
    mov %rsi,.Lk_src(%rip)
    movl $0,.Lk_kind(%rip)
    xor %eax,%eax
    ret
.Lk_lexbad:
    movl $-22,.Lk_error(%rip)
    movl $0,.Lk_kind(%rip)
    xor %eax,%eax
    ret

# Exact token comparison against rdi; eax boolean, other caller regs untouched.
.Lk_is:
    push %rsi
    push %rdx
    lea .Lk_token(%rip),%rsi
1:  movzbl (%rsi),%eax
    movzbl (%rdi),%edx
    cmp %edx,%eax
    jne 2f
    test %eax,%eax
    jz 3f
    inc %rsi
    inc %rdi
    jmp 1b
2:  xor %eax,%eax
    jmp 4f
3:  mov $1,%eax
4:  pop %rdx
    pop %rsi
    ret

.Lk_number:
    lea .Lk_token(%rip),%rsi
    mov $10,%ecx
    cmpw $0x7830,(%rsi)
    jne 1f
    mov $16,%ecx
    add $2,%rsi
1:  xor %eax,%eax
    xor %r8d,%r8d
2:  movzbl (%rsi),%edx
    inc %rsi
    test %edx,%edx
    jz 4f
    cmp $65,%edx
    jb 3f
    or $32,%edx
    sub $39,%edx
3:  sub $48,%edx
    cmp %ecx,%edx
    jae 8f
    imul %rcx,%rax
    add %rdx,%rax
    mov $0xffffffff,%edx
    cmp %rdx,%rax
    ja 8f
    inc %r8d
    jmp 2b
4:  test %r8d,%r8d
    jz 8f
    ret
8:  mov $-1,%rax
    ret

.Lk_sym:
    push %rbx
    push %r12
    push %r13
    cmpb $85,.Lk_token(%rip)
    jne 1f
    lea .Lk_token+1(%rip),%rsi
    xor %eax,%eax
    xor %ecx,%ecx
101: movzbl (%rsi),%edx
    inc %rsi
    test %edx,%edx
    jz 102f
    cmp $65,%edx
    jb 111f
    or $32,%edx
    sub $39,%edx
111: sub $48,%edx
    cmp $15,%edx
    ja 1f
    shl $4,%eax
    or %edx,%eax
    inc %ecx
    cmp $6,%ecx
    ja 1f
    jmp 101b
102: cmp $4,%ecx
    jb 1f
    cmp $0x10ffff,%eax
    ja 8f
    # Unicode names for printable Latin-1 use the canonical legacy keysyms.
    # Unicode control characters do not name a keysym.
    cmp $0x20,%eax
    jb 8f
    cmp $0x7e,%eax
    jbe 9f
    cmp $0xa0,%eax
    jb 8f
    cmp $0xff,%eax
    jbe 9f
    or $0x01000000,%eax
    jmp 9f
1:  cmpw $0x7830,.Lk_token(%rip)
    jne 2f
    call .Lk_number
    cmp $-1,%rax
    jne 9f
2:  xor %r12d,%r12d
    mov .Lk_sym_count(%rip),%r13d
3:  cmp %r13d,%r12d
    jae 8f
    lea (%r12,%r13),%ebx
    shr $1,%ebx
    lea .Lk_sym_names(%rip),%rdi
    mov (%rdi,%rbx,8),%eax
    lea .Lk_sym_strings(%rip),%rdi
    add %rax,%rdi
    lea .Lk_token(%rip),%rsi
4:  movzbl (%rsi),%eax
    movzbl (%rdi),%edx
    cmp %edx,%eax
    jb 5f
    ja 6f
    test %eax,%eax
    jz 7f
    inc %rsi
    inc %rdi
    jmp 4b
5:  mov %ebx,%r13d
    jmp 3b
6:  lea 1(%rbx),%r12d
    jmp 3b
7:  lea .Lk_sym_names(%rip),%rdi
    mov 4(%rdi,%rbx,8),%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

xkb_keysym_unicode:
    xor %r8d,%r8d
    mov .Lk_unicode_count(%rip),%r9d
    lea .Lk_unicode_map(%rip),%r10
2:  cmp %r9d,%r8d
    jae 8f
    lea (%r8,%r9),%r11d
    shr $1,%r11d
    imul $12,%r11,%rax
    add %r10,%rax
    cmp (%rax),%edi
    jb 3f
    ja 4f
    mov 8(%rax),%edx
    mov 4(%rax),%eax
    jmp .Lk_unicode_case_flags
3:  mov %r11d,%r9d
    jmp 2b
4:  lea 1(%r11),%r8d
    jmp 2b
8:  xor %edx,%edx
    mov %edi,%eax
    sub $0x01000000,%eax
    cmp $0x10ffff,%eax
    jbe .Lk_unicode_case_flags
    xor %eax,%eax
9:  ret
.Lk_unicode_case_flags:
    call .Lk_case_lookup
    mov %edx,%ecx
    and $1,%edx
    shl $1,%edx
    shr $1,%ecx
    and $1,%ecx
    or %ecx,%edx
    ret


.globl xkb_keysym_upper,xkb_keysym_lower
xkb_keysym_lower:
    mov $1,%esi
    jmp .Lk_case_convert
xkb_keysym_upper:
.Lk_upper:
    mov $2,%esi
.Lk_case_convert:
    mov %edi,%eax
    call .Lk_case_lookup
    test %esi,%edx
    jz 3f
    sar $2,%edx
    cmp $1,%esi
    je 1f
    neg %edx
1:  add %edx,%eax
    cmp $KC_UNICODE_MIN,%edi
    jb 3f
    cmp $KC_UNICODE_MIN,%eax
    jae 3f
    sub $KC_UNICODE_OFFSET,%eax
3:  ret

# Released XKB/Unicode simple case tables. Constant bounded table lookups;
# returns packed flags+delta in edx and preserves eax/edi/esi.
.Lk_case_lookup:
    cmp $KC_LEGACY_MAX,%edi
    ja 2f
    mov %edi,%ecx
    shr $7,%ecx
    lea .Lkc_legacy_off2(%rip),%r8
    movzwl (%r8,%rcx,2),%edx
    mov %edi,%ecx
    shr $1,%ecx
    and $63,%ecx
    add %edx,%ecx
    lea .Lkc_legacy_off1(%rip),%r8
    movzbl (%r8,%rcx),%edx
    mov %edi,%ecx
    and $1,%ecx
    add %edx,%ecx
    lea .Lkc_legacy_data(%rip),%r8
    mov (%r8,%rcx,4),%edx
    ret
2:  cmp $KC_UNICODE_MIN,%edi
    jb 8f
    cmp $KC_UNICODE_MAX,%edi
    ja 8f
    lea -KC_UNICODE_OFFSET(%rdi),%r9d
    mov %r9d,%ecx
    shr $8,%ecx
    lea .Lkc_unicode_off2(%rip),%r8
    movzwl (%r8,%rcx,2),%edx
    mov %r9d,%ecx
    shr $3,%ecx
    and $31,%ecx
    add %edx,%ecx
    lea .Lkc_unicode_off1(%rip),%r8
    movzwl (%r8,%rcx,2),%edx
    and $7,%r9d
    add %edx,%r9d
    lea .Lkc_unicode_data(%rip),%r8
    mov (%r8,%r9,4),%edx
    ret
8:  xor %edx,%edx
    ret

# Find/create modifier named in token; returns its XKB mask.
.Lk_mod:
    push %rbx
    push %r12
    xor %ebx,%ebx
    lea .Lk_mods(%rip),%r12
1:  cmp .Lk_mod_count(%rip),%ebx
    jae 2f
    mov %r12,%rdi
    call .Lk_is
    test %eax,%eax
    jnz 4f
    add $40,%r12
    inc %ebx
    jmp 1b
2:  cmp $32,%ebx
    jae 8f
    lea .Lk_none(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 8f
    mov %r12,%rdi
    lea .Lk_token(%rip),%rsi
    mov $31,%ecx
3:  lodsb
    stosb
    test %al,%al
    jz 31f
    loop 3b
    jmp 8f
31: incl .Lk_mod_count(%rip)
4:  mov $1,%eax
    mov %ebx,%ecx
    shl %cl,%eax
    pop %r12
    pop %rbx
    ret
8:  xor %eax,%eax
    pop %r12
    pop %rbx
    ret

# Read modifier expression until punctuation other than '+'. Leaves terminator.
.Lk_modexpr:
    push %rbx
    xor %ebx,%ebx
1:  call .Lk_next
    cmp $256,%eax
    jne 2f
    call .Lk_mod
    or %eax,%ebx
    call .Lk_next
2:  cmp $43,%eax
    je 1b
    mov %ebx,%eax
    pop %rbx
    ret

# Key names up to eight bytes; .Lk_name is a zero-padded packed name.
.Lk_readname:
    push %rbx
    movq $0,.Lk_name(%rip)
    xor %ebx,%ebx
1:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $62,%eax
    je 3f
    lea .Lk_token(%rip),%rsi
    lea .Lk_name(%rip),%rdi
2:  movzbl (%rsi),%eax
    inc %rsi
    test %eax,%eax
    jz 1b
    cmp $8,%ebx
    jae 8f
    mov %al,(%rdi,%rbx)
    inc %ebx
    jmp 2b
3:  test %ebx,%ebx
    jz 8f
    xor %eax,%eax
    pop %rbx
    ret
8:  mov $-22,%rax
    pop %rbx
    ret

.Lk_findname:
    mov .Lk_name(%rip),%rdx
    lea .Lk_names(%rip),%rdi
    mov .Lk_name_count(%rip),%ecx
1:  test %ecx,%ecx
    jz 8f
    cmp (%rdi),%rdx
    je 2f
    add $16,%rdi
    dec %ecx
    jmp 1b
2:  mov 8(%rdi),%eax
    ret
8:  mov $-1,%eax
    ret

.Lk_keycode:
    push %rbx
    call .Lk_readname
    test %rax,%rax
    js 9f
    mov .Lk_name(%rip),%rbx
    call .Lk_next
    cmp $61,%eax
    jne 7f
    call .Lk_next
    cmp $60,%eax
    jne 1f
    call .Lk_readname
    test %rax,%rax
    js 9f
    call .Lk_findname
    jmp 2f
1:  call .Lk_number
2:  cmp $1024,%eax
    jae 7f
    mov .Lk_name_count(%rip),%ecx
    cmp $2048,%ecx
    jae 8f
    lea .Lk_names(%rip),%rdi
    shl $4,%ecx
    mov %rbx,(%rdi,%rcx)
    mov %eax,8(%rdi,%rcx)
    incl .Lk_name_count(%rip)
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %rbx
    ret

.Lk_findtype:
    push %rbx
    push %r12
    lea .Lk_types(%rip),%r12
    xor %ebx,%ebx
1:  cmp .Lk_type_count(%rip),%ebx
    jae 8f
    mov %r12,%rdi
    call .Lk_is
    test %eax,%eax
    jnz 2f
    add $K_TYPESIZE,%r12
    inc %ebx
    jmp 1b
2:  lea 1(%rbx),%eax
    jmp 9f
8:  xor %eax,%eax
9:  pop %r12
    pop %rbx
    ret

.Lk_type:
    push %rbx
    push %r12
    push %r13
    call .Lk_next
    cmp $257,%eax
    jne 8f
    mov .Lk_type_count(%rip),%eax
    cmp $128,%eax
    jae 8f
    imul $K_TYPESIZE,%rax,%rax
    lea .Lk_types(%rip),%rbx
    add %rax,%rbx
    mov %rbx,%rdi
    lea .Lk_token(%rip),%rsi
    mov $63,%ecx
1:  lodsb
    stosb
    test %al,%al
    jz 11f
    loop 1b
    jmp 8f
11: incl .Lk_type_count(%rip)
    call .Lk_next
    cmp $123,%eax
    jne 8f
2:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $125,%eax
    je 7f
    lea .Lk_modifiers(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 3f
    lea .Lk_map(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 4f
    lea .Lk_preserve(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 5f
    jmp 2b
3:  call .Lk_next
    cmp $61,%eax
    jne 8f
    call .Lk_modexpr
    mov %eax,64(%rbx)
    jmp 2b
4:  call .Lk_next
    cmp $91,%eax
    jne 8f
    call .Lk_modexpr
    mov %eax,%r12d
    cmpl $93,.Lk_kind(%rip)
    jne 8f
    call .Lk_next
    cmp $61,%eax
    jne 8f
    call .Lk_next
    call .Lk_number
    dec %eax
    cmp $8,%eax
    jae 8f
    mov 68(%rbx),%ecx
    cmp $64,%ecx
    jae 8f
    mov %r12d,72(%rbx,%rcx,8)
    mov %eax,76(%rbx,%rcx,8)
    incl 68(%rbx)
    jmp 2b
5:  call .Lk_next
    cmp $91,%eax
    jne 8f
    call .Lk_modexpr
    mov %eax,%r12d
    cmpl $93,.Lk_kind(%rip)
    jne 8f
    call .Lk_next
    cmp $61,%eax
    jne 8f
    call .Lk_modexpr
    xor %ecx,%ecx
51: cmp 68(%rbx),%ecx
    jae 8f
    cmp 72(%rbx,%rcx,8),%r12d
    je 52f
    inc %ecx
    jmp 51b
52: mov %eax,584(%rbx,%rcx,4)
    jmp 2b
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# Optional [GroupN] or numeric [N] after type/symbols; both are emitted by
# supported libxkbcommon XKB_V1 serializers. Default group0; leaves '=' current.
.Lk_group:
    xor %r10d,%r10d
    call .Lk_next
    cmp $91,%eax
    jne 2f
    call .Lk_next
    cmpl $0x756f7247,.Lk_token(%rip)
    jne 1f
    cmpb $112,.Lk_token+4(%rip)
    jne 8f
    movzbl .Lk_token+5(%rip),%r10d
    sub $49,%r10d
    cmp $4,%r10d
    jae 8f
    cmpb $0,.Lk_token+6(%rip)
    jne 8f
    jmp 11f
1:  call .Lk_number
    dec %eax
    cmp $4,%eax
    jae 8f
    mov %eax,%r10d
11:
    call .Lk_next
    cmp $93,%eax
    jne 8f
    call .Lk_next
2:  cmp $61,%eax
    jne 8f
    mov %r10d,%eax
    ret
8:  mov $-22,%rax
    ret

.Lk_keyblock:
    push %rbx
    push %r12
    push %r13
    push %r14
    call .Lk_next
    cmp $60,%eax
    jne 8f
    call .Lk_readname
    test %rax,%rax
    js 9f
    call .Lk_findname
    cmp $1024,%eax
    jae 8f
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%rbx
    add %rax,%rbx
    movb $1,144(%rbx)
    movb $1,145(%rbx)
    call .Lk_next
    cmp $123,%eax
    jne 8f
    xor %r12d,%r12d
1:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $125,%eax
    je 7f
    cmp $91,%eax
    je 4f
    lea .Lk_type_name(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 2f
    lea .Lk_symbols(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 3f
    lea .Lk_repeat(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 6f
    jmp 1b
2:  call .Lk_group
    test %rax,%rax
    js 9f
    mov %eax,%r13d
    call .Lk_next
    cmp $257,%eax
    jne 8f
    call .Lk_findtype
    test %eax,%eax
    jz 8f
    mov %ax,136(%rbx,%r13,2)
    jmp 1b
3:  call .Lk_group
    test %rax,%rax
    js 9f
    mov %eax,%r12d
    call .Lk_next
    cmp $91,%eax
    jne 8f
4:  xor %r13d,%r13d
    mov %r12d,%eax
    inc %eax
    cmp 144(%rbx),%al
    jbe 41f
    mov %al,144(%rbx)
41: call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $93,%eax
    je 5f
    cmp $44,%eax
    je 41b
    cmp $256,%eax
    jne 8f
    cmp $8,%r13d
    jae 8f
    call .Lk_sym
    mov %r12d,%edx
    shl $5,%edx
    lea 8(%rbx,%rdx),%rdi
    mov %eax,(%rdi,%r13,4)
    inc %r13d
    jmp 41b
5:  mov %r13b,152(%rbx,%r12)
    inc %r12d
    cmp $4,%r12d
    jbe 1b
    jmp 8f
6:  call .Lk_next
    cmp $61,%eax
    jne 8f
    call .Lk_next
    lea .Lk_yes(%rip),%rdi
    call .Lk_is
    mov %al,145(%rbx)
    jmp 1b
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lk_modmap:
    push %rbx
    call .Lk_next
    call .Lk_mod
    mov %eax,%ebx
    call .Lk_next
    cmp $123,%eax
    jne 8f
1:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $125,%eax
    je 7f
    cmp $60,%eax
    jne 1b
    call .Lk_readname
    test %rax,%rax
    js 9f
    call .Lk_findname
    cmp $1024,%eax
    jae 8f
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%rdi
    or %ebx,148(%rdi,%rax)
    jmp 1b
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %rbx
    ret

.Lk_interpret:
    push %rbx
    push %r12
    call .Lk_next
    call .Lk_sym
    mov %eax,%ebx
1:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $59,%eax
    je 7f
    cmp $123,%eax
    jne 1b
    mov $1,%r12d
2:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $123,%eax
    jne 21f
    inc %r12d
21: cmp $125,%eax
    jne 22f
    dec %r12d
    jz 7f
22: lea .Lk_virtual_modifier(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jz 2b
    call .Lk_next
    cmp $61,%eax
    jne 8f
    call .Lk_next
    call .Lk_mod
    test %ebx,%ebx
    jz 2b
    mov .Lk_interpret_count(%rip),%ecx
    cmp $256,%ecx
    jae 8f
    lea .Lk_interprets(%rip),%rdi
    mov %ebx,(%rdi,%rcx,8)
    mov %eax,4(%rdi,%rcx,8)
    incl .Lk_interpret_count(%rip)
    jmp 2b
7:  xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r12
    pop %rbx
    ret

.Lk_auto_type:
    push %rbx
    push %r12
    mov %rdi,%rbx # symbol group ptr
    mov %esi,%r12d
    lea .Lk_one_level(%rip),%rdi
    cmp $1,%esi
    jbe 5f
    mov (%rbx),%edi
    call xkb_keysym_unicode
    mov %edx,.Lk_case1(%rip)
    mov 4(%rbx),%edi
    call xkb_keysym_unicode
    and $2,%edx
    andl $1,.Lk_case1(%rip)
    add .Lk_case1(%rip),%edx
    lea .Lk_two_level(%rip),%rdi
    cmp $2,%r12d
    ja 2f
    cmp $3,%edx
    jne 1f
    lea .Lk_alphabetic(%rip),%rdi
    jmp 5f
1:  mov (%rbx),%eax
    sub $0xff80,%eax
    cmp $63,%eax
    ja 5f
    lea .Lk_keypad(%rip),%rdi
    jmp 5f
2:  lea .Lk_four_level(%rip),%rdi
    cmp $3,%edx
    jne 3f
    mov 8(%rbx),%edi
    call xkb_keysym_unicode
    mov %edx,.Lk_case1(%rip)
    mov 12(%rbx),%edi
    call xkb_keysym_unicode
    and $2,%edx
    andl $1,.Lk_case1(%rip)
    add .Lk_case1(%rip),%edx
    lea .Lk_four_semi(%rip),%rdi
    cmp $3,%edx
    jne 5f
    lea .Lk_four_alpha(%rip),%rdi
    jmp 5f
3:  mov (%rbx),%eax
    sub $0xff80,%eax
    cmp $63,%eax
    ja 5f
    lea .Lk_four_keypad(%rip),%rdi
5:  lea .Lk_token(%rip),%rsi
6:  movzbl (%rdi),%eax
    mov %al,(%rsi)
    inc %rdi
    inc %rsi
    test %eax,%eax
    jnz 6b
    call .Lk_findtype
    pop %r12
    pop %rbx
    ret

xkb_load:
    push %rbx
    push %r12
    push %r13
    push %r14
    cmp $16777216,%rsi
    ja 8f
    test %rsi,%rsi
    jz 8f
    cmpb $0,-1(%rdi,%rsi)
    jne 8f
    mov %rdi,.Lk_src(%rip)
    lea -1(%rdi,%rsi),%rax
    mov %rax,.Lk_end(%rip)
    lea .Lk_reset_begin(%rip),%rdi
    lea .Lk_reset_end(%rip),%rcx
    sub %rdi,%rcx
    xor %eax,%eax
    rep stosb
    movl $2000000,.Lk_budget(%rip)
    lea .Lk_base_mods(%rip),%r12
    mov $8,%ebx
101: mov (%r12),%rsi
    lea .Lk_token(%rip),%rdi
102: lodsb
    stosb
    test %al,%al
    jnz 102b
    call .Lk_mod
    add $8,%r12
    dec %ebx
    jnz 101b
1:  call .Lk_next
    test %eax,%eax
    jz 3f
    cmp $60,%eax
    jne 11f
    call .Lk_keycode
    test %rax,%rax
    js 9f
    jmp 1b
11: cmp $256,%eax
    jne 1b
    lea .Lk_type_name(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 21f
    lea .Lk_key_name(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 22f
    lea .Lk_modifier_map(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 23f
    lea .Lk_interpret_name(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jnz 24f
    lea .Lk_virtual_modifiers(%rip),%rdi
    call .Lk_is
    test %eax,%eax
    jz 1b
2:  call .Lk_next
    test %eax,%eax
    jz 8f
    cmp $59,%eax
    je 1b
    cmp $256,%eax
    jne 2b
    call .Lk_mod
    jmp 2b
21: call .Lk_type
    jmp 25f
22: call .Lk_keyblock
    jmp 25f
23: call .Lk_modmap
    jmp 25f
24: call .Lk_interpret
25: test %rax,%rax
    js 9f
    jmp 1b
3:  cmpl $0,.Lk_error(%rip)
    jne 8f
    cmpl $0,.Lk_name_count(%rip)
    je 8f
    cmpl $0,.Lk_type_count(%rip)
    je 8f
    # Derive virtual-modifier bindings from compatibility interpretations and
    # real modifier_map key assignments; preserve masks from the actual keymap.
    lea .Lk_keys(%rip),%r12
    mov $1024,%r13d
4:  mov 148(%r12),%r14d
    test %r14d,%r14d
    jz 5f
    movb $0,145(%r12)
    lea .Lk_interprets(%rip),%rdi
    mov .Lk_interpret_count(%rip),%ecx
41: test %ecx,%ecx
    jz 5f
    mov 8(%r12),%eax
    cmp (%rdi),%eax
    jne 42f
    mov 4(%rdi),%eax
    test %eax,%eax
    jz 42f
    bsf %eax,%edx
    imul $40,%rdx,%rdx
    lea .Lk_mods(%rip),%rsi
    or %r14d,32(%rsi,%rdx)
42: add $8,%rdi
    dec %ecx
    jmp 41b
5:  xor %ebx,%ebx
51: cmp $4,%ebx
    jae 6f
    cmpw $0,136(%r12,%rbx,2)
    jne 52f
    mov %ebx,%eax
    shl $5,%eax
    lea 8(%r12,%rax),%rdi
    movzbl 152(%r12,%rbx),%esi
    call .Lk_auto_type
    mov %ax,136(%r12,%rbx,2)
52: inc %ebx
    jmp 51b
6:  add $K_STRIDE,%r12
    dec %r13d
    jnz 4b
    movl $1,.Lk_ready(%rip)
    xor %eax,%eax
    jmp 9f
8:  mov $-22,%rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

xkb_update:
    or %esi,%edi
    or %edx,%edi
    mov %edi,.Lk_effective(%rip)
    mov %ecx,.Lk_group_index(%rip)
    lea .Lk_mods(%rip),%rdi
    mov .Lk_mod_count(%rip),%ecx
    xor %edx,%edx
1:  cmp %ecx,%edx
    jae 3f
    mov 32(%rdi),%eax
    test .Lk_effective(%rip),%eax
    jz 2f
    bts %edx,.Lk_effective(%rip)
2:  add $40,%rdi
    inc %edx
    jmp 1b
3:  ret

xkb_key:
    push %rbx
    push %r12
    push %r13
    lea 8(%rdi),%eax
    cmp $1024,%eax
    jae 8f
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%rbx
    add %rax,%rbx
    mov .Lk_group_index(%rip),%eax
    movzbl 144(%rbx),%ecx
    test %ecx,%ecx
    jz 8f
    cmp %ecx,%eax
    jb 101f
    movzbl 146(%rbx),%edx
    and $0xc0,%edx
    cmp $0x40,%edx
    je 102f
    cmp $0x80,%edx
    je 103f
    xor %edx,%edx
    div %ecx
    mov %edx,%eax
    jmp 101f
102: lea -1(%rcx),%eax
    jmp 101f
103: movzbl 146(%rbx),%eax
    shr $4,%eax
    and $3,%eax
    cmp %ecx,%eax
    jb 101f
    xor %eax,%eax
101: mov %eax,%r12d
    movzwl 136(%rbx,%r12,2),%eax
    test %eax,%eax
    jz 8f
    dec %eax
    imul $K_TYPESIZE,%rax,%rax
    lea .Lk_types(%rip),%rdi
    add %rax,%rdi
    mov %rdi,.Lk_current_type(%rip)
    mov .Lk_effective(%rip),%edx
    and 64(%rdi),%edx
    mov 64(%rdi),%eax
    mov %eax,.Lk_consumed(%rip)
    mov 68(%rdi),%ecx
    add $72,%rdi
    xor %r13d,%r13d
1:  test %ecx,%ecx
    jz 3f
    cmp (%rdi),%edx
    je 2f
    add $8,%rdi
    dec %ecx
    jmp 1b
2:  mov 4(%rdi),%r13d
    mov .Lk_current_type(%rip),%rsi
    mov 68(%rsi),%eax
    sub %ecx,%eax
    mov 584(%rsi,%rax,4),%eax
    not %eax
    and %eax,.Lk_consumed(%rip)
3:  shl $5,%r12d
    lea 8(%rbx,%r12),%rdi
    mov (%rdi,%r13,4),%r12d
    mov %rdi,.Lk_group_ptr(%rip)
    mov (%rdi),%edi
    call xkb_keysym_unicode
    mov %eax,xkb_base_unicode(%rip)
    mov .Lk_group_ptr(%rip),%rdi
    mov 4(%rdi),%edi
    call xkb_keysym_unicode
    mov %eax,xkb_shifted_unicode(%rip)
    testl $2,.Lk_effective(%rip)
    jz 31f
    testl $2,.Lk_consumed(%rip)
    jnz 31f
    mov %r12d,%edi
    call .Lk_upper
    mov %eax,%r12d
31:
    mov %r12d,%edi
    call xkb_keysym_unicode
    mov %eax,%edx
    mov %r12d,%eax
    mov .Lk_effective(%rip),%r8d
    xor %ecx,%ecx
    test $1,%r8d
    jz 4f
    or $1,%ecx
4:  test $8,%r8d
    jz 5f
    or $2,%ecx
5:  test $4,%r8d
    jz 6f
    or $4,%ecx
6:  test $64,%r8d
    jz 7f
    or $8,%ecx
7:  test $2,%r8d
    jz 71f
    or $64,%ecx
71: test $16,%r8d
    jz 9f
    or $128,%ecx
    jmp 9f
8:  xor %eax,%eax
    xor %edx,%edx
    xor %ecx,%ecx
9:  pop %r13
    pop %r12
    pop %rbx
    ret
xkb_repeats:
    lea 8(%rdi),%eax
    cmp $1024,%eax
    jae 1f
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%rdi
    movzbl 145(%rdi,%rax),%eax
    ret
1:  xor %eax,%eax
    ret

.section .rodata
.Lk_none: .asciz "none"
.Lk_modifiers: .asciz "modifiers"
.Lk_map: .asciz "map"
.Lk_preserve: .asciz "preserve"
.Lk_type_name: .asciz "type"
.Lk_key_name: .asciz "key"
.Lk_symbols: .asciz "symbols"
.Lk_repeat: .asciz "repeat"
.Lk_yes: .asciz "Yes"
.Lk_modifier_map: .asciz "modifier_map"
.Lk_interpret_name: .asciz "interpret"
.Lk_virtual_modifiers: .asciz "virtual_modifiers"
.Lk_virtual_modifier: .asciz "virtualModifier"
.Lk_one_level: .asciz "ONE_LEVEL"
.Lk_two_level: .asciz "TWO_LEVEL"
.Lk_alphabetic: .asciz "ALPHABETIC"
.Lk_keypad: .asciz "KEYPAD"
.Lk_four_level: .asciz "FOUR_LEVEL"
.Lk_four_alpha: .asciz "FOUR_LEVEL_ALPHABETIC"
.Lk_four_semi: .asciz "FOUR_LEVEL_SEMIALPHABETIC"
.Lk_four_keypad: .asciz "FOUR_LEVEL_KEYPAD"
.Lk_shift: .asciz "Shift"
.Lk_lock: .asciz "Lock"
.Lk_control: .asciz "Control"
.Lk_mod1: .asciz "Mod1"
.Lk_mod2: .asciz "Mod2"
.Lk_mod3: .asciz "Mod3"
.Lk_mod4: .asciz "Mod4"
.Lk_mod5: .asciz "Mod5"
.balign 8
.Lk_base_mods: .quad .Lk_shift,.Lk_lock,.Lk_control,.Lk_mod1,.Lk_mod2,.Lk_mod3,.Lk_mod4,.Lk_mod5
.include "asm/keysyms.inc"
.include "asm/keysyms_case.inc"
.section .bss
.balign 16
.Lk_src: .skip 8
.Lk_end: .skip 8
.Lk_token: .skip 128
.Lk_kind: .skip 4
.Lk_budget: .skip 4
.Lk_name: .skip 8
.Lk_reset_begin:
.Lk_error: .skip 4
.Lk_ready: .skip 4
.Lk_name_count: .skip 4
.Lk_type_count: .skip 4
.Lk_mod_count: .skip 4
.Lk_interpret_count: .skip 4
.Lk_case1: .skip 4
.Lk_effective: .skip 4
.Lk_group_index: .skip 4
.Lk_consumed: .skip 4
.Lk_current_type: .skip 8
.Lk_group_ptr: .skip 8
.globl xkb_base_unicode,xkb_shifted_unicode
xkb_base_unicode: .skip 4
xkb_shifted_unicode: .skip 4
.balign 8
.Lk_names: .skip 2048*16
.Lk_types: .skip 128*K_TYPESIZE
.Lk_mods: .skip 32*40
.Lk_interprets: .skip 256*8
.Lk_keys: .skip 1024*K_STRIDE
.Lk_reset_end:
.section .note.GNU-stack,"",@progbits

# XKB GetMap client-map reply (types, symbols, modifier map). Masks in the
# wire format already resolve virtual modifiers to the server's real masks.
# This shares the exact lookup engine with serialized Wayland XKB maps.
.section .text
.globl xkb_load_x11
xkb_load_x11:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    cmp $40,%rsi
    jb .Lkx_bad
    cmp $262144,%rsi
    ja .Lkx_bad
    mov %rdi,%r15
    lea (%rdi,%rsi),%r13
    mov 4(%rdi),%eax
    lea 32(,%rax,4),%rax
    cmp %rsi,%rax
    jne .Lkx_bad
    movzwl 12(%rdi),%eax
    and $-8,%eax
    jnz .Lkx_bad
    cmpb $0,14(%rdi)
    jne .Lkx_bad
    movzbl 15(%rdi),%eax
    test %eax,%eax
    jz .Lkx_bad
    cmp $128,%eax
    ja .Lkx_bad
    mov %eax,0(%rsp)
    lea .Lk_reset_begin(%rip),%rdi
    lea .Lk_reset_end(%rip),%rcx
    sub %rdi,%rcx
    xor %eax,%eax
    rep stosb
    mov 0(%rsp),%eax
    mov %eax,.Lk_type_count(%rip)
    lea 40(%r15),%rbx
    lea .Lk_types(%rip),%r12
.Lkx_type:
    lea 8(%rbx),%rax
    cmp %r13,%rax
    ja .Lkx_bad
    movzbl (%rbx),%eax
    mov %eax,64(%r12)
    movzbl 4(%rbx),%eax
    test %eax,%eax
    jz .Lkx_bad
    cmp $8,%eax
    ja .Lkx_bad
    mov %eax,12(%rsp)
    movzbl 5(%rbx),%r14d
    cmp $64,%r14d
    ja .Lkx_bad
    mov %r14d,68(%r12)
    movzbl 6(%rbx),%eax
    cmp $1,%eax
    ja .Lkx_bad
    mov %eax,8(%rsp)
    add $8,%rbx
    xor %edx,%edx
.Lkx_map:
    cmp %r14d,%edx
    jae .Lkx_preserve
    lea 8(%rbx),%rax
    cmp %r13,%rax
    ja .Lkx_bad
    movzbl 1(%rbx),%eax
    cmpb $0,(%rbx)
    jne 1f
    mov $-1,%eax
1:  mov %eax,72(%r12,%rdx,8)
    movzbl 2(%rbx),%eax
    cmp 12(%rsp),%eax
    jae .Lkx_bad
    mov %eax,76(%r12,%rdx,8)
    add $8,%rbx
    inc %edx
    jmp .Lkx_map
.Lkx_preserve:
    cmpl $0,8(%rsp)
    je .Lkx_type_next
    xor %edx,%edx
1:  cmp %r14d,%edx
    jae .Lkx_type_next
    lea 4(%rbx),%rax
    cmp %r13,%rax
    ja .Lkx_bad
    movzbl (%rbx),%eax
    mov %eax,584(%r12,%rdx,4)
    add $4,%rbx
    inc %edx
    jmp 1b
.Lkx_type_next:
    add $K_TYPESIZE,%r12
    decl 0(%rsp)
    jnz .Lkx_type
    movzbl 17(%r15),%eax
    mov %eax,4(%rsp)
    movzbl 20(%r15),%eax
    mov %eax,0(%rsp)
.Lkx_key:
    cmpl $0,0(%rsp)
    je .Lkx_mods
    mov 4(%rsp),%eax
    cmp $256,%eax
    jae .Lkx_bad
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%r12
    add %rax,%r12
    lea 8(%rbx),%rax
    cmp %r13,%rax
    ja .Lkx_bad
    movzbl 4(%rbx),%eax
    mov %al,146(%r12)
    and $15,%eax
    cmp $4,%eax
    ja .Lkx_bad
    mov %al,144(%r12)
    mov %eax,%r14d
    movzbl 5(%rbx),%ecx
    cmp $8,%ecx
    ja .Lkx_bad
    mov %ecx,16(%rsp)
    imul %ecx,%eax
    movzwl 6(%rbx),%edx
    cmp %edx,%eax
    jne .Lkx_bad
    lea 8(%rbx,%rdx,4),%rax
    cmp %r13,%rax
    ja .Lkx_bad
    mov %rax,24(%rsp)
    movb $1,145(%r12)
    xor %edx,%edx
1:  cmp %r14d,%edx
    jae .Lkx_key_next
    movzbl (%rbx,%rdx),%eax
    cmp .Lk_type_count(%rip),%eax
    jae .Lkx_bad
    inc %eax
    mov %ax,136(%r12,%rdx,2)
    mov 16(%rsp),%eax
    mov %al,152(%r12,%rdx)
    imul %edx,%eax
    lea 8(%rbx,%rax,4),%rsi
    mov %edx,%eax
    shl $5,%eax
    lea 8(%r12,%rax),%rdi
    mov 16(%rsp),%ecx
    rep movsl
    inc %edx
    jmp 1b
.Lkx_key_next:
    mov 24(%rsp),%rbx
    incl 4(%rsp)
    decl 0(%rsp)
    jmp .Lkx_key
.Lkx_mods:
    movzbl 33(%r15),%ecx
    lea (%rbx,%rcx,2),%rax
    add $3,%rax
    and $-4,%rax
    cmp %r13,%rax
    jne .Lkx_bad
1:  test %ecx,%ecx
    jz .Lkx_success
    movzbl (%rbx),%eax
    imul $K_STRIDE,%rax,%rax
    lea .Lk_keys(%rip),%rdi
    add %rax,%rdi
    movzbl 1(%rbx),%eax
    mov %eax,148(%rdi)
    movb $0,145(%rdi)
    add $2,%rbx
    dec %ecx
    jmp 1b
.Lkx_success:
    movl $1,.Lk_ready(%rip)
    xor %eax,%eax
    jmp .Lkx_done
.Lkx_bad:
    mov $-71,%rax
.Lkx_done:
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
