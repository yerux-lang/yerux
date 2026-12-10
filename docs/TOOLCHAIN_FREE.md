# Using Yerux without Rust or a C compiler

The compiler written in Yerux (`selfhost/`) installs as `yerux-self`, a driver with its stage executables and a
`runtime/` directory beside it. Once installed on Linux x86-64 it compiles to native ELF by itself.

The releases on GitHub ship the Rust compiler (`yerux`), not this installation. Today you build it yourself, once.
The state below was checked on 2026-12-09 with a `PATH` that had no `cargo`, `rustc` or `cc`.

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

- **The native backend does not build every program.** 96 of the 98 numbered and `examples/real/` programs built;
  the HTTP servers are among them. The other two (a `for` over a `List`, a method of a temporary) stop with
  `lower: unsupported: ...` and exit status 3.
  Build those with the Rust compiler, or with `yerux-self build --backend-c`, which needs a C compiler.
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
machine with neither Rust nor `cc`. **No signed seed has been published yet**, and the repository does not yet
hold a release public key (`keys/yerux-seed.pub`).

When one is published you need three things from a channel you trust: the archive with its `.sig` and `.sha256`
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
