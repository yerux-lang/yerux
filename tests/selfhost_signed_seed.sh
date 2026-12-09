#!/usr/bin/env bash
# Verify signed seed archives with temporary test keys and reject bad input before extracting it.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "usage: $0 NATIVE_INSTALL" >&2
  exit 2
fi
installation=$(realpath -e "$1")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
digest=$(bash selfhost/binary-seed.sh pack "$installation" "$work/seed" "$(cat VERSION)" "$(git rev-parse HEAD)")
digest=${digest%% *}
for key in good wrong; do ssh-keygen -q -t ed25519 -N '' -f "$work/$key"; done
public=$(cut -d' ' -f1-2 "$work/good.pub")
wrong=$(cut -d' ' -f1-2 "$work/wrong.pub")
sign() {
  ssh-keygen -q -Y sign -f "$work/good" -n yerux-binary-seed-v1 "$1"
}
archive="$work/seed.tar.gz"
tar -C "$work/seed" -czf "$archive" .
sign "$archive"
unpack() {
  bash selfhost/binary-seed.sh unpack-signed "$1" "$2" "$3" "$4" "$5"
}
unpack "$archive" "$archive.sig" "$public" "$digest" "$work/verified"
cmp "$work/seed/MANIFEST" "$work/verified/MANIFEST"
reject() {
  if unpack "$@" >"$work/rejected.log" 2>&1; then
    echo "binary seed: unexpectedly unpacked $1" >&2
    exit 1
  fi
  [[ ! -e ${5} ]]
}
reject "$archive" "$archive.sig" "$wrong" "$digest" "$work/wrong-key"
reject "$archive" "$archive.sig" "$public" "$(printf '%064d' 0)" "$work/wrong-digest"
cp "$archive" "$work/tampered.tar.gz"
printf 'modified' >>"$work/tampered.tar.gz"
reject "$work/tampered.tar.gz" "$archive.sig" "$public" "$digest" "$work/tampered"

ln -s ../good "$work/seed/symlink"
unsafe="$work/unsafe.tar.gz"
tar -C "$work/seed" -czf "$unsafe" .
sign "$unsafe"
reject "$unsafe" "$unsafe.sig" "$public" "$digest" "$work/unsafe"
grep -Fq 'unsafe or duplicate archive member' "$work/rejected.log"
printf 'selfhost signed seed: signature, pinned digest and safe extraction OK\n'
