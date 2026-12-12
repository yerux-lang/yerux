#!/usr/bin/env bash
# Parity ratchet: the Rust compiler's `check` output (recorded in tests/expected/oracle/selfhost_parity.txt) against
# `yerux-self check` on tracked programs. The differences that exist today are listed in tests/selfhost_parity.known;
# the test fails when a program does worse than its entry there. Programs with no recorded Rust output are skipped.
#
#   tests/selfhost_parity.sh                 error programs (e*.yx) and a few valid sentinels (light)
#   tests/selfhost_parity.sh --all           every tracked .yx of tests/, examples/ and selfhost/ (slow)
#   tests/selfhost_parity.sh --update [..]   shrink the list: drop or lower the entries that improved
#   tests/selfhost_parity.sh REGEX..         only the matching paths
#   YERUX_RUST=target/release/yerux tests/selfhost_parity.sh --record-oracle [--all] [..]
#                                            (re)record the Rust output of the selected programs
#   tests/selfhost_parity.sh --why [..]      also say what differs first in every program that is not `ok`:
#       no-position, position, underline, notes, count (errors more or less) or text (anything else)
#
# Levels, best first (a program with no entry must be `ok`):
#   ok       both accept, or both reject with the same output
#   text     both reject with the same first line; position, notes or later errors differ
#   differs  both reject with another first error
#   other    both reject, self-host without an `error:` line
#   accepts  only self-host accepts        rejects  only self-host rejects
# `slow` entries (programs that exhaust time or memory today) are not run.
# Environment: YERUX_BIN (selfhost driver, default target/selfhost-native), YERUX_RUST (only to record), JOBS (default 2), SELFHOST_PARITY_ADD=1 (let
# --update record new or worse entries: only when a new test exposes an old gap).
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C

all=0 update=0 why=0 record=0 patterns=()
for arg in "$@"; do
  case $arg in
    --all) all=1 ;;
    --update) update=1 ;;
    --why) why=1 ;;
    --record-oracle) record=1 ;;
    *) patterns+=("$arg") ;;
  esac
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
known=tests/selfhost_parity.known

ROOT="$PWD"; source tests/native_bin.sh
self=$(native_bin) || exit 2
oracle=tests/expected/oracle/selfhost_parity.txt
export PARITY_SELF=$self PARITY_TMP=$tmp PARITY_ORACLE=$tmp/oracle

sentinels='tests/selfhost_numeric_aliases.yx tests/modobj/app.yx tests/string_temp_compare.yx
tests/const_text.yx tests/temp_in_condition.yx examples/01_lists.yx examples/06_string.yx
tests/ptr_rw.yx tests/pe_ffi.yx tests/option_result_methods.yx tests/std_http_util.yx
tests/split_non_utf8.yx examples/real/jsonq/main.yx'
if ((all)); then
  git ls-files 'tests/*.yx' 'examples/*.yx' 'selfhost/*.yx' | grep -v '^tests/selfhost/' >"$tmp/files"
else
  {
    git ls-files 'tests/*.yx' 'examples/*.yx' | grep -E '^(tests|examples)/e[0-9][^/]*\.yx$'
    printf '%s\n' $sentinels
  } >"$tmp/files"
fi
sort -u -o "$tmp/files" "$tmp/files"
if ((${#patterns[@]})); then
  grep -E "$(IFS='|'; echo "${patterns[*]}")" "$tmp/files" >"$tmp/selected" || true
  mv "$tmp/selected" "$tmp/files"
fi
awk '$1 == "slow" { print $2 }' "$known" 2>/dev/null | sort >"$tmp/slow"
comm -23 "$tmp/files" "$tmp/slow" >"$tmp/run"

if ((record)); then
  rust=${YERUX_RUST:?--record-oracle needs YERUX_RUST=target/release/yerux}
  for file in $(cat "$tmp/run"); do
    wrc=0; out=$(timeout 60 "$rust" check "$file" 2>&1) || wrc=$?
    printf '=== %s %s\n%s\n' "$file" "$wrc" "$(grep -v '^[0-9]* error(s)\.\|^$' <<<"$out" || true)"
  done >"$tmp/recorded"
  # keep the entries of programs that were not re-recorded
  python3 -I - "$oracle" "$tmp/recorded" <<'PY'
import re, sys
def load(p):
    d = {}
    try: text = open(p).read()
    except FileNotFoundError: return d
    for m in re.finditer(r'^=== (\S+) (\d+)\n(.*?)(?=^=== |\Z)', text, re.S | re.M):
        d[m.group(1)] = (m.group(2), m.group(3))
    return d
old, new = load(sys.argv[1]), load(sys.argv[2])
old.update(new)
open(sys.argv[1], 'w').write(''.join(f'=== {k} {rc}\n{body}' for k, (rc, body) in sorted(old.items())))
print(f'selfhost parity: recorded {len(new)} programs ({len(old)} in the oracle)')
PY
  exit 0
fi
mkdir -p "$tmp/oracle"
python3 -I - "$oracle" "$tmp/oracle" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
for i, m in enumerate(re.finditer(r'^=== (\S+) (\d+)\n(.*?)(?=^=== |\Z)', text, re.S | re.M)):
    open(f'{sys.argv[2]}/{m.group(1).replace("/", "%")}', 'w').write(m.group(2) + '\n' + m.group(3))
PY
comm -12 "$tmp/run" <(ls "$tmp/oracle" | sed 's#%#/#g' | sort) >"$tmp/run2"; mv "$tmp/run2" "$tmp/run"

classify() {
  local file=$1 want got wrc=0 grc=0 level o
  o="$PARITY_ORACLE/${file//\//%}"
  wrc=$(head -n1 "$o"); want=$(tail -n +2 "$o")
  got=$(timeout 120 "$PARITY_SELF" check "$file" 2>&1) || grc=$?
  want=$(grep -v '^[0-9]* error(s)\.\|^$' <<<"$want" || true)
  got=$(grep -v '^yerux-self:\|^$' <<<"$got" || true)
  if [[ $wrc == 0 && $grc == 0 ]]; then level=ok
  elif [[ $wrc == 0 ]]; then level=rejects
  elif [[ $grc == 0 ]]; then level=accepts
  elif [[ $want == "$got" ]]; then level=ok
  elif [[ ${want%%$'\n'*} == "${got%%$'\n'*}" ]]; then level=text
  elif [[ $got == error:* ]]; then level=differs
  else level=other; fi
  local reason=
  if [[ $PARITY_WHY == 1 && $level != ok ]]; then reason=" $(reason_of "$want" "$got")"; fi
  printf '%s %s%s\n' "$level" "$file" "$reason"
}

# the first way in which two rejections differ
reason_of() {
  local want=$1 got=$2 wa ga
  wa=$(grep -m1 -- '-->' <<<"$want" || true)
  ga=$(grep -m1 -- '-->' <<<"$got" || true)
  if [[ -n $wa && -z $ga ]]; then echo no-position
  elif [[ ${wa##* } != "${ga##* }" ]]; then echo position
  elif [[ $(grep -c '^error' <<<"$want") != $(grep -c '^error' <<<"$got") ]]; then echo count
  elif [[ $(grep '\^' <<<"$want") != $(grep '\^' <<<"$got") ]]; then echo underline
  elif [[ $(grep '^ *= ' <<<"$want") != $(grep '^ *= ' <<<"$got") ]]; then echo notes
  else echo text; fi
}
export -f classify reason_of
export PARITY_WHY=$why
xargs -r -P "${JOBS:-2}" -I{} bash -c 'classify "$1"' _ {} <"$tmp/run" | sort -k2 >"$tmp/now"

touch "$known"
awk -v update="$update" -v add="${SELFHOST_PARITY_ADD:-0}" -v out="$tmp/known" '
  BEGIN { rank["ok"] = 0; rank["text"] = 1; rank["differs"] = 2; rank["other"] = 3; rank["accepts"] = 4; rank["rejects"] = 4 }
  FNR == NR { if ($1 !~ /^#/ && NF == 2) was[$2] = $1; else if ($1 ~ /^#/) print > out; next }
  {
    total++; level = $1; file = $2
    old = (file in was) ? was[file] : "ok"
    if (rank[level] > rank[old]) {
      printf "selfhost parity: worse: %s is `%s`, expected `%s`\n", file, level, old > "/dev/stderr"
      worse++
      if (update && add) was[file] = level
    } else if (rank[level] < rank[old]) {
      better++
      if (update) { if (level == "ok") delete was[file]; else was[file] = level }
      else printf "selfhost parity: better: %s is now `%s` (run with --update)\n", file, level
    }
    if (level == "ok") same++
    if (NF == 3) { print "why: " $3 " " file; reasons[$3]++ }
  }
  END {
    close(out)
    for (file in was) print was[file], file | ("sort -k2 >>\"" out "\"")
    for (reason in reasons) printf "selfhost parity: %d differ first in %s\n", reasons[reason], reason
    printf "selfhost parity: %d programs, %d identical, %d better than listed, %d worse\n", total, same, better, worse
    exit (worse && !(update && add)) ? 1 : 0
  }
' "$known" "$tmp/now" && status=0 || status=$?
if ((update)); then cp "$tmp/known" "$known"; fi
exit $status
