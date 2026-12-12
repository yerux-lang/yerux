#!/usr/bin/env bash
# Pre-push gate: Rust formatting and lints, warning-free build, unit tests and full regression suite.
#   tests/ci.sh            everything
#   tests/ci.sh --fast     the same but with `run_all.sh --fast` (quick sanity, not a pre-push gate)
set -uo pipefail
cd "$(dirname "$0")/.."
FAST=""
[ "${1:-}" = "--fast" ] && FAST="--fast"
t0=$SECONDS
step() { echo; echo "== $*"; }

step "cargo fmt --check"
cargo fmt --check || { echo "CI FAILED: Rust formatting"; exit 1; }

step "cargo clippy -- -D warnings"
cargo clippy -- -D warnings || { echo "CI FAILED: Clippy"; exit 1; }

step "cargo build --release (no warnings allowed)"
touch src/main.rs
out="$(cargo build --release 2>&1)"; rc=$?
echo "$out" | tail -n 3
if [ $rc -ne 0 ]; then echo "CI FAILED: build"; exit 1; fi
if echo "$out" | grep -q "^warning"; then echo "$out" | grep -A6 "^warning" | head -n 30; echo "CI FAILED: build warnings"; exit 1; fi

step "selfhost native binary (target/selfhost-native)"
rm -rf target/selfhost-native
YERUX_SEED=target/release/yerux bash selfhost/bootstrap-native.sh target/selfhost-native >/dev/null \
  || { echo "CI FAILED: bootstrap-native"; exit 1; }

step "tests/check_mode.sh --new"
bash tests/check_mode.sh --new || { echo "CI FAILED: test mode line"; exit 1; }

step "cargo test"
cargo test -q 2>&1 | tail -n 15
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "CI FAILED: cargo test"; exit 1; }

step "tests/run_all.sh $FAST"
LOG="${TMPDIR:-/tmp}/yerux_ci_run_all.log"
bash tests/run_all.sh $FAST --times 2>&1 | tee "$LOG" | grep -vE '^[A-Za-z0-9_]+ +(PASS|SKIP|NOGOLD|-) +(PASS|SKIP|-) +(PASS|SKIP|-) +(PASS|-) *$|^[A-Za-z0-9_]+ +PASS$'
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "CI FAILED: run_all (details above; full log: $LOG)"; exit 1; }

echo
echo "CI OK ($((SECONDS - t0))s)"
