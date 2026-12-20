# Performance

Yerux builds use the optimizing IR route by default. The optimizer performs leaf inlining, range analysis and scalar replacement; `YERUX_NO_INLINE=1`, `YERUX_NO_RANGES=1` and `YERUX_NO_SROA=1` disable individual passes for diagnosis.

Run `python3 bench/run.py --all` for timings on the current machine. Results vary with CPU frequency, kernel scheduling and memory pressure. Compare repeated runs on the same host; do not treat saved measurements as portable guarantees.

The benchmark corpus is in `bench/src/`. `bench/run.py --check` validates outputs and `tests/bench_default.sh` checks the ordinary build route.
