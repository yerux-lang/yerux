#!/usr/bin/env bash
# Selfhost lexical resolution, type checking and ownership diagnostics against tests/expected/golden/selfhost_types.txt.
# The golden was generated with the selfhost stages; UPDATE_GOLDEN=1 regenerates it after an intended change.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins lexer parser types
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
sum() { sha256sum <"$1" | cut -c1-16; }
source_ast() {
  local file=$1; shift
  "$bins/lexer" "$file" --positioned >"$tmp/tokens" 2>/dev/null &&
    "$bins/parser" "$tmp/tokens" "$@" >"$tmp/ast" 2>/dev/null
}
crashes=0
{
  while IFS= read -r file; do
    src=0; source_ast "$file" || src=$?
    rc=-; : >"$tmp/got"
    if [[ $src == 0 ]]; then rc=0; "$bins/types" locals "$tmp/ast" >"$tmp/got" 2>/dev/null || rc=$?; fi
    [[ $src -le 1 && ( $rc == - || $rc -le 1 ) ]] || { crashes=$((crashes + 1)); printf 'CRASH %s\n' "$file" >&2; }
    printf 'locals %s %s %s %s\n' "$src" "$rc" "$(sed '/^$/d' "$tmp/got" | sha256sum | cut -c1-16)" "$file"
  done < <(yx_files)
  for file in tests/selfhost/{types,ownership}/*.yx tests/e2323_tuple_match_nonexhaustive.yx; do
    case "$file" in
      tests/selfhost/ownership/*) stage=ownership; extra=() ;;
      tests/e2323_*) stage=types; extra=(--build) ;;  # the build parser emits the synthetic tuple definitions
      *) stage=types; extra=() ;;
    esac
    src=0; source_ast "$file" "${extra[@]}" || src=$?
    rc=0; "$bins/types" "$stage" "$tmp/ast" >"$tmp/self" 2>/dev/null || rc=$?
    case "$(basename "$file")" in
      bad_*|e2323_*) sed -n '/^error: /p' "$tmp/self" | sort >"$tmp/got" ;;
      *) sort "$tmp/self" >"$tmp/got" ;;
    esac
    printf '%s %s %s %s %s\n' "$stage" "$src" "$rc" "$(sum "$tmp/got")" "$file"
  done
} >"$tmp/actual"
# the rejection fixtures must still be rejected with at least one error line, and the accepted ones accepted
bad=$(awk '$1 != "locals" && $2 != 0' "$tmp/actual" | wc -l)
if golden_check selfhost_types "$tmp/actual" && [[ $crashes == 0 && $bad == 0 ]]; then
  printf 'selfhost types: %d entries match the golden\n' "$(wc -l <"$tmp/actual")"
else
  printf 'selfhost types: golden mismatch or crash (%d crashes, %d fixtures failed to parse)\n' "$crashes" "$bad" >&2; exit 1
fi
