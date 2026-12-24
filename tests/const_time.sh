#!/usr/bin/env bash
# The functions of std.hash and std.crypto that handle secrets must hold no division instruction in the default x86-64
# backend: its time can depend on the value divided (docs/DESIGN-TLS.md). Divisions by powers of two below 2^32 are
# shifts; anything else, such as a remainder by 4294967296, would show here.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
command -v objdump >/dev/null || { echo "const_time: no objdump, skipped"; exit 0; }
[[ $(uname -m) == x86_64 ]] || { echo "const_time: not x86-64, skipped"; exit 0; }
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/ct.yx" <<'YX'
import std.crypto
import std.hash

fn main() {
  let key = crypto.hkdf_sha256_extract("salt", "input")
  let sealed = crypto.chacha20_poly1305_seal(key, "123456789012", "", "text")
  let shared = crypto.x25519(key, crypto.x25519_public_key(key))
  print("{sealed.len()} {shared.is_some()} {hash.sha384(key)} {hash.sha512(key)} {hash.hmac_sha256("key", "text")}")
}
YX
"$driver" build "$tmp/ct.yx" --dwarf -o "$tmp/ct" >/dev/null
objdump -d "$tmp/ct" >"$tmp/code"
failures=0
for name in std__hash__sha256_compress std__hash__sha512_compress std__crypto__quarter std__crypto__poly1305 \
    std__crypto__field_mul std__crypto__ladder; do
  grep -q "<$name>:\$" "$tmp/code" || { echo "const_time: $name is not in the program"; failures=1; }
done
# sha256_digest and finish divide by constants of the message LENGTH, which is not secret
found=$(awk '/^[0-9a-f]+ <.*>:$/ { f = substr($2, 2, length($2) - 3) }
  /\ti?div[bwlq]?[ \t]/ && f ~ /^std__(hash|crypto)__/ && f != "std__hash__sha256_digest" && f != "std__crypto__finish" { print f }' \
  "$tmp/code" | sort | uniq -c)
if [[ -n $found ]]; then
  printf 'const_time: division instructions in:\n%s\n' "$found"
  failures=1
fi
[[ $failures == 0 ]] && echo "const_time: no division in the functions that handle secrets"
