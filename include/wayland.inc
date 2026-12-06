# Native Wayland backend. Public table/state layout matches x11_backend.
# wayland_open(display_name, runtime_directory, title) -> fd/-errno.
# An explicitly configured wayland_inherited_fd is duplicated then consumed.
# handle/render/close use the same event flags and input budget as X11.
.equ WL_REDRAW,1
.equ WL_RESIZE,2
.equ WL_CLOSE,4
.equ WL_INPUT,8
.equ WL_SCROLL,16
.equ WT_DISPLAY,1
.equ WT_REGISTRY,2
.equ WT_SYNC,3
.equ WT_COMPOSITOR,4
.equ WT_SHM,5
.equ WT_SEAT,6
.equ WT_WMBASE,7
.equ WT_SURFACE,8
.equ WT_XDGSURFACE,9
.equ WT_TOPLEVEL,10
.equ WT_BUFFER,11
.equ WT_POOL,12
.equ WT_KEYBOARD,13
.equ WT_POINTER,14
.equ WT_FRAME,15
.equ WT_DATA_MANAGER,16
.equ WT_DATA_DEVICE,17
.equ WT_DATA_OFFER,18
.equ WT_DATA_SOURCE,19
.equ WT_PRIMARY_MANAGER,20
.equ WT_PRIMARY_DEVICE,21
.equ WT_PRIMARY_OFFER,22
.equ WT_PRIMARY_SOURCE,23
.equ WT_TEXT_MANAGER,24
.equ WT_TEXT_INPUT,25
.equ WT_BLUR_MANAGER,26
.equ WT_BLUR,27
.equ WT_VIEWPORTER,28
.equ WT_VIEWPORT,29
.equ WT_FRACTIONAL_MANAGER,30
.equ WT_FRACTIONAL_SCALE,31
.equ WT_RETIRED_BUFFER,32
.equ WL_OBJECTS,4096
.equ WL_OUT_CAP,65536
.equ WL_IN_CAP,65536
.equ WL_CLIP_CAP,4194304
.equ WL_IMAGE_CAP,268435456
