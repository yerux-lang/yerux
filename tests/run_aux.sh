#!/usr/bin/env bash
# One auxiliary check of the suite (called by tests/run_all.sh): tests/run_aux.sh <name> <command...>
# Writes $RES/aux_<name>.{log,fails,secs,row}. A failure is retried ONCE alone only when it is a timeout: exit
# status 124 or a report of one in the output, and no FAIL line about something else. Words alone do not count
# ("timeouts=0", "timeout and usage ok"), so a retry cannot hide another failure.
# lsp_real is never retried: it has a hard limit of its own, and a second run would double it.
name="$1"; shift
t0=$(date +%s%3N)
"$@" >"$RES/aux_$name.log" 2>&1
rc=$?
# "timed out", "TimeoutExpired", "timeout after 5s", "...: timeout" or "timeout;" at the end of a clause, "timeouts=2"
timeout_report='timed out|TimeoutExpired|timeout after|(^|[ :(])timeout($|[;:])|timeouts=[1-9]'
only_timeouts() {
  grep -E '^FAIL' "$RES/aux_$name.log" | grep -qvE "$timeout_report" && return 1
  [ $rc -eq 124 ] || grep -qE "$timeout_report" "$RES/aux_$name.log"
}
if [ $rc -ne 0 ] && [ "$name" != lsp_real ] && only_timeouts; then
  echo "(retrying once after a timeout)" >>"$RES/aux_$name.log"
  "$@" >>"$RES/aux_$name.log" 2>&1; rc=$?
fi
echo $(( rc != 0 )) >"$RES/aux_$name.fails"
echo $(( $(date +%s%3N) - t0 )) >"$RES/aux_$name.secs"
printf '%-28s %s\n' "$name" "$([ $rc -eq 0 ] && echo PASS || echo FAIL)" >"$RES/aux_$name.row"
