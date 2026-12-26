#!/usr/bin/env bash
# yerux new / init: plain projects and every template, from relative, nested and absolute paths, with spaces. Generated
# projects are checked, built, run and tested. Runs on Linux and macOS (bash 3.2).
#   tests/tool_new.sh                 the framework templates are only created: building them downloads the framework
#   YERUX_NET=1 tests/tool_new.sh     also lock, check, build and test them (needs git and the network)
# YERUX_BIN chooses the compiler.
set -u
cd "$(dirname "$0")/.."
root=$PWD
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
note() { echo "FAIL: $*"; fails=$((fails+1)); }
cd "$T" || exit 2

# run a command in a project; its output is shown when it fails
in_project() { # directory, arguments of yerux
  local dir=$1; shift
  (cd "$dir" && "$Y" "$@") >"$T/log" 2>&1 || { note "$dir: yerux $*: $(head -5 "$T/log")"; return 1; }
}

prints() { # directory, expected output, arguments of the program
  local dir=$1 want=$2; shift 2
  local got
  got=$(cd "$dir" && "$Y" run -- "$@" 2>"$T/log") || { note "$dir: run: $(head -5 "$T/log")"; return; }
  [ "$got" = "$want" ] || note "$dir: run printed '$got', not '$want'"
}

works() { # directory: the commands every new project has to pass
  in_project "$1" check && in_project "$1" build && in_project "$1" test
}

# ---- without a template
mkdir "with space"
for dir in plain ./dotted nested/deeper/leaf "with space/inside" "$T/absolute" trailing/ ; do
  "$Y" new "$dir" >"$T/log" 2>&1 || { note "new $dir: $(head -3 "$T/log")"; continue; }
  works "$dir" && prints "$dir" "Hello from Yerux!"
done
mkdir "with space/sibling" && (cd "with space/sibling" && "$Y" new ../up) >"$T/log" 2>&1 && works "with space/up" ||
  note "new ../up: $(head -3 "$T/log")"
mkdir initialized && (cd initialized && "$Y" init) >"$T/log" 2>&1 && works initialized || note "init: $(head -3 "$T/log")"

# ---- templates that need nothing from the network
for kind in lib cli; do
  for dir in "${kind}_plain" "./${kind}_dotted" "$kind/deeper/leaf" "with space/$kind" "$T/${kind}_absolute" "${kind}_trailing/"; do
    "$Y" new "$dir" --template "$kind" >"$T/log" 2>&1 || { note "new $dir --template $kind: $(head -3 "$T/log")"; continue; }
    works "$dir" || continue
    grep -q "1 passed" "$T/log" || note "$dir: its test did not run: $(tail -2 "$T/log")"
    if [ $kind = lib ]; then prints "$dir" 5
    else prints "$dir" "Hello, Yerux!"; prints "$dir" "Hello, Ada!" Ada; fi
  done
done

# ---- the generated workflow and README follow the compiler that wrote them
version=$("$Y" --version); version=${version##* }
for dir in lib_plain cli_plain; do
  grep -q "/yerux/v$version/install.sh" "$dir/.github/workflows/ci.yml" || note "$dir: ci.yml does not install $version"
  grep -q "YERUX_VERSION=$version " "$dir/.github/workflows/ci.yml" || note "$dir: ci.yml does not pin $version"
done
# the only release numbers in a new project: the compiler, the framework and the project's own 0.1.0
stale() { # directory, further number allowed
  grep -rhoE '[0-9]+\.[0-9]+\.[0-9]+' "$1" | grep -vxF -e "$version" -e 0.1.0 -e "${2:-0.1.0}" | sort -u | tr '\n' ' '
}
for dir in lib_plain cli_plain; do
  [ -z "$(stale "$dir")" ] || note "$dir: old versions: $(stale "$dir")"
done
# and none is written into the samples or the generator
old=$(grep -nE '[0-9]+\.[0-9]+\.[0-9]+' "$root"/data/project-templates/*.yx)
[ -z "$old" ] || note "a sample names a version: $old"
old=$(grep -nE '[0-9]+\.[0-9]+\.[0-9]+' "$root"/selfhost/pkg/starter.yx | grep -vE 'version = \\"0\.1\.0|return String\.from\("v[0-9.]+"\)')
[ -z "$old" ] || note "the generator names a version: $old"

# ---- framework templates
for kind in yoke yawl yurt yarrow yonder; do
  dir="with space/my_$kind"
  "$Y" new "$dir" --template "$kind" >"$T/log" 2>&1 || { note "new --template $kind: $(head -3 "$T/log")"; continue; }
  for file in yerux.toml src/app.yx src/main.yx tests/smoke.yx README.md .gitignore .github/workflows/ci.yml; do
    [ -s "$dir/$file" ] || note "$kind: $file is missing"
  done
  grep -q "^$kind = { git = " "$dir/yerux.toml" || note "$kind: no dependency in yerux.toml"
  grep -q "/yerux/v$version/install.sh" "$dir/.github/workflows/ci.yml" || note "$kind: ci.yml does not install $version"
  tag=$(sed -n 's/.*tag = "v\([^"]*\)".*/\1/p' "$dir/yerux.toml")
  [ -z "$(stale "$dir" "$tag")" ] || note "$kind: old versions: $(stale "$dir" "$tag")"
  if [ "${YERUX_NET:-0}" = 1 ]; then in_project "$dir" lock && works "$dir"; fi
done

# ---- what is refused, and leaves nothing behind
"$Y" new lib_plain --template lib >"$T/log" 2>&1 && note "a template over an existing directory"
"$Y" new plain >"$T/log" 2>&1 && note "new over an existing project"
"$Y" new nothing --template no_such >"$T/log" 2>&1 && note "an unknown template"
[ ! -e nothing ] || note "an unknown template left files"
"$Y" new yoke --template yoke >"$T/log" 2>&1 && note "a project named after its framework"

[ $fails = 0 ] && echo "tool_new: ok" || echo "tool_new: $fails failure(s)"
[ $fails = 0 ]
