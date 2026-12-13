#!/usr/bin/env bash
# Inliner / SROA structure tests: inspect `yerux ir` to prove that small functions are inlined and that
# non-escaping struct slots become registers. Behaviour is covered by tests/inl_*.yx goldens and fuzz.py --structs.
# usage: tests/inline_ir.sh
cd "$(dirname "$0")/.." || exit 2
source "$(dirname "$0")/native_bin.sh"; Y=$(ROOT=$PWD native_bin) || exit 2
fails=0
fn_ir() { "$Y" ir "$1" | awk -v n="$2" '/^fn /{split($3, a, "("); p = (a[1] == n)} p'; }
expect() {
  local got
  got=$(fn_ir "$2" "$3" | grep -cE "$4")
  if [ "$got" != "$5" ]; then echo "FAIL $1: /$4/ in $3 = $got, want $5"; fails=$((fails+1)); else echo "ok   $1"; fi
}
S=bench/src/structs.yx
# Structure only the optimizing Rust compiler produces (range analysis, inlining, SROA): the selfhost compiler keeps every
# check and call. Run with YERUX_IR_OPTIMIZED=1 against a compiler that has them; otherwise they are counted as skipped.
skipped=0
expect_opt() {
  if [ -n "${YERUX_IR_OPTIMIZED:-}" ]; then expect "$@"; else skipped=$((skipped+1)); fi
}
expect_opt "structs: step has no frame slot" $S step "&slot|copy " 0
expect_opt "structs: step is inlined into main (no call f0)" $S main "call f0\(" 0
expect_opt "structs: main keeps only the list helper call" $S main "call f" 1
expect_opt "fib: self recursion unrolled (16 calls)" bench/src/fib.yx fib "call f0\(" 16
YERUX_NO_INLINE=1 "$Y" ir $S | awk '/^fn f1/{p=1} p' | grep -q "call f0(" && echo "ok   YERUX_NO_INLINE keeps the call" || { echo "FAIL YERUX_NO_INLINE"; fails=$((fails+1)); }
[ $fails -eq 0 ] && echo "inline_ir: all ok ($skipped optimizer-only checks skipped)" || echo "inline_ir: $fails failed"
exit $fails
