#!/usr/bin/env python3
"""Bounded pre-clear hints keep real shaping, cache order and complete pixels.

The only replaced calls count real shaping/hints or inject an explicit failure.
All model imports, resolver decisions, shape results, raster pixels, row masks
and X11 request serialization are the production assembly.
"""
import ctypes as C
from pathlib import Path
import socket
import struct
import tempfile
import unittest

from asm_frontend_test_support import ROOT, build, var
import test_asm_x11_rows as rows_test
from test_asm_x11_rows import RASTER_BRIDGE, WIRE_BRIDGE, CONTEXT_PREFIX, CONTEXT_BRIDGE

PF_BRIDGE = r'''
.section .text
.globl pf_arm,pf_prepare,pf_cancel,pf_install_hook,pf_cache,pf_reset_cache
.globl pf_resolvers,pf_untried,pf_shape_direct
pf_arm: jmp frontend_rows_prefetch_arm
pf_prepare: jmp frontend_rows_prefetch
pf_cancel: jmp frontend_rows_prefetch_cancel
pf_install_hook:
    lea pf_workspace_paint(%rip),%rax
    test %edi,%edi
    jnz 1f
    xor %eax,%eax
1:  mov %rax,frontend_paint_hook(%rip)
    ret
# Exact call sequence of the eligible workspace pane after its model import.
pf_workspace_paint:
    push %rbx
    mov %rdi,%rbx
    cmpq $0,frontend_damage_prepare_hook(%rip)
    je 1f
    call frontend_rows_prefetch
1:  mov %rbx,%rdi
    call frontend_damage_surface
    test %eax,%eax
    js 2f
    mov %rbx,%rdi
    call frontend_paint_model
2:  pop %rbx
    ret
pf_cache:
    lea .Lrs_cache(%rip),%rax
    mov %rax,0(%rdi)
    lea .Lrs_arena(%rip),%rax
    mov %rax,8(%rdi)
    lea .Lrs_arena_used(%rip),%rax
    mov %rax,16(%rdi)
    lea .Lrs_shape_units(%rip),%rax
    mov %rax,24(%rdi)
    ret
pf_reset_cache:
    lea .Lrs_cache(%rip),%rdi
    xor %eax,%eax
    mov $512*40/8,%ecx
    rep stosq
    movl $0,.Lrs_arena_used(%rip)
    movl $0,.Lrs_shape_units(%rip)
    movq $0,frontend_shape_cache_hits(%rip)
    movq $0,frontend_shape_cache_misses(%rip)
    ret
pf_resolvers:
    lea .Lr_resolved(%rip),%rax
    mov %rax,0(%rdi)
    lea .Lrs_resolve_slots(%rip),%rax
    mov %rax,8(%rdi)
    lea .Lrs_resolve_cache(%rip),%rax
    mov %rax,16(%rdi)
    lea .Lrs_resolve_units(%rip),%rax
    mov %rax,24(%rdi)
    lea .Lr_fallback_count(%rip),%rax
    mov %rax,32(%rdi)
    lea .Lr_cjk_tried(%rip),%rax
    mov %rax,40(%rdi)
    lea .Lr_emoji_tried(%rip),%rax
    mov %rax,48(%rdi)
    ret
pf_untried:
    movl $0,.Lr_cjk_tried(%rip)
    movl $0,.Lr_emoji_tried(%rip)
    ret
pf_shape_direct:
    push %rbx
    mov %rcx,%rbx
    call .Lrs_shape
    mov %rax,0(%rbx)
    mov %edx,8(%rbx)
    pop %rbx
    ret
pf_shape_impl:
    incl pf_shape_calls(%rip)
    testl $FR_PREFETCH_ACTIVE,.Lrows_flags(%rip)
    jz 1f
    incl pf_pre_shape_calls(%rip)
1:  movslq pf_shape_error(%rip),%rax
    test %rax,%rax
    jnz 3f
    cmpl $0,pf_cancel_shape(%rip)
    jne 2f
    jmp font_shape
2:  push %rbx
    call font_shape
    mov %rax,%rbx
    mov pf_cancel_shape(%rip),%eax
    movl $0,pf_cancel_shape(%rip)
    cmp $2,%eax
    je 21f
    cmp $3,%eax
    je 22f
    cmp $4,%eax
    je 23f
    call wire_pf_overwrite
    jmp 24f
21: call frontend_rows_abort
    jmp 24f
22: call frontend_rows_disable
    jmp 24f
23: call frontend_rows_enable
24:
    mov %rbx,%rax
    pop %rbx
3:  ret
pf_hint_impl:
    mov pf_hint_calls(%rip),%eax
    cmp $256,%eax
    jae 1f
    lea pf_hint_gids(%rip),%r10
    mov %esi,(%r10,%rax,4)
1:  incl pf_hint_calls(%rip)
    cmpl $0,pf_paint_started(%rip)
    je 2f
    incl pf_late_hints(%rip)
2:  cmpl $0,pf_cancel_hint(%rip)
    je 3f
    movl $0,pf_cancel_hint(%rip)
    sub $8,%rsp
    call wire_pf_overwrite
    add $8,%rsp
    xor %eax,%eax
    ret
3:  sub $8,%rsp
    call font_hint_glyph
    add %eax,pf_advised_pages(%rip)
    add $8,%rsp
    ret
.section .data
.balign 8
.globl pf_shape_calls,pf_pre_shape_calls,pf_shape_error,pf_cancel_shape
.globl pf_hint_calls,pf_hint_gids,pf_cancel_hint,pf_advised_pages
.globl pf_paint_started,pf_late_hints
pf_shape_calls: .long 0
pf_pre_shape_calls: .long 0
pf_shape_error: .long 0
pf_cancel_shape: .long 0
pf_hint_calls: .long 0
pf_cancel_hint: .long 0
pf_advised_pages: .long 0
pf_paint_started: .long 0
pf_late_hints: .long 0
pf_hint_gids: .skip 256*4
'''

PF_X11 = r'''
.section .text
.globl wire_pf_loan,wire_pf_out,wire_pf_overwrite,wire_pf_reset_out
wire_pf_loan: lea .Lout+4095(%rip),%rax; and $-4096,%rax; ret
wire_pf_out: lea .Lout(%rip),%rax; ret
wire_pf_overwrite:
    lea .Lpf_wire_request(%rip),%rdi
    mov $12288,%esi
    jmp .Lemit
wire_pf_reset_out:
    movl $0,.Lout_used(%rip)
    movl $0,.Lout_pos(%rip)
    ret
.section .rodata
.Lpf_wire_request:
    .byte 127,0
    .short 3072
    .fill 12284,1,0xa5
'''


class GlyphPrefetchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='ztty-glyph-prefetch-')
        cls.addClassCleanup(cls.temp.cleanup)
        work = Path(cls.temp.name)
        shaping = (ROOT/'include/raster_shaping.inc').read_text()
        assert shaping.count('    call font_shape\n') == 1
        shaping = shaping.replace('    call font_shape\n', '    call pf_shape_impl\n')
        prefetch = (ROOT/'include/frontend_prefetch.inc').read_text()
        assert prefetch.count('    call font_hint_glyph\n') == 1
        prefetch = prefetch.replace('    call font_hint_glyph\n', '    call pf_hint_impl\n')
        raster = (ROOT/'src/raster.s').read_text()
        raster = raster.replace('.include "raster_shaping.inc"', shaping)
        raster = raster.replace('.include "frontend_prefetch.inc"', prefetch)
        raster = raster.replace('frontend_paint_model:\n',
            'frontend_paint_model:\n    movl $1,pf_paint_started(%rip)\n')
        (work/'raster.s').write_text(raster+RASTER_BRIDGE+PF_BRIDGE)
        original = (ROOT/'src/session_workspace.s').read_text()
        predicate = original[original.index('.section .text\n.globl session_workspace_rows_context'):]
        (work/'context.s').write_text(CONTEXT_PREFIX+predicate+CONTEXT_BRIDGE)
        image = (ROOT/'include/x11_raster.inc').read_text()
        split = image.index('.Limage_send_retry:\n')
        image = image[:split]+image[split:].replace('    syscall\n', '    call wire_sendmsg\n', 1)
        (work/'image.inc').write_text(image)
        x11 = (ROOT/'src/x11.s').read_text().replace('.include "x11_raster.inc"',
            f'.include "{work}/image.inc"')
        (work/'x11.s').write_text(x11+WIRE_BRIDGE+PF_X11)
        cls.lib = build(extra=('checkpoint', str(work/'context.s')),
            overrides={'raster':work/'raster.s', 'x11':work/'x11.s'})
        signatures = {
            'probe_rows_state':([],C.c_void_p), 'probe_rows_context':([C.c_uint,C.c_uint],None),
            'probe_rows_open':([C.c_void_p,C.c_void_p,C.c_uint],None),
            'frontend_damage_begin':([C.c_void_p],C.c_int), 'frontend_damage_end':([],C.c_int),
            'frontend_ui_status':([C.c_char_p],None), 'term_view_row':([C.c_uint],C.c_void_p),
            'term_frame_export':([C.c_int],C.c_long), 'term_frame_import':([C.c_int],C.c_long),
            'wire_init':([C.c_int,C.c_uint,C.c_uint,C.c_uint],C.c_long),
            'wire_render':([],C.c_long), 'wire_step':([],C.c_long), 'wire_state':([],C.c_uint),
            'wire_pending':([],C.c_uint), 'wire_pixels':([],C.c_void_p), 'wire_resize':([],C.c_long),
            'wire_release':([],None), 'wire_idle':([],C.c_long),
            'pf_arm':([C.c_void_p],None), 'pf_prepare':([C.c_void_p],C.c_long),
            'pf_cancel':([],None), 'pf_cache':([C.c_void_p],None),
            'pf_resolvers':([C.c_void_p],None), 'wire_pf_loan':([],C.c_void_p),
            'frontend_resolve_cluster':([C.c_void_p,C.c_size_t],C.c_void_p),
            'wire_pf_out':([],C.c_void_p), 'wire_pf_overwrite':([],C.c_long),
            'pf_shape_direct':([C.c_void_p,C.c_void_p,C.c_uint,C.c_void_p],None),
        }
        for name in ('enable','disable','finish','ack','abort','end','cursor'):
            signatures['probe_rows_'+name] = ([],None)
        for name,(args,result) in signatures.items():
            function = getattr(cls.lib,name);function.argtypes=args;function.restype=result
        addresses = (C.c_void_p*4)();cls.lib.pf_cache(addresses)
        cls.cache,cls.arena,cls.arena_used,cls.shape_units = addresses
        addresses = (C.c_void_p*7)();cls.lib.pf_resolvers(addresses)
        cls.resolver_addresses = tuple(addresses)

    state, flags, feed, export, restore = rows_test.RowUploadTests.state, rows_test.RowUploadTests.flags, rows_test.RowUploadTests.feed, rows_test.RowUploadTests.export, rows_test.RowUploadTests.restore
    frames, surface, rectangles, paint = rows_test.RowUploadTests.frames, rows_test.RowUploadTests.surface, rows_test.RowUploadTests.rectangles, rows_test.RowUploadTests.paint
    drain, decode_wire = rows_test.RowUploadTests.drain, rows_test.RowUploadTests.decode_wire

    def setUp(self):
        rows_test.RowUploadTests.setUp(self)
        self.lib.pf_reset_cache();self.lib.wire_pf_reset_out()
        for name in ('pf_shape_calls','pf_pre_shape_calls','pf_shape_error','pf_cancel_shape',
                     'pf_hint_calls','pf_cancel_hint','pf_advised_pages','pf_paint_started',
                     'pf_late_hints'):
            var(self.lib,name,0)

    def caches(self):
        return (C.string_at(self.cache,512*40), C.string_at(self.arena,524288),
                C.c_uint.from_address(self.arena_used).value,
                C.c_uint.from_address(self.shape_units).value,
                C.c_uint64.in_dll(self.lib,'frontend_shape_cache_hits').value,
                C.c_uint64.in_dll(self.lib,'frontend_shape_cache_misses').value)

    def resolvers(self):
        sizes=(4096*16,256*2,256*288,4,4,4,4)
        return tuple(C.string_at(address,size) for address,size in zip(self.resolver_addresses,sizes))

    def prepare(self,surface,iov):
        self.lib.probe_rows_enable()
        self.lib.probe_rows_open(C.byref(surface),iov,24)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(surface)),0)
        self.lib.pf_arm(self.lib.wire_pf_loan())
        self.assertEqual(self.lib.pf_prepare(C.byref(surface)),0)

    def finish_paint(self,surface):
        self.assertEqual(self.lib.frontend_paint(C.byref(surface)),0)
        self.assertEqual(self.lib.frontend_damage_end(),0)
        self.lib.probe_rows_finish();self.lib.probe_rows_ack()
        self.assertFalse(self.flags() & (1024|2048|4096|8192))
        self.assertEqual(struct.unpack_from('<Q',self.state(),1264)[0],0)

    def test_ascii_collision_is_preserved_by_preflight_then_evicted_by_paint(self):
        def bucket(raw):
            value = 0xcbf29ce484222325
            for byte in raw:
                value = ((value ^ byte) * 0x100000001b3) & ((1 << 64) - 1)
            return value & 255

        collision = '\u00f6'.encode()
        key = bucket(b'A')
        self.assertEqual(bucket(collision), key)
        self.feed('\x1b[?25lA')
        pixels, surface = self.surface()
        iov = (C.c_ubyte * 2048)()
        self.lib.probe_rows_enable()
        self.paint(surface, iov)
        expected_pixels = bytes(pixels)
        scalar, slots, pool, units = self.resolver_addresses[:4]
        ascii_entry = scalar + ord('A') * 16
        cached_ascii = C.string_at(ascii_entry, 16)
        cp, gid, face = struct.unpack('<IIQ', cached_ascii)
        self.assertEqual(cp, ord('A'))
        self.assertGreater(gid, 0)
        self.assertEqual(face, C.c_void_p.in_dll(self.lib, 'frontend_font_face').value)

        for scalar_hit in (False, True):
            with self.subTest(scalar_hit=scalar_hit):
                self.lib.pf_reset_cache()
                var(self.lib, 'pf_pre_shape_calls', 0)
                var(self.lib, 'pf_paint_started', 0)
                # Acquire a real generic record with the same hash bucket.
                self.assertTrue(self.lib.frontend_resolve_cluster(collision, len(collision)))
                slot = C.c_ushort.from_address(slots + key * 2).value
                self.assertGreater(slot, 0)
                self.assertLessEqual(slot * 8 + 8, 256 * 288)
                self.assertTrue(C.c_void_p.from_address(pool + slot * 8).value)
                C.memmove(ascii_entry, cached_ascii if scalar_hit else bytes(16), 16)
                before = self.resolvers()
                painted_pool = bytearray(before[2])
                struct.pack_into('<Q', painted_pool, slot * 8, 0)
                try:
                    self.prepare(surface, iov)
                    self.assertTrue(self.flags() & 4096)
                    self.assertGreater(var(self.lib, 'pf_pre_shape_calls'), 0)
                    # ACTIVE must preserve the occupied record, including
                    # the scalar-miss branch, until actual rendering begins.
                    self.assertEqual(self.resolvers(), before)
                    self.finish_paint(surface)
                    self.assertEqual(C.string_at(pool, 256 * 288), bytes(painted_pool))
                    self.assertEqual(C.string_at(slots, 256 * 2), before[1])
                    self.assertEqual(C.string_at(units, 4), before[3])
                    self.assertEqual(bytes(pixels), expected_pixels)
                finally:
                    self.lib.pf_cancel()

    def test_shape_handoff_cache_order_and_complete_pixels(self):
        self.feed('\x1b[?25lAV ffi \u0394\x1b[24;1Hlast')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_rows_enable();self.paint(surface,iov)
        expected=bytes(pixels)
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        self.paint(surface,iov);normal_calls=var(self.lib,'pf_shape_calls')
        normal_cache=self.caches()
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        var(self.lib,'pf_paint_started',0)
        before=self.caches();resolver=self.resolvers()
        self.prepare(surface,iov)
        self.assertTrue(self.flags()&4096)
        self.assertGreater(var(self.lib,'pf_pre_shape_calls'),0)
        self.assertGreater(var(self.lib,'pf_hint_calls'),0)
        self.assertEqual(self.caches(),before)
        self.assertEqual(self.resolvers(),resolver)
        self.finish_paint(surface)
        self.assertEqual(bytes(pixels),expected)
        self.assertEqual(var(self.lib,'pf_shape_calls'),normal_calls)
        self.assertEqual(self.caches(),normal_cache)
        self.assertEqual(var(self.lib,'pf_late_hints'),0)
        self.assertLessEqual(var(self.lib,'pf_advised_pages'),8)

    def test_final_ligature_gid_and_gpos_result_are_reused(self):
        try:
            from fontTools.fontBuilder import FontBuilder
            from fontTools.pens.ttGlyphPen import TTGlyphPen
            from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
        except ImportError:
            self.skipTest('fontTools is required for the shaping fixture')
        names=['.notdef','space','A','B','C','D'];glyphs={}
        for index,name in enumerate(names):
            pen=TTGlyphPen(None)
            if name not in ('.notdef','space'):
                pen.moveTo((30+20*index,0));pen.lineTo((520,0))
                pen.lineTo((520,500+30*index));pen.lineTo((30+20*index,500+30*index));pen.closePath()
            glyphs[name]=pen.glyph()
        font=FontBuilder(1000,isTTF=True);font.setupGlyphOrder(names)
        font.setupCharacterMap({32:'space',65:'A',66:'B',67:'C',68:'D'})
        font.setupGlyf(glyphs);font.setupHorizontalMetrics({name:(600,0) for name in names})
        font.setupHorizontalHeader(ascent=800,descent=-200)
        font.setupNameTable({'familyName':'Prefetch complete shape','styleName':'Regular',
            'uniqueFontIdentifier':'PrefetchCompleteShape','fullName':'Prefetch complete shape',
            'psName':'PrefetchCompleteShape'})
        font.setupOS2(sTypoAscender=800,sTypoDescender=-200,usWinAscent=800,usWinDescent=200)
        font.setupPost();font.setupMaxp()
        addOpenTypeFeaturesFromString(font.font,
            'feature liga { sub A B by C; } liga; feature kern { pos C D -75; } kern;')
        path=Path(self.temp.name)/'complete-shape.ttf';font.font.save(path)
        self.assertEqual(self.lib.frontend_font_config(f'{path}:pixelsize=18'.encode()),0)
        self.assertEqual(self.lib.frontend_font_reload(),0);self.lib.probe_no_fallback()
        self.feed('\x1b[?25lABD')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        face=C.c_void_p.in_dll(self.lib,'frontend_font_face').value
        self.lib.font_shape.argtypes=[C.c_void_p,C.c_void_p,C.c_size_t,C.c_uint,C.c_void_p,C.c_size_t]
        self.lib.font_shape.restype=C.c_long
        raw=b'ABD'+b' '*37;answer=C.create_string_buffer(256*24)
        count=self.lib.font_shape(face,raw,len(raw),18,answer,256)
        self.assertEqual(count,39)
        gid_c=self.lib.font_glyph(face,67)
        self.assertEqual(struct.unpack_from('<I',answer.raw)[0],gid_c)
        self.assertLess(struct.unpack_from('<i',answer.raw,8)[0],600*18*64/1000)
        self.lib.pf_reset_cache();var(self.lib,'pf_paint_started',0)
        self.prepare(surface,iov)
        hint_count=var(self.lib,'pf_hint_calls')
        hinted=list((C.c_uint*256).in_dll(self.lib,'pf_hint_gids'))[:hint_count]
        self.assertIn(gid_c,hinted)
        self.assertNotIn(self.lib.font_glyph(face,65),hinted)
        self.assertNotIn(self.lib.font_glyph(face,66),hinted)
        self.assertGreater(var(self.lib,'pf_advised_pages'),0)
        self.assertLessEqual(var(self.lib,'pf_advised_pages'),8)
        self.finish_paint(surface);expected=bytes(pixels)
        prepared_calls=var(self.lib,'pf_shape_calls')
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        self.paint(surface,iov)
        self.assertEqual(bytes(pixels),expected)
        self.assertEqual(var(self.lib,'pf_shape_calls'),prepared_calls)

    def test_queue_revoke_during_or_after_production_keeps_request_bytes(self):
        self.feed('\x1b[?25lnew \u0394')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_rows_enable();self.paint(surface,iov);expected=bytes(pixels)
        packet=bytes([127,0,0,12])+bytes([0xa5])*12284
        for phase in ('pf_cancel_shape','pf_cancel_hint',None):
            self.lib.pf_reset_cache();self.lib.wire_pf_reset_out()
            var(self.lib,'pf_paint_started',0)
            if phase:var(self.lib,phase,1)
            self.prepare(surface,iov)
            if phase is None:self.assertEqual(self.lib.wire_pf_overwrite(),0)
            self.assertFalse(self.flags()&(1024|2048|4096|8192))
            self.assertEqual(C.string_at(self.lib.wire_pf_out(),12288),packet)
            self.finish_paint(surface)
            self.assertEqual(C.string_at(self.lib.wire_pf_out(),12288),packet)
            self.assertEqual(bytes(pixels),expected)

    def test_lifecycle_revoke_unwinds_without_turning_preflight_into_paint(self):
        self.feed('\x1b[?25lfirst\x1b[31msecond\x1b[0m third')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_rows_enable();self.paint(surface,iov)
        for action in (2,3,4):
            self.lib.pf_reset_cache();var(self.lib,'pf_paint_started',0)
            var(self.lib,'pf_cancel_shape',action)
            C.memset(C.addressof(pixels),0x5a,C.sizeof(pixels))
            before=bytes(pixels)
            self.prepare(surface,iov)
            self.assertEqual(bytes(pixels),before)
            self.assertEqual(var(self.lib,'pf_paint_started'),0)
            self.assertFalse(self.flags()&(1024|2048|4096|8192))
            self.assertEqual(struct.unpack_from('<Q',self.state(),1264)[0],0)

    def test_collision_and_full_arena_publish_at_original_position(self):
        seen={}
        for i in range(4096):
            text=f'key{i:04x}'.ljust(40)
            value=0xcbf29ce484222325
            for byte in text.encode():value=((value^byte)*0x100000001b3)&((1<<64)-1)
            if value&511 in seen:
                first,second=seen[value&511],text;break
            seen[value&511]=text
        else:self.fail('bounded deterministic collision search failed')
        self.feed('\x1b[?25l'+first+'\x1b[2;1H'+second)
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_rows_enable();self.paint(surface,iov)
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        C.c_uint.from_address(self.arena_used).value=524288
        self.paint(surface,iov)
        expected=bytes(pixels);cache=self.caches();calls=var(self.lib,'pf_shape_calls')
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        C.c_uint.from_address(self.arena_used).value=524288
        old=self.caches()
        self.prepare(surface,iov)
        self.assertEqual(self.caches(),old)
        self.finish_paint(surface)
        self.assertEqual(bytes(pixels),expected)
        self.assertEqual(self.caches(),cache)
        self.assertLessEqual(var(self.lib,'pf_shape_calls'),calls)

    def test_discovery_failure_capacity_and_identity_fall_back(self):
        self.feed('\x1b[?25l\U0010fffd')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_reset_resolvers();self.lib.pf_untried()
        before=self.resolvers()
        self.prepare(surface,iov)
        self.assertEqual(self.resolvers(),before)
        self.assertEqual(var(self.lib,'pf_pre_shape_calls'),0)
        self.assertFalse(self.flags()&4096)
        self.lib.probe_no_fallback()
        self.lib.term_init(40,24);self.feed('\x1b[?25lordinary')
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_error',-28)
        self.prepare(surface,iov);self.assertFalse(self.flags()&4096)
        var(self.lib,'pf_shape_error',0)
        self.prepare(surface,iov);self.assertTrue(self.flags()&4096)
        before=var(self.lib,'pf_shape_calls')
        self.feed(' mutation')
        self.finish_paint(surface)
        self.assertGreater(var(self.lib,'pf_shape_calls'),before)
        # Optional width budget never changes the supported terminal geometry.
        self.assertEqual(self.lib.term_init(257,24),0)
        self.lib.pf_reset_cache();var(self.lib,'pf_shape_calls',0)
        self.prepare(surface,iov)
        self.assertFalse(self.flags()&4096)
        self.assertEqual(var(self.lib,'pf_shape_calls'),0)

    def test_guards_and_known_cache_hits_do_not_repeat_shaping(self):
        self.feed('\x1b[?25lknown')
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)()
        self.lib.probe_rows_enable();self.paint(surface,iov)
        calls=var(self.lib,'pf_shape_calls')
        before=self.caches()
        self.prepare(surface,iov)
        self.assertEqual(var(self.lib,'pf_shape_calls'),calls)
        self.assertEqual(self.caches(),before)
        self.finish_paint(surface)
        for name,value in (('frontend_selection_valid',1),('frontend_preedit_len',1),
                           ('frontend_ui_mode',1)):
            old=var(self.lib,name);var(self.lib,name,value)
            calls=var(self.lib,'pf_shape_calls');hints=var(self.lib,'pf_hint_calls')
            self.prepare(surface,iov)
            self.assertFalse(self.flags()&4096)
            self.assertEqual(var(self.lib,'pf_shape_calls'),calls)
            self.assertEqual(var(self.lib,'pf_hint_calls'),hints)
            var(self.lib,name,old)
        self.lib.frontend_ui_status(b'private notification')
        self.prepare(surface,iov);self.assertFalse(self.flags()&4096)

    def test_actual_x11_idle_gate_and_backpressure(self):
        frames=self.frames(('\x1b[?25linitial\x1b[24;1Hlast',
                            '\x1b[1;1Hnew \u0394\x1b[24;1Htag2',
                            '\x1b[1;1Hactive\x1b[24;1Htag3'))
        _,surface=self.surface();width,height=surface.width,surface.height
        client,peer=socket.socketpair();self.addCleanup(client.close);self.addCleanup(peer.close)
        self.addCleanup(self.lib.wire_release)
        client.setblocking(False);peer.setblocking(False)
        client.setsockopt(socket.SOL_SOCKET,socket.SO_SNDBUF,4096)
        self.assertEqual(self.lib.wire_init(client.fileno(),width,height,65532),0)
        self.lib.pf_install_hook(1);self.lib.probe_rows_enable()
        server=bytearray(width*height*4)
        self.assertEqual(self.lib.wire_render(),0)
        self.decode_wire(self.drain(peer),server,width,height)
        self.assertEqual(var(self.lib,'pf_hint_calls'),0)
        self.assertEqual(self.lib.wire_idle(),0)
        self.assertEqual(self.restore(frames[1]),0);var(self.lib,'pf_paint_started',0)
        self.assertEqual(self.lib.wire_render(),0)
        self.assertGreater(var(self.lib,'pf_hint_calls'),0)
        self.assertEqual(var(self.lib,'pf_late_hints'),0)
        self.assertNotEqual(self.lib.wire_state(),0)
        self.assertEqual(struct.unpack_from('<Q',self.state(),1264)[0],0)
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height,self.rectangles())
        self.assertEqual(server,expected)
        hints=var(self.lib,'pf_hint_calls')
        self.assertEqual(self.restore(frames[2]),0)
        self.assertEqual(self.lib.wire_render(),0)
        self.decode_wire(self.drain(peer),server,width,height,self.rectangles())
        self.assertEqual(var(self.lib,'pf_hint_calls'),hints)


if __name__=='__main__':
    unittest.main()
