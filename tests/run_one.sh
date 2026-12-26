#!/usr/bin/env bash
# One program of the regression suite (called by tests/run_all.sh, usually through xargs -P).
#   tests/run_one.sh <file.yx>      needs Y, EXP, RES, TO, BLESS in the environment (run_all.sh exports them)
# Writes $RES/<name>.row (table row), .log (diagnostics), .fails (count), .secs (elapsed).
# A run that hits the timeout is repeated once with twice the time (only timeouts; a real wrong answer is never
# retried), so machine load does not turn a slow run into a failure but a hang still fails.
f="$1"
source tests/aarch64_lib.sh
name="$(basename "$f" .yx)"
T="$(mktemp -d /tmp/yerux_one.XXXXXX)"
trap 'rm -rf "$T"' EXIT
LOG="$RES/$name.log"; : >"$LOG"
t0=$(date +%s%3N)
CUR="$name"
fails=0
export YX_IO_TEST=hello_env

run_exe() {
  local in=/dev/null
  local -a av=()
  [ -f "tests/$CUR.stdin" ] && in="tests/$CUR.stdin"
  [ -f "tests/$CUR.args" ] && mapfile -t av <"tests/$CUR.args"
  timeout "$TO" "$1" "${av[@]}" >"$T/stdout" 2>"$T/stderr" <"$in"
  CODE=$?
  if [ "$CODE" = 124 ]; then
    echo "(timeout after ${TO}s, retrying once with $((TO * 2))s)" >>"$LOG"
    timeout "$((TO * 2))" "$1" "${av[@]}" >"$T/stdout" 2>"$T/stderr" <"$in"
    CODE=$?
  fi
}

finish() {
  echo "$fails" >"$RES/$name.fails"
  echo $(( $(date +%s%3N) - t0 )) >"$RES/$name.secs"
  printf '%-28s %-6s %-6s\n' "$name" "$1" "$2" >"$RES/$name.row"
  exit 0
}

case "$name" in
  e[0-9]*)
    "$Y" check "$f" >"$T/stdout" 2>"$T/stderr"; rc=$?
    res=PASS
    if [ $rc -eq 0 ]; then res=FAIL
    elif [ "${YERUX_SELFHOST:-0}" = 1 ]; then
      # The bootstrap checker's diagnostic wire format is not the user-facing
      # golden format. In this mode these cases check rejection, not wording.
      res=PASS
    elif [ "$BLESS" = 1 ]; then cp "$T/stderr" "$EXP/$name.err"
    elif [ ! -f "$EXP/$name.err" ]; then res=NOGOLD
    elif ! cmp -s "$T/stderr" "$EXP/$name.err"; then
      res=FAIL; diff "$EXP/$name.err" "$T/stderr" | head -n 10 >>"$LOG"
    fi
    [ "$res" = PASS ] || fails=1
    finish "-" "$res";;
esac

n_res=PASS
# The selfhost driver builds and runs the program natively (no external compiler) and compares stdout, exit code and,
# when there is one, the whole stderr with the saved reference results in tests/expected/.
native_flags=()
if [ "$name" = ra_shrinkwrap ]; then native_flags+=(--no-opt); fi
if ! "$Y" build "$f" "${native_flags[@]}" -o "$T/n.bin" >/dev/null 2>"$T/buildn.err"; then
  n_res=FAIL
  { echo "== $name: native build failed"; head -n 8 "$T/buildn.err"; } >>"$LOG"
else
  run_exe "$T/n.bin"
  if [ "$BLESS" = 1 ]; then
    cp "$T/stdout" "$EXP/$name.out"; echo "$CODE" >"$EXP/$name.code"
    if [ -f "$EXP/$name.stderr" ]; then cp "$T/stderr" "$EXP/$name.stderr"; fi
  elif [ ! -f "$EXP/$name.out" ] || [ ! -f "$EXP/$name.code" ]; then
    n_res=NOGOLD
  elif ! same_output "$EXP/$name.out" "$T/stdout" || [ "$CODE" != "$(cat "$EXP/$name.code")" ]; then
    n_res=FAIL; { echo "== $name: native differs from golden (code $CODE)"; diff "$EXP/$name.out" "$T/stdout" | head -n 6; } >>"$LOG"
  fi
  if [ -f "$EXP/$name.stderr" ] && ! same_output "$EXP/$name.stderr" "$T/stderr"; then
    n_res=FAIL; { echo "== $name: native stderr differs from golden"; diff "$EXP/$name.stderr" "$T/stderr" | head -n 6; } >>"$LOG"
  fi
fi
case "$n_res" in FAIL|NOGOLD) fails=$((fails+1));; esac
finish "$n_res" "-"
