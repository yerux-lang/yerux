#!/usr/bin/env bash
# Build the release archives. Usage: scripts/release.sh [outdir]
# By default this needs neither former compiler nor system compiler: it rebuilds the compiler from the signed seed pinned in selfhost/seed.pin
# (tools/build_release_selfhost.sh) and packs yerux-self-VERSION-linux-{x86_64,aarch64}.tar.gz with their checksums.
# YERUX_RELEASE_SELFHOST_DIR packs an installation you already built (x86-64 only).
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-dist}"
version="$(cat VERSION)"
if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
   ! grep -Fxq "## $version" CHANGELOG.md; then
  echo "VERSION must be a release version (X.Y.Z or X.Y.Z-rcN) with a matching "## VERSION" entry in CHANGELOG.md" >&2
  exit 1
fi

epoch=${SOURCE_DATE_EPOCH:-}
if [[ -z "$epoch" ]]; then
  epoch=0
  if [[ -e .git ]]; then
    epoch="$(git log -1 --format=%ct 2>/dev/null || printf '0')"
  fi
fi
if [[ ! "$epoch" =~ ^[0-9]+$ ]]; then
  echo "SOURCE_DATE_EPOCH must be an integer timestamp in seconds since the Unix epoch" >&2
  exit 1
fi

if [[ -z ${YERUX_RELEASE_SELFHOST_DIR:-} ]]; then
  mapfile -t seed < <(bash tools/fetch_seed.sh)
  [[ ${#seed[@]} == 3 ]] || { echo "no signed seed (tools/fetch_seed.sh failed)" >&2; exit 1; }
  SOURCE_DATE_EPOCH=$epoch bash tools/build_release_selfhost.sh "${seed[0]}" "${seed[1]}" "${seed[2]}" "$out"
  echo "built $out"
  (cd "$out" && cat ./*.sha256)
  exit 0
fi

# YERUX_RELEASE_SELFHOST_DIR: pack an installation you already built (native x86-64 Linux only)
os="$(uname -s | tr 'A-Z' 'a-z')"
arch="$(uname -m)"
selfhost="$YERUX_RELEASE_SELFHOST_DIR"
if [[ "$os:$arch" != linux:x86_64 ]]; then
  echo 'selfhost release needs a native x86-64 Linux installation and host' >&2
  exit 2
fi
name="yerux-self-$version-$os-$arch"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
source selfhost/binary-seed.sh
mkdir -m 755 "$stage/$name"
commit=${YERUX_RELEASE_SOURCE_COMMIT:-$(git rev-parse HEAD)}
pack_binary_seed "$selfhost" "$stage/$name/bin" "$version" "$commit" >/dev/null
# the loader of `--target wasm32-web` modules, as tools/build_release_selfhost.sh puts it
install -D -m 644 tools/wasm/yerux.mjs "$stage/$name/bin/wasm/yerux.mjs"
find "$stage/$name/bin" -type d -exec chmod 755 {} +
find "$stage/$name/bin" -type f -exec chmod 644 {} +
for executable in "${native_install_stages[@]}"; do
  if [[ -f $stage/$name/bin/$executable ]]; then chmod 755 "$stage/$name/bin/$executable"; fi
done
bin="$stage/$name/bin/yerux-self"
printf 'fn main() { print("release smoke") }\n' > "$stage/smoke.yx"
"$bin" build "$stage/smoke.yx" -o "$stage/smoke"
[[ "$("$stage/smoke")" == "release smoke" ]]
"$bin" fmt --stdout tests/fmt/ugly.yx > "$stage/formatted.yx"
cmp tests/fmt/ugly.expected "$stage/formatted.yx"

(
  umask 022
  mkdir -p "$stage/$name/bin" "$stage/$name/docs"
  install -m 755 install.sh "$stage/$name/install.sh"
  install -m 644 VERSION README.md SPEC.md CHANGELOG.md LICENSE-MIT LICENSE-APACHE "$stage/$name/"
  install -m 644 docs/{GUIDE,STDLIB,ERRORS,ITERATORS,GENERICS,CLONE,ARRAYS,RELEASING,SELFHOST,DESIGN-IOS-WEB}.md "$stage/$name/docs/"
)
mkdir -p "$out"
cp VERSION "$out/VERSION"
env -u TAR_OPTIONS LC_ALL=C tar -C "$stage" --format=ustar --sort=name --mtime="@$epoch" \
  --owner=0 --group=0 --numeric-owner -cf - "$name" |
  env -u GZIP gzip -n >"$out/$name.tar.gz"
(cd "$out" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")
echo "built $out/$name.tar.gz"
cat "$out/$name.tar.gz.sha256"
