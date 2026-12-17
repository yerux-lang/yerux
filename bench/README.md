# `bench/`: performance measurements

- `src/` contains benchmark programs compiled by Yerux; `run.py` executes the benchmark set and records timings.
- `baseline.json` holds the saved output and times of the former C reference programs (C and Rust sources were removed); `run.py` needs no cc/gcc/rustc and compares Yerux against it. It builds with a plain `yerux build` (`--route direct` for `--direct`); `--all --check` runs every program that has a saved reference and fails on a wrong output or a leak (`tests/bench_default.sh`).
- `selfhost.py` and `build/` support measurements of the self-hosted compiler and generated binaries.
- `ANALYSIS.md` describes known hotspots; `RESULTS.md` records measured comparisons and conditions.
- Build the compiler first with `tools/native_from_seed.sh target/selfhost-native` (or point `YERUX` at a driver), then use `python3 bench/run.py --help` to see runner options.
- Run one benchmark at a time when investigating a change, and compare against the same backend and machine conditions.
- Performance work should preserve the correctness checks in [`tests/`](../tests/README.md); see [performance notes](../docs/PERF.md).
