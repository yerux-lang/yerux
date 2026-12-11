#!/usr/bin/env bash
# Install the native archive through both installer entry points on this architecture.
set -euo pipefail
dist=$(realpath -e -- "${1:?usage: $0 DIST_DIR}")
cd "$(dirname "$0")/.."
version=$(cat "$dist/VERSION")
arch=$(uname -m)
name="yerux-self-$version-linux-$arch"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/tools"
for tool in awk cat chmod cp curl dirname env flock grep gzip ln mkdir mktemp mv pwd realpath rm sha256sum sh tar timeout uname; do
  ln -s "$(type -P "$tool")" "$work/tools/$tool"
done
unset YERUX_SELFHOST YERUX_VERSION YERUX_URL YERUX_SHA256 YERUX_RELEASE_BASE_URL
unset YERUX_SEED_URL YERUX_SEED_PUBKEY YERUX_SEED_MANIFEST_SHA256
export YERUX_CC=/no/existe
tar -C "$work" -xzf "$dist/$name.tar.gz"
mirror="$work/releases"
mkdir -p "$mirror/latest/download" "$mirror/download/v$version"
cp "$dist/VERSION" "$mirror/latest/download/"
ln -s "$dist/$name.tar.gz" "$dist/$name.tar.gz.sha256" "$mirror/download/v$version/"
cat >"$work/smoke.yx" <<'YX'
fn main() { print(42) }
YX
printf '%s\n' 'test "native test runner" { assert(1 == 1) }' >"$work/test.yx"
printf '%s\n' 'bench "native benchmark runner" { assert(1 == 1) }' >"$work/bench.yx"

PATH="$work/tools" /bin/sh "$work/$name/install.sh" --prefix "$work/local"
PATH="$work/tools" YERUX_RELEASE_BASE_URL="file://$mirror" /bin/sh install.sh --prefix "$work/download"
for prefix in "$work/local" "$work/download"; do
  [[ $(PATH="$work/tools" "$prefix/bin/yerux" --version) == "yerux $version" ]]
  [[ $(PATH="$work/tools" "$prefix/bin/yerux-self" --version) == "yerux-self $version" ]]
  [[ $(PATH="$work/tools" "$prefix/bin/yerux" run "$work/smoke.yx") == 42 ]]
  PATH="$work/tools" "$prefix/bin/yerux" test "$work/test.yx" >"$work/test.log"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$work/test.log"
  PATH="$work/tools" "$prefix/bin/yerux" bench --runs 1 "$work/bench.yx" >"$work/bench.log"
  grep -Fxq 'bench result: ok. 1 measured; 0 failed' "$work/bench.log"
  PATH="$work/tools" "$prefix/bin/yerux" fmt --stdout tests/fmt/ugly.yx >"$work/formatted"
  cmp tests/fmt/ugly.expected "$work/formatted"
done

mkdir -p "$work/app"
cp tests/modobj/app.yx "$work/app/"
PATH="$work/tools" "$work/download/bin/yerux" obj build tests/modobj/geom.yx -o "$work/geom.yxo"
[[ $(PATH="$work/tools" "$work/download/bin/yerux" run "$work/app/app.yx" --obj "$work/geom.yxo") == 42 ]]

if PATH="$work/tools" YERUX_URL="file://$dist/$name.tar.gz" YERUX_SHA256=$(printf '%064d' 0) \
    /bin/sh install.sh --prefix "$work/refused" >"$work/refused.log" 2>&1; then
  echo 'accepted an archive with an incorrect checksum' >&2
  exit 1
fi
grep -Fq 'checksum mismatch' "$work/refused.log"
[[ ! -e "$work/refused/bin/yerux" ]]
printf 'selfhost release install on %s: local, verified download, and checksum rejection ok\n' "$arch"
