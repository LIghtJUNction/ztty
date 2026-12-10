#!/usr/bin/env python3
"""Direct Wayland wire and FD regression tests, without a compositor dependency.

The peer below is deliberately independent Python protocol code. It decodes real
requests and maps the client's actual wl_shm memfd. A separate --compositor gate
is used for real desktop qualification; these tests do not claim to replace it.
"""
from __future__ import annotations
import array
import ctypes as C
import mmap
import os
from pathlib import Path
import socket
import struct
import threading
import time
import unittest

from asm_frontend_test_support import build, var, XkbReference, ROOT

LIB = None
KEYMAP = None

def u(*values): return struct.pack('<'+'I'*len(values), *[(x & 0xffffffff) for x in values])
def string(value):
    data=value.encode() if isinstance(value,str) else value
    data+=b'\0'
    return u(len(data))+data+b'\0'*(-len(data)%4)
def parse_string(data,offset=0):
    length=struct.unpack_from('<I',data,offset)[0]
    end=offset+4+length
    assert end<=len(data) and (not length or data[end-1]==0)
    return data[offset+4:end-1] if length else b'', (end+3)&~3

class WireServer:
    def __init__(self, sock, delay_configure=0, scale=None, viewporter=None):
        self.sock=sock;self.lock=threading.Lock();self.running=True
        self.objects={1:'wl_display'}
        self.globals={1:('wl_compositor',4),2:('wl_shm',1),3:('wl_seat',5),
          4:('xdg_wm_base',1),5:('wl_data_device_manager',3),
          6:('zwp_primary_selection_device_manager_v1',1),7:('zwp_text_input_manager_v3',1)}
        if scale is not None:self.globals[8]=('wp_fractional_scale_manager_v1',1)
        if viewporter is True or (viewporter is None and scale is not None):
            self.globals[9]=('wp_viewporter',1)
        self.scale=scale;self.destination=None;self.damage=None;self.ime_rectangles=[]
        self.fds=[];self.buf=b'';self.images={};self.pools={};self.attached=0
        self.frame=0;self.ready=False;self.log=[];self.error=None;self.serial=10
        self.imserial=0;self.enabled=False;self.commits=0;self.acks=[]
        self.selections={};self.offers={};self.next_offer=0xff000000
        self.sources={};self.receives=[];self.writer_threads=[];self.held_fds=[]
        self.delay_configure=delay_configure;self.hold_frames=False;self.pending_frames=[]
        self.thread=threading.Thread(target=self.run,daemon=True)

    def send(self,obj,op,payload=b'',fd=None):
        data=u(obj,(len(payload)+8)<<16|op)+payload
        with self.lock:
            if not self.running:return
            if fd is None:self.sock.sendall(data)
            else:
                sent=self.sock.sendmsg([data],[(socket.SOL_SOCKET,socket.SCM_RIGHTS,array.array('i',[fd]))])
                if sent<len(data):self.sock.sendall(data[sent:])
    def delete(self,obj):
        self.send(1,1,u(obj));self.objects.pop(obj,None)
    def run(self):
        try:
            while self.running:
                data,anc,flags,_=self.sock.recvmsg(65536,4096)
                if not data:break
                assert not flags & socket.MSG_CTRUNC
                for level,kind,bytes_ in anc:
                    assert level==socket.SOL_SOCKET and kind==socket.SCM_RIGHTS
                    self.fds.extend(array.array('i',bytes_[:len(bytes_)//4*4]))
                self.buf+=data
                while len(self.buf)>=8:
                    obj,word=struct.unpack_from('<II',self.buf)
                    size=word>>16;op=word&65535
                    assert size>=8 and not size%4,(obj,op,size)
                    if len(self.buf)<size:break
                    payload=self.buf[8:size];self.buf=self.buf[size:]
                    self.request(obj,op,payload)
        except (OSError,ValueError) as exc:
            if self.running:self.error=exc
        except BaseException as exc:self.error=exc

    def configure(self,width=0,height=0):
        self.serial+=1
        self.send(self.top,0,u(width,height,0))
        self.send(self.xdg,0,u(self.serial))
    def preferred_scale(self,scale):
        self.scale=scale;self.send(self.fractional,0,u(scale))
    def enter(self):
        self.serial+=1
        self.send(self.keyboard,1,u(self.serial,self.surface,0))
        self.send(self.text,0,u(self.surface))
    def key(self,key,pressed=1,mods=None):
        self.serial+=1
        if mods is not None:self.send(self.keyboard,4,u(self.serial,mods,0,0,0))
        self.send(self.keyboard,3,u(self.serial,100,key,pressed))
    def pointer_at(self,x,y):
        self.serial+=1
        self.send(self.pointer,0,u(self.serial,self.surface,x<<8,y<<8))
    def button(self,button,pressed=1):
        self.serial+=1
        self.send(self.pointer,3,u(self.serial,100,button,pressed))
    def add_offer(self,data,kind=0,mode='normal'):
        oid=self.next_offer;self.next_offer+=1
        self.offers[oid]=(data,kind,mode)
        device=self.data_device if kind==0 else self.primary_device
        self.send(device,0,u(oid))
        self.send(oid,0,string('application/x-unrecognized'))
        self.send(oid,0,string('text/plain'))
        self.send(oid,0,string('text/plain;charset=utf-8'))
        self.send(device,5 if kind==0 else 1,u(oid))
        return oid
    def request_source(self,source,close_reader=False):
        read,write=os.pipe2(os.O_CLOEXEC)
        os.set_blocking(read,False)
        kind=self.sources[source][0]
        self.send(source,1 if kind==0 else 0,string('text/plain;charset=utf-8'),write)
        os.close(write)
        if close_reader:os.close(read);return None
        return read
    def writer(self,fd,data,mode):
        if mode=='hang':self.held_fds.append(fd);return
        try:
            for offset in range(0,len(data),4093):
                block=data[offset:offset+4093]
                while block:
                    n=os.write(fd,block);block=block[n:]
                if mode=='slow':time.sleep(.002)
        except (BrokenPipeError,OSError):pass
        finally:os.close(fd)
    def request(self,obj,op,p):
        t=self.objects.get(obj)
        words=list(struct.unpack('<'+'I'*(len(p)//4),p))
        self.log.append((obj,t,op,words[:10]))
        if obj in self.offers:
            data,kind,mode=self.offers[obj]
            if op==(1 if kind==0 else 0):
                mime,end=parse_string(p)
                assert mime==b'text/plain;charset=utf-8' and end==len(p) and self.fds
                fd=self.fds.pop(0);self.receives.append((obj,mime))
                if isinstance(data,int):
                    source=data;source_kind=self.sources[source][0]
                    self.send(source,1 if source_kind==0 else 0,string(mime),fd);os.close(fd)
                else:
                    th=threading.Thread(target=self.writer,args=(fd,data,mode),daemon=True)
                    self.writer_threads.append(th);th.start()
            elif op==(2 if kind==0 else 1):self.offers.pop(obj)
            else:raise AssertionError(('offer request',op))
            return
        assert t is not None,('unknown object',obj,op)
        if t=='wl_display':
            child=words[0]
            if op==1:
                self.objects[child]='wl_registry'
                for name,(face,version) in self.globals.items():self.send(child,0,u(name)+string(face)+u(version))
            elif op==0:self.send(child,0,u(0));self.delete(child)
            else:raise AssertionError(('display',op))
        elif t=='wl_registry':
            name=words[0];face,end=parse_string(p,4)
            version,child=struct.unpack_from('<II',p,end)
            assert face.decode()==self.globals[name][0] and 1<=version<=self.globals[name][1]
            face=face.decode();self.objects[child]=face
            if face=='wl_seat':self.seat=child;self.send(child,0,u(3))
            if face=='wl_shm':self.send(child,0,u(1))
        elif t=='wl_compositor':
            assert op==0
            self.objects[words[0]]='wl_surface'
            if not hasattr(self,'surface'):self.surface=words[0]
        elif t=='wp_viewporter':
            assert op==1 and len(words)==2 and words[1]==self.surface
            self.viewport=words[0];self.objects[words[0]]='wp_viewport'
        elif t=='wp_viewport':
            assert op==2 and len(words)==2 and all(0<x<8193 for x in words)
            self.destination=tuple(words)
        elif t=='wp_fractional_scale_manager_v1':
            assert op==1 and len(words)==2 and words[1]==self.surface
            self.fractional=words[0];self.objects[words[0]]='wp_fractional_scale_v1'
            self.preferred_scale(self.scale)
        elif t=='wl_seat':
            if op==1:
                self.keyboard=words[0];self.objects[words[0]]='wl_keyboard'
                fd=os.memfd_create('ztty-test-keymap',os.MFD_CLOEXEC)
                os.write(fd,KEYMAP)
                self.send(words[0],0,u(1,len(KEYMAP)),fd);os.close(fd)
                self.send(words[0],5,u(25,400))
            elif op==0:self.pointer=words[0];self.objects[words[0]]='wl_pointer'
            else:raise AssertionError(('seat',op))
        elif t=='xdg_wm_base':
            if op==2:self.xdg=words[0];self.objects[words[0]]='xdg_surface'
            else:assert op==3
        elif t=='xdg_surface':
            if op==1:self.top=words[0];self.objects[words[0]]='xdg_toplevel'
            elif op==4:self.acks.append(words[0])
            else:assert op==3
        elif t=='xdg_toplevel':assert op in (2,3,8)
        elif t in ('wl_data_device_manager','zwp_primary_selection_device_manager_v1'):
            kind=int(t.startswith('zwp'))
            if op==1:
                self.objects[words[0]]='primary_device' if kind else 'wl_data_device'
                if kind:self.primary_device=words[0]
                else:self.data_device=words[0]
            else:
                assert op==0
                self.objects[words[0]]='primary_source' if kind else 'wl_data_source'
                self.sources[words[0]]=(kind,[])
        elif t in ('wl_data_device','primary_device'):
            kind=int(t=='primary_device');assert op==(0 if kind else 1)
            self.selections[kind]=words[0]
        elif t in ('wl_data_source','primary_source'):
            if op==0:self.sources[obj][1].append(parse_string(p)[0])
            elif op==1:self.sources.pop(obj);self.delete(obj)
            else:raise AssertionError(('source',op))
        elif t=='zwp_text_input_manager_v3':self.text=words[0];self.objects[words[0]]='text_input'
        elif t=='text_input':
            if op==1:self.enabled=True
            elif op==2:self.enabled=False
            elif op==7:
                self.imserial+=1;self.send(obj,5,u(self.imserial))
            elif op==6:self.ime_rectangles.append(tuple(words))
            else:assert op in (3,4,5)
        elif t=='wl_shm':
            assert op==0 and self.fds
            pool,size=words;fd=self.fds.pop(0)
            self.pools[pool]=(fd,size);self.objects[pool]='wl_shm_pool'
        elif t=='wl_shm_pool':
            if op==0:
                child,offset,w,h,stride,fmt=words;fd,size=self.pools[obj]
                assert fmt==0 and stride==w*4 and offset+stride*h<=size
                self.images[child]=(mmap.mmap(fd,size),w,h,stride);self.objects[child]='wl_buffer'
            elif op==1:
                fd,size=self.pools.pop(obj);os.close(fd);self.delete(obj)
            else:raise AssertionError(('pool',op))
        elif t=='wl_pointer':
            assert op in (0,1)
            if op==0:self.cursor=(words[1],words[2],words[3])
        elif t=='wl_surface' and obj!=self.surface:
            assert op in (0,1,2,6)
            if op==1:self.cursor_buffer=words[0]
            if op==6 and getattr(self,'cursor_buffer',0):self.send(self.cursor_buffer,0)
        elif t=='wl_surface':
            if op==1:self.attached=words[0]
            elif op==3:self.frame=words[0];self.objects[words[0]]='frame'
            elif op==6:
                if not self.ready:
                    self.ready=True
                    if self.delay_configure:
                        timer=threading.Timer(self.delay_configure,self.initial_configure)
                        timer.daemon=True;timer.start()
                    else:self.initial_configure()
                else:
                    self.commits+=1
                    if self.hold_frames:self.pending_frames.append((self.attached,self.frame));self.frame=0
                    else:self.finish_frame(self.attached,self.frame);self.frame=0
            elif op==9:self.damage=tuple(words)
            else:raise AssertionError(('surface',op))
        elif t=='wl_buffer':
            assert op==0
            self.images.pop(obj)[0].close();self.delete(obj)
        else:raise AssertionError((obj,t,op))
    def initial_configure(self):self.configure();self.enter()
    def finish_frame(self,buffer,frame):
        self.send(buffer,0)
        if frame:self.send(frame,0,u(1234));self.delete(frame)
    def close(self):
        self.running=False
        try:self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:pass
        self.sock.close();self.thread.join(1)
        for fd in self.fds+self.held_fds:
            try:os.close(fd)
            except OSError:pass
        for fd,size in self.pools.values():
            try:os.close(fd)
            except OSError:pass
        for image,*_ in self.images.values():image.close()
        for thread in self.writer_threads:thread.join(1)

class WaylandTests(unittest.TestCase):
    def setUp(self):
        self.server=None
        for name,value in [('frontend_read_only',0),('frontend_workspace',0),('frontend_action',0),
          ('frontend_selection_valid',0),('wayland_input_budget',4096),('wayland_clipboard_status',0)]:var(LIB,name,value)
        self.assertEqual(LIB.term_init(80,24),0)
    def tearDown(self):
        LIB.wayland_close()
        C.c_void_p.in_dll(LIB,'frontend_clipboard_callback').value=None
        if self.server:
            self.server.close()
            self.assertIsNone(self.server.error)
    def open(self,delay=0,scale=None,viewporter=None):
        client,server=socket.socketpair()
        self.server=WireServer(server,delay,scale,viewporter)
        self.server.thread.start()
        var(LIB,'wayland_inherited_fd',client.detach())
        self.assertGreaterEqual(LIB.wayland_open(None,None,b'ztty native test'),0)
        self.pump(.025)
        return self.server
    def pump(self,seconds=.01,until=None):
        end=time.monotonic()+seconds;data=bytearray();flags=0
        while True:
            event=LIB.wayland_handle();flags|=event
            if event&4:raise AssertionError(('backend closed',var(LIB,'wayland_last_error')))
            size=var(LIB,'wayland_input_len')
            data.extend(bytes((C.c_ubyte*4096).in_dll(LIB,'wayland_input'))[:size])
            if self.server.error:raise self.server.error
            if until and until():break
            if time.monotonic()>=end:break
            time.sleep(.001)
        return bytes(data),flags
    def feed(self,text):
        data=text.encode() if isinstance(text,str) else text
        LIB.term_feed(data,len(data))
    def copy(self,lo,hi):
        var(LIB,'frontend_selection_valid',1);var(LIB,'frontend_selection_lo',lo);var(LIB,'frontend_selection_hi',hi)
        previous=self.server.selections.get(0)
        self.server.key(46,mods=5)
        self.pump(.03,lambda:self.server.selections.get(0)!=previous)
        return self.server.selections[0]
    def read_source(self,source):
        fd=self.server.request_source(source)
        out=bytearray();end=time.monotonic()+3
        try:
            while time.monotonic()<end:
                self.pump(.001)
                try:
                    block=os.read(fd,65536)
                    if not block:return bytes(out)
                    out.extend(block)
                except BlockingIOError:pass
            self.fail('source did not finish')
        finally:os.close(fd)
    def test_real_shm_pixels_unicode_and_idle_frame(self):
        server=self.open(delay=.02)
        self.feed('\x1b[31mztty native Wayland\x1b[0m\r\nTrueType: é Å g\r\nCFF Unicode: 中文汉語 日本語 한국어\r\n')
        self.assertEqual(LIB.wayland_render(),0)
        self.pump(.05,lambda:server.commits==1)
        image,w,h,stride=server.images[server.attached]
        pixels=image[:]
        self.assertEqual((w,h,stride),(824,456,3296))
        self.assertEqual(pixels[-4:-1],bytes.fromhex('121416'))
        self.assertGreater(len(set(pixels[:100*stride])),16)
        from PIL import Image
        path=ROOT/'artifacts/asm/wayland.png';path.parent.mkdir(parents=True,exist_ok=True)
        Image.frombytes('RGBX',(w,h),pixels,'raw','BGRX').convert('RGB').save(path)
        self.pump(.03)
        for _ in range(5):self.assertEqual(LIB.wayland_handle(),0)
        self.assertEqual(server.commits,1)
    def test_keyboard_layout_dead_keys_release_repeat_and_backpressure(self):
        server=self.open();server.key(21,mods=0)
        self.assertEqual(self.pump()[0],b'z') # supplied German map, not a US guess
        server.key(41,mods=0);server.key(18,mods=0)
        self.assertEqual(self.pump()[0],'ê'.encode())
        var(LIB,'term_keyboard_flags',3)
        server.key(30,mods=4);server.key(30,0)
        self.assertEqual(self.pump()[0],b'\x1b[97;5u\x1b[97;5:3u')
        var(LIB,'term_keyboard_flags',0);var(LIB,'wayland_input_budget',0)
        server.key(30,mods=0)
        self.assertEqual(self.pump()[0],b'')
        self.assertEqual(var(LIB,'wayland_pending'),1)
        var(LIB,'wayland_input_budget',128)
        self.assertEqual(self.pump()[0],b'a')
        server.send(server.keyboard,5,u(50,10));server.key(30,mods=0)
        data,_=self.pump(.07)
        self.assertGreaterEqual(data.count(b'a'),2)
        server.key(30,0);self.pump();self.assertEqual(self.pump(.04)[0],b'')
    def test_destroyed_buffer_release_before_delete_id(self):
        server=self.open(scale=150)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        retired=server.attached
        deleted=[];delete=server.delete
        def defer_delete(obj):
            if obj==retired and not deleted:deleted.append(obj)
            else:delete(obj)
        server.delete=defer_delete
        server.hold_frames=True
        server.configure(980,1221);_,flags=self.pump(.02)
        self.assertTrue(flags&2)
        self.assertEqual(LIB.term_resize(var(LIB,'wayland_cols'),var(LIB,'wayland_rows')),0)
        self.assertEqual(LIB.wayland_render(),0)
        self.pump(.05,lambda:bool(deleted) and server.commits==2)
        self.assertEqual(deleted,[retired])
        replacement=server.attached
        self.assertNotEqual(replacement,retired)
        self.assertEqual(server.images[replacement][1:3],(1225,1526))
        # Reproduce the real compositor's late release after the client has
        # destroyed the old buffer and reused its local slot for a new buffer.
        server.send(retired,0);self.pump(.02)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.02)
        self.assertEqual(server.commits,2)
        delete(retired);self.pump(.02)
        server.hold_frames=False
        for buffer,frame in server.pending_frames:server.finish_frame(buffer,frame)
        server.pending_frames.clear();self.pump(.02)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        self.assertEqual(server.commits,3)
        self.assertEqual(server.attached,replacement)

    def test_resize_busy_buffers_and_close(self):
        server=self.open();server.hold_frames=True
        self.assertEqual(LIB.wayland_render(),0);self.pump(.02)
        server.configure(1024,600);_,flags=self.pump()
        self.assertTrue(flags&2)
        self.assertEqual((var(LIB,'wayland_cols'),var(LIB,'wayland_rows')),(100,32))
        self.assertEqual(LIB.term_resize(100,32),0)
        self.assertEqual(LIB.wayland_render(),0)
        self.assertEqual(server.commits,1)
        server.hold_frames=False
        for buffer,frame in server.pending_frames:server.finish_frame(buffer,frame)
        _,flags=self.pump();self.assertTrue(flags&1)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.02)
        self.assertEqual(server.images[server.attached][1:3],(1024,600))
        server.send(server.top,1);time.sleep(.005)
        self.assertEqual(LIB.wayland_handle()&4,4)
    def test_clipboard_large_receive_sanitization_and_primary(self):
        server=self.open()
        payload=('中文 abc\r\n'*12000).encode()+b'\x1b[31m\x00\x07END'
        expected=('中文 abc\n'*12000).encode()+b'[31mEND'
        var(LIB,'term_modes',65)
        server.add_offer(payload,mode='slow');self.pump()
        server.key(47,mods=5)
        received=bytearray();end=time.monotonic()+4
        while time.monotonic()<end:
            received.extend(self.pump(.01)[0])
            if received.endswith(b'\x1b[201~'):break
        self.assertEqual(bytes(received),b'\x1b[200~'+expected+b'\x1b[201~')
        self.assertEqual(var(LIB,'wayland_clipboard_status'),0)
        var(LIB,'term_modes',1)
        server.add_offer(b'PRIMARY',1);self.pump();server.pointer_at(20,20);server.button(274)
        received=bytearray();end=time.monotonic()+1
        while time.monotonic()<end and bytes(received)!=b'PRIMARY':received.extend(self.pump(.01)[0])
        self.assertEqual(bytes(received),b'PRIMARY')
    def test_copy_graphemes_soft_wrap_and_source_lifecycle(self):
        server=self.open();self.assertEqual(LIB.term_resize(5,8),0)
        self.feed('ab  中x')
        source=self.copy(0,7)
        self.assertEqual(self.read_source(source),'ab  中x'.encode())
        self.server.request_source(source,close_reader=True)
        self.pump(.02)
        self.assertEqual(var(LIB,'wayland_transfer_pending'),0)
        self.feed('\x1b[2J\x1b[H👩🏽\u200d💻Z')
        source=self.copy(0,2)
        self.assertEqual(self.read_source(source),'👩🏽\u200d💻Z'.encode())
    def test_self_paste_keeps_sources_and_keyboard_usable(self):
        server=self.open()
        self.feed('self paste')
        source=self.copy(0,9)
        server.add_offer(source);self.pump();server.key(47,mods=5)
        received=bytearray();end=time.monotonic()+1
        while time.monotonic()<end and bytes(received)!=b'self paste':received.extend(self.pump(.01)[0])
        self.assertEqual(bytes(received),b'self paste')
        server.key(30,mods=0)
        self.assertEqual(self.pump()[0],b'a')
    def test_ime_preedit_commit_stale_done_and_invalid_delete(self):
        server=self.open();self.assertTrue(server.enabled)
        server.send(server.text,2,string('拼音')+u(0,6));server.send(server.text,5,u(server.imserial))
        self.pump();self.assertEqual(var(LIB,'frontend_preedit_len'),6)
        self.assertEqual(bytes((C.c_char*4096).in_dll(LIB,'frontend_preedit'))[:6],'拼音'.encode())
        server.send(server.text,3,string('你好'));server.send(server.text,5,u(0))
        self.assertEqual(self.pump()[0],'你好'.encode())
        self.assertEqual(var(LIB,'frontend_preedit_len'),0)
        server.send(server.text,3,string('DROP'));server.send(server.text,4,u(1,0));server.send(server.text,5,u(server.imserial))
        self.assertEqual(self.pump()[0],b'')
        var(LIB,'wayland_input_budget',0)
        server.send(server.text,3,string('queued'));server.send(server.text,5,u(server.imserial));self.pump()
        self.assertEqual(var(LIB,'wayland_paste_pending'),1)
        var(LIB,'wayland_input_budget',4096)
        self.assertEqual(self.pump()[0],b'queued')
    def test_ime_preedit_preserves_pixels_beyond_the_composition(self):
        server=self.open()
        self.feed('\x1b[?25l\x1b[1;20Hright of preedit\x1b[H')

        def frame():
            commit=server.commits+1
            self.assertEqual(LIB.wayland_render(),0)
            self.pump(.05,lambda:server.commits==commit)
            self.assertEqual(server.commits,commit)
            self.pump(.02)
            return server.images[server.attached][0][:]

        before=frame()
        for text in ('拼音abc','拼'):
            server.send(server.text,2,string(text)+u(0,len(text.encode())))
            server.send(server.text,5,u(server.imserial))
            self.assertEqual(self.pump()[0],b'')
            composed=frame()
            self.assertNotEqual(composed,before)
            _,width,height,stride=server.images[server.attached]
            for row in range(height):
                far_right=slice(row*stride+width//8*4,(row+1)*stride)
                self.assertEqual(composed[far_right],before[far_right])
        server.send(server.text,3,string('拼'))
        server.send(server.text,5,u(server.imserial))
        self.assertEqual(self.pump()[0],'拼'.encode())
        self.assertEqual(frame(),before)
    def test_observer_does_not_request_paste_or_enable_ime(self):
        server=self.open();var(LIB,'frontend_read_only',1);var(LIB,'wayland_input_budget',0)
        server.add_offer(b'NO');self.pump()
        server.key(47,mods=5);server.key(30,mods=0)
        self.assertEqual(self.pump()[0],b'');self.assertFalse(server.enabled)
        self.assertEqual(server.receives,[])
        self.feed('copy observer')
        source=self.copy(0,12)
        self.assertEqual(self.read_source(source),b'copy observer')
        self.assertEqual(var(LIB,'wayland_pending'),0)
    def test_mouse_wheel_all_up_steps_and_selection(self):
        server=self.open();var(LIB,'term_mouse_tracking',1000);var(LIB,'term_modes',33)
        server.pointer_at(20,20)
        server.send(server.pointer,8,u(0,-3));server.send(server.pointer,5)
        self.assertEqual(self.pump()[0],b'\x1b[<64;1;1M'*3)
        var(LIB,'term_mouse_tracking',0)
        self.feed('select')
        server.button(272);server.send(server.pointer,2,u(100,65<<8,20<<8));server.button(272,0)
        self.pump(.03,lambda:1 in server.selections)
        self.assertEqual(self.read_source(server.selections[1]),b'select')
    def test_abandoned_paste_times_out_and_retry_works(self):
        server=self.open();server.add_offer(b'',mode='hang');self.pump();server.key(47,mods=5)
        self.pump(2.2,lambda:var(LIB,'wayland_clipboard_status')==-110)
        self.assertEqual(var(LIB,'wayland_clipboard_status'),-110)
        var(LIB,'wayland_clipboard_status',0)
        server.add_offer(b'retry');self.pump();server.key(47,mods=5)
        received=bytearray();end=time.monotonic()+1
        while time.monotonic()<end and bytes(received)!=b'retry':received.extend(self.pump(.01)[0])
        self.assertEqual(bytes(received),b'retry')
    def test_native_clipboard_api_preserves_raw_osc52_payload_and_identity(self):
        server=self.open()
        payload=b'OSC52\x1b raw\r\n'
        self.assertEqual(LIB.wayland_clipboard_set(0,payload,len(payload)),0)
        self.pump(.03,lambda:0 in server.selections)
        self.assertEqual(self.read_source(server.selections[0]),payload)
        replies=[]
        callback_type=C.CFUNCTYPE(None,C.c_uint64,C.c_uint,C.c_void_p,C.c_size_t,C.c_long)
        self.callback=callback_type(lambda ident,kind,ptr,size,status:replies.append((ident,kind,C.string_at(ptr,size) if ptr else b'',status)))
        C.c_void_p.in_dll(LIB,'frontend_clipboard_callback').value=C.cast(self.callback,C.c_void_p).value
        server.add_offer(payload);self.pump()
        self.assertEqual(LIB.wayland_clipboard_get(0,0x1234567812345678),0)
        data,_=self.pump(.5,lambda:bool(replies))
        self.assertEqual(data,b'')
        self.assertEqual(replies,[(0x1234567812345678,0,payload,0)])
        var(LIB,'frontend_read_only',1)
        self.assertEqual(LIB.wayland_clipboard_get(0,2),-1)
        self.assertEqual(LIB.wayland_clipboard_set(0,payload,len(payload)),-1)


    def test_fractional_protocols_physical_buffer_logical_pointer_and_ime(self):
        LIB.frontend_ui_shutdown()
        server=self.open(scale=150)
        self.feed('Fractional glyphs: office é 中文\x1b[3;4H')
        logical=(var(LIB,'wayland_surface_width'),var(LIB,'wayland_surface_height'))
        metrics=tuple(var(LIB,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height','frontend_padding'))
        self.assertEqual(var(LIB,'wayland_scale120'),150)
        self.assertEqual(LIB.wayland_render(),0)
        self.pump(.05,lambda:server.commits==1)
        image,w,h,stride=server.images[server.attached]
        self.assertEqual((w,h),tuple((x*150+60)//120 for x in logical))
        self.assertEqual(stride,w*4)
        self.assertEqual(server.destination,logical)
        self.assertEqual(server.damage,(0,0,w,h))
        self.assertEqual(var(LIB,'frontend_raster_pixels'),(metrics[0]*150+60)//120)
        self.assertGreater(len(set(image[:])),16)
        # Pointer and text-input-v3 use surface-local coordinates even though
        # the attached buffer has 25 percent more pixels along each axis.
        self.pump(.03)
        cw,ch,pad=metrics[1:]
        self.assertEqual(server.ime_rectangles[-1],(pad+3*cw,pad+2*ch,cw,ch))
        var(LIB,'term_mouse_tracking',1000);var(LIB,'term_modes',33)
        server.pointer_at(pad+3*cw+1,pad+2*ch+1);server.button(272)
        self.assertEqual(self.pump()[0],b'\x1b[<0;4;3M')
        self.assertEqual(tuple(var(LIB,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height','frontend_padding')),metrics)

    def test_fractional_density_change_waits_for_frame_and_rounds_resize(self):
        server=self.open(scale=150);server.hold_frames=True
        self.feed('dynamic density')
        metrics=tuple(var(LIB,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height'))
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        first=server.attached;old_size=server.images[first][1:3]
        overlay=var(LIB,'frontend_overlay_generation')
        server.preferred_scale(180);server.configure(801,455)
        _,flags=self.pump(.03);self.assertTrue(flags&2)
        self.assertEqual(var(LIB,'frontend_overlay_generation'),overlay+1)
        self.assertEqual(LIB.term_resize(var(LIB,'wayland_cols'),var(LIB,'wayland_rows')),0)
        self.assertEqual(LIB.wayland_render(),0);self.assertEqual(server.commits,1)
        self.assertEqual(server.images[first][1:3],old_size)
        server.hold_frames=False
        for buffer,frame in server.pending_frames:server.finish_frame(buffer,frame)
        _,flags=self.pump(.03);self.assertTrue(flags&1)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        self.assertEqual(server.images[server.attached][1:3],(1202,683))
        self.assertEqual(server.destination,(801,455))
        self.assertEqual(server.damage,(0,0,1202,683))
        self.assertEqual(var(LIB,'frontend_raster_pixels'),(metrics[0]*180+60)//120)
        server.preferred_scale(120);_,flags=self.pump(.03)
        self.assertTrue(flags&1);self.assertFalse(flags&2)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        self.assertEqual(server.images[server.attached][1:3],(801,455))
        self.assertEqual(server.destination,(801,455))
        self.assertEqual(var(LIB,'frontend_raster_pixels'),metrics[0])
        self.assertEqual(tuple(var(LIB,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height')),metrics)

    def test_released_old_buffers_are_reclaimed_after_resize_and_scale(self):
        server=self.open(scale=150);server.hold_frames=True
        self.feed('Retain the current frame; release obsolete buffers.')

        def render():
            before=server.commits
            self.assertEqual(LIB.wayland_render(),0)
            self.pump(.1,lambda:bool(server.pending_frames))
            self.assertEqual(server.commits,before+1)
            buffer,frame=server.pending_frames.pop(0)
            self.assertTrue(frame)
            # A frame callback permits another commit while the compositor
            # continues to own the old buffer until its separate release.
            server.send(frame,0,u(1234));server.delete(frame)
            self.pump(.03)
            return buffer

        def resize(width,height,scale):
            server.configure(width,height);server.preferred_scale(scale)
            self.pump(.03)
            self.assertEqual(LIB.term_resize(var(LIB,'wayland_cols'),var(LIB,'wayland_rows')),0)

        first=render();second=render()
        self.assertNotEqual(first,second)
        server.send(first,0);server.send(second,0);self.pump(.03)
        self.assertIn(first,server.images);self.assertIn(second,server.images)

        # Both old buffers are free. Allocation replaces the first slot; the
        # later free slot must also be destroyed after the new-size commit.
        resize(803,457,180)
        third=render()
        self.pump(.1,lambda:first not in server.images and second not in server.images)
        self.assertNotIn(first,server.images);self.assertNotIn(second,server.images)
        self.assertEqual(server.images[third][1:3],(1205,686))

        # The previous-size buffer is still in use during another resize.
        # Its release must reclaim it even when no further frame is rendered.
        resize(799,451,120)
        current=render()
        self.assertIn(third,server.images)
        self.assertEqual(server.images[current][1:3],(799,451))
        pixels=server.images[current][0][:]
        server.send(third,0)
        self.pump(.1,lambda:third not in server.images)
        self.assertNotIn(third,server.images)
        self.assertEqual(server.images[current][0][:],pixels)
        server.send(current,0);self.pump(.03)
        self.assertIn(current,server.images)

    def test_fractional_requires_both_protocols_otherwise_preserves_one_to_one(self):
        for scale,viewporter in ((None,None),(150,False),(None,True)):
            with self.subTest(scale=scale,viewporter=viewporter):
                server=self.open(scale=scale,viewporter=viewporter)
                self.assertEqual(var(LIB,'wayland_scale120'),120)
                self.assertFalse(hasattr(server,'viewport'));self.assertFalse(hasattr(server,'fractional'))
                self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
                self.assertEqual(server.images[server.attached][1:3],
                                 (var(LIB,'wayland_surface_width'),var(LIB,'wayland_surface_height')))
                self.assertIsNone(server.destination)
                LIB.wayland_close();server.close();self.assertIsNone(server.error);self.server=None

    def test_fractional_huge_preference_cannot_overflow_buffer_allocation(self):
        server=self.open(scale=0xffffffff)
        self.assertEqual(LIB.wayland_render(),-12)
        self.assertFalse(server.images)
        server.preferred_scale(120);self.pump(.03)
        self.assertEqual(LIB.wayland_render(),0);self.pump(.03)
        self.assertEqual(server.images[server.attached][1:3],
                         (var(LIB,'wayland_surface_width'),var(LIB,'wayland_surface_height')))

    def test_fractional_zero_preference_is_protocol_error(self):
        server=self.open(scale=150);server.preferred_scale(0)
        time.sleep(.005)
        self.assertEqual(LIB.wayland_handle()&4,4)
        self.assertEqual(var(LIB,'wayland_last_error'),-71)

    def test_malformed_event_length_closes_cleanly(self):
        server=self.open()
        with server.lock:server.sock.sendall(u(server.keyboard,7<<16|3))
        time.sleep(.005)
        self.assertEqual(LIB.wayland_handle()&4,4)
        self.assertEqual(var(LIB,'wayland_last_error'),-71)

if __name__=='__main__':
    LIB=build()
    ref=XkbReference('de');KEYMAP=ref.text;ref.close()
    unittest.main(verbosity=2)
