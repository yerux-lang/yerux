#!/usr/bin/env bash
# examples/real/panel: its `yerux test` file on the native build (handler, middleware, tables, audit thread and one live
# loopback server), then `serve` itself: refused without secrets, and answering when it has them. The scripted tour's
# golden output is checked by tests/real_programs.sh. Prints "FAIL panel_app: ..." on failure. Only the PID this
# script started is signalled.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
Y="${Y:-${YERUX_BIN:-$ROOT/target/selfhost-native/yerux-self}}"
T="$(mktemp -d)"
SRV=""
trap '[ -n "$SRV" ] && kill "$SRV" 2>/dev/null; rm -rf "$T"' EXIT
fail() { echo "FAIL panel_app: $*"; exit 1; }
D=examples/real/panel

"$Y" test $D/tests.yx >"$T/t.out" 2>&1 || { tail -8 "$T/t.out"; fail "tests (C)"; }
"$Y" test $D/tests.yx --native >"$T/tn.out" 2>&1 || { tail -8 "$T/tn.out"; fail "tests (native)"; }
"$Y" build $D/main.yx -o "$T/panel" >"$T/b.out" 2>&1 || { cat "$T/b.out"; fail "build"; }

env -u PANEL_KEY -u PANEL_PASSWORD "$T/panel" serve 8099 >"$T/refused.out" 2>&1
[ $? = 2 ] || fail "serve without secrets must exit 2: $(cat "$T/refused.out")"
"$T/panel" serve nonsense >/dev/null 2>&1
[ $? = 2 ] || fail "usage error must exit 2"

port=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
PANEL_KEY=local-test-key-of-32-bytes-or-more PANEL_PASSWORD=local-test-password "$T/panel" serve "$port" >"$T/srv.out" 2>&1 &
SRV=$!
python3 -I - "$port" <<'PY' || { cat "$T/srv.out"; fail "live requests"; }
import http.client, sys, time

def ask(method, path, body=None, headers={}):
    for _ in range(100):
        try:
            c = http.client.HTTPConnection("127.0.0.1", int(sys.argv[1]), timeout=10)
            c.request(method, path, body, headers)
            r = c.getresponse()
            return r.status, r.getheader("Set-Cookie"), r.read().decode()
        except ConnectionRefusedError:
            time.sleep(0.05)
    raise SystemExit("the server did not listen")

form = {"Content-Type": "application/x-www-form-urlencoded"}
assert ask("GET", "/health")[0] == 200
status, cookie, body = ask("POST", "/login", "name=admin&password=local-test-password", form)
assert status == 200 and body.startswith("csrf="), (status, body)
session = {"Cookie": cookie.split(";")[0]}
posting = dict(form, **session)
posting["X-CSRF-Token"] = body[5:]
assert ask("POST", "/notes", "title=live", posting)[0] == 201
assert ask("GET", "/notes", headers=session)[2] == "1 live\n"
PY
kill "$SRV" 2>/dev/null; wait "$SRV" 2>/dev/null; SRV=""
echo "panel_app: ok"
