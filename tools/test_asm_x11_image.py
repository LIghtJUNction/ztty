#!/usr/bin/env python3
"""Check native PutImage bytes and backpressure on an owned real stream socket."""
import array
import ctypes as C
import mmap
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
.globl test_image_regions,test_image_backing_size
.globl test_image_clock,test_image_idle_tick,test_image_deadline,test_image_timer
.globl test_image_next,test_image_flush,test_image_release
.globl test_image_prepare_regions,test_image_prepare_root,test_image_discarded
.globl test_image_prepare_hook
test_image_start:
    mov %edi,x11_fd(%rip)
    mov %rsi,.Limage_pixels(%rip)
    mov %rsi,.Limage_surface(%rip)
    mov %edx,.Lwidth(%rip)
    mov %edx,.Limage_surface+8(%rip)
    mov %ecx,.Lheight(%rip)
    mov %ecx,.Limage_surface+12(%rip)
    mov %edx,.Limage_width(%rip)
    mov %ecx,.Limage_height(%rip)
    mov %r8d,.Limage_limit(%rip)
    mov %r9w,.Lsequence(%rip)
    movq $0,.Limage_bytes(%rip)
    movl $0,test_madvise_error(%rip)
    movl $0,test_madvise_calls(%rip)
    movl $0,test_trim_calls(%rip)
    movl $0,test_io_advice_calls(%rip)
    movl $0,test_io_advice_error(%rip)
    movl $0,.Lin_used(%rip)
    movl $0,.Lforce_redraw(%rip)
    movl $0,test_populate_calls(%rip)
    movl $0,test_populate_error(%rip)
    movl $0,test_paint_error(%rip)
    movl $0,.Limage_discarded(%rip)
    movq $0,frontend_damage_prepare_hook(%rip)
    movq $0,frontend_paint_hook(%rip)
    movq $1000,test_image_now(%rip)
    movq $0,.Limage_reclaim_deadline(%rip)
    movl $0,x11_tick_ms(%rip)
    movl $0,.Limage_rect(%rip)
    movl $1,frontend_damage_count(%rip)
    movq $0,frontend_damage_rects(%rip)
    mov %edx,frontend_damage_rects+8(%rip)
    mov %ecx,frontend_damage_rects+12(%rip)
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
test_image_regions:
    mov %esi,frontend_damage_count(%rip)
    mov %esi,%ecx
    shl $4,%ecx
    mov %rdi,%rsi
    lea frontend_damage_rects(%rip),%rdi
    rep movsb
    ret
test_image_backing_size:
    mov %rdi,.Limage_bytes(%rip)
    ret
test_image_clock:
    mov %rdi,test_image_now(%rip)
    ret
test_image_monotonic_ms:
    mov test_image_now(%rip),%rax
    ret
test_image_idle_tick:
    mov frontend_tick_ms(%rip),%eax
    mov %eax,x11_tick_ms(%rip)
    jmp .Limage_reclaim_tick
test_image_deadline:
    mov .Limage_reclaim_deadline(%rip),%rax
    ret
test_image_timer:
    mov x11_tick_ms(%rip),%eax
    ret
test_image_next:
    movq $0,.Limage_reclaim_deadline(%rip)
    movl $0,.Limage_rect(%rip)
    movl $0,.Limage_x(%rip)
    movl $0,.Limage_y(%rip)
    movl $1,.Limage_state(%rip)
    ret
# Production begin+prepare, before a workspace reports the surfaces it paints.
test_image_prepare_regions:
    push %rbx
    movq $1,frontend_paint_hook(%rip)
    lea .Limage_surface(%rip),%rdi
    call frontend_damage_begin
    call .Limage_prepare_begin
    call frontend_damage_reset
    pop %rbx
    ret
test_image_prepare_root:
    push %rbx
    movq $0,frontend_paint_hook(%rip)
    lea .Limage_surface(%rip),%rdi
    call frontend_damage_begin
    call .Limage_prepare_begin
    pop %rbx
    ret
test_image_discarded:
    mov .Limage_discarded(%rip),%eax
    ret
test_image_prepare_hook:
    mov frontend_damage_prepare_hook(%rip),%rax
    ret
# Only frontend painting is injected; frame begin/end/error and output are real.
test_image_frontend_paint:
    mov test_paint_error(%rip),%eax
    ret
test_image_flush: jmp .Lflush
test_image_release: jmp .Limage_release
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
    movq $0,frontend_damage_prepare_hook(%rip)
    movq $0,frontend_paint_hook(%rip)
    movl $0,.Limage_discarded(%rip)
    movq $0,.Limage_reclaim_deadline(%rip)
    movl $0,x11_tick_ms(%rip)
    movl $0,frontend_tick_ms(%rip)
    movl $-1,x11_fd(%rip)
    movl $0,.Limage_state(%rip)
    movq $0,.Limage_pixels(%rip)
    movq $0,.Limage_bytes(%rip)
    ret
# Startup uses the same private X11 object, but its replies expire before
# the live input stream starts. Keep production discard bounds unchanged.
.globl test_setup_reply_buffer,test_setup_discard_reply
test_setup_reply_buffer:
    lea .Lreplybuf(%rip),%rax
    ret
test_setup_discard_reply: jmp .Lsetup_discard_reply
# Test-only EINTR injection; all other calls execute the original Linux syscall.
test_sendmsg_syscall:
    cmpl $0,test_sendmsg_eintr(%rip)
    je 1f
    movl $0,test_sendmsg_eintr(%rip)
    mov $-4,%rax
    ret
1:  syscall
    ret
test_madvise_syscall:
    cmp $23,%edx
    je test_populate_syscall
    incl test_madvise_calls(%rip)
    movslq test_madvise_error(%rip),%rax
    test %rax,%rax
    jnz 1f
    mov $28,%eax
    syscall
1:  ret
test_populate_syscall:
    incl test_populate_calls(%rip)
    mov %rdi,test_populate_address(%rip)
    mov %rsi,test_populate_length(%rip)
    movslq test_populate_error(%rip),%rax
    test %rax,%rax
    jnz 1f
    mov $28,%eax
    syscall
1:  mov %rax,test_populate_result(%rip)
    ret
.section .bss
.globl test_sendmsg_eintr,test_madvise_error,test_madvise_calls
.globl test_populate_calls,test_populate_error,test_populate_address
.globl test_populate_length,test_populate_result,test_paint_error
.balign 8
test_populate_address: .skip 8
test_populate_length: .skip 8
test_populate_result: .skip 8
test_populate_calls: .skip 4
test_populate_error: .skip 4
test_paint_error: .skip 4
.balign 8
test_image_now: .skip 8
test_madvise_calls: .skip 4
test_madvise_error: .skip 4
test_sendmsg_eintr: .skip 4

.section .text
.globl test_image_scratch_bounds
test_image_scratch_bounds:
    lea .Lauthbuf(%rip),%rax
    mov %rax,0(%rdi)
    lea .Lreplybuf+262144(%rip),%rax
    mov %rax,8(%rdi)
    lea .Lout(%rip),%rax
    mov %rax,16(%rdi)
    lea .Lin(%rip),%rax
    mov %rax,24(%rdi)
    lea .Lreplybuf(%rip),%rax
    mov %rax,32(%rdi)
    lea .Limage_request(%rip),%rax
    mov %rax,40(%rdi)
    ret
test_image_trim_scratch:
    incl test_trim_calls(%rip)
    jmp frontend_trim_scratch
test_image_io_madvise:
    incl test_io_advice_calls(%rip)
    movslq test_io_advice_error(%rip),%rax
    test %rax,%rax
    jnz 1f
    mov $28,%eax
    syscall
1:  ret
.section .bss
.globl test_trim_calls,test_io_advice_calls,test_io_advice_error
test_trim_calls: .skip 4
test_io_advice_calls: .skip 4
test_io_advice_error: .skip 4
.globl test_idle_in_used,test_idle_again,test_idle_force_redraw,test_idle_events
.globl test_idle_live,test_idle_deadline
.set test_idle_in_used,.Lin_used
.set test_idle_again,.Limage_again
.set test_idle_force_redraw,.Lforce_redraw
.set test_idle_events,.Levent_flags
.set test_idle_live,.Llive
.set test_idle_deadline,.Limage_reclaim_deadline
"""


class Iovec(C.Structure):
    _fields_ = [("base", C.c_void_p), ("length", C.c_size_t)]


class Surface(C.Structure):
    _fields_ = [("pixels", C.c_void_p), ("width", C.c_uint32),
                ("height", C.c_uint32), ("stride", C.c_uint32),
                ("cell_width", C.c_uint32), ("cell_height", C.c_uint32),
                ("pad_x", C.c_uint32), ("pad_y", C.c_uint32)]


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
        image = image.replace("    mov $28,%eax\n    syscall\n",
                              "    mov $28,%eax\n    call test_madvise_syscall\n")
        image = image.replace("    call monotonic_ms\n", "    call test_image_monotonic_ms\n")
        image = image.replace("call frontend_paint\n", "call test_image_frontend_paint\n")
        include = folder / "image.inc"
        include.write_text(image)
        source = folder / "image-x11.s"
        original = (ROOT / "src/x11.s").read_text()
        start=original.index('.Lidle_trim_scratch:\n')
        end=original.index('x11_open:\n',start)
        trim=original[start:end].replace('    syscall\n','    call test_image_io_madvise\n')
        trim=trim.replace('call frontend_trim_scratch\n','call test_image_trim_scratch\n')
        original=original[:start]+trim+original[end:]
        source.write_text(original.replace('.include "x11_raster.inc"',
                                           f'.include "{include}"') + "\n" + BRIDGE)
        cls.lib = build(overrides={"x11": source})
        cls.lib.test_image_start.argtypes = [C.c_int, C.c_void_p] + [C.c_uint] * 4
        cls.lib.test_image_queue.argtypes = [C.c_void_p, C.c_size_t]
        cls.lib.test_image_regions.argtypes = [C.c_void_p, C.c_uint]
        cls.lib.test_image_scratch_bounds.argtypes = [C.c_void_p]
        cls.lib.test_image_backing_size.argtypes = [C.c_size_t]
        cls.lib.test_image_clock.argtypes = [C.c_ulonglong]
        cls.lib.test_image_deadline.restype = C.c_ulonglong
        cls.lib.test_image_suffix.argtypes = [C.c_void_p, C.c_uint, C.c_uint, C.c_size_t]
        cls.lib.test_image_queued_bytes.restype = C.c_void_p
        cls.lib.test_image_prepare_hook.restype = C.c_void_p
        cls.lib.test_setup_reply_buffer.restype = C.c_void_p
        cls.lib.test_setup_discard_reply.restype = C.c_long
        cls.lib.frontend_damage_surface.argtypes = [C.c_void_p]
        for name in ("step", "repeat", "queue", "suffix", "idle_tick", "flush"):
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


    def regions(self, rectangles):
        wire = b"".join(struct.pack("<4I", *rect) for rect in rectangles)
        self.lib.test_image_regions(wire, len(rectangles))

    def check_damage_wire(self, data, rectangles, retained=None):
        actual = bytearray(retained if retained is not None else b"\x5a" * len(self.pixels))
        expected = actual.copy()
        wanted = bytearray(self.width * self.height)
        covered = wanted.copy()
        for x, y, width, height in rectangles:
            for row in range(y, y + height):
                first = row * self.width + x
                wanted[first:first + width] = b"\x01" * width
                expected[first * 4:(first + width) * 4] = self.pixels[first * 4:(first + width) * 4]
        offset = requests = copies = 0
        while offset < len(data):
            opcode, _, units = struct.unpack_from("<BBH", data, offset)
            size = units * 4
            packet = data[offset:offset + size]
            self.assertEqual(len(packet), size)
            self.assertGreater(size, 0)
            if opcode == 72:
                self.assertEqual(copies, 0)
                _, fmt, _, pixmap, gc, width, height, x, y, pad, depth, unused = struct.unpack_from(
                    "<BBHIIHHhhBBH", packet)
                self.assertEqual((fmt, pixmap, gc, pad, depth, unused), (2, 77, 78, 0, 24, 0))
                self.assertGreater(width, 0)
                self.assertGreater(height, 0)
                self.assertLessEqual(size, self.limit)
                self.assertEqual(size, 24 + width * height * 4)
                self.assertTrue(any(rx <= x and ry <= y and
                                    x + width <= rx + rw and y + height <= ry + rh
                                    for rx, ry, rw, rh in rectangles))
                for row in range(height):
                    first = (y + row) * self.width + x
                    pixels = packet[24 + row * width * 4:24 + (row + 1) * width * 4]
                    self.assertEqual(pixels, self.pixels[first * 4:(first + width) * 4])
                    self.assertEqual(covered[first:first + width], b"\x00" * width)
                    covered[first:first + width] = b"\x01" * width
                    actual[first * 4:(first + width) * 4] = pixels
            else:
                self.assertEqual(opcode, 62)
                self.assertEqual(packet, struct.pack("<BBHIIIhhhhHH", 62, 0, 7, 77, 79, 78,
                                                     0, 0, 0, 0, self.width, self.height))
                copies += 1
            requests += 1
            offset += size
        self.assertEqual(copies, 1)
        self.assertEqual(covered, wanted)
        self.assertEqual(actual, expected)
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


    def test_disjoint_dirty_rectangles_keep_clean_server_pixels(self):
        self.start(824, 456, 65536, 65534)
        rectangles = [(11, 7, 73, 118), (420, 19, 31, 200),
                      (0, 310, 824, 50), (730, 400, 94, 56)]
        self.regions(rectangles)
        requests = self.check_damage_wire(self.finish(), rectangles)
        self.assertEqual(self.lib.test_image_sequence(), (65534 + requests) & 65535)

    def test_no_damage_only_copies_the_retained_pixmap(self):
        self.start(31, 5, 4096)
        self.regions([])
        self.assertEqual(self.check_damage_wire(self.finish(), []), 1)

    def owned_mapping(self, width=824, height=456):
        self.start(width, height, 65536)
        mapping = mmap.mmap(-1, len(self.pixels), flags=mmap.MAP_PRIVATE | mmap.MAP_ANONYMOUS)
        self.addCleanup(mapping.close)
        mapping[:] = self.pixels
        address = C.addressof(C.c_char.from_buffer(mapping))
        self.lib.test_image_start(self.client.fileno(), address, width, height, self.limit, 0)
        self.lib.test_image_backing_size(len(self.pixels))
        return mapping, address

    def resident(self, address):
        result = (C.c_ubyte * ((len(self.pixels) + 4095) // 4096))()
        libc = C.CDLL(None, use_errno=True)
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        self.assertEqual(libc.mincore(address, len(self.pixels), result), 0)
        return [bool(value & 1) for value in result]

    def test_cpu_pages_survive_backpressure_and_expire_once_after_idle(self):
        mapping, address = self.owned_mapping()
        self.assertTrue(all(self.resident(address)))
        self.assertEqual(self.lib.test_image_step(), 0)
        self.assertNotEqual(self.lib.test_image_state(), 0)
        self.lib.test_image_clock(5000)
        self.assertEqual(self.lib.test_image_idle_tick(), 0)
        self.assertEqual(var(self.lib, "test_madvise_calls"), 0)
        self.assertEqual(mapping[:], self.pixels)
        self.check_wire(self.finish())
        self.assertEqual(self.lib.test_image_deadline(), 5100)
        self.assertTrue(all(self.resident(address)))
        self.lib.test_image_clock(5099)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_timer(), 1)
        self.assertTrue(all(self.resident(address)))
        self.lib.test_image_clock(5100)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)
        self.assertEqual(self.lib.test_image_deadline(), 0)
        self.assertEqual(self.lib.test_image_timer(), 0)
        self.assertFalse(any(self.resident(address)))
        self.lib.test_image_clock(6000)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)
        self.assertEqual(mapping[:], b"\x00" * len(self.pixels))
        # A post-idle paint touches only dirty rectangles. All other CPU pixels
        # are zero; their prior server-side pixels must remain unchanged.
        old_frame = self.pixels
        rectangles = [(16, 20, 80, 90), (500, 310, 100, 100)]
        for x, y, width, height in rectangles:
            for row in range(y, y + height):
                first = (row * self.width + x) * 4
                mapping[first:first + width * 4] = b"\x19\x73\xb2\xff" * width
        self.pixels = mapping[:]
        self.lib.test_image_next()
        self.regions(rectangles)
        self.check_damage_wire(self.finish(), rectangles, old_frame)
        self.assertEqual(self.lib.test_image_deadline(), 6100)
        self.lib.test_image_clock(6100)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 2)
        self.assertFalse(any(self.resident(address)))

    def test_active_frames_reuse_resident_pages_without_reclaim(self):
        mapping, address = self.owned_mapping()
        for frame in range(6):
            now = 1000 + frame * 16
            self.lib.test_image_clock(now)
            if frame:
                self.lib.test_image_next()
            mapping[:] = self.pixels
            self.check_wire(self.finish())
            self.assertEqual(self.lib.test_image_deadline(), now + 100)
            self.lib.test_image_clock(now + 15)
            self.lib.test_image_idle_tick()
            self.assertEqual(var(self.lib, "test_madvise_calls"), 0)
            self.assertTrue(all(self.resident(address)))
        self.lib.test_image_clock(now + 100)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)
        self.assertFalse(any(self.resident(address)))

    def test_reclaim_waits_for_queue_and_preserves_other_timers(self):
        mapping, address = self.owned_mapping(31, 5)
        self.check_wire(self.finish())
        var(self.lib, "frontend_tick_ms", 7)
        self.lib.test_image_clock(1001)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_timer(), 7)
        control = b"\x7f\0\x01\0"
        self.assertEqual(self.lib.test_image_queue(control, len(control)), 0)
        var(self.lib, "frontend_tick_ms", 0)
        self.lib.test_image_clock(1200)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_deadline(), 1100)
        self.assertEqual(self.lib.test_image_timer(), 0)
        self.assertEqual(var(self.lib, "test_madvise_calls"), 0)
        self.assertTrue(all(self.resident(address)))
        self.assertNotEqual(var(self.lib, "x11_wanted_events") & 4, 0)
        self.assertEqual(self.lib.test_image_flush(), 0)
        self.assertEqual(bytes(self.receive()), control)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)
        self.assertFalse(any(self.resident(address)))

    def test_resize_or_close_release_cancels_the_old_deadline(self):
        self.start(31, 5, 4096)
        libc = C.CDLL(None, use_errno=True)
        libc.mmap.argtypes = [C.c_void_p, C.c_size_t, C.c_int, C.c_int, C.c_int, C.c_long]
        libc.mmap.restype = C.c_void_p
        libc.munmap.argtypes = [C.c_void_p, C.c_size_t]
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        length = len(self.pixels)
        address = libc.mmap(None, length, 3, mmap.MAP_PRIVATE | mmap.MAP_ANONYMOUS, -1, 0)
        self.assertNotEqual(address, C.c_void_p(-1).value)
        alive = [True]
        self.addCleanup(lambda: libc.munmap(address, length) if alive[0] else None)
        C.memmove(address, self.pixels, length)
        self.lib.test_image_start(self.client.fileno(), address, self.width, self.height, self.limit, 0)
        self.lib.test_image_backing_size(length)
        self.check_wire(self.finish())
        self.assertEqual(self.lib.test_image_deadline(), 1100)
        C.c_void_p.in_dll(self.lib, "frontend_damage_prepare_hook").value = 1
        self.lib.test_image_release()
        alive[0] = False
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(self.lib.test_image_discarded(), 0)
        self.assertEqual(self.lib.test_image_deadline(), 0)
        page = C.c_ubyte()
        self.assertEqual(libc.mincore(address, length, C.byref(page)), -1)
        self.assertEqual(C.get_errno(), 12)  # ENOMEM: old mapping was unmapped.
        self.lib.test_image_clock(2000)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 0)
        self.assertEqual(self.lib.test_image_timer(), 0)

    def test_reclaim_failure_is_best_effort_without_timer_retry(self):
        mapping, address = self.owned_mapping(31, 5)
        var(self.lib, "test_madvise_error", -22)
        self.check_wire(self.finish())
        self.lib.test_image_clock(1100)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_state(), 0)
        self.assertEqual(self.lib.test_image_deadline(), 0)
        self.assertEqual(self.lib.test_image_timer(), 0)
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)
        self.assertEqual(mapping[:], self.pixels)
        self.assertTrue(all(self.resident(address)))
        self.lib.test_image_clock(1200)
        self.lib.test_image_idle_tick()
        self.assertEqual(var(self.lib, "test_madvise_calls"), 1)


    def discard_mapping(self, width=824, height=456):
        mapping, address = self.owned_mapping(width, height)
        self.check_wire(self.finish())
        self.lib.test_image_clock(1100)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_discarded(), 1)
        self.assertFalse(any(self.resident(address)))
        return mapping, address

    def prepare_surface(self, address, x, y, width, height):
        surface = Surface(address + (y * self.width + x) * 4,
                          width, height, self.width * 4, 8, 16, 4, 4)
        return self.lib.frontend_damage_surface(C.byref(surface))

    def require_populate(self):
        result = C.c_long.in_dll(self.lib, "test_populate_result").value
        if result in (-22, -38, -95):
            self.skipTest("kernel has no MADV_POPULATE_WRITE support")
        self.assertEqual(result, 0)

    def test_discarded_root_populates_before_paint_once(self):
        mapping, address = self.discard_mapping()
        self.assertEqual(self.lib.test_image_prepare_root(), 0)
        self.require_populate()
        self.assertEqual(var(self.lib, "test_populate_calls"), 1)
        self.assertTrue(all(self.resident(address)))
        self.assertEqual(mapping[:], b"\0" * len(self.pixels))
        self.assertEqual(self.lib.test_image_discarded(), 0)
        self.lib.frontend_damage_end()
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(self.lib.test_image_prepare_root(), 0)
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(var(self.lib, "test_populate_calls"), 1)
        self.lib.frontend_damage_end()

    def test_full_width_roi_populates_only_covered_pages_and_clips_bottom(self):
        mapping, address = self.discard_mapping()
        self.lib.test_image_prepare_regions()
        self.assertTrue(self.lib.test_image_prepare_hook())
        y, height = 37, 19
        self.assertEqual(self.prepare_surface(address, 0, y, self.width, height), 0)
        self.require_populate()
        first = y * self.width * 4 // 4096
        end = ((y + height) * self.width * 4 + 4095) // 4096
        self.assertEqual(self.resident(address),
                         [first <= p < end for p in range(len(self.resident(address)))])
        self.assertEqual(C.c_ulonglong.in_dll(self.lib, "test_populate_address").value,
                         address + first * 4096)
        self.assertEqual(C.c_ulonglong.in_dll(self.lib, "test_populate_length").value,
                         (y + height) * self.width * 4 - first * 4096)
        self.assertEqual(self.prepare_surface(address, 0, self.height - 3,
                                             self.width, 100), 0)
        bottom = (self.height - 3) * self.width * 4 // 4096
        self.assertEqual(self.resident(address),
                         [first <= p < end or p >= bottom
                          for p in range(len(self.resident(address)))])
        self.assertEqual(var(self.lib, "test_populate_calls"), 2)
        self.lib.frontend_damage_end()
        self.assertFalse(self.lib.test_image_prepare_hook())

    def test_narrow_roi_stays_demand_paged_and_wire_retains_clean_pixels(self):
        mapping, address = self.discard_mapping()
        old_frame = self.pixels
        self.lib.test_image_prepare_regions()
        self.assertEqual(self.prepare_surface(address, 0, 0, self.width // 2, 10), 0)
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)
        self.assertFalse(any(self.resident(address)))
        self.lib.frontend_damage_reset()
        rect = (16, 20, 80, 90)
        self.assertEqual(self.prepare_surface(address, *rect), 0)
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)
        self.assertFalse(any(self.resident(address)))
        x, y, width, height = rect
        for row in range(y, y + height):
            first = (row * self.width + x) * 4
            mapping[first:first + width * 4] = b"\x19\x73\xb2\xff" * width
        self.lib.frontend_damage_end()
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.pixels = mapping[:]
        self.lib.test_image_next()
        self.regions([rect])
        self.check_damage_wire(self.finish(), [rect], old_frame)
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)

    def test_populate_failure_keeps_damage_and_drawing_without_retry(self):
        mapping, address = self.discard_mapping()
        self.lib.test_image_prepare_regions()
        var(self.lib, "test_populate_error", -22)
        rect = (0, 0, self.width, self.height)
        self.assertEqual(self.prepare_surface(address, *rect), 0)
        self.assertEqual(var(self.lib, "test_populate_calls"), 1)
        self.assertEqual(var(self.lib, "frontend_damage_error"), 0)
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertFalse(any(self.resident(address)))
        self.assertEqual(self.prepare_surface(address, 0, 1, self.width, 3), 0)
        self.assertEqual(var(self.lib, "test_populate_calls"), 1)
        mapping[:] = self.pixels
        self.lib.frontend_damage_end()
        self.lib.test_image_next()
        self.regions([rect])
        self.check_wire(self.finish())
        self.assertTrue(all(self.resident(address)))

    def test_active_and_failed_reclaim_never_install_prepare_hook(self):
        mapping, address = self.owned_mapping()
        self.check_wire(self.finish())
        self.lib.test_image_prepare_regions()
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(self.prepare_surface(address, 0, 0, self.width, self.height), 0)
        self.lib.frontend_damage_end()
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)
        var(self.lib, "test_madvise_error", -22)
        self.lib.test_image_clock(1100)
        self.lib.test_image_idle_tick()
        self.assertEqual(self.lib.test_image_discarded(), 0)
        self.lib.test_image_prepare_root()
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)
        self.lib.frontend_damage_end()
        self.assertEqual(mapping[:], self.pixels)

    def test_paint_error_clears_prepare_hook_without_output(self):
        mapping, address = self.discard_mapping()
        # The actual frame path must end the hook even if painting aborts.
        C.c_void_p.in_dll(self.lib, "frontend_paint_hook").value = 1
        var(self.lib, "test_paint_error", -5)
        self.assertEqual(self.lib.test_image_repeat(), -5)
        self.assertEqual(self.receive(), b"")
        self.assertEqual(self.lib.test_image_state(), 0)
        self.assertFalse(self.lib.test_image_prepare_hook())
        self.assertEqual(self.lib.frontend_damage_surface(None), 0)
        self.assertEqual(var(self.lib, "frontend_damage_error"), 0)
        self.assertEqual(var(self.lib, "test_populate_calls"), 0)

    def test_expired_setup_reply_releases_only_owned_whole_pages(self):
        begin = self.lib.test_setup_reply_buffer()
        limit = begin + 262144
        start, end = (begin + 4095) & -4096, limit & -4096
        self.assertLess(start, end)
        leading = C.c_ubyte.from_address(begin - 1)
        trailing = C.c_ubyte.from_address(limit)
        saved = leading.value, trailing.value
        libc = C.CDLL(None, use_errno=True)
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        bits = (C.c_ubyte * ((end - start) // 4096))()
        try:
            # Both canaries are outside the reply capacity, including any
            # alignment padding. Neither may be discarded with this storage.
            leading.value, trailing.value = 0x39, 0x73
            C.memset(begin, 0xa7, limit - begin)
            self.assertEqual(libc.mincore(start, end - start, bits), 0)
            self.assertTrue(all(value & 1 for value in bits))
            self.assertEqual(self.lib.test_setup_discard_reply(), 0)
            self.assertEqual(libc.mincore(start, end - start, bits), 0)
            self.assertFalse(any(value & 1 for value in bits))
            self.assertEqual((leading.value, trailing.value), (0x39, 0x73))
            self.assertEqual(C.string_at(begin, start - begin),
                             b"\xa7" * (start - begin))
            self.assertEqual(C.string_at(end, limit - end),
                             b"\xa7" * (limit - end))
            self.assertEqual(C.string_at(start, end - start), bytes(end - start))
        finally:
            leading.value, trailing.value = saved

    def idle_scratch_pages(self):
        fields=(C.c_uint64*6)()
        self.lib.test_image_scratch_bounds(fields)
        begin,end,out_,in_,reply,headers=fields
        low,high=(begin+4095)&-4096,end&-4096
        pages=sorted({out_&-4096,in_&-4096,reply&-4096})
        self.assertTrue(all(low<=page<high for page in pages))
        return low,high,pages,headers

    def idle_pages_resident(self,pages):
        libc=C.CDLL(None,use_errno=True)
        libc.mincore.argtypes=[C.c_void_p,C.c_size_t,C.c_void_p]
        bits=[]
        for page in pages:
            bit=C.c_ubyte()
            self.assertEqual(libc.mincore(page,4096,C.byref(bit)),0)
            bits.append(bool(bit.value&1))
        return bits

    def test_idle_io_and_render_scratch_expire_once_after_complete_frame(self):
        mapping,address=self.owned_mapping(31,5)
        self.check_wire(self.finish())
        low,high,pages,headers=self.idle_scratch_pages()
        left,right=C.c_ubyte.from_address(low-1),C.c_ubyte.from_address(high)
        saved=left.value,right.value
        try:
            left.value,right.value=0x39,0x73
            for page in pages:C.memset(page,0xa7,4096)
            frozen=C.string_at(headers,96+2048+8+56)
            self.lib.test_image_clock(1099)
            self.assertEqual(self.lib.test_image_idle_tick(),0)
            self.assertEqual(var(self.lib,'test_trim_calls'),0)
            self.assertTrue(all(self.idle_pages_resident(pages)))
            self.lib.test_image_clock(1100)
            self.assertEqual(self.lib.test_image_idle_tick(),0)
            self.assertEqual(var(self.lib,'test_trim_calls'),1)
            self.assertEqual(var(self.lib,'test_io_advice_calls'),1)
            self.assertFalse(any(self.idle_pages_resident(pages)))
            self.assertEqual((left.value,right.value),(0x39,0x73))
            self.assertEqual(C.string_at(headers,len(frozen)),frozen)
            self.assertEqual(self.lib.test_image_deadline(),0)
            self.lib.test_image_clock(9999)
            self.assertEqual(self.lib.test_image_idle_tick(),0)
            self.assertEqual(var(self.lib,'test_trim_calls'),1)
            self.assertEqual(var(self.lib,'test_io_advice_calls'),1)
        finally:left.value,right.value=saved

    def test_idle_scratch_keeps_partial_input_and_requested_repaint(self):
        for name,value in (('test_idle_in_used',1),('test_idle_again',1),
                           ('test_idle_force_redraw',1),('test_idle_events',1),
                           ('test_idle_live',0)):
            with self.subTest(guard=name):
                self.owned_mapping(31,5)
                self.check_wire(self.finish())
                _,_,pages,_=self.idle_scratch_pages()
                for page in pages:C.memset(page,0x51,4096)
                var(self.lib,name,value)
                self.lib.test_image_clock(1100)
                self.assertEqual(self.lib.test_image_idle_tick(),0)
                self.assertEqual(var(self.lib,'test_trim_calls'),0)
                self.assertEqual(var(self.lib,'test_io_advice_calls'),0)
                self.assertTrue(all(self.idle_pages_resident(pages)))
                var(self.lib,name,1 if name=='test_idle_live' else 0)

    def test_idle_scratch_never_discards_partial_sendmsg_transaction(self):
        mapping,address=self.owned_mapping()
        self.assertEqual(self.lib.test_image_step(),0)
        self.assertNotEqual(self.lib.test_image_state(),0)
        self.assertGreater(self.lib.test_image_pending(),0)
        pending=self.lib.test_image_pending()
        queued=C.string_at(self.lib.test_image_queued_bytes(),pending)
        _,_,_,headers=self.idle_scratch_pages()
        frozen=C.string_at(headers,96+2048+8+56)
        C.c_uint64.in_dll(self.lib,'test_idle_deadline').value=1000
        self.lib.test_image_clock(2000)
        self.assertEqual(self.lib.test_image_idle_tick(),0)
        self.assertEqual(var(self.lib,'test_trim_calls'),0)
        self.assertEqual(var(self.lib,'test_io_advice_calls'),0)
        self.assertEqual(C.string_at(self.lib.test_image_queued_bytes(),pending),queued)
        self.assertEqual(C.string_at(headers,len(frozen)),frozen)
        self.assertEqual(mapping[:],self.pixels)
        self.check_wire(self.finish())
        self.assertEqual(self.lib.test_image_deadline(),2100)
        self.lib.test_image_clock(2100)
        self.assertEqual(self.lib.test_image_idle_tick(),0)
        self.assertEqual(var(self.lib,'test_trim_calls'),1)
        self.assertEqual(var(self.lib,'test_io_advice_calls'),1)

    def test_idle_scratch_advice_failure_keeps_protocol_and_does_not_retry(self):
        for error in (-22,-5,-4):
            with self.subTest(error=error):
                self.owned_mapping(31,5)
                self.check_wire(self.finish())
                _,_,pages,_=self.idle_scratch_pages()
                for page in pages:C.memset(page,0x62,4096)
                var(self.lib,'test_io_advice_error',error)
                self.lib.test_image_clock(1100)
                self.assertEqual(self.lib.test_image_idle_tick(),0)
                self.assertEqual(var(self.lib,'test_trim_calls'),1)
                self.assertEqual(var(self.lib,'test_io_advice_calls'),1)
                self.assertTrue(all(self.idle_pages_resident(pages)))
                self.assertEqual(self.lib.test_image_deadline(),0)
                self.lib.test_image_clock(2100)
                self.assertEqual(self.lib.test_image_idle_tick(),0)
                self.assertEqual(var(self.lib,'test_io_advice_calls'),1)
                control=b'\x7f\0\x01\0'
                self.assertEqual(self.lib.test_image_queue(control,len(control)),0)
                self.assertEqual(self.lib.test_image_flush(),0)
                self.assertEqual(bytes(self.receive()),control)


    def test_closed_peer_returns_io_error(self):
        self.start(31, 5, 4096)
        self.peer.close()
        self.assertIn(self.lib.test_image_step(), (-32, -104))


if __name__ == "__main__":
    unittest.main()
