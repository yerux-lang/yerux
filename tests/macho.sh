#!/usr/bin/env bash
# `--target macos-arm64` (experimental). tests/macho_check.py checks the structure and signature of the files; with
# qemu-aarch64 (QEMU, or on PATH) every program of tests/macos.list also runs under tests/macho_run.py, which stands in
# for libSystem. None of this is macOS: the CI job macos-arm64-run is.
# `macho.sh --build DIR` only builds the programs and their expected results for that job.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
source "$ROOT/tests/native_bin.sh"; Y=$(native_bin) || exit 2
if [ "$1" = --build ]; then exec python3 -B tests/macos_table.py "$Y" --build "$2"; fi
T="$(mktemp -d /tmp/yerux_macho.XXXXXX)"; trap 'rm -rf "$T"' EXIT
fails=0
note() { echo "FAIL: $*"; fails=$((fails+1)); }

# code above 4 KiB, a data segment past a page and many signature blocks
{ echo 'fn main() {'; for i in $(seq 1500); do echo "  print(\"line $i of many\")"; done; echo '}'; } > "$T/many.yx"
for f in tests/macos_hello.yx tests/macos_values.yx "$T/many.yx"; do
  n=$(basename "$f" .yx)
  if ! "$Y" build "$f" --target macos-arm64 -o "$T/$n" >"$T/log" 2>&1; then
    note "$n does not build: $(head -3 "$T/log")"; continue
  fi
  [ -x "$T/$n" ] || note "$n is not executable"
  python3 -B tests/macho_check.py "$T/$n" || note "$n"
done
"$Y" build tests/macos_hello.yx --target macos-arm64 -o "$T/again" >/dev/null 2>&1 && cmp -s "$T/macos_hello" "$T/again" \
  || note "two builds of the same program differ"

# what is not supported is an error that says so, and writes no file
refused() { # status, text in the message, arguments
  local want=$1 text=$2; shift 2
  "$Y" "$@" >"$T/log" 2>&1; local got=$?
  [ $got = "$want" ] && grep -q -- "$text" "$T/log" || note "$* (status $got): $(head -3 "$T/log")"
  [ ! -e "$T/no" ] || note "$* wrote a file"
}
refused 1 "threads on macOS" build tests/conc_spawn.yx --target macos-arm64 -o "$T/no"
refused 1 "extern functions on macOS" build tests/conc_ffi_libc.yx --target macos-arm64 -o "$T/no"
refused 2 "experimental" run tests/macos_hello.yx --target macos-arm64
refused 2 "experimental" build tests/macos_hello.yx --target macos-arm64 --debug -o "$T/no"
refused 2 "experimental" build tests/macos_hello.yx --target macos-arm64 --dwarf -o "$T/no"

QEMU=${QEMU:-$(command -v qemu-aarch64)}
if [ -n "$QEMU" ]; then
  python3 -B tests/macos_table.py "$Y" --emulate "$QEMU" || note "programs under the emulator"
else echo "macho: qemu-aarch64 not found, the programs were not run"; fi

[ $fails = 0 ] && echo "macho: ok" || echo "macho: $fails failure(s)"
[ $fails = 0 ]
