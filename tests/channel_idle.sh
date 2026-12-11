#!/usr/bin/env bash
# Waiting must not burn CPU (FRICTION 402). Each program waits for a few seconds with many threads;
# spinning would use tens of CPU seconds. sync_idle also does about a second of real work under a lock.
set -euo pipefail
cd "$(dirname "$0")/.."
y="${YERUX_BIN:-target/selfhost-native/yerux-self}"
[[ -x $y ]] || { echo "no yerux binary at $y: run selfhost/bootstrap-native.sh target/selfhost-native or set YERUX_BIN"; exit 2; }
tmp="$(mktemp -d /tmp/yerux_idle.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
for case in "channel_idle 0.5" "sync_idle 4.0" "websocket_idle 0.5"; do
  read -r name limit <<<"$case"
  for flags in "" "--native"; do
    "$y" build "tests/$name.yx" $flags -o "$tmp/idle" >/dev/null
    TIMEFORMAT='%U %S'
    { time timeout 60 "$tmp/idle" >"$tmp/out"; } 2>"$tmp/cpu"
    read -r user sys <"$tmp/cpu"
    cmp -s "$tmp/out" "tests/expected/$name.out" || { echo "FAIL $name ${flags:-c}: wrong output"; cat "$tmp/out"; exit 1; }
    awk -v u="${user/,/.}" -v s="${sys/,/.}" -v limit="$limit" 'BEGIN { exit !(u + s < limit) }' ||
      { echo "FAIL $name ${flags:-c}: ${user}s user ${sys}s sys while waiting"; exit 1; }
    echo "ok $name ${flags:-c}: ${user}s user ${sys}s sys"
  done
done
