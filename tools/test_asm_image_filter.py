#!/usr/bin/env python3
"""Check real image sampling and both draw paths against a rational oracle.

The adapter supplies only a scene and already-resolved placement geometry.
Production assembly performs clipping, crop addressing, sampling and blending.
The oracle integrates four premultiplied samples with exact Fraction weights;
two levels of 8-bit interpolation may differ by at most two channel units.
"""
from __future__ import annotations

import ctypes as C
from fractions import Fraction
import os
from pathlib import Path
import random
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = r'''
#include <stdint.h>
#include <string.h>
unsigned term_cols = 128, term_rows = 128, term_alt_active, gfx_virtual_seen;
uint64_t gfx_revision;
unsigned char gfx_images[256*80], gfx_placements[1024*96], scene[544];
void *gfx_scene(void) { return scene; }
void gfx_placeholder_invalidate(void) {}
void gfx_placeholder_refresh(void) {}
void gfx_draw_virtual(void *a, void *b) { (void)a; (void)b; }
unsigned term_graphics_history(void) { return 0; }
void frontend_device_rect(void *surface, void *rect) { (void)surface; (void)rect; }
void *frontend_device_surface(void *surface, void *copy) { (void)copy; return surface; }
int gfx_find(unsigned id, unsigned number) {
    (void)number;
    unsigned used, image_id;
    memcpy(&used, gfx_images+40, 4);
    memcpy(&image_id, gfx_images+16, 4);
    return used && id == image_id ? 0 : -1;
}
'''
GEOMETRY = r'''
.text
.global gfx_rect
gfx_rect:
    movslq 16(%rdi),%rax
    movslq 20(%rdi),%rdx
    mov 40(%rdi),%r8d
    mov 44(%rdi),%r9d
    clc
    ret
.section .note.GNU-stack,"",@progbits
'''


class Surface(C.Structure):
    _fields_ = [('pixels', C.c_void_p)] + [(name, C.c_uint32) for name in
        ('width', 'height', 'stride', 'cw', 'ch', 'px', 'py')]


class Image(C.Structure):
    _fields_ = [('pixels', C.c_void_p), ('size', C.c_uint64)] + [
        (name, C.c_uint32) for name in ('id', 'number', 'width', 'height',
        'generation', 'scene', 'used', 'frames', 'first', 'current', 'state',
        'limit', 'remaining', 'anonymous')] + [('deadline', C.c_uint64)]


def round_half_up(value):
    return (value.numerator * 2 + value.denominator) // (value.denominator * 2)


def unpack(pixel):
    return tuple((pixel >> shift) & 255 for shift in (16, 8, 0, 24))


def pack(channels):
    r, g, b, a = channels
    return (a << 24) | (r << 16) | (g << 8) | b


def axis(position, source, target):
    coordinate = max(Fraction(0), min(Fraction(source - 1),
        Fraction((2 * position + 1) * source, 2 * target) - Fraction(1, 2)))
    # The public kernel uses eight fractional bits, independent of assembly.
    coordinate = Fraction(int(coordinate * 256), 256)
    low = int(coordinate)
    return low, min(low + 1, source - 1), coordinate - low


def oracle_pixel(source, width, crop, target, position, background):
    sx, sy, sw, sh = crop
    tw, th = target
    x, y = position
    dst = unpack(background)
    if (sw, sh) == (tw, th):
        src = source[(sy + y) * width + sx + x]
        return pack([round_half_up(Fraction(src[c] * src[3] + dst[c] * (255-src[3]), 255))
                     for c in range(3)] +
                    [src[3] + round_half_up(Fraction(dst[3] * (255-src[3]), 255))])
    x0, x1, fx = axis(x, sw, tw)
    y0, y1, fy = axis(y, sh, th)
    weighted = [Fraction(0)] * 4
    for ix, wx in ((x0, 1-fx), (x1, fx)):
        for iy, wy in ((y0, 1-fy), (y1, fy)):
            src = source[(sy+iy)*width+sx+ix]
            premul = [round_half_up(Fraction(c * src[3], 255)) for c in src[:3]] + [src[3]]
            for channel in range(4):
                weighted[channel] += premul[channel] * wx * wy
    sample = [round_half_up(c) for c in weighted]
    return pack([min(255, sample[c] + round_half_up(Fraction(dst[c] * (255-sample[3]), 255)))
                 for c in range(4)])


class ImageFilter(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory(prefix='ztty-image-filter-')
        folder = Path(cls.folder.name)
        (folder/'adapter.c').write_text(ADAPTER)
        (folder/'geometry.s').write_text(GEOMETRY)
        sources = [ROOT/'src'/name for name in
                   ('graphics_filter.s', 'graphics_paint.s', 'frontend_image.s')]
        subprocess.run([os.environ.get('CC', 'cc'), '-shared', '-fPIC', '-Wl,-Bsymbolic',
                        '-Wa,-I'+str(ROOT/'include'), *map(str, sources),
                        str(folder/'adapter.c'), str(folder/'geometry.s'),
                        '-o', str(folder/'filter.so')], check=True, capture_output=True)
        cls.lib = C.CDLL(str(folder/'filter.so'))
        cls.lib.gfx_draw.argtypes = [C.c_void_p, C.c_void_p]
        cls.lib.frontend_draw_image.argtypes = [C.c_void_p, C.c_uint, C.c_uint64, C.c_void_p]
        cls.lib.frontend_draw_image.restype = C.c_int
        cls.lib.gfx_filter_axis.argtypes = [C.c_uint, C.c_uint, C.c_uint]
        cls.lib.gfx_filter_axis.restype = C.c_uint

    @classmethod
    def tearDownClass(cls):
        cls.folder.cleanup()

    def install(self, pixels, width, height):
        storage = C.create_string_buffer(bytes(v for p in pixels for v in p))
        image = Image.in_dll(self.lib, 'gfx_images')
        image.pixels, image.size = C.addressof(storage), width*height*4
        image.id, image.generation, image.used = 42, 7, 1
        image.width, image.height = width, height
        return storage

    def compare(self, source, size, crop, target, origin=(1, 2), background=0x80402010, ui=False):
        width, height = size
        storage = self.install(source, width, height)
        dw, dh = 19, 17
        stride = dw + 3
        pixels = (C.c_uint32*(stride*dh))(*([background]*(stride*dh)))
        surface = Surface(C.addressof(pixels), dw, dh, stride*4, 1, 1, 0, 0)
        x, y = origin
        tw, th = target
        if ui:
            rect = (C.c_int*4)(x, y, tw, th)
            self.assertEqual(self.lib.frontend_draw_image(C.byref(surface),42,2**64-1,rect),1)
            if tw*height <= th*width:
                th = max(1, tw*height//width)
            else:
                tw = max(1, th*width//height)
        else:
            placement = (C.c_int*24)()
            placement[0], placement[1] = 1, 0
            placement[4], placement[5] = x, y
            placement[6], placement[7], placement[8], placement[9] = crop
            placement[10], placement[11] = tw, th
            self.lib.gfx_draw(placement, C.byref(surface))
        for py in range(dh):
            for px in range(stride):
                got = pixels[py*stride+px]
                if px < dw and 0 <= px-x < tw and 0 <= py-y < th:
                    expected = oracle_pixel(source,width,crop,(tw,th),(px-x,py-y),background)
                    tolerance = 0 if crop[2:] == (tw,th) else 2
                    self.assertLessEqual(max(abs(a-b) for a,b in zip(unpack(got),unpack(expected))),tolerance,
                        (size,crop,(tw,th),origin,(px,py),hex(got),hex(expected),ui))
                    self.assertTrue(all(c <= unpack(got)[3] for c in unpack(got)[:3]))
                else:
                    self.assertEqual(got,background,(px,py,ui))
        self.assertEqual(C.string_at(storage,width*height*4),bytes(v for p in source for v in p))
        return list(pixels)

    def test_center_coordinates_and_clamped_edges(self):
        for source in (1,2,3,17,8192):
            for target in (1,2,3,13,65535):
                for x in sorted({0,target//3,target//2,target-1}):
                    lo, hi, phase = axis(x,source,target)
                    self.assertEqual(self.lib.gfx_filter_axis(x,source,target),lo|(int(phase*256)<<16))

    def test_both_paths_up_down_and_one_to_one(self):
        rng = random.Random(817)
        for size in ((1,1),(2,1),(3,2),(8,5),(17,9)):
            source = [tuple(rng.randrange(256) for _ in range(4)) for _ in range(size[0]*size[1])]
            crop = (0,0,*size)
            for target in (size,(1,1),(4,3),(13,11)):
                for ui in (False,True):
                    with self.subTest(size=size,target=target,ui=ui):
                        self.compare(source,size,crop,target,ui=ui)

    def test_crop_edge_clamp_and_destination_clip(self):
        rng = random.Random(934)
        source = [tuple(rng.randrange(256) for _ in range(4)) for _ in range(7*5)]
        for crop in ((2,1,3,2),(6,4,1,1),(0,0,7,5)):
            for origin in ((-3,-2),(17,15),(0,0)):
                self.compare(source,(7,5),crop,(8,7),origin)
        self.compare(source,(7,5),(0,0,7,5),(21,15),(-4,-3),ui=True)

    def test_transparent_color_never_leaks_and_opaque_remains_opaque(self):
        source = [(255,0,0,0),(0,0,255,255)]
        for ui in (False,True):
            pixels = self.compare(source,(2,1),(0,0,2,1),(9,5),(0,0),0,ui)
            for pixel in pixels:
                self.assertEqual(pixel & 0xffff00,0)
            opaque = [(12,34,56,255)]*6
            pixels = self.compare(opaque,(3,2),(0,0,3,2),(9,6),(0,0),0,ui)
            self.assertEqual(pixels[0],0xff0c2238)

    def test_fully_transparent_samples_preserve_translucent_destination(self):
        source = [(255,64,128,0),(0,255,12,0),(90,0,255,0),(255,255,255,0)]
        for ui in (False,True):
            pixels = self.compare(source,(2,2),(0,0,2,2),(11,11),(0,0),0x80402010,ui)
            self.assertEqual(set(pixels),{0x80402010})


if __name__ == '__main__':
    unittest.main(verbosity=2)
