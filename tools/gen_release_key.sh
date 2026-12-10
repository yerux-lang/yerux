#!/usr/bin/env bash
# Make the Ed25519 key that signs binary seeds. The private half stays outside the repository (mode 600); only the
# public half is written to keys/, to be committed. An existing key is never overwritten.
#
#   tools/gen_release_key.sh                  asks for a passphrase
#   tools/gen_release_key.sh --no-passphrase  for rehearsals and unattended signing
source "$(dirname "${BASH_SOURCE[0]}")/seed_keys.sh"

passphrase=()
case "${1:-}" in
  "") ;;
  --no-passphrase) passphrase=(-N "") ;;
  *) die "usage: gen_release_key.sh [--no-passphrase]" ;;
esac
[[ $# -le 1 ]] || die "usage: gen_release_key.sh [--no-passphrase]"
require_outside_checkouts "$key_dir"
[[ ! -e $private_key && ! -L $private_key && ! -e $private_key.pub ]] || die "$private_key already exists; move it away first"
[[ ! -e $public_key_file ]] || die "$public_key_file already exists; remove it first to rotate the key"

umask 077
mkdir -p -- "$key_dir"
chmod 700 "$key_dir"
ssh-keygen -q -t ed25519 -C "" "${passphrase[@]}" -f "$private_key"
chmod 600 "$private_key"
mkdir -p -- "$(dirname "$public_key_file")"
awk '{ print $1, $2 }' "$private_key.pub" >"$public_key_file"
chmod 644 "$public_key_file"
read_public_key
printf 'private key: %s (back it up; it never enters the repository)\npublic key:  %s\n%s\n' \
  "$private_key" "$public_key_file" "$pinned_key"
