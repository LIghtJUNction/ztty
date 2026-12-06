#!/usr/bin/env python3
"""Check native PutImage bytes and backpressure on an owned real stream socket."""
import array
import ctypes as C
from pathlib import Path
import socket
import struct
import tempfile
import time
import unittest

from asm_frontend_test_support import ROOT, build, var

BRIDGE = r"""
.section .text
.globl test_image_start,test_image_step,test_image_repeat,test_image_stop
.globl test_image_queue,test_image_pending,test_image_sequence,test_image_state
.globl test_image_redraw,test_image_suffix,test_image_queued_bytes
test_image_start:
    mov %edi,x11_fd(%rip)
    mov %rsi,.Limage_pixels(%rip)
    mov %edx,.Limage_width(%rip)
    mov %ecx,.Limage_height(%rip)
    mov %r8d,.Limage_limit(%rip)
    mov %r9w,.Lsequence(%rip)
    shl $2,%edx
    mov %edx,.Limage_surface+16(%rip)
    movl $0,.Limage_x(%rip)
    movl $0,.Limage_y(%rip)
    movl $0,.Limage_again(%rip)
    movl $0,.Lout_used(%rip)
    movl $0,.Lout_pos(%rip)
    movl $0,.Levent_flags(%rip)
    movl $1,.Limage_state(%rip)
    movl $1,.Llive(%rip)
    movl $1,x11_wanted_events(%rip)
    movl $24,.Ldepth(%rip)
    movl $77,.Lpixmap(%rip)
    movl $78,.Lgc(%rip)
    movl $79,.Lwindow(%rip)
    xor %eax,%eax
    ret
test_image_step: jmp .Limage_progress
test_image_repeat: jmp .Limage_frame
test_image_queue: jmp .Lemit
test_image_pending:
    mov .Lout_used(%rip),%eax
    sub .Lout_pos(%rip),%eax
    ret
test_image_sequence:
    movzwl .Lsequence(%rip),%eax
    ret
test_image_state:
    mov .Limage_state(%rip),%eax
    ret
test_image_redraw:
    mov .Levent_flags(%rip),%eax
    and $X11_REDRAW,%eax
    ret
test_image_queued_bytes:
    lea .Lout(%rip),%rax
    ret
# Exercise the suffix operation with a kernel-accepted prefix at each boundary.
test_image_suffix:
    push %rbx
    push %r12
    push %r13
    mov %rdi,%r12
    mov %esi,%ebx
    mov %edx,%r13d
    mov %rcx,%r8
    jmp .Limage_queue_remaining
test_image_stop:
    movl $-1,x11_fd(%rip)
    movl $0,.Limage_state(%rip)
    movq $0,.Limage_pixels(%rip)
    ret
# Test-only EINTR injection; all other calls execute the original Linux syscall.
test_sendmsg_syscall:
    cmpl $0,test_sendmsg_eintr(%rip)
    je 1f
    movl $0,test_sendmsg_eintr(%rip)
    mov $-4,%rax
    ret
1:  syscall
    ret
.section .bss
.globl test_sendmsg_eintr
test_sendmsg_eintr: .skip 4
"""


class Iovec(C.Structure):
    _fields_ = [("base", C.c_void_p), ("length", C.c_size_t)]


class ImageWireTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-image-wire-")
        cls.addClassCleanup(cls.temp.cleanup)
        folder = Path(cls.temp.name)
        image = (ROOT / "include/x11_raster.inc").read_text()
        split = image.index(".Limage_send_retry:\n")
        image = image[:split] + image[split:].replace("    syscall\n",
                                                      "    call test_sendmsg_syscall\n", 1)
        include = folder / "image.inc"
        include.write_text(image)
        source = folder / "image-x11.s"
        original = (ROOT / "src/x11.s").read_text()
        source.write_text(original.replace('.include "x11_raster.inc"',
                                           f'.include "{include}"') + "\n" + BRIDGE)
        cls.lib = build(overrides={"x11": source})
        cls.lib.test_image_start.argtypes = [C.c_int, C.c_void_p] + [C.c_uint] * 4
        cls.lib.test_image_queue.argtypes = [C.c_void_p, C.c_size_t]
        cls.lib.test_image_suffix.argtypes = [C.c_void_p, C.c_uint, C.c_uint, C.c_size_t]
        cls.lib.test_image_queued_bytes.restype = C.c_void_p
        for name in ("step", "repeat", "queue", "suffix"):
            getattr(cls.lib, "test_image_" + name).restype = C.c_long

    def setUp(self):
        # socketpair also works when creating a named Unix socket is forbidden.
        try:
            self.client, self.peer = socket.socketpair()
        except PermissionError:
            with socket.socket() as listener:
                listener.bind(("127.0.0.1", 0))
                listener.listen(1)
                self.client = socket.create_connection(listener.getsockname())
                self.peer, _ = listener.accept()
        self.client.setblocking(False)
        self.peer.setblocking(False)
        self.client.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4096)
        self.peer.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4096)
        self.addCleanup(self.client.close)
        self.addCleanup(self.peer.close)
        self.addCleanup(self.lib.test_image_stop)

    def start(self, width, height, limit, sequence=0):
        self.width, self.height, self.limit = width, height, limit
        self.pixels = array.array("I", ((i * 2654435761) & 0xffffffff
                                      for i in range(width * height))).tobytes()
        self.buffer = C.create_string_buffer(self.pixels)
        self.lib.test_image_start(self.client.fileno(), self.buffer, width, height, limit, sequence)

    def receive(self):
        data = bytearray()
        while True:
            try:
                block = self.peer.recv(65536)
            except BlockingIOError:
                return data
            if not block:
                return data
            data.extend(block)

    def finish(self):
        data = bytearray()
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            data.extend(self.receive())
            self.assertEqual(self.lib.test_image_step(), 0)
            if self.lib.test_image_state() == 0 and self.lib.test_image_pending() == 0:
                data.extend(self.receive())
                return bytes(data)
        self.fail("image stream did not finish after the peer resumed reading")

    def check_wire(self, data, controls=0):
        offset = x = y = requests = copies = noops = 0
        while offset < len(data):
            self.assertGreaterEqual(len(data) - offset, 4)
            opcode, _, units = struct.unpack_from("<BBH", data, offset)
            self.assertGreater(units, 0)
            size = units * 4
            packet = data[offset:offset + size]
            self.assertEqual(len(packet), size)
            if opcode == 72:
                self.assertEqual(copies, 0)
                fields = struct.unpack_from("<BBHIIHHhhBBH", packet)
                _, fmt, _, pixmap, gc, width, height, left, top, pad, depth, unused = fields
                self.assertEqual((fmt, pixmap, gc, pad, depth, unused), (2, 77, 78, 0, 24, 0))
                self.assertEqual((left, top), (x, y))
                self.assertGreater(width, 0)
                self.assertGreater(height, 0)
                self.assertLessEqual(x + width, self.width)
                self.assertLessEqual(y + height, self.height)
                self.assertLessEqual(size, self.limit)
                self.assertEqual(size, 24 + width * height * 4)
                expected = b"".join(self.pixels[((y + row) * self.width + x) * 4:
                                                ((y + row) * self.width + x + width) * 4]
                                    for row in range(height))
                self.assertEqual(packet[24:], expected)
                if height > 1:
                    self.assertEqual((x, width), (0, self.width))
                x += width
                if x == self.width:
                    x = 0
                    y += height
            elif opcode == 62:
                self.assertEqual((x, y), (0, self.height))
                self.assertEqual(packet, struct.pack("<BBHIIIhhhhHH", 62, 0, 7, 77, 79, 78,
                                                     0, 0, 0, 0, self.width, self.height))
                copies += 1
            else:
                self.assertEqual(packet, b"\x7f\0\x01\0")
                noops += 1
            requests += 1
            offset += size
        self.assertEqual((copies, noops, x, y), (1, controls, 0, self.height))
        return requests

    def test_real_stream_horizontal_and_multirow_stripes(self):
        for width, height, limit in ((31, 5, 4096), (1023, 7, 4096), (824, 456, 65536)):
            with self.subTest(width=width, height=height, limit=limit):
                self.start(width, height, limit, 65534)
                requests = self.check_wire(self.finish())
                self.assertEqual(self.lib.test_image_sequence(), (65534 + requests) & 65535)

    def test_eintr_backpressure_controls_and_immutable_pending_frame(self):
        self.start(824, 456, 65536)
        control = b"\x7f\0\x01\0"
        self.assertEqual(self.lib.test_image_queue(control, len(control)), 0)
        var(self.lib, "test_sendmsg_eintr", 1)
        self.assertEqual(self.lib.test_image_step(), 0)
        self.assertEqual(var(self.lib, "test_sendmsg_eintr"), 0)
        stable = 0
        previous = None
        for _ in range(128):
            self.assertEqual(self.lib.test_image_step(), 0)
            current = (self.lib.test_image_sequence(), self.lib.test_image_pending())
            stable = stable + 1 if current == previous and current[1] > 0 else 0
            previous = current
            if stable == 3:
                break
        self.assertEqual(stable, 3, "stream did not reach bounded socket backpressure")
        self.assertLessEqual(previous[1], 4 * 65536)
        self.assertEqual(self.lib.test_image_repeat(), 0)
        self.assertEqual(self.buffer.raw[:-1], self.pixels)
        self.assertEqual(self.lib.test_image_queue(control, len(control)), 0)
        data = self.finish()
        self.assertTrue(data.startswith(control))
        requests = self.check_wire(data, controls=2)
        self.assertEqual(self.lib.test_image_sequence(), requests & 65535)
        self.assertNotEqual(self.lib.test_image_redraw(), 0)

    def test_short_write_suffix_at_header_and_pixel_boundaries(self):
        parts = [b"H" * 24, bytes(range(80)), b"J" * 24, b"pixels" * 17]
        buffers = [C.create_string_buffer(part) for part in parts]
        vectors = (Iovec * len(parts))(*(Iovec(C.addressof(buf), len(part))
                                        for part, buf in zip(parts, buffers)))
        raw = b"".join(parts)
        for accepted in (0, 1, 23, 24, 25, 103, 104, 105, 127, 128, len(raw) - 1):
            with self.subTest(accepted=accepted):
                self.assertEqual(self.lib.test_image_suffix(vectors, len(parts), len(raw), accepted), 0)
                remaining = self.lib.test_image_pending()
                self.assertEqual(remaining, len(raw) - accepted)
                self.assertEqual(C.string_at(self.lib.test_image_queued_bytes(), remaining), raw[accepted:])

    def test_closed_peer_returns_io_error(self):
        self.start(31, 5, 4096)
        self.peer.close()
        self.assertIn(self.lib.test_image_step(), (-32, -104))


if __name__ == "__main__":
    unittest.main()
