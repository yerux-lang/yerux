# Yerux benchmarks

`src/` contains the Yerux benchmark programs. Run `python3 bench/run.py --all` to build and measure them with the normal IR route. Use `--check` to validate outputs; `tests/bench_default.sh` checks the standard build path.

Timing depends on processor, operating system, frequency scaling and background load. Use repeated runs on the same machine when comparing changes.
