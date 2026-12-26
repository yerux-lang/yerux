#!/usr/bin/env bash
# Run the HTTP loopback fixture natively, with and without allocation tracking (no native, no system compiler).
set -euo pipefail
cd "$(dirname "$0")/.."
Y="${YERUX_BIN:-$PWD/target/selfhost-native/yerux-self}"
root=examples/real/http
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# --native-debug-alloc is x86-64 only: elsewhere the plain build is what there is to check.
backends="native plain"
[ "$(uname -m)" = x86_64 ] || backends=plain
for backend in $backends; do
  for app in server client; do
    exe="$tmp/$app"
    case "$backend" in
      plain) "$Y" build "$root/$app.yx" -o "$exe" >/dev/null ;;
      native) "$Y" build "$root/$app.yx" --native-debug-alloc -o "$exe" >/dev/null ;;
    esac
  done
  flags=()
  if [ "$backend" = native ]; then flags+=(--check-alloc); fi
  python3 tests/net_http.py "$tmp/server" "$tmp/client" "$root/public/index.html" "${flags[@]}" >"$tmp/out"
  diff -u tests/expected/http_loopback.out "$tmp/out"
done
echo "HTTP loopback checks passed ($backends)"
