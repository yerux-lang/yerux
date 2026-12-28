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
directories, clocks, environment, child processes (`CreateProcessW`), Winsock TCP and threads (`CreateThread`,
`WaitOnAddress`) onto Win32 APIs, and emits `.pdata`/`.xdata` unwind records and ASLR `.reloc` data. Panics print
`panic: <message>` and exit with 101; `--native-debug-alloc` is for Linux x86-64 only. It was verified under Wine and on Windows
Server 2022 in QEMU; the 2026-12-27 run built 677 of 682 eligible runtime goldens and matched 675 (see
[WINDOWS.md](../WINDOWS.md) for the full list and remaining gaps). On AArch64, `std.io`, `std.fs`, `std.env`,
`std.process`, `std.net`, threads and `extern "C"` are all supported (433/433 tests under QEMU in
[BACKEND.md](../BACKEND.md)).

Programs that use raw Linux kernel interfaces (`mmap`, `ppoll`, raw `__syscall`), foreign symbols from Linux
libraries or explicit `link` libraries are rejected **at compile time**, with a diagnostic naming the feature; see
[WINDOWS.md](../WINDOWS.md) and [COMPATIBILITY.md](../COMPATIBILITY.md#34-windows-x86-64-what-runs) for the
supported subset and platform differences.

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
