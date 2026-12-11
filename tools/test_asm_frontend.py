#!/usr/bin/env python3
"""Exercise the production font, XKB and keyboard assembly against references.

Libraries in this process are test oracles/adapters only. The shipped program is
still assembled and statically linked directly by scripts/build.sh.
"""
import ctypes as C
import hashlib
import re
from pathlib import Path
import struct
import tempfile
import unittest

from asm_frontend_test_support import build, var, XkbReference
from asm_font_fixtures import resolve_font

LIB = None

class Bitmap(C.Structure):
    _fields_ = [("data", C.c_void_p), ("width", C.c_uint), ("height", C.c_uint),
                ("stride", C.c_uint), ("left", C.c_int), ("top", C.c_int),
                ("advance", C.c_int), ("format", C.c_uint), ("reserved", C.c_uint)]

class FontTests(unittest.TestCase):
    def check_font(self, path, text):
        path=resolve_font(path)
        from PIL import ImageFont
        from fontTools.ttLib import TTFont
        self.assertTrue(Path(path).is_file(), path)
        face = LIB.font_open(path.encode(), 0)
        self.assertGreater(face, 0)
        reference = TTFont(path, fontNumber=0)
        try:
            cmap = reference.getBestCmap()
            for cp, name in cmap.items():
                if cp < 1024 or cp % 71 == 0:
                    gid = LIB.font_glyph(face, cp)
                    self.assertEqual(gid, reference.getGlyphID(name), hex(cp))
                    self.assertEqual(LIB.font_advance(face, gid), reference['hmtx'][name][0])
                    bitmap = LIB.font_raster(face, gid, 24, 0)
                    self.assertGreater(bitmap, 0, (hex(cp), bitmap))
                    b = Bitmap.from_address(bitmap)
                    self.assertLessEqual(b.width, 512)
                    self.assertLessEqual(b.height, 512)
                    self.assertGreaterEqual(b.stride, b.width)
            ref = ImageFont.truetype(path, 64, index=0)
            for char in text:
                gid = LIB.font_glyph(face, ord(char))
                self.assertGreater(gid, 0)
                bitmap = LIB.font_raster(face, gid, 64, 0)
                self.assertGreater(bitmap, 0)
                b = Bitmap.from_address(bitmap)
                ours = C.string_at(b.data, b.height * b.stride)
                mask, offset = ref.getmask2(char, mode='L', anchor='ls')
                w, h = mask.size
                ref_bytes = bytes(mask)
                self.assertTrue(any(ours), char)
                ratio = sum(ours) / max(sum(ref_bytes), 1)
                self.assertTrue(.70 < ratio < 1.30, (char, ratio))
                overlap = total = 0
                for y in range(min(-b.top, offset[1]), max(b.height-b.top, h+offset[1])):
                    for x in range(min(b.left, offset[0]), max(b.left+b.width, offset[0]+w)):
                        a = ours[(y+b.top)*b.stride+x-b.left] if 0 <= y+b.top < b.height and 0 <= x-b.left < b.width else 0
                        r = ref_bytes[(y-offset[1])*w+x-offset[0]] if 0 <= y-offset[1] < h and 0 <= x-offset[0] < w else 0
                        overlap += min(a, r)
                        total += max(a, r)
                self.assertGreater(overlap / max(total, 1), .65, char)
        finally:
            reference.close()
            LIB.font_close(face)

    def test_truetype_compounds_against_freetype(self):
        self.check_font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf', 'AgéÅǵǟ')

    def test_cff_type2_against_freetype(self):
        self.check_font('/usr/share/fonts/opentype/urw-base35/NimbusMonoPS-Regular.otf', 'AgéÅǻ')

    def test_cid_cff_collection_against_freetype(self):
        self.check_font('/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc', '中文汉語あ한')

    def test_malformed_font_directory_rejected(self):
        original = Path(resolve_font('DejaVuSansMono.ttf')).read_bytes()
        cases = [b'', b'\0'*11, original[:12], original[:31]]
        broken = bytearray(original)
        struct.pack_into('>I', broken, 20, 0xfffffff0)
        cases.append(bytes(broken))
        broken = bytearray(original)
        struct.pack_into('>I', broken, 24, 0xffffffff)
        cases.append(bytes(broken))
        with tempfile.TemporaryDirectory() as temp:
            for i, data in enumerate(cases):
                file = Path(temp)/f'bad-{i}.ttf'; file.write_bytes(data)
                result = LIB.font_open(str(file).encode(), 0)
                if result > 0: LIB.font_close(result)
                self.assertLess(result, 0, i)

    def test_cache_and_size_limits(self):
        face = LIB.font_open(resolve_font('DejaVuSansMono.ttf').encode(), 0)
        try:
            gid = LIB.font_glyph(face, ord('A'))
            self.assertLess(LIB.font_raster(face, gid, 257, 0), 0)
            normal = Bitmap.from_address(LIB.font_raster(face, gid, 32, 0))
            alpha = sum(C.string_at(normal.data, normal.stride*normal.height))
            bold = Bitmap.from_address(LIB.font_raster(face, gid, 32, 1))
            self.assertGreater(sum(C.string_at(bold.data, bold.stride*bold.height)), alpha)
            bitmap = LIB.font_raster(face, gid, 32, 1)
            self.assertEqual(bitmap, LIB.font_raster(face, gid, 32, 1))
        finally:
            LIB.font_close(face)

class ColorFontTests(unittest.TestCase):
    def make_font(self):
        from fontTools.fontBuilder import FontBuilder
        from fontTools.pens.ttGlyphPen import TTGlyphPen
        builder = FontBuilder(64, isTTF=True)
        names = ['.notdef', 'space', 'A', 'B', 'C']
        builder.setupGlyphOrder(names)
        glyphs = {}
        for name in names:
            pen = TTGlyphPen(None)
            if name in ('B', 'C'):
                origin = 0 if name == 'B' else 16
                pen.moveTo((origin, origin)); pen.lineTo((origin+32, origin))
                pen.lineTo((origin+32, origin+32)); pen.lineTo((origin, origin+32))
                pen.closePath()
            glyphs[name] = pen.glyph()
        builder.setupGlyf(glyphs)
        builder.setupHorizontalMetrics({name:(64,0) for name in names})
        builder.setupHorizontalHeader(ascent=48, descent=-16)
        builder.setupCharacterMap({32:'space',65:'A',66:'B',67:'C'})
        builder.setupNameTable({'familyName':'ztty color fixture', 'styleName':'Regular',
            'uniqueFontIdentifier':'ztty-color-fixture', 'fullName':'ztty color fixture',
            'psName':'ZttyColorFixture'})
        builder.setupOS2(sTypoAscender=48,sTypoDescender=-16,usWinAscent=48,usWinDescent=16)
        builder.setupPost(); builder.setupMaxp()
        return builder.font

    def bitmap(self, face, scalar, pixels, fg=0xffffff):
        gid = LIB.font_glyph(face, scalar)
        result = LIB.font_raster_color(face,gid,pixels,0,fg)
        self.assertGreater(result,0,(scalar,pixels,result))
        b = Bitmap.from_address(result)
        return b, C.string_at(b.data,b.stride*b.height)

    def test_actual_cbdt_png_pixels_and_area_resampling(self):
        from fontTools.ttLib import TTFont
        from PIL import Image
        import io
        path = resolve_font('NotoColorEmoji.ttf')
        face = LIB.font_open(path.encode(),0)
        self.assertGreater(face,0)
        font = TTFont(path)
        try:
            for scalar in (0x1f600,0x1f355,0x2764):
                name = font.getBestCmap()[scalar]
                glyph = font['CBDT'].strikeData[0][name]; glyph.ensureDecompiled()
                ref = Image.open(io.BytesIO(glyph.imageData)).convert('RGBA')
                b, actual = self.bitmap(face,scalar,109)
                self.assertEqual(b.format,1)
                self.assertEqual((b.width,b.height),ref.size)
                expected=bytearray()
                for red,green,blue,alpha in struct.iter_unpack("4B", ref.tobytes()):
                    expected.extend(((blue*alpha+127)//255,(green*alpha+127)//255,
                                     (red*alpha+127)//255,alpha))
                self.assertEqual(actual,bytes(expected))
                b, scaled = self.bitmap(face,scalar,24)
                self.assertLess(b.width,64); self.assertLess(b.height,64)
                self.assertTrue(any(scaled))
                self.assertTrue(all(max(scaled[i:i+3])<=scaled[i+3] for i in range(0,len(scaled),4)))
                target = Image.frombytes('RGBA',ref.size,bytes(expected)).resize((b.width,b.height),Image.Resampling.BOX)
                delta=sum(abs(a-b) for a,b in zip(scaled,target.tobytes()))/len(scaled)
                self.assertLess(delta,12)
        finally:
            font.close(); LIB.font_close(face)

    def test_colr_layers_alpha_and_foreground_palette(self):
        from fontTools.colorLib.builder import buildCOLR,buildCPAL
        font=self.make_font()
        font['COLR']=buildCOLR({'A':[('B',0),('C',1)]},version=0)
        font['CPAL']=buildCPAL([[(1.,0.,0.,1.),(0.,0.,1.,.5)]])
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'colr.ttf';font.save(path)
            face=LIB.font_open(str(path).encode(),0)
            self.assertGreater(face,0)
            try:
                b,pixels=self.bitmap(face,65,64)
                self.assertEqual((b.width,b.height,b.left,b.top,b.format),(48,48,0,48,1))
                expected=bytearray()
                for y in range(48):
                    for x in range(48):
                        bottom=(x<32 and y>=16)
                        upper=(x>=16 and y<32)
                        expected.extend((128 if upper else 0,0,
                            (127 if upper else 255) if bottom else 0,
                            255 if bottom else (128 if upper else 0)))
                self.assertEqual(pixels,bytes(expected))
            finally: LIB.font_close(face)
            font['COLR']=buildCOLR({'A':[('B',0xffff)]},version=0)
            font.save(path);face=LIB.font_open(str(path).encode(),0)
            try:
                _,green=self.bitmap(face,65,64,0x00ff00)
                _,blue=self.bitmap(face,65,64,0x0000ff)
                self.assertEqual(green,bytes((0,255,0,255))*1024)
                self.assertEqual(blue,bytes((255,0,0,255))*1024)
            finally:LIB.font_close(face)

    def test_sbix_png_and_duplicate(self):
        from fontTools.ttLib import newTable
        from fontTools.ttLib.tables.sbixStrike import Strike
        from fontTools.ttLib.tables.sbixGlyph import Glyph
        from PIL import Image
        import io
        font=self.make_font(); table=newTable('sbix');table.version=1;table.flags=1
        strike=Strike(ppem=64,resolution=96)
        raw=bytes((255,0,0,255,0,255,0,128,0,0,255,0,32,64,96,255))*3
        stream=io.BytesIO();Image.frombytes('RGBA',(4,3),raw).save(stream,format='PNG')
        strike.glyphs={'A':Glyph(glyphName='A',originOffsetX=2,originOffsetY=5,graphicType='png ',imageData=stream.getvalue()),
                       'B':Glyph(glyphName='B',originOffsetX=2,originOffsetY=5,graphicType='dupe',referenceGlyphName='A')}
        table.strikes={64:strike};font['sbix']=table
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'sbix.ttf';font.save(path);face=LIB.font_open(str(path).encode(),0)
            self.assertGreater(face,0)
            try:
                b,pixels=self.bitmap(face,65,64)
                self.assertEqual((b.width,b.height,b.left,b.top,b.format),(4,3,2,8,1))
                expected=bytes((0,0,255,255,0,128,0,128,0,0,0,0,96,64,32,255))*3
                self.assertEqual(pixels,expected)
                b2,duplicate=self.bitmap(face,66,64)
                self.assertEqual((b2.left,b2.top),(2,8))
                self.assertEqual(duplicate,pixels)
            finally:LIB.font_close(face)

    def test_cmap14_default_and_nondefault_variants(self):
        from fontTools.ttLib.tables._c_m_a_p import CmapSubtable
        font=self.make_font();uvs=CmapSubtable.newSubtable(14)
        uvs.platformID=0;uvs.platEncID=5;uvs.language=0;uvs.cmap={}
        uvs.uvsDict={0xfe0f:[(65,'B'),(67,None)],0xe0100:[(65,'C')]}
        font['cmap'].tables.append(uvs)
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)/'uvs.ttf';font.save(path);face=LIB.font_open(str(path).encode(),0)
            self.assertGreater(face,0)
            try:
                self.assertEqual(LIB.font_glyph_variant(face,65,0xfe0f),font.getGlyphID('B'))
                self.assertEqual(LIB.font_glyph_variant(face,67,0xfe0f),font.getGlyphID('C'))
                self.assertEqual(LIB.font_glyph_variant(face,65,0xe0100),font.getGlyphID('C'))
                self.assertEqual(LIB.font_glyph_variant(face,66,0xfe0f),0)
                self.assertEqual(LIB.font_glyph_variant(face,65,0xfe0e),0)
                path.write_bytes(b'')
                # Font data is an immutable pread snapshot, so replacing or
                # truncating its source cannot SIGBUS a live frontend.
                b,pixels=self.bitmap(face,66,64)
                self.assertTrue(any(pixels))
            finally:LIB.font_close(face)

class KeyboardTests(unittest.TestCase):
    def setUp(self):
        for name in ('term_keyboard_flags', 'frontend_key_base', 'frontend_key_shifted',
                     'frontend_key_physical', 'frontend_read_only', 'frontend_workspace',
                     'frontend_action', 'frontend_action_arg'):
            var(LIB, name, 0)
        var(LIB, 'term_modes', 1)
        LIB.frontend_input_reset()

    def key(self, keysym, unicode=0, mods=0, action=1, capacity=128):
        out = C.create_string_buffer(b'Z'*128, 129)
        n = LIB.frontend_key(keysym, unicode, mods, action, out, capacity)
        if n < 0:
            self.assertEqual(out.raw[:128], b'Z'*128)
            return n
        return out.raw[:n]

    def test_legacy_text_controls_and_functions(self):
        for sym, scalar, mods, expected in [
            (ord('a'), ord('a'), 0, b'a'), (ord('a'), ord('a'), 4, b'\1'),
            (ord('a'), ord('a'), 2, b'\x1ba'), (0x0101f600, 0x1f600, 0, '😀'.encode()),
            (0xff0d, 13, 0, b'\r'), (0xff09, 9, 1, b'\x1b[Z'),
            (0xff08, 8, 0, b'\x7f'), (0xff08, 8, 4, b'\b'),
            (0xff52, 0, 0, b'\x1b[A'), (0xff52, 0, 4, b'\x1b[1;5A'),
            (0xffbe, 0, 0, b'\x1bOP'), (0xffc0, 0, 0, b'\x1bOR'),
            (0xffc2, 0, 0, b'\x1b[15~'), (0xffc9, 0, 0, b'\x1b[24~'),
        ]:
            self.assertEqual(self.key(sym, scalar, mods), expected, hex(sym))
        var(LIB, 'term_modes', 3)
        self.assertEqual(self.key(0xff52), b'\x1bOA')
        self.assertEqual(self.key(ord('x'), ord('x'), action=0), b'')
        self.assertEqual(self.key(0xff52, capacity=2), -28)

    def test_dead_key_composition_and_noncomposition(self):
        self.assertEqual(self.key(0xfe51), b'')
        self.assertEqual(self.key(ord('e'), ord('e')), 'é'.encode())
        self.assertEqual(self.key(0xfe51), b'')
        self.assertEqual(self.key(32, 32), '´'.encode())
        self.assertEqual(self.key(0xfe51), b'')
        self.assertEqual(self.key(ord('q'), ord('q')), '´q'.encode())
        self.key(0xfe51); LIB.frontend_input_reset()
        self.assertEqual(self.key(ord('e'), ord('e')), b'e')

    def test_shift_enter_inserts_newline(self):
        self.assertEqual(self.key(0xff0d, 13, 1), b'\n')

    def test_shift_enter_modes_locks_and_key_events(self):
        for flags in range(32):
            if flags & 8:
                continue
            var(LIB, 'term_keyboard_flags', flags)
            for modes, payload in ((1, b'\n'), (65, b'\x1b[200~\n\x1b[201~')):
                var(LIB, 'term_modes', modes)
                for locks in (0, 64, 128, 192):
                    for action in (0, 1, 2):
                        with self.subTest(flags=flags, modes=modes, locks=locks, action=action):
                            self.assertEqual(self.key(0xff0d, 13, 1 | locks, action),
                                             payload if action else b'')

    def test_shift_enter_preserves_report_all(self):
        for flags in (8, 9, 10, 11, 12, 15, 24, 31):
            var(LIB, 'term_keyboard_flags', flags)
            for modes in (1, 65):
                var(LIB, 'term_modes', modes)
                for keysym, code in ((0xff0d, 13), (0xff8d, 57414)):
                    for action in (0, 1, 2):
                        event = ':3' if not action else (':2' if action == 2 else '')
                        expected = f'\x1b[{code};2{event if flags & 2 else ""}u'.encode()
                        if not action and not flags & 2:
                            expected = b''
                        with self.subTest(flags=flags, modes=modes, key=keysym, action=action):
                            self.assertEqual(self.key(keysym, 13, 1, action), expected)

    def test_shift_keypad_enter_legacy_modes(self):
        for flags in (0, 4, 16, 20):
            var(LIB, 'term_keyboard_flags', flags)
            for keypad in (0, 1024):
                for locks in (0, 64, 128, 192):
                    if keypad and not locks & 128:
                        continue
                    for paste in (0, 64):
                        var(LIB, 'term_modes', 1 | keypad | paste)
                        payload = b'\x1b[200~\n\x1b[201~' if paste else b'\n'
                        for action in (0, 1, 2):
                            with self.subTest(flags=flags, keypad=keypad, locks=locks,
                                              paste=paste, action=action):
                                self.assertEqual(self.key(0xff8d, 13, 1 | locks, action),
                                                 payload if action else b'')
        for flags, keypad, expected in ((0, 1024, b'\r'), (1, 0, b'\x1b[57414;2u'),
                                        (2, 0, b'\r'), (3, 0, b'\x1b[57414;2u')):
            var(LIB, 'term_keyboard_flags', flags)
            var(LIB, 'term_modes', 65 | keypad)
            with self.subTest(flags=flags, keypad=keypad):
                self.assertEqual(self.key(0xff8d, 13, 1), expected)

    def test_shift_enter_capacity_is_atomic(self):
        for modes, payload in ((1, b'\n'), (65, b'\x1b[200~\n\x1b[201~')):
            var(LIB, 'term_modes', modes)
            for keysym in (0xff0d, 0xff8d):
                for capacity in range(len(payload)):
                    with self.subTest(modes=modes, key=keysym, capacity=capacity):
                        self.assertEqual(self.key(keysym, 13, 1, capacity=capacity), -28)
                self.assertEqual(self.key(keysym, 13, 1, capacity=len(payload)), payload)
                self.assertEqual(self.key(keysym, 13, 1, action=0, capacity=0), b'')
        self.assertEqual(self.key(0xff0d, 13), b'\r')

    def test_shift_enter_respects_observers_shortcuts_and_other_modifiers(self):
        var(LIB, 'term_modes', 65)
        var(LIB, 'frontend_read_only', 1)
        for keysym in (0xff0d, 0xff8d):
            for action in (0, 1, 2):
                self.assertEqual(self.key(keysym, 13, 1, action), b'')
        var(LIB, 'frontend_workspace', 1)
        self.assertEqual(self.key(0xff0d, 13, 5), b'')
        self.assertEqual(var(LIB, 'frontend_action'), 10)
        var(LIB, 'frontend_read_only', 0)
        var(LIB, 'frontend_action', 0)
        for mods, expected in ((0, b'\r'), (2, b'\x1b\r'), (3, b'\x1b\r'),
                               (4, b'\r'), (9, b'\r'), (17, b'\r'), (33, b'\r')):
            with self.subTest(mods=mods):
                self.assertEqual(self.key(0xff0d, 13, mods), expected)
        self.assertEqual(var(LIB, 'frontend_action'), 0)

    def test_kitty_flags_release_repeat_alternates(self):
        var(LIB, 'term_keyboard_flags', 1)
        var(LIB, 'frontend_key_base', ord('a'))
        self.assertEqual(self.key(ord('A'), ord('A'), 5), b'\x1b[97;6u')
        self.assertEqual(self.key(0xff1b, 27), b'\x1b[27;1u')
        self.assertEqual(self.key(0xff0d, 13), b'\r')
        var(LIB, 'term_keyboard_flags', 31)
        var(LIB, 'frontend_key_shifted', ord('A'))
        var(LIB, 'frontend_key_physical', ord('a'))
        self.assertEqual(self.key(ord('A'), ord('A'), 1), b'\x1b[97:65:97;2;65u')
        self.assertEqual(self.key(ord('A'), ord('A'), 1, 2), b'\x1b[97:65:97;2:2;65u')
        self.assertEqual(self.key(ord('A'), ord('A'), 1, 0), b'\x1b[97:65:97;2:3u')
        var(LIB, 'frontend_key_shifted', 0);var(LIB, 'frontend_key_physical', 0)
        self.assertEqual(self.key(0xffc0), b'\x1b[13;1~')

    def test_workspace_actions_and_observer_policy(self):
        var(LIB, 'frontend_read_only', 1)
        self.assertEqual(self.key(ord('x'), ord('x')), b'')
        var(LIB, 'frontend_workspace', 1)
        self.assertEqual(self.key(ord('T'), ord('T'), 5), b'')
        self.assertEqual(var(LIB, 'frontend_action'), 1)
        var(LIB, 'frontend_action', 0)
        self.key(ord('T'), ord('T'), 5, 2)
        self.assertEqual(var(LIB, 'frontend_action'), 0)
        self.key(0xff52, 0, 2)
        self.assertEqual(var(LIB, 'frontend_action'), 34)
        self.assertEqual(var(LIB, 'frontend_action_arg'), 2)

class XkbTests(unittest.TestCase):
    def test_unicode_latin1_names_have_canonical_keysyms(self):
        result=(C.c_uint*3)()
        ref=XkbReference('de')
        names={b'S':b'U0053',b's':b'U0073',b'space':b'U0020',
               b'nobreakspace':b'U00A0',b'adiaeresis':b'U00E4',
               b'0x53':b'U0053',b'0x73':b'U0073',b'0x20':b'U0020',
               b'0xa0':b'U00A0',b'0xe4':b'U00E4'}
        try:
            text=re.sub(rb'\b('+b'|'.join(names)+rb')\b',lambda m:names[m[0]],ref.text)
            self.assertTrue(b'U0053' in text,'reference map has no uppercase S fixture')
            self.assertEqual(LIB.xkb_load(text,len(text)),0)
            for mods in (0,1,2,3,4,16,128,129,130,131):
                LIB.xkb_update(mods,0,0,0)
                ref.lib.xkb_state_update_mask(ref.state,mods,0,0,0,0,0)
                for evdev in range(1,248):
                    LIB.test_xkb_key(evdev,result)
                    self.assertEqual(result[0],ref.lib.xkb_state_key_get_one_sym(ref.state,evdev+8),(mods,evdev))
        finally:ref.close()

    def test_numeric_group_serialization_matches_named_groups(self):
        result=(C.c_uint*3)()
        ref=XkbReference('us,ru')
        try:
            text=re.sub(rb'\[Group([1-4])\]',rb'[\1]',ref.text)
            self.assertEqual(LIB.xkb_load(text,len(text)),0)
            for group in (0,1):
                for mods in (0,1,2,3,4,16,17):
                    LIB.xkb_update(mods,0,0,group)
                    ref.lib.xkb_state_update_mask(ref.state,mods,0,0,0,0,group)
                    for evdev in range(1,248):
                        LIB.test_xkb_key(evdev,result)
                        self.assertEqual(result[0],ref.lib.xkb_state_key_get_one_sym(ref.state,evdev+8),(group,mods,evdev))
        finally:ref.close()

    def test_real_layouts_all_keys_and_modifier_combinations(self):
        result = (C.c_uint*3)()
        for layout, variant in [('us',None),('de',None),('fr',None),('ru',None),('us,ru',None),('us','intl')]:
            ref = XkbReference(layout, variant)
            try:
                self.assertEqual(LIB.xkb_load(ref.text, len(ref.text)), 0, layout)
                for mods in (0,1,2,3,4,8,16,17,18,128,129,130,131):
                    for group in range(2 if ',' in layout else 1):
                        LIB.xkb_update(mods,0,0,group)
                        ref.lib.xkb_state_update_mask(ref.state,mods,0,0,0,0,group)
                        for evdev in range(1,248):
                            LIB.test_xkb_key(evdev,result)
                            expected=ref.lib.xkb_state_key_get_one_sym(ref.state,evdev+8)
                            self.assertEqual(result[0],expected,(layout,variant,mods,group,evdev))
            finally:ref.close()

    def test_malformed_and_truncated_keymap_rejected(self):
        for text in (b'', b'\0', b'xkb_keymap {\0', b'xkb_keymap { /*unterminated\0'):
            self.assertLess(LIB.xkb_load(text,len(text)),0)

if __name__ == '__main__':
    LIB=build()
    unittest.main(verbosity=2)
