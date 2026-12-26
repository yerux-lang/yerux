#!/usr/bin/env bash
# The framework tags that `yerux new` pins (selfhost/pkg/starter.yx) against the newest stable tag of each repository.
# Needs git and the network. Exit 1 when one is behind, 2 when a repository cannot be read.
#   YERUX_FRAMEWORK_BASE_URL   a mirror holding NAME.git (default https://github.com/yerux-lang)
set -euo pipefail
cd "$(dirname "$0")/.."
base=${YERUX_FRAMEWORK_BASE_URL:-https://github.com/yerux-lang}
status=0
for name in yoke yawl yurt yarrow yonder; do
  pinned=$(sed -n "s/^  if kind == \"$name\" { return String.from(\"\\(v[0-9.]*\\)\") }\$/\\1/p" selfhost/pkg/starter.yx)
  [[ -n $pinned ]] || { echo "$name: no tag in selfhost/pkg/starter.yx" >&2; exit 2; }
  refs=$(git ls-remote --tags "$base/$name.git") || { echo "$name: cannot read $base/$name.git" >&2; exit 2; }
  newest=$(sed -nE 's#.*refs/tags/(v[0-9]+\.[0-9]+\.[0-9]+)$#\1#p' <<<"$refs" | sort -V | tail -1)
  if [[ $pinned == "$newest" ]]; then echo "$name: $pinned"
  else echo "$name: new projects pin $pinned, the newest release is ${newest:-none}"; status=1
  fi
done
exit $status
