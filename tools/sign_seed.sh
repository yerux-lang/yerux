#!/usr/bin/env bash
# Archive a packed binary seed and sign it.
#
#   tools/sign_seed.sh SEED_DIR ARCHIVE.tar.gz
#
# SEED_DIR is the output of `selfhost/binary-seed.sh pack`. Writes ARCHIVE.tar.gz, ARCHIVE.tar.gz.sig (OpenSSH
# signature) and ARCHIVE.tar.gz.sha256, checks the signature against the committed public key and prints the SHA-256 of
# the seed's MANIFEST, which whoever bootstraps from it pins. Nothing leaves this machine.
# With YERUX_SIGN_AGENT_SOCK=path the key is taken from an ssh-agent that already holds it.
source "$(dirname "${BASH_SOURCE[0]}")/seed_keys.sh"
source "$seed_root/selfhost/binary-seed.sh"

[[ $# == 2 ]] || die "usage: sign_seed.sh SEED_DIR ARCHIVE.tar.gz"
seed=$(realpath -e -- "$1")
archive=$(realpath -m -- "$2")
require_outside_checkouts "$key_dir"
[[ -f $private_key ]] || die "no private key at $private_key (tools/gen_release_key.sh makes one)"
[[ $(stat -c %a "$private_key") == 600 ]] || die "$private_key must have mode 600"
read_public_key
for output in "$archive" "$archive.sig" "$archive.sha256"; do
  [[ ! -e $output && ! -L $output ]] || die "$output already exists"
done
digest=$(sha256sum <"$seed/MANIFEST")
digest=${digest%% *}
verify_binary_seed "$seed" "$digest"

env -u TAR_OPTIONS LC_ALL=C tar -C "$seed" --format=ustar --sort=name --mtime="@${SOURCE_DATE_EPOCH:-0}" \
  --owner=0 --group=0 --numeric-owner -cf - . | env -u GZIP gzip -n >"$archive"
if [[ -n ${YERUX_SIGN_AGENT_SOCK:-} ]]; then
  # the key is loaded in an ssh-agent (ssh-add asked the passphrase there); sign through it
  SSH_AUTH_SOCK=$YERUX_SIGN_AGENT_SOCK ssh-keygen -q -Y sign -U -f "$private_key.pub" -n "$namespace" "$archive"
else
  ssh-keygen -q -Y sign -f "$private_key" -n "$namespace" "$archive"
fi
(cd "$(dirname "$archive")" && sha256sum -- "$(basename "$archive")" >"$(basename "$archive").sha256")
# the key that signed must be the one the repository publishes
if ! "$seed_root/tools/verify_seed.sh" "$archive" >/dev/null; then
  rm -f -- "$archive" "$archive.sig" "$archive.sha256"
  die "the signature does not verify with $public_key_file: it is not the public half of $private_key"
fi
printf 'archive:          %s\nsignature:        %s.sig\nchecksum:         %s.sha256\nmanifest sha256:  %s\n' \
  "$archive" "$archive" "$archive" "$digest"
