# 1. Installing, `yerux new`, your first program

Yerux is a compiled language. The compiler is written in Yerux and writes native executables by itself: no external
toolchain. Install a release, or build the compiler from the signed seed pinned in the repository (see
[using Yerux without extra build tools](../TOOLCHAIN_FREE.md)).

```sh
curl -fsSL https://raw.githubusercontent.com/yerux-lang/yerux/main/install.sh | sh   # into ~/.local/bin
export PATH="$HOME/.local/bin:$PATH"                                                  # if it is not there yet
yerux --version                  # prints the version of the release you installed
yerux doctor                     # what this installation can do
```

The installer needs `curl`, `ssh-keygen`, `tar`, `sha256sum` and `python3`; the compiler itself calls only a few
coreutils (`mkdir`, `mktemp`, `mv`, `rm`, `cp`, `uname`, `env`, `realpath`, `timeout`) and `git` for Git dependencies. `sh install.sh --prefix DIR`
installs elsewhere. To build the compiler from a checkout instead:

```sh
git clone https://github.com/yerux-lang/yerux && cd yerux
bash tools/native_from_seed.sh target/selfhost-native      # downloads and verifies the signed seed, produces yerux-self
ln -sf yerux-self target/selfhost-native/yerux            # a release install has this link already
export PATH="$PWD/target/selfhost-native:$PATH"
```

`yerux doctor` prints the version and binary path, the host programs the compiler uses and whether `wine` is available
(to run Windows programs); it compiles and runs a small program and exits with 1 when that fails.

The compiler writes x86-64 and AArch64 Linux executables, and `--target aarch64` and `--target windows` select the cross
targets documented in [BACKEND.md](../../BACKEND.md) and [WINDOWS.md](../WINDOWS.md).

## A single file

```yerux
fn main() {
  print("Hello, Yerux!")
}
```

```output
Hello, Yerux!
```

Save it as `hello.yx` and:

```sh
yerux run hello.yx               # compile and run
yerux build hello.yx -o hello    # leave an executable behind
yerux check hello.yx             # type- and ownership-check only
```

`yerux check` is the command you will use most: it reports every error without generating anything.

## A project

```sh
yerux new greeter                # creates greeter/yerux.toml and greeter/src/main.yx
cd greeter
yerux run                        # build and run src/main.yx
yerux build                      # writes target/greeter
yerux test                       # runs the test blocks of tests/*.yx
```

`yerux.toml` names the package and lists dependencies (chapter 13):

```toml
[package]
name = "greeter"
version = "0.1.0"

[dependencies]
```

## What the compiler tells you

Errors name the line, show the source and usually say how to fix it:

```yerux error=does not exist
fn main() {
  print(missing)
}
```

The same errors are shown in your editor by `yerux lsp` (chapter 16).

Next: [values and types](02-values-and-types.md).
