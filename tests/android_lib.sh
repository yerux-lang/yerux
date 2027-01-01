#!/usr/bin/env bash
# `--target android-arm64`: the shared library read as a loader reads it and, when python3 has unicorn, its export run
# at an arbitrary address. On a device or emulator see docs/DESIGN-ANDROID.md.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
export YERUX_LOCS=1
command -v python3 >/dev/null || { echo "android_lib: skipped (no python3)"; exit 0; }
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
bad() { echo "FAIL $*"; fails=$((fails+1)); }
if "$driver" build tests/android/lib.yx --target android-arm64 -o "$tmp/libyerux.so" >"$tmp/err" 2>&1; then
  python3 tests/android_lib.py "$tmp/libyerux.so" tests/android/lib.out tests/android/lib.err 101 || bad "library"
  if command -v readelf >/dev/null; then
    readelf -aW "$tmp/libyerux.so" >/dev/null 2>"$tmp/err"
    [[ ! -s $tmp/err ]] || { bad "readelf"; cat "$tmp/err"; }
  fi
else
  bad "build"; cat "$tmp/err"
fi
# what a library cannot hold yet is refused, not miscompiled
printf 'extern "C" { fn abs(x: Int32) -> Int32 }\nfn main() { unsafe { print(abs(-3i32).to_int()) } }\n' >"$tmp/linked.yx"
printf 'fn main() {\n  scope {\n    let t = spawn move { return 1 }\n    let _n = t.join()\n  }\n}\n' >"$tmp/threads.yx"
for name in linked threads; do
  "$driver" build "$tmp/$name.yx" --target android-arm64 -o "$tmp/$name.so" >"$tmp/err" 2>&1 && bad "$name was accepted"
  grep -q 'in an Android library' "$tmp/err" || { bad "$name: message"; cat "$tmp/err"; }
done
"$driver" build tests/android/lib.yx --target android-arm64 --dwarf -o "$tmp/no.so" >"$tmp/err" 2>&1 && bad "--dwarf accepted"
[[ $fails == 0 ]] || { echo "android_lib: $fails failure(s)"; exit 1; }
echo "android_lib: ok"
