#!/usr/bin/env bash
dir=$1
chmod +x "$dir"/*
for i in $(seq 300); do "$dir/gaps"; done >"$dir/gaps.txt"
awk '$1=="GAP"{n++; s=$5; if(s<60)a++; else if(s<100)b++; else if(s<150)c++; else d++; if(s>w)w=s; if($7>k)k=$7; if($9=="false")f++}
  END{printf "SHORT sleeps=%d under60=%d 60to99=%d 100to149=%d from150=%d worst=%d worstcheck=%d expired=%d\n",n,a,b,c,d,w,k,f}' "$dir/gaps.txt"
for i in $(seq 200); do "$dir/rounds" | grep ROUNDS || echo ROUNDS failed; done | sort | uniq -c
