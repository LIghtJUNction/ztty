#!/usr/bin/env python3
"""Owned Xvfb, real assembly broker, independent PTYs and native pane pixels."""
from __future__ import annotations
import argparse
import base64
import ctypes
import fcntl
import hashlib
import json
import mmap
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

# Test-only linker wrapper: pause the real view exactly after its real workspace
# tick, without modifying the production executable or requiring ptrace.
CLOSE_GATE = r"""
.text
.globl __wrap_session_workspace_tick
__wrap_session_workspace_tick:
    push %rbx
    push %r12
    push %r13
    call __real_session_workspace_tick
    mov %eax,%ebx
    mov gate_map(%rip),%r13
    cmp $-1,%r13
    je gate_return
    test %r13,%r13
    jne gate_check
    lea gate_env(%rip),%rdi
    call env_get
    test %rax,%rax
    je gate_disabled
    mov %rax,%rdi
    call parse_uint
    cmp $3,%rax
    jb gate_fail
    mov %eax,%r8d
    mov $9,%eax
    xor %edi,%edi
    mov $4096,%esi
    mov $3,%edx
    mov $1,%r10d
    xor %r9d,%r9d
    syscall
    test %rax,%rax
    js gate_fail
    mov %rax,%r13
    mov %rax,gate_map(%rip)
gate_check:
    mov $1,%eax
    mov $2,%edx
    lock cmpxchgl %edx,(%r13)
    jne gate_return
    call monotonic_ms
    lea 5000(%rax),%r12
gate_wait:
    cmpl $3,(%r13)
    je gate_released
    call monotonic_ms
    cmp %r12,%rax
    jae gate_fail
    mov $202,%eax
    mov %r13,%rdi
    xor %esi,%esi
    mov $2,%edx
    lea gate_timeout(%rip),%r10
    xor %r8d,%r8d
    xor %r9d,%r9d
    syscall
    jmp gate_wait
gate_released:
    movl $4,(%r13)
gate_return:
    mov %ebx,%eax
    pop %r13
    pop %r12
    pop %rbx
    ret
gate_disabled:
    movq $-1,gate_map(%rip)
    jmp gate_return
gate_fail:
    mov $231,%eax
    mov $92,%edi
    syscall
.section .rodata
gate_env: .asciz "ZTTY_TEST_TICK_GATE_FD"
gate_timeout: .quad 0,100000000
.bss
.balign 8
gate_map: .skip 8
.section .note.GNU-stack,"",@progbits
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

    def start(self,name,color='120;0;0',extra=(),binary=None,environment=None,pass_fds=()):
        p=subprocess.Popen([binary or self.binary,'--config',str(self.config),'--backend','x11','--name',name,'--title',name,'--geometry','100x30',*extra,'-e',sys.executable,str(self.child),str(self.root),name,color],env=environment or self.env,pass_fds=pass_fds,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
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

    @classmethod
    def children(cls,pid):
        result=set()
        for entry in Path('/proc').iterdir():
            if not entry.name.isdecimal():continue
            try:
                if cls.process(int(entry.name))[0]==pid:result.add(int(entry.name))
            except (FileNotFoundError,PermissionError):pass
        return result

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
        owner=self.owned[0].pid
        earlier=self.children(owner)
        popped=self.action('beta','move-window')
        self.assertEqual(popped['id'],before['id'])
        self.wait(lambda:self.info('beta')['window_id'] != a['window_id'])
        self.assertEqual(self.info('beta')['pid'],before['pid'])
        windows=self.children(owner)-earlier
        self.assertEqual(len(windows),1)
        self.rpc(dict(op='move',session='beta',target='alpha',layout='down'))
        self.wait(lambda:self.info('beta')['window_id'] == self.info('alpha')['window_id'])
        self.assertEqual(self.info('beta')['pid'],before['pid'])
        self.assertTrue(self.info('beta')['rows'] < 25)
        self.wait(lambda:all(not Path(f'/proc/{pid}').exists() for pid in windows))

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
        previous=[None,None]
        def stable_pixels():
            frame=self.driver.pixels(window)
            if frame==previous[0]:return frame
            previous[0]=frame
            return None
        width,height,baseline=self.wait(stable_pixels)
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

    def test_05_restore_real_forest_after_popouts_without_restarting(self):
        snapshot=self.rpc(dict(op='save-layout',session='alpha'))
        identities={name:self.identity(self.info(name)) for name in ('alpha','beta','gamma')}
        self.action('beta','move-window');self.action('gamma','move-window')
        self.assertNotEqual(self.info('alpha')['window_id'],self.info('beta')['window_id'])
        self.assertNotEqual(self.info('alpha')['window_id'],self.info('gamma')['window_id'])
        path=self.root/'workspace.json';path.write_text(json.dumps(snapshot))
        result=subprocess.run([self.binary,'restore-layout',str(path)],env=self.env,
                              capture_output=True,text=True,timeout=12)
        self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
        self.assertTrue(json.loads(result.stdout)['attached'])
        self.assertEqual(self.rpc(dict(op='save-layout',session='alpha')),snapshot)
        for name,identity in identities.items():self.assertEqual(self.identity(self.info(name)),identity)
        windows={self.info(name)['window_id'] for name in identities}
        self.assertEqual(len(windows),1)
        invalid=json.loads(json.dumps(snapshot))
        next(node for node in invalid['nodes'] if 'pane' in node)['pane']='ztty://local/missing-session'
        self.rpc(dict(op='restore-layout',layout=invalid),error=True)
        self.rpc(dict(op='restore-layout',layout=snapshot,_actor='foreign-observer'),error=True)
        self.assertEqual(self.rpc(dict(op='save-layout',session='alpha')),snapshot)

    def test_06_restore_preserves_unselected_panes_and_residual_split(self):
        snapshot=self.rpc(dict(op='save-layout',session='alpha'))
        delta=self.detached('delta','90;40;0');epsilon=self.detached('epsilon','30;0;90')
        self.add('alpha',delta,'tab');self.add('delta',epsilon,'right')
        identities={name:self.identity(self.info(name)) for name in ('delta','epsilon')}
        self.rpc(dict(op='restore-layout',layout=snapshot))
        self.assertEqual(self.rpc(dict(op='save-layout',session='alpha')),snapshot)
        d,e=self.info('delta'),self.info('epsilon')
        self.assertEqual(d['window_id'],e['window_id'])
        self.assertNotEqual(d['window_id'],self.info('alpha')['window_id'])
        self.assertTrue(d['visible'] and e['visible'])
        residual=self.rpc(dict(op='save-layout',session='delta'))
        self.assertEqual(len(residual['tabs']),1);self.assertEqual(len(residual['nodes']),3)
        split=next(node for node in residual['nodes'] if 'axis' in node)
        self.assertEqual(split['axis'],'vertical')
        for name,identity in identities.items():
            self.assertEqual(self.identity(self.info(name)),identity)
            self.rpc(dict(op='write',session=name,data='PRESERVED'))
            self.wait(lambda name=name:b'PRESERVED' in self.input(name))

    def test_07_directional_focus_and_input_control_use_the_target_pane(self):
        d,e=self.info('delta'),self.info('epsilon');window=d['window_id']
        self.rpc(dict(op='__workspace-focus',session='epsilon'))
        self.driver.key(window,0xff51,state=8)
        self.wait(lambda:self.rpc(dict(op='save-layout',session='delta'))['focused']==d['uri'])
        self.driver.key(window,0xff52,state=8)  # No pane above: remain at delta.
        d0,e0=len(self.input('delta')),len(self.input('epsilon'))
        def wait_control(condition):
            try:
                return self.wait(condition)
            except AssertionError as error:
                frame=self.rpc(dict(op='terminal-frame',session='delta'))
                current=frame['session']
                raise AssertionError(
                    f"{error}; delta_tail={self.input('delta')[d0:]!r}; "
                    f"epsilon_tail={self.input('epsilon')[e0:]!r}; "
                    f"owner={current['input_owner']!r}; read_only={current['read_only']}; "
                    f"control_epoch={frame['control_epoch']}"
                ) from error
        self.driver.key(window,ord('z'))
        wait_control(lambda:self.input('delta')[d0:]==b'z')
        self.assertEqual(len(self.input('epsilon')),e0)
        self.rpc(dict(op='control',session='delta',action='acquire',takeover=True,_actor='owned-test-agent'))
        wait_control(lambda:self.info('delta')['read_only'])
        self.driver.key(window,ord('q'))
        # XFlush only submits q; broker control requests use another connection.
        # Observe later focus events from this same X stream before releasing
        # the foreign owner, so q is consumed while delta is still read-only.
        self.driver.key(window,0xff53,state=8)
        wait_control(lambda:self.rpc(dict(op='save-layout',session='delta'))['focused']==e['uri'])
        self.driver.key(window,0xff51,state=8)
        wait_control(lambda:self.rpc(dict(op='save-layout',session='delta'))['focused']==d['uri'])
        self.assertEqual(self.info('delta')['input_owner'],'owned-test-agent')
        self.assertEqual(self.input('delta')[d0:],b'z')
        self.assertEqual(len(self.input('epsilon')),e0)
        self.rpc(dict(op='control',session='delta',action='release',_actor='owned-test-agent'))
        self.action('delta','take-control')
        wait_control(lambda:not self.info('delta')['read_only'])
        self.driver.key(window,ord('v'))
        wait_control(lambda:self.input('delta')[d0:]==b'zv')
        self.assertEqual(len(self.input('epsilon')),e0)

    def test_08_finished_split_is_removed_without_closing_its_neighbor(self):
        d,e=self.info('delta'),self.info('epsilon')
        before=self.identity(d)
        self.rpc(dict(op='write',session='epsilon',data='EXIT'))
        self.wait(lambda:all(row['id']!=e['id'] for row in self.rpc(dict(op='list'))['sessions']))
        self.assertEqual(self.identity(self.info('delta')),before)
        self.assertEqual(self.info('delta')['window_id'],d['window_id'])
        layout=self.rpc(dict(op='save-layout',session='delta'))
        self.assertEqual(len(layout['nodes']),1)
        self.rpc(dict(op='write',session='delta',data='NEIGHBOR'))
        self.wait(lambda:b'NEIGHBOR' in self.input('delta'))

    def test_09_related_shell_uses_original_environment_and_live_cwd_after_reload(self):
        directory=self.root/'related-cwd';directory.mkdir()
        shell=self.root/'related-shell'
        shell.write_text('#!'+sys.executable+'\n'+r'''
import json,os,sys,tty
from pathlib import Path
tty.setraw(0)
Path(os.environ['ZTTY_OWNED_RECORD']).write_text(json.dumps({'pid':os.getpid(),'cwd':os.getcwd(),'mark':os.environ.get('ZTTY_OWNED_MARK'),'argv':sys.argv}))
while os.read(0,65536):pass
''')
        shell.chmod(0o700)
        record=self.root/'related-environment.json'
        env=dict(self.env,SHELL=str(shell),ZTTY_OWNED_MARK='original-launch-value',ZTTY_OWNED_RECORD=str(record))
        source=self.rpc(dict(op='create',name='environment-source',cols=90,rows=24,_ui_host=True,
                             cwd=str(self.root),_env=[k+'='+v for k,v in env.items()],
                             command=[sys.executable,str(self.child),str(self.root),'environment-source','30;30;30']))
        self.add('alpha',source,'tab')
        identity=self.identity(source)
        result=subprocess.run([self.binary,'reload','--binary',str(self.after)],env=self.env,
                              capture_output=True,text=True,timeout=40)
        self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
        self.assertEqual(self.identity(self.info('environment-source')),identity)
        sequence='\x1b]7;'+directory.as_uri()+'\x07'
        self.rpc(dict(op='write',session='environment-source',data=sequence))
        self.wait(lambda:sequence in self.rpc(dict(op='read',session='environment-source'))['output'])
        related=self.action('environment-source','new-tab')
        self.wait(record.exists)
        value=json.loads(record.read_text())
        self.assertEqual(value['mark'],'original-launch-value')
        self.assertEqual(value['cwd'],str(directory))
        self.assertEqual(value['argv'],[str(shell)])
        self.assertEqual(value['pid'],related['pid'])
        self.assertNotEqual(value['pid'],source['pid'])
        self.assertEqual(self.identity(self.info('environment-source')),identity)

    def test_10_external_close_waits_for_actual_child_reaping(self):
        app,info=self.start('external-close')
        result=subprocess.run([self.binary,'close','external-close'],env=self.env,
                              capture_output=True,text=True,timeout=6)
        self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
        self.assertFalse(Path(f"/proc/{info['pid']}").exists(),'close replied before child waitpid')
        out,err=app.communicate(timeout=4)
        self.assertEqual((app.returncode,out,err),(0,b'',b''))

    def test_11_popout_keeps_history_anchor_and_reaps_window_after_reload(self):
        app,info=self.start('history-source')
        neighbor=self.detached('history-neighbor')
        self.add('history-source',neighbor)
        self.rpc(dict(op='__workspace-focus',session='history-source'))
        self.wait(lambda:self.info('history-source')['cols']<70)
        payload='\x1b[0m\x1b[2J\x1b[H'+''.join(f'row-{n:03d} sample history\r\n' for n in range(100))+'history-end'
        self.rpc(dict(op='write',session='history-source',data=payload))
        self.wait(lambda:'history-end' in self.rpc(dict(op='read',session='history-source'))['output'])
        window=self.info('history-source')['window_id']
        def sample(window):
            width,height,pixels=self.driver.pixels(window)
            self.assertGreater(width,210);self.assertGreater(height,120)
            return tuple(pixels[y*width+x] for y in range(12,110) for x in range(12,210))
        last=[None]
        def settled(window):
            value=sample(window)
            if value==last[0]:return value
            last[0]=value
        live=self.wait(lambda:settled(window))
        self.driver.key(window,0xff55,state=1)
        scrolled=self.wait(lambda:(value if (value:=sample(window))!=live else None))
        last[0]=None
        scrolled=self.wait(lambda:settled(window))
        earlier=self.children(app.pid)
        self.action('history-source','move-window')
        popped=self.wait(lambda:(value if (value:=self.info('history-source'))['window_id']!=window else None))
        windows=self.children(app.pid)-earlier
        self.assertEqual(len(windows),1)
        self.wait(lambda:sample(popped['window_id'])==scrolled)
        result=subprocess.run([self.binary,'reload','--binary',str(self.after)],env=self.env,
                              capture_output=True,text=True,timeout=40)
        self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
        popped=self.info('history-source')
        self.wait(lambda:sample(popped['window_id'])==scrolled)
        self.rpc(dict(op='close',session='history-source'))
        self.assertFalse(Path(f"/proc/{popped['pid']}").exists())
        self.wait(lambda:all(not Path(f'/proc/{pid}').exists() for pid in windows))
        self.rpc(dict(op='close',session='history-neighbor'))
        app.communicate(timeout=4)
        self.assertEqual(app.returncode,0)

    def test_12_close_between_workspace_tick_and_session_check_is_clean(self):
        source_root=Path(__file__).resolve().parents[1]
        build=self.root/'close-gate-build'
        environment=dict(os.environ,ZTTY_BUILD_DIR=str(build))
        deps=source_root/Path(environment.get('ZTTY_DEPS_DIR') or '.asmr')
        result=subprocess.run(['sh',str(source_root/'scripts/build.sh'),'--release'],
                              cwd=source_root,env=environment,capture_output=True,text=True,timeout=60)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        shim=build/'close-gate.s';shim.write_text(CLOSE_GATE)
        shim_object=build/'close-gate.o'
        subprocess.run(['as','--64','--fatal-warnings','-o',str(shim_object),str(shim)],check=True,capture_output=True)
        objects=[build/'obj'/f'{source.stem}.o' for source in sorted((source_root/"src").glob('*.s'))]
        gated=build/'ztty-close-gated'
        libraries=('imagecodecs','compound-text','xkb-lite','sfnt','unicode','mcp-wire')
        result=subprocess.run(['ld','-nostdlib','-static','--build-id=none','--gc-sections',
                        '-z','noexecstack','-z','separate-code','-s',
                        '-T',str(source_root/'scripts/ztty.ld'),'-z','max-page-size=0x1000',
                        '--wrap=session_workspace_tick',*[str(path) for path in objects],
                        str(shim_object),'--whole-archive',*[str(deps/'lib'/f'lib{n}.a') for n in libraries],
                        '--no-whole-archive','-o',str(gated)],capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stdout+result.stderr)
        fd=os.memfd_create('ztty-owned-close-gate',os.MFD_CLOEXEC)
        os.ftruncate(fd,4096)
        try:
            with mmap.mmap(fd,4096) as gate:
                gate[:4]=struct.pack('<I',1)
                env=dict(self.env,ZTTY_TEST_TICK_GATE_FD=str(fd))
                app,info=self.start('tick-close',binary=str(gated),environment=env,pass_fds=(fd,))
                try:
                    self.wait(lambda:struct.unpack_from('<I',gate)[0]==2)
                    self.assertIsNone(app.poll())
                    self.rpc(dict(op='close',session='tick-close'))
                    self.assertFalse(Path(f"/proc/{info['pid']}").exists())
                finally:
                    gate[:4]=struct.pack('<I',3)
                out,err=app.communicate(timeout=7)
                self.assertEqual(struct.unpack_from('<I',gate)[0],4)
                self.assertEqual((app.returncode,out,err),(0,b'',b''))
        finally:
            os.close(fd)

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
