#!/usr/bin/env bash
# Repeat concurrency fixtures on the native build to check output and native allocation cleanup.
set -euo pipefail
cd "$(dirname "$0")/.."
runs="${1:-100}"
ROOT="$PWD"; source tests/native_bin.sh
y="$(native_bin)"
tmp="$(mktemp -d /tmp/yerux_threads.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT

for test in tests/conc_*.yx; do
    name="$(basename "$test" .yx)"
    "$y" build "$test" --native-debug-alloc -o "$tmp/native"
    "$y" build "$test" -o "$tmp/oracle"
    python3 - "$tmp/native" "$tmp/oracle" "tests/expected/$name.out" "$runs" <<'PY_RUNS'
import subprocess
import sys
from pathlib import Path

native, oracle, golden, repetitions = sys.argv[1:]
expected = Path(golden).read_bytes()
# a fixture that ends in a panic says so in its .code file
code_file = Path(golden).with_suffix(".code")
code = int(code_file.read_text()) if code_file.exists() else 0
# stderr: the .stderr file when there is one, else nothing but the reports of panics recovered at `join`
errors_file = Path(golden).with_suffix(".stderr")
errors = errors_file.read_bytes() if errors_file.exists() else None
allocator = (b"allocs: ", b"frees: ", b"live: ")
for run in range(1, int(repetitions) + 1):
    left = subprocess.run([native], capture_output=True, timeout=10)
    right = subprocess.run([oracle], capture_output=True, timeout=10)
    native_errors = b"".join(l for l in left.stderr.splitlines(True) if not l.startswith(allocator))
    if errors is None:
        reported = all(l.startswith((b"panic: ", b"  at ")) for l in right.stderr.splitlines())
    else:
        reported = right.stderr == errors
    if (
        left.returncode != code
        or right.returncode != code
        or left.stdout != expected
        or right.stdout != expected
        or not reported
        or native_errors != right.stderr
        # a process that ends in a panic does not report its live allocations
        or (code == 0 and b"live: 0" not in left.stderr.splitlines())
    ):
        raise SystemExit(
            f"{golden}, repetition {run}: expected {expected!r}\n"
            f"native ({left.returncode}): {left.stdout!r} {left.stderr!r}\n"
            f"C oracle ({right.returncode}): {right.stdout!r} {right.stderr!r}"
        )
PY_RUNS
    echo "$name passed $runs repetitions on each backend"
done
