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
## Add a test

| What it checks | Where it goes |
|---|---|
| Language or library behavior in a standalone program | `tests/<name>.yx` with goldens in `tests/expected/` |
| A program the checker must reject | `tests/e<number>_<name>.yx` with a matching `.err` golden in `tests/expected/` |
| A multi-file program or a module/import rule | A fixture directory such as `tests/mod_ok/`, `tests/mod_err/`, `tests/modobj/` or `tests/extra_modules/`, with a script such as [modules.sh](modules.sh) |
| One phase of the self-hosted compiler | `tests/selfhost/<phase>/` (inputs) driven by `tests/selfhost_<phase>.sh`. See [selfhost/README.md](../selfhost/README.md). |
| A tool or program with its own inputs | `tests/<tool>/` and `tests/<tool>.sh`, registered in [run_all.sh](run_all.sh) |
| Command-line or LSP behavior | a `tests/*.sh` script |
| A snippet worth showing to users | `docs/GUIDE.md` or the book, where [doctests.sh](doctests.sh) runs it |
| A crash found by fuzzing | Keep the seed in `tests/fuzz/` or `tests/bugs/` and add a regular regression test once fixed |

Prefer a top-level test when a single program can exercise the behavior. The runner checks its output and exit
status across backends where supported. Keep private compiler unit tests close to the code and group multi-file
fixtures in their own directory.

### Program modes and goldens

Start every new top-level `.yx` test with one of these mode lines.

| First line | Runner behavior | Goldens in `tests/expected/` |
|---|---|---|
| `// mode: run` | Build and run with native, native and ASan where supported | `<name>.out` and `<name>.code` |
| `// mode: check-error` | Run `yerux check` and require rejection | `e<number>_<name>.err` |

[run_one.sh](run_one.sh) selects error tests by the `e<number>_` filename prefix.
[check_mode.sh](check_mode.sh) verifies that the mode line agrees with the filename.
[ci.sh](ci.sh) runs `check_mode.sh --new` to require the line for new tests. The mode comment is line 1
of the program, so include it when calculating line numbers for diagnostic goldens.

## Running without a compiler toolchain

Build a selfhost installation from a signed seed (`selfhost/bootstrap-native.sh`, see
[CONTRIBUTING.md](../CONTRIBUTING.md#build-from-source)) and run the suite with it:

```sh
YERUX_BIN=/path/to/yerux-self tests/run_all.sh --fast
```

With `YERUX_BIN` set, `run_all.sh` runs the programs with that driver; without it, it builds `target/selfhost-native` from the signed seed (`tools/native_from_seed.sh`). A `target/selfhost-native` older than a source of the compiler (`selfhost/`, `stdlib/`, `data/project-templates/`, `VERSION`) is rebuilt before the tests start; with `YERUX_CI_PREBUILT=1` or `YERUX_NO_REBUILD=1` the run fails instead, and an older `YERUX_BIN` is reported with a warning. The `e####` programs must be rejected by `check` with exactly the text of `tests/expected/<name>.err`.
