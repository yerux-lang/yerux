#!/usr/bin/env bash
# Freezes the layout facts of the RUST native encoder (what tests/disasm_check.sh verifies) in
# tests/expected/oracle/disasm_layout.txt, so that they survive the retirement of src/x64.rs:
#   path  size  code_end  sha256     (code_end = first "panic: " after the 176-byte header)
# Needs target/release/yerux (cargo build --release). The selfhost image has another layout (data blobs before
# "panic: "), so this file is a record of the Rust encoder, not a target for the selfhost one.
#   tests/record_layout.sh            rewrite the file       tests/record_layout.sh --check   compare, change nothing
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 2
Y="$ROOT/target/release/yerux"
[ -x "$Y" ] || { echo "record_layout: no $Y (cargo build --release)"; exit 2; }
OUT=tests/expected/oracle/disasm_layout.txt
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for f in examples/*.yx tests/*.yx; do
  case "$(basename "$f")" in e[0-9]*) continue;; esac
  grep -q 'extern "C"' "$f" && continue
  "$Y" build "$f" --native -o "$TMP/bin" >/dev/null 2>&1 || continue
  end=$(grep -obUa "panic: " "$TMP/bin" | head -n1 | cut -d: -f1)
  printf '%s %s %s %s\n' "$f" "$(stat -c %s "$TMP/bin")" "${end:-none}" "$(sha256sum <"$TMP/bin" | cut -c1-16)"
done >"$TMP/layout.txt"
if [ "${1:-}" = "--check" ]; then
  cmp -s "$TMP/layout.txt" "$OUT" && echo "layout: $(wc -l <"$OUT") programs, unchanged" || { diff "$OUT" "$TMP/layout.txt" | head; exit 1; }
else
  cp "$TMP/layout.txt" "$OUT"; echo "layout: recorded $(wc -l <"$OUT") programs"
fi
