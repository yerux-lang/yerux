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
# a test finds its neighbours before `src/`: a missing or private item names the file that was chosen
echo 'fn hidden() -> Int { return 2 }' >"$T/pkg/tests/polls.yx"
echo 'pub fn two() -> Int { return 2 }' >>"$T/pkg/tests/polls.yx"
printf 'import polls\nfn main() { print("{polls.one()}") }\n' >"$T/pkg/tests/chosen.yx"
printf 'import polls\nfn main() { print("{polls.hidden()}") }\n' >"$T/pkg/tests/hidden.yx"
if (cd "$T/pkg" && "$Y" check tests/chosen.yx) >"$T/chosen.out" 2>&1; then echo "expected a missing item" >&2; exit 1; fi
grep -Fq "module 'polls' has no item called 'one'" "$T/chosen.out"
grep -Fq "public items of 'polls': two" "$T/chosen.out"
grep -Eq "module 'polls' was loaded from .*tests/polls\.yx" "$T/chosen.out"
if (cd "$T/pkg" && "$Y" check tests/hidden.yx) >"$T/hidden.out" 2>&1; then echo "expected a private item" >&2; exit 1; fi
grep -Eq "add \`pub\` before the function in .*tests/polls\.yx" "$T/hidden.out"
echo "project_self_import: ok"
