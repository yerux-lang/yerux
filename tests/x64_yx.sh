#!/usr/bin/env bash
# The x86-64 emitter written in Yerux (selfhost/x64.yx, plan 2.0, B2 and B3) against the previous compiler native backend: same
# stdout, exit status and panic report.
#
#   tests/x64_yx.sh [PROGRAM.yx ...]      default: tests/x64_yx, tests/selfhost/native and a few of tests/
#
# Y selects the compiler (default target/selfhost-native/yerux-self). A program the emitter does not support is listed as SKIP and
# is an error in the default set.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C YX_IO_TEST=hello_env
Y=${Y:-$PWD/target/selfhost-native/yerux-self}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
programs=("$@")
strict=0
if [[ ${#programs[@]} == 0 ]]; then
  programs=(tests/x64_yx/*.yx tests/selfhost/native/*.yx tests/concurrency_mutex.yx tests/mutex_methods.yx
    tests/conc_channel_worker_panic.yx tests/drop_double_panic.yx tests/panic_result_error.yx
    tests/ffi_basic.yx tests/ffi_variadic.yx tests/ffi_float32.yx
    examples/real/tablefmt/main.yx examples/real/schedsim/main.yx examples/real/webkv/main.yx)
  strict=1
fi
"$Y" build selfhost/x64.yx -o "$tmp/x64" >/dev/null || exit 2

pass=0 fail=0 skip=0
for program in "${programs[@]}"; do
  [[ -f $program ]] || { echo "x64_yx: no such program: $program" >&2; exit 2; }
  # programs that must not compile are not for this test
  "$Y" build "$program" --native -o "$tmp/reference" >/dev/null 2>&1 || continue
  "$Y" ir "$program" --full >"$tmp/p.ir" 2>/dev/null || continue
  if ! timeout 60 "$tmp/x64" "$tmp/p.ir" -o "$tmp/yx" 2>"$tmp/log"; then
    skip=$((skip + 1))
    echo "SKIP $program: $(head -n1 "$tmp/log")"
    continue
  fi
  input=/dev/null args=()
  [[ -f ${program%.yx}.stdin ]] && input=${program%.yx}.stdin
  [[ -f ${program%.yx}.args ]] && mapfile -t args <"${program%.yx}.args"
  timeout 20 "$tmp/reference" "${args[@]}" <"$input" >"$tmp/reference.out" 2>"$tmp/reference.err"
  want=$?
  timeout 20 "$tmp/yx" "${args[@]}" <"$input" >"$tmp/yx.out" 2>"$tmp/yx.err"
  got=$?
  # the first two lines of a report: the message and the position
  if [[ $got == "$want" ]] && cmp -s "$tmp/reference.out" "$tmp/yx.out" &&
     [[ $want != 101 || $(head -n2 "$tmp/reference.err") == "$(head -n2 "$tmp/yx.err")" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL $program: exit $got, want $want"
    diff "$tmp/reference.out" "$tmp/yx.out" | head -n4
    diff <(head -n2 "$tmp/reference.err") <(head -n2 "$tmp/yx.err") | head -n6
  fi
done
if [[ $strict == 1 ]]; then
  # An unoptimized IR can have long chains and unreachable jump-only cycles.
  if "$tmp/x64" tests/x64_yx/jump_chain.ir -o "$tmp/yx" &&
     timeout 20 "$tmp/yx" >"$tmp/yx.out" && cmp -s "$tmp/yx.out" <(printf '42\n'); then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL long jump chain and jump-only cycle"
  fi
  # the allocator reuses what it frees: bounded memory, and the same counts as the previous compiler backend
  "$Y" build tests/x64_yx/heap.yx --native-debug-alloc -o "$tmp/reference" >/dev/null
  "$Y" ir tests/x64_yx/heap.yx --full >"$tmp/p.ir"
  "$tmp/x64" "$tmp/p.ir" -o "$tmp/yx" --debug-alloc
  "$tmp/reference" >/dev/null 2>"$tmp/reference.err"
  if (ulimit -v 65536; "$tmp/yx" >/dev/null 2>"$tmp/yx.err") && cmp -s "$tmp/reference.err" "$tmp/yx.err"; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL heap counts or memory limit"
    diff "$tmp/reference.err" "$tmp/yx.err"
  fi
fi
echo "x64_yx: $pass passed, $fail failed, $skip skipped"
[[ $fail == 0 && ($strict == 0 || $skip == 0) ]]
