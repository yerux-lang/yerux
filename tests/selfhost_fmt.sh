#!/usr/bin/env bash
# Selfhost formatter output (sha256 per file) and idempotence against tests/expected/golden/selfhost_fmt.txt.
# The golden was generated with the selfhost fmt stage; UPDATE_GOLDEN=1 regenerates it after an intended change.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
source tests/golden_lib.sh
golden_bins fmt
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export bins tmp
one() {
  local file=$1 d rc=0 state=-
  d=$(mktemp -d "$tmp/w.XXXXXX")
  timeout 60 "$bins/fmt" "$file" >"$d/first" 2>/dev/null || rc=$?
  if [[ $rc == 0 ]]; then
    cp "$d/first" "$d/again.yx"
    timeout 60 "$bins/fmt" "$d/again.yx" >"$d/second" 2>/dev/null || true
    if cmp -s "$d/first" "$d/second"; then state=idem; else state=drift; fi
  fi
  printf '%s %s %s %s\n' "$rc" "$state" "$(sha256sum <"$d/first" | cut -c1-16)" "$file"
  rm -rf "$d"
}
export -f one
yx_files | xargs -P "${JOBS:-$(nproc)}" -I{} bash -c 'one "$1"' _ {} | sort -k4 >"$tmp/actual"
printf 'selfhost fmt: %d files, %d idempotent, %d not idempotent\n' "$(wc -l <"$tmp/actual")" \
  "$(grep -c ' idem ' "$tmp/actual" || true)" "$(grep -c ' drift ' "$tmp/actual" || true)"
golden_check selfhost_fmt "$tmp/actual"
