#!/usr/bin/env python3
"""Model ABI regression tests; the temporary C adapter is test-only.

The shipped terminal remains pure assembly. This adapter exposes its callbacks
and memory to Python so chunking, metadata, pool bounds and resize invariants can
be checked without a display server or a shell influencing the input stream.
"""

import ctypes as C
import os
import pathlib
import random
import struct
import sys
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADAPTER = r"""
#include <stddef.h>
#include <stdint.h>
#include <unistd.h>
// A 64-bit test-only entry preserves upper argument bits before calling the
// public 32-bit scalar ABI, whose upper register bits are unspecified.
__asm__(".text\n"
        ".globl test_unicode_properties_upper\n"
        "test_unicode_properties_upper:\n"
        "jmp term_unicode_properties\n");
unsigned char replies[65536], graphics_bytes[65536];
size_t reply_len, graphics_len;
unsigned present_count, graphics_kind, graphics_commits, graphics_cancels;
void term_reply(const unsigned char *p,size_t n) {
    while(n-- && reply_len<sizeof replies) replies[reply_len++]=*p++;
}
void term_present(void) { present_count++; }
void term_graphics_begin(unsigned kind) { graphics_kind=kind; graphics_len=0; }
void term_graphics_data(const unsigned char *p,size_t n) {
    while(n-- && graphics_len<sizeof graphics_bytes) graphics_bytes[graphics_len++]=*p++;
}
void term_graphics_end(unsigned cancelled) {
    if(cancelled)graphics_cancels++; else graphics_commits++;
}
void term_graphics_event(unsigned kind,unsigned a,unsigned b,int c) { (void)kind; }
int32_t anchor_values[8][4], anchor_result[8][2];
unsigned anchor_active[8], anchor_calls;
unsigned graphics_reflow_count(void) { return 8; }
int graphics_reflow_get(unsigned i,int32_t out[6]) {
    if(i>=8 || !anchor_active[i])return -1;
    for(unsigned j=0;j<4;j++)out[j]=anchor_values[i][j];
    out[3]=i;out[4]=out[5]=0;return 0;
}
void graphics_reflow_apply(unsigned token,int32_t x,int32_t y) {
    if(token<8) {anchor_result[token][0]=x;anchor_result[token][1]=y;anchor_calls++;}
}
unsigned checkpoint_import_fail, checkpoint_reads, checkpoint_writes;
unsigned char clipboard_bytes[65536];
size_t clipboard_len;
unsigned clipboard_commits,clipboard_cancels,clipboard_bel,clipboard_chunks;
void clipboard_osc_begin(void) {clipboard_len=0;clipboard_chunks=0;}
void clipboard_osc_data(const unsigned char *p,size_t n) {
    clipboard_chunks++;
    while(n-- && clipboard_len<sizeof clipboard_bytes)clipboard_bytes[clipboard_len++]=*p++;
}
void clipboard_osc_end(unsigned cancelled,unsigned bel) {
    if(cancelled)clipboard_cancels++;else clipboard_commits++;
    clipboard_bel=bel;
}
long graphics_checkpoint_write(int fd) {
    uint64_t marker=0x5343494850415247ULL;
    checkpoint_writes++;
    return write(fd,&marker,8)==8 ? 0:-5;
}
long graphics_checkpoint_read(int fd) {
    uint64_t marker=0;
    if(checkpoint_import_fail)return -5;
    if(read(fd,&marker,8)!=8 || marker!=0x5343494850415247ULL)return -5;
    checkpoint_reads++;
    return 0;
}
"""


class Model(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-model-")
        path = pathlib.Path(cls.temp.name)
        (path / "adapter.c").write_text(ADAPTER)
        sources = [ROOT/"src" / (name + ".s") for name in
                   ("terminal", "text_protocol", "grapheme", "reflow", "checkpoint", "theme")]
        sources = [str(source) for source in sources if source.exists()]
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic", "-Wa,-I" + str(ROOT / "include"),
                        *sources, str(path / "adapter.c"), "-o", str(path / "model.so")], check=True)
        cls.lib = C.CDLL(str(path / "model.so"))
        cls.lib.term_row.argtypes = [C.c_int]
        cls.lib.term_row.restype = C.c_void_p
        cls.lib.term_view_row.argtypes = [C.c_int]
        cls.lib.term_view_row.restype = C.c_void_p
        cls.lib.term_retained_row.argtypes = [C.c_ulonglong]
        cls.lib.term_retained_row.restype = C.c_void_p
        cls.lib.term_apply_theme.argtypes = [C.c_uint, C.c_uint, C.c_void_p]
        cls.lib.term_link_uri.argtypes = [C.c_int]
        cls.lib.term_link_uri.restype = C.c_char_p
        cls.lib.term_cell_utf8.argtypes = [C.c_void_p, C.c_void_p, C.c_size_t]
        cls.lib.term_cell_utf8.restype = C.c_long
        cls.lib.term_grapheme_boundary.argtypes = [C.c_char_p, C.c_size_t, C.c_uint]
        for name in ("term_checkpoint_export", "term_checkpoint_import", "term_frame_export", "term_frame_import"):
            function = getattr(cls.lib, name)
            function.argtypes = [C.c_int]
            function.restype = C.c_long

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        for i in range(8):
            (C.c_uint * 8).in_dll(self.lib, "anchor_active")[i] = 0
        self.assertEqual(self.lib.term_init(20, 4), 0)
        self.assertEqual(self.lib.term_history_rows(100000), 0)
        self.setval("reply_len", 0, C.c_size_t)
        for name in ("graphics_commits", "graphics_cancels"):
            self.setval(name, 0)
        self.setval("checkpoint_import_fail", 0)

    def val(self, name, typ=C.c_uint):
        return typ.in_dll(self.lib, name).value

    def setval(self, name, value, typ=C.c_uint):
        typ.in_dll(self.lib, name).value = value

    def feed(self, data, chunk=None):
        if isinstance(data, str):
            data = data.encode()
        for i in range(0, len(data), chunk or max(1, len(data))):
            part = data[i:i + (chunk or len(data))]
            self.lib.term_feed(part, len(part))

    def replies(self):
        return bytes((C.c_ubyte * 65536).in_dll(self.lib, "replies"))[:self.val("reply_len", C.c_size_t)]

    def cell(self, x, y=0):
        return struct.unpack("<5IHBB", C.string_at(self.lib.term_row(y) + x * 24, 24))

    def text(self, y=0):
        return "".join(self.cluster(x, y) for x in range(self.val("term_cols")))

    def cluster(self, x, y=0):
        out = C.create_string_buffer(256)
        count = self.lib.term_cell_utf8(self.lib.term_row(y) + x * 24, out, 256)
        self.assertGreaterEqual(count, 0)
        return out.raw[:count].decode()

    def retained(self):
        history, rows, columns = (self.val(name) for name in ("term_hist_count", "term_rows", "term_cols"))
        original = self.val("term_view_offset")
        text = ""
        try:
            for index in range(history + rows):
                self.setval("term_view_offset", history - index if index < history else 0)
                y = 0 if index < history else index - history
                ptr = self.lib.term_view_row(y)
                used = self.lib.term_view_wrap_columns(y)
                line = ""
                for x in range(used or columns):
                    out = C.create_string_buffer(256)
                    count = self.lib.term_cell_utf8(ptr + 24 * x, out, 256)
                    self.assertGreaterEqual(count, 0)
                    line += out.raw[:count].decode()
                text += line if used else line.rstrip(" ") + "\n"
        finally:
            self.setval("term_view_offset", original)
        return text.rstrip("\n")

    def assert_complete_cells(self):
        columns, rows = self.val("term_cols"), self.val("term_rows")
        for y in range(rows):
            for x in range(columns):
                width = self.cell(x, y)[6]
                self.assertIn(width, (0, 1, 2))
                if width == 2:
                    self.assertLess(x + 1, columns)
                    self.assertEqual(self.cell(x + 1, y)[6], 0)
                elif width == 0:
                    self.assertGreater(x, 0)
                    self.assertEqual(self.cell(x - 1, y)[6], 2)

    def test_unicode_properties_ignore_upper_argument_bits(self):
        # Isolate the old invalid-index fault so it reports as a regression,
        # rather than terminating every model test or creating a core dump.
        script = r"""
import ctypes as C, resource, sys
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
lib = C.CDLL(sys.argv[1])
lib.term_unicode_properties.argtypes = [C.c_uint32]
lib.term_unicode_properties.restype = C.c_uint32
lib.test_unicode_properties_upper.argtypes = [C.c_uint64]
lib.test_unicode_properties_upper.restype = C.c_uint32
for scalar in [*range(256), 0x300, 0x329a, 0xac00, 0x1f600, 0x10ffff, 0x110000, 0xffffffff]:
    expected = lib.term_unicode_properties(scalar)
    for upper in (1, 0x80000000, 0xffffffff):
        actual = lib.test_unicode_properties_upper(scalar | upper << 32)
        assert actual == expected, (scalar, upper, expected, actual)
"""
        result = subprocess.run([sys.executable, "-c", script, self.lib._name],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_kitty_keyboard_per_screen_stack(self):
        self.feed(b"\33[>7u\33[=8;2u\33[?u\33[?1049h\33[?u\33[>31u\33[?1049l\33[?u\33[<u\33[?u")
        self.assertEqual(self.replies(), b"\33[?15u\33[?0u\33[?15u\33[?0u")
        self.feed(b"\33[?1049h\33[?u\33[<99u\33[?u")
        self.assertTrue(self.replies().endswith(b"\33[?31u\33[?0u"))

    def test_kitty_stack_bounded(self):
        for i in range(40):
            self.feed(f"\33[>{i & 31}u")
        self.feed(b"\33[<32u\33[?u\33[<u\33[?u")
        self.assertEqual(self.replies(), b"\33[?7u\33[?0u")

    def test_decrqm_and_input_modes(self):
        self.feed(b"\33[?7;12;25;2026;999$p\33[?1002h\33[?1000h\33[?1002l\33[?1004h")
        self.assertEqual(self.replies(), b"\33[?7;1$y\33[?12;0$y\33[?25;1$y\33[?2026;2$y\33[?999;0$y")
        self.assertEqual(self.val("term_mouse_tracking"), 1000)
        self.assertEqual(self.val("term_focus_events"), 1)
        self.feed(b"\33[6 q\33[?12h")
        self.assertEqual(self.val("term_cursor_shape"), 3)
        self.assertEqual(self.val("term_cursor_blink"), 1)

    def test_size_queries(self):
        self.lib.term_set_cell_metrics(9, 18)
        self.feed(b"\33[18t\33[16t\33[14t")
        self.assertEqual(self.replies(), b"\33[8;4;20t\33[6;18;9t\33[4;72;180t")

    def test_sgr_colon_groups(self):
        self.feed(b"\33[38:2::1:2:3;48:5:196;4:0;6mX")
        c = self.cell(0)
        self.assertEqual(c[3:6], (0x010203, 0xff0000, 256))
        self.feed(b"\33[38:2:4:5:6;48;2;7;8;9;4:3;5mY")
        self.assertEqual(self.cell(1)[3:6], (0x040506, 0x070809, 24))
        self.feed(b"\33[58:2::10:11:12m\33[59;25mZ")
        self.assertEqual(self.val("term_underline_color"), 0)
        self.assertEqual(self.cell(2)[5], 8)

    def test_color_queries_match_terminator(self):
        self.feed(b"\33]4;1;?;255;?\7\33]10;?;?\33\\")
        self.assertEqual(self.replies(), b"\33]4;1;rgb:dcdc/8e8e/8484\7\33]4;255;rgb:eeee/eeee/eeee\7"
                         b"\33]10;rgb:e8e8/dede/d2d2\33\\\33]11;rgb:1616/1414/1212\33\\")

    def test_xtgettcap_bounded(self):
        self.feed(b"\33P+q544e;436F;5463;7878;zz;1\33\\", chunk=1)
        self.assertEqual(self.replies(), b"\33P1+r544e=787465726d2d323536636f6c6f72\33\\"
                         b"\33P1+r436F=323536\33\\\33P1+r5463=\33\\\33P0+r7878\33\\")
        self.setval("reply_len", 0, C.c_size_t)
        self.feed(b"\33P+q" + b"54" * 300 + b"\33\\")
        self.assertEqual(self.replies(), b"")

    def test_graphics_stream_arbitrary_chunks_and_cancel(self):
        body = b"Gf=24,s=1,v=1;" + b"YWJj" * 3000
        self.feed(b"\33_" + body + b"\33\\", chunk=7)
        self.assertEqual(self.val("graphics_commits"), 1)
        actual = bytes((C.c_ubyte * 65536).in_dll(self.lib, "graphics_bytes"))[:self.val("graphics_len", C.c_size_t)]
        self.assertEqual(actual, body)
        self.feed(b"\33_Gbroken\33[2;3HX", chunk=1)
        self.assertEqual(self.val("graphics_cancels"), 1)
        self.assertEqual(self.cell(2, 1)[0], ord("X"))
        self.feed(b"\33Pq123\30Y")
        self.assertEqual(self.val("graphics_cancels"), 2)

    def test_cwd_links_and_invalid_utf8(self):
        self.feed("\33]7;file:///tmp/中文;test\7\33]8;id=one;https://example.test/a;b\7")
        cwd = bytes((C.c_ubyte * 2049).in_dll(self.lib, "term_cwd")).split(b"\0")[0]
        self.assertEqual(cwd, "file:///tmp/中文;test".encode())
        self.assertEqual(self.lib.term_link_uri(self.val("term_active_link")), b"https://example.test/a;b")
        self.feed(b"\33]8;;\7")
        self.assertEqual(self.val("term_active_link"), 0)
        self.feed(b"\33]8;;https://bad/\xff\7")
        self.assertEqual(self.val("term_active_link"), 0)

    def test_shell_records_explicit(self):
        self.feed(b"\33]133;A\7$ \33]133;B\7true\33]133;C\7\r\nok\33]133;D;0\7")
        self.assertEqual(self.val("term_shell_count"), 1)
        self.assertEqual(self.val("term_shell_phase"), 0)
        raw = bytes((C.c_ubyte * 96).in_dll(self.lib, "term_shell_records"))
        self.assertEqual(struct.unpack_from("<II", raw, 72), (0, 1))
        self.assertEqual(struct.unpack_from("<QI", raw, 24), (0, 2))
        self.feed(b"\33]133;A;k=s\7")
        self.assertEqual(self.val("term_shell_count"), 1)

    def test_tabs_and_repeat(self):
        self.feed(b"\33[3g\33[5G\33H\r\tA\33[3b")
        self.assertEqual(self.text(), "    AAAA            ")
        self.feed(b"\33[ZB")
        self.assertEqual(self.cell(4)[0], ord("B"))

    def test_alternate47_retains_cache(self):
        self.feed(b"main\33[?47hALT\33[?47l\33[?47h!")
        self.assertEqual(self.text()[:4], "ALT!")
        self.feed(b"\33[?1047l\33[?47h")
        self.assertEqual(self.text().strip(), "")
        self.feed(b"\33[?47l")
        self.assertEqual(self.text()[:4], "main")

    def test_protocol_chunk_invariance(self):
        corpus = (b"\33[38:2::23:45:67mHi\33[4:0;6m!\33[?1004h\33[>31u\33[?u"
                  b"\33]7;file:///tmp/a;b\7\33]4;2;?\33\\\33P+q544e;7878\33\\")
        states = []
        for chunk in (1, 2, 3, 7, 64, len(corpus)):
            self.setUp()
            self.feed(corpus, chunk)
            states.append((C.string_at(self.lib.term_row(0), 20 * 24), self.replies(),
                           self.val("term_keyboard_flags"), self.val("term_focus_events")))
        self.assertTrue(all(state == states[0] for state in states))

    def test_ascii_runs_stop_at_every_nonprintable_byte(self):
        # A one-byte feed cannot use a multi-byte scanner. Compare its complete
        # terminal state against unaligned runs containing every possible byte.
        def state():
            return (tuple(C.string_at(self.lib.term_row(y), 80 * 24) for y in range(4)),
                    tuple(self.val(n) for n in ("term_cursor_x", "term_cursor_y", "term_wrap",
                          "term_state", "term_utf_left", "term_utf_cp", "term_modes")), self.replies())
        for byte in range(256):
            source = b"a" * (17 + byte % 16) + bytes([byte]) + b"Z" * 35
            self.lib.term_init(80, 4)
            self.setval("reply_len", 0, C.c_size_t)
            self.feed(source, chunk=1)
            expected = state()
            self.lib.term_init(80, 4)
            self.setval("reply_len", 0, C.c_size_t)
            self.feed(source)
            self.assertEqual(state(), expected, f"byte {byte:02x}")

    def test_csi_short_sequences_do_not_reuse_old_parameters(self):
        self.feed(b"\33[" + b";".join([b"1"] * 32) + b"m\33[3;12H\33[H")
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (0, 0))
        self.feed(b"\33[38:2::12:34:56mA\33[;31mB\33[mC")
        self.assertEqual([self.cell(i)[3] for i in range(3)], [0x0c2238, 0xdc8e84, 0xe8ded2])
        self.assertEqual(self.cell(2)[5] & 511, 0)
        self.feed(b"\33[=8;2u\33[=1u")
        self.assertEqual(self.val("term_keyboard_flags"), 1)
        self.feed(b"\33[2;4r\33[r\33[;H")
        self.assertEqual((self.val("term_top"), self.val("term_bottom")), (0, 3))
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (0, 0))

    def test_origin_mode_homing_cancels_pending_wrap(self):
        self.lib.term_init(4, 4)
        self.feed(b"\33[2;3rABCD\33[?6hWXYZ\33[?6l!", chunk=1)
        self.assertEqual([self.text(y) for y in range(4)], ["!BCD", "WXYZ", "    ", "    "])
        self.assertEqual([self.lib.term_row_wrap_columns(y) for y in range(2)], [0, 0])

    def test_restore_cursor_uses_saved_origin_with_current_margins(self):
        # Save above the new region, then below it. CPR is relative to its top.
        self.feed(b"\33[?6h\33[1;5H\x1b7\33[?6l\33[3;4r\x1b8\33[6nA")
        self.feed(b"\33[2;4H\33[s\33[1;2r\33[u\33[6nB")
        self.assertEqual(self.replies(), b"\33[1;5R\33[2;4R")
        self.assertEqual((self.cluster(4, 2), self.cluster(3, 1)), ("A", "B"))
        # A saved absolute cursor can still address a row outside the region.
        self.feed(b"\33[?6l\33[4;2H\x1b7\33[?6h\x1b8C")
        self.assertEqual(self.cluster(1, 3), "C")

    def test_origin_mode_clamps_absolute_and_relative_rows(self):
        self.feed(b"\33[2;3r\33[?6h\33[99;4H\33[6n\33[99A\33[6n")
        self.feed(b"\33[99d\33[6n\33[99F\33[6n\33[99B\33[6n")
        self.assertEqual(self.replies(), b"\33[2;4R\33[1;4R\33[2;4R\33[1;1R\33[2;1R")

    def test_combining_update_preserves_style_and_destructive_wrap_rules(self):
        self.lib.term_init(4, 3)
        self.feed("abcdefgh\33[1;4Hd\u0301")
        self.assertEqual(self.cluster(3), "d\u0301")
        self.assertEqual(self.lib.term_row_wrap_columns(0), 0)
        self.lib.term_init(20, 4)
        self.feed("\33[1;31me\33[0m\u0301\u0308X")
        self.assertEqual(self.cluster(0), "e\u0301\u0308")
        self.assertEqual((self.cell(0)[3], self.cell(0)[5] & 511), (0xdc8e84, 1))
        self.assertEqual((self.cell(1)[3], self.cell(1)[5] & 511), (0xe8ded2, 0))

    def test_unicode17_complete_grapheme_boundaries(self):
        checks = 0
        for line in pathlib.Path(__file__).with_name("grapheme_break.txt").read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            prefix = ""
            for index in range(1, len(parts), 2):
                scalar = int(parts[index], 16)
                encoded = prefix.encode()
                actual = self.lib.term_grapheme_boundary(encoded, len(encoded), scalar)
                self.assertEqual(actual, int(parts[index - 1] == "÷"), line)
                prefix += chr(scalar)
                checks += 1
        self.assertEqual(checks, 1990)

    def test_complete_clusters_all_byte_splits(self):
        for source, width in [("👨‍👩‍👧‍👦", 2), ("👩🏽‍💻", 2), ("👩🏾‍❤️‍💋‍👨🏻", 2),
                              ("🇺🇳", 2), ("1️⃣", 2), ("#️⃣", 2), ("❤️", 2), ("🏳️‍🌈", 2),
                              ("🏴\U000e0067\U000e0062\U000e0065\U000e006e\U000e0067\U000e007f", 2),
                              ("e\u0301\u0308\u0327\u20dd\u0334", 1), ("각", 2), ("क्ष", 2),
                              ("का", 2), ("\U0010eeee\u0305\u030d\u030e", 1), ("♈\ufe0e", 1)]:
            raw = source.encode()
            for split in range(len(raw) + 1):
                self.lib.term_init(20, 4)
                self.feed(raw[:split])
                self.feed(raw[split:])
                self.assertEqual(self.cluster(0), source, (source, split))
                self.assertEqual(self.cell(0)[6], width)
                self.feed(b"X")
                self.assertEqual(self.cluster(width), "X")

    def test_inline_pictograph_boundaries(self):
        # Exercise the cell fast path, including both outcomes after a ZWJ.
        clusters = [("🚀", 2), ("😀", 2), ("A\u0301\u200d", 1), ("🚀", 2),
                    ("👩\u200d💻", 2), ("👩🏽\u200d💻", 2), ("\u0600🚀", 2), ("X", 1)]
        data = "".join(text for text, _ in clusters).encode()
        for split in range(len(data) + 1):
            with self.subTest(split=split):
                self.lib.term_init(20, 4)
                self.feed(data[:split])
                self.feed(data[split:])
                x = 0
                for text, width in clusters:
                    self.assertEqual(self.cluster(x), text)
                    self.assertEqual(self.cell(x)[6], width)
                    x += width
                self.assertEqual(self.val("term_cursor_x"), x)
                self.assert_complete_cells()

    def test_cluster_cap_and_overflow(self):
        for base in ("e", "é"):
            source = base + "\u0301" * ((256 - len(base.encode())) // 2)
            self.lib.term_init(8, 2)
            self.feed(source)
            self.assertEqual(self.cluster(0), source)
            self.feed("\u0301" * 4096)
            self.assertEqual(self.cluster(0), "\ufffd")
            self.feed("X\u0308")
            self.assertEqual(self.cluster(1), "X\u0308")

    def test_late_width_growth_and_single_column(self):
        for source in ("1️⃣", "❤️", "🇺🇳"):
            self.lib.term_init(4, 3)
            self.feed("abc" + source + "X")
            self.assertEqual(self.cluster(3, 0), " ")
            self.assertEqual(self.cluster(0, 1), source)
            self.assertEqual(self.cluster(1, 1), "")
            self.assertEqual(self.cluster(2, 1), "X")
        self.lib.term_init(1, 3)
        self.feed("👩🏽‍💻")
        self.assertEqual(self.cluster(0), "👩🏽‍💻")
        self.assertEqual(self.cell(0)[6], 1)

    def test_sgr_keeps_cluster_and_style(self):
        self.feed("\33[31m👩\33[32m‍💻")
        self.assertEqual(self.cluster(0), "👩‍💻")
        self.assertEqual(self.cell(0)[3], 0xDC8E84)
        self.feed("\33[1;3H👨")
        self.assertEqual(self.cluster(0), "👩‍💻")
        self.assertEqual(self.cluster(2), "👨")

    def test_hyperlink_and_underline_follow_clusters(self):
        self.feed("\33]8;id=a;https://example.test\7\33[58:2::1:2:3m👩🏽‍💻X\33]8;;\7")
        self.lib.term_cell_link.argtypes = [C.c_void_p]
        self.lib.term_cell_link.restype = C.c_char_p
        self.lib.term_cell_underline.argtypes = [C.c_void_p]
        self.assertEqual(self.lib.term_cell_link(self.lib.term_row(0)), b"https://example.test")
        self.assertEqual(self.lib.term_cell_underline(self.lib.term_row(0)), 0x1010203)
        self.lib.term_cluster_collect()
        self.assertEqual(self.cluster(0), "👩🏽‍💻")
        self.assertEqual(self.cluster(2), "X")

    def test_utf8_accessor_insufficient_capacity_is_atomic(self):
        self.feed("👩🏽‍💻")
        out = C.create_string_buffer(b"canary", 16)
        before = out.raw
        result = self.lib.term_cell_utf8(self.lib.term_row(0), out, 3)
        self.assertEqual(result, -28)
        self.assertEqual(out.raw, before)

    def test_reflow_preserves_hard_lines_and_clusters(self):
        self.lib.term_init(6, 4)
        self.lib.term_history_rows(128)
        self.feed("ab  界👩🏽‍💻Z\r\nhard\r\nnext")
        expected = "ab  界👩🏽‍💻Z\nhard\nnext"
        self.assertEqual(self.retained(), expected)
        for columns in (3, 1, 9, 4, 6):
            self.assertEqual(self.lib.term_resize(columns, 4), 0)
            self.assertEqual(self.retained(), expected, columns)
            self.assert_complete_cells()

    def test_reflow_delayed_wrap_and_saved_cursor(self):
        for source in ("abcd", "ab界", "👨‍👩‍👧‍👦🇨🇳"):
            self.lib.term_init(4, 4)
            self.feed(source)
            self.lib.term_resize(1, 4)
            self.lib.term_resize(4, 4)
            self.feed(b"Q")
            self.assertEqual(self.retained(), source + "Q")
        self.lib.term_init(6, 3)
        self.feed(b"abcdefghi\33" + b"7jk")
        self.lib.term_resize(4, 4)
        self.feed(b"\33" + b"8!")
        self.assertEqual(self.retained(), "abcdefghi!k")
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (2, 2))

    def test_reflow_addressed_cursor_clips_lower_tail(self):
        self.lib.term_init(4, 4)
        self.feed(b"abcdefghijklmnop\33[H")
        self.lib.term_resize(2, 2)
        self.assertEqual(self.retained(), "abcd")
        self.assertEqual(self.val("term_hist_count"), 0)
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (0, 0))

    def test_reflow_primary_separate_from_alternate_grid(self):
        self.lib.term_init(4, 3)
        self.feed(b"abcdefghij\33[?1049hZZZZZZ")
        self.lib.term_resize(6, 2)
        self.assertEqual(self.text(0), "ZZZZ  ")
        self.assertEqual(self.text(1), "ZZ    ")
        self.feed(b"\33[?1049l")
        self.assertEqual(self.retained(), "abcdefghij")
        self.assertEqual(self.lib.term_row_wrap_columns(0), 6)

    def test_height_resize_retains_cursor_and_history(self):
        self.lib.term_init(4, 4)
        self.feed(b"1111\r\n2222\r\n3333\r\n4444")
        self.lib.term_resize(4, 2)
        self.assertEqual(self.val("term_hist_count"), 2)
        self.assertEqual(self.retained(), "1111\n2222\n3333\n4444")
        self.lib.term_resize(4, 5)
        self.assertEqual(self.val("term_hist_count"), 2)
        self.feed(b"X")
        self.assertEqual(self.retained(), "1111\n2222\n3333\n4444X")

    def test_history_limit_retain_newest_and_disable(self):
        self.lib.term_init(4, 2)
        self.lib.term_history_rows(3)
        for i in range(10):
            self.feed(f"{i}\r\n")
        self.assertEqual(self.val("term_hist_count"), 3)
        self.assertEqual(self.retained(), "6\n7\n8\n9")
        self.assertEqual(self.lib.term_history_rows(1), 0)
        self.assertEqual(self.retained(), "8\n9")
        self.assertEqual(self.lib.term_history_rows(0), 0)
        self.assertEqual(self.val("term_hist_count"), 0)
        self.feed(b"a\r\nb\r\n")
        self.assertEqual(self.val("term_hist_count"), 0)
        self.assertEqual(self.lib.term_history_rows(100001), -22)
        self.assertEqual(self.val("term_history_limit"), 0)

    def test_reflow_history_limit_does_not_reassign_evicted_image(self):
        self.lib.term_init(8, 2)
        self.lib.term_history_rows(2)
        self.feed(b"abcdefghijklmnop")
        anchors = (C.c_int * 32).in_dll(self.lib, "anchor_values")
        active = (C.c_uint * 8).in_dll(self.lib, "anchor_active")
        anchors[0:4] = (0, 0, 0, 0)
        anchors[4:8] = (7, 1, 0, 1)
        active[0] = active[1] = 1
        self.lib.term_resize(2, 2)
        self.assertEqual(self.retained(), "ijklmnop")
        result = (C.c_int * 16).in_dll(self.lib, "anchor_result")
        self.assertEqual(tuple(result[0:2]), (-1, -(2**31)))
        self.assertEqual(tuple(result[2:4]), (1, 1))

    def test_sixel_cursor_modes(self):
        self.lib.term_init(6, 3)
        self.feed(b"\33[2;3H")
        self.lib.term_image_advance(3, 2, 0)
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (5, 2))
        self.assertEqual(self.val("term_hist_count"), 1)
        self.feed(b"\33[?80h\33[H")
        self.lib.term_image_advance(3, 2, 1)
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (0, 0))
        self.feed(b"\33[?80l\33[?8452h")
        self.lib.term_image_advance(3, 2, 1)
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (3, 1))

    def command_text(self, kind, limit=65536):
        self.lib.term_command_text.argtypes = [C.c_uint64, C.c_uint, C.c_void_p, C.c_size_t, C.c_void_p]
        self.lib.term_command_text.restype = C.c_long
        record_id = C.c_uint64.in_dll(self.lib, "term_shell_records").value
        out = C.create_string_buffer(max(limit, 1))
        flags = (C.c_uint * 2)()
        result = self.lib.term_command_text(record_id, kind, out, limit, flags)
        self.assertGreaterEqual(result, 0)
        return out.raw[:result].decode(), tuple(flags)

    def test_command_text_complete_clusters_and_limits(self):
        self.lib.term_init(32, 3)
        self.feed("\33]133;A\7$ \33]133;B\7echo\r\n\33]133;C\7👩🏽‍💻\33]133;D;0\7")
        self.assertEqual(self.command_text(0), ("echo\n", (0, 1)))
        self.assertEqual(self.command_text(1), ("👩🏽‍💻", (0, 1)))
        self.assertEqual(self.command_text(1, 4), ("", (1, 1)))

    def test_command_ranges_survive_reflow_and_line_base_retreat(self):
        self.lib.term_init(4, 2)
        self.lib.term_history_rows(64)
        self.feed(b"\33]133;A\7\33]133;B\7\33]133;C\7abcdefghijklmnopqrst\33]133;D;0\7")
        self.assertEqual(self.command_text(1), ("abcdefghijklmnopqrst", (0, 1)))
        self.lib.term_resize(20, 2)
        self.assertEqual(self.command_text(1), ("abcdefghijklmnopqrst", (0, 1)))
        self.lib.term_resize(3, 3)
        self.assertEqual(self.command_text(1), ("abcdefghijklmnopqrst", (0, 1)))
        self.feed(b"\33[2J")
        self.assertEqual(self.command_text(1), ("", (1, 1)))

    def test_placeholder_ids_are_raw_and_never_hyperlinks(self):
        self.lib.term_cell_link_id.argtypes = [C.c_void_p]
        self.lib.term_cell_underline.argtypes = [C.c_void_p]
        self.feed("\33]8;;https://example.test\7\33[38;5;123;58;5;45m\U0010eeee\u0305\u030d\u030e")
        self.assertEqual(self.cell(0)[3], 123)
        self.assertEqual(self.lib.term_cell_link_id(self.lib.term_row(0)), 0)
        self.assertEqual(self.lib.term_cell_underline(self.lib.term_row(0)), 45)
        self.feed("\33" + "7\33[38:2::1:2:3;58:2::4:5:6m\U0010eeee\33" + "8\U0010eeee")
        self.assertEqual(self.cell(1)[3], 123)
        self.assertEqual(self.lib.term_cell_underline(self.lib.term_row(0) + 24), 45)

    def export_snapshot(self, frame=False):
        function = self.lib.term_frame_export if frame else self.lib.term_checkpoint_export
        with tempfile.TemporaryFile() as file:
            file.write(b"prefix!")
            file.flush()
            self.assertEqual(function(file.fileno()), 0)
            end = os.lseek(file.fileno(), 0, os.SEEK_CUR)
            file.seek(0)
            data = file.read()
            self.assertEqual(data[:7], b"prefix!")
            self.assertEqual(end, len(data))
            return data[7:]

    def import_snapshot(self, data, frame=False):
        function = self.lib.term_frame_import if frame else self.lib.term_checkpoint_import
        with tempfile.TemporaryFile() as file:
            file.write(b"prefix!" + data + b"suffix!")
            file.flush()
            file.seek(7)
            result = function(file.fileno())
            end = os.lseek(file.fileno(), 0, os.SEEK_CUR)
            if result == 0:
                self.assertEqual(end, 7 + len(data))
                self.assertEqual(os.read(file.fileno(), 7), b"suffix!")
            return result

    def visible_state(self):
        return (tuple(tuple(self.cluster(x, y) for x in range(self.val("term_cols")))
                      for y in range(self.val("term_rows"))),
                tuple(self.val(name) for name in ("term_cols", "term_rows", "term_cursor_x", "term_cursor_y",
                      "term_modes", "term_wrap", "term_alt_active", "term_keyboard_flags", "term_active_link")),
                C.string_at(C.addressof((C.c_char * 256).in_dll(self.lib, "term_title"))))


    def lazy_frame(self, alternate, columns=80, rows=24):
        self.assertEqual(self.lib.term_init(columns, rows), 0)
        if alternate:
            self.feed("\33[?47h")
        self.feed("A👩🏽‍💻Z")
        return self.export_snapshot(True)

    def screen_residency(self):
        size = self.val("term_screen_bytes", C.c_size_t)
        base = self.val("term_storage", C.c_void_p)
        page = os.sysconf("SC_PAGESIZE")
        count = (2 * size + page - 1) // page
        vector = (C.c_ubyte * count)()
        libc = C.CDLL(None, use_errno=True)
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        libc.mincore.restype = C.c_int
        self.assertEqual(libc.mincore(base, 2 * size, vector), 0, C.get_errno())
        return tuple(bool(value & 1) for value in vector)

    def test_frame_inactive_screen_stays_unfaulted(self):
        page = os.sysconf("SC_PAGESIZE")
        for columns, rows in ((7, 3), (80, 24), (512, 256)):
            for alternate in (0, 1):
                with self.subTest(columns=columns, rows=rows, alternate=alternate):
                    frame = self.lazy_frame(alternate, columns, rows)
                    self.assertEqual(self.import_snapshot(frame, True), 0)
                    self.assertEqual(self.val("term_lazy_screen"), 2 - alternate)
                    size = columns * rows * 24
                    first = alternate * size // page
                    # Only row zero has content. Primary imports keep the
                    # other rows implicit; alternate storage keeps its ABI.
                    active_bytes = size if alternate else columns * 24
                    end = (alternate * size + active_bytes + page - 1) // page
                    expected = tuple(first <= index < end for index in
                                     range((2 * size + page - 1) // page))
                    self.assertEqual(self.screen_residency(), expected)
                    self.lib.term_cluster_collect()
                    self.assertEqual(self.screen_residency(), expected)
                    self.assertEqual(self.export_snapshot(True), frame)
                    self.assertEqual(self.screen_residency(), expected)
                    self.assertEqual(self.val("term_lazy_screen"), 2 - alternate)

    def test_frame_full_export_materializes_exact_canonical_blank(self):
        old_colors = self.val("term_default_fg"), self.val("term_default_bg")
        try:
            self.lib.term_apply_theme(0x123456, 0x789ABC, None)
            blank = struct.pack("<5IHBB", 32, 0, 0, 0x123456, 0x789ABC, 0, 1, 19)
            for alternate in (0, 1):
                with self.subTest(alternate=alternate):
                    frame = self.lazy_frame(alternate)
                    self.assertEqual(self.import_snapshot(frame, True), 0)
                    # Current erase colors must not replace the import's blank.
                    self.feed("\33[38;2;9;8;7;48;2;6;5;4m")
                    full = self.export_snapshot()
                    self.assertEqual(self.val("term_lazy_screen"), 0)
                    # The old omitted half is materialized, but the
                    # primary's implicit active rows are serialized by value.
                    residency = self.screen_residency()
                    page = os.sysconf("SC_PAGESIZE")
                    size = 80 * 24 * 24
                    first = (1 - alternate) * size // page
                    end = ((2 - alternate) * size + page - 1) // page
                    self.assertTrue(all(residency[first:end]))
                    if not alternate:
                        self.assertFalse(any(residency[(80 * 24 + page - 1) // page:first]))
                    fixed = struct.unpack_from("<I", full, 20)[0]
                    start = 128 + fixed + (1 - alternate) * size
                    self.assertEqual(full[start:start + size], blank * (80 * 24))
                    active = 128 + fixed + alternate * size
                    frame_fixed = struct.unpack_from("<I", frame, 20)[0]
                    self.assertEqual(full[active:active + size],
                                     frame[128 + frame_fixed:128 + frame_fixed + size])
                    self.assertEqual(self.import_snapshot(full), 0)
                    self.assertEqual(self.val("term_lazy_screen"), 0)
        finally:
            self.lib.term_apply_theme(*old_colors, None)

    def test_frame_lazy_alternate_modes_match_materialized_model(self):
        for alternate in (0, 1):
            frame = self.lazy_frame(alternate)
            self.assertEqual(self.import_snapshot(frame, True), 0)
            canonical = self.export_snapshot()
            for mode in (47, 1047, 1049):
                with self.subTest(alternate=alternate, mode=mode):
                    edit = ("\33[31;44m\33[?" + str(mode) + "hALT\33[?" +
                            str(mode) + "lMAIN\33[?" + str(mode) + "h")
                    self.assertEqual(self.import_snapshot(canonical), 0)
                    self.feed(edit)
                    expected = self.export_snapshot()
                    self.assertEqual(self.import_snapshot(frame, True), 0)
                    self.feed(edit)
                    self.assertEqual(self.val("term_lazy_screen"), 0)
                    self.assertEqual(self.export_snapshot(), expected)

    def test_frame_lazy_retained_primary_and_resize(self):
        for alternate in (0, 1):
            frame = self.lazy_frame(alternate)
            self.assertEqual(self.import_snapshot(frame, True), 0)
            primary = self.val("term_primary_line", C.c_ulonglong)
            self.assertFalse(self.lib.term_retained_row(primary + 24))
            self.assertEqual(self.val("term_lazy_screen"), 2 - alternate)
            before = self.screen_residency()
            address = self.lib.term_retained_row(primary)
            self.assertTrue(address)
            if alternate:
                self.assertEqual(self.val("term_lazy_screen"), 0)
                colors = self.val("term_default_fg"), self.val("term_default_bg")
                blank = struct.pack("<5IHBB", 32, 0, 0, *colors, 0, 1, 19)
                self.assertEqual(C.string_at(address, 80 * 24), blank * 80)
            else:
                self.assertEqual(self.val("term_lazy_screen"), 2)
                self.assertEqual(self.screen_residency(), before)
            canonical = self.export_snapshot()
            for geometry in ((79, 23), (81, 25), (1, 1)):
                with self.subTest(alternate=alternate, geometry=geometry):
                    self.assertEqual(self.import_snapshot(canonical), 0)
                    self.assertEqual(self.lib.term_resize(*geometry), 0)
                    expected = self.export_snapshot()
                    self.assertEqual(self.import_snapshot(frame, True), 0)
                    self.assertEqual(self.lib.term_resize(*geometry), 0)
                    self.assertEqual(self.val("term_lazy_screen"), 0)
                    self.assertEqual(self.export_snapshot(), expected)

    def test_frame_lazy_theme_and_reset_match_materialized_model(self):
        old_colors = self.val("term_default_fg"), self.val("term_default_bg")
        old_palette = tuple((C.c_uint * 16).in_dll(self.lib, "term_palette"))
        palette = (C.c_uint * 16)(*(0x10203 * index for index in range(16)))
        try:
            for alternate in (0, 1):
                frame = self.lazy_frame(alternate)
                self.assertEqual(self.import_snapshot(frame, True), 0)
                canonical = self.export_snapshot()
                for operation in ("theme", "reset"):
                    with self.subTest(alternate=alternate, operation=operation):
                        results = []
                        for data, is_frame in ((canonical, False), (frame, True)):
                            self.assertEqual(self.import_snapshot(data, is_frame), 0)
                            if operation == "theme":
                                self.lib.term_apply_theme(0x102030, 0x405060, palette)
                                self.assertEqual(tuple((C.c_uint * 16).in_dll(
                                    self.lib, "term_palette")), tuple(palette))
                            else:
                                self.lib.term_reset()
                            expected_lazy = 2 - alternate if is_frame and operation == "theme" else 0
                            self.assertEqual(self.val("term_lazy_screen"), expected_lazy)
                            results.append(self.export_snapshot())
                        self.assertEqual(*results)
        finally:
            saved = (C.c_uint * 16)(*old_palette)
            self.lib.term_apply_theme(*old_colors, saved)

    def test_frame_lazy_model_owner_and_failed_import(self):
        old_colors = self.val("term_default_fg"), self.val("term_default_bg")
        try:
            self.lib.term_apply_theme(0x112233, 0x445566, None)
            first = self.lazy_frame(0)
            self.lib.term_apply_theme(0x778899, 0xAABBCC, None)
            second = self.lazy_frame(1)
            self.assertEqual(self.import_snapshot(first, True), 0)
            full = self.export_snapshot()
            for frame, side, colors in (
                    (first, 2, 0x44556600112233),
                    (second, 1, 0xAABBCC00778899),
                    (first, 2, 0x44556600112233),
                    (second, 1, 0xAABBCC00778899)):
                self.assertEqual(self.import_snapshot(frame, True), 0)
                self.assertEqual(self.val("term_lazy_screen"), side)
                self.assertEqual(self.val("term_lazy_colors", C.c_ulonglong), colors)
                state = (self.visible_state(), self.val("term_storage", C.c_void_p),
                         self.screen_residency())
                self.setval("checkpoint_import_fail", 1)
                self.assertLess(self.import_snapshot(full), 0)
                self.setval("checkpoint_import_fail", 0)
                corrupt = bytearray(first)
                corrupt[88] ^= 1
                self.assertLess(self.import_snapshot(corrupt, True), 0)
                self.assertEqual(self.val("term_lazy_screen"), side)
                self.assertEqual(self.val("term_lazy_colors", C.c_ulonglong), colors)
                self.assertEqual((self.visible_state(), self.val("term_storage", C.c_void_p),
                                  self.screen_residency()), state)
            self.assertEqual(self.import_snapshot(full), 0)
            self.assertEqual(self.val("term_lazy_screen"), 0)
        finally:
            self.setval("checkpoint_import_fail", 0)
            self.lib.term_apply_theme(*old_colors, None)


    def test_frame_empty_pools_and_unused_link_after_complex_frame(self):
        for source, links in (("ASCII", 0), ("\33[4mASCII", 0),
                              ("ASCII\33[58:2::9:8:7m", 0),
                              ("ASCII\33]8;;https://unused.test/\7", 1)):
            with self.subTest(source=source):
                self.lib.term_init(20, 4)
                self.feed("\33]8;;https://example.test/frame\7\33[58:2::9:8:7m👩🏽‍💻X")
                rich_frame = self.export_snapshot(True)
                self.lib.term_init(20, 4)
                self.feed(source)
                self.assertEqual(self.val("term_cluster_count"), 0)
                self.assertEqual(self.val("term_link_count"), links)
                cells = tuple(self.cell(x, y) for y in range(4) for x in range(20))
                state = (self.visible_state(), self.val("term_active_link"),
                         self.val("term_underline_color"), self.val("term_link_count"))
                frame = self.export_snapshot(True)
                self.assertEqual(struct.unpack_from("<II", frame, 40), (0, 0))
                self.assertEqual((self.visible_state(), self.val("term_active_link"),
                                  self.val("term_underline_color"), self.val("term_link_count")), state)
                self.lib.term_init(1, 1)
                self.assertEqual(self.import_snapshot(frame, True), 0)
                self.assertEqual(tuple(self.cell(x, y) for y in range(4) for x in range(20)), cells)
                self.assertEqual(self.val("term_cluster_count"), 0)
                self.assertEqual(self.val("term_link_count"), 0)

        self.assertEqual(self.import_snapshot(rich_frame, True), 0)
        self.assertEqual(self.cluster(0), "👩🏽‍💻")
        self.assertEqual(self.cluster(2), "X")
        self.lib.term_cell_link_id.argtypes = [C.c_void_p]
        self.lib.term_cell_underline.argtypes = [C.c_void_p]
        for column in (0, 2):
            address = self.lib.term_row(0) + column * 24
            link = self.lib.term_cell_link_id(address)
            self.assertEqual(self.lib.term_link_uri(link), b"https://example.test/frame")
            self.assertEqual(self.lib.term_cell_underline(address), 0x1090807)

    def test_checkpoint_primary_alternate_and_metadata(self):
        self.lib.term_init(8, 3)
        self.lib.term_history_rows(32)
        self.feed("\33]7;file://local/work\7\33]133;A\7$ \33]133;B\7echo\r\n\33]133;C\7")
        self.feed("\33]8;id=test;https://example.test/\7\33[58:2::9:8:7m👩🏽‍💻界" * 10)
        self.feed("\33]8;;\7\33]133;D;0\7\33[>7u\33]2;checkpoint title\7")
        expected = self.visible_state(), self.retained(), self.command_text(1)
        data = self.export_snapshot()
        self.lib.term_init(5, 2)
        self.feed("changed")
        self.assertEqual(self.import_snapshot(data), 0)
        self.assertEqual((self.visible_state(), self.retained(), self.command_text(1)), expected)
        self.feed("\33[?1049h\33[>31uALT 🇺🇸\33" + "7")
        alt_expected = self.visible_state()
        data = self.export_snapshot()
        self.lib.term_init(3, 1)
        self.assertEqual(self.import_snapshot(data), 0)
        self.assertEqual(self.visible_state(), alt_expected)
        self.feed("\33[?1049l")
        self.assertEqual((self.visible_state(), self.retained(), self.command_text(1)), expected)

    def test_checkpoint_every_parser_boundary(self):
        corpus = ("👩🏽‍💻界\33[38:2::1:2:3;4:3mA\33]2;chunked title\33\\"
                  "\33]8;id=x;https://example.test/\7B\33]8;;\7\33[>7u\33_Ga=q,i=3;AAAA\33\\"
                  "\33P+q544e\33\\C").encode() + b"\xf4\xbf\xbf\xbfD"
        self.lib.term_init(20, 4)
        self.feed(corpus)
        self.lib.term_finish()
        expected = self.visible_state()
        for split in range(len(corpus) + 1):
            with self.subTest(split=split):
                self.lib.term_init(20, 4)
                self.feed(corpus[:split])
                data = self.export_snapshot()
                self.lib.term_init(5, 2)
                self.assertEqual(self.import_snapshot(data), 0)
                self.feed(corpus[split:])
                self.lib.term_finish()
                self.assertEqual(self.visible_state(), expected)

    def test_frame_visible_history_dense_metadata_and_offsets(self):
        self.lib.term_init(8, 3)
        self.lib.term_history_rows(64)
        for index in range(40):
            self.feed(f"\33]8;;https://example.test/{index}\7{index:02}👩🏽‍💻\33]8;;\7\r\n")
        self.lib.term_scroll_view(7)
        expected = []
        for y in range(3):
            row = []
            for x in range(8):
                out = C.create_string_buffer(256)
                count = self.lib.term_cell_utf8(self.lib.term_view_row(y) + x * 24, out, 256)
                row.append(out.raw[:count].decode())
            expected.append(tuple(row))
        before_reads = self.val("checkpoint_reads")
        frame = self.export_snapshot(True)
        self.assertLess(struct.unpack_from("<I", frame, 40)[0], 16)
        self.assertLessEqual(struct.unpack_from("<I", frame, 44)[0], 3)
        self.assertNotIn(b"https://example.test/0\0", frame)
        self.assertLess(len(frame), 50000)
        self.lib.term_init(1, 1)
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertEqual(self.visible_state()[0], tuple(expected))
        self.assertEqual(self.val("term_hist_count"), 0)
        self.assertEqual(self.val("term_frame_view_offset"), 7)
        self.assertGreater(self.val("term_frame_history_count"), 7)
        self.assertEqual(self.lib.term_graphics_history(), 7)
        self.assertEqual(self.val("term_cursor_visible"), 0)
        self.assertEqual(self.val("checkpoint_reads"), before_reads)

    def test_cluster_hash_after_ascii_snapshot_import(self):
        for frame in (False, True):
            with self.subTest(frame=frame):
                self.lib.term_init(20, 4)
                self.feed("ASCII")
                plain = self.export_snapshot(frame)
                self.lib.term_init(20, 4)
                self.feed("👩🏽‍💻🇺🇳")
                self.lib.term_cluster_collect()
                self.assertGreater(self.val("term_cluster_count"), 0)
                self.assertEqual(self.import_snapshot(plain, frame), 0)
                self.assertTrue(self.text().startswith("ASCII"))
                for name in ("term_cluster_count", "term_cluster_bytes", "term_cluster_free"):
                    self.assertEqual(self.val(name), 0)
                self.lib.term_cluster_collect()
                self.feed("\r👩🏽‍💻🇺🇳X")
                self.assertEqual(self.cluster(0), "👩🏽‍💻")
                self.assertEqual(self.cluster(2), "🇺🇳")
                self.assertEqual(self.cluster(4), "X")
                self.lib.term_cluster_collect()
                self.assertEqual(self.cluster(0), "👩🏽‍💻")
                self.assertEqual(self.cluster(2), "🇺🇳")

    def test_cluster_hash_after_import_reset_and_empty_collection(self):
        self.feed("👩🏽‍💻🇺🇳")
        complex_frame = self.export_snapshot(True)
        for reset in ("term_reset", "term_init"):
            with self.subTest(reset=reset):
                self.lib.term_init(20, 4)
                self.assertEqual(self.import_snapshot(complex_frame, True), 0)
                self.assertEqual(self.cluster(0), "👩🏽‍💻")
                if reset == "term_init":
                    self.lib.term_init(20, 4)
                else:
                    self.lib.term_reset()
                for name in ("term_cluster_count", "term_cluster_bytes", "term_cluster_free"):
                    self.assertEqual(self.val(name), 0)
                self.lib.term_cluster_collect()
                self.lib.term_cluster_collect()
                self.feed("👩🏽‍💻🇺🇳X")
                self.assertEqual(self.cluster(0), "👩🏽‍💻")
                self.assertEqual(self.cluster(2), "🇺🇳")
                self.assertEqual(self.cluster(4), "X")

    @staticmethod
    def snapshot_rehash(data):
        data = bytearray(data)
        length = struct.unpack_from("<Q", data, 80)[0]
        checksum = 0xcbf29ce484222325
        for byte in data[128:128 + length]:
            checksum = ((checksum ^ byte) * 0x100000001b3) & ((1 << 64) - 1)
        struct.pack_into("<Q", data, 88, checksum)
        return data

    def test_checkpoint_corrupt_rejected_without_mutation(self):
        self.feed("\33]8;;https://example.test/\7👩🏽‍💻界 hello")
        original = self.export_snapshot()
        mutations = []
        for offset, value in ((0, 0), (8, 255), (24, 0), (36, 255), (80, 255), (96, 1), (128 + 8, 255)):
            data = bytearray(original)
            data[offset] = value
            mutations.append(data if offset < 128 else self.snapshot_rehash(data))
        fixed = struct.unpack_from("<I", original, 20)[0]
        screen = struct.unpack_from("<Q", original, 48)[0]
        history = struct.unpack_from("<Q", original, 56)[0]
        for offset, value in ((128 + fixed + 22, 0),
                              (128 + fixed + screen + history + 16, 255)):
            data = bytearray(original)
            data[offset] = value
            mutations.append(self.snapshot_rehash(data))
        mutations.extend(original[:length] for length in (0, 1, 127, 128, 200, len(original) - 9))
        self.feed(" changed")
        expected = self.visible_state()
        for index, data in enumerate(mutations):
            with self.subTest(index=index):
                self.assertLess(self.import_snapshot(data), 0)
                self.assertEqual(self.visible_state(), expected)
        self.setval("checkpoint_import_fail", 1)
        self.assertEqual(self.import_snapshot(original), -5)
        self.assertEqual(self.visible_state(), expected)
        self.setval("checkpoint_import_fail", 0)
        self.assertEqual(self.import_snapshot(original), 0)
        self.assertEqual(self.cluster(0), "👩🏽‍💻")

    def test_checkpoint_edit_resize_sequence(self):
        randomizer = random.Random(7031)
        self.lib.term_init(9, 4)
        self.lib.term_history_rows(64)
        operations = [b"abc", "👩🏽‍💻界".encode(), b"\r\n", b"\33[2J", b"\33[2@", b"\33[P",
                      b"\33[?1049h", b"\33[?1049l", b"\33" + b"7", b"\33" + b"8",
                      b"\33[2;3H", b"\33[?6h", b"\33[?6l", b"\33[2;3r", b"\33[r",
                      b"\33]8;;https://example.test/random\7", b"\33]8;;\7", b"\33[38;5;2m"]
        for iteration in range(140):
            if randomizer.randrange(5) == 0:
                self.assertEqual(self.lib.term_resize(randomizer.randrange(1, 14), randomizer.randrange(1, 7)), 0)
            else:
                self.feed(randomizer.choice(operations))
            expected = self.visible_state(), self.retained()
            data = self.export_snapshot()
            self.lib.term_init(2, 1)
            with self.subTest(iteration=iteration):
                self.assertEqual(self.import_snapshot(data), 0)
                self.assertEqual((self.visible_state(), self.retained()), expected)

    def test_checkpoint_large_lazy_history(self):
        self.lib.term_init(80, 24)
        self.lib.term_history_rows(100000)
        self.feed(b"line\r\n" * 30)
        expected = self.visible_state(), self.retained()
        data = self.export_snapshot()
        self.assertGreater(struct.unpack_from("<Q", data, 56)[0], 8_000_000)
        self.assertLessEqual(struct.unpack_from("<Q", data, 56)[0], 8_388_608)
        self.lib.term_init(2, 1)
        self.assertEqual(self.import_snapshot(data), 0)
        self.assertEqual((self.visible_state(), self.retained()), expected)

    def test_clipboard_stream_full_body_and_cancellation(self):
        body = b"52;c;" + b"YWJj" * 8192
        self.feed(b"\33]" + body + b"\33\\X", 137)
        actual = bytes((C.c_ubyte * 65536).in_dll(self.lib, "clipboard_bytes"))[:self.val("clipboard_len", C.c_size_t)]
        self.assertEqual(actual, body)
        self.assertEqual(self.val("clipboard_bel"), 0)
        self.assertLess(self.val("clipboard_chunks"), 250)
        self.assertEqual(self.cluster(0), "X")
        self.feed(b"\33]52;p;?\7")
        self.assertEqual(self.val("clipboard_bel"), 1)
        cancelled = self.val("clipboard_cancels")
        self.feed(b"\33]52;c;YWJj\x18Y\33]52;c;YWJj\33[31mZ")
        self.assertEqual(self.val("clipboard_cancels"), cancelled + 2)
        self.assertTrue(self.text().startswith("XYZ"))

    def test_checkpoint_cancels_partial_clipboard_only_after_success(self):
        self.feed(b"\33]52;c;YWJj")
        data = self.export_snapshot()
        commits, cancels = self.val("clipboard_commits"), self.val("clipboard_cancels")
        self.setval("checkpoint_import_fail", 1)
        self.assertEqual(self.import_snapshot(data), -5)
        self.assertEqual(self.val("clipboard_cancels"), cancels)
        self.setval("checkpoint_import_fail", 0)
        self.assertEqual(self.import_snapshot(data), 0)
        self.assertEqual(self.val("clipboard_cancels"), cancels + 1)
        self.feed(b"YWJj\7X")
        self.assertEqual(self.val("clipboard_commits"), commits)
        self.assertEqual(self.cluster(0), "X")

    def test_dynamic_theme_and_exact_color_provenance(self):
        palette = (C.c_uint * 16).in_dll(self.lib, "term_palette")
        original = self.val("term_default_fg"), self.val("term_default_bg"), tuple(palette)
        self.lib.term_cell_color_sources.argtypes = [C.c_void_p]
        try:
            self.setval("term_default_fg", 0x123456)
            self.setval("term_default_bg", 0x654321)
            palette[15] = 0x112233
            self.lib.term_reset()
            self.feed("A\33[38:2::18:52:86mB\33[39;48:2::101:67:33mC\33[49;97mD")
            sources = [self.lib.term_cell_color_sources(self.lib.term_row(0) + x * 24) for x in range(4)]
            self.assertEqual(sources, [19, 1, 18, 307])
            self.assertEqual(self.cell(0)[3:5], (0x123456, 0x654321))
            self.assertEqual(self.cell(1)[3:5], self.cell(0)[3:5])
            self.assertEqual(self.cell(3)[3], 0x112233)
            self.feed("\33" + "7\33[38:2::18:52:86m\u0301E\33" + "8F")
            self.assertEqual(self.lib.term_cell_color_sources(self.lib.term_row(0) + 3 * 24), 307)
            self.assertEqual(self.lib.term_cell_color_sources(self.lib.term_row(0) + 4 * 24), 307)
            self.feed("\33[0m\33]10;?\7\33]11;?\7")
            self.assertIn(b"rgb:1212/3434/5656", self.replies())
            self.assertIn(b"rgb:6565/4343/2121", self.replies())
            data = self.export_snapshot()
            self.setval("term_default_fg", 0xabcdef)
            self.setval("term_default_bg", 0)
            palette[15] = 0xffffff
            self.assertEqual(self.import_snapshot(data), 0)
            self.assertEqual((self.val("term_default_fg"), self.val("term_default_bg"), palette[15]),
                             (0x123456, 0x654321, 0x112233))
            self.lib.term_resize(5, 5)
            self.assertEqual(self.lib.term_cell_color_sources(self.lib.term_row(0)), 19)
        finally:
            self.setval("term_default_fg", original[0])
            self.setval("term_default_bg", original[1])
            palette[:] = original[2]
            self.lib.term_reset()

    def test_model_generation_tracks_mutations_at_cold_entries(self):
        epoch = lambda: self.val("term_model_generation", C.c_ulonglong)
        palette = (C.c_uint * 16).in_dll(self.lib, "term_palette")
        operations = (
            ("feed", lambda: self.feed("A")),
            ("reset", self.lib.term_reset),
            ("init", lambda: self.lib.term_init(20, 4)),
            ("resize", lambda: self.lib.term_resize(21, 4)),
            ("alternate", lambda: self.lib.term_set_alt(1)),
            ("primary", lambda: self.lib.term_set_alt(0)),
            ("history limit", lambda: self.lib.term_history_rows(50)),
            ("history clear", self.lib.term_clear_history),
            ("viewport", lambda: self.lib.term_scroll_view(1)),
            ("cell metrics", lambda: self.lib.term_set_cell_metrics(8, 16)),
            ("theme", lambda: self.lib.term_apply_theme(0x123456, 0x654321, palette)),
        )
        for name, operation in operations:
            with self.subTest(operation=name):
                before = epoch()
                operation()
                self.assertGreater(epoch(), before)
        self.feed(b"\xf0")
        before = epoch()
        self.lib.term_finish()
        self.assertGreater(epoch(), before)
        for frame in (False, True):
            payload = self.export_snapshot(frame)
            before = epoch()
            self.assertEqual(self.import_snapshot(payload, frame), 0)
            self.assertGreater(epoch(), before)

    def test_model_generation_survives_failed_import_and_noop_operations(self):
        epoch = lambda: self.val("term_model_generation", C.c_ulonglong)
        payload = self.export_snapshot()
        before = epoch()
        self.setval("checkpoint_import_fail", 1)
        try:
            self.assertLess(self.import_snapshot(payload), 0)
            self.assertEqual(epoch(), before)
        finally:
            self.setval("checkpoint_import_fail", 0)
        self.assertLess(self.import_snapshot(b"invalid checkpoint"), 0)
        self.assertEqual(epoch(), before)
        self.assertEqual(self.lib.term_resize(20, 4), 0)
        self.assertLess(self.lib.term_resize(0, 4), 0)
        self.assertLess(self.lib.term_history_rows(100001), 0)
        self.lib.term_set_cell_metrics(0, 16)
        self.lib.term_set_alt(0)
        self.lib.term_feed(b"", 0)
        self.lib.term_finish()
        self.lib.term_mark_all()
        self.assertEqual(epoch(), before)

    def test_materializing_lazy_blank_and_exports_preserve_generation(self):
        frame = self.lazy_frame(False)
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertEqual(self.val("term_lazy_screen"), 2)
        before = self.val("term_model_generation", C.c_ulonglong)
        self.export_snapshot(True)
        self.assertEqual(self.val("term_lazy_screen"), 2)
        self.export_snapshot()
        self.assertEqual(self.val("term_lazy_screen"), 0)
        self.lib.term_cluster_collect()
        self.assertEqual(self.val("term_model_generation", C.c_ulonglong), before)


    @staticmethod
    def protocol_bytes(lib):
        start = C.addressof(C.c_ubyte.in_dll(lib, "term_protocol_bss_start"))
        end = C.addressof(C.c_ubyte.in_dll(lib, "term_protocol_bss_end"))
        return start, C.string_at(start, end - start)

    def assert_protocol_reset_bytes(self, lib):
        start, actual = self.protocol_bytes(lib)
        expected = bytearray(len(actual))
        tabs = C.addressof(C.c_ubyte.in_dll(lib, "term_tabs")) - start
        for column in range(8, 512, 8):
            expected[tabs + column] = 1
        self.assertEqual(actual, expected)

    def test_fresh_protocol_reset_and_empty_frames_keep_shell_pages_shared(self):
        # A separate inode gives this dlopen its own fresh zero BSS. Bsymbolic
        # binds its model globals locally, just like the production executable.
        with tempfile.NamedTemporaryFile(dir=self.temp.name, suffix=".so") as copy:
            copy.write((pathlib.Path(self.temp.name) / "model.so").read_bytes())
            copy.flush()
            fresh = C.CDLL(copy.name)
        for name in ("term_frame_import", "term_checkpoint_export"):
            getattr(fresh, name).argtypes = [C.c_int]
            getattr(fresh, name).restype = C.c_long
        self.assertEqual(fresh.term_init(80, 24), 0)
        self.assert_protocol_reset_bytes(fresh)
        records = C.addressof(C.c_ubyte.in_dll(fresh, "term_shell_records"))
        page = os.sysconf("SC_PAGE_SIZE")
        start = (records + page - 1) // page * page
        end = (records + 12288) // page * page
        pages = range(start, end, page)
        self.assertGreaterEqual(len(pages), 2)
        # The canonical frame also zeros the bounded protocol tail. Its final
        # partial page is shared only with unused parser scratch in this DSO.
        tail = records + 12288
        protocol_end = C.addressof(C.c_ubyte.in_dll(fresh, "term_protocol_bss_end"))
        tail_pages = range(tail // page * page,
                           (protocol_end + page - 1) // page * page, page)
        self.assertGreaterEqual(len(tail_pages), 2)
        pages = tuple(dict.fromkeys((*pages, *tail_pages)))
        try:
            pagemap = open("/proc/self/pagemap", "rb", buffering=0)
        except (FileNotFoundError, PermissionError) as error:
            self.skipTest(f"page ownership counters unavailable: {error}")
        with pagemap:
            def assert_unwritten():
                # Present alone also counts the shared kernel zero page. The
                # exclusive bit distinguishes privately written anonymous pages.
                for address in pages:
                    entry, = struct.unpack("<Q", os.pread(pagemap.fileno(), 8,
                                                         address // page * 8))
                    self.assertFalse(entry & (1 << 56), hex(address))
            assert_unwritten()
            self.feed("ASCII 中👩🏽‍💻")
            frame = self.export_snapshot(True)
            for _ in range(3):
                with tempfile.TemporaryFile() as file:
                    file.write(frame)
                    file.flush()
                    file.seek(0)
                    self.assertEqual(fresh.term_frame_import(file.fileno()), 0)
                self.assertEqual(C.c_uint.in_dll(fresh, "term_shell_records_dirty").value, 0)
                self.assertEqual(C.string_at(records, 12288), b"\0" * 12288)
                assert_unwritten()
        # Every reset still produces the exact full canonical BSS byte pattern.
        fresh.term_reset()
        self.assert_protocol_reset_bytes(fresh)

    def test_protocol_tail_full_and_noncanonical_frames_preserve_all_bytes(self):
        self.feed("protocol tail")
        canonical = self.export_snapshot(True)
        start = C.addressof(C.c_ubyte.in_dll(self.lib, "term_shell_records")) + 12288
        end = C.addressof(C.c_ubyte.in_dll(self.lib, "term_protocol_bss_end"))
        size = end - start
        self.assertEqual(size % 16, 8)  # The final qword cannot use a 16-byte store.
        outside = C.string_at(end, 16)
        canary = bytes(range(201, 217))
        try:
            C.memmove(end, canary, len(canary))
            for seed in (71, 2903):
                expected = random.Random(seed).randbytes(size)
                C.memmove(start, expected, size)
                snapshot = self.export_snapshot()
                self.assertEqual(snapshot.count(expected), 1)
                offset = snapshot.index(expected)
                self.assertLessEqual(offset + size,
                                     128 + struct.unpack_from("<I", snapshot, 20)[0])
                C.memset(start, 0, size)
                self.assertEqual(self.import_snapshot(snapshot), 0)
                self.assertEqual(C.string_at(start, size), expected)
                self.assertEqual(self.export_snapshot(), snapshot)
                self.assertEqual(C.string_at(end, len(canary)), canary)

                # Old accepted frames can carry noncanonical opaque bytes.
                # Import retains them; a subsequent full checkpoint does too.
                frame = bytearray(canonical)
                frame[offset:offset + size] = expected
                self.assertEqual(self.import_snapshot(self.snapshot_rehash(frame), True), 0)
                self.assertEqual(C.string_at(start, size), expected)
                self.assertEqual(self.export_snapshot()[offset:offset + size], expected)
                self.assertEqual(C.string_at(end, len(canary)), canary)
                self.assertEqual(self.import_snapshot(canonical, True), 0)
                self.assertEqual(C.string_at(start, size), bytes(size))
                self.assertEqual(C.string_at(end, len(canary)), canary)
        finally:
            C.memmove(end, outside, len(outside))

    def test_protocol_tail_failed_import_leaves_full_model_unchanged(self):
        self.feed("retained model")
        frame, snapshot = self.export_snapshot(True), self.export_snapshot()
        start = C.addressof(C.c_ubyte.in_dll(self.lib, "term_shell_records")) + 12288
        end = C.addressof(C.c_ubyte.in_dll(self.lib, "term_protocol_bss_end"))
        expected = random.Random(119).randbytes(end - start)
        C.memmove(start, expected, len(expected))
        unchanged = self.export_snapshot()
        identity = (self.val("term_storage", C.c_void_p),
                    self.val("term_model_generation", C.c_ulonglong))
        bad = bytearray(frame)
        bad[88] ^= 1
        for data in (bad, frame[:-23]):
            self.assertLess(self.import_snapshot(data, True), 0)
            self.assertEqual(self.export_snapshot(), unchanged)
            self.assertEqual((self.val("term_storage", C.c_void_p),
                              self.val("term_model_generation", C.c_ulonglong)), identity)
        self.setval("checkpoint_import_fail", 1)
        try:
            self.assertEqual(self.import_snapshot(snapshot), -5)
            self.assertEqual(C.string_at(start, len(expected)), expected)
            self.assertEqual(self.export_snapshot(), unchanged)
            self.assertEqual((self.val("term_storage", C.c_void_p),
                              self.val("term_model_generation", C.c_ulonglong)), identity)
        finally:
            self.setval("checkpoint_import_fail", 0)

    def test_full_checkpoint_retains_unused_shell_opaque_tail_then_reset_clears(self):
        records = (C.c_ubyte * 12288).in_dll(self.lib, "term_shell_records")
        marker = b"opaque-tail!"
        records[-12:] = marker
        snapshot = self.export_snapshot()
        self.lib.term_reset()
        self.assertEqual(bytes(records), b"\0" * 12288)
        self.assertEqual(self.import_snapshot(snapshot), 0)
        self.assertEqual(self.val("term_shell_count"), 0)
        self.assertEqual(self.val("term_shell_records_dirty"), 1)
        self.assertEqual(bytes(records[-12:]), marker)
        self.assertEqual(self.export_snapshot(), snapshot)
        self.lib.term_reset()
        self.assertEqual(self.val("term_shell_records_dirty"), 0)
        self.assert_protocol_reset_bytes(self.lib)

    def test_noncanonical_frame_shell_bytes_and_existing_record_events(self):
        frame = self.export_snapshot(True)
        records = (C.c_ubyte * 12288).in_dll(self.lib, "term_shell_records")
        marker = b"opaque-tail!"
        records[-12:] = marker
        full = self.export_snapshot()
        self.assertEqual(full.count(marker), 1)
        offset = full.index(marker)
        self.assertLess(offset, 128 + struct.unpack_from("<I", full, 20)[0])
        self.lib.term_reset()
        noncanonical = bytearray(frame)
        noncanonical[offset:offset + len(marker)] = marker
        self.assertEqual(self.import_snapshot(self.snapshot_rehash(noncanonical), True), 0)
        self.assertEqual(bytes(records[-12:]), marker)
        self.assertEqual(self.val("term_shell_records_dirty"), 1)
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertEqual(bytes(records), b"\0" * 12288)
        self.assertEqual(self.val("term_shell_records_dirty"), 0)

        # Older accepted frames may have a nonzero shell_count with zero record
        # bytes. OSC133 B/C/D can then update an existing record without creating
        # a slot, so those event paths must also mark the table as written.
        before = self.export_snapshot()
        self.setval("term_shell_count", 1)
        self.setval("term_shell_phase", 1)
        after = self.export_snapshot()
        self.setval("term_shell_count", 0)
        self.setval("term_shell_phase", 0)
        fixed_end = 128 + struct.unpack_from("<I", before, 20)[0]
        changed = [i for i in range(128, fixed_end) if before[i] != after[i]]
        self.assertEqual(len(changed), 2)
        legacy = bytearray(frame)
        for offset in changed:
            legacy[offset] = 1
        self.assertEqual(self.import_snapshot(self.snapshot_rehash(legacy), True), 0)
        self.assertEqual(self.val("term_shell_records_dirty"), 0)
        self.feed("\33]133;B\7")
        self.assertEqual(self.val("term_shell_records_dirty"), 1)
        self.assertTrue(any(records))
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertEqual(self.val("term_shell_records_dirty"), 0)
        self.assertEqual(bytes(records), b"\0" * 12288)

    def test_failed_import_preserves_shell_bytes_and_clean_ownership(self):
        frame = self.export_snapshot(True)
        snapshot = self.export_snapshot()
        bad = bytearray(frame)
        bad[88] ^= 1
        records = (C.c_ubyte * 12288).in_dll(self.lib, "term_shell_records")
        for dirty in (False, True):
            with self.subTest(dirty=dirty):
                self.assertEqual(self.import_snapshot(frame, True), 0)
                if dirty:
                    self.feed("\33]133;A\7$ \33]133;B\7")
                expected = bytes(records), self.val("term_shell_records_dirty")
                self.assertLess(self.import_snapshot(bad, True), 0)
                self.assertEqual((bytes(records), self.val("term_shell_records_dirty")), expected)
                self.setval("checkpoint_import_fail", 1)
                try:
                    self.assertLess(self.import_snapshot(snapshot), 0)
                    self.assertEqual((bytes(records), self.val("term_shell_records_dirty")), expected)
                finally:
                    self.setval("checkpoint_import_fail", 0)




    def test_primary_dense_region_after_reset_and_import(self):
        self.lib.term_init(80, 24)
        self.feed("\33[12;1Hsentinel")
        frame, full = self.export_snapshot(True), self.export_snapshot()
        for replace in ("reset", "frame", "full"):
            with self.subTest(replace=replace):
                self.lib.term_init(80, 24)
                self.feed("old storage")
                self.lib.term_primary_materialize()
                self.assertEqual(self.val("term_primary_dense"), 1)
                if replace == "reset":
                    self.lib.term_reset()
                    self.feed("\33[12;1Hsentinel")
                else:
                    self.assertEqual(self.import_snapshot(frame if replace == "frame" else full,
                                                          replace == "frame"), 0)
                self.assertEqual(self.val("term_primary_dense"), 0)
                self.assertEqual(self.primary_mask(), 1 << 11)
                # The first region move must copy implicit blanks before its
                # raw memmove, or a row moved into an unowned slot disappears.
                self.feed("\33[3;20r\33[20;1H\n")
                self.assertTrue(self.text(10).startswith("sentinel"))
                self.assertEqual(self.val("term_primary_dense"), 1)
                self.feed("\33[4;1H\33[M")
                self.assertTrue(self.text(9).startswith("sentinel"))
                epoch = self.val("term_model_generation", C.c_ulonglong)
                before = self.export_snapshot()
                for _ in range(5):
                    self.lib.term_primary_materialize()
                self.assertEqual(self.val("term_model_generation", C.c_ulonglong), epoch)
                self.assertEqual(self.export_snapshot(), before)

    def test_primary_dense_geometry_theme_alt_and_failed_import(self):
        self.lib.term_init(17, 9)
        self.feed("incoming👩🏽‍💻")
        incoming = self.export_snapshot()
        self.lib.term_init(80, 24)
        self.feed("keep")
        self.lib.term_primary_materialize()
        before = self.primary_storage_state()
        self.setval("checkpoint_import_fail", 1)
        try:
            self.assertLess(self.import_snapshot(incoming), 0)
        finally:
            self.setval("checkpoint_import_fail", 0)
        self.assertEqual(self.val("term_primary_dense"), 1)
        self.assertEqual(self.primary_storage_state(), before)
        self.assertEqual(self.import_snapshot(incoming), 0)
        self.assertEqual(self.val("term_primary_dense"), 0)
        self.assertEqual(self.lib.term_resize(18, 10), 0)
        self.assertEqual(self.val("term_primary_dense"), 1)
        self.lib.term_apply_theme(0x123456, 0x789ABC, None)
        self.feed("\33[?47hALT\33[?47l")
        self.assertEqual(self.val("term_primary_dense"), 1)
        self.assertTrue(self.text(0).startswith("incoming"))
        self.lib.term_reset()
        self.assertEqual(self.val("term_primary_dense"), 0)
        self.assertEqual(self.primary_mask(), 0)

    def primary_mask(self):
        flags = bytes((C.c_ubyte * 256).in_dll(self.lib, "term_primary_rows"))
        self.assertTrue(all(value in (0, 1) for value in flags))
        return sum(1 << row for row, value in enumerate(flags) if value)

    def primary_read(self, y):
        self.lib.term_row_read.argtypes = [C.c_uint]
        self.lib.term_row_read.restype = C.c_void_p
        return C.string_at(self.lib.term_row_read(y), self.val("term_cols") * 24)

    def primary_storage_state(self):
        cols, rows = self.val("term_cols"), self.val("term_rows")
        return (self.primary_mask(),
                bytes((C.c_ubyte * (cols * 24)).in_dll(self.lib, "term_primary_blank")),
                self.val("term_storage", C.c_void_p),
                self.val("term_model_generation", C.c_ulonglong),
                cols, rows, self.val("term_default_fg"), self.val("term_default_bg"),
                tuple(self.primary_read(y) for y in range(rows)))

    def test_primary_sparse_initial_rows_readers_and_frame_import(self):
        # A fresh image avoids an earlier test's resident allocation/reflow.
        original = self.lib
        with tempfile.NamedTemporaryFile(dir=self.temp.name, suffix=".so") as copy:
            copy.write((pathlib.Path(self.temp.name) / "model.so").read_bytes())
            copy.flush()
            fresh = C.CDLL(copy.name)
        for name in ("term_frame_export", "term_frame_import", "term_checkpoint_export"):
            getattr(fresh, name).argtypes = [C.c_int]
            getattr(fresh, name).restype = C.c_long
        fresh.term_apply_theme.argtypes = [C.c_uint, C.c_uint, C.c_void_p]
        self.lib = fresh
        try:
            self.assertEqual(fresh.term_init(80, 24), 0)
            self.assertEqual(self.primary_mask(), 0)
            self.feed("one\r\ntwo\r\nthree")
            self.assertEqual(self.primary_mask(), 7)
            before = self.screen_residency()
            page = os.sysconf("SC_PAGESIZE")
            # Exclude the page shared with the unchanged alternate allocation.
            self.assertFalse(any(before[(3 * 80 * 24 + page - 1) // page:(80 * 24 * 24) // page]))
            epoch = self.val("term_model_generation", C.c_ulonglong)
            for y in range(24):
                self.primary_read(y)
            self.lib.term_cluster_collect()
            frame = self.export_snapshot(True)
            self.export_snapshot()
            self.assertEqual(self.primary_mask(), 7)
            self.assertEqual(self.screen_residency(), before)
            self.assertEqual(self.val("term_model_generation", C.c_ulonglong), epoch)
            fresh.term_apply_theme(0x123456, 0x654321, None)
            blank = struct.pack("<5IHBB", 32, 0, 0, 0x123456, 0x654321, 0, 1, 19)
            self.assertEqual(self.primary_read(20), blank * 80)
            self.assertEqual(self.primary_mask(), 7)
            self.assertEqual(self.screen_residency(), before)
            self.assertEqual(self.import_snapshot(frame, True), 0)
            self.assertEqual(self.primary_mask(), 7)
            imported = self.screen_residency()
            self.assertEqual(sum(imported), (3 * 80 * 24 + page - 1) // page)
            self.assertEqual(self.export_snapshot(True), frame)
            self.assertEqual(self.screen_residency(), imported)
            # Default erases must retain sparse backing and normal metadata.
            self.feed("\33[20;1H\33[2K")
            self.assertEqual(self.primary_mask(), 7)
        finally:
            self.lib = original

    def test_primary_sparse_first_write_and_exact_blank_provenance(self):
        self.lib.term_init(80, 24)
        default = self.val("term_default_fg"), self.val("term_default_bg")
        blank = struct.pack("<5IHBB", 32, 0, 0, *default, 0, 1, 19)
        self.feed("\33[18;9H\33[38;2;1;2;3;48;2;4;5;6mX")
        row = self.primary_read(17)
        self.assertEqual(row[:8 * 24], blank * 8)
        self.assertEqual(row[9 * 24:], blank * 71)
        self.assertEqual(struct.unpack("<5IHBB", row[8 * 24:9 * 24])[3:5], (0x010203, 0x040506))
        self.assertEqual(self.primary_mask(), 1 << 17)
        # A legal all-zero wide tail remains a tail, never an implicit blank.
        self.feed("\33[21;1H\33[38;2;0;0;0;48;2;0;0;0m界")
        self.assertEqual(self.primary_read(20)[24:48], bytes(24))
        # Literal RGB equal to the theme must retain source=literal on import.
        fg, bg = default
        self.feed(f"\33[23;1H\33[38;2;{fg >> 16};{fg >> 8 & 255};{fg & 255};"
                  f"48;2;{bg >> 16};{bg >> 8 & 255};{bg & 255}m\33[2K")
        expected = tuple(self.primary_read(y) for y in range(24))
        frame = self.export_snapshot(True)
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertEqual(self.primary_mask(), (1 << 17) | (1 << 20) | (1 << 22))
        self.assertEqual(tuple(self.primary_read(y) for y in range(24)), expected)
        self.assertEqual(self.export_snapshot(True), frame)

    def test_primary_sparse_import_failure_keeps_owner_and_template(self):
        old_colors = self.val("term_default_fg"), self.val("term_default_bg")
        try:
            self.lib.term_init(80, 24)
            self.lib.term_apply_theme(0x112233, 0x445566, None)
            self.feed("first\r\nsecond\r\nthird")
            first = self.export_snapshot(True)
            self.lib.term_init(17, 9)
            self.lib.term_apply_theme(0x778899, 0xAABBCC, None)
            self.feed("next")
            second = self.export_snapshot()
            self.assertEqual(self.import_snapshot(first, True), 0)
            self.assertEqual(self.primary_mask(), 7)
            expected = self.primary_storage_state()
            self.setval("checkpoint_import_fail", 1)
            self.assertLess(self.import_snapshot(second), 0)
            self.setval("checkpoint_import_fail", 0)
            self.assertEqual(self.primary_storage_state(), expected)
            corrupt = bytearray(first)
            corrupt[88] ^= 1
            for data, frame in ((corrupt, True), (second[:-13], False)):
                self.assertLess(self.import_snapshot(data, frame), 0)
                self.assertEqual(self.primary_storage_state(), expected)
            self.assertEqual(self.import_snapshot(second), 0)
            self.assertEqual(self.primary_mask(), 1)
            blank = struct.pack("<5IHBB", 32, 0, 0, 0x778899, 0xAABBCC, 0, 1, 19)
            self.assertEqual(self.primary_read(8), blank * 17)
            expected = self.primary_storage_state()
            self.assertLess(self.import_snapshot(corrupt, True), 0)
            self.assertEqual(self.primary_storage_state(), expected)
            self.assertEqual(self.export_snapshot(), second)
        finally:
            self.setval("checkpoint_import_fail", 0)
            self.lib.term_apply_theme(*old_colors, None)



    def test_worker_initial_blank_advice_keeps_both_screen_capacity(self):
        page = os.sysconf("SC_PAGESIZE")
        for columns, rows in ((1, 1), (7, 3), (80, 24), (512, 256)):
            with self.subTest(geometry=(columns, rows)):
                self.assertEqual(self.lib.term_init(columns, rows), 0)
                self.assertEqual(self.primary_mask(), 0)
                # The actual worker calls this after its first theme, before
                # any PTY input. Its second attach theme must stay sparse too.
                self.lib.term_apply_theme(0x123456, 0x789ABC, None)
                full = self.export_snapshot()
                frame = self.export_snapshot(True)
                base = self.val("term_storage", C.c_void_p)
                size = self.val("term_screen_bytes", C.c_size_t)
                epoch = self.val("term_model_generation", C.c_ulonglong)
                self.assertEqual(self.lib.term_defer_initial_alternate(), 0)
                self.assertEqual(self.val("term_storage", C.c_void_p), base)
                self.assertEqual(size, columns * rows * 24)
                self.assertEqual(len(self.screen_residency()), (2 * size + page - 1) // page)
                self.assertFalse(any(self.screen_residency()))
                self.assertEqual(self.val("term_lazy_screen"), 2)
                self.assertEqual(self.val("term_lazy_colors", C.c_ulonglong), 0x789ABC00123456)
                self.assertEqual(self.val("term_model_generation", C.c_ulonglong), epoch)
                self.assertEqual(self.export_snapshot(True), frame)
                self.lib.term_cluster_collect()
                self.assertEqual(self.lib.term_resize(columns, rows), 0)
                self.assertFalse(any(self.screen_residency()))
                self.lib.term_apply_theme(0x123456, 0x789ABC, None)
                self.assertEqual(self.val("term_lazy_screen"), 2)
                self.assertFalse(any(self.screen_residency()))
                self.assertEqual(self.export_snapshot(), full)

    def test_worker_initial_advice_guards_and_real_failure(self):
        self.lib.term_init(80, 24)
        self.feed("primary")
        before = self.primary_storage_state(), self.screen_residency(), self.export_snapshot(True)
        self.lib.term_defer_initial_alternate()
        self.assertEqual(self.val("term_lazy_screen"), 0)
        self.assertEqual((self.primary_storage_state(), self.screen_residency(),
                          self.export_snapshot(True)), before)
        self.lib.term_init(80, 24)
        self.feed("\33[?47hALT")
        before = self.export_snapshot(True), self.screen_residency()
        self.lib.term_defer_initial_alternate()
        self.assertEqual((self.export_snapshot(True), self.screen_residency()), before)
        self.assertEqual(self.val("term_lazy_screen"), 0)
        self.lib.term_init(80, 24)
        expected = self.export_snapshot()
        base = self.val("term_storage", C.c_void_p)
        length = self.val("term_screen_bytes", C.c_size_t) * 2
        libc = C.CDLL(None, use_errno=True)
        for name in ("mlock", "munlock"):
            getattr(libc, name).argtypes = [C.c_void_p, C.c_size_t]
            getattr(libc, name).restype = C.c_int
        # Linux rejects MADV_DONTNEED on VM_LOCKED ranges. Exercise the real
        # production syscall's failure without rewriting any assembly.
        if libc.mlock(base, length):
            self.skipTest(f"mlock unavailable for advice failure injection: errno {C.get_errno()}")
        try:
            before = self.screen_residency()
            self.assertEqual(self.lib.term_defer_initial_alternate(), 0)
            self.assertEqual(self.screen_residency(), before)
            self.assertEqual(self.val("term_lazy_screen"), 2)
        finally:
            self.assertEqual(libc.munlock(base, length), 0)
        self.assertEqual(self.export_snapshot(), expected)

    def test_worker_deferred_theme_alt_resize_and_reset_match_eager(self):
        self.lib.term_init(80, 24)
        self.lib.term_apply_theme(0x102030, 0x405060, None)
        canonical = self.export_snapshot()
        palette = (C.c_uint * 16)(*(0x10203 * index for index in range(16)))
        scenarios = (
            ("write",), ("write", "theme"), ("theme", "write", "theme"),
            ("write", "alt47", "theme", "main47"),
            ("theme", "alt1047", "write", "main1047"),
            ("write", "alt1049", "theme", "write", "main1049"),
            ("write", "resize", "theme"), ("write", "reset", "theme"),
        )
        for operations in scenarios:
            with self.subTest(operations=operations):
                results = []
                for defer in (False, True):
                    self.assertEqual(self.import_snapshot(canonical), 0)
                    if defer:
                        self.lib.term_defer_initial_alternate()
                        self.assertFalse(any(self.screen_residency()))
                    for operation in operations:
                        if operation == "write":
                            self.feed("text\r\n\33[38;2;1;2;3m👩🏽‍💻\33]8;;https://example.test\33\\L\33]8;;\33\\")
                        elif operation == "theme":
                            self.lib.term_apply_theme(0xA1B2C3, 0xD4E5F6, palette)
                        elif operation == "resize":
                            self.assertEqual(self.lib.term_resize(79, 23), 0)
                        elif operation == "reset":
                            self.lib.term_reset()
                        elif operation.startswith("alt"):
                            self.feed("\33[?" + operation[3:] + "h")
                        elif operation.startswith("main"):
                            self.feed("\33[?" + operation[4:] + "l")
                    self.lib.term_cluster_collect()
                    results.append((self.export_snapshot(True), self.export_snapshot()))
                self.assertEqual(*results)

    def test_worker_deferred_failed_import_keeps_primary_and_lazy_state(self):
        self.lib.term_init(17, 9)
        self.feed("incoming👩🏽‍💻")
        incoming = self.export_snapshot()
        self.lib.term_init(80, 24)
        self.lib.term_apply_theme(0x778899, 0xAABBCC, None)
        self.lib.term_defer_initial_alternate()
        before = (self.primary_storage_state(), self.screen_residency(),
                  self.val("term_lazy_screen"), self.val("term_lazy_colors", C.c_ulonglong))
        self.setval("checkpoint_import_fail", 1)
        try:
            self.assertLess(self.import_snapshot(incoming), 0)
        finally:
            self.setval("checkpoint_import_fail", 0)
        self.assertEqual((self.primary_storage_state(), self.screen_residency(),
                          self.val("term_lazy_screen"), self.val("term_lazy_colors", C.c_ulonglong)), before)

    def test_wrap_reset_and_clamped_word_updates_cover_both_planes(self):
        wraps = (C.c_uint16 * 512).in_dll(self.lib, "term_screen_wraps")
        self.lib.term_set_row_wrap.argtypes = [C.c_uint, C.c_uint]
        for cols in (1, 80, 512):
            self.assertEqual(self.lib.term_init(cols, 256), 0)
            for i in range(512):
                wraps[i] = (i * 129 + 1) & 65535
            # Only the complete 1024-byte table belongs to reset. Preserve the
            # immediately following reflow scratch while checking the boundary.
            end = C.addressof(wraps) + 1024
            outside = C.string_at(end, 16)
            canary = bytes(range(201, 217))
            try:
                C.memmove(end, canary, len(canary))
                self.lib.term_reflow_reset()
                self.assertEqual(bytes(wraps), bytes(1024))
                self.assertEqual(C.string_at(end, len(canary)), canary)
            finally:
                C.memmove(end, outside, len(outside))
            for side in (0, 1):
                self.feed("\33[?47h" if side else "\33[?47l")
                for row in (0, 255):
                    for width in (0, cols, cols, 0, cols + 1, 0xffffffff):
                        expected = list(wraps)
                        expected[side * 256 + row] = width if width <= cols else 0
                        self.lib.term_set_row_wrap(row, width)
                        self.assertEqual(list(wraps), expected)
                before = bytes(wraps)
                for row in (256, 0xffffffff):
                    self.lib.term_set_row_wrap(row, cols)
                    self.assertEqual(bytes(wraps), before)

    def test_wrap_import_full_range_zero_transition_and_failed_atomicity(self):
        self.assertEqual(self.lib.term_init(80, 24), 0)
        self.feed("retained model\r\nsecond line")
        wraps = (C.c_uint16 * 512).in_dll(self.lib, "term_screen_wraps")
        expected = struct.pack("<512H", *(random.Random(8191 + i).randrange(81)
                                          for i in range(512)))
        C.memmove(C.addressof(wraps), expected, len(expected))
        snapshot = self.export_snapshot()
        self.assertEqual(snapshot.count(expected), 1)
        position = snapshot.index(expected)
        self.lib.term_reflow_reset()
        self.assertEqual(self.import_snapshot(snapshot), 0)
        self.assertEqual(bytes(wraps), expected)
        self.assertEqual(self.export_snapshot(), snapshot)
        bad = bytearray(snapshot)
        struct.pack_into("<H", bad, position, 81)
        self.assertLess(self.import_snapshot(self.snapshot_rehash(bad)), 0)
        self.assertEqual(self.export_snapshot(), snapshot)
        self.setval("checkpoint_import_fail", 1)
        try:
            self.assertLess(self.import_snapshot(snapshot), 0)
        finally:
            self.setval("checkpoint_import_fail", 0)
        self.assertEqual(self.export_snapshot(), snapshot)
        frame = self.export_snapshot(True)
        self.lib.term_reflow_reset()
        self.assertEqual(self.import_snapshot(frame, True), 0)
        self.assertTrue(any(wraps))
        self.lib.term_reflow_reset()
        zero = self.export_snapshot(True)
        wraps[0] = wraps[511] = 80
        self.assertEqual(self.import_snapshot(zero, True), 0)
        self.assertEqual(bytes(wraps), bytes(1024))
        before = self.export_snapshot()
        self.assertLess(self.import_snapshot(zero[:-1], True), 0)
        self.assertEqual(self.export_snapshot(), before)

    def test_plain_wrap_lifecycle_does_not_privately_write_zero_page(self):
        page = os.sysconf("SC_PAGE_SIZE")
        if page != 4096:
            self.skipTest("page ownership fixture uses Linux x86-64 4 KiB pages")
        try:
            pagemap = open("/proc/self/pagemap", "rb", buffering=0)
        except (FileNotFoundError, PermissionError) as error:
            self.skipTest(f"page ownership counters unavailable: {error}")
        self.addCleanup(pagemap.close)
        with tempfile.TemporaryDirectory(prefix="ztty-wrap-owned-") as temporary:
            work = pathlib.Path(temporary)
            adapter = work / "adapter.c"
            adapter.write_text(ADAPTER)
            objects = []
            for name in ("terminal", "text_protocol", "grapheme", "reflow", "checkpoint"):
                obj = work / (name + ".o")
                subprocess.run(["as", "--fatal-warnings", "-I" + str(ROOT / "include"),
                                str(ROOT / "src" / (name + ".s")), "-o", str(obj)], check=True)
                objects.append(str(obj))
            # Isolate the unchanged real reflow BSS input only in this test.
            # Production placement and capacities are deliberately untouched.
            linker = work / "wrap-page.ld"
            linker.write_text("SECTIONS { .wrap_probe ALIGN(4096) (NOLOAD) : { "
                              "*reflow.o(.bss) . = ALIGN(4096); } } INSERT BEFORE .bss;\n")
            library = work / "model.so"
            subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic", "-Wl,-z,noexecstack",
                            "-Wl,-T," + str(linker), *objects, str(adapter),
                            "-o", str(library)], check=True)
            fresh = C.CDLL(str(library))
            wraps = (C.c_uint16 * 512).in_dll(fresh, "term_screen_wraps")
            address = C.addressof(wraps)
            self.assertEqual(address % page, 0)
            fresh.term_feed.argtypes = [C.c_void_p, C.c_size_t]
            fresh.term_frame_import.argtypes = [C.c_int]
            fresh.term_frame_import.restype = C.c_long

            def exclusive():
                raw = os.pread(pagemap.fileno(), 8, address // page * 8)
                self.assertEqual(len(raw), 8)
                return bool(struct.unpack("<Q", raw)[0] & (1 << 56))

            self.assertFalse(exclusive())
            self.assertEqual(fresh.term_init(80, 24), 0)
            self.assertFalse(exclusive())
            payload = b"\33[2J\33[Hplain line\r\nsecond line\r\n"
            for _ in range(3):
                fresh.term_feed(payload, len(payload))
                self.assertEqual(bytes(wraps), bytes(1024))
                self.assertFalse(exclusive())
            self.assertEqual(self.lib.term_init(80, 24), 0)
            self.feed(payload)
            frame = self.export_snapshot(True)
            for _ in range(3):
                with tempfile.TemporaryFile() as file:
                    file.write(frame); file.flush(); file.seek(0)
                    self.assertEqual(fresh.term_frame_import(file.fileno()), 0)
                self.assertEqual(bytes(wraps), bytes(1024))
                self.assertFalse(exclusive())
            fresh.term_reset()
            self.assertFalse(exclusive())
            fresh.term_feed(b"X" * 81, 81)
            self.assertTrue(any(wraps))
            self.assertTrue(exclusive())
            fresh.term_reflow_reset()
            self.assertEqual(bytes(wraps), bytes(1024))
            # This is store avoidance, never runtime reclamation of a used page.
            self.assertTrue(exclusive())

if __name__ == "__main__":
    unittest.main()
