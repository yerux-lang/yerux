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
