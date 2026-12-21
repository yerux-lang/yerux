# Performance

Yerux builds use the optimizing IR route by default. The optimizer performs leaf inlining, range analysis and scalar replacement; `YERUX_NO_INLINE=1`, `YERUX_NO_RANGES=1` and `YERUX_NO_SROA=1` disable individual passes for diagnosis.

The loop pass (`selfhost/opt_loops.yx`, off with `YERUX_NO_LOOPS=1`) shares loads of list header words, element loads and bounds checks along straight paths, moves loop-invariant code out of loops, runs counted loops in two copies and copies loops with a small literal count in front of themselves (`YERUX_NO_UNROLL=1` turns off only the last). It never changes where a panic happens: a checked operation moves out of a loop only when it is the first thing the first iteration would do, and the unchecked copy of a counted loop runs only when a guard that cannot fail has shown that no check in it can trigger.

Run `python3 bench/run.py --all` for timings on the current machine. Results vary with CPU frequency, kernel scheduling and memory pressure. Compare repeated runs on the same host; do not treat saved measurements as portable guarantees.

The benchmark corpus is in `bench/src/`. `bench/run.py --check` validates outputs and `tests/bench_default.sh` checks the ordinary build route.
