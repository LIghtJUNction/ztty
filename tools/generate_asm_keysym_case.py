#!/usr/bin/env python3
"""Transcode the released libxkbcommon 1.13.2 Unicode 17 case tables.

The generated assembly has no library dependency. This generator reads the
official, hash-pinned C data; it does not use Python's Unicode version or the
installed libxkbcommon to decide mappings. The optional library comparison is
an independent validation step and covers every legacy and Unicode keysym.

Example:
  python3 tools/generate_asm_keysym_case.py --source /path/to/libxkbcommon/src/keysym-case-mappings.c
"""
from __future__ import annotations

import argparse
import ctypes
import hashlib
import itertools
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
VERSION = "1.13.2"
SOURCE_URL = ("https://github.com/xkbcommon/libxkbcommon/blob/"
              "xkbcommon-1.13.2/src/keysym-case-mappings.c")
SOURCE_SHA256 = "86e7f7a2faeb4e4132ec29e08d6a25b7fdce65ce88bb5b7403501961b226f000"
UNICODE_OFFSET = 0x01000000
UNICODE_MIN = 0x01000100
UNICODE_MAX_CASED = 0x0101f189
LEGACY_MAX_CASED = 0x13be

ARRAYS = (
    ("legacy_keysym_data", "legacy_data", "long", 47),
    ("legacy_keysym_offsets1", "legacy_off1", "byte", 540),
    ("legacy_keysym_offsets2", "legacy_off2", "short", 40),
    ("unicode_data", "unicode_data", "long", 1019),
    ("unicode_offsets1", "unicode_off1", "short", 908),
    ("unicode_offsets2", "unicode_off2", "short", 498),
)

LICENSE = """Copyright © 2024 Pierre Le Marre
SPDX-License-Identifier: MIT

Permission is hereby granted, free of charge, to any person obtaining a
copy of this software and associated documentation files (the "Software"),
to deal in the Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, sublicense,
and/or sell copies of the Software, and to permit persons to whom the
Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice (including the next
paragraph) shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL
THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
DEALINGS IN THE SOFTWARE.
"""


def load_source(path: Path) -> dict[str, list[int]]:
    raw = path.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != SOURCE_SHA256:
        raise ValueError(f"source differs from libxkbcommon {VERSION}: {digest}")
    source = raw.decode()
    result = {}
    for name, _, directive, count in ARRAYS:
        pattern = rf"\b{re.escape(name)}\[{count}\]\s*=\s*\{{(.*?)\n\}};"
        match = re.search(pattern, source, re.S)
        if match is None:
            raise ValueError(f"missing pinned array: {name}")
        if directive == "long":
            entries = re.findall(r"\{\s*([01])\s*,\s*([01])\s*,\s*(-?0x[0-9a-f]+)\s*\}",
                                 match[1])
            values = []
            for lower, upper, delta in entries:
                delta = int(delta, 0)
                if not -(1 << 29) <= delta < (1 << 29):
                    raise ValueError("case delta is not a signed 30-bit integer")
                values.append(((delta << 2) | int(lower) | (int(upper) << 1)) & 0xffffffff)
        else:
            values = [int(item, 16) for item in re.findall(r"0x[0-9a-f]+", match[1])]
            bound = 256 if directive == "byte" else 65536
            if not all(value < bound for value in values):
                raise ValueError(f"offset exceeds its representation: {name}")
        if len(values) != count:
            raise ValueError(f"array length differs: {name}: {len(values)} != {count}")
        result[name] = values
    return result


def entry(tables: dict[str, list[int]], keysym: int) -> int:
    if keysym <= LEGACY_MAX_CASED:
        index = tables["legacy_keysym_offsets2"][keysym >> 7] + ((keysym >> 1) & 0x3f)
        index = tables["legacy_keysym_offsets1"][index] + (keysym & 1)
        return tables["legacy_keysym_data"][index]
    if UNICODE_MIN <= keysym <= UNICODE_MAX_CASED:
        cp = keysym - UNICODE_OFFSET
        index = tables["unicode_offsets2"][cp >> 8] + ((cp >> 3) & 0x1f)
        index = tables["unicode_offsets1"][index] + (cp & 7)
        return tables["unicode_data"][index]
    return 0


def convert(tables: dict[str, list[int]], keysym: int, upper: bool) -> int:
    packed = entry(tables, keysym)
    if not packed & (2 if upper else 1):
        return keysym
    signed = packed if packed < 0x80000000 else packed - 0x100000000
    offset = signed >> 2
    result = keysym - offset if upper else keysym + offset
    # The official mapping preserves legacy keysyms. A Unicode conversion
    # whose result enters Latin-1 returns that character's canonical keysym.
    if UNICODE_MIN <= keysym <= UNICODE_MAX_CASED and result < UNICODE_MIN:
        result -= UNICODE_OFFSET
    return result


def domains():
    yield from range(0x10000)
    yield from range(UNICODE_OFFSET, UNICODE_OFFSET + 0x110000)
    yield from (0xffffff, 0x1100000, 0x1008ff00, 0x1008ffff, 0xffffffff)


def library_comparison(tables, library: str) -> dict:
    lib = ctypes.CDLL(library)
    funcs = []
    for casing in ("lower", "upper"):
        function = getattr(lib, f"xkb_keysym_to_{casing}")
        function.argtypes = [ctypes.c_uint32]
        function.restype = ctypes.c_uint32
        funcs.append(function)
    differences = {"lower": [], "upper": []}
    checked = 0
    for keysym in domains():
        for upper, function in enumerate(funcs):
            actual = function(keysym)
            expected = convert(tables, keysym, bool(upper))
            if actual != expected:
                differences["upper" if upper else "lower"].append(
                    {"keysym": keysym, "expected": expected, "library": actual})
        checked += 1
    return {"keysyms_checked": checked,
            "differences": differences,
            "difference_counts": {k: len(v) for k, v in differences.items()}}


def render(tables) -> str:
    header = f"""Generated by tools/generate_asm_keysym_case.py; do not edit.
libxkbcommon {VERSION}, Unicode 17.0 simple case mappings and XKB exceptions.
Source: {SOURCE_URL}
Source SHA256: {SOURCE_SHA256}
Packed u32 data: bit0 lower, bit1 upper, signed offset = arithmetic data >> 2.
Lower = keysym + offset; upper = keysym - offset. Identity if flag absent.
Unicode results below 0x01000100 subtract 0x01000000 to become Latin-1.
Legacy: data[off1[off2[ks >> 7] + ((ks >> 1) & 63)] + (ks & 1)].
Unicode: subtract 0x01000000, then
data[off1[off2[cp >> 8] + ((cp >> 3) & 31)] + (cp & 7)].
Input limits must be checked before table access. Outside them is identity.
"""
    lines = ["# " + line if line else "#" for line in (header + "\n" + LICENSE).splitlines()]
    lines.extend((".section .rodata", f".equ KC_LEGACY_MAX, 0x{LEGACY_MAX_CASED:x}",
                  f".equ KC_UNICODE_OFFSET, 0x{UNICODE_OFFSET:x}",
                  f".equ KC_UNICODE_MIN, 0x{UNICODE_MIN:x}",
                  f".equ KC_UNICODE_MAX, 0x{UNICODE_MAX_CASED:x}"))
    for name, label, directive, count in ARRAYS:
        lines.extend((".balign 4", f".equ KC_{label.upper()}_COUNT, {count}", f".Lkc_{label}:"))
        values = tables[name]
        width = {"byte": 2, "short": 4, "long": 8}[directive]
        chunk = 8 if directive == "long" else 12
        for start in range(0, len(values), chunk):
            items = ",".join(f"0x{value:0{width}x}" for value in values[start:start + chunk])
            lines.append(f"    .{directive} {items}")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, required=True,
                        help="released src/keysym-case-mappings.c from libxkbcommon 1.13.2")
    parser.add_argument("--output", type=Path, default=ROOT / "asm/keysyms_case.inc")
    parser.add_argument("--check", action="store_true", help="verify an existing output without writing")
    parser.add_argument("--verify-library", help="require this oracle library to match every keysym")
    parser.add_argument("--compare-library", help="report all differences from an older oracle library")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    tables = load_source(args.source)
    changed = {"lower": 0, "upper": 0}
    # Exhaust every table access, including entries that have identity mappings.
    for keysym in itertools.chain(range(LEGACY_MAX_CASED + 1),
                                 range(UNICODE_MIN, UNICODE_MAX_CASED + 1)):
        for upper, casing in enumerate(changed):
            changed[casing] += convert(tables, keysym, bool(upper)) != keysym
    text = render(tables)
    report = {"libxkbcommon": VERSION, "unicode": "17.0", "source_sha256": SOURCE_SHA256,
              "table_bytes": sum(len(tables[name]) * {"byte": 1, "short": 2, "long": 4}[directive]
                                 for name, _, directive, _ in ARRAYS),
              "nonidentity_mappings": changed,
              "output_sha256": hashlib.sha256(text.encode()).hexdigest()}
    failed = False
    for option in ("verify_library", "compare_library"):
        if library := getattr(args, option):
            result = library_comparison(tables, library)
            report[option] = result
            failed |= option == "verify_library" and any(result["difference_counts"].values())
    if args.report:
        args.report.write_text(json.dumps(report, indent=2) + "\n")
    brief = {k: v for k, v in report.items() if k not in ("verify_library", "compare_library")}
    for option in ("verify_library", "compare_library"):
        if option in report:
            brief[option] = {k: v for k, v in report[option].items() if k != "differences"}
    print(json.dumps(brief, indent=2))
    if failed:
        raise SystemExit("keysym case oracle differs from the pinned release")
    if args.check:
        if args.output.read_text() != text:
            raise SystemExit("generated assembly case tables are stale")
    else:
        args.output.write_text(text)


if __name__ == "__main__":
    main()
