#!/usr/bin/env bash
# The lowering in Yerux (selfhost/lower.yx, plan 2.0 B1) against the previous compiler one: for each program, the dump it makes
# from the self-hosted front end's tree must be `yerux ir --full --no-opt` without the `ranges:` lines, byte for byte.
#
#   tests/lower_ir.sh [PROGRAM.yx ...]      default: tests/lower_ir/*.yx plus selected runtime regressions
#
# With programs given, those outside the covered subset count as skipped. Y selects the compiler (default
# target/selfhost-native/yerux-self); SELFHOST_BIN_DIR reuses built selfhost stages.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
Y=${Y:-$PWD/target/selfhost-native/yerux-self}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

strict=0
programs=("$@")
if [ ${#programs[@]} = 0 ]; then
  programs=(tests/lower_ir/*.yx tests/assert_eq_float.yx tests/const_deep_lower.yx)
  strict=1
fi

bins=${SELFHOST_BIN_DIR:-}
source selfhost/bootstrap.sh
set +e +u
if [[ -z $bins ]]; then
  bins=$tmp/stages
  mkdir -p "$bins"
  for stage in lexer parser resolve yerux-self; do
    "$Y" build "selfhost/$stage.yx" --native -o "$bins/$stage" >/dev/null || { echo "lower_ir: cannot build $stage" >&2; exit 2; }
  done
  prepare_selfhost_runtime "$bins"
fi
lower=$tmp/lower
library=$tmp/lib.ast
if [[ -x $bins/lower && -f $bins/runtime/native-library.ast ]]; then
  lower=$bins/lower
  library=$bins/runtime/native-library.ast
else
  "$Y" build selfhost/lower.yx -o "$lower" >/dev/null || { echo "lower_ir: cannot build lower.yx" >&2; exit 2; }
  prepare_native_library "$bins/yerux-self" "$library" "$tmp/lib.yx" ||
    { echo "lower_ir: cannot parse the library" >&2; exit 2; }
fi

ok=0 failed=0 skipped=0
for program in "${programs[@]}"; do
  [[ -f $program ]] || { echo "lower_ir: no such program: $program" >&2; exit 2; }
  # programs that must not compile have no IR
  "$Y" ir "$program" --full --no-opt >"$tmp/reference.ir" 2>/dev/null || continue
  if ! "$bins/yerux-self" build "$program" --emit-ast -o "$tmp/p.ast" >"$tmp/err" 2>&1; then
    skipped=$((skipped + 1))
    continue
  fi
  timeout 60 "$lower" "$tmp/p.ast" "$program" "$library" >"$tmp/yx.ir" 2>"$tmp/err"
  code=$?
  if [[ $code == 3 ]]; then
    skipped=$((skipped + 1))
    [[ $strict == 1 || -n ${VERBOSE:-} ]] && echo "SKIP $program: $(head -n1 "$tmp/err")"
    continue
  fi
  # the routines that release an aggregate carry a number of each compiler's own table of types
  unnumber='s/\(__drop_list\|__clear_list\|__drop_enum\|__drop_box\|__drop_env\)[0-9]*/\1/'
  grep -v '^  ranges:' "$tmp/reference.ir" | sed "$unnumber" >"$tmp/want.ir"
  sed -i "$unnumber" "$tmp/yx.ir"
  # A mut Bool can point into a packed array. Its shared ABI uses one byte.
  if [[ $program == tests/lower_ir/lists.yx ]]; then
    sed -i '/^fn .* flip(/,/^fn / { s/load \[v0+0\]/load8 [v0+0]/; s/store \[v0+0\]/store8 [v0+0]/; }' "$tmp/want.ir"
  fi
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
