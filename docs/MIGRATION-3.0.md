# Migrating to Yerux 3.0.0

3.0.0 retires the Rust implementation of the compiler. The self-hosted compiler (`selfhost/`, written in Yerux and
built into the native backend) is the only compiler. The language does not change; what changes is how the compiler
is built, installed and tested. Programs written for 2.x keep compiling.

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

Until 3.0.0 is released, 2.x installs with `--rust` (or `YERUX_SELFHOST=0`) keep working; that option goes away with
the Rust compiler. Earlier history: [MIGRATING_2.0.md](MIGRATING_2.0.md).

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
| `build --dwarf` | yes | rejected (exit 2); `--debug` builds | **gap**: port DWARF or document `--debug` as the replacement |
| `build --separate` | yes | C backend with a per-module object cache | Supported with a C compiler and the C runtime headers (`tests/separate.sh`) |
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
  exit, so it counted as a live block in four programs (`src/std/io.yx` takes it from `mmap`).
- `packages` and `project_self_import` use the selfhost driver. The CLI contract they needed: `build|lock --locked` with a
  missing or unversioned (legacy) `yerux.lock` says `missing or legacy yerux.lock; run yerux lock first` (without
  `--locked` the lock is created); a stale lock says `yerux.lock is out of date; run yerux lock`; a dependency cycle
  prints the whole path (`package dependency cycle: a -> b -> a`); a test file that imports its own name keeps the Rust
  help (`this entry file imports itself ...`). The saved golden is the diagnostic itself, without the Rust trailer
  (`1 error(s). Nothing was generated.`) that the selfhost driver replaces with `yerux-self: resolving ...: exit code 1`.

`cli_help` moved too (2026-12-13), by giving the selfhost CLI the contract of `docs/CLI.md`: `--help` lists the documented
commands, one line each with the words of `src/cli_commands.tsv` (the test compares them; the internal commands still work);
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

### The C backend and the corpus

The corpus is `tests/*.yx`: 1,224 programs. 627 (`e*.yx`) are check-only rejections and need no backend. **The other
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

Not C-related but still a gap: `build --dwarf` (the native backend rejects it; `--debug` builds) and `separate`
(a per-module object cache, C only today).

### Proposed order of retirement

1. **Make the native backend the corpus oracle.** In `tests/run_one.sh` run each of the 597 programs with
   `yerux-self build` (native) and compare to the same goldens; keep the C column for one release as a cross-check.
   Triage the programs the native backend rejects (`lower: unsupported`, exit 3): each is either fixed or its golden
   is marked `C only` until fixed. Nothing else can start before this: without it, removing C leaves the corpus
   unchecked.
2. **Freeze the Rust oracle.** Generate the reference outputs of the differential rows and the AArch64/disassembly
   reference once, with the last Rust build; commit them; re-base the rows on the files. Port the `tests/lsp.rs` and `tests/project_cli.rs` checks
   to `lsp_real.sh`. Empty `RUST_ONLY` by making each of its 30 scripts accept `YERUX_BIN` (mechanical for the tool
   rows, real work for `selfhost_parity`, `selfhost_codegen`, `fuzz_*`, `cli_help`).
3. **Move the remaining scripts off cargo**: `bench/*.py`, `selfhost/bootstrap.sh`, `golden_lib.sh`,
   `selfhost_stage2.sh`, `win_smoke.sh`, `windows_vm_smoke.sh`, the doc and template text. At this point nothing outside
   `src/`, `Cargo.*`, `tests/ci_rust.sh` and the optional jobs mentions cargo.
4. **Retire the C backend** (no `cc` anywhere): drop `--backend-c`, `yerux c`, `--keep-c`, `--runtime` (C), `YERUX_CC*`,
   `build --separate` (or re-implement it on `.yxo`, which `obj` already provides), the C columns and the 16 C-using
   rows (re-point `doctests`, `http`, `json`, `modules`, `fmt`, `ffi_native` to native; `runtime_hostile` and
   `tsan_concurrency` need a native sanitizer substitute or go to an optional Linux job with `cc`). Then delete
   `cgen.rs`, `c_*.h`, `c_selfhost_stage.c`. Decide `--dwarf` here: port it or document `--debug`.
5. **Delete the Rust implementation**: `src/*.rs`, `Cargo.toml`, `Cargo.lock`, `tests/ci_rust.sh`, the optional CI jobs,
   `YERUX_RELEASE_RUST`, `install.sh --rust`, the Rust archives; update the docs listed above. Tag 3.0.0.

Steps 1 and 2 are the long ones and block the rest; 3 can run in parallel with them.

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
| `selfhost_codegen.sh`, `selfhost_project.sh`, `selfhost_test.sh`, `selfhost_package.sh`, `selfhost_diagnostics.sh` | **migrated**: native driver, no Rust seed, no `--backend-c`, saved goldens (`tests/selfhost/test_runner/`); now in the `run_all.sh` script list | yes | none. `selfhost_codegen_c.sh` keeps the generated-C/bootstrap half (needs `cc`, retires with the C backend) |
| `selfhost_stage2.sh`, `separate.sh` | **migrated**: native driver, saved goldens; the C fixpoint and the `--separate` cache are kept as `selfhost_stage2_c.sh` and `separate_c.sh` (legacy, retire with the C backend). `--separate` has no native flag: module objects (`obj build` + `--obj`) replace it | skipped in `ci.sh` no more | none |
| `doctests.sh` | `DOCTEST_BACKEND=selfhost` (legacy C mode) | yes, in native mode | drop the `selfhost`/`c` modes |
| `fmt.sh`, `http.sh`, `json.sh`, `io_targets.sh` | **migrated** to native (the ASan/C legs are dropped; fmt compares `yerux ir` before/after formatting, in parallel, ~7 min). Open gaps found: (1) fixed: the selfhost formatter now lexes interpolations that hold string literals and spaces open range patterns (`100.. =>`) like the Rust one, so `tests/fmt/selfhost_gaps.txt` is empty; (2) `--target windows` does not exist in `yerux-self`, so the Windows/PE half of `io_targets` is not checked (Rust only) | yes | fix the formatter gap; port the PE target |
| `broken_pipe.sh`, `tsan_concurrency.sh`, `dist.sh` | C build, TSan through `cc`, or Rust-only flags | skipped (`RUST_ONLY`) | no native sanitizer yet; the rest can move to native |
| `a64_yx.sh`, `selfhost_binary_seed.sh`, `install_selfhost_release.sh`, `selfhost_cli.sh`, `selfhost_native.sh`, `selfhost_pe.sh`, `selfhost_project_templates.sh`, `clean_install.sh` | mention `YERUX_CC` or `--backend-c` only to prove that no `cc` is used | yes | nothing: they already check the native path |
| `tools/fuzz/fuzz_selfhost.py`, `fuzz_valid.py`, `reduce_selfhost.py`, `tools/native_gaps.py` | build with `--backend-c` as the reference | no | switch the reference to the saved goldens |

The one real loss of coverage is **ASan/UBSan on the C output** (`NO_ASAN=1` in selfhost mode already). A native
equivalent (`--native-debug-alloc` plus guard pages) is not a replacement for UBSan and is open.
