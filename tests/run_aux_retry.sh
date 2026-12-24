#!/usr/bin/env bash
# tests/run_aux.sh retries a failed check once only when the failure is a timeout.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0

# expect <runs> <exit status> <output>: a check that prints <output> and exits with that status
expect() {
  local runs=$1 status=$2 output=$3 got
  : >"$tmp/runs"
  RES="$tmp" bash tests/run_aux.sh case bash -c 'echo x >>"$1"; printf "%s\n" "$2"; exit "$3"' _ \
    "$tmp/runs" "$output" "$status"
  got=$(wc -l <"$tmp/runs")
  if [[ $got != "$runs" ]]; then
    printf 'run_aux: ran %d times, want %d, for status %d and output: %s\n' "$got" "$runs" "$status" "$output"
    failures=1
  fi
}

expect 1 0 'timeout after 5s'
expect 1 1 '  timeouts=0, failures=1'
expect 1 1 $'timeouts=0, failures=1\nFAIL #3 from a.yx: missing clean file:line diagnostic'
expect 1 1 'selfhost test: directory parity, filtering, failures, timeout and usage ok'
expect 1 1 'net_read_timeout differs from its golden'
expect 1 1 $'FAIL #1 from a.yx: timeout; saved x\nFAIL #2 from b.yx: panic/signal; saved y'
expect 2 1 $'timeouts=1, failures=1\nFAIL #1 from a.yx: timeout; saved x'
expect 2 1 'FAIL case=7 timeout after 1.5s'
expect 2 1 'subprocess.TimeoutExpired: Command timed out after 60 seconds'
expect 2 1 'FAIL bfs: QEMU timed out'
expect 2 124 ''

[[ $failures == 0 ]] && echo "run_aux: only timeouts are retried"
