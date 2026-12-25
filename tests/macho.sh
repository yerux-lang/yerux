#!/usr/bin/env bash
# `--target macos-arm64` (experimental): the Mach-O files are checked by tests/macho_check.py (layout, imports,
# ad-hoc signature, and what the instructions print with `write` replaced). Nothing runs on macOS here: the CI job
# macos-run does that. `macho.sh --build DIR` only writes the programs and their expected output for that job.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
source "$ROOT/tests/native_bin.sh"; Y=$(native_bin) || exit 2
if [ "$1" = --build ]; then T=$2; mkdir -p "$T"
else T="$(mktemp -d /tmp/yerux_macho.XXXXXX)"; trap 'rm -rf "$T"' EXIT; fi
fails=0
note() { echo "FAIL: $*"; fails=$((fails+1)); }

cp tests/macos_hello.yx "$T/hello.yx"; cp tests/expected/macos_hello.out "$T/hello.expected"
# code above 4 KiB and a file above 16 KiB and many signature blocks
{ echo 'fn main() {'; for i in $(seq 1500); do echo "  print(\"line $i of many\")"; done; echo '}'; } > "$T/many.yx"
for i in $(seq 1500); do echo "line $i of many"; done > "$T/many.expected"
# one line longer than a signature block
long=$(printf 'x%.0s' $(seq 9000))
printf 'fn main() {\n  print("%s")\n}\n' "$long" > "$T/long.yx"; echo "$long" > "$T/long.expected"
printf 'fn main() {}\n' > "$T/empty.yx"; : > "$T/empty.expected"

for n in hello many long empty; do
  if ! "$Y" build "$T/$n.yx" --target macos-arm64 -o "$T/$n" >"$T/log" 2>&1; then
    note "$n does not build: $(head -3 "$T/log")"; continue
  fi
  [ -x "$T/$n" ] || note "$n is not executable"
  python3 -I tests/macho_check.py "$T/$n" "$T/$n.expected" || note "$n"
done
if [ "$1" = --build ]; then rm -f "$T"/*.yx "$T/log"; [ $fails = 0 ]; exit; fi

"$Y" build "$T/hello.yx" --target macos-arm64 -o "$T/again" >/dev/null 2>&1 && cmp -s "$T/hello" "$T/again" \
  || note "two builds of the same program differ"

# what phase 1 does not do is an error that says so, and writes no file
refused() { # status, text in the message, arguments
  local want=$1 text=$2; shift 2
  "$Y" "$@" >"$T/log" 2>&1; local got=$?
  [ $got = "$want" ] && grep -q -- "$text" "$T/log" || note "$* (status $got): $(head -3 "$T/log")"
  [ ! -e "$T/no" ] || note "$* wrote a file"
}
printf 'fn main() {\n  var n = 1\n  print("{n}")\n}\n' > "$T/no.yx"
refused 1 "unsupported on macos-arm64" build "$T/no.yx" --target macos-arm64 -o "$T/no"
refused 2 "experimental" run "$T/hello.yx" --target macos-arm64
refused 2 "experimental" build "$T/hello.yx" --target macos-arm64 --debug -o "$T/no"
refused 2 "experimental" build "$T/hello.yx" --target macos-arm64 --dwarf -o "$T/no"

[ $fails = 0 ] && echo "macho: ok" || echo "macho: $fails failure(s)"
[ $fails = 0 ]
