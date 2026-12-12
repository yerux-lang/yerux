#!/usr/bin/env bash
# Doc-tests: every ```yerux (or ```yx) block of docs/book/*.md, docs/TOUR.md, docs/GUIDE.md, docs/STDLIB.md and docs/WEB_GUIDE.md is compiled and run, so the
# documentation cannot drift from the compiler.
#
#   ```yerux                      must compile and run; exit code 0
#   ```yerux ignore               skipped (a fragment, or something that needs the outside world)
#   ```yerux check                must compile (type-check only), not run
#   ```yerux test                 a file of `test "name" { .. }` blocks: `yerux test` must pass
#   ```yerux error=some text      must be REJECTED by the compiler, and its message must contain "some text"
#   ```yerux exit=3               the program must exit with code 3
#   ```yerux args=a b             command-line arguments
#   ```yerux stdin=hello          standard input
#   ```yerux file=helper.yx       a module written next to the document's programs (imported with `import helper`), not run
#   ```output                     directly after a yerux block: its exact stdout (trailing newlines ignored)
#
# DOCTEST_BACKEND=native (default), c, selfhost-native, or selfhost (legacy C build mode).
# YERUX=path overrides the default executable. DOCTEST_FILTER=text narrows by filename or filename:line.
set -uo pipefail
cd "$(dirname "$0")/.."
backend_flags=()
case "${DOCTEST_BACKEND:-native}" in
  native) backend_flags+=(--native) ;;
  c) ;;
  selfhost-native) backend_flags+=(--native); YERUX="${YERUX:-target/selfhost/yerux-self}" ;;
  selfhost) backend_flags+=(--backend-c); YERUX="${YERUX:-target/selfhost/yerux-self}" ;;
  *) echo "doctests: expected DOCTEST_BACKEND=native, c, selfhost-native, or selfhost" >&2; exit 2 ;;
esac
if [ -z "${YERUX:-}" ]; then
  ROOT="$PWD"; source tests/native_bin.sh
  YERUX="$(native_bin)" || exit 2
fi
if ! command -v "$YERUX" > /dev/null; then
  echo "doctests: compiler not found: $YERUX" >&2
  exit 2
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

files=(docs/TOUR.md docs/GUIDE.md docs/STDLIB.md docs/WEB_GUIDE.md)
for f in docs/book/*.md; do [ -e "$f" ] && files+=("$f"); done

# 1. cut the documents into blocks: $tmp/<n>.yx, <n>.attrs, <n>.out (expected stdout, when given), <n>.id
awk -v dir="$tmp" '
BEGIN { n = 0; inb = 0; kind = "" }
FNR == 1 { inb = 0; pending = 0; last = 0; docn++; ddir = sprintf("%s/d%d", dir, docn); system("mkdir -p " ddir) }
{
  line = $0
  if (!inb) {
    if (line ~ /^```(yerux|yx)([ ,].*)?$/) {
      inb = 1; kind = "code"
      attrs = line; sub(/^```(yerux|yx)[ ,]*/, "", attrs)
      if (match(attrs, /(^|[ ,])file=[^ ,]+/)) {
        # a support file of the document (a module next to the main program), never run by itself
        name = substr(attrs, RSTART, RLENGTH); sub(/^.*file=/, "", name)
        f = ddir "/" name; printf "" > f; close(f); last = 0; fileblock = 1; next
      }
      fileblock = 0
      n++
      f = sprintf("%s/%04d", ddir, n)
      printf "" > (f ".yx"); print attrs > (f ".attrs"); print FILENAME ":" FNR > (f ".id")
      close(f ".attrs"); close(f ".id")
      last = n; next
    }
    if (line ~ /^```output[ ]*$/ && last > 0 && FNR <= lastend + 2) {
      inb = 1; kind = "out"; f = sprintf("%s/%04d", ddir, last); printf "" > (f ".out"); next
    }
  } else {
    if (line ~ /^```[ ]*$/) { inb = 0; lastend = FNR; if (kind == "out") last = 0; if (fileblock) close(f); else { close(f ".yx"); close(f ".out") }; next }
    if (fileblock) print line >> f; else if (kind == "code") print line >> (f ".yx"); else print line >> (f ".out")
  }
}
' "${files[@]}"

pass=0; fail=0; skip=0
for src in "$tmp"/d*/[0-9][0-9][0-9][0-9].yx; do
  [ -e "$src" ] || continue
  b=${src%.yx}; id=$(cat "$b.id"); attrs=$(cat "$b.attrs")
  case "$id" in *"${DOCTEST_FILTER:-}"*) ;; *) continue ;; esac
  case " $attrs" in *" ignore"*|*",ignore"*) skip=$((skip+1)); continue ;; esac
  err=""; want_err=""; want_exit=0; args=""; stdin=""; check=0; istest=0
  rest="$attrs"
  while [ -n "$rest" ]; do
    rest=${rest#"${rest%%[![:space:],]*}"}
    case "$rest" in
      error=*) want_err=${rest#error=}; rest="" ;;
      stdin=*) stdin=${rest#stdin=}; rest="" ;;
      args=*) args=${rest#args=}; rest="" ;;
      exit=*) w=${rest#exit=}; want_exit=${w%%[ ,]*}; rest=${w#"$want_exit"} ;;
      test*) istest=1; rest=${rest#test} ;;
      check*) check=1; rest=${rest#check} ;;
      *) echo "doctest: $id: unknown attribute '$rest'"; fail=$((fail+1)); rest="" ; continue 2 ;;
    esac
  done
  if [ -n "$want_err" ]; then
    out=$("$YERUX" check "$src" 2>&1); code=$?
    if [ $code -eq 0 ]; then echo "FAIL $id: expected a compile error containing '$want_err', but it compiled"; fail=$((fail+1)); continue; fi
    case "$out" in *"$want_err"*) pass=$((pass+1)) ;; *) echo "FAIL $id: error does not contain '$want_err':"; echo "$out" | head -8 | sed 's/^/    /'; fail=$((fail+1)) ;; esac
    continue
  fi
  if [ $istest -eq 1 ]; then
    out=$("$YERUX" test "$src" "${backend_flags[@]}" 2>&1) || { echo "FAIL $id: yerux test failed:"; echo "$out" | head -12 | sed 's/^/    /'; fail=$((fail+1)); continue; }
    pass=$((pass+1)); continue
  fi
  if [ $check -eq 1 ]; then
    out=$("$YERUX" check "$src" 2>&1) || { echo "FAIL $id: does not compile:"; echo "$out" | head -12 | sed 's/^/    /'; fail=$((fail+1)); continue; }
    pass=$((pass+1)); continue
  fi
  exe="$tmp/prog"
  if ! out=$("$YERUX" build "$src" "${backend_flags[@]}" -o "$exe" 2>&1); then
    echo "FAIL $id: does not compile:"; echo "$out" | head -12 | sed 's/^/    /'; fail=$((fail+1)); continue
  fi
  # shellcheck disable=SC2086
  actual=$(printf '%s' "$stdin" | timeout 20 "$exe" $args 2>"$tmp/stderr"); code=$?
  if [ "$code" != "$want_exit" ]; then
    echo "FAIL $id: exit code $code, expected $want_exit"; head -3 "$tmp/stderr" | sed 's/^/    /'; fail=$((fail+1)); continue
  fi
  if [ -e "$b.out" ]; then
    expected=$(cat "$b.out")
    if [ "$actual" != "$expected" ]; then
      echo "FAIL $id: output differs"; diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") | head -10 | sed 's/^/    /'; fail=$((fail+1)); continue
    fi
  fi
  pass=$((pass+1))
done
if [ -n "${DOCTEST_FILTER:-}" ] && [ "$((pass + fail + skip))" -eq 0 ]; then
  echo "doctests: no block matches DOCTEST_FILTER=$DOCTEST_FILTER" >&2
  exit 2
fi
echo "doctests: $pass passed, $fail failed, $skip ignored"
[ $fail -eq 0 ]
