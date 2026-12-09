#!/usr/bin/env bash
# Check binary seed packaging, verification and tamper rejection with existing native stages.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "usage: $0 NATIVE_INSTALL" >&2
  exit 2
fi
installation=$(realpath -e "$1")
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
seed="$work/seed"
version=$(cat VERSION)
commit=$(git rev-parse HEAD)
digest=$(bash selfhost/binary-seed.sh pack "$installation" "$seed" "$version" "$commit")
digest=${digest%% *}
bash selfhost/binary-seed.sh verify "$seed" "$digest"
bash selfhost/binary-seed.sh pack "$installation" "$work/second" "$version" "$commit" >"$work/second.hash"
cmp "$seed/MANIFEST" "$work/second/MANIFEST"
grep -Fxq "version=$version" "$seed/MANIFEST"
grep -Fxq "source=$commit" "$seed/MANIFEST"
[[ ! -e "$seed/runtime/c_runtime.h" ]]

mkdir "$work/bin"
for utility in pwd uname mkdir mktemp mv rm; do
  ln -s "$(type -P "$utility")" "$work/bin/$utility"
done
printf '%s\n' '// mode: run' 'fn main() { print(42) }' >"$work/input.yx"
PATH="$work/bin" YERUX_CC=/no/existe "$seed/yerux-self" build "$work/input.yx" -o "$work/probe"
[[ $("$work/probe") == 42 ]]

reject() {
  local message=$1
  shift
  if "$@" >"$work/log" 2>&1; then
    printf 'binary seed: expected rejection (%s)\n' "$message" >&2
    return 1
  fi
  grep -Fq "$message" "$work/log"
}
invalid=$(printf '%064d' 0)
reject 'MANIFEST SHA-256 mismatch' bash selfhost/binary-seed.sh verify "$seed" "$invalid"

cp -R "$seed" "$work/extra"
touch "$work/extra/runtime/unlisted"
reject 'seed contents differ' bash selfhost/binary-seed.sh verify "$work/extra" "$digest"

cp -R "$seed" "$work/link"
ln -s native-library.ast "$work/link/runtime/alias"
reject 'only regular files' bash selfhost/binary-seed.sh verify "$work/link" "$digest"

printf '\0' >>"$seed/yerux-self"
reject 'seed contents differ' bash selfhost/bootstrap.sh --binary-seed "$seed" "$digest" "$work/installed"
[[ ! -e "$work/installed" ]]

printf 'selfhost binary seed: verified ELF boot and rejection of altered seeds\n'
