# `tools/`: developer utilities

- `fuzz/` contains standalone Python fuzzers for syntax, backend parity, stdlib behavior, and Rust/self-host comparisons.
- Fuzzers use the standard library only and take `target/release/yerux` by default; set `YERUX` to choose another binary.
- See the [fuzzer guide](fuzz/README.md) for seeds, output directories, and replaying a failure.
- Fuzzing is exploratory and runs manually; the regression cases it finds should be reduced and moved into [`tests/`](../tests/README.md).
- Related workflows: [testing](../docs/TESTING.md), [robustness](../docs/ROBUSTNESS.md), and [architecture](../ARCHITECTURE.md).
