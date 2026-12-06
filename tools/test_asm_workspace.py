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
                self.assertEqual(self.state(), (self.old, len(self.old_bytes),
                                               len(self.old_bytes) + 987, 0))
                self.assertEqual(os.pread(self.old, 1024, 0), self.old_bytes)
                self.assertEqual(os.lseek(self.source, 0, os.SEEK_CUR), 8193 if prefix else 0)
                with self.assertRaises(OSError) as closed:
                    os.fstat(self.value("destination"))
                self.assertEqual(closed.exception.errno, errno.EBADF)

if __name__ == "__main__":
    unittest.main()
