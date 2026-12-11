#!/usr/bin/env python3
"""Native UI logic and framebuffer tests; no toolkit is linked to production."""
import ctypes as C
import base64
import json
from pathlib import Path
import unittest
import tempfile

from test_asm_image_filter import oracle_pixel, unpack
from asm_frontend_test_support import ROOT, build, var

class Surface(C.Structure):
    _fields_=[("pixels",C.c_void_p)]+[(x,C.c_uint) for x in
        ("width","height","stride","cell_w","cell_h","pad_x","pad_y","reserved")]

class NativeUI(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temporary=tempfile.TemporaryDirectory(prefix="ztty-search-bitmap-")
        cls.addClassCleanup(temporary.cleanup)
        bridge=Path(temporary.name)/"search-ui.s"
        bridge.write_text('.include "'+str(ROOT/"src/frontend_ui.s")+'"\n'
                          '.globl test_search_highlights\n'
                          '.set test_search_highlights,.Lus_highlights\n')
        cls.lib=build(overrides={"frontend_ui":bridge})
        lib=cls.lib
        lib.frontend_local_action.argtypes=[C.c_uint,C.c_uint,C.c_char_p]
        lib.frontend_local_action.restype=C.c_long
        lib.frontend_ui_text.argtypes=[C.c_void_p,C.c_size_t]
        lib.frontend_ui_text.restype=C.c_long
        lib.frontend_search_set.argtypes=[C.c_void_p,C.c_size_t,C.c_uint]
        lib.frontend_search_set.restype=C.c_long
        lib.frontend_visible_text.argtypes=[C.c_void_p,C.c_size_t]
        lib.frontend_visible_text.restype=C.c_long
        lib.frontend_ui_pointer.argtypes=[C.c_uint,C.c_int,C.c_int,C.c_int,C.c_uint]
        lib.frontend_ui_pointer.restype=C.c_long
        lib.frontend_pointer.argtypes=lib.frontend_ui_pointer.argtypes
        lib.frontend_pointer.restype=C.c_long
        lib.frontend_search_prepare.argtypes=[]
        lib.frontend_search_prepare.restype=None
        lib.frontend_search_cell.argtypes=[C.c_uint]
        lib.frontend_search_cell.restype=C.c_uint
        lib.frontend_open_link.argtypes=[C.c_char_p]
        lib.frontend_open_link.restype=C.c_long
        lib.term_ui_apply.argtypes=[C.c_void_p,C.c_size_t]
        lib.term_ui_apply.restype=C.c_long
        lib.frontend_draw_image.argtypes=[C.c_void_p,C.c_uint,C.c_uint64,C.c_void_p]
        lib.frontend_draw_image.restype=C.c_long
        lib.frontend_font_config(b"monospace:pixelsize=15")
        assert lib.frontend_init()==0

    def setUp(self):
        self.lib.frontend_ui_shutdown()
        self.lib.frontend_input_reset()
        for name in ("frontend_read_only","frontend_workspace","frontend_selection_valid","frontend_action"):
            var(self.lib,name,0)
        self.assertEqual(self.lib.term_init(12,5),0)
        self.lib.frontend_scene_invalidate()
        self.lib.term_ui_set_host(1)
        C.memset(C.addressof((C.c_ubyte*58944).in_dll(self.lib,"term_ui_state")),0,58944)
        self.callbacks=[]
        for name in ("frontend_search_source_hook","frontend_search_scroll_hook","frontend_session_list_hook","frontend_session_activate_hook","frontend_copy_hook","frontend_set_clipboard_hook","frontend_paste_hook","frontend_pointer_hook","frontend_ui_action_hook"):
            C.c_void_p.in_dll(self.lib,name).value=None
        C.c_uint64.in_dll(self.lib,"frontend_context_id").value=0

    def feed(self,s):
        data=s.encode() if isinstance(s,str) else s
        self.lib.term_feed(data,len(data))

    def search(self,s,case=0):
        data=s.encode() if isinstance(s,str) else s
        return self.lib.frontend_search_set(data,len(data),case)

    def key(self,sym,unicode=None,mods=0,action=1):
        if unicode is None:unicode=sym if sym<0xff00 else 0
        out=C.create_string_buffer(128)
        n=self.lib.frontend_key(sym,unicode,mods,action,out,128)
        return n,bytes(out.raw[:max(0,n)])

    def paint(self,width=480,height=320,stride=None):
        stride=stride or width*4
        pixels=(C.c_uint32*(stride//4*height))()
        surface=Surface(C.addressof(pixels),width,height,stride,var(self.lib,"frontend_cell_width"),var(self.lib,"frontend_cell_height"),12,12,0)
        self.assertEqual(self.lib.frontend_paint(C.byref(surface)),0)
        return pixels,surface

    def menu_bounds(self,pixels,surface):
        pitch=surface.stride//4
        border=[(i%pitch,i//pitch) for i,pixel in enumerate(pixels) if pixel==0xff45382e]
        self.assertTrue(border,"context menu border was not painted")
        xs,ys=zip(*border)
        return min(xs),min(ys),max(xs)+1,max(ys)+1

    def open_menu(self,x=80,y=60,width=640,height=360,stride=None):
        self.paint(width,height,stride)
        self.assertEqual(self.lib.frontend_pointer(1,x,y,3,0),1)
        pixels,surface=self.paint(width,height,stride)
        self.assertEqual(self.lib.frontend_pointer(2,x,y,3,0),1)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),4)
        return pixels,surface,self.menu_bounds(pixels,surface)

    def menu_callbacks(self):
        actions=[]
        COPY=C.CFUNCTYPE(C.c_long)
        PASTE=C.CFUNCTYPE(C.c_long,C.c_uint)
        @COPY
        def copy_():actions.append("copy");return 0
        @PASTE
        def paste_(which):actions.append(("paste",which));return 0
        self.callbacks += [copy_,paste_]
        C.c_void_p.in_dll(self.lib,"frontend_copy_hook").value=C.cast(copy_,C.c_void_p).value
        C.c_void_p.in_dll(self.lib,"frontend_paste_hook").value=C.cast(paste_,C.c_void_p).value
        return actions

    def test_context_menu_is_compact_anchored_rounded_and_has_shortcuts(self):
        baseline,_=self.paint(640,360)
        pixels,surface,(left,top,right,bottom)=self.open_menu()
        self.assertEqual((left,top),(84,64))
        self.assertGreaterEqual(right-left,240)
        self.assertLessEqual(right-left,480)
        self.assertEqual(bottom-top,4*(var(self.lib,"frontend_cell_height")+14)+12)
        self.assertEqual(pixels[top*640+left],baseline[top*640+left])
        self.assertIn(0xff211d19,pixels)
        self.assertIn(0xffa99a8b,pixels)
        self.assertNotIn(0xff14110f,pixels)
        self.assertNotIn(0xff382f27,pixels)

    def test_context_menu_clamps_edges_small_windows_and_padded_stride(self):
        for width,height,x,y,stride in ((350,260,349,259,370*4),
                                      (120,76,119,75,136*4),
                                      (96,48,-30,-20,112*4)):
            with self.subTest(size=(width,height)):
                self.lib.frontend_ui_shutdown()
                pixels,surface,(left,top,right,bottom)=self.open_menu(x,y,width,height,stride)
                self.assertGreaterEqual(left,4)
                self.assertGreaterEqual(top,4)
                self.assertLessEqual(right,width-4)
                self.assertLessEqual(bottom,height-4)
                for row in range(height):
                    self.assertEqual(list(pixels)[row*(stride//4)+width:(row+1)*(stride//4)],
                                     [0]*(stride//4-width))
        actions=self.menu_callbacks()
        self.key(0xff54)
        self.key(0xff54)
        self.paint(96,48,112*4)
        self.assertEqual(self.key(0xff0d),(0,b""))
        self.assertEqual(actions,[("paste",0)])

    def test_context_menu_anchor_uses_window_coordinates_in_split_panes(self):
        POINTER=C.CFUNCTYPE(C.c_long,C.c_uint,C.c_int,C.c_int,C.c_int,C.c_uint)
        @POINTER
        def pane(kind,x,y,button,mods):
            var(self.lib,"frontend_pointer_x",x-80)
            var(self.lib,"frontend_pointer_y",y-40)
            return 0
        self.callbacks.append(pane)
        C.c_void_p.in_dll(self.lib,"frontend_pointer_hook").value=C.cast(pane,C.c_void_p).value
        _,_,bounds=self.open_menu(150,100)
        self.assertEqual(bounds[:2],(154,104))

    def test_context_menu_hover_click_and_drag_cancel(self):
        actions=self.menu_callbacks()
        _,_,(left,top,right,bottom)=self.open_menu()
        line=var(self.lib,"frontend_cell_height")+14
        x=left+20;copy_y=top+6+line//2;paste_y=copy_y+line
        self.assertEqual(self.lib.frontend_pointer(3,x,copy_y,0,0),1)
        pixels,_=self.paint(640,360)
        self.assertEqual(pixels[copy_y*640+left+8],0xff382f27)
        self.assertEqual(self.lib.frontend_pointer(3,x,paste_y,0,0),1)
        pixels,_=self.paint(640,360)
        self.assertEqual(pixels[copy_y*640+left+8],0xff211d19)
        self.assertEqual(pixels[paste_y*640+left+8],0xff382f27)
        self.assertEqual(self.lib.frontend_pointer(1,x,copy_y,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(3,right+10,bottom+10,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,right+10,bottom+10,1,0),1)
        self.assertEqual(actions,[])
        self.assertEqual(self.lib.frontend_pointer(1,x,copy_y,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,x,copy_y,3,0),1)
        self.assertEqual(actions,[])
        self.assertEqual(self.lib.frontend_pointer(2,x,copy_y,1,0),1)
        self.assertEqual(actions,["copy"])
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)

    def test_context_menu_dismissal_owns_the_remaining_pointer_gesture(self):
        self.open_menu()
        events=[]
        POINTER=C.CFUNCTYPE(C.c_long,C.c_uint,C.c_int,C.c_int,C.c_int,C.c_uint)
        @POINTER
        def application(kind,x,y,button,mods):
            events.append((kind,button));return 0
        self.callbacks.append(application)
        C.c_void_p.in_dll(self.lib,"frontend_pointer_hook").value=C.cast(application,C.c_void_p).value
        self.assertEqual(self.lib.frontend_pointer(1,1,1,1,0),1)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)
        self.assertEqual(self.lib.frontend_pointer(3,20,20,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,20,20,1,0),1)
        self.assertEqual(events,[])
        self.lib.frontend_pointer(3,20,20,0,0)
        self.assertEqual(events,[(3,0)])

    def test_context_menu_owner_change_cancels_a_pressed_action(self):
        actions=self.menu_callbacks()
        _,_,(left,top,_,_)=self.open_menu()
        y=top+6+(var(self.lib,"frontend_cell_height")+14)//2
        self.lib.frontend_pointer(1,left+20,y,1,0)
        C.c_uint64.in_dll(self.lib,"frontend_owner_epoch").value+=1
        self.assertEqual(self.lib.frontend_pointer(2,left+20,y,1,0),1)
        self.assertEqual(actions,[])
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)

    def test_context_menu_keyboard_and_ime_do_not_filter_or_reach_the_pty(self):
        actions=self.menu_callbacks()
        _,_,original=self.open_menu()
        self.assertEqual(self.key(ord("q")),(0,b""))
        self.assertEqual(self.lib.frontend_ui_text(b"cop",3),1)
        pixels,surface=self.paint(640,360)
        self.assertEqual(self.menu_bounds(pixels,surface),original)
        self.assertEqual(self.key(ord("c"),mods=5),(0,b""))
        self.assertEqual(self.key(ord("c"),mods=5,action=0),(0,b""))
        self.assertEqual(actions,["copy"])
        self.open_menu()
        self.assertEqual(self.key(0xff54),(0,b""))
        self.assertEqual(self.key(0xff0d),(0,b""))
        self.assertEqual(actions,["copy","copy"])
        self.open_menu()
        self.assertEqual(self.key(0xff1b),(0,b""))
        self.assertEqual(self.key(0xff1b,action=0),(0,b""))
        self.assertEqual(self.key(ord("z")),(1,b"z"))

    def test_context_menu_readonly_paste_is_disabled_for_pointer_and_keyboard(self):
        actions=self.menu_callbacks()
        var(self.lib,"frontend_read_only",1)
        pixels,_,(left,top,_,_)=self.open_menu()
        self.assertIn(0xff807467,pixels)
        line=var(self.lib,"frontend_cell_height")+14
        y=top+6+line+line//2
        self.assertEqual(self.lib.frontend_pointer(3,left+20,y,0,0),1)
        self.assertEqual(self.lib.frontend_pointer(1,left+20,y,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,left+20,y,1,0),1)
        self.assertEqual(self.key(ord("v"),mods=5),(0,b""))
        self.assertEqual(actions,[])
        self.assertEqual(var(self.lib,"frontend_ui_mode"),4)
        self.key(0xff54)
        self.key(0xff54)
        self.key(0xff0d)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),1)
        self.assertEqual(actions,[])

    def test_unicode_literal_search_soft_wrap_and_hard_boundaries(self):
        self.feed("\x1b[2J\x1b[HHello WORLD\r\nİSTANBUL\r\nStraße\r\nA\u0301中👩\u200d💻")
        self.assertEqual(self.search("hello world"),1)
        self.assertEqual(self.search("hello world",1),0)
        self.assertEqual(self.search("i\u0307stanbul"),1)
        self.assertEqual(self.search("STRASSE"),0)
        self.assertEqual(self.search("STRAẞE"),1)
        self.assertEqual(self.search("A\u0301中👩\u200d💻",1),1)
        self.assertEqual(self.search("WORLDİ"),0)
        self.lib.term_init(5,5)
        self.feed("abcd中efghi")
        self.assertEqual(self.search("d中ef"),1)
        self.assertEqual(self.search("d 中"),0)

    def test_history_search_navigation_and_exact_positions(self):
        for i in range(35):self.feed(f"row{i:02d} match\r\n")
        self.assertEqual(self.search("match"),35)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_ordinal").value,34)
        self.assertEqual(self.key(0xff54)[0],0)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_ordinal").value,0)
        self.key(0xff52)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_ordinal").value,34)

    def test_key_ownership_composition_and_release(self):
        self.feed("éclair")
        self.lib.frontend_local_action(18,0,None)
        self.assertEqual(self.key(0xfe51,0), (0,b""))
        self.assertEqual(self.key(ord("e")),(0,b""))
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_count").value,1)
        self.key(0xff1b)
        self.assertEqual(self.key(0xff1b,action=0),(0,b""))
        self.assertEqual(self.key(ord("q")),(1,b"q"))
        self.lib.frontend_local_action(18,0,None)
        var(self.lib,"frontend_read_only",1)
        self.assertEqual(self.key(ord("x")),(0,b""))
        self.assertEqual(var(self.lib,"frontend_read_only"),1)

    def test_ime_commit_is_consumed_and_query_bounded(self):
        self.feed("日本語 日本語")
        self.lib.frontend_local_action(18,0,None)
        data="日本語".encode()
        self.assertEqual(self.lib.frontend_ui_text(data,len(data)),1)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_count").value,2)
        self.assertEqual(self.lib.frontend_ui_text(b"\xff",1),1)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_count").value,2)
        self.assertEqual(self.lib.frontend_ui_text(b"x"*2000,2000),1)
        self.assertEqual(C.c_uint64.in_dll(self.lib,"frontend_search_count").value,2)

    def test_palette_token_filter_and_font_reset(self):
        base=var(self.lib,"frontend_font_base_pixels")
        self.lib.frontend_local_action(19,0,None)
        self.assertEqual(self.lib.frontend_ui_text(b"font increase",13),1)
        self.key(0xff0d)
        self.assertEqual(var(self.lib,"frontend_font_pixels"),base+1)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)
        self.lib.frontend_local_action(32,0,None)
        self.assertEqual(var(self.lib,"frontend_font_pixels"),base)

    def test_sessions_provider_and_local_switch(self):
        found=[]
        LIST=C.CFUNCTYPE(C.c_long,C.c_void_p,C.c_uint)
        ACTIVATE=C.CFUNCTYPE(C.c_long,C.c_uint64)
        @LIST
        def list_(ptr,cap):
            self.assertGreaterEqual(cap,2)
            raw=(C.c_ubyte*256).from_address(ptr)
            raw[:]=bytes(256)
            C.c_uint64.from_address(ptr).value=19
            C.memmove(ptr+8,b"alpha\0",6)
            C.c_uint64.from_address(ptr+128).value=29
            C.memmove(ptr+136,b"beta\0",5)
            return 2
        @ACTIVATE
        def activate(id_):found.append(id_);return 0
        self.callbacks += [list_,activate]
        C.c_void_p.in_dll(self.lib,"frontend_session_list_hook").value=C.cast(list_,C.c_void_p).value
        C.c_void_p.in_dll(self.lib,"frontend_session_activate_hook").value=C.cast(activate,C.c_void_p).value
        self.lib.frontend_local_action(20,0,None)
        self.lib.frontend_ui_text(b"beta",4)
        self.key(0xff0d)
        self.assertEqual(found,[29])

    def test_visible_copy_clusters_wrap_and_capacity(self):
        self.lib.term_init(5,3)
        self.feed("abcd中e\r\nA\u0301")
        out=C.create_string_buffer(4096)
        n=self.lib.frontend_visible_text(out,len(out))
        self.assertEqual(bytes(out.raw[:n]),"abcd中e\nA\u0301".encode())
        self.assertEqual(self.lib.frontend_visible_text(out,2),-28)

    def test_search_reopen_and_invalid_query_clear_previous_highlights(self):
        self.feed("abc")
        self.assertEqual(self.search("abc"),1)
        self.paint()
        self.assertEqual(self.lib.frontend_search_cell(0),1)
        self.key(0xff1b)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)
        self.assertEqual(self.lib.frontend_local_action(18,0,None),1)
        self.paint()
        self.assertEqual(self.lib.frontend_search_cell(0),0)
        self.assertEqual(self.search("abc"),1)
        self.assertEqual(self.search(b"\xff"),-22)
        self.paint()
        self.assertEqual(self.lib.frontend_search_cell(0),0)

    def test_search_skips_padding_before_wrapped_wide_graphemes(self):
        self.assertEqual(self.lib.term_init(5,5),0)
        self.feed("abcd中中中中中z")
        for query,count,expected in (
            ("d中中中中中z",1,"00010 11110 11110 11100"),
            ("中中中",3,"00000 11110 11110 11000"),
        ):
            with self.subTest(query=query):
                self.assertEqual(self.search(query),count)
                self.paint()
                cells=[self.lib.frontend_search_cell(i) for i in range(20)]
                self.assertEqual(cells,[int(bit) for bit in expected if bit!=" "])

    def test_search_highlights_and_overlay_respect_stride(self):
        self.feed("ABC abc")
        self.assertEqual(self.search("abc"),2)
        width,height,stride=480,320,496*4
        pixels,surface=self.paint(width,height,stride)
        self.assertEqual([self.lib.frontend_search_cell(i) for i in range(8)],[1,1,1,0,1,1,1,0])
        for row in range(height):
            self.assertEqual(list(pixels)[row*496+width:(row+1)*496],[0]*16)
        self.assertIn(0xff211d19,pixels)
        # Outside click closes and consumes its matching release.
        self.assertEqual(self.lib.frontend_pointer(1,1,1,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,1,1,1,0),1)
        self.assertEqual(var(self.lib,"frontend_ui_mode"),0)

    def test_search_prepare_touches_only_visible_active_bits(self):
        self.feed("ABC abc")
        bitmap=(C.c_ubyte*16384).in_dll(self.lib,"test_search_highlights")
        address=C.addressof(bitmap)
        active=var(self.lib,"frontend_paint_active")
        self.addCleanup(var,self.lib,"frontend_paint_active",active)
        for painting,mode,query in ((0,1,"abc"),(1,0,"abc"),(1,1,"")):
            with self.subTest(painting=painting,mode=mode,query=query):
                self.search(query)
                var(self.lib,"frontend_paint_active",painting)
                var(self.lib,"frontend_ui_mode",mode)
                C.memset(address,0xa5,len(bitmap))
                self.lib.frontend_search_prepare()
                self.assertEqual(bytes(bitmap),b"\xa5"*len(bitmap))
                for cell in (0,59,60,131071,131072):
                    self.assertEqual(self.lib.frontend_search_cell(cell),0)
        var(self.lib,"frontend_paint_active",1)
        self.assertEqual(self.search("abc"),2)
        self.lib.frontend_search_prepare()
        self.assertEqual(bytes(bitmap[:8]),b"\x77"+b"\x00"*7)
        self.assertEqual(bytes(bitmap[8:]),b"\xa5"*(len(bitmap)-8))
        self.assertEqual(self.lib.frontend_search_cell(60),0)
        self.assertEqual(self.lib.frontend_search_cell(131071),0)
        self.assertEqual(self.search("zzz"),0)
        self.lib.frontend_search_prepare()
        self.assertEqual(bytes(bitmap[:8]),b"\x00"*8)
        self.assertEqual(self.search("abc"),2)
        self.lib.frontend_search_prepare()
        self.assertEqual([self.lib.frontend_search_cell(i) for i in range(8)],
                         [1,1,1,0,1,1,1,0])

    def test_search_highlight_range_tracks_viewport_changes(self):
        active=var(self.lib,"frontend_paint_active")
        self.addCleanup(var,self.lib,"frontend_paint_active",active)
        var(self.lib,"frontend_paint_active",1)
        self.assertEqual(self.lib.term_init(24,8),0)
        self.feed("\x1b[8;20Habc")
        self.assertEqual(self.search("abc"),1)
        self.lib.frontend_search_prepare()
        self.assertEqual(self.lib.frontend_search_cell(187),1)
        self.assertEqual(self.lib.term_init(12,5),0)
        self.feed("abc")
        self.assertEqual(self.search("abc"),1)
        self.lib.frontend_search_prepare()
        self.assertEqual(self.lib.frontend_search_cell(0),1)
        self.assertEqual(self.lib.frontend_search_cell(187),0)
        self.assertEqual(self.lib.term_init(24,8),0)
        self.feed("no match")
        self.assertEqual(self.search("abc"),0)
        self.lib.frontend_search_prepare()
        self.assertEqual(self.lib.frontend_search_cell(187),0)

    def test_unsafe_link_schemes_and_control_bytes_rejected(self):
        for uri in (b"file:///tmp/example",b"javascript:alert(1)",b"http://x\n--arg",b"https://x\xc2\x85bad",b"https://x/\xff"):
            self.assertEqual(self.lib.frontend_open_link(uri),-22)

    def scene(self,rev=1,disabled=False):
        return dict(v=1,op="replace",surface=91,rev=rev,events=True,root=1,nodes=[
            dict(id=1,type="column",children=[2,3,4,5]),
            dict(id=2,type="text",text="Native scene",style="heading"),
            dict(id=3,type="progress",value=5000,label="Half way"),
            dict(id=4,type="button",label="Run",action="task.run",enabled=not disabled),
            dict(id=5,type="row",children=[6,7]),
            dict(id=6,type="button",label="Next",action="task.next"),
            dict(id=7,type="button",label="Disabled",action="task.disabled",enabled=False)])

    def apply_scene(self,obj):
        data=json.dumps(obj,ensure_ascii=False,separators=(",",":")).encode()
        self.assertEqual(self.lib.term_ui_apply(data,len(data)),0)

    def capture_scene_actions(self):
        actions=[]
        CB=C.CFUNCTYPE(C.c_long,C.c_uint,C.c_uint64,C.c_uint64)
        @CB
        def invoke(node,surface,rev):actions.append((node,surface,rev));return 0
        self.callbacks.append(invoke)
        C.c_void_p.in_dll(self.lib,"frontend_ui_action_hook").value=C.cast(invoke,C.c_void_p).value
        return actions

    def test_zui_paint_pointer_tab_and_key_focus(self):
        actions=self.capture_scene_actions()
        self.apply_scene(self.scene())
        pixels,surface=self.paint()
        self.assertIn(0xff211d19,pixels)
        self.assertIn(0xffd4a373,pixels)
        self.assertEqual(self.lib.frontend_pointer(1,50,145,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,50,145,1,0),1)
        self.assertEqual(actions,[(4,91,1)])
        self.assertEqual(self.key(ord("x")),(0,b""))
        self.key(0xff09)
        self.key(0xff0d)
        self.assertEqual(actions[-1],(6,91,1))
        self.key(0xff09)
        self.key(0xff0d)
        self.assertEqual(actions[-1],(4,91,1))
        self.key(0xff1b)
        self.assertEqual(self.key(0xff1b,action=0),(0,b""))
        self.assertEqual(self.key(ord("x")),(1,b"x"))

    def test_zui_stale_press_owner_resize_and_readonly(self):
        actions=self.capture_scene_actions()
        self.apply_scene(self.scene())
        self.paint()
        self.lib.frontend_pointer(1,50,145,1,0)
        self.apply_scene(self.scene(2))
        self.paint()
        self.assertEqual(self.lib.frontend_pointer(2,50,145,1,0),1)
        self.assertEqual(actions,[])

        self.lib.frontend_pointer(1,50,145,1,0)
        C.c_uint64.in_dll(self.lib,"frontend_owner_epoch").value+=1
        self.paint()
        self.lib.frontend_pointer(2,50,145,1,0)
        self.assertEqual(actions,[])
        self.lib.frontend_pointer(1,50,145,1,0)
        self.lib.frontend_scene_invalidate()
        self.assertEqual(self.lib.frontend_pointer(2,50,145,1,0),1)
        self.assertEqual(actions,[])
        var(self.lib,"frontend_read_only",1)
        self.paint()
        self.assertEqual(self.lib.frontend_pointer(1,50,145,1,0),1)
        self.lib.frontend_pointer(2,50,145,1,0)
        self.assertEqual(actions,[])


    def test_context_release_and_removed_scene_restore_first_input(self):
        actions=self.capture_scene_actions()
        self.assertEqual(self.lib.frontend_pointer(1,300,200,3,0),1)
        self.paint()
        self.assertEqual(self.lib.frontend_pointer(2,300,200,3,0),1)
        self.key(0xff1b)
        self.key(0xff1b,action=0)
        self.apply_scene(self.scene())
        self.paint()
        self.assertEqual(self.lib.frontend_pointer(1,50,145,1,0),1)
        self.assertEqual(self.lib.frontend_pointer(2,50,145,1,0),1)
        self.assertEqual(actions,[(4,91,1)])
        self.apply_scene(dict(v=1,op="clear",surface=91,rev=2,base_rev=1))
        self.assertEqual(self.key(ord("z")),(1,b"z"))
        self.assertEqual(self.key(ord("z"),action=0),(0,b""))

    def test_zui_empty_columns_and_clipped_buttons(self):
        actions=self.capture_scene_actions()
        obj=dict(v=1,op="replace",surface=91,rev=1,events=True,root=1,nodes=[
            dict(id=1,type="column",children=[2,3,4]),
            dict(id=2,type="column",children=[]),
            dict(id=3,type="button",label="First",action="first"),
            dict(id=4,type="button",label="Last",action="last")])
        self.apply_scene(obj)
        self.paint(height=120)
        # The first button is clipped below its required height and cannot fire.
        self.lib.frontend_pointer(1,50,75,1,0)
        self.lib.frontend_pointer(2,50,75,1,0)
        self.assertEqual(actions,[])
        self.paint(height=240)
        self.lib.frontend_pointer(1,50,75,1,0)
        self.lib.frontend_pointer(2,50,75,1,0)
        self.assertEqual(actions,[(3,91,1)])

    def test_ui_image_alpha_generation_aspect_and_surface_clip(self):
        raw=bytes([255,0,0,128,0,0,255,255])
        self.feed(b"\x1b_Ga=t,f=32,s=2,v=1,i=42,q=2;"+base64.b64encode(raw)+b"\x1b\\")
        pixels=(C.c_uint32*32)(*([0x80402010]*32))
        surface=Surface(C.addressof(pixels),6,4,8*4,10,18,0,0,0)
        rect=(C.c_int*4)(-1,0,6,4)
        self.assertEqual(self.lib.frontend_draw_image(C.byref(surface),42,2**64-1,rect),1)
        # 6x3 aspect fit clipped one pixel at its left; compare the entire
        # visible transition, including premultiplied translucent coverage.
        for y in range(3):
            for x in range(5):
                expected=oracle_pixel([(255,0,0,128),(0,0,255,255)],2,
                                      (0,0,2,1),(6,3),(x+1,y),0x80402010)
                self.assertLessEqual(max(abs(a-b) for a,b in
                    zip(unpack(pixels[y*8+x]),unpack(expected))),2)
        self.assertEqual(pixels[5],0x80402010)
        self.assertEqual(pixels[6],0x80402010)
        self.assertEqual(pixels[24],0x80402010)
        old=bytes(pixels)
        self.assertEqual(self.lib.frontend_draw_image(C.byref(surface),42,999,rect),0)
        self.assertEqual(bytes(pixels),old)
        rect[0]=-20
        self.assertEqual(self.lib.frontend_draw_image(C.byref(surface),42,2**64-1,rect),0)
        self.assertEqual(bytes(pixels),old)

if __name__=="__main__":unittest.main()
