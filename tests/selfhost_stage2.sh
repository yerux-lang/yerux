#!/usr/bin/env bash
# The native selfhost driver as a standalone compiler: context and ownership cases against the saved goldens, bench,
# a project build/run, rejected programs. No Rust compiler, no C backend, no cc.   tests/selfhost_stage2.sh [DRIVER]
# (The generation 1 = generation 2 fixpoint is tests/selfhost_elf_fixedpoint.sh; the old C fixpoint is selfhost_stage2_c.sh.)
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yerux="$(realpath "${1:-${YERUX:-target/selfhost-native/yerux-self}}")"
export YERUX_CC=/no/existe
status=0
printf 'fn main() { print(6 * 7) }\n' >"$tmp/hello.yx"
"$yerux" build "$tmp/hello.yx" -o "$tmp/hello"
[[ $("$tmp/hello") == 42 ]] || { printf 'selfhost stage2: miscompiled a program\n' >&2; status=1; }
cat >"$tmp/bench.yx" <<'YX'
import std.io
bench "quiet" { print("child stdout"); io.eprintln("child stderr") }
YX
"$yerux" bench --runs 2 "$tmp/bench.yx" >"$tmp/bench.out" 2>"$tmp/bench.err"
grep -Eq '^  bench quiet  min [0-9]+([.][0-9]+)? (ns|us|ms|s)  median .+  mean .+  \(2 runs\)$' "$tmp/bench.out"
grep -Fxq 'bench result: ok. 1 measured; 0 failed' "$tmp/bench.out"
if grep -Fq 'child stdout' "$tmp/bench.out" || [[ -s "$tmp/bench.err" ]]; then
  printf 'selfhost stage2: bench leaked child output\n' >&2
  exit 1
fi
# Context and ownership cases from the differential audit (goldens in tests/expected).
for name in selfhost_conditional_drop selfhost_const_parameter_width selfhost_explicit_generic_call selfhost_generic_closure_returns selfhost_option_map selfhost_tuple_concat conf_comptime_depth_999 clone_box_tree; do
  "$yerux" build "tests/$name.yx" -o "$tmp/context"
  "$tmp/context" >"$tmp/context.out"
  cmp "tests/expected/$name.out" "$tmp/context.out"
done
for name in e2326_selfhost_equal_signature e2327_selfhost_comptime_recursion e2328_selfhost_const_parameter_overflow; do
  if "$yerux" check "tests/$name.yx" >"$tmp/error" 2>&1; then
    printf 'selfhost stage2: accepted tests/%s.yx\n' "$name" >&2
    exit 1
  fi
  expected=$(head -n 1 "tests/expected/$name.err")
  grep -Fxq -- "$expected" "$tmp/error"
done
if "$yerux" build tests/e2132_box_clone_help.yx -o "$tmp/rejected-box" >"$tmp/error" 2>&1; then
  printf 'selfhost stage2: cloned a Box with a non-Clone payload\n' >&2
  status=1
fi
grep -F "type Box<Payload> has no method 'clone'" "$tmp/error"
"$yerux" check "$tmp/hello.yx" | grep -Fx 'ok: no type or ownership errors'
"$yerux" build "$tmp/hello.yx" --debug -o "$tmp/debug"
[[ $("$tmp/debug") == 42 ]]

mkdir -p "$tmp/project/src"
printf '[package]\nname = "sample"\nversion = "0.1.0"\n[dependencies]\n' >"$tmp/project/yerux.toml"
cat >"$tmp/project/src/main.yx" <<'YX'
import std.env
import std.io
import helper
fn main() {
  let args = env.args()
  print(args.at(1))
  match io.read_line() {
    Ok(next) => {
      match move next {
        Some(line) => { print(line.trim()) }
        None => { env.exit(1) }
      }
    }
    _ => { env.exit(1) }
  }
  env.exit(helper.status())
}
YX
printf 'pub fn status() -> Int { return 7 }\n' >"$tmp/project/src/helper.yx"
(cd "$tmp/project" && "$yerux" build)
test -x "$tmp/project/target/sample"
run_status=0
printf 'hello stdin\n' >"$tmp/stdin"
(cd "$tmp/project" && "$yerux" run -- --selfhost 'two words') <"$tmp/stdin" >"$tmp/stdout" || run_status=$?
[[ $run_status == 7 ]]
printf '%s\n' --selfhost 'hello stdin' >"$tmp/expected"
cmp "$tmp/expected" "$tmp/stdout"

printf 'fn main() { let value: Bool = 42 }\n' >"$tmp/invalid.yx"
if "$yerux" build "$tmp/invalid.yx" -o "$tmp/invalid" >"$tmp/error" 2>&1; then
  printf 'selfhost stage2: accepted an invalid program\n' >&2
  exit 1
fi
[[ ! -e "$tmp/invalid" ]]
if [[ $status == 0 ]]; then printf 'selfhost stage2 (native): standalone driver, goldens, bench and project ok\n'; fi
exit "$status"
