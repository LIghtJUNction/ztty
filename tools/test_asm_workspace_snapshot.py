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
from asm_frontend_test_support import DEPS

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
                        "-Wa,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"), "-x", "assembler",
                        str(snapshot),
                        str(ROOT / "src/session_workspace_tree.s"),
                        "-x", "c", str(adapter), "-x", "none",
                        str(DEPS / "lib/libmcp-wire.a"), "-o", str(shared)], check=True)
        cls.lib = C.CDLL(str(shared))
        cls.lib.mcp_json_parse.argtypes = [C.c_char_p, C.c_size_t]
        cls.lib.mcp_json_parse.restype = C.c_void_p
        cls.lib.mcp_json_discard_scratch.restype = C.c_long
        cls.lib.workspace_snapshot_validate.argtypes = [C.c_void_p, C.c_uint]
        cls.lib.workspace_snapshot_validate.restype = C.c_long
        cls.lib.session_workspace_export.restype = C.c_long
        cls.lib.mcp_json_put.argtypes = [C.c_char_p, C.c_size_t]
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
        cls.output = (C.c_ubyte * 4194304).in_dll(cls.lib, "mcp_json_output")
        cls.output_length = C.c_uint64.in_dll(cls.lib, "mcp_json_output_length")
        cls.output_error = C.c_int32.in_dll(cls.lib, "mcp_json_output_error")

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
        self.lib.mcp_json_begin()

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
        self.lib.mcp_json_begin()
        self.lib.mcp_json_put(prefix, len(prefix))
        result = self.lib.session_workspace_export()
        raw = bytes(self.output[:self.output_length.value])
        return result, raw

    def validate(self, value, flags=0):
        raw = value if isinstance(value, bytes) else json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()
        root = self.lib.mcp_json_parse(raw, len(raw))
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
        self.lib.mcp_json_begin()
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


    def json_scratch_ranges(self):
        # Derive private arena addresses from real returned nodes, not an
        # exported production test ABI or a copied implementation of the parser.
        raw = b'{"arena":"owned"}'
        tree = self.lib.mcp_json_parse(raw, len(raw))
        self.assertTrue(tree)
        key = C.c_void_p.from_address(tree + 24).value
        text = C.c_void_p.from_address(key + 8).value
        output = C.addressof(self.output)
        return [(tree, text + 1048576), (output, output + len(self.output))]

    def test_11_json_startup_discard_releases_only_owned_pages_and_reparses(self):
        self.sample()
        expected = self.expected()
        self.assertEqual(self.validate(expected), 0)
        stage = bytes(self.staged)
        libc = C.CDLL(None, use_errno=True)
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        page = os.sysconf("SC_PAGE_SIZE")
        self.assertEqual(page, 4096)
        ranges = []
        arenas = self.json_scratch_ranges()
        self.assertEqual(arenas[0][1], arenas[1][0],
                         "tree/text and output are adjacent complete arenas")
        for begin, end in arenas:
            first, last = (begin + page - 1) & -page, end & -page
            self.assertEqual(first, begin, "the first scratch page must be wholly owned")
            self.assertEqual(last, end, "the final scratch page must be wholly owned")
            self.assertLess(first, last)
            C.memset(first, 0xA5, last - first)
            ranges.append((first, last))
        self.output_length.value, self.output_error.value = 123, -75
        for _ in range(2):
            self.assertEqual(self.lib.mcp_json_discard_scratch(), 0)
            for first, last in ranges:
                present = (C.c_ubyte * ((last - first) // page))()
                self.assertEqual(libc.mincore(first, last - first, present), 0)
                self.assertFalse(any(bit & 1 for bit in present))
            self.assertEqual((self.output_length.value, self.output_error.value),
                             (123, -75))
            self.assertEqual(bytes(self.staged), stage)
        self.assertFalse(self.lib.mcp_json_parse(b'{"broken":', 10))
        self.assertEqual(self.validate(expected), 0)
        self.assert_stage(expected)
        status, raw = self.export()
        self.assertEqual(status, 0)
        self.assertEqual(json.loads(raw), expected)

    def test_12_json_startup_advice_failure_is_best_effort(self):
        libc = C.CDLL(None, use_errno=True)
        for name in ("mlock", "munlock"):
            getattr(libc, name).argtypes = [C.c_void_p, C.c_size_t]
        libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
        self.sample()
        expected = self.expected()
        page = 4096
        for locked_index in (0, 1):
            with self.subTest(locked_range=locked_index):
                ranges = self.json_scratch_ranges()
                for begin, end in ranges:
                    self.assertEqual(begin % page, 0)
                    self.assertEqual(end % page, 0)
                starts = [begin for begin, _ in ranges]
                for start in starts:
                    C.memset(start, 0x6D, page)
                locked = starts[locked_index]
                if libc.mlock(locked, page):
                    self.skipTest(f"mlock unavailable: errno {C.get_errno()}")
                try:
                    self.assertEqual(self.lib.mcp_json_discard_scratch(), 0)
                    self.assertEqual(C.string_at(locked, page), b'\x6d' * page)
                    present = (C.c_ubyte * 1)()
                    self.assertEqual(libc.mincore(starts[1 - locked_index], page, present), 0)
                    self.assertEqual(present[0] & 1, 0,
                                     "failure in one range must not skip the other")
                finally:
                    self.assertEqual(libc.munlock(locked, page), 0)
                self.assertEqual(self.validate(expected), 0)
                self.assert_stage(expected)


    def test_13_json_number_borrow_and_source_survive_explicit_release(self):
        raw = b"[18446744073709551616,-12.5e+2]"
        source = C.create_string_buffer(raw)
        source_begin = C.addressof(source)
        emit = self.lib.mcp_json_emit
        emit.argtypes, emit.restype = [C.c_void_p], None
        for _ in range(2):
            tree = self.lib.mcp_json_parse(source, len(raw))
            self.assertTrue(tree)
            node = C.c_void_p.from_address(tree + 24).value
            for number in (b"18446744073709551616", b"-12.5e+2"):
                self.assertTrue(node)
                data = C.c_void_p.from_address(node + 8).value
                length = C.c_uint32.from_address(node + 4).value
                self.assertEqual(length, len(number))
                self.assertGreaterEqual(data, source_begin)
                self.assertLessEqual(data + length, source_begin + len(raw))
                self.assertEqual(C.string_at(data, length), number)
                node = C.c_void_p.from_address(node + 32).value
            self.assertFalse(node)
            self.lib.mcp_json_begin()
            emit(tree)
            self.assertEqual(self.output_error.value, 0)
            self.assertEqual(bytes(self.output[:self.output_length.value]), raw)
            # Every tree/output borrower above is finished. The caller's input
            # remains independent; using old nodes after release is forbidden.
            self.assertEqual(self.lib.mcp_json_discard_scratch(), 0)
            self.assertEqual(source.raw, raw + b"\0")


    def test_14_output_only_fork_discard_keeps_parent_and_parser_borrowers(self):
        raw = b'{"numbers":[18446744073709551616,-12.5e+2],"text":"' + b"T" * 16384 + b'"}'
        source = C.create_string_buffer(raw)
        tree = self.lib.mcp_json_parse(source, len(raw))
        self.assertTrue(tree)
        encoded_request = b'{"request":"' + b"parent-owned-" * 2048 + b'"}'
        self.lib.mcp_json_begin()
        self.lib.mcp_json_put(encoded_request, len(encoded_request))
        output = C.addressof(self.output)
        controls = (self.output_length.value, self.output_error.value)
        child = os.fork()
        if child == 0:
            import signal
            signal.alarm(5)
            try:
                if self.lib.mcp_json_discard_output_scratch() != 0:
                    os._exit(10)
                libc = C.CDLL(None, use_errno=True)
                libc.mincore.argtypes = [C.c_void_p, C.c_size_t, C.c_void_p]
                present = (C.c_ubyte * (len(self.output) // 4096))()
                if libc.mincore(output, len(self.output), present) or any(x & 1 for x in present):
                    os._exit(11)
                if (self.output_length.value, self.output_error.value) != controls:
                    os._exit(12)
                # Tree/text and raw numeric input remain valid in this child.
                self.lib.mcp_json_begin()
                self.lib.mcp_json_emit.argtypes = [C.c_void_p]
                self.lib.mcp_json_emit(tree)
                if bytes(self.output[:self.output_length.value]) != raw:
                    os._exit(13)
                if self.lib.mcp_json_discard_output_scratch() != 0:
                    os._exit(14)
                os._exit(0)
            except BaseException:
                os._exit(15)
        _, status = os.waitpid(child, 0)
        self.assertEqual(status, 0)
        self.assertEqual((self.output_length.value, self.output_error.value), controls)
        self.assertEqual(bytes(self.output[:self.output_length.value]), encoded_request)
        self.lib.mcp_json_begin()
        self.lib.mcp_json_emit.argtypes = [C.c_void_p]
        self.lib.mcp_json_emit(tree)
        self.assertEqual(bytes(self.output[:self.output_length.value]), raw)
        self.assertEqual(source.raw, raw + b"\0")



# Keep the real handoff reader, forest, context copy and close loop together.
# Only process-start lookup and unrelated frontend/session hooks are adapters.
SPARSE_ADAPTER = r"""
#include <stdint.h>
#include <unistd.h>
void *session_registry, *session_workspace_mailbox;
int32_t session_workspace_fd, backend_choice, frontend_read_only;
uint64_t session_workspace_cache_bytes, frontend_context_id, frontend_owner_epoch;
void *frontend_paint_hook, *frontend_pointer_hook, *frontend_ime_rect_hook;
void *session_client_actor, *session_client_origin;
unsigned char session_view_state[240], session_view_input[131200];
unsigned char session_view_actor[64];
unsigned char session_workspace_input_buffers[64 * 131200];
uint32_t session_workspace_children[64], test_release_count;
uint64_t session_process_start(uint32_t pid) {
    return pid == (uint32_t)getpid() || pid == (uint32_t)getppid() ? 900123 : 0;
}
void session_workspace_model_forget(void) {}
void session_view_release_window(void) { test_release_count++; }
void session_workspace_mailbox_close(void) {}
void term_ui_set_host(unsigned host) { (void)host; }
"""


class SparsePaneOwnership(unittest.TestCase):
    """Real private pages, descriptor ownership, and adversarial handoff bytes."""

    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-sparse-panes-")
        cls.addClassCleanup(cls.temp.cleanup)
        cls.directory = Path(cls.temp.name)
        workspace = (ROOT / "src/session_workspace.s").read_text()
        start = workspace.index("session_workspace_save:\n")
        stop = workspace.index("# edi=pane index; preserves", start)
        context = workspace[start:stop]
        start = workspace.index("session_workspace_cleanup:\n")
        stop = workspace.index(".section .rodata", start)
        cleanup = workspace[start:stop]
        offsets = next(line for line in workspace.splitlines()
                       if line.startswith(".Lws_context_qwords:"))
        common = (ROOT / "src/common.s").read_text()
        start = common.index("write_all:\n")
        stop = common.index(".size write_all,", start)
        bridge = cls.directory / "bridge.s"
        bridge.write_text('.include "session.inc"\n.include "session_view.inc"\n'
                          '.include "session_workspace.inc"\n.text\n'
                          '.globl session_workspace_save,session_workspace_load\n'
                          '.globl session_workspace_cleanup,write_all\n'
                          '.set .Lws_inputs,session_workspace_input_buffers\n'
                          + context + cleanup + common[start:stop]
                          + '\n.section .rodata\n' + offsets
                          + '\n.section .note.GNU-stack,"",@progbits\n')
        adapter = cls.directory / "adapter.c"
        adapter.write_text(SPARSE_ADAPTER)
        cls.shared = cls.directory / "sparse.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-Wl,-Bsymbolic,-z,noexecstack",
                        "-Wa,--fatal-warnings,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),
                        str(ROOT / "src/session_workspace_tree.s"),
                        str(ROOT / "src/session_workspace_state.s"),
                        str(bridge), str(adapter), "-o", str(cls.shared)], check=True)

    def setUp(self):
        # Each case starts from actual loader-zeroed BSS, not a Python memset.
        import shutil
        path = self.directory / (self._testMethodName + ".so")
        shutil.copyfile(self.shared, path)
        self.lib = C.CDLL(str(path))
        self.lib.workspace_tree_reset.restype = None
        self.lib.workspace_tree_add.argtypes = [C.c_uint, C.c_uint]
        self.lib.workspace_tree_add.restype = C.c_int
        self.lib.workspace_tree_focus.argtypes = [C.c_uint]
        self.lib.workspace_tree_focus.restype = C.c_int
        self.lib.workspace_tree_remove.argtypes = [C.c_uint]
        self.lib.workspace_tree_remove.restype = C.c_int
        self.lib.workspace_tree_place.argtypes = [C.c_int, C.c_int, C.c_int]
        self.lib.workspace_tree_place.restype = None
        self.lib.session_workspace_state_read.argtypes = [C.c_int, C.c_uint]
        self.lib.session_workspace_state_read.restype = C.c_int
        self.lib.session_workspace_state_write.argtypes = [C.c_int]
        self.lib.session_workspace_state_write.restype = C.c_int
        self.lib.session_workspace_cleanup.restype = None
        self.model = (C.c_int32 * 16).in_dll(self.lib, "session_workspace_model")
        self.panes = (C.c_ubyte * (64 * PANE)).in_dll(self.lib, "session_workspace_panes")
        self.pane_address = C.addressof(self.panes)
        self.mask = C.c_uint64.in_dll(self.lib, "workspace_tree_pane_mask")
        self.children = (C.c_uint32 * 64).in_dll(self.lib, "session_workspace_children")
        self.inputs = (C.c_ubyte * (64 * 131200)).in_dll(self.lib, "session_workspace_input_buffers")
        self.view = (C.c_ubyte * 240).in_dll(self.lib, "session_view_state")
        self.fds = set()
        self.libc = C.CDLL(None, use_errno=True)
        self.libc.munmap.argtypes = [C.c_void_p, C.c_size_t]
        self.libc.munmap.restype = C.c_int
        self.addCleanup(self.release)

    def release(self):
        for symbol, size in (("session_registry", 4096 + 64 * SLOT),
                             ("session_workspace_mailbox", 1114368)):
            pointer = C.c_void_p.in_dll(self.lib, symbol)
            if pointer.value:
                self.libc.munmap(pointer.value, size)
                pointer.value = None
        for fd in self.fds:
            try:
                os.close(fd)
            except OSError:
                pass

    def memfd(self, name, size=0):
        fd = os.memfd_create(name, os.MFD_CLOEXEC)
        self.fds.add(fd)
        if size:
            os.ftruncate(fd, size)
        return fd

    def pane_field(self, pane, offset, fmt="I", value=None):
        address = self.pane_address + pane * PANE + offset
        if value is not None:
            data = struct.pack("<" + fmt, value)
            C.memmove(address, data, len(data))
        return struct.unpack("<" + fmt, C.string_at(address, struct.calcsize(fmt)))[0]

    def private_interior_pages(self):
        # Pagemap's exclusive bit distinguishes owned RAM from read-faulted
        # shared zero pages, unlike mincore alone after an inactive-slot scan.
        page = os.sysconf("SC_PAGE_SIZE")
        first = (self.pane_address + page - 1) // page
        end = (self.pane_address + len(self.panes)) // page
        try:
            with open("/proc/self/pagemap", "rb", buffering=0) as stream:
                raw = os.pread(stream.fileno(), (end-first)*8, first*8)
        except OSError as error:
            self.skipTest("private-page accounting unavailable: " + str(error))
        self.assertEqual(len(raw), (end-first)*8)
        return sum(bool(value & (1 << 63) and value & (1 << 56))
                   for value, in struct.iter_unpack("<Q", raw))

    @staticmethod
    def checksum(record):
        result = 0xcbf29ce484222325
        for byte in record:
            result = ((result ^ byte) * 0x100000001b3) & ((1 << 64)-1)
        return result

    def handoff(self, indices=(0,), *, stale=None, poison_unused=False):
        regsize = 4096 + 64 * SLOT
        regfd = self.memfd("sparse-registry", regsize)
        mailbox = self.memfd("sparse-mailbox", 1114368)
        header = bytearray(128)
        struct.pack_into("<QII", header, 0, 0x315353455954545a, 1, BROKER)
        os.pwrite(regfd, header, 0)
        header[:] = bytes(len(header))
        struct.pack_into("<QI", header, 0, 0x315653575954545a, os.getpid())
        struct.pack_into("<Q", header, 16, VIEW_START)
        os.pwrite(mailbox, header, 0)

        topology = bytearray(64 + 127*24 + 32*4)
        struct.pack_into("<11i", topology, 0, 1, 0, indices[-1], 0,
                         1200, 800, 1, 1, len(indices), -1, 0)
        topology[64:] = b"\xff" * (len(topology)-64)
        nodes = []
        leaf_nodes = {}

        def emit(leaves, parent=-1):
            index = len(nodes)
            nodes.append(None)
            if len(leaves) == 1:
                leaf_nodes[leaves[0]] = index
                nodes[index] = (0, -1, -1, parent, leaves[0], 500)
            else:
                left = emit(leaves[:-1], index)
                right = emit(leaves[-1:], index)
                nodes[index] = (1, left, right, parent, -1, 500)
            return index

        root = emit(tuple(indices))
        for index, fields in enumerate(nodes):
            struct.pack_into("<6i", topology, 64 + index*24, *fields)
        struct.pack_into("<i", topology, 64 + 127*24, root)
        records = bytearray(64 * PANE)
        pending = {}
        for index in range(64):
            record = bytearray(PANE)
            if index not in indices:
                if poison_unused:
                    record[:] = b"\xa5" * PANE
                    struct.pack_into("<I", record, 280, 0)
                    struct.pack_into("<i", record, 240, 0)  # never an owned fd
                    struct.pack_into("<i", record, 272, 0)  # never node zero
                    struct.pack_into("<I", record, 568, index + 1000)
            else:
                slot = bytearray(8192)
                identity, created, token = index+1, CREATED+index, 8000+index
                uri = ("ztty://local/session-%d" % identity).encode() + b"\0"
                for off, fmt, value in ((0,"I",2),(52,"I",1),(56,"Q",identity),
                                        (64,"Q",created),(104,"Q",17),
                                        (5120,"I",os.getpid()),(5128,"Q",token),
                                        (5200,"Q",VIEW_START)):
                    struct.pack_into("<"+fmt, slot, off, value)
                slot[496:496+len(uri)] = uri
                os.pwrite(regfd, slot, 4096 + index*SLOT)
                pending[index] = ("input-%d" % index).encode()
                for off, fmt, value in ((0,"Q",4096+index*SLOT),(8,"Q",identity),
                                        (52,"I",80),(56,"I",24),
                                        (88,"I",len(pending[index])),(160,"Q",token),
                                        (240,"i",0),(244,"I",123),(272,"i",leaf_nodes[index]),
                                        (280,"I",1),(544,"Q",created),
                                        (552,"Q",16 if index==stale else 17),(568,"I",index+1000)):
                    struct.pack_into("<"+fmt, record, off, value)
                record[288:288+len(uri)] = uri
            records[index*PANE:(index+1)*PANE] = record
        payload = b"".join(pending[index] for index in sorted(pending))
        wire = bytearray(128) + topology + records + payload
        fields = ((0,"Q",0x315253575954545a),(8,"I",1),(12,"I",128),
                  (16,"Q",len(wire)),(24,"I",os.getpid()),(28,"I",BROKER),
                  (32,"Q",VIEW_START),(40,"i",regfd),(44,"i",-1),(48,"I",1),
                  (56,"I",1200),(60,"I",800),(64,"Q",regsize),
                  (72,"I",LIVE_SIZE),(76,"I",640),(80,"I",240),
                  (84,"I",len(indices)),(104,"i",mailbox),(108,"I",1114368))
        for off, fmt, value in fields:
            struct.pack_into("<"+fmt, wire, off, value)
        self.assertEqual(len(wire), 128 + LIVE_SIZE + len(payload))
        return wire, pending

    def read_handoff(self, wire, *, checksum=True):
        wire = bytearray(wire)
        if checksum:
            struct.pack_into("<Q", wire, 120, 0)
            struct.pack_into("<Q", wire, 120, self.checksum(wire))
        fd = self.memfd("sparse-handoff")
        os.write(fd, wire)
        os.lseek(fd, 0, os.SEEK_SET)
        return self.lib.session_workspace_state_read(fd, 1)

    def test_cold_single_pane_reset_and_layout_keep_unused_ram_unowned(self):
        self.assertEqual(self.private_interior_pages(), 0)
        self.lib.workspace_tree_reset()
        self.assertEqual(self.mask.value, 0)
        self.assertEqual(self.private_interior_pages(), 0)
        self.assertEqual(self.lib.workspace_tree_add(0, 1), 0)
        self.assertEqual(self.mask.value, 1)
        self.assertEqual(self.pane_field(0, 240, "i"), -1)
        self.assertEqual(self.lib.workspace_tree_focus(63), -22)
        self.assertEqual(self.lib.workspace_tree_remove(63), -22)
        self.assertEqual(self.lib.workspace_tree_add(0, 2), -22)
        for _ in range(8):
            self.lib.workspace_tree_place(824, 456, 0)
        self.assertLessEqual(self.private_interior_pages(), 1)
        self.assertEqual(C.string_at(self.pane_address+63*PANE, PANE), bytes(PANE))
        self.assertEqual(self.lib.workspace_tree_add(63, 2), 0)
        self.assertEqual(self.mask.value, 1 | (1 << 63))
        self.assertEqual(self.pane_field(63, 240, "i"), -1)

    def test_reset_clears_only_initialized_records_and_reclaims_no_descriptors(self):
        self.lib.workspace_tree_reset()
        for index in (0, 63):
            self.assertEqual(self.lib.workspace_tree_add(index, 2), 0)
            C.memset(self.pane_address+index*PANE+584, 0x3c, 56)
        C.memset(self.pane_address+31*PANE, 0xa5, PANE)  # unowned canary
        fd = self.memfd("reset-does-not-own-fds")
        self.pane_field(0, 240, "i", fd)
        self.lib.workspace_tree_reset()
        self.assertEqual(self.mask.value, 0)
        for index in (0, 63):
            self.assertEqual(C.string_at(self.pane_address+index*PANE, PANE), bytes(PANE))
        self.assertEqual(C.string_at(self.pane_address+31*PANE, PANE), b"\xa5"*PANE)
        os.fstat(fd)

    def test_handoff_copies_owned_records_and_keeps_unused_reap_identity(self):
        wire, pending = self.handoff((0,), poison_unused=True)
        self.assertEqual(self.read_handoff(wire), 0)
        self.assertEqual(self.mask.value, 1)
        self.assertLessEqual(self.private_interior_pages(), 1)
        self.assertEqual(self.pane_field(0, 240, "i"), -1)
        self.assertEqual(self.pane_field(0, 244), 0)
        self.assertEqual(C.string_at(self.pane_address+PANE, 63*PANE), bytes(63*PANE))
        self.assertEqual(list(self.children), list(range(1000, 1064)))
        self.assertEqual(bytes(self.inputs[:len(pending[0])]), pending[0])
        self.assertEqual(self.model[9], 0)
        self.assertEqual(self.lib.workspace_tree_focus(63), -22)
        self.assertEqual(self.lib.workspace_tree_add(0, 2), -22)
        output = self.memfd("sparse-handoff-again")
        self.assertEqual(self.lib.session_workspace_state_write(output), 0)
        encoded = os.pread(output, 128+LIVE_SIZE+131200, 0)
        self.assertEqual(struct.unpack_from("<III", encoded, 72), (LIVE_SIZE, 640, 240))
        for index in range(1,64):
            offset = 128 + 64 + 127*24 + 32*4 + index*PANE
            self.assertEqual(struct.unpack_from("<I", encoded, offset+280)[0], 0)
            self.assertEqual(struct.unpack_from("<I", encoded, offset+568)[0], index+1000)

    def test_sparse_slots_stale_input_and_full_capacity_handoff(self):
        for indices, stale in (((63,0,31),0), (tuple(range(64)),None)):
            with self.subTest(indices=indices):
                # Closing a native window is separate from resetting topology.
                self.release()
                self.fds.clear()
                self.lib.workspace_tree_reset()
                wire, pending = self.handoff(indices, stale=stale)
                self.assertEqual(self.read_handoff(wire), 0)
                self.assertEqual(self.mask.value, sum(1 << index for index in indices))
                self.assertEqual(self.model[8], len(indices))
                self.assertEqual(self.model[9], indices[-1])
                for index in indices:
                    expected = b"" if index==stale else pending[index]
                    self.assertEqual(self.pane_field(index, 88), len(expected))
                    self.assertEqual(bytes(self.inputs[index*131200:index*131200+len(expected)]), expected)
                    self.assertEqual(self.pane_field(index, 240, "i"), -1)
                self.assertEqual(self.lib.workspace_tree_add(indices[0], 2), -22)

    def test_forged_handoff_failure_preserves_live_forest_then_valid_load_works(self):
        self.lib.workspace_tree_reset()
        self.assertEqual(self.lib.workspace_tree_add(31, 1), 0)
        self.model[7] = 0  # reader rejects active views; this is an unowned forest
        before = C.string_at(C.addressof(self.model), LIVE_SIZE)
        previous_mask = self.mask.value
        wire, _ = self.handoff((0,), poison_unused=True)
        pane = 128 + 64 + 127*24 + 32*4
        for offset, fmt, value in ((pane+280,"I",2),(pane+272,"i",127),
                                   (pane+544,"Q",CREATED+1),(84,"I",65)):
            with self.subTest(offset=offset):
                bad = bytearray(wire)
                struct.pack_into("<"+fmt, bad, offset, value)
                self.assertLess(self.read_handoff(bad), 0)
                self.assertEqual(C.string_at(C.addressof(self.model), LIVE_SIZE), before)
                self.assertEqual(self.mask.value, previous_mask)
        self.assertLess(self.read_handoff(wire[:-1], checksum=False), 0)
        self.assertEqual(C.string_at(C.addressof(self.model), LIVE_SIZE), before)
        self.assertEqual(self.read_handoff(wire), 0)
        self.assertEqual(self.mask.value, 1)
        self.assertEqual(C.string_at(self.pane_address+31*PANE, PANE), bytes(PANE))

    def test_cleanup_closes_only_used_pane_cache_even_when_fd_zero_is_valid(self):
        wire, _ = self.handoff((0,), poison_unused=True)
        self.assertEqual(self.read_handoff(wire), 0)
        for owned_zero in (False, True):
            child = os.fork()
            if child == 0:
                try:
                    marker = os.memfd_create("stdin-marker", 0)
                    os.dup2(marker, 0)
                    if marker:
                        os.close(marker)
                    owned = 0 if owned_zero else os.memfd_create("owned-cache", 0)
                    self.pane_field(0, 240, "i", owned)
                    self.lib.session_workspace_cleanup()
                    try:
                        os.fstat(owned)
                    except OSError:
                        pass
                    else:
                        os._exit(10)
                    if not owned_zero:
                        os.fstat(0)  # every unused P_CACHEFD is also zero
                    os._exit(0)
                except BaseException:
                    os._exit(11)
            _, status = os.waitpid(child, 0)
            self.assertEqual(status, 0, (owned_zero, status))



VIEW_STARTUP_ADAPTER = r"""
#include <stdint.h>
#include <unistd.h>
int test_channels[8], test_channel_count, test_channel_next;
int test_registry_fd = -1, test_acquire_status, test_probe_status;
int run_mode, session_observe, frontend_read_only;
unsigned initial_cols = 80, initial_rows = 24, term_cols = 80, term_rows = 24;
char *session_name, *session_target, *display_name, *authority_name, *window_title;
char *session_view_command;
char *session_view_expected;
static char *args[] = {"/bin/true", 0};
static char *environment[] = {"PATH=/usr/bin:/bin", 0};
char **child_argv = args, **process_env = environment;
static long open_backend(void) { return 0; }
static long close_backend(void) { return 0; }
void *test_backend[] = {open_backend, 0, 0, close_backend, 0};
void *active_backend = test_backend;
long session_connect_start(void) {
    if (test_channel_next >= test_channel_count) return -111;
    int result = dup(test_channels[test_channel_next++]);
    return result < 0 ? -9 : result;
}
long session_address_init(void) { return 0; }
long session_workspace_target_prepare(void) { return 0; }
long session_workspace_target_join(void) { return -38; }
long session_workspace_restore_cli(void) { return -38; }
long session_native_view_cli(void) { return -38; }
long mcp_cli(void) { return -38; }
long session_ssh_cli(void) { return -38; }
long session_attach_cli(void) { return -38; }
long session_reload_cli(void) { return -38; }
void session_theme_json(void) {}
void session_ssh_json(void) {}
uint64_t session_process_start(unsigned pid) { (void)pid; return 900123; }
long session_open_proc_fd(unsigned pid, unsigned fd, unsigned flags) {
    (void)pid; (void)fd; (void)flags;
    int result = dup(test_registry_fd);
    return result < 0 ? -9 : result;
}
long session_view_lock(void) { return 0; }
void session_view_unlock(void) {}
long session_view_acquire(void) { return test_acquire_status; }
long session_view_tty_probe(void) { return test_probe_status; }
"""


class ViewStartupScratch(unittest.TestCase):
    """Real launch/connect/exchange code through the successful ownership boundary.

    The assembly view entry stops immediately before session_theme_update;
    drawing, leases and registry discovery are outside this fixture. Socket I/O,
    response parsing, URI copies, retries and the two discard helpers are real.
    """

    @classmethod
    def setUpClass(cls):
        import shutil
        cls.temp = tempfile.TemporaryDirectory(prefix="ztty-view-startup-")
        cls.addClassCleanup(cls.temp.cleanup)
        cls.directory = Path(cls.temp.name)
        sources = {name: (ROOT / ("src/" + name + ".s")).read_text()
                   for name in ("session_cli", "session_io", "session_view",
                                "session_view_connect")}

        def between(text, first, last):
            start = text.index(first)
            return text[start:text.index(last, start)]

        io = sources["session_io"]
        io_text = ('.include "session.inc"\n.include "mcp-wire/json.inc"\n.text\n'
                   '.globl session_copy_z,session_send_all,session_read_line,session_exchange\n'
                   '.globl session_registry,session_registry_fd,session_token,session_reply_buffer\n'
                   + between(io, "session_copy_z:\n", "session_sleep_ms:\n")
                   + between(io, "session_send_all:\n", "# Shared mutex stores")
                   + between(io, "session_reply_discard_scratch:\n", ".section .rodata")
                   + io[io.index(".section .rodata"):]
                   + '\n.globl session_reply_discard_scratch\n'
                     '.pushsection .bss\n.globl test_reply_after\n'
                     'test_reply_after: .skip 16\n.popsection\n')
        cli_text = sources["session_cli"] + '''
.text
.globl test_cli_input_address,test_cli_id_address
test_cli_input_address: lea .Lc_rpc_input(%rip),%rax; ret
test_cli_id_address: lea .Lc_created_id(%rip),%rax; ret
'''
        connect = sources["session_view_connect"]
        connect_text = (connect[:connect.index("session_view_lock:\n")]
                        + connect[connect.index(".section .rodata"):])
        view = sources["session_view"]
        entry = between(view, "session_view_run:\n", "    call session_theme_update\n")
        view_text = ('.include "session_view.inc"\n.text\n.globl session_view_run\n'
                     + entry + '''
    xor %eax,%eax
    jmp test_view_return
.Lv_tty_error:
.Lv_setup_error:
    # The production branch must reach this without running either discard.
    mov $-22,%eax
test_view_return:
    pop %r13
    pop %r12
    pop %rbx
    ret
''' + view[view.index(".section .bss\n"):]
                     + '\n.globl session_view_state,session_view_preopened\n'
                       '.globl session_view_initial_history,session_view_initial_anchor\n')
        paths = []
        for name, content in (("cli", cli_text), ("io", io_text),
                              ("connect", connect_text), ("view", view_text)):
            path = cls.directory / (name + ".s")
            path.write_text(content)
            paths.append(str(path))
        adapter = cls.directory / "adapter.c"
        adapter.write_text(VIEW_STARTUP_ADAPTER)
        cls.shared = cls.directory / "startup.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-Wall", "-Wextra", "-Werror",
                        "-Wl,-Bsymbolic,-z,noexecstack,-z,defs",
                        "-Wa,--fatal-warnings,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),
                        *paths,
                        str(ROOT / "src/common.s"), str(adapter), str(DEPS / "lib/libmcp-wire.a"),
                        "-o", str(cls.shared)], check=True)

    def setUp(self):
        import shutil
        path = self.directory / (self._testMethodName + ".so")
        shutil.copyfile(self.shared, path)
        self.lib = C.CDLL(str(path))
        self.lib.session_exchange.argtypes = [C.c_void_p, C.c_size_t]
        self.lib.session_exchange.restype = C.c_void_p
        self.lib.session_view_run.argtypes = [C.c_void_p, C.c_uint]
        self.lib.session_view_run.restype = C.c_int
        self.lib.session_launch.restype = C.c_int
        self.lib.session_reply_discard_scratch.restype = C.c_int
        self.lib.mcp_json_emit.argtypes = [C.c_void_p]
        for name in ("test_cli_input_address", "test_cli_id_address"):
            getattr(self.lib, name).restype = C.c_void_p
        self.reply = C.addressof((C.c_ubyte * 1048576).in_dll(self.lib, "session_reply_buffer"))
        self.selector = C.addressof((C.c_ubyte * 4096).in_dll(self.lib, "session_view_selector"))
        self.view = C.addressof((C.c_ubyte * 240).in_dll(self.lib, "session_view_state"))
        self.first, self.last = (self.reply + 4095) & -4096, (self.reply + 1048576) & -4096
        self.assertLess(self.first, self.last)
        self.libc = C.CDLL(None, use_errno=True)
        for name in ("mincore", "mlock", "munlock", "munmap"):
            getattr(self.libc, name).argtypes = [C.c_void_p, C.c_size_t] + (
                [C.c_void_p] if name == "mincore" else [])
        self.fds, self.channels, self.threads, self.errors, self.requests = [], [], [], [], []
        self.addCleanup(self.release)

    def release(self):
        for channel in self.channels:
            channel.close()
        for thread in self.threads:
            thread.join(3)
        self.close_view_mapping()
        for fd in self.fds:
            os.close(fd)

    def close_view_mapping(self):
        registry = C.c_void_p.in_dll(self.lib, "session_registry").value
        if registry:
            self.libc.munmap(registry, 4096 + 64 * SLOT)
            C.c_void_p.in_dll(self.lib, "session_registry").value = None
        attached = C.c_int.from_address(self.view + 32).value
        if attached >= 0 and C.c_uint.from_address(self.view + 156).value:
            os.close(attached)
        C.c_int.from_address(self.view + 32).value = -1
        C.c_uint.from_address(self.view + 156).value = 0

    def scalar(self, name, value):
        C.c_int.in_dll(self.lib, name).value = value

    def exchange_fixture(self, replies):
        import socket
        import threading
        descriptors = (C.c_int * 8).in_dll(self.lib, "test_channels")
        self.scalar("test_channel_count", len(replies))
        self.scalar("test_channel_next", 0)
        for index, reply in enumerate(replies):
            client, server = socket.socketpair()
            client.setsockopt(socket.SOL_SOCKET, socket.SO_RCVTIMEO, struct.pack("ll", 2, 0))
            server.settimeout(2)
            self.channels.extend((client, server))
            descriptors[index] = client.fileno()
            def serve(server=server, reply=reply, index=index):
                try:
                    request = bytearray()
                    while b"\n" not in request:
                        block = server.recv(65536)
                        if not block:
                            raise AssertionError("exchange closed before complete request")
                        request.extend(block)
                    self.requests.append((index, json.loads(request.split(b"\n", 1)[0])))
                    server.sendall(reply + b"\n")
                except BaseException as exc:
                    self.errors.append(exc)
            thread = threading.Thread(target=serve, daemon=True)
            self.threads.append(thread)
            thread.start()

    def finish_exchange(self):
        for thread in self.threads:
            thread.join(3)
            self.assertFalse(thread.is_alive(), "bounded transport fixture timed out")
        self.assertEqual(self.errors, [])

    def registry(self, uri=b"ztty://local/owned-view"):
        fd = os.memfd_create("view-startup-registry", 0)
        self.fds.append(fd)
        os.ftruncate(fd, 4096 + 64 * SLOT)
        os.pwrite(fd, struct.pack("<QII", 0x315353455954545A, 1, os.getpid()), 0)
        os.pwrite(fd, struct.pack("<II", 80, 24), 4096 + 44)
        os.pwrite(fd, uri + b"\0", 4096 + 496)
        self.scalar("test_registry_fd", fd)
        return json.dumps(dict(ok=True, result=dict(broker_pid=os.getpid(),
            shared_fd=fd, id=0x123456789, offset=4096)), separators=(",", ":")).encode()

    def resident(self):
        present = (C.c_ubyte * ((self.last - self.first) // 4096))()
        self.assertEqual(self.libc.mincore(self.first, self.last - self.first, present), 0)
        return sum(bool(value & 1) for value in present)

    def test_01_discard_preserves_both_partial_pages_and_neighbor_canaries(self):
        C.memset(self.reply - 16, 0x39, 16)
        C.memset(self.reply, 0xA5, 1048576)
        C.memset(self.reply + 1048576, 0x71, 16)
        self.assertGreater(self.resident(), 0)
        for _ in range(2):
            self.assertEqual(self.lib.session_reply_discard_scratch(), 0)
            self.assertEqual(self.resident(), 0)
            self.assertEqual(C.string_at(self.reply - 16, 16), b"\x39" * 16)
            self.assertEqual(C.string_at(self.reply, self.first - self.reply),
                             b"\xa5" * (self.first - self.reply))
            self.assertEqual(C.string_at(self.last, self.reply + 1048576 - self.last),
                             b"\xa5" * (self.reply + 1048576 - self.last))
            self.assertEqual(C.string_at(self.reply + 1048576, 16), b"\x71" * 16)

    def test_02_exchange_keeps_borrowed_numbers_until_explicit_release_and_reuses(self):
        raw = (b'{"padding":"' + b"p" * 8192
               + b'","numbers":[18446744073709551616,-12.5e+2]}')
        for _ in range(2):
            self.exchange_fixture([raw])
            tree = self.lib.session_exchange(b"{}", 2)
            self.assertTrue(tree)
            self.finish_exchange()
            self.assertGreater(self.resident(), 0)
            self.lib.mcp_json_begin()
            self.lib.mcp_json_emit(tree)
            size = C.c_uint64.in_dll(self.lib, "mcp_json_output_length").value
            output = C.addressof(C.c_ubyte.in_dll(self.lib, "mcp_json_output"))
            self.assertEqual(C.string_at(output, size), raw)
            self.assertEqual(self.lib.mcp_json_discard_scratch(), 0)
            self.assertEqual(self.lib.session_reply_discard_scratch(), 0)
            self.assertEqual(self.resident(), 0)

    def test_03_native_launch_uri_alias_and_successful_connect_discard(self):
        self.assertEqual(self.selector, self.lib.test_cli_input_address())
        self.assertNotEqual(self.selector, self.reply)
        uri = "ztty://local/created-session"
        self.exchange_fixture([json.dumps(dict(ok=True, result=dict(id=37, uri=uri))).encode(),
                               self.registry()])
        C.memset(self.first, 0x7C, 8192)
        self.assertEqual(self.lib.session_launch(), 0)
        self.finish_exchange()
        self.assertEqual(sorted(self.requests)[1][1]["session"], uri)
        self.assertEqual(C.string_at(self.selector), b"ztty://local/owned-view")
        self.assertEqual(C.c_uint64.from_address(self.lib.test_cli_id_address()).value, 37)
        self.assertEqual(self.resident(), 0)

    def test_04_selector_full_capacity_and_failed_copy_does_not_discard(self):
        canary = b"capacity-guard!!"
        C.memmove(self.selector + 4096, canary, len(canary))
        self.exchange_fixture([self.registry()])
        valid = C.create_string_buffer(b"s" * 4095)
        self.assertEqual(self.lib.session_view_run(valid, 0), 0)
        self.finish_exchange()
        self.assertEqual(self.requests[0][1]["session"], "s" * 4095)
        self.assertEqual(C.string_at(self.selector + 4096, len(canary)), canary)
        self.close_view_mapping()
        C.memset(self.first, 0x3D, 4096)
        invalid = C.create_string_buffer(b"x" * 4096)
        self.assertLess(self.lib.session_view_run(invalid, 0), 0)
        self.assertEqual(C.string_at(self.first, 4096), b"\x3d" * 4096)
        self.assertEqual(C.string_at(self.selector + 4096, len(canary)), canary)

    def test_05_retry_preserves_selector_until_create_and_second_lookup(self):
        self.exchange_fixture([b'{"ok":false,"error":"missing"}',
                               b'{"ok":true,"result":{"created":true}}', self.registry()])
        self.assertEqual(self.lib.session_view_run(b"retry-name", 8), 0)
        self.finish_exchange()
        requests = [request for _, request in sorted(self.requests)]
        self.assertEqual([request["op"] for request in requests], ["__view", "create", "__view"])
        self.assertEqual([requests[0]["session"], requests[1]["name"], requests[2]["session"]],
                         ["retry-name"] * 3)
        self.assertEqual(self.resident(), 0)

    def test_06_connect_failure_and_advice_failure_preserve_live_values(self):
        C.memset(self.first, 0x5E, 4096)
        self.scalar("test_channel_count", 0)
        # Transport failure reports the existing generic error; it must not trim.
        saved = os.dup(2)
        null = os.open(os.devnull, os.O_WRONLY)
        try:
            os.dup2(null, 2)
            self.assertLess(self.lib.session_view_run(b"missing", 0), 0)
        finally:
            os.dup2(saved, 2)
            os.close(saved)
            os.close(null)
        self.assertEqual(C.string_at(self.first, 4096), b"\x5e" * 4096)
        self.exchange_fixture([self.registry()])
        self.scalar("test_acquire_status", -13)
        self.assertLess(self.lib.session_view_run(b"denied", 0), 0)
        self.finish_exchange()
        self.assertGreater(self.resident(), 0)
        C.memset(self.first, 0x6D, 4096)
        if self.libc.mlock(self.first, 4096):
            self.skipTest(f"mlock unavailable: errno {C.get_errno()}")
        try:
            self.assertEqual(self.lib.session_reply_discard_scratch(), 0)
            self.assertEqual(C.string_at(self.first, 4096), b"\x6d" * 4096)
        finally:
            self.assertEqual(self.libc.munlock(self.first, 4096), 0)



BROKER_OUTPUT_ADAPTER = r"""
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <netinet/in.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
char **process_env;
int session_view_is_mux, test_daemon_pid;
void session_wake(void) { _exit(90); }
extern unsigned char mcp_json_output[4194304];
extern uint64_t mcp_json_output_length;
extern long session_start_server(void);
extern void *session_registry;
extern void mcp_json_begin(void), mcp_json_z(const char *), mcp_json_u64(uint64_t), mcp_json_emit(void *);
extern void mcp_json_put(const char *, size_t);
static pid_t owned_daemon;
static void deadline(int unused) {
    (void)unused;
    if (owned_daemon > 0) kill(owned_daemon, SIGKILL);
    _exit(124);
}
void session_reload_broker_tick(void) {}
void session_broker_dispatch(void *tree) {
    unsigned char pages[4] = {0};
    unsigned resident = mincore(mcp_json_output, 4 * 4096, pages) ? 99 : 0;
    for (unsigned i=0; i<4; i++) resident += !!(pages[i] & 1);
    mcp_json_begin();
    mcp_json_z("{\"broker_pid\":");
    mcp_json_u64(*(uint32_t *)((unsigned char *)session_registry + 12));
    mcp_json_z(",\"inherited_output_resident\":"); mcp_json_u64(resident);
    mcp_json_z(",\"request\":"); mcp_json_emit(tree); mcp_json_z("}");
}
int main(void) {
    int result = 1;
    char address_name[80], environment[96];
    snprintf(address_name, sizeof(address_name), "ztty-output-fork-test-%ld", (long)getpid());
    snprintf(environment, sizeof(environment), "@%s", address_name);
    unsetenv("ZTTY_SESSION_TCP"); unsetenv("ZTTY_SESSION_TOKEN");
    if (setenv("ZTTY_SOCKET", environment, 1)) return 2;
    struct sockaddr_storage target = {0};
    struct sockaddr_un *local = (struct sockaddr_un *)&target;
    local->sun_family=AF_UNIX;
    size_t name_length=strlen(address_name);
    memcpy(local->sun_path+1,address_name,name_length);
    socklen_t target_length=(socklen_t)(sizeof(local->sun_family)+1+name_length);
    int family=AF_UNIX;
    int probe=socket(family,SOCK_STREAM|SOCK_CLOEXEC,0);
    if (probe<0 || bind(probe,(struct sockaddr *)&target,target_length)) {
        int problem=errno;
        if (probe>=0) close(probe);
        if (problem!=EPERM && problem!=EAFNOSUPPORT) return 2;
        // Match the existing suite's explicit private loopback transport on
        // sandboxes that allow TCP but do not permit abstract Unix listeners.
        memset(&target,0,sizeof(target)); family=AF_INET;
        struct sockaddr_in *inet=(struct sockaddr_in *)&target;
        inet->sin_family=AF_INET; inet->sin_addr.s_addr=htonl(INADDR_LOOPBACK);
        target_length=sizeof(*inet);
        probe=socket(family,SOCK_STREAM|SOCK_CLOEXEC,0);
        if (probe<0 || bind(probe,(struct sockaddr *)&target,target_length) ||
            getsockname(probe,(struct sockaddr *)&target,&target_length)) return 2;
        char port[16],token[65]; unsigned char random[32];
        if (getrandom(random,sizeof(random),0)!=(ssize_t)sizeof(random)) return 2;
        for (unsigned i=0;i<sizeof(random);i++) snprintf(token+i*2,3,"%02x",random[i]);
        snprintf(port,sizeof(port),"%u",ntohs(inet->sin_port));
        if (setenv("ZTTY_SESSION_TCP",port,1) || setenv("ZTTY_SESSION_TOKEN",token,1)) return 2;
    }
    close(probe);
    process_env = environ;
    signal(SIGALRM, deadline); alarm(8);
    char original[16384]; memset(original, 'P', sizeof(original));
    memcpy(original, "{\"request\":\"", 12);
    original[sizeof(original)-2]='\"'; original[sizeof(original)-1]='}';
    mcp_json_begin(); mcp_json_put(original, sizeof(original));
    long started = session_start_server();
    if (started != 0) { fprintf(stderr, "session_start_server: %ld\n", started); goto done; }
    owned_daemon=test_daemon_pid;
    if (owned_daemon<=0) { result=3; goto done; }
    if (mcp_json_output_length != sizeof(original) || memcmp(mcp_json_output, original, sizeof(original))) {
        result = 4; goto done;
    }
    for (unsigned iteration=0; iteration<3; iteration++) {
        int channel = -1;
        for (unsigned attempt=0; attempt<200; attempt++) {
            channel = socket(family, SOCK_STREAM | SOCK_CLOEXEC, 0);
            if (channel < 0) break;
            if (!connect(channel, (struct sockaddr *)&target, target_length)) break;
            close(channel); channel=-1; usleep(1000);
        }
        if (channel < 0) { result=5; goto done; }
        struct timeval timeout = {.tv_sec=2};
        setsockopt(channel, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        if (iteration==1) {
            // A peer with incomplete JSON/closed output must not hurt the listener.
            (void)send(channel, "{broken", 7, MSG_NOSIGNAL);
            close(channel);
            continue;
        }
        char request[160];
        int count=snprintf(request,sizeof(request),
            "{\"seq\":%u,\"number\":18446744073709551616}\n",iteration);
        if (send(channel,request,(size_t)count,MSG_NOSIGNAL)!=count) {
            close(channel); result=6; goto done;
        }
        char response[1024]; size_t used=0;
        while (used<sizeof(response)-1) {
            ssize_t n=read(channel,response+used,sizeof(response)-1-used);
            if (n<0 && errno==EINTR) continue;
            if (n<=0) break;
            used+=(size_t)n;
            if (memchr(response,'\n',used)) break;
        }
        close(channel); response[used]=0;
        char expected[256];
        snprintf(expected,sizeof(expected),
            "{\"broker_pid\":%ld,\"inherited_output_resident\":0,\"request\":{\"seq\":%u,\"number\":18446744073709551616}}\n",
            (long)owned_daemon,iteration);
        if (strcmp(response,expected)) { result=7; goto done; }
        if (mcp_json_output_length!=sizeof(original) || memcmp(mcp_json_output,original,sizeof(original))) {
            result=8; goto done;
        }
    }
    result=0;
done:
    if (owned_daemon>0) {
        kill(owned_daemon, result ? SIGKILL : SIGTERM);
        int status;
        while (waitpid(owned_daemon,&status,0)<0 && errno==EINTR) {}
        owned_daemon=0;
    }
    alarm(0);
    return result;
}
"""


class BrokerStartupOutput(unittest.TestCase):
    def test_daemon_fork_releases_inherited_output_and_keeps_accepting(self):
        # Keep the complete production daemon startup, accept/fork loop and peer
        # read/send/exit path. Only semantic dispatch and reload are adapters.
        source = (ROOT / "src/session_broker.s").read_text()
        prefix = source[:source.index("# Request tree -> mcp_json_output envelope.")]
        # Record only the real first fork's return PID for bounded cleanup. This
        # test-only MOV preserves flags/registers and every production branch.
        fork = "    mov $57,%eax\n    syscall\n"
        self.assertEqual(prefix.count(fork), 2)
        prefix = prefix.replace(fork, fork + "    mov %eax,test_daemon_pid(%rip)\n", 1)
        suffix = source[source.index(".section .rodata"):]
        with tempfile.TemporaryDirectory(prefix="ztty-broker-output-") as temp:
            folder = Path(temp)
            assembly = folder / "broker.s"
            assembly.write_text(prefix + suffix)
            adapter = folder / "adapter.c"
            adapter.write_text(BROKER_OUTPUT_ADAPTER)
            binary = folder / "broker-output"
            subprocess.run(["cc", "-no-pie", "-O2", "-Wall", "-Wextra", "-Werror",
                            "-Wl,-z,noexecstack", "-Wa,--fatal-warnings,-I" + str(ROOT / "include"), "-Wa,-I" + str(DEPS / "include"),
                            str(assembly), str(ROOT / "src/session_io.s"),
                            str(ROOT / "src/common.s"),
                            str(adapter), str(DEPS / "lib/libmcp-wire.a"),
                            "-o", str(binary)], check=True)
            completed = subprocess.run([str(binary)], capture_output=True, timeout=10)
            self.assertEqual(completed.returncode, 0, completed.stderr.decode(errors="replace"))


if __name__ == "__main__":
    unittest.main()
