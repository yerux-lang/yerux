#!/usr/bin/env bash
# yerux fmt regression checks:
#   1. tests/fmt/ugly.yx formats to tests/fmt/ugly.expected, which is a fixed point
#   2. formatting every .yx under examples/ and tests/ (on a copy) is idempotent (`fmt --check` is clean afterwards)
#   3. formatting does not change the program: the native IR of every program that checks is identical (`yerux ir`)
# usage: tests/fmt.sh [--bless]
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
Y="${YERUX_BIN:-$ROOT/target/selfhost-native/yerux-self}"   # native selfhost driver
TMP="$(mktemp -d /tmp/yerux_fmt.XXXXXX)"; trap 'rm -rf "$TMP"' EXIT
fails=0
note() { echo "$@"; fails=$((fails+1)); }

"$Y" fmt --stdout tests/fmt/ugly.yx >"$TMP/ugly.out" 2>"$TMP/err" || { note "FAIL fmt ugly.yx"; cat "$TMP/err"; }
if [ "${1:-}" = "--bless" ]; then cp "$TMP/ugly.out" tests/fmt/ugly.expected
elif ! cmp -s "$TMP/ugly.out" tests/fmt/ugly.expected; then note "FAIL ugly.yx: output differs from tests/fmt/ugly.expected"; diff tests/fmt/ugly.expected "$TMP/ugly.out" | head -n 10; fi
"$Y" fmt --stdout tests/fmt/ugly.expected | cmp -s - tests/fmt/ugly.expected || note "FAIL ugly.expected is not a fixed point"
"$Y" fmt --check tests/fmt/ugly.expected >/dev/null 2>&1 || note "FAIL fmt --check on a formatted file"
"$Y" fmt --check tests/fmt/ugly.yx >/dev/null 2>&1 && note "FAIL fmt --check accepted an unformatted file"

mkdir "$TMP/copy" && cp -r examples tests "$TMP/copy/"
# programs that must fail in the lexer (bad escapes / braces in strings) cannot be formatted either
rm -f "$TMP"/copy/tests/e38_interp_unclosed.yx "$TMP"/copy/tests/e39_interp_lone_brace.yx "$TMP"/copy/tests/e40_bad_escape.yx \
  "$TMP"/copy/tests/e954_empty_char.yx "$TMP"/copy/tests/e955_char_two_chars.yx "$TMP"/copy/tests/e1020_char_escape_plus.yx "$TMP"/copy/tests/e1400_interp_unclosed_nested.yx "$TMP"/copy/tests/e1413_raw_unterminated.yx \
  "$TMP"/copy/tests/e2020_*.yx "$TMP"/copy/tests/e2021_*.yx "$TMP"/copy/tests/e2022_*.yx "$TMP"/copy/tests/e2024_*.yx "$TMP"/copy/tests/e2025_*.yx "$TMP"/copy/tests/e2026_*.yx "$TMP"/copy/tests/e2028_*.yx "$TMP"/copy/tests/e2039_*.yx "$TMP"/copy/tests/e2063_*.yx "$TMP"/copy/tests/e2324_*.yx "$TMP"/copy/tests/e2325_*.yx "$TMP"/copy/tests/extra_modules/e2031_broken.yx \
  "$TMP"/copy/tests/e2621_stray_brace_in_a_map_program.yx "$TMP"/copy/tests/e2656_*.yx "$TMP"/copy/tests/e2657_*.yx
# valid programs the selfhost formatter still refuses (it keeps the file untouched and says so): tests/fmt/selfhost_gaps.txt
# is the list (string literals with braces or escapes, string patterns); they are removed from the copy, not hidden
while read -r gap; do rm -f "$TMP/copy/$gap"; done <tests/fmt/selfhost_gaps.txt
# the selfhost formatter is ~0.2 s per file: one process per file, in parallel
( cd "$TMP/copy" && find . -name '*.yx' | sort | xargs -P "${FMT_JOBS:-6}" -n 8 "$Y" fmt >"$TMP/fmt1.log" 2>&1 ) || { note "FAIL fmt on the copy"; head -n 5 "$TMP/fmt1.log"; }
( cd "$TMP/copy" && find . -name '*.yx' | sort | xargs -P "${FMT_JOBS:-6}" -n 8 "$Y" fmt --check >"$TMP/fmt2.log" 2>&1 ) || { note "FAIL fmt is not idempotent"; head -n 10 "$TMP/fmt2.log"; }
# every program with an executable golden (tests/expected/*.code) and every example, including the multi-file projects of examples/real and the module trees under tests/
cmp_one() { # file: the IR of the original and of the formatted copy must be identical
  f="$1"; [ -f "$TMP/copy/$f" ] || exit 0
  "$Y" ir "$f" >"$TMP/ir.$$.a" 2>/dev/null || { rm -f "$TMP/ir.$$.a"; exit 0; }
  "$Y" ir "$TMP/copy/$f" >"$TMP/ir.$$.b" 2>/dev/null || echo "FAIL $f: formatted version no longer compiles"
  cmp -s "$TMP/ir.$$.a" "$TMP/ir.$$.b" || echo "FAIL $f: formatting changed the IR"
  rm -f "$TMP/ir.$$.a" "$TMP/ir.$$.b"
}
export -f cmp_one; export Y TMP
{ find examples -name '*.yx'; for g in tests/expected/*.code; do n=$(basename "$g" .code); [ -f "tests/$n.yx" ] && echo "tests/$n.yx"; done; } | sort | xargs -P "${FMT_JOBS:-6}" -I{} bash -c 'cmp_one {}' >"$TMP/cmp.log"
n=$(grep -c . "$TMP/cmp.log" 2>/dev/null || echo 0); n=$(( $(find examples -name '*.yx' | wc -l) + $(ls tests/expected/*.code | wc -l) ))
while read -r line; do note "$line"; done <"$TMP/cmp.log"
# comments are never dropped or rewritten: the `//` comments of every file survive formatting unchanged
python3 - "$TMP/copy" <<'PY' || note "FAIL formatting changed or dropped comments"
import glob, os, sys
def comments(text):
    out = []
    for line in text.split("\n"):
        ins = False
        for i, c in enumerate(line):
            if c == '"' and (i == 0 or line[i - 1] != "\\"):
                ins = not ins
            elif not ins and line.startswith("//", i):
                out.append(line[i:].rstrip())
                break
    return sorted(out)
bad = 0
for f in glob.glob("examples/**/*.yx", recursive=True) + glob.glob("tests/**/*.yx", recursive=True):
    g = os.path.join(sys.argv[1], f)
    if os.path.exists(g) and comments(open(f).read()) != comments(open(g).read()):
        print("comments differ:", f)
        bad += 1
sys.exit(1 if bad else 0)
PY
echo "fmt checks: $n programs considered, failures $fails"
[ $fails -eq 0 ]
