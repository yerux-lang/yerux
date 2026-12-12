#!/usr/bin/env bash
# Selfhost module resolution (sha256 + exit status per file) against tests/expected/golden/selfhost_resolve.txt.
# The golden was generated with the selfhost lexer, parser and resolver; UPDATE_GOLDEN=1 regenerates it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins lexer parser resolve
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/asts"
crashes=0
yx_files >"$tmp/files"
# pass 1: build ASTs the resolver reads (a file that fails to lex or parse still gets its build AST when it can)
while IFS= read -r file; do
  rc=0
  "$bins/lexer" "$file" --positioned >"$tmp/tokens" 2>/dev/null || rc=$?
  [[ $rc == 0 ]] || continue
  mkdir -p "$tmp/asts/$(dirname "$file")"
  if "$bins/parser" "$tmp/tokens" >/dev/null 2>&1; then
    "$bins/parser" "$tmp/tokens" >"$tmp/asts/$file"
  elif "$bins/parser" "$tmp/tokens" --build >"$tmp/self-ast" 2>/dev/null; then
    cp "$tmp/self-ast" "$tmp/asts/$file"
  fi
done <"$tmp/files"
# pass 2: resolve each file that has an AST
while IFS= read -r file; do
  [[ -f "$tmp/asts/$file" ]] || continue
  rc=0; "$bins/resolve" "$tmp/asts" "$file" >"$tmp/self" 2>/dev/null || rc=$?
  [[ $rc -le 1 ]] || { crashes=$((crashes + 1)); printf 'RESOLVE CRASH %s\n' "$file" >&2; }
  sort "$tmp/self" >"$tmp/sorted"
  printf '%s %s %s\n' "$rc" "$(sha256sum <"$tmp/sorted" | cut -c1-16)" "$file"
done <"$tmp/files" >"$tmp/actual"
if golden_check selfhost_resolve "$tmp/actual" && [[ $crashes == 0 ]]; then
  printf 'selfhost resolver: %d files match the golden\n' "$(wc -l <"$tmp/actual")"
else
  printf 'selfhost resolver: golden mismatch or crash (%d crashes)\n' "$crashes" >&2; exit 1
fi
