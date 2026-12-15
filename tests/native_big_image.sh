#!/usr/bin/env bash
# Regression: a native x86-64 image whose code is larger than 2 MiB must still run. The writable runtime segment used to sit
# at 0x600000, inside such an image, and the first heap access jumped into zeros (SIGSEGV on a valid program).
#
#   tests/native_big_image.sh        Y selects the compiler (default target/selfhost-native/yerux-self)
set -euo pipefail
cd "$(dirname "$0")/.."
Y=${Y:-$PWD/target/selfhost-native/yerux-self}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
n=2400
{
  for ((i = 0; i < n; i++)); do
    echo "fn f$i(a: Int, b: Int) -> Int { var s = a * $((i + 3)) + b; for k in 0..3 { s = s * 7 + k * $i + (a - b) / 5; if s % 3 == 1 { s = s + a * b } else { s = s - $i } } print_if(s % 1000003 == -1, \"x{s}\") return s % 1000003 }"
  done
  echo 'fn print_if(c: Bool, text: String) { if c { print(text) } }'
  for ((g = 0; g < n / 100; g++)); do
    echo "fn g$g(total: Int) -> Int { var t = total"
    for ((i = g * 100; i < g * 100 + 100; i++)); do echo "  t = t + f$i(t % 100, $i)"; done
    echo "  return t % 1000003 }"
  done
  echo 'fn main() {'
  echo '  var total = 0'
  echo '  var list = List<Int>.new()'
  for ((g = 0; g < n / 100; g++)); do echo "  total = g$g(total)"; done
  echo '  list.push(total)'
  echo '  print("{list.len()} {total >= 0}")'
  echo '}'
} >"$tmp/big.yx"
"$Y" build "$tmp/big.yx" --native -o "$tmp/big" >/dev/null
size=$(stat -c %s "$tmp/big")
if [ "$size" -le $((2 * 1024 * 1024)) ]; then
  echo "native_big_image: the image is only $size bytes; make the program bigger" >&2
  exit 1
fi
out=$("$tmp/big")
if [ "$out" != "1 true" ]; then echo "native_big_image: unexpected output '$out'" >&2; exit 1; fi
echo "native_big_image: OK ($size bytes)"
