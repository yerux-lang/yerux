#!/usr/bin/env bash
# Check the diagnostic for a source file that imports itself.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/tests/native_bin.sh"; Y="${Y:-$(native_bin)}" || exit 2
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/tests"
cat >"$T/tests/almacen.yx" <<'SOURCE'
import almacen
fn main() {}
SOURCE

cd "$T"
if "$Y" check tests/almacen.yx >"$T/out" 2>"$T/err"; then
  echo "expected self-import to fail" >&2
  exit 1
fi
# the driver adds its own last line (`yerux-self: resolving ...`): compare the diagnostic itself
head -n 7 "$T/err" | cmp - "$ROOT/tests/expected/project_self_import.err"
# friction 371: in a package, `tests/polls.yx` importing `polls` means `src/polls.yx`
mkdir -p "$T/pkg/src" "$T/pkg/tests"
printf '[package]\nname = "polls"\nversion = "0.1.0"\n' >"$T/pkg/yerux.toml"
echo 'pub fn one() -> Int { return 1 }' >"$T/pkg/src/polls.yx"
printf 'import polls\ntest "one" { assert_eq(polls.one(), 1) }\n' >"$T/pkg/tests/polls.yx"
(cd "$T/pkg" && "$Y" test) >"$T/pkg.out"
grep -Fxq 'test result: ok. 1 passed; 0 failed' "$T/pkg.out"
echo "project_self_import: ok"
