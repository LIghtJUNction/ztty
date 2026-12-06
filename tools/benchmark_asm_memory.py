#!/usr/bin/env python3
"""Measure owned terminal process trees and correctness-gated VT throughput."""
import argparse
from array import array
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

from asm_native_test_support import PrivateX11

ROOT = Path(__file__).resolve().parents[1]
# The final four colored spaces are emitted after all workload text. Observing
# this otherwise unused dark color proves that the view painted the final bytes.
READY_PIXEL = 0x010203
READY_SUFFIX = "\x1b[48;2;1;2;3m    \x1b[0m"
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


def memory_sample(binary, name, text):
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
        time.sleep(.75)
        width, height, pixels = fixture.driver.pixels(window)
        assert pixels.count(READY_PIXEL) >= 64, "painted workload completion marker disappeared"
        rows = process_tree({view.pid: "view", fixture.broker: "broker"}, binary)
        totals = {key: sum(row[key] for row in rows) for key in
                  ("Rss", "Pss", "Swap", "SwapPss", "Pss_Anon", "Pss_File", "Pss_Shmem")}
        return {"window_pixels": [width, height], "window_seconds": window_seconds,
                "pixels_sha256": hashlib.sha256(array("I", pixels).tobytes()).hexdigest(),
                "readiness": "final VT colored-space marker visible before idle interval",
                "processes": rows, "totals_kib": totals}


def vt_sample(binary, config, payload, cpu):
    started = time.perf_counter()
    result = subprocess.run([str(binary), "--config", str(config), "--geometry", "80x24",
                             "--scrollback", "100000", "--read-size", "65536", "--bench"],
                            input=payload, capture_output=True, check=True, timeout=30,
                            preexec_fn=lambda: os.sched_setaffinity(0, {cpu}))
    elapsed = time.perf_counter() - started
    parsed = json.loads(result.stdout)
    assert parsed["bytes"] == len(payload), ("VT input was not fully consumed", len(payload), parsed)
    return {"seconds": elapsed, "mib_per_second": len(payload) / (1048576 * elapsed),
            "result": parsed}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/ztty")
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--output", type=Path, default=ROOT / "artifacts/asm/memory-performance.json")
    args = parser.parse_args()
    if not 1 <= args.rounds <= 21:
        parser.error("--rounds must be 1..21")
    variants = {"current": args.binary.resolve()}
    if args.baseline:
        variants = {"baseline": args.baseline.resolve(), **variants}
    report = {"schema": 2, "scope": "Owned 80x24 X11 windows; terminal processes include broker, worker and watcher. Child commands and Xvfb are excluded.",
              "units": "Linux smaps KiB. Pss+SwapPss is proportional; Swap is separately reported without deduplication. SwapPss omits swapped shmem pages. VT timing includes process startup and input transport.",
              "memory": {}, "vt": {}, "binaries": {name: identity(path) for name, path in variants.items()},
              "rounds": args.rounds}
    for case, text in TEXT.items():
        samples = {name: [] for name in variants}
        for number in range(args.rounds):
            order = list(variants) if number % 2 == 0 else list(reversed(variants))
            for name in order:
                samples[name].append(memory_sample(variants[name], case, text))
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
    cpu = min(os.sched_getaffinity(0))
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
                                      for name, values in samples.items()}}
            print("VT", case, json.dumps(report["vt"][case]["median_mib_per_second"]), flush=True)
    assert {name: identity(path) for name, path in variants.items()} == report["binaries"]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print("REPORT", args.output)


if __name__ == "__main__":
    main()
