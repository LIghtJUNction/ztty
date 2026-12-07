#!/usr/bin/env python3
"""Model tests for the optional fixed memory acceptance policy; no X11 needed."""
from contextlib import redirect_stdout
from copy import deepcopy
import fcntl
import io
import json
import os
from pathlib import Path
import pty
import struct
import subprocess
import sys
import tempfile
import termios
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import benchmark_asm_memory as benchmark


def sample(pss=500, swappss=0, geometry=(80, 24)):
    rows = [{"pid": 101, "parent_pid": None, "role": "view", "Pss": pss, "SwapPss": swappss},
            {"pid": 102, "parent_pid": None, "role": "broker", "Pss": 0, "SwapPss": 0},
            {"pid": 103, "parent_pid": 102, "role": "worker", "Pss": 0, "SwapPss": 0},
            {"pid": 104, "parent_pid": 101, "role": "watcher", "Pss": 0, "SwapPss": 0}]
    return {"processes": rows, "totals_kib": {"Pss": pss, "SwapPss": swappss, "Swap": 0},
            "window_seconds": .1, "window_pixels": [800, 600], "pixels_sha256": "a" * 64,
            "measurement": {"geometry_cells": list(geometry), "idle_after_marker_ms": 750,
                            "idle_elapsed_ms": 753.0, "marker_verified": True}}


def report(samples=None):
    samples = [sample()] if samples is None else samples
    return {"rounds": len(samples), "memory": {
        case: {"samples": {"current": deepcopy(samples)}, "summary": {}}
        for case in ("ascii", "cjk", "emoji")}}


class FixedMemoryAcceptance(unittest.TestCase):
    def test_original_thresholds_and_baseline_are_fixed(self):
        data = report()
        for case in data["memory"].values():
            case["samples"]["baseline"] = [sample(900000)]
            case["summary"] = {"baseline": {"pss_plus_swappss_kib": 900000},
                               "current": {"pss_plus_swappss_kib": 0}}
        result = benchmark.fixed_memory_acceptance(data)
        self.assertEqual(result["baseline_commit"], "13f93690ad06ea4be36c7424243ed8135e29d19e")
        self.assertEqual({name: value["limit_kib"] for name, value in result["cases"].items()},
                         {"ascii": 542.9, "cjk": 3416.5, "emoji": 1592.9})
        self.assertEqual(result["status"], "pass")

    def test_each_case_enforces_its_limit_including_swap(self):
        for case, last_integer in (("ascii", 542), ("cjk", 3416), ("emoji", 1592)):
            with self.subTest(case=case):
                data = report()
                data["memory"][case]["samples"]["current"] = [sample(last_integer)]
                self.assertEqual(benchmark.fixed_memory_acceptance(data)["cases"][case]["status"], "pass")
                data["memory"][case]["samples"]["current"] = [sample(last_integer, 1)]
                self.assertEqual(benchmark.fixed_memory_acceptance(data)["cases"][case]["status"], "fail")

    def test_median_of_per_round_sums_not_sum_of_medians(self):
        result = benchmark.fixed_memory_acceptance(report([sample(10, 500), sample(500, 10), sample(500, 500)]))
        self.assertEqual(result["cases"]["ascii"]["median_kib"], 510)
        self.assertEqual(result["status"], "pass")
        even = benchmark.fixed_memory_acceptance(report([sample(542), sample(543)]))
        self.assertEqual(even["cases"]["ascii"]["median_kib"], 542.5)
        self.assertEqual(even["cases"]["ascii"]["status"], "pass")
        boundary = report([sample(1), sample(1)])
        boundary["memory"]["cjk"]["samples"]["current"] = [sample(3416), sample(3417)]
        self.assertEqual(benchmark.fixed_memory_acceptance(boundary)["cases"]["cjk"]["status"], "pass")

    def test_invalid_contract_cannot_be_dropped_to_obtain_pass(self):
        mutations = {
            "geometry": lambda item: item["measurement"].update(geometry_cells=[80, 25]),
            "geometry_unverified": lambda item: item.pop("measurement"),
            "delay": lambda item: item["measurement"].update(idle_after_marker_ms=1000),
            "early": lambda item: item["measurement"].update(idle_elapsed_ms=749.9),
            "nonfinite": lambda item: item["measurement"].update(idle_elapsed_ms=float("nan")),
            "marker": lambda item: item["measurement"].update(marker_verified=False),
            "role_missing": lambda item: item["processes"].pop(),
            "role_duplicate": lambda item: item["processes"][3].update(role="worker"),
            "role_extra": lambda item: item["processes"].append(dict(item["processes"][0], pid=105)),
            "pid_duplicate": lambda item: item["processes"][3].update(pid=103),
            "wrong_parent": lambda item: item["processes"][2].update(parent_pid=101),
            "total_mismatch": lambda item: item["totals_kib"].update(Pss=1),
            "negative": lambda item: item["processes"][0].update(SwapPss=-1),
        }
        for name, mutate in mutations.items():
            with self.subTest(name=name):
                data = report([sample(1), sample(2), sample(3)])
                mutate(data["memory"]["ascii"]["samples"]["current"][1])
                result = benchmark.fixed_memory_acceptance(data)
                self.assertEqual(result["status"], "invalid")
                self.assertIsNone(result["cases"]["ascii"]["median_kib"])
                self.assertTrue(result["cases"]["ascii"]["errors"])

    def test_missing_cases_or_rounds_cannot_pass(self):
        for change in (lambda data: data["memory"].pop("emoji"),
                       lambda data: data.update(rounds=2),
                       lambda data: data["memory"]["cjk"]["samples"].update(current=[])):
            data = report()
            change(data)
            self.assertEqual(benchmark.fixed_memory_acceptance(data)["status"], "invalid")

    def test_geometry_is_observed_from_the_owned_pty(self):
        master, slave = pty.openpty()
        child = None
        try:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 0, 0))
            child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(10)"], stdin=slave)
            rows = [{"pid": os.getpid(), "role": "worker"}]
            # Isolate child discovery; the PTY and both TIOCGWINSZ reads are real.
            with patch.object(benchmark.Path, "read_text", return_value=str(child.pid)):
                self.assertEqual(benchmark.terminal_geometry(rows), [80, 24])
                fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 55, 120, 0, 0))
                self.assertEqual(benchmark.terminal_geometry(rows), [120, 55])
        finally:
            if child is not None:
                child.terminate()
                child.wait()
            os.close(slave)
            os.close(master)

    def test_slow_final_pixel_readback_does_not_delay_memory_sample(self):
        clock = [1000.0]
        events = []
        frame = (8, 8, [benchmark.READY_PIXEL] * 64)

        def pixels(window):
            events.append("pixels")
            clock[0] += .185  # Observed cost of a full X11 readback on the host.
            return frame

        def sleep(seconds):
            events.append("sleep")
            clock[0] += seconds

        def memory(roots, binary):
            events.append("memory")
            clock[0] += .003
            return [{key: 1 for key in
                     ("Rss", "Pss", "Swap", "SwapPss", "Pss_Anon", "Pss_File", "Pss_Shmem")}]

        fixture = SimpleNamespace(broker=102,
                                  launch=lambda *args: SimpleNamespace(pid=101),
                                  window=lambda title: 1,
                                  driver=SimpleNamespace(pixels=pixels, wait=lambda callback: callback()))
        with (patch.object(benchmark, "PrivateX11") as context,
              patch.object(benchmark.time, "perf_counter", side_effect=lambda: clock[0]),
              patch.object(benchmark.time, "sleep", side_effect=sleep),
              patch.object(benchmark, "process_tree", side_effect=memory),
              patch.object(benchmark, "terminal_geometry", return_value=[80, 24])):
            context.return_value.__enter__.return_value = fixture
            value = benchmark.memory_sample(Path("/candidate"), "ascii", "test", verify_fixed=True)
        self.assertEqual(events, ["pixels", "sleep", "memory", "pixels"])
        self.assertAlmostEqual(value["measurement"]["idle_elapsed_ms"], 750.0)
        self.assertAlmostEqual(value["measurement"]["idle_sample_end_ms"], 753.0)
        self.assertAlmostEqual(value["measurement"]["post_sample_pixel_readback_ms"], 185.0)
        self.assertTrue(value["measurement"]["marker_verified"])
        self.assertEqual(value["window_pixels"], [8, 8])

    def run_cli(self, enabled, value, geometry=(80, 24), baseline=False):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "report.json"
            argv = ["benchmark_asm_memory.py", "--binary", "/current", "--rounds", "1", "--output", str(output)]
            if enabled:
                argv.append("--accept-fixed-memory")
            if baseline:
                argv.extend(["--baseline", "/baseline"])

            def measure(binary, name, text, *, verify_fixed=False):
                item = sample(900000 if binary.name == "baseline" else value, geometry=geometry)
                if not verify_fixed:
                    item.pop("measurement")
                return item

            with (patch.object(sys, "argv", argv), patch.object(benchmark.os, "sched_getaffinity", return_value={0}),
                  patch.object(benchmark, "memory_sample", side_effect=measure),
                  patch.object(benchmark, "identity", return_value={"bytes": 1000, "sha256": "b" * 64}),
                  patch.dict(benchmark.PATTERNS, {}, clear=True), redirect_stdout(io.StringIO())):
                code = benchmark.main()
            return code, json.loads(output.read_text())

    def test_optional_cli_exit_status_and_report(self):
        for expected_code, value, geometry in ((0, 500, (80, 24)), (1, 600, (80, 24)), (2, 500, (80, 25))):
            with self.subTest(code=expected_code):
                code, data = self.run_cli(True, value, geometry, baseline=True)
                self.assertEqual(code, expected_code)
                self.assertEqual(data["fixed_memory_acceptance"]["cases"]["ascii"]["limit_kib"], 542.9)
                self.assertEqual(data["fixed_memory_acceptance"]["status"], ("pass", "fail", "invalid")[code])

    def test_default_behavior_does_not_enable_acceptance(self):
        code, data = self.run_cli(False, 900000, geometry=(100, 40))
        self.assertIsNone(code)
        self.assertNotIn("fixed_memory_acceptance", data)


if __name__ == "__main__":
    unittest.main()
