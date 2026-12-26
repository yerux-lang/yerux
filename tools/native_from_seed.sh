#!/usr/bin/env bash
# Build the native selfhost compiler (yerux-self, its stages and runtime) from the signed binary seed pinned in
# selfhost/seed.pin. Linux x86-64, or AArch64 with qemu-user-static to run the x86-64 seed once; no external compiler is
# required.
#   tools/native_from_seed.sh [OUTPUT_DIRECTORY]      default: target/selfhost-native
#   tools/native_from_seed.sh --if-missing [OUTPUT]   do nothing when OUTPUT/yerux-self already exists
# Environment:
#   YERUX_SEED_ARCHIVE, YERUX_SEED_SIGNATURE   local files instead of the download (both, or neither)
#   YERUX_SEED_BASE_URL                        a mirror with the GitHub Releases layout
#   YERUX_SEED_PUBLIC_KEY                      an ssh-ed25519 key instead of keys/yerux-seed.pub
#   YERUX_SEED_MANIFEST_SHA256                 a digest instead of the pin
# The downloaded files (tools/fetch_seed.sh) are kept in ${XDG_CACHE_HOME:-~/.cache}/yerux-seed/VERSION; they are
# verified on every run.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
missing_only=0
if [[ ${1:-} == --if-missing ]]; then missing_only=1; shift; fi
if [[ $# -gt 1 ]]; then
  echo "usage: $0 [--if-missing] [OUTPUT_DIRECTORY]" >&2
  exit 2
fi
case $(uname -sm) in
  'Linux x86_64'|'Linux aarch64') ;;
  *) echo "native_from_seed: needs Linux x86-64 or AArch64" >&2; exit 2 ;;
esac
out=${1:-target/selfhost-native}
mkdir -p "$(dirname "$out")"
out=$(realpath -m -- "$out")
if [[ $missing_only == 1 && -x $out/yerux-self ]]; then exit 0; fi

key=${YERUX_SEED_PUBLIC_KEY:-$(cat keys/yerux-seed.pub)}
for tool in ssh-keygen python3 tar sha256sum; do
  command -v "$tool" >/dev/null || { echo "native_from_seed: needs $tool" >&2; exit 2; }
done
mapfile -t seed < <(bash tools/fetch_seed.sh)
[[ ${#seed[@]} == 3 ]] || { echo "native_from_seed: no seed (tools/fetch_seed.sh failed)" >&2; exit 1; }
archive=${seed[0]} signature=${seed[1]} digest=${seed[2]}
version=$(sed -n 's/^version=//p' selfhost/seed.pin)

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
