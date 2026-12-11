#!/usr/bin/env python3
"""Verify native shaping-to-pixels integration, cell geometry, and cache invalidation.

The shaper itself has independent HarfBuzz/FriBidi coverage in tests/core. This
suite composes its public glyph records independently to verify that the native
renderer uses those records, positions, complete graphemes and font fallbacks.
"""
import ctypes as C
import base64
from contextlib import contextmanager
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
from asm_font_fixtures import resolve_font

from asm_frontend_test_support import build, var
from test_asm_frontend import Bitmap
import test_asm_frontend as frontend_fixture
from test_asm_native_ui import Surface

ROOT = Path(__file__).resolve().parents[1]

class Glyph(C.Structure):
    _fields_=[('gid',C.c_uint),('cluster',C.c_uint)]+[(x,C.c_int) for x in ('xa','ya','xo','yo')]

class RasterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp=tempfile.TemporaryDirectory(prefix="ztty-raster-cache-")
        cls.addClassCleanup(temp.cleanup)
        source=Path(temp.name)/"raster.s"
        cls.cjk_source=Path(temp.name)/"SourceHanSansCN-Regular.otf"
        cls.cjk_arch=Path(temp.name)/"arch-noto.ttc"
        cls.cjk_debian=Path(temp.name)/"debian-noto.ttc"
        candidates=(ROOT/"include/font_fallback.inc").read_text()
        for original,replacement in (
            ("/usr/share/fonts/adobe-source-han-sans/SourceHanSansCN-Regular.otf",cls.cjk_source),
            ("/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",cls.cjk_arch),
            ("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",cls.cjk_debian)):
            candidates=candidates.replace(original,str(replacement))
        # Exercise the actual resolver with deterministic files, without
        # changing or depending on the machine's installed CJK packages.
        renderer=(ROOT/"src/raster.s").read_text().replace(
            '.include "font_fallback.inc"',candidates)
        source.write_text(renderer+r'''
.section .text
.globl test_resolve_cache_base
test_resolve_cache_base:
    lea .Lrs_resolve_cache(%rip),%rax
    ret
.globl test_resolver_fallback,test_resolver_scalar
test_resolver_fallback:
    mov %rdi,.Lr_fallbacks(%rip)
    mov %esi,.Lr_fallback_count(%rip)
    movl $1,.Lr_cjk_tried(%rip)
    movq $0,.Lr_cjk_face(%rip)
    movl $1,.Lr_catalog_ready(%rip)
    movl $0,.Lr_catalog_count(%rip)
    ret
test_resolver_scalar:
    push %rbx
    mov %rsi,%rbx
    call frontend_resolve
    mov %edx,(%rbx)
    pop %rbx
    ret

.globl test_blend_bitmap
test_blend_bitmap:
    movl $120,.Lrd_scale(%rip)
    mov %rdi,.Lr_surface(%rip)
    mov %rsi,%rdi
    mov %edx,%esi
    mov %ecx,%edx
    mov %r8d,%ecx
    mov %r9d,%r8d
    jmp .Lrs_blit

.globl test_idle_trim,test_idle_raster_scratch
test_idle_trim: jmp frontend_trim_scratch
test_idle_raster_scratch:
    lea .Lrs_run_text(%rip),%rax
    mov %rax,0(%rdi)
    lea .Lrs_next+16384*2(%rip),%rax
    mov %rax,8(%rdi)
    lea .Lrs_uncached(%rip),%rax
    mov %rax,16(%rdi)
    lea .Lrs_uncached+16384*24(%rip),%rax
    mov %rax,24(%rdi)
    ret

.globl test_fallback_count
test_fallback_count:
    mov .Lr_fallback_count(%rip),%eax
    ret

.globl test_font_catalog_reset,test_font_catalog_override
.globl test_font_catalog_ready,test_selected_font_name,test_probe_family
test_font_catalog_reset:
    movl $0,.Lr_catalog_ready(%rip)
    movl $0,.Lr_catalog_count(%rip)
    movl $0,.Lr_catalog_bytes(%rip)
    ret
test_font_catalog_override:
    mov %edx,%r8d
    mov %ecx,%r9d
    mov %rdi,%r10
    mov %rsi,%r11
    lea .Lr_catalog(%rip),%rdi
    mov %r10,%rsi
    mov %r9d,%ecx
    rep movsb
    lea .Lr_catalog_offsets(%rip),%rdi
    mov %r11,%rsi
    mov %r8d,%ecx
    rep movsl
    mov %r8d,.Lr_catalog_count(%rip)
    mov %r9d,.Lr_catalog_bytes(%rip)
    movl $1,.Lr_catalog_ready(%rip)
    ret
test_font_catalog_ready:
    mov .Lr_catalog_ready(%rip),%eax
    ret
test_selected_font_name:
    movq $0,(%rdi)
    mov frontend_font_face(%rip),%rax
    test %rax,%rax
    jz 1f
    mov F_NAME+8(%rax),%rdx
    mov %rdx,(%rdi)
    mov F_NAME(%rax),%rax
1:  ret
test_probe_family:
    push %rbx
    mov %rcx,%rbx
    xor %ecx,%ecx
    call .Lr_probe_family
    mov %edx,(%rbx)
    pop %rbx
    ret

''')
        cls.lib=build(overrides={"raster":source})
        cls.lib.frontend_init.argtypes=[]
        cls.lib.frontend_init.restype=C.c_long
        cls.lib.frontend_font_apply.argtypes=[C.c_char_p]
        cls.lib.frontend_font_apply.restype=C.c_int
        cls.lib.frontend_font_reload.argtypes=[]
        cls.lib.frontend_font_reload.restype=C.c_long
        cls.lib.test_font_catalog_reset.argtypes=[]
        cls.lib.test_font_catalog_reset.restype=None
        cls.lib.test_font_catalog_override.argtypes=[C.c_void_p,C.POINTER(C.c_uint32),C.c_uint,C.c_uint]
        cls.lib.test_font_catalog_override.restype=None
        cls.lib.test_font_catalog_ready.argtypes=[]
        cls.lib.test_font_catalog_ready.restype=C.c_uint
        cls.lib.test_selected_font_name.argtypes=[C.POINTER(C.c_size_t)]
        cls.lib.test_selected_font_name.restype=C.c_void_p
        cls.lib.test_probe_family.argtypes=[C.c_char_p,C.POINTER(C.c_char_p),C.c_uint,C.POINTER(C.c_uint)]
        cls.lib.test_probe_family.restype=C.c_long
        cls.lib.test_resolve_cache_base.restype=C.c_void_p
        cls.lib.test_resolver_scalar.argtypes=[C.c_uint,C.POINTER(C.c_uint)]
        cls.lib.test_resolver_scalar.restype=C.c_void_p
        cls.lib.test_fallback_count.argtypes=[]
        cls.lib.test_fallback_count.restype=C.c_uint
        cls.lib.test_blend_bitmap.argtypes=[C.c_void_p,C.c_void_p,C.c_int,C.c_int,C.c_uint,C.c_uint]
        cls.lib.test_blend_bitmap.restype=None
        cls.lib.test_idle_trim.restype=C.c_int
        cls.lib.test_idle_raster_scratch.argtypes=[C.c_void_p]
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

    def make_selection_font(self,family,advance,marker):
        font=frontend_fixture.ColorFontTests.make_font(self)
        names=font["name"]
        names.names.clear()
        postscript="".join(c for c in family if c.isalnum())+"-Regular"
        records={1:family,2:"Regular",3:postscript,4:family+" Regular",
                 6:postscript,16:family,17:"Regular"}
        for platform,encoding,language in ((1,0,0),(3,1,0x409)):
            for name_id,value in records.items():
                names.setName(value,name_id,platform,encoding,language)
        font["hmtx"].metrics["A"]=(advance,0)
        for table in font["cmap"].tables:
            if table.isUnicode():
                table.cmap[marker]="A"
        return font

    def write_selection_font(self,path,family,advance,marker):
        path=Path(path)
        path.parent.mkdir(parents=True,exist_ok=True)
        font=self.make_selection_font(family,advance,marker)
        try:
            font.save(str(path))
        finally:
            font.close()
        return path

    def selected_font_names(self):
        size=C.c_size_t()
        address=self.lib.test_selected_font_name(C.byref(size))
        self.assertTrue(address,"selected face has no name table")
        self.assertGreaterEqual(size.value,6)
        data=C.string_at(address,size.value)
        _,count,strings=struct.unpack_from(">HHH",data)
        self.assertLessEqual(6+12*count,len(data))
        names=set()
        for index in range(count):
            platform,encoding,language,name_id,length,offset=struct.unpack_from(
                ">HHHHHH",data,6+12*index)
            if name_id not in (1,16):
                continue
            start=strings+offset
            self.assertLessEqual(start+length,len(data))
            raw=data[start:start+length]
            if platform in (0,3):
                value=raw.decode("utf-16-be")
            elif platform==1:
                value=raw.decode("mac_roman")
            else:
                continue
            names.add(value)
        return frozenset(names)

    def select_font(self,description):
        self.assertEqual(self.lib.frontend_font_config(description.encode()),0)
        self.assertEqual(self.lib.frontend_font_reload(),0)
        self.assertEqual(self.lib.frontend_init(),0)
        face=C.c_void_p.in_dll(self.lib,"frontend_font_face").value
        self.assertTrue(face)
        return face

    def assert_selected_font(self,family,advance,marker,pixels):
        face=C.c_void_p.in_dll(self.lib,"frontend_font_face").value
        self.assertIn(family,self.selected_font_names())
        glyph=self.lib.font_glyph(face,marker)
        self.assertNotEqual(glyph,0,"selected face lacks its unique cmap marker")
        self.assertEqual(glyph,self.lib.font_glyph(face,ord("A")))
        self.assertEqual(self.lib.font_advance(face,glyph),advance)
        self.assertEqual(var(self.lib,"frontend_font_pixels"),pixels)

    def selected_font_identity(self):
        face=C.c_void_p.in_dll(self.lib,"frontend_font_face").value
        glyph=self.lib.font_glyph(face,ord("A"))
        self.assertNotEqual(glyph,0)
        return (self.selected_font_names(),self.lib.font_advance(face,glyph),
                var(self.lib,"frontend_font_pixels"))

    @contextmanager
    def font_selection_state(self,paths=None,environment=None):
        process_env=C.c_void_p.in_dll(self.lib,"process_env")
        saved_env=process_env.value
        entries=[f"{key}={value}".encode() for key,value in (environment or {}).items()]
        native_env=(C.c_char_p*(len(entries)+1))(*entries,None)
        process_env.value=C.addressof(native_env)
        self.lib.test_font_catalog_reset()
        try:
            if paths is not None:
                encoded=[str(Path(path)).encode()+b"\0" for path in paths]
                offsets=[]
                used=0
                for value in encoded:
                    offsets.append(used)
                    used+=len(value)
                self.assertLessEqual(len(offsets),2048)
                self.assertLessEqual(used,2048*1024)
                packed=C.create_string_buffer(b"".join(encoded))
                array=(C.c_uint32*max(1,len(offsets)))(*offsets)
                self.lib.test_font_catalog_override(packed,array,len(offsets),used)
            yield
        finally:
            process_env.value=saved_env
            self.lib.test_font_catalog_reset()
            self.select_font("monospace:pixelsize=32")

    @contextmanager
    def cjk_fixture_state(self):
        try:
            yield
        finally:
            self.select_font("monospace:pixelsize=32")
            for path in (self.cjk_source,self.cjk_arch,self.cjk_debian):
                path.unlink(missing_ok=True)

    def resolve_scalar(self,scalar):
        glyph=C.c_uint()
        face=self.lib.test_resolver_scalar(scalar,C.byref(glyph))
        self.assertTrue(face)
        self.assertNotEqual(glyph.value,0)
        return face,self.lib.font_advance(face,glyph.value)

    def save_collection(self,path,faces):
        from fontTools.ttLib import TTCollection
        collection=TTCollection()
        collection.fonts=faces
        try:
            collection.save(str(path))
        finally:
            collection.close()

    def test_cjk_prefers_regular_sans_before_an_already_loaded_serif(self):
        with tempfile.TemporaryDirectory(prefix="ztty-cjk-priority-") as temp:
            with self.cjk_fixture_state():
                root=Path(temp)
                primary=self.write_selection_font(root/"primary.ttf","ztty Latin Primary",37,0xe481)
                serif=self.make_selection_font("ztty Serif Distractor",71,0xe480)
                for table in serif["cmap"].tables:
                    if table.isUnicode():
                        table.cmap[0x4e2d]="A"
                serif_path=root/"serif.ttf"
                try:
                    serif.save(str(serif_path))
                finally:
                    serif.close()
                self.write_selection_font(self.cjk_source,"Source Han Sans CN",43,0x4e2d)
                with self.font_selection_state([serif_path,primary]):
                    self.select_font("ztty Latin Primary:pixelsize=23")
                    previous,advance=self.resolve_scalar(0xe480)
                    self.assertEqual(advance,71)
                    self.assertEqual(self.lib.test_fallback_count(),1,
                                     "a private-use symbol must not eagerly load CJK")
                    chosen,advance=self.resolve_scalar(0x4e2d)
                    self.assertNotEqual(chosen,previous)
                    self.assertEqual(advance,43)
                    self.assertEqual(self.lib.test_fallback_count(),2)
                    raw="中".encode()
                    self.assertEqual(self.lib.frontend_resolve_cluster(raw,len(raw)),chosen)
                    self.assertEqual(self.resolve_scalar(0x4e2d),(chosen,43))
                    self.assertEqual(self.lib.test_fallback_count(),2)

    def test_cjk_collection_selects_sc_by_name_at_different_face_indices(self):
        for distribution,sc_index in (("arch",1),("debian",0)):
            with self.subTest(distribution=distribution,sc_index=sc_index):
                with tempfile.TemporaryDirectory(prefix="ztty-cjk-collection-") as temp:
                    with self.cjk_fixture_state():
                        primary=self.write_selection_font(Path(temp)/"primary.ttf",
                                                          "ztty Latin Primary",37,0xe481)
                        faces=[self.make_selection_font("Noto Sans CJK JP",29,0x4e2d)]
                        faces.insert(sc_index,self.make_selection_font("Noto Sans CJK SC",61,0x4e2d))
                        self.save_collection(getattr(self,"cjk_"+distribution),faces)
                        with self.font_selection_state([primary]):
                            self.select_font("ztty Latin Primary:pixelsize=23")
                            _,advance=self.resolve_scalar(0x4e2d)
                            self.assertEqual(advance,61)
                            self.assertEqual(self.lib.test_fallback_count(),1)

    def test_cjk_invalid_file_and_collection_without_sc_keep_generic_fallback(self):
        with tempfile.TemporaryDirectory(prefix="ztty-cjk-missing-sc-") as temp:
            with self.cjk_fixture_state():
                root=Path(temp)
                primary=self.write_selection_font(root/"primary.ttf","ztty Latin Primary",37,0xe481)
                generic=self.write_selection_font(root/"generic.ttf","ztty Generic CJK",73,0x4e2d)
                self.cjk_source.write_bytes(b"not an OpenType font")
                self.save_collection(self.cjk_arch,
                    [self.make_selection_font("Noto Sans CJK JP",29,0x4e2d)])
                with self.font_selection_state([generic,primary]):
                    self.select_font("ztty Latin Primary:pixelsize=23")
                    _,advance=self.resolve_scalar(0x4e2d)
                    self.assertEqual(advance,73)
                    self.assertEqual(self.lib.test_fallback_count(),1)

    def test_cjk_primary_font_is_not_overridden(self):
        with tempfile.TemporaryDirectory(prefix="ztty-cjk-primary-") as temp:
            with self.cjk_fixture_state():
                primary=self.write_selection_font(Path(temp)/"primary.ttf",
                                                  "ztty Explicit CJK",67,0x4e2d)
                self.write_selection_font(self.cjk_source,"Source Han Sans CN",43,0x4e2d)
                with self.font_selection_state([primary]):
                    chosen=self.select_font("ztty Explicit CJK:pixelsize=23")
                    self.assertEqual(self.resolve_scalar(0x4e2d),(chosen,67))
                    self.assertEqual(self.lib.test_fallback_count(),0)

    def test_font_list_respects_preference_not_catalog_order(self):
        with tempfile.TemporaryDirectory(prefix="ztty-font-choice-") as temp:
            root=Path(temp)
            first=self.write_selection_font(root/"first.ttf","ztty First Choice",41,0xE401)
            second=self.write_selection_font(root/"second.ttf","ztty Second Choice",53,0xE402)
            with self.font_selection_state([second,first]):
                self.select_font("ztty First Choice,ztty Second Choice,monospace:pixelsize=23")
                self.assert_selected_font("ztty First Choice",41,0xE401,23)
                face=C.c_void_p.in_dll(self.lib,"frontend_font_face").value
                self.assertEqual(self.lib.font_glyph(face,0xE402),0)

    def test_actual_user_font_list_selects_first_available_family(self):
        with tempfile.TemporaryDirectory(prefix="ztty-font-user-list-") as temp:
            root=Path(temp)
            distractor=self.write_selection_font(root/"distractor.ttf","ztty List Distractor",47,0xE410)
            wanted=self.write_selection_font(root/"wanted.ttf","JetBrainsMono Nerd Font",59,0xE411)
            with self.font_selection_state([distractor,wanted]):
                self.select_font("JetBrains Mono,JetBrainsMono Nerd Font,Caskaydia Mono,"
                                 "Cascadia Mono,monospace:size=13")
                self.assert_selected_font("JetBrainsMono Nerd Font",59,0xE411,17)

    def test_font_list_trims_and_skips_empty_items(self):
        with tempfile.TemporaryDirectory(prefix="ztty-font-empty-items-") as temp:
            wanted=self.write_selection_font(Path(temp)/"wanted.ttf","ztty Second Choice",53,0xE420)
            with self.font_selection_state([wanted]):
                self.select_font(", , ztty Missing Choice ,, ZTTY-Second_Choice , ,monospace,:pixelsize=23")
                self.assert_selected_font("ztty Second Choice",53,0xE420,23)

    def test_missing_font_list_preserves_default_fallback(self):
        with tempfile.TemporaryDirectory(prefix="ztty-font-fallback-") as temp:
            other=self.write_selection_font(Path(temp)/"other.ttf","ztty Unrequested Choice",39,0xE430)
            with self.font_selection_state([other]):
                self.select_font("monospace:pixelsize=19")
                expected=self.selected_font_identity()
                for description in ("ztty Missing One,ztty Missing Two,monospace:pixelsize=19",
                                    "ztty Missing One,ztty Missing Two:pixelsize=19"):
                    with self.subTest(description=description):
                        self.select_font(description)
                        self.assertEqual(self.selected_font_identity(),expected)

    def test_monospace_keeps_catalog_discovery_lazy(self):
        with self.font_selection_state():
            self.assertEqual(self.lib.test_font_catalog_ready(),0)
            self.select_font("monospace:pixelsize=15")
            self.assertEqual(var(self.lib,"frontend_font_pixels"),15)
            self.assertEqual(self.lib.test_font_catalog_ready(),0)

    def test_font_family_selects_nonzero_collection_face(self):
        from fontTools.ttLib import TTCollection
        with tempfile.TemporaryDirectory(prefix="ztty-font-collection-") as temp:
            path=Path(temp)/"choices.ttc"
            collection=TTCollection()
            collection.fonts=[self.make_selection_font("ztty Collection First",37,0xE440),
                              self.make_selection_font("ztty Collection Second",61,0xE441)]
            try:
                collection.save(str(path))
            finally:
                collection.close()
            with self.font_selection_state([path]):
                self.select_font("ztty Collection Second,monospace:pixelsize=21")
                self.assert_selected_font("ztty Collection Second",61,0xE441,21)
                face=C.c_void_p.in_dll(self.lib,"frontend_font_face").value
                self.assertEqual(self.lib.font_glyph(face,0xE440),0)

    def test_user_font_directories_are_discovered(self):
        for kind,family,advance,marker in (("xdg","ztty XDG User Choice",45,0xE450),
                                         ("local","ztty Local User Choice",49,0xE451),
                                         ("legacy","ztty Legacy User Choice",57,0xE452)):
            with self.subTest(directory=kind):
                with tempfile.TemporaryDirectory(prefix="ztty-font-user-directory-") as temp:
                    root=Path(temp)
                    home=root/"home"
                    home.mkdir()
                    environment={"HOME":str(home)}
                    if kind=="xdg":
                        data=root/"custom-data"
                        environment["XDG_DATA_HOME"]=str(data)
                        directory=data/"fonts"
                    elif kind=="local":
                        directory=home/".local"/"share"/"fonts"
                    else:
                        directory=home/".fonts"
                    self.write_selection_font(directory/"nested"/"fixture.ttf",family,advance,marker)
                    with self.font_selection_state(environment=environment):
                        self.select_font(f"{family},monospace:pixelsize=22")
                        self.assert_selected_font(family,advance,marker,22)

    def test_invalid_preferred_collection_face_keeps_valid_fallbacks(self):
        from fontTools.ttLib import TTCollection
        for earlier_family,later_family,broken_index,description in (
                ("ztty Shared Choice","ztty Shared Choice",0,"ztty Shared Choice"),
                ("ztty Fallback Choice","ztty Preferred Choice",1,
                 "ztty Preferred Choice,ztty Fallback Choice")):
            with self.subTest(broken_face=broken_index):
                with tempfile.TemporaryDirectory(prefix="ztty-font-valid-face-") as temp:
                    path=Path(temp)/"mixed.ttc"
                    collection=TTCollection()
                    collection.fonts=[self.make_selection_font(earlier_family,43,0xE470),
                                      self.make_selection_font(later_family,59,0xE471)]
                    try:
                        collection.save(str(path))
                    finally:
                        collection.close()
                    data=bytearray(path.read_bytes())
                    face_offset=struct.unpack_from(">I",data,12+4*broken_index)[0]
                    table_count=struct.unpack_from(">H",data,face_offset+4)[0]
                    broken=False
                    for index in range(table_count):
                        entry=face_offset+12+16*index
                        if data[entry:entry+4]==b"head":
                            data[entry:entry+4]=b"none"
                            broken=True
                            break
                    self.assertTrue(broken)
                    path.write_bytes(data)
                    with self.font_selection_state([path]):
                        self.select_font(description+",monospace:pixelsize=23")
                        if broken_index==0:
                            self.assert_selected_font(later_family,59,0xE471,23)
                        else:
                            self.assert_selected_font(earlier_family,43,0xE470,23)

    def test_font_name_probe_rejects_truncated_and_out_of_bounds_tables(self):
        with tempfile.TemporaryDirectory(prefix="ztty-font-probe-") as temp:
            root=Path(temp)
            valid=self.write_selection_font(root/"valid.ttf","ztty Probe Choice",43,0xE460)
            data=valid.read_bytes()
            variants=[b"",data[:11],b"ttcf"+struct.pack(">II",0x10000,1000)]
            excessive=bytearray(data)
            struct.pack_into(">H",excessive,4,1025)
            variants.append(bytes(excessive))
            table_count=struct.unpack_from(">H",data,4)[0]
            for index in range(table_count):
                offset=12+16*index
                if data[offset:offset+4]==b"name":
                    outside=bytearray(data)
                    struct.pack_into(">II",outside,offset+8,len(data)+4,0xFFFFFFFF)
                    variants.append(bytes(outside))
                    break
            collection_count=4097
            face_offset=12+4*collection_count
            relocated=bytearray(data)
            for index in range(table_count):
                entry=12+16*index
                offset=struct.unpack_from(">I",relocated,entry+8)[0]
                struct.pack_into(">I",relocated,entry+8,offset+face_offset)
            variants.append(b"ttcf"+struct.pack(">II",0x10000,collection_count)
                            +struct.pack(">I",face_offset)*collection_count+relocated)
            self.assertEqual(len(variants),6)
            candidates=(C.c_char_p*1)(b"ztty Probe Choice")
            face_index=C.c_uint()
            for index,variant in enumerate(variants):
                with self.subTest(variant=index):
                    path=root/f"malformed-{index}.ttf"
                    path.write_bytes(variant)
                    self.assertEqual(self.lib.test_probe_family(
                        str(path).encode(),candidates,1,C.byref(face_index)),-1)
            self.assertEqual(self.lib.test_probe_family(
                str(valid).encode(),candidates,1,C.byref(face_index)),0)
            self.assertEqual(face_index.value,0)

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

    def blit(self,expected,surface,face,glyph,x,baseline,fg,scale=65536,pixels=None,offset=0):
        ptr=self.lib.font_raster_color(face,glyph,pixels or var(self.lib,'frontend_font_pixels'),0,fg)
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
                idx=offset+yy*(surface.stride//4)+xx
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

    @staticmethod
    def blend_reference(src,dst,alpha,color):
        if alpha==0:return dst
        if alpha==255:return src
        out=0
        for shift in (0,8,16,24):
            value=((src>>shift)&255)*(255 if color else alpha)
            value+=((dst>>shift)&255)*(255-alpha)+128
            # Keep wider channels and their OR spill for malformed premultiplied
            # input. Saturating each byte would change the existing result.
            out|=((value+(value>>8))>>8)<<shift
        return out&0xffffffff

    def check_bitmap_blend(self,values,format_=0,scale=65536,x=3,baseline=4,
                           left=0,top=0,fg=0x61b8f3,width=400,height=20):
        rows=len(values);cols=len(values[0]);color=format_==1
        source_stride=cols*(4 if color else 1)+7
        data=(C.c_ubyte*(source_stride*rows))()
        for sy,row in enumerate(values):
            self.assertEqual(len(row),cols)
            for sx,sample in enumerate(row):
                start=sy*source_stride+sx*(4 if color else 1)
                raw=sample.to_bytes(4 if color else 1,'little')
                data[start:start+len(raw)]=raw
        bitmap=Bitmap(C.addressof(data),cols,rows,source_stride,left,top,0,format_,0)
        stride=width+7;guard=16
        pixels=(C.c_uint32*(stride*height+2*guard))()
        backgrounds=(0,0xffffffff,0x8000ff01,0x01ff0080,0x55aa7f80)
        for i in range(len(pixels)):pixels[i]=backgrounds[i%len(backgrounds)]
        expected=list(pixels)
        surface=Surface(C.addressof(pixels)+guard*4,width,height,stride*4,1,1,0,0,0)
        scaled_width=(cols*scale+32768)>>16
        origin=x+((left*scale+32768)>>16)
        if scaled_width and (scale==65536 or scaled_width<=8192):
            for sy,row in enumerate(values):
                dy=baseline-top+sy
                if not 0<=dy<height:continue
                for dx in range(scaled_width):
                    xx=origin+dx
                    if not 0<=xx<width:continue
                    sample=row[dx*cols//scaled_width]
                    src=sample if color else fg|0xff000000
                    alpha=src>>24 if color else sample
                    idx=guard+dy*stride+xx
                    expected[idx]=self.blend_reference(src,expected[idx],alpha,color)
        before_source=bytes(data)
        self.lib.test_blend_bitmap(C.byref(surface),C.byref(bitmap),x,baseline,fg,scale)
        self.assertEqual(list(pixels),expected)
        self.assertEqual(bytes(data),before_source)

    def test_idle_scratch_keeps_cached_bitmap_and_complete_repaint(self):
        face=self.font('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',24)
        raw='office ffi A\u0301 AV To\r\n\x1b[1;3;4;9mclipped glyphs\x1b[0m'.encode()
        self.lib.term_feed(raw,len(raw))
        pixels,surface=self.surface(width=351,height=89,pad=2,background=0x80402010)
        self.assertEqual(self.lib.frontend_paint(C.byref(surface)),0)
        expected=bytes(pixels)
        gid=self.lib.font_glyph(face,65)
        address=self.lib.font_raster(face,gid,24,0)
        self.assertGreater(address,0)
        bitmap=Bitmap.from_address(address)
        descriptor=C.string_at(address,C.sizeof(Bitmap))
        contents=C.string_at(bitmap.data,bitmap.height*bitmap.stride)
        raw_bounds=(C.c_uint64*4)();self.lib.test_idle_raster_scratch(raw_bounds)
        ranges=[((raw_bounds[i]+4095)&-4096,raw_bounds[i+1]&-4096) for i in (0,2)]
        libc=C.CDLL(None,use_errno=True)
        libc.mincore.argtypes=[C.c_void_p,C.c_size_t,C.c_void_p]
        def resident():
            count=0
            for start,end in ranges:
                bits=(C.c_ubyte*((end-start)//4096))()
                self.assertEqual(libc.mincore(start,end-start,bits),0)
                count+=sum(value&1 for value in bits)
            return count
        self.assertGreater(resident(),0)
        for _ in range(2):
            self.assertEqual(self.lib.test_idle_trim(),0)
            self.assertEqual(resident(),0)
            self.assertEqual(C.string_at(address,len(descriptor)),descriptor)
            self.assertEqual(C.string_at(bitmap.data,len(contents)),contents)
        again,target=self.surface(width=351,height=89,pad=2,background=0x80402010)
        self.assertEqual(self.lib.frontend_paint(C.byref(target)),0)
        self.assertEqual(bytes(again),expected)
        self.assertGreater(resident(),0)
        # Repeated release does not make a following new cluster depend on
        # stale row/shape/outline bytes from the previous completed paint.
        self.assertEqual(self.lib.test_idle_trim(),0)
        raw='\x1b[3;1Hnew \u0394\u0416'.encode()
        self.lib.term_feed(raw,len(raw))
        self.assertEqual(self.lib.frontend_paint(C.byref(target)),0)
        self.assertNotEqual(bytes(again),expected)

    def test_bitmap_blend_all_gray_alpha_and_non_color_formats(self):
        values=[list(range(256)) for _ in range(5)]
        for format_ in (0,2,0xffffffff):
            for fg in (0,0xffffff,0x61b8f3):
                for scale in (65536,98304):
                    with self.subTest(format=format_,fg=fg,scale=scale):
                        self.check_bitmap_blend(values,format_,scale,fg=fg)

    def test_bitmap_blend_valid_and_invalid_premultiplied_rgba(self):
        values=[]
        for channel in range(3):
            valid=[];invalid=[]
            for alpha in range(256):
                rgb=[alpha,alpha//2,0]
                valid.append(sum(rgb[i]<<(8*i) for i in range(3))|(alpha<<24))
                rgb[channel]=255
                invalid.append(sum(rgb[i]<<(8*i) for i in range(3))|(alpha<<24))
            values.extend((valid,invalid))
        for scale in (65536,98304):
            with self.subTest(scale=scale):self.check_bitmap_blend(values,1,scale)
        # These wide intermediates deliberately spill across adjacent bytes.
        self.assertEqual(self.blend_reference(0x0100ffff,0xffffffff,1,True),0xfffffdfd)

    def test_bitmap_blend_clipping_stride_and_resampling_boundaries(self):
        gray=[[(x*73+y*41)&255 for x in range(19)] for y in range(17)]
        rgba=[[(alpha<<24)|((alpha//2)<<16)|(255<<8)|alpha for alpha in row] for row in gray]
        for format_,values in ((0,gray),(1,rgba)):
            for scale in (1,32768,65535,65536,65537,98304,1048576):
                for x,baseline in ((-3,8),(55,37)):
                    with self.subTest(format=format_,scale=scale,x=x,baseline=baseline):
                        self.check_bitmap_blend(values,format_,scale,x,baseline,
                                                left=-2,top=13,width=71,height=41)
        self.check_bitmap_blend([list(range(256))*2],0,1048576,x=-1,
                                baseline=1,width=8192,height=3)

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


    @staticmethod
    def resolver_bucket(raw):
        value=0xcbf29ce484222325
        for byte in raw:
            value=((value^byte)*0x100000001b3)&0xffffffffffffffff
        return value&255

    def resolver_bucket_samples(self):
        # Supplementary variation selectors are valid grapheme continuations
        # ignored by face coverage; every base remains a printable ASCII glyph.
        samples={}
        for scalar in range(33,127):
            for selector in range(0xe0100,0xe01f0):
                raw=(chr(scalar)+chr(selector)).encode()
                samples.setdefault(self.resolver_bucket(raw),raw)
        self.assertEqual(len(samples),256)
        return samples

    def test_ascii_color_primary_preserves_presentation_cache(self):
        from fontTools.colorLib.builder import buildCOLR,buildCPAL
        from test_asm_frontend import ColorFontTests
        font=ColorFontTests.make_font(self)
        font['COLR']=buildCOLR({'A':[('B',0)]},version=0)
        font['CPAL']=buildCPAL([[(1.,0.,0.,1.)]])
        with tempfile.TemporaryDirectory(prefix='ztty-resolver-color-') as temp:
            path=Path(temp)/'color.ttf';font.save(path)
            primary=self.font(str(path))
            fallback=self.lib.font_open(resolve_font('DejaVuSansMono.ttf').encode(),0)
            self.assertGreater(fallback,0)
            self.lib.test_resolver_fallback.argtypes=[C.c_void_p,C.c_uint]
            self.lib.test_resolver_fallback(fallback,1)
            self.assertEqual(self.lib.frontend_resolve_cluster(b'A',1),primary)
            self.assertEqual(self.lib.frontend_resolve_cluster(b'A\xef\xb8\x8e',4),fallback)
            # The scalar cache now holds the plain face; the complete-cluster
            # cache must still preserve the ordinary color presentation.
            self.assertEqual(self.lib.frontend_resolve_cluster(b'A',1),primary)

    def test_ascii_negative_scalar_checks_subsequently_added_face(self):
        from test_asm_frontend import ColorFontTests
        font=ColorFontTests.make_font(self)
        with tempfile.TemporaryDirectory(prefix='ztty-resolver-missing-') as temp:
            path=Path(temp)/'limited.ttf';font.save(path)
            primary=self.font(str(path))
            self.lib.test_resolver_fallback.argtypes=[C.c_void_p,C.c_uint]
            self.lib.test_resolver_fallback(None,0)
            self.lib.test_resolver_scalar.argtypes=[C.c_uint,C.c_void_p]
            self.lib.test_resolver_scalar.restype=C.c_void_p
            glyph=C.c_uint(0xffffffff)
            self.assertEqual(self.lib.test_resolver_scalar(ord('Z'),C.byref(glyph)),primary)
            self.assertEqual(glyph.value,0)
            fallback=self.lib.font_open(resolve_font('DejaVuSansMono.ttf').encode(),0)
            self.assertGreater(fallback,0)
            self.lib.test_resolver_fallback(fallback,1)
            self.assertEqual(self.lib.frontend_resolve_cluster(b'Z',1),fallback)

    def test_resolver_all_buckets_survive_font_generation(self):
        samples=self.resolver_bucket_samples()
        for path in ('DejaVuSansMono.ttf','DejaVuSans.ttf'):
            face=self.font(resolve_font(path))
            for raw in samples.values():
                self.assertEqual(self.lib.frontend_resolve_cluster(raw,len(raw)),face)
            for raw in reversed(tuple(samples.values())):
                self.assertEqual(self.lib.frontend_resolve_cluster(raw,len(raw)),face)

    def test_resolver_hash_collision_replaces_only_its_bucket(self):
        primary=self.font(resolve_font('DejaVuSansMono.ttf'))
        emoji='☀\ufe0f'.encode()
        latin=self.resolver_bucket_samples()[self.resolver_bucket(emoji)]
        for _ in range(3):
            self.assertEqual(self.lib.frontend_resolve_cluster(latin,len(latin)),primary)
            face=self.lib.frontend_resolve_cluster(emoji,len(emoji))
            self.assertGreater(face,0)
            self.assertNotEqual(face,primary)
            self.assertTrue(any(C.c_void_p.from_address(face+n).value for n in (208,240,272)))

    def test_resolver_one_grapheme_leaves_unused_cache_pages_unresident(self):
        probe=r'''
import ctypes as C
import os
import sys
lib=C.CDLL(sys.argv[1])
lib.frontend_font_config.argtypes=[C.c_char_p]
lib.frontend_resolve_cluster.argtypes=[C.c_void_p,C.c_size_t]
lib.frontend_resolve_cluster.restype=C.c_long
lib.test_resolve_cache_base.restype=C.c_void_p
assert lib.frontend_font_config((sys.argv[2]+":pixelsize=32").encode())==0
assert lib.frontend_init()==0
assert lib.frontend_resolve_cluster(b"A",1)>0
base=lib.test_resolve_cache_base()
page=os.sysconf("SC_PAGE_SIZE")
start=(base+288+page-1)&-page
end=(base+288*256)&-page
resident=(C.c_ubyte*((end-start)//page))()
libc=C.CDLL(None,use_errno=True)
libc.mincore.argtypes=[C.c_void_p,C.c_size_t,C.c_void_p]
assert libc.mincore(start,end-start,resident)==0
assert not any(value&1 for value in resident),list(resident)
'''
        result=subprocess.run([sys.executable,"-c",probe,str(self.lib._name),
                               resolve_font('DejaVuSansMono.ttf')],
                              capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)

    def test_font_apply_requires_complete_numbers_and_resets_omitted_size(self):
        with self.font_selection_state():
            path = resolve_font('DejaVuSansMono.ttf').encode()
            self.assertEqual(self.lib.frontend_font_apply(path + b':pixelsize=24.5:style=Book'), 0)
            for invalid in (b':pixelsize=31oops', b':size=20.', b':size=20.5px'):
                self.assertLess(self.lib.frontend_font_apply(path + invalid), 0)
                self.assertEqual(var(self.lib, 'frontend_font_pixels'), 24)
                self.assertEqual(var(self.lib, 'frontend_font_base_pixels'), 24)
            self.assertEqual(self.lib.frontend_font_apply(path), 0)
            self.assertEqual(var(self.lib, 'frontend_font_pixels'), 15)
            self.assertEqual(var(self.lib, 'frontend_font_base_pixels'), 15)

    def test_font_apply_rolls_back_family_and_zoom_on_parse_or_open_failure(self):
        with self.font_selection_state(), tempfile.TemporaryDirectory() as directory:
            path = resolve_font('DejaVuSansMono.ttf')
            self.assertEqual(self.lib.frontend_font_apply(f'{path}:pixelsize=18'.encode()), 0)
            var(self.lib, 'frontend_font_pixels', 25)
            self.assertEqual(self.lib.frontend_font_reload(), 0)
            original = self.selected_font_identity()
            for options in ('pixelsize=31:size=bad', 'pixelsize=31'):
                with self.subTest(options=options):
                    face = C.c_void_p.in_dll(self.lib, 'frontend_font_face').value
                    missing = f'{directory}/missing.ttf:{options}'.encode()
                    self.assertLess(self.lib.frontend_font_apply(missing), 0)
                    self.assertEqual(C.c_void_p.in_dll(self.lib, 'frontend_font_face').value, face)
                    self.assertEqual(var(self.lib, 'frontend_font_pixels'), 25)
                    self.assertEqual(var(self.lib, 'frontend_font_base_pixels'), 18)
                    # A subsequent zoom reopens the original path.
                    self.assertEqual(self.lib.frontend_font_reload(), 0)
                    self.assertEqual(self.selected_font_identity(), original)

    def test_cached_shape_survives_config_parsing_and_measurement(self):
        path=resolve_font('DejaVuSans.ttf')
        face=self.font(path)
        raw='office AV To A\u0301'.encode();fg=0xb0d8fc
        glyphs=self.shape(face,raw)
        pixels,s=self.surface(background=0x80402010)
        expected=list(pixels);pen=17*64
        for g in glyphs:
            self.blit(expected,s,face,g.gid,(pen+g.xo+32)>>6,
                      11+var(self.lib,'frontend_ascent')-((g.yo+32)>>6),fg)
            pen+=g.xa
        self.lib.frontend_draw_text(C.byref(s),17,11,raw,len(raw),fg)
        self.assertEqual(list(pixels),expected)
        # Exercise the maximum accepted copied string after glyph output has
        # entered the persistent arena. Unknown options leave metrics intact.
        prefix=path+':pixelsize=32:'
        self.assertEqual(self.lib.frontend_font_config((prefix+'x'*(4094-len(prefix))).encode()),0)
        self.lib.frontend_measure_text.argtypes=[C.c_void_p,C.c_size_t]
        self.lib.frontend_measure_text.restype=C.c_long
        before=bytes(pixels)
        self.assertEqual(self.lib.frontend_measure_text(raw,len(raw)),(pen-17*64+32)>>6)
        self.assertEqual(bytes(pixels),before)
        h=C.c_uint64.in_dll(self.lib,'frontend_shape_cache_hits').value
        pixels,s=self.surface(background=0x80402010)
        self.lib.frontend_draw_text(C.byref(s),17,11,raw,len(raw),fg)
        self.assertEqual(list(pixels),expected)
        self.assertGreater(C.c_uint64.in_dll(self.lib,'frontend_shape_cache_hits').value,h)

    def test_scaled_groups_preserve_later_cluster_boundaries(self):
        face=self.font(resolve_font('DejaVuSans.ttf'))
        raw=b'Wi.Am1,#xyz'
        self.assertEqual(self.lib.term_init(len(raw),1),0)
        var(self.lib,'term_cursor_visible',0);self.lib.term_feed(raw,len(raw))
        glyphs=self.shape(face,raw)
        boundaries=sorted({g.cluster for g in glyphs}|{len(raw)})
        cw,ch=var(self.lib,'frontend_cell_width'),var(self.lib,'frontend_cell_height')
        bg=var(self.lib,'frontend_background')|0xff000000
        pixels,s=self.surface(width=cw*len(raw)+8,height=ch+8,pad=4,background=bg)
        expected=list(pixels);index=0;scaled=0
        fg=C.c_uint.from_address(self.lib.term_row(0)+12).value
        while index<len(glyphs):
            start=index;cluster=glyphs[start].cluster
            while index<len(glyphs) and glyphs[index].cluster==cluster:index+=1
            group=glyphs[start:index];end=boundaries[boundaries.index(cluster)+1]
            advance=abs(sum(g.xa for g in group));scale=65536
            if advance:scale=min(1048576,((end-cluster)*cw*64*65536)//advance)
            scaled+=scale!=65536;pen=0
            for g in group:
                x=4+cluster*cw+(((pen+g.xo)*scale+2097152)>>22)
                self.blit(expected,s,face,g.gid,x,
                          4+var(self.lib,'frontend_ascent')-((g.yo+32)>>6),fg,scale)
                pen+=g.xa
        self.assertGreater(scaled,1)
        self.assertEqual(self.lib.frontend_paint(C.byref(s)),0)
        self.assertEqual(list(pixels),expected)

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


    def test_fractional_subsurface_glyphs_match_device_ppem_not_scaled_bitmap(self):
        face=self.font('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',15)
        lib=self.lib
        lib.frontend_paint_scaled.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_uint,C.c_uint]
        lib.frontend_paint_scaled.restype=C.c_long
        lib.frontend_draw_rect.argtypes=[C.c_void_p]+[C.c_int]*4+[C.c_uint]
        logical_metrics=tuple(var(lib,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height','frontend_ascent'))
        raw='office A\u0301 g'.encode();glyphs=self.shape(face,raw)
        hook=C.c_void_p.in_dll(lib,'frontend_paint_hook')
        old_hook=hook.value
        try:
            for density in (150,180,240):
                with self.subTest(density=density):
                    def edge(value):
                        return ((abs(value)*density+60)//120)*(1 if value>=0 else -1)
                    w,h=101,79;dw,dh=edge(w),edge(h)
                    stride=dw+11;sentinel=0x31415926;bg=0xff161a23;fg=0xb0d8fc
                    pixels=(C.c_uint32*(stride*dh))(*([sentinel]*(stride*dh)))
                    root=Surface(C.addressof(pixels),w,h,w*4,logical_metrics[1],logical_metrics[2],0,0,0)
                    # Non-integral scaled origins exercise nested pane clipping
                    # and rounding phase independently from root dimensions.
                    ox,oy,sw,sh=13,7,57,38
                    sub=Surface(root.pixels+oy*root.stride+ox*4,sw,sh,root.stride,
                                root.cell_w,root.cell_h,0,0,0)
                    callback_type=C.CFUNCTYPE(C.c_long,C.c_void_p)
                    @callback_type
                    def paint(_):
                        lib.frontend_draw_rect(C.byref(root),0,0,w,h,bg&0xffffff)
                        lib.frontend_draw_rect(C.byref(sub),-2,-1,8,9,0x804020)
                        lib.frontend_draw_text(C.byref(sub),-3,2,raw,len(raw),fg)
                        return 0
                    hook.value=C.cast(paint,C.c_void_p).value
                    expected=[sentinel]*(stride*dh)
                    for y in range(dh):
                        for x in range(dw):expected[y*stride+x]=bg
                    dx,dy=edge(ox),edge(oy)
                    subw,subh=edge(ox+sw)-dx,edge(oy+sh)-dy
                    device=Surface(root.pixels+dy*stride*4+dx*4,subw,subh,stride*4,0,0,0,0,0)
                    for y in range(max(0,edge(oy-1)-dy),min(subh,edge(oy+8)-dy)):
                        for x in range(max(0,edge(ox-2)-dx),min(subw,edge(ox+6)-dx)):
                            expected[(dy+y)*stride+dx+x]=0xff804020
                    pen=-3*64;ppem=edge(logical_metrics[0])
                    for g in glyphs:
                        x=(pen+g.xo+32)>>6
                        baseline=2+logical_metrics[3]-((g.yo+32)>>6)
                        self.blit(expected,device,face,g.gid,edge(ox+x)-dx,
                                  edge(oy+baseline)-dy,fg,pixels=ppem,offset=dy*stride+dx)
                        pen+=g.xa
                    self.assertEqual(lib.frontend_paint_scaled(C.byref(root),density,dw,dh,stride*4),0)
                    self.assertEqual(list(pixels),expected)
                    self.assertEqual(var(lib,'frontend_raster_pixels'),ppem)
                    self.assertEqual((var(lib,'frontend_surface_width'),var(lib,'frontend_surface_height')),(w,h))
                    self.assertEqual(tuple(var(lib,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height','frontend_ascent')),logical_metrics)
        finally:hook.value=old_hook

    def test_fractional_fixed_cells_and_color_glyphs_use_physical_rasters(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',20)
        lib=self.lib
        lib.frontend_paint_scaled.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_uint,C.c_uint]
        lib.frontend_paint_scaled.restype=C.c_long
        for text in ('M','👩\u200d💻'):
            with self.subTest(text=text):
                self.assertEqual(lib.term_init(2,1),0);var(lib,'term_cursor_visible',0)
                raw=text.encode();lib.term_feed(raw,len(raw))
                cell=lib.term_row(0);cells=C.c_ubyte.from_address(cell+22).value
                face=lib.frontend_resolve_cluster(raw,len(raw));glyphs=self.shape(face,raw)
                self.assertEqual(len(glyphs),1)
                cw,ch=var(lib,'frontend_cell_width'),var(lib,'frontend_cell_height')
                w,h=cw*2+8,ch+8;density=150
                edge=lambda v:(v*density+60)//120
                dw,dh=edge(w),edge(h);stride=dw+7;bg=var(lib,'frontend_background')|0xff000000
                pixels=(C.c_uint32*(stride*dh))(*([0x31415926]*(stride*dh)))
                root=Surface(C.addressof(pixels),w,h,w*4,cw,ch,4,4,0)
                expected=[0x31415926]*(stride*dh)
                for y in range(dh):
                    for x in range(dw):expected[y*stride+x]=bg
                device=Surface(root.pixels,dw,dh,stride*4,0,0,0,0,0)
                g=glyphs[0];fit=min(1048576,(cw*cells*64*65536)//abs(g.xa))
                x=4+((g.xo*fit+2097152)>>22)
                baseline=4+var(lib,'frontend_ascent')-((g.yo+32)>>6)
                self.blit(expected,device,face,g.gid,edge(x),edge(baseline),
                          C.c_uint.from_address(cell+12).value,fit,pixels=edge(var(lib,'frontend_font_pixels')))
                self.assertEqual(lib.frontend_paint_scaled(C.byref(root),density,dw,dh,stride*4),0)
                self.assertEqual(list(pixels),expected)


    def test_fractional_terminal_and_ui_images_share_device_edges(self):
        from test_asm_image_filter import oracle_pixel
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',15)
        lib=self.lib
        lib.frontend_paint_scaled.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_uint,C.c_uint]
        lib.frontend_paint_scaled.restype=C.c_long
        lib.frontend_draw_rect.argtypes=[C.c_void_p]+[C.c_int]*4+[C.c_uint]
        lib.frontend_draw_image.argtypes=[C.c_void_p,C.c_uint,C.c_uint64,C.c_void_p]
        lib.frontend_draw_image.restype=C.c_long
        hook=C.c_void_p.in_dll(lib,'frontend_paint_hook');old_hook=hook.value
        raw=bytes((255,0,0,255,0,0,255,255))
        edge=lambda v:(v*150+60)//120
        bg=var(lib,'frontend_background')|0xff000000
        try:
            for mode in ('terminal','ui'):
                with self.subTest(mode=mode):
                    lib.term_graphics_event(1,1,0,0)
                    lib.term_init(2,1);var(lib,'term_cursor_visible',0)
                    command=(b'a=T,f=32,s=2,v=1,i=42,q=2,c=2,r=1,C=1' if mode=='terminal'
                             else b'a=t,f=32,s=2,v=1,i=42,q=2')
                    data=b'\x1b_G'+command+b';'+base64.b64encode(raw)+b'\x1b\\'
                    lib.term_feed(data,len(data))
                    cw,ch=var(lib,'frontend_cell_width'),var(lib,'frontend_cell_height')
                    w,h=max(41,cw*2+9),max(31,ch+9);dw,dh=edge(w),edge(h);stride=dw+7
                    pixels=(C.c_uint32*(stride*dh))(*([0x31415926]*(stride*dh)))
                    root=Surface(C.addressof(pixels),w,h,w*4,cw,ch,3,3,0)
                    expected=[0x31415926]*(stride*dh)
                    for y in range(dh):
                        for x in range(dw):expected[y*stride+x]=bg
                    if mode=='terminal':
                        hook.value=None
                        self.assertEqual((var(lib,'term_cell_width'),var(lib,'term_cell_height')),(cw,ch))
                        # Kitty fits the 2:1 image inside the cell box and
                        # centers it; c/r do not request a stretched bitmap.
                        bw,bh=2*cw,ch
                        if bw<=2*bh:fw,fh=bw,max(1,bw//2)
                        else:fw,fh=bh*2,bh
                        ox,oy=(bw-fw+1)//2,(bh-fh+1)//2
                        x0,y0=edge(3+ox),edge(3+oy)
                        iw,ih=edge(3+ox+fw)-x0,edge(3+oy+fh)-y0
                        left,top,right,bottom=x0,y0,x0+iw,y0+ih
                    else:
                        ox,oy,sw,sh=3,5,31,21
                        sub=Surface(root.pixels+oy*root.stride+ox*4,sw,sh,root.stride,cw,ch,0,0,0)
                        rect=(C.c_int*4)(-2,1,16,13) # source aspect fit is 16x8
                        results=[]
                        @C.CFUNCTYPE(C.c_long,C.c_void_p)
                        def paint(_):
                            lib.frontend_draw_rect(C.byref(root),0,0,w,h,bg&0xffffff)
                            results.append(lib.frontend_draw_image(C.byref(sub),42,2**64-1,rect))
                            return 0
                        hook.value=C.cast(paint,C.c_void_p).value
                        x0,y0=edge(ox-2),edge(oy+1)
                        iw,ih=edge(ox+14)-x0,edge(oy+9)-y0
                        left,top=max(edge(ox),x0),max(edge(oy),y0)
                        right,bottom=min(edge(ox+sw),x0+iw),min(edge(oy+sh),y0+ih)
                    for y in range(top,bottom):
                        for x in range(left,right):
                            expected[y*stride+x]=oracle_pixel(
                                [(255,0,0,255),(0,0,255,255)],2,(0,0,2,1),
                                (iw,ih),(x-x0,y-y0),bg)
                    self.assertEqual(lib.frontend_paint_scaled(C.byref(root),150,dw,dh,stride*4),0)
                    self.assertEqual(list(pixels),expected)
                    if mode=='ui':self.assertEqual(results,[1])
        finally:
            hook.value=old_hook
            lib.term_graphics_event(1,1,0,0)

    def test_kitty_placeholder_is_not_drawn_as_notdef(self):
        self.font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',20)
        self.lib.term_init(2,1);var(self.lib,'term_cursor_visible',0)
        raw=chr(0x10eeee).encode();self.lib.term_feed(raw,len(raw))
        pixels,s=self.surface(width=80,height=50,pad=4)
        self.lib.frontend_paint(C.byref(s))
        bg=var(self.lib,'frontend_background')|0xff000000
        self.assertTrue(all(pixels[y*(s.stride//4)+x]==bg for y in range(s.height) for x in range(s.width)))

if __name__=='__main__':unittest.main()
