# Documentation audit for 3.0.0

Run on `main` with the selfhost compiler built from the signed seed (December 2026). Only Markdown was changed.

## Checked

- `tests/doctests.sh`: 168 blocks of the book, the tour and the guide compiled and ran, 0 failed.
- `gen_cli_doc.py --check`, `tests/docs_links.sh` (every local link and anchor) and `tests/check_mode.sh --new`: clean.
- Every `tests/`, `tools/`, `scripts/`, `examples/`, `selfhost/` and `stdlib/` path named in backticks in `docs/`, `docs/book/`, the
  example READMEs and the root documents exists, except in plans and historical pages (below).
- The `yerux` commands and flags named in the guide, the book and the example READMEs against `yerux --help`.

## Fixed

- `docs/GUIDE.md`: no C backend, no `yerux c`, no `--native` needed, version example.
- `docs/book/16-tools.md`, `17-windows-and-targets.md`: build profiles without the C backend; the compiler on Windows is the selfhost one.
- `docs/TOOLCHAIN_FREE.md`: one compiler, no `--rust` column, no `yerux-self c`, no "needs `cc` or Rust" table, build from
  source with `tools/native_from_seed.sh`; anchor `#limits`.
- `docs/WINDOWS.md`, `docs/LSP.md` (tests are `tests/lsp_cases.py`, not `cargo test`), `docs/NET.md`, `docs/STDLIB_SYSTEM.md`,
  `docs/STDLIB_IO.md`, `docs/FFI.md`, `docs/TESTING.md` (durations), `docs/CLI_PARITY.md`, `docs/SELFHOST.md` (banner and headings that say
  which sections are history).

## Left as history (they describe the migration, not the present)

`docs/MIGRATION-3.0.md`, `MIGRATING_2.0.md`, `FRICTION.md`, `ROADMAP.md`, `PERF.md` (C columns are measurements), `plan-2.0/`,
`CONCURRENCY.md` and `RANGES.md` (design text that mentions the C backend as an oracle), the long middle of `SELFHOST.md`, and
`SIGNALS.md`, `GUI_PLAN.md`, `REAL_PROGRAMS.md` (plans and logs that name files since removed: `tests/sig_fuzz.py`,
`examples/gui/*`, `selfhost/codegen.yx`).

## Not fixable without touching `.yx`

- `--native` is still accepted by `build`, `run` and `test` as a no-op, and the example READMEs still use it; the driver prints no
  deprecation note.
- `--keep-c`, `--separate`, `--stage` and `--stage2` are still parsed only to be refused (`selfhost/yerux-self.yx`).
- The wording of `yerux doctor` ("MISSING (needed to build)") is in the driver.
