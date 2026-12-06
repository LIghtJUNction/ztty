# ztty's Linux assembly entry point and inspectable terminal snapshots.
.section .text
.globl _start
.type _start,@function
_start:
    xor %ebp,%ebp
    cld
    mov (%rsp),%r12
    lea 8(%rsp),%r13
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
    jne .Lcli
    lea env_home(%rip),%rdi
    call env_get
    test %rax,%rax
    je .Lcli
    mov %rax,%rdi
    call str_len
    cmp $4079,%rax
    ja .Lcli
    mov %rdi,%rsi
    mov %rax,%rcx
    lea authority_buffer(%rip),%rdi
    rep movsb
    lea authority_suffix(%rip),%rsi
    mov $13,%ecx
    rep movsb
    lea authority_buffer(%rip),%rax
    mov %rax,authority_name(%rip)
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
    option opt_cwd,.Lcwd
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
    option backend_terminal,.Lheadless_option
    option backend_headless,.Lheadless_option
    jmp .Lusage_error
.Lbackend_auto:
    movl $0,run_mode(%rip)
    jmp .Lnext
.Lbackend_x11:
    movl $1,run_mode(%rip)
    jmp .Lnext
.Ldisplay:
    call next_value
    mov %rdi,display_name(%rip)
    jmp .Lnext
.Ltitle:
    call next_value
    mov %rdi,window_title(%rip)
    jmp .Lnext
.Lfont:
    call next_value
    mov %rdi,x11_font_name(%rip)
    jmp .Lnext
.Lcwd:
    call next_value
    mov %rdi,working_directory(%rip)
    jmp .Lnext
.Lexecute:
    call next_value
    lea (%r13,%rbx,8),%rax
    mov %rax,child_argv(%rip)
.Lparsed:
    cmpl $3,run_mode(%rip)
    jb 1f
    cmpq $0,child_argv(%rip)
    jne .Lusage_error
1:  mov initial_cols(%rip),%edi
    mov initial_rows(%rip),%esi
    call term_init
    test %rax,%rax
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
4:  call pty_run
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

# Each dump uses live logical rows, independent of scrollback view offset.
dump_text:
    push %r12
    push %r13
    push %r14
    xor %r12d,%r12d
1:  mov %r12d,%edi
    call term_row
    mov %rax,%r13
    xor %r14d,%r14d
2:  cmpb $0,22(%r13)
    je 3f
    mov (%r13),%edi
    call append_utf8
    mov 4(%r13),%edi
    test %edi,%edi
    je 4f
    call append_utf8
4:  mov 8(%r13),%edi
    test %edi,%edi
    je 3f
    call append_utf8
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
    call term_row
    mov %rax,%r13
    xor %r14d,%r14d
.Ljson_char:
    cmpb $0,22(%r13)
    je 3f
    mov (%r13),%edi
    call append_json_char
    mov 4(%r13),%edi
    test %edi,%edi
    je 4f
    call append_json_char
4:  mov 8(%r13),%edi
    test %edi,%edi
    je 3f
    call append_json_char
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
    call term_row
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
    call append_number
    mov $44,%edi
    call append_byte
    inc %r15d
    cmp $5,%r15d
    jb 2b
    movzwl 20(%r13),%edi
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
    lea json_end(%rip),%rdi
    call append_string
    add $8,%rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    ret

dump_benchmark:
    push %r12
    push %r13
    push %r14
    lea json_bytes(%rip),%rdi
    call append_string
    mov input_bytes(%rip),%rdi
    call append_number
    lea json_checksum(%rip),%rdi
    call append_string
    movabs $14695981039346656037,%r13
    xor %r12d,%r12d
1:  mov %r12d,%edi
    call term_row
    mov term_cols(%rip),%ecx
    imul $24,%ecx,%ecx
    movabs $1099511628211,%r14
2:  movzbl (%rax),%edx
    xor %rdx,%r13
    imul %r14,%r13
    inc %rax
    dec %ecx
    jne 2b
    inc %r12d
    cmp term_rows(%rip),%r12d
    jb 1b
    mov %r13,%rdi
    call append_number
    lea benchmark_end(%rip),%rdi
    call append_string
    pop %r14
    pop %r13
    pop %r12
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
opt_cwd: .asciz "--cwd"
opt_execute: .asciz "-e"
opt_long_execute: .asciz "--execute"
opt_separator: .asciz "--"
backend_auto: .asciz "auto"
backend_x11: .asciz "x11"
backend_terminal: .asciz "terminal"
backend_headless: .asciz "headless"
env_display: .asciz "DISPLAY"
env_xauthority: .asciz "XAUTHORITY"
env_home: .asciz "HOME"
env_shell: .asciz "SHELL"
authority_suffix: .asciz "/.Xauthority"
default_shell: .asciz "/bin/sh"
default_title: .asciz "ztty"
version_text: .ascii "ztty 0.6.6-asm (Linux x86_64, no linked libraries)\n"
version_end:
help_text:
    .ascii "Usage: ztty [options] [-e command [arguments...]]\n\n"
    .ascii "Linux x86_64 terminal written in assembly, built with ASMR.\n"
    .ascii "The X11 backend connects directly to X11 or XWayland.\n\n"
    .ascii "  --backend auto|x11|terminal   Select a window or the current terminal\n"
    .ascii "  --headless                   Run a PTY and stream its output\n"
    .ascii "  --geometry COLSxROWS         Grid size (default 80x24, max 512x256)\n"
    .ascii "  --display DISPLAY            Local X display (defaults to DISPLAY)\n"
    .ascii "  --font XLFD                  X server monospace font\n"
    .ascii "  --title TEXT                 Window title\n"
    .ascii "  --cwd DIRECTORY              Child working directory\n"
    .ascii "  -e, --execute COMMAND ...    Program to run (defaults to SHELL)\n"
    .ascii "  --dump                       Read VT input; print the final screen\n"
    .ascii "  --dump-json                  Read VT input; emit cells and state\n"
    .ascii "  --read-size BYTES             Input chunk size for dump/bench (1..65536)\n"
    .ascii "  --bench                      Parse stdin; emit byte count and checksum\n"
    .ascii "  --help, --version            Show this help or the source version\n"
help_end:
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
.globl run_mode,read_size,window_title,geometry_explicit
run_mode: .long 0
geometry_explicit: .long 0
read_size: .long 65536
initial_cols: .long 80
initial_rows: .long 24
window_title: .quad default_title
.section .bss
.align 16
.globl process_env,child_argv,display_name,authority_name,read_buffer
process_env: .skip 8
child_argv: .skip 8
display_name: .skip 8
authority_name: .skip 8
working_directory: .skip 8
default_argv: .skip 16
input_bytes: .skip 8
authority_buffer: .skip 4096
read_buffer: .skip 65536
.section .note.GNU-stack,"",@progbits
