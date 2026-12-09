#!/usr/bin/env bash
# Prepare a selfhost native installation from an existing 1.x seed.
set -euo pipefail
if [[ $# != 1 || $(uname -sm) != 'Linux x86_64' ]]; then
  echo "usage on Linux x86-64: YERUX_SEED=/path/to/yerux $0 OUTPUT_DIRECTORY" >&2
  exit 2
fi
seed=$(realpath -e "${YERUX_SEED:-target/debug/yerux}")
destination=$(realpath -m "$1")
cd "$(dirname "$0")/.."
source selfhost/bootstrap.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stages=(lexer parser resolve lower x64 a64 codegen fmt yerux-self package_tool)
for stage in "${stages[@]}"; do
  "$seed" build "selfhost/$stage.yx" --native --no-opt -o "$work/$stage"
done
prepare_selfhost_runtime "$work"
prepare_native_library "$work/yerux-self" "$work/runtime/native-library.ast" "$work/native-library.yx"
mkdir -p "$destination"
cp -R "$work/runtime" "$destination/"
for stage in "${stages[@]}"; do
  install "$work/$stage" "$destination/$stage"
done
