#!/usr/bin/env bash
# Selfhost parser ASTs and rejections (fragments and every .yx file) against tests/expected/golden/selfhost_parser.txt.
# The golden was generated with the selfhost lexer and parser; UPDATE_GOLDEN=1 regenerates it after an intended change.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins lexer parser
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sum() { sha256sum <"$1" | cut -c1-16; }
crashes=0
{
  for file in tests/selfhost/parser/*.expr tests/selfhost/parser/*.stmt; do
    "$bins/lexer" "$file" >"$tmp/tokens"
    "$bins/parser" "$tmp/tokens" >"$tmp/ast"
    printf 'fragment %s %s\n' "$(sum "$tmp/ast")" "$file"
  done
  while IFS= read -r file; do
    lrc=0; prc=-
    "$bins/lexer" "$file" --positioned >"$tmp/tokens" 2>/dev/null || lrc=$?
    if [[ $lrc == 0 ]]; then
      prc=0; "$bins/parser" "$tmp/tokens" >"$tmp/ast" 2>/dev/null || prc=$?
    else
      sed -n '/^Error:/,$p' "$tmp/tokens" >"$tmp/ast"
    fi
    if [[ $lrc -gt 1 || $prc != - && $prc -gt 1 ]]; then crashes=$((crashes + 1)); printf 'CRASH %s (lexer %s, parser %s)\n' "$file" "$lrc" "$prc" >&2; fi
    printf 'file %s %s %s %s\n' "$lrc" "$prc" "$(sum "$tmp/ast")" "$file"
  done < <(yx_files)
} >"$tmp/actual"
if golden_check selfhost_parser "$tmp/actual" && [[ $crashes == 0 ]]; then
  printf 'selfhost parser: %d entries match the golden\n' "$(wc -l <"$tmp/actual")"
else
  printf 'selfhost parser: golden mismatch or crash (%d crashes)\n' "$crashes" >&2; exit 1
fi
