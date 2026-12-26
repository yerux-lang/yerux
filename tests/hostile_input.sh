#!/usr/bin/env bash
# Oversized and unreadable sources end in a diagnostic with a location (exit 1), never in a crash, a hang
# or unbounded memory.
set -euo pipefail
# a check that fails without a message of its own (grep, a time limit) still says where
trap 'echo "FAIL line $LINENO: $BASH_COMMAND (exit $?)" >&2' ERR
cd "$(dirname "$0")/.."
source "$(dirname "$0")/native_bin.sh"; Y=$(ROOT=$PWD native_bin) || exit 2
tmp="$(mktemp -d /tmp/yerux-hostile.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT

python3 - "$tmp" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
def program(name, body):
    (root / name).write_text("fn main() {\n" + body + "\n}\n")
(root / "utf8.yx").write_bytes(b'fn main() {\n  print("\xff")\n}\n')
(root / "binary.yx").write_bytes(b"\x7fELF\x02\x01\x01\x00" + bytes(range(256)) * 4)
program("and_chain.yx", "let x = " + "true && " * 40000 + "true")
# the limit of a chain is 10 000 links on every target: just under it compiles, just over it is a diagnostic
program("and_ok.yx", "let x = " + "true && " * 9999 + "true\n  print(x)")
program("else_ok.yx", "if true {} " + "else if true {} " * 9998)
program("and_over.yx", "let x = " + "true && " * 10001 + "true")
program("method_chain.yx", "let x = String.new()" + ".clone()" * 20000)
program("else_chain.yx", "if true {} " + "else if true {} " * 10100)
program("tuple_pattern.yx", "let " + "(" * 100000 + "a" + ")" * 100000 + " = 1")
(root / "imports.yx").write_text("import std.io\n" * 50000 + "fn main() {}\n")
program("many_errors.yx", "\n".join(f'  let v{i}: Int = "a"' for i in range(300)))
program("too_large.yx", "  var a = 0\n  " + "a = a + 1; " * 900000)
PY

# name | text the diagnostic must hold
expect() {
  local file="$tmp/$1.yx" status=0
  (ulimit -v 2000000; timeout -k 5 120 "$Y" check "$file") >"$tmp/out" 2>&1 || status=$?
  if [ "$status" != 1 ] || ! grep -Fq -- "$2" "$tmp/out" || ! grep -Fq "$file:" "$tmp/out" ||
      grep -q '^panic:' "$tmp/out"; then
    echo "FAIL $1 (exit $status)" >&2
    head -c 2000 "$tmp/out" >&2
    exit 1
  fi
}

expect utf8 'the file is not valid UTF-8 (byte '
grep -Fq "$tmp/utf8.yx:2:10" "$tmp/out"
expect binary 'the file is not valid UTF-8 (byte '
expect and_chain 'has more than 10000 links'
expect and_over 'has more than 10000 links'
expect method_chain 'has more than 10000 links'
expect else_chain 'has more than 10000 links'
expect tuple_pattern 'nested more than 2000 levels'
expect imports "the name 'io' is imported twice"
expect many_errors '... and 200 more errors'
expect too_large 'this source is too large to compile'
for ok in and_ok else_ok; do
  timeout -k 5 300 "$Y" check "$tmp/$ok.yx" >/dev/null
done
echo "hostile input diagnostics passed"
