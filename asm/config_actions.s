# Declarative names and bindings shared by config and native UI.
.section .rodata
.global config_action_table,config_default_bindings,config_default_binding_count
config_action_table:
    .long config_action_0-config_action_table
    .long config_action_1-config_action_table
    .long config_action_2-config_action_table
    .long config_action_3-config_action_table
    .long config_action_4-config_action_table
    .long config_action_5-config_action_table
    .long config_action_6-config_action_table
    .long config_action_7-config_action_table
    .long config_action_8-config_action_table
    .long config_action_9-config_action_table
    .long config_action_10-config_action_table
    .long config_action_11-config_action_table
    .long config_action_12-config_action_table
    .long config_action_13-config_action_table
    .long config_action_14-config_action_table
    .long config_action_15-config_action_table
    .long config_action_16-config_action_table
    .long config_action_17-config_action_table
    .long config_action_18-config_action_table
    .long config_action_19-config_action_table
    .long config_action_20-config_action_table
    .long config_action_21-config_action_table
    .long config_action_22-config_action_table
    .long config_action_23-config_action_table
    .long config_action_24-config_action_table
    .long config_action_25-config_action_table
    .long config_action_26-config_action_table
    .long config_action_27-config_action_table
    .long config_action_28-config_action_table
    .long config_action_29-config_action_table
    .long config_action_30-config_action_table
    .long config_action_31-config_action_table
    .long config_action_32-config_action_table
config_action_0: .asciz "new-tab"
config_action_1: .asciz "split-right"
config_action_2: .asciz "split-down"
config_action_3: .asciz "next-tab"
config_action_4: .asciz "previous-tab"
config_action_5: .asciz "next-pane"
config_action_6: .asciz "previous-pane"
config_action_7: .asciz "swap-next"
config_action_8: .asciz "swap-previous"
config_action_9: .asciz "maximize"
config_action_10: .asciz "grow"
config_action_11: .asciz "shrink"
config_action_12: .asciz "new-window"
config_action_13: .asciz "move-window"
config_action_14: .asciz "detach"
config_action_15: .asciz "close"
config_action_16: .asciz "take-control"
config_action_17: .asciz "search"
config_action_18: .asciz "palette"
config_action_19: .asciz "sessions"
config_action_20: .asciz "copy"
config_action_21: .asciz "paste"
config_action_22: .asciz "paste-primary"
config_action_23: .asciz "scroll-up"
config_action_24: .asciz "scroll-down"
config_action_25: .asciz "previous-command"
config_action_26: .asciz "next-command"
config_action_27: .asciz "copy-command-output"
config_action_28: .asciz "reload"
config_action_29: .asciz "font-increase"
config_action_30: .asciz "font-decrease"
config_action_31: .asciz "font-reset"
config_action_32: .asciz "none"

.balign 8
config_default_bindings:
    .quad 0xff55; .long 1,24
    .quad 0xff56; .long 1,25
    .quad 0x3d; .long 4,30
    .quad 0x2d; .long 4,31
    .quad 0x30; .long 4,32
    .quad 0x3d; .long 5,30
    .quad 0x2d; .long 5,31
    .quad 0x30; .long 5,32
    .quad 0xffab; .long 4,30
    .quad 0xffad; .long 4,31
    .quad 0xffb0; .long 4,32
    .quad 0xff09; .long 4,4
    .quad 0xff09; .long 5,5
    .quad 0x74; .long 5,1
    .quad 0x65; .long 5,2
    .quad 0x6f; .long 5,3
    .quad 0x6e; .long 5,13
    .quad 0x75; .long 5,14
    .quad 0x64; .long 5,15
    .quad 0x77; .long 5,16
    .quad 0x67; .long 5,17
    .quad 0x66; .long 5,18
    .quad 0x70; .long 5,19
    .quad 0x73; .long 5,20
    .quad 0x63; .long 5,21
    .quad 0x76; .long 5,22
    .quad 0xff63; .long 4,21
    .quad 0xff63; .long 1,23
    .quad 0x72; .long 5,29
    .quad 0x6b; .long 5,26
    .quad 0x6a; .long 5,27
    .quad 0x79; .long 5,28
    .quad 0xff55; .long 5,5
    .quad 0xff56; .long 5,4
    .quad 0xff51; .long 5,7
    .quad 0xff53; .long 5,6
    .quad 0xff52; .long 5,9
    .quad 0xff54; .long 5,8
    .quad 0xff0d; .long 5,10
    .quad 0x3d; .long 13,11
    .quad 0x2d; .long 13,12
config_default_bindings_end:
config_default_binding_count: .long (config_default_bindings_end-config_default_bindings)/16
.section .note.GNU-stack,"",@progbits
