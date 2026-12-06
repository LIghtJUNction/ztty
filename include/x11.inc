# Raw X11 backend ABI. All exported procedures use the x86-64 SysV ABI.
# x11_open(display, authority_path, title) returns the connection fd or -errno.
# x11_handle() returns the event bits below and fills x11_input/input_len.
# Drain x11_pending before blocking. Input remains owned by the backend.
# Set x11_input_budget to the current free PTY queue space, capped at 4096.
# x11_paste_pending needs another turn while at least 64 queue bytes are free.
# x11_transfer_pending needs a periodic x11_handle call (<=500 ms) for timeouts.
# x11_clipboard_status is a negative errno for a rejected/cancelled paste.
# The backend accepts local Unix DISPLAYs and explicit loopback TCP DISPLAYs.
# x11_render() presents complete dirty rows through a retained server pixmap.
# x11_close() releases the connection and all resources owned by that client.
.equ X11_REDRAW, 1
.equ X11_RESIZE, 2
.equ X11_CLOSE, 4
.equ X11_INPUT, 8
.equ X11_SCROLL, 16
.equ X11_PAD, 12
