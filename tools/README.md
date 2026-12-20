# `tools/`: developer utilities

- `fuzz/` contains standalone Python fuzzers for syntax, backend parity, stdlib behavior, and compiler/self-host comparisons.
- `gen_release_key.sh`, `sign_seed.sh` and `verify_seed.sh` sign and check binary seeds locally; see [selfhost](../docs/SELFHOST.md). `seed_keys.sh` holds what they share.
- Fuzzers use the Python standard library and default to `target/selfhost-native/yerux-self`. Most accept `YERUX`; `fuzz_collections.py` uses `YERUX_compiler` and `YERUX_SELF`, while selfhost tools also accept `YERUX_SELFHOST`.
- See the [fuzzer guide](fuzz/README.md) for seeds, output directories, and replaying a failure.
- Fuzzing is exploratory and runs manually; the regression cases it finds should be reduced and moved into [`tests/`](../tests/README.md).
- Related workflows: [testing](../docs/TESTING.md), [robustness](../docs/ROBUSTNESS.md), and [architecture](../ARCHITECTURE.md).
