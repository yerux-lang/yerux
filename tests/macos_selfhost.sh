#!/usr/bin/env bash
# The compiler itself on macOS (experimental): yerux-self and its stages built with `--target macos-arm64`, then used on
# macOS to check, build, run and test programs of this tree.
#   macos_selfhost.sh --build DIR [YERUX]   on Linux: the macOS installation in DIR/bin and what Linux answers in DIR/linux
#   macos_selfhost.sh DIR                   on macOS (the CI job macos-arm64-selfhost), from the repository root
# Every program of tests/ with expected results is built with the macOS compiler and executed; its stdout, exit code and
# stderr are compared with tests/expected. Every e* program has to be refused by `check` with the diagnostics that the
# Linux compiler prints. tests/macos_selfhost.skip names what does not run on macOS, and why. bash 3.2.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT" || exit 2
export LC_ALL=C YERUX_LOCS=1 YX_IO_TEST=hello_env

# a library in the directory $1, named after it, with one function that answers $2
library() {
  mkdir -p "$1/src"
  printf '[package]\nname = "%s"\nversion = "0.1.0"\n' "${1##*/}" >"$1/yerux.toml"
  printf 'pub fn %s_answer() -> Int { return %s }\n' "${1##*/}" "$2" >"$1/src/lib.yx"
}

# a new project, checked, built, run and tested from its own directory, then with a path and a Git dependency: what the
# compiler at $1 prints in $2
project() {
  (
    cd "$2" || exit 2
    "$1" new demo >/dev/null || echo "new failed"
    cd demo || exit 2
    printf 'test "sum" { assert(1 + 1 == 2) }\n' >tests/sum.yx
    "$1" check >/dev/null || echo "check failed"
    "$1" build >/dev/null || echo "build failed"
    ./target/demo; echo "built: $?"
    "$1" run; echo "run: $?"
    "$1" run -- one two; echo "run with arguments: $?"
    "$1" test; echo "test: $?"
    "$1" fmt --check src tests; echo "fmt: $?"
    library ../shared 40
    library ../other 2
    git -C ../other init -q && git -C ../other add -A &&
      git -C ../other -c user.name=test -c user.email=test@example.invalid commit -qm one || echo "git failed"
    "$1" add shared --path ../shared >/dev/null; echo "add path: $?"
    "$1" add other --git ../other >/dev/null; echo "add git: $?"
    printf 'import shared\nimport other\n\nfn main() { print(shared.shared_answer() + other.other_answer()) }\n' >src/main.yx
    "$1" run; echo "run with dependencies: $?"
    "$1" lock --locked >/dev/null; echo "lock --locked: $?"
  ) 2>&1 | sed -e 's#^/.*/demo/#demo/#' # where the project is differs from run to run
}

# a temporary path that a diagnostic of a parse failure names
steady() { sed -e 's#parsing [^ ]*/with_prelude\.yx#parsing TMP/with_prelude.yx#'; }

if [ "$1" = --build ]; then
  set -e
  dir=$2
  Y=$3
  if [ -z "$Y" ]; then source "$ROOT/tests/native_bin.sh"; Y=$(native_bin); fi
  source selfhost/bootstrap.sh
  mkdir -p "$dir/linux"
  build_macos_installation "$Y" "$dir/bin"
  for f in tests/e[0-9]*.yx; do
    name=$(basename "$f" .yx)
    code=0; "$Y" check "$f" >/dev/null 2>"$dir/linux/$name.raw" || code=$?
    steady <"$dir/linux/$name.raw" >"$dir/linux/$name.err"; rm "$dir/linux/$name.raw"
    echo "$code" >"$dir/linux/$name.code"
  done
  code=0; "$Y" test tests/macos/blocks.yx >"$dir/linux/blocks.out" 2>/dev/null || code=$?
  echo "$code" >"$dir/linux/blocks.code"
  work=$(mktemp -d)
  project "$(realpath "$Y")" "$work" >"$dir/linux/project.out"
  rm -rf "$work"
  exit 0
fi

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# ---- one program (the parallel part calls the script again)
if [ "$1" = --one ]; then
  B=$2/bin; L=$2/linux; f=$3; Y=$B/yerux-self
  name=$(basename "$f" .yx)
  limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
  case $name in
    e[0-9]*)
      limit 120 "$Y" check "$f" >/dev/null 2>"$T/raw"; got=$?
      steady <"$T/raw" >"$T/err"
      why=""
      [ "$got" = "$(cat "$L/$name.code")" ] || why="check exit code $got"
      cmp -s "$T/err" "$L/$name.err" || why="$why diagnostics differ from Linux"
      if [ -n "$why" ]; then echo "FAIL: $name: $why"; diff "$L/$name.err" "$T/err" | head -6; else echo "ok $name (check)"; fi
      exit 0 ;;
  esac
  flags=""; [ "$name" = ra_shrinkwrap ] && flags=--no-opt
  input=/dev/null; [ -f "tests/$name.stdin" ] && input=tests/$name.stdin
  set --
  if [ -f "tests/$name.args" ]; then
    while IFS= read -r line; do set -- "$@" "$line"; done < "tests/$name.args"
  fi
  # every tenth program goes through `run`; the rest through `build`, and the file it makes is verified and executed
  sum=$(printf %s "$name" | cksum | cut -d' ' -f1)
  if [ $((sum % 10)) = 0 ] && [ -z "$flags" ]; then
    how=run
    limit 180 "$Y" run "$f" -- "$@" <"$input" >"$T/out" 2>"$T/err"; got=$?
  else
    how=build
    if ! limit 180 "$Y" build "$f" $flags -o "$T/bin" >"$T/log" 2>&1; then
      echo "FAIL: $name: does not build"; head -8 "$T/log"; exit 0
    fi
    if ! codesign --verify --strict "$T/bin" 2>"$T/log"; then echo "FAIL: $name: signature: $(head -1 "$T/log")"; exit 0; fi
    limit 60 "$T/bin" "$@" <"$input" >"$T/out" 2>"$T/err"; got=$?
  fi
  why=""
  [ "$got" = "$(cat "tests/expected/$name.code")" ] || why="exit code $got"
  cmp -s "$T/out" "tests/expected/$name.out" || why="$why stdout"
  if [ -f "tests/expected/$name.stderr" ]; then cmp -s "$T/err" "tests/expected/$name.stderr" || why="$why stderr"; fi
  if [ -n "$why" ]; then
    echo "FAIL: $name ($how): $why"
    diff "tests/expected/$name.out" "$T/out" | head -4; head -6 "$T/err"
  else echo "ok $name ($how)"; fi
  exit 0
fi

[ "$(uname -sm)" = "Darwin arm64" ] || { echo "macos_selfhost.sh: needs macOS on arm64"; exit 2; }
dir=$(cd "$1" && pwd) || exit 2
B=$dir/bin; Y=$B/yerux-self
fails=0
fail() { echo "FAIL: $*"; fails=$((fails+1)); }
source selfhost/binary-seed.sh
for stage in "${native_install_stages[@]}"; do
  [ "$stage" = native ] && continue
  chmod +x "$B/$stage" # artifacts do not keep permissions
  codesign --verify --strict "$B/$stage" || fail "signature of $stage"
done
"$Y" version || fail version
"$Y" doctor || fail doctor

"$Y" check tests/macos_hello.yx || fail "check of a correct program"
"$Y" test tests/macos/blocks.yx >"$T/out" 2>"$T/err"; got=$?
[ "$got" = "$(cat "$dir/linux/blocks.code")" ] && cmp -s "$T/out" "$dir/linux/blocks.out" ||
  { fail "test: exit code $got"; diff "$dir/linux/blocks.out" "$T/out"; head -20 "$T/err"; }

# errno and malloc per thread, as tests/conc_ffi_libc.yx checks them on Linux
"$Y" run tests/macos/ffi_errno_per_thread.yx >"$T/out" 2>"$T/err"; got=$?
[ "$got" = 0 ] && [ "$(cat "$T/out")" = 0 ] || { fail "errno per thread: exit code $got"; cat "$T/out"; head -20 "$T/err"; }

# a chain just under the 10 000 links the checker accepts compiles here too, with the `&&` and `else if` forms
{ echo 'fn main() {'; printf 'let x = '; printf 'true && %.0s' $(seq 9999); printf 'true\n  print(x)\n}\n'; } >"$T/chain_and.yx"
{ echo 'fn main() {'; printf 'if true {} '; printf 'else if true {} %.0s' $(seq 9998); printf '\n}\n'; } >"$T/chain_else.yx"
for chain in chain_and chain_else; do
  "$Y" check "$T/$chain.yx" >"$T/out" 2>&1 || { fail "long chain $chain"; tail -3 "$T/out"; }
done

mkdir "$T/project"
project "$Y" "$T/project" >"$T/project.out"
cmp -s "$T/project.out" "$dir/linux/project.out" || { fail "project commands"; diff "$dir/linux/project.out" "$T/project.out"; }

# `new` and every template that builds without the network
YERUX_BIN="$Y" bash tests/tool_new.sh || fail "new and its templates"

: >"$T/list"
for f in tests/*.yx; do
  name=$(basename "$f" .yx)
  if grep -q "^$name\( \|\$\)" tests/macos_selfhost.skip 2>/dev/null; then continue; fi
  case $name in
    e[0-9]*) ;;
    *) [ -f "tests/expected/$name.out" ] && [ -f "tests/expected/$name.code" ] || continue ;;
  esac
  echo "$f" >>"$T/list"
done
xargs -P "$(sysctl -n hw.ncpu)" -I{} bash tests/macos_selfhost.sh --one "$dir" {} <"$T/list" | tee "$T/results"
total=$(grep -c . "$T/list") # not wc, which pads the number on macOS
passed=$(grep -c '^ok ' "$T/results")
echo "macos selfhost: $total programs, $passed pass, $((total - passed)) failures; other checks failed: $fails"
[ "$total" -gt 0 ] && [ "$passed" = "$total" ] && [ $fails = 0 ]
