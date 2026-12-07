#!/usr/bin/env python3
"""Real X11 XIM transport/IC/keyboard acceptance with an owned protocol peer.

The peer is deliberately independent: Xlib is a test-only transport and each
XIM field is serialized here from the X Consortium protocol, not app helpers.
"""
import argparse
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import struct
import subprocess
import sys
import time

from asm_native_test_support import PrivateX11
from test_asm_gui import Event
from test_asm_frontend_gui import CHILD
from test_asm_wayland_native import PhysicalKeys


def packet(op,body=b''):
    body+=bytes((-len(body))%4)
    return struct.pack('<BBH',op,0,len(body)//4)+body

def attr(id_,name):
    raw=struct.pack('<HHH',id_,3,len(name))+name
    return raw+bytes((-len(raw))%4)

class InputMethod:
    def __init__(self,driver,version=(0,0),encoding=0,dynamic=False):
        self.d=driver;self.x=driver.x;self.version=version;self.encoding=encoding
        self.atoms={s:driver.atom(s) for s in ('XIM_SERVERS','@server=ztty-test','_XIM_XCONNECT','_XIM_PROTOCOL','_XIM_MOREDATA')}
        self.owner=self.x.XCreateSimpleWindow(driver.d,driver.root,0,0,1,1,0,0,0)
        self.x.XSelectInput(driver.d,self.owner,1<<22)
        self.dynamic=dynamic;self.client=0;self.im=19;self.ic=0;self.focused=False
        self.received=[];self.pending=bytearray();self.sent=0;self.hang=False;self.commit='你好🙂'.encode();self.syncs=0
        self.x.XSetSelectionOwner(driver.d,self.atoms['@server=ztty-test'],self.owner,0)
        driver.change(driver.root,self.atoms['XIM_SERVERS'],4,[self.atoms['@server=ztty-test']],32)
        driver.flush();driver.pump=self.pump
    def cm(self,atom,fmt,data):
        e=Event();e.client.type=33;e.client.display=self.d.d;e.client.window=self.client
        e.client.message_type=atom;e.client.format=fmt
        if fmt==32:
            for i,n in enumerate(data):e.client.data.l[i]=n
        else:C.memmove(C.addressof(e.client.data),data,len(data))
        assert self.x.XSendEvent(self.d.d,self.client,0,0,C.byref(e));self.d.flush()
    def send(self,data,force=None):
        major,minor=self.version
        if force=='cm' or (force!='property' and major!=1 and (len(data)<=20 or (major==0 and minor==1) or (minor and len(data)<=64))):
            for i in range(0,len(data),20):self.cm(self.atoms['_XIM_MOREDATA' if i+20<len(data) else '_XIM_PROTOCOL'],8,data[i:i+20])
        else:
            self.sent+=1;prop=self.d.atom(f'_server_ztty_{self.sent}')
            self.d.change(self.client,prop,31,data)
            if major==0:self.cm(self.atoms['_XIM_PROTOCOL'],32,[len(data),prop])
            self.d.flush()
    def process(self,data):
        assert len(data)>=4
        op,minor,n=struct.unpack_from('<BBH',data);assert minor==0 and len(data)==4+n*4
        self.received.append(op)
        if op==1:
            assert data[4]==108
            self.send(packet(2,struct.pack('<HH',1,0)))
        elif op==30:
            self.locale=data[5:5+data[4]]
            attributes=b''.join(attr(i,n) for i,n in [(1,b'inputStyle'),(2,b'clientWindow'),(3,b'focusWindow')])
            if self.dynamic:
                trigger=struct.pack('<III',32,4,4)
                self.send(packet(34,struct.pack('<HHI',self.im,0,len(trigger))+trigger+struct.pack('<I',len(trigger))+trigger))
            self.send(packet(31,struct.pack('<HHHH',self.im,0,len(attributes),0)+attributes))
        elif op==38:
            assert b'UTF8_STRING' in data and b'COMPOUND_TEXT' in data
            self.send(packet(39,struct.pack('<HHhH',self.im,0,self.encoding,0)))
        elif op==50:
            assert struct.unpack_from('<I',data,12)[0]==0x408
            self.ic+=1;self.focused=False
            self.send(packet(51,struct.pack('<HH',self.im,self.ic)))
            self.send(packet(37,struct.pack('<HHII',self.im,self.ic,0 if self.dynamic else 3,3)))
        elif op==35:
            enabled=struct.unpack_from('<I',data,8)[0]==0
            self.send(packet(36,struct.pack('<HH',self.im,self.ic)))
            self.send(packet(37,struct.pack('<HHII',self.im,self.ic,3 if enabled else 0,3)))
        elif op==52:
            self.send(packet(53,data[4:8]))
        elif op in (58,59):self.focused=op==58
        elif op==60:
            assert len(data)==44
            if self.hang:return
            key=data[13]
            if key==self.x.XKeysymToKeycode(self.d.d,ord('a')):
                self.send(packet(63,struct.pack('<HHHH',self.im,self.ic,2,len(self.commit))+self.commit))
            else:self.send(packet(60,struct.pack('<HHHH',self.im,self.ic,0,0)+data[12:]))
            self.send(packet(62,struct.pack('<HH',self.im,self.ic)))
        elif op==62:self.syncs+=1
        else:raise AssertionError(('unexpected client XIM opcode',op,data[:100]))
    def stream(self,data):
        self.pending+=data
        while len(self.pending)>=4:
            n=4+struct.unpack_from('<H',self.pending,2)[0]*4
            if len(self.pending)<n:break
            message=bytes(self.pending[:n]);del self.pending[:n];self.process(message)
        # Each short final ClientMessage has zero transport padding.
        if self.pending and not any(self.pending):self.pending.clear()
    def pump(self):
        while self.x.XPending(self.d.d):
            event=Event();self.x.XNextEvent(self.d.d,C.byref(event))
            if event.type==33:
                c=event.client
                if c.message_type==self.atoms['_XIM_XCONNECT']:
                    self.client=c.data.l[0]
                    self.cm(self.atoms['_XIM_XCONNECT'],32,[self.owner,*self.version,64])
                elif c.message_type in (self.atoms['_XIM_PROTOCOL'],self.atoms['_XIM_MOREDATA']):
                    if c.format==8:
                        raw=C.string_at(C.addressof(c.data),20)
                        if c.message_type==self.atoms['_XIM_PROTOCOL']:
                            n=4+struct.unpack_from('<H',self.pending+raw,2)[0]*4-len(self.pending)
                            raw=raw[:n]
                        self.stream(raw)
                    else:
                        typ,fmt,raw=self.d.get_property(self.owner,c.data.l[1]);assert (typ,fmt)==(31,8)
                        self.stream(raw[:c.data.l[0]])
            elif event.type==28 and event.property.window==self.owner and event.property.state==0 and self.version[0]:
                typ,fmt,raw=self.d.get_property(self.owner,event.property.atom)
                if raw:self.stream(raw)

def actual_fcitx(args):
    """A private bus, profile, X server and installed pinyin engine."""
    assert shutil.which('dbus-daemon') and shutil.which('fcitx5-remote')
    log_path=args.output/'fcitx.log'
    with PrivateX11(args.binary,args.xvfb,args.font_path,args.require_unix) as fx:
        config=Path(fx.env['XDG_CONFIG_HOME'])/'fcitx5';config.mkdir(parents=True)
        (config/'profile').write_text('[Groups/0]\nName=Default\nDefault Layout=us\nDefaultIM=pinyin\n\n[Groups/0/Items/0]\nName=keyboard-us\nLayout=\n\n[Groups/0/Items/1]\nName=pinyin\nLayout=\n\n[GroupOrder]\n0=Default\n')
        runtime=fx.root/'runtime';runtime.mkdir(mode=0o700)
        bus=subprocess.Popen(['dbus-daemon','--session','--nofork','--print-address=1',
                              '--address=unix:path='+str(fx.root/'private-bus')],
                             stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        server=None
        try:
            assert select.select([bus.stdout],[],[],5)[0],'private session bus startup timed out'
            address=bus.stdout.readline().decode().strip();assert address.startswith('unix:'),address
            env=dict(fx.env,DBUS_SESSION_BUS_ADDRESS=address,XMODIFIERS='@im=fcitx',
                     XDG_RUNTIME_DIR=str(runtime),XDG_DATA_HOME=str(fx.root/'data'),
                     XDG_CACHE_HOME=str(fx.root/'cache'))
            with log_path.open('wb') as log:
                server=subprocess.Popen([args.fcitx,'-D','--disable','all','--enable',
                                         'xcb,xim,keyboard,pinyin,punctuation,dbus,classicui,unicode',
                                         '--ui','classicui','--verbose','key_trace=5,xim=5'],
                                        env=env,stdout=log,stderr=subprocess.STDOUT)
                d=fx.driver
                def available():
                    assert server.poll() is None,log_path.read_text(errors='replace')
                    return d.x.XGetSelectionOwner(d.d,d.atom('@server=fcitx'))
                d.wait(available)
                root=fx.root/'child';root.mkdir();child=fx.root/'child.py';child.write_text(CHILD)
                app=fx.launch('--backend','x11','--name','fcitx-test','--title','Private Fcitx acceptance',
                              '-e',sys.executable,child,root,env=env)
                d.wait(lambda:(root/'ready').exists());window=fx.window('Private Fcitx acceptance')
                keys=PhysicalKeys(d,window)
                def remote(*values):
                    result=subprocess.run(['fcitx5-remote',*values],env=env,capture_output=True,timeout=5)
                    assert result.returncode==0,(values,result.stdout,result.stderr)
                    return result.stdout.strip()
                # Selection ownership proves a real server exists; switching
                # its focused context and committing proves the client IC works.
                time.sleep(.2);remote('-s','pinyin');remote('-o')
                d.wait(lambda:remote()==b'2')
                assert remote('-n')==b'pinyin'
                before=(root/'input').read_bytes()
                for key in 'nihao ':keys.key(ord(key))
                d.wait(lambda:(root/'input').read_bytes()==before+'你好'.encode(),timeout=8)
                remote('-c');keys.key(ord('z'))
                d.wait(lambda:(root/'input').read_bytes()==before+'你好z'.encode())
                pid=int((root/'pid').read_text())
                d.close_window(window);d.wait(lambda:app.poll() is not None)
                out,err=app.communicate();assert app.returncode==0 and not out and not err,(app.returncode,out,err)
                assert not Path(f'/proc/{pid}').exists()
            return {'engine':'fcitx5/pinyin','version':subprocess.check_output([args.fcitx,'--version'],text=True,timeout=5).strip(),
                    'commit':'你好','private_bus':True,'native_keys':True}
        finally:
            for process in (server,bus):
                if process is not None and process.poll() is None:
                    process.terminate()
                    try:process.wait(timeout=4)
                    except subprocess.TimeoutExpired:process.kill();process.wait(timeout=4)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--binary',default='build/ztty');ap.add_argument('--xvfb',default=shutil.which('Xvfb'))
    ap.add_argument('--font-path');ap.add_argument('--require-unix',action='store_true')
    ap.add_argument('--fcitx',help='Also require the installed Fcitx5 pinyin engine in an isolated private session')
    ap.add_argument('--output',type=Path,default=Path('artifacts/asm/xim'))
    args=ap.parse_args();assert args.xvfb,'Xvfb required';args.output.mkdir(parents=True,exist_ok=True)
    report={'ok':False,'binary_sha256':hashlib.sha256(Path(args.binary).read_bytes()).hexdigest(),'checks':[]}
    try:
      cases=[(version,0,False) for version in [(0,0),(0,1),(0,2),(1,0),(2,0),(2,1)]]+[((0,0),1,False),((0,0),0,True)]
      for version,encoding,dynamic in cases:
       with PrivateX11(args.binary,args.xvfb,args.font_path,args.require_unix) as fx:
        d=fx.driver;im=InputMethod(d,version,encoding,dynamic);env=dict(fx.env,XMODIFIERS='@im=ztty-test')
        root=fx.root/'child';root.mkdir();child=fx.root/'child.py';child.write_text(CHILD)
        app=fx.launch('--backend','x11','--name','xim-test','--title','XIM acceptance','-e',sys.executable,child,root,env=env)
        d.wait(lambda:(root/'ready').exists());w=fx.window('XIM acceptance')
        d.wait(lambda:im.focused)
        read=lambda:(root/'input').read_bytes();before=read()
        if dynamic:
            d.key(w,32,4);d.wait(lambda:35 in im.received)
        expected=im.commit
        if encoding:
            im.commit=b'\x1b$)A'+'你好'.encode('gb2312')+b' | '+b'\x1b$)B'+'日本語'.encode('euc_jp')+b'\x1b%G'+'🙂'.encode()+b'\x1b%@'
            expected='你好 | 日本語🙂'.encode()
        d.key(w,ord('a'));d.wait(lambda:read()==before+expected)
        d.key(w,ord('b'));d.wait(lambda:read()==before+expected+b'b')
        assert im.locale==b'C.UTF-8'
        if version==(0,0) and not encoding and not dynamic:
            # A returned XIM key must retain its original physical action.
            # Re-entering key translation must not turn the first held press
            # into a repeat before the actual release arrives.
            (root/'command-1').write_bytes(b'\x1b[>10u')
            d.wait(lambda:(root/'done-1').exists());time.sleep(.05)
            physical=PhysicalKeys(d,w);before=read()
            code=d.x.XKeysymToKeycode(d.d,ord('b'))
            physical.xt.XTestFakeKeyEvent(d.d,code,1,0);d.flush()
            try:
                d.wait(lambda:read()==before+b'\x1b[98;1u')
            except AssertionError as error:
                raise AssertionError(('returned XIM first press',
                                      'expected', (before+b'\x1b[98;1u').hex(),
                                      'actual', read().hex(),
                                      'opcodes', im.received[-30:])) from error
            physical.xt.XTestFakeKeyEvent(d.d,code,0,0);d.flush()
            d.wait(lambda:read()==before+b'\x1b[98;1u\x1b[98;1:3u')
            (root/'command-2').write_bytes(b'\x1b[<u')
            d.wait(lambda:(root/'done-2').exists());time.sleep(.05)
            im.commit=('界'*20000).encode();before=read();d.key(w,ord('a'))
            d.wait(lambda:read()==before+im.commit,timeout=8)
            before=read();old=im.ic;d.key(w,ord('f'),5);d.wait(lambda:im.ic>old and im.focused)
            im.commit='日本語'.encode();d.key(w,ord('a'));time.sleep(.03);d.pump();time.sleep(.05)
            assert read()==before,'IME search query leaked into PTY'
            old=im.ic;d.key(w,0xff1b);d.wait(lambda:im.ic>old and im.focused)
            before=read();d.key(w,ord('b'));d.wait(lambda:read()==before+b'b')
            # A dead server cancels only its IC; a new selection owner is
            # discovered through the root property without restarting ztty.
            self_owner=im.owner;d.x.XDestroyWindow(d.d,self_owner);d.flush()
            for _ in range(5):d.pump();time.sleep(.02)
            im=InputMethod(d,version);d.wait(lambda:im.focused)
            before=read();d.key(w,ord('a'));d.wait(lambda:read()==before+im.commit)
            # An unresponsive synchronous IM cannot monopolize keys forever.
            im.hang=True;before=read();seen=im.received.count(60);d.key(w,ord('a'))
            d.wait(lambda:im.received.count(60)>seen)
            deadline=time.monotonic()+5.25
            while time.monotonic()<deadline:d.pump();time.sleep(.02)
            d.key(w,ord('b'));d.wait(lambda:read()==before+b'b')
        if encoding:
            # Malformed encoding is rejected atomically and restores normal
            # keyboard handling without emitting the partial committed text.
            before=read();im.commit=b'valid prefix\x1b$)B\xa1';d.key(w,ord('a'))
            for _ in range(10):d.pump();time.sleep(.02)
            d.key(w,ord('b'));d.wait(lambda:read()==before+b'b')
        d.close_window(w);d.wait(lambda:app.poll() is not None);out,err=app.communicate();assert app.returncode==0 and not out and not err,(app.returncode,out,err)
        report['checks'].append({'transport':list(version),'encoding':'COMPOUND_TEXT' if encoding else 'UTF8_STRING','dynamic':dynamic,'opcodes':im.received,'input_contexts':im.ic})
        print('PASS: native XIM transport',version,'encoding',encoding,'dynamic',dynamic,'locale/IC/focus/commit/unhandled keys',flush=True)
      if args.fcitx:
          report['checks'].append(actual_fcitx(args));print('PASS: actual private Fcitx5 pinyin native XIM commit and keyboard fallback',flush=True)
      report['ok']=True
    except BaseException as exc:
      report['error']=repr(exc);raise
    finally:(args.output/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')

if __name__=='__main__':main()
