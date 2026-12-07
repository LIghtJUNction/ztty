#!/usr/bin/env python3
"""Strict native COMPOUND_TEXT decoding, codec/Xlib oracles and guard pages.

Python codecs, ctypes libX11 and libc mmap are test oracles only. The module
under test is assembled directly and has no external/runtime-library symbols.
"""
import ctypes as C
import locale
import os
from pathlib import Path
import random
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
DEPS = ROOT / Path(os.environ.get("ZTTY_DEPS_DIR", ".asmr"))
ISO_FINALS = {1: "A", 2: "B", 3: "C", 4: "D", 5: "L", 6: "G", 7: "F", 8: "H",
              9: "M", 10: "V", 11: "T", 13: "Y", 14: "_", 15: "b", 16: "f"}
MULTIBYTE = (("gb2312", "gb2312", b""), ("jis0208", "euc_jp", b""),
             ("ksc5601", "cp949", b""), ("jis0212", "euc_jp", b"\x8f"))
from types import SimpleNamespace
DATA=SimpleNamespace(ISO_FINALS=ISO_FINALS, MULTIBYTE=MULTIBYTE)


def segment(text, width=0, name=b"utf-8"):
    body = name + b"\2" + text
    assert len(body) <= 16383
    return b"\33%/" + bytes([48 + width, 128 + (len(body) >> 7), 128 + (len(body) & 127)]) + body


class CompoundText(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-compound-text-")
        path = Path(cls.temp.name)
        archive = DEPS / "lib/libcompound-text.a"
        subprocess.run(["ld", "-shared", "-Bsymbolic", "--whole-archive", str(archive), "--no-whole-archive",
                        "-o", str(path / "ct.so")], check=True)
        assert not any(" U " in line for line in subprocess.check_output(["nm", "-u", str(archive)], text=True).splitlines())
        cls.lib = C.CDLL(str(path / "ct.so"))
        cls.convert_native = cls.lib.ct_utf8
        cls.convert_native.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p, C.c_size_t]
        cls.convert_native.restype = C.c_long

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def convert(self, data, capacity=None):
        capacity = min(1048576, len(data) * 4 + 400) if capacity is None else capacity
        original = b"\xa5" * (capacity + 16)
        output = C.create_string_buffer(original, len(original))
        source = C.create_string_buffer(data)
        result = self.convert_native(source, len(data), output, capacity)
        if result < 0:
            self.assertEqual(output.raw, original, "failed conversion changed destination")
            return result
        self.assertLessEqual(result, capacity)
        self.assertEqual(output.raw[result:], original[result:], "conversion over-stored")
        value = output.raw[:result]
        value.decode("utf-8")
        return value

    def test_default_latin1_and_control_domain(self):
        raw = bytes(range(32, 127)) + b"\t\n" + bytes(range(160, 256))
        self.assertEqual(self.convert(raw), raw.decode("latin1").encode())
        self.assertEqual(self.convert(b""), b"")
        for byte in list(range(0, 9)) + [11, 12, 13, 26, 28, 127, 128, 159]:
            self.assertEqual(self.convert(b"prefix" + bytes([byte])), -84)

    def test_all_registered_iso8859_rows(self):
        count = 0
        for number, final in DATA.ISO_FINALS.items():
            codec = f"iso8859_{number}"
            for byte in range(160, 256):
                source = b"\33-" + final.encode() + bytes([byte])
                try:
                    expected = bytes([byte]).decode(codec).encode()
                except UnicodeDecodeError:
                    expected = -84
                self.assertEqual(self.convert(source, 4), expected, (number, byte))
                count += 1
        self.assertEqual(count, 1440)

    def test_jis_roman_and_katakana_both_sides(self):
        self.assertEqual(self.convert(b"\33(JA\\~\33(B\\~"), "A¥‾\\~".encode())
        for high, designation in [(0, b"\33(I"), (128, b"\33)I")]:
            raw = bytes(range(33 + high, 96 + high))
            self.assertEqual(self.convert(designation + raw), "".join(map(chr, range(0xff61, 0xffa0))).encode())
            self.assertEqual(self.convert(designation + bytes([96 + high])), -84)

    def test_complete_cjk_mappings_gl_and_gr(self):
        assigned = 0
        for index, (_, codec, prefix) in enumerate(DATA.MULTIBYTE):
            for row in range(33, 127):
                for column in range(33, 127):
                    raw = prefix + bytes([row | 128, column | 128])
                    try:
                        text = raw.decode(codec)
                    except UnicodeDecodeError:
                        expected = -84
                    else:
                        expected = text.encode()
                        assigned += 1
                    for high, side in [(0, b"("), (128, b")")]:
                        source = b"\33$" + side + bytes([65 + index, row | high, column | high])
                        self.assertEqual(self.convert(source, 4), expected, (index, row, column, high))
        self.assertGreater(assigned, 28000)
        # GL and GR remain independent; bytes in the other half still use its
        # preceding designation, while mixed halves inside one pair are invalid.
        self.assertEqual(self.convert(b"\33$(B\xa1\xa1"), "¡¡".encode())
        self.assertEqual(self.convert(b"\33$)B!!"), b"!!")
        for source in (b"\33$(B ", b"\33$(B! ", b"\33$(B!\xa1", b"\33$)B\xa1!", b"\33$(B!"):
            self.assertEqual(self.convert(source), -84)

    def test_utf8_mode_switches_and_restores_iso_sets(self):
        source = b"\33-L\xd0\33%G" + "😀é中文\0\u009b".encode() + b"\33%@\xd0\33(Bx"
        self.assertEqual(self.convert(source), "а😀é中文\0\u009bаx".encode())
        self.assertEqual(self.convert(b"\33%Gx\33(BY\xe9"), "xYé".encode())
        points = [0, 1, 7, 9, 10, 31, 127, 128, 0x7ff, 0x800, 0xd7ff,
                  0xe000, 0xffff, 0x10000, 0x10ffff]
        text = "".join(map(chr, points)).encode()
        self.assertEqual(self.convert(b"\33%G" + text + b"\33%@"), text)

    def test_utf8_malformed_is_atomic(self):
        for raw in (b"\x80", b"\xc0\x80", b"\xc1\xbf", b"\xc2", b"\xc2A", b"\xe0\x80\x80",
                    b"\xed\xa0\x80", b"\xed\xbf\xbf", b"\xf0\x80\x80\x80", b"\xf4\x90\x80\x80",
                    b"\xf5\x80\x80\x80", b"\xff", b"\xe2\x82", b"\xf0\x9f\x98"):
            self.assertEqual(self.convert(b"valid-prefix\33%G" + raw), -84, raw)
            self.assertEqual(self.convert(segment(b"valid-prefix" + raw)), -84, raw)

    def test_extended_utf8_segments_variable_and_fixed_widths(self):
        text = "中文😀é\0\33\u009b".encode()
        for name in (b"utf-8", b"UTF-8", b"utf8", b"UTF8_STRING"):
            self.assertEqual(self.convert(b"A" + segment(text, name=name) + b"\xe9"), b"A" + text + "é".encode())
        for width, text in [(1, "ab"), (2, "éå"), (3, "中文"), (4, "😀🙂")]:
            self.assertEqual(self.convert(segment(text.encode(), width)), text.encode())
            self.assertEqual(self.convert(segment(text.encode(), width % 4 + 1)), -84)
        self.assertEqual(self.convert(segment(b"")), b"")
        maximum = b"x" * (16383 - 6)
        self.assertEqual(self.convert(segment(maximum)), maximum)

    def test_extended_lengths_unknown_sets_and_versions(self):
        self.assertEqual(self.convert(segment(b"bytes", name=b"unsupported")), -95)
        self.assertEqual(self.convert(b"\33-A\xe9\33$)Z"), -95)
        for source in (b"\33", b"\33(", b"\33$", b"\33$(", b"\33%", b"\33%/",
                       b"\33%/0\x80", b"\33%/0\0\x87utf-8\2x", b"\33%/0\x80\x87utf-8\2",
                       b"\33%/0\x80\x87utf-8xx", segment(b"x", name=b"bad*name")):
            self.assertLess(self.convert(b"prefix" + source), 0, source)
        self.assertEqual(self.convert(b"\33# 1text"), b"text")
        self.assertEqual(self.convert(b"\33#!1text"), -95)
        self.assertEqual(self.convert(b"\33#!0A\33(ZZ" + segment(b"ignored", name=b"unknown")), b"AZ")
        self.assertEqual(self.convert(b"\33#!0\33%/5\x80\x83\0\xff\x1bX"), b"X")

    def test_direction_nesting_translates_to_scoped_unicode_controls(self):
        self.assertEqual(self.convert(b"\x9b1]a\x9b2]b\x9b]c\x9b]"), "\u202aa\u202bb\u202cc\u202c".encode())
        self.assertEqual(self.convert(b"\x9b2]abc"), "\u202babc\u202c".encode())
        self.assertEqual(self.convert(b"\x9b1]" * 125 + b"x"), ("\u202a" * 125 + "x" + "\u202c" * 125).encode())
        self.assertEqual(self.convert(b"\x9b1]" * 126 + b"x"), -7)
        for source in (b"x\x9b1]a", b"\x9b]", b"\x9b1]a\x9b]b"):
            self.assertEqual(self.convert(source), -84)

    def test_capacity_overlap_and_pointer_arithmetic(self):
        source = b"hello\xe9\33%G" + "😀".encode()
        expected = "helloé😀".encode()
        for capacity in range(len(expected)):
            self.assertEqual(self.convert(source, capacity), -28)
        self.assertEqual(self.convert(source, len(expected)), expected)
        buf = C.create_string_buffer(b"abcdefgh" * 8)
        original = buf.raw
        self.assertEqual(self.convert_native(buf, 8, C.addressof(buf) + 4, 16), -22)
        self.assertEqual(self.convert_native(C.addressof(buf) + 4, 8, buf, 16), -22)
        self.assertEqual(buf.raw, original)
        self.assertEqual(self.convert_native(buf, 262145, buf, 16), -7)
        self.assertEqual(self.convert_native(buf, 8, None, 1), -22)
        self.assertEqual(self.convert_native(None, 8, buf, 16), -22)
        self.assertEqual(self.convert_native(C.c_void_p(-2), 4, buf, 16), -22)
        self.assertEqual(self.convert_native(buf, 4, C.c_void_p(-2), 4), -22)
        self.assertEqual(self.convert_native(None, 0, None, 0), 0)

    def test_guard_pages_and_exact_output_boundary(self):
        pid = os.fork()
        if pid == 0:
            try:
                libc = C.CDLL(None)
                libc.mmap.argtypes = [C.c_void_p, C.c_size_t, C.c_int, C.c_int, C.c_int, C.c_long]
                libc.mmap.restype = C.c_void_p
                libc.mprotect.argtypes = [C.c_void_p, C.c_size_t, C.c_int]
                page = os.sysconf("SC_PAGE_SIZE")
                source = libc.mmap(None, page * 2, 3, 0x22, -1, 0)
                target = libc.mmap(None, page * 2, 3, 0x22, -1, 0)
                assert source not in (None, C.c_void_p(-1).value) and target not in (None, C.c_void_p(-1).value)
                assert libc.mprotect(source + page, page, 0) == 0
                assert libc.mprotect(target + page, page, 0) == 0
                for raw in (b"\xe9", b"\33%G" + "😀".encode(), b"\33$(B" + "日".encode("euc_jp").translate(bytes.maketrans(bytes(range(128,256)),bytes(range(128))))):
                    expected = self.convert(raw)
                    pointer = source + page - len(raw)
                    C.memmove(pointer, raw, len(raw))
                    out = target + page - len(expected)
                    assert self.convert_native(pointer, len(raw), out, len(expected)) == len(expected)
                    assert C.string_at(out, len(expected)) == expected
                C.memmove(source + page - 1, b"\33", 1)
                assert self.convert_native(source + page - 1, 1, target, 16) < 0
                os._exit(0)
            except BaseException:
                os._exit(1)
        _, status = os.waitpid(pid, 0)
        self.assertEqual(status, 0, f"guard-page child status {status}")

    def test_real_xlib_multilingual_roundtrip_and_codec_oracle(self):
        locale.setlocale(locale.LC_CTYPE, "C.UTF-8")
        try:
            xlib = C.CDLL("libX11.so.6")
        except OSError:
            self.skipTest("test oracle libX11.so.6 unavailable")
        xlib._XlcCurrentLC.restype = C.c_void_p
        loc = xlib._XlcCurrentLC()
        self.assertTrue(loc)
        xlib._XlcOpenConverter.argtypes = [C.c_void_p, C.c_char_p, C.c_void_p, C.c_char_p]
        xlib._XlcOpenConverter.restype = C.c_void_p
        xlib._XlcCloseConverter.argtypes = [C.c_void_p]
        xlib._XlcConvert.argtypes = [C.c_void_p, C.POINTER(C.c_void_p), C.POINTER(C.c_int),
                                   C.POINTER(C.c_void_p), C.POINTER(C.c_int), C.c_void_p, C.c_int]
        def oracle(data, encode=False):
            a, b = (b"utf8String", b"compoundText") if encode else (b"compoundText", b"utf8String")
            converter = xlib._XlcOpenConverter(loc, a, loc, b)
            self.assertTrue(converter)
            source = C.create_string_buffer(data)
            output = C.create_string_buffer(len(data) * 8 + 1024)
            src = C.c_void_p(C.addressof(source)); dst = C.c_void_p(C.addressof(output))
            left = C.c_int(len(data)); room = C.c_int(len(output))
            try:
                result = xlib._XlcConvert(converter, C.byref(src), C.byref(left), C.byref(dst), C.byref(room), None, 0)
            finally:
                xlib._XlcCloseConverter(converter)
            self.assertEqual((result, left.value), (0, 0), repr(data[:40]))
            return output.raw[:len(output) - room.value]
        for text in ("hello é 中文 日本語 한국어 😀", "×€Łабגαالعربية", "日本語とカタカナ、中文测试。",
                     "한글 조합 테스트", "नमस्ते สวัสดี 👩🏽‍💻", "Straße Ελληνικά 한국어 中文\n"):
            wire = oracle(text.encode(), True)
            self.assertEqual(self.convert(wire), text.encode())
        # Whole encoded repertoires independently exercise Xlib's mapping and
        # the assembly row-compaction lookup; neither is used by production.
        for index, (_, codec, prefix) in enumerate(DATA.MULTIBYTE):
            pairs = []
            for a in range(161, 255):
                for b in range(161, 255):
                    try:
                        (prefix + bytes([a, b])).decode(codec)
                    except UnicodeDecodeError:
                        continue
                    # Python includes the two KS X1001:1998 additions, euro
                    # and registered-sign. Older Xlib KSC5601.1987 converters
                    # reject them; the exhaustive codec test above verifies
                    # their modern mappings independently.
                    if index == 2 and a == 0xa2 and b in (0xe6, 0xe7):
                        continue
                    pairs.append(bytes([a & 127, b & 127]))
            # Xlib's private converter uses a bounded intermediate staging
            # buffer. Re-designate every batch and still check every mapping.
            for start in range(0, len(pairs), 1024):
                raw = b"\33$(" + bytes([65 + index]) + b"".join(pairs[start:start + 1024])
                self.assertEqual(self.convert(raw), oracle(raw), (codec, start))

    def test_random_malformed_inputs_are_bounded_and_atomic(self):
        rng = random.Random(0xc07e)
        for _ in range(1200):
            raw = rng.randbytes(rng.randrange(81))
            result = self.convert(raw)
            if isinstance(result, bytes):
                self.assertEqual(self.convert(raw, len(result)), result)
                if result:
                    self.assertEqual(self.convert(raw, len(result) - 1), -28)


if __name__ == "__main__":
    unittest.main()
