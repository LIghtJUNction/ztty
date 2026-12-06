# View-local native UI ownership and optional broker callbacks. These pointers
# are installed by session_view; a standalone terminal operates on its model.
.section .data
.balign 8
.globl frontend_session_list_hook,frontend_session_activate_hook
.globl frontend_search_source_hook,frontend_search_scroll_hook
.globl frontend_context_id,frontend_owner_epoch,frontend_context_generation
.globl frontend_copy_hook,frontend_paste_hook,frontend_set_clipboard_hook
.globl frontend_selection_text_hook
.globl frontend_ime_rect_hook
.globl frontend_ui_action_hook
.globl frontend_overlay_generation
frontend_session_list_hook: .quad 0
frontend_session_activate_hook: .quad 0
frontend_search_source_hook: .quad 0
frontend_search_scroll_hook: .quad 0
frontend_context_id: .quad 0
frontend_owner_epoch: .quad 0
frontend_context_generation: .quad 0
frontend_copy_hook: .quad 0
frontend_paste_hook: .quad 0
frontend_set_clipboard_hook: .quad 0
frontend_selection_text_hook: .quad 0
frontend_ui_action_hook: .quad 0
frontend_ime_rect_hook: .quad 0
frontend_overlay_generation: .long 0
.section .note.GNU-stack,"",@progbits
