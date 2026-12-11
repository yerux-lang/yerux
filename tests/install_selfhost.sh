#!/usr/bin/env bash
# Historical release fallback in install.sh, with a stand-in seed signed by a throwaway key. It must
# refuse. Needs ssh-keygen and curl; builds nothing.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
export YERUX_KEY_DIR=$tmp/keys YERUX_PUBLIC_KEY=$tmp/seed.pub
source selfhost/binary-seed.sh
failures=0
fail() { echo "install selfhost: $*" >&2; failures=$((failures + 1)); }

# the installer carries the key the repository publishes
grep -qF "seed_public_key='$(cat keys/yerux-seed.pub)'" install.sh || fail 'install.sh does not hold keys/yerux-seed.pub'

mkdir -p "$tmp/install/runtime/std"
for stage in "${binary_seed_stages[@]}"; do cp "$(type -P true)" "$tmp/install/$stage"; done
echo ast >"$tmp/install/runtime/native-library.ast"
echo '// prelude' >"$tmp/install/runtime/prelude_map.yx"
echo '// io' >"$tmp/install/runtime/std/io.yx"
if [[ $(uname -sm) != 'Linux x86_64' ]]; then echo "install selfhost: skipped (not an x86-64 Linux host)"; exit 0; fi
pack_binary_seed "$tmp/install" "$tmp/seed" 1.2.3 0000000000000000000000000000000000000000 >/dev/null || exit 1
tools/gen_release_key.sh --no-passphrase >"$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }
tools/sign_seed.sh "$tmp/seed" "$tmp/seed.tar.gz" >"$tmp/log" 2>&1 || { cat "$tmp/log"; exit 1; }

# $1: prefix, $2: archive; the rest are environment settings
install() {
  local prefix=$1 archive=$2
  shift 2
  env -u YERUX_SELFHOST YERUX_SEED_URL="file://$archive" YERUX_SEED_PUBKEY="$tmp/seed.pub" "$@" \
    sh install.sh --prefix "$prefix" >"$tmp/log" 2>&1
}
refuses() {
  local what=$1 expected=$2
  shift 2
  if install "$tmp/refused" "$@"; then fail "accepted $what"; fi
  grep -qF "$expected" "$tmp/log" || { cat "$tmp/log"; fail "$what: expected \"$expected\""; }
  [[ ! -e $tmp/refused/lib/yerux-self && ! -e $tmp/refused/bin/yerux-self ]] || fail "$what: left something installed"
  rm -rf -- "${tmp:?}/refused"
}

install "$tmp/ok" "$tmp/seed.tar.gz" YERUX_VERSION=1.2.3 || { cat "$tmp/log"; fail 'a good seed'; }
[[ -x $tmp/ok/bin/yerux-self && -L $tmp/ok/bin/yerux-self && -f $tmp/ok/lib/yerux-self/runtime/std/io.yx ]] ||
  fail 'the installation is incomplete'
[[ -x $tmp/ok/bin/yerux && -L $tmp/ok/bin/yerux ]] || fail 'missing the default yerux command'
if grep -qi 'C compiler found' "$tmp/log"; then fail 'warned about cc'; fi
install "$tmp/ok" "$tmp/seed.tar.gz" || { cat "$tmp/log"; fail 'installing over an installation'; }

refuses 'a seed that is not published' 'no signed selfhost seed for yerux 9.9.9' "$tmp/none.tar.gz" YERUX_VERSION=9.9.9
refuses 'the wrong version' 'the seed is of yerux 1.2.3, not 1.2.4' "$tmp/seed.tar.gz" YERUX_VERSION=1.2.4
refuses 'another MANIFEST digest' 'MANIFEST SHA-256 mismatch' "$tmp/seed.tar.gz" \
  YERUX_SEED_MANIFEST_SHA256=0000000000000000000000000000000000000000000000000000000000000000
cp "$tmp/seed.tar.gz" "$tmp/changed.tar.gz"
cp "$tmp/seed.tar.gz.sig" "$tmp/changed.tar.gz.sig"
printf 'x' >>"$tmp/changed.tar.gz"
refuses 'a changed archive' 'bad signature' "$tmp/changed.tar.gz"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$tmp/other_key"
awk '{ print $1, $2 }' "$tmp/other_key.pub" >"$tmp/other.pub"
refuses 'a key that did not sign' 'bad signature' "$tmp/seed.tar.gz" YERUX_SEED_PUBKEY="$tmp/other.pub"

# signed, but not what its MANIFEST says
resign() {
  tar -C "$tmp/tampered" -czf "$tmp/$1" . && ssh-keygen -q -Y sign -f "$tmp/keys/seed_ed25519" -n yerux-binary-seed-v1 "$tmp/$1"
}
cp -R "$tmp/seed" "$tmp/tampered"
echo changed >>"$tmp/tampered/runtime/std/io.yx"
resign edited.tar.gz
refuses 'a file the MANIFEST does not match' "differ from its MANIFEST" "$tmp/edited.tar.gz"
rm -rf -- "${tmp:?}/tampered"; cp -R "$tmp/seed" "$tmp/tampered"
echo extra >"$tmp/tampered/extra"
resign extra.tar.gz
refuses 'an unlisted file' 'does not list' "$tmp/extra.tar.gz"
rm -f -- "$tmp/tampered/extra"; ln -s /etc/hostname "$tmp/tampered/link"
resign link.tar.gz
refuses 'a symbolic link' 'other than files and directories' "$tmp/link.tar.gz"

((failures == 0)) && echo "install selfhost: install and reinstall ok; 8 refusals ok"
exit $((failures != 0))
