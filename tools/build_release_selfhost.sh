#!/bin/bash
# Rebuild Linux distributions from an authenticated binary seed.
set -euo pipefail
umask 022
if [[ $# != 4 ]]; then
  echo "usage: $0 SEED.tar.gz SEED.sig MANIFEST_SHA256 OUTPUT_DIR" >&2
  exit 2
fi
archive=$(realpath -e -- "$1")
signature=$(realpath -e -- "$2")
digest=$3
out=$(realpath -m -- "$4")
cd "$(dirname "$0")/.."
source selfhost/bootstrap.sh

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
key=${YERUX_SEED_PUBLIC_KEY:-$(cat keys/yerux-seed.pub)}
version=$(cat VERSION)
if [[ ! $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
   ! grep -Fxq "## $version" CHANGELOG.md; then
  echo 'VERSION and CHANGELOG.md must agree on the release version' >&2
  exit 1
fi
epoch=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}
[[ $epoch =~ ^[0-9]+$ ]] || { echo 'invalid SOURCE_DATE_EPOCH' >&2; exit 1; }

unpack_signed_binary_seed "$archive" "$signature" "$key" "$digest" "$work/seed"
x64="yerux-self-$version-linux-x86_64"
arm64="yerux-self-$version-linux-aarch64"
bootstrap_binary_seed "$work/seed" "$digest" "$work/$x64/bin"
driver="$work/$x64/bin/yerux-self"
mkdir -p "$work/$arm64/bin"
for stage in "${native_install_stages[@]}"; do
  [[ $stage == native ]] && continue
  YERUX_SELFHOST_STAGE_STACK=1 "$driver" build "selfhost/$stage.yx" --target aarch64 -o "$work/$arm64/bin/$stage"
done
cp -R "$work/$x64/bin/runtime" "$work/$arm64/bin/"
# the loader of `--target wasm32-web` modules, in bin/ so that every installer puts it beside the compiler
for name in "$x64" "$arm64"; do install -D -m 644 tools/wasm/yerux.mjs "$work/$name/bin/wasm/yerux.mjs"; done

printf '%s\n' 'fn main() { print("release smoke") }' >"$work/smoke.yx"
[[ $("$driver" --version) == "yerux-self $version" ]]
[[ $("$driver" run "$work/smoke.yx") == 'release smoke' ]]
"$driver" fmt --stdout tests/fmt/ugly.yx >"$work/formatted.yx"
cmp tests/fmt/ugly.expected "$work/formatted.yx"

mkdir "$work/dist"
for name in "$x64" "$arm64"; do
  machine=3e00
  if [[ $name == "$arm64" ]]; then machine=b700; fi
  for stage in "${native_install_stages[@]}"; do
    [[ $machine == b700 && $stage == native ]] && continue
    binary="$work/$name/bin/$stage"
    header=$(od -An -tx1 -N7 "$binary" | tr -d ' \n')
    actual=$(od -An -tx1 -j18 -N2 "$binary" | tr -d ' \n')
    [[ -x $binary && $header == 7f454c46020101 && $actual == "$machine" ]] ||
      { echo "unexpected ELF architecture: $name/bin/$stage" >&2; exit 1; }
  done
  mkdir -p "$work/$name/docs"
  install -m 755 install.sh "$work/$name/install.sh"
  install -m 644 VERSION README.md SPEC.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "$work/$name/"
  install -m 644 docs/{GUIDE,STDLIB,ERRORS,ITERATORS,GENERICS,CLONE,ARRAYS,RELEASING,SELFHOST,DESIGN-IOS-WEB}.md \
    "$work/$name/docs/"
  env -u TAR_OPTIONS LC_ALL=C tar -C "$work" --format=ustar --sort=name --mtime="@$epoch" \
    --owner=0 --group=0 --numeric-owner -cf - "$name" |
    env -u GZIP gzip -n >"$work/dist/$name.tar.gz"
  (cd "$work/dist" && sha256sum "$name.tar.gz" >"$name.tar.gz.sha256")
done
mkdir -p "$out"
install -m 644 "$work/dist/"* "$out/"
install -m 644 VERSION "$out/VERSION"
