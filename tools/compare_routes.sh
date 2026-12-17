#!/usr/bin/env bash
# Compare the two x86-64 Linux routes of the selfhost driver on the whole corpus (the study in docs/IR-DEFAULT.md):
#   direct  `yerux-self build --direct` (selfhost/native.yx emits the ELF straight from the AST; falls back to the IR
#           pipeline). A driver older than 3.1 has no flag and went direct by default: DIRECT_FLAG= (empty) for it.
#   ir      `yerux-self build --native` (lower to IR, optimize, x64 emitter): what a plain `yerux build` does since 3.1
# For each program: how the default route got its executable (D: direct without the library, DL: direct with the
# library, F: fell back to the IR pipeline), the build time of both routes, whether each result matches the golden
# (or, without one, the direct result), the run time of each and the size of each executable.
#   tools/compare_routes.sh [-j N] OUT.tsv [PROGRAM.yx ...]
# Columns: program class direct_build_ms ir_build_ms direct_verdict ir_verdict direct_run_ms ir_run_ms direct_bytes ir_bytes
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C YERUX_LOCS=1 YX_IO_TEST=hello_env
ROOT=$PWD
source tests/native_bin.sh
Y=${Y:-$(native_bin)}
DIRECT_FLAG=${DIRECT_FLAG---direct}
export DIRECT_FLAG
jobs=3
[[ ${1:-} == -j ]] && { jobs=$2; shift 2; }
out=${1:?usage: compare_routes.sh [-j N] OUT.tsv [PROGRAM.yx ...]}; shift
files=("$@")
if [[ ${#files[@]} == 0 ]]; then
  for f in tests/*.yx examples/*.yx examples/real/*.yx examples/real/*/main.yx; do
    case ${f##*/} in e[0-9]*) ;; *) files+=("$f") ;; esac
  done
fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
stages=$(dirname "$Y")
"$Y" build selfhost/native.yx -o "$work/native" >/dev/null || { echo "cannot build native.yx" >&2; exit 2; }
export Y work stages
ms() { echo $(( $(date +%s%N) / 1000000 )); }
export -f ms
one() {
  local file=$1 name t gold= stdin=/dev/null a b class=F
  local -a args=()
  name=$(basename "${file%.yx}")
  t=$(mktemp -d "$work/one.XXXXXX")
  [[ -f ${file%.yx}.stdin ]] && stdin=${file%.yx}.stdin
  [[ -f ${file%.yx}.args ]] && mapfile -t args <"${file%.yx}.args"
  [[ $file == tests/$name.yx && -f tests/expected/$name.out ]] && gold=tests/expected/$name
  # how the default route builds it: the native stage with, then without, the library
  if "$Y" --emit-ast "$file" -o "$t/p.ast" >/dev/null 2>&1; then
    lines=$(wc -l <"$file")
    if timeout 120 "$work/native" "$t/p.ast" -o "$t/x" --user-lines "$((lines + 1))" --source "$file" >/dev/null 2>&1; then class=D
    elif timeout 120 "$work/native" "$t/p.ast" -o "$t/x" --user-lines "$((lines + 1))" --source "$file" --library "$stages/runtime/native-library.ast" >/dev/null 2>&1; then class=DL
    fi
  fi
  a=$(ms); timeout 180 "$Y" build "$file" $DIRECT_FLAG -o "$t/d.bin" >/dev/null 2>"$t/d.log"; drc=$?; b=$(ms); dbuild=$((b - a))
  a=$(ms); timeout 180 "$Y" build "$file" --native -o "$t/i.bin" >/dev/null 2>"$t/i.log"; irc=$?; b=$(ms); ibuild=$((b - a))
  run() { # exe prefix
    local s e
    s=$(ms); timeout 20 "$1" "${args[@]}" <"$stdin" >"$t/$2.out" 2>"$t/$2.err"; echo $? >"$t/$2.code"; e=$(ms)
    echo $((e - s)) >"$t/$2.ms"
  }
  if [[ -n $gold ]]; then
    cp "$gold.out" "$t/ref.out"; cat "$gold.code" >"$t/ref.code" 2>/dev/null || echo 0 >"$t/ref.code"
    [[ -f $gold.stderr ]] && cp "$gold.stderr" "$t/ref.err"
  fi
  dv="BUILD-FAIL"; iv="BUILD-FAIL"; dms=0; ims=0; dsz=0; isz=0
  if [[ $drc == 0 ]]; then
    run "$t/d.bin" d; dms=$(<"$t/d.ms"); dsz=$(stat -c %s "$t/d.bin")
    [[ -z $gold ]] && { cp "$t/d.out" "$t/ref.out"; cp "$t/d.code" "$t/ref.code"; cp "$t/d.err" "$t/ref.err"; }
  fi
  verdict() {
    if cmp -s "$t/$1.out" "$t/ref.out" && [[ $(<"$t/$1.code") == $(<"$t/ref.code") ]] &&
       { [[ $(<"$t/ref.code") != 101 || ! -f $t/ref.err ]] || [[ $(head -n1 "$t/$1.err") == "$(head -n1 "$t/ref.err")" ]]; }; then echo PASS
    else echo "FAIL($(<"$t/$1.code") want $(<"$t/ref.code"))"; fi
  }
  [[ $drc == 0 && -f $t/ref.out ]] && dv=$(verdict d)
  if [[ $irc == 0 ]]; then
    run "$t/i.bin" i; ims=$(<"$t/i.ms"); isz=$(stat -c %s "$t/i.bin")
    if [[ -f $t/ref.out ]]; then iv=$(verdict i); else iv="NOREF"; fi
  else
    iv="BUILD-FAIL: $(grep -m1 -E 'unsupported:|error|panic|native backend' "$t/i.log" | tr '\t' ' ' | cut -c1-110)"
  fi
  [[ $drc != 0 ]] && dv="BUILD-FAIL: $(grep -m1 -E 'unsupported:|error|panic' "$t/d.log" | tr '\t' ' ' | cut -c1-110)"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$file" "$class" "$dbuild" "$ibuild" "$dv" "$iv" "$dms" "$ims" "$dsz" "$isz" >"$t.row"
  rm -rf "$t"
}
export -f one
printf '%s\n' "${files[@]}" | xargs -P "$jobs" -I{} bash -c 'one "$1"' _ {}
cat "$work"/*.row | sort >"$out"
echo "compare_routes: $(wc -l <"$out") programs -> $out"
