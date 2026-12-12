#!/usr/bin/env bash
# Build two successive selfhost generations through the native driver and compare every ELF.
# SELFHOST_BIN_DIR can supply an already installed native seed.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
seed=${SELFHOST_BIN_DIR:-$work/seed}
if [[ -z ${SELFHOST_BIN_DIR:-} ]]; then
  bash selfhost/bootstrap-native.sh "$seed"
fi
seed=$(realpath -e "$seed")
stages=(lexer parser resolve x64 a64 lower yerux-self types codegen fmt ir package_tool native lsp)
runner=$(type -P timeout)
mkdir "$work/bin"
for utility in pwd mkdir mv mktemp rm uname realpath; do
  ln -s "$(type -P "$utility")" "$work/bin/$utility"
done
# The tested phase has neither C headers nor any compiler outside the stages.
mkdir "$work/runtime"
cp -R "$seed/runtime/." "$work/runtime/"
rm -f "$work/runtime/"*.h "$work/runtime/"*.c

generate() {
  local driver=$1 output=$2 stage
  mkdir "$output"
  ln -s "$work/runtime" "$output/runtime"
  for stage in "${stages[@]}"; do
    printf '%s: %s\n' "$(basename "$output")" "$stage"
    PATH="$work/bin" YERUX_CC=/bin/false YERUX_SELFHOST_STAGE_STACK=1 "$runner" "${B5_STEP_TIMEOUT:-240}" \
      "$driver" build "selfhost/$stage.yx" --native --runtime "$work/runtime" -o "$output/$stage"
  done
}

generate "$seed/yerux-self" "$work/g1"
generate "$work/g1/yerux-self" "$work/g2"
for stage in "${stages[@]}"; do
  cmp "$work/g1/$stage" "$work/g2/$stage"
done
printf 'selfhost ELF fixed point: %d identical executables\n' "${#stages[@]}"
bash tests/selfhost_cli.sh "$work/g2/yerux-self"
bash tests/selfhost_pe.sh "$work/g2/yerux-self"
python=$(type -P python3)
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --transport
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --syntax
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --types
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --definition
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --imports
PATH="$work/bin" YERUX_CC=/no/existe YERUX="$work/g2/yerux-self" "$python" tests/lsp_session.py --hover
bash tests/selfhost_binary_seed.sh "$work/g2"
SELFHOST_BIN_DIR="$work/g2" bash tests/selfhost_diagnostics.sh

if [[ -n ${QEMU:-} ]]; then
  # every case compiles with the rebuilt driver; the comparison with the Rust AArch64 backend needs the Rust compiler
  # and is in tests/ci_rust.sh
  SELFHOST_BIN_DIR="$work/g2" bash tests/a64_yx.sh --compile-only
  SELFHOST_NATIVE_QEMU="$QEMU" YERUX_BIN="$work/g2/yerux-self" bash tests/selfhost_native.sh
fi
