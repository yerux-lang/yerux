#!/usr/bin/env bash
# Native selfhost driver: diagnostics with spans, the error corpus, project build, rejected programs.
# No alternate compiler or external toolchain.   tests/selfhost_codegen.sh [DRIVER]
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export YX_IO_TEST=hello_env
driver="$(realpath "${1:-${YERUX:-target/selfhost-native/yerux-self}}")"
export YERUX_CC=/no/existe

# diagnostics with spans: the driver draws `-->`, the source line and the underline (expected text next to each file)
spans=0
for file in tests/selfhost/spans/bad_*.yx; do
  want="${file%.yx}.err"
  status=0
  "$driver" build "$file" -o "$tmp/span-out" >/dev/null 2>"$tmp/span.err" || status=$?
  grep -v '^yerux-self:' "$tmp/span.err" >"$tmp/span.got" || true
  if [[ $status == 0 ]] || ! cmp -s "$want" "$tmp/span.got"; then
    printf 'selfhost spans: %s differs from %s (exit %s)\n' "$file" "$want" "$status" >&2
    diff -u "$want" "$tmp/span.got" | head -n 20 >&2 || true
    exit 1
  fi
  spans=$((spans + 1))
done
printf 'selfhost spans: %d diagnostics drawn with line, column and underline\n' "$spans"

# error corpus: for every tests/e*.yx the self-hosted driver should reject with the same first error as the saved golden
# compiler. Counted, not gated per file (SELFHOST_ERRORS=/tmp/x.tsv keeps the table); the floor below only guards
# against regressions of what already matches.
: >"$tmp/errors.tsv"
same=0; differs=0; other=0; accepts=0; errors_total=0
for file in tests/e[0-9]*.yx; do
  errors_total=$((errors_total + 1))
  want=$(grep -m1 '^error' "tests/expected/$(basename "$file" .yx).err" 2>/dev/null || true)
  got=$(timeout 20 "$driver" build "$file" -o "$tmp/err-self" 2>&1 | grep -m1 -v '^yerux-self:\|^ \|^$' || true)
  if [[ -z $want ]]; then kind=golden-empty
  elif [[ -z $got ]]; then kind=self-accepts; accepts=$((accepts + 1))
  elif [[ $want == "$got" ]]; then kind=same; same=$((same + 1))
  elif [[ $got == error:* ]]; then kind=differs; differs=$((differs + 1))
  else kind=other; other=$((other + 1)); fi
  printf '%s\t%s\t%s\t%s\n' "$file" "$kind" "$want" "$got" >>"$tmp/errors.tsv"
done
[[ -n ${SELFHOST_ERRORS:-} ]] && cp "$tmp/errors.tsv" "$SELFHOST_ERRORS"
printf 'selfhost error corpus: %d of %d tests/e*.yx give the same first error as the saved golden (tests/expected) (%d differ in wording, %d fail another way, %d are accepted)\n' \
  "$same" "$errors_total" "$differs" "$other" "$accepts"
if [[ $same -lt ${SELFHOST_ERROR_FLOOR:-200} ]]; then
  printf 'selfhost error corpus: fell below %d matching diagnostics\n' "${SELFHOST_ERROR_FLOOR:-200}" >&2
  exit 1
fi
# `build` compiles with the library and the derived impls in the tree: what it says of these must still be, word for
# word, what `check` says (the golden)
for name in e1032_derive_errors e1037_generic_impl_unknown_bound e1206_drop_dyn e2567_missing_main_before_body_errors \
    e2581_duplicate_fn_without_main e2614_impl_interpolation_needs_show; do
  if YERUX_LOCS=1 "$driver" build "tests/$name.yx" -o "$tmp/same-out" >/dev/null 2>"$tmp/same.err"; then
    printf 'selfhost driver built tests/%s.yx, which check rejects\n' "$name" >&2
    exit 1
  fi
  grep -v '^yerux-self:' "$tmp/same.err" >"$tmp/same.got" || true
  if ! cmp -s "tests/expected/$name.err" "$tmp/same.got"; then
    printf 'build and check differ on tests/%s.yx\n' "$name" >&2
    diff -u "tests/expected/$name.err" "$tmp/same.got" | head -n 20 >&2 || true
    exit 1
  fi
done
cp -R examples/project "$tmp/project"
"$driver" build "$tmp/project/yerux.toml"
"$tmp/project/target/hello-project" >"$tmp/project.out"
cmp tests/expected/oracle/selfhost_codegen_project.out "$tmp/project.out"
printf 'fn main() { print( }\n' >"$tmp/invalid.yx"
printf 'existing output\n' >"$tmp/invalid"
if "$driver" build "$tmp/invalid.yx" 2>"$tmp/invalid.err"; then
  printf 'selfhost driver accepted invalid syntax\n' >&2
  exit 1
fi
grep -qE -- '--> .*invalid\.yx:[0-9]+:[0-9]+' "$tmp/invalid.err"
printf 'existing output\n' | cmp - "$tmp/invalid"
printf 'import absent\nfn main() {}\n' >"$tmp/missing.yx"
if "$driver" build "$tmp/missing.yx" 2>"$tmp/missing.err"; then
  printf 'selfhost driver accepted a missing module\n' >&2
  exit 1
fi
grep -q "cannot find module 'absent'" "$tmp/missing.err"

cat >"$tmp/deferred-move.yx" <<'SOURCE'
fn consume(s: String) {}
fn main() {
  let text = String.from("owed")
  defer print(text)
  consume(move text)
}
SOURCE
if "$driver" build "$tmp/deferred-move.yx" 2>"$tmp/deferred-move.err"; then
  printf 'selfhost driver accepted use after move in a deferred statement\n' >&2
  exit 1
fi
grep -q 'this deferred statement uses' "$tmp/deferred-move.err"

for file in tests/e736_parallel_assign.yx tests/e737_parallel_mut_list.yx; do
  if "$driver" build "$file" -o "$tmp/invalid" 2>"$tmp/parallel.err"; then
    printf 'selfhost accepted a write through a parallel capture in %s\n' "$file" >&2
    exit 1
  fi
  grep -qE 'parallel for cannot assign to captured variable|only borrowed for reading' "$tmp/parallel.err"
done

cat >"$tmp/enum-empty-args.yx" <<'SOURCE'
enum Kind { Empty(), Word }
fn main() {
  let word = Kind.Word
  print(word == Kind.Word)
}
SOURCE
if "$driver" build "$tmp/enum-empty-args.yx" -o "$tmp/invalid" 2>"$tmp/enum-empty-args.err"; then
  printf 'selfhost derived implicit Equal for a parenthesized variant\n' >&2
  exit 1
fi
grep -q 'does not implement Equal' "$tmp/enum-empty-args.err"
printf 'selfhost codegen (native): spans, error corpus, project and rejected programs ok\n'
