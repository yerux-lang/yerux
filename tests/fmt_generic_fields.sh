#!/usr/bin/env bash
# `yerux fmt` keeps the commas of a generic type inside a multi-line struct, enum or literal on their line.
cd "$(dirname "$0")/.." || exit 2
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/in.yx" <<'Y'
struct Cache {
  entries: Map<Int, String>,
  other: Map<String, List<Map<Int, Int>>>,
  pair: Result<Int, String>, n: Int
}

enum Node {
  Leaf(Map<Int, Int>),
  Fork(List<Map<Int, Int>>, Int)
}

fn make() -> Cache {
  return Cache {
    entries: Map<Int, String>.new(),
    other: Map<String, List<Map<Int, Int>>>.new(),
    pair: Ok(1),
    n: 2
  }
}
Y
sed 's/pair: Result<Int, String>, n: Int/pair: Result<Int, String>,\n  n: Int/' "$T/in.yx" > "$T/want.yx"
"$Y" fmt --stdout "$T/in.yx" > "$T/got.yx" || { echo "fmt_generic_fields: fmt failed"; exit 1; }
diff -u "$T/want.yx" "$T/got.yx" || { echo "fmt_generic_fields: FAIL"; exit 1; }
"$Y" fmt --stdout "$T/got.yx" | diff -u "$T/got.yx" - || { echo "fmt_generic_fields: not idempotent"; exit 1; }
echo "fmt_generic_fields: ok"
