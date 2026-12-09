#!/usr/bin/env bash
# The linked tree ends with the table of the program's files in the order the imports are discovered. It must be the
# order in which `yerux ir` numbers them.
#
#   tests/selfhost_sources.sh      YERUX_RUST selects the compiler; SELFHOST_BIN_DIR holds the built stages
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C.UTF-8
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
ulimit -s 262144 2>/dev/null || true
if [[ -n ${YERUX_RUST:-} ]]; then rust=$YERUX_RUST
else cargo build -q; rust=target/debug/yerux; fi
if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then bins=$SELFHOST_BIN_DIR
else bash selfhost/bootstrap.sh "$tmp/bins"; bins=$tmp/bins; fi
failed=0
# a program whose imports nest: the order is depth first, not the order of the entry's `import` lines
mkdir "$tmp/app"
printf 'import b\nimport std.io\nimport a\nfn main() { io.eprintln("{b.two() + a.one()}") }\n' >"$tmp/app/main.yx"
printf 'import c\nimport std.env\npub fn two() -> Int { return c.one() + 1 }\n' >"$tmp/app/b.yx"
printf 'pub fn one() -> Int { return 1 }\n' >"$tmp/app/a.yx"
printf 'import a\npub fn one() -> Int { return a.one() }\n' >"$tmp/app/c.yx"
for program in "$tmp/app/main.yx" selfhost/lexer.yx selfhost/parser.yx; do
  "$bins/yerux-self" build "$program" --emit-ast -o "$tmp/p.ast" >/dev/null || { failed=1; continue; }
  table=$(sed -n '2s/^sources\t//p' "$tmp/p.ast" | tr '\t' '\n')
  # `<std>/io.yx` is the module std.io, `selfhost/front/ast.yx` the module ast
  wanted=$("$rust" ir "$program" --full --no-opt | sed -n 's/^file [1-9][0-9]* //p' |
    sed "s#^<std>/#std.#; s#^$(dirname "$program")/##; s#\.yx\$##; s#/#.#g")
  [[ -n $table && $table == "$wanted" ]] || {
    echo "selfhost sources: $program: the table differs from the files of \`yerux ir\`" >&2
    diff <(echo "$table") <(echo "$wanted") >&2
    failed=1
  }
done
((failed)) && exit 1
echo "selfhost sources: ok"
