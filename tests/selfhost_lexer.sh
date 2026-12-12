#!/usr/bin/env bash
# Selfhost lexer output (sha256 + exit status per file) against tests/expected/golden/selfhost_lexer.txt.
# The golden was generated with the selfhost lexer; UPDATE_GOLDEN=1 regenerates it after an intended change.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins lexer
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
crashes=0
while IFS= read -r file; do
  rc=0; "$bins/lexer" "$file" >"$tmp/out" 2>"$tmp/err" || rc=$?
  if [[ $rc -gt 1 ]]; then crashes=$((crashes + 1)); printf 'LEXER CRASH %s\n' "$file" >&2; fi
  printf '%s %s %s\n' "$(sha256sum <"$tmp/out" | cut -c1-16)" "$rc" "$file"
done < <(yx_files) >"$tmp/actual"
total=$(wc -l <"$tmp/actual")
if golden_check selfhost_lexer "$tmp/actual" && [[ $crashes == 0 ]]; then
  printf 'selfhost lexer: %d files match the golden\n' "$total"
else
  printf 'selfhost lexer: golden mismatch or crash (%d crashes)\n' "$crashes" >&2; exit 1
fi
