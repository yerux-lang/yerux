#!/usr/bin/env bash
# Exercise the test runner of the native selfhost driver (the selfhost driver uses no external compiler).
#   tests/selfhost_test.sh [DRIVER]    output is compared with tests/selfhost/test_runner/*.golden
# a check that fails without a message of its own still says where
set -E
trap 'echo "FAIL line $LINENO: $BASH_COMMAND (exit $?)" >&2' ERR
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
driver="$(realpath "${1:-${YERUX:-target/selfhost-native/yerux-self}}")"
seed="$driver"
gold="$ROOT/tests/selfhost/test_runner"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/cases/.hidden"
cat >"$tmp/cases/a cases.yx" <<'YX'
import helper

fn main() { panic("tests must replace main") }

test "suma ✓" { assert_eq(helper.add(3, 4), 7) }
test "second" { assert_eq(helper.add(1, 0), 1) }
YX
cat >"$tmp/cases/helper.yx" <<'YX'
pub fn add(a: Int, b: Int) -> Int { return a + b }
YX
printf '%s\n' '// test "not a test"' >"$tmp/cases/comment.yx"
printf '%s\n' 'test "excluded" { panic("hidden directory") }' >"$tmp/cases/.hidden/test.yx"
printf '%s\n' 'test "last" { assert(true) }' >"$tmp/cases/z.yx"

"$driver" test "$tmp/cases" >"$tmp/selfhost.out"
sed "s|$tmp|TMP|g" "$tmp/selfhost.out" >"$tmp/selfhost.norm"
if [ "${UPDATE_GOLDEN:-0}" = 1 ]; then mkdir -p "$gold"; cp "$tmp/selfhost.norm" "$gold/cases.golden"; fi
cmp "$gold/cases.golden" "$tmp/selfhost.norm"
grep -Fxq 'test result: ok. 3 passed; 0 failed' "$tmp/selfhost.out"

(cd "$tmp/cases" && "$driver" test --filter 'suma ✓' --no-opt) >"$tmp/filtered"
grep -Fxq '  ok    suma ✓' "$tmp/filtered"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/filtered"
"$driver" test "$tmp/cases/a cases.yx" --filter missing >"$tmp/empty"
grep -Fq 'no tests found' "$tmp/empty"

cat >"$tmp/fail.yx" <<'YX'
test "panic" { print("before panic"); assert(false) }
test "type error" { let wrong: Int = false }
test "still runs" { assert(true) }
YX
status=0
"$driver" test "$tmp/fail.yx" >"$tmp/failed" 2>"$tmp/stderr" || status=$?
[[ "$status" == 1 ]]
grep -Fxq '        | before panic' "$tmp/failed"
grep -Fq 'assertion failed' "$tmp/failed"
grep -Fxq '  FAIL  type error' "$tmp/failed"
grep -Fxq '        does not compile' "$tmp/failed"
grep -Fxq '  ok    still runs' "$tmp/failed"
grep -Fxq 'test result: FAILED. 1 passed; 2 failed' "$tmp/failed"

# a file that does not compile is one failure with its cause, not one for each of its tests
cat >"$tmp/broken.yx" <<'YX'
fn wrong() -> Int { return "no" }
test "one" { assert(true) }
test "two" { assert(true) }
test "three" { assert(true) }
YX
status=0
"$driver" test "$tmp/broken.yx" >"$tmp/broken" 2>&1 || status=$?
[[ "$status" == 1 ]]
[[ $(grep -c '^error' "$tmp/broken") == 1 ]]
[[ $(grep -c 'FAIL' "$tmp/broken") == 2 ]]
grep -Fxq '  FAIL  the file does not compile: its test blocks were not run' "$tmp/broken"
grep -Fxq 'test result: FAILED. 0 passed; 1 failed' "$tmp/broken"

# so is a build directory without room, and the files after it are not tried; it takes a file system of its own
if unshare -Urm true 2>/dev/null; then
  mkdir "$tmp/full"
  status=0
  unshare -Urm sh -c 'mount -t tmpfs -o size=4k none "$1" && TMPDIR="$1" "$2" test "$3" "$4"' \
    sh "$tmp/full" "$driver" "$tmp/cases/z.yx" "$tmp/fail.yx" >"$tmp/no-room" 2>&1 || status=$?
  [[ "$status" == 1 ]]
  [[ $(grep -c 'not enough space to build the tests' "$tmp/no-room") == 1 ]]
  grep -Fxq 'test result: FAILED. 0 passed; 1 failed' "$tmp/no-room"
fi

# Exercise process cleanup with the real timeout program and a short deadline.
real_timeout="$(command -v timeout)"
mkdir "$tmp/bin"
cat >"$tmp/bin/timeout" <<'SH'
#!/bin/sh
[ "$1" = --kill-after=1s ] && [ "$2" = 30s ] || exit 125
exec "$REAL_TIMEOUT" --kill-after=1s 0.05s "$3"
SH
chmod +x "$tmp/bin/timeout"
printf '%s\n' 'test "never returns" { while true {} }' >"$tmp/timeout.yx"
status=0
REAL_TIMEOUT="$real_timeout" PATH="$tmp/bin:$PATH" "$driver" test "$tmp/timeout.yx" >"$tmp/timed-out" || status=$?
[[ "$status" == 1 ]]
limit='        exit code 124'
# on Windows the runner keeps the time itself instead of asking `timeout`
[[ $(uname -s) != MINGW* ]] || limit='        timed out after 30 seconds'
grep -Fxq "$limit" "$tmp/timed-out"
grep -Fxq 'test result: FAILED. 0 passed; 1 failed' "$tmp/timed-out"

native=1
if ((native)); then
  "$driver" test "$tmp/cases" --native >"$tmp/native"
  sed "s|$tmp|TMP|g" "$tmp/native" | cmp "$gold/cases.golden" -
  "$driver" test --native \
    "$tmp/cases/a cases.yx" --filter second >"$tmp/native-filtered"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/native-filtered"
  printf '%s\n' 'test "native panic" { assert_eq(1, 2) }' >"$tmp/native-fail.yx"
  status=0
  "$driver" test "$tmp/native-fail.yx" --native >"$tmp/native-failure" || status=$?
  [[ "$status" == 1 ]]
  grep -Fxq '        exit code 101' "$tmp/native-failure"
  grep -Fxq '        ! panic: assertion failed' "$tmp/native-failure"
  printf 'selfhost test: native parity and panic ok\n'
fi

project="$tmp/project"
mkdir -p "$project/src" "$project/tests/nested"
cat >"$project/yerux.toml" <<'TOML'
[package]
name = "runner"
version = "1.0.0"
[dependencies]
TOML
cp "$tmp/cases/helper.yx" "$project/src/"
cp "$tmp/cases/a cases.yx" "$project/tests/check.yx"
printf '%s\n' 'test "excluded" { assert(false) }' >"$project/tests/nested/bad.yx"
locked_test() {
  (cd "$project" && "$driver" test --locked "$@")
}

status=0
locked_test >"$tmp/missing-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'yerux.lock' "$tmp/missing-lock"
[[ ! -e "$project/yerux.lock" ]]
(cd "$project" && "$seed" lock)
cp "$project/yerux.lock" "$tmp/saved.lock"
locked_test >"$tmp/locked"
sed "s|$tmp|TMP|g" "$tmp/locked" >"$tmp/locked.norm"
if [ "${UPDATE_GOLDEN:-0}" = 1 ]; then cp "$tmp/locked.norm" "$gold/locked.golden"; fi
cmp "$gold/locked.golden" "$tmp/locked.norm"
if ((native)); then
  locked_test --native --filter second >"$tmp/native-locked"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/native-locked"
fi
sed -i 's/1.0.0/2.0.0/' "$project/yerux.toml"
status=0
locked_test >"$tmp/stale-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'yerux.lock' "$tmp/stale-lock"
cmp "$tmp/saved.lock" "$project/yerux.lock"
printf '%s\n' 'helper = "../elsewhere"' >>"$project/yerux.toml"
status=0
locked_test >"$tmp/deps-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
# the Windows build resolves the path itself and words the refusal otherwise: only the refusal is checked there
[[ $(uname -s) == MINGW* ]] || grep -Fq 'realpath:' "$tmp/deps-lock"
status=0
locked_test tests/check.yx >"$tmp/file-locked" 2>&1 || status=$?
[[ "$status" == 2 ]]
grep -Fq 'usage: yerux-self test' "$tmp/file-locked"
printf 'selfhost test: locked discovery, imports and immutable lockfile ok\n'

# friction 371: in a package, `tests/polls.yx` importing `polls` means `src/polls.yx`
mkdir -p "$tmp/polls/src" "$tmp/polls/tests"
printf '[package]\nname = "polls"\nversion = "0.1.0"\n' >"$tmp/polls/yerux.toml"
echo 'pub fn one() -> Int { return 1 }' >"$tmp/polls/src/polls.yx"
printf 'import polls\ntest "one" { assert_eq(polls.one(), 1) }\n' >"$tmp/polls/tests/polls.yx"
(cd "$tmp/polls" && "$driver" test) >"$tmp/polls.out"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/polls.out"

# Yawl imports typed.body while the synchronization prelude calls a parameter named body.
cat >"$tmp/polls/src/typed.yx" <<'YX'
pub fn body<T>(value: T) -> T { return move value }
YX
cat >"$tmp/polls/tests/typed.yx" <<'YX'
import typed
fn lock(m: view Mutex<Int>) {}
fn invoke(body: fn(Int) -> Int) -> Int { return body(42) }
test "local callback and qualified generic" {
  assert_eq(invoke(|x: Int| x), typed.body(42))
}
YX
(cd "$tmp/polls" && "$driver" test src tests) >"$tmp/typed.out"
grep -Fxq 'test result: ok. 2 passed; 0 failed' "$tmp/typed.out"

# The callback goes out of scope. An unqualified call inside another local call still needs a module.
cat >"$tmp/polls/tests/typed.yx" <<'YX'
import typed
fn invoke(body: fn(Int) -> Int) -> Int { return body(42) }
test "unqualified" {
  let apply = |x: Int| x
  assert_eq(apply(body(42)), 42)
}
YX
status=0
(cd "$tmp/polls" && "$driver" test tests/typed.yx) >"$tmp/unqualified" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'typed.yx:5:19' "$tmp/unqualified"
grep -Fq 'write `typed.body`' "$tmp/unqualified"

status=0
"$driver" test --filter >"$tmp/usage" 2>&1 || status=$?
[[ "$status" == 2 ]]
grep -Fq 'usage: yerux-self test' "$tmp/usage"
printf 'selfhost test: directory parity, filtering, failures, timeout and usage ok\n'
