#!/usr/bin/env python3
"""Real X11/session/PTY acceptance for native search, palette, ZUI and OSC52."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

from asm_native_test_support import PrivateX11

CHILD=r'''
import fcntl,json,os,pathlib,select,signal,struct,sys,termios,time,tty
root=pathlib.Path(sys.argv[1]);tty.setraw(0)
(root/'pid').write_text(str(os.getpid()))
def size(*a):
 rows,cols,_,_=struct.unpack('HHHH',fcntl.ioctl(0,termios.TIOCGWINSZ,b'\0'*8))
 p=root/'size.tmp';p.write_text(json.dumps([rows,cols]));p.replace(root/'size')
size();signal.signal(signal.SIGWINCH,size)
os.write(1,b'\x1b[?25l'+b''.join(('history %03d buried needle\r\n'%i).encode() for i in range(90))+b'\x1b[2J\x1b[HLIVE FRAME\r\n')
(root/'ready').touch();command=1
with open(root/'input','ab',buffering=0) as capture:
 while True:
  file=root/('command-%d'%command)
  if file.exists():
   data=file.read_bytes();os.write(1,data);(root/('done-%d'%command)).touch();command+=1
  if select.select([0],[],[],.01)[0]:
   data=os.read(0,65536)
   if not data:break
   capture.write(data)
'''

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--binary',default='build/ztty');ap.add_argument('--xvfb',default=shutil.which('Xvfb'))
    ap.add_argument('--font-path');ap.add_argument('--require-unix',action='store_true')
    ap.add_argument('--plugin',type=Path);ap.add_argument('--require-plugin',action='store_true')
    ap.add_argument('--output',type=Path,default=Path('artifacts/asm/frontend-gui'))
    args=ap.parse_args();assert args.xvfb,'Xvfb required'
    args.output.mkdir(parents=True,exist_ok=True)
    if args.plugin is None:
        candidate=Path('artifacts/asm/plugin-tests/example.so')
        if candidate.exists():args.plugin=candidate.resolve()
    assert args.plugin or not args.require_plugin,'--require-plugin needs a real registered plugin fixture'
    config_extra=f'text-plugin=dedent={args.plugin.resolve()}\n' if args.plugin else ''
    report={'binary_sha256':hashlib.sha256(Path(args.binary).read_bytes()).hexdigest(),'checks':[],'ok':False}
    def check(name,condition=True,**details):
        assert condition,(name,details)
        report['checks'].append({'name':name,**details});print('PASS:',name,flush=True)
    try:
      with PrivateX11(args.binary,args.xvfb,args.font_path,args.require_unix,config_extra) as fx:
        d=fx.driver;root=fx.root/'child';root.mkdir();child=fx.root/'child.py';child.write_text(CHILD)
        app=fx.launch('--backend','x11','--name','frontend-ui','--title','native UI integration','--geometry','80x24','-e',sys.executable,child,root)
        d.wait(lambda:(root/'ready').exists());w=fx.window('native UI integration');time.sleep(.1)
        info=fx.cli('info','frontend-ui');pid=int((root/'pid').read_text());birth=Path(f'/proc/{pid}/stat').read_text().rsplit(')',1)[1].split()[19]
        read=lambda:(root/'input').read_bytes()
        command_id=0
        def output(data):
            nonlocal command_id
            command_id+=1;p=root/f'command-{command_id}.tmp';p.write_bytes(data);p.replace(root/f'command-{command_id}')
            d.wait(lambda:(root/f'done-{command_id}').exists());time.sleep(.08)
        def type_(text):
            for c in text:d.key(w,ord(c),1 if c.isupper() else 0)
        def shot(name):
            from PIL import Image
            width,height,pixels=d.pixels(w)
            im=Image.new('RGB',(width,height));im.putdata([((p>>16)&255,(p>>8)&255,p&255) for p in pixels]);im.save(args.output/(name+'.png'))
            return width,height,pixels
        def count(color):return d.pixels(w)[2].count(color)
        before=read();d.key(w,ord('f'),5);type_('buried needle')
        d.wait(lambda:count(0xe8c36a)>15)
        check('history search imports retained worker text and paints matching viewport',read()==before)
        shot('history-search');d.key(w,0xff1b);time.sleep(.08)
        # Escape leaves the found history viewport intact; any real key returns live.
        d.key(w,ord('x'));d.wait(lambda:read()==before+b'x')
        before=read();d.key(w,ord('p'),5);type_('font increase');d.key(w,0xff0d)
        d.wait(lambda:json.loads((root/'size').read_text())!=[24,80])
        check('palette executes font zoom and real PTY geometry changes without leaking UI keys',read()==before)
        d.key(w,ord('0'),4);d.wait(lambda:json.loads((root/'size').read_text())==[24,80])
        check('font reset restores configured cell geometry')
        # Manual context menu is owned by the frontend; pointer gestures never enter the PTY.
        d.mouse(w,4,3,300,200);d.mouse(w,5,3,300,200)
        d.wait(lambda:count(0x202124)>100)
        width,height,pixels=shot('context-menu')
        border=[(i%width,i//width) for i,pixel in enumerate(pixels) if pixel==0x3c4043]
        assert border,'context menu border is missing'
        xs,ys=zip(*border)
        check('context menu is compact and anchored at the click',
              min(xs)>=300 and min(ys)>=200 and max(xs)<width and max(ys)<height
              and max(xs)-min(xs)<480)
        d.key(w,0xff1b);time.sleep(.04)
        check('context menu consumes the complete right-button gesture',read()==before)
        # Query raw native clipboard through the worker's OSC52 owner/epoch path.
        payload='clipboard raw · 中文\t\n'.encode();d.own_clipboard(payload)
        before=read();output(b'\x1b]52;c;?\x07')
        expected=b'\x1b]52;c;'+base64.b64encode(payload)+b'\x07'
        d.wait(lambda:read()[len(before):]==expected)
        check('OSC52 native read preserves UTF-8 payload and terminator')
        exported='native set · 日本語'.encode();output(b'\x1b]52;c;'+base64.b64encode(exported)+b'\x1b\\')
        d.wait(lambda:d.x.XGetSelectionOwner(d.d,d.atoms['CLIPBOARD'])==w)
        check('OSC52 native set owns actual CLIPBOARD',d.copy_text(d.atoms['CLIPBOARD'])==exported)
        primary=b'primary selection';output(b'\x1b]52;s;'+base64.b64encode(primary)+b'\x07')
        d.wait(lambda:d.x.XGetSelectionOwner(d.d,1)==w)
        check('OSC52 s selector maps to actual PRIMARY',d.copy_text(1)==primary)
        before=read();output(b'\x1b]52;pc;?\x1b\\')
        d.wait(lambda:read()[len(before):]==b'\x1b]52;p;'+base64.b64encode(primary)+b'\x1b\\')
        check('OSC52 ordered selectors return the first available selection')
        if args.plugin:
            output(b'\x1b[2J\x1b[H    plugin result\r\n    second line')
            shot('plugin-source');before=read();d.own_clipboard(b'previous')
            d.key(w,ord('p'),5);type_('copy using dedent');d.key(w,0xff0d)
            d.wait(lambda:d.x.XGetSelectionOwner(d.d,d.atoms['CLIPBOARD'])==w)
            value=d.copy_text(d.atoms['CLIPBOARD'])
            check('registered native plugin transforms visible text asynchronously into CLIPBOARD',value.startswith(b'plugin result\nsecond line') and read()==before,payload=value.decode())
            d.own_clipboard(b'previous context value')
            d.mouse(w,4,3,300,200);d.mouse(w,5,3,300,200)
            d.wait(lambda:count(0x202124)>100)
            for _ in range(5):d.key(w,0xff54)
            d.key(w,0xff0d)
            d.wait(lambda:d.x.XGetSelectionOwner(d.d,d.atoms['CLIPBOARD'])==w)
            check('context menu retains registered plugin actions',
                  d.copy_text(d.atoms['CLIPBOARD']).startswith(b'plugin result\nsecond line') and read()==before)
        # ZUI scene comes from this child's PTY; activation must return its JSON
        # through the worker, not write directly from the local snapshot.
        def scene(rev):
            value={'v':1,'op':'replace','surface':409,'rev':rev,'root':1,'events':True,'nodes':[
                {'id':1,'type':'column','children':[2,3]},
                {'id':2,'type':'text','style':'heading','text':'Assembly native scene · 中文'},
                {'id':3,'type':'button','label':'Send checked action','action':'confirm','enabled':True}]}
            return b'\x1b_ZUI;1;'+json.dumps(value,ensure_ascii=False,separators=(',',':')).encode()+b'\x1b\\'
        output(b'\x1b[2J\x1b[H'+scene(7));d.wait(lambda:count(0x121a24)>100)
        shot('scene');before=read()
        # Button is the second child: panel y24 + heading42 + text18 + gap10.
        d.mouse(w,4,1,65,110);d.mouse(w,5,1,65,110)
        def actions():
            return [json.loads(m) for m in re.findall(rb'\x1b_ZUI;1;(.*?)\x1b\\',read()[len(before):],re.S)]
        first=d.wait(lambda:actions())[-1]
        check('real ZUI pointer action reaches owning PTY with surface revision and node',first.get('type')=='action' and first.get('surface')==409 and first.get('rev')==7 and first.get('node')==3,event=first)
        d.key(w,0xff09);d.key(w,0xff0d)
        second=d.wait(lambda:actions() if len(actions())>=2 else None)[-1]
        check('ZUI keyboard activation allocates monotonically increasing worker event IDs',second.get('event_id',0)>first.get('event_id',0),event=second)
        # A stale down/up pair across a scene revision is consumed with no action.
        before_stale=read();d.mouse(w,4,1,65,110);output(scene(8));d.mouse(w,5,1,65,110);time.sleep(.08)
        check('stale ZUI press after scene replacement is discarded',read()==before_stale)
        # Re-exec the exact candidate image into broker and worker, then prove
        # that the surviving window still routes scene actions to the same PTY.
        replacement=fx.root/'reload-image';replacement.write_bytes(Path(fx.binary).read_bytes()+b'\nfrontend-acceptance\n');replacement.chmod(0o700)
        before_window=w;view_birth=Path(f'/proc/{app.pid}/stat').read_text().rsplit(')',1)[1].split()[19];reply=fx.cli('reload','--binary',replacement,timeout=35)
        check('broker and worker executable reload accepted',reply.get('reloaded') is True)
        w=fx.window('native UI integration')
        assert Path(f'/proc/{app.pid}/stat').read_text().rsplit(')',1)[1].split()[19]==view_birth
        assert Path(f'/proc/{pid}/stat').read_text().rsplit(')',1)[1].split()[19]==birth
        output(scene(9));before=read();d.mouse(w,4,1,65,110);d.mouse(w,5,1,65,110)
        after=d.wait(lambda:actions())[-1]
        check('same frontend process and child receive valid ZUI action after executable reload',after.get('rev')==9 and after.get('event_id',0)>second.get('event_id',0),event=after,window_before=before_window,window_after=w)
        # Remove scene and verify ordinary child input is restored.
        output(b'\x1b_ZUI;1;{"v":1,"op":"clear","surface":409,"rev":10,"base_rev":9}\x1b\\')
        before=read();d.key(w,ord('z'));d.wait(lambda:read()==before+b'z')
        check('scene removal restores ordinary terminal key delivery')
        d.close_window(w);assert app.wait(timeout=5)==0
        stdout,stderr=app.communicate();check('native view closes cleanly and reaps owned PTY child',not stdout and not stderr and not Path(f'/proc/{pid}').exists(),stderr=stderr.decode())
        report['ok']=True
    finally:
        (args.output/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')

if __name__=='__main__':main()
