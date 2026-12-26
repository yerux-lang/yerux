#!/usr/bin/env bash
# Pre-push gate. Build the compiler under test from the signed seed pinned in selfhost/seed.pin, then run the regression suite.
#   tests/ci.sh            everything
#   tests/ci.sh --fast     the same but with `run_all.sh --fast` (quick sanity, not a pre-push gate)
#   YERUX_CI_PREBUILT=1    keep target/selfhost-native when it is there (the job full-arm builds it first)
set -uo pipefail
cd "$(dirname "$0")/.."
FAST=""
[ "${1:-}" = "--fast" ] && FAST="--fast"
t0=$SECONDS
step() { echo; echo "== $*"; }

step "selfhost native binary from the signed seed (target/selfhost-native)"
bash tools/native_from_seed.sh ${YERUX_CI_PREBUILT:+--if-missing} target/selfhost-native || { echo "CI FAILED: native_from_seed"; exit 1; }

step "tests/check_mode.sh --new"
bash tests/check_mode.sh --new || { echo "CI FAILED: test mode line"; exit 1; }

step "tests/api_check.sh"
bash tests/api_check.sh || { echo "CI FAILED: public std.* API snapshot"; exit 1; }

step "tests/run_all.sh $FAST"
LOG="${TMPDIR:-/tmp}/yerux_ci_run_all.log"
bash tests/run_all.sh $FAST --times 2>&1 | tee "$LOG" | grep --line-buffered -vE '^[A-Za-z0-9_]+ +(PASS|SKIP|NOGOLD|-) +(PASS|SKIP|-) +(PASS|SKIP|-) +(PASS|-) *$|^[A-Za-z0-9_]+ +PASS$'
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "CI FAILED: run_all (details above; full log: $LOG)"; exit 1; }

echo
echo "CI OK ($((SECONDS - t0))s)"
