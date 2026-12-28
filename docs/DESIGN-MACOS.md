# macOS: feasibility and plan (experimental)

Verdict: **feasible**. Yerux already has an AArch64 code generator, and writing Mach-O files and their ad-hoc signature
needs no Apple tool. The large items are not the file format: they are replacing Linux system calls with `libSystem`
calls, position-independent code, threads, and testing without a Mac of our own. Phases 1 and 2 are implemented; macOS
is not a supported target. Phases 3 to 5 are in, apart from what the plan below lists.

State: `yerux build --target macos-arm64` builds the programs of the language and of its library on a `macos-15` arm64
runner: every program of the `tests/macos*.list` tables passed `codesign --verify --strict` and gave the output, exit
code and stderr of `tests/expected` (threads 20 times each; sockets and processes 3 times; stack overflow and
`current_exe` 5 times). Anything not in those lists has not been run on macOS.

## Scope

* **AArch64 (Apple silicon) first.** It reuses the AArch64 generator.
* **x86-64 (Intel)** as a second target, for Intel Macs and macOS virtual machines on x86-64: see
  [the section below](#x86-64-target-macos-x86_64).
* Out of scope here: windows and graphics (Objective-native runtime, Metal; see [FFI.md](FFI.md) section 4), iOS, universal
  binaries. An installer and release archive of the compiler for macOS are phase 6.

## The file

| Part | Content |
|---|---|
| Header | `mach_header_64`, `CPU_TYPE_ARM64`, `MH_EXECUTE`, flags `NOUNDEFS`, `DYLDLINK`, `TWOLEVEL`, `PIE` |
| `__PAGEZERO` | the first 4 GiB, no access |
| `__TEXT` (r-x) | header, load commands, `__const`, `__text`; later `__stubs`, unwind data |
| `__DATA` (rw) | `__got`; later `__data`, `__bss` (and `__DATA_CONST` for the parts that become read-only) |
| `__LINKEDIT` (r) | bind opcodes, symbols, indirect symbols, names, and last the code signature |
| Load commands | `LC_SEGMENT_64`, `LC_DYLD_INFO_ONLY`, `LC_SYMTAB`, `LC_DYSYMTAB`, `LC_LOAD_DYLINKER` (`/usr/lib/dyld`), `LC_UUID`, `LC_BUILD_VERSION` (macOS 11.0), `LC_MAIN`, `LC_LOAD_DYLIB` (`/usr/lib/libSystem.B.dylib`), `LC_CODE_SIGNATURE` |

Segments are aligned to 16 KiB pages. `LC_MAIN` gives the file offset of `main`, which dyld calls. There are no static
executables and no stable system call numbers: everything goes through `libSystem`.

**Imports.** dyld fills the `__got` slots before `main`, from the bind opcodes (library ordinal, symbol name, segment and
offset). Code loads the pointer with `adrp` + `ldr` and calls it. Newer linkers use chained fixups
(`LC_DYLD_CHAINED_FIXUPS`); the opcodes are simpler and still accepted, and chained fixups can replace them in the writer
if a release of macOS stops doing so.

**Signature.** An arm64 binary without a signature is killed by the kernel. An ad-hoc signature is enough to run a file
on the machine: a superblob with one CodeDirectory (version `0x20400`, flags ad-hoc and linker-signed) holding the
SHA-256 of every 4 KiB block of the file up to the signature. No certificate is involved. A file downloaded with a
browser is also quarantined: distributing programs to other people without warnings needs a paid Developer ID and
notarisation, which the compiler cannot do by itself.

## Runtime and standard library

| Area | Today (Linux AArch64) | macOS |
|---|---|---|
| Addresses | absolute (`movz`/`movk`) code, data and globals | position independent: `adrp`/`add`; a prerequisite for everything else |
| Errors | system calls return `-errno` | `libSystem` returns -1 and sets `errno` (`__error`); numbers differ |
| Variadic calls | not an issue | `open`, `fcntl`, `ioctl` take their variable arguments on the stack |
| ABI | AAPCS64 | Apple's variant: `x18` is reserved, stack arguments are packed; audit the generator and `extern` calls |
| Heap | `mmap` system calls | `mmap` (different flag values), 16 KiB pages |
| Threads, locks | `clone`, futex | `pthread_create`/`join`, `pthread` mutex and condition variables (the futex-like `__ulock` calls are private) |
| Events | `poll` | `poll` exists and is enough for today's library; `kqueue` only for a future scalable event loop (there is no epoll in the library today) |
| Processes | `fork`, `execve`, `wait4` | `posix_spawn`, `waitpid` |
| Own executable | `/proc/self/exe` | `_NSGetExecutablePath` |
| Random | `getrandom` | `getentropy` or `arc4random_buf` |
| Files | `openat` family, `getdents64`, Linux `stat` layout | `open` family, `opendir`/`readdir`, different `stat`, `dirent` and flag values |
| Sockets | Linux constants | `sockaddr` has a length byte; `SOL_SOCKET` and option numbers differ |
| Time zones | `/usr/share/zoneinfo` (TZif) | the same path, a link into `/var/db/timezone`; check `std.time` on the runner |
| `extern` libraries (`std.sql`, `link`) | ELF sonames | dylib install names (`/usr/lib/libsqlite3.dylib`) |

The standard library issues Linux system calls with x86-64 numbers that the AArch64 generator translates (`fs`, `process`,
`io` and `net` hold most of them). For macOS those modules need their own files over `extern` functions of `libSystem`,
as `std/windows/process.yx` does for Windows, or a runtime layer that keeps the Linux meaning of each call. Separate files
are preferred: translating structures and constants inside the emitter is hard to test.

## Phases 1 and 2, as built

`a64.yx --macos` emits the same instructions as for Linux and differs in a few places, so the Linux and Windows output is
unchanged:

* **Addresses.** Code, constants and the data segment are reached with `adrp`/`add`. `__DATA` holds a page of import
  slots and then the zero-filled data the emitter keeps at a fixed address on Linux.
* **System calls.** Every `svc` becomes a branch to a stub and a layer in `selfhost/backend/macho.yx` that keeps the
  registers a Linux system call keeps, calls `libSystem`, translates flag values and `errno`, passes variadic arguments
  on the stack and fills the few `statx` fields the library reads. A system call the layer does not have is a compile
  error (`unsupported: on macOS: system call N`, with the x86-64 number).
* **Start.** `main` rebuilds on the stack the argument and environment block the library reads.
* **Panics.** As the x86-64 build reports them: index and length, and the caller's position for panics raised inside the
  library.

**Threads** (`spawn`, `parallel for`, thread pools, channels, locks, `std.recover`) are `pthread_create`/`join` with
8 MiB stacks. The library sleeps on futex words; macOS has no public futex before 14.4, so a word waits on one of 64
pairs of a `pthread` mutex and condition variable, chosen by its address, and a wake-up is a broadcast. A stack overflow
is reported as on Linux, `panic: stack overflow` and exit code 101: `SIGSEGV` and `SIGBUS` are handled on a signal stack
of each thread, and a fault next to the stack pointer is an overflow; any other gets the default action back.

**Sockets** (`std.net`, and `std.http`, `std.websocket` over it) are the `libSystem` socket calls with `poll`; `kqueue`
is not needed by a blocking library. The layer rewrites what differs: the address layout and the IPv6 family number, the
socket option numbers, `errno`, `SO_NOSIGPIPE` instead of the send flag, and the timeouts of `accept` and `connect`,
for which it waits with `poll` itself instead of relying on the socket options. A listener holds fewer waiting
connections than on Linux (`kern.ipc.somaxconn`, 128 by default).

**Processes** (`std.process`) are `fork`, `execve`, `wait4`, `pipe`, `dup2` and `kill` of `libSystem`: the library
starts a program from a forked child, which `posix_spawn` would replace only with a second copy of the module. Signal
numbers are those of macOS: 9 and 15 agree with Linux, others (`SIGUSR1`, `SIGSTOP`, ...) do not. A pipe gets
close-on-exec just after it is made, not at once as on Linux.

**`extern` and `link`.** dyld binds each function before `main`, as the Linux loader does, so `dlopen` and `dlsym` are not
used: a `link` library becomes an `LC_LOAD_DYLIB`, and the function is looked up in all of them (flat namespace). A
Linux soname names the macOS library of the same name (`libz.so.1` is `/usr/lib/libz.dylib`); those of the system (`libc.so.6`, `libm.so.6`)
are `libSystem`. A name that only Linux has (`__errno_location`) stops the program at load time. Arguments follow Apple's
variant of the ABI: what comes after the fixed parameters of a variadic function goes on the stack. More than 8 fixed
integer or 8 fixed `Float` parameters are a compile error.

**`std.sql` and `fsync`.** `fsync` alone leaves data in the drive's cache on macOS, so every `fsync` of the library asks
for `F_FULLFSYNC` and falls back to `fsync` where the file system refuses it; `flock` is that of `libSystem`. The
`std.sql` tests pass on the runner; no power cut has been tried.

**`current_exe`** is `_NSGetExecutablePath` resolved with `realpath`.

`--debug` adds the names of the functions to the symbol table (`nm` and a debugger show them); there is no DWARF.
Refused with an error: `--dwarf` and `--obj` with this target, and `run` anywhere but on macOS.

**The compiler on macOS.** The Linux compiler builds `yerux-self` and its stages with `--target macos-arm64`; with the
runtime directory beside them they are an installation that runs on Apple Silicon. There the driver recognizes its host
(a file only macOS has), so `build`, `run`, `test` and `bench` target macOS without `--target`; it publishes outputs
with a rename, not GNU `mv -T`, and limits the time of a test itself, as macOS has no `timeout`. The stages recurse over
their input, so their images ask for a main thread stack of 256 MiB (`LC_MAIN`). The job `macos-arm64-selfhost`
(tests/macos_selfhost.sh) builds and runs the programs of tests/ with that compiler and compares them with
tests/expected, compares the diagnostics of the `e*` programs with those of the Linux compiler, and runs `new`, `check`,
`build`, `run`, `test` and `fmt` on a new project. tests/macos_selfhost.skip lists the programs that assume Linux.
The compiler has not been asked to rebuild itself there, and `lsp` and remote Git dependencies have not been tried.

**Archive and installer.** `tools/build_release_macos.sh` packs `yerux-self-VERSION-macos-arm64.tar.gz` on Linux, and
`install.sh` installs it on Apple Silicon, from the unpacked archive or by downloading it (it verifies the SHA-256 and
removes the quarantine attribute; the programs are signed ad hoc, not notarized). The release workflow builds and tries
the archive in `macos-build` and `macos-smoke`, and `macos-release` attaches it and its `.sha256` to the release once
the Linux assets are published ([RELEASING](RELEASING.md#macos-arm64-archive-experimental)).

**Checks.** `tests/macho_check.py` verifies layout, load commands, imports and every signature hash. With
`qemu-aarch64`, `tests/macho_run.py` moves the segments into a Linux executable whose stand-ins for `libSystem` follow
this document's reading of macOS (and overwrite the registers a call may change), and `tests/macos_table.py` runs the
table there. That finds mistakes in the emitted code, not wrong assumptions about macOS: only the job
`macos-arm64-run` does, which verifies each signature with `codesign` and runs the table (`tests/macos_run.sh`).

## x86-64 (`--target macos-x86_64`)

`yerux build --target macos-x86_64` uses the x86-64 generator (`x64.yx --macos`), on any host. State: the programs of
the `tests/macos*.list` tables are built on Linux and run on a `macos-15-intel` runner (the CI jobs `macos-x64-build`
and `macos-x64-run`), with the same expected results as on Apple silicon.

* **The file** is loaded at fixed addresses, those of the Linux image (no PIE, `__PAGEZERO` of 4 MiB), so the code is
  the one the generator emits for Linux. `LC_MAIN`, imports bound by dyld and an ad-hoc signature, as on arm64.
* **System calls.** Each `syscall` is a call into a layer that keeps the same registers and calls `libSystem`. Its
  source is `selfhost/backend/macho_x64.s`; `scripts/gen_macos_x64.py` assembles it into
  `selfhost/backend/macho_x64_layer.yx`, which is committed, so building Yerux needs no assembler. CI checks that the
  two agree. Where `libSystem` has two versions of a function, the 64-bit inode one is bound (`fstatat$INODE64`).
* **Threads** are `pthread_create`/`join` with 8 MiB stacks; `r15` points at the runtime's cells of the thread (the
  thread register belongs to the library). Futex words, stack overflow, sockets and processes are as described above
  for arm64.
* **Not yet:** the compiler itself as an Intel Mac binary (so no `run`, `build` or `test` there), a release archive
  and installer, and `--dwarf` / `--obj`. Apple no longer sells Intel Macs and the hosted Intel runners will be
  retired; the target lasts as long as there is something to test it on.

## Plan

| Phase | Content | Done when |
|---|---|---|
| 1 | writer, signature, literal printing | done: passed on a `macos-15` runner |
| 2 | position-independent mode of the AArch64 generator, system calls over `libSystem`, heap, values, panics, arguments, environment, files, clock | done: the 596 programs of `tests/macos.list` passed on a `macos-15` runner |
| 3 | directory listing, processes, the rest of `fs`, `std.env.current_exe` | done: `tests/macos_process.list`, `tests/macos_runtime.list` |
| 4 | threads, locks, channels | done: `tests/macos_threads.list` passed 20 times each on a `macos-15` runner |
| 5 | `net`, `extern` and `link`, `std.sql` | done: `tests/macos_net.list`, `tests/macos_ffi.list`, `tests/macos_sql.list` |
| 6 | the compiler itself as a macOS binary, installer, release archive; DWARF/dSYM | it rebuilds itself on the runner (today: the compiler runs there; archive attached to releases; no DWARF) |

Changes to the shared generator must keep the Linux and Windows output identical byte for byte; compare the binaries
before and after.

## Risks

* **No Mac here.** Every macOS behaviour is learnt from a CI run; debugging a killed binary that way is slow.
* **Unverified assumptions.** The signature, the minimal set of load commands and the bind opcodes follow the public
  format descriptions; only the runner confirms them.
* **A private entry point.** Directory listing calls `__getdirentries64`, which `libSystem` exports but Apple does not
  document; `readdir` would replace it if it goes.
* **Apple changes.** Loader and signature rules have become stricter over the years without much notice.
* **Runner cost and availability.** macOS minutes are dearer than Linux ones on private repositories, and runner images
  are retired.
* **Maintenance.** A third system layer for the standard library: every new function needs it, or an explicit
  "not on macOS".
