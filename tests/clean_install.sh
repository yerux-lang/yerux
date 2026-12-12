#!/usr/bin/env bash
# Clean machine: install the selfhost archive and use it with no Rust and no C compiler.
#   - the archive is packed from a selfhost build (YERUX_SELFHOST_DIR, default target/selfhost-native);
#   - from the install on, everything runs under `env -i` with an empty HOME and a PATH that holds a few
#     coreutils plus shims for cargo, rustc, cc and friends; a shim records the call and aborts, and the
#     script fails if any shim ran;
#   - `yerux new`, `build`, `run` and `test` of a hello project and of one that serves and requests over
#     std.http on loopback.
# x86-64 Linux only (the selfhost release is). Builds nothing with Rust.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
export LC_ALL=C
if [[ $(uname -sm) != 'Linux x86_64' ]]; then echo "clean_install: skipped (not an x86-64 Linux host)"; exit 0; fi
failures=0
fail() { echo "clean_install: $*" >&2; failures=$((failures + 1)); }

selfhost=${YERUX_SELFHOST_DIR:-$ROOT/target/selfhost-native}
[[ -x $selfhost/yerux-self ]] || { echo "clean_install: no $selfhost/yerux-self (run selfhost/bootstrap-native.sh or set YERUX_SELFHOST_DIR)" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf -- "${work:?}"' EXIT
version=$(cat VERSION)
name=yerux-self-$version-linux-x86_64

# ---- pack the archive (this side may use anything; it is the release machine) ----
YERUX_RELEASE_SELFHOST_DIR=$selfhost bash scripts/release.sh "$work/dist" >"$work/pack.log" 2>&1 \
  || { cat "$work/pack.log" >&2; echo "clean_install: scripts/release.sh failed" >&2; exit 1; }
[[ -f $work/dist/$name.tar.gz ]] || { echo "clean_install: missing $work/dist/$name.tar.gz" >&2; exit 1; }

# ---- the clean machine ----
tools=$work/tools shims=$work/shims home=$work/home log=$work/violations
mkdir -p "$tools" "$shims" "$home"
for t in awk cat chmod cp cut curl date dirname env find flock git grep gzip head id ln ls mkdir mktemp mv pwd readlink realpath rm sed sh sha256sum sleep sort tail tar tee test timeout touch tr uname wc; do
  p=$(type -P "$t") || continue
  ln -s "$p" "$tools/$t"
done
for s in cargo rustc rustup rustfmt cargo-clippy clippy-driver cc gcc g++ c++ c99 clang clang++ tcc ld ld.lld ld.gold lld as ar make cmake pkg-config; do
  printf '#!/bin/sh\necho "%s $*" >> "%s"\necho "clean_install: forbidden tool run: %s $*" >&2\nexit 97\n' "$s" "$log" "$s" >"$shims/$s"
  chmod 755 "$shims/$s"
done
: >"$log"
chmod 755 "$tools" "$shims"

# run a command on the clean machine, in the directory $1
clean() {
  local dir=$1
  shift
  (cd "$dir" && env -i HOME="$home" PATH="$shims:$tools" LC_ALL=C TMPDIR="$work/tmp" \
    CC="$shims/cc" YERUX_CC="$shims/cc" CARGO="$shims/cargo" RUSTC="$shims/rustc" "$@")
}
mkdir -p "$work/tmp" "$work/proj"

# the shims must bite: a call is refused and recorded (then forget it)
clean "$work" cc -c x.c >/dev/null 2>&1; rc=$?
[[ $rc -eq 97 && -s $log ]] || fail 'the cc shim does not abort and record'
: >"$log"

# a local mirror of the release download server; install.sh then runs as `sh install.sh` does for a user
mirror=$work/releases
mkdir -p "$mirror/latest/download" "$mirror/download/v$version"
cp "$work/dist/VERSION" "$mirror/latest/download/"
ln -s "$work/dist/$name.tar.gz" "$work/dist/$name.tar.gz.sha256" "$mirror/download/v$version/"
clean "$work" env YERUX_RELEASE_BASE_URL="file://$mirror" /bin/sh "$ROOT/install.sh" >"$work/install.log" 2>&1 \
  || { cat "$work/install.log" >&2; fail 'install.sh'; }
y=$home/.local/bin/yerux
[[ -x $y ]] || fail "yerux not installed at $y"
[[ $(clean "$work" "$y" --version 2>&1) == "yerux $version" ]] || fail 'yerux --version'
if grep -qiE 'cargo|rustc' "$work/install.log"; then fail 'the installer mentions cargo or rustc'; fi

# ---- 1. hello ----
clean "$work/proj" "$y" new hello >"$work/new.log" 2>&1 || { cat "$work/new.log" >&2; fail 'yerux new hello'; }
hello=$work/proj/hello
[[ -f $hello/yerux.toml && -f $hello/src/main.yx ]] || fail 'yerux new did not create the project'
mkdir -p "$hello/tests"
cat >"$hello/tests/hello.yx" <<'YX'
test "arithmetic still works" {
  assert(1 + 1 == 2)
}
YX
clean "$hello" "$y" build >"$work/hello-build.log" 2>&1 || { cat "$work/hello-build.log" >&2; fail 'hello: build'; }
ls "$hello"/target/hello >/dev/null 2>&1 || fail 'hello: build left no executable at target/hello'
clean "$hello" "$y" run >"$work/hello-run.log" 2>&1 || { cat "$work/hello-run.log" >&2; fail 'hello: run'; }
[[ -s $work/hello-run.log ]] || fail 'hello: run printed nothing'
clean "$hello" "$hello/target/hello" >"$work/hello-bin.log" 2>&1 || fail 'hello: the built executable fails'
cmp -s "$work/hello-run.log" "$work/hello-bin.log" || fail 'hello: run and the built executable print differently'
clean "$hello" "$y" test >"$work/hello-test.log" 2>&1 || { cat "$work/hello-test.log" >&2; fail 'hello: test'; }
grep -q '1 passed; 0 failed' "$work/hello-test.log" || { cat "$work/hello-test.log" >&2; fail 'hello: test did not report 1 passed'; }

# ---- 2. std.http: a server and a client on loopback in one program ----
clean "$work/proj" "$y" new webapp >"$work/new2.log" 2>&1 || { cat "$work/new2.log" >&2; fail 'yerux new webapp'; }
web=$work/proj/webapp
cat >"$web/src/main.yx" <<'YX'
import std.http
import std.http.server
import std.net

struct App {}

impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    if req.path == "/hello" { return server.text(200, "hello over http") }
    return server.text(404, "not found")
  }
}

fn client(port: Int, stop: server.Stop) -> String {
  let addr = net.address("127.0.0.1", port).unwrap()
  var out = String.new()
  match http.get(addr, "127.0.0.1", "/hello", List<(String, String)>.new()) {
    Ok(r) => { out = "{r.status} {r.body}" }
    Err(e) => { out = "request failed" }
  }
  stop.request()
  return out
}

fn main() {
  let l = net.listen(net.address("127.0.0.1", 0).unwrap()).unwrap()
  let port = net.listener_local_addr(l).unwrap().port
  let stop = server.stop_handle()
  var cfg = server.config()
  cfg.workers = 2
  var answer = String.new()
  scope {
    let s = stop.share()
    let h = spawn move || client(port, move s)
    let app = Shared.new(App {})
    let summary = server.serve(l, move app, cfg, stop)
    match h.join() {
      Ok(r) => { answer = move r }
      Err(e) => { answer = "client thread failed" }
    }
  }
  print(answer)
}
YX
mkdir -p "$web/tests"
cat >"$web/tests/web.yx" <<'YX'
import std.http.server

struct App {}

impl server.Handler for App {
  fn handle(view self, req: view server.Request) -> server.Response {
    return server.text(200, "pong")
  }
}

test "the handler answers through the test client" {
  let c = server.test_client(App {})
  let r = c.request("GET /ping HTTP/1.1\r\nHost: x\r\n\r\n").unwrap()
  assert_eq(r.status, 200)
  assert_eq(r.body, "pong")
}
YX
clean "$web" "$y" build >"$work/web-build.log" 2>&1 || { cat "$work/web-build.log" >&2; fail 'webapp: build'; }
out=$(clean "$web" "$y" run 2>"$work/web-run.err") || { cat "$work/web-run.err" >&2; fail 'webapp: run'; }
[[ $out == '200 hello over http' ]] || fail "webapp: run printed '$out', expected '200 hello over http'"
out=$(clean "$web" "$web/target/webapp" 2>/dev/null) || fail 'webapp: the built executable fails'
[[ $out == '200 hello over http' ]] || fail "webapp: executable printed '$out'"
clean "$web" "$y" test >"$work/web-test.log" 2>&1 || { cat "$work/web-test.log" >&2; fail 'webapp: test'; }
grep -q '1 passed; 0 failed' "$work/web-test.log" || { cat "$work/web-test.log" >&2; fail 'webapp: test did not report 1 passed'; }

# ---- nothing forbidden ran ----
if [[ -s $log ]]; then
  echo "clean_install: the clean machine ran forbidden tools:" >&2
  sort "$log" | uniq -c >&2
  failures=$((failures + 1))
fi
if ((failures)); then echo "clean_install: $failures failure(s)" >&2; exit 1; fi
echo "clean_install: ok (hello and std.http projects, no cargo/rustc/cc)"
