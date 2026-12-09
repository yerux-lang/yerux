#!/usr/bin/env bash
# Smoke the AArch64 emitter in Yerux. SELFHOST_BIN_DIR also exercises selfhost lowering.
set -euo pipefail
cd "$(dirname "$0")/.."
Y=${Y:-$PWD/target/release/yerux}
QEMU=${QEMU:-qemu-aarch64}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

"$Y" build selfhost/a64.yx --native --no-opt -o "$work/a64" >/dev/null
lower_ir() {
  local name=$1
  if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then
    "$SELFHOST_BIN_DIR/yerux-self" build "$work/$name.yx" --emit-ast -o "$work/$name.ast"
    "$SELFHOST_BIN_DIR/lower" "$work/$name.ast" "$work/$name.yx" \
      "$SELFHOST_BIN_DIR/runtime/native-library.ast"
  else
    "$Y" ir "$work/$name.yx" --full --no-opt
  fi
}

cat >"$work/hello.yx" <<'YX'
fn main() {
  print("AArch64 ✓")
  print("")
  print("Yerux")
}
YX
lower_ir hello >"$work/hello.ir"
"$work/a64" "$work/hello.ir" -o "$work/hello"
"$work/a64" "$work/hello.ir" -o "$work/repeated"
cmp "$work/hello" "$work/repeated"
"$QEMU" "$work/hello" >"$work/actual"
printf 'AArch64 ✓\n\nYerux\n' >"$work/expected"
cmp "$work/expected" "$work/actual"

cat >"$work/flow.yx" <<'YX'
fn main() {
  var i = -3
  var sum = 0
  while i != 0 {
    sum = sum.wrapping_add(i)
    i = i.wrapping_add(1)
  }
  if !(sum < 0) { print("wrong sign") }
  else if sum.wrapping_mul(3).wrapping_sub(1) == -19 { print("loop ok") }
  else { print("wrong value") }
  let max: Int = 9223372036854775807
  if max.wrapping_add(1) < max { print("wrapped") }
}
YX
lower_ir flow >"$work/flow.ir"
"$work/a64" "$work/flow.ir" -o "$work/flow"
"$QEMU" "$work/flow" >"$work/actual"
printf 'loop ok\nwrapped\n' >"$work/expected"
cmp "$work/expected" "$work/actual"

cat >"$work/calls.yx" <<'YX'
fn sum(x: Int) -> Int {
  if x == 0 { return 0 }
  return x.wrapping_add(sum(x.wrapping_sub(1)))
}
fn mix(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int, j: Int) -> Int {
  let tens = a.wrapping_add(h).wrapping_add(i)
  return tens.wrapping_mul(10).wrapping_add(sum(j))
}
fn main() {
  if mix(1, 2, 3, 4, 5, 6, 7, 8, 9, 3) == 186 { print("calls ok") }
}
YX
lower_ir calls >"$work/calls.ir"
"$work/a64" "$work/calls.ir" -o "$work/calls"
"$QEMU" "$work/calls" >"$work/actual"
printf 'calls ok\n' >"$work/expected"
cmp "$work/expected" "$work/actual"

printf '%s\n' 'fn main() { print(42) }' >"$work/integer.yx"
"$Y" ir "$work/integer.yx" --full --no-opt >"$work/integer.ir"
status=0
"$work/a64" "$work/integer.ir" -o "$work/integer" 2>"$work/rejected" || status=$?
[[ $status == 3 && ! -e "$work/integer" ]]
grep -q '^a64: unsupported:' "$work/rejected"
echo 'a64_yx: deterministic ELF, stdout, scalar control flow and unsupported instructions passed'
