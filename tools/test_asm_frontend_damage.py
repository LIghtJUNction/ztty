#!/usr/bin/env python3
"""Exercise the production damage recorder through its assembly ABI."""
from __future__ import annotations

import ctypes as C
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Surface(C.Structure):
    _fields_ = [("pixels", C.c_void_p), ("width", C.c_uint32),
                ("height", C.c_uint32), ("stride", C.c_uint32),
                ("cell_width", C.c_uint32), ("cell_height", C.c_uint32),
                ("pad_x", C.c_uint32), ("pad_y", C.c_uint32)]


class Damage(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-damage-")
        directory = Path(cls.temp.name)
        bridge = directory / "damage.s"
        bridge.write_text('.include "raster.inc"\n.include "frontend_damage.inc"\n'
                          '.section .note.GNU-stack,"",@progbits\n')
        library = directory / "damage.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic",
                        "-Wa,-I" + str(ROOT / "include"), str(bridge),
                        "-o", str(library)], check=True)
        cls.lib = C.CDLL(str(library))
        for name in ("frontend_damage_begin", "frontend_damage_surface"):
            function = getattr(cls.lib, name)
            function.argtypes = [C.c_void_p]
            function.restype = C.c_int
        for name in ("frontend_damage_reset", "frontend_damage_end"):
            function = getattr(cls.lib, name)
            function.argtypes = []
            function.restype = C.c_int
        cls.count = C.c_uint.in_dll(cls.lib, "frontend_damage_count")
        cls.error = C.c_int.in_dll(cls.lib, "frontend_damage_error")
        cls.prepare_hook = C.c_void_p.in_dll(cls.lib, "frontend_damage_prepare_hook")
        cls.rectangles = ((C.c_uint32 * 4) * 64).in_dll(cls.lib, "frontend_damage_rects")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.storage = C.create_string_buffer(336 * 60)
        self.base = C.addressof(self.storage)
        self.root = Surface(self.base, 80, 60, 336, 8, 16, 4, 4)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)

    def pane(self, x, y, width, height, *, stride=None):
        return Surface(self.base + y * self.root.stride + x * 4,
                       width, height, self.root.stride if stride is None else stride,
                       8, 16, 4, 4)

    def add(self, surface):
        return self.lib.frontend_damage_surface(C.byref(surface))

    def regions(self):
        return [tuple(self.rectangles[index]) for index in range(self.count.value)]


    def install_prepare(self, seen):
        callback = C.CFUNCTYPE(C.c_int, C.POINTER(C.c_uint32))(
            lambda rectangle: seen.append(tuple(rectangle[i] for i in range(4))) or 0)
        self.addCleanup(lambda: setattr(self.prepare_hook, "value", None))
        self.prepare_hook.value = C.cast(callback, C.c_void_p).value
        return callback  # Keep the function alive while native code uses it.

    def test_prepare_receives_only_validated_new_regions(self):
        self.lib.frontend_damage_reset()
        seen = []
        callback = self.install_prepare(seen)
        self.assertEqual(self.add(self.pane(70, 55, 40, 40)), 0)
        self.assertEqual(seen, [(70, 55, 10, 5)])
        self.assertEqual(self.add(self.pane(0, 0, 0, 1)), 0)
        self.assertEqual(len(seen), 1)
        self.assertEqual(self.add(self.root), 0)
        self.assertEqual(seen[-1], (0, 0, 80, 60))
        self.assertEqual(self.add(self.pane(5, 7, 15, 12)), 0)
        self.assertEqual(len(seen), 2)
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertFalse(self.prepare_hook.value)
        self.assertIsNotNone(callback)

    def test_prepare_is_cleared_by_error_end_and_new_begin(self):
        self.lib.frontend_damage_reset()
        seen = []
        callback = self.install_prepare(seen)
        self.assertEqual(self.add(self.pane(-1, 0, 1, 1)), -22)
        self.assertFalse(self.prepare_hook.value)
        self.assertEqual(seen, [])
        self.prepare_hook.value = C.cast(callback, C.c_void_p).value
        self.assertEqual(self.lib.frontend_damage_begin(None), -22)
        self.assertFalse(self.prepare_hook.value)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)
        self.prepare_hook.value = C.cast(callback, C.c_void_p).value
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertFalse(self.prepare_hook.value)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)
        self.prepare_hook.value = C.cast(callback, C.c_void_p).value
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)
        self.assertFalse(self.prepare_hook.value)

    def test_default_full_frame_and_disabled_recorder(self):
        self.assertEqual(self.regions(), [(0, 0, 80, 60)])
        self.assertEqual(self.add(self.pane(3, 4, 8, 9)), 0)
        self.assertEqual(self.regions(), [(0, 0, 80, 60)])
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertEqual(self.lib.frontend_damage_surface(None), 0)
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        self.assertEqual(self.regions(), [(0, 0, 80, 60)])

    def test_only_repainted_panes_are_reported_and_clipped(self):
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        self.assertEqual(self.add(self.pane(5, 7, 15, 12)), 0)
        self.assertEqual(self.add(self.pane(70, 55, 40, 40)), 0)
        self.assertEqual(self.regions(), [(5, 7, 15, 12), (70, 55, 10, 5)])
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertEqual(self.error.value, 0)

    def test_empty_paint_keeps_an_empty_damage_list(self):
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        self.assertEqual(self.add(self.pane(5, 7, 0, 12)), 0)
        self.assertEqual(self.add(self.pane(5, 7, 15, 0)), 0)
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertEqual(self.regions(), [])

    def test_repainted_root_covers_all_pane_reports(self):
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        for index in range(64):
            self.assertEqual(self.add(self.pane(index % 8 * 9, index // 8 * 7, 7, 5)), 0)
        self.assertEqual(self.count.value, 64)
        self.assertEqual(self.add(self.root), 0)
        self.assertEqual(self.add(self.pane(4, 8, 9, 12)), 0)
        self.assertEqual(self.regions(), [(0, 0, 80, 60)])

    def test_capacity_error_never_falls_back_to_unpainted_full_frame(self):
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        for index in range(64):
            self.assertEqual(self.add(self.pane(index % 8 * 9, index // 8 * 7, 7, 5)), 0)
        before = self.regions()
        self.assertEqual(self.add(self.pane(0, 0, 1, 1)), -28)
        self.assertEqual(self.regions(), before)
        self.assertEqual(self.add(self.root), -28)
        self.assertEqual(self.lib.frontend_damage_end(), -28)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)
        self.assertEqual(self.regions(), [(0, 0, 80, 60)])
        self.assertEqual(self.error.value, 0)

    def test_invalid_subsurfaces_fail_without_expanding_damage(self):
        invalid = [self.pane(-1, 0, 1, 1), self.pane(80, 0, 1, 1),
                   self.pane(0, 60, 1, 1), self.pane(1, 1, 3, 4, stride=320),
                   self.pane(1, 1, 0x80000000, 4)]
        unaligned = self.pane(1, 1, 3, 4)
        unaligned.pixels += 1
        invalid.append(unaligned)
        for index, surface in enumerate(invalid):
            with self.subTest(index=index):
                self.assertEqual(self.lib.frontend_damage_begin(C.byref(self.root)), 0)
                self.assertEqual(self.lib.frontend_damage_reset(), 0)
                self.assertEqual(self.add(self.pane(2, 3, 4, 5)), 0)
                self.assertEqual(self.add(surface), -22)
                self.assertEqual(self.regions(), [(2, 3, 4, 5)])
                self.assertEqual(self.lib.frontend_damage_end(), -22)

    def test_invalid_root_does_not_enable_recording(self):
        for field, value in (("pixels", 0), ("pixels", self.base + 1),
                             ("pixels", (1 << 64) - 4), ("width", 0),
                             ("width", 0x80000000), ("height", 0),
                             ("stride", 316), ("stride", 337)):
            with self.subTest(field=field, value=value):
                surface = Surface.from_buffer_copy(self.root)
                setattr(surface, field, value)
                self.assertEqual(self.lib.frontend_damage_begin(C.byref(surface)), -22)
                self.assertEqual(self.count.value, 0)
                self.assertEqual(self.lib.frontend_damage_surface(None), 0)
                self.assertEqual(self.lib.frontend_damage_end(), -22)

    def test_recorder_never_changes_pixel_storage(self):
        C.memset(self.base, 0xA5, len(self.storage))
        before = bytes(self.storage)
        self.assertEqual(self.lib.frontend_damage_reset(), 0)
        self.assertEqual(self.add(self.pane(3, 8, 17, 19)), 0)
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertEqual(bytes(self.storage), before)


if __name__ == "__main__":
    unittest.main()
