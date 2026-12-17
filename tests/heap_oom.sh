#!/usr/bin/env bash
# Limit only the generated programs. The compiler and QEMU need more address space.
set -euo pipefail
cd "$(dirname "$0")/.."
source tests/native_bin.sh
Y=$(native_bin)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ulimit -c 0

cat >"$tmp/list.yx" <<'YX'
fn main() {
  var xs = List<Int>.new()
  while true { xs.push(1) }
}
YX
cat >"$tmp/string.yx" <<'YX'
fn main() {
  var s = String.new()
  while true { s.push_str("abcdefghijklmnopqrstuvwxyz") }
}
YX
# No real memory pressure under emulation. This request exceeds the guest
# address space. A recoverable worker must not turn OOM into a successful join.
cat >"$tmp/worker.yx" <<'YX'
fn main() {
  scope {
    let worker = spawn move { unsafe {
      let bytes = __alloc(4611686018427387904)
      __free(bytes)
    } }
    print(worker.join().is_err())
  }
}
YX

check() {
  local name=$1 route=$2 status=0
  shift 2
  "$Y" build "$tmp/$name.yx" "$@" -o "$tmp/bin"
  (
    if [[ $route == a64 ]]; then
      exec timeout -k 2 15 qemu-aarch64 "$tmp/bin"
    fi
    ulimit -v 32768 || exit 2
    exec timeout -k 2 15 "$tmp/bin"
  ) >"$tmp/out" 2>"$tmp/err" || status=$?
  if [[ $status != 101 || -s $tmp/out ]] || ! cmp -s tests/expected/heap_oom.err "$tmp/err"; then
    echo "FAIL $route/$name: exit $status (expected 101), stdout and stderr follow"
    cat "$tmp/out" "$tmp/err"
    exit 1
  fi
  echo "PASS $route/$name"
}

for name in list string worker; do
  check "$name" ir --native
  check "$name" direct --direct
done
if command -v qemu-aarch64 >/dev/null; then
  check worker a64 --target aarch64
else
  echo "SKIP a64/worker (qemu-aarch64 unavailable)"
fi

# Inject ENOMEM in the guest without limiting the emulator's own JIT or heap.
if python3 -c 'import unicorn' 2>/dev/null; then
  "$Y" build "$tmp/list.yx" --target aarch64 -o "$tmp/list.a64"
  timeout -k 2 30 python3 - "$tmp/list.a64" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, "tests")
import a64_emu

golden = Path("tests/expected/heap_oom.err").read_bytes()
for limit in (0, 1):
    result = a64_emu.emulate(Path(sys.argv[1]).read_bytes(), fail_mmap_after=limit)
    if result != (101, b"", golden, None):
        raise SystemExit(f"FAIL a64/list with {limit} mappings: {result!r}")
    print(f"PASS a64/list with {limit} mappings")
PY
else
  echo "SKIP a64/list (unicorn unavailable)"
fi
