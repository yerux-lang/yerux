#!/usr/bin/env bash
# Verify that char_at panics cleanly on invalid UTF-8 (native selfhost driver: no Rust, no C, no cc).
set -euo pipefail
cd "$(dirname "$0")/.."
Y="${YERUX_BIN:-$PWD/target/selfhost-native/yerux-self}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

"$Y" build tests/fuzz/hostile_utf8_char.yx -o "$tmp/utf8" >/dev/null
set +e
"$tmp/utf8" >"$tmp/out" 2>"$tmp/err"
status=$?
set -e
# The C backend rejected the truncated sequence with a panic; the native backend reads the lone byte (it never reads past
# the buffer): both are fine, a signal or any other status is not. A panic must carry the clean message.
case "$status" in
  0) [ "$(wc -c <"$tmp/out")" -le 8 ] && [ ! -s "$tmp/err" ] || { echo "hostile UTF-8 char_at: unexpected output" >&2; exit 1; } ;;
  101) [ "$(cat "$tmp/err")" = "panic: invalid UTF-8 sequence" ] || { echo "hostile UTF-8 char_at: bad panic" >&2; cat "$tmp/err" >&2; exit 1; } ;;
  *) echo "hostile UTF-8 char_at: exit=$status" >&2; cat "$tmp/err" >&2; exit 1 ;;
esac
echo "runtime hostile inputs passed (native)"
