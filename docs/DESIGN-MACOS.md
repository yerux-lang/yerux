# macOS: feasibility and plan (experimental)

Verdict: **feasible**. Yerux already has an AArch64 code generator, and writing Mach-O files and their ad-hoc signature
needs no Apple tool. The large items are not the file format: they are replacing Linux system calls with `libSystem`
calls, position-independent code, threads, and testing without a Mac of our own. Phase 1 is implemented; macOS is not a
supported target.

State of phase 1: `yerux build --target macos-arm64` writes a Mach-O for programs that only print string literals.
Its structure and signature are checked on Linux (`tests/macho.sh`). Whether macOS accepts and runs it is decided by the
CI job `macos-arm64-run`; until that job has passed, do not say that it runs on macOS.

## Scope

* **AArch64 (Apple silicon) first.** It reuses the AArch64 generator.
* **x86-64 later or never.** It would need another Mach-O variant and test runner for machines Apple no longer sells.
* Out of scope here: windows and graphics (Objective-native runtime, Metal; see [FFI.md](FFI.md) section 4), iOS, universal
  binaries, running the compiler itself on macOS (phase 6).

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

## Phase 1, as built

`selfhost/backend/macho.yx` is a separate writer used by `a64.yx --macos`. It does not share code generation with the
Linux or Windows targets. It accepts a `main` whose IR only loads string literals and prints them; anything else is the
error `unsupported on macos-arm64`. `run`, `--debug`, `--dwarf` and `--obj` are refused with that target.

`tests/macho_check.py` parses the file independently, checks layout, load commands, imports and every signature hash, and
interprets the few instructions used, with `write` and `exit` replaced, to compare the printed bytes. That interpreter
was written from the same reading of the format as the writer: it finds coding mistakes, not wrong assumptions about
macOS. The CI job `macos-arm64-run` runs `codesign --verify --strict` and the programs on a `macos-15` runner (an arm64 machine; the account of the project cannot use `macos-14`).

## Plan

| Phase | Content | Done when |
|---|---|---|
| 1 | writer, signature, literal printing | the CI job runs the programs (pending) |
| 2 | position-independent mode of the AArch64 generator, imports for any `libSystem` function, heap, integers, panics | the language tests that need no files or threads pass on the runner |
| 3 | `fs`, `io`, `env`, `time`, `process` over `libSystem` | their tests pass on the runner |
| 4 | threads, locks, channels | concurrency tests pass, repeated runs |
| 5 | `net`, `extern` and `link`, SQLite | their tests pass |
| 6 | the compiler itself as a macOS binary, installer, release archive; DWARF/dSYM | it rebuilds itself on the runner |

Phase 2 is the decisive one and the largest change to shared code. It must keep the Linux and Windows output identical
byte for byte; compare the binaries of the benchmarks before and after.

## Risks

* **No Mac here.** Every macOS behaviour is learnt from a CI run; debugging a killed binary that way is slow.
* **Unverified assumptions.** The signature, the minimal set of load commands and the bind opcodes follow the public
  format descriptions; only the runner confirms them.
* **Apple changes.** Loader and signature rules have become stricter over the years without much notice.
* **Runner cost and availability.** macOS minutes are dearer than Linux ones on private repositories, and runner images
  are retired.
* **Maintenance.** A third system layer for the standard library: every new function needs it, or an explicit
  "not on macOS".
