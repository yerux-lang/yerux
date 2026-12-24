#!/usr/bin/env bash
# `yerux run -e CODE`: an expression prints its value, anything else is the body of `main`.
cd "$(dirname "$0")/.." || exit 2
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0

# expect <status> <stdout> <arguments after run...>
expect() {
  local status=$1 want=$2 got rc; shift 2
  got=$("$Y" run "$@" 2>"$T/err"); rc=$?
  if [ "$rc" != "$status" ] || [ "$got" != "$want" ]; then
    printf 'FAIL run %s: status %s, want %s; stdout [%s], want [%s]; stderr: %s\n' "$*" "$rc" "$status" "$got" "$want" "$(head -5 "$T/err")"
    fails=$((fails+1))
  fi
}

expect 0 42 -e '6 * 7'
expect 0 abc -e 'String.from("abc")'
expect 0 big -e 'if 3 > 2 { "big" } else { "small" }'
expect 0 hi -e 'print("hi")'
expect 0 3 -e 'let a = 1
let b = 2
print(a + b)'
expect 0 3 -e 'let a = 1; print(a + 2)'
expect 0 '' -e 'let unused = 1'
expect 0 '' -e ''
expect 0 3 -e 'import std.math
math.abs(-3)'
expect 0 3 -e 'import std.math; math.abs(-3)'
expect 0 7 -e 'fn seven() -> Int { return 7 }
fn main() { print(seven()) }'
expect 0 9 -e '9 // a trailing comment'
expect 0 9 --release -e '9'
expect 0 --help -e 'import std.env
print(env.arg(1).unwrap())' -- --help
expect 0 -5 -e '-5'
expect 3 '' -e 'import std.env
env.exit(3)'
expect 2 '' -e
expect 2 '' -e '1' extra.yx
expect 1 '' -e '1 + "a"'

# the line of an error is the line of CODE
"$Y" run -e 'let a = 1
let b: String = a' >/dev/null 2>"$T/err"
grep -q 'eval.yx:2:' "$T/err" || { echo "FAIL the error is not on line 2: $(cat "$T/err")"; fails=$((fails+1)); }
# nothing is left in the temporary directory
mkdir "$T/tmp"; TMPDIR="$T/tmp" "$Y" run -e '1' >/dev/null 2>&1
[ -z "$(ls -A "$T/tmp")" ] || { echo "FAIL temporary files left: $(ls -A "$T/tmp")"; fails=$((fails+1)); }
"$Y" run --help | grep -q 'run -e CODE' || { echo "FAIL run --help does not mention -e"; fails=$((fails+1)); }

echo "run -e checks: failures $fails"
[ "$fails" = 0 ]
