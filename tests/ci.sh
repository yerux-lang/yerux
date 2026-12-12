#!/usr/bin/env bash
# Pre-push gate. It needs neither Rust nor a C compiler: the compiler under test is built from the signed seed
# pinned in selfhost/seed.pin (tools/native_from_seed.sh), then the whole regression suite runs on it.
#   tests/ci.sh            everything
#   tests/ci.sh --fast     the same but with `run_all.sh --fast` (quick sanity, not a pre-push gate)
# The checks that exist only for the Rust compiler (clippy, cargo test, disasm_check, a64_all) are in
# tests/ci_rust.sh, which CI runs in an optional job.
set -uo pipefail
cd "$(dirname "$0")/.."
FAST=""
[ "${1:-}" = "--fast" ] && FAST="--fast"
t0=$SECONDS
step() { echo; echo "== $*"; }

step "selfhost native binary from the signed seed (target/selfhost-native)"
bash tools/native_from_seed.sh target/selfhost-native || { echo "CI FAILED: native_from_seed"; exit 1; }

step "tests/check_mode.sh --new"
bash tests/check_mode.sh --new || { echo "CI FAILED: test mode line"; exit 1; }

step "tests/run_all.sh $FAST"
LOG="${TMPDIR:-/tmp}/yerux_ci_run_all.log"
YERUX_NO_RUST=1 bash tests/run_all.sh $FAST --times 2>&1 | tee "$LOG" | grep -vE '^[A-Za-z0-9_]+ +(PASS|SKIP|NOGOLD|-) +(PASS|SKIP|-) +(PASS|SKIP|-) +(PASS|-) *$|^[A-Za-z0-9_]+ +PASS$'
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "CI FAILED: run_all (details above; full log: $LOG)"; exit 1; }

echo
echo "CI OK ($((SECONDS - t0))s)"
