#!/usr/bin/env bash
# Build the compiler stages from a native binary seed or from the 1.x C path.
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/binary-seed.sh"
selfhost_stages=(lexer parser resolve types codegen fmt yerux-self)

seed_selfhost() {
  local output=$1 stage
  local seed=${YERUX_SEED:-}
  mkdir -p "$output"
  if [[ -z $seed ]]; then
    cargo build -q
    seed=target/debug/yerux
  fi
  for stage in "${selfhost_stages[@]}"; do
    "$seed" build "selfhost/$stage.yx" -o "$output/$stage" >/dev/null
  done
}

compile_selfhost() {
  local compiler=$1 output=$2 reference=${3:-} source key stage
  mkdir -p "$output/cache/selfhost" "$output/cache/src/std" "$output/runtime"
  for source in selfhost/*.yx selfhost/*/*.yx stdlib/std/{env,fs,hash,hex,io,path,process}.yx; do
    key=${source/#stdlib\//src/}   # the resolver names the embedded stdlib `src/std/...` (a logical key)
    mkdir -p "$output/cache/$(dirname "$key")"
    "$compiler/lexer" "$source" --positioned >"$output/tokens"
    "$compiler/parser" "$output/tokens" >"$output/cache/$key"
  done
  for stage in "${selfhost_stages[@]}"; do
    source=selfhost/$stage.yx
    "$compiler/resolve" --bootstrap-link "$output/cache" "$source" >"$output/$stage.ast"
    if ! "$compiler/codegen" "$output/$stage.ast" >"$output/$stage.c"; then
      printf 'selfhost bootstrap: lowering failed for %s\n' "$source" >&2
      return 1
    fi
    if [[ -n $reference ]]; then
      cmp "$reference/$stage.c" "$output/$stage.c"
    fi
    if ! "${YERUX_CC:-cc}" -std=gnu11 -O0 -I src -Dmain=sc_stage_main "$output/$stage.c" src/c_selfhost_stage.c \
        -o "$output/$stage" -pthread -lm 2>"$output/cc.err"; then
      printf 'selfhost bootstrap: C compilation failed for %s\n' "$source" >&2
      head -n 20 "$output/cc.err" >&2
      return 1
    fi
  done
  prepare_selfhost_runtime "$output"
  "$output/yerux-self" build selfhost/package_tool.yx --stage -o "$output/package_tool"
}

# The files the driver reads next to the stages (headers, std and the preludes it links).
prepare_selfhost_runtime() {
  local output=$1
  mkdir -p "$output/runtime"
  cp VERSION "$output/runtime/"
  mkdir -p "$output/runtime/project-templates"
  cp src/project/templates/*.yx "$output/runtime/project-templates/"
  if [[ ${2:-} != native-only ]]; then
    cp src/c_runtime.h src/c_selfhost_*.[ch] "$output/runtime/"
  fi
  cp stdlib/prelude_{atomic,parallel}.yx "$output/runtime/"
  cp -R stdlib/std "$output/runtime/"
  { printf 'trait Hash { fn hash(view self) -> Int }\n'; cat stdlib/prelude_map.yx; } >"$output/runtime/prelude_map.yx"
  cp stdlib/prelude_arena.yx stdlib/prelude_iter.yx stdlib/prelude_error.yx selfhost/prelude_spawn.yx "$output/runtime/"
  # the selfhost knows JoinHandle/ThreadPanic/ThreadDone itself: link the rest (channels, Shared, locks, pool)
  sed -n '/^\/\/ Typed MPMC queue/,$p' stdlib/prelude_threads.yx >"$output/runtime/prelude_sync.yx"
  # the closure combinators of Option and Result that the selfhost does not lower by itself
  awk -v opt=" and_then unwrap_or_else filter is_some_and ok_or_else " \
      -v res=" map map_err and_then unwrap_or_else is_ok_and is_err_and " '
    /^impl<T> Option<T> \{/ { want = opt; print; next }
    /^impl<T, E> Result<T, E> \{/ { want = res; print; next }
    want == "" || /^    \/\// { next }
    /^}/ { print; want = ""; next }
    /^    fn / { name = $2; sub(/[<(].*/, "", name); keep = index(want, " " name " ") > 0 }
    keep { print; if ($0 == "    }") keep = 0 }
  ' stdlib/prelude_opt.yx >"$output/runtime/prelude_combinators.yx"
}

# The lowerer takes its source-level builtins from this linked tree.
prepare_native_library() {
  local driver=$1 output=$2 source=$3
  {
    cat stdlib/prelude.yx stdlib/prelude_string.yx
    # The number formatting uses bare List for its bignums.
    sed -E '/^ *\/\//!{s/\bList\b([^<]|$)/List<Int>\1/g}' stdlib/prelude_num.yx
    cat stdlib/prelude_list.yx
    # Option and Result themselves are builtins.
    sed -n '/^impl/,$p' stdlib/prelude_opt.yx
    sed '/^impl Show for ThreadPanic/,$d' stdlib/prelude_threads.yx
    sed -n '/^fn __worker_list_set</,/^}/p' stdlib/prelude_threads.yx
    sed -n '/^fn std__fmt_val</,/^}/p;/^fn std__split_at</,/^}/p;/^fn std__split_at_mut</,/^}/p;/^fn todo()/,/^}/p;/^fn unreachable()/,/^}/p;/^fn std__panic_owned/,/^}/p;/^impl<T: Show> Show for List/,/^\/\/ .xs.split_at/p' stdlib/prelude_fmt.yx
  } >"$source"
  "$driver" build "$source" --emit-ast -o "$output" >/dev/null
}

bootstrap_binary_seed() (
  local input=$1 digest=$2 output=$3 work stage runtime
  [[ $(uname -sm) == 'Linux x86_64' ]] || { seed_fail 'bootstrap requires Linux x86-64'; return 1; }
  input=$(realpath -e "$input")
  output=$(realpath -m "$output")
  cd "$(dirname "${BASH_SOURCE[0]}")/.."
  work=$(mktemp -d)
  trap 'rm -rf -- "$work"' EXIT
  cp -RP -- "$input" "$work/seed"
  verify_binary_seed "$work/seed" "$digest" || return 1
  # Compile checkout sources against their standard library, using the seed's
  # builtin AST until the new compiler can generate its own.
  prepare_selfhost_runtime "$work/rebuilt" native-only
  runtime="$work/rebuilt/runtime"
  cp -- "$work/seed/runtime/native-library.ast" "$runtime/"
  # Upgrade the emitter in the private seed copy first. Older signed seeds can
  # build the new emitter, but cannot request the larger stack in their output.
  "$work/seed/yerux-self" build selfhost/x64.yx --native --runtime "$runtime" -o "$work/emitter"
  mv -f -- "$work/emitter" "$work/seed/x64"
  for stage in "${native_install_stages[@]}"; do
    YERUX_SELFHOST_STAGE_STACK=1 "$work/seed/yerux-self" build "selfhost/$stage.yx" \
      --native --runtime "$runtime" -o "$work/rebuilt/$stage"
  done
  prepare_native_library "$work/rebuilt/yerux-self" "$runtime/native-library.ast" "$work/native-library.yx"
  mkdir -p "$output"
  for stage in "${native_install_stages[@]}"; do
    install "$work/rebuilt/$stage" "$output/$stage"
  done
  cp -R "$work/rebuilt/runtime" "$output/"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  if [[ $# == 4 && $1 == --binary-seed ]]; then
    bootstrap_binary_seed "$2" "$3" "$4"
    exit
  fi
  if [[ $# != 1 ]]; then
    printf 'usage: %s OUTPUT_DIRECTORY\n' "$0" >&2
    printf '       %s --binary-seed SEED_DIR MANIFEST_SHA256 OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
  fi
  mkdir -p "$1"
  destination=$(cd "$1" && pwd)
  if [[ ${YERUX_SEED:-} == */* && $YERUX_SEED != /* ]]; then
    export YERUX_SEED="$PWD/$YERUX_SEED"
  fi
  cd "$(dirname "$0")/.."
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  seed_selfhost "$work/seed"
  compile_selfhost "$work/seed" "$work/rebuilt"
  for stage in "${selfhost_stages[@]}" package_tool; do
    install "$work/rebuilt/$stage" "$destination/$stage"
  done
  cp -R "$work/rebuilt/runtime" "$destination/"
fi
