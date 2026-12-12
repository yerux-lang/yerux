#!/usr/bin/env bash
# Check the selfhost lexer's token dump and its lexical error against fixed expectations.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins lexer
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/good.yx" <<'X'
let cafe = 12
print("hi\\n")
X
cat >"$tmp/expected" <<'X'
Id:6c6574
Id:63616665
Sym:3d
Num:12
Id:7072696e74
Sym:28
Str:68695c6e
Sym:29
Eof
X
"$bins/lexer" "$tmp/good.yx" >"$tmp/actual"
diff -u "$tmp/expected" "$tmp/actual"
printf '#' >"$tmp/bad.yx"
if "$bins/lexer" "$tmp/bad.yx" >"$tmp/out" 2>"$tmp/err"; then echo 'expected a lexical error' >&2; exit 1; fi
grep -F 'Error:756e65787065637465642063686172616374657220272327:1:1:1' "$tmp/out" >/dev/null
echo 'token dump checks: passed'
