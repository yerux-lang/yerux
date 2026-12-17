#!/usr/bin/env bash
# Copy structs passed and returned by value in a loop of 6.4M iterations: with the default `yerux build` the
# program prints the right sum and its peak resident memory stays under 32 MB (a leak of one struct per call would
# take well over 200 MB).
set -u
cd "$(dirname "$0")/.."
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
"$Y" build tests/tools/struct_loop_leak.yx -o "$work/loop" || { echo "FAIL build"; exit 1; }
python3 -I - "$work/loop" <<'P'
import os, sys
r, w = os.pipe()
pid = os.fork()
if pid == 0:
    os.dup2(w, 1); os.close(r); os.close(w); os.execv(sys.argv[1], [sys.argv[1]])
os.close(w)
out = b""
while True:
    c = os.read(r, 4096)
    if not c: break
    out += c
_, status, usage = os.wait4(pid, 0)
mb = usage.ru_maxrss / 1024
code = os.waitstatus_to_exitcode(status)
print(f"struct loop: exit {code}, output {out.decode().strip()}, peak {mb:.1f} MB")
sys.exit(0 if code == 0 and out.decode().strip() == "15352800" and mb < 32 else 1)
P
