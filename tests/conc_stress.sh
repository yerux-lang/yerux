#!/usr/bin/env bash
# Native concurrency stress test; the native/ThreadSanitizer path was removed in 3.0.0 (docs/MIGRATION-3.0.md). A race shows up natively as a wrong
# or varying result, a hang, a crash or a leak, so every concurrency fixture is built once with --native-debug-alloc and run
# repeatedly under three schedules: all CPUs, pinned to one CPU (forces preemption points) and pinned to two.
# Each run must equal the golden stdout and exit code, finish under the timeout and (when it does not end in a panic) end with
# `live: 0`; the runs of one program must produce one distinct output.
# It cannot find a race that never changes an observable result: stress under varied scheduling, no happens-before checking.
#   tests/conc_stress.sh [ROUNDS]    rounds per schedule (default 30, or $CONC_STRESS_ROUNDS; 5 is the quick check)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; source tests/native_bin.sh
y="$(native_bin)"
rounds="${1:-${CONC_STRESS_ROUNDS:-30}}"
tmp="$(mktemp -d /tmp/yerux_conc_stress.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
command -v taskset >/dev/null || { echo "conc_stress: taskset is required" >&2; exit 2; }
# --native-debug-alloc is x86-64 only: elsewhere results and hangs are still checked, leaks are not.
debug=(--native-debug-alloc); leaks=1
[ "$(uname -m)" = x86_64 ] || { debug=(); leaks=0; }

count=0
for source in tests/conc_*.yx tests/concurrency*.yx; do
  [ -f "$source" ] || continue
  name="$(basename "$source" .yx)"
  code=0
  [ -f "tests/expected/$name.code" ] && code="$(<"tests/expected/$name.code")"
  # a fatal panic ends the process at once, unjoined workers included: those fixtures have no stable schedule to stress
  [ "$code" = 101 ] && continue
  "$y" build "$source" ${debug[@]+"${debug[@]}"} -o "$tmp/$name" >/dev/null 2>"$tmp/build.err" \
    || { echo "FAIL $name: build"; head -n 5 "$tmp/build.err"; exit 1; }
  python3 -I - "$tmp/$name" "tests/expected/$name.out" "$code" "$rounds" "$name" "$leaks" <<'PY'
import subprocess, sys
from pathlib import Path

exe, golden, code, rounds, name, leaks = sys.argv[1:]
expected = Path(golden).read_bytes()
code = int(code)
schedules = [[], ["taskset", "-c", "0"], ["taskset", "-c", "0,1"]]
seen = set()
for round_ in range(int(rounds)):
    for schedule in schedules:
        label = " ".join(schedule) or "all CPUs"
        try:
            run = subprocess.run(schedule + [exe], capture_output=True, timeout=30, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            raise SystemExit(f"FAIL {name}: hang (30 s) in round {round_ + 1}, {label}")
        seen.add(run.stdout)
        leaked = leaks == "1" and code == 0 and b"live: 0" not in run.stderr.splitlines()
        if run.returncode != code or run.stdout != expected or leaked:
            raise SystemExit(
                f"FAIL {name}: round {round_ + 1}, {label}: exit {run.returncode} (want {code}), "
                f"{'leak or double free, ' if leaked else ''}stdout {run.stdout[:200]!r} (want {expected[:200]!r}), "
                f"stderr {run.stderr[-300:]!r}")
if len(seen) != 1:
    raise SystemExit(f"FAIL {name}: {len(seen)} distinct outputs")
PY
  count=$((count + 1))
done
echo "conc_stress: $count programs, $rounds rounds x 3 schedules each, no wrong result, hang or leak"
