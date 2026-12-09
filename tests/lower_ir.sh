#!/usr/bin/env bash
# The lowering in Yerux (selfhost/lower.yx, plan 2.0 B1) against the Rust one: for each program, the dump it makes
# from the self-hosted front end's tree must be `yerux ir --full --no-opt` without the `ranges:` lines, byte for byte.
#
#   tests/lower_ir.sh [PROGRAM.yx ...]      default: tests/lower_ir/*.yx, all of which must be covered
#
# With programs given, those outside the covered subset count as skipped. Y selects the compiler (default
# target/release/yerux); SELFHOST_BIN_DIR reuses built selfhost stages.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
Y=${Y:-$PWD/target/release/yerux}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

strict=0
programs=("$@")
if [ ${#programs[@]} = 0 ]; then
  programs=(tests/lower_ir/*.yx)
  strict=1
fi

bins=${SELFHOST_BIN_DIR:-}
if [[ -z $bins ]]; then
  source selfhost/bootstrap.sh
  set +e +u
  bins=$tmp/stages
  mkdir -p "$bins"
  for stage in lexer parser resolve yerux-self; do
    "$Y" build "selfhost/$stage.yx" --native -o "$bins/$stage" >/dev/null || { echo "lower_ir: cannot build $stage" >&2; exit 2; }
  done
  prepare_selfhost_runtime "$bins"
fi
"$Y" build selfhost/lower.yx -o "$tmp/lower" >/dev/null || { echo "lower_ir: cannot build lower.yx" >&2; exit 2; }
# the library's methods are lowered from their source
{
  cat src/prelude.yx src/prelude_string.yx
  # the number formatting writes its bignums as bare `List`, which the front end only knows as `List<Int>`
  sed -E '/^ *\/\//!{s/\bList\b([^<]|$)/List<Int>\1/g}' src/prelude_num.yx
  cat src/prelude_list.yx
  # Option and Result are already known to the front end and the lowerer.
  sed -n '/^impl/,$p' src/prelude_opt.yx
  # the thread handle and `spawn`; the rest of that prelude is channels and locks
  sed '/^impl Show for ThreadPanic/,$d' src/prelude_threads.yx
  # interpolating a type with its own `show`; the built-in ones are written by the lowerer
  sed -n '/^fn std__fmt_val</,/^}/p;/^fn std__panic_owned/,/^}/p;/^impl<T: Show> Show for List/,/^\/\/ .xs.split_at/p' src/prelude_fmt.yx
} >"$tmp/lib.yx"
"$bins/yerux-self" build "$tmp/lib.yx" --emit-ast -o "$tmp/lib.ast" >/dev/null || { echo "lower_ir: cannot parse the library" >&2; exit 2; }

ok=0 failed=0 skipped=0
for program in "${programs[@]}"; do
  [[ -f $program ]] || { echo "lower_ir: no such program: $program" >&2; exit 2; }
  # programs that must not compile have no IR
  "$Y" ir "$program" --full --no-opt >"$tmp/rust.ir" 2>/dev/null || continue
  if ! "$bins/yerux-self" build "$program" --emit-ast -o "$tmp/p.ast" >"$tmp/err" 2>&1; then
    skipped=$((skipped + 1))
    continue
  fi
  timeout 60 "$tmp/lower" "$tmp/p.ast" "$program" "$tmp/lib.ast" >"$tmp/yx.ir" 2>"$tmp/err"
  code=$?
  if [[ $code == 3 ]]; then
    skipped=$((skipped + 1))
    [[ $strict == 1 || -n ${VERBOSE:-} ]] && echo "SKIP $program: $(head -n1 "$tmp/err")"
    continue
  fi
  # the routines that release an aggregate carry a number of each compiler's own table of types
  unnumber='s/\(__drop_list\|__clear_list\|__drop_enum\|__drop_box\|__drop_env\)[0-9]*/\1/'
  grep -v '^  ranges:' "$tmp/rust.ir" | sed "$unnumber" >"$tmp/want.ir"
  sed -i "$unnumber" "$tmp/yx.ir"
  if [[ $code == 0 ]] && cmp -s "$tmp/want.ir" "$tmp/yx.ir"; then
    ok=$((ok + 1))
  else
    failed=$((failed + 1))
    echo "FAIL $program (exit $code): $(head -n1 "$tmp/err")"
    diff "$tmp/want.ir" "$tmp/yx.ir" | head -n8
  fi
done
echo "lower_ir: $ok identical, $failed different, $skipped not covered"
[[ $failed == 0 && $ok -gt 0 && ($strict == 0 || $skipped == 0) ]]
