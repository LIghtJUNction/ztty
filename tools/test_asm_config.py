#!/usr/bin/env python3
"""Appearance transactions, public binding grammar and real inotify replacements."""
import ctypes as C
import pathlib
import struct
import subprocess
import tempfile
import unittest
from asm_frontend_test_support import DEPS

ROOT=pathlib.Path(__file__).resolve().parents[1]
ADAPTER=r'''
#include <stddef.h>
#include <stdint.h>
extern char **environ;
char **process_env;
unsigned frontend_foreground,frontend_background,frontend_padding,frontend_opacity;
unsigned frontend_blur,frontend_cursor_color,frontend_cursor_shape,frontend_cursor_blink_ms;
unsigned frontend_selection_fg,frontend_selection_bg,changes,font_fail,font_calls;
void setup(void){process_env=environ;}
void term_reply(const void*p,size_t n){}
int frontend_font_apply(const char*p){font_calls++;return font_fail?-2:0;}
int frontend_font_reload(void){return font_fail?-2:0;}
void frontend_config_changed(void){changes++;}
'''

class Configuration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp=tempfile.TemporaryDirectory(prefix='ztty-config-test-')
        p=pathlib.Path(cls.temp.name);(p/'adapter.c').write_text(ADAPTER)
        sources=[ROOT/"src"/(n+'.s')for n in ('common','clipboard_protocol','config','config_actions','config_bindings','config_io')]
        subprocess.run(['cc','-shared','-fPIC','-Wl,-Bsymbolic','-Wa,-I'+str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),*map(str,sources),str(p/'adapter.c'),str(DEPS/'lib/libmcp-wire.a'),'-o',str(p/'config.so')],check=True,capture_output=True)
        cls.l=C.CDLL(str(p/'config.so'));cls.l.setup()
        cls.l.config_parse.argtypes=[C.c_void_p,C.c_size_t]
        cls.l.config_load.argtypes=[C.c_char_p]
        cls.l.config_plugin_get.restype=C.c_void_p
        cls.l.config_action_name.restype=C.c_char_p
        cls.state=(C.c_ubyte*36368).in_dll(cls.l,'config_state')
    @classmethod
    def tearDownClass(cls):cls.temp.cleanup()
    def u32(self,n):return C.c_uint.in_dll(self.l,n)
    def u64(self,n):return C.c_uint64.in_dll(self.l,n)
    def setUp(self):
        self.u32('font_fail').value=0
        self.u32('cfg_cli_plugin_count').value=0
        C.c_void_p.in_dll(self.l,'config_cli_font').value=None
        self.assertEqual(self.parse(b''),0)
    def parse(self,text,commit=True):
        if isinstance(text,str):text=text.encode()
        result=self.l.config_parse(text,len(text))
        return self.l.config_commit()if result==0 and commit else result
    def test_all_appearance_fields_and_defaults(self):
        self.assertEqual(self.u32('frontend_padding').value,16)
        self.assertEqual(self.u32('frontend_opacity').value,255)
        self.assertEqual(self.u32('frontend_blur').value,0)
        self.assertEqual(self.u32('frontend_cursor_shape').value,3)
        self.assertEqual(self.u32('frontend_cursor_blink_ms').value,0)
        text='''# appearance\r\nfont = DejaVu Sans Mono:size=14
renderer = software
foreground=#ABCDEF
background = #010203
window-padding = 24
background-opacity=50
background-blur=false
cursor-color=#a0b0c0
cursor-shape=bar
cursor-blink=false
cursor-blink-interval=720
selection-foreground=#334455
selection-background=#667788
palette =  3 = #2468aC
'''
        self.assertEqual(self.parse(text),0)
        for name,value in [('foreground',0xabcdef),('background',0x010203),('padding',24),('opacity',128),
            ('blur',0),('cursor_color',0xa0b0c0),('cursor_shape',3),('cursor_blink_ms',0),
            ('selection_fg',0x334455),('selection_bg',0x667788)]:
            self.assertEqual(self.u32('frontend_'+name).value,value,name)
        self.assertEqual(struct.unpack_from('<I',bytes(self.state),1076+3*4)[0],0x2468ac)
    def test_ink_default_colors_and_palette(self):
        for name,value in (('foreground',0xe8ded2),('background',0x161412),
                           ('cursor_color',0xd4a373),('selection_fg',0xfff3e5),
                           ('selection_bg',0x45382e)):
            self.assertEqual(self.u32('frontend_'+name).value,value,name)
        expected=(0x302a25,0xdc8e84,0xc4b18b,0xd9b67e,0xbea38f,0xc5a4b6,0xc9b3a0,0xd7ccbf,
                  0x817569,0xedaaa0,0xd7c7a4,0xedd0a0,0xd6bba5,0xddbfce,0xe0cbb8,0xf3eadf)
        self.assertEqual(struct.unpack_from('<16I',bytes(self.state),1076),expected)
    def test_invalid_files_are_atomic_and_report_line(self):
        before=bytes(self.state);generation=self.u64('config_generation').value
        for bad in ('unknown=x','window-padding=129','background-opacity=-1','cursor-blink=yes',
            'cursor-shape=round','foreground=#fffff','foreground=#gg0000','cursor-blink-interval=99',
            'palette=16=#010203','font=','renderer=gpu','no equals'):
            self.assertLess(self.parse('foreground=#123456\n'+bad),0,bad)
            self.assertEqual(self.u64('config_error_line').value,2)
            self.assertEqual(bytes(self.state),before)
            self.assertEqual(self.u64('config_generation').value,generation)
        for raw in (b'font=\xff',b'font=x\0y',b' '*1048577):self.assertLess(self.parse(raw),0)
        self.u32('font_fail').value=1
        self.assertLess(self.parse('font=BadFont:size=12\nforeground=#123456'),0)
        self.assertEqual(bytes(self.state),before)
        self.u32('font_fail').value=0
    def test_default_custom_shifted_and_mouse_bindings(self):
        self.assertEqual(self.l.config_key_action(ord('C'),5),21)
        self.assertEqual(self.l.config_key_action(ord('+'),5),30)
        self.assertEqual(self.l.config_key_action(0xfe20,5),5)
        text='''keybind=ctrl+shift+c=none
keybind=ctrl+shift+f12=search
keybind=ctrl+x=copy
keybind=ctrl+x=paste
mousebind=alt+button11=palette
keybind=super+kp-add=font-increase
'''
        self.assertEqual(self.parse(text),0)
        self.assertEqual(self.l.config_key_action(ord('c'),5),33)
        self.assertEqual(self.l.config_key_action(0xffbd+12,5),18)
        self.assertEqual(self.l.config_key_action(ord('x'),4|2|16),22)
        self.assertEqual(self.l.config_key_action(0x1000000b,8),19)
        self.assertEqual(self.l.config_key_action(0xffab,64),30)
        self.assertEqual(self.l.config_action_name(33),b'none')
        self.assertIsNone(self.l.config_action_name(34))
    def test_bad_binding_grammar_and_registration_capacity(self):
        for bad in ('ctrl+ctrl+c=copy','ctrl+=copy','ctrl+x+y=copy','ctrl+f36=copy',
            'ctrl+x=not-an-action','ctrl++x=copy','ctrl+Enter=copy'):
            self.assertLess(self.parse('keybind='+bad),0,bad)
        self.assertLess(self.parse('mousebind=button12=copy'),0)
        self.assertLess(self.parse('mousebind=ctrl+c=copy'),0)
        # More than128 distinct chords are rejected without changing live settings.
        keys=[f'keybind={mod}f{n}=copy'for mod in ('ctrl+','shift+','alt+','super+')for n in range(1,36)]
        self.assertEqual(self.parse('\n'.join(keys[:128])),0)
        self.assertLess(self.parse('\n'.join(keys[:129])),0)
    def test_plugins_normalization_replacement_and_bounds(self):
        text='text-plugin=DeDent = /tmp/one.so\ntext-plugin=dedent=/tmp/two.so'
        self.assertEqual(self.parse(text),0);self.assertEqual(self.l.config_plugin_count(),1)
        pointer=self.l.config_plugin_get(0)
        self.assertEqual(C.string_at(pointer),b'dedent');self.assertEqual(C.string_at(pointer+40),b'/tmp/two.so')
        self.assertFalse(self.l.config_plugin_get(1))
        for bad in ('1bad=/tmp/x','a b=/tmp/x','ok=relative.so','ok=/tmp/x\t','a'*33+'=/tmp/x'):
            # Outer whitespace is trimmed before the registration parser.
            if bad.endswith('\t'):continue
            self.assertLess(self.parse('text-plugin='+bad),0,bad)
        for n in (8,9):
            result=self.parse('\n'.join(f'text-plugin=p{i}=/tmp/{i}.so'for i in range(n)))
            self.assertEqual(result==0,n==8)
    def test_file_watch_atomic_replacement_and_failed_reload(self):
        with tempfile.TemporaryDirectory(prefix='ztty-config-file-')as d:
            p=pathlib.Path(d)/'ztty.conf';p.write_text('window-padding=7')
            self.assertEqual(self.l.config_load(str(p).encode()),0)
            self.assertEqual(self.u32('frontend_padding').value,7)
            replacement=p.with_suffix('.new');replacement.write_text('window-padding=27')
            replacement.replace(p)
            self.assertEqual(self.l.config_poll(),1)
            self.assertEqual(self.u32('frontend_padding').value,27)
            p.write_text('window-padding=invalid')
            self.assertLess(self.l.config_poll(),0)
            self.assertEqual(self.u32('frontend_padding').value,27)
            p.write_text('window-padding=27')
            before=self.u64('config_generation').value
            self.assertEqual(self.l.config_poll(),0)
            self.assertEqual(self.u64('config_generation').value,before)

    def test_watch_filters_siblings_and_tracks_symlink_target(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / 'ztty.conf'
            other = path.with_name('other.conf')
            path.write_text('window-padding=7')
            self.assertEqual(self.l.config_load(bytes(path)), 0)
            path.write_text('window-padding=invalid')
            self.assertLess(self.l.config_poll(), 0)
            other.write_text('window-padding=22')
            self.assertEqual(self.l.config_poll(), 0)
            self.assertEqual(self.u32('frontend_padding').value, 7)
            path.unlink()
            path.symlink_to(other.name)
            self.assertEqual(self.l.config_poll(), 1)
            self.assertEqual(self.u32('frontend_padding').value, 22)
            other.write_text('window-padding=13')
            self.assertEqual(self.l.config_poll(), 1)
            self.assertEqual(self.u32('frontend_padding').value, 13)

    def test_watch_moved_away_preserves_settings_until_replacement(self):
        with tempfile.TemporaryDirectory() as directory:
            subdir = pathlib.Path(directory) / 'config'
            subdir.mkdir()
            path = subdir / 'ztty.conf'
            path.write_text('window-padding=7')
            self.assertEqual(self.l.config_load(bytes(path)), 0)
            moved = path.rename(subdir.parent / path.name)
            self.assertEqual(self.l.config_poll(), -2)
            self.assertEqual(self.u32('frontend_padding').value, 7)
            moved.write_text('window-padding=17')
            moved.rename(path)
            self.assertEqual(self.l.config_poll(), 1)
            self.assertEqual(self.u32('frontend_padding').value, 17)

    def test_cli_overrides_reapply_after_reload(self):
        with tempfile.TemporaryDirectory(prefix='ztty-config-cli-')as d:
            p=pathlib.Path(d)/'ztty.conf';p.write_text('font=file:size=9\ntext-plugin=x=/tmp/file.so')
            font=C.create_string_buffer(b'override:size=17');plugin=C.create_string_buffer(b'x=/tmp/cli.so')
            C.c_void_p.in_dll(self.l,'config_cli_font').value=C.addressof(font)
            self.assertEqual(self.l.config_cli_plugin(plugin),0)
            self.assertEqual(self.l.config_load(str(p).encode()),0)
            self.assertEqual(C.string_at(C.addressof(self.state)),font.value)
            self.assertEqual(C.string_at(self.l.config_plugin_get(0)+40),b'/tmp/cli.so')
            p.write_text('font=changed:size=9\ntext-plugin=x=/tmp/new.so')
            self.assertEqual(self.l.config_reload(),0)
            self.assertEqual(C.string_at(C.addressof(self.state)),font.value)

    def test_overrides_do_not_leave_bytes_or_trigger_spurious_changes(self):
        effective = 'font=Mono\ntext-plugin=example=/tmp/p.so'
        self.assertEqual(self.parse(effective), 0)
        before = bytes(self.state)
        generation = self.u64('config_generation').value
        calls = self.u32('font_calls').value
        for ignored in ('font=' + 'x'*1024,
                        'text-plugin=Example=/' + 'y'*4095):
            with self.subTest(ignored=ignored[:20]):
                self.assertEqual(self.parse(ignored + '\n' + effective), 0)
                self.assertEqual(bytes(self.state), before)
                self.assertEqual(self.u64('config_generation').value, generation)
                self.assertEqual(self.u32('font_calls').value, calls)

    def test_watched_theme_edit_keeps_font_and_explicit_reload_reopens_it(self):
        with tempfile.TemporaryDirectory(prefix='ztty-font-watch-') as directory:
            path = pathlib.Path(directory) / 'ztty.conf'
            path.write_text('font=Mono:size=14')
            self.assertEqual(self.l.config_load(str(path).encode()), 0)
            calls = self.u32('font_calls').value
            path.write_text('font=Mono:size=14\nwindow-padding=9')
            self.assertEqual(self.l.config_poll(), 1)
            self.assertEqual(self.u32('frontend_padding').value, 9)
            self.assertEqual(self.u32('font_calls').value, calls)
            path.write_text('font=Mono:size=16\nwindow-padding=9')
            self.assertEqual(self.l.config_poll(), 1)
            self.assertEqual(self.u32('font_calls').value, calls + 1)
            path.write_text('font=Mono:size=16\nwindow-padding=10')
            self.assertEqual(self.l.config_reload(), 0)
            self.assertEqual(self.u32('font_calls').value, calls + 2)

    def test_special_files_and_large_input_rejected_without_blocking(self):
        import os
        with tempfile.TemporaryDirectory(prefix='ztty-config-bound-')as d:
            p=pathlib.Path(d)/'pipe';os.mkfifo(p)
            self.assertLess(self.l.config_load(str(p).encode()),0)
            self.assertLess(self.l.config_load(d.encode()),0)
            p=pathlib.Path(d)/'large';p.write_bytes(b' '*1048577)
            self.assertLess(self.l.config_load(str(p).encode()),0)


    def test_sparse_default_leaves_unused_plugin_pages_unresident(self):
        # A fresh process avoids pages faulted by other tests inspecting the
        # complete fixed-size ABI object. mincore itself does not touch them.
        import sys
        probe=r'''
import ctypes as C
import os
import sys
lib=C.CDLL(sys.argv[1])
lib.setup()
lib.config_parse.argtypes=[C.c_void_p,C.c_size_t]
assert lib.config_parse(b"",0)==0
assert lib.config_commit()==0
page=os.sysconf("SC_PAGE_SIZE")
libc=C.CDLL(None,use_errno=True)
libc.mincore.argtypes=[C.c_void_p,C.c_size_t,C.c_void_p]
for name in ("config_state","cfg_stage"):
    base=C.addressof((C.c_ubyte*1).in_dll(lib,name))
    start=(base+3216+page-1)&-page
    end=(base+36368)&-page
    assert end>start
    resident=(C.c_ubyte*((end-start)//page))()
    assert libc.mincore(start,end-start,resident)==0
    assert not any(v&1 for v in resident),(name,list(resident))
'''
        result=subprocess.run([sys.executable,"-c",probe,
                               str(pathlib.Path(self.temp.name)/"config.so")],
                              capture_output=True,text=True)
        self.assertEqual(result.returncode,0,result.stderr)

    def test_removing_plugins_clears_all_previous_slot_bytes(self):
        empty=bytes(self.state)
        long_path="/"+("a"*4095)
        registrations="\n".join(f"text-plugin=p{i}={long_path}"for i in range(8))
        self.assertEqual(self.parse(registrations),0)
        self.assertEqual(self.l.config_plugin_count(),8)
        self.assertEqual(self.parse("text-plugin=only=/tmp/new.so"),0)
        self.assertEqual(self.l.config_plugin_count(),1)
        self.assertEqual(bytes(self.state)[3216+4144:],bytes(36368-3216-4144))
        self.assertEqual(self.parse(b""),0)
        self.assertEqual(bytes(self.state),empty)

    def test_empty_tables_after_binding_removal_and_failed_staging(self):
        empty=bytes(self.state)
        keys=[f'keybind={mod}f{n}=copy'for mod in ('ctrl+','shift+','alt+','super+')for n in range(1,36)]
        self.assertEqual(self.parse('\n'.join(keys[:128])),0)
        self.assertEqual(struct.unpack_from('<I',bytes(self.state),1140)[0],128)
        self.assertEqual(self.parse('keybind=ctrl+x=paste'),0)
        self.assertEqual(bytes(self.state)[1152+16:3200],bytes(3200-1152-16))
        self.assertEqual(self.parse('text-plugin=only=/tmp/only.so'),0)
        self.assertEqual(bytes(self.state)[1152:3200],bytes(3200-1152))
        self.assertEqual(self.parse(b''),0)
        self.assertEqual(bytes(self.state),empty)
        for bad in ('keybind=ctrl+x=copy\nunknown=bad',
                    'keybind=ctrl+x+y=copy','text-plugin=bad=relative.so'):
            self.assertLess(self.parse(bad),0)
            self.assertEqual(bytes(self.state),empty)
            self.assertEqual(self.parse(b''),0)
            self.assertEqual(bytes(self.state),empty)

    def test_binding_commit_failure_preserves_previous_live_extent(self):
        empty=bytes(self.state)
        self.assertEqual(self.parse('keybind=ctrl+x=copy\ntext-plugin=p=/tmp/p.so'),0)
        before=bytes(self.state);generation=self.u64('config_generation').value
        self.assertEqual(self.parse(b'',commit=False),0)
        self.u32('font_fail').value=1
        self.assertLess(self.l.config_commit(),0)
        self.assertEqual(bytes(self.state),before)
        self.assertEqual(self.u64('config_generation').value,generation)
        self.u32('font_fail').value=0
        self.assertEqual(self.l.config_commit(),0)
        self.assertEqual(bytes(self.state),empty)

    def test_failed_plugin_staging_and_font_commit_preserve_live_extent(self):
        registrations="\n".join(f"text-plugin=p{i}=/tmp/{i}.so"for i in range(8))
        self.assertEqual(self.parse(registrations),0)
        before=bytes(self.state)
        generation=self.u64("config_generation").value
        self.assertLess(self.parse("text-plugin=temp=/tmp/new.so\nunknown=invalid"),0)
        self.assertEqual(bytes(self.state),before)
        self.u32("font_fail").value=1
        self.assertLess(self.parse("font=Missing:size=12"),0)
        self.assertEqual(bytes(self.state),before)
        self.assertEqual(self.u64("config_generation").value,generation)
        self.u32("font_fail").value=0
        self.assertEqual(self.parse("text-plugin=final=/tmp/final.so"),0)
        self.assertEqual(self.l.config_plugin_count(),1)
        self.assertEqual(bytes(self.state)[3216+4144:],bytes(36368-3216-4144))

if __name__=='__main__':unittest.main()
