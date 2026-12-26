#!/usr/bin/env bash
dir=$1
chmod +x "$dir"/*
rate() { # name, times
  failed=0
  for i in $(seq "$2"); do
    perl -e 'alarm 120; exec @ARGV' "$dir/$1" >"$dir/out" 2>&1 || { failed=$((failed+1)); [ $failed -le 3 ] && grep -A1 panic "$dir/out"; }
  done
  echo "RATE $3 $1: $failed failures in $2 runs"
}
"$dir/probe" | sed 's/^/PROBE idle: /'
rate old 600 idle
rate new 600 idle
n=$(( $(sysctl -n hw.ncpu) * 4 ))
for i in $(seq $n); do yes >/dev/null & done
echo "load: $n busy processes"
"$dir/probe" | sed 's/^/PROBE loaded: /'
rate old 300 loaded
rate new 300 loaded
kill $(jobs -p) 2>/dev/null
true
