#!/usr/bin/env bash
# Build only the package companion, using an already installed compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
seed="$(realpath "${YERUX:-target/debug/yerux}")"
driver="$(realpath "${1:-target/selfhost/yerux-self}")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

"$driver" build selfhost/package_tool.yx -o "$tmp/package-tool"
mkdir "$tmp/project"
cd "$tmp/project"
cat > yerux.toml <<'TOML'
# Package metadata
[package] # comment
name = "sandbox"
version = "v1.2.3-rc.1+meta.09"

[dependencies]
TOML
"$seed" lock
"$tmp/package-tool" render-lock > "$tmp/rendered"
cmp yerux.lock "$tmp/rendered"
"$tmp/package-tool" check-lock
mkdir tests
printf '%s\n' 'test "independent lock check" { assert(true) }' > tests/sample.yx
YERUX_SELFHOST_PACKAGE_TOOL="$tmp/package-tool" "$driver" test --locked > "$tmp/run"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/run"
cmp yerux.lock "$tmp/rendered"

reject() {
  if "$tmp/package-tool" "$1" > "$tmp/out" 2> "$tmp/error"; then
    printf 'package companion unexpectedly accepted input for %s\n' "$1" >&2
    exit 1
  fi
  grep -Fq -- "$2" "$tmp/error"
  [[ ! -s "$tmp/out" ]]
}
for version in '1.2.3-rc.01' '01.2.3' '1.2.3+' '1.2.3-rc..1' '1.2.3-bëta' '18446744073709551616.0.0'; do
  printf '[package]\nname = "sandbox"\nversion = "%s"\n' "$version" > yerux.toml
  reject render-lock 'missing or invalid package version'
done
printf '[package]\nname = "sandbox"\nversion = "18446744073709551615.0.0-999999999999999999999999999"\n' > yerux.toml
"$seed" lock
"$tmp/package-tool" render-lock > "$tmp/rendered"
cmp yerux.lock "$tmp/rendered"
sed -i 's/^format = 1$/format = 2/' yerux.lock
reject check-lock 'unsupported yerux.lock format'
cp "$tmp/rendered" yerux.lock
sed -i 's/^dependencies = \[\]$/dependencies = "[]"/' yerux.lock
reject check-lock 'expected empty dependencies'
cp "$tmp/rendered" yerux.lock
printf '\n[extra]\n' >> yerux.lock
reject check-lock 'unsupported field'
cp "$tmp/rendered" yerux.lock
sed -i 's/18446744073709551615.0.0/3.0.0/' yerux.toml
reject check-lock 'stale yerux.lock'
cmp yerux.lock "$tmp/rendered"
printf '\n[dependencies]\nhelper = "../elsewhere"\n' >> yerux.toml
reject render-lock 'realpath:'
rm yerux.lock
sed -i '/^\[dependencies\]/,$d' yerux.toml
reject check-lock 'cannot read yerux.lock'
[[ ! -e yerux.lock ]]

# A transitive path graph with a shared dependency, punctuation in a path,
# and constraints from two manifests.
mkdir "../leaf,# path" ../middle
printf '[package]\nname = "leaf"\nversion = "1.2.0"\n' > '../leaf,# path/yerux.toml'
cat > ../middle/yerux.toml <<'TOML'
[package]
name = "middle"
version = "0.1.0"
[dependencies]
leaf = '../leaf,# path'
TOML
cat >> yerux.toml <<'TOML'
[dependencies]
middle = { path = "../middle" }
leaf = { path = "../leaf,# path", version = ">=1.0, <2" } # other path
TOML
"$seed" lock
"$tmp/package-tool" render-lock > "$tmp/rendered"
cmp yerux.lock "$tmp/rendered"
"$tmp/package-tool" check-lock
sed -i 's/<2/<1.2/' yerux.toml
reject check-lock 'does not satisfy'
sed -i 's/<1.2/<2/' yerux.toml
printf '[dependencies]\nmiddle = "../middle"\n' >> '../leaf,# path/yerux.toml'
reject render-lock 'package dependency cycle'
cmp yerux.lock "$tmp/rendered"

# Feed the same versions through the module built by both compilers.
cp "$root/selfhost/semver.yx" "$tmp/"
cat > "$tmp/version_order.yx" <<'YX'
import semver

fn compare(a: view String, b: view String) -> Int {
  let left = semver.parse(a).unwrap()
  let right = semver.parse(b).unwrap()
  return semver.compare(left, right)
}

fn satisfies(range: view String, text: view String) -> Bool {
  let req = semver.requirement(range).unwrap()
  let version = semver.parse(text).unwrap()
  return semver.matches(req, version)
}

fn main() {
  assert(satisfies("^0.0.3", "0.0.3"))
  assert(!satisfies("^0.0.3", "0.0.4"))
  assert(satisfies("^0.3", "0.3.9"))
  assert(!satisfies("^0.3", "0.4.0"))
  assert(satisfies(">= v1.2, <2", "1.9.0"))
  assert(!satisfies(">1.2", "1.2.9"))
  assert(satisfies("<=1.2", "1.2.9"))
  assert(!satisfies(">=1.2.3-alpha, <2", "1.3.0-beta"))
  assert(satisfies(">=1.2.3-alpha, <2", "1.2.3-beta"))
  assert(!satisfies("*", "1.2.3-alpha"))
  assert(satisfies("1.2.x", "1.2.3+build"))
  assert(!satisfies("1.x", "2.0.0"))
  assert(satisfies("~1.2", "1.2.9"))
  assert(!satisfies("~1.2", "1.3.0"))
  assert(satisfies("^18446744073709551615.0.0", "18446744073709551615.1.0"))
  assert(semver.requirement("1.x.2").is_none())
  assert(semver.requirement("*, <2").is_none())
  assert(semver.requirement("1.0,").is_none())
  assert(semver.requirement("é").is_none())
  let ordered = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2",
    "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "2.0.0"]
  for i in 1..ordered.len() {
    assert(compare(ordered[i - 1], ordered[i]) < 0)
    assert(compare(ordered[i], ordered[i - 1]) > 0)
  }
  assert_eq(compare("1.0.0+linux", "v1.0.0+other"), 0)
  assert(compare("1.0.0-999999999999999999999999999", "1.0.0-1000000000000000000000000000") < 0)
  print("SemVer precedence ok")
}
YX
"$driver" build "$tmp/version_order.yx" -o "$tmp/order"
"$tmp/order" > "$tmp/order.selfhost"
"$seed" run "$tmp/version_order.yx" --native > "$tmp/order.native"
cmp "$tmp/order.selfhost" "$tmp/order.native"
grep -Fxq 'SemVer precedence ok' "$tmp/order.selfhost"
printf 'selfhost packages: SemVer precedence, Rust lock parity and independent validation ok\n'
