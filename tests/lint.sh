#!/usr/bin/env bash
# `yerux lint` and the warnings of `check`: tests/lint/*.yx against tests/lint/expected.txt, exit statuses and the flags.
# BLESS=1 rewrites the expected file after an intended change.
cd "$(dirname "$0")/.." || exit 2
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
note() { echo "$1"; fails=$((fails+1)); }

for f in rules allowed clean module; do
  echo "== $f"
  "$Y" lint "tests/lint/$f.yx" 2>&1
  echo "exit $?"
done > "$T/got"
if [ "${BLESS:-0}" = 1 ]; then cp "$T/got" tests/lint/expected.txt; fi
diff -u tests/lint/expected.txt "$T/got" || note "FAIL lint output differs from tests/lint/expected.txt"

"$Y" lint tests/lint/rules.yx --deny-warnings >/dev/null 2>&1; [ $? = 1 ] || note "FAIL --deny-warnings should exit 1"
"$Y" lint tests/lint/clean.yx --deny-warnings >/dev/null 2>&1; [ $? = 0 ] || note "FAIL --deny-warnings on a clean file"
"$Y" check tests/lint/rules.yx >"$T/out" 2>"$T/err"; [ $? = 0 ] || note "FAIL a warning must not fail check"
grep -q '^ok: no type or ownership errors$' "$T/out" || note "FAIL check output"
grep -q '^warning: unused variable' "$T/err" || note "FAIL check shows no warnings"
"$Y" check tests/lint/rules.yx --no-warnings >/dev/null 2>"$T/err"; [ $? = 0 ] && [ ! -s "$T/err" ] || note "FAIL --no-warnings"
"$Y" build tests/lint/rules.yx -o "$T/rules" >/dev/null 2>"$T/err"; [ $? = 0 ] && ! grep -q '^warning:' "$T/err" || note "FAIL build must not warn or fail"

[ $fails = 0 ] || { echo "lint: $fails failure(s)"; exit 1; }
echo "lint: ok"
