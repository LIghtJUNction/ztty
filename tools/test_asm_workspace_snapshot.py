#!/usr/bin/env python3
"""Version2 workspace schema/identity checks against the real assembly modules.

Only registry resolution and process liveness are deterministic test adapters.
The JSON parser, exporter, validator and forest operations are production GAS.
No binaries or generated fixtures are retained in the repository.
"""
from __future__ import annotations

import copy
import ctypes as C
import json
import os
from pathlib import Path
import random
import struct
import subprocess
import tempfile
import unittest

from test_asm_workspace import Tree

ROOT = Path(__file__).resolve().parents[1]
SLOT = 1048576
PANE = 640
CREATED = 1700000000001
BROKER = 4242
DISPLAY = 0x127896
VIEW_PID = 8181
VIEW_START = 900123
PUBLISHED = 64 + 127 * 24 + 32 * 4 + 64 * 8 * 3
LIVE_SIZE = 64 + 127 * 24 + 32 * 4 + 64 * 640

ADAPTER = r"""
#include <stdint.h>
#include <string.h>
void *session_registry;
uint64_t session_workspace_display = 0x127896;
uint64_t test_start = 900123;
uint32_t test_view_pid = 8181;
uint32_t test_resolve_calls, test_process_calls;
int32_t test_alias_slot = -1;
uint64_t session_process_start(uint32_t pid) {
    test_process_calls++;
    return pid == test_view_pid ? test_start : 0;
}
void *session_workspace_resolve(const char *uri) {
    test_resolve_calls++;
    if (!session_registry) return 0;
    unsigned char *p = (unsigned char *)session_registry + 4096;
    if (test_alias_slot >= 0) return p + (uint64_t)test_alias_slot * 1048576;
    for (int i = 0; i < 64; i++, p += 1048576)
        if (*(uint32_t *)p == 2 && strcmp((char *)p + 496, uri) == 0) return p;
    return 0;
}
"""


class Snapshots(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-workspace-snapshot-")
        directory = Path(cls.temp.name)
        adapter = directory / "adapter.c"
        adapter.write_text(ADAPTER)
        snapshot = ROOT / "src/session_workspace_snapshot.s"
        if not snapshot.exists():
            snapshot = snapshot.with_suffix(".s.wip")
        shared = directory / "snapshot.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic",
                        "-Wa,-I" + str(ROOT / "include"), "-x", "assembler",
                        str(snapshot), str(ROOT / "src/mcp_json.s"),
                        str(ROOT / "src/session_workspace_tree.s"),
                        "-x", "c", str(adapter), "-o", str(shared)], check=True)
        cls.lib = C.CDLL(str(shared))
        cls.lib.json_parse.argtypes = [C.c_char_p, C.c_size_t]
        cls.lib.json_parse.restype = C.c_void_p
        cls.lib.workspace_snapshot_validate.argtypes = [C.c_void_p, C.c_uint]
        cls.lib.workspace_snapshot_validate.restype = C.c_long
        cls.lib.session_workspace_export.restype = C.c_long
        cls.lib.json_put.argtypes = [C.c_char_p, C.c_size_t]
        cls.lib.workspace_tree_add.argtypes = [C.c_uint, C.c_uint]
        cls.lib.workspace_tree_focus.argtypes = [C.c_uint]
        cls.lib.workspace_tree_remove.argtypes = [C.c_uint]
        cls.lib.workspace_tree_adjust.argtypes = [C.c_int]
        cls.lib.workspace_tree_tab.argtypes = [C.c_int]
        cls.registry = C.create_string_buffer(4096 + 64 * SLOT)
        cls.registry_address = C.addressof(cls.registry)
        C.c_void_p.in_dll(cls.lib, "session_registry").value = cls.registry_address
        cls.model = (C.c_int32 * 16).in_dll(cls.lib, "session_workspace_model")
        cls.panes = (C.c_ubyte * (64 * PANE)).in_dll(cls.lib, "session_workspace_panes")
        cls.nodes = (C.c_int32 * (127 * 6)).in_dll(cls.lib, "session_workspace_nodes")
        cls.live_address = C.addressof(cls.model)
        cls.staged = (C.c_ubyte * PUBLISHED).in_dll(cls.lib, "workspace_snapshot_model")
        cls.staged_model = (C.c_int32 * 16).in_dll(cls.lib, "workspace_snapshot_model")
        cls.staged_nodes = (C.c_int32 * (127 * 6)).in_dll(cls.lib, "workspace_snapshot_nodes")
        cls.staged_tabs = (C.c_uint32 * 32).in_dll(cls.lib, "workspace_snapshot_tabs")
        cls.staged_ids = (C.c_uint64 * 64).in_dll(cls.lib, "workspace_snapshot_ids")
        cls.staged_created = (C.c_uint64 * 64).in_dll(cls.lib, "workspace_snapshot_created")
        cls.staged_slots = (C.c_uint64 * 64).in_dll(cls.lib, "workspace_snapshot_slots")
        cls.output = (C.c_ubyte * 4194304).in_dll(cls.lib, "json_output")
        cls.output_length = C.c_uint64.in_dll(cls.lib, "json_output_length")
        cls.output_error = C.c_int32.in_dll(cls.lib, "json_output_error")

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def setUp(self):
        self.lib.workspace_tree_reset()
        self.model[4], self.model[5] = 1200, 800
        self.tree = Tree()
        self.tree.width, self.tree.height = 1200, 800
        self.identities = {}
        for name, value in [("test_start", VIEW_START), ("session_workspace_display", DISPLAY)]:
            C.c_uint64.in_dll(self.lib, name).value = value
        for name, value in [("test_view_pid", VIEW_PID), ("test_resolve_calls", 0), ("test_process_calls", 0)]:
            C.c_uint32.in_dll(self.lib, name).value = value
        C.c_int32.in_dll(self.lib, "test_alias_slot").value = -1
        C.memset(self.registry_address, 0, 4096)
        self.put_registry(12, "I", BROKER)
        for index in range(64):
            offset = 4096 + index * SLOT
            C.memset(self.registry_address + offset, 0, 5264)
            uri = f"ztty://local/session-{index + 1}"
            self.identities[index] = dict(pane=uri, id=index + 1,
                                          created_at=CREATED + index, broker_pid=BROKER)
            for field, fmt, value in [(0, "I", 2), (52, "I", 1), (56, "Q", index + 1),
                                      (64, "Q", CREATED + index), (5120, "I", VIEW_PID),
                                      (5160, "Q", DISPLAY), (5200, "Q", VIEW_START)]:
                self.put_registry(offset + field, fmt, value)
            C.memmove(self.registry_address + offset + 496, uri.encode() + b"\0", len(uri) + 1)
        self.lib.json_begin()

    def put_registry(self, offset, fmt, value):
        raw = struct.pack("<" + fmt, value)
        C.memmove(self.registry_address + offset, raw, len(raw))

    def put_pane(self, index, offset, fmt, value):
        raw = struct.pack("<" + fmt, value)
        C.memmove(C.addressof(self.panes) + index * PANE + offset, raw, len(raw))

    def slot(self, index, offset, fmt, value):
        self.put_registry(4096 + index * SLOT + offset, fmt, value)

    def add(self, index, layout=1):
        identity = self.identities[index]
        self.put_pane(index, 0, "Q", self.registry_address + 4096 + index * SLOT)
        self.put_pane(index, 8, "Q", identity["id"])
        self.put_pane(index, 280, "I", 1)
        self.put_pane(index, 544, "Q", identity["created_at"])
        address = C.addressof(self.panes) + index * PANE + 288
        C.memmove(address, identity["pane"].encode() + b"\0", len(identity["pane"].encode()) + 1)
        self.assertEqual(self.lib.workspace_tree_add(index, layout), 0)
        self.assertEqual(self.tree.run((1, index, layout, 0, 0, 0)), 0)

    def sample(self):
        self.add(0)
        self.add(1, 2)
        self.lib.workspace_tree_focus(0)
        self.tree.run((3, 0, 0, 0, 0, 0))
        self.add(2, 3)
        self.lib.workspace_tree_adjust(100)
        self.tree.run((6, 100, 0, 0, 0, 0))
        self.add(3)
        self.add(4, 3)
        self.lib.workspace_tree_focus(2)
        self.tree.run((3, 2, 0, 0, 0, 0))
        self.model[3] = 1
        self.tree.maximized = True

    def expected(self):
        nodes = []

        def visit(node):
            if isinstance(node, int):
                value = dict(self.identities[node])
            else:
                first, second = visit(node[2]), visit(node[3])
                value = dict(axis="vertical" if node[0] == 1 else "horizontal",
                             ratio=node[1], first=first, second=second)
            nodes.append(value)
            return len(nodes) - 1

        tabs = [visit(node) for node in self.tree.tabs]
        return dict(version=2, width=self.tree.width, height=self.tree.height,
                    tabs=tabs, active_tab=self.tree.active,
                    focused=self.identities[self.tree.focus]["pane"],
                    maximized=self.tree.maximized, nodes=nodes)

    def export(self, prefix=b""):
        self.lib.json_begin()
        self.lib.json_put(prefix, len(prefix))
        result = self.lib.session_workspace_export()
        raw = bytes(self.output[:self.output_length.value])
        return result, raw

    def validate(self, value, flags=0):
        raw = value if isinstance(value, bytes) else json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()
        root = self.lib.json_parse(raw, len(raw))
        if not root:
            return -22
        return self.lib.workspace_snapshot_validate(root, flags)

    def assert_stage(self, value):
        self.assertEqual(list(self.staged_model[:6]), [len(value["tabs"]), value["active_tab"],
                          self.staged_model[2], int(value["maximized"]), value["width"], value["height"]])
        self.assertEqual(list(self.staged_tabs[:len(value["tabs"])]), value["tabs"])
        self.assertEqual(C.c_uint32.in_dll(self.lib, "workspace_snapshot_node_count").value, len(value["nodes"]))
        leaf = 0
        focus = None
        for index, node in enumerate(value["nodes"]):
            got = list(self.staged_nodes[index * 6:index * 6 + 6])
            if "pane" in node:
                self.assertEqual((got[0], got[4]), (0, leaf))
                self.assertEqual(self.staged_ids[leaf], node["id"])
                self.assertEqual(self.staged_created[leaf], node["created_at"])
                if node["pane"] == value["focused"]:
                    focus = leaf
                self.assertGreaterEqual(self.staged_slots[leaf], self.registry_address + 4096)
                leaf += 1
            else:
                self.assertEqual((got[0], got[1], got[2], got[5]),
                                 (1 if node["axis"] == "vertical" else 2,
                                  node["first"], node["second"], node["ratio"]))
                for child in (node["first"], node["second"]):
                    self.assertEqual(self.staged_nodes[child * 6 + 3], index)
        for root in value["tabs"]:
            self.assertEqual(self.staged_nodes[root * 6 + 3], -1)
        self.assertEqual(self.staged_model[8], leaf)
        self.assertEqual(self.staged_model[2], focus)

    def test_01_nested_roundtrip_and_envelope(self):
        self.sample()
        expected = self.expected()
        before = C.string_at(self.live_address, LIVE_SIZE)
        status, raw = self.export(b'{"ok":true,"layout":')
        self.assertEqual(status, 0)
        self.assertEqual(json.loads(raw + b"}")["layout"], expected)
        self.assertEqual(self.validate(expected), 0)
        self.assert_stage(expected)
        self.assertEqual(C.string_at(self.live_address, LIVE_SIZE), before)

    def test_02_deepest_tree_and_tab_limits(self):
        for index in range(64):
            self.add(index, 2 if index % 2 else 3)
        value = self.expected()
        self.assertEqual(len(value["nodes"]), 127)
        status, raw = self.export()
        self.assertEqual(status, 0)
        self.assertEqual(json.loads(raw), value)
        self.assertEqual(self.validate(value), 0)
        self.assert_stage(value)
        self.setUp()
        for index in range(32):
            self.add(index)
        value = self.expected()
        self.assertEqual(self.export()[0], 0)
        self.assertEqual(self.validate(value), 0)
        self.assert_stage(value)

    def test_03_scalar_schema_and_field_types(self):
        self.sample()
        value = self.expected()
        for key, invalid in [("version", 1), ("version", 3), ("version", None), ("width", 0),
                             ("width", 32768), ("width", -1), ("width", 2**64), ("height", 1.5),
                             ("active_tab", len(value["tabs"])), ("active_tab", 2**64-1),
                             ("maximized", "false"), ("maximized", 0), ("tabs", True),
                             ("nodes", None), ("tabs", []), ("nodes", []),
                             ("nodes", [None] * 128), ("tabs", [0] * 33)]:
            with self.subTest(key=key, invalid=invalid):
                broken = copy.deepcopy(value)
                broken[key] = invalid
                self.assertLess(self.validate(broken), 0)
        for key in value:
            broken = copy.deepcopy(value)
            del broken[key]
            self.assertLess(self.validate(broken), 0)
        broken = copy.deepcopy(value)
        broken["command"] = "never executed"
        self.assertLess(self.validate(broken), 0)
        broken = copy.deepcopy(value)
        broken.update(width=32767, height=32767)
        self.assertLess(self.validate(broken), 0)
        for width, height in [(1, 1), (7680, 4320), (8192, 8192)]:
            broken.update(width=width, height=height)
            self.assertEqual(self.validate(broken), 0)
        raw = json.dumps(value).encode().replace(b'"version": 2', b'"version": 2, "version": 2')
        self.assertLess(self.validate(raw), 0)
        raw = json.dumps(value).encode().replace(b'"width": 1200', b'"width": 1e3')
        self.assertLess(self.validate(raw), 0)

    def test_04_identity_types_do_not_reach_resolver(self):
        self.add(0)
        value = self.expected()
        for key, invalid in [("id", 0), ("created_at", 0), ("broker_pid", 0), ("id", -1),
                             ("created_at", 1.5), ("created_at", 2**64), ("id", "1"),
                             ("broker_pid", True), ("broker_pid", 2**32)]:
            broken = copy.deepcopy(value)
            broken["nodes"][0][key] = invalid
            C.c_uint32.in_dll(self.lib, "test_resolve_calls").value = 0
            self.assertLess(self.validate(broken), 0)
            self.assertEqual(C.c_uint32.in_dll(self.lib, "test_resolve_calls").value, 0)
        for missing in ("id", "created_at", "broker_pid"):
            broken = copy.deepcopy(value)
            del broken["nodes"][0][missing]
            self.assertLess(self.validate(broken), 0)

    def test_05_stale_identity_liveness_and_display(self):
        self.add(0)
        value = self.expected()
        self.assertEqual(self.validate(value), 0)
        staged = bytes(self.staged)
        for field, fmt, bad, good in [(0, "I", 1, 2), (56, "Q", 77, 1),
                                      (64, "Q", CREATED+1, CREATED), (52, "I", 0, 1),
                                      (5120, "I", VIEW_PID+1, VIEW_PID),
                                      (5200, "Q", VIEW_START+1, VIEW_START),
                                      (5160, "Q", DISPLAY+1, DISPLAY)]:
            self.slot(0, field, fmt, bad)
            before = C.string_at(self.live_address, LIVE_SIZE)
            self.assertLess(self.validate(value), 0)
            self.assertEqual(bytes(self.staged), staged)
            self.assertEqual(C.string_at(self.live_address, LIVE_SIZE), before)
            self.slot(0, field, fmt, good)
        self.put_registry(12, "I", BROKER+1)
        self.assertLess(self.validate(value), 0)
        self.put_registry(12, "I", BROKER)
        self.slot(0, 52, "I", 0)
        self.assertEqual(self.validate(value, 1), 0)
        self.assertLess(self.validate(value, 2), 0)
        self.slot(0, 52, "I", 1)
        self.slot(0, 5160, "Q", DISPLAY+1)
        self.assertLess(self.validate(value, 1), 0)

    def test_06_graph_and_focus_rejections(self):
        self.add(0)
        self.add(1, 2)
        value = self.expected()
        for first, second in [(0, 0), (0, 2), (2, 0), (0, 2**64-1)]:
            broken = copy.deepcopy(value)
            broken["nodes"][2].update(first=first, second=second)
            self.assertLess(self.validate(broken), 0)
        for roots in ([2, 2], [0], [3]):
            broken = copy.deepcopy(value)
            broken["tabs"] = roots
            self.assertLess(self.validate(broken), 0)
        for ratio in (0, 99, 901, 1000, 65535):
            broken = copy.deepcopy(value)
            broken["nodes"][2]["ratio"] = ratio
            self.assertLess(self.validate(broken), 0)
        broken = copy.deepcopy(value)
        broken["nodes"][2]["axis"] = "diagonal"
        self.assertLess(self.validate(broken), 0)
        broken = copy.deepcopy(value)
        broken["nodes"].append(dict(self.identities[2]))
        self.assertLess(self.validate(broken), 0)
        broken["nodes"].append(dict(axis="horizontal", ratio=500, first=0, second=3))
        broken["tabs"].append(4)
        self.assertLess(self.validate(broken), 0)
        self.add(2)
        value = self.expected()
        for focus in (self.identities[0]["pane"], "ztty://local/missing"):
            broken = copy.deepcopy(value)
            broken["focused"] = focus
            self.assertLess(self.validate(broken), 0)

    def test_07_uri_controls_duplicates_and_aliases(self):
        self.add(0)
        self.add(1, 2)
        value = self.expected()
        for bad in ["", "https://local/a", "ztty:///a", "ztty://local/", "ztty://local/a\0",
                    "ztty://local/a\n", "ztty://local/two words", "ztty://local/\u2003",
                    "ztty://local/\u0085", "ztty://local/\u00a0", "ztty://local/\u3000",
                    "ztty://local/" + "x" * 2048]:
            broken = copy.deepcopy(value)
            broken["focused"] = broken["nodes"][0]["pane"] = bad
            C.c_uint32.in_dll(self.lib, "test_resolve_calls").value = 0
            self.assertLess(self.validate(broken), 0)
            self.assertEqual(C.c_uint32.in_dll(self.lib, "test_resolve_calls").value, 0)
        for field in ("pane", "id"):
            broken = copy.deepcopy(value)
            broken["nodes"][1][field] = broken["nodes"][0][field]
            self.assertLess(self.validate(broken), 0)
        C.c_int32.in_dll(self.lib, "test_alias_slot").value = 0
        self.assertLess(self.validate(value), 0)
        value["nodes"][0]["spawn"] = True
        self.assertLess(self.validate(value), 0)

    def test_08_u64_precision_and_trusted_detached_boundary(self):
        self.add(0)
        value = self.expected()
        value["nodes"][0].update(id=2**64-1, created_at=2**64-1, broker_pid=2**32-1)
        self.slot(0, 56, "Q", 2**64-1)
        self.slot(0, 64, "Q", 2**64-1)
        self.slot(0, 52, "I", 0)
        self.put_registry(12, "I", 2**32-1)
        self.assertEqual(self.validate(value, 1), 0)
        self.assert_stage(value)
        self.slot(0, 52, "I", 1)
        self.put_pane(0, 8, "Q", 2**64-1)
        self.put_pane(0, 544, "Q", 2**64-1)
        result, raw = self.export()
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(raw), value)

    def test_09_export_failure_rolls_back_and_keeps_published_stage(self):
        self.sample()
        value = self.expected()
        self.assertEqual(self.validate(value), 0)
        stage = bytes(self.staged)
        prefix = b'{"layout":'
        for mutate, undo in [(lambda: self.slot(0, 64, "Q", CREATED+1), lambda: self.slot(0, 64, "Q", CREATED)),
                             (lambda: self.model.__setitem__(4, 0), lambda: self.model.__setitem__(4, 1200)),
                             (lambda: self.model.__setitem__(0, 33), lambda: self.model.__setitem__(0, 2)),
                             (lambda: self.model.__setitem__(2, 63), lambda: self.model.__setitem__(2, 2))]:
            mutate()
            result, raw = self.export(prefix)
            self.assertLess(result, 0)
            self.assertEqual(raw, prefix)
            self.assertEqual(bytes(self.staged), stage)
            undo()
        self.lib.json_begin()
        self.output_length.value = len(self.output) - 4
        before = self.output_length.value
        self.assertEqual(self.lib.session_workspace_export(), -75)
        self.assertEqual(self.output_length.value, before)
        self.assertEqual(self.output_error.value, 0)
        self.assertEqual(bytes(self.staged), stage)

    def test_10_random_forest_snapshots_against_independent_model(self):
        rng = random.Random(0x20261206)
        self.add(0)
        for _ in range(200):
            panes = self.tree.panes()
            free = [x for x in range(64) if x not in panes]
            choice = rng.randrange(6)
            if choice < 2 and free and len(panes) < 25:
                layout = rng.randint(1, 3)
                if layout == 1 and len(self.tree.tabs) == 32:
                    layout = 2
                self.add(rng.choice(free), layout)
            elif choice == 2:
                pane = rng.choice(panes)
                self.assertEqual(self.lib.workspace_tree_focus(pane), 0)
                self.tree.run((3, pane, 0, 0, 0, 0))
            elif choice == 3:
                delta = rng.choice((-100, 100))
                self.lib.workspace_tree_adjust(delta)
                self.tree.run((6, delta, 0, 0, 0, 0))
            elif choice == 4 and len(panes) > 1:
                pane = rng.choice(panes)
                self.lib.workspace_tree_remove(pane)
                self.tree.run((2, pane, 0, 0, 0, 0))
                self.put_pane(pane, 280, "I", 0)
            else:
                delta = rng.choice((-1, 1))
                self.lib.workspace_tree_tab(delta)
                self.tree.run((4, delta, 0, 0, 0, 0))
            expected = self.expected()
            status, raw = self.export()
            self.assertEqual(status, 0)
            self.assertEqual(json.loads(raw), expected)
            self.assertEqual(self.validate(expected), 0)
            self.assert_stage(expected)


if __name__ == "__main__":
    unittest.main()
