#!/usr/bin/env bash
# Smoke the AArch64 emitter in Yerux. SELFHOST_BIN_DIR selects the selfhost driver.
# --compile-only inventories all source cases, including any that fail to build.
set -euo pipefail
cd "$(dirname "$0")/.."
Y=${Y:-$PWD/target/selfhost-native/yerux-self}
QEMU=${QEMU:-qemu-aarch64}
compile_only=0
if [[ ${1:-} == --compile-only && $# == 1 && -n ${SELFHOST_BIN_DIR:-} ]]; then
  compile_only=1
elif [[ $# != 0 ]]; then
  echo 'usage: tests/a64_yx.sh [--compile-only (requires SELFHOST_BIN_DIR)]' >&2
  exit 2
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if [[ $compile_only == 0 ]]; then
  if [[ -n ${SELFHOST_BIN_DIR:-} && -x "$SELFHOST_BIN_DIR/a64" ]]; then
    ln -s "$(realpath "$SELFHOST_BIN_DIR/a64")" "$work/a64"
  else
    "$Y" build selfhost/a64.yx --native --no-opt -o "$work/a64" >/dev/null
  fi
fi
compiled=0
failed=0
driver_build() {
  YERUX_CC=/bin/false "$SELFHOST_BIN_DIR/yerux-self" build "$1" \
    --native --target aarch64 --no-opt -o "$2"
}

emit_case() {
  local name=$1
  local source=${2:-$work/$name.yx}
  if [[ $compile_only == 1 ]]; then
    if driver_build "$source" "$work/$name" >"$work/build.log" 2>&1; then
      compiled=$((compiled + 1))
    else
      failed=$((failed + 1))
      printf 'FAIL %s\n' "$name"
      cat "$work/build.log"
    fi
    return 0
  fi
  if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then
    driver_build "$source" "$work/$name"
  else
    "$Y" ir "$source" --full --no-opt >"$work/$name.ir"
    "$work/a64" "$work/$name.ir" -o "$work/$name"
  fi
  compiled=$((compiled + 1))
}

run_arm() { timeout 10 "$QEMU" "$@"; }

output_case() {
  local name=$1
  shift
  emit_case "$name"
  if [[ $compile_only == 1 ]]; then return 0; fi
  run_arm "$work/$name" >"$work/actual"
  printf '%s\n' "$@" >"$work/expected"
  cmp "$work/expected" "$work/actual"
}

cat >"$work/hello.yx" <<'YX'
fn main() {
  print("AArch64 ✓")
  print("")
  print("Yerux")
}
YX
if [[ -n ${SELFHOST_BIN_DIR:-} ]]; then
  cat >"$work/package_syscalls.yx" <<'YX'
fn main() {
  unsafe {
    print(__syscall(1026, -1, 0, 0, 0, 0, 0)) // Windows-only final path
    print(__syscall(73, -1, 2, 0, 0, 0, 0)) // Linux flock on an invalid fd
  }
}
YX
  output_case package_syscalls -38 -9
fi
output_case hello 'AArch64 ✓' '' Yerux
if [[ $compile_only == 0 ]]; then
  mv "$work/hello" "$work/repeated"
  emit_case hello
  compiled=$((compiled - 1))
  cmp "$work/hello" "$work/repeated"
fi

# An installed AArch64 stage can emit through the full driver under a compiler-free PATH.
if [[ $compile_only == 0 && -n ${SELFHOST_BIN_DIR:-} && -x $SELFHOST_BIN_DIR/a64 ]]; then
  mkdir "$work/bin"
  for utility in pwd mkdir mv mktemp rm uname; do
    ln -s "$(type -P "$utility")" "$work/bin/$utility"
  done
  driver() {
    PATH="$work/bin" YERUX_CC=/bin/false "$SELFHOST_BIN_DIR/yerux-self" "$@"
  }
  driver build "$work/hello.yx" --native --target aarch64 -o "$work/cli"
  run_arm "$work/cli" >"$work/actual"
  cmp "$work/expected" "$work/actual"
  driver build "$work/hello.yx" --target aarch64 -o "$work/default"
  cmp "$work/cli" "$work/default"

  cat >"$work/stage_stack.yx" <<'YX'
// mode: run
import std.env
fn descend(n: Int) -> Int {
  var frame = [0; 16384]
  frame.set(0, n)
  if n == 0 { return env.arg_count() }
  return descend(n - 1) + frame.at(0)
}
fn main() { print(descend(80)) }
YX
  YERUX_SELFHOST_STAGE_STACK=1 driver build "$work/stage_stack.yx" --target aarch64 -o "$work/stage_stack"
  [[ $(ulimit -S -s 8192 && run_arm "$work/stage_stack" one) == 3242 ]]
fi

cat >"$work/flow.yx" <<'YX'
fn main() {
  var i = -3
  var sum = 0
  while i != 0 {
    sum = sum.wrapping_add(i)
    i = i.wrapping_add(1)
  }
  if !(sum < 0) { print("wrong sign") }
  else if sum.wrapping_mul(3).wrapping_sub(1) == -19 { print("loop ok") }
  else { print("wrong value") }
  let max: Int = 9223372036854775807
  if max.wrapping_add(1) < max { print("wrapped") }
}
YX
output_case flow 'loop ok' wrapped

cat >"$work/calls.yx" <<'YX'
fn sum(x: Int) -> Int {
  if x == 0 { return 0 }
  return x.wrapping_add(sum(x.wrapping_sub(1)))
}
fn mix(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int, j: Int) -> Int {
  let tens = a.wrapping_add(h).wrapping_add(i)
  return tens.wrapping_mul(10).wrapping_add(sum(j))
}
fn main() {
  if mix(1, 2, 3, 4, 5, 6, 7, 8, 9, 3) == 186 { print("calls ok") }
}
YX
output_case calls 'calls ok'

cat >"$work/checked.yx" <<'YX'
fn calculate(x: Int, y: Int) -> Int { return -x + (x * y) / y - (x % y) }
fn quotient(x: UInt64, y: UInt64) -> UInt64 { return (x - y) / y + x % y }
fn main() {
  assert(calculate(-7, 3) == 1)
  assert(quotient(18446744073709551615u64, 2u64) == 9223372036854775807u64)
  print("checked ok")
}
YX
output_case checked 'checked ok'

panic_case() {
  local name=$1 source=$2 message=$3 status=0
  printf '%s\n' "$source" >"$work/$name.yx"
  emit_case "$name"
  if [[ $compile_only == 1 ]]; then return 0; fi
  run_arm "$work/$name" >"$work/actual" 2>"$work/panic" || status=$?
  [[ $status == 101 && ! -s "$work/actual" ]]
  [[ $(head -n1 "$work/panic") == "panic: $message" ]]
  grep -Fq "  at $work/$name.yx:" "$work/panic"
}

panic_case addition 'fn f(x: Int) -> Int { return x + 1 }
fn main() { let x = f(9223372036854775807) }' 'integer overflow in addition'
panic_case multiplication 'fn f(x: Int) -> Int { return x * -2 }
fn main() { let x = f(9223372036854775807) }' 'integer overflow in multiplication'
panic_case division 'fn f(x: Int, y: Int) -> Int { return x / y }
fn main() { let x: Int = 9223372036854775807; let y = f(x.wrapping_add(1), -1) }' 'integer overflow in division'
panic_case modulo 'fn f(x: UInt64, y: UInt64) -> UInt64 { return x % y }
fn main() { let x = f(1u64, 0u64) }' 'modulo by zero'
panic_case assertion 'fn main() { assert(false) }' 'assertion failed'
panic_case bounds 'fn f(i: Int) -> Int { let xs = [1, 2]; return xs.at(i) }
fn main() { let x = f(-1) }' 'index out of range'
panic_case user_panic 'fn main() { panic("falló ✓") }' 'falló ✓'
panic_case float_nan 'fn main() { let n = 0.0 / 0.0; print(n.to_int()) }' 'float is NaN or out of range for the integer type'
panic_case float_high 'fn main() { let n = 9223372036854775808.0; print(n.to_int()) }' 'float is NaN or out of range for the integer type'

cat >"$work/output.yx" <<'YX'
fn main() {
  let max: Int = 9223372036854775807
  print(max)
  print(max.wrapping_add(1))
  let low = -9223372036854775808.0
  print(low.to_int())
  print(0)
  print(true)
  print(false)
}
YX
output_case output 9223372036854775807 -9223372036854775808 -9223372036854775808 0 true false

parity_case() {
  local name=$1
  cp "tests/lower_ir/$name.yx" "$work/$name.yx"
  emit_case "$name"
  if [[ $compile_only == 1 ]]; then return 0; fi
  "$Y" build "$work/$name.yx" --native --target aarch64 --no-opt -o "$work/reference" >/dev/null
  run_arm "$work/reference" >"$work/expected"
  run_arm "$work/$name" >"$work/actual"
  cmp "$work/expected" "$work/actual"
}
parity_case branches
parity_case structs
parity_case for_array
parity_case fixed_arrays
parity_case lists
parity_case strings
parity_case box
parity_case heap_classes
parity_case closures
parity_case closures_owned
parity_case concat
parity_case floats
parity_case float_bits
parity_case assert_floats
parity_case float_interpolation
parity_case float_sqrt
parity_case atomic
parity_case range_from

golden_case() {
  local name=$1 stderr_mode=${2:-golden} status=0 stdin=/dev/null stderr=/dev/null
  local source=${3:-tests/$name.yx}
  local args=()
  [[ ! -f "tests/$name.stdin" ]] || stdin="tests/$name.stdin"
  [[ ! -f "tests/expected/$name.stderr" ]] || stderr="tests/expected/$name.stderr"
  [[ ! -f "tests/$name.args" ]] || mapfile -t args <"tests/$name.args"
  emit_case "$name" "$source"
  if [[ $compile_only == 1 ]]; then return 0; fi
  run_arm "$work/$name" "${args[@]}" <"$stdin" >"$work/actual" 2>"$work/stderr" || status=$?
  [[ $status == "$(cat "tests/expected/$name.code")" ]]
  cmp "tests/expected/$name.out" "$work/actual"
  if [[ $stderr_mode == golden || -f $stderr ]]; then cmp "$stderr" "$work/stderr"; fi
}
YX_IO_TEST=hello_env golden_case io_basic
golden_case io_stdin_all
golden_case io_exit
golden_case fs_basic
golden_case fs_links
YX_IO_TEST=hello_env golden_case env_basic
golden_case time_clock
golden_case env_process
golden_case process_pipes
golden_case process_timeout
golden_case std_net_accept

# Stdout and exit status use the existing goldens. Some successful recoveries
# Diagnostics are emitted only by native backends; compare them against the frozen AArch64 oracle.
thread_case() {
  local name=$1 reference_status=0
  local source=${2:-tests/$name.yx}
  golden_case "$name" native_stderr "$source"
  if [[ $compile_only == 1 ]]; then return 0; fi
  "$Y" build "$source" --native --target aarch64 --no-opt -o "$work/reference" >/dev/null
  run_arm "$work/reference" >"$work/reference.out" 2>"$work/reference.stderr" || reference_status=$?
  [[ $reference_status == "$(cat "tests/expected/$name.code")" ]]
  cmp "$work/reference.out" "$work/actual"
  cmp "$work/reference.stderr" "$work/stderr"
}
for fixture in conc_spawn concurrency_nested_spawn concurrency_channel concurrency_mutex conc_print \
    drop_worker drop_double_panic drop_panic thread_panic_message conc_channel_worker_panic \
    net_loopback concurrency_rwlock std_http_client; do
  thread_case "$fixture"
done
for fixture in range_panic_extreme range_panic_sized range_panic_neg; do
  thread_case "$fixture"
done
for fixture in hard2_dyn_nested_drop hard2_dyn_holders dyn_shapes dyn_handlers dyn_call_order hard2_dyn_generic_impls; do
  golden_case "$fixture"
done

# The target loader and libc are required only for the FFI fixtures.
if [[ $compile_only == 1 || -f ${QEMU_LD_PREFIX:-/usr/aarch64-linux-gnu}/lib/ld-linux-aarch64.so.1 ]]; then
  export QEMU_LD_PREFIX=${QEMU_LD_PREFIX:-/usr/aarch64-linux-gnu}
  parity_case extern_text
  for fixture in ffi_basic ffi_float32 ffi_text_contract ffi_variadic ptr_construct ptr_rw; do
    golden_case "$fixture"
  done
  thread_case ptr_null_read
  thread_case ffi_worker_tls tests/a64/ffi_worker_tls.yx
else
  echo 'a64_yx: FFI fixtures skipped (no AArch64 libc sysroot)'
fi

if [[ $compile_only == 1 ]]; then
  echo "a64_yx: $compiled compiled, $failed failed"
  exit "$((failed != 0))"
fi

cat >"$work/dynamic.ir" <<'IR'
program main=f1
fn f0 invoke(1 params, 2 vregs)
  b0:
    v1 = syscall v0
    Ret(Some(1))
fn f1 main(0 params, 2 vregs)
  b0:
    v0 = 39
    v1 = call f0(v0)
    Ret(None)
IR
status=0
"$work/a64" "$work/dynamic.ir" -o "$work/dynamic" 2>"$work/rejected" || status=$?
[[ $status == 3 && ! -e "$work/dynamic" ]]
grep -Fxq 'a64: unsupported: dynamic Linux syscall number' "$work/rejected"

echo "a64_yx: $compiled programs compiled and passed QEMU"
