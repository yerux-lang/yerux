#!/bin/sh
# Compare the two native routes of the selfhost driver: the default build (direct emission) against `--native` (the IR pipeline).
# Stdout, stderr and exit code must be equal. tests/native_matrix.sh does the same over the whole corpus and against the goldens.
# usage: tests/compare.sh [files...]   (default: examples 01,03,04,05 and tests/*.yx)   Y selects the driver.
cd "$(dirname "$0")/.." || exit 2
ROOT=$PWD
. tests/native_bin.sh
Y=${Y:-$(native_bin)} || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
[ $# -eq 0 ] && set -- examples/01_lists.yx examples/03_conditional_move.yx examples/04_shapes.yx examples/05_owned_struct.yx tests/*.yx
fail=0
for f in "$@"; do
  $Y build "$f" -o "$T/d.bin" >/dev/null 2>&1 || { echo "FAIL (direct build) $f"; fail=1; continue; }
  $Y build "$f" -o "$T/n.bin" --native >"$T/nb.err" 2>&1 || { grep -q "native backend:" "$T/nb.err" && { echo "skip $f (native: unsupported)"; continue; }; echo "FAIL (ir build) $f: $(head -1 "$T/nb.err")"; fail=1; continue; }
  "$T/d.bin" >"$T/d.out" 2>"$T/d.err"; ed=$?
  "$T/n.bin" >"$T/n.out" 2>"$T/n.err"; en=$?
  if [ $ed -eq $en ] && cmp -s "$T/d.out" "$T/n.out" && cmp -s "$T/d.err" "$T/n.err"; then
    echo "ok   $f (exit $ed)"
  else
    echo "FAIL $f (direct exit $ed, ir exit $en)"; fail=1
  fi
done
exit $fail
