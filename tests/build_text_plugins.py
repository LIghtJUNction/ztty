#!/usr/bin/env python3
"""Build independent C ABI fixtures; no Rust toolchain or runtime is required."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "artifacts/zplugin")
    output = parser.parse_args().output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    report = {"ok": False, "steps": []}
    try:
        for name, flags in (("example", ["-DEXAMPLE"]), ("fixture-valid", []),
                            ("fixture-wrong-interface", ["-DVERSION=2"]), ("fixture-pinned", ["-DFLAGS=0"])):
            library = output / (name + ".so")
            source = ROOT / "tests/fixtures/text-plugin.c"
            command = [os.environ.get("CC", "cc"), "-std=c11", "-O2", "-fPIC", "-shared", *flags, str(source), "-o", str(library)]
            started = time.monotonic()
            with (output / (name + "-build.log")).open("w") as log:
                result = subprocess.run(command, cwd=ROOT, stdout=log, stderr=log)
            report["steps"].append({"name": name, "command": command, "exit_code": result.returncode,
                "duration_ms": (time.monotonic()-started)*1000})
            if result.returncode:
                raise RuntimeError(name+" build failed")
            report["steps"][-1].update(path=str(library),sha256=hashlib.sha256(library.read_bytes()).hexdigest())
        report["ok"]=True
    except Exception as exc:
        report["error"]=str(exc)
    (output/"libraries.json").write_text(json.dumps(report,indent=2)+"\n")
    print(json.dumps({"ok":report["ok"],"output":str(output)}))
    return 0 if report["ok"] else 1

if __name__=="__main__":
    raise SystemExit(main())
