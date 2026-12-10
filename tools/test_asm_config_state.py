#!/usr/bin/env python3
"""Appearance, CLI overrides and zoom survive pointer-free executable handoff."""
import ctypes as C
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from test_asm_config import ADAPTER
from asm_frontend_test_support import DEPS

ROOT = Path(__file__).resolve().parents[1]
SIZE = 315032


class ConfigState(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-config-state-")
        cls.root = Path(cls.temp.name)
        adapter = cls.root / "adapter.c"
        adapter.write_text(ADAPTER + "\nunsigned frontend_font_pixels=15,frontend_font_base_pixels=15;\n"
                           "unsigned backend_choice,run_mode,display_explicit,initial_history=2000;\n"
                           "char *window_title, *config_cli_path, *display_name;\n")
        names = ("common", "clipboard_protocol", "config", "config_actions",
                 "config_bindings", "config_io", "config_state")
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic", "-Wa,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),
                        *[str(ROOT/"src" / (n + ".s")) for n in names], str(adapter), str(DEPS / "lib/libmcp-wire.a"),
                        "-o", str(cls.root / "state.so")], check=True, capture_output=True)
        cls.lib = C.CDLL(str(cls.root / "state.so"))
        cls.lib.setup()
        cls.lib.config_load.argtypes = [C.c_char_p]
        cls.lib.config_parse.argtypes = [C.c_void_p, C.c_size_t]
        cls.state = (C.c_ubyte * 36368).in_dll(cls.lib, "config_state")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def u32(self, name):
        return C.c_uint.in_dll(self.lib, name)

    def pointer(self, name, value):
        b = C.create_string_buffer(value.encode())
        self.keep.append(b)
        C.c_void_p.in_dll(self.lib, name).value = C.addressof(b)

    def setUp(self):
        self.keep = []
        self.u32("font_fail").value = 0
        self.u32("cfg_cli_plugin_count").value = 0
        C.c_void_p.in_dll(self.lib, "config_cli_font").value = None
        self.config = self.root / "ztty.conf"
        self.config.write_text("font=Test Mono:size=13\nforeground=#abcdef\nwindow-padding=21\n"
                               "keybind=ctrl+x=copy\ntext-plugin=dedent=/tmp/example.so\n")
        self.pointer("config_cli_path", str(self.config))
        self.pointer("config_cli_font", "CLI Mono:pixelsize=23")
        self.pointer("window_title", "窗口 title")
        self.pointer("display_name", "127.0.0.1:123")
        self.u32("backend_choice").value = 1
        self.u32("run_mode").value = 0
        self.u32("display_explicit").value = 1
        self.assertEqual(self.lib.config_load(str(self.config).encode()), 0)
        self.u32("frontend_font_pixels").value = 31
        self.u32("frontend_font_base_pixels").value = 23
        plugin = C.create_string_buffer(b"extra=/tmp/a : b.so")
        self.keep.append(plugin)
        self.lib.config_cli_plugin(C.c_void_p(C.addressof(plugin)))

    def export(self):
        fd = os.memfd_create("config-test")
        try:
            self.assertEqual(self.lib.config_state_write(fd), 0)
            data = os.pread(fd, SIZE + 1, 0)
            self.assertEqual(len(data), SIZE)
            return data
        finally:
            os.close(fd)

    def restore(self, data):
        fd = os.memfd_create("config-test")
        try:
            os.write(fd, data)
            os.lseek(fd, 0, 0)
            return self.lib.config_state_read(fd)
        finally:
            os.close(fd)

    def test_repeated_roundtrip_keeps_owned_strings_zoom_and_overrides(self):
        before = bytes(self.state)
        data = self.export()
        for _ in range(3):
            self.assertEqual(self.restore(data), 0)
            self.assertEqual(bytes(self.state), before)
            self.assertEqual(self.u32("frontend_font_pixels").value, 31)
            self.assertEqual(self.u32("frontend_font_base_pixels").value, 23)
            for name, expected in (("config_cli_font", b"CLI Mono:pixelsize=23"),
                                   ("window_title", "窗口 title".encode()),
                                   ("display_name", b"127.0.0.1:123")):
                self.assertEqual(C.c_char_p.in_dll(self.lib, name).value, expected)
            self.assertEqual(data, self.export())
        self.config.write_text("foreground=#123456\nfont=File Mono:pixelsize=17\n")
        self.assertEqual(self.lib.config_reload(), 0)
        self.assertEqual(C.c_char_p.in_dll(self.lib, "config_cli_font").value, b"CLI Mono:pixelsize=23")
        self.assertEqual(self.u32("frontend_foreground").value, 0x123456)
        self.assertEqual(self.lib.config_plugin_count(), 1)

    def test_structural_rejection_leaves_configuration_and_pointers_intact(self):
        valid = self.export()
        self.assertEqual(self.restore(valid), 0)
        before = bytes(self.state)
        for offset, value in ((8, 1), (12, 2), (24, 0), (32, 3), (52, 65), (72, 1),
                              (128 + 1044, 101), (128 + 1140, 129), (128 + 3200, 9)):
            bad = bytearray(valid)
            struct.pack_into("<I", bad, offset, value)
            self.assertLess(self.restore(bad), 0, offset)
            self.assertEqual(bytes(self.state), before)
            self.assertEqual(C.c_char_p.in_dll(self.lib, "window_title").value, "窗口 title".encode())
        self.assertLess(self.restore(valid[:-1]), 0)
        self.assertEqual(bytes(self.state), before)



    def test_empty_count_handoff_preserves_opaque_binding_and_plugin_tails(self):
        self.assertEqual(self.lib.config_parse(b"",0),0)
        self.assertEqual(self.lib.config_commit(),0)
        empty=bytes(self.state)
        data=bytearray(self.export())
        self.assertEqual(struct.unpack_from('<I',data,128+1140)[0],0)
        self.assertEqual(struct.unpack_from('<I',data,128+3200)[0],0)
        for offset,value in ((1152+31,0xa5),(3200-1,0x6c),(3216+19,0x73),(36368-1,0xe1)):
            data[128+offset]=value
        for _ in range(2):
            self.assertEqual(self.restore(data),0)
            self.assertEqual(self.export(),bytes(data))
        before=bytes(self.state)
        invalid=bytearray(data);struct.pack_into('<I',invalid,128+1140,129)
        self.assertLess(self.restore(invalid),0)
        self.assertEqual(bytes(self.state),before)
        self.assertEqual(self.lib.config_parse(b"",0),0)
        self.u32('font_fail').value=1
        self.assertLess(self.lib.config_commit(),0)
        self.assertEqual(bytes(self.state),before)
        self.u32('font_fail').value=0
        self.assertEqual(self.lib.config_commit(),0)
        self.assertEqual(bytes(self.state),empty)

    def test_unused_handoff_bytes_roundtrip_then_clear_on_parse(self):
        # Version 1 accepts opaque bytes beyond the explicit plugin count.
        # Preserve them during handoff without making normal parse dense.
        data=bytearray(self.export())
        opaque_offset=128+3216+7*4144+19
        data[opaque_offset]=0xa5
        self.assertEqual(self.restore(data),0)
        self.assertEqual(self.export(),bytes(data))
        self.assertEqual(bytes(self.state)[opaque_offset-128],0xa5)
        self.assertEqual(self.lib.config_parse(b"",0),0)
        self.assertEqual(self.lib.config_commit(),0)
        self.assertEqual(self.lib.config_plugin_count(),0)
        self.assertEqual(bytes(self.state)[3216:],bytes(36368-3216))

if __name__ == "__main__":
    unittest.main()
