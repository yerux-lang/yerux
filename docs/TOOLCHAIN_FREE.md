# Using Yerux without Rust or a C compiler

The compiler written in Yerux (`selfhost/`) installs as `yerux-self`, a driver with its stage executables and a
`runtime/` directory beside it. Once installed on Linux x86-64 it compiles to native ELF by itself.

The release archives ship the Rust compiler (`yerux`). This installation comes from the release's signed seed:
`YERUX_SELFHOST=1 sh install.sh` installs it with no Rust and no C compiler (Linux x86-64), or you build it yourself,
once. The state below was checked on 2026-12-10 with a `PATH` that
had no `cargo`, `rustc` or `cc`.

## What `install.sh` installs

| | `sh install.sh` (default) | `YERUX_SELFHOST=1 sh install.sh` |
|---|---|---|
| compiler | the Rust one, `DIR/bin/yerux` (and `yerux-fmt-VERSION` when the release has it) | the one written in Yerux, `DIR/lib/yerux-self/`, linked as `DIR/bin/yerux-self` |
| from | the release archive, checked by SHA-256; or an unpacked release | the release's `seed.tar.gz`, checked by its OpenSSH signature and its `MANIFEST` |
| platforms | Linux x86-64 and AArch64 | Linux x86-64 |
| needs to install | `curl`, `tar`, `sha256sum` | `curl`, `ssh-keygen`, `tar`, `sha256sum` |
| needs a C compiler | yes for the default backend, no for `--native` | no; only for `--backend-c` |
| available today | yes | **no**: the installer stops until a release attaches the seed |

The two do not touch each other: the selfhost mode installs no `yerux` command.

## What works

| Command | Notes |
|---|---|
| `yerux-self check` | type and ownership errors for a file or project |
| `yerux-self build`, `run` | native x86-64 ELF; `build --target aarch64` writes a Linux AArch64 ELF |
| `yerux-self test` | `test "name" { .. }` blocks, built natively |
| `yerux-self fmt` | files and directories, `--check`, `--stdout` |
| `yerux-self doc` | Markdown or HTML from `///` comments |
| `yerux-self lsp` | language server over stdio ([limits](LSP.md#selfhost-progress)) |
| `yerux-self new`, `add`, `remove`, `lock`, `update` | projects and path or Git dependencies |
| `yerux-self c` | writes the C translation unit; it does not compile it |

The driver runs a few host programs: `mkdir`, `mktemp`, `mv`, `rm`, `cp`, `pwd`, `uname`, `env`, `realpath`, `test`
and `timeout` (coreutils), `find`, `flock`, and `git` for Git dependencies. `yerux-self doctor` lists the ones that
are missing; without `timeout`, tests run without a time limit.

## What does not work yet

- **The native backend does not build every program.** All the numbered and `examples/real/` programs build; a
  construct outside what it lowers stops with `lower: unsupported: ...` and exit status 3.
  Build such a program with the Rust compiler, or with `yerux-self build --backend-c`, which needs a C compiler.
- There is no `bench`, `obj` or `ir` command, no Windows target and no `--dwarf`.
- The language server needs the Rust one to check and navigate across package dependencies and to jump to local
  bindings.

## What still needs `cc` or Rust

| To | Needs |
|---|---|
| build the first installation from this repository | Rust (to build the seed compiler) |
| `yerux-self build`/`run`/`test` with `--backend-c` | a C compiler (`YERUX_CC` selects it) |
| `yerux-self --stage2` and `selfhost/bootstrap.sh` (the C bootstrap) | a C compiler |
| the default backend of the Rust `yerux` | a C compiler; `yerux --native` does not |
| rebuild from a binary seed | neither |

## Build an installation from source

```sh
cargo build --release
YERUX_SEED="$PWD/target/release/yerux" bash selfhost/bootstrap-native.sh "$HOME/.local/yerux-self"
"$HOME/.local/yerux-self/yerux-self" new hello
```

Keep the driver, the stages and `runtime/` together when you move the directory.

## The signed binary seed

A *seed* is such an installation packed with a `MANIFEST` of SHA-256 digests, which can rebuild the compiler on a
machine with neither Rust nor `cc`. The release public key is `keys/yerux-seed.pub` (`install.sh` carries a copy),
and every release since 2.0.0-rc3 publishes one (`seed.tar.gz` and `seed.tar.gz.sig`).

A release offers the selfhost install by attaching two files named `seed.tar.gz` and `seed.tar.gz.sig` (the output
of `tools/sign_seed.sh SEED_DIR seed.tar.gz`). `install.sh` verifies the signature, unpacks, checks every file
against the `MANIFEST` and installs the seed's own executables: nothing is compiled. The signature is what is
trusted; set `YERUX_SEED_MANIFEST_SHA256` to pin the manifest too, `YERUX_SEED_URL` for another place, and
`YERUX_SEED_PUBKEY` for another key. `bash tests/install_selfhost.sh` checks this with a throwaway key.

To verify one yourself you need three things from a channel you trust: the archive with its `.sig` and `.sha256`
files, the public key (committed in `keys/`), and the SHA-256 of the seed's `MANIFEST`. Verifying needs `bash`,
`ssh-keygen`, `python3`, `tar` and `sha256sum`:

```sh
tools/verify_seed.sh seed.tar.gz                              # checksum and signature
tools/verify_seed.sh seed.tar.gz MANIFEST_SHA256 unpacked     # and unpack it, checking every file
bash selfhost/bootstrap.sh --binary-seed unpacked MANIFEST_SHA256 installed
```

The third command rebuilds the stages from the sources of the checkout and needs no Rust or C toolchain. In the
check of 2026-12-09 the rebuilt stages were byte-identical to those of the seed.

Making the key, packing and signing a seed, and rehearsing the release workflow are described in
[SELFHOST](SELFHOST.md#signing-and-rehearsing-a-binary-seed-release).
