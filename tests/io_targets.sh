#!/usr/bin/env bash
# Check Linux AArch64 OS API builds on the native selfhost driver. The Windows (PE) target exists only in the previous compiler
# driver (`yerux-self` rejects --target windows): its checks moved to tests/ci_previous compiler.sh-era scripts, see docs/MIGRATION-3.0.md.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2
Y="${YERUX_BIN:-$ROOT/target/selfhost-native/yerux-self}"   # native selfhost driver
TMP="$(mktemp -d /tmp/yerux_iotargets.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
fail=0
services=(
  fs_basic env_basic fs_handles fs_autoclose fs_buffered
  process_basic env_process process_pipes process_leaks
)
for m in "${services[@]}"; do
  if ! "$Y" build "tests/$m.yx" --target aarch64 -o "$TMP/x" >"$TMP/out" 2>"$TMP/err"; then
    echo "FAIL: $m did not build for aarch64"; cat "$TMP/err"; fail=1
  fi
done
# Both OS API groups build for aarch64 (the Windows half is previous compiler-only, see the header).
for m in io_basic time_clock env_set conc_runtime pe_fs pe_fs_metadata fs_basic fs_handles fs_autoclose fs_buffered agg_list_ops; do
  "$Y" build "tests/$m.yx" --target aarch64 -o "$TMP/x" >"$TMP/out" 2>"$TMP/err" ||
    { echo "FAIL: $m did not build for aarch64"; cat "$TMP/err"; fail=1; }
done
# The syscall ABI adapter also works without the shared IR optimizer.
if ! "$Y" build tests/native_linux_memory.yx --no-opt --target aarch64 -o "$TMP/x" >"$TMP/out" 2>"$TMP/err"; then
  echo "FAIL: raw memory calls did not build without optimization"; cat "$TMP/err"; fail=1
fi
cat >"$TMP/dynamic.yx" <<'EOF'
fn call(nr: Int) -> Int {
  unsafe { return __syscall(nr, 0, 0, 0, 0, 0, 0) }
}
fn main() {
  print(call(39))
}
EOF
if "$Y" build "$TMP/dynamic.yx" --no-opt --target aarch64 -o "$TMP/x" >"$TMP/out" 2>"$TMP/err"; then
  echo "FAIL: dynamic Linux syscall built for aarch64"; fail=1
elif ! grep -q "dynamic Linux syscall number" "$TMP/err"; then
  echo "FAIL: unclear dynamic syscall message for aarch64"; cat "$TMP/err"; fail=1
fi
[ $fail -eq 0 ] && echo "io_targets: ok"
exit $fail
