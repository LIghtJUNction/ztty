#!/usr/bin/env python3
"""Measure owned terminal process trees and correctness-gated VT throughput."""
import argparse
from array import array
import hashlib
import fcntl
import math
import json
import os
import resource
from pathlib import Path
import shutil
import statistics
import struct
import subprocess
import tempfile
import termios
import time

from asm_native_test_support import PrivateX11

ROOT = Path(__file__).resolve().parents[1]
# The final four colored spaces are emitted after all workload text. Observing
# this otherwise unused dark color proves that the view painted the final bytes.
READY_PIXEL = 0x010203
READY_SUFFIX = "\x1b[48;2;1;2;3m    \x1b[0m"
# This policy is anchored to the user's original baseline, never --baseline.
FIXED_MEMORY_BASELINE_COMMIT = "13f93690ad06ea4be36c7424243ed8135e29d19e"
FIXED_MEMORY_BASELINE_KIB = {"ascii": 5429, "cjk": 34165, "emoji": 15929}
FIXED_MEMORY_ROLES = {"view", "broker", "worker", "watcher"}
TEXT = {
    "ascii": "ztty memory measurement\r\nThe quick brown fox jumps over the lazy dog.\r\n0123456789 office ffi\r\n",
    "cjk": "ztty memory measurement\r\n中文终端内存测试，保持字体和功能完整。\r\n日本語の端末テスト。中文 office ffi\r\n",
    "emoji": "ztty memory measurement\r\nColor glyphs: 😀 🚀 🌍 🎉\r\nText and symbols: office ffi ∑ →\r\n",
}
PATTERNS = {
    "ascii": b"The quick brown fox jumps over the lazy dog. 0123456789 ",
    "scroll": b"plain line with fixed-width ASCII 0123456789\r\n",
    "sgr": b"\x1b[31mred\x1b[0m \x1b[1;34mbold blue\x1b[0m line\r\n",
    "cursor": b"\x1b[10;20Hupdate\x1b[2K\x1b[3;4Hreplacement\x1b[H",
    "utf8": "中文 日本語 e\u0301 \u03bb UTF-8\r\n".encode(),
    "region": b"\x1b[3;20r\x1b[20;1Hregion scroll\r\n\x1b[4;1H\x1b[M",
}


def identity(binary):
    return {"bytes": binary.stat().st_size, "sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}


def process_tree(roots, binary):
    expected = binary.stat()
    pending = [(pid, None) for pid in roots]
    seen = set()
    roles = {}
    rows = []
    while pending:
        pid, parent = pending.pop()
        if pid in seen:
            continue
        seen.add(pid)
        proc = Path("/proc") / str(pid)
        try:
            pending.extend((int(child), pid) for child in
                           (proc / f"task/{pid}/children").read_text().split())
            actual = (proc / "exe").stat()
            if (actual.st_dev, actual.st_ino) != (expected.st_dev, expected.st_ino):
                continue
            role = roots.get(pid) or {"broker": "worker", "view": "watcher"}.get(roles.get(parent))
            roles[pid] = role
            values = {}
            for line in (proc / "smaps_rollup").read_text().splitlines()[1:]:
                if ":" in line:
                    key, value = line.split(":", 1)
                    values[key] = int(value.split()[0])
            assert all(key in values for key in ("Rss", "Pss", "Swap", "SwapPss")), (pid, values)
            rows.append({"pid": pid, "parent_pid": parent, "role": role,
                         **{key: values.get(key, 0) for key in
                            ("Rss", "Pss", "Swap", "SwapPss", "Pss_Anon", "Pss_File", "Pss_Shmem")}})
        except (FileNotFoundError, ProcessLookupError):
            continue
    assert len(rows) == 4 and {row["role"] for row in rows} == {"view", "broker", "worker", "watcher"}, (
        "incomplete owned terminal process tree", rows)
    return rows


def terminal_geometry(rows):
    """Read the workload's actual PTY size without issuing terminal input."""
    worker, = (row["pid"] for row in rows if row["role"] == "worker")
    children = Path(f"/proc/{worker}/task/{worker}/children").read_text().split()
    child, = children  # The controlled workload is one shell, then exec sleep.
    fd = os.open(f"/proc/{child}/fd/0", os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
    try:
        height, width, _, _ = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, bytes(8)))
        return [width, height]
    finally:
        os.close(fd)


def fixed_memory_acceptance(report):
    """Fail closed on incomplete samples; compare sums to immutable limits."""
    result = {"schema": 1, "baseline_commit": FIXED_MEMORY_BASELINE_COMMIT,
              "variant": "current", "metric": "Pss+SwapPss", "units": "KiB",
              "aggregation": "median", "geometry_cells": [80, 24],
              "idle_after_marker_ms": 750, "roles": sorted(FIXED_MEMORY_ROLES),
              "cases": {}}
    rounds = report.get("rounds")
    for case, original_kib in FIXED_MEMORY_BASELINE_KIB.items():
        errors = []
        values = []
        entry = report.get("memory", {}).get(case, {})
        samples = entry.get("samples", {}).get("current", [])
        if type(rounds) is not int or not 1 <= rounds <= 21 or len(samples) != rounds:
            errors.append("missing or incorrect round count")
        for index, sample in enumerate(samples):
            reasons = []
            measurement = sample.get("measurement", {})
            if measurement.get("geometry_cells") != [80, 24]:
                reasons.append("actual PTY geometry is not verified as 80x24")
            elapsed = measurement.get("idle_elapsed_ms")
            if (measurement.get("idle_after_marker_ms") != 750 or
                    type(elapsed) not in (int, float) or not math.isfinite(elapsed) or elapsed < 750):
                reasons.append("marker-to-sample idle interval is not verified as 750 ms")
            if measurement.get("marker_verified") is not True:
                reasons.append("final painted marker is not verified")
            rows = sample.get("processes", [])
            by_role = {row.get("role"): row for row in rows}
            pids = [row.get("pid") for row in rows]
            if (len(rows) != 4 or set(by_role) != FIXED_MEMORY_ROLES or
                    any(type(pid) is not int or pid <= 0 for pid in pids) or len(set(pids)) != 4):
                reasons.append("owned process tree does not contain exactly one of each required role")
            elif (by_role["view"].get("parent_pid") is not None or
                  by_role["broker"].get("parent_pid") is not None or
                  by_role["worker"].get("parent_pid") != by_role["broker"]["pid"] or
                  by_role["watcher"].get("parent_pid") != by_role["view"]["pid"]):
                reasons.append("owned process tree parent relationships are inconsistent")
            totals = sample.get("totals_kib", {})
            for key in ("Pss", "SwapPss"):
                observed = [row.get(key) for row in rows]
                total = totals.get(key)
                if (type(total) is not int or total < 0 or
                        any(type(value) is not int or value < 0 for value in observed) or
                        sum(observed) != total):
                    reasons.append(f"{key} total does not match nonnegative per-process KiB values")
            if reasons:
                errors.extend(f"sample {index + 1}: {reason}" for reason in reasons)
            else:
                values.append(totals["Pss"] + totals["SwapPss"])
        # An invalid round invalidates the case; never drop it to obtain a pass.
        median = statistics.median(values) if values and not errors else None
        status = "invalid" if median is None else ("pass" if median * 10 <= original_kib else "fail")
        result["cases"][case] = {"original_baseline_kib": original_kib,
                                 "limit_kib": original_kib / 10,
                                 "sample_count": len(samples), "median_kib": median,
                                 "status": status, "errors": errors}
    statuses = {case["status"] for case in result["cases"].values()}
    result["status"] = "invalid" if "invalid" in statuses else ("fail" if "fail" in statuses else "pass")
    return result


def memory_sample(binary, name, text, *, verify_fixed=False):
    with PrivateX11(binary, shutil.which("Xvfb"), require_unix=True) as fixture:
        title = "ztty owned memory measurement"
        started = time.perf_counter()
        view = fixture.launch("--backend", "x11", "--geometry", "80x24",
                              "--name", "memory-" + name, "--title", title,
                              "-e", "/bin/sh", "-c", 'printf "%s" "$1"; exec sleep 60',
                              "ztty-memory-child", text + READY_SUFFIX)
        window = fixture.window(title)
        window_seconds = time.perf_counter() - started

        def content_ready():
            frame = fixture.driver.pixels(window)
            return frame if frame[2].count(READY_PIXEL) >= 64 else None

        fixture.driver.wait(content_ready)
        ready_at = time.perf_counter()
        time.sleep(.75)
        # Read memory at the idle deadline. A full X11 pixel readback can take
        # hundreds of milliseconds; validate it after collecting the tree.
        sampled_at = time.perf_counter()
        rows = process_tree({view.pid: "view", fixture.broker: "broker"}, binary)
        sampled_until = time.perf_counter()
        width, height, pixels = fixture.driver.pixels(window)
        assert pixels.count(READY_PIXEL) >= 64, "painted workload completion marker disappeared"
        pixels_verified_at = time.perf_counter()
        totals = {key: sum(row[key] for row in rows) for key in
                  ("Rss", "Pss", "Swap", "SwapPss", "Pss_Anon", "Pss_File", "Pss_Shmem")}
        sample = {"window_pixels": [width, height], "window_seconds": window_seconds,
                  "pixels_sha256": hashlib.sha256(array("I", pixels).tobytes()).hexdigest(),
                  "readiness": "final VT colored-space marker visible before idle interval",
                  "processes": rows, "totals_kib": totals}
        if verify_fixed:
            sample["measurement"] = {"idle_after_marker_ms": 750,
                                     "idle_elapsed_ms": (sampled_at - ready_at) * 1000,
                                     "idle_sample_end_ms": (sampled_until - ready_at) * 1000,
                                     "post_sample_pixel_readback_ms": (pixels_verified_at - sampled_until) * 1000,
                                     "marker_verified": True}
            try:
                sample["measurement"]["geometry_cells"] = terminal_geometry(rows)
            except (OSError, ValueError) as error:
                sample["measurement"]["geometry_error"] = str(error)
        return sample


def vt_sample(binary, config, payload, cpu):
    usage_before = resource.getrusage(resource.RUSAGE_CHILDREN)
    started = time.perf_counter()
    result = subprocess.run([str(binary), "--config", str(config), "--geometry", "80x24",
                             "--scrollback", "100000", "--read-size", "65536", "--bench"],
                            input=payload, capture_output=True, check=True, timeout=30,
                            preexec_fn=lambda: os.sched_setaffinity(0, {cpu}))
    elapsed = time.perf_counter() - started
    usage_after = resource.getrusage(resource.RUSAGE_CHILDREN)
    user_seconds = usage_after.ru_utime - usage_before.ru_utime
    system_seconds = usage_after.ru_stime - usage_before.ru_stime
    cpu_seconds = user_seconds + system_seconds
    assert cpu_seconds > 0, "child CPU accounting unavailable"
    parsed = json.loads(result.stdout)
    assert parsed["bytes"] == len(payload), ("VT input was not fully consumed", len(payload), parsed)
    return {"seconds": elapsed, "mib_per_second": len(payload) / (1048576 * elapsed),
            "cpu_seconds": cpu_seconds, "user_cpu_seconds": user_seconds,
            "system_cpu_seconds": system_seconds,
            "cpu_mib_per_second": len(payload) / (1048576 * cpu_seconds),
            "voluntary_context_switches": usage_after.ru_nvcsw - usage_before.ru_nvcsw,
            "involuntary_context_switches": usage_after.ru_nivcsw - usage_before.ru_nivcsw,
            "result": parsed}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/ztty")
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--accept-fixed-memory", action="store_true",
                        help="enforce original 80x24 process-tree limits (ASCII 542.9, CJK 3416.5, "
                             "emoji 1592.9 KiB); exit 0/pass, 1/over-limit, 2/invalid samples")
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--cpu", type=int, help="pin both VT variants to this allowed CPU")
    parser.add_argument("--output", type=Path, default=ROOT / "artifacts/asm/memory-performance.json")
    args = parser.parse_args()
    if not 1 <= args.rounds <= 21:
        parser.error("--rounds must be 1..21")
    allowed_cpus = os.sched_getaffinity(0)
    cpu = min(allowed_cpus) if args.cpu is None else args.cpu
    if cpu not in allowed_cpus:
        parser.error("--cpu must be in the current affinity mask")
    variants = {"current": args.binary.resolve()}
    if args.baseline:
        variants = {"baseline": args.baseline.resolve(), **variants}
    report = {"schema": 3, "scope": "Owned 80x24 X11 windows; terminal processes include broker, worker and watcher. Child commands and Xvfb are excluded.",
              "units": "Linux smaps KiB. Pss+SwapPss is proportional; Swap is separately reported without deduplication. SwapPss omits swapped shmem pages. VT wall timing includes process startup and input transport; CPU timing is child user+system time and is separately reported without discarding wall-time samples.",
              "memory": {}, "vt": {}, "binaries": {name: identity(path) for name, path in variants.items()},
              "rounds": args.rounds}
    for case, text in TEXT.items():
        samples = {name: [] for name in variants}
        for number in range(args.rounds):
            order = list(variants) if number % 2 == 0 else list(reversed(variants))
            for name in order:
                samples[name].append(memory_sample(variants[name], case, text,
                                                   verify_fixed=args.accept_fixed_memory))
        images = {(sample["pixels_sha256"], tuple(sample["window_pixels"]))
                  for values in samples.values() for sample in values}
        assert len(images) == 1, ("rendered output changed", case, images)
        report["memory"][case] = {"samples": samples, "summary": {
            name: {"pss_kib": statistics.median(sample["totals_kib"]["Pss"] for sample in values),
                   "swappss_kib": statistics.median(sample["totals_kib"]["SwapPss"] for sample in values),
                   "swap_kib_sum": statistics.median(sample["totals_kib"]["Swap"] for sample in values),
                   "pss_plus_swappss_kib": statistics.median(sample["totals_kib"]["Pss"] + sample["totals_kib"]["SwapPss"] for sample in values),
                   "window_seconds": statistics.median(sample["window_seconds"] for sample in values)}
            for name, values in samples.items()}}
        print("MEMORY", case, json.dumps(report["memory"][case]["summary"]), flush=True)
    report["cpu_affinity"] = [cpu]
    with tempfile.TemporaryDirectory(prefix="ztty-vt-benchmark-") as temp:
        config = Path(temp) / "config"
        config.touch()
        for case, pattern in PATTERNS.items():
            payload = pattern * (8 * 1048576 // len(pattern))
            samples = {name: [] for name in variants}
            expected = None
            for binary in variants.values():
                warmup = vt_sample(binary, config, payload, cpu)
                if expected is None:
                    expected = warmup["result"]
                assert warmup["result"] == expected, ("VT result changed", case)
            for number in range(args.rounds):
                order = list(variants) if number % 2 == 0 else list(reversed(variants))
                for name in order:
                    sample = vt_sample(variants[name], config, payload, cpu)
                    assert sample["result"] == expected, ("VT result changed", case, name)
                    samples[name].append(sample)
            report["vt"][case] = {"bytes": len(payload), "input_sha256": hashlib.sha256(payload).hexdigest(),
                                  "samples": samples, "median_mib_per_second": {
                                      name: statistics.median(sample["mib_per_second"] for sample in values)
                                      for name, values in samples.items()},
                                  "median_cpu_mib_per_second": {
                                      name: statistics.median(sample["cpu_mib_per_second"] for sample in values)
                                      for name, values in samples.items()}}
            print("VT", case, json.dumps(report["vt"][case]["median_mib_per_second"]), flush=True)
            print("VT_CPU", case, json.dumps(report["vt"][case]["median_cpu_mib_per_second"]), flush=True)
    assert {name: identity(path) for name, path in variants.items()} == report["binaries"]
    if args.accept_fixed_memory:
        report["fixed_memory_acceptance"] = fixed_memory_acceptance(report)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print("REPORT", args.output)
    if args.accept_fixed_memory:
        acceptance = report["fixed_memory_acceptance"]
        print("FIXED_MEMORY_ACCEPTANCE", json.dumps(acceptance), flush=True)
        return {"pass": 0, "fail": 1, "invalid": 2}[acceptance["status"]]


if __name__ == "__main__":
    raise SystemExit(main())
