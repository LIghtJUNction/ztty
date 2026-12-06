# A separate memfd retains a grouped launcher's status after slot reuse.
.equ CP_MAGIC,0
.equ CP_VERSION,8
.equ CP_SIZE,12
.equ CP_ID,16
.equ CP_CREATED,24
.equ CP_EXIT,32
.equ CP_EOF,36
.equ CP_CHANGE,40
.equ CP_CHILD,48
.equ CP_RUNNING,52
.equ COMPLETION_BYTES,64
.equ COMPLETION_MAPPING,4096
.equ COMPLETION_MAGIC,0x313050435954545a
