#!/usr/bin/env bash
# Use a prepared selfhost installation. All package sources are local.
set -euo pipefail
cd "$(dirname "$0")/.."
seed="$(realpath "${YERUX:-target/debug/yerux}")"
driver="$(realpath "${1:-target/selfhost/yerux-self}")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

package() {
  mkdir -p "$tmp/$1/src"
  printf '[package]\nname = "%s"\nversion = "1.0.0"\n[dependencies]\n' "$1" > "$tmp/$1/yerux.toml"
}

package engine
package left
package right
package app
printf 'engine = { git = "../engine", version = "^1" }\n' >> "$tmp/left/yerux.toml"
printf 'left = "../left"\nright = { path = "../right", version = "=1.0.0" }\n' >> "$tmp/app/yerux.toml"

cat > "$tmp/engine/src/lib.yx" <<'YX'
import util

pub fn amount() -> Int {
  var values = Map<String, Int>.new()
  values.insert(String.from("unit"), util.amount())
  return values.get("unit")
}
YX
printf '%s\n' 'pub fn amount() -> Int { return 10 }' > "$tmp/engine/src/util.yx"
printf '%s\n' 'pub fn extra() -> Int { return 20 }' > "$tmp/engine/src/extra.yx"
git -C "$tmp/engine" init -q
git -C "$tmp/engine" add .
git -C "$tmp/engine" -c user.name=Test -c user.email=test@example.test commit -qm package
git -C "$tmp/engine" tag v1.0.0

cat > "$tmp/left/src/lib.yx" <<'YX'
import engine as backend
import engine.extra as more
import engine.lib as same
import util

pub fn amount() -> Int {
  assert_eq(backend.amount(), same.amount())
  return backend.amount() + more.extra() + util.amount()
}
pub fn crash() { panic("package panic") }
fn hidden() -> Int { return 0 }
YX
printf '%s\n' 'pub fn amount() -> Int { return 2 }' > "$tmp/left/src/util.yx"
printf '%s\n' 'pub fn amount() -> Int { return 999 }' > "$tmp/left/src/right.yx"

cat > "$tmp/right/src/right.yx" <<'YX'
import util
pub fn amount() -> Int { return util.amount() }
YX
printf '%s\n' 'pub fn amount() -> Int { return 4 }' > "$tmp/right/src/util.yx"
printf '%s\n' 'pub fn amount() -> Int { return 8 }' > "$tmp/app/src/util.yx"
printf '%s\n' 'pub fn amount() -> Int { return 999 }' > "$tmp/app/src/left.yx"
cat > "$tmp/app/src/main.yx" <<'YX'
import left
import right
import util
import std.env
import std.io

fn main() {
  print(left.amount() + right.amount() + util.amount())
  let args = env.args()
  print(args.at(1))
  let input = io.read_line()
  match input {
    Ok(read) => {
      match read {
        Some(line) => { print(line.trim()) }
        None => { env.exit(1) }
      }
    }
    _ => { env.exit(1) }
  }
  env.exit(7)
}
YX

reject() {
  local expected=$1
  shift
  if "$@" > "$tmp/out" 2> "$tmp/err"; then
    printf 'unexpected success\n' >&2
    exit 1
  fi
  grep -Fq "$expected" "$tmp/err" || { cat "$tmp/err" >&2; exit 1; }
}

cd "$tmp/app"
reject 'cannot read yerux.lock' "$driver" check --locked
[[ ! -e yerux.lock ]]
"$driver" check yerux.toml | grep -Fx 'ok: no type or ownership errors'
cp yerux.lock "$tmp/selfhost.lock"
"$seed" lock --update
cmp yerux.lock "$tmp/selfhost.lock"
"$driver" build --backend-c --locked
test -x target/app
"$driver" build --backend-c "$tmp/app" --locked -o "$tmp/explicit"
test -x "$tmp/explicit"
"$driver" check src/main.yx --locked | grep -Fx 'ok: no type or ownership errors'

expected=0
actual=0
printf 'from stdin\n' | "$seed" run src/main.yx -- 'argument with spaces' > "$tmp/rust" || expected=$?
printf 'from stdin\n' | YERUX_SELFHOST="$driver" "$seed" --selfhost run --backend-c --locked -- 'argument with spaces' > "$tmp/self" || actual=$?
[[ "$actual" == 7 && "$actual" == "$expected" ]]
cmp "$tmp/rust" "$tmp/self"
printf '44\nargument with spaces\nfrom stdin\n' > "$tmp/golden"
cmp "$tmp/golden" "$tmp/self"
cmp yerux.lock "$tmp/selfhost.lock"

# The test runner resolves the same graph for project discovery and explicit files.
mkdir tests
cat > tests/dependencies.yx <<'YX'
import left
import right
import util
test "package graph" { assert_eq(left.amount() + right.amount() + util.amount(), 44) }
YX
"$seed" test --locked > "$tmp/rust-tests"
"$driver" test --backend-c --locked > "$tmp/self-tests"
cmp "$tmp/rust-tests" "$tmp/self-tests"
rm yerux.lock
"$driver" test --backend-c > "$tmp/self-unlocked-tests"
cmp "$tmp/rust-tests" "$tmp/self-unlocked-tests"
cmp yerux.lock "$tmp/selfhost.lock"
"$driver" test --backend-c tests/dependencies.yx --filter 'package graph' > "$tmp/explicit-tests"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/explicit-tests"

# Each package imports only the dependencies it declares.
printf '%s\n' 'import engine' 'fn main() { print(engine.amount()) }' > src/transitive.yx
reject 'resolving engine' "$driver" check src/transitive.yx
printf '%s\n' 'import left' 'fn main() { print(left.hidden()) }' > src/private.yx
reject "'hidden' is private in module 'left'" "$driver" check src/private.yx
printf '%s\n' 'import second' 'fn main() {}' > src/first.yx
printf '%s\n' 'import first' > src/second.yx
reject 'import cycle: app:src/first.yx -> app:src/second.yx -> app:src/first.yx' "$driver" check src/first.yx
printf '%s\n' 'import left' 'fn main() { left.crash() }' > src/crash.yx
code=0
YERUX_SELFHOST="$driver" "$seed" --selfhost run --backend-c src/crash.yx > "$tmp/out" 2> "$tmp/err" || code=$?
[[ "$code" == 101 ]]
grep -Fxq 'panic: package panic' "$tmp/err"
grep -Fq "$tmp/left/src/lib.yx:" "$tmp/err" || { cat "$tmp/err" >&2; exit 1; }
sed -i 's/=1.0.0/=2.0.0/' yerux.toml
reject 'does not satisfy' "$driver" build --backend-c --locked
cmp yerux.lock "$tmp/selfhost.lock"
printf 'selfhost project: module scope, build/check/run parity and locked failures ok\n'
