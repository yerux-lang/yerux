#!/usr/bin/env bash
# The release-key scripts in tools/, on a stand-in seed and a throwaway key: signing, verification, unpacking and
# what they must refuse. Needs ssh-keygen and python3; builds nothing.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
export YERUX_KEY_DIR=$tmp/keys YERUX_PUBLIC_KEY=$tmp/public/seed.pub
source selfhost/binary-seed.sh
failures=0
fail() { echo "seed signing: $*" >&2; failures=$((failures + 1)); }
refuses() { local what=$1; shift; if "$@" >"$tmp/log" 2>&1; then fail "accepted $what"; fi; }

# a stand-in installation: the manifest only asks for x86-64 executables and a runtime
mkdir -p "$tmp/install/runtime/std"
for stage in "${binary_seed_stages[@]}"; do cp "$(type -P true)" "$tmp/install/$stage"; done
echo ast >"$tmp/install/runtime/native-library.ast"
echo '// prelude' >"$tmp/install/runtime/prelude_map.yx"
echo '// io' >"$tmp/install/runtime/std/io.yx"
if [[ $(od -An -tx1 -j18 -N2 "$tmp/install/lexer" | tr -d ' \n') != 3e00 ]]; then
  echo "seed signing: skipped (not an x86-64 host)"; exit 0
fi
pack_binary_seed "$tmp/install" "$tmp/seed" 1.0.0 0000000000000000000000000000000000000000 >/dev/null || exit 1

refuses 'a key inside the checkout' env YERUX_KEY_DIR="$PWD/keys/private" tools/gen_release_key.sh --no-passphrase
tools/gen_release_key.sh --no-passphrase >"$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
[[ $(stat -c %a "$tmp/keys/seed_ed25519") == 600 ]] || fail 'private key is not mode 600'
[[ $(wc -w <"$tmp/public/seed.pub") == 2 ]] || fail 'public key file has more than type and key'
refuses 'overwriting a key' tools/gen_release_key.sh --no-passphrase

tools/sign_seed.sh "$tmp/seed" "$tmp/seed.tar.gz" >"$tmp/signed" 2>&1 || { cat "$tmp/signed"; exit 1; }
digest=$(sed -n 's/^manifest sha256: *//p' "$tmp/signed")
tools/verify_seed.sh "$tmp/seed.tar.gz" "$digest" "$tmp/unpacked" >"$tmp/log" 2>&1 || { cat "$tmp/log"; fail 'verification'; }
diff -r "$tmp/seed" "$tmp/unpacked" >/dev/null || fail 'the unpacked seed differs'
refuses 'a wrong manifest digest' tools/verify_seed.sh "$tmp/seed.tar.gz" "${digest//[0-9a-f]/0}" "$tmp/other"
[[ ! -e $tmp/other ]] || fail 'left an unverified seed behind'

cp "$tmp/seed.tar.gz" "$tmp/bad.tar.gz"; cp "$tmp/seed.tar.gz.sig" "$tmp/bad.tar.gz.sig"
printf 'x' >>"$tmp/bad.tar.gz"
cp "$tmp/seed.tar.gz.sha256" "$tmp/bad.tar.gz.sha256"
refuses 'a changed archive' tools/verify_seed.sh "$tmp/bad.tar.gz"
sha256sum <"$tmp/bad.tar.gz" >"$tmp/bad.tar.gz.sha256"
refuses 'a changed archive with a matching checksum' tools/verify_seed.sh "$tmp/bad.tar.gz"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$tmp/other_key"
awk '{ print $1, $2 }' "$tmp/other_key.pub" >"$tmp/other.pub"
refuses 'a signature by another key' env YERUX_PUBLIC_KEY="$tmp/other.pub" tools/verify_seed.sh "$tmp/seed.tar.gz"
refuses 'signing with a key the repository does not publish' \
  env YERUX_PUBLIC_KEY="$tmp/other.pub" tools/sign_seed.sh "$tmp/seed" "$tmp/again.tar.gz"
chmod 644 "$tmp/keys/seed_ed25519"
refuses 'a readable private key' tools/sign_seed.sh "$tmp/seed" "$tmp/third.tar.gz"

((failures == 0)) && echo "seed signing: key, sign, verify and unpack ok; 8 refusals ok"
exit $((failures != 0))
