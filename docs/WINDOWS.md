# Windows target (x86-64, PE32+)

`yerux build prog.yx --target windows [-o prog.exe] [--no-opt]` writes a console
`.exe` with no linker, no libc and no native runtime. `--target windows` implies `--native`; the default output
name gets `.exe`. `yerux run ... --target windows` runs the result through `wine` when it is not on Windows.
The 3.1.0 driver uses the optimizing IR pipeline by default; `--native` remains accepted as a compatibility flag.

The IR -> x86-64 code generator is the same as on Linux (`src/x64.rs`). Only the OS boundary is
abstracted by `x64::Os::{Linux, Windows}`. The compiler checks reachable code for PE support,
so a module import can include platform-specific functions that the program never calls.

## No console window: `--detached-console`

`yerux build app.yx --target windows --detached-console` is for a program that opens windows of its own.

**It has an effect only on Windows 11 24H2 and Windows Server 2025 or newer.** Windows 10, Windows 11 before 24H2 and
Server 2022 ignore it: the program runs, and its console window appears as without the option.

Where it has an effect:

- Started from Explorer, a shortcut or Win+R, the program gets no console. What it writes to standard output and
  error, panic messages included, is then seen nowhere: send what matters to a file.
- Started from a terminal, it uses that terminal's console as ever.
- A console program it starts while it has no console gets a visible console window of its own. Start it with
  `command.new_session()` ([STDLIB_PROCESS](STDLIB_PROCESS.md)) to keep it hidden.

The option embeds an application manifest with `consoleAllocationPolicy` set to `detached`; the executable keeps the
console subsystem.

## Install from a release

Releases after 3.10.0 publish `yerux-self-VERSION-windows-x86_64.zip` and its `.sha256`: `yerux.exe`, the compiler
stages and `runtime/`, to be extracted to a directory of your choice and put on `PATH`
([the commands](../README.md#install-and-run)). There is no installer and no update command; to update, extract the new
archive and change `PATH`. Git dependencies need Git for Windows.

Before it is attached to a release, the archive is checked against its SHA-256, extracted on a `windows-2022` runner
into a path with a space and an accent, used from `PATH` (`--version`, `doctor`, `new`, `run`) with nothing else but
Windows on it, rebuilt twice by itself with identical results, and put through `tests/windows_selfhost.py` and
`tests/win_smoke.sh`. It has not been tested on Windows 10 or 11. The programs are not signed, and how SmartScreen or
antivirus software treats them has not been tested.

## What is generated

| Part | Content |
|---|---|
| Headers | DOS header + "cannot be run in DOS mode" stub, PE signature, COFF header (AMD64, `EXECUTABLE_IMAGE`, `LARGE_ADDRESS_AWARE`), PE32+ optional header, 16 data directories (import table, exception table, base relocations, IAT), subsystem console, 6.0 versions |
| `.text` | code (R+X) |
| `.rdata` | string/text constants (R) |
| `.data` | heap state: free lists and debug counters, zero-filled (R+W) |
| `.idata` | import directory, ILT, IAT, hint/name table for `KERNEL32.dll` (R+W) |
| `.pdata` | one `RUNTIME_FUNCTION` per generated function, sorted (R); exception directory |
| `.xdata` | `UNWIND_INFO` records (R) |
| `.reloc` | empty base relocation directory (R, discardable): the image is position independent |

Preferred image base `0x140000000` (ASLR may load it elsewhere), section alignment 0x1000, file alignment 0x200, timestamp 0 (reproducible output),
checksum 0, stack 8 MiB reserve and one page committed (the stack grows through the guard page).

Imports from `KERNEL32.dll` include `GetStdHandle`, `ReadFile`, `WriteFile`, `GetLastError`,
`ExitProcess`, `GetCurrentProcessId`, `VirtualAlloc`, `VirtualFree`, and `SetConsoleOutputCP`
(the startup code requests UTF-8 output).

## Runtime (replaces the raw Linux syscalls)

* Startup and the runtime stubs call Windows APIs using the Microsoft x64 convention: arguments in rcx, rdx, r8, r9, 32 bytes of shadow space, and rsp realigned to 16
  (`and rsp,-16`) *inside the stub*, because the Yerux calling convention (arguments on the stack) does not keep
  rsp aligned at runtime call sites. Non-volatile rbx, rsi, rdi, rbp are untouched. The program's own functions
  keep the internal Yerux convention; only the OS boundary uses Win64.
* Console I/O uses `GetStdHandle(-10 - fd)` with `ReadFile` for stdin and `WriteFile` for stdout
  and stderr. The stubs return the transfer count and translate common errors into the codes
  expected by `std.io`. A closed input pipe returns EOF. This covers line and byte reads,
  prompts, raw standard output, and explicit process exit.
* Fatal panics print the message and, when available, the source position to stderr before calling
  `ExitProcess(101)`. A scoped worker can recover from a panic, drop its live values and return the
  failure to its joiner. Windows threads use `CreateThread` and `WaitForSingleObject`, a nonvolatile
  register for runtime TLS and `WaitOnAddress` / `WakeByAddress*` for contended locks. The internal wake
  primitive returns zero because Win32 provides no wake count.
* File operations include basic directory creation and removal, existence checks, working-directory
  changes and path or handle metadata. `current_dir` converts the Win32 UTF-16 path to UTF-8. For
  metadata, sizes and modification times come from the file handle. Permissions are synthesized from
  the file kind and read-only attribute. A no-follow metadata query treats reparse points as symlink-like.
  Directory iteration converts UTF-16 names and preserves the enumeration cursor on the handle.
  Regular files support seeking, truncation that preserves the file offset, and flushing.
* `std.net` supports IPv4 and IPv6 TCP clients and listeners, local and peer addresses, and the standard
  accept, connect, read and write timeouts. PE programs that use sockets load Winsock from the Windows
  system directory at startup. The runtime translates socket handles, address families and common
  Winsock errors to the ABI used by `std.net`.
* Allocator: the same size-class free lists + 1 MiB arenas as on Linux, with `mmap` replaced by
  `VirtualAlloc(NULL, n, MEM_COMMIT|MEM_RESERVE, PAGE_READWRITE)` (NULL -> "out of memory" panic) and `munmap` by
  `VirtualFree(p, 0, MEM_RELEASE)` for large blocks.
* `--native-debug-alloc` is not available: the driver accepts it for Linux x86-64 only.

## The test suite on Windows

`python tests/windows_suite.py BUNDLE` runs, natively on Windows with the Windows build of the compiler, every program
of `tests/run_all.sh` against the same goldens (every `e####` must say what its golden says) and its auxiliary scripts
under Git Bash. The CI job `windows-suite` runs it on `windows-2022` for every push to `main`. It needs Git for Windows
and Python.

[`tests/windows.skip`](../tests/windows.skip) lists each program and script that is not expected to pass there, with its
reason: POSIX programs and paths (`/bin/sh`, `/dev/fd`), raw Linux system calls, DWARF, the AArch64 and macOS backends
(not in the Windows build), `--native-debug-alloc`, and drivers that need `fork`, `setsid` or `prctl`. A listed program
still runs and one that passes fails the suite. Listed scripts are not run.

Some listed programs show differences of the Windows `std` that are not forced by Windows and are open:

| Call | Linux | Windows |
|---|---|---|
| reading a directory as a file | `IsDirectory` | `other` |
| creating a file over a directory | `IsDirectory` | `PermissionDenied` |
| `create_dir_all` over a file | `NotDirectory` | `NotFound` |
| a program that cannot be started, in the message | `spawn '..'` | `run '..'` |
| `read_link` on a file or a missing name | `InvalidInput`, `NotFound` | `other` |

## Corpus on Windows Server 2022

`python3 tests/windows_vm_corpus.py` uses the Windows selfhost bundle to build the top-level `tests/*.yx` that have
both `.out` and `.code` goldens and runs the PE binaries on Windows Server 2022 x86-64
(build 20348) in QEMU. It compares redirected stdout byte for byte, the exit status,
and stderr for tests with a `.stderr` golden. It feeds the same `.stdin` and `.args`
fixtures as the Linux suite. The driver lists the 12 excluded POSIX-specific goldens
and counts compiler rejections among the eligible tests (402 at the first two rows, 417 in the third).

| Windows Server 2022 run | PE binaries built | Stdout and exit code match | All available goldens match |
|---|---:|---:|---:|
| Before console runtime changes (`b92021b`) | 337 | 337/402 | 239/402 |
| With console I/O and panic source locations (`a05427a`) | 353 | 353/402 | 353/402 |
| With clocks, sleep, arguments, environment and file handles (`5f976aa`) | 377 | 377/417 | 377/417 |

In the baseline, 98 panics matched stdout and exit status but lacked the source
location in the stderr golden. After the change, every built program matched all
its goldens. The 49 compiler rejections of the first two rows were reduced to 40 (of 417 eligible) by mapping more Linux
system calls onto Win32 imports: `clock_gettime` (`QueryPerformanceCounter` for the monotonic clock,
`GetSystemTimePreciseAsFileTime` for the wall clock), `nanosleep` (`Sleep`, rounded up to milliseconds), process
arguments (`GetCommandLineW` converted to UTF-8 and split on blanks outside double quotes; backslash escapes are not
interpreted) and environment (`GetEnvironmentStringsA`), both laid out like the Linux initial stack so `std.env`
is unchanged, and `open`/`close`/`unlink`/`rename` (`CreateFileA`, `CloseHandle`, `DeleteFileA`,
`MoveFileExA`; the handle is the descriptor, `read`/`write` accept it; `/tmp/...` paths resolve to `C:\tmp`, which
the corpus job creates). The 40 rejections in that historical run group by the first reported unsupported feature.

| Feature | Rejections |
|---|---:|
| Threads, channels, locks and atomics (need `CreateThread`, TLS and a futex replacement) | 23 |
| Extern native (need DLL imports and a Win64 call shim) | 6 |
| Sockets | 4 |
| `getcwd` and directory iteration | 4 |
| `statx` | 2 |
| Raw Linux memory syscalls | 1 |

The driver boots `~/vm-windows/run-vm.sh` and uses `host.py` and the guest agent.
It runs sequential jobs of 32 programs by default. Use `--batch-size` to set
the number of programs per job. On hosts with limited memory, configure QEMU
with `-m 2560 -smp 2` and share the Linux suite's lock:

```sh
flock /tmp/yerux-run_all.lock python3 tests/windows_vm_corpus.py
```

With this VM configuration, all 353 built programs matched their goldens
again across 12 sequential jobs, and all 377 built programs of the 417 eligible tests matched in the last VM run.

If the agent was configured only for the first logon, run the following in a guest
PowerShell after sign-in while the driver waits. The driver submits
`Stop-Computer -Force` and waits for QEMU to exit, including on job failure.

```powershell
Invoke-Expression (Invoke-RestMethod 'http://10.0.2.2:8000/agent.ps1')
```

## Run of 2026-12-27: what differs from Linux

Both halves ran on Windows Server 2022 (build 20348) in QEMU: the PE binaries, cross-built by the Linux compiler, and
the Windows build of the compiler itself.

```sh
bash tools/build_windows_selfhost.sh target/yerux-windows-x64
python3 tests/windows_vm_corpus.py --cross target/selfhost-native/yerux-self     # or --wine with the bundle
python3 tests/windows_vm_host.py target/yerux-windows-x64
```

| | Result |
|---|---|
| Runtime goldens built | 677 of 682 eligible (21 POSIX goldens are not eligible) |
| Built programs that match their goldens | 675 of 677 |
| `check` on every `e####` program, inside Windows | 650 of 651 give the golden text |
| `new`, `build`, `run`, `test`, `fmt`, `lint`, `check`, `doc` inside Windows | all succeed |

Fixed by this run: the compiler on Windows named files by their full path (`C://Users/..`) in diagnostics and panic
positions; a relative name now stays as typed, as on Linux. `pub fn id` of `std.process` is listed in the same place
on both systems.

**Rejected when building** (the program uses something only Linux has):

| Programs | First diagnostic | Why it stays |
|---|---|---|
| `conc_ffi_libc`, `ffi_errno_threads` | foreign symbol `close` | they call the Linux C interface by name to test it |
| `ffi_library` | foreign symbol `crc32` | explicit `link` of a Linux system library; the PE backend has no import of arbitrary DLLs |
| `native_linux_memory` | raw system call 9 (`mmap`) | tests Linux memory mapping |
| `net_timeouts` | raw system call 271 (`ppoll`) | uses raw Linux calls to inspect the socket queue |

**Built, different result:**

| Program | Why |
|---|---|
| `net_queue_timeout` | Winsock takes a whole blocking `send` into its own buffers even with a small `SO_SNDBUF`, so the write does not time out while the peer reads nothing |
| `std_time_zone` | `std.time` reads the IANA zone files of `/usr/share/zoneinfo`; Windows ships none |
| `e1303_process_private_helper` | the Windows `std.process` has no private `child_fail`, so the program is refused as "no item" instead of "private" |

**Not eligible** (POSIX by design): `env_basic`, `env_process`, `fs_basic`, `fs_buffered`, `fs_handles`, `fs_links`,
`io_basic`, `hostile_process`, `process_basic`, `process_leaks`, `process_pipes`, `process_timeout` (paths, permissions,
signals, `/proc`); `conf_drop_user_fd`, `fs_autoclose`, `net_drop`, `hostile_read_unbounded` (`/dev/fd`,
`/dev/zero`); `process_portable`, `process_portable_pipes`, `process_timeout_output`, `std_extra_fs`,
`std_process_edges` (`/bin/sh`, `/bin/echo`).

Not covered by these runs: the Linux-only scripts of `tests/run_all.sh` (shell, ELF tools), the examples (they are
cross-built by `windows_pe_audit.py`, all of them build, but not run here) and Windows versions other than Server 2022.

## Run of 2026-12-24

Cross-built by the Linux compiler and run on Windows Server 2022 (build 20348): 658 of 662 eligible programs build and
645 match their goldens (before this change: 655 of 659 and 637). The four refused ones use `close` from `libc.so.6`
(two), `mmap` and `ppoll`. See [COMPATIBILITY.md](COMPATIBILITY.md#34-windows-x86-64-what-runs) for what differs.

If the guest agent does not start by itself, run the command below by hand, as described for the first logon.

## Current cross-build audit and Wine verification

`python3 tests/windows_pe_audit.py` uses the Windows selfhost bundle to build the runtime goldens in `tests/` and the standalone programs
under `examples/`. Intentional compile-error examples and modules without `main` are excluded. See [bundle setup](WINDOWS_SELFHOST.md#pruebas-con-el-bundle-de-windows). The historical
[audit snapshot](windows-pe-rejections.tsv) records each rejected source and its exact first diagnostic.
At `094f8d4`, 31 of 528 programs were rejected. Handle-relative filesystem support reduced
that to 27 and added the `pe_remove_tree` fixture. The latest comparison holds that corpus
fixed and measures the Windows native runtime changes.

| Same corpus before and after | With recursive tree removal | With Universal CRT calls |
|---|---:|---:|
| Test goldens rejected | 22/459 | 19/459 |
| Example entry points rejected | 5/70 | 5/70 |
| Total rejected | **27/529** | **24/529** |

The new `pe_ffi` golden also builds, giving **506/530 builds** in the updated corpus.
A program can use several unsupported features. The table counts only its first diagnostic.

| First compiler rejection | Before | After |
|---|---:|---:|
| Process handling (`wait4`) | 12 | 12 |
| Extern native | 6 | 3 |
| POSIX symbolic link creation (`symlink`) | 3 | 3 |
| POSIX permissions (`chmod`) | 3 | 3 |
| POSIX link reading (`readlink`) | 1 | 1 |
| Raw poll (`ppoll`) | 1 | 1 |
| Raw Linux memory mapping (`mmap`) | 1 | 1 |

The PE backend resolves reachable `strlen`, `memset`, `strtod`, and `snprintf` calls from the
system Universal CRT. Calls use the Win64 ABI, including floating-point varargs and stack
arguments. Wine 10.0 matched the native goldens for `ffi_text_contract`, `ptr_construct`, `ptr_rw`,
and `pe_ffi` with and without optimization. Windows CI requires the new `pe_ffi` fixture.
Explicit `link` libraries and other native symbols still receive a compile-time diagnostic.

The Windows CI smoke suite requires `pe_remove_tree` and runs the `minidb` CLI through compaction
and readback. `minidb` closes the log before replacing it and reopens it on demand. Under Wine
10.0, both regressions matched native, and recursive removal preserved the targets of host Unix
symlinks. The four newly buildable `fs_*` goldens all completed recursive cleanup under Wine.
Their full output still differs over Linux `/proc/self/fd` counts, directory sizes and error codes
for read-only or write-only handles and file/directory mismatches. The Windows Server figures
above are from an earlier native Windows run.

## Other verification

1. **Wine 9.0** (`apt install wine64`; the binary is `/usr/lib/wine/wine64`): `tests/wine_all.sh` builds every
   native-supported program in `examples/` and `tests/` with `--target windows`, runs it under wine and compares
   stdout and exit code with the same goldens as the Linux backends; also panic stderr + exit 101 and
   `--native-debug-alloc` (`live: 0`). Result: 40 pass, 0 fail, 7 skipped (programs the native backend does not
   support yet). A 50000-deep recursion and non-ASCII text were also checked by hand.
2. **`tests/pe_check.py`** (needs `pip install pefile capstone unicorn`):
   * structure with pefile (alignment, section order and permissions, entry point, import table, IAT directory, file size);
   * capstone linear disassembly of `.text` (no invalid opcodes, branch targets on instruction boundaries, rip-relative
     targets inside the image, every indirect call goes through an IAT slot);
   * emulation of the real `.exe` in Unicorn with a mini PE loader (W^X enforced) and kernel32 hooks that **enforce
     Win64**: rsp = 8 mod 16 at every API entry, volatile registers and the shadow space are overwritten on return,
     argument checks for `WriteFile` / `VirtualAlloc` / `VirtualFree`, no double release.
     Output and exit code are compared with the goldens; `--fuzz N` adds random programs compared with the Linux
     native build (stdout, stderr, exit code). Result: 38 goldens + 150 fuzz programs + debug-alloc pass, 0 fail
     (`02_fast`, a 100M-iteration loop, exceeds the instruction limit and is skipped there; it passes under wine).
   * Mutation check: removing the realignment from the stubs makes it fail with a message naming the API.
3. `llvm-objdump -x` and pefile parse the file without complaints.

* Earlier loader and unwind smoke on Windows Server 2022 (build 20348) in a QEMU VM, driven by `tests/windows_vm_smoke.sh`
  (`~/vm-windows/run-vm.sh` boots it, `host.py` and the guest's `agent.ps1` pass jobs). Measured there with
  `tests/windows_vm_smoke.ps1`: 5 programs (`01_lists`, fib, sort, textops, hashmap) print exactly the expected
  output with exit code 0; every image has the ASLR flags; the loader relocated the image to `0x7FF6E88D0000` (it
  asks for `0x140000000`; Windows picks the bias once per boot, so one boot gives one base); and for every function of
  the 6 images `RtlLookupFunctionEntry` finds its entry and `RtlVirtualUnwind`, started after the prologue on a
  synthetic frame, returns the planted caller rip/rsp/rbp. Result: 0 failures. Not tested on other Windows versions.
* Other Windows versions: wine implements kernel32 but is not the Windows loader. Things only real Windows
  checks include: Windows Defender / SmartScreen reaction to an unsigned hand-made PE, the strictness of the loader
  on header fields, and behaviour under exploit protection.
* **ASLR and unwind information (done).** The image sets `DYNAMIC_BASE | HIGH_ENTROPY_VA | NX_COMPAT`. The code holds
  no absolute address: the heap state (`.data`), text literals, vtables and the IAT are reached with
  `lea r, [rip+disp]` / rip-relative operands, so the base relocation directory (`.reloc`) is present but empty (one
  block header) and the loader can rebase the image anywhere without patching code. `.pdata` has one
  `RUNTIME_FUNCTION` per generated function and `.xdata` the `UNWIND_INFO` (shared between functions with the same
  frame): a framed function (`push rbp; mov rbp, rsp; sub rsp, N`) has the codes ALLOC (small, or large with a 16- or
  32-bit size), SET_FPREG (rbp) and PUSH_NONVOL (rbp); a frameless one has none. Limits: the callee-saved registers
  the prologue stores with `mov` are not described (an unwinder recovers rip, rsp and rbp exactly, not rbx/r12-r15 of
  the caller); the runtime helpers (allocator, API stubs, panic routines) have no entry and are treated as leaf
  code; epilogues (`leave; ret`) are not in the unwinder's recognised epilogue forms, so an asynchronous unwind landing
  exactly there is wrong; shrink-wrapping is off on Windows (code before the prologue would be described by the
  prologue's unwind codes). Programs do not use SEH: panics still end the process.
  Verification uses `tests/pe_layout.sh` in `run_all.sh` and the Windows VM smoke test.
* The stack reserves 8 MiB, like the Linux main stack (`tests/pe_stack.yx`). Recursion past it, on the main thread or in a
  spawned one, ends in `panic: stack overflow` (exit 101): a vectored exception handler reports
  `STATUS_STACK_OVERFLOW`, and each thread keeps 64 KiB of its stack for it (`SetThreadStackGuarantee`).
* `flock` is `LockFileEx` on the handle: shared, exclusive and non-blocking requests work; a second lock on the same
  handle does not convert the first. `fsync` of a directory succeeds without doing anything.
* `std.io` retries short standard-output writes. The built-in `print` uses a single synchronous write.
* Redirected I/O preserves bytes. Console rendering depends on the code page and font. Interactive Unicode input
  needs separate verification.
* Executables use the console subsystem and the shared x86-64 register allocator. Arbitrary native imports,
  raw Linux polling and runtime backtraces remain unavailable.
* Path-taking Win32 file calls still use the ANSI code page. Native path syntax and separator rules
  differ from the POSIX `std.path` conventions. Recursive tree removal uses handle-relative NT
  opens and deletion on filesystems that support `FileDispositionInformationEx`. It opens directory
  reparse points without traversing them. Under Wine, it rejects a host Unix symlink when the resolved
  handle name differs from the requested entry. Wine's host pathname resolution is outside the
  Windows reparse-point guarantees. Replacing an open destination via `fs.rename` can fail under
  Win32 sharing rules. Windows ACLs, POSIX link creation, full POSIX mode changes, and Linux
  `/proc/self/exe` semantics are outside the filesystem subset.
* `aarch64` Windows and 32-bit x86 are out of scope.


## Running the compiler on Windows (host support)

The `windows-selfhost-bundle` and `windows-selfhost` CI jobs build the compiler for Windows from the Linux selfhost compiler and run it on
`windows-latest` under Git Bash (see [WINDOWS_SELFHOST.md](WINDOWS_SELFHOST.md)). The VM corpus above measures the generated PE binaries.

| Topic | Behaviour |
|---|---|
| Native backend on a Windows host | `yerux build prog.yx --native` (and `run`) produce a Windows PE `.exe` (target defaults to `windows` when the host is Windows); the default output name gets `.exe` |
| compiler | none is used: the native backend writes the PE itself (`$YERUX_CC` is gone) |
| `yerux doctor` | reports the compiler found (or MISSING and why), wine, temp dir, platform, and compiles + runs a program with the native backend; exit 1 only if that fails |
| Paths and command lines | temp files go to the system temp directory; file arguments may contain spaces and either slash; CRLF and BOM sources are accepted (checked by `tests/win_smoke.sh`) |
| Limits | the native Windows backend reports `not supported on the windows target yet` for unavailable native symbols, explicit native libraries and OS intrinsics; programs using them need Linux |

`tests/win_smoke.sh` runs against the Windows selfhost bundle on Linux with Wine and on Windows with Git Bash. It checks `--version`, `doctor`, `run` on a CRLF
source in a directory with spaces, the default output name, and native output against the
goldens for examples, `tests/fast.list` and dedicated console regressions. `--all` covers
every program with a golden.
