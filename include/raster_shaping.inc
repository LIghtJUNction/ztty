# Complete-grapheme fallback, bounded OpenType run caching, and fixed-cell
# placement. The Unicode model remains authoritative for text and cell widths.
.include "shaping.inc"
.section .text
.globl frontend_resolve_cluster
.globl frontend_shape_cache_hits,frontend_shape_cache_misses

.Lrs_hash: # rdi bytes,esi len -> rax FNV1a64
    movabs $0xcbf29ce484222325,%rax
    movabs $0x100000001b3,%r8
    xor %ecx,%ecx
1:  cmp %esi,%ecx
    jae 9f
    movzbl (%rdi,%rcx),%edx
    xor %rdx,%rax
    imul %r8,%rax
    inc %ecx
    jmp 1b
9:  ret

# face covers all visible scalars in the current grapheme. Join controls,
# variation selectors and format controls are shaping data, not missing text.
.Lrs_covers: # rdi face -> bool
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8,%rsp
    mov %rdi,%rbx
    mov .Lrs_resolve_text(%rip),%r12
    mov .Lrs_resolve_len(%rip),%eax
    lea (%r12,%rax),%r13
1:  cmp %r13,%r12
    jae 7f
    mov %r12,%rdi
    call term_utf8_decode
    add %rdx,%r12
    mov %eax,%r14d
    cmp $0x200c,%eax
    je 1b
    cmp $0x200d,%eax
    je 1b
    lea -0xfe00(%rax),%edx
    cmp $15,%edx
    jbe 1b
    lea -0xe0000(%rax),%edx
    cmp $0x1ff,%edx
    jbe 1b
    lea -0x202a(%rax),%edx
    cmp $4,%edx
    jbe 1b
    lea -0x2066(%rax),%edx
    cmp $3,%edx
    jbe 1b
    mov %rbx,%rdi
    mov %eax,%esi
    call font_glyph
    test %eax,%eax
    jnz 1b
    # Controls and soft hyphen are intentionally zero-width during shaping.
    cmp $0x20,%r14d
    jb 1b
    cmp $0x7f,%r14d
    je 1b
    cmp $0xad,%r14d
    je 1b
    xor %eax,%eax
    jmp 9f
7:  mov $1,%eax
9:  add $8,%rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

frontend_resolve_cluster: # valid UTF8 complete grapheme, len -> face
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lpf_resolve
.Lrs_resolve_original:
    # A non-color primary covering this byte is selected by both default and
    # explicit-text presentation. Other faces retain whole-cluster caching:
    # the scalar cache itself does not distinguish presentation modes.
    cmp $1,%esi
    jne .Lrs_resolve_general
    movzbl (%rdi),%ecx
    lea -32(%rcx),%edx
    cmp $94,%edx
    ja .Lrs_resolve_general
    mov frontend_font_face(%rip),%rax
    test %rax,%rax
    jz .Lrs_resolve_general
    cmpq $0,F_CBDT(%rax)
    jne .Lrs_resolve_general
    cmpq $0,F_SBIX(%rax)
    jne .Lrs_resolve_general
    cmpq $0,F_COLR(%rax)
    jne .Lrs_resolve_general
    mov %ecx,%r8d
    shl $4,%r8d
    lea .Lr_resolved(%rip),%r9
    add %r8,%r9
    cmp (%r9),%ecx
    jne .Lrs_resolve_ascii_miss
    cmpl $0,4(%r9)
    je .Lrs_resolve_general
    cmp 8(%r9),%rax
    jne .Lrs_resolve_general
    jmp .Lrs_resolve_ascii_primary
.Lrs_resolve_ascii_miss:
    FRONTEND_ROWS_MISS
    push %rdi
    mov %ecx,%edi
    call frontend_resolve
    pop %rdi
    test %edx,%edx
    jz .Lrs_resolve_ascii_missing
    cmp frontend_font_face(%rip),%rax
    jne .Lrs_resolve_ascii_missing
.Lrs_resolve_ascii_primary:
    # Preflight only observes cache state; real rendering retains the original
    # generic-bucket eviction even when the primary answers ASCII directly.
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lrs_resolve_ascii_return
    movzbl (%rdi),%ecx
    xor $0x25,%ecx
    imul $0xb3,%ecx,%ecx
    movzbl %cl,%ecx
    lea .Lrs_resolve_slots(%rip),%r8
    movzwl (%r8,%rcx,2),%ecx
    test %ecx,%ecx
    jz .Lrs_resolve_ascii_return
    lea .Lrs_resolve_cache(%rip),%r8
    # The slot is the record's qword offset plus one; face is at byte offset8.
    movq $0,(%r8,%rcx,8)
.Lrs_resolve_ascii_return:
    ret
.Lrs_resolve_ascii_missing:
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jz .Lrs_resolve_ascii_general
    xor %eax,%eax
    ret
.Lrs_resolve_ascii_general:
    mov $1,%esi
.Lrs_resolve_general:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,.Lrs_resolve_text(%rip)
    mov %esi,.Lrs_resolve_len(%rip)
    movq $0,.Lrs_resolve_entry(%rip)
    test %esi,%esi
    jz .Lrs_resolve_default
    cmp $256,%esi
    ja 1f
    call .Lrs_hash
    mov %rax,%r14
    movzbl %al,%edx
    # Buckets retain direct-map replacement, but acquire dense storage only
    # when used. A u16 holds the qword offset plus one (zero means unused).
    lea .Lrs_resolve_slots(%rip),%r15
    movzwl (%r15,%rdx,2),%ecx
    test %ecx,%ecx
    jnz .Lrs_resolve_slot
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lrs_resolve_miss
    mov .Lrs_resolve_units(%rip),%ecx
    lea 288/8(%rcx),%r8d
    mov %r8d,.Lrs_resolve_units(%rip)
    inc %ecx
    mov %cx,(%r15,%rdx,2)
.Lrs_resolve_slot:
    lea .Lrs_resolve_cache(%rip),%r15
    lea -8(%r15,%rcx,8),%r15
    mov %r15,.Lrs_resolve_entry(%rip)
    cmp 16(%r15),%rax
    jne .Lrs_resolve_miss
    mov frontend_generation(%rip),%eax
    cmp (%r15),%eax
    jne .Lrs_resolve_miss
    mov .Lrs_resolve_len(%rip),%ecx
    cmp 4(%r15),%ecx
    jne .Lrs_resolve_miss
    cmpq $0,8(%r15)
    je .Lrs_resolve_miss
    lea 24(%r15),%rdi
    mov .Lrs_resolve_text(%rip),%rsi
    repe cmpsb
    jne .Lrs_resolve_miss
    mov 8(%r15),%rax
    jmp .Lrs_resolve_return
.Lrs_resolve_miss:
    FRONTEND_ROWS_MISS
    mov %r14,.Lrs_resolve_hash(%rip)
1:  mov .Lrs_resolve_text(%rip),%rdi
    call term_utf8_decode
    mov %eax,.Lrs_base_cp(%rip)
    mov .Lrs_resolve_text(%rip),%r12
    mov .Lrs_resolve_len(%rip),%eax
    lea (%r12,%rax),%r13
    xor %r14d,%r14d #0default,1text,2emoji
2:  cmp %r13,%r12
    jae 3f
    mov %r12,%rdi
    call term_utf8_decode
    add %rdx,%r12
    cmp $0xfe0e,%eax
    jne 21f
    mov $1,%r14d
21: cmp $0xfe0f,%eax
    jne 2b
    mov $2,%r14d
    jmp 2b
3:  mov %r14d,.Lrs_presentation(%rip)
    mov .Lrs_base_cp(%rip),%edi
    cmp $2,%r14d
    jne 31f
    call frontend_emoji_resolve
    testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lrs_resolve_return
    test %rax,%rax
    jnz 4f
    mov .Lrs_base_cp(%rip),%edi
31: cmp $1,%r14d
    jne 32f
    call frontend_resolve_text
    jmp 4f
32: call frontend_resolve
4:  testl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    jnz .Lrs_resolve_return
    mov %rax,%r15
    mov %rax,%rdi
    call .Lrs_covers
    test %eax,%eax
    jnz 7f
    xor %ebx,%ebx
5:  cmp .Lr_fallback_count(%rip),%ebx
    jae 6f
    lea .Lr_fallbacks(%rip),%rax
    mov (%rax,%rbx,8),%r12
    inc %ebx
    cmp %r15,%r12
    je 5b
    cmpl $1,.Lrs_presentation(%rip)
    jne 51f
    cmpq $0,F_CBDT(%r12)
    jne 5b
    cmpq $0,F_SBIX(%r12)
    jne 5b
    cmpq $0,F_COLR(%r12)
    jne 5b
51: mov %r12,%rdi
    call .Lrs_covers
    test %eax,%eax
    jz 5b
    mov %r12,%r15
    jmp 7f
6:  cmpl $62,.Lr_fallback_count(%rip)
    jae 7f
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jz .Lrs_resolve_discover
    orl $FR_PREFETCH_STOP,.Lrows_flags(%rip)
    xor %eax,%eax
    jmp .Lrs_resolve_return
.Lrs_resolve_discover:
    call .Lr_catalog_init
    xor %ebx,%ebx
61: cmp .Lr_catalog_count(%rip),%ebx
    jae 7f
    lea .Lr_catalog_offsets(%rip),%rdi
    mov (%rdi,%rbx,4),%eax
    lea .Lr_catalog(%rip),%rdi
    add %rax,%rdi
    xor %esi,%esi
    call font_open_mapped
    test %rax,%rax
    js 65f
    mov %rax,%r12
    cmpl $1,.Lrs_presentation(%rip)
    jne 62f
    cmpq $0,F_CBDT(%r12)
    jne 64f
    cmpq $0,F_SBIX(%r12)
    jne 64f
    cmpq $0,F_COLR(%r12)
    jne 64f
62: mov %r12,%rdi
    call .Lrs_covers
    test %eax,%eax
    jz 64f
    mov .Lr_fallback_count(%rip),%edx
    lea .Lr_fallbacks(%rip),%rax
    mov %r12,(%rax,%rdx,8)
    incl .Lr_fallback_count(%rip)
    FRONTEND_ROWS_FONT_CHANGED
    mov %r12,%r15
    jmp 7f
64: mov %r12,%rdi
    call font_close
65: inc %ebx
    jmp 61b
7:  testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz 8f
    mov .Lrs_resolve_entry(%rip),%rbx
    test %rbx,%rbx
    jz 8f
    mov frontend_generation(%rip),%eax
    mov %eax,(%rbx)
    mov .Lrs_resolve_len(%rip),%ecx
    mov %ecx,4(%rbx)
    mov %r15,8(%rbx)
    mov .Lrs_resolve_hash(%rip),%rax
    mov %rax,16(%rbx)
    lea 24(%rbx),%rdi
    mov .Lrs_resolve_text(%rip),%rsi
    rep movsb
8:  mov %r15,%rax
    jmp .Lrs_resolve_return
.Lrs_resolve_default:
    mov frontend_font_face(%rip),%rax
.Lrs_resolve_return:
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Direct-mapped buckets use dense 32-byte records and the same 512 KiB arena.
# Each u16 bucket holds a qword offset; zero selects an immutable empty tag.
# Hash matches verify face, pixels, generation, length and every UTF-8 byte.
.Lrs_shape: # face,bytes,len -> rax glyphs,edx count,negative on failure
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rdi,%r12
    mov %rsi,%r13
    mov %edx,%r14d
    cmp $16384,%edx
    ja .Lrs_shape_large
    mov %rsi,%rdi
    mov %edx,%esi
    call .Lrs_hash
    mov %rax,.Lrs_cache_hash(%rip)
    mov %eax,%edx
    and $511,%edx
    lea .Lrs_shape_slots(%rip),%r15
    movzwl (%r15,%rdx,2),%edx
    lea .Lrs_cache_records(%rip),%r15
    lea (%r15,%rdx,8),%r15
    cmp (%r15),%r12
    jne 2f
    cmp 8(%r15),%rax
    jne 2f
    cmp 20(%r15),%r14w # Input and output counts are bounded by 16384.
    jne 2f
    mov frontend_generation(%rip),%eax
    cmp 28(%r15),%eax
    jne 2f
    mov frontend_font_pixels(%rip),%eax
    cmp 16(%r15),%eax
    jne 2f
    mov 24(%r15),%eax
    lea .Lrs_arena(%rip),%rbx
    add %rax,%rbx
    mov %rbx,%rdi
    mov %r13,%rsi
    mov %r14d,%ecx
    repe cmpsb
    jne 2f
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lrs_shape_hit_return
    incq frontend_shape_cache_hits(%rip)
.Lrs_shape_hit_return:
    lea 7(%r14),%eax
    and $-8,%eax
    add %rbx,%rax
    movzwl 22(%r15),%edx
    jmp 9f
2:  testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lrs_shape_prefetch_miss
    incq frontend_shape_cache_misses(%rip)
    testl $FR_PREFETCH_READY,.Lrows_flags(%rip)
    jz .Lrs_shape_original_miss
    call .Lpf_take
    test %eax,%eax
    jns .Lrs_shape_publish
.Lrs_shape_original_miss:
    mov $16384,%r9d
.Lrs_shape_execute:
    mov %r12,%rdi
    mov %r13,%rsi
    mov %r14d,%edx
    mov frontend_font_pixels(%rip),%ecx
    lea .Lrs_uncached(%rip),%r8
    call font_shape
    test %rax,%rax
    js 9f
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jnz .Lrs_shape_prefetch_result
.Lrs_shape_publish:
    mov %eax,%ebx
    lea 7(%r14),%eax
    and $-8,%eax
    mov %eax,.Lrs_text_aligned(%rip)
    imul $24,%ebx,%edx
    add %edx,%eax
    mov %eax,.Lrs_cache_size(%rip)
    add .Lrs_arena_used(%rip),%eax
    cmp $524288,%eax
    jbe 3f
    # Old records are unreachable once their bucket map is empty. Clearing
    # only the map preserves laziness of unused descriptor pages.
    lea .Lrs_shape_slots(%rip),%rdi
    xor %eax,%eax
    mov $512*2/8,%ecx
    rep stosq
    movl $0,.Lrs_shape_units(%rip)
    movl $0,.Lrs_arena_used(%rip)
3:  # Allocate only after shaping succeeded. Re-read after an arena reset;
    # a hash collision always reuses its existing record and replacement slot.
    mov .Lrs_cache_hash(%rip),%edx
    and $511,%edx
    lea .Lrs_shape_slots(%rip),%r15
    movzwl (%r15,%rdx,2),%ecx
    test %ecx,%ecx
    jnz 31f
    mov .Lrs_shape_units(%rip),%ecx
    add $32/8,%ecx
    mov %ecx,.Lrs_shape_units(%rip)
    mov %cx,(%r15,%rdx,2)
31: lea .Lrs_cache_records(%rip),%r15
    lea (%r15,%rcx,8),%r15
    mov .Lrs_arena_used(%rip),%eax
    mov %eax,24(%r15)
    lea .Lrs_arena(%rip),%rdi
    add %rax,%rdi
    mov %r13,%rsi
    mov %r14d,%ecx
    rep movsb
    mov .Lrs_arena_used(%rip),%eax
    add .Lrs_text_aligned(%rip),%eax
    lea .Lrs_arena(%rip),%rdi
    add %rax,%rdi
    mov %rdi,%r13
    lea .Lrs_uncached(%rip),%rsi
    lea (%rbx,%rbx,2),%ecx
    rep movsq
    mov %r12,(%r15)
    mov .Lrs_cache_hash(%rip),%rax
    mov %rax,8(%r15)
    mov frontend_font_pixels(%rip),%eax
    mov %eax,16(%r15)
    mov %r14w,20(%r15)
    mov %bx,22(%r15)
    mov frontend_generation(%rip),%eax
    mov %eax,28(%r15)
    mov .Lrs_cache_size(%rip),%eax
    add %eax,.Lrs_arena_used(%rip)
    mov %r13,%rax
    mov %ebx,%edx
    jmp 9f
.Lrs_shape_prefetch_miss:
    call .Lpf_prepared
    test %rax,%rax
    jns 9f
    mov .Lrows_prefetch(%rip),%rax
    test %rax,%rax
    jz .Lrs_shape_large
    mov $FP_GLYPHS,%r9d
    sub FP_GLYPH_USED(%rax),%r9d
    jz .Lrs_shape_large
    jmp .Lrs_shape_execute
.Lrs_shape_prefetch_result:
    mov %eax,%edx
    lea .Lrs_uncached(%rip),%rax
    jmp 9f
.Lrs_shape_large:
    mov $-7,%rax
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Horizontal resampling reads each source glyph cache entry directly. At most
# 8192 destination columns are visible for one bitmap; no scaled bitmap is kept.
.Lrs_blit: # bitmap,x,baseline,RGB,scale16.16 (<=16x)
    cmp $65536,%r8d
    je .Lr_blit
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $48,%rsp
    mov %rdi,%rbx
    or $0xff000000,%ecx
    mov %ecx,0(%rsp)
    mov %edx,4(%rsp)
    mov .Lr_surface(%rip),%r12
    cmpl $120,.Lrd_scale(%rip)
    je .Lrd_shaped_pixels
    mov %r8d,32(%rsp)
    mov %r12,%rdi
    call frontend_device_point
    mov %eax,36(%rsp)
    mov %edx,4(%rsp)
    mov %r12,%rdi
    lea .Lrd_surface(%rip),%rsi
    call frontend_device_surface
    mov %rax,%r12
    mov 36(%rsp),%esi
    mov 32(%rsp),%r8d
.Lrd_shaped_pixels:
    # Caller-saved lanes are initialized after the device-scale helpers.
    pxor %xmm4,%xmm4
    pcmpeqw %xmm5,%xmm5
    psrlw $15,%xmm5
    psllw $7,%xmm5 # 128 for exact divide-by-255 rounding.
    pcmpeqw %xmm6,%xmm6
    psrlw $8,%xmm6 # 255 in each unsigned word.
    movslq 20(%rbx),%rax
    mov %r8d,%ecx
    imul %rcx,%rax
    add $32768,%rax
    sar $16,%rax
    add %esi,%eax
    mov %eax,8(%rsp)
    mov 8(%rbx),%eax
    imul %rcx,%rax
    add $32768,%rax
    shr $16,%rax
    test %eax,%eax
    jz 9f
    cmp $8192,%eax
    ja 9f
    mov %eax,12(%rsp)
    mov 8(%rsp),%ecx
    xor %edx,%edx
    test %ecx,%ecx
    cmovs %edx,%ecx
    mov %ecx,16(%rsp)
    add 8(%rsp),%eax
    cmp R_WIDTH(%r12),%eax
    cmovg R_WIDTH(%r12),%eax
    cmp %ecx,%eax
    jle 9f
    sub %ecx,%eax
    mov %eax,20(%rsp)
    xor %r10d,%r10d
    lea .Lrs_xmap(%rip),%rdi
1:  cmp 20(%rsp),%r10d
    jae 2f
    mov 16(%rsp),%eax
    add %r10d,%eax
    sub 8(%rsp),%eax
    mov 8(%rbx),%ecx
    imul %rcx,%rax
    xor %edx,%edx
    mov 12(%rsp),%ecx
    div %rcx
    mov %eax,(%rdi,%r10,4)
    inc %r10d
    jmp 1b
2:  mov 4(%rsp),%eax
    sub 24(%rbx),%eax
    mov %eax,4(%rsp)
    FRONTEND_ROWS_BITMAP 16(%rsp),4(%rsp),20(%rsp),12(%rbx),%r12
    movl $0,24(%rsp)
.Lrs_blit_row:
    mov 24(%rsp),%r14d
    cmp 12(%rbx),%r14d
    jae 9f
    mov 4(%rsp),%eax
    add %r14d,%eax
    js 8f
    cmp R_HEIGHT(%r12),%eax
    jae 8f
    imul R_STRIDE(%r12),%eax
    mov R_PIXELS(%r12),%r15
    add %rax,%r15
    mov 16(%rsp),%eax
    lea (%r15,%rax,4),%r15
    mov 16(%rbx),%eax
    imul %r14d,%eax
    mov (%rbx),%r13
    add %rax,%r13
    xor %r10d,%r10d
3:  cmp 20(%rsp),%r10d
    jae 8f
    lea .Lrs_xmap(%rip),%rax
    mov (%rax,%r10,4),%eax
    cmpl $1,32(%rbx)
    je 31f
    movzbl (%r13,%rax),%r8d
    mov 0(%rsp),%r9d
    jmp 32f
31: mov (%r13,%rax,4),%r9d
    mov %r9d,%r8d
    shr $24,%r8d
32: test %r8d,%r8d
    jz 7f
    cmp $255,%r8d
    je 6f
    mov (%r15,%r10,4),%r11d
    jmp .Lrs_blend
6:
.Lrs_blit_store:  mov %r9d,(%r15,%r10,4)
7:  inc %r10d
    jmp 3b
8:  incl 24(%rsp)
    jmp .Lrs_blit_row
9:  add $48,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# Keep transparent/opaque scanlines in a compact pixel loop.
.Lrs_blend:
    # Blend all four channels in parallel; keep malformed premultiplied
    # inputs on the scalar path, preserving its wider intermediate/OR behavior.
    movd %r9d,%xmm0
    movd %r11d,%xmm1
    punpcklbw %xmm4,%xmm0
    punpcklbw %xmm4,%xmm1
    movd %r8d,%xmm2
    pshuflw $0,%xmm2,%xmm2
    cmpl $1,32(%rbx)
    jne .Lrs_blend_gray
    movdqa %xmm0,%xmm3
    psubusw %xmm2,%xmm3
    movq %xmm3,%rax
    test %rax,%rax
    jnz .Lrs_blend_scalar
    pmullw %xmm6,%xmm0
    jmp .Lrs_blend_channels
.Lrs_blend_gray:
    pmullw %xmm2,%xmm0
.Lrs_blend_channels:
    movdqa %xmm6,%xmm3
    psubw %xmm2,%xmm3
    pmullw %xmm3,%xmm1
    paddw %xmm1,%xmm0
    paddw %xmm5,%xmm0
    movdqa %xmm0,%xmm1
    psrlw $8,%xmm1
    paddw %xmm1,%xmm0
    psrlw $8,%xmm0
    packuswb %xmm4,%xmm0
    movd %xmm0,%r9d
    jmp .Lrs_blit_store
.Lrs_blend_scalar:
    xor %edi,%edi
    xor %ecx,%ecx
4:  mov %r9d,%eax
    and $255,%eax
    cmpl $1,32(%rbx)
    jne 41f
    imul $255,%eax,%eax
    jmp 42f
41: imul %r8d,%eax
42: mov %r11d,%edx
    and $255,%edx
    mov $255,%esi
    sub %r8d,%esi
    imul %esi,%edx
    add %edx,%eax
    add $128,%eax
    mov %eax,%edx
    shr $8,%edx
    add %edx,%eax
    shr $8,%eax
    shl %cl,%eax
    or %eax,%edi
    shr $8,%r9d
    shr $8,%r11d
    add $8,%ecx
    cmp $32,%ecx
    jb 4b
    mov %edi,%r9d
    jmp .Lrs_blit_store

.include "raster_shaping_runs.inc"
.section .data
.balign 8
frontend_shape_cache_hits: .quad 0
frontend_shape_cache_misses: .quad 0
.section .bss
.balign 16
.Lrs_resolve_cache: .skip 288*256
.Lrs_resolve_slots: .skip 256*2
.Lrs_resolve_units: .skip 4
.balign 8
.Lrs_resolve_text: .skip 8
.Lrs_resolve_entry: .skip 8
.Lrs_resolve_hash: .skip 8
.Lrs_resolve_len: .skip 4
.Lrs_base_cp: .skip 4
.Lrs_presentation: .skip 4
# Keep the full legacy cache reservation and every following BSS address.
# Align the compact metadata relative to the existing resolver block without
# increasing the input section alignment. All 512 buckets and records remain.
.Lrs_cache:
.skip (-(. - .Lrs_resolve_cache)) & 63
.Lrs_shape_slots: .skip 512*2
.Lrs_shape_units: .skip 4
.balign 8
.Lrs_cache_records: .skip 32*(1+512) # The first record is never written.
.skip 40*512-(. - .Lrs_cache)
.Lrs_arena: .skip 524288
# These phases do not overlap: config parsing; shape output until its arena
# copy completes; boundary construction until .Lrs_next is complete; and each
# glyph's horizontal map. The largest phase determines the unchanged capacity.
.Lrs_uncached: .skip 16384*24
# Preserve the complete old capacity and every following BSS address.
.skip 12
.balign 8
.skip 8
.set .Lrs_xmap,.Lrs_uncached
.skip 8192*4

# Independent scalar controls outlive the aliased per-call workspace above.
# Preserve their relative offsets; only the initial four bytes are padding.
.pushsection .bss.hot_extra,"aw",@nobits
.balign 8
.skip 4
.Lrs_arena_used: .skip 4
.Lrs_cache_size: .skip 4
.Lrs_text_aligned: .skip 4
.balign 8
.Lrs_cache_hash: .skip 8
.popsection
