# Yerux

Yerux is a compiled language with explicit ownership, second-class borrows (no lifetimes), checked
arithmetic, traits and generics (monomorphised), closures, iterators, `Drop`, OS threads, and a standard library
written in Yerux itself. The compiler in `selfhost/` is written in Yerux and emits Linux x86-64 and AArch64 ELF
executables, and Windows x86-64 PE, without any external toolchain. Current version: **3.17.1** (optimizing IR route by default) ([CHANGELOG.md](CHANGELOG.md)). The language core and the 1.0 surface are Stable; individual library modules and tools carry their own Experimental mark ([docs/COMPATIBILITY.md](docs/COMPATIBILITY.md)).

## Install and run

Install the latest stable release (Linux x86-64 or AArch64):

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh
```

The installer verifies the selfhost archive's SHA-256 and installs its driver as `yerux` and `yerux-self`
in `~/.local/bin`. Native ELF is the default. Older x86-64 releases can use their signed binary seed.
Add `~/.local/bin` to `PATH` or run `sh install.sh --prefix DIR` to install elsewhere. The installer needs `curl`,
`ssh-keygen`, `tar`, `sha256sum` and `python3`; the compiler calls only a few coreutils (`mkdir`, `mktemp`, `mv`, `rm`, `cp`, `uname`, `env`, `realpath`,
`timeout`) and `git` for Git dependencies (`yerux doctor` lists what is missing); it needs no `pwd`, `find` or `flock`.

The loader of WebAssembly modules (`--target wasm32-web`, experimental) is installed as
`DIR/lib/yerux-self/wasm/yerux.mjs`, `~/.local/lib/yerux-self/wasm/yerux.mjs` by default, and is `wasm\yerux.mjs` in the
Windows zip: `node ~/.local/lib/yerux-self/wasm/yerux.mjs app.wasm`.

See [Releasing Yerux](docs/RELEASING.md#install) for pinned and offline installs.

On Windows x86-64, releases after 3.10.0 carry a zip archive with its SHA-256; there is no installer. In PowerShell:

```powershell
$v = "X.Y.Z"   # the release to install
$name = "yerux-self-$v-windows-x86_64"
$base = "https://github.com/yerux-lang/yerux/releases/download/v$v"
Invoke-WebRequest "$base/$name.zip" -OutFile "$name.zip"
Invoke-WebRequest "$base/$name.zip.sha256" -OutFile "$name.zip.sha256"
if ((Get-FileHash "$name.zip").Hash -ne (-split (Get-Content "$name.zip.sha256"))[0]) { throw "checksum mismatch" }
Expand-Archive "$name.zip" -DestinationPath "$env:LOCALAPPDATA\Yerux"
$env:PATH = "$env:LOCALAPPDATA\Yerux\$name;$env:PATH"   # this session; add it to your user PATH to keep it
yerux doctor
```

The archive is tested on Windows Server 2022 only, the programs are not signed, and Windows support is Experimental:
see [docs/WINDOWS.md](docs/WINDOWS.md) for what runs and what does not.

Or build the compiler from source with no external toolchain, from the pinned signed seed:

```sh
git clone https://github.com/yerux-lang/yerux && cd yerux
bash tools/native_from_seed.sh target/selfhost-native
ln -sf yerux-self target/selfhost-native/yerux     # the commands below say `yerux`
export PATH="$PWD/target/selfhost-native:$PATH"
yerux doctor                          # what this installation can do
```

The commands below run the programs of this repository, so they need that checkout: `examples/` is not
installed with the binary (`yerux new app` + `yerux run` and `yerux test` work from any directory):

```sh
yerux run examples/01_lists.yx            # native ELF with the selfhost driver
yerux check examples/01_lists.yx          # type and ownership check only
yerux build examples/01_lists.yx -o lists
yerux new app && cd app && yerux run      # a project: yerux.toml + src/main.yx
yerux test tests/test_cmd/pass.yx         # the `test "name" { .. }` blocks of one file (no FILE: the project's)
yerux fmt --check .                       # the files the formatter would rewrite
yerux lsp                                 # language server on stdin/stdout, started by your editor
```

`yerux fmt --check .` lists every file whose formatting would change, and this repository is not written in
that canonical style yet (the deliberately broken `tests/e*.yx` fixtures cannot be formatted at all), so expect
a long list and exit status 1; `yerux fmt --stdout file.yx` shows one file's canonical text without writing it.
The VS Code extension lives in `editors/vscode`.

`--target aarch64` and `--target windows` select the cross targets (native backend, console programs; see
[docs/WINDOWS.md](docs/WINDOWS.md) for what is verified and what is rejected).

## Documentation

- [Yerux Tour](docs/TOUR.md): a guided, doctested overview of the language.
- **[The Yerux Book](docs/book/README.md)**: a 17-chapter tutorial; every code block is compiled and run by
  `tests/doctests.sh`, so it cannot drift from the compiler.
- [Guide](docs/GUIDE.md): the one-page tour (also doc-tested).
- [Language specification](SPEC.md) and [backend status](BACKEND.md).
- [Standard library](docs/STDLIB.md) (prelude and the 46 `std.*` modules) and the area references:
  [I/O](docs/STDLIB_IO.md), [system](docs/STDLIB_SYSTEM.md), [processes](docs/STDLIB_PROCESS.md),
  [network](docs/NET.md), [HTTP](docs/HTTP.md), [regex/csv/toml](docs/REGEX_CSV_TOML.md), [kv](docs/STDLIB_KV.md),
  [compress](docs/STDLIB_COMPRESS.md), [sync](docs/STDLIB_SYNC.md), [time zones](docs/STDLIB_TIME.md),
  [tar and ZIP](docs/STDLIB_ARCHIVE.md), [Unicode](docs/UNICODE.md).
- Language topics: [Drop](docs/DROP.md), [Clone and derive](docs/CLONE.md), [generics](docs/GENERICS.md),
  [iterators](docs/ITERATORS.md), [errors](docs/ERRORS.md), [concurrency](docs/CONCURRENCY.md),
  [arrays and slices](docs/ARRAYS.md), [ranges](docs/RANGES.md), [compile-time evaluation](docs/COMPTIME.md),
  [FFI](docs/FFI.md), [packages](docs/PACKAGES.md).
- Since 3.1.0 the optimizing IR is the default build route (`--direct` selects the faster-to-compile emitter); see the [release notes](CHANGELOG.md) and the historical
  [3.0 migration record](docs/MIGRATION-3.0.md).
- Without the release toolchain: [what works, what does not, and the binary seed](docs/TOOLCHAIN_FREE.md).
- Tools: [language server](docs/LSP.md) and [VS Code extension](editors/vscode/README.md), [self-hosting](docs/SELFHOST.md),
  [running the test suite](docs/TESTING.md), [performance](docs/PERF.md).
- [Roadmap](docs/ROADMAP.md): state today, the 4.0 list and the long-term milestones.
  [Migrating to 4.0](docs/MIGRATION-4.0.md). [Glossary](docs/GLOSSARY.md), [friction log](docs/FRICTION.md).

## Examples and tests

`examples/` has numbered positive programs (the module example starts at `examples/12_modules/main.yx`), files
prefixed with `e` that must fail to compile, and `examples/real/` with larger programs (calculator, key-value CLI,
HTTP server and client, JSON, a mini-make, a small interpreter). `tests/` holds the golden-tested programs and the
scripts that `tests/run_all.sh` runs; see [docs/TESTING.md](docs/TESTING.md).
Frameworks written in Yerux live in their own repositories: [Yoke](https://github.com/yerux-lang/yoke) (micro web), [Yawl](https://github.com/yerux-lang/yawl) (typed router), [Yurt](https://github.com/yerux-lang/yurt) (batteries included), [Yarrow](https://github.com/yerux-lang/yarrow) (reactive web UI) and [Yonder](https://github.com/yerux-lang/yonder) (widgets).

## Contributing

The 1.0 surface is frozen: [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) says which items are Stable and how
they may change. [CONTRIBUTING.md](CONTRIBUTING.md) covers building from source, running a subset of the suite
(`tests/run_all.sh PATTERN`, `tests/doctests.sh`, `tests/fmt.sh`), adding a test with golden outputs, and which
platforms are actually tested. Bugs and feature requests have issue templates; a minimal program that
reproduces the problem is the most useful thing you can paste.

## License

Yerux is licensed under either of [Apache License, Version 2.0](LICENSE-APACHE) or [MIT license](LICENSE-MIT), at
your option. Copyright (c) 2026 Yervix Dev.
