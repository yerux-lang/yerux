#!/usr/bin/env bash
# `--target macos-arm64` and `macos-x86_64` (experimental). tests/macho_check.py checks the structure and signature of the files; with
# qemu-aarch64 (QEMU, or on PATH) every program of the tests/macos*.list tables also runs under tests/macho_run.py, which stands in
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

# a Windows library named by an imported module is not loaded, and what it declares and nothing calls is a weak import
for t in macos-arm64 macos-x86_64; do
  "$Y" build tests/mod_ok/link_dll_unused/main.yx --target $t -o "$T/dll" >"$T/log" 2>&1 || note "$t dll: $(head -3 "$T/log")"
  grep -q "kernel32.dll" "$T/dll" && note "$t: the program asks for kernel32.dll"
done
"$Y" build tests/mod_ok/link_dll_unused/main.yx --target macos-arm64 -o "$T/dll" >/dev/null 2>&1 \
  && python3 -B tests/macho_check.py "$T/dll" || note "macos-arm64 dll"

# what is not supported is an error that says so, and writes no file
refused() { # status, text in the message, arguments
  local want=$1 text=$2; shift 2
  "$Y" "$@" >"$T/log" 2>&1; local got=$?
  [ $got = "$want" ] && grep -q -- "$text" "$T/log" || note "$* (status $got): $(head -3 "$T/log")"
  [ ! -e "$T/no" ] || note "$* wrote a file"
}
refused 2 "experimental" run tests/macos_hello.yx --target macos-arm64
refused 2 "experimental" build tests/macos_hello.yx --target macos-arm64 --dwarf -o "$T/no"

# the Intel target: the file is made, the same twice, and what it does not support is refused; only macos-x64-run runs it
"$Y" build tests/macos_hello.yx --target macos-x86_64 -o "$T/intel" >"$T/log" 2>&1 || note "macos-x86_64: $(head -3 "$T/log")"
[ -x "$T/intel" ] && [ "$(od -An -tx1 -N8 "$T/intel" | tr -d ' ')" = cffaedfe07000001 ] || note "macos-x86_64: not an executable Mach-O"
"$Y" build tests/macos_hello.yx --target macos-x86_64 -o "$T/again" >/dev/null 2>&1 && cmp -s "$T/intel" "$T/again" \
  || note "macos-x86_64: two builds of the same program differ"
refused 2 "experimental" run tests/macos_hello.yx --target macos-x86_64
refused 2 "experimental" build tests/macos_hello.yx --target macos-x86_64 --dwarf -o "$T/no"

QEMU=${QEMU:-$(command -v qemu-aarch64)}
if [ -n "$QEMU" ]; then
  python3 -B tests/macos_table.py "$Y" --emulate "$QEMU" || note "programs under the emulator"
else echo "macho: qemu-aarch64 not found, the programs were not run"; fi

[ $fails = 0 ] && echo "macho: ok" || echo "macho: $fails failure(s)"
[ $fails = 0 ]
