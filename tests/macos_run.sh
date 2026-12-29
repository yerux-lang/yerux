#!/usr/bin/env bash
# On macOS (the CI jobs macos-arm64-run and macos-x64-run): run the programs `macos_table.py --build DIR` made and compare stdout, exit
# code and, where there is one, stderr. From the repository root: tests read files of the tree. bash 3.2.
case "$(uname -sm)" in
  "Darwin arm64"|"Darwin x86_64") ;;
  *) echo "macos_run.sh: needs macOS"; exit 2 ;;
esac
dir=$1
export YX_IO_TEST=hello_env
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
total=0; fails=0
for code in "$dir"/*.code; do
  program=${code%.code}; name=${program##*/}; total=$((total+1))
  chmod +x "$program" # artifacts do not keep permissions
  set --
  if [ -f "$program.args" ]; then
    while IFS= read -r line; do set -- "$@" "$line"; done < "$program.args"
  fi
  input=/dev/null; [ -f "$program.stdin" ] && input=$program.stdin
  why=""
  codesign --verify --strict "$program" 2>"$T/sign" || why="signature: $(head -1 "$T/sign")"
  if [ -f "$program.symbols" ]; then # a --debug build: Apple's nm has to find the functions
    nm "$program" >"$T/nm" 2>&1 || why="$why nm: $(head -1 "$T/nm")"
    while IFS= read -r symbol; do grep -q " t $symbol\$" "$T/nm" || why="$why no symbol $symbol"; done <"$program.symbols"
  fi
  times=1; [ -f "$program.repeat" ] && times=$(cat "$program.repeat")
  run=0
  while [ $run -lt "$times" ] && [ -z "$why" ]; do # stops at the first run that differs
    run=$((run+1))
    perl -e 'alarm shift; exec @ARGV' 60 "$program" "$@" <"$input" >"$T/out" 2>"$T/err"
    got=$?
    [ "$got" = "$(cat "$code")" ] || why="$why exit code $got"
    cmp -s "$T/out" "$program.out" || why="$why stdout"
    if [ -f "$program.stderr" ]; then cmp -s "$T/err" "$program.stderr" || why="$why stderr"; fi
    [ -n "$why" ] && [ "$times" -gt 1 ] && why="$why (run $run of $times)"
  done
  if [ -n "$why" ]; then
    fails=$((fails+1)); echo "FAIL: $name: $why"
    diff "$program.out" "$T/out" | head -4; head -4 "$T/err"
  else echo "ok $name"; fi
done
echo "macos run: $total programs, $fails failures"
[ $total -gt 0 ] && [ $fails = 0 ]
