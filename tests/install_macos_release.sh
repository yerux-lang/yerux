#!/usr/bin/env bash
# On macOS (arm64): install the macOS archive of DIST_DIR with both entry points of install.sh and use what was
# installed. From the repository root. bash 3.2.
set -euo pipefail
dist=$(cd "${1:?usage: $0 DIST_DIR}" && pwd)
cd "$(dirname "$0")/.."
[ "$(uname -sm)" = "Darwin arm64" ] || { echo "install_macos_release.sh: needs macOS on arm64"; exit 2; }
version=$(cat "$dist/VERSION")
name="yerux-self-$version-macos-arm64"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
unset YERUX_VERSION YERUX_URL YERUX_SHA256 YERUX_RELEASE_BASE_URL
unset YERUX_SEED_URL YERUX_SEED_PUBKEY YERUX_SEED_MANIFEST_SHA256
tar -C "$work" -xzf "$dist/$name.tar.gz"
# as a browser leaves what it downloads
xattr -w com.apple.quarantine '0081;00000000;Safari;' "$work/$name/bin/yerux-self"
mirror="$work/releases"
mkdir -p "$mirror/latest/download" "$mirror/download/v$version"
cp "$dist/VERSION" "$mirror/latest/download/"
cp "$dist/$name.tar.gz" "$dist/$name.tar.gz.sha256" "$mirror/download/v$version/"

/bin/sh "$work/$name/install.sh" --prefix "$work/local"
YERUX_RELEASE_BASE_URL="file://$mirror" /bin/sh install.sh --prefix "$work/download"
YERUX_URL="file://$mirror/download/v$version/$name.tar.gz" /bin/sh install.sh --prefix "$work/direct"
# over an installation that is there
YERUX_RELEASE_BASE_URL="file://$mirror" /bin/sh install.sh --prefix "$work/download"

for prefix in "$work/local" "$work/download" "$work/direct"; do
  [ "$("$prefix/bin/yerux" --version)" = "yerux $version" ]
  [ "$("$prefix/bin/yerux-self" --version)" = "yerux-self $version" ]
  codesign --verify --strict "$prefix/lib/yerux-self/yerux-self"
  "$prefix/bin/yerux" doctor >"$work/doctor.log"
  grep -Fxq '  native:      ok' "$work/doctor.log"
  rm -rf "$work/hello"
  (cd "$work" && "$prefix/bin/yerux" new hello >/dev/null)
  [ "$(cd "$work/hello" && "$prefix/bin/yerux" run)" = "Hello from Yerux!" ]
  # the loader of WebAssembly modules is beside the compiler and runs one; without Node only the file is checked
  [ -f "$prefix/lib/yerux-self/wasm/yerux.mjs" ]
  (cd "$work/hello" && "$prefix/bin/yerux" build src/main.yx --target wasm32-web -o hello.wasm >/dev/null)
  if command -v node >/dev/null 2>&1; then
    [ "$(cd "$work/hello" && node "$prefix/lib/yerux-self/wasm/yerux.mjs" hello.wasm)" = "Hello from Yerux!" ]
  fi
done

printf 'tampered\n' >>"$mirror/download/v$version/$name.tar.gz"
if YERUX_RELEASE_BASE_URL="file://$mirror" /bin/sh install.sh --prefix "$work/refused" >"$work/refused.log" 2>&1; then
  echo 'accepted a tampered archive' >&2
  exit 1
fi
grep -Fq 'checksum mismatch' "$work/refused.log"
[ ! -e "$work/refused/bin/yerux" ]
echo "macOS release install: from the archive, latest, direct, reinstall and checksum rejection ok"
