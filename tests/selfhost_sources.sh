#!/usr/bin/env bash
# The linked tree ends with the table of the program's files in the order the imports are discovered (depth first).
# The expected order for the nested-import program comes from `yerux ir` (the historical previous compiler compatibility oracle, recorded once in
# tests/expected/oracle/selfhost_sources_app.txt); for the compiler's own sources the table must have no duplicates.
#
#   tests/selfhost_sources.sh      YERUX_BIN selects the selfhost driver (default: target/selfhost-native)
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
export LC_ALL=C.UTF-8
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
ulimit -s 262144 2>/dev/null || true
failed=0
# a program whose imports nest: the order is depth first, not the order of the entry's `import` lines
mkdir "$tmp/app"
printf 'import b\nimport std.io\nimport a\nfn main() { io.eprintln("{b.two() + a.one()}") }\n' >"$tmp/app/main.yx"
printf 'import c\nimport std.env\npub fn two() -> Int { return c.one() + 1 }\n' >"$tmp/app/b.yx"
printf 'pub fn one() -> Int { return 1 }\n' >"$tmp/app/a.yx"
printf 'import a\npub fn one() -> Int { return a.one() }\n' >"$tmp/app/c.yx"
for program in "$tmp/app/main.yx" selfhost/lexer.yx selfhost/parser.yx; do
  "$driver" build "$program" --emit-ast -o "$tmp/p.ast" >/dev/null || { echo "selfhost sources: $program: --emit-ast failed" >&2; failed=1; continue; }
  table=$(sed -n '2s/^sources\t//p' "$tmp/p.ast" | tr '\t' '\n')
  if [[ $program == "$tmp/app/main.yx" ]]; then
    wanted=$(cat tests/expected/oracle/selfhost_sources_app.txt)
    [[ -n $table && $table == "$wanted" ]] || {
      echo "selfhost sources: $program: the table differs from tests/expected/oracle/selfhost_sources_app.txt" >&2
      diff <(echo "$table") <(echo "$wanted") >&2
      failed=1
    }
  else
    [[ -n $table && -z $(sort <<<"$table" | uniq -d) ]] || { echo "selfhost sources: $program: empty or duplicated table" >&2; failed=1; }
  fi
done
((failed)) && exit 1
echo "selfhost sources: ok"
