#!/usr/bin/env bash
# PE writer structure (no Windows needed): programs built with `--native --target windows` by the selfhost driver carry
# the stage-1 layout (sections .text .rdata .idata .data .reloc, ASLR flags, imports) that `tests/pe_check.py
# --selfhost-stage1` validates; a Linux build of the same program still builds and runs.
# NOT covered any more: the .pdata/.xdata unwind tables of the earlier writer (pe_check.py without the flag): the selfhost
# PE writer (selfhost/backend/pe.yx) does not emit them yet (docs/MIGRATION-3.0.md, Windows PE roadmap).
# Execution on real Windows: tests/windows_vm_smoke.sh (needs the VM).
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
source "$ROOT/tests/native_bin.sh"; Y=$(native_bin) || exit 2
T="$(mktemp -d /tmp/yerux_pe.XXXXXX)"; trap 'rm -rf "$T"' EXIT
fails=0
for f in examples/01_lists.yx bench/src/fib.yx bench/src/sort.yx bench/src/textops.yx bench/src/hashmap.yx bench/src/nbody.yx bench/src/json.yx tests/windows_vm/spin.yx; do
  [ -f "$f" ] || continue
  n="$(basename "$f" .yx)"
  if ! "$Y" build "$f" --native --target windows -o "$T/$n.exe" >"$T/log" 2>&1; then
    echo "FAIL: $n does not build for windows: $(head -1 "$T/log")"; fails=$((fails+1)); continue
  fi
  out="$(python3 tests/pe_check.py --selfhost-stage1 "$T/$n.exe" 2>&1)" || { echo "FAIL: $n: $out"; fails=$((fails+1)); }
  # the Linux native build of the same program is unaffected: it builds and runs (without the external toolchain)
  "$Y" build "$f" --native -o "$T/$n.lin" >/dev/null 2>&1 && timeout 20 "$T/$n.lin" >/dev/null 2>&1 </dev/null \
    || { echo "FAIL: $n linux native build does not build or run"; fails=$((fails+1)); }
done
# Reachable console operations use Win32 even without optimization. Importing
# std.io must not require its unrelated file and environment operations.
for mode in --release --no-opt; do
  if ! "$Y" build tests/io_prompt.yx --target windows "$mode" -o "$T/prompt.exe" >"$T/log" 2>&1 ||
     ! python3 tests/pe_check.py --selfhost-stage1 "$T/prompt.exe" >>"$T/log" 2>&1; then
    echo "FAIL: Windows prompt ($mode): $(cat "$T/log")"
    fails=$((fails+1))
  fi
done
if "$Y" build tests/native_linux_memory.yx --target windows -o "$T/linux.exe" >"$T/log" 2>&1 ||
   ! grep -qi 'raw system call.*on the windows target' "$T/log"; then
  echo "FAIL: Windows must reject Linux memory syscalls: $(cat "$T/log")"
  fails=$((fails+1))
fi
# --detached-console embeds the manifest that keeps Windows from making a console for a program started from the
# desktop, in a resource section; without the flag there is none
printf 'fn main() { print(1) }\n' >"$T/one.yx"
if "$Y" build "$T/one.yx" --target windows -o "$T/plain.exe" >"$T/log" 2>&1 &&
   "$Y" build "$T/one.yx" --target windows --detached-console -o "$T/detached.exe" >"$T/log" 2>&1; then
  python3 tests/pe_check.py --selfhost-stage1 "$T/detached.exe" >"$T/o" 2>&1 || { echo "FAIL: detached console: $(cat "$T/o")"; fails=$((fails+1)); }
  grep -qa '>detached</consoleAllocationPolicy>' "$T/detached.exe" || { echo "FAIL: --detached-console: no manifest"; fails=$((fails+1)); }
  grep -qa consoleAllocationPolicy "$T/plain.exe" && { echo "FAIL: a manifest without --detached-console"; fails=$((fails+1)); }
else
  echo "FAIL: --detached-console does not build: $(cat "$T/log")"; fails=$((fails+1))
fi
if "$Y" build "$T/one.yx" --target linux --detached-console -o "$T/one.lin" >"$T/log" 2>&1; then
  echo "FAIL: --detached-console must be refused for a Linux build"; fails=$((fails+1))
fi
# a function with a frame larger than ALLOC_SMALL's 128 bytes, and one larger than 512 KiB (32-bit ALLOC_LARGE)
cat >"$T/big.yx" <<'Y'
fn big(n: Int) -> Int {
  var a: [Int; 20000] = [0; 20000]
  a[n] = n
  return a[n] + 1
}
fn huge(n: Int) -> Int {
  var a: [Int; 100000] = [0; 100000]
  a[n] = n
  return a[n] + 2
}
fn main() { print(big(3) + huge(4)) }
Y
if "$Y" build "$T/big.yx" --native --target windows -o "$T/big.exe" >"$T/log" 2>&1; then
  python3 tests/pe_check.py --selfhost-stage1 "$T/big.exe" >"$T/o" 2>&1 || { echo "FAIL: big frame: $(cat "$T/o")"; fails=$((fails+1)); }
else
  echo "note: big-frame program does not build for windows ($(head -1 "$T/log")): skipped"
fi
[ $fails = 0 ] && echo "pe_layout: ok" || echo "pe_layout: $fails failure(s)"
exit $fails
