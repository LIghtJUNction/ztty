.include "session.inc"
.section .text
.globl session_view_metadata
.macro vm_text label
    lea \label(%rip),%rdi
    call mcp_json_z
.endm
# Append native attachment fields and close the enclosing metadata object.
session_view_metadata:
    push %rbx
    mov %rdi,%rbx
    vm_text .Lvm_backend
    cmpl $0,S_ATTACH(%rbx)
    je 1f
    mov S_VIEW_BACKEND(%rbx),%edi
    call .Lvm_backend_name
    jmp 2f
1:  vm_text .Lvm_null
2:  vm_text .Lvm_last_backend
    mov S_VIEW_BACKEND(%rbx),%edi
    call .Lvm_backend_name
    vm_text .Lvm_readonly
    xor %edi,%edi
    cmpl $0,S_ATTACH(%rbx)
    je 3f
    mov S_VIEW_READONLY(%rbx),%edi
3:  call mcp_json_true
    vm_text .Lvm_attachment
    mov S_VIEW_TOKEN(%rbx),%rdi
    call .Lvm_optional_id
    vm_text .Lvm_workspace
    mov S_VIEW_WORKSPACE(%rbx),%rdi
    call .Lvm_optional_id
    vm_text .Lvm_visible
    mov S_ATTACH(%rbx),%edi
    and S_VIEW_VISIBLE(%rbx),%edi
    call mcp_json_true
    vm_text .Lvm_window
    mov S_VIEW_WINDOW(%rbx),%rdi
    call .Lvm_optional_id
    mov %rbx,%rdi
    call session_ssh_info
    mov $125,%edi
    call mcp_json_byte
    pop %rbx
    ret
.Lvm_optional_id:
    cmpl $0,S_ATTACH(%rbx)
    je 1f
    test %rdi,%rdi
    jz 1f
    jmp mcp_json_u64
1:  lea .Lvm_null(%rip),%rdi
    jmp mcp_json_z
.Lvm_backend_name:
    cmp $1,%edi
    je 1f
    cmp $2,%edi
    je 2f
    lea .Lvm_null(%rip),%rdi
    jmp mcp_json_z
1:  lea .Lvm_x11(%rip),%rdi
    jmp mcp_json_quote_z
2:  lea .Lvm_wayland(%rip),%rdi
    jmp mcp_json_quote_z
.section .rodata
.Lvm_backend: .asciz ",\"backend\":"
.Lvm_last_backend: .asciz ",\"last_view_backend\":"
.Lvm_readonly: .asciz ",\"read_only\":"
.Lvm_attachment: .asciz ",\"attachment\":"
.Lvm_workspace: .asciz ",\"workspace\":"
.Lvm_visible: .asciz ",\"visible\":"
.Lvm_window: .asciz ",\"window_id\":"
.Lvm_null: .asciz "null"
.Lvm_x11: .asciz "x11"
.Lvm_wayland: .asciz "wayland"
.section .note.GNU-stack,"",@progbits
