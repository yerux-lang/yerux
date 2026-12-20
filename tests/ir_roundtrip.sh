#!/usr/bin/env bash
# The IR model in Yerux (selfhost/ir.yx) against the previous compiler one (plan 2.0, B1 and B2): for each program, `yerux ir`
# with and without the optimizer and `--full` is read and printed again by selfhost/ir.yx and must come out identical. This checks that
# the model and its textual form cover what the previous compiler backend emits; it says nothing about a lowering in Yerux.
#
#   tests/ir_roundtrip.sh [PROGRAM.yx ...]      default: a fixed set that uses most instructions
#
# Y selects the compiler (default target/selfhost-native/yerux-self).
set -euo pipefail
cd "$(dirname "$0")/.."
Y=${Y:-target/selfhost-native/yerux-self}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

programs=("$@")
if [ ${#programs[@]} = 0 ]; then
  programs=(tests/selfhost/native/*.yx)
  # extern calls; then floats, dyn traits, closures, threads, atomics, ranges and raw bytes
  programs+=(tests/ffi_basic.yx tests/ffi_text_contract.yx)
  for pattern in 'Float' 'dyn ' 'std\.thread' 'std\.sync' 'std\.atomic' 'impl Drop' 'UInt8' 'Int<'; do
    mapfile -t found < <(grep -lE "$pattern" tests/*.yx | sort)
    programs+=("${found[@]:0:2}")
  done
fi

"$Y" build selfhost/ir.yx -o "$tmp/ir" >/dev/null
ok=0 failed=0
for program in "${programs[@]}"; do
  if [ ! -f "$program" ]; then echo "ir_roundtrip: no such program: $program" >&2; exit 2; fi
  for flags in "" --no-opt --full "--full --no-opt"; do
    # programs that must not compile have no IR
    "$Y" ir "$program" $flags >"$tmp/reference.ir" 2>/dev/null || continue
    if "$tmp/ir" "$tmp/reference.ir" >"$tmp/yx.ir" 2>"$tmp/err" && cmp -s "$tmp/reference.ir" "$tmp/yx.ir"; then
      ok=$((ok + 1))
    else
      failed=$((failed + 1))
      echo "FAIL $program $flags: $(head -1 "$tmp/err")"
      diff "$tmp/reference.ir" "$tmp/yx.ir" | head -4 || true
    fi
  done
done

# a line that is not IR must be rejected, not copied
printf 'fn f0 main(0 params, 1 vregs)\n  b0:\n    v0 = bogus v0\n    Ret(None)\n' >"$tmp/bad.ir"
if "$tmp/ir" "$tmp/bad.ir" >/dev/null 2>&1; then
  failed=$((failed + 1))
  echo "FAIL an unknown instruction was accepted"
fi

echo "ir_roundtrip: $ok dumps identical, $failed failed"
[ "$failed" = 0 ] && [ "$ok" -gt 0 ]
