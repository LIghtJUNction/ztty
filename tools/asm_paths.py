"""Inputs shared by assembly tests and build measurements."""
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Match the build hook's default for both unset and empty ZTTY_DEPS_DIR.
DEPS = ROOT / (os.environ.get("ZTTY_DEPS_DIR") or ".asmr")


def dependency_files():
    yield from (DEPS / "lib").glob("*.a")
    yield from (p for p in (DEPS / "include").rglob("*") if p.is_file())


def source_name(path):
    # Preserve relative keys in the checkout and distinguish external inputs.
    return str(path.relative_to(ROOT) if path.is_relative_to(ROOT) else path)
