#!/usr/bin/env python3
"""Exercise persistent assembly workers through their real broker transport.

The default private loopback fixture needs a fresh random secret. --unix instead
uses a private same-user abstract address and is required by normal Linux CI.
Only PIDs and sessions created by this fixture are signaled or closed.
"""
from __future__ import annotations

import argparse
import base64
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest


class BrokerTests(unittest.TestCase):
    binary: str
    unix: bool

    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory(prefix="ztty-asm-sessions-")
        cls.root = Path(cls.folder.name)
        cls.env = os.environ.copy()
        cls.env.pop("ZTTY_SESSION_TCP", None)
        cls.env.pop("ZTTY_SESSION_TOKEN", None)
        cls.token = None
        if cls.unix:
            cls.address = "\0ztty-asm-test-" + secrets.token_hex(12)
            cls.env["ZTTY_SOCKET"] = "@" + cls.address[1:]
        else:
            with socket.socket() as reserve:
                reserve.bind(("127.0.0.1", 0))
                port = reserve.getsockname()[1]
            cls.address = ("127.0.0.1", port)
            cls.token = secrets.token_hex(32)
            cls.env.update(ZTTY_SESSION_TCP=str(port), ZTTY_SESSION_TOKEN=cls.token)
        started = subprocess.run([cls.binary, "list"], env=cls.env,
                                 capture_output=True, timeout=6, check=True)
        cls.broker_pid = json.loads(started.stdout)["broker_pid"]
        cls.serial = 0
        cls.sessions = []

    @classmethod
    def tearDownClass(cls):
        for uri in cls.sessions:
            try:
                cls.rpc({"op": "control", "session": uri, "action": "acquire",
                         "takeover": True})
                cls.rpc({"op": "close", "session": uri})
            except (OSError, AssertionError):
                pass
        try:
            os.kill(cls.broker_pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        cls.folder.cleanup()

    @classmethod
    def wire(cls, request):
        if cls.token is not None:
            request = dict(request, _token=request.get("_token", cls.token))
        family = socket.AF_UNIX if cls.unix else socket.AF_INET
        with socket.socket(family, socket.SOCK_STREAM) as channel:
            channel.settimeout(6)
            channel.connect(cls.address)
            channel.sendall(json.dumps(request, ensure_ascii=False).encode() + b"\n")
            data = bytearray()
            while b"\n" not in data:
                block = channel.recv(65536)
                if not block:
                    raise AssertionError("broker disconnected before its response")
                data.extend(block)
                if len(data) > 1048576:
                    raise AssertionError("response exceeded broker frame limit")
        return json.loads(data.split(b"\n", 1)[0])

    @classmethod
    def rpc(cls, request, error=False):
        value = cls.wire(request)
        if value.get("ok") is (not error):
            return value["error"] if error else value["result"]
        raise AssertionError(value)

    def create(self, command, **options):
        type(self).serial += 1
        name = options.pop("name", "test-" + str(self.serial))
        created = self.rpc(dict(op="create", name=name, command=command,
                               cols=20, rows=4, **options))
        self.sessions.append(created["uri"])
        return created

    @staticmethod
    def identity(created):
        return {key: created[key] for key in ("uri", "id", "created_at", "broker_pid")}

    def read_until(self, created, predicate, timeout=4, **kwargs):
        deadline = time.monotonic() + timeout
        result = None
        while time.monotonic() < deadline:
            result = self.rpc(dict(op="read", session=created["uri"], **kwargs))
            if predicate(result):
                return result
            time.sleep(.01)
        self.fail(f"output condition not reached: {result}")

    def test_child_is_a_real_persistent_pty_with_exit_status(self):
        command = "printf 'tty='; test -t 0 && test -t 1 && test -t 2 && printf yes; printf '\\n'; exit 7"
        created = self.create(["/bin/sh", "-c", command])
        value = self.read_until(created, lambda v: v["output_eof"])
        self.assertEqual(value["output"], "tty=yes\r\n")
        self.assertEqual(base64.b64decode(value["output_base64"]), b"tty=yes\r\n")
        self.assertEqual(value["exit_code"], 7)
        self.assertFalse(value["running"])
        self.assertEqual(value["pid"], created["pid"])
        again = subprocess.run([self.binary, "info", created["uri"]], env=self.env,
                               capture_output=True, timeout=3, check=True)
        self.assertEqual(json.loads(again.stdout)["exit_code"], 7)

    def test_startup_release_preserves_child_args_environment_and_cwd(self):
        name = "startup-copy-" + secrets.token_hex(4)
        directory = self.root / name
        directory.mkdir()
        argument = "0123456789abcdef" * 1024 + "中文🙂"
        sentinel = "environment-" * 1024
        child = r'''import hashlib,json,os,sys
print(json.dumps(dict(arg=hashlib.sha256(os.fsencode(sys.argv[1])).hexdigest(),
                     env=hashlib.sha256(os.fsencode(os.environ["ZTTY_STARTUP_SENTINEL"])).hexdigest(),
                     cwd=os.getcwd())))
'''
        command = [sys.executable, "-c", child, argument]
        environment = ["PATH=/usr/bin:/bin", "LC_ALL=C.UTF-8",
                       "ZTTY_STARTUP_SENTINEL=" + sentinel]
        self.rpc(dict(op="create", name=name, command=command, _env=environment,
                      cwd=str(directory / "missing")), error=True)
        created = self.create(command, name=name, _env=environment, cwd=str(directory))
        value = self.read_until(created, lambda result: result["output_eof"])
        self.assertEqual(value["exit_code"], 0)
        self.assertEqual(json.loads(value["output"]), dict(
            arg=hashlib.sha256(argument.encode()).hexdigest(),
            env=hashlib.sha256(sentinel.encode()).hexdigest(), cwd=str(directory)))
        self.assertEqual(value["name"], name)
        self.assertEqual(value["pid"], created["pid"])

    def test_child_reports_ztty_identity_without_inherited_terminal_duplicates(self):
        keys = ("TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION")
        version = subprocess.run([self.binary, "--version"], capture_output=True,
                                 text=True, check=True, timeout=3).stdout.strip().split()[1]
        child = r'''import json,os
keys=("TERM","COLORTERM","TERM_PROGRAM","TERM_PROGRAM_VERSION")
entries=open("/proc/self/environ","rb").read().split(b"\0")
print(json.dumps(dict(values={key:os.environ.get(key) for key in keys},
                      counts={key:sum(entry.startswith(key.encode()+b"=") for entry in entries) for key in keys},
                      sentinel=os.environ.get("TERM_PROGRAM_SENTINEL"))))
'''
        environment = ["PATH=/usr/bin:/bin", "TERM=vt100", "COLORTERM=outside",
                       "TERM_PROGRAM=outside-terminal", "TERM_PROGRAM_VERSION=old",
                       "TERM_PROGRAM_SENTINEL=preserved"]
        created = self.create([sys.executable, "-c", child], _env=environment)
        value = self.read_until(created, lambda result: result["output_eof"])
        self.assertEqual(value["exit_code"], 0)
        self.assertEqual(json.loads(value["output"]), dict(
            values=dict(TERM="xterm-256color", COLORTERM="truecolor",
                        TERM_PROGRAM="ztty-kitty-graphics", TERM_PROGRAM_VERSION=version),
            counts={key: 1 for key in keys}, sentinel="preserved"))

    def test_control_requires_explicit_takeover_and_preserves_child(self):
        created = self.create(["/bin/cat"], _actor="operator:a")
        uri = created["uri"]
        self.rpc(dict(op="write", session=uri, data="no\n", _actor="operator:b"), error=True)
        self.rpc(dict(op="control", session=uri, action="acquire", _actor="operator:b"), error=True)
        claimed = self.rpc(dict(op="control", session=uri, action="acquire", takeover=True,
                                _actor="operator:b"))
        self.assertEqual(claimed["pid"], created["pid"])
        self.assertEqual(claimed["input_owner"], "operator:b")
        self.rpc(dict(op="write", session=uri, data="wrong\n", _actor="operator:a"), error=True)
        self.rpc(dict(op="write", session=uri, data="accepted\n", _actor="operator:b"))
        self.read_until(created, lambda v: "accepted" in v["output"])
        released = self.rpc(dict(op="control", session=uri, action="release", _actor="operator:b"))
        self.assertIsNone(released["input_owner"])
        self.rpc(dict(op="close", session=uri, _actor="operator:b"), error=True)
        self.rpc(dict(op="control", session=uri, action="acquire"))

    def test_name_namespace_and_immutable_uri_identity(self):
        name = "same-name-" + secrets.token_hex(4)
        first = self.create(["/bin/sleep", "20"], name=name, _origin="mcp/stdio")
        second = self.create(["/bin/sleep", "20"], name=name, _origin="mcp/http")
        self.rpc(dict(op="info", session=name), error=True)
        self.assertNotEqual(first["uri"], second["uri"])
        self.rpc(dict(op="rename", session=first["uri"], name=name + "-renamed"))
        value = self.rpc(dict(op="read", session=first["uri"], expected_session=self.identity(first)))
        self.assertEqual(value["name"], name + "-renamed")
        self.assertEqual(value["uri"], first["uri"])
        stale = self.identity(first) | {"id": first["id"] + 1}
        self.rpc(dict(op="write", session=first["uri"], data="x", expected_session=stale), error=True)

    def test_deferred_read_does_not_block_another_client_write(self):
        child = "import os,tty;tty.setraw(0);os.write(1,b'READY');d=os.read(0,99);os.write(1,b'GOT:'+d)"
        created = self.create([sys.executable, "-c", child])
        value = self.read_until(created, lambda v: v["output"] == "READY")
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            waiting = pool.submit(self.rpc, dict(op="read", session=created["uri"],
                                                 cursor=value["next_cursor"], wait_ms=2000))
            time.sleep(.05)
            start = time.monotonic()
            self.rpc(dict(op="write", session=created["uri"], data="hello"))
            response = waiting.result(timeout=3)
        self.assertLess(time.monotonic() - start, 1)
        self.assertIn("GOT:hello", response["output"])
        self.assertFalse(response["timed_out"])

    def test_invalid_view_requests_return_json_errors(self):
        created = self.create(["/bin/sleep", "20"])
        for query in (dict(op="watch", revision=0, control_epoch=0, wait_ms=30001),
                      dict(op="watch", revision=0),
                      dict(op="terminal-frame", view_cols=1),
                      dict(op="terminal-frame", view_rows=257)):
            with self.subTest(query=query):
                error = self.rpc(dict(query, session=created["uri"]), error=True)
                self.assertIn("invalid", error)
        frame = self.rpc(dict(op="terminal-frame", session=created["uri"]))
        self.assertEqual((frame["cols"], frame["rows"]), (20, 4))

    def test_watch_wakes_on_output_and_returns_current_revision_on_timeout(self):
        child = ("import os,tty;tty.setraw(0);os.write(1,b'READY');"
                 "os.write(1,os.read(0,1));os.read(0,1)")
        created = self.create([sys.executable, "-c", child])
        self.read_until(created, lambda v: v["output"] == "READY")
        watch = dict(op="watch", session=created["uri"], wait_ms=0, revision=0, control_epoch=0)
        initial = self.rpc(watch)
        watch.update(revision=initial["revision"], control_epoch=initial["control_epoch"])
        start = time.monotonic()
        self.assertEqual(self.rpc(dict(watch, wait_ms=60)), initial)
        self.assertGreaterEqual(time.monotonic() - start, .04)
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            waiting = pool.submit(self.rpc, dict(watch, wait_ms=2000))
            time.sleep(.05)
            self.rpc(dict(op="write", session=created["uri"], data="z"))
            changed = waiting.result(timeout=1)
        self.assertGreater(changed["revision"], initial["revision"])
        self.assertEqual(changed["control_epoch"], initial["control_epoch"])
        self.assertFalse(changed["output_eof"])

    def test_drain_timeout_preserves_queued_input(self):
        # The child waits for a file before reading, so the 64 KiB write
        # cannot fit in the kernel PTY queue until the test releases it.
        release = self.root / "allow-input"
        child = ("import os,pathlib,sys,time,tty;tty.setraw(0);os.write(1,b'READY');"
                 "p=pathlib.Path(sys.argv[1]);\nwhile not p.exists():time.sleep(.01)\n"
                 "n=0\nwhile n<65536:n+=len(os.read(0,65536-n))\n"
                 "os.write(1,str(n).encode())")
        created = self.create([sys.executable, "-c", child, str(release)])
        self.read_until(created, lambda v: v["output"] == "READY")
        error = self.rpc(dict(op="write", session=created["uri"], data="a" * 65536,
                              _drain_ms=50), error=True)
        self.assertIn("drain timed out", error)
        release.touch()
        value = self.read_until(created, lambda v: v["output_eof"])
        self.assertEqual(value["output"], "READY65536")

    def test_pending_drain_stops_when_input_control_changes(self):
        # Echo just one byte so the test knows the write is in progress.
        child = ("import os,tty,time;tty.setraw(0);os.write(1,b'READY');"
                 "os.write(1,os.read(0,1));time.sleep(20)")
        created = self.create([sys.executable, "-c", child])
        self.read_until(created, lambda v: v["output"] == "READY")
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            pending = pool.submit(self.rpc, dict(op="write", session=created["uri"],
                                                 data="z"*65536, _drain_ms=5000), error=True)
            self.read_until(created, lambda v: v["output"] == "READYz")
            self.rpc(dict(op="control", session=created["uri"], action="acquire",
                          _actor="operator:b", takeover=True))
            self.assertIn("input control changed", pending.result(timeout=2))

    def test_idle_read_timeout_and_invalid_bounds(self):
        created = self.create(["/bin/sleep", "20"])
        start = time.monotonic()
        value = self.rpc(dict(op="read", session=created["uri"], wait_ms=60))
        self.assertTrue(value["timed_out"])
        self.assertGreaterEqual(time.monotonic() - start, .04)
        self.assertEqual(value["next_cursor"], 0)
        for changes in ({"cursor": 1}, {"cursor": -1}, {"max_bytes": 0},
                        {"max_bytes": 65537}, {"wait_ms": 30001}, {"cursor": True}):
            self.rpc(dict(op="read", session=created["uri"], **changes), error=True)

    def test_all_byte_values_and_utf8_survive_one_byte_pages(self):
        payload = bytes(range(256)) + "中文🚀".encode() + b"\0tail\xf0\x9f"
        child = "import os,tty;tty.setraw(0);os.write(1,bytes.fromhex(__import__('sys').argv[1]))"
        created = self.create([sys.executable, "-c", child, payload.hex()])
        self.read_until(created, lambda v: v["output_eof"])
        cursor, collected = 0, bytearray()
        while cursor < len(payload):
            value = self.rpc(dict(op="read", session=created["uri"], cursor=cursor, max_bytes=1))
            raw = base64.b64decode(value["output_base64"], validate=True)
            self.assertEqual(raw.decode("utf-8", "replace"), value["output"])
            self.assertEqual(raw, payload[cursor:value["next_cursor"]])
            self.assertGreater(value["next_cursor"], cursor)
            self.assertLessEqual(value["next_cursor"], cursor + 4)
            collected.extend(raw)
            cursor = value["next_cursor"]
        self.assertEqual(bytes(collected), payload)

    def test_split_incomplete_utf8_waits_without_losing_invalid_prefix(self):
        release = self.root / ("release-" + secrets.token_hex(4))
        child = ("import os,pathlib,sys,time,tty;tty.setraw(0);os.write(1,b'\\xff\\xf0\\x9f');"
                 "p=pathlib.Path(sys.argv[1]);\nwhile not p.exists():time.sleep(.01)\n"
                 "os.write(1,b'\\x9a\\x80END')")
        created = self.create([sys.executable, "-c", child, str(release)])
        first = self.read_until(created, lambda v: v["has_more"])
        self.assertEqual(first["output"], "�")
        self.assertEqual(first["next_cursor"], 1)
        pending = self.rpc(dict(op="read", session=created["uri"], cursor=1, max_bytes=1))
        self.assertEqual(pending["output"], "")
        self.assertEqual(pending["next_cursor"], 1)
        release.touch()
        suffix = self.read_until(created, lambda v: v["output_eof"], cursor=1)
        self.assertEqual(suffix["output"], "🚀END")
        self.assertEqual(suffix["next_cursor"], 8)

    def test_pages_extend_only_for_the_character_at_the_cut(self):
        # Stray continuation bytes belong to their own replacement scalars.
        payload = b"A\x80\x81\x82" + "中🚀".encode() + b"\x80\xe2\x99X"
        child = "import os,tty;tty.setraw(0);os.write(1,bytes.fromhex(__import__('sys').argv[1]))"
        created = self.create([sys.executable, "-c", child, payload.hex()])
        self.read_until(created, lambda v: v["output_eof"])
        for maximum, end in enumerate((1, 2, 3, 4, 7, 7, 7, 11, 11, 11, 11, 12, 14, 14, 15), 1):
            with self.subTest(maximum=maximum):
                page = self.rpc(dict(op="read", session=created["uri"], max_bytes=maximum))
                self.assertEqual(page["next_cursor"], end)
                self.assertEqual(base64.b64decode(page["output_base64"]), payload[:end])
                self.assertEqual(page["output"], payload[:end].decode("utf-8", "replace"))

    def test_expired_cursor_preserves_first_retained_raw_bytes(self):
        child = ("import os,tty;tty.setraw(0);d=b'lost'+b'\\x80'*8+b'x'*(262144-8);"
                 "\nwhile d:d=d[os.write(1,d):]")
        created = self.create([sys.executable, "-c", child])
        self.read_until(created, lambda v: v["output_eof"])
        page = self.rpc(dict(op="read", session=created["uri"], max_bytes=8))
        self.assertTrue(page["truncated"])
        self.assertEqual((page["first_cursor"], page["next_cursor"]), (4, 12))
        self.assertEqual(base64.b64decode(page["output_base64"]), b"\x80" * 8)
        self.assertEqual(page["output"], "\ufffd" * 8)
        again = self.rpc(dict(op="read", session=created["uri"], cursor=4, max_bytes=8))
        self.assertFalse(again["truncated"])
        self.assertEqual(again["output_base64"], page["output_base64"])

    def test_raw_tail_is_bounded_and_marks_truncation(self):
        child = "import os,tty;tty.setraw(0);d=b'x'*300000+b'END';\nwhile d:d=d[os.write(1,d):]"
        created = self.create([sys.executable, "-c", child])
        self.read_until(created, lambda v: v["output_eof"])
        value = self.rpc(dict(op="read", session=created["uri"], max_bytes=65536))
        self.assertTrue(value["truncated"])
        self.assertEqual(value["first_cursor"], 300003 - 262144)
        self.assertEqual(value["next_cursor"], value["first_cursor"] + 65536)
        self.assertEqual(base64.b64decode(value["output_base64"]), b"x" * 65536)

        registry = next(fd for fd in Path(f"/proc/{self.broker_pid}/fd").iterdir()
                        if "memfd:ztty-sessions-v1" in str(fd.readlink()))
        allocated = registry.stat().st_blocks * 512
        self.rpc(dict(op="close", session=created["uri"]))
        deadline = time.monotonic() + 3
        remaining = registry.stat().st_blocks * 512
        while remaining > allocated - 262144 and time.monotonic() < deadline:
            time.sleep(.01)
            remaining = registry.stat().st_blocks * 512
        self.assertLessEqual(remaining, allocated - 262144,
                             "retired raw ring still occupies shared memfd pages")

        replacement = self.create(["/bin/sh", "-c", "printf NEW; exec /bin/sleep 20"],
                                  name=created["name"])
        self.assertEqual(replacement["uri"], created["uri"])
        self.assertNotEqual(replacement["id"], created["id"])
        value = self.read_until(replacement, lambda v: v["output"] == "NEW")
        self.assertEqual(base64.b64decode(value["output_base64"]), b"NEW")
        self.assertEqual(value["screen"].rstrip("\n"), "NEW")
        self.rpc(dict(op="read", session=replacement["uri"],
                      expected_session=self.identity(created)), error=True)

    def test_input_backpressure_reacquire_keeps_accepted_bytes(self):
        ready = self.root / ("ready-" + secrets.token_hex(4))
        release = self.root / ("drain-" + secrets.token_hex(4))
        result = self.root / ("result-" + secrets.token_hex(4))
        child = r'''import hashlib,json,os,pathlib,sys,time,tty
tty.setraw(0)
pathlib.Path(sys.argv[1]).touch()
gate=pathlib.Path(sys.argv[2])
while not gate.exists():time.sleep(.01)
n=int(gate.read_text());data=bytearray()
while len(data)<n:data.extend(os.read(0,min(65536,n-len(data))))
pathlib.Path(sys.argv[3]).write_text(json.dumps([len(data),hashlib.sha256(data).hexdigest()]))
time.sleep(20)
'''
        created = self.create([sys.executable, "-c", child, str(ready), str(release), str(result)])
        deadline = time.monotonic() + 3
        while not ready.exists() and time.monotonic() < deadline:
            time.sleep(.01)
        self.assertTrue(ready.exists())
        data = "0123456789abcdef" * 4096
        accepted = 0
        for _ in range(160):
            response = self.wire(dict(op="write", session=created["uri"], data=data))
            if not response["ok"]:
                self.assertIn("input queue is full", response["error"])
                break
            self.assertEqual(response["result"]["written"], len(data))
            accepted += len(data)
        else:
            self.fail("input queue did not enforce a finite capacity")
        self.assertGreater(accepted, 0)
        for takeover in (False, True):
            claimed = self.rpc(dict(op="control", session=created["uri"],
                                    action="acquire", takeover=takeover))
            self.assertEqual(claimed["pid"], created["pid"])
        release.write_text(str(accepted))
        deadline = time.monotonic() + 4
        while not result.exists() and time.monotonic() < deadline:
            time.sleep(.01)
        self.assertTrue(result.exists())
        self.assertEqual(json.loads(result.read_text()),
                         [accepted, hashlib.sha256((data * (accepted // len(data))).encode()).hexdigest()])

    def test_private_tcp_transport_rejects_wrong_secret(self):
        if self.unix:
            self.skipTest("Unix broker uses kernel peer credentials")
        self.rpc(dict(op="list", _token="wrong"), error=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", default="build/ztty")
    parser.add_argument("--unix", action="store_true")
    args = parser.parse_args()
    BrokerTests.binary = str(Path(args.binary).resolve(strict=True))
    BrokerTests.unix = args.unix
    result = unittest.TextTestRunner(verbosity=2).run(
        unittest.defaultTestLoader.loadTestsFromTestCase(BrokerTests))
    return not result.wasSuccessful()


if __name__ == "__main__":
    sys.exit(main())
