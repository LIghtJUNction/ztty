#!/usr/bin/env python3
"""Exercise actual ELF dependency search in the disposable plugin worker.

These intentionally incomplete plugins report constructor execution, then fail
the public ABI check. A marker proves the system loader resolved their real
DT_NEEDED libraries before the assembly worker inspected the descriptor.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LoaderTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="ztty-loader-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "plugin path : with spaces"
        self.root.mkdir()
        self.deps = self.root / "deps"
        self.deps.mkdir()
        self.alternative = Path(self.temp.name) / "alternative"
        self.alternative.mkdir()
        dep = self.root / "dep.c"
        dep.write_text("int dependency_value(void) { return VALUE; }\n")
        for directory, value in ((self.deps, 77), (self.alternative, 88)):
            subprocess.run(["cc", "-shared", "-fPIC", f"-DVALUE={value}", str(dep),
                            "-Wl,-soname,libzttyfixture.so", "-o", str(directory / "libzttyfixture.so")], check=True)
        self.source = self.root / "plugin.c"
        self.source.write_text(
            '#include <stdlib.h>\n#include <fcntl.h>\n#include <unistd.h>\n'
            'extern int dependency_value(void);\n'
            '__attribute__((constructor)) static void loaded(void) {\n'
            'const char *path=getenv("ZTTY_LOADER_MARKER"); if(!path)return;\n'
            'int fd=open(path,O_WRONLY|O_CREAT|O_TRUNC,0600);\n'
            'char value=dependency_value(); if(fd>=0){write(fd,&value,1);close(fd);}}\n'
            'void *zplugin_entry_v1(void) { return 0; }\n')
        self.library = self.root / "plugin : one.so"
        self.marker = self.root / "loaded"

    def build(self, path, *, old=False):
        flags = [] if path is None else ["-Wl,-rpath," + path]
        if old:
            flags.append("-Wl,--disable-new-dtags")
        subprocess.run(["cc", "-shared", "-fPIC", str(self.source), "-L" + str(self.deps),
                        "-lzttyfixture", *flags, "-o", str(self.library)], check=True)

    def invoke(self, *, override=False):
        env = dict(os.environ, ZTTY_LOADER_MARKER=str(self.marker))
        env.pop("LD_LIBRARY_PATH", None)
        if override:
            env["LD_LIBRARY_PATH"] = str(self.alternative)
        result = subprocess.run([str(self.binary), "plugin", "check", str(self.library)],
                                capture_output=True, env=env, timeout=4)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(result.stdout)
        self.assertIn(b"cannot load extension", result.stderr)
        self.assertTrue(self.marker.exists(), result.stderr)
        return self.marker.read_bytes()

    def test_runpath_expands_both_origin_spellings_without_path_separators(self):
        for origin in ("$ORIGIN", "${ORIGIN}"):
            with self.subTest(origin=origin):
                self.build(origin + "/deps")
                self.assertEqual(self.invoke(), bytes([77]))
                self.marker.unlink()

    def test_runpath_retains_user_search_path_priority(self):
        self.build("$ORIGIN/deps")
        self.assertEqual(self.invoke(override=True), bytes([88]))

    def test_rpath_precedes_user_search_path(self):
        self.build("$ORIGIN/deps", old=True)
        self.assertEqual(self.invoke(override=True), bytes([77]))

    def test_user_search_path_survives_without_runpath(self):
        self.build(None)
        self.assertEqual(self.invoke(override=True), bytes([88]))

    def test_malformed_elf_rejected_before_constructor(self):
        self.build("$ORIGIN/deps")
        data = bytearray(self.library.read_bytes())
        data[54:56] = (1).to_bytes(2, "little")
        self.library.write_bytes(data)
        result = subprocess.run([str(self.binary), "plugin", "check", str(self.library)],
                                capture_output=True, timeout=4,
                                env=dict(os.environ, ZTTY_LOADER_MARKER=str(self.marker)))
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.marker.exists())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=ROOT / "build/ztty")
    args, remaining = parser.parse_known_args()
    LoaderTests.binary = args.binary.resolve(strict=True)
    unittest.main(argv=[__file__, *remaining])
