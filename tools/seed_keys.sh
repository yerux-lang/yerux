# Shared by gen_release_key.sh, sign_seed.sh and verify_seed.sh (sourced, not run).
#
#   YERUX_KEY_DIR      where the private key lives         (default ~/.yerux-keys)
#   YERUX_PUBLIC_KEY   the public key file in the checkout (default keys/yerux-seed.pub)
set -euo pipefail
seed_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
key_dir=$(realpath -m -- "${YERUX_KEY_DIR:-$HOME/.yerux-keys}")
private_key=$key_dir/seed_ed25519
public_key_file=$(realpath -m -- "${YERUX_PUBLIC_KEY:-$seed_root/keys/yerux-seed.pub}")
signer=yerux-seed
namespace=yerux-binary-seed-v1

die() { printf '%s: %s\n' "$(basename "$0")" "$*" >&2; exit 1; }

# a private key under a checkout is one `git add` away from being published
require_outside_checkouts() {
  local checkout
  while IFS= read -r checkout; do
    case "$1/" in "$checkout"/*) die "the private key directory $1 is inside the checkout $checkout" ;; esac
  done < <(printf '%s\n' "$seed_root"; git -C "$seed_root" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
}

# `ssh-ed25519 BASE64`, with no comment: what binary-seed.sh and the release workflow accept
read_public_key() {
  [[ -f $public_key_file ]] || die "no public key at $public_key_file (tools/gen_release_key.sh makes one)"
  pinned_key=$(<"$public_key_file")
  [[ $pinned_key =~ ^ssh-ed25519\ [A-Za-z0-9+/]+=*$ ]] || die "$public_key_file is not one ssh-ed25519 key without a comment"
}
