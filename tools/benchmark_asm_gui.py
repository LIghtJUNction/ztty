#!/usr/bin/env python3
"""A/B first visible frame and unpaced native X11 refresh, with CPU/fault counts."""
from __future__ import annotations
import argparse
from array import array
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import shutil
import statistics
import struct
import sys
import time

from asm_native_test_support import PrivateX11

CHILD = r"""
import os,struct,sys,tty
tty.setraw(0)
fifo,scenario=sys.argv[1:3]
patterns={
 "ascii":"The quick brown fox jumps over the lazy dog. office ffi",
 "cjk":"中文终端内存测试，日本語の端末，保持功能和字体。",
 "emoji":"Color glyphs: 😀 🚀 🌍 🎉 office ffi ∑ →",
}
def paint(number):
 marker=f'\x1b[24;1H\x1b[48;2;{1+number%200};2;3m    \x1b[0m'
 data='\x1b[?25l\x1b[0m\x1b[2J'
 for row in range(1,24):
  data+=f'\x1b[{row};1H{number:08x} '+patterns[scenario]
 data=(data+marker).encode()
 while data:
  n=os.write(1,data);data=data[n:]
paint(0)
with open(fifo,'rb',buffering=0) as source:
 pending=b''
 while True:
  part=source.read(4-len(pending))
  if not part:break
  pending+=part
  if len(pending)!=4:continue
  number=struct.unpack('<I',pending)[0];pending=b''
  if number==0xffffffff:break
  paint(number)
"""


# These scalars never occur in the original per-scenario workload. The ASCII
# reference set is covered by DejaVu Sans Mono (which does not contain Alef).
# Runtime fallback/face selection is not observable here and stays unconfirmed.
NOVEL_GLYPHS = {
    "ascii": (0x0394, 0x0416, 0x2500, 0x2200, 0x03A9),
    "cjk": (0x5C71, 0x6CB3, 0x6D77, 0x6625, 0x79CB),
    "emoji": (0x1F422, 0x1F349, 0x1F3B9, 0x1F433, 0x1F9ED),
}
NOVEL_COMMAND = 0x80000000
STOP_COMMAND = 0xFFFFFFFF


def novel_plan(scenario):
    import ast
    tree = ast.parse(CHILD)
    assignments = [node for node in tree.body if isinstance(node, ast.Assign)
                   and any(isinstance(target, ast.Name) and target.id == "patterns"
                           for target in node.targets)]
    if len(assignments) != 1:
        raise AssertionError("cannot identify the original child patterns")
    patterns = ast.literal_eval(assignments[0].value)
    scalars = NOVEL_GLYPHS[scenario]
    if len(scalars) < 5 or len(set(scalars)) != len(scalars):
        raise AssertionError("novel scalars must be distinct and number at least five")
    prior = set(patterns[scenario]) | set(chr(cp) for cp in range(128))
    for scalar in scalars:
        if not 0 <= scalar <= 0x10FFFF or 0xD800 <= scalar <= 0xDFFF:
            raise AssertionError(("invalid novel scalar", scalar))
        if chr(scalar) in prior:
            raise AssertionError(("novel scalar already emitted by original workload", scalar))
    return scalars


def novel_child():
    # Keep CHILD itself byte-for-byte unchanged. Initial paint and ordinary
    # commands still use its original paint function; only tagged commands
    # enter this extension after the original measurements have finished.
    extension = r"""
novel_scalars=[int(value) for value in sys.argv[3].split(',')]
novel_next=0
def paint_novel(number):
 global novel_next
 index=number & 0x7fffffff
 if index!=novel_next or index>=len(novel_scalars):
  raise ValueError(('out-of-order novel glyph',index,novel_next))
 scalar=novel_scalars[index]
 if scalar in novel_scalars[:index] or chr(scalar) in patterns[scenario]:
  raise ValueError(('novel glyph already emitted',scalar))
 marker=f'\x1b[24;1H\x1b[48;2;{201+index};4;5m    \x1b[0m'
 data='\x1b[?25l\x1b[0m\x1b[2J'
 for row in range(1,24):
  extra=' '+chr(scalar) if row==1 else ''
  data+=f'\x1b[{row};1H00000000 '+patterns[scenario]+extra
 data=(data+marker).encode()
 while data:
  written=os.write(1,data)
  if written<=0:raise OSError('novel frame stdout write made no progress')
  data=data[written:]
 novel_next+=1
"""
    anchor = "paint(0)\nwith open(fifo,'rb',buffering=0) as source:"
    tail = "  if number==0xffffffff:break\n  paint(number)\n"
    if CHILD.count(anchor) != 1 or CHILD.count(tail) != 1:
        raise AssertionError("original FIFO protocol changed; review the novel extension")
    result = CHILD.replace(anchor, "paint(0)\n" + extension + "\nwith open(fifo,'rb',buffering=0) as source:", 1)
    return result.replace(tail, "  if number==0xffffffff:break\n"
                          "  if number & 0x80000000:paint_novel(number)\n"
                          "  else:paint(number)\n", 1)


WINDOW_POLL_SECONDS = .0005
WINDOW_TIMEOUT_SECONDS = 5.0


# Xlib.h XWindowAttributes uses C int/long/XID widths, not wire-protocol widths.
class XWindowAttributes(C.Structure):
    _fields_ = [("x", C.c_int), ("y", C.c_int), ("width", C.c_int), ("height", C.c_int),
                ("border_width", C.c_int), ("depth", C.c_int), ("visual", C.c_void_p),
                ("root", C.c_ulong), ("class_", C.c_int), ("bit_gravity", C.c_int),
                ("win_gravity", C.c_int), ("backing_store", C.c_int),
                ("backing_planes", C.c_ulong), ("backing_pixel", C.c_ulong),
                ("save_under", C.c_int), ("colormap", C.c_ulong),
                ("map_installed", C.c_int), ("map_state", C.c_int),
                ("all_event_masks", C.c_long), ("your_event_mask", C.c_long),
                ("do_not_propagate_mask", C.c_long), ("override_redirect", C.c_int),
                ("screen", C.c_void_p)]


IS_VIEWABLE = 2


def configure_cpu(cpu):
    allowed = sorted(os.sched_getaffinity(0))
    if cpu is not None:
        if cpu not in allowed:
            raise ValueError(f"CPU {cpu} is outside the allowed affinity {allowed}")
        os.sched_setaffinity(0, {cpu})
    actual = sorted(os.sched_getaffinity(0))
    if cpu is not None and actual != [cpu]:
        raise RuntimeError(("requested CPU affinity was not applied", cpu, actual))
    return {"requested_cpu": cpu, "allowed_before": allowed, "benchmark_affinity": actual,
            "children": "inherit benchmark affinity; checked per role when pinned"}


def optional_cpu_value(path):
    try:
        return path.read_text().strip()
    except OSError:
        return None


def cpu_policy(cpu):
    if cpu is None:
        return None
    root = Path("/sys/devices/system/cpu")
    policy = root / f"cpu{cpu}/cpufreq"
    return {"cpu": cpu, **{name: optional_cpu_value(policy / name) for name in
            ("scaling_driver", "scaling_governor", "scaling_min_freq", "scaling_max_freq",
             "cpuinfo_min_freq", "cpuinfo_max_freq", "energy_performance_preference")},
            "boost": optional_cpu_value(root / "cpufreq/boost"),
            "intel_no_turbo": optional_cpu_value(root / "intel_pstate/no_turbo"),
            "frequency_units": "kHz"}


def cpu_sample(pids, cpu):
    if cpu is None:
        return None
    affinities = {role: sorted(os.sched_getaffinity(pid)) for role, pid in pids.items()}
    if any(value != [cpu] for value in affinities.values()):
        raise AssertionError(("benchmark child changed CPU affinity", cpu, affinities))
    policy = Path("/sys/devices/system/cpu") / f"cpu{cpu}/cpufreq"
    return {"affinity": affinities,
            "scaling_cur_freq_khz": optional_cpu_value(policy / "scaling_cur_freq"),
            "cpuinfo_cur_freq_khz": optional_cpu_value(policy / "cpuinfo_cur_freq")}


def await_window(driver, title, timeout=WINDOW_TIMEOUT_SECONDS):
    if not 0 < timeout < float("inf"):
        raise ValueError("window timeout must be positive and finite")
    wanted = title.encode()
    get_attributes = driver.x.XGetWindowAttributes
    get_attributes.argtypes = [C.c_void_p, C.c_ulong, C.POINTER(XWindowAttributes)]
    get_attributes.restype = C.c_int
    attributes = XWindowAttributes()
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        windows = driver.windows()
        if time.monotonic() >= deadline:
            break
        for window, name in windows:
            if name == wanted:
                # A title can arrive before MapWindow; XGetImage is illegal
                # while that same window is still unmapped or unviewable.
                ready = get_attributes(driver.d, window, C.byref(attributes))
                if time.monotonic() >= deadline:
                    break
                if ready and attributes.map_state == IS_VIEWABLE:
                    return window
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        time.sleep(min(WINDOW_POLL_SECONDS, remaining))
    raise TimeoutError(("viewable window with exact title", title, timeout))


def identity(path):
    return {"path": str(path), "bytes": path.stat().st_size,
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def counters(pid):
    proc = Path("/proc") / str(pid)
    fields = (proc / "stat").read_text().rsplit(")", 1)[1].split()
    values = {"minor_faults": int(fields[7]), "major_faults": int(fields[9]),
              "cpu_ticks": int(fields[11]) + int(fields[12])}
    try:
        runtime = int((proc / "schedstat").read_text().split()[0])
        if runtime > 0:
            values["cpu_runtime_ns"] = runtime
    except (FileNotFoundError, PermissionError):
        pass
    for line in (proc / "smaps_rollup").read_text().splitlines():
        if ":" in line:
            key, raw = line.split(":", 1)
            if key in ("Pss", "Rss", "SwapPss"):
                values[key + "_kib"] = int(raw.split()[0])
    return values


def view_thread_counters(pid):
    task = Path("/proc") / str(pid) / "task" / str(pid)
    fields = (task / "stat").read_text().rsplit(")", 1)[1].split()
    result = {"minor_faults": int(fields[7]), "major_faults": int(fields[9]),
              "cpu_ticks": int(fields[11]) + int(fields[12])}
    try:
        runtime = int((task / "schedstat").read_text().split()[0])
        if runtime > 0:
            result["cpu_runtime_ns"] = runtime
    except (FileNotFoundError, PermissionError):
        pass
    return result


def snapshot_mappings(pid):
    # Only unnamed on-disk snapshot candidates are exposed, never other paths.
    import re
    header = re.compile(r"^([0-9a-f]+)-([0-9a-f]+) ([rwxps-]{4}) [0-9a-f]+ [0-9a-f]+:[0-9a-f]+ [0-9]+(?: +(.*))?$")
    wanted = ("Size", "Rss", "Pss", "Anonymous", "Swap", "SwapPss")
    records, current = [], None
    for line in (Path("/proc") / str(pid) / "smaps").read_text().splitlines():
        match = header.match(line)
        if match:
            path = match[4] or ""
            current = None
            if path.startswith("/var/tmp/") and path.endswith(" (deleted)"):
                current = {"path": path, "permissions": match[3],
                           "mapped_bytes": int(match[2], 16) - int(match[1], 16)}
                records.append(current)
            continue
        if current is not None and ":" in line:
            key, value = line.split(":", 1)
            if key in wanted:
                current[key + "_kib"] = int(value.split()[0])
    for record in records:
        if not all(key + "_kib" in record for key in ("Size", "Rss", "Pss", "Anonymous")):
            raise AssertionError("incomplete snapshot smaps accounting")
    return {"phase": "after_original_idle_before_novel_glyphs",
            "interpretation": "Observed /var/tmp deleted mappings only; no per-glyph face attribution.",
            "mappings": records}


def cpu_seconds(before, after, ticks):
    if "cpu_runtime_ns" in before and "cpu_runtime_ns" in after:
        return (after["cpu_runtime_ns"] - before["cpu_runtime_ns"]) / 1e9
    return (after["cpu_ticks"] - before["cpu_ticks"]) / ticks


def participants(view_pid, broker_pid, server_pid, binary):
    wanted = binary.stat()
    pending = [(view_pid, "view"), (broker_pid, "broker")]
    result = {"xvfb": server_pid}
    seen = set()
    while pending:
        pid, role = pending.pop()
        if pid in seen:
            continue
        seen.add(pid)
        proc = Path("/proc") / str(pid)
        try:
            actual = (proc / "exe").stat()
            if (actual.st_dev, actual.st_ino) != (wanted.st_dev, wanted.st_ino):
                continue
            result[role] = pid
            child_role = {"view": "watcher", "broker": "worker"}.get(role, "child")
            pending.extend((int(child), child_role) for child in
                           (proc / f"task/{pid}/children").read_text().split())
        except FileNotFoundError:
            continue
    if not {"view", "broker", "worker", "watcher"} <= result.keys():
        raise AssertionError(("incomplete terminal process tree", result))
    return result


def pixel(driver, window, x, y):
    image = driver.x.XGetImage(driver.d, window, x, y, 1, 1, (1 << 64) - 1, 2)
    if not image:
        raise AssertionError("XGetImage marker probe failed")
    try:
        return driver.x.XGetPixel(image, 0, 0) & 0xFFFFFF
    finally:
        driver.x.XDestroyImage(image)


def await_marker(driver, window, x, y, number, timeout=10):
    expected = ((1 + number % 200) << 16) | 0x0203
    deadline = time.perf_counter() + timeout
    while time.perf_counter() < deadline:
        if pixel(driver, window, x, y) == expected:
            return
    raise TimeoutError(("last painted marker", number, hex(expected)))


def novel_marker_rgb(index):
    if not 0 <= index < 5:
        raise AssertionError(("novel marker index outside fixed corpus", index))
    # Different green/blue channels make these disjoint from every legacy ID,
    # including legacy numbers after their 200-frame red-channel wraparound.
    return ((201 + index) << 16) | 0x0405


def await_novel_marker(driver, window, x, y, index, timeout=10):
    expected = novel_marker_rgb(index)
    deadline = time.perf_counter() + timeout
    observed = None
    while time.perf_counter() < deadline:
        observed = pixel(driver, window, x, y)
        if observed == expected:
            return
    raise TimeoutError(("novel glyph marker", index, hex(expected), observed))


def write_command(fd, number):
    data = struct.pack("<I", number)
    while data:
        written = os.write(fd, data)
        if written <= 0:
            raise OSError("FIFO command write made no progress")
        data = data[written:]


def frame_hash(driver, window):
    width, height, pixels = driver.pixels(window)
    return {"size": [width, height],
            "sha256": hashlib.sha256(array("I", pixels).tobytes()).hexdigest()}


def sample_novel_glyphs(fixture, view, window, source, x, y, scenario, ticks):
    samples = []
    for index, scalar in enumerate(novel_plan(scenario)):
        codepoint = f"U+{scalar:04X}"
        try:
            quiet_start = view_thread_counters(view.pid)
            quiet_time = time.perf_counter()
            time.sleep(.75)
            quiet_end = view_thread_counters(view.pid)
            memory = counters(view.pid)
            before = view_thread_counters(view.pid)
            sent = time.perf_counter()
            write_command(source, NOVEL_COMMAND + index)
            await_novel_marker(fixture.driver, window, x, y, index)
            visible = time.perf_counter()
            after = view_thread_counters(view.pid)
            pixels = frame_hash(fixture.driver, window)
        except Exception as error:
            raise RuntimeError(f"novel glyph {scenario}/{codepoint} index {index} failed") from error
        samples.append({
            "index": index, "scalar": scalar, "codepoint": codepoint,
            "glyph": chr(scalar), "command": NOVEL_COMMAND + index,
            "marker_rgb": f"#{novel_marker_rgb(index):06x}",
            "marker_probe": {"x": x, "y": y, "space_index": 4},
            "first_appearance_in_child_workload": True,
            "face_observation": "face_unconfirmed", "font_changed": None,
            "idle_seconds": .75, "observed_idle_seconds": sent - quiet_time,
            "visible_seconds": visible - sent, "view_thread_id": view.pid,
            "view_thread_cpu_counter": "task_schedstat_ns" if "cpu_runtime_ns" in before
                                       and "cpu_runtime_ns" in after else "task_stat_ticks",
            "idle_view_cpu_seconds": cpu_seconds(quiet_start, quiet_end, ticks),
            "first_frame_view_cpu_seconds": cpu_seconds(before, after, ticks),
            "first_frame_view_minor_faults": after["minor_faults"] - before["minor_faults"],
            "first_frame_view_major_faults": after["major_faults"] - before["major_faults"],
            "idle_view_pss_kib": memory["Pss_kib"], "idle_view_rss_kib": memory["Rss_kib"],
            "idle_view_swap_pss_kib": memory.get("SwapPss_kib"), "frame": pixels,
        })
    return samples


def verify_novel_pixels(samples, scenario):
    if {row.get("build") for row in samples} != {"baseline", "candidate"}:
        raise AssertionError(("novel pixel comparison needs both builds", scenario))
    expected = novel_plan(scenario)
    for sample_ in samples:
        rows = sample_.get("novel_glyphs_samples", [])
        if tuple(row["scalar"] for row in rows) != expected:
            raise AssertionError(("incomplete/out-of-order novel samples", scenario, sample_.get("build")))
    comparisons = []
    for index, scalar in enumerate(expected):
        fingerprints = {(tuple(sample_["novel_glyphs_samples"][index]["frame"]["size"]),
                         sample_["novel_glyphs_samples"][index]["frame"]["sha256"])
                        for sample_ in samples}
        if len(fingerprints) != 1:
            raise AssertionError(("novel glyph full-window pixels differ", scenario,
                                  f"U+{scalar:04X}", fingerprints))
        size, fingerprint = next(iter(fingerprints))
        comparisons.append({"scalar": scalar, "codepoint": f"U+{scalar:04X}",
                            "size": list(size), "sha256": fingerprint})
    return {"status": "passed", "full_window_pixels_equal": True, "glyphs": comparisons}


def summarize_novel(values):
    rows = [row for value in values for row in value["novel_glyphs_samples"]]
    latencies = sorted(row["visible_seconds"] for row in rows)
    glyphs = []
    for scalar in dict.fromkeys(row["scalar"] for row in rows):
        subset = [row for row in rows if row["scalar"] == scalar]
        glyphs.append({"scalar": scalar, "codepoint": f"U+{scalar:04X}", "samples": len(subset),
                       "visible_median_seconds": statistics.median(row["visible_seconds"] for row in subset),
                       "view_cpu_median_seconds": statistics.median(row["first_frame_view_cpu_seconds"] for row in subset),
                       "view_minor_faults_median": statistics.median(row["first_frame_view_minor_faults"] for row in subset),
                       "face_observation": "face_unconfirmed"})
    return {"samples": len(rows), "idle_seconds": .75,
            "visible_p50_seconds": statistics.median(latencies),
            "visible_p95_seconds": latencies[min(len(latencies) - 1, int(len(latencies) * .95))],
            "view_cpu_ms_per_first_frame": 1000 * statistics.mean(row["first_frame_view_cpu_seconds"] for row in rows),
            "view_minor_faults_per_first_frame": statistics.median(row["first_frame_view_minor_faults"] for row in rows),
            "glyphs": glyphs}


def sample(binary, scenario, xvfb, frames, warmup, idle_trials, novel_glyphs=False, cpu=None):
    with PrivateX11(binary, xvfb, require_unix=True) as fixture:
        fifo = fixture.root / "frames"
        os.mkfifo(fifo, 0o600)
        source = os.open(fifo, os.O_RDWR | os.O_CLOEXEC)
        try:
            title = "ztty owned graphical throughput"
            child = CHILD
            extra = []
            if novel_glyphs:
                child = novel_child()
                extra = [",".join(str(cp) for cp in novel_plan(scenario))]
            started = time.perf_counter()
            view = fixture.launch("--backend", "x11", "--geometry", "80x24",
                                  "--name", "gui-bench", "--title", title,
                                  "-e", sys.executable, "-c", child, str(fifo), scenario, *extra)
            window = await_window(fixture.driver, title)
            mapped = time.perf_counter()
            width, height = fixture.driver.geometry(window)
            # Fixed acceptance geometry and padding; marker is a colored space
            # in terminal row 24, away from every glyph and the hidden cursor.
            x, y = 14, 12 + ((height - 24) // 24) * 23 + 2
            await_marker(fixture.driver, window, x, y, 0)
            first_visible = time.perf_counter()
            first_pixels = frame_hash(fixture.driver, window)
            for number in range(1, warmup + 1):
                os.write(source, struct.pack("<I", number))
                await_marker(fixture.driver, window, x, y, number)
            pids = participants(view.pid, fixture.broker, fixture.server.pid, binary)
            probe_start = time.perf_counter()
            for _ in range(100):
                pixel(fixture.driver, window, x, y)
            probe_seconds = (time.perf_counter() - probe_start) / 100
            cpu_before = cpu_sample(pids, cpu)
            before = {role: counters(pid) for role, pid in pids.items()}
            latencies = []
            start = time.perf_counter()
            for number in range(warmup + 1, warmup + frames + 1):
                sent = time.perf_counter()
                os.write(source, struct.pack("<I", number))
                await_marker(fixture.driver, window, x, y, number)
                latencies.append(time.perf_counter() - sent)
            duration = time.perf_counter() - start
            after = {role: counters(pid) for role, pid in pids.items()}
            cpu_after = cpu_sample(pids, cpu)
            final_pixels = frame_hash(fixture.driver, window)
            ticks = os.sysconf("SC_CLK_TCK")
            idle_samples = []
            for index in range(idle_trials):
                quiet_start = counters(view.pid)
                time.sleep(.75)  # The established idle interval; outside active FPS timing.
                quiet_end = counters(view.pid)
                number = warmup + frames + index + 1
                sent = time.perf_counter()
                os.write(source, struct.pack("<I", number))
                await_marker(fixture.driver, window, x, y, number)
                visible = time.perf_counter()
                resumed = counters(view.pid)
                idle_samples.append({
                    "idle_seconds": .75, "visible_seconds": visible - sent,
                    "idle_view_cpu_seconds":
                    cpu_seconds(quiet_start, quiet_end, ticks),
                    "first_frame_view_cpu_seconds":
                    cpu_seconds(quiet_end, resumed, ticks),
                    "first_frame_view_minor_faults":
                    resumed["minor_faults"] - quiet_end["minor_faults"],
                    "idle_view_pss_kib": quiet_end["Pss_kib"],
                    "idle_view_rss_kib": quiet_end["Rss_kib"],
                })
            resumed_pixels = frame_hash(fixture.driver, window) if idle_trials else final_pixels
            if novel_glyphs:
                font_mappings = snapshot_mappings(view.pid)
                # A PTY write can be split: observe the fourth colored space,
                # the final visible character, rather than its first neighbor.
                novel_x = x + 3 * ((width - 24) // 80)
                novel_samples = sample_novel_glyphs(fixture, view, window, source, novel_x, y, scenario, ticks)
            per_process = {}
            for role in pids:
                a, b = before[role], after[role]
                per_process[role] = {
                    "pid": pids[role],
                    "cpu_seconds": cpu_seconds(a, b, ticks),
                    "cpu_seconds_ticks": (b["cpu_ticks"] - a["cpu_ticks"]) / ticks,
                    "cpu_counter": "schedstat_ns" if "cpu_runtime_ns" in a
                                   and "cpu_runtime_ns" in b else "stat_ticks",
                    "minor_faults": b["minor_faults"] - a["minor_faults"],
                    "major_faults": b["major_faults"] - a["major_faults"],
                    "after_pss_kib": b.get("Pss_kib"),
                    "after_rss_kib": b.get("Rss_kib"),
                    "after_swap_pss_kib": b.get("SwapPss_kib"),
                }
            result = {
                "scenario": scenario, "geometry": [width, height], "frames": frames,
                "map_seconds": mapped - started,
                "window_found_seconds": mapped - started,
                "first_visible_seconds": first_visible - started,
                "duration_seconds": duration, "visible_frames_per_second": frames / duration,
                "latency_seconds": latencies,
                "latency_p50_seconds": statistics.median(latencies),
                "latency_p95_seconds": sorted(latencies)[min(frames - 1, int(frames * .95))],
                "marker_probe_seconds": probe_seconds, "processes": per_process,
                "first_frame": first_pixels, "final_frame": final_pixels,
                "post_idle_frame": resumed_pixels, "idle_samples": idle_samples,
            }
            if cpu is not None:
                result["cpu_environment"] = {"before_active": cpu_before, "after_active": cpu_after}
            if novel_glyphs:
                result["novel_glyphs_samples"] = novel_samples
                result["font_snapshot_candidates"] = font_mappings
            return result
        finally:
            if novel_glyphs:
                try:
                    write_command(source, STOP_COMMAND)
                except OSError:
                    pass
            os.close(source)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--xvfb", default=shutil.which("Xvfb"))
    parser.add_argument("--cpu", type=int, help="pin the benchmark and all newly created children to one allowed CPU")
    parser.add_argument("--trials", type=int, default=3)
    parser.add_argument("--frames", type=int, default=120)
    parser.add_argument("--warmup", type=int, default=4)
    parser.add_argument("--idle-trials", type=int, default=5)
    parser.add_argument("--novel-glyphs", action="store_true",
                        help="append five first-use scalar frames after 750ms idle each; verify full-window A/B pixels")
    parser.add_argument("--scenarios", nargs="+", choices=["ascii", "cjk", "emoji"],
                        default=["ascii", "cjk", "emoji"])
    args = parser.parse_args()
    if (not args.xvfb or args.trials < 1 or args.frames < 2 or args.warmup < 0
            or args.idle_trials < 0):
        parser.error("requires Xvfb, positive trials, frames >= 2 and warmup >= 0")
    if args.novel_glyphs:
        if args.warmup + args.frames + args.idle_trials >= NOVEL_COMMAND:
            parser.error("ordinary frame commands would overlap the novel command namespace")
        for scenario in args.scenarios:
            novel_plan(scenario)
    try:
        affinity = configure_cpu(args.cpu)  # Before any fixture or subprocess is created.
    except (OSError, ValueError, RuntimeError) as error:
        parser.error(str(error))
    binaries = {"baseline": args.baseline.resolve(), "candidate": args.candidate.resolve()}
    report = {
        "schema": 2,
        "measurement": {"kernel": os.uname().release, "affinity": affinity,
                        "cpu_policy": cpu_policy(args.cpu),
                        "window_wait": {"clock": "monotonic", "poll_seconds": WINDOW_POLL_SECONDS,
                                        "timeout_seconds": WINDOW_TIMEOUT_SECONDS, "match": "exact UTF-8 title bytes and IsViewable"},
                        "frequency_note": "Pinned CPU frequencies are point readings outside active counter windows, not a fixed frequency or interval average."},
        "scope": "Owned 80x24 X11 windows, default fixture fonts/padding. Each update redraws "
                 "all 24 rows. Next update is sent immediately after the previous final "
                 "colored-space marker is visible; no sleep or target-fps throttle is added. "
                 "Xvfb and ztty CPU/fault/PSS are reported separately. CPU uses schedstat "
                 "nanoseconds when available, with stat ticks retained. Afterwards each "
                 "idle-resume sample waits the established 750ms idle interval, then times "
                 "the next final marker. These PSS values follow a full-viewport workload; "
                 "the separate three-line acceptance memory benchmark remains unchanged.",
        "baseline_identity": identity(binaries["baseline"]),
        "candidate_identity": identity(binaries["candidate"]),
        "trials": args.trials, "frames_per_trial": args.frames, "warmup": args.warmup,
        "idle_trials": args.idle_trials, "idle_seconds": .75,
        "samples": [],
    }
    if args.novel_glyphs:
        report["schema"] = 3
        report["novel_glyphs"] = {
            "enabled": True, "status": "running", "idle_seconds": .75,
            "placement": "one new scalar on row 1, after all original measurements; no novel warmup",
            "face_observation": "face_unconfirmed",
            "novelty_scope": "Scalars not previously emitted by the benchmark child in this fixture; runtime face/cache internals are not instrumented.",
            "corpus": {scenario: [f"U+{cp:04X}" for cp in novel_plan(scenario)] for scenario in args.scenarios},
        }
    for trial in range(args.trials):
        for scenario in args.scenarios:
            order = ("baseline", "candidate") if trial % 2 == 0 else ("candidate", "baseline")
            for name in order:
                try:
                    result = sample(binaries[name], scenario, args.xvfb, args.frames,
                                    args.warmup, args.idle_trials, args.novel_glyphs, args.cpu)
                except Exception as error:
                    if args.novel_glyphs:
                        report["novel_glyphs"].update(status="failed", failure={
                            "build": name, "scenario": scenario, "trial": trial,
                            "error": repr(error), "cause": repr(error.__cause__) if error.__cause__ else None})
                        args.output.parent.mkdir(parents=True, exist_ok=True)
                        args.output.write_text(json.dumps(report, indent=2) + "\n")
                    raise
                result.update(build=name, trial=trial)
                report["samples"].append(result)
                args.output.parent.mkdir(parents=True, exist_ok=True)
                args.output.write_text(json.dumps(report, indent=2) + "\n")
                print(json.dumps({"build": name, "scenario": scenario, "trial": trial,
                                  "window_found_seconds": result["window_found_seconds"],
                                  "first_visible_seconds": result["first_visible_seconds"],
                                  "fps": result["visible_frames_per_second"],
                                  "view_minor_faults_per_frame":
                                  result["processes"]["view"]["minor_faults"] / args.frames,
                                  "idle_resume_median_seconds":
                                  statistics.median(s["visible_seconds"] for s in result["idle_samples"])
                                  if result["idle_samples"] else None}),
                      flush=True)
    summary = {}
    for scenario in args.scenarios:
        samples = [s for s in report["samples"] if s["scenario"] == scenario]
        for key in ("first_frame", "final_frame", "post_idle_frame"):
            fingerprints = {(tuple(s[key]["size"]), s[key]["sha256"]) for s in samples}
            if len(fingerprints) != 1:
                raise AssertionError(("baseline/candidate pixels differ", scenario, key, fingerprints))
        summary[scenario] = {}
        if args.novel_glyphs:
            try:
                summary[scenario]["novel_glyphs_pixels"] = verify_novel_pixels(samples, scenario)
            except Exception as error:
                report["novel_glyphs"].update(status="failed", failure={"scenario": scenario, "error": repr(error)})
                args.output.write_text(json.dumps(report, indent=2) + "\n")
                raise
        for name in binaries:
            values = [s for s in samples if s["build"] == name]
            summary[scenario][name] = {
                key: statistics.median(s[key] for s in values) for key in
                ("window_found_seconds", "first_visible_seconds", "visible_frames_per_second",
                 "latency_p50_seconds", "latency_p95_seconds", "marker_probe_seconds")}
            for role in ("view", "worker", "broker", "watcher", "xvfb"):
                summary[scenario][name][role] = {
                    "cpu_ms_per_frame": statistics.median(
                        s["processes"][role]["cpu_seconds"] * 1000 / args.frames for s in values),
                    "minor_faults_per_frame": statistics.median(
                        s["processes"][role]["minor_faults"] / args.frames for s in values),
                    "after_pss_kib": statistics.median(
                        s["processes"][role]["after_pss_kib"] for s in values)}
            if args.novel_glyphs:
                summary[scenario][name]["novel_glyphs"] = summarize_novel(values)
            idle = [row for sample_ in values for row in sample_["idle_samples"]]
            if idle:
                latencies = sorted(row["visible_seconds"] for row in idle)
                summary[scenario][name]["idle_resume"] = {
                    "samples": len(idle),
                    "visible_p50_seconds": statistics.median(latencies),
                    "visible_p95_seconds": latencies[min(len(latencies) - 1, int(len(latencies) * .95))],
                    "view_cpu_ms_per_first_frame": 1000 * sum(
                        row["first_frame_view_cpu_seconds"] for row in idle) / len(idle),
                    "view_minor_faults_per_first_frame": statistics.median(
                        row["first_frame_view_minor_faults"] for row in idle),
                    "view_idle_cpu_ms_per_second": 1000 * sum(
                        row["idle_view_cpu_seconds"] for row in idle) / (len(idle) * .75),
                    "view_idle_pss_kib": statistics.median(row["idle_view_pss_kib"] for row in idle),
                }
    if args.novel_glyphs:
        report["novel_glyphs"]["status"] = "passed"
    report["summary"] = summary
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({"output": str(args.output), "summary": summary}, indent=2))


if __name__ == "__main__":
    main()
