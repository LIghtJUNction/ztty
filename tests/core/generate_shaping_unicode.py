#!/usr/bin/env python3
"""Regenerate compact layout properties from the Unicode 17.0 UCD.

This is a development tool, never part of the build or the shipped executable.
The input directory contains the named public UCD files. The output records
each source hash so the exact data used by the handwritten assembly is known.
"""
import array
import hashlib
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
output = pathlib.Path(sys.argv[2])
files = ["DerivedBidiClass.txt", "Scripts.txt", "PropertyValueAliases.txt", "ArabicShaping.txt",
         "BidiBrackets.txt", "BidiMirroring.txt", "UnicodeData.txt", "DerivedCoreProperties.txt",
         "CompositionExclusions.txt"]
sources = {name: (root / name).read_bytes() for name in files}


def records(name):
    for line in sources[name].decode().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            yield [part.strip() for part in line.split(";")]


def bounds(value):
    limits = value.split("..")
    return int(limits[0], 16), int(limits[-1], 16)


bidi_names = "L R AL EN ES ET AN CS NSM BN B S WS ON LRE LRO RLE RLO PDF LRI RLI FSI PDI".split()
bidi_aliases = {"Left_To_Right": "L", "Right_To_Left": "R", "Arabic_Letter": "AL",
                "European_Terminator": "ET"}
properties = array.array("I", [0]) * 0x110000
for line in sources["DerivedBidiClass.txt"].decode().splitlines():
    if "@missing:" in line:
        span, name = line.split("@missing:", 1)[1].strip().split(";")
        first, last = bounds(span.strip())
        value = bidi_names.index(bidi_aliases.get(name.strip(), name.strip()))
        for cp in range(first, last + 1):
            properties[cp] = value
for span, name in records("DerivedBidiClass.txt"):
    first, last = bounds(span)
    value = bidi_names.index(name)
    for cp in range(first, last + 1):
        properties[cp] = value

aliases = {}
for row in records("PropertyValueAliases.txt"):
    if row[0] == "sc":
        aliases[row[2]] = row[1].lower()
# OpenType's registered script tags differ from ISO15924 in these cases.
aliases.update({"Lao": "lao ", "Yi": "yi  ", "Nko": "nko ", "Vai": "vai ",
                "Hiragana": "kana"})
scripts = sorted({row[1] for row in records("Scripts.txt")} - {"Common", "Inherited", "Unknown"})
script_ids = {name: index + 1 for index, name in enumerate(scripts)}
assert len(scripts) < 256
for span, name in records("Scripts.txt"):
    first, last = bounds(span)
    value = script_ids.get(name, 0) << 16
    for cp in range(first, last + 1):
        properties[cp] |= value

decompositions = []
compositions = []
excluded = {int(row[0], 16) for row in records("CompositionExclusions.txt")}
for row in records("UnicodeData.txt"):
    cp, category, ccc = int(row[0], 16), row[2], int(row[3])
    properties[cp] |= ccc << 8
    if category in ("Mn", "Me", "Cf"):
        properties[cp] |= 5 << 5  # Transparent joining is the Unicode default.
    if category in ("Mn", "Me"):
        properties[cp] |= 1 << 25
    if category == "Mc":
        properties[cp] |= 1 << 26
    decomposition = row[5]
    if decomposition and not decomposition.startswith("<"):
        scalars = [int(value, 16) for value in decomposition.split()]
        assert 1 <= len(scalars) <= 2
        decompositions.append((cp, scalars[0], scalars[1] if len(scalars) == 2 else 0))
        if len(scalars) == 2 and cp not in excluded and ccc == 0:
            compositions.append((scalars[0], scalars[1], cp))
for row in records("ArabicShaping.txt"):
    cp = int(row[0], 16)
    value = {"U": 0, "R": 1, "L": 2, "D": 3, "C": 4, "T": 5}[row[2]]
    properties[cp] = (properties[cp] & ~(7 << 5)) | (value << 5)
for row in records("DerivedCoreProperties.txt"):
    if row[1] == "Default_Ignorable_Code_Point":
        first, last = bounds(row[0])
        for cp in range(first, last + 1):
            properties[cp] |= 1 << 24

ranges = []
start = 0
while start < len(properties):
    end = start + 1
    while end < len(properties) and properties[end] == properties[start]:
        end += 1
    if properties[start]:
        ranges.append((start, end - 1, properties[start]))
    start = end
brackets = [(int(row[0], 16), int(row[1], 16), 1 if row[2] == "o" else 2)
            for row in records("BidiBrackets.txt")]
mirrors = [(int(row[0], 16), int(row[1], 16)) for row in records("BidiMirroring.txt")]

lines = ["# Unicode 17.0 layout data; regenerate with tests/core/generate_shaping_unicode.py.",
         "# Data license: include/UNICODE-LICENSE.txt. No Unicode runtime dependency."]
for name, data in sources.items():
    lines.append(f"# SHA256 {hashlib.sha256(data).hexdigest()} {name}")
lines += [".section .rodata", ".balign 4", f".equ SH_UNICODE_RANGES, {len(ranges)}", "sh_unicode_ranges:"]
lines += [f"    .long 0x{first:x},0x{last:x},0x{value:x}" for first, last, value in ranges]
lines += [f".equ SH_BRACKET_COUNT, {len(brackets)}", "sh_brackets:"]
lines += [f"    .long 0x{cp:x},0x{pair:x},{kind}" for cp, pair, kind in brackets]
lines += [f".equ SH_MIRROR_COUNT, {len(mirrors)}", "sh_mirrors:"]
lines += [f"    .long 0x{cp:x},0x{pair:x}" for cp, pair in mirrors]
lines += [f".equ SH_COMPOSE_COUNT, {len(compositions)}", "sh_compositions:"]
lines += [f"    .long 0x{first:x},0x{second:x},0x{cp:x}" for first, second, cp in sorted(compositions)]
lines += [f".equ SH_DECOMPOSE_COUNT, {len(decompositions)}", "sh_decompositions:"]
lines += [f"    .long 0x{cp:x},0x{first:x},0x{second:x}" for cp, first, second in decompositions]
lines += ["sh_script_tags:", "    .ascii \"DFLT\""]
lines += [f"    .ascii \"{aliases[name]}\" # {index + 1}: {name}" for index, name in enumerate(scripts)]
output.write_text("\n".join(lines) + "\n")
print(f"{len(ranges)} ranges, {len(brackets)} brackets, {len(mirrors)} mirrors, {len(compositions)} compositions")

indic_sources = {name: (root / name).read_bytes()
                 for name in ("IndicSyllabicCategory.txt", "IndicPositionalCategory.txt")}
indic = array.array("H", [0]) * 0x110000
definitions = []
for shift, (name, data) in zip((0, 8), indic_sources.items()):
    rows = []
    for line in data.decode().splitlines():
        line = line.split("#", 1)[0].strip()
        if line:
            rows.append([part.strip() for part in line.split(";")])
    names = sorted({row[1] for row in rows})
    values = {name: index + 1 for index, name in enumerate(names)}
    prefix = "ISC" if shift == 0 else "IPC"
    definitions += [f".equ {prefix}_{name.upper()}, {value}" for name, value in values.items()]
    for span, name in rows:
        first, last = bounds(span)
        for cp in range(first, last + 1):
            indic[cp] |= values[name] << shift
indic_ranges = []
start = 0
while start < len(indic):
    end = start + 1
    while end < len(indic) and indic[end] == indic[start]:
        end += 1
    if indic[start]:
        indic_ranges.append((start, end - 1, indic[start]))
    start = end
lines = ["# Unicode17 Indic shaping properties; Unicode data license applies."]
for name, data in indic_sources.items():
    lines.append(f"# SHA256 {hashlib.sha256(data).hexdigest()} {name}")
lines += definitions
lines += [".section .rodata", ".balign 4", f".equ SH_INDIC_RANGES, {len(indic_ranges)}", "sh_indic_ranges:"]
lines += [f"    .long 0x{first:x},0x{last:x},0x{value:x}" for first, last, value in indic_ranges]
output.with_name("shaping_indic_data.inc").write_text("\n".join(lines) + "\n")
print(f"{len(indic_ranges)} Indic category/position ranges")
