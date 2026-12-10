#!/usr/bin/env bash
# Verify a signed binary seed archive; with a pinned MANIFEST digest, also unpack it.
#
#   tools/verify_seed.sh ARCHIVE.tar.gz                              checksum and signature
#   tools/verify_seed.sh ARCHIVE.tar.gz MANIFEST_SHA256 OUTPUT_DIR   and unpack it, checking every file
#
# Reads ARCHIVE.tar.gz.sig and ARCHIVE.tar.gz.sha256 beside it and the public key in keys/. The unpacking is
# `selfhost/binary-seed.sh unpack-signed`, which verifies the signature again over the bytes it extracts.
source "$(dirname "${BASH_SOURCE[0]}")/seed_keys.sh"
source "$seed_root/selfhost/binary-seed.sh"

[[ $# == 1 || $# == 3 ]] || die "usage: verify_seed.sh ARCHIVE.tar.gz [MANIFEST_SHA256 OUTPUT_DIR]"
archive=$(realpath -e -- "$1")
read_public_key
[[ -f $archive.sig ]] || die "missing $archive.sig"
[[ -f $archive.sha256 ]] || die "missing $archive.sha256"
# only the digest is read: the name written in the file is never opened
read -r wanted _ <"$archive.sha256"
actual=$(sha256sum <"$archive")
[[ ${actual%% *} == "$wanted" ]] || die "SHA-256 mismatch for $archive"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
printf '%s namespaces="%s" %s\n' "$signer" "$namespace" "$pinned_key" >"$work/allowed_signers"
ssh-keygen -Y verify -f "$work/allowed_signers" -I "$signer" -n "$namespace" -s "$archive.sig" <"$archive" >/dev/null 2>&1 ||
  die "bad signature for $archive"
if [[ $# == 3 ]]; then
  unpack_signed_binary_seed "$archive" "$archive.sig" "$pinned_key" "$2" "$3" ||
    die "the seed does not match MANIFEST_SHA256 or cannot be unpacked into $3"
fi
printf 'verified %s\n' "$archive"
