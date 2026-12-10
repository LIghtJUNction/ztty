#!/usr/bin/env python3
"""Real assembly OSC52 streams and VT/JSON snapshots, with callback capture only."""
import base64
import ctypes as C
import json
import pathlib
import random
import struct
import subprocess
import tempfile
import unittest
from asm_frontend_test_support import DEPS

ROOT = pathlib.Path(__file__).resolve().parents[1]
ADAPTER = r'''
#include <stdint.h>
#include <stddef.h>
extern char **environ;
char **process_env;
void *session_request_root;
unsigned char reply[6000000], selected[16], clip[4194304];
size_t reply_len, selected_len, clip_len;
unsigned requests, operation, bell, reject;
void setup(void){process_env=environ;}
void term_present(void){}
void term_reply(const unsigned char *p,size_t n){
  while(n-- && reply_len<sizeof reply)reply[reply_len++]=*p++;
}
long term_clipboard_request(const unsigned char*s,unsigned n,unsigned op,
 const unsigned char*p,size_t len,unsigned bel){
  selected_len=n;for(unsigned i=0;i<n;i++)selected[i]=s[i];
  clip_len=len;for(size_t i=0;i<len;i++)clip[i]=p[i];
  requests++;operation=op;bell=bel;return reject?-1:0;
}
extern void mcp_json_z(const char*);
void session_info_json(void*p){mcp_json_z("{\"name\":\"test\"}");}
long session_request(void*p,unsigned c){return -38;}
'''

class TerminalIO(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='ztty-terminal-io-')
        path=pathlib.Path(cls.temp.name);(path/'adapter.c').write_text(ADAPTER)
        sources=[ROOT/"src"/(n+'.s')for n in ('common','terminal','text_protocol',
            'grapheme','reflow','theme','clipboard_protocol','session_vt','session_terminal_frame')]
        subprocess.run(['cc','-shared','-fPIC','-Wl,-Bsymbolic','-Wa,-I'+str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),
            *map(str,sources),str(path/'adapter.c'),str(DEPS/'lib/libmcp-wire.a'),'-o',str(path/'io.so')],check=True,capture_output=True)
        cls.l=C.CDLL(str(path/'io.so'));cls.l.setup()
        cls.l.term_feed.argtypes=[C.c_void_p,C.c_size_t]
        cls.l.term_row.restype=C.c_void_p
        cls.l.session_vt_row.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_void_p,C.c_size_t]
        cls.l.session_vt_row.restype=C.c_long
        cls.l.session_terminal_frame_worker.argtypes=[C.c_void_p]
        cls.l.clipboard_response.argtypes=[C.c_uint,C.c_void_p,C.c_size_t,C.c_uint]
        cls.l.term_cell_utf8.argtypes=[C.c_void_p,C.c_void_p,C.c_size_t]
    @classmethod
    def tearDownClass(cls):cls.temp.cleanup()
    def u32(self,n):return C.c_uint.in_dll(self.l,n)
    def u64(self,n):return C.c_size_t.in_dll(self.l,n)
    def setUp(self):
        self.l.term_init(20,4)
        self.l.term_history_rows(100000)
        self.u64('reply_len').value=0
        self.u32('requests').value=0
        self.u32('reject').value=0
    def feed(self,data,chunk=None):
        if isinstance(data,str):data=data.encode()
        for at in range(0,len(data),chunk or max(1,len(data))):
            part=data[at:at+(chunk or len(data))];self.l.term_feed(part,len(part))
    def wire(self,selectors,payload,bel=False,chunk=None):
        self.feed(b'\33]52;'+selectors+b';'+payload+(b'\7'if bel else b'\33\\'),chunk)
    def request(self):
        return (bytes((C.c_ubyte*16).in_dll(self.l,'selected'))[:self.u64('selected_len').value],
            self.u32('operation').value,bytes((C.c_ubyte*4194304).in_dll(self.l,'clip'))[:self.u64('clip_len').value],
            self.u32('bell').value)
    def reply(self):return bytes((C.c_ubyte*6000000).in_dll(self.l,'reply'))[:self.u64('reply_len').value]
    def test_clipboard_every_split_and_large_stream(self):
        raw='中文 é 👩🏽‍💻\r\n'.encode()
        wire=b'\33]52;ccps01;'+base64.b64encode(raw)+b'\33\\'
        for split in range(len(wire)+1):
            self.setUp();self.feed(wire[:split]);self.feed(wire[split:])
            self.assertEqual(self.u32('requests').value,1)
            self.assertEqual(self.request(),(b'cps01',1,raw,0))
        raw=('世界'*30000).encode();self.wire(b'c',base64.b64encode(raw),True,137)
        self.assertEqual(self.request(),(b'c',1,raw,1))
    def test_selector_defaults_and_invalid_base64_clears(self):
        self.wire(b'',b'');self.assertEqual(self.request(),(b's0',1,b'',0))
        for payload in (b'!',b'A',b'AB==',b'YWJ=',b'YW=J',b'====',b'YQ==Z',b'??'):
            self.wire(b'c',payload);self.assertEqual(self.request()[1:3],(1,b''),payload)
        before=self.u32('requests').value
        for selectors in (b'x',b'c'*17,b'c;p'):
            self.wire(selectors,b'eA==')
        # A semicolon starts a payload; "p;eA==" is invalid Base64 and clears.
        self.assertEqual(self.u32('requests').value,before+1)
    def test_clipboard_cancel_invalid_utf8_and_limits(self):
        for payload in (b'\0',b'\xff',b'\xed\xa0\x80',b'\xf0\x80\x80\x80'):
            self.wire(b'c',base64.b64encode(payload))
        self.feed(b'\33]52;c;aGVsbG8=\x18')
        self.feed(b'\33]52;c;aGVsbG8=\33[31m')
        self.assertEqual(self.u32('requests').value,0)
        raw=b'a'*4194304;self.wire(b'c',base64.b64encode(raw),chunk=8191)
        self.assertEqual(self.request()[2],raw)
        before=self.u32('requests').value
        self.wire(b'c',base64.b64encode(raw+b'b'),chunk=8191)
        self.wire(b'c',b'!'*5592408,chunk=8191)
        self.assertEqual(self.u32('requests').value,before)
    def test_query_denial_and_exact_base64_reply(self):
        self.wire(b'pc',b'?',True);self.assertEqual(self.request(),(b'pc',0,b'',1))
        self.u32('reject').value=1;self.wire(b'pc',b'?',True)
        self.assertEqual(self.reply(),b'\33]52;p;\7')
        for n in range(20):
            self.u64('reply_len').value=0;data=('世界'+str(n)).encode()*n
            self.l.clipboard_response(ord('c'),data,len(data),n%2)
            self.assertEqual(self.reply(),b'\33]52;c;'+base64.b64encode(data)+(b'\7'if n%2 else b'\33\\'))
        self.u64('reply_len').value=0;self.l.clipboard_response(ord('s'),b'\xff',1,0)
        self.assertEqual(self.reply(),b'\33]52;s;\33\\')
    def row(self,cols=None,y=0,cap=65536):
        out=C.create_string_buffer(cap+16);C.memset(out,0x7a,cap+16)
        n=self.l.session_vt_row(self.l.term_row(y),self.u32('term_cols').value,
            cols or self.u32('term_cols').value,out,cap)
        self.assertEqual(out.raw[cap:],b'z'*16)
        return n,out.raw[:max(0,n)]
    def cells(self):
        result=[]
        for x in range(self.u32('term_cols').value):
            p=self.l.term_row(0)+x*24;b=C.create_string_buffer(264)
            n=self.l.term_cell_utf8(p,b,264);cell=struct.unpack('<5IHBB',C.string_at(p,24))
            result.append((b.raw[:n],cell[3],cell[4],cell[5]&511,cell[6]))
        return result
    def test_vt_round_trip_styles_clusters_and_no_queries(self):
        self.feed('\33[1;2;3;4;5;6;7;8;9;38;2;3;5;7;48;2;8;9;10mÁ👩🏽‍💻中\33[0mZ')
        self.feed(b'\33[6n\33[c\33]52;c;?\7')
        before=self.cells();n,wire=self.row();self.assertGreater(n,0)
        self.assertNotIn(b'\33[6n',wire);self.assertNotIn(b']52;',wire)
        self.l.term_init(20,4);self.feed(wire);self.assertEqual(self.cells(),before)
    def test_vt_links_wide_clipping_and_bounded_output(self):
        self.feed('\33]8;;https://example.com/x\33\\A中\33]8;;\33\\Z')
        n,wire=self.row(cols=2)
        self.assertIn(b']8;;https://example.com/x',wire)
        self.assertNotIn('中'.encode(),wire)
        self.l.term_init(2,4);self.feed(wire);self.assertEqual([c[0]for c in self.cells()],[b'A',b' '])
        n,_=self.row(cap=3);self.assertLess(n,0)
        self.assertEqual(self.row(cols=5)[0]>0,True)
    def frame(self,cols=20,rows=4,since=None):
        slot=C.create_string_buffer(1048576)
        struct.pack_into('<QQ',slot,112,cols,rows)
        struct.pack_into('<QQ',slot,5176,91,0)
        struct.pack_into('<Q',slot,104,17)
        if since is not None:struct.pack_into('<QI',slot,73728,since,1)
        status=self.l.session_terminal_frame_worker(slot)
        if status:return status,None
        n=struct.unpack_from('<I',slot,88)[0];self.assertLessEqual(n,491520)
        return 0,json.loads(slot.raw[401408:401408+n])
    def test_json_frame_viewport_history_and_modes(self):
        self.feed('one\r\ntwo\r\nthree\r\nfour\r\nfive\r\nsix')
        self.feed('\33[?1h\33=\33[?1004h\33[?2004h\33[?1003h\33[?1006h\33[>7u')
        status,frame=self.frame(cols=9,rows=6);self.assertEqual(status,0)
        self.assertEqual((frame['cols'],frame['rows'],len(frame['lines'])),(9,6,6))
        self.assertEqual(frame['history_start']+len(frame['history']),frame['history_position'])
        self.assertEqual(len(frame['history']),2)
        self.assertEqual((frame['revision'],frame['control_epoch']),(91,17))
        self.assertTrue(all(frame['modes'][k]for k in ('app_cursor','app_keypad','focus_events','bracketed_paste','sgr_mouse')))
        self.assertEqual(frame['modes']['kitty_keyboard'],7)
        _,again=self.frame(since=frame['history_position']);self.assertEqual(again['history'],[])
        self.feed('\33[?1049h');_,alt=self.frame();self.assertTrue(alt['alternate']);self.assertEqual(alt['history'],[])
    def test_json_history_eviction_and_limit(self):
        self.l.term_history_rows(3)
        self.feed(''.join(str(n)+'\r\n'for n in range(50)))
        _,frame=self.frame(since=0)
        self.assertEqual(len(frame['history']),3);self.assertTrue(frame['history_truncated'])
        self.assertEqual(frame['history_position']-frame['history_start'],3)
        self.assertLess(self.frame(cols=1)[0],0)
        self.assertLess(self.frame(rows=257)[0],0)
    def test_theme_changes_defaults_and_palette_without_recoloring_literal_rgb(self):
        self.feed('\33[0mD\33[31mP\33[38;2;232;222;210mL\33[97mB\33[0m\33'+'7')
        palette=(C.c_uint*16)(*[0x102030+i for i in range(16)])
        self.assertEqual(self.l.term_apply_theme(0x112233,0x445566,palette),0)
        cells=self.cells()
        self.assertEqual([c[1]for c in cells[:4]],[0x112233,0x102031,0xe8ded2,0x10203f])
        self.assertEqual([c[2]for c in cells[:4]],[0x445566]*4)
        self.feed('\33[31m\33'+'8N');self.assertEqual(self.cells()[4][1],0x112233)
        self.feed('\33[?1049h\33[0mA')
        self.assertEqual(self.l.term_apply_theme(0x223344,0x556677,palette),0)
        self.assertEqual(self.cells()[0][1:3],(0x223344,0x556677))
        self.feed('\33[?1049l');self.assertEqual(self.cells()[0][1],0x223344)
        self.assertEqual(self.cells()[2][1],0xe8ded2)
        self.feed('\r\n\r\n\r\n\r\n')
        self.assertGreater(self.u32('term_hist_count').value,0)
        self.assertEqual(self.l.term_apply_theme(0x334455,0x667788,palette),0)
        self.u32('term_view_offset').value=self.u32('term_hist_count').value
        self.l.term_view_row.restype=C.c_void_p
        ptr=self.l.term_view_row(0)
        self.assertEqual(struct.unpack('<I',C.string_at(ptr+12,4))[0],0x334455)
        self.assertEqual(struct.unpack('<I',C.string_at(ptr+2*24+12,4))[0],0xe8ded2)

if __name__=='__main__':unittest.main()
