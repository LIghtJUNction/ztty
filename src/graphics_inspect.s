# Deterministic, pointer-free graphics metadata for tests and diagnostics.
.include "graphics.inc"
.section .text
.global gfx_dump_json
gfx_dump_json:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    lea gj_begin(%rip),%rdi
    call append_string
    lea gfx_images(%rip),%rbx
    mov $256,%r12d
    xor %r13d,%r13d
1:  cmpl $0,GI_USED(%rbx)
    je 4f
    test %r13d,%r13d
    jz 2f
    mov $44,%edi
    call append_byte
2:  inc %r13d
    mov $123,%edi
    call append_byte
    lea gj_image_fields(%rip),%r14
3:  mov (%r14),%rdi
    test %rdi,%rdi
    jz 31f
    call append_string
    mov 8(%r14),%eax
    mov (%rbx,%rax),%edi
    call append_number
    add $16,%r14
    jmp 3b
31: lea gj_crc(%rip),%rdi
    call append_string
    mov GI_PIXELS(%rbx),%rdi
    mov GI_BYTES(%rbx),%rsi
    call z_crc32
    mov %eax,%edi
    call append_number
    mov $125,%edi
    call append_byte
4:  add $GI_SIZE,%rbx
    dec %r12d
    jnz 1b
    lea gj_placements(%rip),%rdi
    call append_string
    lea gfx_placements(%rip),%rbx
    mov $1024,%r12d
    xor %r13d,%r13d
5:  cmpl $0,GP_USED(%rbx)
    je 9f
    test %r13d,%r13d
    jz 6f
    mov $44,%edi
    call append_byte
6:  inc %r13d
    lea gj_image_id(%rip),%rdi
    call append_string
    mov GP_IMAGE(%rbx),%eax
    imul $GI_SIZE,%rax,%rax
    lea gfx_images(%rip),%rdx
    mov GI_ID(%rdx,%rax),%edi
    call append_number
    mov %rbx,%rdi
    call gfx_geometry
    lea gj_placement_fields(%rip),%r14
7:  mov (%r14),%rdi
    test %rdi,%rdi
    jz 8f
    call append_string
    mov 8(%r14),%eax
    mov (%rbx,%rax),%edi
    cmpl $0,12(%r14)
    je 71f
    call gj_signed
    jmp 72f
71: call append_number
72: add $16,%r14
    jmp 7b
8:  mov $125,%edi
    call append_byte
9:  add $GP_SIZE,%rbx
    dec %r12d
    jnz 5b
    lea gj_pending(%rip),%rdi
    call append_string
    call gfx_scene
    mov G_SCENE_PENDING_LEN(%rax),%rdi
    call append_number
    lea gj_end(%rip),%rdi
    call append_string
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
gj_signed:
    test %edi,%edi
    jns append_number
    push %rbx
    mov %edi,%ebx
    mov $45,%edi
    call append_byte
    neg %ebx
    mov %ebx,%edi
    call append_number
    pop %rbx
    ret
.section .rodata
gj_begin: .asciz ",\"graphics\":{\"images\":["
gj_placements: .asciz "],\"placements\":["
gj_image_id: .asciz "{\"image\":"
gj_crc: .asciz ",\"crc32\":"
gj_pending: .asciz "],\"pending_bytes\":"
gj_end: .asciz "}"
.macro image_field name,offset
gj_i_\name: .asciz ",\"\name\":"
.endm
gj_i_id: .asciz "\"id\":"
image_field number,GI_NUMBER
image_field width,GI_WIDTH
image_field height,GI_HEIGHT
image_field bytes,GI_BYTES
image_field scene,GI_SCENE
image_field frames,GI_FRAME_COUNT
.macro placement_field name
gj_p_\name: .asciz ",\"\name\":"
.endm
placement_field id
placement_field scene
placement_field col
placement_field row
placement_field sx
placement_field sy
placement_field sw
placement_field sh
placement_field width
placement_field height
placement_field columns
placement_field rows
placement_field x_offset
placement_field y_offset
placement_field z
placement_field flags
placement_field parent_image
placement_field parent_placement
placement_field horizontal
placement_field vertical
.balign 8
.macro field label,offset,signed=0
    .quad \label
    .long \offset,\signed
.endm
gj_image_fields:
    field gj_i_id,GI_ID
    field gj_i_number,GI_NUMBER
    field gj_i_width,GI_WIDTH
    field gj_i_height,GI_HEIGHT
    field gj_i_bytes,GI_BYTES
    field gj_i_scene,GI_SCENE
    field gj_i_frames,GI_FRAME_COUNT
    .quad 0,0
gj_placement_fields:
    field gj_p_id,GP_ID
    field gj_p_scene,GP_SCENE
    field gj_p_col,GP_COL,1
    field gj_p_row,GP_ROW,1
    field gj_p_sx,GP_SX
    field gj_p_sy,GP_SY
    field gj_p_sw,GP_SW
    field gj_p_sh,GP_SH
    field gj_p_width,GP_WIDTH
    field gj_p_height,GP_HEIGHT
    field gj_p_columns,GP_COLS
    field gj_p_rows,GP_ROWS
    field gj_p_x_offset,GP_XOFF
    field gj_p_y_offset,GP_YOFF
    field gj_p_z,GP_Z,1
    field gj_p_flags,GP_FLAGS
    field gj_p_parent_image,GP_PARENT_IMAGE
    field gj_p_parent_placement,GP_PARENT_PLACEMENT
    field gj_p_horizontal,GP_HORIZONTAL,1
    field gj_p_vertical,GP_VERTICAL,1
    .quad 0,0
.section .note.GNU-stack,"",@progbits
