#!/usr/bin/env bash
# `--target wasm32-web`: the programs of tests/wasm/ built as modules and run with Node give the output and exit status
# of the same programs built for this machine. Skipped without Node.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
export YERUX_LOCS=1
command -v node >/dev/null || { echo "wasm: skipped (no node)"; exit 0; }
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
bad() { echo "FAIL $*"; fails=$((fails+1)); }
for program in tests/wasm/*.yx; do
  name=$(basename "$program" .yx)
  "$driver" build "$program" --target wasm32-web -o "$tmp/$name.wasm" >"$tmp/log" 2>&1 || { bad "$name: build"; cat "$tmp/log"; continue; }
  input=/dev/null; [[ -f tests/wasm/$name.stdin ]] && input=tests/wasm/$name.stdin
  node tools/wasm/yerux.mjs "$tmp/$name.wasm" <"$input" >"$tmp/out" 2>"$tmp/err"; status=$?
  expected=0; [[ -f tests/wasm/$name.code ]] && expected=$(<"tests/wasm/$name.code")
  [[ $status == "$expected" ]] || bad "$name: exit status $status, expected $expected"
  cmp -s "$tmp/out" "tests/wasm/$name.out" || { bad "$name: output"; diff "$tmp/out" "tests/wasm/$name.out" | head -6; }
  if [[ -f tests/wasm/$name.err ]]; then
    cmp -s "$tmp/err" "tests/wasm/$name.err" || { bad "$name: errors"; diff "$tmp/err" "tests/wasm/$name.err" | head -6; }
  else
    [[ ! -s $tmp/err ]] || { bad "$name: wrote to standard error"; head -3 "$tmp/err"; }
  fi
done
# programs of the main suite, against the goldens the native build gives
export YX_IO_TEST=hello_env
while read -r name; do
  [[ -z $name || $name == \#* ]] && continue
  "$driver" build "tests/$name.yx" --target wasm32-web -o "$tmp/$name.wasm" >"$tmp/log" 2>&1 || { bad "$name: build"; head -3 "$tmp/log"; continue; }
  input=/dev/null; [[ -f tests/$name.stdin ]] && input=tests/$name.stdin
  arguments=(); [[ -f tests/$name.args ]] && mapfile -t arguments <"tests/$name.args"
  node tools/wasm/yerux.mjs "$tmp/$name.wasm" "${arguments[@]}" <"$input" >"$tmp/out" 2>/dev/null; status=$?
  expected=0; [[ -f tests/expected/$name.code ]] && expected=$(<"tests/expected/$name.code")
  [[ $status == "$expected" ]] || bad "$name: exit status $status, expected $expected"
  cmp -s "$tmp/out" "tests/expected/$name.out" || { bad "$name: output"; diff "$tmp/out" "tests/expected/$name.out" | head -4; }
done <tests/wasm/corpus.list
# what the module can not have yet is refused when it is built
printf 'extern "C" { fn abs(x: Int32) -> Int32 }\nfn main() { unsafe { print(abs(-3i32).to_int()) } }\n' >"$tmp/linked.yx"
"$driver" build "$tmp/linked.yx" --target wasm32-web -o "$tmp/linked.wasm" >"$tmp/log" 2>&1 && bad "extern accepted"
grep -q 'on the wasm32-web target' "$tmp/log" || { bad "extern: message"; cat "$tmp/log"; }
[[ $fails == 0 ]] || { echo "wasm: $fails failure(s)"; exit 1; }
echo "wasm: ok"
