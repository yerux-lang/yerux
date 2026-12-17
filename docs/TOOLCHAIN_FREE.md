# Using Yerux without Rust or a C compiler

The compiler written in Yerux installs in `DIR/lib/yerux-self/` with its stage executables and runtime.
The installer links `DIR/bin/yerux` and `DIR/bin/yerux-self` to the driver. Native ELF builds work on x86-64
and AArch64 Linux without Rust or a C compiler.

| | `sh install.sh` (default) | `sh install.sh --rust` or `YERUX_SELFHOST=0` |
|---|---|---|
| compiler | selfhost, `DIR/lib/yerux-self/` | Rust, `DIR/bin/yerux` and the matching formatter when shipped |
| archive | `yerux-self-VERSION-linux-ARCH.tar.gz` | `yerux-VERSION-linux-ARCH.tar.gz` |
| needs a C compiler | for explicit C builds | for the default C backend |

For older x86-64 releases with a signed seed and without a selfhost archive, the installer can use the seed.
See [Releasing Yerux](RELEASING.md#install) for pinned and offline installation.

## What works

| Command | Notes |
|---|---|
| `yerux-self check` | type and ownership errors for a file or project |
| `yerux-self build`, `run` | native ELF for the host; `build --target x86-64` or `aarch64` selects the target |
| `yerux-self test`, `bench` | test and benchmark blocks, built natively |
| `yerux-self obj` | build, inspect and verify `.yxo` source bundles |
| `yerux-self ir` | print the native listing with `--full --no-opt` |
| `yerux-self fmt` | files and directories, `--check`, `--stdout` |
| `yerux-self doc` | Markdown or HTML from `///` comments |
| `yerux-self lsp` | language server over stdio ([limits](LSP.md#selfhost-progress)) |
| `yerux-self new`, `add`, `remove`, `lock`, `update` | projects and path or Git dependencies |
| `yerux-self c` | writes the C translation unit; it does not compile it |

The driver runs a few host programs: `mkdir`, `mktemp`, `mv`, `rm`, `cp`, `uname`, `env`, `realpath`
and `timeout` (coreutils), and `git` for Git dependencies. It finds the working directory, the sources and takes the project lock itself
(no `pwd`, `find` or `flock`). `yerux-self doctor` lists the ones that
are missing; without `timeout`, tests run without a time limit.

## What does not work yet

- **The native backend does not build every program.** All the numbered and `examples/real/` programs build; a
  construct outside what it lowers stops with `lower: unsupported: ...` and exit status 3.
  Build such a program with the Rust compiler, or with `yerux-self build --backend-c`, which needs a C compiler.
- `build --target windows` can cross-compile Windows x64 console programs
  with standard I/O, arguments, environment, files, child process capture,
  TCP and threads. See the runtime coverage in the [Windows selfhost plan](WINDOWS_SELFHOST.md).
- `--dwarf` is available through the Rust compiler.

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
