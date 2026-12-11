#!/usr/bin/env python3
"""Exercise the suite runner and incremental builds with disposable inputs."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from asm_paths import DEPS, ROOT


class TestRunner(unittest.TestCase):
    def test_explicit_suite_cannot_silently_skip(self):
        with tempfile.TemporaryDirectory() as output:
            for suite, flag in (("sessions-unix", "--unix"), ("workspace-native", "--native"),
                                ("plugin-cli", "--plugins-dir"), ("wayland-scale-native", "--wayland-scale120")):
                with self.subTest(suite=suite):
                    run = subprocess.run([sys.executable, "tools/test_asm_all.py", "--output", output,
                                          "--suite", suite], cwd=ROOT, text=True, capture_output=True, timeout=10)
                    self.assertEqual(run.returncode, 2, run.stdout + run.stderr)
                    self.assertIn(flag, run.stderr.splitlines()[-1])

    def test_empty_dependency_override_matches_unset(self):
        run = subprocess.run([sys.executable, "-c", "import asm_paths; print(asm_paths.DEPS)"],
                             cwd=ROOT / "tools", env=dict(os.environ, ZTTY_DEPS_DIR=""),
                             text=True, capture_output=True, check=True, timeout=10)
        self.assertEqual(Path(run.stdout.strip()), ROOT / ".asmr")


class IncrementalBuild(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="ztty-build-")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.build_dir = self.root / "build"
        (self.root / "scripts").mkdir()
        for name in ("asmr.lock", "src", "scripts/build.sh", "scripts/ztty.ld"):
            (self.root / name).symlink_to(ROOT / name)
        for folder in ("shell", "include"):
            (self.root / folder).mkdir()
            for source in (ROOT / folder).iterdir():
                (self.root / folder / source.name).symlink_to(source)
        self.build()

    def build(self, mode="--release", *, fail=False):
        env = dict(os.environ, ZTTY_BUILD_DIR=str(self.build_dir), ZTTY_DEPS_DIR=str(DEPS), LC_ALL="C")
        run = subprocess.run(["sh", "scripts/build.sh", mode], cwd=self.root, env=env,
                             capture_output=True, text=True, timeout=60)
        self.assertEqual(run.returncode != 0, fail, run.stdout + run.stderr)

    def test_failed_relink_retries_without_reassembling(self):
        script = self.root / "shell/ztty.nu"
        script.unlink()
        marker = b"# incremental link test\n"
        script.write_bytes(marker)
        obj = self.build_dir / "obj/shell_cli.o"
        obj.unlink()  # Force a single rebuild independent of filesystem timestamps.
        binary = self.build_dir / "ztty"
        blocked = self.build_dir / "ztty.tmp"
        blocked.mkdir()
        self.build(fail=True)
        self.assertIn(marker, obj.read_bytes())
        self.assertNotIn(marker, binary.read_bytes())
        blocked.rmdir()
        with obj.open("rb") as previous:
            self.build()
            self.assertTrue(os.path.samefile(previous.fileno(), obj))
        self.assertIn(marker, binary.read_bytes())
        with binary.open("rb") as previous:
            self.build()
            self.assertTrue(os.path.samefile(previous.fileno(), binary))

    def test_aborted_mode_switch_rebuilds_partial_objects(self):
        obj = self.build_dir / "obj/main.o"
        release = obj.read_bytes()
        blocked = self.build_dir / "obj/shell_cli.o.tmp"
        blocked.mkdir()  # In C sort order main.o has already been reassembled.
        self.build("--debug", fail=True)
        self.assertNotEqual(obj.read_bytes(), release)
        blocked.rmdir()
        self.build()
        self.assertEqual(obj.read_bytes(), release)

    def test_missing_inputs_are_not_cached(self):
        for name in ("shell/ztty.bash", "include/version.inc"):
            with self.subTest(name=name):
                path = self.root / name
                path.unlink()
                self.build(fail=True)
                path.symlink_to(ROOT / name)


if __name__ == "__main__":
    unittest.main()
