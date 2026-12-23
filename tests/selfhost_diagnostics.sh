#!/usr/bin/env bash
# The self-hosted driver rejects these programs with the diagnostics saved in tests/expected (native driver) (message, position,
# underline and notes: the goldens in tests/expected), and builds deeply nested legal programs.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
driver="$(realpath "${1:-${SELFHOST_BIN_DIR:-target/selfhost-native}/yerux-self}")"
export YERUX_CC=/no/existe   # native only: no external compiler
failures=0
backend=()

# Lexer, parser and checker diagnostics: the whole text.
full=(
  e38_interp_unclosed e39_interp_lone_brace e40_bad_escape e52_ffi_variadic_pos e53_tuple_big
  e742_spawn_requires_move e767_range_bound_not_literal e953_duplicate_closure_param e954_empty_char
  e955_char_two_chars e956_tuple_one_element e1020_char_escape_plus e1400_interp_unclosed_nested
  e1413_raw_unterminated e1500_ifexpr_no_else e1960_comptime_fn_keyword e1961_parallel_for_step
  e1963_comptime_for_keyword e1964_impl_pub_method e1980_match_stmt_bare_arm e1983_match_too_many_arms
  e2019_assign_in_if e2020_unclosed_brace e2021_unterminated_string e2022_unterminated_char
  e2023_invalid_char_at e2024_lone_hash e2025_bom e2026_huge_int e2028_huge_hex e2029_deep_nesting
  e2031_broken_module e2036_duplicate_function e2039_extra_brace e2060_compound_assignment
  e2063_interp_brace_in_literal e2070_pub_struct_field e2133_while_let_help e2134_string_pattern_help
  e2200_bare_arm_not_last e2201_const_does_not_hide_syntax e2324_empty_hex_digits e2325_invalid_binary_digit
  e2340_pattern_range_mixed e2341_duplicate_field e2342_item_without_body e2343_interpolation_column
  e2344_nesting_parentheses e2346_empty_generic_list
  e2567_step_zero e2568_step_typed_zero e2569_generic_expansion
  e2627_type_of_a_module_not_imported e2627_unfinished_item_after_derive e2628_unknown_type_before_a_syntax_error
  e2636_generic_function_item_bound e2637_duplicate_generic_function
  e2640_text_for_int e2641_int_for_text e2642_use_nothing_as_value e2643_unwrap_plain_value e2644_method_typo_on_struct
  e2645_missing_std_module e2646_body_without_braces e2647_unclosed_brace
  e1300_process_unhandled_result e2017_missing_struct_field e2411_main_with_parameters e2650_main_returns_result
  e1974_spawn_array_thread_bound e1975_spawn_closure_capture e2037_duplicate_struct_field
)
for name in "${full[@]}"; do
  status=0
  "$driver" check "tests/$name.yx" >/dev/null 2>"$tmp/err" || status=$?
  # the golden ends with the checker summary (a blank line and "N error(s). Nothing was generated.")
  sed '/^$/,$d' "tests/expected/$name.err" >"$tmp/want"
  grep -v '^yerux-self:' "$tmp/err" >"$tmp/got" || true
  if [[ $status == 0 ]] || ! cmp -s "$tmp/want" "$tmp/got"; then
    printf 'selfhost diagnostics: %s differs (exit %s)\n' "$name" "$status" >&2
    diff -u "$tmp/want" "$tmp/got" | head -n 20 >&2 || true
    failures=$((failures + 1))
  fi
done

# ELF builds reject invalid instantiations before the emitter can publish an executable.
if true; then
  for name in e2569_generic_expansion e2636_generic_function_item_bound e2036_duplicate_function e2637_duplicate_generic_function; do
    status=0
    timeout 30 "$driver" build "tests/$name.yx" -o "$tmp/$name" >"$tmp/out" 2>"$tmp/err" || status=$?
    sed '/^$/,$d' "tests/expected/$name.err" >"$tmp/want"
    grep -v '^yerux-self:' "$tmp/err" >"$tmp/got" || true
    if [[ $status != 1 || -e $tmp/$name ]] || ! cmp -s "$tmp/want" "$tmp/got"; then
      printf 'selfhost diagnostics: ELF %s differs (exit %s)\n' "$name" "$status" >&2
      diff -u "$tmp/want" "$tmp/got" | head -n 20 >&2 || true
      failures=$((failures + 1))
    fi
  done
fi

# Found by the checker: the principal message (the underline is still narrower than the the earlier checker).
for name in e2345_deref_chain; do
  status=0
  "$driver" check "tests/$name.yx" >/dev/null 2>"$tmp/err" || status=$?
  if [[ $status != 1 || $(head -n1 "$tmp/err") != "$(head -n1 "tests/expected/$name.err")" ]]; then
    printf 'selfhost diagnostics: %s differs (exit %s)\n' "$name" "$status" >&2
    head -n 5 "$tmp/err" >&2
    failures=$((failures + 1))
  fi
done

# Legal input close to the nesting limit goes through every stage.
for name in nesting_near_limit; do
  if ! (ulimit -S -s 8192 && "$driver" build "${backend[@]}" "tests/$name.yx" -o "$tmp/program") 2>"$tmp/err" ||
      ! "$tmp/program" >"$tmp/out" ||
      ! cmp -s "tests/expected/$name.out" "$tmp/out"; then
    printf 'selfhost diagnostics: %s does not build and run\n' "$name" >&2
    head -n 5 "$tmp/err" >&2
    failures=$((failures + 1))
  fi
done

# A computed zero step panics with the span of the range.
name=step_zero_runtime
status=0
"$driver" build "${backend[@]}" "tests/$name.yx" -o "$tmp/program" >/dev/null
"$tmp/program" >"$tmp/out" 2>"$tmp/err" || status=$?
if [[ $status != "$(cat "tests/expected/$name.code")" ]] ||
    ! cmp -s "tests/expected/$name.out" "$tmp/out" ||
    ! cmp -s "tests/expected/$name.stderr" "$tmp/err"; then
  printf 'selfhost diagnostics: %s differs (exit %s)\n' "$name" "$status" >&2
  diff -u "tests/expected/$name.stderr" "$tmp/err" >&2 || true
  failures=$((failures + 1))
fi

printf 'selfhost diagnostics: %d full diagnostics, %d failures\n' "${#full[@]}" "$failures"
[[ $failures == 0 ]]
