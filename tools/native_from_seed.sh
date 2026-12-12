#!/usr/bin/env bash
# Build the native selfhost compiler (yerux-self, its stages and runtime) from the signed binary seed pinned in
# selfhost/seed.pin: no Rust, no cargo and no C compiler. Linux x86-64.
#   tools/native_from_seed.sh [OUTPUT_DIRECTORY]      default: target/selfhost-native
#   tools/native_from_seed.sh --if-missing [OUTPUT]   do nothing when OUTPUT/yerux-self already exists
# Environment:
#   YERUX_SEED_ARCHIVE, YERUX_SEED_SIGNATURE   local files instead of the download (both, or neither)
#   YERUX_SEED_BASE_URL                        a mirror with the GitHub Releases layout
#   YERUX_SEED_PUBLIC_KEY                      an ssh-ed25519 key instead of keys/yerux-seed.pub
#   YERUX_SEED_MANIFEST_SHA256                 a digest instead of the pin
# The downloaded files are kept in ${XDG_CACHE_HOME:-~/.cache}/yerux-seed/VERSION; they are verified on every run.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
missing_only=0
if [[ ${1:-} == --if-missing ]]; then missing_only=1; shift; fi
if [[ $# -gt 1 ]]; then
  echo "usage: $0 [--if-missing] [OUTPUT_DIRECTORY]" >&2
  exit 2
fi
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo "native_from_seed: needs Linux x86-64" >&2; exit 2; }
out=${1:-target/selfhost-native}
mkdir -p "$(dirname "$out")"
out=$(realpath -m -- "$out")
if [[ $missing_only == 1 && -x $out/yerux-self ]]; then exit 0; fi

pin() { sed -n "s/^$1=//p" selfhost/seed.pin; }
version=$(pin version)
digest=${YERUX_SEED_MANIFEST_SHA256:-$(pin manifest_sha256)}
key=${YERUX_SEED_PUBLIC_KEY:-$(cat keys/yerux-seed.pub)}
[[ $version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc[1-9][0-9]*)?$ ]] ||
  { echo "native_from_seed: bad version in selfhost/seed.pin" >&2; exit 1; }
for tool in ssh-keygen python3 tar sha256sum; do
  command -v "$tool" >/dev/null || { echo "native_from_seed: needs $tool" >&2; exit 2; }
done

archive=${YERUX_SEED_ARCHIVE:-}
signature=${YERUX_SEED_SIGNATURE:-}
if [[ -z $archive || -z $signature ]]; then
  [[ -z $archive && -z $signature ]] || { echo "native_from_seed: give both YERUX_SEED_ARCHIVE and YERUX_SEED_SIGNATURE" >&2; exit 2; }
  command -v curl >/dev/null || { echo "native_from_seed: needs curl (or YERUX_SEED_ARCHIVE and YERUX_SEED_SIGNATURE)" >&2; exit 2; }
  cache=${XDG_CACHE_HOME:-$HOME/.cache}/yerux-seed/$version
  base=${YERUX_SEED_BASE_URL:-https://github.com/yerux-lang/yerux/releases}
  base=${base%/}
  mkdir -p "$cache"
  archive=$cache/seed.tar.gz
  signature=$cache/seed.tar.gz.sig
  if [[ ! -s $archive || ! -s $signature ]]; then
    curl --proto '=https,file' --fail --silent --show-error --location -o "$archive.part" "$base/download/v$version/seed.tar.gz"
    curl --proto '=https,file' --fail --silent --show-error --location -o "$signature.part" "$base/download/v$version/seed.tar.gz.sig"
    mv -f -- "$archive.part" "$archive"
    mv -f -- "$signature.part" "$signature"
  fi
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source selfhost/binary-seed.sh
unpack_signed_binary_seed "$archive" "$signature" "$key" "$digest" "$work/seed"
rm -rf -- "$out.new"
bash selfhost/bootstrap.sh --binary-seed "$work/seed" "$digest" "$out.new"
[[ -x $out.new/yerux-self && -s $out.new/runtime/native-library.ast ]] ||
  { echo "native_from_seed: the bootstrap left an incomplete installation" >&2; exit 1; }
rm -rf -- "$out"
mv -T -- "$out.new" "$out"
echo "native_from_seed: $out/yerux-self ($("$out/yerux-self" --version)) built from the signed seed of yerux $version"
