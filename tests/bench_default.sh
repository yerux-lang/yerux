#!/usr/bin/env bash
# Every program of bench/src, built with a plain `yerux build FILE` (the default route, the optimizing IR route), must
# compile, print the output saved in bench/baseline.json and stay inside the memory the saved reference used (4x plus
# 64 MB): a by-value struct loop that leaks (bench/src/structs.yx, tests/struct_loop_leak.yx) shows up here.
set -u
cd "$(dirname "$0")/.."
source tests/native_bin.sh; Y=$(ROOT=$PWD native_bin) || exit 2
YERUX=$Y python3 -I bench/run.py --all --runs 1 --no-write --check
