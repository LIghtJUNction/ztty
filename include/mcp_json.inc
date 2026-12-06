# Shared bounded JSON tree and output buffer ABI. All pointers are process-local.
.equ J_NULL,0
.equ J_BOOL,1
.equ J_NUMBER,2
.equ J_STRING,3
.equ J_ARRAY,4
.equ J_OBJECT,5
.equ J_TYPE,0
.equ J_LENGTH,4
.equ J_DATA,8
.equ J_NUMBER_VALUE,16
.equ J_CHILD,24
.equ J_NEXT,32
.equ J_FLAGS,40
.equ J_SIZE,48
.equ J_UNSIGNED,1
.equ JSON_LIMIT,1048576
.equ JSON_OUTPUT_LIMIT,4194304
