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
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADAPTER = r"""
#include <stddef.h>
#include <stdint.h>
#include <unistd.h>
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
                   ("terminal", "text_protocol", "grapheme", "reflow", "checkpoint")]
        sources = [str(source) for source in sources if source.exists()]
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic", "-Wa,-I" + str(ROOT / "include"),
                        *sources, str(path / "adapter.c"), "-o", str(path / "model.so")], check=True)
        cls.lib = C.CDLL(str(path / "model.so"))
        cls.lib.term_row.argtypes = [C.c_int]
        cls.lib.term_row.restype = C.c_void_p
        cls.lib.term_view_row.argtypes = [C.c_int]
        cls.lib.term_view_row.restype = C.c_void_p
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
        self.assertEqual(self.replies(), b"\33]4;1;rgb:cdcd/3131/3131\7\33]4;255;rgb:eeee/eeee/eeee\7"
                         b"\33]10;rgb:e1e1/e7e7/f0f0\33\\\33]11;rgb:1616/1a1a/2323\33\\")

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
        self.assertEqual([self.cell(i)[3] for i in range(3)], [0x0c2238, 0xcd3131, 0xe1e7f0])
        self.assertEqual(self.cell(2)[5] & 511, 0)
        self.feed(b"\33[=8;2u\33[=1u")
        self.assertEqual(self.val("term_keyboard_flags"), 1)
        self.feed(b"\33[2;4r\33[r\33[;H")
        self.assertEqual((self.val("term_top"), self.val("term_bottom")), (0, 3))
        self.assertEqual((self.val("term_cursor_x"), self.val("term_cursor_y")), (0, 0))

    def test_combining_update_preserves_style_and_destructive_wrap_rules(self):
        self.lib.term_init(4, 3)
        self.feed("abcdefgh\33[1;4Hd\u0301")
        self.assertEqual(self.cluster(3), "d\u0301")
        self.assertEqual(self.lib.term_row_wrap_columns(0), 0)
        self.lib.term_init(20, 4)
        self.feed("\33[1;31me\33[0m\u0301\u0308X")
        self.assertEqual(self.cluster(0), "e\u0301\u0308")
        self.assertEqual((self.cell(0)[3], self.cell(0)[5] & 511), (0xcd3131, 1))
        self.assertEqual((self.cell(1)[3], self.cell(1)[5] & 511), (0xe1e7f0, 0))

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
        self.assertEqual(self.cell(0)[3], 0xCD3131)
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


if __name__ == "__main__":
    unittest.main()
