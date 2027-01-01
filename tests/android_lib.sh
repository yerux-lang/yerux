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
# the functions of `extern` are imports, from the libraries of `link` by the names Android has for them
if "$driver" build tests/android/extern.yx --target android-arm64 -o "$tmp/extern.so" >"$tmp/err" 2>&1; then
  python3 tests/android_lib.py "$tmp/extern.so" >"$tmp/imports" || { bad "extern library"; cat "$tmp/imports"; }
  grep -qx 'needed: liblog.so libc.so libandroid.so libm.so' "$tmp/imports" &&
    grep -q '^imports: strlen sqrt getpid __android_log_print __android_log_write ' "$tmp/imports" ||
    { bad "imports"; cat "$tmp/imports"; }
else
  bad "build extern"; cat "$tmp/err"
fi
# `android_create` and the callbacks it sets, called as the system calls them
if "$driver" build tests/android/callbacks.yx --target android-arm64 -o "$tmp/callbacks.so" >"$tmp/err" 2>&1; then
  python3 tests/android_lib.py "$tmp/callbacks.so" tests/android/callbacks.out tests/android/callbacks.err 101 ||
    bad "callbacks"
else
  bad "build callbacks"; cat "$tmp/err"
fi
# the same from a module, as a library of windows declares it
if "$driver" build tests/android/hooked.yx --target android-arm64 -o "$tmp/hooked.so" >"$tmp/err" 2>&1; then
  python3 tests/android_lib.py "$tmp/hooked.so" tests/android/callbacks.out tests/android/hooked.err 101 ||
    bad "callbacks of a module"
else
  bad "build callbacks of a module"; cat "$tmp/err"
fi
# the program that draws builds; what it does is checked on an emulator (tools/android_window.sh)
"$driver" build tests/android/window.yx --target android-arm64 -o "$tmp/window.so" >"$tmp/err" 2>&1 ||
  { bad "build window"; cat "$tmp/err"; }
"$driver" build tests/android/lib.yx --target android-arm64 --dwarf -o "$tmp/no.so" >"$tmp/err" 2>&1 && bad "--dwarf accepted"
[[ $fails == 0 ]] || { echo "android_lib: $fails failure(s)"; exit 1; }
echo "android_lib: ok"
