#!/usr/bin/env bash
# Exercise the standalone selfhost commands using an installed native driver and a compiler-free PATH.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "usage: $0 PATH/TO/yerux-self" >&2
  exit 2
fi
driver=$(realpath -e "$1")
fixtures=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/tmp"
for utility in pwd mkdir mv mktemp rm cp uname env test timeout flock realpath find; do
  ln -s "$(type -P "$utility")" "$work/bin/$utility"
done
cat >"$work/bin/cc" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$CC_CALLS"
exit 97
SH
chmod +x "$work/bin/cc"
for compiler in gcc clang; do
  ln -s cc "$work/bin/$compiler"
done
selfhost() {
  PATH="$work/bin" TMPDIR="$work/tmp" YERUX_CC="$work/bin/cc" CC_CALLS="$work/cc.calls" "$driver" "$@"
}
no_cc() {
  if [[ -e "$work/cc.calls" ]]; then
    printf '%s\n' 'the selfhost driver invoked a C compiler' >&2
    cat "$work/cc.calls" >&2
    exit 1
  fi
}

cat >"$work/main.yx" <<'YX'
// mode: run
import std.env
import std.io
fn main() {
  print(env.arg_count())
  match env.arg(1) { Some(arg) => { print(arg) } None => { print("no argument") } }
  match io.read_all() {
    Ok(text) => { let ignored = io.write_stdout(text) }
    Err(error) => { panic(error.message) }
  }
  io.eprintln("program stderr")
  env.exit(7)
}
YX
selfhost build "$work/main.yx" -o "$work/executable"
no_cc
[[ $(od -An -tx1 -N4 "$work/executable" | tr -d ' \n') == 7f454c46 ]]
[[ $(od -An -tu2 -j18 -N2 "$work/executable" | tr -d ' ') == 62 ]]
status=0
printf 'program stdin\n' | selfhost run "$work/main.yx" -- 'one argument' >"$work/run.out" 2>"$work/run.err" || status=$?
[[ $status == 7 ]]
printf '2\none argument\nprogram stdin\n' >"$work/want.out"
printf 'program stderr\n' >"$work/want.err"
cmp "$work/want.out" "$work/run.out"
cmp "$work/want.err" "$work/run.err"
[[ ! -e "$work/main" && -z $(ls -A "$work/tmp") ]]

# A simple build works with the IR emitter, lowering stage and C backend absent.
mkdir "$work/direct"
cp "$driver" "$work/direct/yerux-self"
for stage in lexer parser resolve native runtime; do
  ln -s "$(dirname "$driver")/$stage" "$work/direct/$stage"
done
saved_driver=$driver
driver=$work/direct/yerux-self
printf '%s\n' 'fn main() { print(42) }' >"$work/direct.yx"
selfhost build "$work/direct.yx" --direct -o "$work/direct-program"
[[ $("$work/direct-program") == 42 ]]
# without the IR stages and library a plain build falls back to the direct emitter, with a warning
selfhost build "$work/direct.yx" -o "$work/fallback-program" 2>"$work/fallback.err"
[[ $("$work/fallback-program") == 42 ]]
grep -q 'building with the direct emitter' "$work/fallback.err"
printf '%s\n' 'fn main() { panic("direct panic") }' >"$work/direct-panic.yx"
selfhost build "$work/direct-panic.yx" --direct -o "$work/direct-panic"
status=0
"$work/direct-panic" 2>"$work/direct-panic.err" || status=$?
[[ $status == 101 ]]
printf 'panic: direct panic\n  at %s:1:13\n' "$work/direct-panic.yx" >"$work/direct-panic.want"
cmp "$work/direct-panic.want" "$work/direct-panic.err"
driver=$saved_driver
no_cc

[[ $(selfhost version) == "$(selfhost --version)" && $(selfhost -V) == "$(selfhost version)" ]]
selfhost doctor | grep -Eq 'native: +ok'
selfhost help new | grep -q -- '--template'
selfhost new --help | grep -q 'yonder'
selfhost completions bash >"$work/completion.bash"
bash -n "$work/completion.bash"
(
  source "$work/completion.bash"
  COMP_WORDS=(yerux-self new draft --template ya)
  COMP_CWORD=4
  _yerux_self_complete
  [[ ${COMPREPLY[*]} == 'yawl yarrow' ]]
)
selfhost completions zsh >"$work/completion.zsh"
grep -Fxq '#compdef yerux-self yerux' "$work/completion.zsh"
selfhost completions fish >"$work/completion.fish"
grep -Fq -- '-l template -r' "$work/completion.fish"
if selfhost completions unknown; then exit 1; fi

printf '%s\n' 'fn main() { let answer = 42; print(answer) }' >"$work/dump.yx"
selfhost tokens "$work/dump.yx" | grep -Fxq 'Id:666e'
selfhost tokens-positioned "$work/dump.yx" | grep -Fxq '1:Id:666e'
selfhost ast-file "$work/dump.yx" | grep -Fq 'File([Item'
selfhost locals-file "$work/dump.yx" | grep -Fq 'answer'
selfhost resolve-file "$work/dump.yx" | grep -Fxq 'symbol:@:main:function:private:main'
selfhost types-file "$work/dump.yx" | grep -Fq 'answer'
selfhost ir "$work/dump.yx" --full --no-opt >"$work/dump.ir"
grep -Fq 'fn f0 main(' "$work/dump.ir"
grep -Fq 'print_int ' "$work/dump.ir"
cat >"$work/opt.yx" <<'YX'
fn choose(flag: Bool) -> Int {
  var n = 41
  if flag { n = 1 }
  return n + 1
}
fn main() {
  let a = 20
  let b = 22
  print(a + b)
  print(choose(true))
  print(choose(false))
}
YX
selfhost ir "$work/opt.yx" >"$work/opt.brief"
selfhost ir "$work/opt.yx" --no-opt >"$work/raw.brief"
selfhost ir "$work/opt.yx" --full >"$work/opt.ir"
selfhost ir "$work/opt.yx" --full --no-opt >"$work/raw.ir"
selfhost ir "$work/opt.yx" --debug >"$work/debug.brief"
cmp "$work/raw.brief" "$work/debug.brief"
grep -Fxq 'program main=f1' "$work/opt.ir"
grep -Fxq 'program main=f1' "$work/raw.ir"
if grep -Eq '^(program|file|loc) |loc#' "$work/opt.brief" "$work/raw.brief"; then exit 1; fi
[[ $(grep -c ' = Add ' "$work/raw.brief") == 2 ]]
[[ $(grep -c ' = Add ' "$work/opt.brief") == 1 ]]
"$(dirname "$driver")/x64" "$work/opt.ir" -o "$work/optimized"
printf '42\n2\n42\n' >"$work/opt.want"
"$work/optimized" >"$work/opt.out"
cmp "$work/opt.want" "$work/opt.out"

printf '%s\n' 'fn main() { let a = 9223372036854775807; let b = 1; print(a + b) }' >"$work/overflow.yx"
selfhost ir "$work/overflow.yx" --full >"$work/overflow.ir"
grep -Fq ' = Add ' "$work/overflow.ir"
"$(dirname "$driver")/x64" "$work/overflow.ir" -o "$work/overflow"
status=0
"$work/overflow" >"$work/overflow.out" 2>"$work/overflow.err" || status=$?
[[ $status == 101 ]]
grep -Fq 'overflow' "$work/overflow.err"

printf '%s\n' '1 + 2' >"$work/expression.yx"
printf '%s\n' 'while true { break }' >"$work/statement.yx"
selfhost ast-expr "$work/expression.yx" | grep -Fxq 'Bin(2b,Int(1),Int(2))'
selfhost ast-stmt "$work/statement.yx" | grep -Fq 'While('
selfhost run --target linux --native-debug-alloc "$work/dump.yx" >"$work/alloc.out" 2>"$work/alloc.err"
grep -Fxq '42' "$work/alloc.out"
grep -Fxq 'allocs: 0' "$work/alloc.err"

printf '%s\n' 'test "native default" { assert_eq(2 + 2, 4) }' >"$work/test.yx"
selfhost test "$work/test.yx" >"$work/test.out"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$work/test.out"
selfhost bench --runs 2 --filter fib "$fixtures/tools/bench_ok.yx" >"$work/bench.out"
grep -Eq '^  bench fib 20  min .+  median .+  mean .+  \(2 runs\)$' "$work/bench.out"
grep -Fxq 'bench result: ok. 1 measured; 0 failed' "$work/bench.out"
if grep -Fq 'sum loop' "$work/bench.out"; then exit 1; fi
status=0
selfhost bench "$fixtures/tools/bench_bad.yx" >"$work/bench-bad.out" || status=$?
[[ $status == 1 ]]
grep -Fxq 'bench result: FAILED. 0 measured; 1 failed' "$work/bench-bad.out"
status=0
selfhost bench --runs 0 "$fixtures/tools/bench_ok.yx" 2>"$work/bench-runs.err" || status=$?
[[ $status == 2 ]]
grep -Fxq -- '--runs needs a number >= 1' "$work/bench-runs.err"
selfhost check "$work/main.yx" >"$work/check.out"
grep -Fxq 'ok: no type or ownership errors' "$work/check.out"
printf '%s\n' '// mode: check-error' 'fn main() { let n: Int = false }' >"$work/bad.yx"
status=0
selfhost check "$work/bad.yx" >"$work/bad.out" 2>"$work/bad.err" || status=$?
[[ $status == 1 ]]
grep -Fq 'expected Int but this is Bool' "$work/bad.err"

# A generic method with a deferred member lookup is checked with the receiver's concrete type.
cat >"$work/generic-body.yx" <<'YX'
struct Supply<T> { value: T }
impl<T> Supply<T> {
  fn size(view self) -> Int { return self.value.len() }
}
fn main() {
  let item = Supply { value: false }
  print(item.size())
}
YX
status=0
selfhost check "$work/generic-body.yx" >"$work/generic-body.out" 2>"$work/generic-body.err" || status=$?
[[ $status == 1 ]]
grep -Fq "type Bool has no method 'len'" "$work/generic-body.err"
grep -Fq 'while checking the generic impl for Supply<Bool>' "$work/generic-body.err"
status=0
selfhost build "$work/generic-body.yx" -o "$work/generic-elf" 2>"$work/generic-elf.err" || status=$?
[[ $status == 1 && ! -e "$work/generic-elf" ]]
grep -Fq "type Bool has no method 'len'" "$work/generic-elf.err"
sed 's/value: false/value: String.from("ok")/' "$work/generic-body.yx" >"$work/generic-valid.yx"
[[ $(selfhost run "$work/generic-valid.yx") == 2 ]]

for case in for_mut_bool_array const_deep_lower; do
  selfhost run "$fixtures/$case.yx" >"$work/$case.out"
  cmp "$fixtures/expected/$case.out" "$work/$case.out"
done

printf '%s\n' 'fn main(){print(42);}' >"$work/fmt.yx"
status=0
selfhost fmt --check "$work/fmt.yx" >"$work/fmt.out" || status=$?
[[ $status == 1 ]]
grep -Fxq "$work/fmt.yx" "$work/fmt.out"
selfhost fmt --stdout "$work/fmt.yx" >"$work/formatted"
! cmp -s "$work/fmt.yx" "$work/formatted"
selfhost fmt "$work/fmt.yx"
cmp "$work/fmt.yx" "$work/formatted"
selfhost fmt --check "$work/fmt.yx"

mkdir -p "$work/doc-input/sub"
cat >"$work/doc-input/sub/helpers.yx" <<'YX'
//! Math <examples> & more.
/// Sum of both arguments.
pub fn add(
  a: Int,
  b: Int,
) -> Int { return unknown_symbol }
fn hidden() {}
YX
printf '%s\n' 'pub type Count = Int' >"$work/doc-input/a:b.yx"
selfhost doc "$work/doc-input" -o "$work/doc-md" >"$work/doc.out"
grep -Fq 'documented 2 items in 2 modules' "$work/doc.out"
grep -Fxq 'fn add( a: Int, b: Int, ) -> Int' "$work/doc-md/sub.helpers.md"
if grep -Eq 'unknown_symbol|hidden' "$work/doc-md/sub.helpers.md"; then exit 1; fi
selfhost doc --html "$work/doc-input" -o "$work/doc-html" >"$work/doc.out"
grep -Fq 'Math &lt;examples&gt; &amp; more.' "$work/doc-html/sub.helpers.html"
grep -Fq 'href="a%3Ab.html"' "$work/doc-html/index.html"
status=0
selfhost doc "$work/missing.yx" >"$work/doc.out" 2>"$work/doc.err" || status=$?
[[ $status == 2 ]]

mkdir -p "$work/tree/src/nested" "$work/tree/.git" "$work/tree/target" "$work/tree/node_modules"
for file in src/nested/main.yx .git/ignored.yx target/ignored.yx node_modules/ignored.yx; do
  printf '%s\n' 'fn main(){print(42);}' >"$work/tree/$file"
done
(
  cd "$work/tree"
  status=0
  selfhost fmt --check >"$work/tree-check.out" || status=$?
  [[ $status == 1 ]]
  [[ $(cat "$work/tree-check.out") == src/nested/main.yx ]]
  selfhost fmt src
  cmp src/nested/main.yx "$work/formatted"
  selfhost fmt --check
  status=0
  selfhost fmt --stdout src >"$work/tree-stdout.out" || status=$?
  [[ $status == 2 ]]
)

mkdir -p "$work/project/src" "$work/project/tests" "$work/dep/src"
cat >"$work/project/yerux.toml" <<'TOML'
[package]
name = "cli_smoke"
version = "1.0.0"
[dependencies]
dep = "../dep"
TOML
cat >"$work/dep/yerux.toml" <<'TOML'
[package]
name = "dep"
version = "1.0.0"
TOML
printf '%s\n' 'pub fn answer() -> Int { return 42 }' >"$work/dep/src/lib.yx"
printf '%s\n' 'import dep' 'fn main() { print(dep.answer()) }' >"$work/project/src/main.yx"
printf '%s\n' 'import dep' 'test "path dependency" { assert_eq(dep.answer(), 42) }' >"$work/project/tests/dep.yx"
mkdir "$work/project/tests/nested"
printf '%s\n' 'import dep' 'bench "path dependency" { assert_eq(dep.answer(), 42) }' >"$work/project/tests/nested/dep_bench.yx"
(
  cd "$work/project"
  [[ $(selfhost run) == 42 ]]
  selfhost check --locked >"$work/project-check.out"
  grep -Fxq 'ok: no type or ownership errors' "$work/project-check.out"
  selfhost test --locked >"$work/project-test.out"
  grep -Fxq 'test result: ok. 1 passed; 0 failed' "$work/project-test.out"
  selfhost bench --locked --runs 1 >"$work/project-bench.out"
  grep -Fxq 'bench result: ok. 1 measured; 0 failed' "$work/project-bench.out"
)

selfhost new "$work/generated" >"$work/new.out"
(
  cd "$work/generated"
  selfhost lock
  cp yerux.lock "$work/empty.lock"
  selfhost add dep --path ../dep
  grep -Fxq 'name = "dep"' yerux.lock
  selfhost lock --locked
  selfhost update
  selfhost remove dep
  selfhost lock --locked
  cmp "$work/empty.lock" yerux.lock
  [[ $(selfhost run) == 'Hello from Yerux!' ]]
)
no_cc
printf 'selfhost CLI: build, run, test, bench, check, fmt, doc and project commands work without a C or Rust toolchain\n'
