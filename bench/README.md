# `bench/`: performance measurements

- `src/` contains benchmark programs compiled by Yerux; `run.py` executes the benchmark set and records timings.
- `selfhost.py` and `build/` support measurements of the self-hosted compiler and generated binaries.
- `ANALYSIS.md` describes known hotspots; `RESULTS.md` records measured comparisons and conditions.
- Build the compiler first with `cargo build --release`, then use `python3 bench/run.py --help` to see runner options.
- Run one benchmark at a time when investigating a change, and compare against the same backend and machine conditions.
- Performance work should preserve the correctness checks in [`tests/`](../tests/README.md); see [performance notes](../docs/PERF.md).
