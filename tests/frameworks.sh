#!/usr/bin/env bash
# Run each framework package's own Yerux tests, including its example packages.
set -euo pipefail
export LC_ALL=C

root=$(cd "$(dirname "$0")/.." && pwd)
bin=${YERUX_BIN:-"$root/target/release/yerux"}
if [[ "$bin" != */* ]]; then
  bin=$(command -v -- "$bin") || { echo "frameworks: YERUX_BIN was not found on PATH" >&2; exit 2; }
fi
if [[ "$bin" != /* ]]; then bin="$PWD/$bin"; fi
if [[ ! -f "$bin" || ! -x "$bin" ]]; then
  printf 'frameworks: compiler is not executable: %s\n' "$bin" >&2
  exit 2
fi

manifests=$(mktemp)
trap 'rm -f -- "$manifests"' EXIT
find "$root/frameworks" \( -type d \( -name '.*' -o -name target \) -prune \) -o \
  \( -type f -name yerux.toml -print0 \) | sort -z > "$manifests"

total=0
passed=0
empty=0
while IFS= read -r -d '' manifest; do
  package=${manifest%/yerux.toml}
  name=${package#"$root/"}
  total=$((total + 1))
  start=$SECONDS
  printf '\n== %s ==\n' "$name"
  if output=$(
    cd "$package" || exit
    paths=()
    for dir in src tests; do
      if [[ -d "$dir" ]]; then paths+=("$dir"); fi
    done
    "$bin" test "${paths[@]}" 2>&1
  ); then
    printf '%s\n' "$output"
    passed=$((passed + 1))
    if [[ "$output" == 'no tests found'* ]]; then empty=$((empty + 1)); fi
    printf 'PASS %s (%ss)\n' "$name" "$((SECONDS - start))"
  else
    printf '%s\n' "$output"
    printf 'FAIL %s (%ss)\n' "$name" "$((SECONDS - start))"
  fi
done < "$manifests"

printf '\nframeworks: %s/%s packages passed (%s without tests)\n' "$passed" "$total" "$empty"
[[ "$total" -gt 0 && "$passed" -eq "$total" ]]
