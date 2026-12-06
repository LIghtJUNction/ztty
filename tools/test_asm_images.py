#!/usr/bin/env python3
"""Compare the actual library-free assembly image decoders with reference bytes."""
from __future__ import annotations

import argparse
import binascii
import os
from pathlib import Path
import random
import struct
import subprocess
import unittest
import zlib

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "artifacts/asm/image-tests"
HARNESS = r'''
.global _start
.text
_start:
    cld
    mov 16(%rsp),%r15
    xor %r12d,%r12d
1:  xor %eax,%eax
    xor %edi,%edi
    lea input(%rip),%rsi
    add %r12,%rsi
    mov $33554432,%edx
    sub %r12,%rdx
    jz bad
    syscall
    test %rax,%rax
    js bad
    jz 2f
    add %rax,%r12
    jmp 1b
2:  lea input(%rip),%rdi
    mov %r12,%rsi
    cmpb $99,(%r15)
    je crc
    cmpb $97,(%r15)
    je adler
    cmpb $112,(%r15)
    je png
    cmpb $115,(%r15)
    je sixel
    lea output(%rip),%rdx
    mov $33554432,%ecx
    call z_inflate
    test %rax,%rax
    js bad
    mov %rax,%rdx
    lea output(%rip),%rsi
    jmp write
crc:
    call z_crc32
    jmp checksum
adler:
    call z_adler32
    jmp checksum
png:
    lea png_result(%rip),%rdx
    call z_png_decode
    mov $8,%ebx
    jmp image_result
sixel:
    lea png_result(%rip),%rdx
    mov $0x161a23,%ecx
    mov $7,%r8d
    mov $1,%r9d
    cmpb $'o',1(%r15)
    jne 1f
    xor %r9d,%r9d
1:  call z_sixel_decode
    mov $12,%ebx
image_result:
    test %rax,%rax
    js bad
    lea png_result+16(%rip),%rsi
    mov %ebx,%edx
    mov $1,%eax
    mov $1,%edi
    syscall
    cmp %rbx,%rax
    jne bad
    mov png_result(%rip),%rsi
    mov png_result+8(%rip),%rdx
    jmp write
checksum:
    mov %eax,output(%rip)
    lea output(%rip),%rsi
    mov $4,%edx
write:
    test %rdx,%rdx
    jz done
    mov $1,%eax
    mov $1,%edi
    syscall
    test %rax,%rax
    jle bad
    add %rax,%rsi
    sub %rax,%rdx
    jmp write
done:
    xor %edi,%edi
    mov $60,%eax
    syscall
bad:
    mov $2,%edi
    mov $60,%eax
    syscall
.bss
.balign 16
input: .skip 33554432
output: .skip 33554432
png_result: .skip 32
.section .note.GNU-stack,"",@progbits
'''


def build():
    BUILD.mkdir(parents=True, exist_ok=True)
    (BUILD / "harness.s").write_text(HARNESS)
    for source, target in [(BUILD / "harness.s", BUILD / "harness.o"),
                           (ROOT / "asm/inflate.s", BUILD / "inflate.o"),
                           (ROOT / "asm/png.s", BUILD / "png.o"),
                           (ROOT / "asm/sixel.s", BUILD / "sixel.o")]:
        subprocess.run(["as", "--64", "--fatal-warnings", "-o", str(target), str(source)], check=True)
    subprocess.run(["ld", "-nostdlib", "-static", "-z", "noexecstack", "-o", str(BUILD / "decode"),
                    str(BUILD / "harness.o"), str(BUILD / "inflate.o"), str(BUILD / "png.o"), str(BUILD / "sixel.o")], check=True)


def decode(data, mode="inflate", success=True):
    result = subprocess.run([str(BUILD / "decode"), mode], input=data, capture_output=True, timeout=5)
    if success:
        assert result.returncode == 0, (mode, len(data), result.returncode, result.stderr)
    else:
        assert result.returncode == 2, (mode, len(data), result.returncode)
    return result.stdout


class DeflateTests(unittest.TestCase):
    def test_stored_fixed_dynamic_and_overlapping_matches(self):
        rng = random.Random(94827)
        cases = [b"", b"x", b"a" * 50000, b"ab" * 30000, bytes(range(256)) * 40,
                 "终端中文 👩\u200d💻".encode() * 2000, rng.randbytes(65536)]
        for plain in cases:
            for level, strategy in [(0, zlib.Z_DEFAULT_STRATEGY), (1, zlib.Z_DEFAULT_STRATEGY),
                                    (9, zlib.Z_DEFAULT_STRATEGY), (6, zlib.Z_FIXED),
                                    (6, zlib.Z_HUFFMAN_ONLY), (6, zlib.Z_RLE)]:
                with self.subTest(size=len(plain), level=level, strategy=strategy):
                    codec = zlib.compressobj(level, zlib.DEFLATED, 15, 8, strategy)
                    encoded = codec.compress(plain) + codec.flush()
                    self.assertEqual(decode(encoded), plain)

    def test_multiblock_streams(self):
        codec = zlib.compressobj(6)
        chunks = [bytes([n]) * (1000 + n) for n in range(1, 80)]
        encoded = b"".join(codec.compress(chunk) + codec.flush(zlib.Z_SYNC_FLUSH) for chunk in chunks)
        encoded += codec.flush()
        self.assertEqual(decode(encoded), b"".join(chunks))

    def test_checksums(self):
        rng = random.Random(929)
        for n in [0, 1, 255, 5552, 65536, 100000]:
            data = rng.randbytes(n)
            self.assertEqual(struct.unpack("<I", decode(data, "crc"))[0], binascii.crc32(data))
            self.assertEqual(struct.unpack("<I", decode(data, "adler"))[0], zlib.adler32(data))

    def test_truncated_stream_and_bad_checksum(self):
        data = zlib.compress(b"bounded decoder\n" * 300)
        for end in range(len(data)):
            decode(data[:end], success=False)
        decode(data[:-1] + bytes([data[-1] ^ 1]), success=False)
        decode(data + b"junk", success=False)
        decode(b"\x78\x20" + data[2:], success=False)

    def test_random_valid_streams(self):
        rng = random.Random(701)
        for _ in range(50):
            data = rng.randbytes(rng.randrange(1, 500)) * rng.randrange(1, 100)
            self.assertEqual(decode(zlib.compress(data, rng.randrange(10))), data)

    def test_invalid_streams_fail_without_crashing(self):
        rng = random.Random(854)
        for _ in range(100):
            data = b"\x78\x9c" + rng.randbytes(rng.randrange(2, 80)) + b"\0\0\0\1"
            try:
                expected = zlib.decompress(data)
            except zlib.error:
                decode(data, success=False)
            else:
                self.assertEqual(decode(data), expected)


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", binascii.crc32(kind + data))


def make_png(width, height, color_type, depth, samples, *, interlace=False, filters=(0,), palette=None, transparency=None):
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[color_type]
    bpp = max(1, (channels * depth + 7) // 8)
    passes = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
              (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)] if interlace else [(0, 0, 1, 1)]
    payload = bytearray()
    row_number = 0
    for sx, sy, dx, dy in passes:
        if sx >= width or sy >= height:
            continue
        previous = None
        for yy in range(sy, height, dy):
            values = [value for xx in range(sx, width, dx) for value in samples[yy * width + xx]]
            if depth == 8:
                row = bytes(values)
            elif depth == 16:
                row = b"".join(struct.pack(">H", value) for value in values)
            else:
                row = bytearray((len(values) * depth + 7) // 8)
                for ii, value in enumerate(values):
                    row[ii * depth // 8] |= value << (8 - depth - (ii * depth % 8))
                row = bytes(row)
            filtered = bytearray(row)
            method = filters[row_number % len(filters)]
            for ii, value in enumerate(row):
                left = row[ii - bpp] if ii >= bpp else 0
                above = previous[ii] if previous else 0
                upper_left = previous[ii - bpp] if previous and ii >= bpp else 0
                if method == 0:
                    prediction = 0
                elif method == 1:
                    prediction = left
                elif method == 2:
                    prediction = above
                elif method == 3:
                    prediction = (left + above) // 2
                else:
                    p = left + above - upper_left
                    distances = [abs(p - left), abs(p - above), abs(p - upper_left)]
                    prediction = [left, above, upper_left][distances.index(min(distances))]
                filtered[ii] = (value - prediction) & 255
            payload += bytes([method]) + filtered
            previous = row
            row_number += 1
    result = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, depth, color_type, 0, 0, int(interlace)))
    if palette is not None:
        result += chunk(b"PLTE", bytes(component for color in palette for component in color))
    if transparency is not None:
        if color_type == 3:
            result += chunk(b"tRNS", bytes(transparency))
        else:
            result += chunk(b"tRNS", b"".join(struct.pack(">H", value) for value in transparency))
    compressed = zlib.compress(payload)
    # Split across deflate/header boundaries to verify IDAT concatenation.
    result += b"".join(chunk(b"IDAT", compressed[ii:ii + 17]) for ii in range(0, len(compressed), 17))
    return result + chunk(b"IEND", b"")


class PngTests(unittest.TestCase):
    def test_all_color_depth_filter_interlace_combinations(self):
        rng = random.Random(18304)
        for color_type, channels, depths in [(0, 1, [1, 2, 4, 8, 16]), (2, 3, [8, 16]),
                                             (3, 1, [1, 2, 4, 8]), (4, 2, [8, 16]), (6, 4, [8, 16])]:
            for depth in depths:
                maximum = (1 << depth) - 1
                samples = [tuple(rng.randrange(maximum + 1) for _ in range(channels)) for _ in range(13 * 9)]
                palette = [tuple(rng.randrange(256) for _ in range(3)) for _ in range(maximum + 1)] if color_type == 3 else None
                alpha = [rng.randrange(256) for _ in palette] if palette else None
                expected = bytearray()
                scale = lambda value: value >> 8 if depth == 16 else value * 255 // maximum
                for sample in samples:
                    if color_type == 0:
                        expected += bytes([scale(sample[0])] * 3 + [255])
                    elif color_type == 2:
                        expected += bytes([scale(value) for value in sample] + [255])
                    elif color_type == 3:
                        expected += bytes([*palette[sample[0]], alpha[sample[0]]])
                    elif color_type == 4:
                        expected += bytes([scale(sample[0])] * 3 + [scale(sample[1])])
                    else:
                        expected += bytes(scale(value) for value in sample)
                for interlace in [False, True]:
                    with self.subTest(type=color_type, depth=depth, adam7=interlace):
                        encoded = make_png(13, 9, color_type, depth, samples, interlace=interlace,
                                           filters=(0, 1, 2, 3, 4), palette=palette, transparency=alpha)
                        self.assertEqual(decode(encoded, "png"), struct.pack("<II", 13, 9) + expected)

    def test_small_adam7_images_and_transparency_keys(self):
        for width, height in [(1, 1), (1, 8), (8, 1), (2, 3)]:
            samples = [(10, 20, 30)] * (width * height)
            encoded = make_png(width, height, 2, 8, samples, interlace=True, filters=(4,), transparency=(10, 20, 30))
            self.assertEqual(decode(encoded, "png"), struct.pack("<II", width, height) + bytes([10, 20, 30, 0]) * width * height)
        for depth in [1, 2, 4, 8, 16]:
            encoded = make_png(3, 1, 0, depth, [(0,), (1,), (0,)], transparency=(1,))
            scale = 1 >> 8 if depth == 16 else 255 // ((1 << depth) - 1)
            self.assertEqual(decode(encoded, "png"), struct.pack("<II", 3, 1) + bytes([0, 0, 0, 255, scale, scale, scale, 0, 0, 0, 0, 255]))

    def test_crc_order_dimensions_filters_and_truncation_rejected(self):
        valid = make_png(2, 2, 6, 8, [(12, 45, 222, 134)] * 4)
        for end in range(len(valid)):
            decode(valid[:end], "png", success=False)
        broken = bytearray(valid)
        broken[44] ^= 1
        decode(bytes(broken), "png", success=False)
        signature = valid[:8]
        for width, height in [(0, 1), (1, 0), (8193, 1), (8192, 8192)]:
            bad = signature + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            bad += chunk(b"IDAT", zlib.compress(b"\0\0\0\0\0")) + chunk(b"IEND", b"")
            decode(bad, "png", success=False)
        header = signature + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
        for bad in [header + chunk(b"IDAT", zlib.compress(b"\x05\0\0\0\0")) + chunk(b"IEND", b""),
                    header + chunk(b"NOPE", b"") + chunk(b"IDAT", zlib.compress(b"\0\0\0\0\0")) + chunk(b"IEND", b""),
                    header + chunk(b"IDAT", b"a") + chunk(b"tEXt", b"key\0value") + chunk(b"IDAT", b"b") + chunk(b"IEND", b"")]:
            decode(bad, "png", success=False)


class SixelTests(unittest.TestCase):
    def test_raster_repeat_color_and_transparency(self):
        body = b'"1;1;4;6#1;2;100;0;0!2~#2;2;0;100;0!2~'
        expected = bytes([255, 0, 0, 255]) * 2 + bytes([0, 255, 0, 255]) * 2
        self.assertEqual(decode(body, "sixel"), struct.pack("<III", 4, 6, 1) + expected * 6)
        body = b'"1;1;2;2#1;2;100;0;0@'
        red = bytes([255, 0, 0, 255])
        self.assertEqual(decode(body, "sixel"), struct.pack("<III", 2, 2, 1) + red + bytes(12))
        self.assertEqual(decode(body, "so"), struct.pack("<III", 2, 2, 1) + red + bytes([22, 26, 35, 255]) * 3)

    def test_all_sixel_bits_and_carriage_overprint(self):
        body = b'#1;2;0;0;100' + bytes(range(63, 127))
        pixels = bytearray()
        for yy in range(6):
            for xx in range(64):
                pixels += bytes([0, 0, 255, 255]) if xx & (1 << yy) else bytes(4)
        self.assertEqual(decode(body, "sixel"), struct.pack("<III", 64, 6, 1) + pixels)
        self.assertEqual(decode(b'#1;2;100;0;0~$#2;2;0;100;0@', "sixel"),
                         struct.pack("<III", 1, 6, 1) + bytes([0, 255, 0, 255]) + bytes([255, 0, 0, 255]) * 5)

    def test_palette_changes_affect_current_image_and_aspect(self):
        self.assertEqual(decode(b'#1;2;100;0;0@#1;2;0;0;100', "sixel"),
                         struct.pack("<III", 1, 1, 1) + bytes([0, 0, 255, 255]))
        self.assertEqual(decode(b'"3;1;1;2#1;2;100;100;100B', "sixel"),
                         struct.pack("<III", 1, 2, 3) + bytes([255, 255, 255, 255]) * 2)

    def test_dec_hls_colors(self):
        for hue, rgb in [(0, (0, 0, 255)), (60, (255, 0, 255)), (120, (255, 0, 0)),
                         (180, (255, 255, 0)), (240, (0, 255, 0)), (300, (0, 255, 255))]:
            data = f'#1;1;{hue};50;100@'.encode()
            self.assertEqual(decode(data, "sixel"), struct.pack("<III", 1, 1, 1) + bytes([*rgb, 255]))

    def test_embedded_controls_and_new_rows(self):
        data = b'#1;2;10\n0;0;0@-@'
        self.assertEqual(decode(data, "sixel"), struct.pack("<III", 1, 7, 1) + bytes([255, 0, 0, 255]) + bytes(20) + bytes([255, 0, 0, 255]))

    def test_malformed_dimensions_and_work_are_bounded(self):
        for data in [b'!', b'!12', b'!12$', b'#256@', b'#1;3;0;0;0@', b'#1;2;100@',
                     b'"1;1;8193;1', b'"1;1;8192;8192', b'"65;1;1;1', b'@"1;1;1;1',
                     b'!4294967296@', b'@!4294967295@', b'!8193?', b'"1;1;1;8193']:
            with self.subTest(data=data):
                decode(data, "sixel", success=False)
if __name__ == "__main__":
    build()
    unittest.main(verbosity=2)
