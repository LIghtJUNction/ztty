#!/usr/bin/env python3
"""Standalone layout checks against generated fonts and an independent oracle.

FontTools and HarfBuzz are used only by this test process. The production
executable reads OpenType tables and performs every shaping step in assembly.
Synthetic fonts are generated in a temporary directory, never committed.
"""

import ctypes as C
import ctypes.util
import os
import pathlib
import random
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEPS = ROOT / pathlib.Path(os.environ.get("ZTTY_DEPS_DIR") or ".asmr")
sys.path.insert(0, str(ROOT / "tools"))
from asm_font_fixtures import resolve_font


class Glyph(C.Structure):
    _fields_ = [("gid", C.c_uint), ("cluster", C.c_uint),
                ("xa", C.c_int), ("ya", C.c_int),
                ("xo", C.c_int), ("yo", C.c_int)]


class HBInfo(C.Structure):
    _fields_ = [("gid", C.c_uint), ("mask", C.c_uint), ("cluster", C.c_uint),
                ("v1", C.c_uint), ("v2", C.c_uint)]


class HBPos(C.Structure):
    _fields_ = [("xa", C.c_int), ("ya", C.c_int), ("xo", C.c_int),
                ("yo", C.c_int), ("var", C.c_int)]


class Oracle:
    def __init__(self):
        name = ctypes.util.find_library("harfbuzz")
        if not name:
            raise unittest.SkipTest("HarfBuzz test oracle is unavailable")
        self.lib = h = C.CDLL(name)
        signatures = {
            "hb_blob_create": (C.c_void_p, [C.c_void_p, C.c_uint, C.c_int, C.c_void_p, C.c_void_p]),
            "hb_face_create": (C.c_void_p, [C.c_void_p, C.c_uint]),
            "hb_font_create": (C.c_void_p, [C.c_void_p]),
            "hb_ot_font_set_funcs": (None, [C.c_void_p]),
            "hb_font_set_scale": (None, [C.c_void_p, C.c_int, C.c_int]),
            "hb_font_set_ppem": (None, [C.c_void_p, C.c_uint, C.c_uint]),
            "hb_buffer_create": (C.c_void_p, []),
            "hb_buffer_add_utf8": (None, [C.c_void_p, C.c_void_p, C.c_int, C.c_uint, C.c_int]),
            "hb_language_from_string": (C.c_void_p, [C.c_char_p, C.c_int]),
            "hb_buffer_set_language": (None, [C.c_void_p, C.c_void_p]),
            "hb_buffer_guess_segment_properties": (None, [C.c_void_p]),
            "hb_shape": (None, [C.c_void_p, C.c_void_p, C.c_void_p, C.c_uint]),
            "hb_buffer_get_glyph_infos": (C.POINTER(HBInfo), [C.c_void_p, C.POINTER(C.c_uint)]),
            "hb_buffer_get_glyph_positions": (C.POINTER(HBPos), [C.c_void_p, C.POINTER(C.c_uint)]),
        }
        for name in ("buffer", "font", "face", "blob"):
            signatures["hb_" + name + "_destroy"] = (None, [C.c_void_p])
        for name, (result, arguments) in signatures.items():
            function = getattr(h, name)
            function.restype, function.argtypes = result, arguments

    def shape(self, path, text, pixels=32):
        h = self.lib
        data = pathlib.Path(path).read_bytes()
        blob = h.hb_blob_create(data, len(data), 0, None, None)
        face = h.hb_face_create(blob, 0)
        font = h.hb_font_create(face)
        h.hb_ot_font_set_funcs(font)
        h.hb_font_set_scale(font, pixels * 64, pixels * 64)
        h.hb_font_set_ppem(font, pixels, pixels)
        buffer = h.hb_buffer_create()
        data = text.encode() if isinstance(text, str) else text
        try:
            h.hb_buffer_add_utf8(buffer, data, len(data), 0, len(data))
            # font_shape uses each script's default OpenType language system.
            # Do not let the process locale select a different font LangSys:
            # Noto CJK's hang/ZHS, for example, omits the jamo form features.
            h.hb_buffer_set_language(buffer, h.hb_language_from_string(b"und", -1))
            h.hb_buffer_guess_segment_properties(buffer)
            h.hb_shape(font, buffer, None, 0)
            count = C.c_uint()
            infos = h.hb_buffer_get_glyph_infos(buffer, C.byref(count))
            positions = h.hb_buffer_get_glyph_positions(buffer, C.byref(count))
            return [(infos[i].gid, infos[i].cluster,
                     positions[i].xa, positions[i].ya, positions[i].xo, positions[i].yo)
                    for i in range(count.value)]
        finally:
            h.hb_buffer_destroy(buffer)
            h.hb_font_destroy(font)
            h.hb_face_destroy(face)
            h.hb_blob_destroy(blob)


class Shaping(unittest.TestCase):
    def test_indic_queries_ignore_unused_upper_argument_bits(self):
        script = r"""
import ctypes as C, resource, sys
resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
query = getattr(C.CDLL(sys.argv[1]), sys.argv[2])
# The assembly contract consumes EDI. Supply all 64 bits to expose callers
# whose unused high argument bits are not zero.
query.argtypes, query.restype = [C.c_uint64], C.c_uint32
scalars = [*range(256), 0x100, 0x300, 0x915, 0x6f22,
           0x1f600, 0x10ffff, 0x110000, 0xffffffff]
for cp in scalars:
    expected = query(cp)
    for high in (0x100000000, 0x8000000000000000, 0xffffffff00000000):
        actual = query(high | cp)
        assert actual == expected, (hex(cp), hex(high), actual, expected)
print(len(scalars) * 3)
"""
        child = subprocess.run([sys.executable, "-c", script,
                                str(self.directory / "layout.so"), "test_indic_properties"],
                               capture_output=True, text=True, timeout=10)
        self.assertEqual(child.returncode, 0, child.stderr)
        self.assertEqual(child.stdout.strip(), "792")

    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="ztty-layout-")
        cls.directory = pathlib.Path(cls.temporary.name)
        (cls.directory / "adapter.c").write_text(
            "void term_reply(const void*p,unsigned long n){}\nvoid term_present(void){}\n")
        names = ("grapheme", "terminal", "text_protocol", "reflow",
                 "checkpoint")
        shaper = ROOT / "src/shaping.s"
        if not shaper.exists():
            shaper = ROOT / "src/shaping.s.wip"
        bridge = cls.directory / "shaping-bridge.s"
        bridge.write_text('.include "' + str(shaper) + '"\n' + r"""
.globl test_shape_lookup_masks,test_shape_error,test_shape_build_masks
.globl test_indic_properties
.set test_indic_properties,sh_indic_properties
.set test_shape_lookup_masks,sh_lookup_masks
.set test_shape_error,sh_error
.text
test_shape_build_masks:
    mov %edi,sh_lookup_count(%rip)
    mov %esi,sh_stage(%rip)
    lea .Ltest_shape_language(%rip),%rax
    mov %rax,sh_language(%rip)
    mov %rax,sh_file_start(%rip)
    add $6,%rax
    mov %rax,sh_file_end(%rip)
    movl $100,sh_budget(%rip)
    movl $0,sh_error(%rip)
    jmp sh_build_lookups
.section .rodata
.Ltest_shape_language: .short 0,65535,0
""")
        output = cls.directory / "layout.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic",
                        "-Wa,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"), "-x", "assembler", str(bridge),
                        *(str(ROOT/"src" / (name + ".s")) for name in names),
                        "-x", "none", str(DEPS / "lib/libsfnt.a"), str(DEPS / "lib/libunicode.a"), str(DEPS / "lib/libimagecodecs.a"), "-x", "c", str(cls.directory / "adapter.c"), "-o", str(output)],
                       cwd=ROOT, check=True)
        cls.lib = C.CDLL(str(output))
        cls.lib.font_open.argtypes = [C.c_char_p, C.c_uint]
        cls.lib.font_open.restype = C.c_long
        cls.lib.font_close.argtypes = [C.c_void_p]
        cls.lib.font_shape.argtypes = [C.c_void_p, C.c_char_p, C.c_size_t,
                                      C.c_uint, C.c_void_p, C.c_size_t]
        cls.lib.font_shape.restype = C.c_long
        cls.lib.test_shape_build_masks.argtypes = [C.c_uint, C.c_uint]
        cls.lib.test_shape_build_masks.restype = None
        cls.oracle = Oracle()
        cls.fixture_number = 0

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def test_lookup_mask_clear_uses_the_current_table_count(self):
        masks = (C.c_uint32 * 4096).in_dll(self.lib, "test_shape_lookup_masks")
        address = C.addressof(masks)
        before = C.c_uint32.from_address(address - 4)
        after = C.c_uint32.from_address(address + C.sizeof(masks))
        saved = before.value, after.value
        try:
            before.value, after.value = 0x11223344, 0x55667788
            for count in (0, 1, 3, 4096, 2, 17):
                for stage in (0, 1):
                    with self.subTest(count=count, stage=stage):
                        C.memset(address, 0xa5, C.sizeof(masks))
                        self.lib.test_shape_build_masks(count, stage)
                        self.assertEqual(C.c_int.in_dll(self.lib, "test_shape_error").value, 0)
                        self.assertEqual(list(masks[:count]), [0] * count)
                        self.assertEqual(list(masks[count:]), [0xa5a5a5a5] * (4096-count))
                        self.assertEqual((before.value, after.value), (0x11223344, 0x55667788))
        finally:
            before.value, after.value = saved

    def fixture(self, features="", *, modify=None, cmap=None):
        from fontTools.fontBuilder import FontBuilder
        from fontTools.pens.ttGlyphPen import TTGlyphPen
        from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
        names = [".notdef", "space", *"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz",
                 "acute", "grave", "dotbelow", "ab", "abc", "fi", "ffi", "a.alt", "b.alt"]
        font = FontBuilder(1000, isTTF=True)
        font.setupGlyphOrder(names)
        mapping = {ord(name): name for name in names if len(name) == 1}
        mapping.update({32: "space", 0x301: "acute", 0x300: "grave", 0x323: "dotbelow"})
        if cmap:
            mapping.update(cmap)
        font.setupCharacterMap(mapping)
        font.setupGlyf({name: TTGlyphPen(None).glyph() for name in names})
        font.setupHorizontalMetrics({name: (0 if name in ("acute", "grave", "dotbelow") else 600, 0)
                                     for name in names})
        font.setupHorizontalHeader(ascent=800, descent=-200)
        font.setupOS2(sTypoAscender=800, sTypoDescender=-200, usWinAscent=800, usWinDescent=200)
        font.setupNameTable({"familyName": "ztty synthetic layout test", "styleName": "Regular"})
        font.setupPost()
        font.setupMaxp()
        if features:
            addOpenTypeFeaturesFromString(font.font, "languagesystem DFLT dflt;\n" + features)
        if modify:
            modify(font.font)
        type(self).fixture_number += 1
        path = self.directory / f"fixture-{self.fixture_number}.ttf"
        font.save(path)
        return path

    def shape(self, path, text, pixels=32, capacity=16384):
        face = self.lib.font_open(str(path).encode(), 0)
        self.assertGreater(face, 0, "font_open rejected test font")
        data = text.encode() if isinstance(text, str) else text
        output = (Glyph * max(1, capacity))()
        try:
            count = self.lib.font_shape(face, data, len(data), pixels, output, capacity)
            self.assertGreaterEqual(count, 0, f"font_shape error {count}: {text!r}")
            self.assertLessEqual(count, capacity)
            return [tuple(getattr(glyph, name) for name, _ in Glyph._fields_)
                    for glyph in output[:count]]
        finally:
            self.lib.font_close(face)

    def compare(self, path, texts, pixels=(17, 32, 100)):
        for text in texts:
            for size in pixels:
                with self.subTest(font=path.name, text=text, size=size):
                    self.assertEqual(self.shape(path, text, size), self.oracle.shape(path, text, size))

    def test_01_real_latin_arabic_and_emoji(self):
        cases = {
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf":
                ["Hello world", "office affine ffi", "AVATAR To Wa", "a\u0301", "b\u0301\u0323", "سلام", "العَرَبِيَّة", "שָׁלוֹם"],
            "/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf":
                ["سلام", "العَرَبِيَّة", "مرحبا بالعالم", "بسم الله الرحمن الرحيم"],
            "/usr/share/fonts/truetype/noto/NotoNaskhArabic-Regular.ttf":
                ["سلام", "العَرَبِيَّة", "مرحبا بالعالم", "بسم الله الرحمن الرحيم"],
            "/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf":
                ["👩\u200d💻", "🏳️\u200d🌈", "🇨🇳", "1️⃣", "👍🏽", "👨‍👩‍👧‍👦"],
            "/usr/share/fonts/truetype/noto/NotoSansHebrew-Regular.ttf":
                ["בְּרֵאשִׁית", "שָׁלוֹם"],
        }
        tested = 0
        for name, texts in cases.items():
            path = pathlib.Path(resolve_font(name))
            tested += 1
            self.compare(path, texts)
        self.assertGreater(tested, 0, "install one of the listed real fonts for integration tests")

    def test_02_gsub_single_multiple_alternate_ligature(self):
        cases = [
            ("feature ccmp { sub a by b; sub c by d; } ccmp;", ["abcd", "aa"]),
            ("feature ccmp { sub a by b c; sub d by NULL; } ccmp;", ["aadd", "abcd"]),
            ("feature calt { sub a from [b c]; } calt;", ["aaba"]),
            ("feature liga { sub a b c by abc; sub a b by ab; } liga;", ["abcab", "aabc"]),
            ("lookup L useExtension { sub a by b; } L; feature ccmp { lookup L; } ccmp;", ["aba"]),
        ]
        for features, texts in cases:
            with self.subTest(features=features):
                self.compare(self.fixture(features), texts)

    def test_03_gsub_context_chain_reverse_mutations(self):
        cases = [
            ("feature calt { sub a b' c by d; } calt;", ["abc abb abc", "bac"]),
            ("feature calt { sub [a b] [c d]' [e f] by g; } calt;", ["ace bdf bce"]),
            ("feature calt { rsub a b' c by d; } calt;", ["abc abc", "bbc"]),
            ("lookup Many { sub a by b c; } Many; lookup One { sub b by d; } One; "
             "feature calt { sub a' lookup Many b' lookup One; } calt;", ["ab ab", "aab"]),
            ("lookup Lig { sub a b by ab; } Lig; lookup One { sub c by d; } One; "
             "feature calt { sub a' lookup Lig b' c' lookup One; } calt;", ["abc abc"]),
        ]
        for features, texts in cases:
            with self.subTest(features=features):
                self.compare(self.fixture(features), texts)

    def test_04_gpos_single_pair_class_and_context(self):
        cases = [
            ("feature kern { pos a <20 30 -40 10>; pos b <-10 20 -30 0>; } kern;", ["abba"]),
            ("feature kern { pos a b -80; pos b <20 30 -40 0> c <10 -20 30 0>; } kern;", ["abbcabc"]),
            ("feature kern { pos [a b] [c d] -100; } kern;", ["acadbcbd"]),
            ("feature kern { pos a b' -70 c; } kern;", ["abc abbc"]),
            ("lookup P useExtension { pos a <20 30 -40 10>; } P; feature kern { lookup P; } kern;", ["aba"]),
        ]
        for features, texts in cases:
            with self.subTest(features=features):
                self.compare(self.fixture(features), texts)

    def test_05_gpos_mark_base_ligature_mark(self):
        marks = "markClass acute <anchor 100 0> @TOP; markClass grave <anchor 120 0> @TOP; "
        cases = [
            (marks + "feature mark { pos base a <anchor 300 700> mark @TOP; } mark;", ["a\u0301", "a\u0300"]),
            (marks + "feature liga { sub a b by ab; } liga; feature mark { "
             "pos ligature ab <anchor 200 700> mark @TOP ligComponent <anchor 500 700> mark @TOP; "
             "} mark;", ["ab\u0301"]),
            (marks + "feature mark { pos base a <anchor 300 700> mark @TOP; } mark; "
             "feature mkmk { pos mark acute <anchor 100 300> mark @TOP; } mkmk;", ["a\u0301\u0300"]),
            (marks + "feature liga { lookupflag IgnoreMarks; sub a b by ab; } liga; feature mark { "
             "pos ligature ab <anchor 200 700> mark @TOP ligComponent <anchor 500 700> mark @TOP; "
             "} mark;", ["a\u0301b", "a\u0301b\u0300"]),
        ]
        for features, texts in cases:
            with self.subTest(features=features):
                self.compare(self.fixture(features), texts)

    def test_06_gpos_cursive(self):
        features = "feature curs { pos cursive a <anchor 100 100> <anchor 500 200>; "
        features += "pos cursive b <anchor 80 150> <anchor 480 250>; } curs;"
        self.compare(self.fixture(features), ["ab", "abab", "baa"])
        features = features.replace("feature curs {", "feature curs { lookupflag RightToLeft;")
        self.compare(self.fixture(features, cmap={0x628: "a", 0x62C: "b"}), ["بج", "بجبج", "جبب"])

    def test_07_atomic_output_and_bounds(self):
        path = self.fixture("feature liga { sub a b by ab; } liga;")
        face = self.lib.font_open(str(path).encode(), 0)
        self.assertGreater(face, 0)
        output = C.create_string_buffer(b"\xa5" * 512, 512)
        before = output.raw
        try:
            for data, size, capacity, expected in [(b"abc", 32, 1, -28), (b"a" * 16385, 32, 20, -7),
                                                    (b"a", 0, 20, -22), (b"a", 1025, 20, -22)]:
                self.assertEqual(self.lib.font_shape(face, data, len(data), size, output, capacity), expected)
                self.assertEqual(output.raw, before)
        finally:
            self.lib.font_close(face)
        self.assertEqual(self.shape(path, ""), [])
        self.assertEqual(len(self.shape(path, "a" * 16384)), 16384)

    @staticmethod
    def force_context(font, table_name, chained, form, recursive=False):
        """Build each normative context format rather than relying on feaLib's optimizer."""
        from fontTools.ttLib.tables import otTables as OT

        def coverage(names):
            value = OT.Coverage()
            value.glyphs = names
            return value

        def classes(names):
            value = OT.ClassDef()
            value.classDefs = {name: index + 1 for index, name in enumerate(names)}
            return value

        positioning = table_name == "GPOS"
        action_name = "Pos" if positioning else "Subst"
        short = "Pos" if positioning else "Sub"
        prefix = "Chain" if chained else ""
        context = getattr(OT, prefix + "Context" + ("Pos" if positioning else "Subst"))()
        context.Format = form
        action = getattr(OT, action_name + "LookupRecord")()
        action.SequenceIndex = 0 if chained else 1
        action.LookupListIndex = 1 if recursive else 0
        sequence = ["b"] if chained else ["a", "b", "c"]
        if form == 3:
            if chained:
                context.BacktrackCoverage = [coverage(["a"])]
                context.InputCoverage = [coverage(["b"])]
                context.LookAheadCoverage = [coverage(["c"])]
            else:
                context.Coverage = [coverage([name]) for name in sequence]
            setattr(context, action_name + "LookupRecord", [action])
        else:
            context.Coverage = coverage([sequence[0]])
            rule_name = prefix + short + ("ClassRule" if form == 2 else "Rule")
            set_name = prefix + short + ("ClassSet" if form == 2 else "RuleSet")
            rule = getattr(OT, rule_name)()
            rule_set = getattr(OT, set_name)()
            if chained:
                rule.Backtrack = [1] if form == 2 else ["a"]
                rule.Input = []
                rule.LookAhead = [1] if form == 2 else ["c"]
                if form == 2:
                    context.BacktrackClassDef = classes(["a"])
                    context.InputClassDef = classes(["b"])
                    context.LookAheadClassDef = classes(["c"])
            elif form == 2:
                context.ClassDef = classes(sequence)
                rule.Class = [2, 3]
            else:
                rule.Input = ["b", "c"]
            setattr(rule, action_name + "LookupRecord", [action])
            setattr(rule_set, rule_name, [rule])
            setattr(context, set_name, [None, rule_set] if form == 2 else [rule_set])
        lookup = font[table_name].table.LookupList.Lookup[1]
        lookup.LookupType = (8 if chained else 7) if positioning else (6 if chained else 5)
        lookup.SubTable = [context]
        lookup.SubTableCount = 1

    def test_08_all_context_formats(self):
        for table in ("GSUB", "GPOS"):
            for chained in (False, True):
                for form in (1, 2, 3):
                    with self.subTest(table=table, chained=chained, form=form):
                        if table == "GSUB":
                            features = "lookup One { sub b by d; } One; feature calt { sub a b' lookup One c; } calt;"
                        else:
                            features = "lookup One { pos b -80; } One; feature kern { pos a b' lookup One c; } kern;"
                        path = self.fixture(features, modify=lambda font: self.force_context(font, table, chained, form))
                        self.compare(path, ["abc abc", "ac abb bca"], pixels=(32,))

    def test_09_devices_and_anchor_devices(self):
        from fontTools.otlLib.builder import buildDevice
        for delta in (1, -2, 7, -8, 100, -100):
            def value_device(font):
                subtable = font["GPOS"].table.LookupList.Lookup[0].SubTable[0]
                subtable.Value.XPlaDevice = buildDevice({17: delta, 32: -delta})
                subtable.ValueFormat |= 0x10
            path = self.fixture("feature kern { pos a -40; } kern;", modify=value_device)
            self.compare(path, ["aba"], pixels=(17, 20, 32))

        def anchor_device(font):
            subtable = font["GPOS"].table.LookupList.Lookup[0].SubTable[0]
            first = subtable.MarkArray.MarkRecord[0].MarkAnchor
            second = subtable.BaseArray.BaseRecord[0].BaseAnchor[0]
            first.Format = second.Format = 3
            first.XDeviceTable = buildDevice({32: 2})
            first.YDeviceTable = buildDevice({32: -3})
            second.XDeviceTable = buildDevice({32: -1})
            second.YDeviceTable = buildDevice({32: 1})
        path = self.fixture("markClass acute <anchor 100 0> @TOP; "
                            "feature mark { pos base a <anchor 300 700> mark @TOP; } mark;",
                            modify=anchor_device)
        self.compare(path, ["a\u0301"], pixels=(17, 32))

    def test_10_missing_composed_glyph_and_legacy_kerning(self):
        path = self.fixture("markClass acute <anchor 100 0> @TOP; markClass grave <anchor 100 0> @TOP; "
                            "feature mark { pos base a <anchor 300 700> mark @TOP; } mark;")
        self.compare(path, ["á", "à", "a\u0301", "a\u0300"])
        self.compare(self.fixture(cmap={0x1100: "a", 0x1161: "b", 0x11A8: "c"}), ["가", "각"])
        from fontTools.ttLib import newTable
        from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0
        def kerning(font):
            table = newTable("kern")
            table.version = 0
            subtable = KernTable_format_0()
            subtable.version = 0
            subtable.coverage = 1
            subtable.kernTable = {("a", "b"): -81, ("b", "a"): -43}
            table.kernTables = [subtable]
            font["kern"] = table
        self.compare(self.fixture(modify=kerning), ["ab", "ba", "aba"])

    def test_11_recursive_lookup_budget_is_atomic(self):
        features = "lookup One { sub b by d; } One; feature calt { sub a b' lookup One c; } calt;"
        path = self.fixture(features, modify=lambda font: self.force_context(font, "GSUB", True, 3, recursive=True))
        face = self.lib.font_open(str(path).encode(), 0)
        self.assertGreater(face, 0)
        output = C.create_string_buffer(b"\xa5" * 512, 512)
        try:
            before = output.raw
            self.assertEqual(self.lib.font_shape(face, b"abc", 3, 32, output, 20), -7)
            self.assertEqual(output.raw, before)
        finally:
            self.lib.font_close(face)

    def test_12_malformed_layout_tables_remain_bounded(self):
        from fontTools.ttLib import TTFont
        features = ("markClass acute <anchor 100 0> @TOP; "
                    "lookup One { sub b by d; } One; "
                    "feature calt { sub a b' lookup One c; } calt; "
                    "feature liga { lookupflag IgnoreMarks; sub a b by ab; } liga; "
                    "feature kern { pos [a b] [c d] -80; } kern; "
                    "feature mark { pos base a <anchor 300 700> mark @TOP; } mark;")
        generated = self.fixture(features)
        sources = [(generated, 384)]
        installed = pathlib.Path(resolve_font("DejaVuSans.ttf"))
        sources.append((installed, 128))
        installed = pathlib.Path(resolve_font("NotoSansDevanagari-Regular.ttf"))
        sources.append((installed, 64))
        rng = random.Random(0x5A7759)
        destination = self.directory / "mutated.ttf"
        text = "abc a\u0301b office العَرَبِيَّة हिन्दी".encode()
        for source, iterations in sources:
            original = source.read_bytes()
            font = TTFont(source)
            spans = [(font.reader.tables[name].offset, font.reader.tables[name].length)
                     for name in ("GSUB", "GPOS", "GDEF") if name in font]
            font.close()
            for iteration in range(iterations):
                offset, length = rng.choice(spans)
                data = bytearray(original)
                for _ in range(1 + iteration % 4):
                    where = offset + rng.randrange(length)
                    data[where] ^= rng.randrange(1, 256)
                destination.write_bytes(data)
                face = self.lib.font_open(str(destination).encode(), 0)
                if face < 0:
                    continue
                output = C.create_string_buffer(b"\xa5" * (128 * 24), 128 * 24)
                try:
                    count = self.lib.font_shape(face, text, len(text), 32, output, 128)
                    if count < 0:
                        self.assertIn(count, (-7, -22, -28))
                        self.assertEqual(output.raw, b"\xa5" * (128 * 24))
                    else:
                        self.assertLessEqual(count, 128)
                finally:
                    self.lib.font_close(face)

    def test_13_indic_syllable_stages_and_reordering(self):
        cases = {
            "Devanagari": ["हिन्दी", "भारत", "नमस्ते", "संस्कृत", "कर्म", "प्रोग्रामिंग",
                           "श्री", "र्का", "र्कि", "र्की", "र्कु", "क्र", "क्षि", "त्रि", "किं", "द्वि"],
            "Bengali": ["বাংলা", "বাংলাদেশ", "প্রোগ্রামিং", "কি", "কো", "কৌ", "র্ক", "ক্র", "ক্ষি", "শ্রী", "স্মৃতি"],
            "Gujarati": ["ગુજરાતી", "ભારત", "પ્રોગ્રામિંગ", "કિ", "કો", "ક્ર", "ર્ક"],
            "Gurmukhi": ["ਪੰਜਾਬੀ", "ਭਾਰਤ", "ਕਿ", "ਕੋ", "ਪ੍ਰ"],
            "Oriya": ["ଓଡ଼ିଆ", "ଭାରତ", "କି", "କୋ", "କ୍ର", "ର୍କ"],
            "Tamil": ["தமிழ்", "இந்தியா", "கி", "கெ", "கே", "கொ", "கோ", "கௌ", "ஸ்ரீ"],
            "Telugu": ["తెలుగు", "భారతం", "ప్రోగ్రామింగ్", "కి", "కె", "క్ర", "ర్క", "క్షి",
                       "క్రా", "క్రి", "క్రీ", "క్రు", "క్రూ", "క్రె", "క్రే", "క్రై", "క్రొ", "క్రో", "క్రౌ"],
            "Kannada": ["ಕನ್ನಡ", "ಭಾರತ", "ಪ್ರೋಗ್ರಾಮಿಂಗ್", "ಕಿ", "ಕೆ", "ಕೋ", "ಕ್ರ", "ರ್ಕ", "ಕ್ಷಿ",
                        "ಕ್ರಾ", "ಕ್ರಿ", "ಕ್ರೀ", "ಕ್ರು", "ಕ್ರೂ", "ಕ್ರೆ", "ಕ್ರೇ", "ಕ್ರೈ", "ಕ್ರೊ", "ಕ್ರೋ", "ಕ್ರೌ"],
            "Malayalam": ["മലയാളം", "ഭാരതം", "പ്രോഗ്രാമിംഗ്", "കി", "കെ", "കൊ", "ക്ക", "ക്ര", "ക്ഷി"],
            "Sinhala": ["සිංහල", "ශ්‍රී ලංකා", "කි", "කෙ", "කො", "ක්‍ර", "ර්ක"],
        }
        installed = 0
        for script, texts in cases.items():
            path = pathlib.Path(resolve_font("NotoSans" + script + "-Regular.ttf"))
            installed += 1
            for text in texts:
                for pixels in (17, 32, 100):
                    with self.subTest(script=script, text=text, pixels=pixels):
                        ours = self.shape(path, text, pixels)
                        reference = self.oracle.shape(path, text, pixels)
                        # The terminal uses Unicode17 grapheme clusters. Older
                        # system HarfBuzz builds predate GB9c, so source-byte
                        # clusters can differ while glyph order/geometry agree.
                        self.assertEqual([g[:1] + g[2:] for g in ours],
                                         [g[:1] + g[2:] for g in reference])
                        offsets, offset = set(), 0
                        for char in text:
                            offsets.add(offset)
                            offset += len(char.encode())
                        self.assertTrue(all(g[1] in offsets for g in ours))
        self.assertEqual(installed, len(cases))

    def test_14_thai_lao_split_vowels(self):
        cases = {
            "Thai": ["ภาษาไทย ก่ำ", "น้ำ", "ก้ำ", "ปู่ ปี้ ญู ฐุ"],
            "Lao": ["ພາສາລາວ", "ກ່ຳ", "ນ້ຳ"],
        }
        for script, texts in cases.items():
            path = pathlib.Path(resolve_font("NotoSans" + script + "-Regular.ttf"))
            self.compare(path, texts)

    def test_15_khmer_myanmar_and_syriac(self):
        cases = {
            "Khmer": ["ភាសាខ្មែរ", "កម្ពុជា", "កេ", "កែ", "កៃ", "កោ", "កៅ",
                      "ក្រ", "ក្ស", "ក្រឹ", "ក្រូ", "ង្ក្រ", "ង្រ្គ"],
            "Myanmar": ["မြန်မာ", "မင်္ဂလာပါ", "ကေ", "ကြ", "က္က", "ကျ", "ကွေ",
                        "ကြေ", "ငြိမ်းချမ်းရေး", "ကော", "ကျွန်ုပ်", "ရန်ကုန်"],
            "Syriac": ["ܒܗܐ", "ܐܕܐ", "ܪܐܒ", "ܗܐܗ", "ܒܐܐ", "ܐܪܐ"],
        }
        for script, texts in cases.items():
            path = pathlib.Path(resolve_font("NotoSans" + script + "-Regular.ttf"))
            for text in texts:
                for pixels in (17, 32, 100):
                    with self.subTest(script=script, text=text, pixels=pixels):
                        ours = self.shape(path, text, pixels)
                        expected = self.oracle.shape(path, text, pixels)
                        self.assertEqual([g[:1] + g[2:] for g in ours],
                                         [g[:1] + g[2:] for g in expected])

    def test_16_hangul_jamo_and_tone_order(self):
        path = pathlib.Path(resolve_font("NotoSansCJK-Regular.ttc"))
        texts = ["한국어", "한국어", "가〮", "가〯", "한〮", "ᄒᆞᆫ",
                 "ᅀᆞᆷ", "가ᇹ", "가ᇹ", "〮", "〮〯", "A〮", "ᅟᅠ", "ᄀ나", "가가〯"]
        for text in texts:
            for pixels in (17, 32, 100):
                with self.subTest(text=text, pixels=pixels):
                    ours = self.shape(path, text, pixels)
                    expected = self.oracle.shape(path, text, pixels)
                    self.assertEqual([g[:1] + g[2:] for g in ours],
                                     [g[:1] + g[2:] for g in expected])

    def test_17_sinhala_nonzero_nominal_mark_advance(self):
        # Noto Sinhala 2.x stores zero nominal width for its rakar mark, but
        # 3.x includes a nonzero-width alternate. Exercise that distinction
        # with either installed version: GDEF mark widths are zeroed before
        # Sinhala positioning, unlike the other Indic shaping models.
        from fontTools.ttLib import TTFont
        source = pathlib.Path(resolve_font("NotoSansSinhala-Regular.ttf"))
        font = TTFont(source)
        text = "ක්\u200dර"
        reference = self.oracle.shape(source, text)
        mark = font.getGlyphOrder()[reference[-1][0]]
        self.assertEqual(font["GDEF"].table.GlyphClassDef.classDefs.get(mark), 3)
        font["hmtx"].metrics[mark] = (818, font["hmtx"].metrics[mark][1])
        path = self.directory / "sinhala-spacing-mark.ttf"
        font.save(path)
        font.close()
        for size in (17, 32, 100):
            with self.subTest(pixels=size):
                expected = self.oracle.shape(path, text, size)
                self.assertEqual(expected[-1][2], 0)
                self.assertEqual(self.shape(path, text, size), expected)


    def test_printable_ascii_direction_and_layout(self):
        path = self.fixture(cmap={value: chr(65 + value % 26)
                                  for value in range(33, 127)
                                  if not chr(value).isalpha()})
        printable = "".join(chr(value) for value in range(32, 127))
        self.compare(path, [printable, printable[::-1], "0123456789",
                            "[]{}()<> +-=_,.:;!?/\\", "    ", "", "a" * 513])
        features = ("feature liga { sub a b by ab; sub f i by fi; } liga; "
                    "feature kern { pos a V -90; pos T o -70; } kern;")
        self.compare(self.fixture(features), ["ab ab fi ffi", "aVaV ToTo", "office affine"])

    def test_printable_ascii_keeps_mark_and_cursive_attachments(self):
        features = ("markClass acute <anchor 100 0> @TOP; "
                    "markClass grave <anchor 120 0> @TOP; "
                    "feature mark { pos base a <anchor 300 700> mark @TOP; } mark; "
                    "feature mkmk { pos mark acute <anchor 100 300> mark @TOP; } mkmk;")
        path = self.fixture(features, cmap={ord("!"): "acute", ord("?"): "grave"})
        self.compare(path, ["a!", "a!?", "a! a!? a?", "a!?"])
        features = ("feature curs { pos cursive a <anchor 100 100> <anchor 500 200>; "
                    "pos cursive b <anchor 80 150> <anchor 480 250>; } curs;")
        self.compare(self.fixture(features), ["ab", "abab", "baa", "ab ab"])

    def test_printable_ascii_state_across_directional_controls(self):
        path = self.fixture(cmap={0x5D0: "a", 0x5D1: "b", 0x5D2: "c"})
        plain = self.shape(path, "abc")
        for opener, reverse in [("\u202a", False), ("\u202b", False),
                                ("\u202d", False), ("\u202e", True)]:
            with self.subTest(opener=ord(opener)):
                rows = [(row[0], row[1] + 3, *row[2:]) for row in plain]
                if reverse:
                    rows.reverse()
                self.assertEqual(self.shape(path, opener + "abc\u202c"), rows)
                self.assertEqual(self.shape(path, "abc"), plain)
        self.compare(path, ["אבג", "abc", "אבג", "abc"])



if __name__ == "__main__":
    unittest.main()
