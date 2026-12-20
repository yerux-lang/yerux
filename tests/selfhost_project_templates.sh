#!/usr/bin/env bash
# Verify each standalone project starter with tagged local repositories and no previous compiler.
set -euo pipefail
if [[ $# != 1 ]]; then
  echo "usage: $0 PATH/TO/yerux-self" >&2
  exit 2
fi
driver=$(realpath -e "$1")
fixtures=$(cd "$(dirname "$0")/project_templates" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/remotes" "$work/current"
export GIT_CONFIG_GLOBAL="$work/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
export YERUX_CC=/no/existe
git config --global "url.file://$work/remotes/.insteadOf" https://github.com/yerux-lang/

cases=(yoke yawl yurt yarrow yonder lib cli)
tags=(v0.7.0 v0.8.0 v0.7.0 v0.8.0 v0.8.0 '' '')
out=('Hello from Yoke!' 'Hello from Yawl!' 'Hello from Yurt at /hello/'      '<h1>Hello from Yarrow!</h1>' 'Hello from Yonder!' 5 'Hello, Yerux!')
for i in "${!cases[@]}"; do
  kind=${cases[i]}
  tag=${tags[i]}
  project="$work/sample-$kind"
  if [[ -n $tag ]]; then
    repo="$work/remotes/$kind.git"
    mkdir -p "$repo/src"
    printf '[package]\nname = "%s"\nversion = "%s"\n' "$kind" "${tag#v}" >"$repo/yerux.toml"
    cp "$fixtures/$kind/"*.yx "$repo/src/"
    git -C "$repo" init --quiet
    git -C "$repo" add .
    git -C "$repo" -c user.name=Fixture -c user.email=fixture@example.com -c commit.gpgSign=false commit -qm fixture
    git -C "$repo" tag "$tag"
  fi
  "$driver" new "$project" --template "$kind"
  for file in yerux.toml src/main.yx tests/smoke.yx README.md .gitignore .github/workflows/ci.yml; do
    test -s "$project/$file"
  done
  [[ ! -e "$project/yerux.lock" ]]
  if [[ -n $tag ]]; then
    grep -Fq "tag = \"$tag\"" "$project/yerux.toml"
  fi
  (
    cd "$project"
    "$driver" lock
    "$driver" build --locked
    "$driver" run --locked | grep -Fq "${out[i]}"
    "$driver" test --locked | grep -Fq '1 passed; 0 failed'
  )
done
# project_cli.rs: `new ROOT` builds, creates yerux.lock and runs the default starter
"$driver" new "$work/plain"
(
  cd "$work/plain"
  [[ ! -e yerux.lock ]]
  "$driver" build
  test -s yerux.lock
  "$driver" run | grep -Fxq 'Hello from Yerux!'
)
if "$driver" new "$work/rejected" --template bogus 2>"$work/err"; then exit 1; fi
grep -Fq 'unknown project template' "$work/err"
[[ ! -e "$work/rejected" ]]
echo keep >"$work/current/README.md"
if "$driver" new "$work/current" --template lib; then exit 1; fi
grep -Fxq keep "$work/current/README.md"
(
  cd "$work/current"
  "$driver" init
  if "$driver" init; then exit 1; fi
  "$driver" run | grep -Fxq 'Hello from Yerux!'
)
grep -Fxq keep "$work/current/README.md"
printf 'selfhost templates: %d/%d, init ok\n' "${#cases[@]}" "${#cases[@]}"
