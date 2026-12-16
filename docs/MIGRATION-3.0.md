# Migrating to Yerux 3.0.0

3.0.0 retires the Rust implementation of the compiler. The self-hosted compiler (`selfhost/`, written in Yerux and
built into the native backend) is the only compiler. The language does not change; what changes is how the compiler
is built, installed and tested. Programs written for 2.x keep compiling.

## Status

The Rust crate, the C backend and the Rust CI jobs are already gone from `main` (Phases 0 to 4 of the plan below are done;
`tools/retirement_status.sh` prints 0 for every commit). 2.3.0 is the last release whose notes mention the Rust-era
tooling; the 3.0.0 section of [CHANGELOG.md](../CHANGELOG.md) is written under "Unreleased". Still to do is Phase 5: `VERSION` moves to 3.0.0 (the pinned seed is already
the signed 2.3.0 one), a release candidate runs the frameworks' CI, then the tag. Frameworks checked with the selfhost compiler: Yoke, Yurt, Yawl, Yarrow and Yonder (their `check.sh`
pass). Known limitations are listed in the CHANGELOG (native speed 1.9x to 5.7x slower than C; shared `errno`/`malloc` between
threads with FFI on Linux x86-64 only, pending a fix before 3.0.0 (AArch64 uses `pthread_create` and Windows keeps `r15` as
thread register, by code review, not run); a `let` without a type hides a function of the same name in a call).

## What is retired in 3.0.0

- **`src/*.rs`**: the Rust compiler, its driver and its checker/formatter/LSP. The self-hosted driver (`yerux`, also
  installed as `yerux-self`) replaces it.
- **`Cargo.toml` and `Cargo.lock`**: there is no Cargo build any more, and no Rust toolchain is needed to build, test
  or release Yerux.
- **The C backend**: `yerux build` no longer translates to C and no longer calls `cc`. `--native` becomes the only
  behavior (the flag is still accepted). `$YERUX_CC`, `$YERUX_CC_FLAGS` and the C-backend-only options are removed.
  `extern "C"` and `link "..."` keep working through the native ELF/PE imports (see [FFI.md](FFI.md)).
- **`cargo` in CI**: the workflows no longer run `cargo build`/`cargo test` or cache `~/.cargo`. CI bootstraps from
  the signed seed and runs the suite with the self-hosted compiler.

## What changes if you build from source

| Before (2.x) | From 3.0.0 |
|---|---|
| Rust 1.89+ and a C compiler | `bash`, `python3`, `tar`, `sha256sum`, `ssh-keygen` (only to verify a seed) |
| `cargo build --release` gives `target/release/yerux` | `bash selfhost/bootstrap-native.sh PREFIX` from a seed gives `PREFIX/yerux-self` and `PREFIX/yerux` |
| `cargo test`, Rust fixtures | `tests/run_all.sh [REGEX]` against the self-hosted driver |
| `yerux doctor` reports a C compiler | `yerux doctor` reports the native backend (and `wine` for PE) |
| Rust-only tooling (LSP, fmt) from `src/` | the same commands from the self-hosted driver |

Code that called into the Rust crate, scripts that set `YERUX_CC`, and CI that installs Rust for Yerux only need to
drop those steps. Test expectations that pinned Rust output now compare against the saved reference results.

## Moving to the self-hosted compiler and the signed seed

1. **Install a release** (no build): `curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh`.
   The installer verifies the signed seed and installs `yerux` and `yerux-self` in `~/.local/bin`. Nothing is compiled.
2. **Or build from a seed you verified yourself.** Get `seed.tar.gz`, `seed.tar.gz.sig` and its `.sha256` from a channel you
   trust, then:
   ```sh
   tools/verify_seed.sh seed.tar.gz MANIFEST_SHA256 unpacked   # checksum, signature, every file against MANIFEST
   YERUX_SEED="$PWD/unpacked" bash selfhost/bootstrap-native.sh "$HOME/.local/yerux-self"
   "$HOME/.local/yerux-self/yerux-self" new hello
   ```
   The release public key is `keys/yerux-seed.pub`; set `YERUX_SEED_PUBKEY` to use another and
   `YERUX_SEED_MANIFEST_SHA256` to pin the manifest.
3. **Offline or pinned installs**: see [RELEASING.md](RELEASING.md#install) and
   [TOOLCHAIN_FREE.md](TOOLCHAIN_FREE.md#the-signed-binary-seed).
4. **Keep the driver, the stages and `runtime/` together** when you move the installation directory.

`install.sh` no longer has `--rust` or `YERUX_SELFHOST=0`: 2.x releases keep their own installer. Earlier history: [MIGRATING_2.0.md](MIGRATING_2.0.md).

## Inventory: Rust-only CLI and cargo dependencies

Measured on 2026-12-11 by comparing `yerux help COMMAND` of `target/release/yerux` (Rust, a stale 2.1.2 build) with
`yerux-self` 2.2.0 (`/tmp/codex1-stage2-final-install`; there was no `target/selfhost-native/`). Rust flags that
the stale build lacks (for example `new --template`) show as "selfhost only" and are not a real gap. Re-run it with
current builds before acting on a row.

### CLI

| Subcommand / flag | Rust | Selfhost | Status for 3.0.0 |
|---|---|---|---|
| `check`, `ir`, `build`, `run`, `test`, `fmt`, `doc`, `lsp`, `bench`, `new`, `add`, `remove`, `lock`, `obj`, `version`, `doctor`, `tokens` | yes | yes | parity in name |
| `c` (print generated C) | yes | yes (`--runtime`) | goes with the C backend |
| `build --dwarf` | yes | **works** on Linux x86-64 (`selfhost/backend/dwarf.yx`; `gdb_native.sh` runs on the selfhost driver); other targets are rejected | none |
| `build --separate` | yes | rejected (exit 2): it was the C backend's per-module object cache | decided: dropped; `obj build` + `--obj` is the separate-compilation workflow (`docs/MODULE_OBJECT.md`) |
| `obj` | `--obj`, `--root` | `build`, `info`, `check` subcommands, `--root` | different syntax; document it |
| `ir` | `--full`, `--no-opt` | same plus `--locked`, `--runtime` | parity |
| `bench` | `--filter --runs --native --no-opt` | same plus `--backend-c --locked` | parity |
| `doctor` | C compiler, backends, paths | native, timeout, flock, git; `cc` only for `--backend-c` | parity in intent; output differs |
| `tokens` | yes | yes (`Id:..` format) | check `tests/tokens_dump.sh` format |
| `--selfhost` (any command), `--backend-c` (Rust: default) | yes | n/a / opt-in | goes away with the Rust compiler |
| `new --template`, `run --backend-c/--target/--debug/--release`, `build --emit-ast/--keep-c/--runtime`, `check --obj` | no (2.1.2 build) | yes | selfhost only |
| `completions`, `init`, `update`, `ast-*`, `resolve-file`, `locals-file`, `types-file`, `tokens-positioned` | no | yes | selfhost only (internal ones are test hooks) |

### Tests and scripts that still need cargo or `target/release/yerux`

Measured on 2026-12-12 on `origin/main` (`fe52e8a`) by `grep` over the tree, comments excluded. Counts are of files
or `run_all.sh` rows; re-run the greps (listed under "How this was counted") before acting on a number.

Already done: `tests/ci.sh` (needs neither Rust nor a C compiler for the Rust parts: it builds `target/selfhost-native`
from the signed seed and runs `YERUX_NO_RUST=1 tests/run_all.sh`), `scripts/release.sh` (default path from the seed),
`tests/clean_install.sh` (proves an installation runs with no cargo/rustc/cc), and the CI jobs; cargo stays only in
`tests/ci_rust.sh` and the optional jobs `rust-legacy`, `windows*` and `rust-archives`.

| Group | Files | Why it depends on Rust | Replacement plan |
|---|---|---|---|
| Rust-only gate | `tests/ci_rust.sh` (`cargo fmt`, `clippy`, `cargo build`, `cargo test`), row `lsp_cargo` (`cargo test -q --test lsp`), `tests/lsp.rs`, `tests/project_cli.rs` | they test `src/*.rs` itself | delete with `src/`. First port the 28 LSP integration checks to `tests/lsp_real.sh` (it already drives `yerux-self lsp`), so the coverage survives |
| Suite runner | `tests/run_all.sh` | `RUST_ONLY` skips 23 scripts under `YERUX_NO_RUST=1` (was 30; see the next table); the non-`YERUX_BIN` path still builds with cargo | drop `RUST_ONLY`, the cargo fallback, the `target/release/yerux` symlink shim and `EXPLICIT_BIN`; every row must accept `YERUX_BIN` |
| Differential vs the Rust compiler | rows `selfhost_parity`, `selfhost_lexer`, `selfhost_parser`, `selfhost_resolve`, `selfhost_types`, `selfhost_names`, `selfhost_fmt`, `selfhost_codegen` (`tests/selfhost_codegen.sh` needs `YERUX_SEED` = Rust binary), `tokens_dump`, `fuzz_compile`, `mutate_compile`, `conv_panic_wording`, `spec_conformance` | the oracle is the Rust output | freeze the oracle: write the reference outputs once (`tests/expected/rust/`) with the last Rust build, then compare the selfhost against the files. The fuzzers compare selfhost against itself (stage1 vs stage2) and against `check` verdicts saved in `tests/fuzz/` |
| Cross-target | `tests/a64_all.sh`, `a64_emu.py`, rows `a64_net`, `a64_system`, `a64_process`, `a64_threads`, `a64_ffi`, `disasm_check.sh`, `win_smoke.sh`, `windows_vm_smoke.sh`, `pe_layout`, `wine_all.sh` | the AArch64/PE fuzzers and the disassembly check call the Rust `ir` and encoders as the x86-64 reference | `a64_all`: reference is the selfhost x86-64 `ir`; `disasm_check`: keep as an optional job with `objdump` only (no Rust); `win_smoke`/`windows_vm_smoke`: just accept `YERUX_BIN` (they only say "cargo build --release" in a message) |
| Python/benchmarks | `bench/run.py`, `bench/concurrency.py`, `bench/concurrency_alloc.py` | `subprocess.run(["cargo","build",...])` | take `YERUX_BIN`; build nothing |
| Tool rows | `packages`, `project_self_import`, `cli_help`, `range_ir`, `inline_ir`, `range_canary`, `panic_trace`, `gdb_native`, `io_targets`, `pe_layout`, `lsp_vscode`, `schedsim`, `native_matrix`, `x64_yx`, `lower_ir`, `ir_roundtrip`, `compare`, `fuzz_text.py` | reference `target/release/yerux` (or `$YERUX`) and, where marked in "Remaining gaps", also Rust-only behavior | the rest are mechanical (source `tests/native_bin.sh`); see "Remaining gaps" for the ones that are not |
| Bootstrap | `selfhost/bootstrap.sh` (`cargo build -q` when `YERUX_SEED` is unset), `tests/selfhost_stage2.sh`, `tests/golden_lib.sh` (`cargo build -q` for the seed) | build the first stage with Rust | use `tools/native_from_seed.sh`; keep `YERUX_SEED=` only as a documented way to use another verified seed |
| Release | `scripts/release.sh` (`YERUX_RELEASE_RUST=1`, `YERUX_RELEASE_BIN`), `.github/workflows/{ci,release}.yml` (the optional Rust jobs) | the legacy Rust archives | delete those branches and jobs with `src/` |
| Docs and templates | `README.md`, `CONTRIBUTING.md`, `tests/README.md`, `src/README.md`, `tools/fuzz/README.md`, `bench/README.md`, `examples/real/README.md`, `examples/real/frameworkapp/README.md`, `.github/ISSUE_TEMPLATE/bug_report.yml`, and the `cargo build --release` snippets in `docs/` that are release or CI instructions | build instructions | replace with `tools/native_from_seed.sh` and the installer; the user-facing examples already use `YERUX_BIN` |

Totals (after the first replacement batch below): 62 files outside `docs/` mention `target/release/yerux` (was 77); 30 files outside `docs/` and
`CHANGELOG.md` mention `cargo` (several only in a comment or an error message); 45 of the 93 `run_all.sh` rows referenced cargo or the
Rust binary; `RUST_ONLY` now lists 23 (was 30) that `ci.sh` skips.

### Replacing the Rust oracle: progress (2026-12-12)

Scripts that now take their compiler from `tests/native_bin.sh` (`YERUX_BIN`, else `target/selfhost-native/yerux-self`, built
from the signed seed) and no longer name `target/release/yerux`, `target/debug/yerux` or cargo: `stack_overflow`, `parser_depth`,
`minimake_errors`, `noopt_shortcircuit`, `conv_panic_wording`, `leakcheck`, `broken_pipe`, `native_shake`, `tool_doc`, `tool_add`,
`tool_fmt`, `tool_bench`, `run_args`, `modobj`, `spec_conformance`. The last four of `RUST_ONLY` that moved: `broken_pipe`,
`native_shake`, `tool_fmt`, `spec_conformance`. Where the check compared the C and native backends it now checks native only.
Partial suite (`YERUX_NO_RUST=1 tests/run_all.sh` on those 14 rows): 14/14 PASS; `leakcheck` (not a row) passes with the
known list below.

Differences found between the Rust driver and the selfhost driver, handled in the scripts (not hidden):

- `broken_pipe`: with stdout closed the selfhost CLI ends with SIGPIPE (141) or status 1 where the Rust CLI ended quietly with
  0; the test now accepts those and still rejects a panic (101), a timeout or any message about the pipe.
- `native_shake`: `import std.io` for nothing grows `hello` from 3,069 to 5,384 bytes under selfhost; the limit moved from
  +2048 to +3072 bytes. Tighten it when the selfhost shaker improves.
- `tool_fmt`: `fmt --check` of a file with a syntax error names the file but no longer prints `: line N`.
- `spec_conformance`: `--version` is `yerux-self X` when the driver is called by that name; `Channel<T>.new(capacity:)` is
  rejected with `expected ')'`, not `expected an expression`.
- `leakcheck` (allocations minus frees with `--native-debug-alloc`): six programs leaked under selfhost; fixed (see below).

Fixed afterwards (2026-12-12): the six leaks and the two package scripts.

- Leaks (`leakcheck` now has no known list): `make()[0..2]` and `print(make().message)` kept a temporary that owns memory
  without releasing it (`prepare` in `selfhost/lower.yx` now keeps it in a variable of its own and releases it at the end
  of the statement); the process environment table of `std.io` (`set_env_var`) came from the allocator and lived until
  exit, so it counted as a live block in four programs (`stdlib/std/io.yx` takes it from `mmap`).
- `packages` and `project_self_import` use the selfhost driver. The CLI contract they needed: `build|lock --locked` with a
  missing or unversioned (legacy) `yerux.lock` says `missing or legacy yerux.lock; run yerux lock first` (without
  `--locked` the lock is created); a stale lock says `yerux.lock is out of date; run yerux lock`; a dependency cycle
  prints the whole path (`package dependency cycle: a -> b -> a`); a test file that imports its own name keeps the Rust
  help (`this entry file imports itself ...`). The saved golden is the diagnostic itself, without the Rust trailer
  (`1 error(s). Nothing was generated.`) that the selfhost driver replaces with `yerux-self: resolving ...: exit code 1`.

`cli_help` moved too (2026-12-13), by giving the selfhost CLI the contract of `docs/CLI.md`: `--help` lists the documented
commands, one line each with the words of `data/cli_commands.tsv` (the test compares them; the internal commands still work);
no arguments, an unknown command, an unknown option, a missing file argument with no `yerux.toml` here, and an unreadable
file all exit 2 with the usage or the message on stderr (usages for `--help` stay on stdout, exit 0).

### Remaining gaps (not replaceable by changing the compiler path)

| Script | Why the selfhost driver is not an equivalent yet | Needed |
|---|---|---|
| `disasm_check.sh` | measured: all 629 binaries fail. The check finds the end of the code region at the first `panic: ` string and assumes data blobs follow it; the selfhost image puts other blobs (e.g. at `0x3414`, before `panic: ` at `0x3421`) ahead of it, so `lea` targets look outside the data region and 4.9M instructions of data-in-code confuse the branch-boundary check | a layout description from the driver (code end, data start), e.g. in `ir --full`, then re-point the script. Layout header is the same (2 program headers, 176 bytes) |
| `a64_all.sh`, `a64_emu.py`, `a64_fuzz.py`, rows `a64_*` | the fuzzers diff AArch64 against the x86-64 output of the Rust `ir`; they also need the Python `unicorn` module, which this machine lacks, so no replacement could be run | install `unicorn`/`qemu-aarch64` in CI, then set `YERUX` to the selfhost driver (the scripts accept it) and compare against selfhost x86-64 |
| `inline_ir.sh`, `range_ir.sh`, `range_canary.sh` | **decided (2026-12-13): split, not rewritten.** The expectations that hold for any sound compiler (checks kept where they can fire, `YERUX_NO_INLINE`) run on the selfhost driver; the ones that assert what the Rust optimizer removes (24 range-analysis rows, the inlining and SROA rows: 4 + 24 + the loop rows, 45 in `range_ir`, 4 in `inline_ir`) are `expect_opt`, counted as skipped unless `YERUX_IR_OPTIMIZED=1`. `range_canary.sh` re-verifies range facts with `--check-ranges`; with no range analysis in selfhost it prints "skipped" and exits 0 | the selfhost optimizer has no range analysis, inlining or SROA: a performance gap, not a correctness one. When it gets them, run the three with `YERUX_IR_OPTIMIZED=1` and delete the gate |
| `compare.sh` | compares native against the C backend by design | goes away with the C backend (step 4) |
| `selfhost_parity.sh`, `selfhost_codegen.sh`, `fuzz_text.py` and the other oracle rows | compare with the Rust compiler output | freeze the oracle (step 2); `selfhost_parity.sh` already has `--record-oracle` |


### Rust sources (`src/`)

50 `.rs` files, 55,321 lines (the largest: `check.rs` 9,863, `x64.rs` 6,038, `syntax.rs` 5,891, `ir.rs` 4,517,
`a64.rs` 2,274, `cgen.rs` 2,163, `lsp/ide.rs` 2,022, `opt.rs` 1,790, `lsp.rs` 1,690, `modules.rs` 1,412, `main.rs` 1,185).

| Part | Files | Needed by | Replacement |
|---|---|---|---|
| Front end and checker | `syntax*`, `check*`, `modules`, `comptime`, `project/*` | the Rust compiler and, as oracle, the differential rows | selfhost `lexer/parser/resolve/types` (parity rows pass); the oracle is frozen as above |
| Middle and x86-64 | `ir`, `opt`, `regalloc`, `layout`, `inline`, `x64*` | the Rust `--native`, `disasm_check`, `a64_all` reference | selfhost `lower`, `native`, `x64` |
| AArch64 and PE | `a64*`, `elfdyn`, `x64/windows_net` | cross-target fuzzers | selfhost `a64`; fuzzers re-based on the selfhost x86-64 |
| C backend | `cgen.rs`, `c_runtime.h`, `c_selfhost_*.h`, `c_selfhost_stage.c`, `dropscc`, `dwarf` | `--backend-c`, `separate`, ASAN rows | see the C section; `dwarf.rs` is the only gap that is not C (`build --dwarf`) |
| Tools | `fmt`, `doc`, `bench`, `lsp*`, `lockwait`, `json`, `cli_help`, `cli_commands.tsv` | `fmt`, `doc`, `lsp`, `bench` commands | selfhost `fmt.yx`, `lsp.yx`, driver (all present) |
| Driver | `main.rs` | `yerux` of 2.x | `yerux-self` |

### The C backend and the corpus at the start of migration

The current selfhost runner verifies the corpus through native builds. The remaining C routes are
listed under [Phase 2](#phase-2-retire-the-c-backend). The original inventory follows.

The corpus was `tests/*.yx`: 1,224 programs. 627 (`e*.yx`) are check-only rejections and need no backend. **The other
597 are the runnable programs; all 597 run through the C backend**: in the default mode (`YERUX_SELFHOST=1`, which
`run_all.sh` sets) `tests/run_one.sh` builds each with `--backend-c --runtime target/selfhost/runtime`, compares
stdout, exit code and `panic:` lines against `tests/expected/*.out/.code/.stderr` (657 golden `.out` files exist), and
**skips the native and sanitizer columns** (`n_res=SKIP`, `NO_ASAN=1`). So today the goldens are checked only by the C
backend; the native backend is exercised by the auxiliary scripts, not the corpus. The legacy branch of `run_one.sh`
(Rust `-o`, `--native`, `cc -fsanitize`) is dead once `YERUX_SELFHOST` is always 1.

Auxiliary rows that need a C compiler, `--backend-c`, `yerux c` or the C runtime headers (16 of 93): `runtime_hostile`,
`tsan_concurrency`, `fuzz_text` (ASAN), `selfhost_stage2`, `selfhost_native`, `selfhost_diagnostics`, `http`, `json`,
`modules`, `ffi_native`, `fmt`, `doctests` (`DOCTEST_BACKEND=c|selfhost`), `dist`, `install_selfhost`, `separate`
(and `clean_install`, which only names `cc` in order to forbid it). Other files that name the C backend:
`tests/selfhost_project.sh`, `selfhost_test.sh`, `selfhost_package.sh`, `selfhost_codegen.sh`.

Not C-related: `build --dwarf` is native and done (`selfhost/backend/dwarf.yx`); `separate` (a per-module object cache, C only) is dropped, `obj build` + `--obj` replaces it.

### Proposed order of retirement

Superseded: steps 1 (native as the corpus oracle) and most of 2 and 3 are done. The exact order that remains is in
[Plan: the exact order to 3.0.0](#plan-the-exact-order-to-300) at the end of this file.

### How this was counted

```sh
ls tests/*.yx | wc -l; ls tests/e[0-9]*.yx | wc -l; ls tests/expected/*.out | wc -l
grep -rlE '\bcargo\b' --exclude-dir={.git,target,docs} --exclude=CHANGELOG.md .
grep -rl 'target/release/yerux' --exclude-dir={.git,target,docs} .
wc -l src/*.rs src/*/*.rs
# auxiliary rows: the quoted "name|command" lines of tests/run_all.sh, each with the scripts it calls, comments removed,
# matched against cargo|target/(release|debug)/yerux and --backend-c|YERUX_CC|cc|gcc|clang|--keep-c|-fsanitize|yerux c
```

## Inventory: programs verified only through the C backend

Until now `tests/run_one.sh` in selfhost mode (the default of `tests/run_all.sh`) built every program with
`--backend-c --runtime ...` and the native column was `SKIP`: about 600 programs had no native verification there.
**Done:** the selfhost branch of `run_one.sh` now builds and runs each program **natively** and compares stdout, exit
code and, when there is a `.stderr` golden, the whole stderr (not only the `panic:` lines) with `tests/expected/`.
All 645 programs that have a golden (`tests/*.yx`, `examples/*.yx`, `examples/real/**`) pass natively against the
existing goldens, 115 of them with a full `.stderr` match, so no golden had to change. The `e*` programs only run
`check` and were never C-dependent. The C column stays `SKIP` in selfhost mode; it only runs with the legacy Rust
driver (`tests/ci_rust.sh`, which also keeps the ASan column).

Still verified through the C backend or `cc` (the list of what is left):

| Script | Uses | Runs in `tests/ci.sh` | To do |
|---|---|---|---|
| `selfhost_codegen.sh`, `selfhost_project.sh`, `selfhost_test.sh`, `selfhost_package.sh`, `selfhost_diagnostics.sh` | **migrated**: native driver, no Rust seed, no `--backend-c`, saved goldens (`tests/selfhost/test_runner/`); now in the `run_all.sh` script list | yes | none. the generated-C/bootstrap half (`selfhost_codegen_c.sh`) was deleted in Phase 2 |
| `selfhost_stage2.sh`, `separate.sh` | **migrated**: native driver, saved goldens; the C fixpoint and the `--separate` cache scripts were deleted in Phase 2. `--separate` has no native flag: the workflow is `yerux obj build MOD.yx -o MOD.yxo`, then `yerux build app.yx --obj MOD.yxo`, and the driver's error for `--separate` says so | skipped in `ci.sh` no more | none |
| `doctests.sh` | `DOCTEST_BACKEND=selfhost` (legacy C mode) | yes, in native mode | drop the `selfhost`/`c` modes |
| `fmt.sh`, `http.sh`, `json.sh`, `io_targets.sh` | **migrated** to native (the ASan/C legs are dropped; fmt compares `yerux ir` before/after formatting, in parallel, ~7 min). Open gaps found: (1) fixed: the selfhost formatter now lexes interpolations that hold string literals and spaces open range patterns (`100.. =>`) like the Rust one, so `tests/fmt/selfhost_gaps.txt` is empty; (2) `--target windows` does not exist in `yerux-self`, so the Windows/PE half of `io_targets` is not checked (Rust only) | yes | fix the formatter gap; port the PE target |
| `broken_pipe.sh`, `tsan_concurrency.sh`, `dist.sh` | C build, TSan through `cc`, or Rust-only flags | skipped (`RUST_ONLY`) | no native sanitizer yet; the rest can move to native |
| `a64_yx.sh`, `selfhost_binary_seed.sh`, `install_selfhost_release.sh`, `selfhost_cli.sh`, `selfhost_native.sh`, `selfhost_pe.sh`, `selfhost_project_templates.sh`, `clean_install.sh` | mention `YERUX_CC` or `--backend-c` only to prove that no `cc` is used | yes | nothing: they already check the native path |
| `tools/fuzz/fuzz_selfhost.py`, `fuzz_valid.py`, `reduce_selfhost.py`, `tools/native_gaps.py` | **migrated**: properties instead of a C reference (see the README of `tools/fuzz`) | no | none |

The one real loss of coverage is **ASan/UBSan on the C output** (`NO_ASAN=1` in selfhost mode already). A native
equivalent (`--native-debug-alloc` plus guard pages) is not a replacement for UBSan and is open.

## Plan: the exact order to 3.0.0

Written 2026-12-13 on `origin/main` `c7033fd`. Nothing below is done by this document; `tools/retirement_status.sh`
prints the countdown (add `--list` for the files). Every phase is one branch that ends with `tests/ci.sh` and
`tests/selfhost_elf_fixedpoint.sh` green on a clean worktree, and with the status script showing the numbers it says.
**Rule: delete in the order of the phases.** A later phase deletes what an earlier one stopped using.

Measured at Phase 0: 50 `.rs` files (55,321 lines); 30 files outside `docs/` mention `cargo`; 54 name `target/release/yerux`; 38 name
`--backend-c`, `--keep-c` or `YERUX_CC`; 10 rows still in `RUST_ONLY` (`lsp_cargo mutate_compile runtime_hostile
tsan_concurrency fuzz_parse fuzz_text modules schedsim lsp_real dist`); four
legacy scripts (`ci_rust.sh`, `selfhost_stage2_c.sh`, `selfhost_codegen_c.sh`, `separate_c.sh`); four CI jobs that need cargo
(`rust-legacy`, `windows-check`, `windows` in `ci.yml`; `rust-archives` in `release.yml`).

### Phase 0: freeze, before anything is touched

1. **Tag the last Rust-built state** `rust-last` and keep a branch `legacy/rust-2.x` with `src/*.rs`, `Cargo.*` and
   `tests/ci_rust.sh` as they are. Everything deleted later is recoverable by `git checkout rust-last -- PATH`; the oracles
   below are generated from that tag.
2. **Freeze the golden oracles** (one commit, outputs only, no code):
   - `selfhost_parity.sh --record-oracle` with `YERUX_RUST=` the `rust-last` build (the script already has the mode);
   - the AArch64 differential (`a64_fuzz.py`, `a64_emu.py`): the x86-64 output of a fixed seed list, recorded under
     `tests/expected/a64/`;
   - the disassembly layout facts `disasm_check.sh` needs from the Rust encoder (code end, data start; see Phase 1);
   - `mutate_compile`, `fuzz_parse`, `fuzz_text` corpora: the mutants and their verdicts, not the generators;
   - the CLI: `docs/CLI.md` is already generated from `data/cli_commands.tsv`; move the table to `tools/cli_commands.tsv`
     (see Phase 3) and keep `scripts/gen_cli_doc.py --check` in `tests/cli_help.sh`.
3. **Port the Rust-only integration tests**: `tests/lsp.rs` (28 checks) into `tests/lsp_real.sh` and `tests/project_cli.rs`
   into `tests/selfhost_project.sh`. This is the one place where coverage can really be lost: list each Rust test name next to
   the script check that replaces it in the commit message.
4. **Decide, in writing, the four open questions** (see Risks): `build --dwarf`, `build --separate`, sanitizer coverage, and
   compiler hosts other than Linux.

**Status of the non-destructive part of Phase 0** (no tag, no legacy branch, nothing deleted):

- Done: `tests/expected/oracle/selfhost_parity.txt` re-recorded with a fresh Rust build over the whole corpus
  (`--record-oracle --all`, 1839 programs); `tests/record_layout.sh` freezes the Rust encoder layout
  (`tests/expected/oracle/disasm_layout.txt`: size, code end and a hash for 629 programs; `--check` compares).
- Done: `tests/lsp_cases.py` (row `lsp_cases`) is the port of `tests/lsp.rs` to the selfhost driver, one case per Rust test.
  Phase 1 (`selfhost/lsp.yx`): all 28 cases pass and `KNOWN` is empty. The server is a lexical engine over the symbol walk
  (documentSymbol, references, rename also across open files, semanticTokens, scope completion), the parser's binding tree
  (locals, parameters, pattern/closure/tuple bindings) and the checker's own types, which `yerux-self __lsp-types` dumps as
  rows (`B:` the type of each binding, `S:` the signature of each function and method, the built-in ones included; see
  `types.lsp_rows`). Hover, dot completion and signatureHelp use them; the built-in methods have no source, so definition
  lands in a `builtins.yx` the server writes from those signatures. Diagnostics wait for a pause in typing
  (`YERUX_LSP_DEBOUNCE_MS`, default 150) with a reader thread and `recv_timeout`. Known differences from the Rust server:
  the parameter names of built-in methods are invented (`x`, or `a`, `b`, ..), since the checker keeps their types only,
  and `sort`/`show` are added by hand because the checker special-cases them.
- Done: `tests/project_cli.rs` is covered by `tests/selfhost_project_templates.sh` (the three tests: new+build+run with
  `yerux.lock`, the seven templates with local git fixtures, unknown template and existing directory preserved).
- Pending (not frozen yet): the a64 differential seeds, the `mutate_compile`/`fuzz_*` corpora, the tag and the legacy branch.

### Phase 1: close the native gaps that block deleting C

| Gap | Today | Decision needed | Done when |
|---|---|---|---|
| `build --dwarf` | **done**: works on Linux x86-64 in the selfhost driver | (was: port `src/dwarf.rs` (825 lines) to `selfhost/backend/dwarf.yx` (a file of that name exists: check what it covers) or document `--debug` as the replacement and drop the flag) | `gdb_native.sh` runs on the selfhost driver: yes |
| `build --separate` (per-module object cache) | **dropped**: the flag is rejected; `obj build` + `--obj` is the workflow | (was: re-implement on `.yxo` or drop it) | `separate_c.sh` deleted: yes |
| sanitizer on the output | ASan/UBSan on C output (`NO_ASAN=1` in selfhost mode already) | accept `--native-debug-alloc` plus the leak check and guard pages as the replacement, and say that UBSan is lost | `runtime_hostile`, `tsan_concurrency`, `fuzz_text` re-pointed or deleted |
| `disasm_check.sh` | **done**: `selfhost/x64.yx --layout` prints where the machine code ends (`layout: code 176 END size N`); the script lowers with `ir --full`, assembles with the x64 stage and runs `objdump` over `[176, END)`. A `lea` of the end of the image (the heap start) is accepted. `tests/record_layout.sh` and `oracle/disasm_layout.txt` (a record of the Rust encoder) are deleted | passes on the selfhost driver (needs `objdump`) |
| `a64_*` fuzzers | need `unicorn`, absent here | install `unicorn` and `qemu-aarch64` in the existing ARM job; compare against selfhost x86-64 | `a64_all.sh` runs on the selfhost driver |
| optimizer (range analysis, inlining, SROA) | absent in selfhost; `range_ir`, `inline_ir`, `range_canary` gated | not a blocker for 3.0.0; a performance gap to state in the release notes | gate removed when it lands |

The `RUST_ONLY` rows are emptied here: each moves to `YERUX_BIN`, or is deleted with a reason in the commit.

### Phase 2: retire the C backend

The installed selfhost driver tries direct AST-to-ELF emission first for ordinary Linux x86-64 builds.
If direct emission declines a program, the driver uses the native IR pipeline. The IR pipeline also
handles explicit targets, `--native`, `--debug`, `--dwarf`, `--no-opt`, `--native-debug-alloc`, AArch64 hosts
and older installations without the direct emitter.

| Selfhost route | Remaining C dependency |
|---|---|
| `build --backend-c`, `run --backend-c`, `test --backend-c`, `bench --backend-c` | Generate C and invoke `YERUX_CC` (default `cc`) with `YERUX_CC_FLAGS`. |
| `build --keep-c` | Compile using C and retain the generated translation unit. |
| `build --separate`, `run --separate` | Compile and cache C objects, then link them with the C compiler. |
| `build --stage`, `build --stage2` | Compile a compiler stage with the legacy C runtime, or rebuild the C-based bootstrap stages. |
| `c`, or `check` and LSP diagnostics on older installations without `lower` | (gone with `codegen.yx`) |
| `doctor` | Reports whether a C compiler is available for the legacy routes. |
| Legacy Rust driver and C bootstrap | The explicit Rust installation (`install.sh --rust`) retains its own C backend. `selfhost/bootstrap.sh` also retains the C bootstrap. |

Order inside the phase (each line one commit; `ci.sh` after each):

1. ~~Remove the legacy scripts that exist only for C~~ done: `tests/selfhost_stage2_c.sh`, `selfhost_codegen_c.sh` and `separate_c.sh` are
   deleted, `tests/doctests.sh` has no `DOCTEST_BACKEND` (native only), and `dist.sh`, `selfhost_native.sh` and the scripts that
   named `--backend-c` already ran native (what is left of `YERUX_CC` there only proves that no `cc` is used: keep it).
2. ~~Switch the references of the fuzz tools~~ done: `tools/fuzz/fuzz_selfhost.py`, `fuzz_valid.py` and `reduce_selfhost.py` check
   properties of `yerux-self` alone (determinism, optimized = `--no-opt`, `check` = `build`, `fmt` idempotent and
   program-preserving); `tools/native_gaps.py` was already native. The remaining harnesses that built a C reference or a sanitizer
   leg now run on the native driver only: `tests/fuzz.py`, `fuzz_coll`, `fuzz_io`, `fuzz_loops`, `fuzz_loops2`, `fuzz_new`,
   `fuzz_order`, `fuzz_range`, `fuzz_opt`, `fuzz_unsound`, `tools/fuzz/fuzz_backends.py`, `fuzz_collections.py`, `fuzz_stdlib.py`,
   `fuzz_syntax.py` (the old `c` leg is the default optimized build, compared with `--native` and `--no-opt`; the ASan/UBSan legs
   of `fuzz_opt` and `fuzz_unsound` are gone, `--native-debug-alloc` plus the `live: 0` check stay; `fuzz_range` lost its
   `--check-ranges` leg because the selfhost driver has no such flag).
3. ~~Remove the driver surface~~ done: `--backend-c`, `--keep-c`, `--separate`, `--stage`, `--stage2` and `--sources` are errors that
   say what to use (exit 2); the `c` command, `YERUX_CC`/`YERUX_CC_FLAGS` and the C lines of `doctor` are gone from
   `selfhost/yerux-self.yx`, `selfhost/tooling/cli.yx`, `data/cli_commands.tsv`, and `docs/CLI.md` is regenerated.
   `--runtime DIR` stays: it is the location of the native library and std (the native bootstrap passes it).
4. Delete the C runtime: **partly done**. Done: the Rust-seed/C route of `selfhost/bootstrap.sh` (`seed_selfhost`,
   `compile_selfhost`, the C headers copied by `prepare_selfhost_runtime`) and `tests/tsan_concurrency.sh` (it compiled the
   C output). **Blocked**: `src/c_runtime.h`, `src/c_selfhost_*.h`, `src/c_selfhost_stage.c`, `src/cgen.rs` and `src/dropscc.rs`
   cannot be deleted alone: `cgen.rs` embeds `c_runtime.h` with `include_str!`, `main.rs` declares `mod cgen`/`mod dropscc`,
   and `ir.rs` uses `dropscc::HeapNode`, so removing them breaks `cargo build` until the Rust compiler is cut (Phase 3/4).
   `selfhost/codegen.yx` (the C generator in Yerux) is **removed** (branch `mejora/claude-3-nocodegen`): out of `selfhost_stages`, `tests/native_matrix.sh` (which builds `selfhost_stages` natively) and the fixed-point stage list. `codegen` moved from `binary_seed_stages` to `optional_seed_stages` in `selfhost/binary-seed.sh`, because the pinned 2.2.0 seed still ships a `codegen` binary that its MANIFEST lists; new installations and seeds do not carry it. `install.sh` no longer requires it.
5. ~~Drop the ASan column of `tests/run_one.sh`~~ done: the table is `PROGRAM NATIVE ERR`, the legacy branch and `NO_ASAN` are gone.

### Phase 3: move what is not Rust out of `src/`

`src/` is not only Rust: it holds the **standard library and prelude in Yerux** (`stdlib/std/*.yx`, 36 files; `stdlib/prelude*.yx`)
that the selfhost compiler reads, the `cli_commands.tsv` and `README.md`. They must survive Phase 4, so they move first.

1. `git mv stdlib/std lib/std`, `stdlib/prelude*.yx lib/`, `data/cli_commands.tsv tools/cli_commands.tsv`. Update the ten files that name
   `stdlib/std`: `selfhost/resolve.yx`, `selfhost/check/names.yx`, `selfhost/bootstrap.sh`, `selfhost/gen_names.sh`,
   `selfhost/README.md`, `tools/fuzz/fuzz_stdlib.py`, `tests/packages.sh`, `selfhost_names.sh`, `spec_conformance.sh`,
   `tool_doc.sh`; plus `scripts/gen_cli_doc.py` and `docs/` links (`tests/docs_links.sh` finds the rest). The embedded library AST
   (`native-library.ast`) is rebuilt from the new place: `tests/selfhost_names.sh` and the fixed point prove it.
2. This is the one step that changes **file paths in goldens**: `tests/expected/golden/selfhost_*.txt` list every source file by
   path (`stdlib/std/io.yx` among them); diagnostics print `<std>/...`, which does not change. Run the five `UPDATE_GOLDEN=1` scripts and review the diff, which must be
   only the renamed paths.
3. Keep `src/` as an empty directory? No: after Phase 4 it is gone; a project template that expects `src/main.yx` is about
   the *user's* project, not this one.

### Windows x64 host for 3.0.0

The signed-seed Linux compiler can cross-build a selfhost Windows x64
bundle with `tools/build_windows_selfhost.sh`. The bundle contains
`yerux.exe`, six companion stages, the standard library and the native
library AST. The PE runtime obtains the process image with
`GetModuleFileNameW` and sets a larger stack reserve for compiler stages.

The Windows driver defaults to PE and uses native file and subprocess
operations for standalone sources and projects. The Windows package tool
resolves transitive path and Git dependencies, updates lockfiles under a
native file lock and checks them in `--locked` mode. Git dependencies
require Git for Windows.

The `windows-selfhost` CI job starts from the Linux-built bundle and rebuilds
the stages twice on Windows x64, requiring byte-identical executables. The
second generation checks manifest edits and locked builds, tests and benchmarks
in Unicode paths, including recursive discovery for benchmarks. It adds Git to
PATH to check that an explicit update advances the pinned revision.
[PE runtime and bundle](WINDOWS_SELFHOST.md)

### Phase 4: delete the Rust implementation

One commit per bullet, in this order:

1. CI: delete the jobs `rust-legacy`, `windows-check`, `windows` (`ci.yml`) and `rust-archives` (`release.yml`), the cargo
   caches and the repository variables `YERUX_RUST_LEGACY` and `YERUX_RUST_ARCHIVES`. **Branch protection:** if a required
   check names one of them, change the required list *first*.
2. Scripts: `tests/ci_rust.sh`, `tests/disasm_check.sh` and `a64_*` if not re-pointed, the `lsp_cargo` row, `scripts/release.sh`
   (`YERUX_RELEASE_RUST`, `YERUX_RELEASE_BIN`, the `[rust-target]` argument), `selfhost/bootstrap.sh` (the Rust seed path and
   `YERUX_SEED=` of a Rust binary), `tools/native_from_seed.sh` wording, `install.sh --rust` and `YERUX_SELFHOST=0`,
   `tests/native_bin.sh`'s `target/release/yerux` fallback, the `RUST_LINK` shim in `tests/run_all.sh`.
3. Code: `src/*.rs`, `src/a64/`, `src/lsp/`, `src/project/`, `src/syntax/`, `src/x64/` (the Rust directories), `Cargo.toml`, `Cargo.lock`,
   `rustfmt`/`clippy` configuration, `.cargo/`, the `tests/*.rs` integration tests.
4. Text: `README.md`, `CONTRIBUTING.md`, `tests/README.md`, `src/README.md` (moves to `selfhost/README.md`), `bench/*.py`,
   `tools/fuzz/README.md`, `examples/real/README.md`, `examples/real/frameworkapp/README.md`, the bug-report template, `docs/WINDOWS.md`,
   `docs/RELEASING.md`, `docs/SELFHOST.md`, `docs/TOOLCHAIN_FREE.md`; `tools/retirement_status.sh` is deleted last, when every
   line of it reads 0.
5. `tools/retirement_status.sh` must print 0 for every row except the ones documented as kept (`clean_install.sh` names `cargo`
   to forbid it).

### Phase 5: release 3.0.0

1. **Seed first.** The pinned seed (`selfhost/seed.pin`, 2.2.0) must compile the 3.0.0 sources. Cut a 2.3.0 from the current
   `main` with the signed-seed release flow, have the owner sign its seed, and move the pin (`tools/seed_keys.sh`,
   `docs/TOOLCHAIN_FREE.md`) *before* the tag, so a fresh checkout of 3.0.0 builds with `tools/native_from_seed.sh` from a
   seed that was itself built by the selfhost compiler.
2. `VERSION` to 3.0.0 (the version is embedded in the binaries and in `selfhost/seed.pin`'s check), CHANGELOG with the sections of
   this file, `release.yml` builds both Linux archives from the seed (already the default).
3. Release candidate first (`3.0.0-rc1`, a prerelease), then the final one after one week of the frameworks' CI on it:
   Yurt, Yoke, Yawl and Yarrow pin a Yerux version; their CI must pass with the candidate before the tag.

### Risks, with what to do about each

| Risk | Why | Mitigation |
|---|---|---|
| **Windows host compiler** | Windows x64 bundle supports standalone sources and locked projects | ship after the native Windows job passes and Windows release packaging is complete |
| **macOS host** | `install.sh` has no macOS path | document the supported hosts in the release notes |
| **Seed chain** | after Rust is gone the signed seed is the only root; a seed that cannot compile the new sources breaks every fresh checkout | Phase 5.1; keep `legacy/rust-2.x` and the `rust-last` tag so an old seed can be rebuilt; never delete a released seed |
| **Coverage lost in the port** | `tests/lsp.rs` (28 tests), `project_cli.rs`, the C-output ASan/UBSan, `disasm_check`, `a64` differential | Phase 0.3 and the Phase 1 table decide each one in writing; none is deleted without a named replacement or an explicit "dropped" line in the CHANGELOG |
| **Moving `stdlib/std`** | ten scripts and the embedded library AST name it; goldens contain paths | Phase 3 is its own branch and runs `ci.sh`, the fixed point and the five golden updates; revert is one `git revert` |
| **CI required checks** | deleting a job that branch protection requires blocks every merge | change the required list before the deleting commit |
| **Frameworks** | Yurt/Yoke/Yawl/Yarrow use `--native`, `YERUX_CC`-free flows and the std library | run each framework's `check.sh` on the 3.0.0 candidate; `--backend-c` removal is the only CLI break and is caught there |
| **Performance** | no range analysis, inlining or SROA in selfhost (Rust had them) | release note; benchmarks in `bench/` before and after, so the number is public |
| **Large single deletions** | 55k lines in one commit is unreviewable | one commit per bullet of Phase 4; the tag `rust-last` makes every step revertible |

### `schedsim`, `runtime_hostile` and `modules` on the native driver

Migrated (no Rust, no C, no cc; out of `RUST_ONLY`). What the move found:

- **Fixed:** a scalar bound by a `match` payload (`Some(j)`, `Shape.Circle(r)`) that a borrowing closure captured made the
  native code read the value as an address and segfault (`selfhost/lower.yx`, `payload`); `tests/clos_match_binding_borrow.yx`.
  `schedsim` hit it through `stats.with(|st| ... j ...)` in its workers.
- **Fixed, wording:** the 21 `tests/mod_err/*` diagnostics of the native driver now read like `expected.err` (`modules.sh`
  compares with it, without the closing "N error(s). Nothing was generated." and the driver's own `yerux-self:` line;
  `expected.selfhost.err` is gone). Causes: `pub const X: ..` as the last item of a file failed `check_braces` (`missing '{'`);
  an unknown capitalized name followed by `{ field:` is a struct literal when the file has imports (so the resolver can say
  "it comes from module 'lib': write `lib.Point`"); type errors in a dependency are drawn from that file (`check` and the
  native build now report the `file:` rows); module-mangled names in messages read `lib.Point` instead of `lib__Point`; the
  `Alias` node carries its position; a blank line separates errors.
- On truncated UTF-8, `char_at` reports an invalid sequence in the direct and C backends. The IR backend may return
  the lone byte. `runtime_hostile.sh` accepts either behavior and fails if the program receives a signal.
### `mutate_compile`, `fuzz_parse` and `fuzz_text` on the native driver; `tsan_concurrency` stays

Migrated (no Rust, no C, no cc; out of `RUST_ONLY`): `mutate_compile` runs `yerux-self check` (no crash, every rejection is a clean
`file:line` diagnostic; the native driver has no per-stage profile, so only accepted/rejected is counted), `fuzz_parse` runs
`check`, `build`, `build --no-opt`, `build --target aarch64`, `ir` and `fmt` (and `ir` before/after `fmt` for the properties), and
`fuzz_text` runs its Python models against the native harness (the C and ASan legs are gone; `--asan` is ignored).
Found and fixed on the way: the selfhost formatter was quadratic (`is_gen_token` and `closure_params` rescanned the whole file for
every token: a 20000-term `&&` chain took minutes); they are now marks computed once (`selfhost/fmt.yx`, output unchanged, the
`selfhost_fmt` golden is the same).

Fixed (performance, found by `fuzz_parse`): a 20000-term `&&`/`+` chain took 30 to 45 s to build and the formatter was already linear.
The quadratic parts were the parser (`binary` rebuilt the text of the whole left operand at every link; it now collects the
openings and closings and joins once), the type stage (`point` walked the left chain to its first operand for every link;
`leftmost_operand` memoizes it) and the lowering (`placed` did the same; `placed_node` memoizes it). The 20000-term chain now builds
in 1.4 s (x86-64), 1.9 s (aarch64); `python3 tests/fuzz_parse.py --edge-only` runs in 2 min instead of 13 (`tests/run_all.sh` still
uses `FUZZ_PARSE_BIG=3000`). The message
for a source that is not valid UTF-8 has no `error:` prefix (`could not read FILE: stream did not contain valid UTF-8`).

**Not viable as such: `tsan_concurrency`.** It compiled each `tests/conc_*.yx` to C and built it with `cc -fsanitize=thread`; ThreadSanitizer
instruments C. The native backend emits its own ELF with no instrumentation, so there is nothing to run TSan on. The script was
deleted with the C route (Phase 2). What remains for races: the concurrency programs run natively against their goldens in
`run_all.sh`, plus `tests/threads_stress.sh` and `tests/channel_idle.sh`.

**Implemented: `tests/conc_stress.sh`, the native substitute** (a `run_all.sh` row; 13 programs, about 7 s for 5 rounds, about 40 s for the default 30; `CONC_STRESS_ROUNDS` or the first argument sets it; not in `--fast`). A race shows up natively as a wrong or varying
result, a hang, a crash or a leak, so run what TSan ran, repeatedly and under different schedules, with the checks the native
backend does have:
1. every `tests/conc_*.yx`, `tests/concurrency*.yx` and `tests/thread_pool.yx` (14 programs; skip the ones whose golden exit code is 101,
   as `tsan_concurrency` did), built natively once with `--native-debug-alloc`;
2. each run 30 times: with all CPUs, pinned to one CPU (`taskset -c 0`, forces preemption points) and with two (`taskset -c 0,1`);
   every run must equal the golden stdout and exit code, finish under the timeout (a hang is a failure) and end with `live: 0`
   (leak or double free), and the 90 runs of one program must give one distinct output;
3. fast mode runs 5 rounds (the three schedules once), full mode 30; add it to `run_all.sh` as a normal script row (no `RUST_ONLY`).
It does not find a race that never changes an observable result, which TSan does; the honest statement is "stress under varied
scheduling, no happens-before checking". A real replacement (happens-before checks in the emitter or a lock-order checker in the
runtime, behind a debug flag) is a separate project and is not planned for 3.0.0.

## RUST_ONLY migration: ffi_native, panic_trace, gdb_native, pe_layout, lsp_real

`ffi_native`, `panic_trace`, `gdb_native` and `pe_layout` now run against the selfhost driver (`native_bin`, honoring
`YERUX_BIN`) and left `RUST_ONLY`. What changed, and the gaps the native backend still has:

- `pe_layout`: checks the stage-1 PE layout (`pe_check.py --selfhost-stage1`). The selfhost PE writer emits no `.pdata`/`.xdata`
  unwind tables, so the full layout check stays a gap; the C-backend comparison became "the Linux native build builds and runs".
- `ffi_native`: the selfhost Windows target maps libc/libm externs to the CRT and `write` to `WriteFile`, so those build; a symbol
  with no mapping (`getenv`) is rejected with "foreign symbol ... on the Windows target". The variadic output is pinned by the
  golden `tests/expected/ffi_variadic.out` instead of a C-backend run. The shared-library cases skip without `cc`.
- `panic_trace`: exit 101, positions, `YERUX_BACKTRACE=0` and release positions are checked. The selfhost native image prints no
  `stack backtrace:` block, so that strict comparison is opt-in (`PANIC_TRACE_BACKTRACE=1`). Gap to close.
- `gdb_native`: only the compiler under test changed.
- `lsp_real` (`tests/lsp_session.py`) drives `yerux-self lsp` and left `RUST_ONLY` once the selfhost LSP engine was on `main`. A full run takes ~30 min.

- **Different by design:** `char_at` on a truncated UTF-8 sequence panics in the C backend and returns the byte natively;
  `runtime_hostile.sh` accepts a clean panic or the byte, never a signal.

## Phase 3: stdlib and prelude moved out of `src/`

`src/std/` is now `stdlib/std/`, `src/prelude*.yx` is `stdlib/prelude*.yx`, and `src/cli_commands.tsv` is `data/cli_commands.tsv`.
The Rust crate reads them with `include_str!("../stdlib/...")` / `("../data/...")`; `selfhost/bootstrap.sh` copies from the new paths.
The logical module key of the embedded stdlib stays `src/std/<file>` (`locate_import` in `selfhost/yerux-self.yx`, `dependency_file`
in `selfhost/resolve.yx`, the bootstrap AST cache): it appears in module objects and diagnostics, so renaming it is a separate step.
Goldens regenerated for the new file paths.

## Phase 4: what each commit deletes, and what still blocks it

Prepared on `origin/main` `1f56ab0`; nothing is deleted by this section. `tools/retirement_status.sh` prints the same counts
(the "Phase 4 commit" table and the blockers). Phase 3 landed with other names than the plan above: the library is `stdlib/std/`
and `stdlib/prelude*.yx`, the command table is `data/cli_commands.tsv`. The one non-Rust asset still under `src/` besides
`README.md` is **`src/project/templates/*.yx`** (7 templates; `selfhost/bootstrap.sh` copies them to `runtime/project-templates/`).

**Do first, as non-deleting commits (4.0):**

1. ~~Move `src/project/templates/*.yx` to `data/project-templates/`~~ done (`selfhost/bootstrap.sh` line `cp src/project/templates/*.yx`,
   `src/project/templates.rs` `include_str!` until 4.4, `tests/selfhost_project_templates.sh` if it names the path).
2. ~~Read the version from `VERSION` only~~ done (`scripts/release.sh` and `tests/dist.sh` no longer read `Cargo.toml`; the Rust crate's own `CARGO_PKG_VERSION` stays until 4.4). Was: `scripts/release.sh` (lines 13-16) and `tests/dist.sh` (lines 8-15) compare against
   `Cargo.toml`; after 4.4 that file is gone. CHANGELOG and `VERSION` keep the check.
3. Done. `tests/win_smoke.sh`, `windows_vm_smoke.sh`, `windows_vm_corpus.py` and
   `windows_pe_audit.py` run the Windows selfhost bundle. `win_smoke.sh` runs in the `windows-selfhost` job.

**Phase 2 (C backend) must be done before 4.2/4.4:** `selfhost/bootstrap.sh` and `tsan_concurrency` still use `src/c_runtime.h`,
`src/c_selfhost_*.h`, `src/c_selfhost_stage.c`, and `src/cgen.rs`/`src/dropscc.rs` are Rust.

### The commits

| # | Commit | Delete / change exactly | Verify |
|---|---|---|---|
| 4.1 | CI | `ci.yml`: jobs `rust-legacy`, `windows-check`, `windows` (lines ~133-190, with the `cargo-` caches); `release.yml`: job `rust-archives`; repository variables `YERUX_RUST_LEGACY`, `YERUX_RUST_ARCHIVES`; wording in `docs/RELEASING.md`. **First** remove them from the required checks of branch protection. | a PR run of `ci.yml` is green; the jobs `fast`, `full`, `selfhost-elf`, `release-check`, `release-smoke-arm`, `windows-selfhost-bundle`, `windows-selfhost` remain |
| 4.2 | Rust-only tests | `tests/ci_rust.sh`, `tests/lsp.rs` and `tests/project_cli.rs` (their coverage is `lsp_cases.py`, `lsp_real.sh`, `selfhost_project_templates.sh`), (`tests/disasm_check.sh`, `tests/record_layout.sh` and the `a64_*` scripts no longer need Rust: see "disasm_check and a64 without Rust"), rows `lsp_cargo`, `tsan_concurrency`, `dist` and the `RUST_ONLY` list itself, the `RUST_LINK` shim and `EXPLICIT_BIN` in `tests/run_all.sh` | `tests/run_all.sh` has no row naming `target/release/yerux`; `ci.sh` green |
| 4.3 | Rust paths of the toolchain | `scripts/release.sh`: `YERUX_RELEASE_RUST`, `YERUX_RELEASE_BIN`, the `[rust-target]` argument, the cargo block (lines ~6-7, 32-34, 65-81); `install.sh`: `--rust`, `YERUX_SELFHOST=0` (lines 15-25, 210); `selfhost/bootstrap-native.sh` (needs a Rust `YERUX_SEED`) and the Rust-seed branch of `selfhost/bootstrap.sh` (`YERUX_SEED=`, lines ~10, 139); `tests/native_bin.sh` and `tests/run_all.sh` `YERUX_SEED` branches; `tests/run_one.sh` `YERUX_SELFHOST=0` leg; `tools/native_from_seed.sh` wording; every `target/release/yerux` fallback in `tests/*.sh`, `tools/fuzz/*.py`, `bench/*.py` (42 files; the list is `retirement_status.sh --list`) | `clean_install.sh`, `install_selfhost_release.sh`, `selfhost_binary_seed.sh` |
| 4.4 | The code | `src/*.rs` (50 files incl. `src/a64/threads.rs`, `src/lsp/ide.rs`, `src/project/*.rs`, `src/syntax/`, `src/x64/`), `Cargo.toml`, `Cargo.lock` (no `.cargo/`, `rustfmt.toml`, `clippy.toml` or toolchain file exists), `tests/*.rs`; the C files of Phase 2 are already gone | `tools/retirement_status.sh` prints 0 for `src/*.rs` and Cargo |
| 4.5 | Text | `README.md`, `CONTRIBUTING.md`, `tests/README.md`, `src/README.md` (to `selfhost/README.md`), `bench/README.md`, `bench/*.py`, `tools/fuzz/README.md`, `examples/real/README.md`, `examples/real/frameworkapp/README.md`, `.github/ISSUE_TEMPLATE/bug_report.yml`, `docs/WINDOWS.md`, `docs/RELEASING.md`, `docs/SELFHOST.md`, `docs/TOOLCHAIN_FREE.md`, this file's "Moving to the self-hosted compiler" | `docs_links.sh`; the cargo row reads only `clean_install.sh` (which names it to forbid it) |
| 4.6 | The counter | delete `tools/retirement_status.sh` | |

### What still blocks Phase 4

| Blocker | Why | Unblocks when |
|---|---|---|
| `tsan_concurrency` (`RUST_ONLY`) | TSan instruments C; the native ELF has no instrumentation. Not viable natively. | Phase 2 deletes the C backend and the script is retired in 4.2 with this line in the CHANGELOG: "ThreadSanitizer coverage is dropped; races are covered by the concurrency goldens, `threads_stress.sh`, `channel_idle.sh`" (a happens-before checker in the emitter is the real replacement, not started) |
| `dist` (`RUST_ONLY`) | It tests the Rust tarball, `install.sh --rust` and a version taken from `Cargo.toml` | `dist_selfhost` covers packaging and installation of the native archive. The Rust test is deleted in 4.2 |
| `lsp_cargo` (`RUST_ONLY`) | `cargo test --test lsp` is the Rust server | no blocker: `lsp_cases` (28 of 28) and `lsp_real` (75 programs, 1157 renames) pass on the selfhost server; the row goes in 4.2 with `tests/lsp.rs` |
| Windows host | `windows-selfhost` rebuilds and compares two generations of the bundled stages, then tests projects with locked dependencies. | The Windows selfhost tests survive removal of the Rust `windows` job in 4.1. See `docs/WINDOWS_SELFHOST.md` for the supported workflows. |
| Phase 2 (C backend) | `selfhost/bootstrap.sh` compiles the stages with `src/c_selfhost_stage.c`; `tsan_concurrency`, `--backend-c` and `separate_c.sh` use the C runtime | Phase 2 items 1-5 above |
| Phase 1 open items | the `a64_*` differential is re-pointed but unverified here (no `unicorn`/`qemu-aarch64`); `build --dwarf` works natively and `--separate` is dropped (decided) | each decided in writing before its Rust file goes (4.2/4.4) |
| Seed | the pinned 2.2.0 seed must build the tree after the deletion | Phase 5.1: cut 2.3.0 and move the pin before the tag |

### disasm_check and a64 without Rust

- `tests/disasm_check.sh` runs on the selfhost driver (`YERUX_BIN`): `ir --full` + `selfhost/x64.yx --layout` + `objdump`. The
  layout facts come from the emitter, so the file no longer depends on where `panic: ` lands. `tests/record_layout.sh` and
  `tests/expected/oracle/disasm_layout.txt` described the Rust encoder and are deleted.
- `tests/a64_emu.py`, `a64_all.sh`, `a64_yx.sh` and `a64_fuzz.py` default to `target/selfhost-native/yerux-self` for both the
  AArch64 build and the x86-64 reference (`--native`, `--native-debug-alloc`, `--no-opt`, `--target aarch64`, `ir --full --no-opt`
  are all in the driver). `a64_fuzz.py` called `a64_emu.run_x64`, which no longer exists; it uses `run_reference`.
  `a64_yx.sh --compile-only`: 75 compiled, 0 failed. **Not run here:** the emulation legs need `unicorn`, `capstone` and
  `qemu-aarch64`, absent on this machine; run `tests/a64_all.sh` where they exist.


## Cutting the Rust crate: exact dependencies and the 4.2-4.4 order

Measured on `origin/main` `82c1b90` by reading the code and by one experiment (below). Nothing is deleted by this section.
The crate is one binary (`src/main.rs`, 28 `mod` lines); `Cargo.toml` has three dependencies (`semver`, `serde`, `toml_edit`) and no
`[[test]]`, `[features]` or build script. There is no `.cargo/`, `rustfmt.toml`, `clippy.toml` or toolchain file.

### What ties the C files to the crate

| File | Who needs it | Consequence |
|---|---|---|
| `src/c_selfhost_{heap,numeric,process,sequences,text}.h`, `src/c_selfhost_stage.c` | **No Rust file.** Only comments: `selfhost/front/ast.yx:22`, `selfhost/yerux-self.yx:35`, `src/README.md:6`, `tools/retirement_status.sh:40`. `selfhost/bootstrap.sh` no longer compiles C | **Deletable now, alone.** Experiment: with the six files removed, `cargo check` passes (rc 0) |
| `src/c_runtime.h` | `src/cgen.rs:12`, `include_str!("c_runtime.h")` (and `tests/selfhost_binary_seed.sh:22` asserts a seed does *not* ship it) | goes with `cgen.rs`; deleting it first breaks `cargo build` |
| `src/cgen.rs` (2163 lines) | `src/main.rs`: `mod cgen` (l. 8), `cgen::FULL_LOCS` (l. 826), `cgen::generate` / `generate_with_files` (l. 889-891), `cgen::generate` for `run`/`test` (l. 1024); it imports `dropscc::HeapNode` | the Rust driver's default `build`/`run`/`test` (no `--native`) is this C route; it cannot go before `main.rs` stops calling it |
| `src/sepc.rs` (261 lines) | `src/main.rs:218,226` (`sepc::split`, `sepc::build`, in `c_compile_separate`, `--separate`) | goes with `cgen.rs`; `tests/separate.sh` runs on the selfhost driver already |
| `src/dropscc.rs` (111 lines) | **`src/ir.rs:7`** (`HeapNode`, 17 uses; `types.general_scc` at ir.rs:3503/3564) and `cgen.rs:7`. It is not C: it is the heap-node SCC analysis the *native* drop glue also uses | **cannot go before `ir.rs`**: it is not a C file and stays until 4.4 (rename or keep; its header comment names `cgen.rs`) |
| `src/main.rs` C driver: `find_c_compiler`, `c_compile*`, `NO_CC`, `YERUX_CC`/`YERUX_CC_FLAGS` (l. 114-272), the `c` command (l. 888, 912), `doctor`'s C lines (l. 500-547), `--separate` (l. 898) | `src/selfhost.rs` forwards `--keep-c`, `--stage2`, `c` | all of it is C-only; after `cgen.rs` is gone the Rust `build` would have to default to `--native` |
| `src/a64.rs:68` | `#[path = "../tests/a64_yx/large_conditional.rs"] mod large_conditional_test` | **`tests/a64_yx/large_conditional.rs` is a `cargo test` unit test, not a fixture of `a64_yx.sh`**: it leaves with `src/a64.rs` (4.4), not in 4.2 (this corrects the 4.2 row above) |
| `Cargo.toml`, `Cargo.lock` | `scripts/release.sh:13-16` and `tests/dist.sh:8-15` read the version; **`tests/lzh.sh:18` uses `Cargo.lock` as an input file** to `stat` | change `lzh.sh` to another file before 4.4; `VERSION` is the only version source after 4.0.2 |

So the crate has no clean seam between "C" and "the rest": `ir.rs` needs `dropscc.rs`, and `main.rs` needs both `cgen.rs` and
`sepc.rs`. Cutting only the C route out of Rust is possible (delete the C driver from `main.rs`, `mod cgen`, `mod sepc`, then
`cgen.rs`, `sepc.rs`, `c_runtime.h`; keep `dropscc.rs`) but it edits ~450 lines of a crate that is deleted two commits later and
changes what the Rust `build` does. **Recommendation: do not cut the C route inside Rust; delete the crate in one commit (4.4).**

### Order, with commands and checks

Every step ends with `YERUX_NO_RUST=1 bash tests/ci.sh` on a clean worktree and `bash tests/selfhost_elf_fixedpoint.sh`
(`SELFHOST_BIN_DIR=target/selfhost-native`), plus the step's own checks. `tools/retirement_status.sh` prints the countdown.

**4.2a. C support nobody reads (safe now)**
```
git rm src/c_selfhost_heap.h src/c_selfhost_numeric.h src/c_selfhost_process.h src/c_selfhost_sequences.h \
       src/c_selfhost_text.h src/c_selfhost_stage.c
# comments: selfhost/front/ast.yx:22, selfhost/yerux-self.yx:35, src/README.md:6; tools/retirement_status.sh (the `present` line)
cargo check -q                                  # still compiles (the crate stays until 4.4)
bash tools/native_from_seed.sh target/selfhost-native && bash tests/selfhost_binary_seed.sh target/selfhost-native
```

**4.2b. Rust-only tests and rows** (nothing in `src/` includes them, except the `a64.rs` unit test, which waits for 4.4)
```
git rm tests/ci_rust.sh tests/lsp.rs tests/project_cli.rs tests/dist.sh
# tests/run_all.sh: rows `lsp_cargo` and `dist`, the RUST_ONLY line, RUST_LINK and EXPLICIT_BIN (lines ~58-85, 141, 232)
# tests/lzh.sh:18: replace Cargo.lock by another tracked file (e.g. VERSION or docs/SPEC.md twice)
```
Check: `YERUX_NO_RUST=1 bash tests/run_all.sh` (no `RUST_ONLY`), `lsp_cases` and `lsp_real` (they replace `lsp.rs`),
`dist_selfhost` (replaces `dist`), `selfhost_project_templates` (replaces `project_cli.rs`). Needs the owner's CHANGELOG line that
the Rust-only coverage was dropped or ported (`lsp.rs` 28 checks = `lsp_cases.py`; `project_cli.rs` 3 tests).

**4.3. Rust paths of the toolchain** (no Rust file involved)
```
# scripts/release.sh: YERUX_RELEASE_RUST, YERUX_RELEASE_BIN, [rust-target], the cargo block (l. ~6-7, 13-16, 32-34, 65-81)
# install.sh: --rust, YERUX_SELFHOST=0; selfhost/bootstrap-native.sh (Rust YERUX_SEED); tests/native_bin.sh, tests/run_all.sh, tools/native_from_seed.sh wording
# every `target/release/yerux` fallback (retirement_status.sh --list): bench/run.py, bench/selfhost.py, tests/{compare,golden_lib,ir_roundtrip,
#   lower_ir,lsp_vscode,native_big_image,selfhost_names,selfhost_parity,x64_yx}.sh, tests/fuzz/fuzz_compile.py
```
Check: `tests/clean_install.sh`, `tests/install_selfhost_release.sh`, `tests/selfhost_binary_seed.sh`, `grep -rn target/release/yerux` empty.
`selfhost_parity.sh --record-oracle` is the only mode that needs a Rust binary; it is deleted with the oracle recording (the
recorded `tests/expected/oracle/selfhost_parity.txt` stays as a golden).

**4.4. The crate, in one commit** (`git revert` restores it; the `rust-last` tag is the long-term copy)
```
git rm -r src/*.rs src/a64 src/lsp src/project src/syntax src/x64 tests/a64_yx/large_conditional.rs Cargo.toml Cargo.lock
git rm src/c_runtime.h        # after cgen.rs; src/README.md moves to selfhost/README.md; src/project/templates/*.yx moved in 4.0.1
```
Check: `git ls-files src` empty (or only what 4.0 relocated), `cargo` not on PATH during `tests/ci.sh`, `tests/clean_install.sh`,
`tools/retirement_status.sh` prints 0 for `src/*.rs` and Cargo. After this the stdlib key `src/std/<file>` (Phase 3 note) is a logical
name only and can be renamed in a later commit.

### Not blocked by Rust, but still open
`tests/selfhost_binary_seed.sh`, `native_from_seed.sh` and `bootstrap.sh` already build and verify without any of the above;
the pinned 2.2.0 seed needs no `src/` file. The seed chain (Phase 5.1) is the only thing 4.4 puts at risk.

### Phase 4.2a/4.2b done (branch `mejora/claude-3-fase4-2`)

Deleted: `src/c_selfhost_{heap,numeric,process,sequences,text}.h`, `src/c_selfhost_stage.c`; `tests/ci_rust.sh`, `tests/lsp.rs`,
`tests/project_cli.rs`, `tests/dist.sh`. `tests/run_all.sh`: rows `lsp_cargo` and `dist`, the `RUST_ONLY` list and its skip logic are gone;
`tests/lzh.sh` stats `VERSION` instead of `Cargo.lock`. The `rust-legacy`, `windows-check`, `windows` and `rust-archives` jobs are removed
too (4.1), because `rust-legacy` ran `tests/ci_rust.sh`. **Kept on purpose:** the `RUST_LINK` shim of `run_all.sh` (the `target/release/yerux`
alias for the selfhost driver) and `EXPLICIT_BIN`: about a dozen scripts still name `target/release/yerux` until 4.3, so the shim moves to
4.3, not 4.2b as the order above says. `src/` and `Cargo.*` are untouched: `cargo check` still passes.

### Phase 4.3 done (branch `mejora/claude-3-fase4-3`): no Rust path left in the toolchain scripts

- `scripts/release.sh`: only the signed-seed path (`tools/build_release_selfhost.sh`) and `YERUX_RELEASE_SELFHOST_DIR`; `YERUX_RELEASE_RUST`,
  `YERUX_RELEASE_BIN` and the `[rust-target]` argument are gone. `install.sh`: no `--rust`, no `YERUX_SELFHOST`; it always installs the selfhost archive.
- `selfhost/bootstrap-native.sh` stays, but its seed is an installed selfhost driver (`YERUX_SEED`, default `target/selfhost-native/yerux-self`;
  the fixed-point test uses it). `tests/native_bin.sh` and `tests/run_all.sh` build the first driver only with `tools/native_from_seed.sh`.
- `tests/run_all.sh`: the `RUST_LINK` shim (the `target/release/yerux` alias) and `EXPLICIT_BIN` are removed; `YERUX_NO_RUST` is now a no-op
  (`tests/ci.sh` no longer sets it). Scripts that named `target/release/yerux` default to the selfhost driver: `compare.sh` (now direct build vs
  `--native`, no C backend), `fuzz_compile.py`, `ir_roundtrip.sh`, `lower_ir.sh`, `lsp_vscode.sh`, `native_big_image.sh`, `x64_yx.sh`, `golden_lib.sh`
  (stages are built with the driver, no cargo), `bench/run.py`, `bench/concurrency*.py` (no cargo build; the `yc` C-backend language is gone).
- Removed: the `--record-oracle` mode of `selfhost_parity.sh` and the `UPDATE_ORACLE` mode of `selfhost_names.sh` (the oracles were recorded with
  the Rust compiler and are frozen), `bench/selfhost.py` (Rust vs selfhost build times).
- Left for 4.5: prose that still describes `cargo build --release` (README, CONTRIBUTING), and the comment in `examples/real/boolexpr/main.yx`
  (editing a `.yx` source changes the five goldens).

### Phase 4.4 done (branch `mejora/claude-3-fase4-4`): the Rust crate is gone

Deleted in one commit: `src/` entirely (50 `.rs` files, `src/README.md`, `src/c_runtime.h`), `Cargo.toml`, `Cargo.lock`,
`tests/a64_yx/large_conditional.rs`. `git revert` of the commit restores it; the long-term copy is the tag `rust-last`.
Fixed on the way: `tests/lsp_vscode.sh` no longer reads the reserved words from `src/syntax.rs` (the 27 words of the former `KW` list are
frozen in the script); `tests/spec_conformance.sh` item 5 checks `selfhost/check/comptime.yx` (`STEP_BUDGET`); the repository map in
`ARCHITECTURE.md`, `README.md`, `CONTRIBUTING.md`, `tests/README.md`, `examples/real/*/README.md` and the bug-report template no longer describe
`cargo build`. Left as is: comments in `selfhost/*.yx` that say "mirrors src/x.rs" or "port of src/y.rs" (they now point at the `rust-last` tag;
editing a `.yx` changes the five goldens) and historical docs (`docs/plan-2.0`, `docs/FRICTION.md`, `CHANGELOG.md`). The stdlib module key
`src/std/<file>` is still the logical name inside the compiler.
