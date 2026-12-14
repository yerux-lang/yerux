#!/usr/bin/env bash
# Matrix for the native routes of the selfhost driver: every program is built four ways and each result is compared with
# the golden (stdout and exit status; the first stderr line of a panic):
#   direct  `yerux-self build` (direct AST-to-ELF emission, falling back to the IR pipeline)
#   ir      `yerux-self build --native` (the IR pipeline: lower, x64)
#   self    `yerux-self --emit-ast` + the native stage (selfhost/native.yx)
#   yx      `yerux-self ir --full` + the x64 emitter in Yerux (selfhost/x64.yx)
# Without a golden the `direct` build is the reference. No Rust compiler and no C compiler are involved.
#
#   tests/native_matrix.sh [-j N] [--out FILE.tsv] [--update] [PROGRAM.yx ...]
#
# Without programs it runs the whole corpus, which is a heavy run. -j defaults to 2.
# A cell is PASS, FAIL (wrong result) or SKIP with the cause. The run fails on any FAIL, and when a program listed in
# tests/native_matrix.pass (lines "backend<TAB>program") no longer passes. --update rewrites that list from this run.
# Y is the selfhost driver (default: native_bin, i.e. YERUX_BIN or target/selfhost-native/yerux-self). SELFHOST_BIN_DIR
# reuses built selfhost stages; otherwise the stages are built with Y --native, which takes seconds.
set -uo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C YERUX_LOCS=1 YX_IO_TEST=hello_env
ROOT=$PWD
source tests/native_bin.sh
Y=${Y:-$(native_bin)}
[[ -x $Y ]] || { echo "native_matrix: no compiler at $Y (set Y)" >&2; exit 2; }

jobs=2; out=; update=0; files=()
while [[ $# -gt 0 ]]; do
  case $1 in
    -j) jobs=$2; shift ;;
    --out) out=$2; shift ;;
    --update) update=1 ;;
    -h|--help) sed -n 2,15p "$0"; exit 0 ;;
    -*) echo "native_matrix: unknown option $1" >&2; exit 2 ;;
    *) files+=("$1") ;;
  esac
  shift
done
if [[ ${#files[@]} == 0 ]]; then
  for f in tests/*.yx examples/*.yx examples/real/*.yx examples/real/*/main.yx; do
    case ${f##*/} in e[0-9]*) ;; *) files+=("$f") ;; esac
  done
fi

for f in "${files[@]}"; do
  [[ -f $f ]] || { echo "native_matrix: no such program: $f" >&2; exit 2; }
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bins=${SELFHOST_BIN_DIR:-}
if [[ -z $bins ]]; then
  bins=$work/stages
  mkdir -p "$bins"
  source selfhost/bootstrap.sh
  set +e
  for stage in "${selfhost_stages[@]}"; do
    "$Y" build "selfhost/$stage.yx" --native -o "$bins/$stage" >/dev/null || { echo "native_matrix: cannot build $stage" >&2; exit 2; }
  done
  prepare_selfhost_runtime "$bins"
fi
"$Y" build selfhost/native.yx --native -o "$work/native" >/dev/null || { echo "native_matrix: cannot build native.yx" >&2; exit 2; }
"$Y" build selfhost/x64.yx -o "$work/x64" >/dev/null || { echo "native_matrix: cannot build x64.yx" >&2; exit 2; }
export Y bins work

# the program's name for goldens: only tests/NAME.yx has them
one() {
  local file=$1 name t gold= stdin=/dev/null
  local -a args=()
  name=$(basename "${file%.yx}")
  t=$(mktemp -d "$work/one.XXXXXX")
  [[ -f ${file%.yx}.stdin ]] && stdin=${file%.yx}.stdin
  [[ -f ${file%.yx}.args ]] && mapfile -t args <"${file%.yx}.args"
  [[ $file == tests/$name.yx && -f tests/expected/$name.out ]] && gold=tests/expected/$name

  run() { # executable, prefix
    timeout 20 "$1" "${args[@]}" <"$stdin" >"$t/$2.out" 2>"$t/$2.err"
    echo $? >"$t/$2.code"
  }
  verdict() { # prefix: compare with the reference in $t/ref.*
    if cmp -s "$t/$1.out" "$t/ref.out" && [[ $(<"$t/$1.code") == $(<"$t/ref.code") ]] &&
       { [[ $(<"$t/ref.code") != 101 || ! -f $t/ref.err ]] || [[ $(head -n1 "$t/$1.err") == "$(head -n1 "$t/ref.err")" ]]; }; then
      echo PASS
    else
      echo "FAIL exit $(<"$t/$1.code"), want $(<"$t/ref.code")"
    fi
  }
  cause() { # log: the reason a build was refused, without file names and paths
    local line
    line=$(grep -m1 -E 'native backend:|unsupported:|^error|^SyntaxError|^codegen:|panic|out of memory' "$1")
    line=${line:-$(head -n1 "$1")}
    line=${line//$t/}
    line=${line% (used by function *}
    printf 'SKIP %s' "${line:-timeout}" | tr '\t' ' '
  }

  local direct ir self yx
  if [[ -n $gold ]]; then
    cp "$gold.out" "$t/ref.out"
    cat "$gold.code" >"$t/ref.code" 2>/dev/null || echo 0 >"$t/ref.code"
    [[ -f $gold.stderr ]] && cp "$gold.stderr" "$t/ref.err"
  fi
  if timeout 120 "$Y" build "$file" -o "$t/direct.bin" >"$t/direct.log" 2>&1; then
    run "$t/direct.bin" direct
    if [[ -z $gold ]]; then cp "$t/direct.out" "$t/ref.out"; cp "$t/direct.code" "$t/ref.code"; cp "$t/direct.err" "$t/ref.err"; fi
    direct=$(verdict direct)
  else
    direct=$(cause "$t/direct.log")
  fi
  if [[ ! -f $t/ref.out ]]; then
    ir="SKIP no reference"; self="SKIP no reference"; yx="SKIP no reference"
  else
    if timeout 120 "$Y" build "$file" --native -o "$t/ir.bin" >"$t/ir.log" 2>&1; then
      run "$t/ir.bin" ir; ir=$(verdict ir)
    else
      ir=$(cause "$t/ir.log")
    fi
    if ! timeout 120 "$bins/yerux-self" --emit-ast "$file" -o "$t/p.ast" >"$t/self.log" 2>&1; then
      self="$(cause "$t/self.log") [front]"
    elif timeout 120 "$work/native" "$t/p.ast" -o "$t/self.bin" >"$t/self.log" 2>&1; then
      run "$t/self.bin" self; self=$(verdict self)
    else
      self=$(cause "$t/self.log")
    fi
    if ! timeout 120 "$Y" ir "$file" --full >"$t/p.ir" 2>"$t/yx.log"; then
      yx="$(cause "$t/yx.log") [front]"
    elif timeout 120 "$work/x64" "$t/p.ir" -o "$t/yx.bin" >"$t/yx.log" 2>&1; then
      run "$t/yx.bin" yx; yx=$(verdict yx)
    else
      yx=$(cause "$t/yx.log")
    fi
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$file" "$direct" "$ir" "$self" "$yx" >"$t.row"
  rm -rf "$t"
}
export -f one

printf '%s\n' "${files[@]}" | xargs -P "$jobs" -I{} bash -c 'one "$1"' _ {}
cat "$work"/*.row 2>/dev/null | sort >"$work/matrix.tsv"
[[ -n $out ]] && cp "$work/matrix.tsv" "$out"

rows=$(wc -l <"$work/matrix.tsv")
if [[ $rows != "${#files[@]}" ]]; then
  echo "native_matrix: $rows rows for ${#files[@]} programs" >&2
  exit 2
fi
status=0
printf '%-8s %6s %6s %6s   (%d programs)\n' backend PASS FAIL SKIP "$rows"
column=2
for backend in direct ir self yx; do
  awk -F'\t' -v c=$column -v b=$backend '{ split($c, w, " "); n[w[1]]++ }
    END { printf "%-8s %6d %6d %6d\n", b, n["PASS"], n["FAIL"], n["SKIP"] }' "$work/matrix.tsv"
  column=$((column + 1))
done
column=2
for backend in direct ir self yx; do
  if awk -F'\t' -v c=$column '$c ~ /^SKIP/' "$work/matrix.tsv" | grep . >/dev/null; then
    echo "-- $backend SKIP by cause"
    awk -F'\t' -v c=$column '$c ~ /^SKIP/ { print substr($c, 6) }' "$work/matrix.tsv" | sort | uniq -c | sort -rn | head -n 12
  fi
  column=$((column + 1))
done
if awk -F'\t' '$2 ~ /^FAIL/ || $3 ~ /^FAIL/ || $4 ~ /^FAIL/ || $5 ~ /^FAIL/' "$work/matrix.tsv" | grep . >"$work/fails"; then
  echo "-- FAIL (program, direct, ir, self, yx)"
  cat "$work/fails"
  status=1
fi

awk -F'\t' '{ if ($2 == "PASS") print "direct\t" $1; if ($3 == "PASS") print "ir\t" $1; if ($4 == "PASS") print "self\t" $1; if ($5 == "PASS") print "yx\t" $1 }' \
  "$work/matrix.tsv" | sort >"$work/pass"
baseline=tests/native_matrix.pass
if [[ $update == 1 ]]; then
  # keep the entries of the programs this run did not cover
  { [[ -f $baseline ]] && awk -F'\t' 'NR == FNR { ran[$1] = 1; next } !($2 in ran)' "$work/matrix.tsv" "$baseline"
    cat "$work/pass"; } | sort >"$work/new"
  cp "$work/new" "$baseline"
  echo "native_matrix: $baseline updated"
elif [[ -f $baseline ]]; then
  lost=$(awk -F'\t' 'FILENAME == ARGV[1] { ran[$1] = 1; next } FILENAME == ARGV[2] { pass[$0] = 1; next }
    ($2 in ran) && !($0 in pass)' "$work/matrix.tsv" "$work/pass" "$baseline")
  if [[ -n $lost ]]; then
    echo "-- passed before and no longer do"
    echo "$lost"
    status=1
  fi
fi
exit $status
