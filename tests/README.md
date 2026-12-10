# Tests

## Run the suite

From the repository root, use a regular expression to run just the programs and scripts whose names match.

```sh
tests/run_all.sh 'iter_|^e103'
tests/run_all.sh --fast
tests/run_all.sh
```

See [CONTRIBUTING.md](../CONTRIBUTING.md#run-the-tests) for options, prerequisites and how to update goldens.

### Find a focused check

| Area | Scripts |
|---|---|
| Modules and packages | [modules.sh](modules.sh), [packages.sh](packages.sh), [modobj.sh](modobj.sh) |
| CLI, formatting and editor | [cli_help.sh](cli_help.sh), [fmt.sh](fmt.sh), [lsp_real.sh](lsp_real.sh) |
| Documentation and public API | [doctests.sh](doctests.sh), [docs_links.sh](docs_links.sh), [api_check.sh](api_check.sh) |
| Backend output and platform checks | [compare.sh](compare.sh), [a64_all.sh](a64_all.sh), [win_smoke.sh](win_smoke.sh) |
| Programs and real examples | [programs.sh](programs.sh), [real_programs.sh](real_programs.sh) |

### Framework packages

Run [`tests/frameworks.sh`](frameworks.sh) separately from `run_all.sh`. It discovers each `yerux.toml`
under [`frameworks/`](../frameworks/README.md) and runs the tests in that package's `src/` and `tests/`
directories. This includes both inline example tests and project test files. The final `N/M` counts
successful package invocations and reports how many had no tests. Any failed package gives a nonzero exit.

The runner uses `target/release/yerux` by default and does not build it. Point `YERUX_BIN` at another
compiler built from the checkout if needed:

```sh
YERUX_BIN=target/debug/yerux bash tests/frameworks.sh
```

Each test can compile a separate executable, so testing all frameworks adds a separate serial compile pass.

## Add a test

| What it checks | Where it goes |
|---|---|
| Language or library behavior in a standalone program | `tests/<name>.yx` with goldens in `tests/expected/` |
| A program the checker must reject | `tests/e<number>_<name>.yx` with a matching `.err` golden in `tests/expected/` |
| A multi-file program or a module/import rule | A fixture directory such as `tests/mod_ok/`, `tests/mod_err/`, `tests/modobj/` or `tests/extra_modules/`, with a script such as [modules.sh](modules.sh) |
| One phase of the self-hosted compiler | `tests/selfhost/<phase>/` (inputs) driven by `tests/selfhost_<phase>.sh`. See [selfhost/README.md](../selfhost/README.md). |
| A tool or program with its own inputs | `tests/<tool>/` and `tests/<tool>.sh`, registered in [run_all.sh](run_all.sh) |
| A Rust compiler function that needs no Yerux program | `#[cfg(test)]` next to the code in `src/` |
| Command-line or LSP behavior | `tests/*.rs` (run by `cargo test`) or a `tests/*.sh` script |
| A snippet worth showing to users | `docs/GUIDE.md` or the book, where [doctests.sh](doctests.sh) runs it |
| A crash found by fuzzing | Keep the seed in `tests/fuzz/` or `tests/bugs/` and add a regular regression test once fixed |

Prefer a top-level test when a single program can exercise the behavior. The runner checks its output and exit
status across backends where supported. Keep private Rust unit tests close to the code and group multi-file
fixtures in their own directory.

### Program modes and goldens

Start every new top-level `.yx` test with one of these mode lines.

| First line | Runner behavior | Goldens in `tests/expected/` |
|---|---|---|
| `// mode: run` | Build and run with C, native and ASan where supported | `<name>.out` and `<name>.code` |
| `// mode: check-error` | Run `yerux check` and require rejection | `e<number>_<name>.err` |

[run_one.sh](run_one.sh) selects error tests by the `e<number>_` filename prefix.
[check_mode.sh](check_mode.sh) verifies that the mode line agrees with the filename.
[ci.sh](ci.sh) runs `check_mode.sh --new` to require the line for new tests. The mode comment is line 1
of the program, so include it when calculating line numbers for diagnostic goldens.
