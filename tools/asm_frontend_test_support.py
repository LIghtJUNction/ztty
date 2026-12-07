"""Test-only shared-library adapter; production remains an as/ld static binary."""
from __future__ import annotations
import ctypes as C
import ctypes.util
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DEPS = ROOT / Path(os.environ.get("ZTTY_DEPS_DIR", ".asmr"))
CORE = "terminal text_protocol grapheme reflow".split()
GRAPHICS = "graphics graphics_scene graphics_sixel graphics_event graphics_paint graphics_filter graphics_io graphics_inspect graphics_animation graphics_query graphics_placeholder graphics_checkpoint".split()
TEMP = []

def build(frontend=True, extra=(), overrides=None):
    temp = tempfile.TemporaryDirectory(prefix="ztty-frontend-")
    TEMP.append(temp)
    work = Path(temp.name)
    adapter = work / "adapter.c"
    adapter.write_text(r'''#include <stddef.h>
#include <stdint.h>
extern char **environ;
char **process_env;
__attribute__((constructor))
static void frontend_test_init_environment(void) {
    process_env = environ;
}
void term_present(void) {}
void term_reply(const void *p, size_t n) { (void)p; (void)n; }
''')
    bridge = work / "bridge.s"
    bridge.write_text(r'''.text
.globl test_xkb_key
test_xkb_key:
    push %rbx
    mov %rsi,%rbx
    call xkb_key
    mov %eax,(%rbx)
    mov %edx,4(%rbx)
    mov %ecx,8(%rbx)
    pop %rbx
    ret
.section .note.GNU-stack,"",@progbits
''')
    modules = ["input", "common"] + CORE + GRAPHICS
    if frontend:
        modules += ["raster", "wayland", "x11", "frontend_ui_state", "frontend_ui", "frontend_scene", "frontend_image", "ui", "mcp_json", "shaping"]
    modules += list(extra)
    objects=[]
    for name in modules:
        source = Path(name) if "/" in name or name.endswith(".wip") else ROOT/"src"/(name+".s")
        if overrides and name in overrides:
            source = Path(overrides[name])
        obj=work/(source.stem+".o")
        subprocess.run(["as", "--fatal-warnings", "-I.", "-Iinclude", "-I" + str(DEPS / "include"), str(source), "-o", str(obj)], cwd=ROOT, check=True, capture_output=True)
        objects.append(str(obj))
    output = work / "frontend.so"
    subprocess.run([os.environ.get("CC", "cc"), "-shared", "-fPIC", "-Wl,-Bsymbolic", *objects, str(adapter), str(bridge), "-Wl,--whole-archive", *[str(DEPS / "lib" / ("lib"+n+".a")) for n in ("imagecodecs","compound-text","xkb-lite","sfnt","unicode")], "-Wl,--no-whole-archive", "-o", str(output)], cwd=ROOT, check=True, capture_output=True)
    lib=C.CDLL(str(output))
    lib.test_xkb_key.argtypes=[C.c_uint,C.c_void_p]
    lib.xkb_load.argtypes=[C.c_void_p,C.c_size_t]
    lib.xkb_load.restype=C.c_long
    lib.xkb_update.argtypes=[C.c_uint]*4
    lib.term_init.argtypes=[C.c_uint,C.c_uint]
    lib.term_init.restype=C.c_long
    lib.term_feed.argtypes=[C.c_void_p,C.c_size_t]
    lib.term_resize.argtypes=[C.c_uint,C.c_uint]
    lib.term_resize.restype=C.c_long
    lib.frontend_key.argtypes=[C.c_uint]*4+[C.c_void_p,C.c_size_t]
    lib.frontend_key.restype=C.c_long
    lib.font_open.argtypes=[C.c_char_p,C.c_uint]
    lib.font_open.restype=C.c_long
    lib.font_close.argtypes=[C.c_void_p]
    lib.font_glyph.argtypes=[C.c_void_p,C.c_uint]
    lib.font_glyph.restype=C.c_uint
    lib.font_glyph_variant.argtypes=[C.c_void_p,C.c_uint,C.c_uint]
    lib.font_glyph_variant.restype=C.c_uint
    lib.font_raster_color.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_uint,C.c_uint]
    lib.font_raster_color.restype=C.c_long
    lib.font_advance.argtypes=[C.c_void_p,C.c_uint]
    lib.font_advance.restype=C.c_long
    lib.font_raster.argtypes=[C.c_void_p,C.c_uint,C.c_uint,C.c_uint]
    lib.font_raster.restype=C.c_long
    lib.font_metrics.argtypes=[C.c_void_p,C.c_uint,C.c_void_p]
    if frontend:
        lib.frontend_font_config.argtypes=[C.c_char_p]
        lib.frontend_font_config.restype=C.c_long
        lib.frontend_paint.argtypes=[C.c_void_p]
        lib.wayland_open.argtypes=[C.c_char_p]*3
        lib.wayland_open.restype=C.c_long
        lib.wayland_handle.restype=C.c_long
        lib.wayland_render.restype=C.c_long
        for backend in ("wayland", "x11"):
            get=getattr(lib, backend+"_clipboard_get")
            get.argtypes=[C.c_uint,C.c_uint64];get.restype=C.c_long
            set_=getattr(lib, backend+"_clipboard_set")
            set_.argtypes=[C.c_uint,C.c_void_p,C.c_size_t];set_.restype=C.c_long
            cancel=getattr(lib, backend+"_clipboard_cancel")
            cancel.argtypes=[C.c_uint64];cancel.restype=C.c_long
    return lib

def var(lib,name,value=None):
    obj=C.c_int.in_dll(lib,name)
    if value is not None:obj.value=value
    return obj.value

class XkbReference:
    class Names(C.Structure):
        _fields_=[(x,C.c_char_p) for x in ("rules","model","layout","variant","options")]
    def __init__(self,layout="us",variant=None,options=None):
        self.lib=C.CDLL(os.environ.get("ZTTY_TEST_XKBCOMMON") or ctypes.util.find_library("xkbcommon") or "libxkbcommon.so.0")
        self.lib.xkb_keysym_to_upper.argtypes=[C.c_uint]
        self.lib.xkb_keysym_to_upper.restype=C.c_uint
        if (self.lib.xkb_keysym_to_upper(0xdf)!=0x1001e9e or
                self.lib.xkb_keysym_to_upper(0x100017f)!=0x53):
            raise RuntimeError("The exact XKB oracle requires released libxkbcommon 1.13.2 case mappings; set ZTTY_TEST_XKBCOMMON to the test-only library path")
        for name,args,result in [
          ("xkb_context_new",[C.c_int],C.c_void_p),
          ("xkb_keymap_new_from_names",[C.c_void_p,C.c_void_p,C.c_int],C.c_void_p),
          ("xkb_keymap_get_as_string",[C.c_void_p,C.c_int],C.c_void_p),
          ("xkb_state_new",[C.c_void_p],C.c_void_p),
          ("xkb_state_update_mask",[C.c_void_p]+[C.c_uint]*6,C.c_uint),
          ("xkb_state_key_get_one_sym",[C.c_void_p,C.c_uint],C.c_uint),
          ("xkb_keymap_key_repeats",[C.c_void_p,C.c_uint],C.c_int),
          ("xkb_state_unref",[C.c_void_p],None),
          ("xkb_keymap_unref",[C.c_void_p],None),
          ("xkb_context_unref",[C.c_void_p],None),
        ]:
            f=getattr(self.lib,name);f.argtypes=args;f.restype=result
        self.context=self.lib.xkb_context_new(0)
        names=self.Names(None,None,layout.encode(),variant.encode() if variant else None,options.encode() if options else None)
        self.keymap=self.lib.xkb_keymap_new_from_names(self.context,C.byref(names),0)
        if not self.keymap:raise RuntimeError("reference XKB keymap creation failed")
        self.state=self.lib.xkb_state_new(self.keymap)
        raw=self.lib.xkb_keymap_get_as_string(self.keymap,1)
        self.text=C.string_at(raw)+b"\0"
        libc=C.CDLL(None);libc.free.argtypes=[C.c_void_p];libc.free(raw)
    def close(self):
        self.lib.xkb_state_unref(self.state)
        self.lib.xkb_keymap_unref(self.keymap)
        self.lib.xkb_context_unref(self.context)
