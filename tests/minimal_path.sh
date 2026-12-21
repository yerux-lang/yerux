#!/usr/bin/env bash
# Run a project using only the signed seed and system tools; verify create, run, build, test, format and docs with a path dependency.
# external compiler/system compiler) a project is created, run, built, tested, formatted and documented, including one with a path dependency
# (its package lock is taken by the driver itself, not by flock).
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
ROOT="$PWD"; source tests/native_bin.sh
Y=$(native_bin) || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
mkdir -p "$tmp/bin" "$tmp/home"
for t in mkdir mktemp mv rm cp uname env realpath timeout git; do
  p=$(type -P "$t") && ln -s "$p" "$tmp/bin/$t"
done
for banned in flock find pwd test; do
  [[ -e $tmp/bin/$banned ]] && { echo "minimal_path: $banned is on the test PATH" >&2; exit 1; }
done
failures=0
fail() { echo "minimal_path: $*" >&2; failures=$((failures + 1)); }
run() { env -i HOME="$tmp/home" PATH="$tmp/bin" "$Y" "$@"; }

cd "$tmp/home" || exit 1
run new hello >/dev/null 2>"$tmp/err" || fail "new: $(cat "$tmp/err")"
cd hello || exit 1
[[ $(run run 2>&1) == 'Hello from Yerux!' ]] || fail "run in a project without dependencies"
run build -o hello >/dev/null 2>"$tmp/err" && [[ $(./hello) == 'Hello from Yerux!' ]] || fail "build: $(cat "$tmp/err")"
printf 'test "one" { assert_eq(1, 1) }\n' > tests/one.yx
run test 2>&1 | grep -q '1 passed; 0 failed' || fail "test"
run fmt --check . >/dev/null 2>"$tmp/err" || fail "fmt --check: $(cat "$tmp/err")"
run doc >/dev/null 2>"$tmp/err" || fail "doc: $(cat "$tmp/err")"
out=$(run doctor 2>&1); rc=$?
[[ $rc == 0 ]] || fail "doctor exits $rc"
for word in flock find pwd; do
  [[ $out == *"$word"* ]] && fail "doctor names $word"
done

# a project with a path dependency takes the package lock without flock
cd "$tmp/home" && run new lib >/dev/null 2>&1 && run new app >/dev/null 2>&1 || fail "new lib/app"
cat > lib/src/lib.yx <<'Y'
pub fn answer() -> Int { return 42 }
Y
cat > app/yerux.toml <<'T'
[package]
name = "app"
version = "0.1.0"

[dependencies]
lib = { path = "../lib" }
T
cat > app/src/main.yx <<'Y'
import lib

fn main() { print("{lib.answer()}") }
Y
cd app && [[ $(run run 2>&1) == 42 ]] || fail "run with a path dependency: $(run run 2>&1 | head -3)"
[[ -f .yerux/resolve.lock ]] || fail "the package lock file was not created"
if [[ $failures == 0 ]]; then echo "minimal_path: ok (no pwd, test, find, flock)"; else exit 1; fi
