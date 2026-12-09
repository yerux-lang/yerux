#!/usr/bin/env bash
# Smoke the AArch64 emitter in Yerux. SELFHOST_BIN_DIR also exercises selfhost lowering.
set -euo pipefail
cd "$(dirname "$0")/.."
Y=${Y:-$PWD/target/release/yerux}
QEMU=${QEMU:-qemu-aarch64}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

"$Y" build selfhost/a64.yx --native --no-opt -o "$work/a64" >/dev/null
cat >"$work/hello.yx" <<'YX'
fn main() {
  print("AArch64 ✓")
  print("")
  print("Yerux")
}
YX
if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then
  "$SELFHOST_BIN_DIR/yerux-self" build "$work/hello.yx" --emit-ast -o "$work/hello.ast"
  "$SELFHOST_BIN_DIR/lower" "$work/hello.ast" "$work/hello.yx" \
    "$SELFHOST_BIN_DIR/runtime/native-library.ast" >"$work/hello.ir"
else
  "$Y" ir "$work/hello.yx" --full --no-opt >"$work/hello.ir"
fi
"$work/a64" "$work/hello.ir" -o "$work/hello"
"$work/a64" "$work/hello.ir" -o "$work/repeated"
cmp "$work/hello" "$work/repeated"
"$QEMU" "$work/hello" >"$work/actual"
printf 'AArch64 ✓\n\nYerux\n' >"$work/expected"
cmp "$work/expected" "$work/actual"

printf '%s\n' 'fn main() { print(42) }' >"$work/integer.yx"
"$Y" ir "$work/integer.yx" --full --no-opt >"$work/integer.ir"
status=0
"$work/a64" "$work/integer.ir" -o "$work/integer" 2>"$work/rejected" || status=$?
[[ $status == 3 && ! -e "$work/integer" ]]
grep -q '^a64: unsupported:' "$work/rejected"
echo 'a64_yx: deterministic ELF, stdout and unsupported instruction check passed'
