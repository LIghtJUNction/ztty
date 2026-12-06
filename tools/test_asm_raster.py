#!/usr/bin/env python3
"""Verify native shaping-to-pixels integration, cell geometry, and cache invalidation.

The shaper itself has independent HarfBuzz/FriBidi coverage in tests/core. This
suite composes its public glyph records independently to verify that the native
renderer uses those records, positions, complete graphemes and font fallbacks.
"""
import ctypes as C
from pathlib import Path
import unittest
from asm_font_fixtures import resolve_font

from asm_frontend_test_support import build, var
from test_asm_frontend import Bitmap
from test_asm_native_ui import Surface

class Glyph(C.Structure):
    _fields_=[('gid',C.c_uint),('cluster',C.c_uint)]+[(x,C.c_int) for x in ('xa','ya','xo','yo')]

class RasterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lib=build()
        cls.lib.font_shape.argtypes=[C.c_void_p,C.c_void_p,C.c_size_t,C.c_uint,C.c_void_p,C.c_size_t]
        cls.lib.font_shape.restype=C.c_long
        cls.lib.frontend_draw_text.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_void_p,C.c_size_t,C.c_uint]
        cls.lib.frontend_resolve_cluster.argtypes=[C.c_void_p,C.c_size_t]
        cls.lib.frontend_resolve_cluster.restype=C.c_long
        cls.lib.term_row.argtypes=[C.c_uint];cls.lib.term_row.restype=C.c_void_p
        cls.lib.frontend_font_config(b'monospace:pixelsize=32')
        assert cls.lib.frontend_init()==0

    def setUp(self):
        self.lib.frontend_ui_shutdown()
        self.lib.frontend_scene_invalidate()
        self.assertEqual(self.lib.term_init(40,4),0)
        var(self.lib,'term_cursor_visible',0)
        var(self.lib,'frontend_selection_valid',0)
        var(self.lib,'frontend_paint_active',1)
        var(self.lib,'frontend_opacity',255)

    def font(self,path,pixels=32):
        path=resolve_font(path)
        self.assertTrue(Path(path).is_file(),path)
        self.assertEqual(self.lib.frontend_font_config(f'{path}:pixelsize={pixels}'.encode()),0)
        self.assertEqual(self.lib.frontend_font_reload(),0)
        return C.c_void_p.in_dll(self.lib,'frontend_font_face').value

    def surface(self,width=800,height=200,pad=0,background=0xff161a23):
        # An intentionally wider stride catches writes that assume tight rows.
        stride=width+11
        pixels=(C.c_uint32*(stride*height))(*([0x31415926]*(stride*height)))
        for y in range(height):
            for x in range(width):pixels[y*stride+x]=background
        s=Surface(C.addressof(pixels),width,height,stride*4,var(self.lib,'frontend_cell_width'),var(self.lib,'frontend_cell_height'),pad,pad,0)
        return pixels,s

    def shape(self,face,text):
        text=text.encode() if isinstance(text,str) else text
        out=(Glyph*16384)()
        n=self.lib.font_shape(face,text,len(text),var(self.lib,'frontend_font_pixels'),out,16384)
        self.assertGreaterEqual(n,0)
        return [Glyph.from_buffer_copy(out[i]) for i in range(n)]

    def blit(self,expected,surface,face,glyph,x,baseline,fg,scale=65536):
        ptr=self.lib.font_raster_color(face,glyph,var(self.lib,'frontend_font_pixels'),0,fg)
        self.assertGreater(ptr,0)
        b=Bitmap.from_address(ptr)
        data=C.string_at(b.data,b.height*b.stride)
        width=(b.width*scale+32768)>>16
        if not width:return
        x+=(b.left*scale+32768)>>16
        top=baseline-b.top
        for dy in range(b.height):
            yy=top+dy
            if not 0<=yy<surface.height:continue
            for dx in range(width):
                xx=x+dx
                if not 0<=xx<surface.width:continue
                sx=dx*b.width//width
                if b.format:
                    src=int.from_bytes(data[dy*b.stride+sx*4:dy*b.stride+sx*4+4],'little')
                    a=src>>24
                else:
                    a=data[dy*b.stride+sx];src=0xff000000|fg
                if not a:continue
                idx=yy*(surface.stride//4)+xx
                dst=expected[idx]
                out=0
                for shift in (0,8,16,24):
                    p=((src>>shift)&255)*(255 if b.format else a)+((dst>>shift)&255)*(255-a)
                    # Exact divide-by-255 round used by all premultiplied paths.
                    p+=128;p=(p+(p>>8))>>8
                    out|=p<<shift
                expected[idx]=out

    def check_span(self,path,text):
        face=self.font(path)
        glyphs=self.shape(face,text)
        self.assertTrue(glyphs)
        pixels,s=self.surface(background=0x80402010)
        expected=list(pixels)
        raw=text.encode();fg=0xb0d8fc;x=17;y=11
        pen=x*64
        for g in glyphs:
            self.blit(expected,s,face,g.gid,(pen+g.xo+32)>>6,y+var(self.lib,'frontend_ascent')-((g.yo+32)>>6),fg)
            pen+=g.xa
        self.lib.frontend_draw_text(C.byref(s),x,y,raw,len(raw),fg)
        self.assertEqual(list(pixels),expected,(path,text))
        self.assertTrue(any(p not in (0x80402010,0x31415926) for p in pixels))

    def test_joined_arabic_marks_and_ligatures_reach_pixels(self):
        for family,text in [('NotoSansArabic','السَّلَامُ عَلَيْكُمْ'),('NotoNaskhArabic','لَا بِسْمِ اللَّهِ')]:
            with self.subTest(family=family):self.check_span(f'/usr/share/fonts/truetype/noto/{family}-Regular.ttf',text)

    def test_indic_southeast_asian_and_hebrew_shaped_spans(self):
        for family,text in [('NotoSansDevanagari','क्षेत्र हिन्दी'),('NotoSansKhmer','ខ្មែរ'),('NotoSansMyanmar','မြန်မာ'),('NotoSansHebrew','שָׁלוֹם')]:
            with self.subTest(family=family):self.check_span(f'/usr/share/fonts/truetype/noto/{family}-Regular.ttf',text)

    def test_latin_ligature_and_negative_origin_clipping(self):
        path='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
        self.check_span(path,'office ffi A\u0301')
        face=C.c_void_p.in_dll(self.lib,'frontend_font_face').value
        pixels,s=self.surface(width=100,height=50)
        expected=list(pixels);text=b'ffi';pen=-7*64
        for g in self.shape(face,text):
            self.blit(expected,s,face,g.gid,(pen+g.xo+32)>>6,-3+var(self.lib,'frontend_ascent')-((g.yo+32)>>6),0xffffff)
            pen+=g.xa
        self.lib.frontend_draw_text(C.byref(s),-7,-3,text,len(text),0xffffff)
        self.assertEqual(list(pixels),expected)

    def test_complete_emoji_cluster_uses_color_ligature_and_two_cell_geometry(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',32)
        for text in ['👩\u200d💻','🇹🇼','1\ufe0f\u20e3','🏳️\u200d🌈']:
            with self.subTest(text=text):
                self.assertEqual(self.lib.term_init(2,1),0);var(self.lib,'term_cursor_visible',0)
                raw=text.encode();self.lib.term_feed(raw,len(raw))
                cell=self.lib.term_row(0)
                self.assertEqual(C.c_ubyte.from_address(cell+22).value,2)
                face=self.lib.frontend_resolve_cluster(raw,len(raw))
                glyphs=self.shape(face,raw)
                self.assertEqual(len(glyphs),1)
                cw=var(self.lib,'frontend_cell_width');ch=var(self.lib,'frontend_cell_height')
                bg=var(self.lib,'frontend_background')|0xff000000
                pixels,s=self.surface(width=cw*2+8,height=ch+8,pad=4,background=bg)
                expected=list(pixels)
                g=glyphs[0];scale=min(1048576,(cw*2*64*65536)//abs(g.xa))
                fg=C.c_uint.from_address(cell+12).value
                self.blit(expected,s,face,g.gid,4+((g.xo*scale+2097152)>>22),4+var(self.lib,'frontend_ascent')-((g.yo+32)>>6),fg,scale)
                self.assertEqual(self.lib.frontend_paint(C.byref(s)),0)
                self.assertEqual(list(pixels),expected,text)
                colors={p&0xffffff for p in pixels if p not in (bg,0x31415926)}
                self.assertGreater(len(colors),20)

    def test_variation_selectors_choose_text_or_color_face(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf')
        for text,color in [('☀\ufe0e',False),('☀\ufe0f',True),('❤\ufe0e',False),('❤\ufe0f',True)]:
            raw=text.encode();face=self.lib.frontend_resolve_cluster(raw,len(raw))
            self.assertGreater(face,0)
            has_color=any(C.c_void_p.from_address(face+n).value for n in (208,240,272))
            self.assertEqual(has_color,color,text)

    def test_shape_cache_exact_repaint_and_font_generation(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf')
        pixels,s=self.surface();raw=b'office cache 529'
        hits=lambda:C.c_uint64.in_dll(self.lib,'frontend_shape_cache_hits').value
        misses=lambda:C.c_uint64.in_dll(self.lib,'frontend_shape_cache_misses').value
        self.lib.frontend_draw_text(C.byref(s),0,0,raw,len(raw),0xffffff)
        h,m=hits(),misses()
        self.lib.frontend_draw_text(C.byref(s),0,0,raw,len(raw),0xffffff)
        self.assertGreater(hits(),h);self.assertEqual(misses(),m)
        self.lib.frontend_font_config((resolve_font('DejaVuSans.ttf')+':pixelsize=33').encode())
        self.assertEqual(self.lib.frontend_font_reload(),0)
        self.lib.frontend_draw_text(C.byref(s),0,0,raw,len(raw),0xffffff)
        self.assertGreater(misses(),m)

    def test_kitty_placeholder_is_not_drawn_as_notdef(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',20)
        self.lib.term_init(2,1);var(self.lib,'term_cursor_visible',0)
        raw=chr(0x10eeee).encode();self.lib.term_feed(raw,len(raw))
        pixels,s=self.surface(width=80,height=50,pad=4)
        self.lib.frontend_paint(C.byref(s))
        bg=var(self.lib,'frontend_background')|0xff000000
        self.assertTrue(all(pixels[y*(s.stride//4)+x]==bg for y in range(s.height) for x in range(s.width)))

if __name__=='__main__':unittest.main()
