#!/usr/bin/env bash
# Build the compiler stages from a signed native binary seed (the native route was removed in 3.0.0).
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/binary-seed.sh"
selfhost_stages=(lexer parser resolve types fmt yerux-self)

# A macOS arm64 installation (experimental) in the directory $2, cross-built by the Linux compiler $1 and with its
# runtime. The x86-64 direct emitter (native) stays out, as in the AArch64 archive.
build_macos_installation() {
  local driver=$1 output=$2 stage
  mkdir -p "$output" || return 1
  cp -R "$(dirname "$driver")/runtime" "$output/runtime" || return 1
  for stage in "${native_install_stages[@]}"; do
    [[ $stage == native ]] && continue
    echo "building $stage for macos-arm64"
    YERUX_SELFHOST_STAGE_STACK=1 "$driver" build "selfhost/$stage.yx" --target macos-arm64 -o "$output/$stage" || return 1
  done
}

# The files the driver reads next to the stages (std and the preludes it links).
prepare_selfhost_runtime() {
  local output=$1
  mkdir -p "$output/runtime"
  cp VERSION "$output/runtime/"
  mkdir -p "$output/runtime/project-templates"
  cp data/project-templates/*.yx "$output/runtime/project-templates/"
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
  prepare_selfhost_runtime "$work/rebuilt"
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
  printf 'usage: %s --binary-seed SEED_DIR MANIFEST_SHA256 OUTPUT_DIRECTORY\n' "$0" >&2
  printf '       (the legacy route was removed in 3.0.0; tools/native_from_seed.sh OUT builds from the pinned seed)\n' >&2
  exit 2
fi
