#!/usr/bin/env python3
"""Compare actual assembly and locked Rust terminal models on identical input.

The reference is tools/asm_reference.rs linked against the unmodified zterm
revision recorded in Cargo.lock. Each timed corpus first has every visible
cell and its final cursor checked between implementations. Measurements cover
process startup, 64 KiB stdin reads, full VT/screen/history processing and a
small final checksum. They do not measure GUI rendering or keyboard latency.

Examples:
  python3 tools/benchmark_asm.py --prepare-reference --cargo /path/to/cargo \
      --rustc /path/to/rustc --cargo-home /path/to/cache
  python3 tools/benchmark_asm.py --assembly build/ztty \
      --reference build/asm-reference/target/release/ztty-asm-reference \
      --mib 16 --rounds 7 --json build/assembly-benchmark.json
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import platform
import resource
import shutil
import statistics
import subprocess
import tempfile
import time
import tomllib

ROOT = Path(__file__).resolve().parents[1]
REFERENCE_DIR = ROOT / "build" / "asm-reference"
REFERENCE = REFERENCE_DIR / "target" / "release" / "ztty-asm-reference"
REFERENCE_METADATA = REFERENCE_DIR / "build-metadata.json"
PROFILE = {"opt_level": 3, "lto": "fat", "codegen_units": 1,
           "panic": "abort", "strip": "debuginfo"}


def utc() -> str:
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def file_record(path: Path) -> dict:
    """Content identity only; reports never capture a private absolute path."""
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as source:
        while chunk := source.read(1024 * 1024):
            digest.update(chunk)
            size += len(chunk)
    return {"bytes": size, "sha256": digest.hexdigest()}


def source_records() -> dict:
    paths = {ROOT / name for name in (
        "asmr.toml", "tools/asm_reference.rs", "tools/benchmark_asm.py",
        "Cargo.lock", "build/asm-reference/Cargo.lock",
        "build/asm-reference/Cargo.toml",
        "asm/plugin/worker.s", "shell/ztty.bash", "shell/ztty.zsh",
        "shell/ztty.fish", "shell/ztty.nu",
    )}
    for pattern in ("*.s", "*.inc", "*.sh"):
        paths.update((ROOT / "asm").glob(pattern))
    return {path.relative_to(ROOT).as_posix(): file_record(path)
            for path in sorted(paths)}


def verify_dependency_pins(project_lock: Path, reference_lock: Path) -> list[dict]:
    """Check every resolved source, including all transitive Git commits."""
    project = tomllib.loads(project_lock.read_text())["package"]
    expected = {(p["name"], p["version"], p.get("source")): p.get("checksum")
                for p in project if "source" in p}
    reference = tomllib.loads(reference_lock.read_text())["package"]
    resolved = []
    for package in reference:
        if "source" not in package:
            if package["name"] != "ztty-asm-reference":
                raise RuntimeError(f"unlocked path dependency in reference: {package['name']}")
            continue
        identity = package["name"], package["version"], package["source"]
        if identity not in expected or expected[identity] != package.get("checksum"):
            raise RuntimeError(f"reference dependency drifted from Cargo.lock: {package['name']}")
        source = package["source"]
        if source.startswith("git+"):
            revision = source.rsplit("#", 1)[-1]
            if len(revision) != 40 or any(char not in "0123456789abcdef" for char in revision):
                raise RuntimeError(f"reference Git source lacks an immutable commit: {package['name']}")
        resolved.append({key: package[key] for key in ("name", "version", "source", "checksum")
                         if key in package})
    if not any(package["name"] == "zterm" for package in resolved):
        raise RuntimeError("reference lock does not contain zterm")
    return sorted(resolved, key=lambda item: item["name"])


def cpu_model() -> str:
    for line in Path("/proc/cpuinfo").read_text().splitlines():
        key, separator, value = line.partition(":")
        if separator and key.strip() in ("model name", "Hardware", "Processor"):
            return value.strip()
    return platform.processor() or "not reported"


def compiler_environment(env: dict[str, str]) -> list[dict]:
    """Record relevant overrides without leaking paths embedded in flags."""
    names = {"RUSTFLAGS", "CARGO_ENCODED_RUSTFLAGS", "RUSTC_WRAPPER",
             "RUSTC_WORKSPACE_WRAPPER", "RUSTC_BOOTSTRAP", "CARGO_INCREMENTAL",
             "CARGO_BUILD_TARGET", "CARGO_BUILD_RUSTFLAGS", "CARGO_TARGET_DIR"}
    result = []
    for name, value in sorted(env.items()):
        if name in names or name.startswith(("CARGO_PROFILE_RELEASE_", "CARGO_TARGET_")):
            data = value.encode()
            result.append({"name": name, "bytes": len(data),
                           "sha256": hashlib.sha256(data).hexdigest()})
    return result


def cargo_executable(messages: str, manifest: Path, source: Path) -> tuple[Path, dict]:
    """Use Cargo's actual output, including a configured shared target directory."""
    matches = []
    completed = False
    for line in messages.splitlines():
        if not line.strip():
            continue
        event = json.loads(line)
        if event.get("reason") == "build-finished":
            completed = event.get("success") is True
        if event.get("reason") != "compiler-artifact":
            continue
        target = event.get("target", {})
        if target.get("name") != "ztty-asm-reference" or target.get("kind") != ["bin"]:
            continue
        if Path(event["manifest_path"]).resolve() != manifest.resolve():
            raise RuntimeError("Cargo reported the reference target from another manifest")
        if Path(target["src_path"]).resolve() != source.resolve():
            raise RuntimeError("Cargo reported the reference target from another adapter")
        executable = event.get("executable")
        if not isinstance(executable, str) or not executable:
            raise RuntimeError("Cargo did not provide the reference executable")
        profile = event.get("profile", {})
        if profile.get("opt_level") != "3" or profile.get("test") is not False:
            raise RuntimeError("Cargo reference artifact is not the requested optimized binary")
        matches.append((Path(executable).resolve(), profile))
    if not completed or len(matches) != 1:
        raise RuntimeError(f"Cargo must report one successful reference binary, got {len(matches)}")
    executable, profile = matches[0]
    if not executable.is_file() or not os.access(executable, os.X_OK):
        raise RuntimeError("Cargo's reported reference executable is missing or not executable")
    return executable, profile


def locked_zterm(lock: Path) -> str:
    packages = tomllib.loads(lock.read_text())["package"]
    return next(p["source"] for p in packages if p["name"] == "zterm")


def prepare_reference(args: argparse.Namespace) -> Path:
    REFERENCE_DIR.mkdir(parents=True, exist_ok=True)
    manifest = '''[package]
name = "ztty-asm-reference"
version = "0.0.0"
edition = "2024"
[workspace]
[dependencies]
zterm = { git = "https://github.com/LIghtJUNction/zterm.git", default-features = false }
[[bin]]
name = "ztty-asm-reference"
path = "../../tools/asm_reference.rs"
[profile.release]
opt-level = 3
lto = "fat"
codegen-units = 1
panic = "abort"
strip = "debuginfo"
'''
    (REFERENCE_DIR / "Cargo.toml").write_text(manifest)
    shutil.copyfile(ROOT / "Cargo.lock", REFERENCE_DIR / "Cargo.lock")
    env = os.environ.copy()
    compiler = args.rustc or env.get("RUSTC") or shutil.which("rustc", path=env.get("PATH"))
    if not compiler:
        raise RuntimeError("rustc is unavailable; provide --rustc for the reference build")
    # Set the exact queried compiler explicitly so Cargo and metadata agree.
    compiler_path = shutil.which(compiler, path=env.get("PATH")) or compiler
    env["RUSTC"] = str(Path(compiler_path).absolute())
    if args.cargo_home:
        env["CARGO_HOME"] = str(Path(args.cargo_home).resolve())
    rustc_version = subprocess.check_output([env["RUSTC"], "--version", "--verbose"],
                                           cwd=REFERENCE_DIR, env=env, text=True).strip()
    cargo_version = subprocess.check_output([args.cargo, "--version"],
                                           cwd=REFERENCE_DIR, env=env, text=True).strip()
    command = [args.cargo, "build", "--release", "--manifest-path", "Cargo.toml",
               "--message-format=json-render-diagnostics"]
    result = subprocess.run(command, cwd=REFERENCE_DIR, env=env, check=True,
                            stdout=subprocess.PIPE, text=True)
    produced, cargo_profile = cargo_executable(result.stdout,
                                              REFERENCE_DIR / "Cargo.toml",
                                              ROOT / "tools/asm_reference.rs")
    dependencies = verify_dependency_pins(ROOT / "Cargo.lock", REFERENCE_DIR / "Cargo.lock")
    produced_record = file_record(produced)
    if produced != REFERENCE.resolve():
        REFERENCE.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(prefix=".reference-", dir=REFERENCE.parent,
                                         delete=False) as temporary:
            staging = Path(temporary.name)
        try:
            shutil.copy2(produced, staging)
            if file_record(staging) != produced_record:
                raise RuntimeError("Cargo reference artifact changed while copying")
            staging.replace(REFERENCE)
        finally:
            staging.unlink(missing_ok=True)
    if file_record(REFERENCE) != produced_record or file_record(produced) != produced_record:
        raise RuntimeError("reference binary does not match Cargo's produced artifact")
    metadata = {
        "schema_version": 2,
        "prepared_utc": utc(),
        "compiler": {"version": rustc_version.splitlines()[0], "verbose": rustc_version},
        "cargo_version": cargo_version,
        "profile": PROFILE,
        "command": ["cargo", *command[1:]],
        "working_directory": "build/asm-reference",
        "cargo_profile": cargo_profile,
        "compiler_environment": compiler_environment(env),
        "environment_values": "SHA256 identities; raw values omitted because flags may contain private paths",
        "produced_artifact": produced_record,
        "artifact_copied_to_standard_location": produced != REFERENCE.resolve(),
        "binary": file_record(REFERENCE),
        "adapter": file_record(ROOT / "tools/asm_reference.rs"),
        "manifest": file_record(REFERENCE_DIR / "Cargo.toml"),
        "project_lock": file_record(ROOT / "Cargo.lock"),
        "reference_lock": file_record(REFERENCE_DIR / "Cargo.lock"),
        "verified_dependencies": dependencies,
    }
    REFERENCE_METADATA.write_text(json.dumps(metadata, indent=2) + "\n")
    return REFERENCE


def corpora() -> dict[str, bytes]:
    return {
        "ascii": b"abcdefghijklmnopqrstuvwxyz0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ ",
        "line_scroll": b"log: " + b"0123456789" * 7 + b"\r\n",
        "styled_scroll": b"\x1b[1;31mERROR\x1b[0m " + b"detail " * 9 + b"\r\n",
        "cursor_redraw": (b"\x1b[H\x1b[2Kheader 0123456789\x1b[2;1H\x1b[2K"
                          b"\x1b[38;2;30;180;90mprogress 0123456789\x1b[0m"
                          b"\x1b[3;1H\x1b[2Kfooter\x1b[2;10Hdone"),
        "unicode_scroll": ("编译完成 中文字符 e\u0301 a\u0308 测试通过 0123456789\r\n").encode(),
        "scroll_region": (b"\x1b[3;22r\x1b[22;1Hregion line 0123456789\r\n"
                          b"second line\r\n\x1b[10;10Hupdate\x1b[r"),
    }


def command(binary: Path, variant: str, dump: bool,
            config: Path | None = None) -> list[str]:
    result = [str(binary), "--dump-json" if dump else "--bench"]
    if variant == "assembly":
        if config is None:
            raise RuntimeError("assembly measurements require an explicit empty regular config file")
        result += ["--config", str(config), "--geometry", "80x24",
                   "--read-size", "65536", "--scrollback", "100000"]
    return result


def invoke(binary: Path, variant: str, data: Path, dump: bool = False,
           *, config: Path | None = None) -> tuple[dict, dict]:
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    started = time.perf_counter_ns()
    with data.open("rb") as source:
        result = subprocess.run(command(binary, variant, dump, config), stdin=source,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                timeout=120, check=True)
    elapsed_ns = time.perf_counter_ns() - started
    after = resource.getrusage(resource.RUSAGE_CHILDREN)
    if result.stderr:
        raise RuntimeError(f"{variant} produced stderr: {result.stderr.decode(errors='replace')}")
    return json.loads(result.stdout), {
        "wall_ns": elapsed_ns,
        "user_seconds": after.ru_utime - before.ru_utime,
        "system_seconds": after.ru_stime - before.ru_stime,
    }


def snapshot(value: dict) -> tuple:
    # A trailing half-cell has no glyph or style of its own; compare its width
    # and colors, while canonicalizing non-rendered text/attribute storage.
    cells = []
    for raw in value["cells"]:
        cell = list(raw)
        if cell[6] == 0:
            cell[0:3] = [0, 0, 0]
            cell[5] = 0
        cells.append(cell)
    return value["columns"], value["rows"], value["cursor"], cells


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--assembly", type=Path, default=ROOT / "build" / "ztty")
    parser.add_argument("--reference", type=Path, default=REFERENCE)
    parser.add_argument("--reference-metadata", type=Path, default=REFERENCE_METADATA,
                        help="metadata emitted by --prepare-reference for this reference binary")
    parser.add_argument("--prepare-reference", action="store_true")
    parser.add_argument("--cargo", default="cargo")
    parser.add_argument("--rustc")
    parser.add_argument("--cargo-home")
    parser.add_argument("--mib", type=int, default=16)
    parser.add_argument("--rounds", type=int, default=7)
    parser.add_argument("--case", choices=list(corpora()))
    parser.add_argument("--cpu", type=int, help="optionally pin both variants to one available CPU")
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()
    if args.prepare_reference:
        binary = prepare_reference(args)
        print(f"Prepared reference: {binary}")
        if not args.json:
            return
        args.reference = binary
        args.reference_metadata = REFERENCE_METADATA
    if not 1 <= args.mib <= 256 or not 3 <= args.rounds <= 31:
        parser.error("--mib must be 1..256 and --rounds must be 3..31")
    binaries = {"assembly": args.assembly.resolve(), "rust": args.reference.resolve()}
    for binary in binaries.values():
        if not binary.is_file():
            parser.error(f"missing executable: {binary}")
    dependencies = verify_dependency_pins(ROOT / "Cargo.lock", REFERENCE_DIR / "Cargo.lock")
    if not args.reference_metadata.is_file():
        parser.error("missing reference build metadata; run --prepare-reference first")
    reference_build = json.loads(args.reference_metadata.read_text())
    expected_build = {
        "schema_version": 2,
        "binary": file_record(binaries["rust"]),
        "produced_artifact": file_record(binaries["rust"]),
        "adapter": file_record(ROOT / "tools/asm_reference.rs"),
        "manifest": file_record(REFERENCE_DIR / "Cargo.toml"),
        "project_lock": file_record(ROOT / "Cargo.lock"),
        "reference_lock": file_record(REFERENCE_DIR / "Cargo.lock"),
        "verified_dependencies": dependencies,
    }
    for field, value in expected_build.items():
        if reference_build.get(field) != value:
            raise RuntimeError(f"reference build provenance changed: {field}; run --prepare-reference")
    if args.cpu is not None:
        if args.cpu not in os.sched_getaffinity(0):
            parser.error("--cpu is outside this process's available CPU set")
        os.sched_setaffinity(0, {args.cpu})
    reference_description = json.loads(subprocess.check_output(
        [str(binaries["rust"]), "--describe"], text=True))
    for key, expected in {"columns": 80, "rows": 24, "read_chunk_bytes": 65536,
                          "history_cell_budget_bytes": 8 * 1024 * 1024,
                          "checksum_cell_bytes": 24}.items():
        if reference_description.get(key) != expected:
            raise RuntimeError(f"reference measurement configuration differs: {key}")
    native_cell_bytes = {"assembly": 24, "rust": reference_description["cell_bytes"]}
    row_metadata_bytes = {"assembly": 2, "rust": 0}
    retained_rows = {variant: 8 * 1024 * 1024 // (80 * size + row_metadata_bytes[variant])
                     for variant, size in native_cell_bytes.items()}
    if retained_rows["rust"] != reference_description["history_rows"]:
        raise RuntimeError("reference retained-row count differs from its stated memory budget")
    binary_records = {variant: file_record(binary) for variant, binary in binaries.items()}
    sources = source_records()
    report = {
        "schema_version": 3,
        "timestamp_utc": utc(),
        "scope": "full terminal model; process startup + stdin + VT/screen/history + final checksum; no GUI",
        "limitations": [
            "These six corpora exercise shared supported features; they do not establish complete feature parity.",
            "GUI rendering, GPU behavior, keyboard latency, and full Unicode grapheme shaping are outside this measurement.",
        ],
        "platform": platform.platform(),
        "cpu_model": cpu_model(),
        "logical_cpus": os.cpu_count(),
        "cpu_affinity": sorted(os.sched_getaffinity(0)),
        "grid": [80, 24],
        "configuration": "built-in defaults via an empty regular config file; no user config; reference Theme explicitly matches",
        "read_chunk_bytes": 65536,
        "history_cell_budget_bytes": 8 * 1024 * 1024,
        "cell_bytes": native_cell_bytes,
        "history_retention": {
            "assembly_requested_rows": 100000,
            "row_metadata_bytes": row_metadata_bytes,
            "maximum_rows": retained_rows,
            "maximum_cell_bytes": {variant: rows * 80 * native_cell_bytes[variant]
                                   for variant, rows in retained_rows.items()},
            "equivalence": "equal 8 MiB history budgets; assembly includes two wrap-metadata bytes per row; different retained row counts; full history contents are not compared",
        },
        "checksum": {
            "algorithm": "FNV-1a-64",
            "cells": 80 * 24,
            "cell_bytes": 24,
            "total_bytes": 80 * 24 * 24,
            "layout": "five little-endian u32 values, u16 attributes, u8 width, one zero padding byte",
            "reference_cost": "the Rust adapter normalizes zterm attributes and packs 1920 cells before hashing; this fixed work is included in wall time",
        },
        "binaries": binary_records,
        "sources": sources,
        "reference_build": reference_build,
        "reference_build_metadata": file_record(args.reference_metadata),
        "reference_zterm": locked_zterm(ROOT / "Cargo.lock"),
        "reference_adapter": "tools/asm_reference.rs",
        "rounds": args.rounds,
        "run_order": "alternating assembly/Rust then Rust/assembly",
        "warmups_per_variant": 1,
        "input_cache": "warm; complete correctness and warm-up passes precede timing",
        "timing_clock": "time.perf_counter_ns wall time",
        "corpora": {},
        "samples": [],
        "summary": [],
    }
    with tempfile.TemporaryDirectory(prefix="ztty-vt-benchmark-") as work:
        config = Path(work) / "empty-config.toml"
        config.write_bytes(b"")
        config.chmod(0o400)
        report["assembly_config"] = file_record(config)
        for name, unit in corpora().items():
            if args.case and name != args.case:
                continue
            count = max(1, args.mib * 1024 * 1024 // len(unit))
            data = Path(work) / name
            with data.open("wb") as target:
                block_count = max(1, 1024 * 1024 // len(unit))
                block = unit * block_count
                blocks, tail = divmod(count, block_count)
                for _ in range(blocks):
                    target.write(block)
                target.write(unit * tail)
            expected_bytes = data.stat().st_size
            report["corpora"][name] = {**file_record(data), "unit_bytes": len(unit),
                                      "unit_sha256": hashlib.sha256(unit).hexdigest(),
                                      "repetitions": count}
            screens = {variant: snapshot(invoke(binary, variant, data, True, config=config)[0])
                       for variant, binary in binaries.items()}
            if screens["assembly"] != screens["rust"]:
                a, b = screens["assembly"], screens["rust"]
                cells = [(i, x, y) for i, (x, y) in enumerate(zip(a[3], b[3])) if x != y]
                raise RuntimeError(f"{name}: screen mismatch: cursors {a[2]} / {b[2]}; first cells {cells[:4]}")
            # One warm-up each, followed by alternating AB/BA order.
            checksums = {}
            for variant, binary in binaries.items():
                output, _ = invoke(binary, variant, data, config=config)
                checksums[variant] = output["checksum"]
                if output["bytes"] != expected_bytes:
                    raise RuntimeError(f"{variant} consumed the wrong byte count")
            if checksums["assembly"] != checksums["rust"]:
                raise RuntimeError(f"{name}: normalized 24-byte-cell checksums differ")
            rates = {variant: [] for variant in binaries}
            for repeat in range(args.rounds):
                order = ["assembly", "rust"] if repeat % 2 == 0 else ["rust", "assembly"]
                for variant in order:
                    output, timing = invoke(binaries[variant], variant, data, config=config)
                    if output["bytes"] != expected_bytes or output["checksum"] != checksums[variant]:
                        raise RuntimeError(f"{name}/{variant}: non-repeatable final state")
                    rate = expected_bytes / (timing["wall_ns"] / 1e9) / (1024 * 1024)
                    rates[variant].append(rate)
                    report["samples"].append({"case": name, "variant": variant,
                        "round": repeat + 1, "bytes": expected_bytes,
                        "mib_per_second": rate, "checksum": output["checksum"], **timing})
            medians = {key: statistics.median(values) for key, values in rates.items()}
            summary = {"case": name, "bytes": expected_bytes,
                       "visible_cells_and_cursor_match": True,
                       "median_mib_per_second": medians,
                       "assembly_over_rust": medians["assembly"] / medians["rust"]}
            report["summary"].append(summary)
            for variant, binary in binaries.items():
                if file_record(binary) != binary_records[variant]:
                    raise RuntimeError(f"{variant} binary changed during the measurement")
            if file_record(config) != report["assembly_config"]:
                raise RuntimeError("assembly config changed during the measurement")
            print(json.dumps(summary), flush=True)
            data.unlink()
    if source_records() != sources:
        raise RuntimeError("source or lock files changed during the measurement")
    if file_record(args.reference_metadata) != report["reference_build_metadata"]:
        raise RuntimeError("reference build metadata changed during the measurement")
    if args.json:
        args.json.parent.mkdir(parents=True, exist_ok=True)
        args.json.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
