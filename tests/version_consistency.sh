#!/usr/bin/env bash
# The version that SPEC.md, docs/ROADMAP.md and README.md announce must be the one in VERSION,
# and the newest release heading of CHANGELOG.md must be the same one.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
v=$(tr -d '[:space:]' < "$root/VERSION")
fail=0
check() { # file, expected text
  if ! grep -qF -- "$2" "$root/$1"; then echo "version_consistency: $1 does not say \"$2\""; fail=1; fi
}
check SPEC.md "The current version is $v."
check docs/ROADMAP.md "State at version $v."
check README.md "Current version: **$v**"
top=$(grep -m1 -E '^## [0-9]+\.[0-9]+\.[0-9]+' "$root/CHANGELOG.md" | sed 's/^## //')
if [ "$top" != "$v" ]; then echo "version_consistency: the newest CHANGELOG.md release is $top, VERSION is $v"; fail=1; fi
[ $fail = 0 ] && echo "version_consistency: all documents announce $v"
exit $fail
