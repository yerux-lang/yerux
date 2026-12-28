#!/usr/bin/env bash
# Package companion and the driver's lock/new/add/remove, on the native selfhost driver (the selfhost driver uses no external compiler,
# no system compiler). `tests/selfhost_package.sh [DRIVER]`; the lock format is checked against the independent package tool.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
driver="$(realpath "${1:-${YERUX:-target/selfhost-native/yerux-self}}")"
seed="$driver"
export YERUX_CC=/no/existe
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
"$driver" test --locked > "$tmp/run"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$tmp/run"
cmp yerux.lock "$tmp/rendered"

# a check that fails without a message of its own still says where
set -E
trap 'echo "FAIL line $LINENO: $BASH_COMMAND (exit $?)" >&2' ERR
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
reject check-lock 'yerux.lock is out of date'
cmp yerux.lock "$tmp/rendered"
printf '\n[dependencies]\nhelper = "../elsewhere"\n' >> yerux.toml
missing='realpath:'
# the Windows build resolves the path itself and words the refusal otherwise: only the refusal is checked there
[[ $(uname -s) != MINGW* ]] || missing=''
reject render-lock "$missing"
rm yerux.lock
sed -i '/^\[dependencies\]/,$d' yerux.toml
reject check-lock 'missing or legacy yerux.lock'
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

# Git tags are peeled to commits, and a later edge can force backtracking.
mkdir ../upstream ../left ../right
git -C ../upstream init -q
git -C ../upstream config user.name Test
git -C ../upstream config user.email package@example.test
for version in 1.0.0 1.1.0 1.2.0 1.3.0-rc.1; do
  printf '[package]\nname = "engine"\nversion = "%s"\n[dependencies]\n' "$version" > ../upstream/yerux.toml
  mkdir -p ../upstream/helper
  printf '[package]\nname = "helper"\nversion = "1.0.0"\n' > ../upstream/helper/yerux.toml
  printf 'helper = "helper"\n' >> ../upstream/yerux.toml
  git -C ../upstream add .
  git -C ../upstream commit -qm "$version"
  git -C ../upstream tag -am "$version" "v$version"
done
cat > ../left/yerux.toml <<'TOML'
[package]
name = "left"
version = "1.0.0"
[dependencies]
engine = { git = "../upstream", version = "^1.0" }
TOML
cat > ../right/yerux.toml <<'TOML'
[package]
name = "right"
version = "1.0.0"
[dependencies]
engine = { git = "../upstream", version = ">=1.0, <1.2" }
TOML
cat > yerux.toml <<'TOML'
[package]
name = "sandbox"
version = "1.0.0"
[dependencies]
left = "../left"
right = "../right"
TOML
mv yerux.lock "$tmp/path.lock"
"$tmp/package-tool" render-lock > "$tmp/git.lock"
grep -Fxq 'tag = "v1.1.0"' "$tmp/git.lock"
rev="$(git -C ../upstream rev-parse 'v1.1.0^{commit}')"
grep -Fxq "rev = \"$rev\"" "$tmp/git.lock"
find .yerux/git/local -name "$rev" -type d | grep -q .
"$seed" lock
cmp yerux.lock "$tmp/git.lock"
"$tmp/package-tool" check-lock
mv ../upstream ../offline
"$tmp/package-tool" check-lock
"$tmp/package-tool" render-lock > "$tmp/rendered"
cmp yerux.lock "$tmp/rendered"
mv ../offline ../upstream

# A changed range can use a previously rejected higher version on update.
sed -i 's/<1.2/<1.3/' ../right/yerux.toml
"$tmp/package-tool" render-lock > "$tmp/reuse.lock"
cmp yerux.lock "$tmp/reuse.lock"
"$tmp/package-tool" render-lock --update > "$tmp/update.lock"
grep -Fxq 'tag = "v1.2.0"' "$tmp/update.lock"
"$seed" lock --update
cmp yerux.lock "$tmp/update.lock"
"$tmp/package-tool" check-lock

# A dirty selected checkout is rejected instead of silently repinning.
newrev="$(git -C ../upstream rev-parse 'v1.2.0^{commit}')"
cache="$(find .yerux/git/local -name "$newrev" -type d -print -quit)"
printf 'dirty\n' > "$cache/untracked"
reject check-lock 'modified package checkout'
rm "$cache/untracked"
"$tmp/package-tool" check-lock

# An explicit tag may be non-SemVer. A file URL is a Git URL, distinct from
# the relative local source above.
git -C ../upstream tag release-at-one "$rev"
cat > yerux.toml <<TOML
[package]
name = "sandbox"
version = "1.0.0"
[dependencies]
engine = { git = "file://$tmp/upstream", tag = "release-at-one", version = "=1.1.0" }
TOML
mv yerux.lock "$tmp/local.lock"
"$tmp/package-tool" render-lock > "$tmp/explicit.lock"
grep -Fxq 'kind = "git"' "$tmp/explicit.lock"
grep -Fxq 'tag = "release-at-one"' "$tmp/explicit.lock"
"$seed" lock
cmp yerux.lock "$tmp/explicit.lock"
"$tmp/package-tool" check-lock
sed -i 's/, tag = "release-at-one", version = "=1.1.0"//' yerux.toml
mv yerux.lock "$tmp/explicit-saved.lock"
"$tmp/package-tool" render-lock > "$tmp/head.lock"
head="$(git -C ../upstream rev-parse HEAD)"
grep -Fxq "rev = \"$head\"" "$tmp/head.lock"
if grep -q '^tag = ' "$tmp/head.lock"; then
  printf 'unqualified Git dependency unexpectedly chose a tag\n' >&2
  exit 1
fi
"$seed" lock
cmp yerux.lock "$tmp/head.lock"

# Exercise editing through the installed driver, sharing format-1 locks with the frozen lock format.
cd "$tmp"
"$driver" new scaffold > "$tmp/created"
# the Windows build names the new project by its full path
if [[ $(uname -s) == MINGW* ]]; then grep -Eqx 'created project: .*/scaffold' "$tmp/created"
else grep -Fxq 'created project: scaffold' "$tmp/created"
fi
grep -Fxq 'name = "scaffold"' scaffold/yerux.toml
grep -Fq 'fn main' scaffold/src/main.yx
cp scaffold/src/main.yx "$tmp/scaffold-main.yx"
test -d scaffold/tests
if "$driver" new scaffold > "$tmp/out" 2> "$tmp/error"; then exit 1; fi
grep -Fq 'project files already exist' "$tmp/error"
cmp scaffold/src/main.yx "$tmp/scaffold-main.yx"
mkdir 'direct path #fixture'
printf '[package]\nname = "direct"\nversion = "0.2.0"\n' > 'direct path #fixture/yerux.toml'
cd scaffold
if "$driver" lock --locked > "$tmp/out" 2> "$tmp/error"; then exit 1; fi
grep -Fq 'missing or legacy yerux.lock' "$tmp/error"
test ! -e yerux.lock
"$driver" lock
"$driver" lock --locked
"$driver" add direct --path '../direct path #fixture' --version '^0.2' > "$tmp/added"
grep -Fxq 'added direct 0.2.0 (path ../direct path #fixture)' "$tmp/added"
"$driver" add engine --git ../upstream > "$tmp/added"
grep -Fxq 'added engine (git ../upstream, tag v1.2.0)' "$tmp/added"
grep -Fxq 'engine = { git = "../upstream", tag = "v1.2.0" }' yerux.toml
sed -i 's/^engine = .*/  & # keep this comment/' yerux.toml
chmod 0640 yerux.toml
"$driver" add engine --git ../upstream --tag release-at-one > "$tmp/added"
grep -Fxq 'added engine (git ../upstream, tag release-at-one)' "$tmp/added"
grep -Fxq '  engine = { git = "../upstream", tag = "release-at-one" } # keep this comment' yerux.toml
# Windows keeps no permission bits, and its build asks no `mktemp`: the mode and the injected failures are Linux checks
windows=0; [[ $(uname -s) != MINGW* ]] || windows=1
((windows)) || [[ $(stat -c %a yerux.toml) == 640 ]]
"$driver" add engine --git ../upstream --version '^1' > "$tmp/added"
grep -Fxq '  engine = { git = "../upstream", version = "^1" } # keep this comment' yerux.toml
cp yerux.toml "$tmp/scaffold.toml"
cp yerux.lock "$tmp/scaffold.lock"
if "$driver" add direct --path '../direct path #fixture' --version '^9' > "$tmp/out" 2> "$tmp/error"; then exit 1; fi
grep -Fq 'does not satisfy' "$tmp/error"
cmp yerux.toml "$tmp/scaffold.toml"
cmp yerux.lock "$tmp/scaffold.lock"

if ((!windows)); then
# Simulate a failed lock publication after a valid edit was resolved.
mkdir "$tmp/fault"
cat > "$tmp/fault/mktemp" <<'SH'
#!/bin/sh
case "$3" in
  */.yerux.lock.XXXXXX) printf 'injected lock write failure\n' >&2; exit 1 ;;
esac
exec "$REAL_MKTEMP" "$@"
SH
chmod +x "$tmp/fault/mktemp"
if REAL_MKTEMP="$(command -v mktemp)" PATH="$tmp/fault:$PATH" \
    "$driver" add engine --git ../upstream --tag release-at-one > "$tmp/out" 2> "$tmp/error"; then
  exit 1
fi
grep -Fq 'injected lock write failure' "$tmp/error"
cmp yerux.toml "$tmp/scaffold.toml"
cmp yerux.lock "$tmp/scaffold.lock"
fi

sed -i 's/1.3.0-rc.1/1.3.0/' ../upstream/yerux.toml
git -C ../upstream commit -qam '1.3.0'
git -C ../upstream tag v1.3.0
"$driver" lock
cmp yerux.lock "$tmp/scaffold.lock"
"$driver" update
grep -Fxq 'tag = "v1.3.0"' yerux.lock
cp yerux.lock "$tmp/updated.lock"
"$driver" lock --update
cmp yerux.lock "$tmp/updated.lock"
"$driver" lock --locked
"$seed" lock --update
cmp yerux.lock "$tmp/updated.lock"
status=0
"$driver" add direct --path > "$tmp/out" 2> "$tmp/error" || status=$?
[[ "$status" == 2 ]]
grep -Fq 'usage: yerux-self add' "$tmp/error"
# Remove only direct entries and retain Git packages still needed transitively.
"$driver" add left --path ../left > "$tmp/added"
cp yerux.toml "$tmp/before-remove.toml"
cp yerux.lock "$tmp/before-remove.lock"
if ((!windows)); then
if REAL_MKTEMP="$(command -v mktemp)" PATH="$tmp/fault:$PATH" \
    "$driver" remove engine > "$tmp/out" 2> "$tmp/error"; then
  exit 1
fi
grep -Fq 'injected lock write failure' "$tmp/error"
cmp yerux.toml "$tmp/before-remove.toml"
cmp yerux.lock "$tmp/before-remove.lock"
fi
"$driver" remove engine > "$tmp/out"
grep -Fxq 'removed engine' "$tmp/out"
grep -Fxq 'name = "engine"' yerux.lock
grep -Fxq 'tag = "v1.3.0"' yerux.lock
cp yerux.toml "$tmp/removed.toml"
cp yerux.lock "$tmp/removed.lock"
if "$driver" remove engine > "$tmp/out" 2> "$tmp/error"; then exit 1; fi
grep -Fxq 'engine is not a dependency' "$tmp/error"
cmp yerux.toml "$tmp/removed.toml"
cmp yerux.lock "$tmp/removed.lock"
cp "$tmp/before-remove.toml" yerux.toml
cp "$tmp/before-remove.lock" yerux.lock
"$seed" remove engine
cmp yerux.toml "$tmp/removed.toml"
cmp yerux.lock "$tmp/removed.lock"
"$driver" remove left
"$driver" remove direct
"$driver" lock --locked
grep -Fxq 'dependencies = []' yerux.lock
if grep -Fq '[[package]]' yerux.lock; then exit 1; fi
printf 'selfhost package: scaffold, add/remove, rollback, lock and update parity ok\n'

# Feed the same versions through the module built by both compilers.
mkdir -p "$tmp/pkg"; cp "$root/selfhost/pkg/semver.yx" "$tmp/pkg/"
cat > "$tmp/version_order.yx" <<'YX'
import pkg.semver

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
"$driver" run "$tmp/version_order.yx" > "$tmp/order.native"
cmp "$tmp/order.selfhost" "$tmp/order.native"
grep -Fxq 'SemVer precedence ok' "$tmp/order.selfhost"
printf 'selfhost packages: SemVer, path and Git graphs, lock format and independent validation ok\n'
