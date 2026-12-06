#!/usr/bin/env python3
"""Measure complete ASMR builds, one-object rebuilds and unchanged builds.

Each complete build starts with an empty object directory in the same checkout.
The source/page cache is deliberately not dropped. No repository file is edited
or timestamp-touched: removing one generated main.o forces the incremental case.
"""
from __future__ import annotations
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import statistics
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def record(path):
    path = Path(path)
    return {'bytes': path.stat().st_size,
            'sha256': hashlib.sha256(path.read_bytes()).hexdigest()}


def sources():
    paths = {ROOT / 'scripts/build.sh', ROOT / 'asmr.toml', ROOT / 'asmr.lock', ROOT / 'src/plugin/worker.s'}
    paths |= set((ROOT/"src").glob('*.s')) | set((ROOT/'include').glob('*.inc'))
    paths |= set((ROOT / 'shell').glob('ztty.*'))
    paths |= set((ROOT / '.asmr/lib').glob('*.a'))
    return {str(p.relative_to(ROOT)): record(p) for p in sorted(paths)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--asmr', default='asmr')
    parser.add_argument('--rounds', type=int, default=11)
    parser.add_argument('--json', type=Path, default=ROOT / 'artifacts/asm/build-benchmark.json')
    args = parser.parse_args()
    if not 3 <= args.rounds <= 31:
        parser.error('--rounds must be 3..31')
    executable = shutil.which(args.asmr) or args.asmr
    executable = str(Path(executable).resolve(strict=True))
    selected_tools = {'asmr': executable}
    for name, key in (('as', 'AS'), ('ld', 'LD')):
        chosen = os.environ.get(key) or name
        selected_tools[name] = str(Path(shutil.which(chosen) or chosen).resolve(strict=True))
    tool_records = {name: record(path) for name, path in selected_tools.items()}
    output = args.json.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    initial = sources()
    samples = []
    binary = None
    for repeat in range(args.rounds):
        with tempfile.TemporaryDirectory(prefix='build-measure-', dir=output.parent) as folder:
            build = Path(folder)
            env = os.environ.copy()
            env['ZTTY_BUILD_DIR'] = str(build)
            for kind in ('complete', 'unchanged', 'one_object'):
                if kind == 'one_object':
                    (build / 'obj/main.o').unlink()
                started = time.perf_counter_ns()
                result = subprocess.run([executable, 'build', '--release'], cwd=ROOT, env=env,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                        timeout=60, check=True)
                duration = time.perf_counter_ns() - started
                if result.stderr:
                    raise RuntimeError(result.stderr.decode(errors='replace'))
                current = record(build / 'ztty')
                if binary is not None and binary != current:
                    raise RuntimeError('release binary changed between measured builds')
                binary = current
                samples.append({'round': repeat + 1, 'case': kind, 'wall_ns': duration})
    if sources() != initial:
        raise RuntimeError('source changed during the build measurement')
    if {name: record(path) for name, path in selected_tools.items()} != tool_records:
        raise RuntimeError('build tool changed during the measurement')
    summary = {}
    for kind in ('complete', 'unchanged', 'one_object'):
        values = [r['wall_ns'] / 1e6 for r in samples if r['case'] == kind]
        summary[kind] = {'median_ms': statistics.median(values),
                         'minimum_ms': min(values), 'maximum_ms': max(values)}
    tool = lambda name, flag: subprocess.check_output([name, flag], text=True).splitlines()[0]
    answer = {
        'schema_version': 1, 'timestamp_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
        'platform': platform.platform(), 'cpu_affinity': sorted(os.sched_getaffinity(0)),
        'command': ['asmr', 'build', '--release'], 'rounds': args.rounds,
        'cache': 'no object cache for complete builds; filesystem/page caches not flushed',
        'one_object': 'remove only generated obj/main.o; assembler and linker rerun',
        'tools': {name: tool(path, '--version') for name, path in selected_tools.items()},
        'tool_binaries': tool_records, 'binary': binary,
        'sources': initial, 'samples': samples, 'summary': summary,
    }
    output.write_text(json.dumps(answer, indent=2) + '\n')
    print(json.dumps({'binary': binary, 'summary': summary}, indent=2))


if __name__ == '__main__':
    main()
