#!/usr/bin/env bash
# Download the signed binary seed pinned in selfhost/seed.pin (or take local files) and print three lines:
# the archive, its detached signature and the pinned SHA-256 of its MANIFEST. Nothing is tprevious compilered here: the
# consumers (selfhost/binary-seed.sh unpack-signed, tools/build_release_selfhost.sh) verify the signature and the digest.
#   tools/fetch_seed.sh
# Environment: YERUX_SEED_ARCHIVE + YERUX_SEED_SIGNATURE (local files), YERUX_SEED_BASE_URL (a mirror with the GitHub
# Releases layout), YERUX_SEED_MANIFEST_SHA256 (instead of the pin). Files are cached in
# ${XDG_CACHE_HOME:-~/.cache}/yerux-seed/VERSION.
set -euo pipefail
cd "$(dirname "$0")/.."
pin() { sed -n "s/^$1=//p" selfhost/seed.pin; }
version=$(pin version)
digest=${YERUX_SEED_MANIFEST_SHA256:-$(pin manifest_sha256)}
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
  { echo "fetch_seed: bad version in selfhost/seed.pin" >&2; exit 1; }
[[ $digest =~ ^[0-9a-f]{64}$ ]] || { echo "fetch_seed: bad manifest digest" >&2; exit 1; }
archive=${YERUX_SEED_ARCHIVE:-}
signature=${YERUX_SEED_SIGNATURE:-}
if [[ -z $archive || -z $signature ]]; then
  [[ -z $archive && -z $signature ]] || { echo "fetch_seed: give both YERUX_SEED_ARCHIVE and YERUX_SEED_SIGNATURE" >&2; exit 2; }
  command -v curl >/dev/null || { echo "fetch_seed: needs curl (or YERUX_SEED_ARCHIVE and YERUX_SEED_SIGNATURE)" >&2; exit 2; }
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/yerux-seed/$version
  base=${YERUX_SEED_BASE_URL:-https://github.com/yerux-lang/yerux/releases}
  base=${base%/}
  mkdir -p "$cache"
  archive=$cache/seed.tar.gz
  signature=$cache/seed.tar.gz.sig
  if [[ ! -s $archive || ! -s $signature ]]; then
    curl --proto '=https,file' --fail --silent --show-error --location -o "$archive.part" "$base/download/v$version/seed.tar.gz" >&2
    curl --proto '=https,file' --fail --silent --show-error --location -o "$signature.part" "$base/download/v$version/seed.tar.gz.sig" >&2
    mv -f -- "$archive.part" "$archive"
    mv -f -- "$signature.part" "$signature"
  fi
fi
printf '%s\n%s\n%s\n' "$(realpath -e -- "$archive")" "$(realpath -e -- "$signature")" "$digest"
