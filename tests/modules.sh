#!/usr/bin/env bash
# Modules + `yerux test` regression checks.
#   tests/mod_ok/<case>/main.yx   : native output must equal expected.out (exit code 0)
#   tests/mod_err/<case>/main.yx  : `yerux check` must fail with the text of expected.err (the frozen compatibility oracle's), without its
#                                   closing summary ("N error(s). Nothing was generated.") and the driver's own `yerux-self:` line
#   examples/12_modules           : same as an ok case (expected.out next to main.yx is tests/expected/12_modules.out)
#   tests/test_cmd/*.yx           : `yerux test` summary + exit code
# usage: tests/modules.sh [--bless]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
Y="${YERUX_BIN:-$ROOT/target/selfhost-native/yerux-self}"   # native selfhost driver
BLESS=0; [ "${1:-}" = "--bless" ] && BLESS=1
TMP="$(mktemp -d /tmp/yerux_mod.XXXXXX)"; trap 'rm -rf "$TMP"' EXIT
fails=0
note() { echo "$@"; fails=$((fails+1)); }

check_ok() { # dir golden
  local main="$1" gold="$2"
  "$Y" build "$main" -o "$TMP/n.bin" >/dev/null 2>"$TMP/e" || { note "FAIL $main: native build"; head -n 5 "$TMP/e"; return; }
  "$TMP/n.bin" >"$TMP/n.out" 2>/dev/null </dev/null; local nc=$?
  [ $nc -eq 0 ] || note "FAIL $main: exit code $nc"
  if [ $BLESS -eq 1 ]; then cp "$TMP/n.out" "$gold"
  elif ! cmp -s "$TMP/n.out" "$gold"; then note "FAIL $main: output differs from $gold"; diff "$gold" "$TMP/n.out" | head -n 6; fi
  # the native allocator must have freed everything (--native-debug-alloc is Linux x86-64 only)
  [ "$(uname -sm)" = "Linux x86_64" ] || return 0
  "$Y" build "$main" --native-debug-alloc -o "$TMP/l.bin" >/dev/null 2>&1 && "$TMP/l.bin" >/dev/null 2>"$TMP/l.err" </dev/null
  grep -q '^live: 0$' "$TMP/l.err" || note "FAIL $main: leaked memory (native)"
}

for d in tests/mod_ok/*/; do
  # calls `cbrt` of the system's C library, which the Windows target does not import
  [[ $(uname -s) == MINGW* && $d == */extern_then_pub/ ]] && continue
  check_ok "${d}main.yx" "${d}expected.out"
done
check_ok examples/12_modules/main.yx tests/expected/12_modules.out

for d in tests/mod_err/*/; do
  "$Y" check "${d}main.yx" >"$TMP/o" 2>"$TMP/err"; rc=$?
  [ $rc -ne 0 ] || { note "FAIL $d: should not compile"; continue; }
  grep -v '^yerux-self:' "$TMP/err" >"$TMP/got"
  head -n -2 "${d}expected.err" >"$TMP/want"
  if ! cmp -s "$TMP/want" "$TMP/got"; then note "FAIL $d: diagnostics differ"; diff "$TMP/want" "$TMP/got" | head -n 8; fi
done

# yerux test: summary and exit code
for flag in ""; do
  "$Y" test tests/test_cmd/pass.yx $flag >"$TMP/t.out" 2>&1; rc=$?
  [ $rc -eq 0 ] && grep -q 'test result: ok. 4 passed; 0 failed' "$TMP/t.out" || { note "FAIL yerux test pass.yx $flag (rc=$rc)"; cat "$TMP/t.out"; }
  "$Y" test tests/test_cmd/fail.yx $flag >"$TMP/t.out" 2>&1; rc=$?
  [ $rc -eq 1 ] && grep -q 'FAIL  fails on purpose' "$TMP/t.out" && grep -q 'assertion failed' "$TMP/t.out" \
    && grep -q 'FAIL  does not compile' "$TMP/t.out" && grep -q '1 passed; 2 failed' "$TMP/t.out" || { note "FAIL yerux test fail.yx $flag (rc=$rc)"; cat "$TMP/t.out"; }
  "$Y" test examples/12_modules tests/mod_ok/types $flag >"$TMP/t.out" 2>&1 || { note "FAIL yerux test on modules $flag"; cat "$TMP/t.out"; }
  "$Y" test examples/real/jql $flag >"$TMP/t.out" 2>&1 || { note "FAIL yerux test on jql $flag"; cat "$TMP/t.out"; }
  "$Y" test tests/test_cmd/fail.yx --filter passes $flag >"$TMP/t.out" 2>&1 || { note "FAIL yerux test --filter $flag"; cat "$TMP/t.out"; }
done

[ $BLESS -eq 1 ] && echo "modules goldens (re)generated (mod_ok outputs; mod_err follows expected.err)"
echo "modules/test checks: failures $fails"
[ $fails -eq 0 ]
