#!/usr/bin/env python3
"""Real assembly workspace forest and native multi-PTY integration checks."""
from __future__ import annotations
import argparse
import copy
import ctypes as C
import errno
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
PANE_SIZE = 640
NODES_OFFSET = 64
TABS_OFFSET = 64 + 127 * 24
PANES_OFFSET = TABS_OFFSET + 32 * 4
STATE_SIZE = PANES_OFFSET + 64 * PANE_SIZE
HARNESS = r"""
.globl _start
.text
_start:
 call workspace_tree_reset
1:
 xor %eax,%eax
 xor %edi,%edi
 lea input(%rip),%rsi
 mov $24,%edx
2:
 syscall
 test %rax,%rax
 jle 9f
 add %rax,%rsi
 sub %rax,%rdx
 jnz 2b
 mov input+4(%rip),%edi
 mov input+8(%rip),%esi
 mov input+12(%rip),%edx
 mov input(%rip),%eax
 cmp $1,%eax
 je 11f
 cmp $2,%eax
 je 12f
 cmp $3,%eax
 je 13f
 cmp $4,%eax
 je 14f
 cmp $5,%eax
 je 15f
 cmp $6,%eax
 je 16f
 cmp $7,%eax
 je 17f
 cmp $8,%eax
 je 18f
 cmp $9,%eax
 je 19f
 call workspace_tree_reset
 xor %eax,%eax
 jmp 3f
11: call workspace_tree_add
 jmp 3f
12: call workspace_tree_remove
 jmp 3f
13: call workspace_tree_focus
 jmp 3f
14: call workspace_tree_tab
 jmp 3f
15: call workspace_tree_cycle
 jmp 3f
16: call workspace_tree_adjust
 jmp 3f
17: call workspace_tree_place
 xor %eax,%eax
 jmp 3f
18: xorl $1,session_workspace_model+12(%rip)
 xor %eax,%eax
 jmp 3f
19: call workspace_tree_direction
3:
 mov %eax,result(%rip)
 lea result(%rip),%rsi
 mov $4,%edx
 call emit
 lea session_workspace_model(%rip),%rsi
 mov $44200,%edx
 call emit
 jmp 1b
9:
 mov $60,%eax
 xor %edi,%edi
 syscall
emit:
 mov $1,%eax
 mov $1,%edi
 syscall
 test %rax,%rax
 jle 9b
 add %rax,%rsi
 sub %rax,%rdx
 jne emit
 ret
.bss
input: .skip 24
result: .skip 4
.section .note.GNU-stack,"",@progbits
"""

class Tree:
    def __init__(self):
        self.tabs = []
        self.active = 0
        self.focus = -1
        self.maximized = False
        self.width = self.height = self.bar = 0
        self.rects = {}

    @staticmethod
    def leaves(node):
        if isinstance(node, int):
            return [node]
        return Tree.leaves(node[2]) + Tree.leaves(node[3])

    @staticmethod
    def replace(node, target, replacement):
        if isinstance(node, int):
            return replacement if node == target else node
        return [node[0], node[1], Tree.replace(node[2], target, replacement),
                Tree.replace(node[3], target, replacement)]

    def panes(self):
        return [p for t in self.tabs for p in self.leaves(t)]

    def run(self, operation):
        op, a, b, c, _, _ = operation
        if op == 0:
            self.__init__()
        elif op == 1:
            if not 0 <= a < 64 or not 1 <= b <= 3 or a in self.panes():
                return -22
            if len(self.panes()) == 64 or ((b == 1 or not self.tabs) and len(self.tabs) == 32):
                return -28
            if b == 1 or not self.tabs:
                self.tabs.append(a)
                self.active = len(self.tabs) - 1
            else:
                self.tabs[self.active] = self.replace(self.tabs[self.active], self.focus, [b-1, 500, self.focus, a])
            self.focus, self.maximized = a, False
        elif op == 2:
            if a not in self.panes():
                return -22
            def remove(node):
                if isinstance(node, int):
                    return None if node == a else node
                x, y = remove(node[2]), remove(node[3])
                return y if x is None else x if y is None else [node[0], node[1], x, y]
            index = next(i for i, t in enumerate(self.tabs) if a in self.leaves(t))
            node = remove(self.tabs[index])
            if node is None:
                self.tabs.pop(index)
                if index < self.active:
                    self.active -= 1
            else:
                self.tabs[index] = node
            self.active = min(self.active, max(len(self.tabs)-1, 0))
            if self.focus == a:
                self.focus = self.leaves(self.tabs[self.active])[0] if self.tabs else -1
            self.maximized = False
        elif op == 3:
            if a not in self.panes():
                return -22
            self.active = next(i for i,t in enumerate(self.tabs) if a in self.leaves(t))
            self.focus = a
        elif op == 4 and self.tabs:
            self.active = (self.active+a) % len(self.tabs)
            self.focus = self.leaves(self.tabs[self.active])[0]
            self.maximized = False
        elif op == 5 and self.tabs:
            panes = self.leaves(self.tabs[self.active])
            other = panes[(panes.index(self.focus)+a) % len(panes)]
            if b:
                self.tabs[self.active] = self.replace(self.tabs[self.active], self.focus, -2)
                self.tabs[self.active] = self.replace(self.tabs[self.active], other, self.focus)
                self.tabs[self.active] = self.replace(self.tabs[self.active], -2, other)
            else:
                self.focus = other
        elif op == 6 and self.tabs:
            def adjust(node):
                if isinstance(node, int):
                    return False
                if adjust(node[2]) or adjust(node[3]):
                    return True
                if self.focus in self.leaves(node):
                    node[1] = max(100, min(900, node[1]+(a if self.focus in self.leaves(node[2]) else -a)))
                    return True
                return False
            adjust(self.tabs[self.active])
        elif op == 7:
            self.width, self.height, self.bar = a, b, c
            self.rects = {}
            def place(node, x, y, w, h):
                if isinstance(node, int):
                    self.rects[node] = (x,y,w,h)
                    return
                extent = w if node[0] == 1 else h
                gap = 2 if extent >= 4 else 0
                avail = max(extent-gap, 2)
                first = max(1, min(avail-1, avail*node[1]//1000))
                if node[0] == 1:
                    place(node[2],x,y,first,h)
                    place(node[3],x+first+gap,y,avail-first,h)
                else:
                    place(node[2],x,y,w,first)
                    place(node[3],x,y+first+gap,w,avail-first)
            if self.tabs:
                place(self.focus if self.maximized else self.tabs[self.active],0,c,max(a,1),max(b-c,1))
        elif op == 8:
            self.maximized = not self.maximized
        return 0

class WorkspaceTreeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="ztty-workspace-tree-")
        path = Path(cls.temporary.name)
        (path / "harness.s").write_text(HARNESS)
        for source, output in [(ROOT / "src/session_workspace_tree.s", path / "tree.o"), (path / "harness.s", path / "harness.o")]:
            subprocess.run(["as","--fatal-warnings","-I",str(ROOT / "include"),"-o",str(output),str(source)],check=True)
        cls.binary = path / "tree"
        subprocess.run(["ld","-z","noexecstack","-o",str(cls.binary),str(path/"harness.o"),str(path/"tree.o")],check=True)

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def check_operations(self, operations):
        operations = [tuple(o)+(0,)*(6-len(o)) for o in operations]
        result = subprocess.run([str(self.binary)],input=b"".join(struct.pack("<6i",*o) for o in operations),capture_output=True,timeout=10,check=True)
        self.assertEqual(len(result.stdout),len(operations)*(STATE_SIZE+4))
        reference = Tree()
        for step, op in enumerate(operations):
            block = result.stdout[step*(STATE_SIZE+4):(step+1)*(STATE_SIZE+4)]
            actual = struct.unpack_from("<i",block)[0]
            expected = reference.run(op)
            self.assertEqual(actual,expected,(step,op))
            data = block[4:]
            count, active, focus, maximum = struct.unpack_from("<4i",data)
            self.assertEqual((count,active,focus,bool(maximum)),(len(reference.tabs),reference.active,reference.focus,reference.maximized),(step,op))
            self.assertEqual(struct.unpack_from("<i",data,32)[0],len(reference.panes()),(step,op))
            seen_nodes = set()
            def node(index,parent=-1):
                self.assertTrue(0 <= index < 127,(step,index))
                self.assertNotIn(index,seen_nodes,(step,index))
                seen_nodes.add(index)
                kind,first,second,actual_parent,pane,ratio = struct.unpack_from("<6i",data,NODES_OFFSET+index*24)
                self.assertEqual(actual_parent,parent,(step,index))
                if kind == 0:
                    self.assertEqual(struct.unpack_from("<i",data,PANES_OFFSET+pane*PANE_SIZE+272)[0],index)
                    return pane
                self.assertIn(kind,(1,2))
                self.assertTrue(100 <= ratio <= 900)
                return [kind,ratio,node(first,index),node(second,index)]
            forest = [node(struct.unpack_from("<i",data,TABS_OFFSET+i*4)[0]) for i in range(count)]
            self.assertEqual(forest,reference.tabs,(step,op))
            allocated = {i for i in range(127) if struct.unpack_from("<i",data,NODES_OFFSET+i*24)[0] != -1}
            self.assertEqual(allocated,seen_nodes,(step,op))
            if op[0] == 7:
                visible = {}
                for i in range(64):
                    start = PANES_OFFSET+i*PANE_SIZE
                    if struct.unpack_from("<i",data,start+252)[0]:
                        visible[i] = struct.unpack_from("<4i",data,start+256)
                self.assertEqual(visible,reference.rects,(step,op))

    def test_nested_geometry_swap_remove_and_tab_navigation(self):
        self.check_operations([(1,0,1),(1,1,2),(3,0),(1,2,3),(6,100),(7,1000,600,24),
                               (5,1,1),(7,1000,600,24),(1,3,1),(1,4,3),(4,-1),(5,-1,0),
                               (8,),(7,3,2,0),(8,),(2,0),(2,1),(2,2),(2,3),(2,4)])

    def test_capacity_failures_leave_the_forest_unchanged(self):
        self.check_operations([(1,i,1) for i in range(32)]+[(1,32,1),(1,0,2),(3,99),(2,99),
                               (0,)]+[(1,i,2) for i in range(64)]+[(1,64,2),(1,63,3),(7,1600,900,0)]+
                               [(2,i) for i in range(64)])

    def test_direction_uses_geometry_and_does_not_wrap_at_an_edge(self):
        operations=[(1,0,1),(1,1,2),(3,0),(1,2,3),(7,800,600,0),(3,0),
                    (9,1),(9,3),(9,0),(9,2),(9,2),(9,0)]
        expected=[0,1,0,2,2,0,1,2,2,0,0,0]
        wire=b''.join(struct.pack('<6i',*(tuple(op)+(0,)*(6-len(op)))) for op in operations)
        result=subprocess.run([str(self.binary)],input=wire,capture_output=True,timeout=5,check=True)
        actual=[struct.unpack_from('<i',result.stdout,i*(STATE_SIZE+4)+12)[0] for i in range(len(operations))]
        self.assertEqual(actual,expected)

    def test_random_operations_match_independent_reference(self):
        rng = random.Random(20261206)
        reference = Tree()
        operations = []
        for _ in range(600):
            op = rng.choice([1,1,2,3,4,5,6,7,8])
            if op in (1,2,3):
                operation = (op,rng.randrange(64),rng.randrange(1,4))
            elif op == 4:
                operation = (op,rng.choice([-1,1]))
            elif op == 5:
                operation = (op,rng.choice([-1,1]),rng.randrange(2))
            elif op == 6:
                operation = (op,rng.randrange(-1000,1001))
            elif op == 7:
                operation = (op,rng.randrange(1,3000),rng.randrange(1,2000),0)
            else:
                operation = (op,)
            operations.append(operation)
        self.check_operations(operations)


# Run the production cache-copy routine against real memfds. Only its
# copy_file_range syscall is wrapped, to exercise partial/error returns.
CACHE_BRIDGE = r"""
.text
.globl test_cache_init,test_cache_state
test_cache_init:
 movq $0,test_cache_forgets(%rip)
 mov %edi,session_workspace_panes+P_CACHEFD(%rip)
 mov %esi,session_workspace_panes+P_CACHEBYTES(%rip)
 mov %rdx,session_workspace_cache_bytes(%rip)
 movl $0,session_workspace_panes+P_DIRTY(%rip)
 ret
test_cache_state:
 movslq session_workspace_panes+P_CACHEFD(%rip),%rax
 mov %rax,(%rdi)
 mov session_workspace_panes+P_CACHEBYTES(%rip),%eax
 mov %rax,8(%rdi)
 mov session_workspace_cache_bytes(%rip),%rax
 mov %rax,16(%rdi)
 mov session_workspace_panes+P_DIRTY(%rip),%eax
 mov %rax,24(%rdi)
 ret
session_workspace_model_forget:
 incq test_cache_forgets(%rip)
 ret
test_copy_syscall:
 mov %r10,%rcx
 jmp test_copy_file_range
.section .rodata
.Lws_frame_name: .asciz "ztty-pane-frame"
.bss
.balign 16
session_workspace_model: .skip W_SIZE
session_workspace_panes: .skip P_SIZE
session_workspace_cache_bytes: .skip 8
.Lws_stat: .skip 144
.Lws_copy_left: .skip 8
.globl test_cache_forgets
test_cache_forgets: .skip 8
.globl test_cache_buffer
test_cache_buffer:
.Lws_copy_buffer: .skip 65536
.section .note.GNU-stack,"",@progbits
"""
CACHE_ADAPTER = r"""
#define _GNU_SOURCE
#include <errno.h>
#include <stddef.h>
#include <sys/syscall.h>
#include <unistd.h>
long test_calls, test_copies, test_eintr, test_fault_after = -1;
long test_fault, test_limit, test_destination = -1;
long test_copy_file_range(int src, void *in, int dst, void *out,
                          size_t count, unsigned flags) {
    ++test_calls;
    test_destination = dst;
    if (test_eintr) { --test_eintr; return -EINTR; }
    if (test_fault_after >= 0 && test_copies >= test_fault_after)
        return test_fault;
    if (test_limit > 0 && count > (size_t)test_limit) count = test_limit;
    long result = syscall(SYS_copy_file_range, src, in, dst, out, count, flags);
    if (result > 0) ++test_copies;
    return result < 0 ? -errno : result;
}
"""


class WorkspaceFrameCacheTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-workspace-cache-")
        cls.addClassCleanup(cls.temp.cleanup)
        directory = Path(cls.temp.name)
        source = (ROOT / "src/session_workspace.s").read_text()
        start = source.index("session_workspace_store_frame:\n")
        stop = source.index("\nsession_workspace_refresh:", start)
        body = source[start:stop]
        syscall = "    mov $326,%eax\n    syscall\n"
        if body.count(syscall) != 1:
            raise AssertionError("expected one cache copy_file_range syscall")
        body = body.replace(syscall, "    mov $326,%eax\n    call test_copy_syscall\n")
        common = (ROOT / "src/common.s").read_text()
        start = common.index("write_all:\n")
        stop = common.index(".size write_all,", start)
        harness = directory / "cache.s"
        harness.write_text('.include "session_workspace.inc"\n.text\n'
                           '.globl session_workspace_store_frame\n' + body +
                           common[start:stop] + CACHE_BRIDGE)
        adapter = directory / "adapter.c"
        adapter.write_text(CACHE_ADAPTER)
        shared = directory / "cache.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic",
                        "-Wa,--fatal-warnings,-I" + str(ROOT / "include"),
                        str(harness), str(adapter), "-o", str(shared)], check=True)
        cls.lib = C.CDLL(str(shared))
        cls.lib.session_workspace_store_frame.argtypes = [C.c_int]
        cls.lib.session_workspace_store_frame.restype = C.c_int
        cls.lib.test_cache_init.argtypes = [C.c_int, C.c_uint, C.c_ulonglong]
        cls.lib.test_cache_state.argtypes = [C.POINTER(C.c_longlong)]
        cls.buffer = (C.c_ubyte * 65536).in_dll(cls.lib, "test_cache_buffer")
        cls.payload = bytes(range(256)) * 1024 + b"last-frame-byte"

    def value(self, name, value=None):
        cell = C.c_long.in_dll(self.lib, "test_" + name)
        if value is not None:
            cell.value = value
        return cell.value

    def close_fds(self):
        for fd in self.fds:
            try:
                os.close(fd)
            except OSError as error:
                if error.errno != errno.EBADF:
                    raise
        self.fds.clear()

    def prepare(self):
        self.close_fds()
        self.old = os.memfd_create("old-cache", os.MFD_CLOEXEC)
        self.source = os.memfd_create("worker-frame", os.MFD_CLOEXEC)
        self.fds.update((self.old, self.source))
        self.old_bytes = b"previous complete pane frame"
        os.write(self.old, self.old_bytes)
        os.write(self.source, self.payload)
        os.lseek(self.source, 17, os.SEEK_SET)
        self.lib.test_cache_init(self.old, len(self.old_bytes), len(self.old_bytes) + 987)
        for name, value in (("calls", 0), ("copies", 0), ("eintr", 0),
                            ("fault_after", -1), ("fault", 0), ("limit", 0),
                            ("destination", -1)):
            self.value(name, value)
        C.memset(C.addressof(self.buffer), 0xa5, len(self.buffer))

    def setUp(self):
        self.fds = set()
        self.addCleanup(self.close_fds)
        self.prepare()

    def state(self):
        result = (C.c_longlong * 4)()
        self.lib.test_cache_state(result)
        return tuple(result)

    def check_success(self):
        self.assertEqual(self.lib.session_workspace_store_frame(self.source), 0)
        self.assertEqual(self.value("cache_forgets"), 1)
        fd, size, total, dirty = self.state()
        self.fds.add(fd)
        self.assertNotEqual(fd, self.old)
        self.assertEqual((size, total, dirty), (len(self.payload), len(self.payload) + 987, 1))
        self.assertEqual(os.pread(fd, size + 1, 0), self.payload)
        self.assertEqual(os.lseek(self.source, 0, os.SEEK_CUR), size)
        self.assertEqual(os.lseek(fd, 0, os.SEEK_CUR), size)
        with self.assertRaises(OSError) as closed:
            os.fstat(self.old)
        self.assertEqual(closed.exception.errno, errno.EBADF)

    def test_real_copy_preserves_bytes_offsets_and_skips_user_buffer(self):
        self.check_success()
        self.assertGreater(self.value("calls"), 0)
        if self.value("copies"):
            self.assertEqual(bytes(self.buffer), b"\xa5" * len(self.buffer))

    def test_unsupported_and_zero_use_the_existing_copy_loop(self):
        for fault in (0, -errno.ENOSYS, -errno.EOPNOTSUPP, -errno.EXDEV, -errno.EINVAL):
            with self.subTest(fault=fault):
                self.prepare()
                self.value("fault_after", 0)
                self.value("fault", fault)
                self.check_success()
                self.assertEqual(self.value("calls"), 1)
                self.assertNotEqual(bytes(self.buffer), b"\xa5" * len(self.buffer))

    def test_short_copy_eintr_and_fallback_continue_current_offsets(self):
        self.value("limit", 8193)
        self.value("eintr", 1)
        self.check_success()
        if not self.value("copies"):
            self.skipTest("kernel does not support memfd copy_file_range")
        self.assertGreater(self.value("copies"), 1)
        self.assertEqual(self.value("calls"), self.value("copies") + 1)
        self.assertEqual(bytes(self.buffer), b"\xa5" * len(self.buffer))
        for fault in (0, -errno.ENOSYS, -errno.EOPNOTSUPP, -errno.EXDEV, -errno.EINVAL):
            with self.subTest(fault=fault):
                self.prepare()
                self.value("limit", 8193)
                self.value("eintr", 1)
                self.value("fault_after", 1)
                self.value("fault", fault)
                self.check_success()
                self.assertEqual((self.value("copies"), self.value("calls")), (1, 3))

    def test_failed_copy_keeps_old_frame_and_closes_unpublished_fd(self):
        for prefix in (False, True):
            with self.subTest(partial=prefix):
                self.prepare()
                self.value("limit", 8193)
                self.value("fault_after", int(prefix))
                self.value("fault", -errno.EIO)
                result = self.lib.session_workspace_store_frame(self.source)
                if prefix and not self.value("copies"):
                    # An older kernel took the verified read/write fallback.
                    self.fds.add(self.state()[0])
                    self.assertEqual(result, 0)
                    continue
                self.assertEqual(result, -errno.EIO)
                self.assertEqual(self.value("cache_forgets"), 1)
                self.assertEqual(self.state(), (self.old, len(self.old_bytes),
                                               len(self.old_bytes) + 987, 0))
                self.assertEqual(os.pread(self.old, 1024, 0), self.old_bytes)
                self.assertEqual(os.lseek(self.source, 0, os.SEEK_CUR), 8193 if prefix else 0)
                with self.assertRaises(OSError) as closed:
                    os.fstat(self.value("destination"))
                self.assertEqual(closed.exception.errno, errno.EBADF)

# Real terminal imports plus the production workspace load/store/import path.
# Only worker IPC and graphics payload validation are test adapters; the text
# checkpoint parser, commits, model mutation and immutable memfd copies are real.
MODEL_CACHE_ADAPTER = r"""
#define _GNU_SOURCE
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
unsigned test_text_imports, test_graphics_imports, test_graphics_fail;
uint64_t gfx_revision, test_graphics_marker;
long test_graphics_position;
void term_reply(const unsigned char *p, size_t n) {(void)p;(void)n;}
void term_present(void) {}
void term_graphics_begin(unsigned kind) {(void)kind;}
void term_graphics_data(const unsigned char *p,size_t n) {(void)p;(void)n;}
void term_graphics_end(unsigned cancelled) {(void)cancelled;}
void term_graphics_event(unsigned kind,unsigned a,unsigned b,int c) {
    (void)kind;(void)a;(void)b;(void)c;
}
long graphics_checkpoint_write(int fd) {
    uint64_t value=0x5343494850415247ULL;
    return write(fd,&value,8)==8 ? 0 : -5;
}
long graphics_checkpoint_read(int fd) {
    uint64_t value=0;
    return read(fd,&value,8)==8 && value==0x5343494850415247ULL ? 0 : -5;
}
long graphics_frame_read(int fd) {
    ++test_graphics_imports;
    test_graphics_position=lseek(fd,0,SEEK_CUR);
    if(test_graphics_fail)return -5;
    uint64_t value=0;
    if(read(fd,&value,8)!=8 || value!=test_graphics_marker)return -5;
    ++gfx_revision;
    return 0;
}
long __real_term_frame_import(int fd);
long __wrap_term_frame_import(int fd) {
    ++test_text_imports;
    return __real_term_frame_import(fd);
}
long session_open_proc_fd(int pid,int fd,unsigned flags) {
    char path[64];
    snprintf(path,sizeof path,"/proc/%d/fd/%d",pid,fd);
    int result=open(path,flags|O_CLOEXEC);
    return result<0 ? -errno : result;
}
"""
MODEL_CACHE_BRIDGE = r"""
.text
.globl session_view_lock,session_view_unlock,session_request
session_view_lock:
 xor %eax,%eax
 ret
session_view_unlock:
 ret
session_request:
 mov test_worker_revision(%rip),%rax
 mov %rax,S_ARG0(%rdi)
 xor %eax,%eax
 ret
.section .rodata
.Lws_frame_name: .asciz "ztty-pane-frame"
.Lws_context_qwords: .byte 0,8,16,52,60,84,100,112,120,128,160,176,184,232,255
.bss
.balign 16
.globl session_workspace_model,session_workspace_panes
.globl session_workspace_cache_bytes,session_view_state,test_worker_revision,test_slot
session_workspace_model: .skip W_SIZE
session_workspace_panes: .skip WORKSPACE_PANES*P_SIZE
session_workspace_cache_bytes: .skip 8
session_view_state: .skip V_SIZE
test_slot: .skip S_SCREEN
test_worker_revision: .skip 8
.Lws_inputs: .skip WORKSPACE_PANES*VIEW_INPUT_CAPACITY
session_view_input: .skip VIEW_INPUT_CAPACITY
frontend_read_only: .skip 4
frontend_context_id: .skip 8
frontend_owner_epoch: .skip 8
.Lws_stat: .skip 144
.Lws_copy_left: .skip 8
.Lws_copy_buffer: .skip 65536
.Lvf_revision: .skip 8
.section .note.GNU-stack,"",@progbits
"""


class WorkspaceTextModelCacheTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-workspace-model-")
        cls.addClassCleanup(cls.temp.cleanup)
        directory = Path(cls.temp.name)
        workspace = (ROOT / "src/session_workspace.s").read_text()
        pieces = []
        for start, end in (("session_workspace_load:\n", "\n# edi=pane index"),
                           ("session_workspace_store_frame:\n", "\nsession_workspace_refresh:"),
                           ("session_workspace_import:\n", "\n# Paint dirty panes"),
                           ("# Process-local ownership;", "\n.section .note.GNU-stack")):
            begin = workspace.index(start)
            pieces.append(workspace[begin:workspace.index(end, begin)])
        connect = (ROOT / "src/session_view_connect.s").read_text()
        begin = connect.index("session_view_frame:\n")
        pieces.insert(3, connect[begin:connect.index("\nsession_open_proc_fd:", begin)])
        common = (ROOT / "src/common.s").read_text()
        begin = common.index("write_all:\n")
        pieces.insert(4, common[begin:common.index(".size write_all,", begin)])
        # The final slice retains the production hot BSS scope's .popsection.
        # Restore its matching opening declaration, outside the selected slice.
        pieces[-1] = '.pushsection .bss.hot_extra,"aw",@nobits\n' + pieces[-1]
        harness = directory / "workspace.s"
        harness.write_text('.include "session.inc"\n.include "session_view.inc"\n'
                           '.include "session_workspace.inc"\n.text\n'
                           '.globl session_workspace_load,session_workspace_store_frame\n'
                           '.globl session_workspace_import,session_view_frame\n'
                           '.globl session_workspace_model_forget,session_workspace_model_bind\n' +
                           "\n".join(pieces) + "\n" + MODEL_CACHE_BRIDGE)
        adapter = directory / "adapter.c"
        adapter.write_text(MODEL_CACHE_ADAPTER)
        sources = [ROOT / "src" / (name + ".s") for name in
                   ("terminal", "text_protocol", "grapheme", "reflow", "checkpoint", "theme")]
        shared = directory / "workspace.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic,--wrap=term_frame_import",
                        "-Wa,--fatal-warnings,-I" + str(ROOT / "include"),
                        *map(str, sources), str(harness), str(adapter), "-o", str(shared)], check=True)
        cls.lib = C.CDLL(str(shared))
        for name in ("term_checkpoint_export", "term_checkpoint_import", "term_frame_export",
                     "session_workspace_store_frame", "session_workspace_load"):
            getattr(cls.lib, name).argtypes = [C.c_int]
            getattr(cls.lib, name).restype = C.c_long
        cls.lib.term_feed.argtypes = [C.c_void_p, C.c_size_t]
        cls.lib.term_row.argtypes = [C.c_int]
        cls.lib.term_row.restype = C.c_void_p
        cls.lib.term_apply_theme.argtypes = [C.c_uint, C.c_uint, C.c_void_p]
        cls.lib.session_workspace_model_bind.argtypes = [C.c_longlong]
        cls.model = (C.c_ubyte * 64).in_dll(cls.lib, "session_workspace_model")
        cls.panes = (C.c_ubyte * (PANE_SIZE * 64)).in_dll(cls.lib, "session_workspace_panes")
        cls.view = (C.c_ubyte * 240).in_dll(cls.lib, "session_view_state")
        cls.slot = (C.c_ubyte * 8192).in_dll(cls.lib, "test_slot")
        cls.constants = {}
        for line in (ROOT / "include/session.inc").read_text().splitlines():
            if line.startswith(".equ S_"):
                key, value = line[5:].split(",", 1)
                try:
                    cls.constants[key] = int(value.strip(), 0)
                except ValueError:
                    pass

    def value(self, name, typ=C.c_uint, value=None):
        field = typ.in_dll(self.lib, name)
        if value is not None:
            field.value = value
        return field.value

    def setUp(self):
        self.fds = set()
        self.addCleanup(self.close_fds)
        self.lib.session_workspace_model_forget()
        for array in (self.model, self.panes, self.view, self.slot):
            C.memset(C.addressof(array), 0, C.sizeof(array))
        struct.pack_into("<I", self.model, 28, 1)  # W_ENABLED
        self.value("session_workspace_cache_bytes", C.c_ulonglong, 0)
        self.value("test_graphics_marker", C.c_ulonglong, 0x1234abcd5678ef90)
        for name in ("test_text_imports", "test_graphics_imports", "test_graphics_fail"):
            self.value(name, value=0)
        self.assertEqual(self.lib.term_init(20, 4), 0)

    def close_fds(self):
        for fd in self.fds:
            try:
                os.close(fd)
            except OSError as error:
                if error.errno != errno.EBADF:
                    raise

    def file(self, data):
        fd = os.memfd_create("workspace-test-frame", os.MFD_CLOEXEC)
        self.fds.add(fd)
        os.write(fd, data)
        os.lseek(fd, 0, os.SEEK_SET)
        return fd

    def snapshot(self, text, full=False):
        self.assertEqual(self.lib.term_init(20, 4), 0)
        data = text.encode()
        self.lib.term_feed(data, len(data))
        with tempfile.TemporaryFile() as file:
            function = self.lib.term_checkpoint_export if full else self.lib.term_frame_export
            self.assertEqual(function(file.fileno()), 0)
            text_end = os.lseek(file.fileno(), 0, os.SEEK_CUR)
            payload = os.pread(file.fileno(), text_end, 0)
        if full:
            return payload
        return payload + struct.pack("<Q", self.value("test_graphics_marker", C.c_ulonglong)), text_end

    def pane(self, index, payload, identity=10, attachment=100, revision=7, fd=None):
        fd = self.file(payload) if fd is None else fd
        offset = PANE_SIZE * index
        struct.pack_into("<Q", self.panes, offset, C.addressof(self.slot))
        struct.pack_into("<Q", self.panes, offset + 8, identity)
        struct.pack_into("<I", self.panes, offset + 104, 1)
        struct.pack_into("<Q", self.panes, offset + 112, revision)
        struct.pack_into("<Q", self.panes, offset + 160, attachment)
        struct.pack_into("<iI", self.panes, offset + 240, fd, len(payload))
        struct.pack_into("<I", self.panes, offset + 280, 1)
        return fd

    def load(self, index):
        self.assertEqual(self.lib.session_workspace_load(index), 0)

    def import_model(self, expected_imports, text):
        self.assertEqual(self.lib.session_workspace_import(), 0)
        self.assertEqual(self.value("test_text_imports"), expected_imports)
        self.assertEqual(C.c_uint.from_address(self.lib.term_row(0)).value, ord(text[0]))

    def test_repeat_reuses_text_and_restores_dirty_but_reads_graphics(self):
        payload, text_end = self.snapshot("A\u0301中👩🏽‍💻")
        fd = self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        storage = self.value("term_storage", C.c_void_p)
        generation = self.value("term_model_generation", C.c_ulonglong)
        dirty = (C.c_ubyte * 256).in_dll(self.lib, "term_dirty")
        C.memset(C.addressof(dirty), 0, 256)
        os.lseek(fd, 3, os.SEEK_SET)
        self.import_model(1, "A")
        self.assertEqual(self.value("term_storage", C.c_void_p), storage)
        self.assertEqual(self.value("term_model_generation", C.c_ulonglong), generation)
        self.assertEqual(bytes(dirty[:4]), b"\1" * 4)
        self.assertEqual(self.value("test_graphics_imports"), 2)
        self.assertEqual(self.value("test_graphics_position", C.c_long), text_end)
        self.assertEqual(os.lseek(fd, 0, os.SEEK_CUR), len(payload))

    def test_load_context_alone_does_not_replace_model(self):
        first, _ = self.snapshot("A")
        second, _ = self.snapshot("B")
        self.pane(0, first)
        self.pane(1, second, identity=11, attachment=101)
        self.load(0)
        self.import_model(1, "A")
        self.load(1)
        self.load(0)
        self.import_model(1, "A")
        self.load(1)
        self.import_model(2, "B")
        self.load(0)
        self.import_model(3, "A")

    def test_identity_revision_and_attachment_are_part_of_hit(self):
        payload, _ = self.snapshot("A")
        self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        count = 1
        for offset in (8, 160, 112):
            value, = struct.unpack_from("<Q", self.view, offset)
            struct.pack_into("<Q", self.view, offset, value + 1)
            count += 1
            self.import_model(count, "A")
            self.import_model(count, "A")

    def test_replacement_and_fd_reuse_with_same_revision_reimports(self):
        first, _ = self.snapshot("A")
        second, _ = self.snapshot("B")
        old = self.pane(0, first)
        self.value("session_workspace_cache_bytes", C.c_ulonglong, len(first))
        sources = [self.file(first), self.file(second)]
        self.load(0)
        self.import_model(1, "A")
        cache_fds = []
        for index in range(6):
            self.assertEqual(self.lib.session_workspace_store_frame(sources[index % 2]), 0)
            fd, = struct.unpack_from("<i", self.panes, 240)
            self.fds.add(fd)
            cache_fds.append(fd)
            self.import_model(index + 2, "AB"[index % 2])
        self.assertLess(len(set(cache_fds)), len(cache_fds))
        self.assertIn(old, cache_fds)

    def test_failed_store_keeps_cache_but_forgets_current_binding(self):
        payload, _ = self.snapshot("A")
        fd = self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        self.assertEqual(self.lib.session_workspace_store_frame(-1), -errno.EBADF)
        self.assertEqual(struct.unpack_from("<i", self.panes, 240)[0], fd)
        self.assertEqual(os.pread(fd, len(payload), 0), payload)
        self.import_model(2, "A")

    def test_graphics_failure_forgets_successful_text_and_hit(self):
        payload, _ = self.snapshot("A")
        self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        self.value("test_graphics_fail", value=1)
        self.assertEqual(self.lib.session_workspace_import(), -5)
        self.assertEqual(self.value("test_text_imports"), 1)
        self.assertEqual(struct.unpack_from("<I", self.view, 104)[0], 0)
        self.value("test_graphics_fail", value=0)
        struct.pack_into("<I", self.view, 104, 1)
        self.import_model(2, "A")
        self.lib.session_workspace_model_forget()
        self.value("test_graphics_fail", value=1)
        self.assertEqual(self.lib.session_workspace_import(), -5)
        self.assertEqual(self.value("test_text_imports"), 3)
        self.value("test_graphics_fail", value=0)
        struct.pack_into("<I", self.view, 104, 1)
        self.import_model(4, "A")

    def test_search_full_checkpoint_cannot_masquerade_as_visible_frame(self):
        history = self.snapshot("old\r\n" * 12 + "SEARCH", full=True)
        payload, _ = self.snapshot("A")
        self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        full_fd = self.file(history)
        self.assertEqual(self.lib.term_checkpoint_import(full_fd), 0)
        self.assertGreater(self.value("term_hist_count"), 0)
        self.import_model(2, "A")
        self.assertEqual(self.value("term_hist_count"), 0)

    def test_mutators_force_text_restore_but_dirty_and_export_do_not(self):
        payload, _ = self.snapshot("A")
        self.pane(0, payload)
        self.load(0)
        self.import_model(1, "A")
        count = 1
        palette = (C.c_uint * 16).in_dll(self.lib, "term_palette")
        mutations = [lambda: self.lib.term_feed(b"X", 1),
                     lambda: self.lib.term_reset(),
                     lambda: self.lib.term_resize(21, 4),
                     lambda: self.lib.term_set_alt(1),
                     lambda: self.lib.term_history_rows(50),
                     lambda: self.lib.term_clear_history(),
                     lambda: self.lib.term_scroll_view(1),
                     lambda: self.lib.term_set_cell_metrics(8, 16),
                     lambda: self.lib.term_apply_theme(0x123456, 0x654321, palette)]
        for mutation in mutations:
            with self.subTest(mutation=count):
                mutation()
                count += 1
                self.import_model(count, "A")
        self.lib.term_feed(b"\xf0", 1)
        # Rebind the partially decoded state to isolate finish's own mutation.
        # This is test-only; production binding always follows validated import.
        text_end = len(payload) - 8
        self.lib.session_workspace_model_bind(text_end)
        self.lib.term_finish()
        count += 1
        self.import_model(count, "A")
        self.lib.term_mark_all()
        self.lib.term_materialize_screen()
        self.lib.term_feed(b"", 0)
        self.lib.term_finish()
        with tempfile.TemporaryFile() as file:
            self.assertEqual(self.lib.term_checkpoint_export(file.fileno()), 0)
        self.import_model(count, "A")

    def test_new_worker_frame_is_bound_only_after_immutable_copy(self):
        payload, text_end = self.snapshot("W")
        source = self.file(payload)
        self.pane(0, b"old-cache")
        self.value("session_workspace_cache_bytes", C.c_ulonglong, len(b"old-cache"))
        self.load(0)
        struct.pack_into("<I", self.slot, self.constants["S_WORKER"], os.getpid())
        struct.pack_into("<I", self.slot, self.constants["S_FRAME_FD"], source)
        self.value("test_worker_revision", C.c_ulonglong, 99)
        self.assertEqual(self.lib.session_view_frame(), 0)
        cache_fd, = struct.unpack_from("<i", self.panes, 240)
        self.fds.add(cache_fd)
        self.assertNotEqual(cache_fd, source)
        self.assertEqual(os.pread(cache_fd, len(payload), 0), payload)
        self.assertEqual(self.value("test_text_imports"), 1)
        self.import_model(1, "W")
        self.assertEqual(self.value("test_graphics_imports"), 2)
        self.assertEqual(self.value("test_graphics_position", C.c_long), text_end)
        self.assertEqual(struct.unpack_from("<Q", self.view, 112)[0], 99)


# The complete production paint loop, context save/load, topology and damage
# recorder run together; worker IPC and pixel painting expose controlled errors.
PAINT_ADAPTER = r"""
#include <stdint.h>
extern unsigned char session_workspace_model[];
extern unsigned frontend_damage_count;
unsigned char session_view_state[240],session_view_input[131200];
unsigned char test_paint_slots[2][8192];
unsigned frontend_read_only,frontend_paint_active,frontend_overlay_generation;
uint64_t frontend_context_id,frontend_owner_epoch;
unsigned test_paint_failure,test_paint_calls[2],test_paint_fills;
unsigned test_paint_prepares,test_paint_order_error;
static unsigned loaded(void) {return *(unsigned *)(session_workspace_model+36);}
int session_lock(void *lock) {(void)lock;return 0;}
void session_unlock(void *lock) {(void)lock;}
int session_view_resize(void) {return 0;}
int session_workspace_refresh(void) {
    return test_paint_failure==1 && loaded()==1 ? -5 : 0;
}
int session_workspace_import(void) {return test_paint_failure==3 ? -5 : 0;}
int frontend_rows_prefetch(void *surface) {(void)surface;return 0;}
int frontend_paint_model(void *surface) {
    (void)surface;
    unsigned pane=loaded();
    if(pane<2)++test_paint_calls[pane];
    if(!frontend_damage_count || !test_paint_prepares)++test_paint_order_error;
    return test_paint_failure==2 && pane==1 ? -5 : 0;
}
void frontend_draw_rect(void) {
    ++test_paint_fills;
    if(!frontend_damage_count || !test_paint_prepares)++test_paint_order_error;
}
int test_paint_prepare(const unsigned *rectangle) {
    (void)rectangle;++test_paint_prepares;return 0;
}
"""


class WorkspacePaintAtomicTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-workspace-paint-")
        cls.addClassCleanup(cls.temp.cleanup)
        directory = Path(cls.temp.name)
        workspace = (ROOT / "src/session_workspace.s").read_text()
        start = workspace.index("session_workspace_save:\n")
        context = workspace[start:workspace.index("# edi=pane index; preserves", start)]
        start = workspace.index("session_workspace_paint:\n")
        paint = workspace[start:workspace.index("\n.Lws_draw_tabs:", start)]
        offsets = next(line for line in workspace.splitlines()
                       if line.startswith(".Lws_context_qwords:"))
        bridge = directory / "paint.s"
        bridge.write_text('.include "session.inc"\n.include "session_view.inc"\n'
                          '.include "theme.inc"\n'
                          '.include "session_workspace.inc"\n.include "raster.inc"\n'
                          '.include "frontend_damage.inc"\n.text\n'
                          '.globl session_workspace_save,session_workspace_load\n'
                          '.globl session_workspace_paint\n.weak frontend_overlay_generation\n'
                          + context + paint + '\n.Lws_draw_tabs:\n ret\n'
                          '.section .rodata\n' + offsets + '\n.bss\n.balign 16\n'
                          '.Lws_inputs: .skip WORKSPACE_PANES*VIEW_INPUT_CAPACITY\n'
                          '.Lws_subsurface: .skip 40\n.Lws_overlay_generation: .skip 4\n'
                          '.section .note.GNU-stack,"",@progbits\n')
        adapter = directory / "paint.c"
        adapter.write_text(PAINT_ADAPTER)
        shared = directory / "paint.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic",
                        "-Wa,--fatal-warnings,-I" + str(ROOT / "include"),
                        str(ROOT / "src/session_workspace_tree.s"),
                        str(bridge), str(adapter), "-o", str(shared)], check=True)
        cls.lib = C.CDLL(str(shared))
        cls.lib.session_workspace_paint.argtypes = [C.c_void_p]
        cls.lib.session_workspace_paint.restype = C.c_long
        cls.lib.frontend_damage_begin.argtypes = [C.c_void_p]
        cls.lib.frontend_damage_begin.restype = C.c_int
        cls.model = (C.c_int32 * 16).in_dll(cls.lib, "session_workspace_model")
        cls.panes = (C.c_ubyte * (PANE_SIZE * 64)).in_dll(cls.lib, "session_workspace_panes")
        cls.slots = (C.c_ubyte * (8192 * 2)).in_dll(cls.lib, "test_paint_slots")
        cls.view = (C.c_ubyte * 240).in_dll(cls.lib, "session_view_state")
        cls.paints = (C.c_uint * 2).in_dll(cls.lib, "test_paint_calls")
        cls.hook = C.c_void_p.in_dll(cls.lib, "frontend_damage_prepare_hook")
        cls.constants = {}
        for line in (ROOT / "include/session.inc").read_text().splitlines():
            if line.startswith(".equ S_"):
                key, value = line[5:].split(",", 1)
                try:
                    cls.constants[key] = int(value.strip(), 0)
                except ValueError:
                    pass

    def value(self, name, value=None):
        field = C.c_uint.in_dll(self.lib, "test_paint_" + name)
        if value is not None:
            field.value = value
        return field.value

    def setUp(self):
        self.lib.workspace_tree_reset()
        C.memset(C.addressof(self.slots), 0, C.sizeof(self.slots))
        C.memset(C.addressof(self.view), 0, C.sizeof(self.view))
        self.paints[:] = (0, 0)
        for name in ("failure", "fills", "prepares", "order_error"):
            self.value(name, 0)
        self.pixels = C.create_string_buffer(80 * 48 * 4)
        self.surface = (C.c_ubyte * 40)()
        struct.pack_into("<Q8I", self.surface, 0, C.addressof(self.pixels),
                         80, 48, 320, 4, 8, 0, 0, 0)
        for pane in range(2):
            slot = pane * 8192
            for key, fmt, value in (("S_USED", "I", 2), ("S_ID", "Q", 10 + pane),
                                    ("S_VIEW_TOKEN", "Q", 100 + pane)):
                struct.pack_into("<" + fmt, self.slots, slot + self.constants[key], value)
            offset = pane * PANE_SIZE
            struct.pack_into("<Q", self.panes, offset, C.addressof(self.slots) + slot)
            struct.pack_into("<Q", self.panes, offset + 8, 10 + pane)
            struct.pack_into("<II", self.panes, offset + 52, 20, 3)
            struct.pack_into("<II", self.panes, offset + 100, 1, 1)
            struct.pack_into("<Q", self.panes, offset + 160, 100 + pane)
            struct.pack_into("<I", self.panes, offset + 280, 1)
            self.assertEqual(self.lib.workspace_tree_add(pane, 1 if pane == 0 else 3), 0)
        self.lib.workspace_tree_place(80, 48, 0)
        self.assertEqual(self.lib.workspace_tree_focus(0), 0)
        self.assertEqual(self.lib.session_workspace_load(0), 0)
        self.model[6] = 0  # retained layout, with two independently dirty panes
        self.model[7] = 1
        for pane in range(2):
            struct.pack_into("<I", self.panes, pane * PANE_SIZE + 248, 1)

    def paint(self):
        self.assertEqual(self.lib.frontend_damage_begin(self.surface), 0)
        self.hook.value = C.cast(self.lib.test_paint_prepare, C.c_void_p).value
        result = self.lib.session_workspace_paint(self.surface)
        self.assertEqual(self.lib.frontend_damage_end(), 0)
        self.assertIsNone(self.hook.value)
        return result

    def check_failure(self, failure, first_counts):
        self.value("failure", failure)
        self.assertEqual(self.paint(), -5)  # also verifies sign extension to RAX
        self.assertEqual(tuple(self.paints), first_counts)
        self.assertEqual(self.model[6], 1)
        self.assertEqual(self.model[9], self.model[2])  # loaded context is focus
        self.assertEqual(self.value("order_error"), 0)
        self.assertEqual(self.value("fills"), 0)
        self.value("failure", 0)
        self.assertEqual(self.paint(), 0)
        self.assertEqual(tuple(self.paints), tuple(n + 1 for n in first_counts))
        self.assertEqual(self.value("fills"), 1)
        self.assertEqual(self.model[6], 0)
        self.assertEqual(self.value("order_error"), 0)
        for pane in range(2):
            self.assertEqual(struct.unpack_from("<I", self.panes, pane * PANE_SIZE + 248)[0], 0)

    def test_second_pane_refresh_failure_repaints_prior_successful_pane(self):
        self.check_failure(1, (1, 0))

    def test_second_pane_paint_failure_repaints_all_reported_regions(self):
        self.check_failure(2, (1, 1))

    def test_focused_model_restore_failure_repaints_completed_frame(self):
        self.check_failure(3, (1, 1))


if __name__ == "__main__":
    unittest.main()
