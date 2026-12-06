#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
exec "${PYTHON:-python3}" tools/test_asm_all.py "$@"
