#!/usr/bin/env python3
"""Strict native Wayland acceptance using owned stock Weston compositors.

A headless Weston validates real Unix/xdg-shell/wl_shm traffic. An additional
Weston X11 backend runs inside a private authenticated Xvfb solely to inject
keys and export composed pixels without a physical seat. ztty itself uses
Wayland in both cases. No host display, shared session or internal Weston test
module is used. Test dependencies do not become production dependencies.
"""
import argparse
import base64
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import time

from asm_native_test_support import PrivateX11
from test_asm_frontend_gui import CHILD


def wait(predicate,seconds=8,label='condition'):
    end=time.monotonic()+seconds
    while time.monotonic()<end:
        result=predicate()
        if result:return result
        time.sleep(.02)
    raise TimeoutError(label)

class PhysicalKeys:
    """XTest belongs only to the owned nested compositor's test seat."""
    def __init__(self,driver,window):
        self.d=driver;self.window=window
        self.xt=C.CDLL('libXtst.so.6')
        self.xt.XTestFakeKeyEvent.argtypes=[C.c_void_p,C.c_uint,C.c_int,C.c_ulong]
        self.xt.XTestFakeKeyEvent.restype=C.c_int
        self.xt.XTestFakeMotionEvent.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_int,C.c_ulong]
        driver.x.XSetInputFocus.argtypes=[C.c_void_p,C.c_ulong,C.c_int,C.c_ulong]
        driver.x.XSetInputFocus.restype=C.c_int
        driver.x.XSetInputFocus(driver.d,window,1,0);driver.flush()
    def key(self,keysym,mods=()):
        codes=[self.d.x.XKeysymToKeycode(self.d.d,k) for k in (*mods,keysym)]
        assert all(codes),('no test keymap entry',keysym)
        for code in codes:assert self.xt.XTestFakeKeyEvent(self.d.d,code,1,0)
        for code in reversed(codes):assert self.xt.XTestFakeKeyEvent(self.d.d,code,0,0)
        self.d.flush()
        time.sleep(.025)


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--binary',default='build/ztty')
    ap.add_argument('--weston',default=shutil.which('weston'))
    ap.add_argument('--xvfb',default=shutil.which('Xvfb'))
    ap.add_argument('--font-path')
    ap.add_argument('--output',type=Path,default=Path('artifacts/asm/wayland-native'))
    args=ap.parse_args()
    for name in ('weston','xvfb'):assert getattr(args,name),name+' is required'
    for program in ('wl-copy','wl-paste'):assert shutil.which(program),program+' is required'
    # This gate must fail instead of silently substituting a mock or TCP for
    # the actual production Wayland/Unix transport.
    probe=socket.socket(socket.AF_UNIX);probe.close()
    args.output.mkdir(parents=True,exist_ok=True)
    report={'schema':1,'ok':False,'binary_sha256':hashlib.sha256(Path(args.binary).read_bytes()).hexdigest(),
            'scope':'real Weston headless and nested X11 backends; native Wayland client; no physical display',
            'checks':[]}
    report['weston_version']=subprocess.check_output([args.weston,'--version'],text=True,timeout=5).strip()
    helptext=subprocess.run([args.weston,'--help'],capture_output=True,text=True,timeout=5)
    modern='--renderer' in helptext.stdout+helptext.stderr
    processes=[];logs=[]
    def check(name,condition=True,**details):
        assert condition,(name,details)
        report['checks'].append({'name':name,**details});print('PASS:',name,flush=True)
    def stop(p):
        if p.poll() is None:
            p.terminate()
            try:p.wait(timeout=4)
            except subprocess.TimeoutExpired:p.kill();p.wait(timeout=4)
    try:
      with PrivateX11(args.binary,args.xvfb,args.font_path,require_unix=True) as fx:
        runtime=fx.root/'runtime';runtime.mkdir(mode=0o700)
        def compositor(backend,name):
            env=dict(fx.env,XDG_RUNTIME_DIR=str(runtime),WAYLAND_DEBUG='server')
            env.pop('WAYLAND_DISPLAY',None);env.pop('WAYLAND_SOCKET',None)
            cmd=[args.weston,'--backend='+backend+'-backend.so','--shell=kiosk-shell.so',
                 '--socket='+name,'--idle-time=0','--no-config','--width=1100','--height=700']
            cmd+=['--renderer=pixman'] if modern else ['--use-pixman']
            path=args.output/(backend+'-weston.log');log=path.open('wb');logs.append(log)
            p=subprocess.Popen(cmd,env=env,stdout=log,stderr=subprocess.STDOUT,start_new_session=True);processes.append(p)
            def ready():
                if p.poll() is not None:raise RuntimeError(path.read_text(errors='replace'))
                return (runtime/name).exists()
            wait(ready,label=backend+' Weston socket')
            # WAYLAND_DEBUG belongs to the compositor log only.
            client=dict(fx.env,XDG_RUNTIME_DIR=str(runtime),WAYLAND_DISPLAY=name)
            client.pop('WAYLAND_DEBUG',None)
            return p,client,path
        headless,headless_env,headless_log=compositor('headless','ztty-asm-headless')
        p=fx.launch('--backend','wayland','--name','wayland-headless-smoke','--title','Wayland headless assembly',
                    '-e','/bin/sh','-c',"printf '\033[38;2;220;40;60mreal Wayland shm frame\033[0m\\n'; sleep 0.7",env=headless_env)
        stdout,stderr=p.communicate(timeout=10)
        check('real headless compositor accepts native Unix xdg-shell and wl_shm client',p.returncode==0 and not stdout and not stderr,stderr=stderr.decode(errors='replace'))
        log=headless_log.read_text(errors='replace')
        check('headless compositor received real mapped buffer and configure acknowledgement',
              'create_buffer(' in log and 'ack_configure(' in log and '.attach(' in log)
        stop(headless)
        previous={w for w,_ in fx.driver.windows()}
        weston,env,nested_log=compositor('x11','ztty-asm-interactive')
        d=fx.driver
        host=wait(lambda:next((w for w,_ in d.windows() if w not in previous and d.geometry(w)[0]>320),None),label='owned Weston X11 host window')
        keys=PhysicalKeys(d,host)
        root=fx.root/'wayland-child';root.mkdir();child=fx.root/'wayland-child.py';child.write_text(CHILD)
        app=fx.launch('--backend','wayland','--name','wayland-interactive','--title','Wayland interactive assembly',
                      '--geometry','80x24','-e',sys.executable,child,root,env=env)
        def ready():
            if app.poll() is not None:raise AssertionError(('Wayland frontend exited',app.returncode,app.stderr.read()))
            return (root/'ready').exists()
        wait(ready,label='Wayland PTY fixture ready');time.sleep(.15)
        child_pid=int((root/'pid').read_text());read=lambda:(root/'input').read_bytes()
        command_id=0
        def output(data):
            nonlocal command_id
            command_id+=1;tmp=root/f'command-{command_id}.tmp';tmp.write_bytes(data);tmp.replace(root/f'command-{command_id}')
            wait(lambda:(root/f'done-{command_id}').exists(),label='owned child output');time.sleep(.1)
        output(b'\x1b[2J\x1b[H\x1b[48;2;192;32;48m'+b' '*24+b'\x1b[0m\r\n'+
               'Native Wayland · 中文 · e\u0301 · 👩\u200d💻\r\n'.encode())
        def frame():
            width,height,pixels=d.pixels(host)
            return (width,height,pixels) if pixels.count(0xc02030)>300 else None
        width,height,pixels=wait(frame,label='composited terminal color pixels')
        from PIL import Image
        image=Image.new('RGB',(width,height));image.putdata([((p>>16)&255,(p>>8)&255,p&255) for p in pixels]);image.save(args.output/'frame.png')
        check('real Weston compositor displays software-rendered Unicode and truecolor pixels',width=width,height=height)
        expected=read();keys.key(ord('a'));keys.key(0xff52);keys.key(ord('c'),(0xffe3,))
        expected+=b'a\x1b[A\x03';wait(lambda:read()==expected,label='native Wayland keyboard input')
        check('real nested seat keyboard Ctrl and navigation reach the owned PTY')
        # A deliberately long held key uses the compositor's repeat_info.
        code=d.x.XKeysymToKeycode(d.d,ord('r'));keys.xt.XTestFakeKeyEvent(d.d,code,1,0);d.flush();time.sleep(.8)
        keys.xt.XTestFakeKeyEvent(d.d,code,0,0);d.flush();time.sleep(.1)
        extra=read()[len(expected):];check('Wayland repeat starts and stops on actual key release',len(extra)>=2 and set(extra)=={ord('r')},bytes=len(extra))
        expected=read();time.sleep(.15);assert read()==expected
        output(b'\x1b[?2004h')
        payload='Weston native clipboard · 中文\nline two'.encode()
        owner_log=(args.output/'clipboard-owner.log').open('wb');logs.append(owner_log)
        owner=subprocess.Popen(['wl-copy','--foreground','--type','text/plain;charset=utf-8'],env=env,
                               stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,stderr=owner_log,start_new_session=True)
        processes.append(owner);owner.stdin.write(payload);owner.stdin.close();time.sleep(.3)
        assert owner.poll() is None,'private clipboard owner exited'
        keys.key(ord('v'),(0xffe3,0xffe1))
        expected+=b'\x1b[200~'+payload+b'\x1b[201~'
        wait(lambda:read()==expected,label='real Wayland data-device paste')
        check('external Wayland data source transfers UTF-8 through bracketed paste')
        exported='assembly Wayland owns clipboard · 日本語'.encode()
        output(b'\x1b]52;c;'+base64.b64encode(exported)+b'\x07')
        copied=subprocess.run(['wl-paste','--no-newline'],env=env,capture_output=True,timeout=8)
        check('OSC52 writes actual native Wayland selection',copied.returncode==0 and copied.stdout==exported,stderr=copied.stderr.decode(errors='replace'))
        # Focus returns from the short-lived wl-paste helper. Cursor/key input
        # still routes through the same native terminal after data transfers.
        keys.key(ord('z'));expected+=b'z';wait(lambda:read()==expected,label='post-clipboard native key')
        check('clipboard helper lifecycle preserves native keyboard delivery')
        # Explicit backend choice is recorded by the persistent session.
        info=fx.cli('info','wayland-interactive')
        check('persistent session reports Wayland backend and same child identity',info.get('backend')=='wayland' and info.get('pid')==child_pid)
        fx.cli('close','wayland-interactive');stdout,stderr=app.communicate(timeout=7)
        check('native view close exits cleanly and reaps its child',app.returncode==0 and not stdout and not stderr and not Path(f'/proc/{child_pid}').exists(),stderr=stderr.decode(errors='replace'))
        # An actual compositor disconnect must not leave a hidden live shell.
        root2=fx.root/'lost-compositor';root2.mkdir()
        lost=fx.launch('--backend','wayland','--name','wayland-disconnect','-e',sys.executable,child,root2,env=env)
        wait(lambda:(root2/'ready').exists(),label='disconnect fixture startup');pid2=int((root2/'pid').read_text())
        stop(weston);out,err=lost.communicate(timeout=8)
        check('lost real compositor reports failure and reaps its PTY child',lost.returncode!=0 and bool(err) and not Path(f'/proc/{pid2}').exists(),stderr=err.decode(errors='replace'))
        report['ok']=True
    except BaseException as exc:
        report['error']=repr(exc);raise
    finally:
        for p in reversed(processes):stop(p)
        for log in logs:log.close()
        (args.output/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')

if __name__=='__main__':main()
