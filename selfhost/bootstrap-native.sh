#!/usr/bin/env bash
# Prepare a selfhost native installation with an installed selfhost driver (YERUX_SEED, default
# target/selfhost-native/yerux-self); tools/native_from_seed.sh builds the first one from the signed seed.
set -euo pipefail
if [[ $# != 1 || $(uname -sm) != 'Linux x86_64' ]]; then
  echo "usage on Linux x86-64: YERUX_SEED=/path/to/yerux-self $0 OUTPUT_DIRECTORY" >&2
  exit 2
fi
seed=$(realpath -e "${YERUX_SEED:-target/selfhost-native/yerux-self}")
destination=$(realpath -m "$1")
cd "$(dirname "$0")/.."
source selfhost/bootstrap.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
stages=("${native_install_stages[@]}")
"$seed" build selfhost/x64.yx --native --no-opt -o "$work/seed-emitter"
for stage in "${stages[@]}"; do
  "$seed" ir "selfhost/$stage.yx" --full --no-opt >"$work/stage.ir"
  YERUX_SELFHOST_STAGE_STACK=1 "$work/seed-emitter" "$work/stage.ir" -o "$work/$stage"
done
prepare_selfhost_runtime "$work"
prepare_native_library "$work/yerux-self" "$work/runtime/native-library.ast" "$work/native-library.yx"
mkdir -p "$destination"
cp -R "$work/runtime" "$destination/"
for stage in "${stages[@]}"; do
  install "$work/$stage" "$destination/$stage"
done
