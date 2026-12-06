#!/usr/bin/env python3
"""Exercise the production assembly backend against an existing real compositor.

The endpoint must implement fractional-scale-v1 and viewporter. This creates one
short-lived owned window. It does not synthesize server messages or use the
WireServer fixture. The CLI/PTY/native-session gate remains
test_asm_wayland_native.py; this gate isolates real fractional protocol/rendering.
"""
import argparse
import ctypes as C
import json
import os
from pathlib import Path
import socket
import struct
import time

from asm_frontend_test_support import build, var


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--display',default=os.environ.get('WAYLAND_DISPLAY'))
    ap.add_argument('--runtime-dir',default=os.environ.get('XDG_RUNTIME_DIR'))
    ap.add_argument('--expected-scale120',type=int,required=True)
    ap.add_argument('--expect-compositor',help='optional exact Linux SO_PEERCRED process comm, e.g. Hyprland')
    ap.add_argument('--output',type=Path,default=Path('artifacts/asm/wayland-scale-native.json'))
    args=ap.parse_args()
    if not args.display:ap.error('--display or WAYLAND_DISPLAY is required')
    if not args.display.startswith('/') and not args.runtime_dir:
        ap.error('--runtime-dir or XDG_RUNTIME_DIR is required for a relative display')
    if args.expected_scale120<=0:ap.error('--expected-scale120 must be positive')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    report={'schema':1,'ok':False,
            'scope':'production assembly backend and static archives against a real external Wayland compositor; test-only shared-library adapter',
            'expected_scale120':args.expected_scale120,'states':[]}
    lib=None
    try:
        lib=build()
        assert lib.term_init(80,24)==0
        assert lib.frontend_font_config(b'monospace:pixelsize=15')==0
        lib.frontend_ui_shutdown()
        var(lib,'term_cursor_visible',0)
        var(lib,'frontend_cursor_blink_ms',0)
        title=('ztty fractional protocol acceptance '+str(os.getpid())).encode()
        fd=lib.wayland_open(args.display.encode(),
                            args.runtime_dir.encode() if args.runtime_dir else None,title)
        assert fd>=0,('opening real compositor',fd)
        # Independent evidence of the external server owning the Unix socket;
        # the in-process wire fixture can never satisfy this identity check.
        with socket.fromfd(fd,socket.AF_UNIX,socket.SOCK_STREAM) as connection:
            pid,uid,gid=struct.unpack('3i',connection.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,12))
        assert pid>0 and pid!=os.getpid(),('expected an external compositor peer',pid)
        comm=Path('/proc')/str(pid)/'comm'
        peer_name=comm.read_text().strip() if comm.exists() else None
        report['peer']={'pid':pid,'uid':uid,'gid':gid,'comm':peer_name}
        if args.expect_compositor:
            assert peer_name==args.expect_compositor,('unexpected compositor peer',report['peer'])
        metrics=tuple(var(lib,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height'))
        data=('Native Wayland fractional scale\r\n'
              'Physical glyph rasterization: office ffi e\u0301 中文 日本語\r\n'
              'Logical grid, pointer and IME coordinates remain stable.\r\n').encode()
        lib.term_feed(data,len(data))
        assert lib.wayland_render()==0
        deadline=time.monotonic()+10
        accepted=None
        ticks=0
        while time.monotonic()<deadline:
            flags=lib.wayland_handle();ticks+=1
            assert not flags&4,('real compositor closed/rejected client',var(lib,'wayland_last_error'))
            if flags&2:
                assert lib.term_resize(var(lib,'wayland_cols'),var(lib,'wayland_rows'))==0
            state={n:var(lib,n) for n in
                   ('wayland_scale120','wayland_surface_width','wayland_surface_height',
                    'wayland_buffer_width','wayland_buffer_height','frontend_raster_pixels')}
            want_w=(state['wayland_surface_width']*args.expected_scale120+60)//120
            want_h=(state['wayland_surface_height']*args.expected_scale120+60)//120
            actual=(state['wayland_buffer_width'],state['wayland_buffer_height'])
            wanted=(want_w,want_h)
            if flags&3 or actual!=wanted:
                result=lib.wayland_render()
                assert result==0,('real fractional frame render',result,state)
                state={n:var(lib,n) for n in state}
            if not report['states'] or report['states'][-1]!=state:report['states'].append(state)
            matching=(state['wayland_scale120']==args.expected_scale120 and
                      (state['wayland_buffer_width'],state['wayland_buffer_height'])==wanted and
                      state['frontend_raster_pixels']==(metrics[0]*args.expected_scale120+60)//120)
            if matching:
                if accepted is None:accepted=time.monotonic()
                # Keep dispatching actual frame/release/configure traffic after
                # the scaled attachment, so protocol rejection is observable.
                if time.monotonic()-accepted>=.6:break
            else:accepted=None
            time.sleep(.005)
        else:raise AssertionError(('compositor never accepted the requested density',report['states']))
        assert tuple(var(lib,n) for n in ('frontend_font_pixels','frontend_cell_width','frontend_cell_height'))==metrics
        assert metrics[0]==15
        report.update(ok=True,logical_metrics=metrics,dispatch_calls=ticks)
        print('PASS: real '+str(peer_name)+' preferred_scale='+str(args.expected_scale120)+
              ', logical '+str((state['wayland_surface_width'],state['wayland_surface_height']))+
              ', physical '+str((state['wayland_buffer_width'],state['wayland_buffer_height']))+
              ', raster ppem='+str(state['frontend_raster_pixels']),flush=True)
    except BaseException as exc:
        report['error']=repr(exc)
        raise
    finally:
        if lib is not None:lib.wayland_close()
        args.output.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')


if __name__=='__main__':main()
