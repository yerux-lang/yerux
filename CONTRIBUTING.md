# Contributing to Yerux

Bug reports, failing examples and small patches are welcome. Two things keep the work cheap: a program that
reproduces the problem (see the issue templates), and a test that pins the fix.

## Build from source

No Rust and no C compiler are needed. Start from a signed seed (`install.sh` installs one; see
[docs/TOOLCHAIN_FREE.md](docs/TOOLCHAIN_FREE.md#the-signed-binary-seed) to verify it by hand with
`tools/verify_seed.sh`) and build the compiler from the checkout:

```sh
git clone https://github.com/yerux-lang/yerux && cd yerux
YERUX_SEED=/path/to/seed/yerux bash selfhost/bootstrap-native.sh "$HOME/.local/yerux-self"   # Linux x86-64
export YERUX_BIN="$HOME/.local/yerux-self/yerux-self"
"$YERUX_BIN" doctor            # the native backend; a C compiler is only needed for --backend-c
```

A binary installed with `install.sh` cannot run the suite: the tests and the examples come from the checkout.
Point the suite at the selfhost driver with `YERUX_BIN` (see below); scripts that are not yet `YERUX_BIN`-aware
are skipped in that mode.

**Legacy (until 3.0.0):** the Rust compiler still builds with Rust **1.89 or newer** and a C compiler:
`cargo build --release` gives `target/release/yerux`, and `tests/run_all.sh` without `YERUX_BIN` uses it.
It is retired in 3.0.0 ([docs/MIGRATION-3.0.md](docs/MIGRATION-3.0.md)).

## What 1.0 promises

The surface is frozen. [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) lists every feature with its level
(**Stable**, **Stable-candidate**, **Experimental**, **Internal**) and the test that pins it, and sections 4
and 5 there give the change rule. In short: a **Stable** item changes only in a major version, after a
deprecation; **Experimental** and `__`-prefixed **Internal** items may change in any minor release. A patch
that changes a Stable behaviour without saying so in the changelog and tests will be asked to.

## Run the tests

Never run the whole suite blindly while iterating: `tests/run_all.sh` takes a regular expression and runs only
the programs and scripts whose name matches.

```sh
tests/run_all.sh 'iter_|^e103'     # a subset: seconds
tests/run_all.sh --fast             # example programs + every 7th test + tests/fast.list: under a minute
tests/run_all.sh                    # everything, the pre-push gate (a few minutes on 12 CPUs)
YERUX_BIN=$HOME/.local/yerux-self/yerux-self tests/run_all.sh   # same, with the selfhost driver: no cargo, no cc
tests/ci.sh                         # what CI runs: the compiler from the signed seed, then the full suite; no cargo, no cc
tests/ci_rust.sh                    # legacy, until 3.0.0: Rust checks + cargo test + the encoder checks (an optional CI job)
```

Options: `-j N` (or `JOBS=N`), `--times` (slowest first), `--serial`, `--bless [PATTERN]` (rewrite goldens).
Concurrent runs queue on a lock; `RUN_ALL_NOLOCK=1` skips it. Each program runs in three modes (C backend,
native backend, AddressSanitizer) in its own temporary directory.

The documentation is tested too: every ```` ```yerux ```` block in `docs/GUIDE.md`, `docs/STDLIB.md` and
`docs/book/*.md` is compiled and run.

```sh
tests/doctests.sh                        # all blocks (DOCTEST_FILTER=text narrows, DOCTEST_BACKEND=c uses cc)
python3 scripts/gen_cli_doc.py --check   # CLI reference and book table, without a compiler
tests/api_check.sh                       # public std.* function signatures against api/yerux1.1.txt
tests/fmt.sh                             # formatter: fixed point, idempotence, formatting never changes the C
```

When a public `std.*` function is intentionally added or changed, regenerate the API snapshot with
`python3 scripts/gen_api.py` and review the diff. Bump the snapshot filename when the stdlib minor version changes.

`tests/fmt.sh --bless` rewrites `tests/fmt/ugly.expected` when a Yerux formatter change is intended.
For Rust changes (legacy until 3.0.0), run `cargo fmt` and `cargo clippy -- -D warnings`. Install the components locally
with `rustup component add clippy rustfmt`. The CI script checks both before building the release binary.

## Add a test

1. Write the program. Its first line says how it is treated: `// mode: run` or `// mode: check-error` (details and
   where a test belongs: [tests/README.md](tests/README.md); `tests/check_mode.sh` checks it). A program that must succeed is `tests/<name>.yx` (it runs on both backends and under
   ASan, so it must not depend on the machine). A program the checker must **reject** is named `tests/e<number>_<name>.yx`
   — the leading `e` makes the runner call `yerux check` and compare the diagnostic instead of running it.
2. Optional inputs: `tests/<name>.stdin` is fed to the program, `tests/<name>.args` holds its arguments one
   per line.
3. Write the goldens:

   ```sh
   tests/run_all.sh '^<name>$' --bless      # writes tests/expected/<name>.out and .code (.err for an e-test)
   tests/run_all.sh '^<name>$'              # run it again: it must pass without --bless
   ```

   `--bless` with no pattern regenerates every golden, so use the pattern. Look at the diff before committing:
   a wrong golden makes a wrong compiler look right.
4. Commit the `.yx` file with `tests/expected/<name>.out` and `.code` (or `.err`). If the test is cheap, add
   its name to `tests/fast.list` so `run_all.sh --fast` runs it too.

A new example worth showing belongs in `docs/GUIDE.md` or the book, where the same machinery runs it as a
doctest; `docs/book/README.md` explains the fence attributes (`ignore`, `check`, `error=...`, `exit=N`,
`stdin=`, `args=`, `file=`) and the expected `output` block.

## Platforms, honestly

| Platform | What is verified |
|---|---|
| Linux x86-64 | The supported platform, and the only one CI runs (ubuntu-24.04): both backends, the full suite. |
| Linux AArch64 | The native backend cross-builds it and the output is checked under `qemu-aarch64` by `scripts/release.sh`; we have not run it on real AArch64 hardware, so treat it as unverified in execution. |
| Windows x86-64 | Only `--target windows`: a console `.exe` cross-built on Linux (and run through `wine` when it is installed). The compiler itself is not ported to Windows. |
| macOS | No support: the native backend writes ELF (and PE), so only the C backend could plausibly work, and nobody tests it. |

Code that is meant to run everywhere has to pass on Linux x86-64 and be accepted by the AArch64 and Windows
code generators (see [docs/WINDOWS.md](docs/WINDOWS.md) and [BACKEND.md](BACKEND.md) for what they reject).

## Style

- `yerux fmt` is the only source layout; it is idempotent and refuses to write when the tokens would change
  (the repository is not yet uniformly formatted, so format the files you touch rather than the whole tree).
- Rust code follows the existing modules; no new dependencies without a reason in the pull request.
- A behaviour change needs a `CHANGELOG.md` entry under `## Unreleased` (add that heading at the top when it is not there yet) and a test that pins it.

## License

By contributing you agree that your work is licensed under the same terms as the project: either the Apache License,
Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE)) or the MIT license ([LICENSE-MIT](LICENSE-MIT)), at your option.
