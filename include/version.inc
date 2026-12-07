# One source version for the CLI and PTY terminal identity.
.ifndef ZTTY_VERSION_INCLUDED
.set ZTTY_VERSION_INCLUDED,1
.macro ZTTY_VERSION
    .ascii "0.8.0"
.endm
.endif
