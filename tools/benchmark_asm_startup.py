#!/usr/bin/env python3
"""Measure cold and warm ztty window mapping on the current Hyprland desktop."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import signal
import statistics
import subprocess
import time


def command_json(arguments, env, timeout=10):
    result = subprocess.run(arguments, env=env, capture_output=True, text=True,
                            timeout=timeout, check=True)
    return json.loads(result.stdout)


def measure(binary, config, mode, trial, backend="auto"):
    token = secrets.token_hex(12)
    name = "ztty-startup-" + token
    env = dict(os.environ, ZTTY_SOCKET="@" + name)
    for key in ("ZTTY_SESSION_TCP", "ZTTY_SESSION_TOKEN", "WAYLAND_SOCKET"):
        env.pop(key, None)
    process = None
    broker = None
    polls = 0

    def cli(*arguments):
        return command_json([str(binary), *arguments], env, timeout=5)

    try:
        if mode == "warm":
            broker = int(cli("list")["broker_pid"])
        start = time.perf_counter_ns()
        process = subprocess.Popen(
            [str(binary), "--config", str(config), "--backend", backend,
             "--geometry", "80x24", "--name", name, "--title", name,
             "-e", "/bin/sh", "-c",
             "printf 'ztty startup probe\\r\\n'; exec sleep 30"],
            env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            clients = command_json(["hyprctl", "-j", "clients"], env)
            observed = time.perf_counter_ns()
            polls += 1
            window = next((item for item in clients
                           if item.get("title") == name and item.get("mapped")), None)
            if window:
                if backend == "wayland" and window.get("xwayland"):
                    raise RuntimeError("expected a native Wayland window")
                return {"binary": str(binary), "broker": mode, "trial": trial,
                        "exec_to_mapped_ms": (observed-start)/1_000_000,
                        "view_pid": window["pid"], "polls": polls,
                        "window_size": window.get("size"),
                        "monitor": window.get("monitor"),
                        "xwayland": bool(window.get("xwayland"))}
            if process.poll() is not None:
                raise RuntimeError(process.stderr.read().decode(errors="replace"))
            time.sleep(.005)
        raise TimeoutError("native Wayland window was not mapped within 15 seconds")
    finally:
        try:
            listing = cli("list")
            broker = int(listing["broker_pid"])
            for session in listing.get("sessions", []):
                selector = session.get("session_uri") or session.get("uri") or session.get("id")
                if selector:
                    cli("close", str(selector))
        except (OSError, subprocess.SubprocessError, ValueError, KeyError):
            pass
        if broker is not None:
            try:
                os.kill(broker, signal.SIGTERM)
            except ProcessLookupError:
                pass
        if process is not None:
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=3)
            if process.stderr:
                process.stderr.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", required=True, type=Path)
    parser.add_argument("--candidate", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--rounds", type=int, default=3)
    parser.add_argument("--backend", choices=("auto", "wayland", "x11"), default="auto")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if args.rounds < 1:
        parser.error("--rounds must be positive")
    if not os.environ.get("WAYLAND_DISPLAY"):
        parser.error("run in the target Wayland desktop environment")
    binaries = [args.baseline.resolve(strict=True), args.candidate.resolve(strict=True)]
    config = args.config.resolve(strict=True)
    report = {
        "scope": "Hyprland; process launch to compositor-reported mapped window",
        "requested_backend": args.backend,
        "workload": "80x24 requested PTY; supplied real configuration; controlled ASCII shell",
        "timing": "untraced monotonic clock; hyprctl polling with 5 ms sleeps",
        "limitations": "includes polling and compositor scheduling; excludes panel scanout and interactive shell initialization",
        "configuration": {"path": str(config),
                          "sha256": hashlib.sha256(config.read_bytes()).hexdigest(),
                          "font": [line.strip() for line in config.read_text().splitlines()
                                   if line.strip().startswith("font")]},
        "monitors": [{key: item.get(key) for key in
                      ("id", "name", "width", "height", "refreshRate", "scale")}
                     for item in command_json(["hyprctl", "-j", "monitors"], os.environ)],
        "binaries": {str(path): {"bytes": path.stat().st_size,
                                "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
                                "version": subprocess.check_output(
                                    [str(path), "--version"], text=True).strip()}
                     for path in binaries},
        "samples": [],
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    try:
        for trial in range(args.rounds):
            order = binaries if trial % 2 == 0 else list(reversed(binaries))
            for binary in order:
                for mode in ("cold", "warm"):
                    sample = measure(binary, config, mode, trial, args.backend)
                    report["samples"].append(sample)
                    print(json.dumps(sample), flush=True)
                    args.output.write_text(json.dumps(report, indent=2) + "\n")
        report["median_ms"] = {
            str(binary): {
                mode: statistics.median(row["exec_to_mapped_ms"]
                                        for row in report["samples"]
                                        if row["binary"] == str(binary) and row["broker"] == mode)
                for mode in ("cold", "warm")}
            for binary in binaries}
        print(json.dumps({"median_ms": report["median_ms"]}), flush=True)
    finally:
        args.output.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
