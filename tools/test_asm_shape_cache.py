#!/usr/bin/env python3
"""Verify dense shape buckets, complete capacity, and failure ownership."""
import ctypes as C
import hashlib
from pathlib import Path
import tempfile
import unittest

from asm_font_fixtures import resolve_font
from asm_frontend_test_support import build, var
from test_asm_native_ui import Surface

ROOT = Path(__file__).resolve().parents[1]

class Answer(C.Structure):
    _fields_ = [('glyphs', C.c_void_p), ('count', C.c_uint)]

class ShapeCacheTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory(prefix='ztty-shape-cache-')
        cls.addClassCleanup(temp.cleanup)
        source = Path(temp.name)/'raster.s'
        shaping = (ROOT/'include/raster_shaping.inc').read_text()
        assert shaping.count('    call font_shape\n') == 1
        # Only this call is redirected for a deterministic failure. The normal
        # branch tail-calls the real shaper with the original ABI and arguments.
        shaping = shaping.replace('    call font_shape\n', '    call cache_test_shape_impl\n')
        raster = (ROOT/'src/raster.s').read_text()
        assert raster.count('.include "raster_shaping.inc"') == 1
        source.write_text(raster.replace('.include "raster_shaping.inc"', shaping)+r'''
.section .text
.globl cache_test_shape,cache_test_state,cache_test_hash,cache_test_trim
cache_test_shape:
    push %rbx
    mov %rcx,%rbx
    call .Lrs_shape
    mov %rax,(%rbx)
    mov %edx,8(%rbx)
    pop %rbx
    ret
cache_test_shape_impl:
    incl cache_test_calls(%rip)
    cmpl $0,cache_test_fail(%rip)
    jne 1f
    jmp font_shape
1:  mov $-28,%rax
    ret
cache_test_state:
    lea .Lrs_cache(%rip),%rax
    mov %rax,(%rdi)
    lea .Lrs_arena(%rip),%rax
    mov %rax,8(%rdi)
    lea .Lrs_arena_used(%rip),%rax
    mov %rax,16(%rdi)
    lea .Lrs_shape_slots(%rip),%rax
    mov %rax,24(%rdi)
    lea .Lrs_shape_units(%rip),%rax
    mov %rax,32(%rdi)
    lea .Lrs_cache_records(%rip),%rax
    mov %rax,40(%rdi)
    ret
cache_test_hash: jmp .Lrs_hash
cache_test_trim: jmp frontend_trim_scratch
.section .data
.balign 4
.globl cache_test_calls,cache_test_fail
cache_test_calls: .long 0
cache_test_fail: .long 0
''')
        cls.lib = build(overrides={'raster': source})
        cls.lib.cache_test_shape.argtypes = [C.c_void_p, C.c_void_p, C.c_uint, C.c_void_p]
        cls.lib.cache_test_state.argtypes = [C.c_void_p]
        cls.lib.cache_test_hash.argtypes = [C.c_void_p, C.c_uint]
        cls.lib.cache_test_hash.restype = C.c_uint64
        cls.lib.cache_test_trim.restype = C.c_long
        cls.lib.font_shape.argtypes = [C.c_void_p, C.c_void_p, C.c_size_t,
                                      C.c_uint, C.c_void_p, C.c_size_t]
        cls.lib.font_shape.restype = C.c_long
        cls.lib.frontend_init.restype = C.c_long
        cls.lib.frontend_paint_model.argtypes = [C.c_void_p]
        cls.lib.frontend_paint_model.restype = C.c_long
        cls.lib.frontend_damage_begin.argtypes = [C.c_void_p]
        cls.lib.frontend_damage_begin.restype = C.c_long
        cls.lib.frontend_damage_end.restype = C.c_long
        cls.path = resolve_font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf')
        cls.face = cls.lib.font_open(str(cls.path).encode(), 0)
        assert cls.face > 0
        cls.addClassCleanup(cls.lib.font_close, cls.face)
        fields = (C.c_void_p*6)()
        cls.lib.cache_test_state(fields)
        cls.cache, cls.arena, cls.used, cls.slots, cls.units, cls.records = fields
        assert cls.arena-cls.cache == 40*512
        assert cls.records+32*513 <= cls.arena
        cls.pairs = {}
        index = 0
        while len(cls.pairs) < 512 or any(len(v) < 2 for v in cls.pairs.values()):
            raw = f'cache slot {index:05x}'.encode()
            slot = cls.lib.cache_test_hash(raw, len(raw)) & 511
            values = cls.pairs.setdefault(slot, [])
            if len(values) < 2:
                values.append(raw)
            index += 1

    def setUp(self):
        C.memset(self.cache, 0, 40*512)
        C.memset(self.arena, 0, 524288)
        C.c_uint.from_address(self.used).value = 0
        for name, value in [('cache_test_fail', 0), ('cache_test_calls', 0),
                            ('frontend_font_pixels', 16), ('frontend_generation', 0)]:
            var(self.lib, name, value)

    def state(self):
        return (C.string_at(self.cache, 40*512), C.string_at(self.arena, 524288),
                C.c_uint.from_address(self.used).value)

    def allocation(self):
        slots = list((C.c_ushort*512).from_address(self.slots))
        units = C.c_uint.from_address(self.units).value
        self.assertLessEqual(units, 512*4)
        self.assertEqual(sorted(set(x for x in slots if x)), list(range(4, units+1, 4)))
        self.assertEqual(C.string_at(self.records, 32), bytes(32))
        return sum(bool(x) for x in slots)

    def shape(self, raw, oracle=True, face=None):
        face = self.face if face is None else face
        result = Answer()
        self.lib.cache_test_shape(face, raw, len(raw), C.byref(result))
        pointer = result.glyphs or 0
        if pointer >= 1 << 63:
            return pointer-(1 << 64), None
        self.assertLessEqual(result.count, 16384)
        data = C.string_at(pointer, 24*result.count)
        if oracle:
            reference = C.create_string_buffer(16384*24)
            count = self.lib.font_shape(face, raw, len(raw), var(self.lib, 'frontend_font_pixels'),
                                        reference, 16384)
            self.assertEqual(count, result.count)
            self.assertEqual(data, reference.raw[:count*24])
        return result.count, data

    def test_all_buckets_collisions_and_source_byte_verification(self):
        for key in sorted(self.pairs):
            self.shape(self.pairs[key][0])
        self.assertEqual(self.allocation(), 512)
        calls = var(self.lib, 'cache_test_calls')
        for key in sorted(self.pairs):
            self.shape(self.pairs[key][0])
        self.assertEqual(var(self.lib, 'cache_test_calls'), calls)
        for key in sorted(self.pairs):
            self.shape(self.pairs[key][1])
            self.assertEqual(self.allocation(), 512)
        calls = var(self.lib, 'cache_test_calls')
        for key in sorted(self.pairs):
            self.shape(self.pairs[key][1])
        self.assertEqual(var(self.lib, 'cache_test_calls'), calls)
        # A forged equal full hash still cannot accept different source bytes.
        left, right = self.pairs[17]
        self.assertEqual(len(left), len(right))
        self.shape(left)
        units = C.c_ushort.from_address(self.slots+17*2).value
        C.c_uint64.from_address(self.records+units*8+8).value = self.lib.cache_test_hash(right, len(right))
        calls = var(self.lib, 'cache_test_calls')
        self.shape(right)
        self.assertEqual(var(self.lib, 'cache_test_calls'), calls+1)

    def test_full_length_and_count_key_dimensions(self):
        for length in (0, 1, 255, 256, 4095, 4096, 16383, 16384):
            raw = b'A'*length
            expected = self.shape(raw)
            calls = var(self.lib, 'cache_test_calls')
            self.assertEqual(self.shape(raw), expected)
            # Preserve the existing empty-text REPE behavior as well.
            self.assertEqual(var(self.lib, 'cache_test_calls'), calls+int(length == 0))
            self.allocation()
        before = self.state()
        self.assertEqual(self.shape(b'A'*16385), (-7, None))
        self.assertEqual(self.state(), before)
        raw = 'office ffi e\u0301 العربية क्षेत्र'.encode()
        self.shape(raw)
        for name, value in [('frontend_generation', 1), ('frontend_font_pixels', 17)]:
            calls = var(self.lib, 'cache_test_calls')
            var(self.lib, name, value)
            self.shape(raw)
            self.assertEqual(var(self.lib, 'cache_test_calls'), calls+1)
        face = self.lib.font_open(str(self.path).encode(), 0)
        self.assertGreater(face, 0)
        self.addCleanup(self.lib.font_close, face)
        self.assertNotEqual(face, self.face)
        calls = var(self.lib, 'cache_test_calls')
        self.shape(raw, face=face)
        self.assertEqual(var(self.lib, 'cache_test_calls'), calls+1)

    def test_arena_reset_reallocates_after_full_map(self):
        for key in sorted(self.pairs):
            self.shape(self.pairs[key][0])
        self.assertEqual(self.allocation(), 512)
        for raw in (b'X'*16384, b'Y'*16384):
            self.shape(raw)
            self.assertEqual(self.allocation(), 1)
            self.assertEqual(C.c_uint.from_address(self.used).value, 409600)
            calls = var(self.lib, 'cache_test_calls')
            self.shape(raw)
            self.assertEqual(var(self.lib, 'cache_test_calls'), calls)

    def test_failed_empty_collision_and_full_arena_preserve_owned_state(self):
        left, collision = self.pairs[17]
        self.shape(left)
        for bad in (collision, self.pairs[18][0], b'Q'*16384):
            before = self.state()
            var(self.lib, 'cache_test_fail', 1)
            self.assertEqual(self.shape(bad, False), (-28, None))
            self.assertEqual(self.state(), before)
            var(self.lib, 'cache_test_fail', 0)
            calls = var(self.lib, 'cache_test_calls')
            self.shape(left)
            self.assertEqual(var(self.lib, 'cache_test_calls'), calls)
            self.allocation()
        self.shape(b'X'*16384)
        before = self.state()
        var(self.lib, 'cache_test_fail', 1)
        self.assertEqual(self.shape(b'Y'*16384, False), (-28, None))
        self.assertEqual(self.state(), before)
        self.allocation()

    def test_live_shapes_survive_existing_idle_scratch_trim(self):
        self.lib.frontend_ui_shutdown()
        self.lib.frontend_scene_invalidate()
        self.assertEqual(self.lib.frontend_font_config(f'{self.path}:pixelsize=16'.encode()), 0)
        if C.c_void_p.in_dll(self.lib, 'frontend_font_face').value:
            self.assertEqual(self.lib.frontend_font_reload(), 0)
        else:
            self.assertEqual(self.lib.frontend_init(), 0)
        self.assertEqual(self.lib.term_init(80, 24), 0)
        raw = b'\x1b[?25loffice ffi\r\nThe quick brown fox\r\n0123456789'
        self.lib.term_feed(raw, len(raw))
        var(self.lib, 'frontend_selection_valid', 0)
        width, height, stride = 824, 600, 824*4
        pixels = (C.c_ubyte*(stride*height))()
        surface = Surface(C.addressof(pixels), width, height, stride,
                          var(self.lib, 'frontend_cell_width'), var(self.lib, 'frontend_cell_height'),
                          12, 12, 0)
        def paint():
            self.assertEqual(self.lib.frontend_damage_begin(C.byref(surface)), 0)
            self.assertEqual(self.lib.frontend_paint_model(C.byref(surface)), 0)
            self.assertEqual(self.lib.frontend_damage_end(), 0)
            return hashlib.sha256(pixels).hexdigest()
        expected = paint()
        calls, before = var(self.lib, 'cache_test_calls'), self.state()
        self.assertEqual(self.lib.cache_test_trim(), 0)
        self.assertEqual(self.state(), before)
        self.assertEqual(paint(), expected)
        self.assertEqual(var(self.lib, 'cache_test_calls'), calls)

if __name__ == '__main__':
    unittest.main()
