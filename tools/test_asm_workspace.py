#!/usr/bin/env python3
"""Real assembly workspace forest and native multi-PTY integration checks."""
from __future__ import annotations
import argparse
import copy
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

if __name__ == "__main__":
    unittest.main()
