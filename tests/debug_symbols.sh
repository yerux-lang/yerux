#!/usr/bin/env bash
# Debug information of the targets gdb_native.sh does not cover: DWARF lines and functions on AArch64 and the COFF
# symbol table of a Windows executable (docs/DEBUGGING.md). Needs readelf and objdump; the AArch64 program is also run
# and its unwind table checked when qemu-aarch64 is on PATH or named by QEMU_A64.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
command -v readelf >/dev/null && command -v objdump >/dev/null || { echo "debug_symbols: skipped (no binutils)"; exit 0; }
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
bad() { echo "FAIL $*"; fails=$((fails+1)); }
build() { "$driver" build tests/gdb/calls.yx "$@" >/dev/null 2>"$tmp/err" || { bad "build $*"; cat "$tmp/err"; return 1; }; }
want='14 55'
qemu=${QEMU_A64:-$(command -v qemu-aarch64 || true)}

for mode in --dwarf --debug; do
  build --target aarch64 "$mode" -o "$tmp/a64" || continue
  readelf -sW "$tmp/a64" >"$tmp/symbols"
  for name in many square main; do
    grep -qE " FUNC +GLOBAL .* $name\$" "$tmp/symbols" || bad "aarch64 $mode: no symbol $name"
  done
  readelf --debug-dump=info "$tmp/a64" >"$tmp/info"
  grep -q 'DW_TAG_subprogram' "$tmp/info" && grep -qE 'DW_AT_name +: square' "$tmp/info" || bad "aarch64 $mode: no function entry"
  readelf --debug-dump=decodedline "$tmp/a64" >"$tmp/lines"
  for line in 5 8 9 15 17; do
    grep -qE "calls\.yx +$line +0x" "$tmp/lines" || bad "aarch64 $mode: no line $line"
  done
  functions=$(grep -c ' FUNC ' "$tmp/symbols")
  [[ $(readelf --debug-dump=frames "$tmp/a64" | grep -c ' FDE ') == "$functions" ]] || bad "aarch64 $mode: a function without unwind table"
  if [[ -n $qemu ]]; then
    [[ $("$qemu" "$tmp/a64") == "$want" ]] || bad "aarch64 $mode: wrong output"
    timeout 300 python3 -I tests/a64_unwind.py "$qemu" "$tmp/a64" >"$tmp/unwind" 2>&1 || { bad "aarch64 $mode: unwinding"; cat "$tmp/unwind"; }
  fi
done
# without the flags there are no sections at all
build --target aarch64 -o "$tmp/plain" && { readelf -h "$tmp/plain" | grep -qE 'Number of section headers: +0$' || bad "aarch64: sections without --dwarf"; }

if objdump -i 2>/dev/null | grep -q pei-x86-64; then
  if build --target windows --debug -o "$tmp/debug.exe" && build --target windows --no-opt -o "$tmp/plain.exe"; then
    objdump -t "$tmp/debug.exe" >"$tmp/coff"
    for name in many square main std__print_owned; do
      grep -qE "\(sec +1\).* 0x[0-9a-f]+ $name\$" "$tmp/coff" || bad "windows: no symbol $name"
    done
    objdump -t "$tmp/plain.exe" | grep -q ' main$' && bad "windows: symbols without --debug"
    # the table is all --debug adds to the --no-opt image: only the two header fields that point at it differ
    size=$(stat -c %s "$tmp/plain.exe")
    changed=$(cmp -l "$tmp/plain.exe" <(head -c "$size" "$tmp/debug.exe") | awk '$1 < 141 || $1 > 148' | wc -l)
    [[ $changed == 0 ]] || bad "windows: --debug changed $changed bytes of the image"
  fi
fi
"$driver" build tests/gdb/calls.yx --target windows --dwarf -o "$tmp/no.exe" >/dev/null 2>"$tmp/err" && bad "windows: --dwarf accepted"
grep -q 'for Windows, --debug adds a symbol table' "$tmp/err" || bad "windows: --dwarf message"

[[ $fails == 0 ]] || { echo "debug_symbols: $fails failure(s)"; exit 1; }
if [[ -n $qemu ]]; then echo "debug_symbols: ok"; else echo "debug_symbols: ok (no qemu-aarch64: nothing was run)"; fi
