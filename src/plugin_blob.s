# Generated executable bytes are build output, never committed binary content.
.section .rodata
.balign 16
.global plugin_worker_bytes,plugin_worker_end
plugin_worker_bytes:
    .incbin "plugin-worker"
plugin_worker_end:
.section .note.GNU-stack,"",@progbits
