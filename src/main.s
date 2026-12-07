# ztty's Linux assembly entry point and inspectable terminal snapshots.
.section .text
.globl _start
.type _start,@function
_start:
    xor %ebp,%ebp
    cld
    mov (%rsp),%r12
    lea 8(%rsp),%r13
    mov %r12,process_argc(%rip)
    mov %r13,process_argv(%rip)
    lea 16(%rsp,%r12,8),%rax
    mov %rax,process_env(%rip)
    and $-16,%rsp
    mov $1,%ebx
    lea env_display(%rip),%rdi
    call env_get
    mov %rax,display_name(%rip)
    lea env_xauthority(%rip),%rdi
    call env_get
    mov %rax,authority_name(%rip)
    test %rax,%rax
    jne .Lcommand_dispatch
    lea env_home(%rip),%rdi
    call env_get
    test %rax,%rax
    je .Lcommand_dispatch
    mov %rax,%rdi
    call str_len
    cmp $4079,%rax
    ja .Lcommand_dispatch
    mov %rdi,%rsi
    mov %rax,%rcx
    lea authority_buffer(%rip),%rdi
    rep movsb
    lea authority_suffix(%rip),%rsi
    mov $13,%ecx
    rep movsb
    lea authority_buffer(%rip),%rax
    mov %rax,authority_name(%rip)
.Lcommand_dispatch:
    mov %r12,%rdi
    mov %r13,%rsi
    call session_reload_internal
    cmp $-1,%eax
    je 8f
    mov %eax,%edi
    jmp process_exit
8:
    mov %r12,%rdi
    mov %r13,%rsi
    call shell_cli
    cmp $-1,%eax
    je 9f
    mov %eax,%edi
    jmp process_exit
9:
    mov %r12,%rdi
    mov %r13,%rsi
    call plugin_cli
    cmp $-1,%eax
    je 0f
    mov %eax,%edi
    jmp process_exit
0:
    mov $session_cli_dispatch,%rax
    test %rax,%rax
    jz .Lcli
    mov %r12,%rdi
    mov %r13,%rsi
    call *%rax
    cmp $-1,%eax
    je .Lcli
    mov %eax,%edi
    jmp process_exit
.Lcli:
    cmp %r12,%rbx
    jae .Lparsed
    mov (%r13,%rbx,8),%rdi
.macro option string,target
    lea \string(%rip),%rsi
    call str_eq
    test %eax,%eax
    jne \target
    mov (%r13,%rbx,8),%rdi
.endm
    option opt_help,.Lhelp
    option opt_h,.Lhelp
    option opt_version,.Lversion
    option opt_geometry,.Lgeometry
    option opt_read_size,.Lread_size
    option opt_dump,.Ldump_option
    option opt_dump_json,.Ljson_option
    option opt_bench,.Lbench_option
    option opt_headless,.Lheadless_option
    option opt_terminal,.Lheadless_option
    option opt_backend,.Lbackend
    option opt_display,.Ldisplay
    option opt_title,.Ltitle
    option opt_font,.Lfont
    option opt_config,.Lconfig
    option opt_scrollback,.Lscrollback
    option opt_text_plugin,.Ltext_plugin
    option opt_observe,.Lobserve
    option opt_cwd,.Lcwd
    option opt_name,.Lname
    option opt_tab,.Ltab
    option opt_split_right,.Lsplit_right
    option opt_split_down,.Lsplit_down
    option opt_execute,.Lexecute
    option opt_long_execute,.Lexecute
    option opt_separator,.Lexecute
    jmp .Lusage_error
.Lnext:
    inc %rbx
    jmp .Lcli
.Lgeometry:
    call next_value
    movl $1,geometry_explicit(%rip)
    call parse_uint
    cmp $1,%rax
    jl .Lusage_error
    cmp $512,%rax
    ja .Lusage_error
    cmpb $'x',(%rdx)
    jne .Lusage_error
    mov %eax,initial_cols(%rip)
    lea 1(%rdx),%rdi
    call parse_uint
    cmp $1,%rax
    jl .Lusage_error
    cmp $256,%rax
    ja .Lusage_error
    cmpb $0,(%rdx)
    jne .Lusage_error
    mov %eax,initial_rows(%rip)
    jmp .Lnext
.Lread_size:
    call next_value
    call parse_uint
    cmp $1,%rax
    jl .Lusage_error
    cmp $65536,%rax
    ja .Lusage_error
    cmpb $0,(%rdx)
    jne .Lusage_error
    mov %eax,read_size(%rip)
    jmp .Lnext
.Ldump_option:
    movl $3,run_mode(%rip)
    jmp .Lnext
.Ljson_option:
    movl $4,run_mode(%rip)
    jmp .Lnext
.Lbench_option:
    movl $5,run_mode(%rip)
    jmp .Lnext
.Lheadless_option:
    movl $2,run_mode(%rip)
    jmp .Lnext
.Lbackend:
    call next_value
    option backend_auto,.Lbackend_auto
    option backend_x11,.Lbackend_x11
    option backend_wayland,.Lbackend_wayland
    option backend_terminal,.Lheadless_option
    option backend_headless,.Lheadless_option
    jmp .Lusage_error
.Lbackend_auto:
    movl $0,backend_choice(%rip)
    movl $0,run_mode(%rip)
    jmp .Lnext
.Lbackend_x11:
    movl $1,backend_choice(%rip)
    movl $1,run_mode(%rip)
    jmp .Lnext
.Lbackend_wayland:
    movl $2,backend_choice(%rip)
    movl $1,run_mode(%rip)
    jmp .Lnext
.Ldisplay:
    call next_value
    movl $1,display_explicit(%rip)
    mov %rdi,display_name(%rip)
    jmp .Lnext
.Ltitle:
    call next_value
    mov %rdi,window_title(%rip)
    jmp .Lnext
.Lfont:
    call next_value
    mov %rdi,x11_font_name(%rip)
    mov %rdi,config_cli_font(%rip)
    jmp .Lnext
.Lconfig:
    call next_value
    mov %rdi,config_cli_path(%rip)
    jmp .Lnext
.Lscrollback:
    call next_value
    call parse_uint
    cmp $100000,%rax
    ja .Lusage_error
    cmpb $0,(%rdx)
    jne .Lusage_error
    mov %eax,initial_history(%rip)
    jmp .Lnext
.Ltext_plugin:
    call next_value
    call config_cli_plugin
    test %eax,%eax
    js .Lusage_error
    jmp .Lnext
.Lobserve:
    movl $1,session_observe(%rip)
    jmp .Lnext
.Lcwd:
    call next_value
    mov %rdi,working_directory(%rip)
    jmp .Lnext
.Lname:
    call next_value
    cmpb $0,(%rdi)
    je .Lusage_error
    mov %rdi,session_name(%rip)
    jmp .Lnext
.Ltab:
    movl $1,session_layout(%rip)
    jmp .Llayout_target
.Lsplit_right:
    movl $2,session_layout(%rip)
    jmp .Llayout_target
.Lsplit_down:
    movl $3,session_layout(%rip)
.Llayout_target:
    call next_value
    cmpb $0,(%rdi)
    je .Lusage_error
    mov %rdi,session_target(%rip)
    jmp .Lnext
.Lexecute:
    call next_value
    lea (%r13,%rbx,8),%rax
    mov %rax,child_argv(%rip)
.Lparsed:
    cmpl $0,session_observe(%rip)
    je 0f
    cmpq $0,session_target(%rip)
    jne .Lusage_error
0:  mov config_cli_path(%rip),%rdi
    call config_load
    test %eax,%eax
    js .Lconfig_error
    call frontend_prepare
    test %eax,%eax
    js .Lusage_error
    cmpl $3,run_mode(%rip)
    jb 1f
    cmpq $0,child_argv(%rip)
    jne .Lusage_error
1:  mov initial_cols(%rip),%edi
    mov initial_rows(%rip),%esi
    call term_init
    test %rax,%rax
    js .Lmemory_error
    mov initial_history(%rip),%edi
    call term_history_rows
    test %eax,%eax
    js .Lmemory_error
    cmpl $3,run_mode(%rip)
    jae .Lread_dump
    mov working_directory(%rip),%rdi
    test %rdi,%rdi
    je 2f
    mov $80,%eax
    syscall
    test %rax,%rax
    js .Lcwd_error
2:  cmpq $0,child_argv(%rip)
    jne 4f
    lea env_shell(%rip),%rdi
    call env_get
    test %rax,%rax
    je 3f
    cmpb $'/',(%rax)
    je 5f
3:  lea default_shell(%rip),%rax
5:  mov %rax,default_argv(%rip)
    lea default_argv(%rip),%rax
    mov %rax,child_argv(%rip)
4:  cmpl $2,run_mode(%rip)
    jae 6f
    cmpq $0,session_name(%rip)
    jne 7f
    cmpl $0,backend_choice(%rip)
    jne 7f
    lea wayland_backend(%rip),%rax
    cmp active_backend(%rip),%rax
    je 7f
    mov display_name(%rip),%rax
    test %rax,%rax
    jz 8f
    cmpb $0,(%rax)
    je 8f
    jmp 7f
6:
    cmpq $0,session_name(%rip)
    je 8f
7:
    mov $session_launch,%rax
    test %rax,%rax
    jz .Lusage_error
    call *%rax
    jmp 9f
8:  call pty_run
9:
    mov %eax,%edi
    jmp process_exit
.Lread_dump:
    xor %eax,%eax
    xor %edi,%edi
    lea read_buffer(%rip),%rsi
    mov read_size(%rip),%edx
    syscall
    cmp $-4,%rax
    je .Lread_dump
    test %rax,%rax
    js .Linput_error
    je .Ldump_finish
    add %rax,input_bytes(%rip)
    lea read_buffer(%rip),%rdi
    mov %rax,%rsi
    call term_feed
    jmp .Lread_dump
.Ldump_finish:
    call term_finish
    cmpl $4,run_mode(%rip)
    je 1f
    cmpl $5,run_mode(%rip)
    je 2f
    call dump_text
    jmp 3f
1:  call dump_json
    jmp 3f
2:  call dump_benchmark
3:  call out_flush
    mov output_error(%rip),%edi
    jmp process_exit
.Lhelp:
    mov $1,%edi
    lea help_text(%rip),%rsi
    mov $help_end-help_text,%edx
    call write_all
    xor %edi,%edi
    jmp process_exit
.Lversion:
    mov $1,%edi
    lea version_text(%rip),%rsi
    mov $version_end-version_text,%edx
    call write_all
    xor %edi,%edi
    jmp process_exit
.Lusage_error:
    lea usage_error(%rip),%rsi
    mov $usage_error_end-usage_error,%edx
    mov $2,%ebx
    jmp .Lerror
.Lmemory_error:
    lea memory_error(%rip),%rsi
    mov $memory_error_end-memory_error,%edx
    mov $1,%ebx
    jmp .Lerror
.Lconfig_error:
    call config_report_error
    mov $2,%edi
    jmp process_exit
.Lcwd_error:
    lea cwd_error(%rip),%rsi
    mov $cwd_error_end-cwd_error,%edx
    mov $1,%ebx
    jmp .Lerror
.Linput_error:
    lea input_error(%rip),%rsi
    mov $input_error_end-input_error,%edx
    mov $1,%ebx
.Lerror:
    mov $2,%edi
    call write_all
    mov %ebx,%edi
process_exit:
    mov $231,%eax
    syscall
    ud2
.size _start,.-_start

next_value:
    inc %rbx
    cmp %r12,%rbx
    jae .Lusage_error
    mov (%r13,%rbx,8),%rdi
    ret

# Shared, idempotent frontend setup for launch and persistent-session attach.
# This does not initialize a model, change directory or launch a process.
.global frontend_prepare
frontend_prepare:
    push %rbx
    cmpl $2,run_mode(%rip)
    jae .Lfrontend_ok
    cmpq $0,config_generation(%rip)
    jne 0f
    xor %edi,%edi
    call config_load
    test %eax,%eax
    js .Lfrontend_invalid
0:
    lea x11_backend(%rip),%rax
    mov %rax,active_backend(%rip)
    cmpl $0,display_explicit(%rip)
    jne .Lfrontend_authority
    lea env_display(%rip),%rdi
    call env_get
    mov %rax,display_name(%rip)
.Lfrontend_authority:
    lea env_xauthority(%rip),%rdi
    call env_get
    mov %rax,authority_name(%rip)
    test %rax,%rax
    jnz .Lfrontend_select
    lea env_home(%rip),%rdi
    call env_get
    test %rax,%rax
    jz .Lfrontend_select
    mov %rax,%rbx
    mov %rax,%rdi
    call str_len
    cmp $4079,%rax
    ja .Lfrontend_select
    mov %rbx,%rsi
    mov %rax,%rcx
    lea authority_buffer(%rip),%rdi
    rep movsb
    lea authority_suffix(%rip),%rsi
    mov $13,%ecx
    rep movsb
    lea authority_buffer(%rip),%rax
    mov %rax,authority_name(%rip)
.Lfrontend_select:
    cmpl $2,backend_choice(%rip)
    je .Lfrontend_wayland
    cmpl $1,backend_choice(%rip)
    je .Lfrontend_ok
    # Prefer the native compositor when both Wayland and XWayland are present.
    lea env_wayland_socket(%rip),%rdi
    call env_get
    test %rax,%rax
    jz .Lfrontend_try_wayland_display
    cmpb $0,(%rax)
    jne .Lfrontend_wayland
.Lfrontend_try_wayland_display:
    lea env_wayland_display(%rip),%rdi
    call env_get
    test %rax,%rax
    jz .Lfrontend_ok
    cmpb $0,(%rax)
    je .Lfrontend_ok
.Lfrontend_wayland:
    lea env_wayland_socket(%rip),%rdi
    call env_get
    test %rax,%rax
    jz 1f
    cmpb $0,(%rax)
    je 1f
    mov %rax,%rdi
    call parse_uint
    cmp $0x7fffffff,%rax
    ja .Lfrontend_invalid
    cmpb $0,(%rdx)
    jne .Lfrontend_invalid
    mov $wayland_inherited_fd,%rdx
    test %rdx,%rdx
    jz .Lfrontend_invalid
    mov %eax,(%rdx)
1:  mov $wayland_backend,%rax
    test %rax,%rax
    jz .Lfrontend_invalid
    mov %rax,active_backend(%rip)
    movl $1,run_mode(%rip)
    cmpl $0,display_explicit(%rip)
    jne 3f
    lea env_wayland_display(%rip),%rdi
    call env_get
    test %rax,%rax
    jnz 2f
    lea default_wayland_display(%rip),%rax
2:  mov %rax,display_name(%rip)
3:  lea env_runtime_directory(%rip),%rdi
    call env_get
    mov %rax,authority_name(%rip)
.Lfrontend_ok:
    xor %eax,%eax
    pop %rbx
    ret
.Lfrontend_invalid:
    mov $-22,%eax
    pop %rbx
    ret

# Each dump uses live logical rows, independent of scrollback view offset.
dump_text:
    push %r12
    push %r13
    push %r14
    xor %r12d,%r12d
1:  mov %r12d,%edi
    call term_row_read
    mov %rax,%r13
    xor %r14d,%r14d
2:  cmpb $0,22(%r13)
    je 3f
    mov %r13,%rdi
    xor %esi,%esi
    call dump_cell_utf8
3:  add $24,%r13
    inc %r14d
    cmp term_cols(%rip),%r14d
    jb 2b
    mov $10,%edi
    call append_byte
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb 1b
    pop %r14
    pop %r13
    pop %r12
    ret

dump_json:
    push %r12
    push %r13
    push %r14
    push %r15
    sub $8,%rsp
    lea json_columns(%rip),%rdi
    call append_string
    mov term_cols(%rip),%edi
    call append_number
    lea json_rows(%rip),%rdi
    call append_string
    mov term_rows(%rip),%edi
    call append_number
    lea json_cursor(%rip),%rdi
    call append_string
    mov term_cursor_x(%rip),%edi
    call append_number
    mov $44,%edi
    call append_byte
    mov term_cursor_y(%rip),%edi
    call append_number
    lea json_alternate(%rip),%rdi
    call append_string
    mov term_alt_active(%rip),%edi
    call append_number
    lea json_modes(%rip),%rdi
    call append_string
    mov term_modes(%rip),%edi
    call append_number
    lea json_title(%rip),%rdi
    call append_string
    lea term_title(%rip),%rdi
    call append_json_cstring
    lea json_lines(%rip),%rdi
    call append_string
    xor %r12d,%r12d
.Ljson_line:
    test %r12d,%r12d
    je 1f
    mov $44,%edi
    call append_byte
1:  mov $34,%edi
    call append_byte
    mov %r12d,%edi
    call term_row_read
    mov %rax,%r13
    xor %r14d,%r14d
.Ljson_char:
    cmpb $0,22(%r13)
    je 3f
    mov %r13,%rdi
    mov $1,%esi
    call dump_cell_utf8
3:  add $24,%r13
    inc %r14d
    cmp term_cols(%rip),%r14d
    jb .Ljson_char
    mov $34,%edi
    call append_byte
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb .Ljson_line
    lea json_cells(%rip),%rdi
    call append_string
    xor %r12d,%r12d
.Ljson_cell_row:
    mov %r12d,%edi
    call term_row_read
    mov %rax,%r13
    xor %r14d,%r14d
.Ljson_cell:
    mov %r12d,%eax
    or %r14d,%eax
    je 1f
    mov $44,%edi
    call append_byte
1:  mov $91,%edi
    call append_byte
    xor %r15d,%r15d
2:  mov (%r13,%r15,4),%edi
    cmp $2,%r15d
    jne 6f
    testw $0x8000,20(%r13)
    jz 6f
    xor %edi,%edi
6:  call append_number
    mov $44,%edi
    call append_byte
    inc %r15d
    cmp $5,%r15d
    jb 2b
    movzwl 20(%r13),%edi
    and $0x1ff,%edi
    call append_number
    mov $44,%edi
    call append_byte
    movzbl 22(%r13),%edi
    call append_number
    mov $93,%edi
    call append_byte
    add $24,%r13
    inc %r14d
    cmp term_cols(%rip),%r14d
    jb .Ljson_cell
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb .Ljson_cell_row
    mov $93,%edi
    call append_byte
    mov $gfx_dump_json,%rax
    test %rax,%rax
    jz 8f
    call *%rax
8:  lea benchmark_end(%rip),%rdi
    call append_string
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    ret

# Render the complete cell text, including pooled extended graphemes.
dump_cell_utf8:
    push %rbx
    sub $272,%rsp
    mov %esi,%ebx
    mov %rsp,%rsi
    mov $264,%edx
    call term_cell_utf8
    test %rax,%rax
    js 1f
    movb $0,(%rsp,%rax)
    mov %rsp,%rdi
    test %ebx,%ebx
    jnz 2f
    call append_string
    jmp 1f
2:  call append_json_cstring
1:  add $272,%rsp
    pop %rbx
    ret

dump_benchmark:
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $32,%rsp
    lea json_bytes(%rip),%rdi
    call append_string
    mov input_bytes(%rip),%rdi
    call append_number
    lea json_checksum(%rip),%rdi
    call append_string
    movabs $14695981039346656037,%r13
    xor %r12d,%r12d
1:  mov %r12d,%edi
    call term_row_read
    mov %rax,%rbx
    xor %r15d,%r15d
    movabs $1099511628211,%r14
2:  # Hash public visible cell values, excluding provenance/pool flags.
    mov (%rbx),%rax
    mov %rax,(%rsp)
    mov 8(%rbx),%rax
    mov %rax,8(%rsp)
    mov 16(%rbx),%rax
    mov %rax,16(%rsp)
    andw $0x1ff,20(%rsp)
    movb $0,23(%rsp)
    cmpb $0,22(%rsp)
    jne 3f
    movq $0,(%rsp)
    movl $0,8(%rsp)
    movw $0,20(%rsp)
3:  mov %rsp,%rax
    mov $24,%ecx
4:  movzbl (%rax),%edx
    xor %rdx,%r13
    imul %r14,%r13
    inc %rax
    dec %ecx
    jne 4b
    add $24,%rbx
    inc %r15d
    cmp term_cols(%rip),%r15d
    jb 2b
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb 1b
    mov %r13,%rdi
    call append_number
    lea benchmark_end(%rip),%rdi
    call append_string
    add $32,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
opt_help: .asciz "--help"
opt_h: .asciz "-h"
opt_version: .asciz "--version"
opt_geometry: .asciz "--geometry"
opt_read_size: .asciz "--read-size"
opt_dump: .asciz "--dump"
opt_dump_json: .asciz "--dump-json"
opt_bench: .asciz "--bench"
opt_headless: .asciz "--headless"
opt_terminal: .asciz "--terminal"
opt_backend: .asciz "--backend"
opt_display: .asciz "--display"
opt_title: .asciz "--title"
opt_font: .asciz "--font"
opt_config: .asciz "--config"
opt_scrollback: .asciz "--scrollback"
opt_text_plugin: .asciz "--text-plugin"
opt_observe: .asciz "--observe"
opt_tab: .asciz "--tab"
opt_split_right: .asciz "--split-right"
opt_split_down: .asciz "--split-down"
opt_cwd: .asciz "--cwd"
opt_name: .asciz "--name"
opt_execute: .asciz "-e"
opt_long_execute: .asciz "--execute"
opt_separator: .asciz "--"
backend_auto: .asciz "auto"
backend_x11: .asciz "x11"
backend_wayland: .asciz "wayland"
backend_terminal: .asciz "terminal"
backend_headless: .asciz "headless"
env_display: .asciz "DISPLAY"
env_xauthority: .asciz "XAUTHORITY"
env_home: .asciz "HOME"
env_shell: .asciz "SHELL"
env_wayland_display: .asciz "WAYLAND_DISPLAY"
env_wayland_socket: .asciz "WAYLAND_SOCKET"
env_runtime_directory: .asciz "XDG_RUNTIME_DIR"
default_wayland_display: .asciz "wayland-0"
authority_suffix: .asciz "/.Xauthority"
default_shell: .asciz "/bin/sh"
default_title: .asciz "ztty"
.include "version.inc"
version_text: .ascii "ztty "
    ZTTY_VERSION
    .ascii "\n"
version_end:
.pushsection .rodata.cold.help,"a",@progbits
help_text:
    .ascii "Usage: ztty [options] [-e command [arguments...]]\n\n"
    .ascii "Linux x86_64 terminal written in assembly, built with ASMR.\n"
    .ascii "Direct X11/Wayland, shared PTYs, Unicode shaping and software rendering.\n\n"
    .ascii "  --backend auto|x11|wayland|terminal  Select the frontend\n"
    .ascii "  --headless                   Run a PTY and stream its output\n"
    .ascii "  --geometry COLSxROWS         Grid size (default 80x24, max 512x256)\n"
    .ascii "  --display DISPLAY            Display name for the selected backend\n"
    .ascii "  --font FAMILY:size=POINTS    Font family and size, or pixelsize=PIXELS\n"
    .ascii "  --config FILE                Appearance, bindings and trusted actions\n"
    .ascii "  --scrollback ROWS            Retained history, bounded by memory budget\n"
    .ascii "  --name NAME                  Named persistent session\n"
    .ascii "  --tab TARGET                 Join a native workspace as a new tab\n"
    .ascii "  --split-right TARGET         Split a native pane horizontally\n"
    .ascii "  --split-down TARGET          Split a native pane vertically\n"
    .ascii "  --observe                    Attach without acquiring input ownership\n"
    .ascii "  --text-plugin NAME=PATH      Register an optional trusted text action\n"
    .ascii "  --title TEXT                 Window title\n"
    .ascii "  --cwd DIRECTORY              Child working directory\n"
    .ascii "  -e, --execute COMMAND ...    Program to run (defaults to SHELL)\n"
    .ascii "  --dump                       Read VT input; print the final screen\n"
    .ascii "  --dump-json                  Read VT input; emit cells and state\n"
    .ascii "  --read-size BYTES             Input chunk size for dump/bench (1..65536)\n"
    .ascii "  --bench                      Parse stdin; emit byte count and checksum\n"
    .ascii "  --help, --version            Show this help or the source version\n"
    .ascii "\nCommands:\n"
    .ascii "  list | attach [OPTIONS] SESSION | close SESSION\n"
    .ascii "  mcp [--transport stdio|http]  Expose structured terminal tools\n"
    .ascii "  mux attach [OPTIONS] SESSION Use a persistent PTY in this terminal\n"
    .ascii "  ssh [OPTIONS] HOST [SESSION] Use system OpenSSH; see ssh --help\n"
    .ascii "  reload [--binary PATH]       Validate and replace live executable images\n"
    .ascii "  plugin check|run PATH        Inspect or run an isolated text action\n"
    .ascii "  shell bash|zsh|fish|nu       Print the optional shell integration\n"
    .ascii "\nSee docs/assembly.md for workspace snapshots, limits and test commands.\n"
help_end:
.popsection
usage_error: .ascii "ztty: invalid or missing argument; run ztty --help\n"
usage_error_end:
memory_error: .ascii "ztty: could not allocate the terminal screen\n"
memory_error_end:
cwd_error: .ascii "ztty: could not enter the requested directory\n"
cwd_error_end:
input_error: .ascii "ztty: could not read standard input\n"
input_error_end:
json_columns: .asciz "{\"columns\":"
json_rows: .asciz ",\"rows\":"
json_cursor: .asciz ",\"cursor\":["
json_alternate: .asciz "],\"alternate\":"
json_modes: .asciz ",\"modes\":"
json_title: .asciz ",\"title\":\""
json_lines: .asciz "\",\"lines\":["
json_cells: .asciz "],\"cells\":["
json_end: .asciz "]}\n"
json_bytes: .asciz "{\"bytes\":"
json_checksum: .asciz ",\"checksum\":"
benchmark_end: .asciz "}\n"

.section .data
.globl run_mode,read_size,window_title,geometry_explicit,active_backend,backend_choice
.globl initial_cols,initial_rows,working_directory,session_name,session_target,session_layout,display_explicit
.globl initial_history,session_observe,config_cli_path
.weak session_cli_dispatch,session_launch,wayland_backend,wayland_inherited_fd,frontend_font_config,gfx_dump_json
active_backend: .quad x11_backend
session_layout: .long 0
backend_choice: .long 0
display_explicit: .long 0
run_mode: .long 0
geometry_explicit: .long 0
read_size: .long 65536
initial_cols: .long 80
initial_rows: .long 24
initial_history: .long 2000
session_observe: .long 0
window_title: .quad default_title
.section .bss
.align 16
.globl process_env,process_argc,process_argv,child_argv,display_name,authority_name,read_buffer
    .skip 104 # Complete state span lives in .bss.hot_extra.
authority_buffer: .skip 4096
    .skip 65536 # read_buffer shares the post-fork child_env reservation.
.section .note.GNU-stack,"",@progbits

.section .bss.hot_extra,"aw",@nobits
.balign 16
.Lhot_extra_main_begin:
process_argc: .skip 8
process_argv: .skip 8
session_name: .skip 8
session_target: .skip 8
config_cli_path: .skip 8
process_env: .skip 8
child_argv: .skip 8
display_name: .skip 8
authority_name: .skip 8
working_directory: .skip 8
default_argv: .skip 16
input_bytes: .skip 8
.Lhot_extra_main_end:
.if .Lhot_extra_main_end-.Lhot_extra_main_begin != 104
.error "hot main span changed"
.endif
