#!/usr/bin/env python3
"""Run the assembly terminal's regression gates sequentially with bounded time.

Default runs use isolated authenticated TCP brokers where Unix sockets are
restricted. --unix adds the original Unix transport gates; --native, --ssh,
--wayland-native and --plugins-dir enable their real external fixtures.
--wayland-scale120 checks the compositor selected by WAYLAND_DISPLAY and
XDG_RUNTIME_DIR. Each suite gets a log, a timeout, source/binary hashes and
an explicit result.
"""
from __future__ import annotations

import argparse
from contextlib import ExitStack
import ctypes
import ctypes.util
import datetime as dt
import hashlib
import importlib.metadata
import json
import os
from pathlib import Path
import platform
import re
import secrets
import selectors
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass, field

ROOT = Path(__file__).resolve().parents[1]
UCD_HASHES = {
    "BidiTest.txt": "888bdfc8090652272d1f859cdb00ae659e2dc6c26740be61ef1d03998a687620",
    "BidiCharacterTest.txt": "a3e6e905ab5afbe318a96df5401d0372a04cd73ef139ab5e3cf0ae241c255488",
}
LOG_LIMIT = 16 * 1024 * 1024
GUI_UNIX_DENIED_SKIP = "SKIP: native Unix socket creation is denied by this environment; TCP protocol suite continues"


@dataclass
class Suite:
    name: str
    script: str
    arguments: list[str] = field(default_factory=list)
    timeout: int = 180
    category: str = "core"
    enabled: bool = True
    disabled_reason: str = ""
    transport: str | None = None
    result: Path | None = None
    allowed_skips: int = 0
    requirements: tuple[str, ...] = ()


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def utc():
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def relative(path):
    try:
        return str(Path(path).resolve().relative_to(ROOT))
    except ValueError:
        return Path(path).name


def artifact(path):
    path = Path(path)
    return {"path": relative(path), "bytes": path.stat().st_size, "sha256": digest(path)} if path.is_file() else None


def dependency_roots():
    selected = os.environ.get("ZTTY_DEPS_DIR")
    # The shell build treats an empty value as unset. The Python shared-test
    # helper uses dict.get and therefore selects ROOT for an explicit empty
    # value. Record both actual inputs in that case; do not rewrite either.
    return {"build": ROOT / Path(selected or ".asmr"),
            "frontend_tests": ROOT / Path(".asmr" if selected is None else selected)}


def source_name(path):
    # Keep historical repository-relative keys. Explicit dependency roots may
    # be outside ROOT, where a basename alone would conflate different files.
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def source_hashes():
    paths = set((ROOT/"src").rglob("*.s")) | set((ROOT/"include").glob("*.inc"))
    paths |= set((ROOT / "tests/core").glob("*.py")) | set((ROOT / "tools").glob("test_asm*.py"))
    paths |= set((ROOT / "tools").glob("asm_*.py")) | set((ROOT / "tools").glob("generate_asm*.py"))
    paths |= set((ROOT / "shell").glob("ztty.*"))
    paths |= {ROOT / name for name in ("scripts/build.sh", "scripts/ztty.ld", "asmr.toml", "asmr.lock",
              "src/plugin/worker.s", "tests/fixtures/text-plugin.c", "Makefile", "install.sh", "tests/install_test.py",
              "tests/run_test.sh", "tests/plugin_cli.py", "tests/build_text_plugins.py",
              "tests/ssh_mux.py", "tools/asm_frontend_test_support.py", "tests/core/grapheme_break.txt")}
    paths |= set((ROOT / "tests").glob("mcp_*.py"))
    for deps in set(dependency_roots().values()):
        paths |= set((deps / "lib").glob("*.a"))
        paths |= {p for p in (deps / "include").rglob("*") if p.is_file()}
    return {source_name(p): digest(p) for p in sorted(paths) if p.is_file()}


def library_oracle(name, version_symbol, selected=None):
    """Describe the loaded test oracle without recording a private path."""
    requested = selected or ctypes.util.find_library(name)
    result = {"available": False, "selection": "explicit" if selected else "system"}
    if not requested:
        return result
    result["basename"] = Path(requested).name
    if selected:
        path = Path(selected)
        if not path.is_file():
            result["error"] = "selected oracle file is missing"
            return result
        result.update(bytes=path.stat().st_size, sha256=digest(path))
    try:
        library = ctypes.CDLL(requested)
        result["available"] = True
        version = getattr(library, version_symbol, None)
        if version is not None:
            version.argtypes = []
            version.restype = ctypes.c_char_p
            value = version()
            result["version"] = value.decode("ascii", errors="replace") if value else None
        else:
            result["version"] = None
    except OSError:
        result["error"] = "oracle shared library could not be loaded"
    return result


def capabilities():
    answer = {"system": platform.system(), "machine": platform.machine(),
              "python": platform.python_version(), "tools": {}, "oracles": {}}
    for tool in ("as", "ld", "cc", "make", "gio", "desktop-file-validate", "Xvfb", "xauth", "weston", "ssh", "ssh-keygen", "sshd", "asmr",
                 "fcitx5", "fcitx5-remote", "dbus-daemon"):
        path = shutil.which(tool)
        if not path and tool == "sshd" and Path("/usr/sbin/sshd").is_file():
            path = "/usr/sbin/sshd"
        answer["tools"][tool] = bool(path)
    for package in ("Pillow", "fonttools"):
        try:
            answer["oracles"][package] = importlib.metadata.version(package)
        except importlib.metadata.PackageNotFoundError:
            answer["oracles"][package] = None
    answer["oracles"]["harfbuzz"] = library_oracle("harfbuzz", "hb_version_string")
    answer["oracles"]["xkbcommon"] = library_oracle("xkbcommon", "xkb_version_string",
                                                 os.environ.get("ZTTY_TEST_XKBCOMMON"))
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.bind("\0ztty-test-runner-probe-" + secrets.token_hex(10))
        answer["unix_socket"] = {"available": True}
    except OSError as error:
        answer["unix_socket"] = {"available": False, "errno": error.errno, "reason": error.strerror}
    return answer


def suites(args, output):
    binary = str(args.binary.resolve())
    basic = [
        Suite("cli-pty-elf", "tools/test_asm.py", ["--binary", binary]),
        Suite("installer", "tests/install_test.py", ["--binary", binary], requirements=("cc", "make", "gio", "desktop-file-validate")),
        Suite("terminal-model", "tests/core/test_model.py", ["-v"]),
        Suite("memory-acceptance", "tools/test_asm_memory_acceptance.py", ["-v"]),
        Suite("bidi", "tests/core/test_bidi.py", (["--ucd", str(args.unicode_dir)] if args.unicode_dir else []) + ["-v"],
              allowed_skips=0 if args.unicode_dir else 2),
        Suite("shaping", "tests/core/test_shaping.py", ["-v"]),
        Suite("image-decoders", "tools/test_asm_images.py", ["-v"]),
        Suite("graphics", "tools/test_asm_graphics.py", ["-v"]),
        Suite("image-filter", "tools/test_asm_image_filter.py", ["-v"]),
        Suite("terminal-ui-protocol", "tools/test_asm_ui.py", ["-v"]),
        Suite("font-keyboard", "tools/test_asm_frontend.py", ["-v"], requirements=("xkbcommon",)),
        Suite("compound-text", "tools/test_asm_compound_text.py", ["-v"]),
        Suite("shaped-raster", "tools/test_asm_raster.py", ["-v"]),
        Suite("links", "tools/test_asm_links.py", ["-v"]),
        Suite("shape-cache", "tools/test_asm_shape_cache.py", ["-v"]),
        Suite("native-ui-logic", "tools/test_asm_native_ui.py", ["-v"]),
        Suite("x11-image-wire", "tools/test_asm_x11_image.py", ["-v"]),
        Suite("x11-row-bands", "tools/test_asm_x11_rows.py", ["-v"]),
        Suite("glyph-prefetch", "tools/test_asm_glyph_prefetch.py", ["-v"]),
        Suite("frontend-damage", "tools/test_asm_frontend_damage.py", ["-v"]),
        Suite("wayland-wire", "tools/test_asm_wayland.py", ["-v"]),
        Suite("configuration", "tools/test_asm_config.py", ["-v"]),
        Suite("configuration-checkpoint", "tools/test_asm_config_state.py", ["-v"]),
        Suite("terminal-io", "tools/test_asm_terminal_io.py", ["-v"]),
        Suite("workspace-tree", "tools/test_asm_workspace.py", ["-v"]),
        Suite("workspace-snapshot", "tools/test_asm_workspace_snapshot.py", ["-v"]),
        Suite("watcher-data", "tools/test_asm_watcher_data.py", ["-v"]),
        Suite("plugin-loader", "tools/test_asm_plugin_loader.py", ["--binary", binary, "-v"]),
        Suite("ssh-command", "tools/test_asm_ssh.py", ["--binary", binary]),
    ]
    for transport in ("tcp", "unix"):
        enabled = transport == "tcp" or args.unix
        extra = ["--unix"] if transport == "unix" else []
        for name, script in (("sessions", "test_asm_sessions"), ("attach", "test_asm_attach"),
                             ("reload", "test_asm_reload"), ("ssh-profiles", "test_asm_ssh_profiles")):
            path = output / f"{name}-{transport}.json" if name == "reload" else None
            parameters = ["--binary", binary, *extra]
            if path:
                parameters += ["--report", str(path)]
            basic.append(Suite(f"{name}-{transport}", f"tools/{script}.py", parameters,
                               category=transport, enabled=enabled, disabled_reason="enable --unix",
                               transport=transport, result=path,
                               allowed_skips=1 if name == "sessions" and transport == "unix" else 0))
        for name in ("transport", "sessions", "security", "raw_output", "wait", "sse"):
            path = output / f"mcp-{name}-{transport}.json" if name in ("raw_output", "wait", "sse") else None
            parameters = ["--binary", binary]
            if path:
                parameters += ["--output", str(path)]
            basic.append(Suite(f"mcp-{name.replace('_','-')}-{transport}", f"tests/mcp_{name}.py", parameters,
                               timeout=300, category=transport, enabled=enabled,
                               disabled_reason="enable --unix", transport=transport, result=path))
    plugin_dir = args.plugins_dir or output / "plugins"
    plugin_enabled = bool(args.plugins_dir or args.build_plugin_fixtures)
    if args.build_plugin_fixtures:
        basic.append(Suite("build-plugin-fixtures", "tests/build_text_plugins.py", ["--output", str(plugin_dir)],
                           timeout=900, category="plugins", result=plugin_dir / "libraries.json", requirements=("cc",)))
    basic.append(Suite("plugin-cli", "tests/plugin_cli.py",
                       ["--binary", binary, "--example", str(plugin_dir / "example.so"),
                        "--fixtures", str(plugin_dir), "--output", str(output / "plugin-cli.json")],
                       category="plugins", enabled=plugin_enabled,
                       disabled_reason="provide --plugins-dir or --build-plugin-fixtures",
                       result=output / "plugin-cli.json"))
    xvfb = args.xvfb or shutil.which("Xvfb") or "Xvfb"
    gui = ["--binary", binary, "--xvfb", xvfb, "--output", str(output / "gui.png")]
    workspace = ["--binary", binary, "--xvfb", xvfb, "-v"]
    if args.font_path:
        gui += ["--font-path", args.font_path]
    if args.unix:
        gui += ["--require-unix"]
        workspace += ["--require-unix"]
    frontend = ["--binary", binary, "--xvfb", xvfb, "--output", str(output / "frontend-gui")]
    selection = ["--binary", binary, "--xvfb", xvfb, "--output", str(output / "selection-gui")]
    xim = ["--binary", binary, "--xvfb", xvfb, "--output", str(output / "xim-native")]
    if args.fcitx:
        xim += ["--fcitx", args.fcitx]
    if args.font_path:
        frontend += ["--font-path", args.font_path]
        selection += ["--font-path", args.font_path]
        xim += ["--font-path", args.font_path]
    if args.unix:
        frontend += ["--require-unix"]
        selection += ["--require-unix"]
        xim += ["--require-unix"]
    if plugin_enabled:
        frontend += ["--plugin", str(plugin_dir / "example.so"), "--require-plugin"]
    wayland = ["--binary", binary, "--weston", args.weston or shutil.which("weston") or "weston",
               "--xvfb", xvfb, "--output", str(output / "wayland-native")]
    if args.font_path:
        wayland += ["--font-path", args.font_path]
    wayland_scale = ["--output", str(output / "wayland-scale-native.json")]
    if args.wayland_scale120 is not None:
        wayland_scale += ["--expected-scale120", str(args.wayland_scale120)]
        # Capture the desktop endpoint before run_suite isolates XDG_RUNTIME_DIR.
        for option, variable in (("--display", "WAYLAND_DISPLAY"),
                                 ("--runtime-dir", "XDG_RUNTIME_DIR")):
            value = os.environ.get(variable)
            if value:
                wayland_scale += [option, value]
    basic += [
        Suite("x11-gui", "tools/test_asm_gui.py", gui, timeout=240, category="native",
              enabled=args.native, disabled_reason="enable --native", requirements=("Xvfb", "xauth")),
        Suite("workspace-native", "tools/test_asm_workspace_native.py", workspace, timeout=300,
              category="native", enabled=args.native, disabled_reason="enable --native", requirements=("Xvfb", "xauth")),
        Suite("grouped-launcher-native", "tools/test_asm_launch_wait.py", [x for x in workspace if x != "-v"], timeout=180,
              category="native", enabled=args.native, disabled_reason="enable --native", requirements=("Xvfb", "xauth")),
        Suite("frontend-native", "tools/test_asm_frontend_gui.py", frontend, timeout=300,
              category="native", enabled=args.native, disabled_reason="enable --native", requirements=("Xvfb", "xauth"),
              result=output / "frontend-gui/report.json"),
        Suite("selection-native", "tools/test_asm_selection_gui.py", selection, timeout=240,
              category="native", enabled=args.native, disabled_reason="enable --native",
              requirements=("Xvfb", "xauth"), result=output / "selection-gui/report.json"),
        Suite("xim-native", "tools/test_asm_xim.py", xim, timeout=300, category="native",
              enabled=args.native, disabled_reason="enable --native",
              requirements=("Xvfb", "xauth") + (("fcitx5", "fcitx5-remote", "dbus-daemon", "unix") if args.fcitx else ()),
              result=output / "xim-native/report.json"),
        Suite("wayland-compositor", "tools/test_asm_wayland_native.py",
              wayland,
              timeout=240, category="native", enabled=args.wayland_native,
              disabled_reason="enable --wayland-native", requirements=("weston", "Xvfb", "unix"),
              result=output / "wayland-native/report.json"),
        Suite("wayland-scale-native", "tools/test_asm_wayland_scale_native.py", wayland_scale,
              timeout=180, category="native", enabled=args.wayland_scale120 is not None,
              disabled_reason="provide --wayland-scale120 for the compositor in WAYLAND_DISPLAY",
              requirements=("as", "ld", "cc", "unix"),
              result=output / "wayland-scale-native.json"),
        Suite("ssh-real", "tests/ssh_mux.py", ["--binary", binary, "--output", str(output / "ssh-real.json")],
              timeout=420, category="ssh", enabled=args.ssh, disabled_reason="enable --ssh",
              transport="unix" if args.unix else "tcp", result=output / "ssh-real.json",
              requirements=("ssh", "ssh-keygen", "sshd")),
    ]
    return basic


def process(pid):
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return {"pid": pid, "state": fields[0], "parent": int(fields[1]), "start": int(fields[19])}
    except (OSError, ValueError, IndexError):
        return None


def children():
    try:
        data = Path(f"/proc/self/task/{os.getpid()}/children").read_text()
        return {int(pid): process(int(pid)) for pid in data.split()}
    except OSError:
        return {}


def cleanup_children(before):
    """Reap/stop only descendants adopted by this runner, never other jobs."""
    report = {"reaped": 0, "terminated": [], "killed": [], "remaining": []}
    deadline = time.monotonic() + 5
    sent = {}
    while time.monotonic() < deadline:
        owned = {pid: state for pid, state in children().items() if pid not in before and state}
        if not owned:
            return report
        for pid, state in owned.items():
            try:
                if state["state"] == "Z":
                    if os.waitpid(pid, os.WNOHANG)[0]:
                        report["reaped"] += 1
                    continue
                if pid not in sent:
                    os.kill(pid, signal.SIGTERM)
                    sent[pid] = (state["start"], time.monotonic())
                    report["terminated"].append({"pid": pid, "start": state["start"]})
                elif state["start"] == sent[pid][0] and time.monotonic() - sent[pid][1] > 2:
                    os.kill(pid, signal.SIGKILL)
                    if pid not in report["killed"]:
                        report["killed"].append(pid)
            except (ProcessLookupError, ChildProcessError):
                pass
        time.sleep(.02)
    report["remaining"] = [value for pid, value in children().items() if pid not in before and value]
    return report


def stop_child(child):
    """Give a cancelled suite its cleanup handlers, then bound termination."""
    if child.poll() is not None:
        return
    child.send_signal(signal.SIGINT)
    try:
        child.wait(timeout=5)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        child.wait(timeout=2)


def command_display(command, args, output):
    replacements = [(str(ROOT), "$WORKSPACE"), (str(output), "$EVIDENCE")]
    for key, label in (("unicode_dir", "$UNICODE17"), ("plugins_dir", "$PLUGIN_FIXTURES"),
                       ("xvfb", "$XVFB"), ("weston", "$WESTON"), ("font_path", "$X11_FONTS")):
        value = getattr(args, key)
        if value:
            replacements.append((str(value), label))
    rendered = []
    for item in command:
        if item == sys.executable:
            item = "python3"
        for old, new in sorted(replacements, key=lambda pair: len(pair[0]), reverse=True):
            item = item.replace(old, new)
        rendered.append(item)
    return rendered


def expected_skip_details(suite, args, caps, lines):
    """One named GUI transport omission, independently proven by this run."""
    unix = caps.get("unix_socket", {})
    if (suite.name == "x11-gui" and suite.script == "tools/test_asm_gui.py"
            and not args.unix and "--require-unix" not in suite.arguments
            and unix.get("available") is False and unix.get("errno") in (1, 13)
            and lines.count(GUI_UNIX_DENIED_SKIP) == 1):
        return [GUI_UNIX_DENIED_SKIP]
    return []


def run_suite(suite, args, output, timeout, caps):
    command = [sys.executable, str(ROOT / suite.script), *suite.arguments]
    uses_binary = "--binary" in suite.arguments
    row = {"name": suite.name, "category": suite.category, "transport": suite.transport,
           "command": command_display(command, args, output), "timeout_seconds": round(timeout, 3),
           "started": utc(), "script_sha256": digest(ROOT / suite.script),
           "binary_before": artifact(args.binary) if uses_binary else None}
    log_path = output / "logs" / f"{suite.name}.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    row["log"] = str(log_path.relative_to(output))
    if suite.result and suite.result.is_file():
        suite.result.unlink()  # Only this suite's named previous result.
    before = children()
    started = time.monotonic()
    env = dict(os.environ, PYTHONUNBUFFERED="1", LC_ALL="C.UTF-8")
    for key in ("ZTTY_SESSION_TCP", "ZTTY_SESSION_TOKEN", "ZTTY_MCP_TOKEN", "ZTTY_MCP_OBSERVER_TOKEN"):
        env.pop(key, None)
    timed_out = False
    total = 0
    captured = bytearray()
    with tempfile.TemporaryDirectory(prefix="ztty-suite-") as runtime, ExitStack() as owned:
        # These callbacks also run on Ctrl-C and unexpected runner exceptions.
        owned.callback(cleanup_children, before)
        env["XDG_RUNTIME_DIR"] = runtime
        env["ZTTY_SOCKET"] = "@ztty-suite-" + secrets.token_hex(12)
        if suite.transport == "tcp":
            with socket.socket() as reserve:
                reserve.bind(("127.0.0.1", 0))
                port = reserve.getsockname()[1]
            env["ZTTY_SESSION_TCP"] = str(port)
            env["ZTTY_SESSION_TOKEN"] = secrets.token_hex(32)
        with log_path.open("wb") as log:
            child = subprocess.Popen(command, cwd=ROOT, env=env, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
            owned.callback(stop_child, child)
            selector = selectors.DefaultSelector()
            selector.register(child.stdout, selectors.EVENT_READ)
            deadline = started + timeout
            interrupted_at = None
            last_progress = started
            while selector.get_map():
                now = time.monotonic()
                if now >= deadline and interrupted_at is None:
                    timed_out = True
                    interrupted_at = now
                    child.send_signal(signal.SIGINT)
                if interrupted_at is not None and now - interrupted_at > 5 and child.poll() is None:
                    try:
                        os.killpg(child.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                if now - last_progress >= 20:
                    print(f"    {suite.name}: running {now-started:.0f}s", flush=True)
                    last_progress = now
                for key, _ in selector.select(.1):
                    data = os.read(key.fileobj.fileno(), 65536)
                    if not data:
                        selector.unregister(key.fileobj)
                        continue
                    keep = data[:max(0, LOG_LIMIT - total)]
                    log.write(keep)
                    captured.extend(keep)
                    total += len(data)
                # An orphan retaining stdout must not keep the runner open.
                if timed_out and time.monotonic() - interrupted_at > 8:
                    break
            selector.close()
            child.stdout.close()
            try:
                code = child.wait(timeout=2)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                code = child.wait(timeout=2)
            row["exit_code"] = code
        row["cleanup"] = cleanup_children(before)
    row["duration_seconds"] = round(time.monotonic() - started, 3)
    row["log_bytes"] = min(total, LOG_LIMIT)
    row["discarded_log_bytes"] = max(0, total - LOG_LIMIT)
    row["binary_after"] = artifact(args.binary) if uses_binary else None
    row["status"] = "timeout" if timed_out else "passed" if code == 0 else "failed"
    content = captured.decode("utf-8", "replace")
    count = re.findall(r"^Ran (\d+) tests? in ", content, re.M)
    row["unittest_groups"] = sum(map(int, count)) if count else None
    skipped = re.findall(r"^OK \(skipped=(\d+)\)", content, re.M)
    row["skipped_checks"] = sum(map(int, skipped))
    row["skip_details"] = [line.strip() for line in content.splitlines()
                           if "... skipped " in line or line.startswith("SKIP:")]
    explicit_skips = [line for line in content.splitlines() if line.startswith("SKIP:")]
    row["expected_skip_details"] = expected_skip_details(suite, args, caps, explicit_skips)
    row["unexpected_skip_details"] = [line for line in explicit_skips
                                      if line not in row["expected_skip_details"]]
    row["allowed_skips"] = suite.allowed_skips
    if args.strict and (row["skipped_checks"] > suite.allowed_skips or row["unexpected_skip_details"]):
        row["status"] = "failed"
        row["error"] = "required checks were skipped"
    if row["cleanup"]["remaining"]:
        row["status"] = "failed"
        row["error"] = "owned test descendants survived bounded cleanup"
    if row["binary_before"] != row["binary_after"]:
        row["status"] = "failed"
        row["error"] = "tested executable changed during suite"
    if suite.result and suite.result.is_file():
        row["details"] = relative(suite.result)
        row["details_sha256"] = digest(suite.result)
        try:
            details = json.loads(suite.result.read_text())
            checks = details.get("checks")
            row["reported_checks"] = len(checks) if isinstance(checks, (dict, list)) else checks
            if details.get("ok") is False or details.get("cleanup") == "failed":
                row["status"] = "failed"
        except (ValueError, OSError) as error:
            row["status"] = "failed"
            row["error"] = "invalid suite result: " + str(error)
    elif suite.result and row["status"] == "passed":
        row["status"] = "failed"
        row["error"] = "suite did not write its required result file"
    if row["status"] != "passed":
        row["failure_tail"] = content[-6000:].replace(str(ROOT), "$WORKSPACE")
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/ztty")
    parser.add_argument("--output", type=Path, default=ROOT / "artifacts/asm/test-run")
    parser.add_argument("--unix", "--require-unix", dest="unix", action="store_true")
    parser.add_argument("--native", action="store_true", help="real isolated Xvfb GUI and workspace gates")
    parser.add_argument("--wayland-native", action="store_true", help="real isolated Weston compositor gate")
    parser.add_argument("--wayland-scale120", type=int,
                        help="test current WAYLAND_DISPLAY at scale/120 density (150 means 1.25x)")
    parser.add_argument("--ssh", action="store_true", help="original real SSH server/mux acceptance")
    parser.add_argument("--plugins-dir", type=Path)
    parser.add_argument("--build-plugin-fixtures", action="store_true", help="build only independent Rust test libraries")
    parser.add_argument("--unicode-dir", type=Path, help="Unicode17 BidiTest.txt and BidiCharacterTest.txt")
    parser.add_argument("--xvfb")
    parser.add_argument("--weston")
    parser.add_argument("--fcitx", help="require the real Fcitx5 pinyin engine in the isolated native XIM gate")
    parser.add_argument("--xkbcommon-library", type=Path,
                        help="test-only libxkbcommon oracle with released 1.13.2 case mappings")
    parser.add_argument("--font-path")
    parser.add_argument("--strict", action="store_true", help="fail on unexpected skipped checks")
    parser.add_argument("--suite", action="append", help="select a named suite; repeat to select several")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--max-seconds", type=int, default=2400)
    parser.add_argument("--timeout-scale", type=float, default=1)
    args = parser.parse_args()
    if args.fcitx and not args.native:
        parser.error("--fcitx requires --native so the requested IM engine is actually tested")
    if args.wayland_scale120 is not None:
        if args.wayland_scale120 <= 0:
            parser.error("--wayland-scale120 must be positive")
        display = os.environ.get("WAYLAND_DISPLAY")
        if not display:
            parser.error("--wayland-scale120 requires WAYLAND_DISPLAY")
        if not display.startswith("/") and not os.environ.get("XDG_RUNTIME_DIR"):
            parser.error("a relative WAYLAND_DISPLAY requires XDG_RUNTIME_DIR")
    elif args.suite and "wayland-scale-native" in args.suite:
        parser.error("--suite wayland-scale-native requires --wayland-scale120")
    if args.xkbcommon_library:
        os.environ["ZTTY_TEST_XKBCOMMON"] = str(args.xkbcommon_library.resolve())
    if not 1 <= args.max_seconds <= 7200 or not .1 <= args.timeout_scale <= 10:
        parser.error("time bounds require max-seconds1..7200 and timeout-scale0.1..10")
    output = args.output.resolve()
    catalog = suites(args, output)
    known = {s.name for s in catalog}
    if args.suite and set(args.suite) - known:
        parser.error("unknown suites: " + ", ".join(sorted(set(args.suite) - known)))
    inventory = {str(p.relative_to(ROOT)) for p in (ROOT / "tools").glob("test_asm*.py")}
    inventory |= {str(p.relative_to(ROOT)) for p in (ROOT / "tests/core").glob("test_*.py")}
    unregistered = sorted(inventory - {s.script for s in catalog} - {"tools/test_asm_all.py"})
    if args.list:
        print(json.dumps({"suites": [{"name": s.name, "script": s.script, "enabled": s.enabled,
                                     "category": s.category, "timeout": s.timeout} for s in catalog],
                          "unregistered": unregistered}, indent=2))
        return int(bool(unregistered))
    output.mkdir(parents=True, exist_ok=True)
    report_path = output / "results.json"
    caps = capabilities()
    report = {"schema": 1, "started": utc(), "ok": False, "capabilities": caps,
              "binary": artifact(args.binary), "source_sha256": source_hashes(),
              "dependency_roots": {kind: source_name(path) for kind, path in dependency_roots().items()},
              "unregistered_test_files": unregistered, "suites": [], "preflight_errors": []}
    try:
        report["commit"] = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True, timeout=5).strip()
    except (OSError, subprocess.SubprocessError):
        report["commit"] = None
    if not args.binary.is_file():
        report["preflight_errors"].append("assembly binary is missing; run asmr build --release")
    if caps["system"] != "Linux" or caps["machine"] not in ("x86_64", "amd64"):
        report["preflight_errors"].append("production assembly tests require Linux x86_64")
    if unregistered:
        report["preflight_errors"].append("unregistered assembly test files must be added to this runner")
    if args.unicode_dir:
        report["unicode17"] = {}
        for filename, expected in UCD_HASHES.items():
            path = args.unicode_dir / filename
            actual = digest(path) if path.is_file() else None
            report["unicode17"][filename] = {"sha256": actual, "expected_sha256": expected}
            if actual != expected:
                report["preflight_errors"].append("missing or mismatched Unicode17 " + filename)
    try:
        report["subreaper"] = ctypes.CDLL(None).prctl(36, 1, 0, 0, 0) == 0
    except (OSError, AttributeError):
        report["subreaper"] = False
    deadline = time.monotonic() + args.max_seconds

    def save():
        report["summary"] = {status: sum(row["status"] == status for row in report["suites"])
                             for status in ("passed", "failed", "timeout", "blocked", "skipped")}
        report["summary"]["unittest_groups"] = sum(row.get("unittest_groups") or 0 for row in report["suites"])
        report["summary"]["skipped_checks"] = sum(row.get("skipped_checks") or 0 for row in report["suites"])
        temporary = report_path.with_suffix(".json.tmp")
        temporary.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
        temporary.replace(report_path)

    save()
    for number, suite in enumerate(catalog, 1):
        row = {"name": suite.name, "category": suite.category, "status": "skipped"}
        if args.suite and suite.name not in args.suite:
            row["reason"] = "not selected"
        elif not suite.enabled:
            row["reason"] = suite.disabled_reason
        else:
            errors = list(report["preflight_errors"])
            if suite.transport == "unix" and not caps["unix_socket"]["available"]:
                errors.append("Unix sockets are unavailable")
            for requirement in suite.requirements:
                if requirement == "unix":
                    present = caps["unix_socket"]["available"]
                elif requirement == "Xvfb" and args.xvfb:
                    present = Path(args.xvfb).is_file() or bool(shutil.which(args.xvfb))
                elif requirement == "weston" and args.weston:
                    present = Path(args.weston).is_file() or bool(shutil.which(args.weston))
                elif requirement == "fcitx5" and args.fcitx:
                    present = Path(args.fcitx).is_file() or bool(shutil.which(args.fcitx))
                elif requirement == "xkbcommon":
                    present = caps["oracles"]["xkbcommon"]["available"]
                else:
                    present = caps["tools"].get(requirement)
                if not present:
                    errors.append("required tool/capability unavailable: " + requirement)
            if not (ROOT / suite.script).is_file():
                errors.append("required suite script is not implemented: " + suite.script)
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                errors.append("aggregate time limit exhausted")
            if errors:
                row.update(status="blocked", errors=errors)
            else:
                print(f"[{number}/{len(catalog)}] {suite.name}", flush=True)
                try:
                    row = run_suite(suite, args, output, min(suite.timeout * args.timeout_scale, remaining), caps)
                except (OSError, subprocess.SubprocessError) as error:
                    row.update(status="failed", error=str(error).replace(str(ROOT), "$WORKSPACE"))
                except KeyboardInterrupt:
                    row.update(status="failed", error="run interrupted; owned descendants cleaned up")
                    report["suites"].append(row)
                    report["finished"] = utc()
                    save()
                    return 130
                print(f"    {row['status']} ({row.get('duration_seconds', 0):.2f}s)", flush=True)
        report["suites"].append(row)
        save()
    after = source_hashes()
    report["source_changes_during_run"] = sorted(k for k in report["source_sha256"].keys() | after.keys()
                                                if report["source_sha256"].get(k) != after.get(k))
    report["binary_after"] = artifact(args.binary)
    binary_hashes = {r["binary_before"]["sha256"] for r in report["suites"] if r.get("binary_before")}
    if binary_hashes:
        if report["binary"]:
            binary_hashes.add(report["binary"]["sha256"])
        if report["binary_after"]:
            binary_hashes.add(report["binary_after"]["sha256"])
    report["binary_consistent"] = len(binary_hashes) <= 1
    report["source_consistent"] = not report["source_changes_during_run"]
    report["finished"] = utc()
    report["ok"] = (not report["preflight_errors"] and (report["source_consistent"] or not args.strict)
                    and report["binary_consistent"]
                    and all(r["status"] in ("passed", "skipped") for r in report["suites"]))
    save()
    print(json.dumps({"ok": report["ok"], "summary": report["summary"], "report": relative(report_path)}, indent=2))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
