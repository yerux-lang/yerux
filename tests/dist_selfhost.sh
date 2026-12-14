#!/usr/bin/env bash
# Verify reproducible packaging and installation with existing native stages.
set -euo pipefail
cd "$(dirname "$0")/.."
stages=$(realpath -e -- "${1:-${SELFHOST_BIN_DIR:-target/selfhost-native}}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
unset YERUX_RELEASE_BIN YERUX_RELEASE_RUST
export YERUX_RELEASE_SELFHOST_DIR="$stages" SOURCE_DATE_EPOCH=1700000000
export YERUX_CC=/no/existe
(umask 022; bash scripts/release.sh "$work/dist")
(umask 077; bash scripts/release.sh "$work/repeat")

version=$(cat VERSION)
archive="yerux-self-$version-linux-$(uname -m).tar.gz"
cmp VERSION "$work/dist/VERSION"
cmp "$work/dist/$archive" "$work/repeat/$archive"
cmp "$work/dist/$archive.sha256" "$work/repeat/$archive.sha256"
(cd "$work/dist" && sha256sum -c "$archive.sha256")
bash tests/install_selfhost_release.sh "$work/dist"
echo 'dist_selfhost: ok'
