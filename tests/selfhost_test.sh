#!/usr/bin/env bash
# Exercise the test runner with an existing stage installation.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
seed="$(realpath "${YERUX:-target/debug/yerux}")"
driver="$(realpath "${1:-target/selfhost/yerux-self}")"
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

"$seed" test "$tmp/cases" >"$tmp/rust.out"
"$driver" test --backend-c "$tmp/cases" >"$tmp/selfhost.out"
cmp "$tmp/rust.out" "$tmp/selfhost.out"
grep -Fxq 'test result: ok. 3 passed; 0 failed' "$tmp/selfhost.out"

(cd "$tmp/cases" && YERUX_SELFHOST="$driver" "$seed" --selfhost test --backend-c --filter 'suma ✓' --no-opt) >"$tmp/filtered"
grep -Fxq '  ok    suma ✓' "$tmp/filtered"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/filtered"
"$driver" test --backend-c "$tmp/cases/a cases.yx" --filter missing >"$tmp/empty"
grep -Fq 'no tests found' "$tmp/empty"

cat >"$tmp/fail.yx" <<'YX'
test "panic" { print("before panic"); assert(false) }
test "type error" { let wrong: Int = false }
test "still runs" { assert(true) }
YX
status=0
"$driver" test --backend-c "$tmp/fail.yx" >"$tmp/failed" 2>"$tmp/stderr" || status=$?
[[ "$status" == 1 ]]
grep -Fxq '        | before panic' "$tmp/failed"
grep -Fq 'assertion failed' "$tmp/failed"
grep -Fxq '  FAIL  type error' "$tmp/failed"
grep -Fxq '        does not compile' "$tmp/failed"
grep -Fxq '  ok    still runs' "$tmp/failed"
grep -Fxq 'test result: FAILED. 1 passed; 2 failed' "$tmp/failed"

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
REAL_TIMEOUT="$real_timeout" PATH="$tmp/bin:$PATH" "$driver" test --backend-c "$tmp/timeout.yx" >"$tmp/timed-out" || status=$?
[[ "$status" == 1 ]]
grep -Fxq '        exit code 124' "$tmp/timed-out"
grep -Fxq 'test result: FAILED. 0 passed; 1 failed' "$tmp/timed-out"

stages=$(dirname "$driver")
native=0
if [[ $(uname -sm) == 'Linux x86_64' && -x "$stages/lower" && -x "$stages/x64" &&
    -s "$stages/runtime/native-library.ast" ]]; then
  native=1
fi
if ((native)); then
  YERUX_CC="$tmp/no-cc" "$driver" test "$tmp/cases" --native >"$tmp/native"
  cmp "$tmp/rust.out" "$tmp/native"
  YERUX_SELFHOST="$driver" YERUX_CC="$tmp/no-cc" "$seed" test --selfhost --native \
    "$tmp/cases/a cases.yx" --filter second >"$tmp/native-filtered"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/native-filtered"
  printf '%s\n' 'test "native panic" { assert_eq(1, 2) }' >"$tmp/native-fail.yx"
  status=0
  YERUX_CC="$tmp/no-cc" "$driver" test "$tmp/native-fail.yx" --native >"$tmp/native-failure" || status=$?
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
  (cd "$project" && YERUX_SELFHOST="$driver" "$seed" test --selfhost --locked "$@")
}

status=0
locked_test --backend-c >"$tmp/missing-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'yerux.lock' "$tmp/missing-lock"
[[ ! -e "$project/yerux.lock" ]]
(cd "$project" && "$seed" lock)
cp "$project/yerux.lock" "$tmp/saved.lock"
(cd "$project" && "$seed" test --locked) >"$tmp/locked-rust"
locked_test --backend-c >"$tmp/locked"
cmp "$tmp/locked-rust" "$tmp/locked"
if ((native)); then
  locked_test --native --filter second >"$tmp/native-locked"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/native-locked"
fi
sed -i 's/1.0.0/2.0.0/' "$project/yerux.toml"
status=0
locked_test --backend-c >"$tmp/stale-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'yerux.lock' "$tmp/stale-lock"
cmp "$tmp/saved.lock" "$project/yerux.lock"
printf '%s\n' 'helper = "../elsewhere"' >>"$project/yerux.toml"
status=0
locked_test --backend-c >"$tmp/deps-lock" 2>&1 || status=$?
[[ "$status" == 1 ]]
grep -Fq 'realpath:' "$tmp/deps-lock"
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
(cd "$tmp/polls" && "$driver" test --backend-c) >"$tmp/polls.out"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/polls.out"

status=0
"$driver" test --filter >"$tmp/usage" || status=$?
[[ "$status" == 2 ]]
grep -Fq 'usage: yerux-self test' "$tmp/usage"
printf 'selfhost test: directory parity, filtering, failures, timeout and usage ok\n'
