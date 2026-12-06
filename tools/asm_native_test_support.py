"""Owned native-window fixtures. Xlib/Pillow here are test tools, never app links."""
import ctypes as C
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import struct
import subprocess
import tempfile
import time

from test_asm_gui import Driver

class PrivateX11:
    def __init__(self,binary,xvfb,font_path=None,require_unix=False,config_extra=''):
        self.binary=str(Path(binary).resolve());self.xvfb=xvfb;self.font_path=font_path
        self.require_unix=require_unix;self.config_extra=config_extra
        self.server=self.driver=self.broker=None;self.processes=[];self.saved_auth=os.environ.get('XAUTHORITY')
    def __enter__(self):
        self.temp=tempfile.TemporaryDirectory(prefix='ztty-native-fixture-');self.root=Path(self.temp.name)
        C.CDLL(None).prctl(36,1,0,0,0)
        try:
            probe=socket.socket(socket.AF_UNIX);probe.close();self.unix=True
        except PermissionError as exc:
            self.unix=False
            if self.require_unix:raise RuntimeError(f'Unix socket acceptance required: {exc}')
        while True:
            reserve=socket.socket();reserve.bind(('127.0.0.1',0));port=reserve.getsockname()[1]
            number=port-6000
            if 0<number<59536 and not Path(f'/tmp/.X{number}-lock').exists():break
            reserve.close()
        self.display=f'127.0.0.1:{number}'
        auth=self.root/'authority';field=lambda x:struct.pack('>H',len(x))+x
        auth.write_bytes(struct.pack('>H',65535)+field(b'')+field(str(number).encode())+field(b'MIT-MAGIC-COOKIE-1')+field(os.urandom(16)))
        auth.chmod(0o600)
        self.env=dict(os.environ,DISPLAY=self.display,XAUTHORITY=str(auth),LC_ALL='C.UTF-8',XDG_CONFIG_HOME=str(self.root/'config-home'))
        for key in ('WAYLAND_DISPLAY','WAYLAND_SOCKET','ZTTY_SESSION_TCP','ZTTY_SESSION_TOKEN','ZTTY_SOCKET'):
            self.env.pop(key,None)
        if self.unix:self.env['ZTTY_SOCKET']='@ztty-native-fixture-'+secrets.token_hex(16)
        else:
            with socket.socket() as s:s.bind(('127.0.0.1',0));bp=s.getsockname()[1]
            self.env.update(ZTTY_SESSION_TCP=str(bp),ZTTY_SESSION_TOKEN=secrets.token_hex(32))
        self.config=self.root/'config'
        self.config.write_text('font=monospace:pixelsize=15\nforeground=#e1e7f0\nbackground=#161a23\nwindow-padding=12\nbackground-opacity=100\nbackground-blur=false\ncursor-blink=false\n'+self.config_extra)
        self.command=[self.binary,'--config',str(self.config)]
        command=[self.xvfb,f':{number}','-screen','0','1920x1600x24','-listen','tcp','-auth',str(auth)]
        if not self.unix:command+=['-nolisten','unix','-nolisten','local']
        if self.font_path:command+=['-fp',self.font_path]
        reserve.close();os.environ['XAUTHORITY']=str(auth)
        self.server=subprocess.Popen(command,env=self.env,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
        try:
            deadline=time.monotonic()+5
            while time.monotonic()<deadline:
                if self.server.poll() is not None:raise RuntimeError(self.server.stderr.read().decode())
                try:
                    s=socket.create_connection(('127.0.0.1',port),.05);s.close();break
                except OSError:time.sleep(.02)
            else:raise TimeoutError('owned Xvfb startup')
            self.driver=Driver(self.display)
            self.broker=self.cli('list')['broker_pid']
            return self
        except BaseException:
            self.__exit__(None,None,None);raise
    def cli(self,*args,timeout=10):
        p=subprocess.run([self.binary,*map(str,args)],env=self.env,capture_output=True,timeout=timeout)
        if p.returncode:raise AssertionError((args,p.returncode,p.stdout,p.stderr))
        return json.loads(p.stdout)
    def launch(self,*args,env=None):
        p=subprocess.Popen(self.command+list(map(str,args)),env=env or self.env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        self.processes.append(p);return p
    def window(self,title):
        return self.driver.wait(lambda:next((w for w,n in self.driver.windows() if n==title.encode()),None))
    def __exit__(self,*unused):
        for p in reversed(self.processes):
            if p.poll() is None:
                p.terminate()
                try:p.wait(timeout=3)
                except subprocess.TimeoutExpired:p.kill();p.wait(timeout=3)
        if self.broker:
            try:
                for s in self.cli('list').get('sessions',[]):
                    selector=s.get('session_uri') or s.get('uri') or s.get('id')
                    if selector:
                        try:self.cli('close',selector,timeout=3)
                        except Exception:pass
            except Exception:pass
            try:os.kill(self.broker,signal.SIGTERM)
            except ProcessLookupError:pass
        if self.driver:self.driver.close()
        if self.server:
            self.server.terminate()
            try:self.server.communicate(timeout=5)
            except subprocess.TimeoutExpired:self.server.kill();self.server.communicate()
        if self.saved_auth is None:os.environ.pop('XAUTHORITY',None)
        else:os.environ['XAUTHORITY']=self.saved_auth
        deadline=time.monotonic()+.3
        while time.monotonic()<deadline:
            try:
                pid,_=os.waitpid(-1,os.WNOHANG)
                if not pid:time.sleep(.01)
            except ChildProcessError:break
        self.temp.cleanup()
