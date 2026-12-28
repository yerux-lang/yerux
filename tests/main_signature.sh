#!/usr/bin/env bash
# `main` takes no parameters and returns nothing, and `build` must enforce it like `check` does. A `main` that
# returned a Result used to build into a program that crashed; the other declaration rules below were skipped the
# same way, because the native lowering took the whole program for library code.
set -u
cd "$(dirname "$0")/.."
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
cases=0
note() { echo "$1"; fails=$((fails+1)); }

# name, expected first line of the diagnostics, source
rejected() {
  cases=$((cases+1))
  printf '%s\n' "$3" >"$T/$1.yx"
  local flags
  local targets=("" "--direct" "--target aarch64" "--target windows")
  # the Windows build of the compiler has no AArch64 backend
  [[ $(uname -s) != MINGW* ]] || targets=("" "--direct" "--target windows")
  for flags in "${targets[@]}"; do
    rm -f "$T/$1.bin"
    # shellcheck disable=SC2086
    "$Y" build $flags "$T/$1.yx" -o "$T/$1.bin" >/dev/null 2>"$T/err"
    local status=$?
    [ "$status" = 1 ] || note "FAIL $1 [$flags]: exit $status, expected 1"
    [ ! -e "$T/$1.bin" ] || note "FAIL $1 [$flags]: an executable was written"
    grep -qF -- "$2" "$T/err" || note "FAIL $1 [$flags]: missing '$2'"
  done
}

m='`main` takes no parameters and returns nothing'
rejected result_int 'error: '"$m" 'fn main() -> Result<Int, String> { return Ok(0) }'
rejected result_err 'error: '"$m" 'fn main() -> Result<Int, Int> { return Err(3) }'
rejected option 'error: '"$m" 'fn main() -> Option<Int> { return Some(1) }'
rejected struct 'error: '"$m" 'struct P { x: Int }
fn main() -> P { return P { x: 1 } }'
rejected int 'error: '"$m" 'fn main() -> Int { return 7 }'
rejected text 'error: '"$m" 'fn main() -> String { return String.from("a") }'
rejected parameter 'error: '"$m" 'fn main(x: Int) {}'
rejected generic '`main` cannot be generic' 'fn main<T>() {}'
rejected infinite 'struct N contains itself' 'struct N { next: N }
fn main() {}'
rejected copy '`Copy` cannot be derived or implemented by hand' 'struct P { x: Int }
impl Copy for P {}
fn main() {}'
rejected twice 'T is already implemented for P' 'struct P { x: Int }
trait T { fn a(view self) -> Int }
impl T for P { fn a(view self) -> Int { return 1 } }
impl T for P { fn a(view self) -> Int { return 2 } }
fn main() {}'

# the `= help:` line names the way out
printf 'fn main() -> Result<Int, String> { return Ok(0) }\n' >"$T/help.yx"
"$Y" build "$T/help.yx" -o "$T/help" >/dev/null 2>"$T/err"
grep -qF '= help: keep `fn main()` and handle the value in it' "$T/err" || note "FAIL help line"

# what the help suggests works, with both backends
cat >"$T/ok.yx" <<'PROGRAM'
import std.env
import std.io
fn run(fail: Bool) -> Result<Int, String> {
  if fail { return Err(String.from("boom")) }
  return Ok(7)
}
fn main() {
  match run(env.args().len() > 1) {
    Ok(code) => { env.exit(code) }
    Err(e) => { io.eprintln("{e}") env.exit(1) }
  }
}
PROGRAM
for flags in "" "--direct"; do
  cases=$((cases+1))
  # shellcheck disable=SC2086
  "$Y" build $flags "$T/ok.yx" -o "$T/ok" >/dev/null 2>"$T/err" || note "FAIL ok [$flags]: $(head -n 3 "$T/err")"
  "$T/ok"; [ $? = 7 ] || note "FAIL ok [$flags]: Ok(7) should exit 7"
  "$T/ok" x 2>"$T/err"; status=$?
  [ "$status" = 1 ] && [ "$(cat "$T/err")" = boom ] || note "FAIL ok [$flags]: Err should print and exit 1"
done

echo "main_signature: $cases cases, $fails failures"
[ "$fails" = 0 ]
