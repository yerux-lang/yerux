#!/usr/bin/env bash
# Build a native Windows x64 installation from a signed-seed Linux selfhost.
set -euo pipefail
if (( $# < 1 || $# > 2 )); then
  echo "usage: $0 OUTPUT [LINUX_STAGES]" >&2
  exit 2
fi
output=$(realpath -m -- "$1")
stages=
if [[ $# == 2 ]]; then stages=$(realpath -e -- "$2"); fi
cd "$(dirname "$0")/.."
if [[ -e $output || -L $output ]]; then
  echo "output already exists: $output" >&2
  exit 1
fi
mkdir -p -- "$(dirname "$output")"
work=$(mktemp -d "$(dirname "$output")/.windows-selfhost.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
if [[ -z $stages ]]; then
  stages=$work/linux
  bash tools/native_from_seed.sh "$stages"
fi
bundle=$work/installation
mkdir "$bundle"
cp -RP -- "$stages/runtime" "$bundle/"
for stage in yerux-self lexer parser resolve lower x64 package_tool fmt lsp; do
  name=$stage
  if [[ $stage == yerux-self ]]; then name=yerux; fi
  echo "Windows x64: $name.exe"
  YERUX_SELFHOST_STAGE_STACK=1 YERUX_CC=/no/existe "$stages/yerux-self" \
    build --target windows "selfhost/$stage.yx" -o "$bundle/$name.exe"
done
mv -T -- "$bundle" "$output"
