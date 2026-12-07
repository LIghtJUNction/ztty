#!/usr/bin/env python3
"""Keep full CPU pixels while narrowing only acknowledged plain X11 uploads.

The model, fonts, UI predicate, raster and X11 output are real assembly. The
workspace predicate is extracted unchanged, with owned test view/pane storage;
no broker, display server or live user session is required.
"""
import ctypes as C
from pathlib import Path
import socket
import struct
import tempfile
import time
import unittest
from asm_frontend_test_support import ROOT, build, var
from asm_font_fixtures import resolve_font
from test_asm_native_ui import Surface

RASTER_BRIDGE = r"""
.section .text
.globl probe_blit,probe_no_fallback
probe_blit:
    mov %rdi,.Lr_surface(%rip)
    mov %rsi,%rdi
    mov %edx,%esi
    mov %ecx,%edx
    mov %r8d,%ecx
    mov %r9d,%r8d
    jmp .Lrs_blit
probe_no_fallback:
    movl $0,.Lr_fallback_count(%rip)
    movl $1,.Lr_cjk_tried(%rip)
    movl $1,.Lr_emoji_tried(%rip)
    movl $1,.Lr_catalog_ready(%rip)
    movl $0,.Lr_catalog_count(%rip)
    ret

.section .text
.globl probe_set_scale,probe_reset_resolvers
probe_set_scale: mov %edi,.Lrd_scale(%rip); ret
probe_reset_resolvers:
    lea .Lr_resolved(%rip),%rdi
    xor %eax,%eax
    mov $4096*16/8,%ecx
    rep stosq
    lea .Lrs_resolve_slots(%rip),%rdi
    mov $512/8,%ecx
    rep stosq
    movl $0,.Lrs_resolve_units(%rip)
    ret

.section .text
.globl probe_rows_state,probe_rows_interval,probe_rows_current,probe_rows_flags
probe_rows_state: lea .Lrows_state(%rip),%rax; ret
probe_rows_interval: jmp .Lrows_interval
probe_rows_current: mov %edi,.Lrows_current(%rip); ret
probe_rows_flags: mov %edi,.Lrows_flags(%rip); ret
.globl probe_rows_error,probe_rows_miss,probe_rows_epoch,probe_rows_rect
probe_rows_error: FRONTEND_ROWS_ERROR; ret
probe_rows_miss: FRONTEND_ROWS_MISS; ret
probe_rows_epoch: FRONTEND_ROWS_FONT_CHANGED; ret
probe_rows_rect:
    mov %rdi,.Lr_surface(%rip)
    mov %esi,%edi
    mov %edx,%esi
    mov %ecx,%edx
    mov %r8d,%ecx
    mov %r9d,%r8d
    jmp .Lr_rect

.globl probe_rows_enable
probe_rows_enable: jmp frontend_rows_enable

.globl probe_rows_disable
probe_rows_disable: jmp frontend_rows_disable

.globl probe_rows_prepare
probe_rows_prepare: jmp frontend_rows_prepare

.globl probe_rows_commit
probe_rows_commit: jmp frontend_rows_commit

.globl probe_rows_open
probe_rows_open: jmp frontend_rows_open

.globl probe_rows_begin
probe_rows_begin: jmp frontend_rows_begin

.globl probe_rows_end
probe_rows_end: jmp frontend_rows_end

.globl probe_rows_finish
probe_rows_finish: jmp frontend_rows_finish

.globl probe_rows_ack
probe_rows_ack: jmp frontend_rows_ack

.globl probe_rows_abort
probe_rows_abort: jmp frontend_rows_abort

.globl probe_rows_cursor
probe_rows_cursor: jmp frontend_rows_cursor
"""

WIRE_BRIDGE = r"""
.section .text
.globl wire_init,wire_render,wire_step,wire_state,wire_pending,wire_pixels,wire_surface
.globl wire_resize,wire_release,wire_idle,wire_iov,wire_abort
wire_init:
    mov %edi,x11_fd(%rip)
    mov %esi,.Lwidth(%rip)
    mov %edx,.Lheight(%rip)
    mov %ecx,.Limage_limit(%rip)
    mov frontend_cell_width(%rip),%eax
    mov %eax,.Lcell_w(%rip)
    mov frontend_cell_height(%rip),%eax
    mov %eax,.Lcell_h(%rip)
    movl $3,.Lpadding(%rip)
    movl $0,.Lout_used(%rip)
    movl $0,.Lout_pos(%rip)
    movl $0,.Limage_state(%rip)
    movl $0,.Limage_again(%rip)
    movl $0,.Limage_discarded(%rip)
    movq $0,.Limage_reclaim_deadline(%rip)
    movq $0,frontend_paint_hook(%rip)
    movq $0,frontend_damage_prepare_hook(%rip)
    movl $0,.Levent_flags(%rip)
    movl $0,.Lin_used(%rip)
    movl $1,.Llive(%rip)
    movl $1,x11_wanted_events(%rip)
    movl $24,.Ldepth(%rip)
    movl $77,.Lpixmap(%rip)
    movl $78,.Lgc(%rip)
    movl $79,.Lwindow(%rip)
    movl $0,.Lpixmap_ready(%rip)
    movw $0,.Lsequence(%rip)
    xor %eax,%eax
    ret
wire_render: jmp .Limage_frame
wire_step: jmp .Limage_progress
wire_state: mov .Limage_state(%rip),%eax; ret
wire_pending: mov .Lout_used(%rip),%eax; sub .Lout_pos(%rip),%eax; ret
wire_pixels: mov .Limage_pixels(%rip),%rax; ret
wire_surface: lea .Limage_surface(%rip),%rax; ret
wire_iov: lea .Limage_iov(%rip),%rax; ret
wire_abort: jmp .Limage_rows_abort
wire_resize: movl $0,.Lpixmap_ready(%rip); jmp .Lresize_pixmap
wire_release: jmp .Limage_release
wire_idle:
    movq $1,.Limage_reclaim_deadline(%rip)
    movl $0,.Levent_flags(%rip)
    movl $0,.Lforce_redraw(%rip)
    jmp .Limage_reclaim_tick
wire_sendmsg:
    incl wire_send_calls(%rip)
    movslq wire_send_error(%rip),%rax
    test %rax,%rax
    jz 1f
    movl $0,wire_send_error(%rip)
    ret
1:  mov $46,%eax
    syscall
    ret
.section .bss
.globl wire_send_error,wire_send_calls
wire_send_error: .skip 4
wire_send_calls: .skip 4

.section .text
.globl wire_native_font
wire_native_font: mov %rdi,x11_font_name(%rip); jmp .Lnative_init
"""

CONTEXT_PREFIX = r""".include "session_workspace.inc"
.include "session_view.inc"
.include "ui.inc"
"""

CONTEXT_BRIDGE = r""".section .text
.globl probe_rows_context
probe_rows_context:
    movl $1,session_workspace_model+W_ENABLED(%rip)
    movl $1,session_workspace_model+W_COUNT(%rip)
    movl $1,session_workspace_model+W_TABCOUNT(%rip)
    movl $0,session_workspace_model+W_LOADED(%rip)
    movl $0,session_workspace_model+W_FOCUS(%rip)
    movl $1,session_view_state+V_VALID(%rip)
    movq $113,session_view_state+V_ID(%rip)
    movq $127,session_view_state+V_ATTACHMENT(%rip)
    movl $1,session_workspace_panes+P_USED(%rip)
    movl $1,session_workspace_panes+P_VISIBLE(%rip)
    movq $0,session_workspace_panes+P_X(%rip)
    mov %edi,session_workspace_panes+P_WIDTH(%rip)
    mov %esi,session_workspace_panes+P_HEIGHT(%rip)
    movq $131,session_workspace_panes+P_OWNER_EPOCH(%rip)
    ret
.section .bss
.balign 16
.globl session_workspace_model,session_workspace_panes,session_view_state
session_workspace_model: .skip W_SIZE
session_workspace_panes: .skip P_SIZE*WORKSPACE_PANES
session_view_state: .skip V_SIZE
.section .note.GNU-stack,"",@progbits
"""

def tall_font(path):
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    font=FontBuilder(1000,isTTF=True)
    names=['.notdef','space','A','T','W']
    font.setupGlyphOrder(names);glyphs={}
    for name in names:
        pen=TTGlyphPen(None)
        if name not in ('.notdef','space'):
            lo,hi=(-3000,4000) if name=='T' else (-100,750)
            left,right=(-350,700) if name=='T' else (20,550)
            pen.moveTo((left,lo));pen.lineTo((right,lo));pen.lineTo((right,hi));pen.lineTo((left,hi));pen.closePath()
        glyphs[name]=pen.glyph()
    font.setupGlyf(glyphs)
    font.setupHorizontalMetrics({name:(600,0) for name in names})
    font.setupHorizontalHeader(ascent=800,descent=-200)
    font.setupCharacterMap({32:'space',65:'A',84:'T',87:'W'})
    font.setupNameTable({'familyName':'Rows tall ink','styleName':'Regular',
        'uniqueFontIdentifier':'RowsTallInk','fullName':'Rows tall ink','psName':'RowsTallInk'})
    font.setupOS2(sTypoAscender=800,sTypoDescender=-200,usWinAscent=800,usWinDescent=200)
    font.setupPost();font.setupMaxp();font.font.save(path)


class RowUploadTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp=tempfile.TemporaryDirectory(prefix='ztty-row-upload-')
        cls.addClassCleanup(cls.temp.cleanup)
        work=Path(cls.temp.name)
        raster=work/'raster.s'
        raster.write_text((ROOT/'src/raster.s').read_text()+RASTER_BRIDGE)
        context=work/'row-context.s'
        original=(ROOT/'src/session_workspace.s').read_text()
        predicate=original[original.index('.section .text\n.globl session_workspace_rows_context'):]
        context.write_text(CONTEXT_PREFIX+predicate+CONTEXT_BRIDGE)
        image=(ROOT/'include/x11_raster.inc').read_text()
        split=image.index('.Limage_send_retry:\n')
        image=image[:split]+image[split:].replace('    syscall\n','    call wire_sendmsg\n',1)
        image_path=work/'image.inc';image_path.write_text(image)
        x11=work/'x11.s'
        x11.write_text((ROOT/'src/x11.s').read_text().replace('.include "x11_raster.inc"',
            f'.include "{image_path}"')+WIRE_BRIDGE)
        cls.lib=build(extra=('checkpoint',str(context)),overrides={'raster':raster,'x11':x11})
        signatures={
            'probe_rows_state':([],C.c_void_p),'probe_rows_prepare':([C.c_void_p,C.c_uint,C.c_void_p,C.c_uint,C.c_uint,C.c_uint],None),
            'probe_rows_open':([C.c_void_p,C.c_void_p,C.c_uint],None),'probe_rows_begin':([C.c_void_p],None),
            'probe_rows_context':([C.c_uint,C.c_uint],None),'frontend_damage_begin':([C.c_void_p],C.c_int),
            'frontend_damage_end':([],C.c_int),'frontend_ui_status':([C.c_char_p],None),
            'term_frame_export':([C.c_int],C.c_long),'term_frame_import':([C.c_int],C.c_long),
            'term_view_row':([C.c_uint],C.c_void_p),
            'wire_init':([C.c_int,C.c_uint,C.c_uint,C.c_uint],C.c_long),
            'wire_render':([],C.c_long),'wire_step':([],C.c_long),'wire_state':([],C.c_uint),
            'wire_pending':([],C.c_uint),'wire_pixels':([],C.c_void_p),'wire_resize':([],C.c_long),
            'wire_release':([],None),'wire_idle':([],C.c_long),'wire_native_font':([C.c_char_p],C.c_long),
        }
        for name in ('enable','disable','finish','ack','abort','end','cursor'):
            signatures['probe_rows_'+name]=([],None)
        for name,(args,result) in signatures.items():
            function=getattr(cls.lib,name);function.argtypes=args;function.restype=result

    def setUp(self):
        self.lib.probe_rows_disable()
        self.lib.frontend_ui_shutdown()
        self.lib.frontend_scene_invalidate()
        self.assertEqual(self.lib.term_init(40,24),0)
        font=resolve_font('/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf')
        self.assertEqual(self.lib.frontend_font_config(f'{font}:pixelsize=18'.encode()),0)
        if C.c_void_p.in_dll(self.lib,'frontend_font_face').value:
            self.assertEqual(self.lib.frontend_font_reload(),0)
        else:
            self.assertEqual(self.lib.frontend_init(),0)
        self.lib.probe_no_fallback();self.lib.probe_set_scale(120)
        C.c_void_p.in_dll(self.lib,'frontend_paint_hook').value=None
        var(self.lib,'frontend_selection_valid',0);var(self.lib,'frontend_paint_active',1)
        var(self.lib,'frontend_opacity',255);var(self.lib,'frontend_blink_visible',1)
        self.addCleanup(self.lib.probe_rows_disable)

    def state(self):return C.string_at(self.lib.probe_rows_state(),1280)
    def flags(self):return struct.unpack_from('<I',self.state(),1232)[0]
    def feed(self,text):
        raw=text.encode();self.lib.term_feed(raw,len(raw))
    def export(self):
        with tempfile.TemporaryFile() as stream:
            self.assertEqual(self.lib.term_frame_export(stream.fileno()),0)
            stream.seek(0);return stream.read()
    def restore(self,data):
        with tempfile.TemporaryFile() as stream:
            stream.write(data);stream.seek(0)
            return self.lib.term_frame_import(stream.fileno())
    def frames(self,payloads):
        self.lib.probe_rows_disable();self.assertEqual(self.lib.term_init(40,24),0)
        result=[]
        for payload in payloads:self.feed(payload);result.append(self.export())
        self.assertEqual(self.restore(result[0]),0)
        return result
    def surface(self):
        cw,ch=var(self.lib,'frontend_cell_width'),var(self.lib,'frontend_cell_height')
        width,height=40*cw+6,24*ch+6;stride=(width+5)*4
        pixels=(C.c_uint32*((width+5)*height))(*([0x31415926]*((width+5)*height)))
        surface=Surface(C.addressof(pixels),width,height,stride,cw,ch,3,3,0)
        self.lib.probe_rows_context(width,height)
        return pixels,surface
    def rectangles(self):
        count=var(self.lib,'frontend_damage_count');self.assertLessEqual(count,64)
        raw=(C.c_int*256).in_dll(self.lib,'frontend_damage_rects')
        return [tuple(raw[4*i:4*i+4]) for i in range(count)]
    def paint(self,surface,iov,ack=True):
        self.lib.probe_rows_open(C.byref(surface),iov,24)
        self.assertEqual(self.lib.frontend_damage_begin(C.byref(surface)),0)
        self.assertEqual(self.lib.frontend_paint(C.byref(surface)),0)
        self.assertEqual(self.lib.frontend_damage_end(),0)
        self.lib.probe_rows_finish();rects=self.rectangles()
        if ack:self.lib.probe_rows_ack()
        return rects
    def apply(self,server,pixels,surface,rects):
        raw=bytes(pixels)
        for x,y,w,h in rects:
            self.assertEqual((x,w),(0,surface.width))
            self.assertTrue(0<=y<y+h<=surface.height)
            for row in range(y,y+h):
                a=row*surface.stride;server[a:a+w*4]=raw[a:a+w*4]
        self.assertEqual(server,raw)

    def test_all_cell_bytes_sparse_blank_and_failed_import_atomicity(self):
        self.lib.probe_rows_enable()
        cells=b''.join(C.string_at(self.lib.term_view_row(row),40*24) for row in range(24))
        stage=(C.c_ubyte*48)();raw=C.create_string_buffer(cells)
        self.lib.probe_rows_prepare(stage,1,raw,40,24,0)
        self.assertEqual(bytes(stage)[:32],bytes(32))
        for byte in range(24):
            new=bytearray(cells);new[7*40*24+3*24+byte]^=1
            raw=C.create_string_buffer(bytes(new));self.lib.probe_rows_prepare(stage,1,raw,40,24,0)
            self.assertEqual(int.from_bytes(bytes(stage)[:32],'little'),1<<7)
        old=self.state();snapshot=self.export();bad=bytearray(snapshot);bad[-1]^=1
        self.assertLess(self.restore(bytes(bad)),0)
        self.assertEqual(self.state(),old);self.assertEqual(self.export(),snapshot)
        self.lib.probe_rows_disable();old=self.state()
        self.assertEqual(self.restore(snapshot),0);self.assertEqual(self.state(),old)

    def test_disjoint_bands_blank_erasure_cursor_and_deleted_status(self):
        frames=self.frames(('[?25linitial[24;1Hlast',
            '[1;1HCHANGED[24;1Hchanged',
            '[1;1H[41m       [0m[24;1H[K',
            '[?25h[12;3H','[4 q[7;3H','[?25l'))
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)();server=bytearray(bytes(pixels))
        self.lib.probe_rows_enable()
        full=[(0,0,surface.width,surface.height)]
        for index,frame in enumerate(frames):
            self.assertEqual(self.restore(frame),0);rects=self.paint(surface,iov)
            self.apply(server,pixels,surface,rects)
            if index in (1,2):self.assertEqual(len(rects),2);self.assertLess(sum(q[3] for q in rects),surface.height//2)
        self.lib.frontend_ui_status(b'visible while mode is zero')
        self.assertEqual(var(self.lib,'frontend_ui_mode'),0)
        rects=self.paint(surface,iov);self.assertEqual(rects,full);self.assertFalse(self.flags()&2)
        self.apply(server,pixels,surface,rects)
        self.lib.frontend_ui_shutdown()
        rects=self.paint(surface,iov);self.assertEqual(rects,full);self.apply(server,pixels,surface,rects)

    def test_old_tall_glyph_ink_is_erased_outside_its_logical_row(self):
        try:from fontTools.fontBuilder import FontBuilder
        except ImportError:self.skipTest('fontTools is required for the tall-glyph fixture')
        path=Path(self.temp.name)/'row-tall.ttf';tall_font(path)
        self.assertEqual(self.lib.frontend_font_config(f'{path}:pixelsize=18'.encode()),0)
        self.assertEqual(self.lib.frontend_font_reload(),0);self.lib.probe_no_fallback()
        frames=self.frames(('[?25l[9;4HT[18;1HAAAA','[9;4H ',
            '[3;5HT[21;8HT','[3;5HA[21;8HA'))
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)();server=bytearray(bytes(pixels))
        self.lib.probe_rows_enable()
        for index,frame in enumerate(frames):
            self.assertEqual(self.restore(frame),0);rects=self.paint(surface,iov)
            self.apply(server,pixels,surface,rects)
            if index==1:
                self.assertEqual(len(rects),1);y=surface.pad_y+8*surface.cell_h
                self.assertLess(rects[0][1],y-surface.cell_h)
                self.assertGreater(rects[0][1]+rects[0][3],y+2*surface.cell_h)
            if index in (2,3):self.assertEqual(len(rects),2)

    def test_inflight_imports_survive_ack_and_empty_paint(self):
        frames=self.frames(('[?25lbase','[2;1HB','[4;1HC','[20;1HD'))
        pixels,surface=self.surface();iov=(C.c_ubyte*2048)();server=bytearray(bytes(pixels))
        self.lib.probe_rows_enable();self.apply(server,pixels,surface,self.paint(surface,iov))
        self.assertEqual(self.restore(frames[1]),0);rects=self.paint(surface,iov,ack=False)
        before=self.state();frozen=bytes(pixels)
        for frame in frames[2:]:self.assertEqual(self.restore(frame),0)
        latest=C.c_uint64.in_dll(self.lib,'term_model_generation').value
        self.assertEqual(self.state()[1096:1224],before[1096:1224]);self.assertEqual(bytes(pixels),frozen)
        self.apply(server,pixels,surface,rects);self.lib.probe_rows_ack()
        self.assertEqual(struct.unpack_from('<Q',self.state(),1088)[0],latest)
        self.assertEqual(int.from_bytes(self.state()[1024:1056],'little'),(1<<3)|(1<<19))
        rects=self.paint(surface,iov);self.assertEqual(len(rects),2);self.apply(server,pixels,surface,rects)
        self.assertEqual(self.restore(frames[0]),0);before=self.state()
        self.lib.probe_rows_open(C.byref(surface),iov,24);self.lib.frontend_damage_begin(C.byref(surface))
        self.lib.frontend_damage_reset();self.lib.frontend_damage_end()
        self.lib.probe_rows_finish();self.lib.probe_rows_ack()
        self.assertEqual(self.state()[:1056],before[:1056])

    def test_socket_backpressure_idle_and_same_xid_rebuild(self):
        frames=self.frames(('[?25linitial[24;1Hlast','[1;1HCHANGED[24;1Hchanged',
            '[4;1HC','[20;1HD','[1;1Hafter idle[24;1Hidle'))
        _,surface=self.surface();width,height=surface.width,surface.height
        client,peer=socket.socketpair()
        self.addCleanup(client.close);self.addCleanup(peer.close);self.addCleanup(self.lib.wire_release)
        client.setblocking(False);peer.setblocking(False)
        client.setsockopt(socket.SOL_SOCKET,socket.SO_SNDBUF,4096)
        peer.setsockopt(socket.SOL_SOCKET,socket.SO_RCVBUF,4096)
        self.assertEqual(self.lib.wire_init(client.fileno(),width,height,65532),0)
        self.lib.probe_rows_enable();server=bytearray(width*height*4)
        var(self.lib,'wire_send_error',-4)
        self.assertEqual(self.lib.wire_render(),0);self.assertNotEqual(self.lib.wire_state(),0)
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height);self.assertEqual(server,expected)
        self.assertEqual(self.restore(frames[1]),0);var(self.lib,'wire_send_error',-11)
        self.assertEqual(self.lib.wire_render(),0);self.assertNotEqual(self.lib.wire_state(),0)
        bands=self.rectangles();self.assertEqual(len(bands),2)
        frozen=C.string_at(self.lib.wire_pixels(),len(server));context=self.state()[1096:1224]
        for frame in frames[2:4]:self.assertEqual(self.restore(frame),0)
        self.assertEqual(self.lib.wire_render(),0)
        self.assertEqual(C.string_at(self.lib.wire_pixels(),len(server)),frozen)
        self.assertEqual(self.state()[1096:1224],context)
        self.decode_wire(self.drain(peer),server,width,height,bands);self.assertEqual(server,frozen)
        self.assertEqual(int.from_bytes(self.state()[1024:1056],'little'),(1<<3)|(1<<19))
        self.assertEqual(self.lib.wire_render(),0);bands=self.rectangles();self.assertEqual(len(bands),2)
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height,bands);self.assertEqual(server,expected)
        before=self.state();self.assertEqual(self.lib.wire_idle(),0);self.assertEqual(self.state(),before)
        self.assertEqual(self.restore(frames[4]),0);self.assertEqual(self.lib.wire_render(),0)
        bands=self.rectangles();self.assertEqual(len(bands),2)
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height,bands);self.assertEqual(server,expected)
        self.assertEqual(self.lib.wire_resize(),0);self.assertFalse(self.flags()&2)
        self.assertEqual(self.lib.wire_render(),0);self.assertEqual(self.rectangles(),[(0,0,width,height)])
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height);self.assertEqual(server,expected)
        self.assertEqual(self.restore(frames[0]),0);var(self.lib,'wire_send_error',-32)
        self.assertEqual(self.lib.wire_render(),-32);self.assertFalse(self.flags()&2)
        self.lib.wire_release();self.assertEqual(self.lib.wire_render(),0)
        self.assertEqual(self.rectangles(),[(0,0,width,height)])
        expected=C.string_at(self.lib.wire_pixels(),len(server))
        self.decode_wire(self.drain(peer),server,width,height);self.assertEqual(server,expected)
        self.assertEqual(self.lib.wire_native_font(b'-test-fixed-xlfd'),-95)
        self.assertEqual(self.flags(),0)
        before=self.state();self.assertEqual(self.restore(frames[0]),0);self.assertEqual(self.state(),before)

    def drain(self,peer):
        result=bytearray();deadline=time.monotonic()+5
        while time.monotonic()<deadline:
            while True:
                try:block=peer.recv(65536)
                except BlockingIOError:break
                if not block:break
                result.extend(block)
            self.assertEqual(self.lib.wire_step(),0)
            if self.lib.wire_state()==0 and self.lib.wire_pending()==0:
                while True:
                    try:block=peer.recv(65536)
                    except BlockingIOError:return bytes(result)
                    if not block:return bytes(result)
                    result.extend(block)
        self.fail('X11 did not drain after the peer resumed reading')

    def decode_wire(self,data,server,width,height,bands=None):
        offset=copies=0
        while offset<len(data):
            opcode,_,units=struct.unpack_from('<BBH',data,offset);size=units*4
            self.assertGreater(size,0);packet=data[offset:offset+size];self.assertEqual(len(packet),size)
            if opcode==72:
                _,fmt,_,pixmap,gc,w,h,x,y,pad,depth,unused=struct.unpack_from('<BBHIIHHhhBBH',packet)
                self.assertEqual((fmt,pixmap,gc,pad,depth,unused),(2,77,78,0,24,0));self.assertEqual(copies,0)
                self.assertEqual(size,24+w*h*4);self.assertTrue(0<=x<x+w<=width and 0<=y<y+h<=height)
                if bands:self.assertTrue(any(a<=x and b<=y and x+w<=a+c and y+h<=b+d for a,b,c,d in bands))
                for row in range(h):
                    a=((y+row)*width+x)*4;server[a:a+w*4]=packet[24+row*w*4:24+(row+1)*w*4]
            elif opcode==62:
                self.assertEqual(packet,struct.pack('<BBHIIIhhhhHH',62,0,7,77,79,78,0,0,0,0,width,height));copies+=1
            else:self.assertIn(opcode,(53,55,56,70))
            offset+=size
        self.assertEqual(copies,1)


if __name__=='__main__':unittest.main()
