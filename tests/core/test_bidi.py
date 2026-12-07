#!/usr/bin/env python3
"""UAX9 conformance for the library-free layout engine.

The small checked-in fixture is drawn from the official Unicode17 tests. Pass
--ucd DIRECTORY to additionally run both complete public conformance files.
"""
import argparse
import ctypes as C
import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
DEPS = ROOT / pathlib.Path(os.environ.get("ZTTY_DEPS_DIR") or ".asmr")
parser = argparse.ArgumentParser(add_help=False)
parser.add_argument("--ucd", type=pathlib.Path)
ARGS, REST = parser.parse_known_args()


class Result(C.Structure):
    _fields_ = [("count", C.c_int64), ("base", C.c_uint64)]


class Bidi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-bidi-")
        library = pathlib.Path(cls.temp.name) / "bidi.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic", "-Wl,--whole-archive",
                        str(DEPS / "lib/libunicode.a"), "-Wl,--no-whole-archive", "-o", str(library)], check=True)
        cls.lib = C.CDLL(str(library))
        cls.function = cls.lib.unicode_bidi
        cls.function.argtypes = [C.POINTER(C.c_uint32), C.c_uint32, C.c_int32,
                                 C.POINTER(C.c_uint8), C.POINTER(C.c_uint32)]
        cls.function.restype = Result
        cls.codepoints = (C.c_uint32 * 16384)()
        cls.levels = (C.c_uint8 * 16384)()
        cls.order = (C.c_uint32 * 16384)()

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def check(self, codepoints, direction, levels, order, base=None, context=""):
        count = len(codepoints)
        self.codepoints[:count] = codepoints
        result = self.function(self.codepoints, count, direction, self.levels, self.order)
        self.assertEqual(result.count, len(order), context)
        self.assertEqual(self.levels[:count], levels, context)
        self.assertEqual(self.order[:result.count], order, context)
        if base is not None:
            self.assertEqual(result.base, base, context)

    def character_file(self, path):
        count = 0
        for number, line in enumerate(path.read_text().splitlines(), 1):
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            codepoints, direction, base, levels, order = line.split(";")
            self.check([int(cp, 16) for cp in codepoints.split()],
                       -1 if direction == "2" else int(direction),
                       [255 if level == "x" else int(level) for level in levels.split()],
                       [int(index) for index in order.split()], int(base), f"{path.name}:{number}")
            count += 1
        return count

    def test_checked_in_conformance_cases(self):
        self.assertGreater(self.character_file(ROOT / "tests/core/bidi_cases.txt"), 500)

    @unittest.skipUnless(ARGS.ucd, "pass --ucd DIRECTORY for full Unicode conformance")
    def test_full_character_conformance(self):
        count = self.character_file(ARGS.ucd / "BidiCharacterTest.txt")
        self.assertEqual(count, 91707)

    @unittest.skipUnless(ARGS.ucd, "pass --ucd DIRECTORY for full Unicode conformance")
    def test_full_class_conformance(self):
        representatives = dict(zip(
            "L R AL EN ES ET AN CS NSM BN B S WS ON LRE LRO RLE RLO PDF LRI RLI FSI PDI".split(),
            [0x61, 0x5d0, 0x627, 0x31, 0x2b, 0x24, 0x661, 0x2c, 0x300, 0xad,
             0x2029, 0x9, 0x20, 0x21, 0x202a, 0x202d, 0x202b, 0x202e, 0x202c,
             0x2066, 0x2067, 0x2068, 0x2069]))
        count = 0
        levels = order = None
        for number, line in enumerate((ARGS.ucd / "BidiTest.txt").read_text().splitlines(), 1):
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            if line.startswith("@Levels:"):
                levels = [255 if level == "x" else int(level) for level in line.split(":")[1].split()]
            elif line.startswith("@Reorder:"):
                order = [int(index) for index in line.split(":")[1].split()]
            elif not line.startswith("@"):
                types, mask = line.split(";")
                codepoints = [representatives[value] for value in types.split()]
                for bit, direction in ((1, -1), (2, 0), (4, 1)):
                    if int(mask, 16) & bit:
                        self.check(codepoints, direction, levels, order,
                                   context=f"BidiTest.txt:{number} direction={direction}")
                        count += 1
        self.assertGreater(count, 700000)

    def test_bound_and_invalid_inputs_leave_outputs_unchanged(self):
        self.levels[0] = 99
        self.order[0] = 123
        self.codepoints[0] = 0x110000
        result = self.function(self.codepoints, 1, -1, self.levels, self.order)
        self.assertEqual(result.count, -22)
        self.assertEqual((self.levels[0], self.order[0]), (99, 123))
        result = self.function(self.codepoints, 16385, -1, self.levels, self.order)
        self.assertEqual(result.count, -7)
        self.check([0x61] * 16384, 1, [2] * 16384, list(range(16384)), 1)


if __name__ == "__main__":
    unittest.main(argv=[__file__, *REST])
