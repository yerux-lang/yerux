#!/usr/bin/env bash
# The stage selfhost/native.yx built with `--direct` must compile programs that use the library. Built by the direct emitter
# itself (which never frees a struct value) it ran its 1 GiB heap out and died with signal 11 on http_server_loopback and webkv;
# the emitter now hands such programs to the IR pipeline, so the stage is the same one.
cd "$(dirname "$0")/.." || exit 2
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
work=$(mktemp -d /tmp/yerux_direct_stage.XXXXXX)
trap 'rm -rf "$work"' EXIT
stages=$(dirname "$Y")
cp -r "$stages"/. "$work/" || exit 1
"$Y" build --direct selfhost/native.yx -o "$work/native" >/dev/null 2>&1 || { echo "FAIL build native.yx --direct"; exit 1; }
fails=0
for f in tests/http_server_loopback.yx examples/real/webkv/main.yx; do
  if "$work/yerux-self" build --direct "$f" -o "$work/out" >/dev/null 2>"$work/err"; then echo "ok   $f"; else echo "FAIL $f: $(tail -1 "$work/err")"; fails=$((fails+1)); fi
done
# and a program that makes struct values without end runs under --direct
"$Y" build --direct tests/direct_struct_churn.yx -o "$work/churn" >/dev/null 2>&1 && "$work/churn" >"$work/churn.out" 2>/dev/null && cmp -s "$work/churn.out" tests/expected/direct_struct_churn.out \
  && echo "ok   direct_struct_churn" || { echo "FAIL direct_struct_churn under --direct"; fails=$((fails+1)); }
[ $fails -eq 0 ] && echo "direct_stage: ok"
exit $fails
