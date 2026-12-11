#!/usr/bin/env bash
# Waiting on a channel must not burn CPU (FRICTION 402). tests/channel_idle.yx waits about three
# seconds with nine threads; spinning receivers would use tens of CPU seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
y="${YERUX_BIN:-target/release/yerux}"
[[ -x $y ]] || cargo build --release
tmp="$(mktemp -d /tmp/yerux_idle.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
want=$'499500\n10\ntrue'
for flags in "" "--native"; do
  "$y" build tests/channel_idle.yx $flags -o "$tmp/idle" >/dev/null
  TIMEFORMAT='%U %S'
  { time timeout 30 "$tmp/idle" >"$tmp/out"; } 2>"$tmp/cpu"
  read -r user sys <"$tmp/cpu"
  [[ $(<"$tmp/out") == "$want" ]] || { echo "FAIL ${flags:-c}: wrong output"; cat "$tmp/out"; exit 1; }
  awk -v u="${user/,/.}" -v s="${sys/,/.}" 'BEGIN { exit !(u + s < 0.5) }' ||
    { echo "FAIL ${flags:-c}: ${user}s user ${sys}s sys while waiting"; exit 1; }
  echo "ok ${flags:-c}: ${user}s user ${sys}s sys"
done
