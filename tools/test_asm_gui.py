#!/usr/bin/env python3
"""Exercise the assembly frontend against an authenticated, private Xvfb server.

Xlib and Pillow are test-driver dependencies only; build/ztty links neither.
The driver and server share one process tree so isolated CI network namespaces
work. Traffic is sent only to loopback. Normal Unix sockets receive a separate
smoke check when allowed; --require-unix makes that check mandatory in CI.
"""
from __future__ import annotations

import argparse
import collections
import ctypes as C
import json
import os
from pathlib import Path
import shutil
import signal
import secrets
import socket
import struct
import subprocess
import tempfile
import time

P = C.c_void_p
U = C.c_ulong
I = C.c_int
UI = C.c_uint


class Key(C.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", P),
                ("window", U), ("root", U), ("subwindow", U), ("time", U),
                ("x", I), ("y", I), ("x_root", I), ("y_root", I),
                ("state", UI), ("keycode", UI), ("same_screen", I)]


class ClientData(C.Union):
    _fields_ = [("b", C.c_char * 20), ("s", C.c_short * 10), ("l", C.c_long * 5)]


class Client(C.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", P),
                ("window", U), ("message_type", U), ("format", I), ("data", ClientData)]


class Selection(C.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", P),
                ("requestor", U), ("selection", U), ("target", U), ("property", U), ("time", U)]


class SelectionRequest(C.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", P),
                ("owner", U), ("requestor", U), ("selection", U), ("target", U),
                ("property", U), ("time", U)]


class Property(C.Structure):
    _fields_ = [("type", I), ("serial", U), ("send_event", I), ("display", P),
                ("window", U), ("atom", U), ("time", U), ("state", I)]


class Event(C.Union):
    _fields_ = [("type", I), ("key", Key), ("client", Client),
                ("selection", Selection), ("request", SelectionRequest),
                ("property", Property), ("pad", C.c_long * 24)]


class Driver:
    def __init__(self, display: str):
        self.x = C.CDLL("libX11.so.6")
        signatures = {
            "XOpenDisplay": ([C.c_char_p], P), "XDefaultRootWindow": ([P], U),
            "XQueryTree": ([P, U, C.POINTER(U), C.POINTER(U), C.POINTER(C.POINTER(U)), C.POINTER(UI)], I),
            "XFetchName": ([P, U, C.POINTER(C.c_char_p)], I), "XFree": ([P], I),
            "XGetGeometry": ([P, U, C.POINTER(U), C.POINTER(I), C.POINTER(I), C.POINTER(UI), C.POINTER(UI), C.POINTER(UI), C.POINTER(UI)], I),
            "XGetImage": ([P, U, I, I, UI, UI, U, I], P), "XGetPixel": ([P, I, I], U),
            "XDestroyImage": ([P], I), "XResizeWindow": ([P, U, UI, UI], I),
            "XFlush": ([P], I), "XSync": ([P, I], I), "XCloseDisplay": ([P], I),
            "XKeysymToKeycode": ([P, U], C.c_ubyte), "XInternAtom": ([P, C.c_char_p, I], U),
            "XSendEvent": ([P, U, I, C.c_long, P], I), "XPending": ([P], I),
            "XNextEvent": ([P, C.POINTER(Event)], I),
            "XCreateSimpleWindow": ([P, U, I, I, UI, UI, UI, U, U], U),
            "XSelectInput": ([P, U, C.c_long], I), "XDestroyWindow": ([P, U], I),
            "XSetSelectionOwner": ([P, U, U, U], I), "XGetSelectionOwner": ([P, U], U),
            "XChangeProperty": ([P, U, U, U, I, I, P, I], I),
            "XConvertSelection": ([P, U, U, U, U, U], I), "XDeleteProperty": ([P, U, U], I),
            "XGetWindowProperty": ([P, U, U, C.c_long, C.c_long, I, U, C.POINTER(U), C.POINTER(I), C.POINTER(U), C.POINTER(U), C.POINTER(P)], I),
        }
        for name, (args, result) in signatures.items():
            fn = getattr(self.x, name)
            fn.argtypes, fn.restype = args, result
        self.d = self.x.XOpenDisplay(display.encode())
        assert self.d, "test driver failed authenticated X11 connection"
        self.root = self.x.XDefaultRootWindow(self.d)
        self.owner = self.x.XCreateSimpleWindow(self.d, self.root, 0, 0, 1, 1, 0, 0, 0)
        self.x.XSelectInput(self.d, self.owner, 1 << 22)
        self.atoms = {n: self.atom(n) for n in ["UTF8_STRING", "CLIPBOARD", "TARGETS", "INCR", "_ZTTY_TEST_COPY", "WM_PROTOCOLS", "WM_DELETE_WINDOW"]}
        self.payload = b""
        self.abandon = False
        self.outgoing = {}
        self.notifications = []

    def atom(self, name):
        return self.x.XInternAtom(self.d, name.encode(), 0)

    def flush(self):
        self.x.XFlush(self.d)

    def windows(self):
        root, parent, count = U(), U(), UI()
        children = C.POINTER(U)()
        assert self.x.XQueryTree(self.d, self.root, C.byref(root), C.byref(parent), C.byref(children), C.byref(count))
        result = []
        for index in range(count.value):
            name = C.c_char_p()
            self.x.XFetchName(self.d, children[index], C.byref(name))
            result.append((children[index], name.value))
            self.x.XFree(name)
        self.x.XFree(children)
        return result

    def geometry(self, window):
        root, xx, yy, width, height, border, depth = U(), I(), I(), UI(), UI(), UI(), UI()
        assert self.x.XGetGeometry(self.d, window, C.byref(root), C.byref(xx), C.byref(yy), C.byref(width), C.byref(height), C.byref(border), C.byref(depth))
        return width.value, height.value

    def pixels(self, window):
        width, height = self.geometry(window)
        image = self.x.XGetImage(self.d, window, 0, 0, width, height, (1 << 64) - 1, 2)
        assert image
        try:
            values = [self.x.XGetPixel(image, xx, yy) & 0xFFFFFF for yy in range(height) for xx in range(width)]
        finally:
            self.x.XDestroyImage(image)
        return width, height, values

    def key(self, window, keysym, state=0):
        event = Event()
        event.key = Key(2, 0, 1, self.d, window, self.root, 0, 0, 15, 15, 15, 15, state,
                        self.x.XKeysymToKeycode(self.d, keysym), 1)
        assert event.key.keycode, f"keysym {keysym:x} has no server mapping"
        assert self.x.XSendEvent(self.d, window, 0, 1, C.byref(event))
        self.flush()

    def mouse(self, window, kind, button, xx, yy, state=0):
        event = Event()
        event.key = Key(kind, 0, 1, self.d, window, self.root, 0, 0, xx, yy, xx, yy, state, button, 1)
        mask = {4: 4, 5: 8, 6: 64}[kind]
        assert self.x.XSendEvent(self.d, window, 0, mask, C.byref(event))
        self.flush()

    def close_window(self, window):
        event = Event()
        event.client.type, event.client.display, event.client.window = 33, self.d, window
        event.client.message_type, event.client.format = self.atoms["WM_PROTOCOLS"], 32
        event.client.data.l[0] = self.atoms["WM_DELETE_WINDOW"]
        assert self.x.XSendEvent(self.d, window, 0, 0, C.byref(event))
        self.flush()

    def change(self, window, atom, data_type, payload, fmt=8):
        if fmt == 32:
            data = (U * len(payload))(*payload)
        else:
            data = C.create_string_buffer(payload)
        self.x.XChangeProperty(self.d, window, atom, data_type, fmt, 0, C.cast(data, P), len(payload))

    def get_property(self, window, atom, delete=True):
        actual, fmt, items, remaining, data = U(), I(), U(), U(), P()
        assert self.x.XGetWindowProperty(self.d, window, atom, 0, 1 << 20, int(delete), 0, C.byref(actual), C.byref(fmt), C.byref(items), C.byref(remaining), C.byref(data)) == 0
        try:
            if fmt.value == 32:
                payload = list(C.cast(data, C.POINTER(U))[:items.value])
            else:
                payload = C.string_at(data, items.value * (fmt.value // 8)) if data else b""
        finally:
            self.x.XFree(data)
        assert remaining.value == 0
        self.flush()
        return actual.value, fmt.value, payload

    def own_clipboard(self, payload, abandon=False):
        self.payload, self.abandon = payload, abandon
        self.outgoing.clear()
        self.x.XSetSelectionOwner(self.d, self.atoms["CLIPBOARD"], self.owner, 0)
        self.x.XSync(self.d, 0)
        assert self.x.XGetSelectionOwner(self.d, self.atoms["CLIPBOARD"]) == self.owner

    def pump(self):
        while self.x.XPending(self.d):
            event = Event()
            self.x.XNextEvent(self.d, C.byref(event))
            if event.type == 30:
                req = event.request
                if self.abandon is True:
                    continue
                prop = req.property or req.target
                if req.target == self.atoms["TARGETS"]:
                    self.change(req.requestor, prop, 4, [self.atoms["UTF8_STRING"], self.atoms["TARGETS"]], 32)
                elif req.target == self.atoms["UTF8_STRING"]:
                    if len(self.payload) > 16384:
                        self.x.XSelectInput(self.d, req.requestor, 1 << 22)
                        self.change(req.requestor, prop, self.atoms["INCR"], [len(self.payload)], 32)
                        self.outgoing[(req.requestor, prop)] = (self.payload, 0)
                    else:
                        self.change(req.requestor, prop, req.target, self.payload)
                else:
                    prop = 0
                answer = Event()
                answer.selection = Selection(31, 0, 1, self.d, req.requestor, req.selection, req.target, prop, req.time)
                assert self.x.XSendEvent(self.d, req.requestor, 0, 0, C.byref(answer))
                self.flush()
            elif event.type == 28 and event.property.state == 1:
                pair = (event.property.window, event.property.atom)
                if pair in self.outgoing:
                    if self.abandon == "incr":
                        continue
                    payload, offset = self.outgoing[pair]
                    chunk = payload[offset:offset + 8192]
                    self.change(pair[0], pair[1], self.atoms["UTF8_STRING"], chunk)
                    if chunk:
                        self.outgoing[pair] = (payload, offset + len(chunk))
                    else:
                        del self.outgoing[pair]
                    self.flush()
            elif event.type == 31:
                self.notifications.append((event.selection.selection, event.selection.target, event.selection.property))

    def wait(self, predicate, timeout=5):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            self.pump()
            value = predicate()
            if value:
                return value
            time.sleep(.01)
        raise AssertionError(f"condition did not complete within {timeout}s")

    def copy_text(self, selection):
        self.notifications.clear()
        prop = self.atoms["_ZTTY_TEST_COPY"]
        self.x.XConvertSelection(self.d, selection, self.atoms["UTF8_STRING"], prop, self.owner, 0)
        self.flush()
        self.wait(lambda: self.notifications)
        assert self.notifications[-1][2] == prop
        typ, fmt, payload = self.get_property(self.owner, prop)
        assert (typ, fmt) == (self.atoms["UTF8_STRING"], 8)
        return payload

    def close(self):
        self.x.XDestroyWindow(self.d, self.owner)
        self.x.XCloseDisplay(self.d)


CHILD = r'''
import fcntl, json, os, pathlib, select, signal, struct, sys, termios, threading, time, tty
folder = pathlib.Path(sys.argv[1])
tty.setraw(0)
(folder / 'pid').write_text(str(os.getpid()))
def size(*unused):
    rows, cols, _, _ = struct.unpack('HHHH', fcntl.ioctl(0, termios.TIOCGWINSZ, b'\0' * 8))
    (folder / 'size.tmp').write_text(json.dumps([rows, cols]))
    (folder / 'size.tmp').replace(folder / 'size')
size()
signal.signal(signal.SIGWINCH, size)
for row in range(80):
    os.write(1, f'history {row:03}: retained terminal state\r\n'.encode())
os.write(1, b'\x1b[H\x1b[2Jztty assembly\r\n\x1b[31mRED \x1b[32mGREEN \x1b[34mBLUE\x1b[0m\r\n\x1b[1mBold\x1b[0m  \x1b[4mUnderline\x1b[0m  \x1b[7mInverse\x1b[0m\r\n')
os.write(1, 'UTF-8: 中文  e\u0301\r\n'.encode())
os.write(1, b'\x1b[?2004h')
(folder / 'ready').write_text('ready')
def flood():
    (folder / 'flood-start').write_text('running')
    for n in range(128):
        os.write(1, (b'output flood remains responsive\r\n' * 2048))
        time.sleep(.002)
    (folder / 'flood-done').write_text('done')
with open(folder / 'input', 'ab', buffering=0) as recorded:
    while True:
        if (folder / 'pause').exists():
            time.sleep(.01)
            continue
        if not select.select([0], [], [], .02)[0]:
            continue
        block = os.read(0, 8192)
        if not block:
            break
        recorded.write(block)
        if block == b'\x07':
            threading.Thread(target=flood, daemon=True).start()
        if block == b'\x0c':
            rows, cols, _, _ = struct.unpack('HHHH', fcntl.ioctl(0, termios.TIOCGWINSZ, b'\0' * 8))
            os.write(1, b'\x1b[H\x1b[2J' + (b'A' * cols + b'\r\n') * (rows - 1) + b'A' * (cols - 1))
            (folder / 'filled').write_text('done')
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", default="build/ztty")
    parser.add_argument("--xvfb", default=shutil.which("Xvfb"))
    parser.add_argument("--font-path")
    parser.add_argument("--require-unix", action="store_true")
    parser.add_argument("--output", default="artifacts/asm/gui.png")
    args = parser.parse_args()
    assert args.xvfb, "Xvfb is required for the GUI regression"
    binary = str(Path(args.binary).resolve())
    assert Path(binary).is_file()
    try:
        probe = socket.socket(socket.AF_UNIX)
        probe.close()
        unix_allowed = True
    except PermissionError as exc:
        unix_allowed = False
        assert not args.require_unix, f"Unix-socket acceptance required: {exc}"
    with tempfile.TemporaryDirectory(prefix="ztty-gui-") as temp:
        folder = Path(temp)
        while True:
            reservation = socket.socket()
            reservation.bind(("127.0.0.1", 0))
            port = reservation.getsockname()[1]
            display_number = port - 6000
            if 0 < display_number < 59536 and not Path(f"/tmp/.X{display_number}-lock").exists():
                break
            reservation.close()
        display = f"127.0.0.1:{display_number}"
        auth = folder / "authority"
        field = lambda value: struct.pack(">H", len(value)) + value
        cookie = os.urandom(16)
        auth.write_bytes(struct.pack(">H", 65535) + field(b"") + field(str(display_number).encode()) + field(b"MIT-MAGIC-COOKIE-1") + field(cookie))
        auth.chmod(0o600)
        env = dict(os.environ, DISPLAY=display, XAUTHORITY=str(auth))
        # Each run owns a private broker, so no test can attach to a user's
        # sessions. Loopback transport is explicit only in restricted sandboxes.
        env.pop("ZTTY_SESSION_TCP", None)
        env.pop("ZTTY_SESSION_TOKEN", None)
        if unix_allowed:
            env["ZTTY_SOCKET"] = "@ztty-gui-" + secrets.token_hex(16)
        else:
            with socket.socket() as broker_reservation:
                broker_reservation.bind(("127.0.0.1", 0))
                broker_port = broker_reservation.getsockname()[1]
            env.update(ZTTY_SESSION_TCP=str(broker_port), ZTTY_SESSION_TOKEN=secrets.token_hex(32))
        fixture_config = folder / "fixture.conf"
        fixture_config.write_text("font=monospace:pixelsize=15\nforeground=#e1e7f0\nbackground=#161a23\n"
            "window-padding=12\nbackground-opacity=100\nbackground-blur=false\ncursor-blink=false\n")
        ztty = [binary, "--config", str(fixture_config)]
        saved_auth = os.environ.get("XAUTHORITY")
        os.environ["XAUTHORITY"] = str(auth)
        command = [args.xvfb, f":{display_number}", "-screen", "0", "1920x1600x24", "-listen", "tcp", "-auth", str(auth)]
        if not unix_allowed:
            command += ["-nolisten", "unix", "-nolisten", "local"]
        if args.font_path:
            command += ["-fp", args.font_path]
        reservation.close()
        server = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        application, driver, broker_pid = None, None, None
        try:
            for _ in range(100):
                if server.poll() is not None:
                    raise AssertionError(server.stderr.read().decode())
                try:
                    connected = socket.create_connection(("127.0.0.1", port), .05)
                    connected.close()
                    break
                except OSError:
                    time.sleep(.02)
            driver = Driver(display)
            started = subprocess.run([binary, "list"], env=env, capture_output=True, timeout=6, check=True)
            broker_pid = json.loads(started.stdout)["broker_pid"]
            # A wrong cookie must fail before the requested child is launched.
            bad_auth = folder / "bad-authority"
            bad_auth.write_bytes(auth.read_bytes()[:-16] + bytes(16))
            marker = folder / "rejected-child-ran"
            rejected = subprocess.run(ztty + ["--backend", "x11", "-e", "/bin/sh", "-c",
                'printf unauthorized > "$1"', "sh", str(marker)], env=dict(env, XAUTHORITY=str(bad_auth)), capture_output=True, timeout=5)
            assert rejected.returncode != 0 and rejected.stderr, "invalid Xauthority was accepted"
            assert not marker.exists(), "failed authentication still launched the child"
            if unix_allowed:
                unix = subprocess.run(ztty + ["--backend", "x11", "--display", f":{display_number}", "-e", "/bin/true"], env=env, capture_output=True, timeout=5)
                assert unix.returncode == 0 and not unix.stderr, (unix.returncode, unix.stderr)
                print("PASS: authenticated native Unix-socket startup", flush=True)
            else:
                print("SKIP: native Unix socket creation is denied by this environment; TCP protocol suite continues", flush=True)
            child = folder / "child.py"
            child.write_text(CHILD)
            application = subprocess.Popen(ztty + ["--backend", "x11", "--title", "ztty assembly test", "--geometry", "80x24", "-e", os.sys.executable, str(child), str(folder)], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            def running():
                assert application.poll() is None, (application.returncode, application.stderr.read())
                return (folder / "ready").exists()
            driver.wait(running)
            window = driver.wait(lambda: next((w for w, name in driver.windows() if name == b"ztty assembly test"), None))
            driver.wait(lambda: json.loads((folder / "size").read_text()) == [24, 80])
            time.sleep(.1)
            width, height, pixels = driver.pixels(window)
            histogram = collections.Counter(pixels)
            if histogram[0x161A23] <= 1000 or histogram[0xE1E7F0] <= 100:
                from PIL import Image
                debug = Image.new("RGB", (width, height))
                debug.putdata([((v >> 16) & 255, (v >> 8) & 255, v & 255) for v in pixels])
                Path("artifacts/asm").mkdir(parents=True, exist_ok=True)
                debug.save("artifacts/asm/gui-failed.png")
            assert histogram[0x161A23] > 1000 and histogram[0xE1E7F0] > 100, (width, height, histogram.most_common(8))
            assert len(histogram) >= 5, "SGR colors did not reach visible pixels"
            try:
                from PIL import Image
            except ImportError:
                print("SKIP: screenshot export needs Pillow; pixel assertions passed", flush=True)
            else:
                image = Image.new("RGB", (width, height))
                image.putdata([((v >> 16) & 255, (v >> 8) & 255, v & 255) for v in pixels])
                output = Path(args.output)
                output.parent.mkdir(parents=True, exist_ok=True)
                image.save(output)
            cell_width, cell_height = (width - 24) // 80, (height - 24) // 24
            print(f"PASS: real text/color frame {width}x{height}; font cells {cell_width}x{cell_height}", flush=True)
            driver.mouse(window, 4, 4, 20, 20)
            time.sleep(.1)
            assert driver.pixels(window)[2] != pixels, "scroll wheel did not display retained history"
            # Any real key returns the history viewport to the live screen.
            keys = [(ord('a'), 0), (ord('a'), 1), (ord('b'), 4), (0xFF51, 0), (ord('c'), 8), (0xFFC2, 5)]
            expected = b"aA\x02\x1b[D\x1bc\x1b[15;6~"
            for symbol, state in keys:
                driver.key(window, symbol, state)
            read_input = lambda: (folder / "input").read_bytes() if (folder / "input").exists() else b""
            driver.wait(lambda: read_input() == expected)
            print("PASS: wheel history and server-keymap Shift/Ctrl/Alt/navigation/function keys", flush=True)
            for symbol, state in ((0xff0d, 0), (0xff0d, 1), (0xff8d, 1), (0xff0d, 8)):
                driver.key(window, symbol, state)
            expected += b"\r\x1b[200~\n\x1b[201~\x1b[200~\n\x1b[201~\x1b\r"
            driver.wait(lambda: read_input() == expected)
            print("PASS: Shift+Enter and Shift+KP_Enter insert bracketed newlines through X11", flush=True)
            # Select 'ztty', transfer PRIMARY, then copy the same selection to CLIPBOARD.
            driver.mouse(window, 4, 1, 13, 13)
            driver.mouse(window, 6, 0, 13 + 3 * cell_width, 13, 256)
            driver.mouse(window, 5, 1, 13 + 3 * cell_width, 13, 256)
            driver.wait(lambda: driver.x.XGetSelectionOwner(driver.d, 1) == window)
            assert driver.copy_text(1) == b"ztty"
            driver.key(window, ord('c'), 5)
            driver.wait(lambda: driver.x.XGetSelectionOwner(driver.d, driver.atoms["CLIPBOARD"]) == window)
            assert driver.copy_text(driver.atoms["CLIPBOARD"]) == b"ztty"
            # Function keys must not incidentally re-acquire clipboard ownership.
            driver.own_clipboard(b"external owner")
            driver.key(window, 0xFFC2)
            expected += b"\x1b[15~"
            driver.wait(lambda: read_input() == expected)
            assert driver.x.XGetSelectionOwner(driver.d, driver.atoms["CLIPBOARD"]) == driver.owner
            print("PASS: drag selection, PRIMARY and explicit CLIPBOARD copy", flush=True)
            payload = 'alpha\r\nbeta\rgamma\t中文\x1b[201~'.encode()
            driver.own_clipboard(payload)
            driver.key(window, ord('v'), 5)
            expected += b"\x1b[200~" + 'alpha\nbeta\ngamma\t中文[201~'.encode() + b"\x1b[201~"
            driver.wait(lambda: read_input() == expected)
            print("PASS: UTF-8 paste, newline normalization and bracket boundaries", flush=True)
            # INCR, application backpressure and resize are exercised together.
            pause = folder / "pause"
            pause.write_text("pause reads")
            time.sleep(.05)
            large = b"bounded paste " * 40000
            driver.own_clipboard(large)
            driver.key(window, ord('v'), 5)
            driver.wait(lambda: bool(driver.outgoing))
            driver.wait(lambda: not driver.outgoing)
            time.sleep(.1)
            assert application.poll() is None, "paste overflow terminated the application"
            new_width, new_height = 24 + 100 * cell_width, 24 + 30 * cell_height
            driver.x.XResizeWindow(driver.d, window, new_width, new_height)
            driver.flush()
            driver.wait(lambda: json.loads((folder / "size").read_text()) == [30, 100])
            pause.unlink()
            expected += b"\x1b[200~" + large + b"\x1b[201~"
            try:
                driver.wait(lambda: read_input() == expected, timeout=10)
            except AssertionError:
                actual = read_input()
                mismatch = next((i for i, (a, b) in enumerate(zip(actual, expected)) if a != b), None)
                raise AssertionError(("large paste mismatch", len(actual), len(expected), mismatch, actual[-40:], application.poll()))
            print("PASS: 560000-byte INCR paste survives PTY backpressure; resize reaches TIOCGWINSZ", flush=True)
            # Large self-paste takes the INCR sender and receiver paths together.
            driver.x.XResizeWindow(driver.d, window, 24 + 220 * cell_width, 24 + 90 * cell_height)
            driver.flush()
            driver.wait(lambda: json.loads((folder / "size").read_text()) == [90, 220])
            driver.key(window, ord('l'), 4)
            expected += b"\x0c"
            driver.wait(lambda: (folder / "filled").exists())
            time.sleep(.15)
            driver.mouse(window, 4, 1, 13, 13)
            driver.mouse(window, 6, 0, 13 + 219 * cell_width, 13 + 89 * cell_height, 256)
            driver.mouse(window, 5, 1, 13 + 219 * cell_width, 13 + 89 * cell_height, 256)
            driver.key(window, ord('c'), 5)
            driver.wait(lambda: driver.x.XGetSelectionOwner(driver.d, driver.atoms["CLIPBOARD"]) == window)
            copied = b"\n".join([b"A" * 220] * 89 + [b"A" * 219])
            driver.key(window, ord('v'), 5)
            expected += b"\x1b[200~" + copied + b"\x1b[201~"
            driver.wait(lambda: read_input() == expected)
            driver.key(window, ord('x'))
            expected += b"x"
            driver.wait(lambda: read_input() == expected)
            print("PASS: large self-paste preserves subsequent keyboard subscriptions", flush=True)
            # A destroyed clipboard requestor must not close the terminal, even
            # when another request overwrites the most recent requestor identity.
            a = driver.x.XCreateSimpleWindow(driver.d, driver.root, 0, 0, 1, 1, 0, 0, 0)
            b = driver.x.XCreateSimpleWindow(driver.d, driver.root, 0, 0, 1, 1, 0, 0, 0)
            prop = driver.atoms["_ZTTY_TEST_COPY"]
            driver.x.XConvertSelection(driver.d, driver.atoms["CLIPBOARD"], driver.atoms["UTF8_STRING"], prop, a, 0)
            driver.x.XConvertSelection(driver.d, driver.atoms["CLIPBOARD"], driver.atoms["TARGETS"], prop, b, 0)
            driver.x.XDestroyWindow(driver.d, a)
            driver.flush()
            time.sleep(.1)
            driver.key(window, ord('y'))
            expected += b"y"
            driver.wait(lambda: read_input() == expected)
            driver.x.XDestroyWindow(driver.d, b)
            driver.flush()
            driver.x.XResizeWindow(driver.d, window, new_width, new_height)
            driver.flush()
            driver.wait(lambda: json.loads((folder / "size").read_text()) == [30, 100])
            print("PASS: abandoned/destroyed clipboard requestors leave the terminal usable", flush=True)
            # Heavy output must leave keyboard and window events serviceable.
            driver.key(window, ord('g'), 4)
            expected += b"\x07"
            driver.wait(lambda: (folder / "flood-start").exists())
            start = time.monotonic()
            driver.key(window, ord('z'))
            expected += b"z"
            driver.wait(lambda: read_input() == expected, timeout=2)
            latency = time.monotonic() - start
            driver.wait(lambda: (folder / "flood-done").exists(), timeout=5)
            print(f"PASS: keyboard serviced during 8MiB output flood ({latency:.3f}s observed)", flush=True)
            child_pid = int((folder / "pid").read_text())
            driver.close_window(window)
            assert application.wait(timeout=5) == 0
            stdout, stderr = application.communicate()
            assert stdout == b"" and stderr == b"", (stdout, stderr)
            try:
                os.kill(child_pid, 0)
            except ProcessLookupError:
                pass
            else:
                raise AssertionError("WM_DELETE_WINDOW left its PTY child alive")
            print("PASS: WM_DELETE_WINDOW cleanly reaps the PTY child; backend stdout/stderr empty", flush=True)
            # Both an owner that never answers and an abandoned INCR stream
            # time out without permanently blocking later paste requests.
            retry_folder = folder / "retry"
            retry_folder.mkdir()
            application = subprocess.Popen(ztty + ["--backend", "x11", "--title", "ztty clipboard retry", "-e", os.sys.executable, str(child), str(retry_folder)], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            driver.wait(lambda: (retry_folder / "ready").exists())
            retry_window = driver.wait(lambda: next((w for w, name in driver.windows() if name == b"ztty clipboard retry"), None))
            retry_expected = b""
            def retry_input():
                path = retry_folder / "input"
                return path.read_bytes() if path.exists() else b""
            for abandoned in (True, "incr"):
                driver.own_clipboard(b"A" * 20000, abandon=abandoned)
                driver.key(retry_window, ord('v'), 5)
                started = time.monotonic()
                driver.wait(lambda: time.monotonic() - started >= 5.4, timeout=6)
                assert application.poll() is None
                driver.own_clipboard(b"retry works")
                driver.key(retry_window, ord('v'), 5)
                retry_expected += b"\x1b[200~retry works\x1b[201~"
                driver.wait(lambda: retry_input() == retry_expected)
            driver.close_window(retry_window)
            assert application.wait(timeout=5) == 0
            stdout, stderr = application.communicate()
            expected_warning = b"ztty: clipboard transfer cancelled (unavailable, invalid, too large or timed out)\n"
            assert not stdout and stderr == expected_warning * 2, (stdout, stderr)
            print("PASS: abandoned owner and INCR timeouts permit clean subsequent paste", flush=True)
            # Exercise an actual screen-oriented editor using ordinary key input.
            vim = shutil.which("vim") or shutil.which("vi")
            assert vim, "vim-tiny or Vim is required for the TUI smoke test"
            edited = folder / "vim-edit.txt"
            application = subprocess.Popen(ztty + ["--backend", "x11", "--title", "ztty vim smoke", "-e", vim, "-Nu", "NONE", "-n", str(edited)], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            vim_window = driver.wait(lambda: next((w for w, name in driver.windows() if name == b"ztty vim smoke"), None))
            time.sleep(.2)
            driver.key(vim_window, ord('i'))
            for character in "ztty assembly vim":
                driver.key(vim_window, ord(character))
            driver.key(vim_window, 0xFF1B)
            driver.key(vim_window, ord(':'), 1)
            driver.key(vim_window, ord('w'))
            driver.key(vim_window, ord('q'))
            driver.key(vim_window, 0xFF0D)
            assert application.wait(timeout=5) == 0
            stdout, stderr = application.communicate()
            assert not stdout and not stderr, (stdout, stderr)
            assert edited.read_bytes() == b"ztty assembly vim\n"
            print("PASS: real Vim alternate-screen edit, save and clean exit", flush=True)
        finally:
            if application is not None and application.poll() is None:
                application.terminate()
                try:
                    application.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    application.kill()
                    application.wait()
            if broker_pid is not None:
                # Broker is private to this fixture; close any failed test's
                # persistent worker before terminating its broker process.
                try:
                    listing = subprocess.run([binary,"list"],env=env,capture_output=True,timeout=3)
                    data = json.loads(listing.stdout)
                    for session in data.get("sessions", []):
                        uri = session.get("session_uri") or session.get("uri")
                        if uri:
                            subprocess.run([binary,"close",uri],env=env,capture_output=True,timeout=3)
                except (OSError,ValueError,subprocess.TimeoutExpired):
                    pass
                try: os.kill(broker_pid, signal.SIGTERM)
                except ProcessLookupError: pass
            if driver is not None:
                driver.close()
            server.terminate()
            try:
                _, server_errors = server.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()
                _, server_errors = server.communicate()
            if server.returncode not in (0, -signal.SIGTERM) and server_errors:
                print(server_errors.decode(errors="replace"), end="")
            if saved_auth is None:
                os.environ.pop("XAUTHORITY", None)
            else:
                os.environ["XAUTHORITY"] = saved_auth


if __name__ == "__main__":
    main()
