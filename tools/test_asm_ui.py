#!/usr/bin/env python3
"""Exercise the real ZUI/1 decoder, lifecycle and pointer-free frame transactions."""
import copy
import ctypes as C
import json
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from test_asm_graphics import ROOT, DEPS, ADAPTER, Image

HEADER=64; NODE=96; SIZE=58944
class UI(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder=tempfile.TemporaryDirectory(prefix='ztty-ui-')
        p=Path(cls.folder.name);(p/'adapter.c').write_text(ADAPTER)
        names=('common','terminal','text_protocol','grapheme','reflow','checkpoint',
               'ui')
        sources=[ROOT/"src"/(n+'.s')for n in names]+sorted((ROOT/"src").glob('graphics*.s'))
        subprocess.run(['cc','-shared','-fPIC','-Wl,-Bsymbolic','-Wl,-z,notext',
            '-Wa,-I'+str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),*map(str,sources),str(DEPS/"lib/libimagecodecs.a"),str(p/'adapter.c'),str(DEPS/'lib/libmcp-wire.a'),'-o',str(p/'ui.so')],
            check=True,capture_output=True)
        cls.l=C.CDLL(str(p/'ui.so'));cls.l.setup()
        cls.l.term_feed.argtypes=[C.c_void_p,C.c_size_t]
        cls.l.term_ui_apply.argtypes=[C.c_void_p,C.c_size_t]
        cls.l.term_ui_scene.restype=C.c_void_p
        cls.l.term_ui_node.argtypes=[C.c_uint32];cls.l.term_ui_node.restype=C.c_void_p
        cls.l.term_ui_action.argtypes=[C.c_uint32,C.c_uint64,C.c_uint64]
        cls.l.term_ui_action.restype=C.c_void_p
        cls.base=C.addressof((C.c_ubyte*SIZE).in_dll(cls.l,'term_ui_state'))
    @classmethod
    def tearDownClass(cls):cls.folder.cleanup()
    def setUp(self):
        self.l.term_graphics_event(1,1,0,0)
        C.memset(self.base,0,SIZE)
        self.assertEqual(self.l.term_init(30,12),0)
        self.l.term_ui_set_host(1)
        self.u64('reply_len').value=0
    def u64(self,n):return C.c_uint64.in_dll(self.l,n)
    def state(self):return C.string_at(self.base,SIZE)
    def feed(self,b):self.l.term_feed(b,len(b))
    def wire(self,obj):return b'\x1b_ZUI;1;'+json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode()+b'\x1b\\'
    def apply(self,obj):
        b=json.dumps(obj,ensure_ascii=False,separators=(',',':')).encode()
        return self.l.term_ui_apply(b,len(b))
    @staticmethod
    def scene(rev=1):
        return dict(v=1,op='replace',surface=9,rev=rev,root=1,events=True,nodes=[
            dict(id=1,type='column',children=[2,3,4,5,6]),
            dict(id=2,type='text',text='中\t🙂\n标题',style='heading'),
            dict(id=3,type='progress',value=2500,label='Preparing'),
            dict(id=4,type='button',label='Run',action='run.retry:1'),
            dict(id=5,type='image',image_id=42,alt='red',generation=0,cols=16,rows=8),
            dict(id=6,type='row',children=[])])
    def node(self,id):
        p=self.l.term_ui_node(id);self.assertTrue(p,id)
        def u32(off):return C.c_uint32.from_address(p+off).value
        def text(off,n):return C.string_at(self.base+C.c_uint64.from_address(p+off).value,u32(n)).decode()
        return dict(id=u32(0),type=u32(4),style=u32(8),enabled=u32(12),value=u32(16),
                    image=u32(20),cols=u32(24),rows=u32(28),generation=C.c_uint64.from_address(p+32).value,
                    text=text(40,48),action=text(56,64),generation_present=u32(84),
                    children=list((C.c_uint32*u32(80)).from_address(self.base+C.c_uint64.from_address(p+72).value)))
    def replies(self):return C.string_at(C.addressof((C.c_char*65536).in_dll(self.l,'replies')),self.u64('reply_len').value)
    def event(self,node=4,surface=9,rev=1):
        p=self.l.term_ui_action(node,surface,rev)
        if not p:return None
        raw=C.string_at(p,self.u64('term_ui_action_length').value)
        self.assertTrue(raw.startswith(b'\x1b_ZUI;1;')and raw.endswith(b'\x1b\\'))
        return json.loads(raw[8:-2])
    def checkpoint(self,full=True):
        with tempfile.TemporaryFile() as f:
            fn=self.l.term_checkpoint_export if full else self.l.graphics_frame_write
            self.assertEqual(fn(f.fileno(),0),0)
            f.seek(0);return f.read()
    def restore(self,b,full=True):
        with tempfile.TemporaryFile() as f:
            f.write(b);f.seek(0)
            return (self.l.term_checkpoint_import if full else self.l.graphics_frame_read)(f.fileno())
    def test_every_wire_split_and_interleaved_kitty_transfer(self):
        b=self.wire(self.scene())
        for split in range(len(b)+1):
            C.memset(self.base,0,SIZE)
            self.feed(b[:split]);self.feed(b[split:])
            self.assertEqual(self.node(2)['text'],'中\t🙂\n标题',split)
            self.assertEqual(self.node(1)['children'],[2,3,4,5,6])
        self.feed(b'\x1b_Ga=t,f=32,s=1,v=1,i=42,q=2,m=1;/wAA\x1b\\')
        self.feed(self.wire(self.scene(2)))
        self.feed(b'\x1b_ZUI;1;unfinished\x18')
        self.feed(b'\x1b_Gm=0;/w==\x1b\\')
        images=(Image*256).in_dll(self.l,'gfx_images')
        found=[i for i in images if i.used and i.id==42]
        self.assertEqual(len(found),1);self.assertEqual(C.string_at(found[0].pixels,4),b'\xff\0\0\xff')
    def test_updates_are_atomic_and_retain_unchanged_fields(self):
        self.assertEqual(self.apply(self.scene()),0)
        self.assertEqual(self.apply(dict(v=1,op='update',surface=9,base_rev=1,rev=2,set=[
            dict(id=3,value=10000),dict(id=4,enabled=False),dict(id=2,text='new') ])),0)
        self.assertEqual(self.node(3)['text'],'Preparing');self.assertEqual(self.node(3)['value'],10000)
        self.assertEqual(self.node(2)['style'],1);self.assertEqual(self.node(2)['text'],'new')
        self.assertIsNone(self.event(rev=2))
        old=self.state()
        for patches in ([dict(id=3,value=0),dict(id=4,action='invalid action')],
                        [dict(id=3,value=0),dict(id=3,value=1)], [dict(id=3,type='text')],
                        [dict(id=99,value=0)], [dict(id=3)], []):
            self.assertLess(self.apply(dict(v=1,op='update',surface=9,base_rev=2,rev=3,set=patches)),0)
            self.assertEqual(self.state(),old)
    def test_graph_unknown_fields_and_text_controls_are_rejected(self):
        self.assertEqual(self.apply(self.scene()),0);old=self.state()
        cases=[]
        for children in ([2,2,3,4,5,6],[1,2,3,4,5,6],[2,3,4,5],[2,3,4,5,6,999]):
            p=self.scene(2);p['nodes'][0]['children']=children;cases.append(p)
        p=self.scene(2);p['nodes'][1]['id']=1;cases.append(p)
        p=self.scene(2);p['nodes'][0]['type']='html';cases.append(p)
        p=self.scene(2);p['nodes'][1]['onclick']='bad';cases.append(p)
        p=self.scene(2);p['unexpected']=True;cases.append(p)
        for text in ('\0','\x1b[31m','\r','\x7f','\u0085','x'*4097):
            p=self.scene(2);p['nodes'][1]['text']=text;cases.append(p)
        for p in cases:
            self.assertLess(self.apply(p),0,p);self.assertEqual(self.state(),old)
        for raw in (b'{"v":1,"v":1,"op":"capabilities"}',b'{"v":1,"op":"capabilities","events":true}',
                    b'{"v":1,"op":"capabilities","bad":"\xff"}'):
            self.assertLess(self.l.term_ui_apply(raw,len(raw)),0);self.assertEqual(self.state(),old)
    def test_caps_host_optin_and_action_freshness(self):
        self.l.term_ui_set_host(0)
        self.assertLess(self.apply(self.scene()),0)
        self.assertEqual(self.apply(dict(v=1,op='capabilities')),0)
        self.assertFalse(json.loads(self.replies()[8:-2])['supported'])
        self.u64('reply_len').value=0;self.l.term_ui_set_host(1)
        self.assertEqual(self.apply(self.scene(7)),0)
        self.assertEqual(self.apply(dict(v=1,op='capabilities')),0)
        caps=json.loads(self.replies()[8:-2]);self.assertTrue(caps['supported'])
        self.assertEqual(caps['last_rev'],7);self.assertEqual(caps['max_frame'],65536)
        self.u64('reply_len').value=0
        self.assertIsNone(self.event(rev=6));self.assertIsNone(self.event(surface=8,rev=7))
        self.assertEqual(self.event(rev=7),dict(v=1,type='action',surface=9,rev=7,node=4,action='run.retry:1',event_id=1))
        self.assertEqual(self.event(rev=7)['event_id'],2)
        self.assertEqual(self.replies(),b'')
        C.c_uint64.from_address(self.base+48).value=2**64-1
        self.assertIsNone(self.event(rev=7))
    def test_host_optin_leaves_the_retained_zero_bss_page_untouched(self):
        # A fresh text-only worker must enable host support without making the
        # former flag's otherwise unused hot-BSS page private. Protect that
        # old page in a child so an accidental store is a real fault.
        import resource
        symbols={}
        shared=Path(self.folder.name)/'ui.so'
        for line in subprocess.check_output(['nm','-an',str(shared)],text=True).splitlines():
            fields=line.split()
            if len(fields)==3 and fields[2] in ('term_ui_host_enabled','ui_operation'):
                symbols[fields[2]]=int(fields[0],16)
        self.assertEqual(set(symbols),{'term_ui_host_enabled','ui_operation'})
        host=C.c_uint32.in_dll(self.l,'term_ui_host_enabled')
        load_base=C.addressof(host)-symbols['term_ui_host_enabled']
        retained=load_base+symbols['ui_operation']-4
        old_page=retained&-4096
        libc=C.CDLL(None,use_errno=True)
        libc.mprotect.argtypes=[C.c_void_p,C.c_size_t,C.c_int]
        libc.mprotect.restype=C.c_int
        child=os.fork()
        if child==0:
            try:
                resource.setrlimit(resource.RLIMIT_CORE,(0,0))
                host.value=0
                if libc.mprotect(old_page,4096,1)!=0:os._exit(10)
                self.l.term_ui_set_host(1)
                if host.value!=1:os._exit(11)
                self.l.term_ui_set_host(3)  # mask and identical-value path
                if host.value!=1 or C.c_uint32.from_address(retained).value!=0:os._exit(12)
                if libc.mprotect(old_page,4096,3)!=0:os._exit(13)
                os._exit(0)
            except BaseException:
                os._exit(14)
        waited,status=os.waitpid(child,0)
        self.assertEqual(waited,child)
        self.assertTrue(os.WIFEXITED(status),f'host opt-in wrote the protected BSS page: {status}')
        self.assertEqual(os.WEXITSTATUS(status),0)

    def test_committed_scene_owns_text_after_json_scratch_release(self):
        scene=self.scene()
        scene['nodes'][1]['text']='borrowed-'*450
        self.assertEqual(self.apply(scene),0)
        old=self.state()
        for _ in range(2):
            self.assertEqual(self.l.mcp_json_discard_scratch(),0)
            self.assertEqual(self.state(),old)
            self.assertEqual(self.node(2)['text'],scene['nodes'][1]['text'])
        self.assertLess(self.apply(dict(v=1,op='update',surface=9,base_rev=1,rev=2,
                                       set=[dict(id=4,action='invalid action')])),0)
        self.assertEqual(self.state(),old)
        self.assertEqual(self.l.mcp_json_discard_scratch(),0)
        self.assertEqual(self.apply(dict(v=1,op='update',surface=9,base_rev=1,rev=2,
                                        set=[dict(id=3,value=9000)])),0)
        self.assertEqual(self.node(2)['text'],scene['nodes'][1]['text'])
        self.assertEqual(self.event(rev=2)['action'],'run.retry:1')
    def test_clear_ris_and_real_screen_transitions_keep_revision_floor(self):
        self.assertEqual(self.apply(self.scene()),0)
        first=self.u64('term_ui_revision').value
        self.feed(b'\x1bc');self.assertFalse(self.l.term_ui_scene())
        self.assertGreater(self.u64('term_ui_revision').value,first)
        self.assertLess(self.apply(self.scene()),0)
        self.assertEqual(self.apply(self.scene(2)),0)
        self.feed(b'\x1b[?1049h');self.assertFalse(self.l.term_ui_scene())
        self.assertEqual(self.apply(self.scene(3)),0)
        self.feed(b'\x1b[?1049h');self.assertTrue(self.l.term_ui_scene())
        self.feed(b'\x1b[?1049l');self.assertFalse(self.l.term_ui_scene())
        self.assertEqual(self.apply(self.scene(4)),0)
        self.assertEqual(self.apply(dict(v=1,op='clear',surface=9,base_rev=4,rev=5)),0)
        self.assertFalse(self.l.term_ui_scene());self.assertLess(self.apply(self.scene(5)),0)
        self.assertEqual(self.apply(self.scene(6)),0)
        self.l.term_ui_set_host(0);self.l.term_ui_set_host(1)
        self.assertFalse(self.l.term_ui_scene());self.assertLess(self.apply(self.scene(6)),0)
        pending=self.wire(self.scene(7))
        self.feed(pending[:-2]);self.l.term_ui_set_host(0);self.l.term_ui_set_host(1)
        self.feed(pending[-2:]);self.assertFalse(self.l.term_ui_scene())
        self.assertEqual(self.apply(self.scene(7)),0)
    def test_limits_are_exact_and_oversized_wire_recovers(self):
        p=dict(v=1,op='replace',surface=1,rev=1,root=1,nodes=[dict(id=1,type='column',children=list(range(2,257)))]+[
            dict(id=i,type='text',text='x'*(4096 if i<10 else 0)) for i in range(2,257)])
        self.assertEqual(self.apply(p),0)
        old=self.state();p['rev']=2;p['nodes'][-1]['text']='x'
        self.assertLess(self.apply(p),0);self.assertEqual(self.state(),old)
        for depth,good in ((8,True),(9,False)):
            p=dict(v=1,op='replace',surface=1,rev=3,root=1,nodes=[dict(id=i,type='column',children=[i+1])for i in range(1,depth)]+[dict(id=depth,type='text',text='end')])
            self.assertEqual(self.apply(p)==0,good)
        old=self.state();self.feed(b'\x1b_ZUI;1;'+b'x'*65537+b'\x1b\\OK')
        self.assertEqual(self.state(),old)
    def test_checkpoint_and_frame_preserve_ui_and_pending_wire(self):
        self.assertEqual(self.apply(self.scene()),0)
        self.assertEqual(self.event()['event_id'],1)
        partial=self.wire(self.scene(2))
        self.feed(partial[:-7]);saved=self.checkpoint()
        self.feed(partial[-7:]);self.assertEqual(self.event(rev=2)['event_id'],2)
        self.assertEqual(self.restore(saved),0)
        self.assertEqual(self.event()['event_id'],2)
        self.feed(partial[-7:]);self.assertEqual(self.node(2)['text'],'中\t🙂\n标题')
        self.assertEqual(self.event(rev=2)['event_id'],3)
        frame=self.checkpoint(False)
        self.assertEqual(self.apply(self.scene(9)),0)
        self.assertEqual(self.restore(frame,False),0)
        self.assertEqual(self.event(rev=2)['event_id'],4)
    def test_empty_checkpoint_and_absent_record_can_replace_and_restore_ui(self):
        for full in (True, False):
            with self.subTest(full=full):
                self.setUp()
                empty = self.checkpoint(full)
                self.assertEqual(self.apply(self.scene()), 0)
                saved, expected = self.checkpoint(full), self.state()
                self.assertEqual(self.restore(empty, full), 0)
                self.assertFalse(self.l.term_ui_scene())
                self.assertFalse(self.l.term_ui_node(2))
                self.assertIsNone(self.event())
                self.assertEqual(self.restore(saved, full), 0)
                self.assertEqual(self.state(), expected)
                self.assertEqual(self.l.ui_checkpoint_prepare(-1), 0)
                self.l.ui_checkpoint_commit()
                self.assertFalse(self.l.term_ui_scene())
                self.assertEqual(self.apply(self.scene(2)), 0)
                self.assertEqual(self.node(2)['text'], '中\t🙂\n标题')

    def test_absent_header_staging_preserves_live_scene_and_revision_floors(self):
        def prepare(data):
            with tempfile.TemporaryFile() as f:
                f.write(data);f.seek(0)
                return self.l.ui_checkpoint_prepare(f.fileno())
        self.assertEqual(self.apply(self.scene()),0)
        self.assertEqual(self.event()['event_id'],1)
        self.assertEqual(self.apply(dict(v=1,op='clear',surface=9,base_rev=1,rev=2)),0)
        absent_header=self.state()[:HEADER]
        with tempfile.TemporaryFile() as f:
            self.assertEqual(self.l.ui_checkpoint_write(f.fileno()),0)
            f.seek(0);absent=f.read()
        self.assertEqual(len(absent),16+HEADER)
        self.assertEqual(self.apply(self.scene(3)),0)
        live=self.state()
        with tempfile.TemporaryFile() as f:
            self.assertEqual(self.l.ui_checkpoint_write(f.fileno()),0)
            f.seek(0);present=f.read()
        self.assertEqual(prepare(absent),0)
        self.assertEqual(self.state(),live)
        self.l.ui_checkpoint_commit()
        self.assertEqual(self.state()[:HEADER],absent_header)
        self.assertFalse(self.l.term_ui_scene())
        before=self.state()
        self.assertEqual(prepare(present),0)
        self.assertEqual(self.state(),before)
        self.l.ui_checkpoint_commit()
        self.assertEqual(self.state(),live)
        self.assertEqual(self.node(2)['text'],'中\t🙂\n标题')
        self.assertEqual(self.event(rev=3)['event_id'],2)

    def test_equal_absent_header_commit_does_not_write_live_pages(self):
        import resource
        commit = self.l.ui_checkpoint_commit
        commit.argtypes = []
        commit.restype = None
        libc = C.CDLL(None, use_errno=True)
        protect = libc.mprotect
        protect.argtypes = [C.c_void_p, C.c_size_t, C.c_int]
        protect.restype = C.c_int
        page_size = os.sysconf('SC_PAGE_SIZE')
        page = self.base // page_size * page_size
        span = ((self.base + HEADER + page_size - 1) // page_size * page_size) - page
        for floors in ((0, 0, 0), (7, 9, (1 << 64) - 1)):
            with self.subTest(floors=floors):
                header = bytearray(HEADER)
                struct.pack_into('<QQQ', header, 32, *floors)
                expected = bytes(header)
                record = b'ZUIST001' + struct.pack('<II', HEADER, 0) + expected
                with tempfile.TemporaryFile() as stream:
                    stream.write(record)
                    stream.seek(0)
                    self.assertEqual(self.l.ui_checkpoint_prepare(stream.fileno()), 0)
                commit()
                self.assertEqual(self.state()[:HEADER], expected)
                # Prepare has finished. Only the real leaf commit runs while
                # its equal destination is read-only; no callback is invoked.
                child = os.fork()
                if child == 0:
                    code = 0
                    try:
                        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
                        if protect(page, span, 1) != 0:
                            os._exit(10)
                        try:
                            commit()
                            if C.string_at(self.base, HEADER) != expected:
                                code = 11
                        finally:
                            if protect(page, span, 3) != 0:
                                code = 12
                    except BaseException:
                        code = 13
                    os._exit(code)
                waited, status = os.waitpid(child, 0)
                self.assertEqual(waited, child)
                self.assertTrue(os.WIFEXITED(status),
                                f'equal UI header commit wrote protected pages: {status}')
                self.assertEqual(os.WEXITSTATUS(status), 0)
                self.assertEqual(self.state()[:HEADER], expected)

    def test_bad_and_partial_absent_headers_do_not_publish_scratch(self):
        def prepare(data):
            with tempfile.TemporaryFile() as f:
                f.write(data);f.seek(0)
                return self.l.ui_checkpoint_prepare(f.fileno())
        self.assertEqual(self.apply(self.scene()),0)
        live=self.state()
        header=bytearray(HEADER)
        struct.pack_into('<QQQ',header,32,7,9,11)
        valid=b'ZUIST001'+struct.pack('<II',HEADER,0)+header
        cases=[valid[:n]for n in (0,8,15,16,17,47,79)]
        for offset,value in ((0,1),(8,1),(16,1),(20,1),(24,2),(28,1),(28,2),(56,1),(60,1)):
            bad=bytearray(valid);struct.pack_into('<I',bad,16+offset,value);cases.append(bad)
        bad=bytearray(valid);struct.pack_into('<I',bad,12,1);cases.append(bad)
        for data in cases:
            self.assertLess(prepare(data),0)
            self.assertEqual(self.state(),live)
        self.assertEqual(prepare(valid),0)
        self.assertEqual(self.state(),live)
        self.l.ui_checkpoint_commit()
        self.assertEqual(self.state()[:HEADER],bytes(header))
        self.assertFalse(self.l.term_ui_scene())
        self.assertEqual(self.l.ui_checkpoint_prepare(-1),0)
        self.l.ui_checkpoint_commit()
        self.assertEqual(self.state()[:HEADER],bytes(HEADER))
        self.assertEqual(self.apply(self.scene()),0)

    def test_corrupt_ui_checkpoint_does_not_partially_replace_graphics_or_scene(self):
        self.assertEqual(self.apply(self.scene()),0)
        saved=self.checkpoint();at=saved.index(b'ZUIST001')+16
        self.assertEqual(self.apply(self.scene(2)),0)
        old=self.state()
        cases=[]
        for offset,fmt,value in ((28,'I',2),(20,'I',257),(64+40,'Q',2**64-1),
                                 (64+72,'Q',0),(64+80,'I',256),(64+4,'I',7)):
            b=bytearray(saved);struct.pack_into('<'+fmt,b,at+offset,value);cases.append(bytes(b))
        cases.extend([saved[:-1],saved[:at+40]])
        for b in cases:
            self.assertLess(self.restore(b),0);self.assertEqual(self.state(),old)

if __name__=='__main__':unittest.main(verbosity=2)
