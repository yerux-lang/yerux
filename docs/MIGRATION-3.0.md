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

About 100 files under `tests/`, `scripts/`, `tools/`, `selfhost/` and `.github/` mention `target/release/yerux`;
27 call `cargo` itself.

| Group | Files | Status |
|---|---|---|
| Suite runner | `tests/run_all.sh` | runs `cargo build --release` unless `YERUX_BIN` is set; the `lsp_cargo` entry is `cargo test -q --test lsp`; scripts that are not `YERUX_BIN`-aware are skipped in that mode |
| Selfhost parity | `selfhost_lexer`, `_parser`, `_resolve`, `_sources`, `_types`, `_parity`, `_names`, `_fmt`, `_stage2`, `_native`, `tokens_dump` | compare against the Rust compiler; need saved reference output before it goes |
| Cross-target | `a64_all.sh`, `a64_emu.py`, `win_smoke.sh`, `wine_all.sh`, `windows_vm_smoke.sh`, `disasm_check.sh` | cargo build; make them use `YERUX_BIN` |
| Other | `doctests.sh`, `threads_stress.sh`, `channel_idle.sh` | cargo build or `cargo test` |
| Release and CI | `scripts/release.sh`, `.github/workflows/*.yml`, `tests/ci.sh` | done: they run on the signed seed (`tools/native_from_seed.sh`, pinned in `selfhost/seed.pin`); cargo is left in `tests/ci_rust.sh` and in optional CI jobs (`rust-legacy`, `windows*`, `rust-archives`). `selfhost/bootstrap.sh` still builds from a Rust seed when `YERUX_SEED` is set |
| Docs | `CONTRIBUTING.md`, `tests/README.md`, `tools/fuzz/README.md`, bug report template | update the build instructions |
