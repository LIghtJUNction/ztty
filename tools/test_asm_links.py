#!/usr/bin/env python3
"""Visible HTTP(S) links: shared hit ranges, actual pixels, and safe argv dispatch."""
import ctypes as C
import os
from pathlib import Path
import tempfile
import time
import unittest

from asm_frontend_test_support import ROOT, build, var
from test_asm_native_ui import Surface


class Links(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary = tempfile.TemporaryDirectory(prefix="ztty-links-")
        cls.addClassCleanup(temporary.cleanup)
        bridge = Path(temporary.name) / "raster-links.s"
        bridge.write_text('.include "' + str(ROOT / 'src/raster.s') + '"\n' + r'''
.globl test_link_scan,test_link_owner_rows,test_link_uri
.set test_link_scan,.Lrl_scan
.set test_link_owner_rows,.Lrl_rows
.set test_link_uri,.Lrl_uri
.section .text
.globl test_link_overlay,test_link_paint_rows
test_link_overlay:
    push %rbx
    mov %rdi,.Lr_surface(%rip)
    mov %rsi,.Lrows_scratch(%rip)
    movl $FR_PAINT,.Lrows_flags(%rip)
    movl $-1,.Lrows_current(%rip)
    movl $120,.Lrd_scale(%rip)
    call .Lrl_paint
    movl $0,.Lrows_flags(%rip)
    pop %rbx
    ret
test_link_paint_rows:
    push %rbx
    mov %rsi,.Lrows_scratch(%rip)
    movl $FR_PAINT,.Lrows_flags(%rip)
    movl $-1,.Lrows_current(%rip)
    call frontend_paint_model
    movl $0,.Lrows_flags(%rip)
    pop %rbx
    ret
''')
        cls.lib = build(overrides={"raster": bridge})
        lib = cls.lib
        lib.frontend_link_at.argtypes = [C.c_uint, C.c_uint]
        lib.frontend_link_at.restype = C.c_char_p
        lib.test_link_scan.argtypes = [C.c_void_p, C.c_void_p]
        lib.test_link_scan.restype = C.c_void_p
        lib.term_set_row_wrap.argtypes = [C.c_uint, C.c_uint]
        lib.term_view_row.argtypes = [C.c_uint]
        lib.term_view_row.restype = C.c_void_p
        lib.test_link_overlay.argtypes = [C.c_void_p, C.c_void_p]
        lib.test_link_paint_rows.argtypes = [C.c_void_p, C.c_void_p]
        lib.frontend_pointer.argtypes = [C.c_uint, C.c_int, C.c_int, C.c_int, C.c_uint]
        lib.frontend_pointer.restype = C.c_long
        lib.frontend_font_config(b"monospace:pixelsize=15")
        assert lib.frontend_init() == 0

    def setUp(self):
        self.lib.frontend_ui_shutdown()
        self.lib.frontend_input_reset()
        for name in ("frontend_ui_mode", "frontend_selection_valid", "frontend_read_only",
                     "frontend_workspace"):
            var(self.lib, name, 0)
        for name in ("frontend_pointer_hook", "frontend_paint_hook"):
            C.c_void_p.in_dll(self.lib, name).value = None
        var(self.lib, "frontend_paint_active", 1)
        var(self.lib, "frontend_opacity", 255)
        var(self.lib, "frontend_blink_visible", 1)
        self.init(80, 5)
        C.memset(C.addressof((C.c_uint64 * 4).in_dll(self.lib, "test_link_owner_rows")), 0, 32)

    def init(self, cols, rows):
        self.assertEqual(self.lib.term_init(cols, rows), 0)
        var(self.lib, "term_cursor_visible", 0)
        self.cols, self.rows = cols, rows

    def feed(self, value):
        data = value.encode() if isinstance(value, str) else value
        self.lib.term_feed(data, len(data))

    def ranges(self):
        result = []
        callback_type = C.CFUNCTYPE(C.c_void_p, C.c_uint, C.c_uint, C.c_char_p, C.c_void_p)
        @callback_type
        def collect(first, last, uri, _):
            result.append((first, last, bytes(uri)))
            return None
        self.assertIsNone(self.lib.test_link_scan(collect, None))
        return result

    def hit(self, index):
        return self.lib.frontend_link_at(index % self.cols, index // self.cols)

    def surface(self):
        cw, ch = (var(self.lib, "frontend_cell_" + name) for name in ("width", "height"))
        pad = var(self.lib, "frontend_padding")
        width, height = self.cols * cw + pad * 2, self.rows * ch + pad * 2
        pixels = (C.c_uint32 * (width * height))()
        surface = Surface(C.addressof(pixels), width, height, width * 4, cw, ch, pad, pad, 0)
        return pixels, surface

    def paint(self, pixels, surface, rows=None):
        if rows is None:
            self.assertEqual(self.lib.frontend_paint(C.byref(surface)), 0)
        else:
            self.assertEqual(self.lib.test_link_paint_rows(C.byref(surface), rows), 0)

    def underline_pixels(self, pixels, surface, row, first, last):
        y = surface.pad_y + row * surface.cell_h + var(self.lib, "frontend_ascent") + 1
        x0 = surface.pad_x + first * surface.cell_w
        x1 = surface.pad_x + last * surface.cell_w
        return list(pixels[y * surface.width + x0:y * surface.width + x1])

    def test_literal_screenshot_urls_and_query(self):
        uris = [b"https://github.com/LIghtJUNction/devrel",
                b"https://lightjunction.github.io/devrel/manifest.json",
                b"https://api.lmm.best/api/devrel/search?login=LIghtJUNction"]
        for uri in uris:
            with self.subTest(uri=uri):
                self.init(80, 5)
                self.feed(b"AA " + uri + b". AA")
                self.assertEqual(self.ranges(), [(3, 3 + len(uri), uri)])
                for index in (3, 3 + len(uri) - 1):
                    self.assertEqual(self.hit(index), uri)
                for index in (0, 2, 3 + len(uri), 4 + len(uri)):
                    self.assertIsNone(self.hit(index))

    def test_query_and_fragment_values_keep_delimiters(self):
        for uri in (b"https://x/p?q=a&x=1#part", b"https://x/?q=hello!",
                    b"https://x/?q=?", b"https://x/?q=a;", b"https://x/#a:"):
            with self.subTest(uri=uri):
                self.init(80, 5)
                self.feed(uri + b" ")
                self.assertEqual(self.ranges(), [(0, len(uri), uri)])
        self.init(80, 5)
        self.feed(b"https://x/?q=a., ")
        self.assertEqual(self.ranges(), [(0, len(b"https://x/?q=a"), b"https://x/?q=a")])

    def test_balanced_brackets_and_trailing_prose(self):
        self.feed(b'(https://x/a(b)), <http://[::1]/a> "https://x/z!"')
        self.assertEqual(self.ranges(), [(1, 15, b"https://x/a(b)"),
                                        (19, 33, b"http://[::1]/a"),
                                        (36, 47, b"https://x/z")])

    def test_plain_words_other_schemes_and_missing_authority_are_not_links(self):
        self.feed(b"ordinary words xxhttps://x ftp://x file://x HTTP://x http:// http:///x")
        self.assertEqual(self.ranges(), [])
        self.assertIsNone(self.hit(1))

    def test_prefix_and_body_cross_soft_wraps_but_not_hard_newlines(self):
        self.init(5, 12)
        uri = b"https://example.test/a?x=1&y=2"
        self.feed(b"  " + uri + b" ")  # first line ends in htt
        self.assertEqual(self.ranges(), [(2, 2 + len(uri), uri)])
        for index in (2, 4, 5, 15, 2 + len(uri) - 1):
            self.assertEqual(self.hit(index), uri)
        self.init(40, 5)
        self.feed(b"htt\r\nps://example.test/a ")
        self.assertEqual(self.ranges(), [])

    def test_short_soft_wrap_excludes_padding_from_hit_and_pixels(self):
        self.init(8, 5)
        self.feed(b"https:\r\n//x/a")
        self.lib.term_set_row_wrap(0, 6)
        uri = b"https://x/a"
        self.assertEqual(self.ranges(), [(0, 13, uri)])
        for index in (0, 5, 8, 12):
            self.assertEqual(self.hit(index), uri)
        for index in (6, 7, 13):
            self.assertIsNone(self.hit(index))
        pixels, surface = self.surface()
        scratch = C.create_string_buffer(2048)
        self.lib.test_link_overlay(C.byref(surface), scratch)
        fg = var(self.lib, "frontend_foreground") | 0xff000000
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 0, 6), [fg] * (6 * surface.cell_w))
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 6, 8), [0] * (2 * surface.cell_w))
        self.assertEqual(self.underline_pixels(pixels, surface, 1, 0, 5), [fg] * (5 * surface.cell_w))

    def test_non_ascii_and_combining_candidates_are_not_silently_truncated(self):
        for text in ("https://x/café", "https://x/e\u0301", "https://x/a\\b"):
            with self.subTest(text=text):
                self.init(80, 5)
                self.feed(text + " ")
                self.assertEqual(self.ranges(), [])
                self.assertIsNone(self.hit(0))

    def test_8192_bound_accepts_exact_limit_and_rejects_whole_overflow(self):
        self.init(128, 80)
        uri = b"https://x/" + b"a" * (8192 - len(b"https://x/"))
        self.feed(uri + b" ")
        self.assertEqual(self.ranges(), [(0, 8192, uri)])
        self.assertEqual(self.hit(4096), uri)
        self.init(128, 80)
        self.feed(uri + b"a ")
        self.assertEqual(self.ranges(), [])
        self.assertIsNone(self.hit(4096))

    def test_osc8_target_precedes_visible_url_and_supports_unicode(self):
        target = "https://target.test/café".encode()
        visible = b"https://visible.test/a"
        self.feed(b"\x1b]8;;" + target + b"\x1b\\" + visible + b"\x1b]8;;\x1b\\")
        self.assertEqual(self.hit(4), target)
        self.assertEqual(self.hit(len(visible) - 1), target)

    def test_plain_url_has_actual_underline_pixels_only_in_accepted_cells(self):
        uri = b"https://example.test/a?x=1&y=2#part"
        self.feed(b"AA " + uri + b". AA")
        pixels, surface = self.surface()
        self.paint(pixels, surface)
        fg = var(self.lib, "frontend_foreground") | 0xff000000
        bg = var(self.lib, "frontend_background") | 0xff000000
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 3, 3 + len(uri)),
                         [fg] * (len(uri) * surface.cell_w))
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 0, 3), [bg] * (3 * surface.cell_w))
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 3 + len(uri), 5 + len(uri)),
                         [bg] * (2 * surface.cell_w))

    def test_explicit_sgr_and_osc8_decorations_are_not_overpainted(self):
        uri = b"https://x/a"
        for sequence in (b"\x1b[4;58;2;255;0;0m" + uri + b"\x1b[0m",
                         b"\x1b]8;;https://target.test\x1b\\" + uri + b"\x1b]8;;\x1b\\"):
            with self.subTest(sequence=sequence):
                self.init(80, 5)
                self.feed(sequence)
                pixels, surface = self.surface()
                scratch = C.create_string_buffer(2048)
                self.lib.test_link_overlay(C.byref(surface), scratch)
                self.assertFalse(any(pixels), "automatic overlay must leave explicit decoration ownership intact")
                self.paint(pixels, surface)
                fg = var(self.lib, "frontend_foreground") | 0xff000000
                self.assertEqual(self.underline_pixels(pixels, surface, 0, 0, len(uri)),
                                 [fg] * (len(uri) * surface.cell_w))

    def test_final_cell_colors_and_conceal_are_used(self):
        self.feed(b"\x1b[38;2;18;52;86mhttps://\x1b[2mx/a\x1b[0m")
        pixels, surface = self.surface()
        scratch = C.create_string_buffer(2048)
        self.lib.test_link_overlay(C.byref(surface), scratch)
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 0, 8), [0xff123456] * (8 * surface.cell_w))
        self.assertEqual(self.underline_pixels(pixels, surface, 0, 8, 11), [0xff091a2b] * (3 * surface.cell_w))
        self.init(80, 5)
        self.feed(b"\x1b[8mhttps://x/a\x1b[0m")
        pixels, surface = self.surface()
        self.lib.test_link_overlay(C.byref(surface), scratch)
        self.assertFalse(any(pixels))

    def test_selection_foreground_overrides_inverted_link_cells(self):
        self.feed(b"\x1b[38;2;17;34;51;48;2;68;85;102;7mhttps://x/a\x1b[0m")
        previous = var(self.lib, "frontend_selection_fg")
        try:
            var(self.lib, "frontend_selection_fg", 0xabcdef)
            var(self.lib, "frontend_selection_lo", 4)
            var(self.lib, "frontend_selection_hi", 8)
            var(self.lib, "frontend_selection_valid", 1)
            pixels, surface = self.surface()
            scratch = C.create_string_buffer(2048)
            self.lib.test_link_overlay(C.byref(surface), scratch)
            self.assertEqual(self.underline_pixels(pixels, surface, 0, 0, 4),
                             [0xff445566] * (4 * surface.cell_w))
            self.assertEqual(self.underline_pixels(pixels, surface, 0, 4, 9),
                             [0xffabcdef] * (5 * surface.cell_w))
            self.assertEqual(self.underline_pixels(pixels, surface, 0, 9, 11),
                             [0xff445566] * (2 * surface.cell_w))
        finally:
            var(self.lib, "frontend_selection_fg", previous)
            var(self.lib, "frontend_selection_valid", 0)

    def test_prefix_removal_erases_unchanged_continuation_pixels_and_uploads_rows(self):
        self.init(12, 5)
        uri = b"https://example.test/aaaaaaaa"
        self.feed(uri + b" ")
        pixels, surface = self.surface()
        scratch = C.create_string_buffer(2048)
        self.paint(pixels, surface, scratch)
        fg = var(self.lib, "frontend_foreground") | 0xff000000
        self.assertEqual(self.underline_pixels(pixels, surface, 1, 0, 12), [fg] * (12 * surface.cell_w))
        continuation = C.string_at(self.lib.term_view_row(1), self.cols * 24)
        self.feed(b"\x1b[1;1HX")
        self.assertEqual(C.string_at(self.lib.term_view_row(1), self.cols * 24), continuation)
        C.memset(scratch, 0, len(scratch))
        self.paint(pixels, surface, scratch)
        bg = var(self.lib, "frontend_background") | 0xff000000
        self.assertEqual(self.underline_pixels(pixels, surface, 2, 0, len(uri) - 24),
                         [bg] * ((len(uri) - 24) * surface.cell_w))
        mask = int.from_bytes(scratch.raw[1024:1056], "little")
        self.assertEqual(mask & 7, 7, "old link rows must be uploaded even when their cells did not change")
        self.assertEqual(self.ranges(), [])

    def test_no_url_does_not_write_the_large_candidate_buffer(self):
        buffer = (C.c_ubyte * 8193).in_dll(self.lib, "test_link_uri")
        C.memset(C.addressof(buffer), 0x5a, len(buffer))
        self.feed(b"ordinary text has html helpers and http-like words, but no URL")
        self.assertEqual(self.ranges(), [])
        pixels, surface = self.surface()
        self.paint(pixels, surface)
        self.assertEqual(bytes(buffer), b"Z" * 8193)

    def test_scroll_and_model_replacement_do_not_reuse_old_links(self):
        self.init(40, 3)
        self.feed(b"https://x/a\r\nAAA\r\nBBB\r\nCCC")
        self.assertIsNone(self.hit(0))
        var(self.lib, "term_view_offset", 1)
        self.assertEqual(self.hit(0), b"https://x/a")
        var(self.lib, "term_view_offset", 0)
        self.assertIsNone(self.hit(0))
        self.init(40, 3)
        self.feed(b"ordinary words")
        self.assertIsNone(self.hit(0))

    def test_ctrl_click_dispatches_one_exact_argument_without_opening_a_browser(self):
        with tempfile.TemporaryDirectory(prefix="ztty-link-opener-") as temporary:
            directory = Path(temporary)
            record = directory / "argv.txt"
            opener = directory / "xdg-open"
            opener.write_text('#!/bin/sh\nprintf "%s\\n" "$#" "$1" > "$ZTTY_LINK_TEST_LOG"\n')
            opener.chmod(0o755)
            environment = dict(os.environ, PATH=str(directory), ZTTY_LINK_TEST_LOG=str(record))
            entries = [f"{k}={v}".encode() for k, v in environment.items()]
            envp = (C.c_char_p * (len(entries) + 1))(*entries, None)
            pointer = C.c_void_p.in_dll(self.lib, "process_env")
            previous = pointer.value
            pointer.value = C.addressof(envp)
            try:
                uri = b"https://api.lmm.best/api/devrel/search?login=LIghtJUNction"
                self.feed(uri + b". ")
                pad = var(self.lib, "frontend_padding")
                x = pad + 2 * var(self.lib, "frontend_cell_width") + 1
                y = pad + 1
                self.assertEqual(self.lib.frontend_pointer(1, x, y, 1, 4), 1)
                self.assertEqual(self.lib.frontend_pointer(2, x, y, 1, 4), 1)
                expected = b"1\n" + uri + b"\n"
                deadline = time.monotonic() + 3
                while time.monotonic() < deadline:
                    if record.exists() and record.read_bytes() == expected:
                        break
                    time.sleep(0.01)
                self.assertEqual(record.read_bytes(), expected)
            finally:
                pointer.value = previous
                self.lib.frontend_ui_shutdown()


if __name__ == "__main__":
    unittest.main()
