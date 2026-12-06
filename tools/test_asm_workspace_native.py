#!/usr/bin/env python3
"""Owned Xvfb, real assembly broker, independent PTYs and native pane pixels."""
from __future__ import annotations
import argparse
import base64
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest

from test_asm_gui import Driver

CHILD = r"""
import os,sys,tty
from pathlib import Path
tty.setraw(0)
folder=Path(sys.argv[1]); name=sys.argv[2]; color=sys.argv[3]
(folder/(name+'.pid')).write_text(str(os.getpid()))
log=open(folder/(name+'.input'),'wb',buffering=0)
os.write(1, ('\x1b[48;2;'+color+'m\x1b[2J\x1b[H'+name+' 中文 e\u0301').encode())
while True:
 d=os.read(0,65536)
 if not d: break
 log.write(d)
 if b'EXIT' in d: break
 os.write(1,d)
"""

class NativeWorkspaceTests(unittest.TestCase):
    binary: str
    xvfb: str
    require_unix = False

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='ztty-native-workspace-')
        cls.root=Path(cls.temp.name)
        source=Path(cls.binary).read_bytes()
        cls.before=cls.root/'native-before'
        cls.after=cls.root/'native-after'
        cls.before.write_bytes(source+b'\nnative-reload-before\n');cls.before.chmod(0o700)
        cls.after.write_bytes(source+b'\nnative-reload-after\n');cls.after.chmod(0o700)
        cls.binary=str(cls.before)
        cls.owned=[]
        cls.broker_pid=None
        cls.saved_auth=os.environ.get('XAUTHORITY')
        cls.env=os.environ.copy()
        cls.env.pop('WAYLAND_DISPLAY',None)
        cls.env.pop('ZTTY_SESSION_TCP',None)
        cls.env.pop('ZTTY_SESSION_TOKEN',None)
        try:
            probe=socket.socket(socket.AF_UNIX);probe.close();cls.unix=True
        except PermissionError:
            cls.unix=False
        if cls.require_unix and not cls.unix:
            raise AssertionError('Native Unix sockets are required by this run')
        with socket.socket() as reserve:
            reserve.bind(('127.0.0.1',0));port=reserve.getsockname()[1]
        number=port-6000
        auth=cls.root/'authority'
        field=lambda x:struct.pack('>H',len(x))+x
        auth.write_bytes(struct.pack('>H',65535)+field(b'')+field(str(number).encode())+field(b'MIT-MAGIC-COOKIE-1')+field(os.urandom(16)))
        auth.chmod(0o600)
        cls.env.update(DISPLAY=f'127.0.0.1:{number}',XAUTHORITY=str(auth))
        os.environ['XAUTHORITY']=str(auth)
        if cls.unix:
            cls.address='\0ztty-workspace-'+secrets.token_hex(12)
            cls.env['ZTTY_SOCKET']='@'+cls.address[1:]
            cls.token=None
        else:
            with socket.socket() as reserve:
                reserve.bind(('127.0.0.1',0));bp=reserve.getsockname()[1]
            cls.address=('127.0.0.1',bp);cls.token=secrets.token_hex(32)
            cls.env.update(ZTTY_SESSION_TCP=str(bp),ZTTY_SESSION_TOKEN=cls.token)
        cls.config=cls.root/'config'
        cls.config.write_text('font=monospace:pixelsize=15\nforeground=#e1e7f0\nbackground=#161a23\nwindow-padding=12\ncursor-blink=false\n')
        cls.child=cls.root/'child.py';cls.child.write_text(CHILD)
        args=[cls.xvfb,f':{number}','-screen','0','1600x1000x24','-listen','tcp','-auth',str(auth)]
        if not cls.unix:args += ['-nolisten','unix','-nolisten','local']
        cls.server=subprocess.Popen(args,env=cls.env,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
        cls.wait(lambda: cls.port_ready(port))
        cls.driver=Driver(cls.env['DISPLAY'])
        result=subprocess.run([cls.binary,'list'],env=cls.env,capture_output=True,timeout=6,check=True)
        cls.broker_pid=json.loads(result.stdout)['broker_pid']
        cls.serial=0

    @staticmethod
    def port_ready(port):
        try:
            with socket.create_connection(('127.0.0.1',port),.05):return True
        except OSError:return False

    @staticmethod
    def wait(fn,timeout=6):
        end=time.monotonic()+timeout
        while time.monotonic()<end:
            result=fn()
            if result:return result
            time.sleep(.015)
        raise AssertionError('Timed out waiting for native workspace condition')

    @classmethod
    def rpc(cls,request,error=False):
        if cls.token is not None:request=dict(request,_token=cls.token)
        with socket.socket(socket.AF_UNIX if cls.unix else socket.AF_INET,socket.SOCK_STREAM) as s:
            s.settimeout(8);s.connect(cls.address)
            s.sendall(json.dumps(request).encode()+b'\n');data=b''
            while b'\n' not in data:
                part=s.recv(65536)
                if not part:raise AssertionError('Broker disconnected')
                data+=part
                if len(data)>1048576:raise AssertionError('Oversized response')
        value=json.loads(data.split(b'\n',1)[0])
        if value.get('ok') is (not error):return value['error'] if error else value['result']
        raise AssertionError(value)

    @classmethod
    def info(cls,name):return cls.rpc(dict(op='info',session=name))

    def start(self,name,color='120;0;0',extra=()):
        p=subprocess.Popen([self.binary,'--config',str(self.config),'--backend','x11','--name',name,'--title',name,'--geometry','100x30',*extra,'-e',sys.executable,str(self.child),str(self.root),name,color],env=self.env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        self.owned.append(p)
        def ready():
            if p.poll() is not None:raise AssertionError((p.returncode,p.stderr.read()))
            if not (self.root/(name+'.pid')).exists():return False
            info=self.info(name)
            return info if info['attached'] and info['window_id'] else False
        return p,self.wait(ready)

    def detached(self,name,color='0;100;0'):
        return self.rpc(dict(op='create',name=name,cols=100,rows=30,_ui_host=True,cwd=str(self.root),command=[sys.executable,str(self.child),str(self.root),name,color]))

    def add(self,target,pane,layout='right'):
        return self.rpc(dict(op='__workspace-add',session=target,pane=pane['id'],layout=layout,flags=16))

    def action(self,name,action):return self.rpc(dict(op='action',session=name,action=action))

    def input(self,name):
        p=self.root/(name+'.input');return p.read_bytes() if p.exists() else b''

    @staticmethod
    def process(pid):
        fields=Path(f'/proc/{pid}/stat').read_text().rsplit(')',1)[1].split()
        return int(fields[1]),int(fields[19])

    @staticmethod
    def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()

    def identity(self,info):
        parent,start=self.process(info['pid'])
        return (info['id'],info['uri'],info['created_at'],info['pid'],start,
                parent,self.process(parent)[1],os.stat(f"/proc/{info['pid']}/fd/0").st_rdev)

    def test_01_two_real_pty_panes_render_and_route_input(self):
        app,a=self.start('alpha',extra=('--font','monospace:pixelsize=16'))
        b=self.detached('beta')
        old_pid_a,old_pid_b=a['pid'],b['pid']
        self.add('alpha',b)
        self.wait(lambda:self.info('alpha')['cols']<70 and self.info('beta')['cols']<70)
        a,b=self.info('alpha'),self.info('beta')
        self.assertEqual(a['window_id'],b['window_id']);self.assertEqual(a['workspace'],b['workspace'])
        self.assertEqual((a['pid'],b['pid']),(old_pid_a,old_pid_b))
        self.assertTrue(a['visible'] and b['visible'])
        window=a['window_id']
        self.wait(lambda:len(set(self.driver.pixels(window)[2]))>5)
        width,height,pixels=self.driver.pixels(window)
        left=pixels[(height//2)*width+width//4];right=pixels[(height//2)*width+3*width//4]
        self.assertEqual(left,0x780000);self.assertEqual(right,0x006400)
        self.driver.key(window,ord('b'))
        self.wait(lambda:b'b' in self.input('beta'))
        self.assertNotIn(b'b',self.input('alpha'))
        self.driver.mouse(window,4,1,40,80);self.driver.mouse(window,5,1,40,80)
        self.driver.key(window,ord('a'))
        self.wait(lambda:b'a' in self.input('alpha'))
        self.assertNotIn(b'a',self.input('beta'))
        for info in (a,b):
            fd=os.open(f"/proc/{info['pid']}/fd/0",os.O_RDONLY|os.O_NOCTTY)
            try:rows,cols,_,_=struct.unpack('HHHH',fcntl.ioctl(fd,termios.TIOCGWINSZ,b'\0'*8))
            finally:os.close(fd)
            self.assertEqual((cols,rows),(info['cols'],info['rows']))

    def test_02_tabs_keep_hidden_children_and_restore_pixels(self):
        a=self.info('alpha');c=self.detached('gamma','0;0;140')
        self.add('alpha',c,'tab')
        self.wait(lambda:self.info('gamma')['visible'] and not self.info('alpha')['visible'])
        self.rpc(dict(op='write',session='alpha',data='HIDDEN'))
        self.wait(lambda:b'HIDDEN' in self.input('alpha'))
        self.action('gamma','previous-tab')
        self.wait(lambda:self.info('alpha')['visible'] and self.info('beta')['visible'] and not self.info('gamma')['visible'])
        def painted():
            width,height,pixels=self.driver.pixels(a['window_id'])
            if pixels[(height//2)*width+width//4]==0x780000 and pixels[(height//2)*width+3*width//4]==0x006400:
                return width,height,pixels
            return None
        width,height,pixels=self.wait(painted)
        self.assertEqual(pixels[(height//2)*width+width//4],0x780000)
        self.assertEqual(pixels[(height//2)*width+3*width//4],0x006400)
        self.action('beta','maximize')
        self.wait(lambda:self.info('beta')['visible'] and not self.info('alpha')['visible'])
        self.action('beta','maximize')
        self.wait(lambda:self.info('beta')['visible'] and self.info('alpha')['visible'])

    def test_03_popout_and_regroup_preserve_the_real_children(self):
        before=self.info('beta')
        a=self.info('alpha')
        popped=self.action('beta','move-window')
        self.assertEqual(popped['id'],before['id'])
        self.wait(lambda:self.info('beta')['window_id'] != a['window_id'])
        self.assertEqual(self.info('beta')['pid'],before['pid'])
        self.rpc(dict(op='move',session='beta',target='alpha',layout='down'))
        self.wait(lambda:self.info('beta')['window_id'] == self.info('alpha')['window_id'])
        self.assertEqual(self.info('beta')['pid'],before['pid'])
        self.assertTrue(self.info('beta')['rows'] < 25)

    def test_04_native_reload_preserves_pid_forest_zoom_and_input(self):
        view=self.owned[0]
        view_start=self.process(view.pid)[1]
        identities={name:self.identity(self.info(name)) for name in ('alpha','beta','gamma')}
        window=self.info('alpha')['window_id']
        self.driver.x.XResizeWindow(self.driver.d,window,930,610);self.driver.flush()
        self.wait(lambda:self.driver.geometry(window)==(930,610))
        self.wait(lambda:self.rpc(dict(op='save-layout',session='alpha'))['width']==930)
        stable=[None,0.0]
        def settled():
            value=tuple((self.info(name)['cols'],self.info(name)['rows']) for name in ('alpha','beta'))
            if value!=stable[0]:stable[:]=[value,time.monotonic()]
            return time.monotonic()-stable[1]>.12
        self.wait(settled)
        old_cols=self.info('alpha')['cols']
        self.action('alpha','font-increase')
        self.wait(lambda:self.info('alpha')['cols']<old_cols)
        snapshot=self.rpc(dict(op='save-layout',session='alpha'))
        dimensions={name:(self.info(name)['cols'],self.info(name)['rows']) for name in identities}
        width,height,baseline=self.driver.pixels(window)
        color_positions={color:[i for i,value in enumerate(baseline) if value==color] for color in (0x780000,0x006400)}
        for color,positions in color_positions.items():
            self.assertGreater(len(positions),1000,(hex(color),len(positions)))
        samples={color:positions[len(positions)//2] for color,positions in color_positions.items()}
        before=self.sha(f'/proc/{view.pid}/exe')
        self.assertEqual(before,self.sha(self.before))
        for image,character in ((self.after,'r'),(self.before,'s')):
            result=subprocess.run([self.binary,'reload','--binary',str(image)],env=self.env,
                                  capture_output=True,text=True,timeout=40)
            self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
            reply=json.loads(result.stdout)
            self.assertTrue(reply['reloaded']);self.assertGreaterEqual(reply['views_reloaded'],1)
            self.assertIsNone(view.poll())
            self.assertEqual(self.process(view.pid)[1],view_start)
            self.assertEqual(self.sha(f'/proc/{view.pid}/exe'),self.sha(image))
            self.assertEqual(self.sha(f'/proc/{self.broker_pid}/exe'),self.sha(image))
            self.assertEqual(self.rpc(dict(op='save-layout',session='alpha')),snapshot)
            for name,expected in identities.items():
                info=self.info(name)
                self.assertEqual(self.identity(info),expected)
                self.assertEqual((info['cols'],info['rows']),dimensions[name])
                self.assertEqual(self.sha(f'/proc/{expected[5]}/exe'),self.sha(image))
            window=self.info('alpha')['window_id']
            self.assertEqual(self.driver.geometry(window),(930,610))
            def painted():
                width,height,pixels=self.driver.pixels(window)
                if all(pixels[index]==color for color,index in samples.items()):
                    return width,height,pixels
                return None
            width,height,pixels=self.wait(painted)
            for color,index in samples.items():self.assertEqual(pixels[index],color)
            a0,b0=len(self.input('alpha')),len(self.input('beta'))
            self.driver.key(window,ord(character))
            self.wait(lambda:self.input('alpha')[a0:]==character.encode())
            self.assertEqual(len(self.input('beta')),b0)

    @classmethod
    def tearDownClass(cls):
        if cls.broker_pid:
            try:
                for item in cls.rpc({'op':'list'})['sessions']:
                    cls.rpc(dict(op='control',session=item['uri'],action='acquire',takeover=True))
                    cls.rpc(dict(op='close',session=item['uri']))
            except (OSError,AssertionError):pass
            try:os.kill(cls.broker_pid,signal.SIGTERM)
            except ProcessLookupError:pass
        for p in cls.owned:
            try:p.wait(timeout=3)
            except subprocess.TimeoutExpired:p.terminate();p.wait(timeout=3)
            out,err=p.communicate()
            if out or err:print('native launcher output:',out,err,file=sys.stderr)
        if hasattr(cls,'driver'):cls.driver.close()
        cls.server.terminate();cls.server.communicate(timeout=3)
        if cls.saved_auth is None:os.environ.pop('XAUTHORITY',None)
        else:os.environ['XAUTHORITY']=cls.saved_auth
        cls.temp.cleanup()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--binary',default='build/ztty');p.add_argument('--xvfb',required=True);p.add_argument('--require-unix',action='store_true')
    args,remaining=p.parse_known_args()
    NativeWorkspaceTests.binary=str(Path(args.binary).resolve());NativeWorkspaceTests.xvfb=args.xvfb;NativeWorkspaceTests.require_unix=args.require_unix
    unittest.main(argv=[sys.argv[0],*remaining])
