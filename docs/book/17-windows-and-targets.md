# 17. Windows and other targets

The same Yerux source can be compiled for three targets with the native backend:

| Target | Command | Output |
|---|---|---|
| Linux x86-64 (default) | `yerux build prog.yx` | ELF executable through the optimizing IR pipeline |
| Windows x86-64 | `yerux build prog.yx --target windows` | console PE32+ `prog.exe`, no linker, no native runtime, Win32 APIs (plus Winsock for `std.net`) |
| Linux AArch64 | `yerux build prog.yx --target aarch64` | ELF for arm64 |

`--target windows` and `--target aarch64` cross-compile from a supported host; a plain `yerux build` builds for the host. On Linux, `yerux run prog.yx --target windows` runs the `.exe` through `wine` when it is installed.

## What the cross targets cover

The Windows output uses the same code generator as Linux; the operating-system boundary maps console I/O, files,
directories, clocks, environment, Winsock TCP and threads (`CreateThread`, `WaitOnAddress`) onto Win32 APIs, and
emits `.pdata`/`.xdata` unwind records and ASLR `.reloc` data. Panics print `panic: <message>` and exit with 101,
and `--native-debug-alloc` works. It was verified under Wine and on Windows Server 2022 in QEMU (377/417 corpus
tests matching every golden; see [WINDOWS.md](../WINDOWS.md) for the full list and remaining gaps). On AArch64,
`std.io`, `std.fs`, `std.env`, `std.process`, `std.net`, threads and `extern "C"` are all supported (433/433
tests under QEMU in [BACKEND.md](../BACKEND.md)).

Features not yet mapped on Windows PE (`std.process`, `std.fs.symlink`, `std.fs.set_permissions`, `std.env.current_exe`,
raw Linux memory syscalls, and `extern "C"`) are rejected **at compile time**, with a message naming the feature:

```sh
$ yerux build examples/23_directory_inventory.yx --target windows
error: native backend: raw system call 88 (used by function 'std__fs__symlink') is not supported on the windows target yet (available on x86-64 Linux)
```

Pure computation, `String`, `List`, `Map`, closures, generics, traits, `print`, files, sockets and threads work on
both cross targets. Optimization behavior is described in [the CLI reference](../CLI.md#build): the IR pipeline is
the default, while `--direct` opts into the AST emitter on Linux x86-64.

## The compiler itself on Windows

The compiler is written in Yerux and runs natively on Windows x86-64 (see [WINDOWS_SELFHOST.md](../WINDOWS_SELFHOST.md)):
`build` and `run` produce `.exe` files without any compiler, linker or MinGW. `yerux doctor` shows what was found.

```sh
yerux doctor                     # compiles and runs a small program with the native backend
bash tests/win_smoke.sh          # CRLF sources, paths with spaces, every example through the native backend
```

Next: back to the [index](README.md).
