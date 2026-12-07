# Ink defaults shared by the terminal model, session bootstrap and native UI.
# Explicit appearance settings and literal application RGB remain independent.
.ifndef ZTTY_THEME_INCLUDED
.set ZTTY_THEME_INCLUDED,1
.equ ZTTY_THEME_FG,0xe8ded2
.equ ZTTY_THEME_BG,0x161412
.equ ZTTY_THEME_ACCENT,0xd4a373
.equ ZTTY_THEME_SELECTION_FG,0xfff3e5
.equ ZTTY_THEME_SELECTION_BG,0x45382e
.equ ZTTY_THEME_PANEL,0x211d19
.equ ZTTY_THEME_BORDER,0x45382e
.equ ZTTY_THEME_INPUT,0x14110f
.equ ZTTY_THEME_HOVER,0x382f27
.equ ZTTY_THEME_MUTED,0xa99a8b
.equ ZTTY_THEME_DISABLED,0x807467
.equ ZTTY_THEME_BUTTON,0x302820
.equ ZTTY_THEME_TRACK,0x3b3129
.equ ZTTY_THEME_BRIGHT,0xfff3e5
.macro ZTTY_DEFAULT_PALETTE
    .long 0x302a25,0xdc8e84,0xc4b18b,0xd9b67e,0xbea38f,0xc5a4b6,0xc9b3a0,0xd7ccbf
    .long 0x817569,0xedaaa0,0xd7c7a4,0xedd0a0,0xd6bba5,0xddbfce,0xe0cbb8,0xf3eadf
.endm
.endif
