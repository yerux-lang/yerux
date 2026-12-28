#!/usr/bin/env bash
# Check the direct AST emitter's subset and the driver's native ELF path against recorded goldens.
# SELFHOST_NATIVE_QEMU also checks that the AArch64 driver covers the direct subset.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ROOT="$PWD"; source tests/native_bin.sh
driver=$(native_bin) || exit 2
library=${YERUX_RUNTIME_DIR:-$(dirname "$driver")/runtime}/native-library.ast
[[ -f $library ]] || { printf 'selfhost native: missing %s\n' "$library" >&2; exit 2; }
qemu=${SELFHOST_NATIVE_QEMU:-}
if [[ -z $qemu ]]; then YERUX_GDB_BIN="$driver" bash tests/gdb_native.sh; fi
export YX_IO_TEST=hello_env
# the goldens exercise the direct emitter itself, also on programs it hands to the IR pipeline in a real build
export YERUX_NATIVE_ALLOW_LEAKS=1
"$driver" build selfhost/native.yx --native -o "$tmp/native" >/dev/null

# expected stdout, exit status and first stderr line: tests/expected/selfhost_native/<name>.{out,code,err1} for the
# hand-written subset programs (recorded once from the recorded native backend), tests/expected/<name>.{out,code,stderr}
# for the corpus (the goldens run_all.sh checks every backend against)
compare() { # file: build with the self-hosted native backend and compare stdout and exit status with the golden
  local file=$1 backend=${2:-ast} name stdin=/dev/null out code err1
  name=$(basename "$file" .yx)
  local -a av=()
  [[ -f tests/$name.stdin ]] && stdin=tests/$name.stdin
  [[ -f tests/$name.args ]] && mapfile -t av <"tests/$name.args"
  [[ -f ${file%.yx}.stdin ]] && stdin=${file%.yx}.stdin
  [[ -f ${file%.yx}.args ]] && mapfile -t av <"${file%.yx}.args"
  if [[ $file == tests/selfhost/native/* ]]; then
    out=tests/expected/selfhost_native/$name.out; code=tests/expected/selfhost_native/$name.code; err1=tests/expected/selfhost_native/$name.err1
  else
    out=tests/expected/$name.out; code=tests/expected/$name.code; err1=
    [[ -f tests/expected/$name.stderr ]] && err1=tests/expected/$name.stderr
  fi
  # allocates until the bump heap is gone: only the pipeline that frees it can run it
  [[ $name == direct_struct_churn ]] && return 3
  # stack overflow reports exist in the IR pipeline only; the opt-in direct emitter keeps the plain runtime
  [[ $name == conc_thread_stack_overflow || $name == stack_overflow_* ]] && return 3
  [[ -f $out && -f $code ]] || return 3
  if [[ $backend == ast ]]; then
    "$driver" --emit-ast "$file" -o "$tmp/prog.ast" >/dev/null 2>"$tmp/native.err" || return 2
    local status=0 lines
    lines=$(( $(wc -l <"$file") + 1 ))
    "$tmp/native" "$tmp/prog.ast" -o "$tmp/self.bin" >/dev/null 2>"$tmp/native.err" || status=$?
    if [[ $status == 3 ]]; then
      "$tmp/native" "$tmp/prog.ast" -o "$tmp/self.bin" --library "$library" --user-lines "$lines" >/dev/null 2>"$tmp/native.err" || return 2
    elif [[ $status != 0 ]]; then
      return 2
    fi
  elif [[ $backend == a64 ]]; then
    "$driver" build --native --target aarch64 "$file" -o "$tmp/self.bin" >/dev/null 2>"$tmp/native.err" || return 2
  else
    "$driver" build --native "$file" -o "$tmp/self.bin" >/dev/null 2>"$tmp/native.err" || return 2
  fi
  local -a run=("$tmp/self.bin")
  if [[ $backend == a64 ]]; then run=("$qemu" "${run[@]}"); fi
  local rc_self=0 seconds=10
  if [[ $backend == a64 ]]; then seconds=30; fi
  timeout "$seconds" "${run[@]}" "${av[@]}" <"$stdin" >"$tmp/self.out" 2>"$tmp/self.err" || rc_self=$?
  # The AArch64 sysroot of the QEMU environment may lack a system library the program imports. Only the loader's own
  # report of that library counts: the program was built, and any other failure is still a failure.
  if [[ $backend == a64 && $rc_self == 127 ]] &&
     grep -q 'error while loading shared libraries: libsqlite3\.so\.0: cannot open shared object file' "$tmp/self.err"; then
    return 4
  fi
  if [[ $rc_self != "$(cat "$code")" ]] || ! cmp -s "$tmp/self.out" "$out"; then
    printf 'selfhost native: %s differs from its golden (self %s, want %s)\n' "$file" "$rc_self" "$(cat "$code")" >&2
    diff "$out" "$tmp/self.out" | head -n 8 >&2 || true
    return 1
  fi
  # a panic keeps its first line
  # (the x86-64 backend adds ": index N, length M" to a failed index; the other emitters print the short text)
  if [[ $rc_self == 101 && -n $err1 ]] && [[ $(head -n1 "$tmp/self.err" | sed -E 's/(index out of range): index -?[0-9]+, length [0-9]+$/\1/') != "$(head -n1 "$err1" | sed -E 's/(index out of range): index -?[0-9]+, length [0-9]+$/\1/')" ]]; then
    printf 'selfhost native: %s panics with a different message\n' "$file" >&2
    return 1
  fi
  return 0
}

# A compiler crash is distinct from an unsupported construct.
required() {
  local file=$1 backend=$2 status=0
  compare "$file" "$backend" || status=$?
  if [[ $status != 0 ]]; then
    printf 'selfhost native (%s): %s failed (%s)\n' "$backend" "$file" "$status" >&2
    cat "$tmp/native.err" >&2
    return 1
  fi
}

failures=0
arm_matches=0
arm_parity() {
  if [[ -z $qemu ]]; then return; fi
  # ffi_library links libz.so.1, which the cross C library of the QEMU environment does not have (exit 127). The SQL crash, index and transaction tests (thousands of simulated writes) and the iterated X25519 vector (1000 scalar multiplications) are too slow under QEMU emulation (timeout), covered natively
  case "${1##*/}" in std_sql_crash.yx|std_sql_index.yx|std_sql_txn.yx|std_crypto_x25519_iterated.yx|ffi_library.yx) return ;; esac
  local status=0
  compare "$1" a64 || status=$?
  case $status in
    0) arm_matches=$((arm_matches + 1)) ;;
    4) printf 'selfhost native (a64): %s built, not run (no AArch64 libsqlite3.so.0 in the sysroot)\n' "$1" ;;
    *) printf 'selfhost native (a64): %s failed (%s)\n' "$1" "$status" >&2
       cat "$tmp/native.err" >&2
       failures=$((failures + 1)) ;;
  esac
}

subset=0
for file in tests/selfhost/native/*.yx; do
  status=0
  compare "$file" || status=$?
  if [[ $status == 0 ]]; then
    subset=$((subset + 1))
    arm_parity "$file"
  else
    printf 'selfhost native: %s failed (%s)\n' "$file" "$status" >&2
    failures=$((failures + 1))
  fi
done
printf 'selfhost native: %d hand-written subset programs match their goldens\n' "$subset"

# the unsupported constructs are named, with exit code 3
printf 'fn main() {\n  let f = 1.5\n  print(f)\n}\n' >"$tmp/out_of_subset.yx"
"$driver" --emit-ast "$tmp/out_of_subset.yx" -o "$tmp/o.ast" >/dev/null 2>&1
status=0
"$tmp/native" "$tmp/o.ast" -o "$tmp/o.bin" >/dev/null 2>"$tmp/o.err" || status=$?
if [[ $status != 3 ]] || ! grep -q '^native: unsupported:' "$tmp/o.err"; then
  printf 'selfhost native: an out-of-subset program should exit 3 naming the construct (exit %s)\n' "$status" >&2
  failures=$((failures + 1))
fi

# Reproduce the previously overflowing compiler invocation under the ordinary Linux stack limit.
(
  ulimit -S -s 8192
  for backend in ast elf; do
    required tests/nesting_near_limit.yx "$backend"
  done
  required tests/conf_comptime_depth_999.yx elf
)
(
  ulimit -S -s 4096
  required tests/conf_comptime_depth_999.yx ast
)
required examples/01_lists.yx ast
required tests/eval_order_listset.yx ast
required tests/agg_enum_payloads.yx ast
required tests/agg_enum_in_struct.yx ast
required tests/panic_string_place.yx ast
required tests/agg_list_ops.yx ast
required tests/agg_list_set_oob.yx ast
required tests/n6_pop_empty.yx ast
required tests/arr_oob.yx ast
required tests/arr_index_neg_overflow.yx ast
required tests/range_array_loops.yx ast
required tests/generic_function_item.yx ast
required tests/t904_generic_pair.yx ast
required tests/defer_basic.yx ast
required tests/agg_flow_owned.yx ast
required tests/slice_oob_order.yx ast
required examples/18_raw_lines.yx ast
required tests/comptime_arrays.yx ast
required tests/edge_string_utf8_boundaries.yx ast
required tests/conf_for_step.yx ast
required tests/drop_basic.yx ast
required tests/drop_generic_move_order.yx ast
required tests/field_of_temporary.yx ast
required tests/conf_drop_user_fd.yx ast
required tests/arr_eq_show.yx ast
required tests/conc_runtime.yx ast
required tests/conc_sharing.yx ast
required tests/conc_spawn.yx ast
required tests/thread_panic_channel.yx ast
required tests/http_server_panic.yx ast
required tests/iter_basic.yx ast
required tests/iter_more.yx ast
required tests/own_deep_closure_drop.yx ast
required tests/dyn_handlers.yx ast
required tests/ffi_variadic.yx ast
required tests/generic_param_clone.yx ast
required tests/own_deep_scc_drop.yx ast
required tests/selfhost_or_owned.yx ast
required tests/slice_chunks.yx ast
# memory regression: both run the 1 GiB bump heap out unless local and returned fixed arrays are reclaimed
required tests/direct_array_churn.yx ast
required tests/std_crypto_x25519_iterated.yx ast

# Common AST emitter rejections are handled by the driver used in releases.
required tests/drop_flow.yx elf
required tests/generic_function_item.yx elf
required tests/std_toml_int_extremes.yx elf

# how much of the corpus is inside the subset
tried=0; inside=0; outside=0
for file in examples/*.yx tests/*.yx; do
  # conc_deadlock_*: the deadlock panic belongs to the default backend only
  # hostile_read_unbounded: reads 256 MiB of /dev/zero several times; the direct emitter's plain heap runs out first
  # std_signature, std_x509: thousands of verifications over lists, which the direct emitter never frees
  case "${file##*/}" in e[0-9]*|conc_deadlock_*|hostile_read_unbounded.yx|std_signature.yx|std_x509.yx) continue ;; esac
  tried=$((tried + 1))
  status=0
  compare "$file" || status=$?
  case $status in
    0) inside=$((inside + 1)); arm_parity "$file" ;;
    1) failures=$((failures + 1)) ;;
    *) outside=$((outside + 1)) ;;
  esac
done
printf 'selfhost native: %d of %d corpus programs compile with the direct AST emitter and match their goldens (%d outside the subset)\n' \
  "$inside" "$tried" "$outside"
if [[ -n $qemu ]]; then
  printf 'selfhost native: AArch64 matched %d of %d direct AST programs under QEMU\n' "$arm_matches" "$((inside + subset))"
fi
if [[ $inside -lt ${SELFHOST_NATIVE_FLOOR:-636} ]]; then
  printf 'selfhost native: fell below %d corpus programs\n' "${SELFHOST_NATIVE_FLOOR:-636}" >&2
  failures=$((failures + 1))
fi
[[ $failures == 0 ]]
