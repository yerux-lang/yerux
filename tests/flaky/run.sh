#!/usr/bin/env bash
dir=$1
chmod +x "$dir"/*
measure() { # label
  failed=0
  for i in $(seq 600); do perl -e 'alarm 120; exec @ARGV' "$dir/new" >"$dir/out" 2>&1 || { failed=$((failed+1)); [ $failed -le 3 ] && grep -A1 panic "$dir/out"; }; done
  echo "RATE $1 final: $failed failures in 600 runs"
  for i in $(seq 200); do "$dir/rounds" | grep ROUNDS || echo ROUNDS failed; done | sort -k2 -n | uniq -c | sed "s/^/$1 /"
}
measure idle
n=$(( $(sysctl -n hw.ncpu) * 4 ))
for i in $(seq $n); do yes >/dev/null & done
echo "load: $n busy processes"
measure loaded
kill $(jobs -p) 2>/dev/null
true
