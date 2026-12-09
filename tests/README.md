## Tests

How the regression suite is organised, and where a new test goes. How to run it and how to bless goldens:
[CONTRIBUTING.md](../CONTRIBUTING.md#run-the-tests).

### The mode line

A new `tests/<name>.yx` starts with one line that says how it is treated:

```
// mode: run             built and run (C backend, native backend, ASan); goldens tests/expected/<name>.out and .code
// mode: check-error     `yerux check` must reject it; golden tests/expected/<name>.err; named e<number>_<name>.yx
```

The runner (`tests/run_one.sh`) still chooses by the file name (`e<number>_...` is a check-error test, as are the
many scripts that skip them), so the line is documentation that `tests/check_mode.sh` keeps honest: it fails when
the line and the name disagree, and `tests/check_mode.sh --new` (run by `tests/ci.sh`) fails when a test added on
the branch has no line. Old tests are not rewritten. The line counts as line 1: line numbers in a golden `.err`
start after it.

### Where a test goes

| What it checks | Where |
|---|---|
| A language or library behaviour, one program, no files around it | `tests/<name>.yx` + goldens in `tests/expected/` (the default) |
| A program the checker must reject | `tests/e<number>_<name>.yx` + `tests/expected/<name>.err` |
| A multi-file program or a module/import rule | a directory beside it: `tests/mod_ok/`, `tests/mod_err/`, `tests/modobj/`, `tests/extra_modules/` + a script (`tests/modules.sh`) |
| One phase of the self-hosted compiler | `tests/selfhost/<phase>/` (inputs) driven by `tests/selfhost_<phase>.sh`; see [selfhost/README.md](../selfhost/README.md) |
| A tool or a program that needs its own inputs | `tests/<tool>/` + `tests/<tool>.sh`, registered in `tests/run_all.sh` |
| A Rust unit (a function of the compiler, no `.yx` program needed) | `#[cfg(test)]` next to the code in `src/` |
| A command-line or LSP behaviour | `tests/*.rs` (`cargo test`), or a `tests/*.sh` script |
| A snippet worth showing to users | `docs/GUIDE.md` or the book: the doctests run it |
| A crash found by fuzzing | `tests/fuzz/` or `tests/bugs/` with the seed, then a regular test once fixed |

Rule of thumb: **next to the module** when the test needs the module's internals (Rust `#[cfg(test)]`) or its own
fixtures (a directory plus a script); **in `tests/`** when the whole program is the input and stdout, exit code or the
diagnostic is the output, because then it also runs on every backend for free.
