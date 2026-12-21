#!/usr/bin/env bash
# Inliner / SROA structure tests: inspect `yerux ir` to prove that small functions are inlined and that
# non-escaping struct slots become registers. Behaviour is covered by tests/inl_*.yx goldens and fuzz.py --structs.
# usage: tests/inline_ir.sh
cd "$(dirname "$0")/.." || exit 2
source "$(dirname "$0")/native_bin.sh"; Y=$(ROOT=$PWD native_bin) || exit 2
set -eo pipefail
fails=0
fn_ir() { "$Y" ir "$1" | awk -v n="$2" '/^fn /{split($3, a, "("); p = (a[1] == n)} p'; }
expect() {
  local got listing
  listing=$(fn_ir "$2" "$3")
  grep -q "^fn " <<<"$listing"
  got=$(grep -cE "$4" <<<"$listing" || true)
  if [ "$got" != "$5" ]; then echo "FAIL $1: /$4/ in $3 = $got, want $5"; fails=$((fails+1)); else echo "ok   $1"; fi
}
# Exercise the selfhost pass unconditionally, including its opt-outs.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/leaf.yx" <<'YX'
fn add(x: Int, y: Int) -> Int { return x + y }
fn same(x: Int) -> Int { return x }
fn twice(x: Float) -> Float { return x * 2.0 }
fn observe(x: Int) -> Int { print(x); return x }
fn main() {
  var n = 1
  for i in 0..3 { n = add(n, n) }
  print(twice(same(n).to_float()).to_int())
  print(add(observe(1), observe(2)))
  print(add(9223372036854775807, 1))
}
YX
"$Y" ir "$tmp/leaf.yx" --full >"$tmp/optimized"
"$Y" ir "$tmp/leaf.yx" --full --no-opt >"$tmp/raw"
YERUX_NO_INLINE=1 "$Y" ir "$tmp/leaf.yx" --full >"$tmp/disabled"
for id in 0 1 2 3; do
  grep -Fq "call f$id(" "$tmp/raw"
  grep -Fq "call f$id(" "$tmp/disabled"
  if grep -Fq "call f$id(" "$tmp/optimized"; then echo "FAIL leaf f$id still called"; exit 1; fi
done
printf '16\n1\n2\n3\n' >"$tmp/expected"
for opt in raw optimized; do
  flags=()
  if [[ $opt == raw ]]; then flags+=(--no-opt); fi
  "$Y" build "$tmp/leaf.yx" --native "${flags[@]}" -o "$tmp/$opt.bin"
  rc=0
  "$tmp/$opt.bin" >"$tmp/$opt.out" 2>"$tmp/$opt.err" || rc=$?
  [[ $rc == 101 ]]
  cmp "$tmp/expected" "$tmp/$opt.out"
  grep -Fq "$tmp/leaf.yx:1:" "$tmp/$opt.err"
done
cmp "$tmp/raw.err" "$tmp/optimized.err"
YERUX_NO_INLINE=1 "$Y" build "$tmp/leaf.yx" --native -o "$tmp/disabled.bin"
if cmp -s "$tmp/disabled.bin" "$tmp/optimized.bin"; then
  echo "FAIL native build ignored inlining switch"
  exit 1
fi
echo "ok   scalar leaves, effects, repeated arguments, overflow location and opt-outs"
expect "void and view leaves inlined" tests/inl_basic.yx bump_q "call f[67]\\(" 0
expect "recursive calls retained" tests/inl_basic.yx fib "call f11\\(" 2
expect "non-leaf retained" tests/inl_basic.yx main "call f15\\(" 1
S=bench/src/structs.yx
expect "sroa: step keeps no slot, copy or call" $S step "&slot|copy |call f" 0
expect "sroa: chained struct copies become registers" tests/sroa_structs.yx chain "&slot|copy " 0
expect "sroa: a slot whose address escapes stays" tests/sroa_structs.yx escaped "&slot" 1
# These checks need aggregate promotion, control-flow inlining or unrolling.
skipped=0
expect_opt() {
  if [ -n "${YERUX_IR_OPTIMIZED:-}" ]; then expect "$@"; else skipped=$((skipped+1)); fi
}
expect_opt "structs: step has no frame slot" $S step "&slot|copy " 0
expect_opt "structs: step is inlined into main (no call f0)" $S main "call f0\(" 0
expect_opt "structs: main keeps only the list helper call" $S main "call f" 1
expect_opt "recursive calls unrolled two levels" tests/inl_basic.yx fib "call f11\\(" 16
expect_opt "small multi-block callee expanded" tests/inl_basic.yx main "call f15\\(" 0
expect_opt "sroa: a slot passed to an expanded callee is promoted" tests/sroa_structs.yx escaped "&slot" 0
expect_opt "fib: self recursion unrolled (16 calls)" bench/src/fib.yx fib "call f0\(" 16
[ $fails -eq 0 ] && echo "inline_ir: all ok ($skipped optimizer-only checks skipped)" || echo "inline_ir: $fails failed"
exit $fails
