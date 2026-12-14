#!/usr/bin/env bash
# AArch64 backend check under Unicorn and, when available, QEMU user-mode emulation.
#   Goldens (examples + tests), debug-alloc stderr, and differential fuzzing against x86-64.
#   Pass --system, --network, --process, --threads, or --ffi to run a QEMU fixture group.
#   Set YERUX to use another driver.
set -eo pipefail
cd "$(dirname "$0")/.."
# The compiler and the x86-64 reference are the selfhost driver (YERUX, or target/selfhost-native/yerux-self).
# Needs `pip install unicorn capstone`, and qemu-aarch64 for the fixture groups.
export YERUX=${YERUX:-$PWD/target/selfhost-native/yerux-self}
if [[ ! -x $YERUX ]]; then
  echo "a64_all: no selfhost driver at $YERUX (tools/native_from_seed.sh) or set YERUX" >&2; exit 2
fi
if [ "$#" -gt 0 ]; then
  exec python3 tests/a64_emu.py "$@"
fi
python3 tests/a64_emu.py
python3 tests/a64_emu.py --debug-alloc | tail -n 1
python3 tests/a64_fuzz.py -n "${FUZZ_N:-300}"
python3 tests/a64_fuzz.py --agg -n "${FUZZ_N:-300}"
