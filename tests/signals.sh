#!/usr/bin/env bash
# std.signal from outside the process: a server stops in order on SIGTERM and SIGINT (the request under way is
# answered), and a second signal ends one that is slow to stop.
cd "$(dirname "$0")/.." || exit 2
Y="$PWD/${YERUX:-${YERUX_BIN:-target/selfhost-native/yerux-self}}"
T=$(mktemp -d); P=""
trap '[ -n "$P" ] && kill -KILL "$P" 2>/dev/null; rm -rf "$T"' EXIT
command -v curl >/dev/null || { echo "signals: SKIP (no curl)"; exit 0; }
"$Y" build tests/signals/server.yx -o "$T/server" >"$T/build" 2>&1 || { echo "FAIL building the server"; cat "$T/build"; exit 1; }
fail=0
note() { echo "FAIL $*"; fail=1; }

# until `$1` shows up in the server's output
await() {
  for _ in $(seq 200); do grep -q "$1" "$T/out" && return 0; sleep 0.05; done
  note "the server never said '$1'"; return 1
}
start() {
  : >"$T/out"
  "$T/server" "$1" >"$T/out" 2>&1 & P=$!
  await '^port ' || return 1
  URL="http://127.0.0.1:$(sed -n 's/^port //p' "$T/out")"
}
# the exit status of the server, 999 when it is still there after 10 s
ended() {
  for _ in $(seq 200); do
    kill -0 "$P" 2>/dev/null || { wait "$P"; STATUS=$?; P=""; return 0; }
    sleep 0.05
  done
  kill -KILL "$P"; wait "$P" 2>/dev/null; P=""; STATUS=999
}

# idle server (a background job of a script has SIGINT ignored: it is held and read all the same)
for sig in TERM INT; do
  start 0 || continue
  kill -$sig "$P"; ended
  [ $STATUS = 0 ] && grep -q '^stopped after 0 request' "$T/out" || note "idle server, SIG$sig: status $STATUS"
done

# the request under way is answered before serve returns
if start 700; then
  curl -s -m 10 "$URL/slow" >"$T/body" & C=$!
  await '^working' && kill -TERM "$P"
  wait $C || note "curl failed while the server was stopping"
  ended
  [ "$(cat "$T/body")" = done ] || note "the request under way got '$(cat "$T/body")'"
  [ $STATUS = 0 ] && grep -q '^stopped after 1 request' "$T/out" || note "busy server: status $STATUS"
fi

# a second signal does not wait for the handler
if start 60000; then
  curl -s -m 20 "$URL/slow" >/dev/null 2>&1 & C=$!
  await '^working' && kill -TERM "$P"
  sleep 0.5
  kill -0 "$P" 2>/dev/null || note "the first signal ended a server with a request under way"
  kill -TERM "$P"; ended
  [ $STATUS = 143 ] || note "second SIGTERM: status $STATUS, expected 143"
  wait $C 2>/dev/null
fi

# what std.process runs gets the two signals unblocked, detached programs too (bits 1 and 14 of the mask)
if "$Y" build tests/signals/detached.yx -o "$T/detached" >"$T/build" 2>&1; then
  (cd "$T" && ./detached) >"$T/masks" 2>&1
  [ "$(grep -cE '^SigBlk:[[:space:]]+0{16}$' "$T/masks")" = 2 ] || note "signals held by a started program: $(cat "$T/masks")"
else
  note "building the detached program"; cat "$T/build"
fi

# where the signals are not supported the server still builds, with the variant that answers an error
for target in windows macos-arm64 macos-x86_64; do
  "$Y" build tests/signals/server.yx --target $target -o "$T/$target" >"$T/build" 2>&1 || { note "building for $target"; cat "$T/build"; }
done

[ $fail = 0 ] && echo "signals: ok"
exit $fail
