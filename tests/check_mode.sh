#!/usr/bin/env bash
# The first line of a tests/*.yx declares how the runner treats it (see tests/README.md):
#   // mode: run             built and run on the C and native backends and under ASan; goldens .out/.code
#   // mode: check-error     `yerux check` must fail; golden .err (the name must start with e<number>_)
# The runner still decides by the name (tests/run_one.sh, and a dozen scripts that skip e*.yx), so this lint only keeps
# the declaration and the name from disagreeing and, with --new, requires the line in a test added after this script.
#
#   tests/check_mode.sh            every tests/*.yx that has the line must agree with its name
#   tests/check_mode.sh --new      also: every tests/*.yx added after this script was must have the line
set -uo pipefail
cd "$(dirname "$0")/.."
new=()
if [ "${1:-}" = "--new" ]; then
  # a shallow clone has no history to tell the new tests by: say so rather than pass in silence
  [ "$(git rev-parse --is-shallow-repository)" = true ] &&
    echo "check_mode: shallow clone, new tests are not checked (use fetch-depth: 0)" >&2
  # "new" means added after this script did: the tests written before the rule existed are not asked to follow it
  since="$(git log --diff-filter=A --format=%H -n 1 -- tests/check_mode.sh)"
  [ -n "$since" ] && mapfile -t new < <(git diff --name-only --diff-filter=A "$since" -- 'tests/*.yx')
  mapfile -t -O "${#new[@]}" new < <(git ls-files --others --exclude-standard -- 'tests/*.yx')
fi
bad=0
for f in tests/*.yx; do
  name="$(basename "$f" .yx)"
  mode="$(head -n 1 "$f" | sed -n 's#^// mode: \(run\|check-error\)[[:space:]]*$#\1#p')"
  want=run; case "$name" in e[0-9]*) want=check-error;; esac
  if [ -z "$mode" ]; then
    for n in "${new[@]}"; do
      [ "$n" = "$f" ] && { echo "$f: new test without a first line '// mode: $want'"; bad=1; }
    done
  elif [ "$mode" != "$want" ]; then
    echo "$f: says '// mode: $mode' but its name makes it a '$want' test"; bad=1
  fi
done
[ "$bad" = 0 ] && echo "check_mode: OK"
exit "$bad"
