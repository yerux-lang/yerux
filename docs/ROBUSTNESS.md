# Robustness

The selfhost compiler and native runtime are exercised by `tests/run_all.sh`, the fuzz programs under `tools/fuzz/`, and the fixed-point tests for compiler stages. Regression tests cover malformed input, allocation failure, stack limits, networking and filesystem errors.

Use `tests/runtime_hostile.sh` for hostile runtime inputs and `tests/selfhost_elf_fixedpoint.sh` for stage reconstruction.
