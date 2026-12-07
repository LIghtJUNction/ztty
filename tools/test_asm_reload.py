#!/usr/bin/env python3
"""Real same-PID broker/worker executable handoff on isolated, owned PTYs."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import unittest
from test_asm_sessions import BrokerTests


def digest(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def stat(pid):
    p=Path(f'/proc/{pid}/stat').read_text().rsplit(')',1)[1].split()
    return int(p[1]),int(p[19])

class Reload(BrokerTests):
    previous_binary = None
    @classmethod
    def setUpClass(cls):
        cls.images=tempfile.TemporaryDirectory(prefix='ztty-reload-images-')
        p=Path(cls.images.name);source=Path(cls.binary).read_bytes()
        cls.before=p/'before';cls.after=p/'after'
        cls.before.write_bytes(Path(cls.previous_binary).read_bytes() if cls.previous_binary else source+b'\nreload-before\n');cls.before.chmod(0o700)
        cls.after.write_bytes(source if cls.previous_binary else source+b'\nreload-after\n');cls.after.chmod(0o700)
        cls.image_hashes = dict(before=digest(cls.before), after=digest(cls.after))
        cls.binary=str(cls.before)
        super().setUpClass()
        cls.active=cls.before;cls.receipts=[]
    @classmethod
    def tearDownClass(cls):
        super().tearDownClass();cls.images.cleanup()
    def reload(self,path=None,ok=True):
        path=path or (self.after if type(self).active==self.before else self.before)
        started=time.monotonic()
        result=subprocess.run([self.binary,'reload','--binary',str(path)],env=self.env,
                              capture_output=True,text=True,timeout=32)
        self.receipts.append(dict(exit_code=result.returncode,elapsed_ms=(time.monotonic()-started)*1000))
        if ok:
            self.assertEqual(result.returncode,0,(result.stdout,result.stderr))
            answer=json.loads(result.stdout)
            self.assertTrue(answer['reloaded']);self.assertEqual(answer['broker_pid'],self.broker_pid)
            self.assertEqual(digest(f'/proc/{self.broker_pid}/exe'),digest(path))
            type(self).active=path
            return answer
        self.assertEqual(result.returncode,1,result)
        self.assertFalse(result.stdout);self.assertTrue(result.stderr.startswith('ztty: '))
        return result.stderr
    def identity(self,c):
        p=c['pid'];worker,start=stat(p)
        return dict(pid=p,child_start=start,worker=worker,worker_start=stat(worker)[1],
                    broker_start=stat(self.broker_pid)[1],tty=os.stat(f'/proc/{p}/fd/0').st_rdev,
                    uri=c['uri'],id=c['id'],created_at=c['created_at'])
    def assert_same(self,c,identity):
        now=self.rpc(dict(op='info',session=c['uri']))
        self.assertEqual(self.identity(now),identity)
        self.assertEqual(digest(f'/proc/{identity["worker"]}/exe'),digest(type(self).active))
    def wait_file(self,p,timeout=4):
        end=time.monotonic()+timeout
        while time.monotonic()<end:
            if p.exists():return p
            time.sleep(.01)
        self.fail(f'owned child did not create {p}')

    def test_same_processes_and_continuous_output_survive(self):
        child=r'''import os,select,time,tty
        '''.strip()+'''
tty.setraw(0)
os.write(1,b'READY;')
n=0
while True:
 if select.select([0],[],[],.005)[0]:
  data=os.read(0,65536)
  if not data:break
  os.write(1,b'INPUT:'+data+b';')
 os.write(1,('SEQ%d;'%n).encode());n+=1
'''
        c=self.create([sys.executable,'-c',child]);identity=self.identity(c)
        self.read_until(c,lambda r:'READY;' in r['output'])
        self.rpc(dict(op='resize',session=c['uri'],cols=73,rows=19))
        self.rpc(dict(op='write',session=c['uri'],data='BEFORE'))
        self.read_until(c,lambda r:'INPUT:BEFORE;' in r['output'])
        for _ in range(3):self.reload();self.assert_same(c,identity)
        self.rpc(dict(op='write',session=c['uri'],data='AFTER'))
        output=self.read_until(c,lambda r:'INPUT:AFTER;' in r['output'])
        sequences=list(map(int,re.findall(r'SEQ(\d+);',output['output'])))
        self.assertGreater(len(sequences),2)
        self.assertEqual(sequences,list(range(sequences[0],sequences[-1]+1)))
        self.assertEqual((output['cols'],output['rows']),(73,19))

    def test_queued_binary_input_is_restored_exactly(self):
        ready=self.root/'queue-ready';release=self.root/'queue-release';out=self.root/'queue-result'
        child='''import os,tty,time,pathlib,sys,hashlib,json
tty.setraw(0);pathlib.Path(sys.argv[1]).touch()
gate=pathlib.Path(sys.argv[2])
while not gate.exists():time.sleep(.005)
n=int(gate.read_text());data=bytearray()
while len(data)<n:data.extend(os.read(0,min(65536,n-len(data))))
pathlib.Path(sys.argv[3]).write_text(json.dumps([len(data),hashlib.sha256(data).hexdigest()]))
time.sleep(60)
'''
        c=self.create([sys.executable,'-c',child,str(ready),str(release),str(out)])
        self.wait_file(ready);identity=self.identity(c)
        payload=(bytes(range(256))*256)
        count=0
        for _ in range(10):
            r=self.wire(dict(op='write',session=c['uri'],_data_hex=payload.hex()))
            if not r['ok']:break
            count+=1
        self.assertGreater(count,0);self.assertLess(count,10)
        self.reload();self.assert_same(c,identity)
        release.write_text(str(count*len(payload)))
        self.wait_file(out)
        self.assertEqual(json.loads(out.read_text()),[count*len(payload),hashlib.sha256(payload*count).hexdigest()])

    def test_partial_terminal_and_graphics_sequences_continue_after_reload(self):
        cases=[(b'\xf0\x9f',b'\x99\x82','🙂'),
               (b'\x1b[38;2;1;',b'2;3mCOLOR','COLOR'),
               (b'\x1b]2;continued-',b'title\x1b\\','title'),
               (b'\x1b_Ga=t,f=32,s=1,v=1,i=42,q=2,m=1;/wAA\x1b\\',
                b'\x1b_Gm=0;/w==\x1b\\','image'),
               (b'\x1b_ZUI;1;{"v":1,"op":"replace","surface":9,"rev":1,"root":1,"nodes":[',
                b'{"id":1,"type":"text","text":"continued"}]}\x1b\\','ui')]
        for index,(prefix,suffix,expected) in enumerate(cases):
            marker = ';RELOAD_PARSED;'
            suffix += marker.encode()
            ready=self.root/('partial-ready-'+str(index))
            child='''import os,sys,tty,time,pathlib
tty.setraw(0);os.write(1,bytes.fromhex(sys.argv[1]));pathlib.Path(sys.argv[3]).touch()
os.read(0,1);os.write(1,bytes.fromhex(sys.argv[2]));time.sleep(60)
'''
            c=self.create([sys.executable,'-c',child,prefix.hex(),suffix.hex(),str(ready)],_ui_host=True)
            self.wait_file(ready)
            self.read_until(c,lambda r:r['next_cursor']>=len(prefix) or
                            (expected=='🙂' and r['has_more']))
            identity=self.identity(c);self.reload();self.assert_same(c,identity)
            self.rpc(dict(op='write',session=c['uri'],data='x'))
            # Raw output and the terminal snapshot are sampled separately.
            # Observe a parsed suffix marker before inspecting title/screen.
            r=self.read_until(c,lambda r:r['next_cursor']>=len(prefix)+len(suffix)
                              and marker in r['screen'])
            visible=r['screen'].replace(marker,'',1).strip()
            if expected=='title':
                self.assertEqual(r['title'],'continued-title')
                self.assertEqual(visible,'')
            elif expected in ('image','ui'):
                # No parser bytes become visible text. Core frame ownership is
                # independently checked by test_asm_graphics and test_asm_ui.
                self.assertEqual(visible,'')
            else:self.assertEqual(visible,expected)

    def test_invalid_targets_leave_existing_processes_and_input_usable(self):
        c=self.create(['/bin/cat']);identity=self.identity(c)
        old=digest(f'/proc/{self.broker_pid}/exe')
        bad=self.root/'invalid';bad.write_text('not an ELF');bad.chmod(0o700)
        noexec=self.root/'noexec';noexec.write_bytes(Path(self.binary).read_bytes());noexec.chmod(0o600)
        fifo=self.root/'fifo';os.mkfifo(fifo,0o600)
        for p,word in ((self.root/'missing','cannot open'),(bad,'native ztty'),
                       (noexec,'not executable'),(fifo,'native ztty'),(Path('/bin/true'),'validated runtime')):
            self.assertIn(word,self.reload(p,ok=False))
            self.assertEqual(digest(f'/proc/{self.broker_pid}/exe'),old)
            self.assert_same(c,identity)
        self.rpc(dict(op='write',session=c['uri'],data='AFTER_REFUSAL\n'))
        self.read_until(c,lambda r:'AFTER_REFUSAL' in r['output'])

    def test_launch_environment_survives_completed_ui_and_reload(self):
        child = r'''import json,os,time,tty
tty.setraw(0)
frame={"v":1,"op":"replace","surface":19,"rev":1,"root":1,
       "nodes":[{"id":1,"type":"text","text":"Y"*8192}]}
os.write(1,b'\x1b_ZUI;1;'+json.dumps(frame).encode()+b'\x1b\\AFTER_UI;')
time.sleep(60)
'''
        expected = b"retained-after-ui"
        created = self.create(
            [sys.executable, "-c", child], _ui_host=True,
            _env=["PATH=/usr/bin:/bin", "SHELL=/bin/sh",
                  "ZTTY_RELOAD_SENTINEL=" + expected.decode()],
        )
        self.read_until(created, lambda answer: "AFTER_UI;" in answer["screen"])
        identity = self.identity(created)
        self.reload()
        self.assert_same(created, identity)
        entries = Path(f'/proc/{identity["worker"]}/environ').read_bytes().split(b"\0")
        value = next((item.partition(b"=")[2] for item in entries
                      if item.startswith(b"ZTTY_RELOAD_SENTINEL=")), None)
        self.assertEqual(value, expected,
                         "worker reload lost the immutable launch environment after ZUI parsed JSON")


    def test_completed_session_retains_final_status_and_screen(self):
        c=self.create(['/bin/sh','-c','printf FINAL_42; exit 42'])
        before=self.read_until(c,lambda r:r['output_eof']and r['exit_code']is not None)
        self.reload()
        after=self.rpc(dict(op='read',session=c['uri']))
        for k in ('id','created_at','uri','pid','broker_pid','exit_code','output_eof','screen','output_base64'):
            self.assertEqual(before[k],after[k],k)
        self.assertEqual(after['exit_code'],42)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--binary',default='build/ztty');p.add_argument('--unix',action='store_true')
    p.add_argument('--previous-binary',type=Path,help='exercise a real upgrade from this existing executable')
    p.add_argument('--report',type=Path)
    args=p.parse_args();Reload.binary=str(Path(args.binary).resolve());Reload.unix=args.unix
    Reload.previous_binary=args.previous_binary
    suite=unittest.TestSuite(Reload(name) for name in Reload.__dict__ if name.startswith('test_'))
    result=unittest.TextTestRunner(verbosity=2).run(suite)
    if args.report:
        args.report.parent.mkdir(parents=True,exist_ok=True)
        args.report.write_text(json.dumps(dict(ok=result.wasSuccessful(),checks=result.testsRun,images=Reload.image_hashes,receipts=Reload.receipts),indent=2)+'\n')
    raise SystemExit(not result.wasSuccessful())
