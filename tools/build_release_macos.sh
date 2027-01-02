#!/usr/bin/env bash
# The macOS arm64 archive (experimental): yerux-self-VERSION-macos-arm64.tar.gz and its checksum, cross-built on Linux.
# Its programs carry the ad-hoc signature that the compiler writes. The release workflow attaches it to the release
# after tests/install_macos_release.sh has installed and used it on macOS (job `macos-release`).
#   tools/build_release_macos.sh OUTPUT_DIR [YERUX]   YERUX: a Linux compiler built from this checkout
#   YERUX_MACOS_BIN=DIR pack a macOS installation built already (tests/macos_selfhost.sh --build)
set -euo pipefail
umask 022
if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "usage: $0 OUTPUT_DIR [YERUX]" >&2
  exit 2
fi
out=$(realpath -m -- "$1")
driver=${2:-target/selfhost-native/yerux-self}
[[ $driver == /* ]] || driver=$PWD/$driver
cd "$(dirname "$0")/.."
source selfhost/bootstrap.sh
version=$(cat VERSION)
name="yerux-self-$version-macos-arm64"
epoch=${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}
[[ $epoch =~ ^[0-9]+$ ]] || { echo 'invalid SOURCE_DATE_EPOCH' >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/$name/docs"
if [[ -n ${YERUX_MACOS_BIN:-} ]]; then cp -R "$YERUX_MACOS_BIN" "$work/$name/bin"
else build_macos_installation "$driver" "$work/$name/bin"
fi
find "$work/$name/bin" -type d -exec chmod 755 {} +
find "$work/$name/bin" -type f -exec chmod 644 {} +
for stage in "${native_install_stages[@]}"; do
  [[ $stage == native ]] && continue
  binary="$work/$name/bin/$stage"
  # a 64-bit Mach-O for arm64
  [[ $(od -An -tx1 -N8 "$binary" | tr -d ' \n') == cffaedfe0c000001 ]] ||
    { echo "not a macOS arm64 program: $name/bin/$stage" >&2; exit 1; }
  chmod 755 "$binary"
done
# the loader of `--target wasm32-web` modules, in bin/ so that the installer puts it beside the compiler
mkdir -p "$work/$name/bin/wasm"
install -m 644 tools/wasm/yerux.mjs "$work/$name/bin/wasm/yerux.mjs"
install -m 755 install.sh "$work/$name/install.sh"
install -m 644 VERSION README.md SPEC.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "$work/$name/"
install -m 644 docs/{GUIDE,STDLIB,ERRORS,ITERATORS,GENERICS,CLONE,ARRAYS,RELEASING,SELFHOST,DESIGN-MACOS,DESIGN-IOS-WEB}.md \
  "$work/$name/docs/"
mkdir -p "$out"
env -u TAR_OPTIONS LC_ALL=C tar -C "$work" --format=ustar --sort=name --mtime="@$epoch" \
  --owner=0 --group=0 --numeric-owner -cf - "$name" |
  env -u GZIP gzip -n >"$out/$name.tar.gz"
(cd "$out" && sha256sum "$name.tar.gz" >"$name.tar.gz.sha256")
install -m 644 VERSION "$out/VERSION"
echo "built $out/$name.tar.gz"
