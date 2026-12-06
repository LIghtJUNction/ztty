#!/usr/bin/env python3
"""Exercise real persistent PTYs and bounded attachment I/O.

Only the private broker, clients, and session children created here are closed.
--unix selects the normal same-user transport and is required on Linux CI.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import unittest

from test_asm_sessions import BrokerTests

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tests"))
from ssh_mux import TerminalClient
sys.path.pop(0)


class AttachTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        BrokerTests.setUpClass()
        cls.fixture = BrokerTests

    @classmethod
    def tearDownClass(cls):
        BrokerTests.tearDownClass()

    def setUp(self):
        self.clients = []
        self.names = []

    def tearDown(self):
        for client in self.clients:
            client.stop()
        for name in self.names:
            try:
                self.fixture.rpc(dict(op="control", session=name, action="acquire", takeover=True))
                self.fixture.rpc(dict(op="close", session=name))
            except (OSError, AssertionError):
                pass

    def wait_for(self, predicate, timeout=5):
        deadline = time.monotonic() + timeout
        value = None
        while time.monotonic() < deadline:
            for client in self.clients:
                client.pump()
            value = predicate()
            if value:
                return value
            time.sleep(.005)
        self.fail(f"condition timed out: {value!r}; clients={[c.diagnostic() for c in self.clients]}")

    def start(self, name, command=None, observe=False, takeover=False, **geometry):
        argv = [self.fixture.binary, "mux", "attach"]
        if observe:
            argv.append("--observe")
        if takeover:
            argv.append("--takeover")
        argv.append(name)
        if command:
            argv += ["--", *command]
        client = TerminalClient(argv, self.fixture.env, **geometry)
        self.clients.append(client)
        if name not in self.names:
            self.names.append(name)
        return client

    def info(self, name):
        result = self.fixture.wire(dict(op="info", session=name))
        return result.get("result") if result.get("ok") else None

    def path(self, name):
        return self.fixture.root / (self._testMethodName + "-" + name)

    def test_final_frame_eof_before_status_and_no_command_rerun(self):
        starts = self.path("starts")
        source = ("import os,time;open(%r,'ab',buffering=0).write(b'x');"
                  "os.write(1,b'FINAL_FRAME_42');os.close(0);os.close(1);os.close(2);"
                  "time.sleep(.12);os._exit(42)") % str(starts)
        command = [sys.executable, "-c", source]
        client = self.start("completed", command)
        self.assertEqual(client.wait(5), 42, client.diagnostic())
        self.assertIn(b"FINAL_FRAME_42", client.tail)
        first = self.info("completed")
        self.assertTrue(first["output_eof"])
        self.assertEqual(first["exit_code"], 42)
        again = self.start("completed", command)
        self.assertEqual(again.wait(5), 42, again.diagnostic())
        self.assertIn(b"FINAL_FRAME_42", again.tail)
        self.assertEqual(starts.read_bytes(), b"x")
        current = self.info("completed")
        for key in ("id", "created_at", "uri", "pid", "broker_pid"):
            self.assertEqual(first[key], current[key])

    def test_writer_observer_takeover_resize_and_detach(self):
        first = self.start("shared", ["/bin/sh", "-i"])
        original = self.wait_for(lambda: self.info("shared"))
        self.wait_for(lambda: first.bytes_received)
        rejected = self.start("shared")
        self.assertNotEqual(rejected.wait(3), 0)
        observer = self.start("shared", observe=True, cols=43, rows=11)
        self.wait_for(lambda: observer.bytes_received)
        forbidden = self.path("forbidden")
        accepted = self.path("accepted")
        observer.send("printf no > " + str(forbidden) + "\n")
        first.send("printf yes > " + str(accepted) + "\n")
        self.wait_for(accepted.exists)
        self.assertEqual(accepted.read_bytes(), b"yes")
        self.assertFalse(forbidden.exists())
        current = self.info("shared")
        self.assertEqual((current["cols"], current["rows"]), (80, 24))
        self.assertEqual(current["input_owner"], original["input_owner"])
        observer.send(b"\x1d")
        self.assertEqual(observer.wait(3), 0)
        takeover = self.start("shared", takeover=True)
        self.wait_for(lambda: self.info("shared")["input_owner"] != original["input_owner"])
        self.assertNotEqual(first.wait(3), 0)
        takeover.resize(93, 31)
        self.wait_for(lambda: (self.info("shared")["cols"], self.info("shared")["rows"]) == (93, 31))
        geometry = self.path("geometry")
        takeover.send("stty size > " + str(geometry) + "\n")
        self.wait_for(lambda: geometry.exists() and geometry.read_bytes() == b"31 93\n")
        takeover.send(b"\x1d")
        self.assertEqual(takeover.wait(3), 0)
        current = self.info("shared")
        self.assertIsNone(current["input_owner"])
        self.assertEqual(current["pid"], original["pid"])
        resumed = self.start("shared")
        self.wait_for(lambda: resumed.bytes_received)
        self.assertEqual(self.info("shared")["pid"], original["pid"])
        resumed.send(b"\x1d")
        self.assertEqual(resumed.wait(3), 0)

    def test_large_binary_paste_then_detach_drains_every_byte(self):
        payload = ((bytes(i for i in range(256) if i != 29) * 2057) + b"binary-tail")[:524425]
        destination = self.path("binary")
        source = ("import os,tty,time;tty.setraw(0);os.write(1,b'READY_BINARY');"
                  "time.sleep(.4);f=open(%r,'wb',buffering=0);left=%d;"
                  "exec('while left:\\n b=os.read(0,min(left,8192));f.write(b);left-=len(b)');"
                  "os.write(1,b'DRAINED_BINARY');time.sleep(10)") % (str(destination), len(payload))
        client = self.start("binary", [sys.executable, "-c", source])
        self.wait_for(lambda: b"READY_BINARY" in client.tail)
        client.send(payload + b"\x1d")
        self.assertEqual(client.wait(6), 0, client.diagnostic())
        self.wait_for(lambda: destination.exists() and destination.stat().st_size == len(payload))
        self.assertEqual(hashlib.sha256(destination.read_bytes()).digest(), hashlib.sha256(payload).digest())
        self.assertIsNone(self.info("binary")["input_owner"])

    def test_kitty_detach_split_and_release_preserved(self):
        destination = self.path("keys")
        payload = b"\x00\xff\x1b[93;5:3uEND"
        source = ("import os,tty,time;tty.setraw(0);os.write(1,b'KEY_READY');"
                  "f=open(%r,'wb',buffering=0);left=%d;"
                  "exec('while left:\\n b=os.read(0,left);f.write(b);left-=len(b)');time.sleep(10)") % (str(destination),len(payload))
        client = self.start("keys", [sys.executable, "-c", source])
        self.wait_for(lambda: b"KEY_READY" in client.tail)
        client.send(payload)
        self.wait_for(lambda: destination.exists() and destination.stat().st_size == len(payload))
        self.assertEqual(destination.read_bytes(), payload)
        for part in (b"\x1b[", b"93;", b"5u"):
            client.send(part)
            time.sleep(.005)
        self.assertEqual(client.wait(3), 0, client.diagnostic())

    def test_abandoned_lease_recovers_without_restarting_child(self):
        first = self.start("abandoned", ["/bin/sh", "-i"])
        original = self.wait_for(lambda: self.info("abandoned"))
        self.wait_for(lambda: first.bytes_received)
        os.kill(first.pid, signal.SIGKILL)
        self.assertEqual(first.wait(3), -signal.SIGKILL)
        resumed = self.start("abandoned")
        self.wait_for(lambda: resumed.bytes_received)
        current = self.info("abandoned")
        self.assertEqual(current["pid"], original["pid"])
        self.assertNotEqual(current["input_owner"], original["input_owner"])
        resumed.send(b"\x1d")
        self.assertEqual(resumed.wait(3), 0)

    def test_idle_view_parks_and_slow_output_still_handles_sigterm(self):
        client = self.start("idle", ["/bin/sh", "-i"])
        self.wait_for(lambda: client.bytes_received)
        time.sleep(.1)
        fields = Path(f"/proc/{client.pid}/stat").read_text().split()
        before = int(fields[13]) + int(fields[14])
        time.sleep(.25)
        fields = Path(f"/proc/{client.pid}/stat").read_text().split()
        after = int(fields[13]) + int(fields[14])
        self.assertLessEqual(after - before, 3)
        client.send("while :; do printf '%080d\\n' 1; done\n")
        time.sleep(.15)
        os.kill(client.pid, signal.SIGTERM)
        self.assertEqual(client.wait(3), 143, client.diagnostic())
        self.assertIsNone(self.info("idle")["input_owner"])
        self.assertTrue(self.info("idle")["running"])

    def test_frame_and_watch_have_semantic_history_and_change_notifications(self):
        source = "printf '\\033[31mred\\033[0m\\n'; sleep 10"
        created = self.fixture.rpc(dict(op="create", name="frame", command=["/bin/sh","-c",source], cols=12, rows=4))
        self.names.append("frame")
        self.wait_for(lambda: "red" in self.fixture.rpc(dict(op="read", session="frame"))["screen"])
        frame = self.fixture.rpc(dict(op="terminal-frame", session="frame"))
        self.assertEqual(frame["cols"], 12)
        self.assertEqual(frame["rows"], 4)
        self.assertIn("red", "".join(frame["lines"]))
        self.assertEqual(frame["session"]["pid"], created["pid"])
        self.assertIn("revision", frame)
        self.assertIn("control_epoch", frame)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/ztty")
    parser.add_argument("--unix", action="store_true")
    parser.add_argument("tests", nargs="*")
    args = parser.parse_args()
    BrokerTests.binary = str(args.binary.resolve(strict=True))
    BrokerTests.unix = args.unix
    suite = unittest.defaultTestLoader.loadTestsFromNames(args.tests, AttachTests) if args.tests else unittest.defaultTestLoader.loadTestsFromTestCase(AttachTests)
    return 0 if unittest.TextTestRunner(verbosity=2).run(suite).wasSuccessful() else 1


if __name__ == "__main__":
    raise SystemExit(main())
