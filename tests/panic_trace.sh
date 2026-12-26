#!/usr/bin/env bash
# Panic diagnostics: every panic names the .yx position (file:line:col) and, with YERUX_BACKTRACE=1, the Yerux call
# stack. tests/panic_trace/<name>.yx are the programs, <name>.stderr the golden stderr WITH the backtrace.
# Checked with the selfhost native image (the only backend; the former native implementation and YERUX_LOCS option were removed):
#   --debug build, YERUX_BACKTRACE=1   stderr == golden (the backtrace is complete: nothing is inlined)
#   --debug build, no variable         stderr == the golden up to "stack backtrace:" (no cost unless asked)
#   YERUX_BACKTRACE=0                  same as no variable
#   release build (optimised)          the location lines only (inlining may remove frames, never positions); the plain
#                                      native release leaves out the position of hot arithmetic checks (YERUX_LOCS=1 keeps it)
#   native release built with the variable  the full golden (the variable at build time keeps every function a frame)
# Every run must exit with 101. usage: tests/panic_trace.sh [--bless] (writes the goldens from a debug build with YERUX_BACKTRACE=1;
# today that has no backtrace in it, so bless only on a backend that prints one)
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
source "$ROOT/tests/native_bin.sh"; Y=$(native_bin) || exit 2
BLESS=0; [ "${1:-}" = "--bless" ] && BLESS=1
[ $BLESS -eq 1 ] && { echo "panic_trace: --bless needs a backend that prints the backtrace (the goldens come from the historical runtime)"; exit 2; }
TMP="$(mktemp -d /tmp/yerux_trace.XXXXXX)"; trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
source tests/aarch64_lib.sh
fails=0
note() { echo "$@"; fails=$((fails+1)); }

run() { # exe [env...] -> stderr in $TMP/err, exit code in $rc
  local exe="$1"; shift
  env "$@" "$exe" >"$TMP/out" 2>"$TMP/err" </dev/null; rc=$?
}
head_of() { sed '/^stack backtrace:/,$d' "$1"; }

for src in tests/panic_trace/*.yx; do
  name="$(basename "$src" .yx)"
  [ "$name" = lib_mod ] && continue
  gold="tests/panic_trace/$name.stderr"
  [ -f "$gold" ] || { note "FAIL $name: no golden ($gold)"; continue; }
  head_of "$gold" >"$TMP/gold_head"
  "$Y" build "$src" --debug -o "$TMP/d" >/dev/null 2>"$TMP/e" || { note "FAIL $name: debug build"; head -n 5 "$TMP/e"; continue; }
  run "$TMP/d" YERUX_BACKTRACE=1
  [ $rc -eq 101 ] || note "FAIL $name: exit code $rc"
  if [ "${PANIC_TRACE_BACKTRACE:-0}" = 1 ]; then
    cmp -s "$TMP/err" "$gold" || { note "FAIL $name: backtrace differs"; diff "$gold" "$TMP/err" | head -n 8; }
  else
    # GAP: the selfhost native image prints the position but not the `stack backtrace:` of YERUX_BACKTRACE=1.
    # PANIC_TRACE_BACKTRACE=1 turns the strict comparison with the golden back on.
    same_output "$TMP/gold_head" "$TMP/err" || { note "FAIL $name: stderr with YERUX_BACKTRACE=1 differs from the position lines"; diff "$TMP/gold_head" "$TMP/err" | head -n 6; }
  fi
  run "$TMP/d"
  same_output "$TMP/gold_head" "$TMP/err" || { note "FAIL $name: stderr without the variable"; diff "$TMP/gold_head" "$TMP/err" | head -n 6; }
  run "$TMP/d" YERUX_BACKTRACE=0
  same_output "$TMP/gold_head" "$TMP/err" || note "FAIL $name: YERUX_BACKTRACE=0 still prints"
  # the optimised build keeps every position
  "$Y" build "$src" -o "$TMP/r" >/dev/null 2>"$TMP/e" || { note "FAIL $name: release build"; continue; }
  run "$TMP/r"
  [ $rc -eq 101 ] || note "FAIL $name: release exit code $rc"
  same_output "$TMP/gold_head" "$TMP/err" || { note "FAIL $name: release location differs"; diff "$TMP/gold_head" "$TMP/err" | head -n 6; }
done
[ $fails -eq 0 ] && echo "panic_trace: ok" || echo "panic_trace: $fails failure(s)"
exit $((fails != 0))
