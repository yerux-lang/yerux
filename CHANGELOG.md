# Changelog

Compiler versions match `VERSION` and the release tag. The language roadmap is in `docs/ROADMAP.md`.

## Unreleased

- `List<UInt8>.push_raw(from, count)` (experimental, `unsafe`) appends `count` bytes read from a `Ptr<UInt8>`: the
  room is made once and there is no check or call per byte. Copying 19 MB this way took 17 ms instead of 87 ms in a
  WebAssembly module under Node, and 14 ms instead of 28 ms on Linux x86-64.

## 3.18.0

- On Windows, a timeout of `std.net` (`accept`, `read`, `connect`) no longer ends before the time asked for. Windows
  ends a wait on a tick of its clock, up to 15.6 ms early; the wait now asks for a tick more, so it may last that much
  longer.
- **WebAssembly** (experimental): `yerux build --target wasm32-web` writes a module that `tools/wasm/yerux.mjs` runs
  in Node or a page. The language and its collections work with one thread; `extern` functions are imports the host
  gives and `extern "C" fn` are what it calls. Files, sockets, processes, threads, `std.recover` and variadic `extern`
  are refused when the module is built ([DESIGN-IOS-WEB](docs/DESIGN-IOS-WEB.md)). Not on the Windows build of the
  compiler.
- The release archives carry that loader, and installing puts it in `DIR/lib/yerux-self/wasm/yerux.mjs`
  (`~/.local/lib/yerux-self/wasm/yerux.mjs` by default); in the Windows zip it is `wasm\yerux.mjs`.
- `yerux new` pins Yonder v1.17.0.

## 3.17.1

- `String.from(if c { "a" } else { "b" })` no longer crashes when `c`, an `else if` or a statement of a branch uses a
  String of its own, as a literal given to a `view String` parameter: it was lowered as a Text, and the program ended
  with a segmentation fault.

## 3.17.0

- **Android** (experimental): `yerux build --target android-arm64` writes the shared library of an application. It
  exports `ANativeActivity_onCreate`, which runs `main` on a thread of its own; `extern` functions are imports of the
  library, threads and callbacks work, and `android_create` is where a program sets the callbacks of its activity. What
  it prints goes to `logcat`, and a panic closes the application once. `tools/android_apk.sh` packages it
  ([DESIGN-ANDROID](docs/DESIGN-ANDROID.md)).
- `std.callback`: `lend` gives a callback a closure for the time of a call the program makes, so that it can work on the
  variables around the call.
- **Callbacks** (experimental): `extern "C" fn` with a body is a function a library can call, on Linux x86-64 and
  AArch64, macOS, Windows x86-64 and Android; its name, under `unsafe`, is the address to hand over. It runs on the calling thread, on
  a worker or on a thread the library started, and `Shared<T>` reaches it as a pointer with `into_raw`, `from_raw` and
  `release_raw` ([DESIGN-CALLBACKS](docs/DESIGN-CALLBACKS.md)).
- An `extern` function can name the symbol it calls, `fn send(to: Ptr<UInt8>) = "objc_msgSend"`, so one symbol of a
  library can be declared with more than one signature ([FFI](docs/FFI.md) section 6.2).
- An `extern` function declared `= *` calls the address given as its first parameter, as tables of function pointers
  ask; Linux, macOS, Windows and Android ([FFI](docs/FFI.md)).
- A `const` can be a fixed-size array (`const T: [Int; 3] = [1, 2, 3]`, `[v; N]`, nested arrays) of integers,
  `Bool`, `Char` or `Text`. The checker accepted them and using one stopped the compiler with
  `lower: unsupported`. A const of another aggregate (tuple, struct, enum, `[String; N]`) is now an error where it
  is declared, and so is writing to a const or lending it as `mut` (assigning to a number const crashed the
  compiler).
- Static `--target aarch64` executables have a section table. Without one the loader that runs arm64 programs on x86-64
  Android refused them (`unsupported e_shentsize`).

## 3.16.0

- `yerux build --target windows --detached-console`, for programs that open windows of their own: started from
  Explorer, a shortcut or Win+R, no console window is made for them; started from a terminal, they use it as ever.
  **Only Windows 11 24H2 and Windows Server 2025 or newer do this.** Windows 10, earlier Windows 11 and Server 2022
  ignore it and show the console as before ([WINDOWS](docs/WINDOWS.md#no-console-window---detached-console)).
- `Sender<T>.bounded(0)` panics (`channel capacity cannot be zero`). It made a channel without any limit, so `send`
  never waited; a program that wants that channel says `Sender<T>.unbounded()`. There is no channel that hands a value
  straight to a receiver.
- `std.process`: `command.new_session()` starts a program in a session of its own (on Windows without a console) that
  is still a `Child` to wait for, `command.set_umask(mask)` sets its file mode creation mask, and
  `send_signal(pid, n)` signals any process by its number, or with 0 asks whether it is there
  ([STDLIB_PROCESS](docs/STDLIB_PROCESS.md)).
- `yerux test` and `yerux bench` report a file that does not compile once, with its cause, instead of once for each of
  its blocks; an error inside one test still fails that test alone. With no room left in `TMPDIR` they say so and stop.
- A panic recovered inside a branch of an `if` or `match` used as a value (`let x = match ..`, `return if ..`, an
  argument) no longer releases the value being chosen before it exists; the program could end with a segmentation
  fault instead of getting the panic.
- `yerux new` pins the current framework releases: Yoke, Yawl and Yurt v1.9.0, Yarrow v1.10.0, Yonder v1.15.0.

## 3.15.0

- `std.process`: a child's streams can be files (`set_stdin_file`, `set_stdout_file`, `set_stderr_file`,
  `append_stdout_file`, `append_stderr_file`) on a `Child` that can be waited for, and `child.detach()` lets a `Child`
  be dropped without waiting for it ([STDLIB_PROCESS](docs/STDLIB_PROCESS.md)).
- `std.toml` edits documents: `set_string`, `set_int`, `set_bool`, `set_array`, `remove`, keeping comments and layout.
- One import per system: `foo.linux.yx`, `foo.windows.yx` or `foo.macos.yx` beside `foo.yx` is what `import foo` reads
  when building for that system ([PACKAGES](docs/PACKAGES.md)).
- A `link "name.dll"` in an imported module no longer keeps a Linux or macOS program from starting when nothing calls
  the DLL.
- `check` reports a function of a type that does not exist, or that the type does not have (`Channel<T>.new(1)`,
  `Point.new()`, `Array.nothing()`), with its place; it was accepted and the build failed with `lower: unsupported: a value of type ?`.
- `yerux new` pins the current framework releases: Yoke, Yawl, Yurt and Yarrow v1.6.0, Yonder v1.13.0.
- [CONCURRENCY](docs/CONCURRENCY.md) no longer describes `Channel<T>` or `try_recv`, which do not exist.

## 3.14.0

- **`std.process.start_detached(command, log)`** starts a program that stays running after this one ends, in a session
  of its own (on Windows, with a console that is not shown), with its output written to `log`; it returns the process
  id. Linux, Windows and macOS.
- **Orderly shutdown on SIGINT and SIGTERM.** `stop.on_signals()` makes a `server.Stop` also stop on Ctrl-C or
  `kill`: `server.serve` (and `std.https`) answers the requests under way and returns; a second signal ends the
  program. Other programs use the new module `std.signal` (`catch_termination`, `received`, `wait`, `release`).
  Linux x86-64 and AArch64; on Windows and macOS both calls answer an error
  ([STDLIB_SIGNAL](docs/STDLIB_SIGNAL.md)).
- `std.process`: a child starts with SIGINT and SIGTERM unblocked, so it does not inherit the signals its parent
  holds.
- `yerux new` pins the current framework releases: Yoke, Yawl, Yurt and Yarrow v1.4.0, Yonder v1.8.0.

## 3.13.0

- `check` rejects a number method that does not exist, such as `to_u8` (the name is `to_uint8`). Any name starting
  like a real one (`to_`, `wrapping_`, `is_`, ...) was accepted and then failed to build.
- **Experimental: `yerux build --target macos-x86_64`,** executables for Intel Macs, built on any host: files,
  processes, threads, sockets, `extern`, `link` and `std.sql`, as on `macos-arm64`. The compiler itself does not run
  on an Intel Mac yet ([DESIGN-MACOS](docs/DESIGN-MACOS.md)).
- Fixed a leak: when a later element, field or argument left early (`?`, `return`, `break`, `continue`), what had
  been built before it was not released (array literals with `?`, and any literal or call with the other exits).
- `check` now rejects, with help, list methods that `build` could not compile: `copy()` on elements that own memory
  (use `clone()`), `contains` and `index_of` without `Equal`, and `clone()` of a list of functions.
- `std.http.server`: large request bodies can go to a file instead of memory, `cfg.spool_bodies(dir, over)`, with
  `server.body_file(req)` and `server.body_size(req)`. The limit of the whole body is still `max_body`; files have
  random names and are removed when the request ends. Off by default; not in `serve_tls`.
- Windows: `extern` functions of the system DLLs, `link "user32.dll"` and an `extern "C"` block. They are looked up in
  System32 when the program starts, only those a reachable function calls ([docs/FFI.md](docs/FFI.md#windows-system-dlls)).
- `std.net` Unix-domain sockets work on Windows too, over the `AF_UNIX` of Winsock (Windows 10 1803, Server 2019 or
  newer). Before, `unix_listen` and `unix_connect` returned an unsupported error there.

## 3.12.0

## 3.12.0

- `sqlite.Database` and `sqlite.Statement` may move between threads, for example in `Shared<Locked<sqlite.Database>>`,
  so one connection serves every worker. Before, they were refused as not thread-transferable.
- `std.tls` and `std.https`, stricter and bounded. A certificate is no longer accepted by its common name: the name
  must be among its alternative names. `tls.write` and a server's response are bounded as a whole by the write
  timeout, not per socket write. Fixed: a request sent ahead on a kept connection got an immediate 408; a 10 MiB body
  was refused; headers over 64 KiB could pass; a host such as `[::1]x` verified only the address; a failed send inside
  `tls.read` left the connection usable; huge timeouts or `queue` broke the server; a replaced worker that could not
  load the certificate refused everything in silence. The client refuses an answer with both `Content-Length` and
  `Transfer-Encoding` or with invalid headers, and limits interim answers and trailers. `https.serve` needs
  `read_timeout_ms` of at least 1.

- On Windows, UDP and DNS are not there yet: `udp_bind` returns an error that says so.
- **`check` now rejects** what did not build: `unwrap()` and `expect()` on a `Result` whose error does not implement
  `Show`, and `"{x}"` of an `enum` without it.
- `std.net` now has owned UDP sockets with bounded reads/writes, sender addresses, exclusive local binds, and `Result` errors. `resolve` and
  `resolve_timeout` query A and AAAA records through the first `/etc/resolv.conf` nameserver; `resolve_at` accepts an
  explicit resolver address for local or private-network use. Sockets are close-on-exec so child processes do not
  retain listeners or connections. See [NET.md](docs/NET.md#stdnet).
- `std.net` adds filesystem Unix-domain stream sockets on Linux and macOS with close-on-exec descriptors. Windows
  returns an explicit unsupported `IoError`. `unix_wait_readable` tells whether there is something to read within a
  time; see [NET.md](docs/NET.md#unix-domain-sockets).
- CI runs the test suite natively on Windows (`tests/windows_suite.py`, job `windows-suite`); what Windows leaves out is
  listed with its reason in `tests/windows.skip`.
- Windows: an absolute path is printed as `C:/..`, not `C://..`; `fmt`, `test` and `doc` name the files of a directory
  without a leading `./`, as on Linux.
- Windows: the compiler has the 256 MiB of stack it has on Linux; `check` of a program within the limit of 10 000
  links in a chain (`a && b && ..`) stopped with `stack overflow`.
- docs/WINDOWS.md said `--native-debug-alloc` works with `--target windows`; the compiler refuses it.
- `yerux new --template` pins Yoke, Yawl, Yurt and Yarrow `v1.3.0`, which need Yerux 3.11.0: streams of Yoke and Yawl
  carry the security headers, and Yurt and Yarrow can keep their data with `std.sqlite`.

## 3.11.0

- New `std.sqlite` (experimental): SQLite databases through the system's SQLite 3 library, linked only by programs
  that import it. Parameters are always bound, one call runs one statement, connections and statements close when
  dropped and errors are `Result`. Not available on Windows, where `build` says so. `std.sql` is unchanged.
- Releases publish a Windows x86-64 archive, `yerux-self-VERSION-windows-x86_64.zip`, with its SHA-256. It is installed
  by hand (no installer), tested on Windows Server 2022, and Windows support stays Experimental
  ([docs/WINDOWS.md](docs/WINDOWS.md#install-from-a-release)).

- `std.http.server`: a streaming answer takes extra header fields, `out.add_header(name, value)` before `start` or
  `out.start_with(status, content_type, headers)`. Names and values that would split the answer are refused. `start`
  is unchanged.

- `comptime` with sized or unsigned integers is checked in the arithmetic of its type: `comptime (200u8 + 100u8)` is an
  error in `check`.
- `yerux new --template` pins Yoke and Yawl `v1.2.1`, which fix streaming and websocket routes that skipped security
  checks in 1.2.0, and Yonder `v1.3.0`. A project on Yoke or Yawl 1.2.0 should move its tag.

- A `const` that leaves the range of its type is now an error in `check`, for every width, signed or not, and every
  operation. Before, `const D: UInt8 = 200u8 + 100u8` built and printed 300. Valid `UInt64` constants near the top of
  the range no longer stop the compiler, and `const D: Int = -M` of the smallest `Int` is an error instead of a
  compiler panic.

- `derive Clone` takes tuple fields, and a generic type nested in itself (`W<W<Int>>`) has the `show` of its generic
  `impl`; both were rejected.

- `T.name(..)` on a type parameter calls a method without `self` of one of its bounds. Before, `check` typed it as
  unknown, accepting even methods that do not exist, and `build` stopped with `lower: unsupported`.

- More programs that `check` accepted and `build` rejected now build: a generic `impl<T> Trait for W<T>` used as a
  `dyn Trait`, a `const` written with a suffixed literal (`200u8`) and derived variants of more than ten values.
  `assert_eq` of a `Text` and a `String` no longer fails at run time for equal contents.

- Now an error in `check` (before, in `build`): `==` and `!=` on functions, also inside a container; `Equal`, `Ordered`
  and `Show` of a function or a `dyn` value, as a bound, a derive or in a string; `Show` of a pointer; and a guard on a
  `match` that takes a temporary owning memory.

- A type parameter may be spelled like a type: `fn same<T: Equal>` or `enum G<T>` next to a `struct T`, or a parameter
  called `Int`. Inside its declaration the name is the parameter. Before, `check` or `build` took it for the type and
  rejected the program (`type T has no method 'clone'`, `cannot use `==` on values of type T`).

- `derive Equal, Show, Clone` works over `Box<..>` and `Option<Box<..>>` fields, as trees use them: a `Box<T>` compares
  and prints as the value it holds (`==`, `!=`, `eq`, `show`, interpolation). Before, those passed `check` and `build`
  stopped with `lower: unsupported`. A field or payload without the trait is now an error in `check`, and so are
  `derive Hash` and `derive Ordered`, which never generated anything.

## 3.10.0

- The compiler no longer overflows its stack on a type that holds a `Shared` or a `JoinHandle` of itself
  (`struct S { x: Shared<S> }`). A generic type used inside itself with ever-larger arguments
  (`struct G<T> { next: Box<G<List<T>>> }`), which made `build` run forever, is now an error.

- The descriptor and process fields of `fs.File`, `net.TcpStream`, `net.TcpListener`, `process.Fd` and
  `process.Child` (`fd`, `pid`, `waited`) are private to their modules, and those structs cannot be built or derived
  outside: writing one would close, use or wait for another's. Read the number with `raw_fd()` (new on the two socket
  types) or `id()`. A program that wrote `file.fd` or `net.TcpListener { fd: -1 }` no longer compiles.

- Memory safety: the runtime types of the prelude (`JoinHandle`, `Shared`, `Atomic`, `Locked`, `LockGuard`, `Mutex`,
  `RwLock`, `ThreadPool`, the channel types) have private fields: safe code could overwrite a thread word, a callback
  address or a reference count, build a `LockGuard` for any address, or derive `Clone` for a pool, and crash. Also
  `Box<T>.from_runtime_word` and the builtins that give or take addresses (`__parallel_call`, `__box_address`,
  `__thread_pack`, `__locked_unbox`, `__thread_pool_worker`, ..) need `unsafe`, called or taken as a value. A program
  that read one of those fields (`pool.worker_count`) no longer compiles.

- Memory safety: three ways safe code could reach the library's internals are now compile errors. A function named
  `std__x` is no longer trusted to use raw intrinsics; a private function of a std module cannot be called by its
  linked name (`std__module__function`); and the prelude helpers that take raw addresses (`__parallel_lane`,
  `__parallel_caught`, `__channel_signal`, `__rw_sleep`, `__rw_read_unlock`, `ThreadPool.run_round`) need `unsafe`.
  The fields of a std struct that owns a raw pointer are private to its module.

- `std.tls` and `std.https` (experimental, Linux x86-64): TLS client and HTTPS server over the system's OpenSSL 3.
  Certificate and name verification are always on. Only programs that import them depend on the library.
- Windows: diagnostics and panic positions name a relative file as it was typed, not by its full `C:/..` path.

## 3.9.0

- `yerux new --template` pins the v1.2.0 releases of Yoke, Yawl, Yurt, Yarrow and Yonder.
- macOS (experimental): releases carry `yerux-self-VERSION-macos-arm64.tar.gz` and its `.sha256`, attached after the
  Linux assets once a macOS runner has installed and used the archive, so `install.sh` works on Apple Silicon.
- Tests: five more programs run on macOS too (`fs_links`, `hostile_fs`, `std_extra_fs`, `net_backlog`,
  `net_timeouts`), and a macOS version of the per-thread `errno` check of `conc_ffi_libc`. Only that one and
  `native_linux_memory` (`mremap`) stay out of the macOS suite.
- Fixed a memory error: a recursive type that holds `Shared` handles to itself inside a container (`enum L
  { Group(List<Shared<L>>) }`, the same through a struct field, `Option`, `Map`, `Box` or a second type) freed every
  cell it reached without looking at its count, so a value with another owner was released twice (segmentation
  fault). Each handle now removes one owner. A long chain of `Shared` cells is released with one level of native
  stack per cell (SPEC.md: "Box and recursive types").
- Packages: a missing or private item of an imported module names the file that was loaded (a test finds its
  neighbours before `src/`), and lists the public items that file has instead of always saying it has none.

## 3.8.0

- macOS: a program whose only thread waits for itself reports the deadlock even when it has a function, never reached,
  that would start a thread (it hung, unlike on Linux).
- `build` rejects a program with the same diagnostics as `check`. It built `Box<dyn Drop>`, stopped in `lower`
  ("unsupported: the method show of Q") where a type without `Show` is interpolated inside generic code, did not
  report a missing `fn main()` next to other errors, and added errors from generated code and repeated trait names.
- Diagnostics: an or-pattern whose alternatives bind different names is drawn at its first alternative and says
  which names differ; a generic variant that cannot be inferred (`Ok(0)`, `Err(..)`) is underlined whole, not at its
  argument; an error on an interpolated literal underlines the literal; a rejected program no longer ends with a
  `yerux-self: parsing <file>: exit code 1` line.
- Tests: `run_all.sh` compares the text of every `e####` diagnostic (it only checked the rejection), and rebuilds, or
  refuses to use, a `target/selfhost-native` older than the compiler sources.
- `check` refuses `x[from..to]` on what is not an array, a `List` or a slice (a `String`, a `Text`, a number, a
  struct): `print(s[0..1])` passed `check` and the build stopped in `lower` ("a generic instantiation with ?"). For a
  `String`, `s.slice(from, to)` gives the bytes as a new one.
- `check` refuses to take a field that owns memory out of a temporary value (`let b = c.get().body`,
  `make().inner.tag`, `make().pair.0`, `(if a { x() } else { y() }).items`), with file, line and help. Only a
  direct call was refused before: with a method or another expression as the base the build stopped in `lower`
  ("a field String of a temporary that owns memory"), and nested fields, tuple elements and `if` / `match` values
  were accepted and freed the same memory twice. Reading or lending such a field works as before.
- Linux AArch64 and macOS: a chain of up to 10 000 links compiles, as on x86-64 (9 000 `&&` or `else if` ended the
  compiler without a diagnostic); beyond that the same message with its line appears everywhere.
- Linux AArch64: panics carry the same message and position as on x86-64 (index and length, the `at` line), a program
  whose only thread waits for itself reports the deadlock, and runaway recursion ends with `panic: stack overflow`
  (exit 101) instead of a segmentation fault. The checks themselves are unchanged.
- `tools/native_from_seed.sh` builds the native compiler on Linux AArch64 (it needs `qemu-user-static` to run the
  x86-64 seed), and CI runs the whole suite there (job `full-arm`). What differs from x86-64 is listed in
  [docs/KNOWN-ISSUES.md](docs/KNOWN-ISSUES.md).

## 3.7.0

- `?` inside a closure turns a `Bool`, number, `Char` or other `Show` error into the closure's `String` error, as in a
  function, instead of failing with `lower: unsupported: conversion from .. to String`.
- `std.http.server`: a connection still waiting for a worker when the server is stopped is answered if its request
  has arrived, instead of being closed unread (one brief look, 100 ms, for one that has sent nothing).
- `?` works in a closure whose return type is neither written nor expected, when its `return`s give it; when they do
  not, `check` now says so with the line instead of `lower: unsupported: a value of type ?`.
- Fixed: the GitHub Actions workflow of `yerux new --template` installed Yerux 2.1.2; it now installs the version of the
  compiler that writes it, and the README names it.
- The framework templates of `yerux new` pin Yoke, Yawl, Yurt, Yarrow and Yonder `v1.1.0`.
- Fixed: `yerux new NAME --template KIND` with a name without a directory part failed with `create directory: empty
  path`, for every template.
- Experimental: the compiler itself runs on macOS on Apple Silicon (`check`, `build`, `run`, `test`), built from Linux
  with `--target macos-arm64` (job macos-arm64-selfhost).
- Experimental: a macOS arm64 archive with `install.sh` support, built by the release workflow as a workflow artifact;
  it is not attached to releases yet.

## 3.6.0

- Experimental: `--target macos-arm64` now builds programs with threads, locks, channels and `parallel for` (tested on
  a macOS arm64 runner: tests/macos_threads.list).
- Experimental: `--target macos-arm64` now builds programs that use TCP sockets: `std.net`, `std.http`,
  `std.websocket` (tests/macos_net.list).
- Experimental: `--target macos-arm64` now builds programs that start processes with `std.process`
  (tests/macos_process.list). Signal numbers are those of macOS.
- Experimental: `--target macos-arm64` now builds `extern` functions and `link` libraries, so also `std.sql`, whose
  syncs ask for `F_FULLFSYNC` there; reports a stack overflow as Linux does; has `std.env.current_exe`; and `--debug`
  adds function names to the symbol table (tests/macos_ffi.list, macos_sql.list, macos_runtime.list).

## 3.5.0

- Fixed: hostile or oversized sources no longer crash or hang the compiler. A file that is not UTF-8 is reported with
  its line and column; `&&`/`||`, call/field/index and `else if` chains are limited to 10 000 links and tuple patterns
  to the nesting limit (they overflowed the stack or ran for minutes); thousands of repeated `import` lines no longer
  run out of memory; at most 100 errors are printed. What is still slow is listed in docs/KNOWN-ISSUES.md.
- Fixed: a character literal cut by the end of the file (`'`, `'\`) crashed the lexer; a `comptime` that runs out
  of steps and a module written as a constructor or a trait bound are now reported with file, line and column.
- Fixed: `test` or `bench` followed by something other than a string, and `derive` without `for`, printed a bare
  `SyntaxError:LINE`; every parse failure now has its file, line, column and message.
- Windows: `std.path` knows `\`, drives and shares (the new `std.path_windows`, usable on every platform).
  `fs.create_dir_all` and `fs.remove_dir_all` work with such paths, `std.caps` refuses `..\` that left its root, and
  `http.server` refuses a segment that names a drive. Linux behaves as before.
- Windows: a stack overflow, on the main thread or in a spawned one, is `panic: stack overflow` (exit 101) as on Linux
  instead of ending the process with 0xC00000FD and no message.
- Windows: `std.sql` works (non-blocking and shared `flock`, opening and `fsync` of a directory); executables reserve
  8 MiB of stack instead of 1 MiB; `std.process` passes plain arguments bare, so `cmd.exe /c` works. What runs on
  Windows is listed in docs/COMPATIBILITY.md, section 3.4.
- Experimental: `yerux build --target macos-arm64` compiles programs without threads, networking, processes or `extern`
  functions into ad-hoc signed Mach-O executables over `libSystem` (values, collections, closures, traits, panics with
  their position, arguments, environment, files and clock). What runs on an arm64 macOS runner is the table
  tests/macos.list (docs/DESIGN-MACOS.md).
- Experimental: time zones in `std.time` (`load_zone` from `/usr/share/zoneinfo`, TZif and POSIX rules, local time
  with offsets and daylight saving; docs/STDLIB_TIME.md).
- Experimental: `std.archive`, tar and ZIP with limits against hostile archives (docs/STDLIB_ARCHIVE.md), and
  `std.compress.deflate`/`inflate`.
- Language server: project-wide references and rename keep the analysis of unchanged files in memory, so later requests
  are much faster (about 4.9 s to 0.4 s on the compiler's sources, measured on one machine); results are unchanged.
  The server uses more memory, which makes some later work that starts many subprocesses slower (docs/LSP.md).

## 3.4.0

- Debugging: `--debug` and `--dwarf` on AArch64 now write function symbols, `.yx` lines and an unwind table, and
  `--debug --target windows` a COFF symbol table. Builds without these flags are unchanged. Guide:
  `docs/DEBUGGING.md`.
- `yerux run -e CODE`, experimental: run an expression or a block without a file (docs/CLI.md).
- VS Code extension 0.5.0: inlay hints, workspace symbols, and settings to turn the lint warnings and the hints off.
- Experimental, verification only: `std.hash.sha384`/`sha512`, `std.signature` (RSA PKCS#1 v1.5 and PSS, ECDSA P-256;
  Project Wycheproof vectors) and `std.x509` (a strict DER reader for one certificate; no chain validation).
- Language server, experimental ([docs/LSP.md](docs/LSP.md#project-wide-features-experimental)): references and rename
  reach the closed files of the workspace that import a declaration; definition follows the members of imported types;
  `workspace/symbol`; inlay hints with the types of `let`/`var`; quick fixes for unused imports and variables.
- Fixed: `yerux lsp` showed an internal name for the types of another module in the hover of a local.

- `std.crypto`, Experimental: HKDF-SHA-256, ChaCha20-Poly1305 and X25519, checked against the vectors of RFC 5869,
  8439 and 7748. They are the first step of `docs/DESIGN-TLS.md`; there is no TLS yet.
- `std.hash`: SHA-256 no longer uses division instructions on its words (their time could depend on the values that
  HMAC and PBKDF2 keep secret). Same results.
- Fixed: `yerux fmt` split a struct field such as `entries: Map<Int, String>` over two lines, breaking at the comma
  inside the generic arguments.
- The public API snapshot is `api/yerux3.4.txt`, and `tests/ci.sh` checks it. `scripts/gen_api.py` read a directory
  that no longer exists.

## 3.3.0

- Fixed: `build`, `run` and `test` did not apply some declaration rules that `check` applies. A `main` with a
  result type (`fn main() -> Result<Int, String>`) built into a program that crashed with a segmentation fault; a
  `main` with parameters, a struct that contains itself, `impl Copy` by hand and a trait implemented twice were
  also accepted. All are compile errors now. A program that relied on this (for example `fn main() -> Int`, whose
  value was ignored) no longer builds: keep `fn main()` and use `env.exit(n)`.

- New module `std.sql` (Experimental, Linux): an embedded SQL database in one file, written in Yerux. Tables with
  INTEGER, FLOAT, TEXT and BLOB columns, indexes and UNIQUE/PRIMARY KEY, inner and left joins, GROUP BY with
  aggregates, `?` and `:name` parameters, and transactions that are atomic under a power cut (copy-on-write pages
  and two header pages, no journal file). The file format is its own: **not compatible with SQLite**. See
  `docs/STDLIB_SQL.md`.
- Recoverable panics (experimental): `std.recover.catch(body)` returns `Err(PanicInfo)` with the message and the
  position instead of ending the process, in the main thread, in workers and around or inside `parallel for`. Live values
  are dropped, held `Locked`/`Mutex` are poisoned. The code of programs that use neither it nor `parallel for` is
  unchanged. `recover.run` is the form for a body without a value. See SPEC 4.0.
- Preparing the 4.0 freeze (documentation only). Now Stable in `docs/COMPATIBILITY.md`: threads, locks, atomics, channels
  and thread pools on Linux, `std.regex`, `std.csv`, `std.toml`, `std.compress` and `std.process` (Linux). The FFI core is
  Stable-candidate. New `docs/MIGRATION-4.0.md` (the one planned break: the values of `Int.hash()`, not implemented yet)
  and a rewritten `docs/ROADMAP.md`.
- VS Code extension 0.4.1, ready to publish; publishing steps in `docs/RELEASING.md`.
- Warnings: the new `yerux lint FILE.yx [--deny-warnings]` command, also shown by `yerux check` (`--no-warnings` hides
  them) and by the language server with severity Warning. Rules: `unused-variable`, `unused-import`,
  `unreachable-code`, `shadowing`, `unused-result`, `constant-comparison`; `// lint: allow NAME` silences one line.
  They never fail a build. See "Warnings" in `docs/CLI.md`.

## 3.2.7

- Hostile input: `process.run_timeout` drains the child's output while it waits (a child that wrote more than a pipe
  holds was always reported as timed out); `net.read_until` resumes its search instead of rescanning the buffer, and the
  HTTP client has a total time limit for reading a response; whole-file and whole-stdin reads (`io.read_file`,
  `read_all`, `read_line`, `fs` readers) fail with `InvalidData` past 256 MiB (64 MiB for `read_to_end`) instead of
  growing until memory is gone; `time.utc_from_unix` takes the extreme Unix times without an overflow panic; `fmt`
  widths and precisions are capped (`fmt.MAX_WIDTH`, 64 MiB) and panic before reserving memory; `regex` nesting deeper
  than 200 groups is a clean error, not a stack overflow. Details in `docs/ROBUSTNESS.md`.
- Clearer errors, each with a one-line fix: a `Result`/`Option` used as a struct (`o.stdout`), a struct literal with missing or repeated
  fields, `main` with parameters, a function defined twice, `S.nope()` on a struct, a string pattern against an Int, `spawn` of a value
  that cannot cross threads, `if x = 2`, a stray `}`, `comptime fn` / `comptime for`, a reserved word where a value is expected,
  an unterminated string, `0b102`, and an unexpected character such as `#`.
- README and the book: a compiler built from the seed has no `yerux` command until you link it (`ln -sf yerux-self target/selfhost-native/yerux`);
  the version in the README is the current one.

## 3.2.6

- Code layout (x86-64): the arm of a one-sided `if` that does real work (an overflow-checked negation, a call that
  grows a list) is emitted after the rest of the function, so the branch that skips it falls through instead of being
  taken. Instructions, checks, messages and panic positions are unchanged; only the order of blocks in the code
  changes (structs 275 to 239 ms). Debug builds keep the old order.

## 3.2.5

- Faster merges: a branch whose arms both store to the same list slot after the same bounds check and then advance an
  index (the merge step of a merge sort) becomes selects instead of an unpredictable branch (sort 225 to 182 ms).
  Overflow checks, the bounds check, its message and its position per arm are unchanged; floats are not converted.
  `YERUX_NO_SELECT=1` turns it off.

## 3.2.4

- Allocator: the copy of a versioned loop that runs only when the guard fails is marked cold (`Loc` with `ir.COLD`, no code) and
  counts as outside every loop, which frees a register in the inner loop of matmul (160 to 152 ms). Output, panic messages
  and panic order are unchanged.
- A failed list or array index now says which index and which length (`panic: index out of range: index 7, length 5`),
  with the same position as before. The numbers are printed by the out-of-line panic stub, so the compare and branch of
  the access are unchanged.
- A program that cannot start a thread and would sleep forever (`recv` on an empty channel whose sender it holds, `send`
  on a full bounded channel, a lock it holds) panics with `deadlock: ...` instead of hanging. Programs with `spawn` are
  not affected; limits in `docs/ROBUSTNESS.md`.

## 3.2.3

- Faster generated code: branches with small arms that cannot fail become conditional selects (`cmp` + `cmov`;
  select 46 to 23 ms); counted loops test a running sum instead of the counter, and a decremented upper bound inside
  `while lo < hi` loses its overflow check (matmul 174 to 160 ms); equal literals are defined once per function
  (structs 310 to 275 ms). Switches: `YERUX_NO_SELECT=1`, `YERUX_NO_LFTR=1`, `YERUX_NO_CONSTS=1`,
  `YERUX_NO_LIMIT_STEP=1`. Panics keep their message and position.
- Faster library: `split` and `find_from` read bytes with one captured length, ASCII `char_at` is inline, small list
  blocks start larger, `thread_pool_map` takes one lock per chunk, a short allocation path for 64-byte blocks, and heap
  blocks of threaded programs no longer share cache lines (textops 68 to 59 ms, json 9 to 6 ms,
  concurrency_alloc_pool 22 to 12 ms).
- Geometric mean over 22 benchmarks on the reference PC: 132.8 to 119.7 ms.

## 3.2.2

- Faster generated code: loops with a variable guard are unswitched and overflow checks are dropped inside guarded
  counted loops when every operand is bounded (spectral_norm 193 to 155 ms); constants and conversions of Float use
  direct instructions; spilled operands are read straight from the stack; a recursive base case no longer repeats its
  test after the prologue (fib 336 to 321 ms, structs 344 to 310 ms). Switches: `YERUX_NO_UNSWITCH=1`,
  `YERUX_NO_MAGNITUDE=1`, `YERUX_NO_GUARD_FOLD=1`. Panics keep their message and position.
- Geometric mean over 22 benchmarks on the reference PC: 138.0 to 132.8 ms.

## 3.2.1

- `std.http` rejects a malformed status line from a hostile server (`-12`, `+20`) with `InvalidData`.
- Clearer compiler errors: how to fix `expected Int but this is Text` and similar, a suggestion for a mistyped method on
  your own struct or enum, help for a missing `{` or `}`, a type error (instead of an internal one) for `unwrap()` on a
  plain value, and a pointer to `docs/STDLIB.md` for a missing `std` module.
- New hostile tests for HTTP responses, network arguments and channels. On AArch64 an endless recursion still ends in
  SIGSEGV; this limit is written in `docs/ROBUSTNESS.md`.
- Faster loops: a loop whose header only compares has its test copied to the end of the body (one jump less per
  iteration), and the product of a counter and an invariant (`i * n + j` style indices) is kept as a register that
  grows by addition. Both use only operations that cannot fail, so panics keep their position. matmul 183 to 175 ms,
  sort 239 to 224, sieve 123 to 115, textops 69 to 65, select 52 to 39. `YERUX_NO_ROTATE=1` and `YERUX_NO_REDUCE=1`
  turn them off.

## 3.2.0

- Faster code: the inliner now expands callees with branches and structs, and small recursive functions two levels
  (structs 685 to 344 ms, fib 782 to 336 ms); a new loop pass hoists invariant code, shares loads and bounds checks and
  versions counted loops (matmul 257 to 183 ms, fannkuch 329 to 274 ms, sort 273 to 238 ms). Geometric mean over 22
  benchmarks on the reference PC: 151.7 to 138.0 ms. `YERUX_NO_LOOPS=1` disables the loop pass.
- Safer: a stack overflow in a spawned thread is now `panic: stack overflow` (exit 101) on x86-64 instead of a crash;
  `std.path.relative` is correct with `..` and `.`; `String.repeat` with a huge count is a clean panic.
  The opt-in `--direct` route does not have the thread stack guard.

## 3.1.2

- Documentation, comments, tests and tools no longer refer to the retired toolchains; they describe the one compiler
  (the selfhost compiler, written in Yerux) and its two routes: the optimizing IR route (default) and `--direct`.
- `tests/ffi_native.sh` uses two prebuilt x86-64 shared libraries from `tests/fixtures/` instead of building them.
- The GitHub bug report form asks for the route (IR or direct).

## 3.1.1

- An untyped `let` whose value is inferred no longer hides a function of the same file in `name(args)` (typechecker and
  lowering fixed; rule written in `docs/SPEC.md`; test `call_global_fn_shadowed_by_variable`).
- Fuzz and robustness round: new `stdlib_fuzz_open_edges` test, corrected fuzz oracles; JSON, HTTP, parser and route fuzz clean.
- The five frameworks pass their tests and a hostile-load run (thousands of malformed and oversized requests, no crash,
  no growth in open files) with this release.
- Documentation describes the IR route as the default.

## 3.1.0

- `yerux build FILE` on Linux x86-64 goes through the optimizing IR route (`lower` -> IR passes with inlining, range
  analysis and scalar replacement -> `x64`), the route AArch64 and Windows always used. The direct emitter of
  `selfhost/native.yx` is opt-in: `yerux build --direct FILE` (it falls back to the IR route for what it cannot compile).
  `--native` is still accepted and means the default. See [docs/IR-DEFAULT.md](docs/IR-DEFAULT.md).
- Without the `lower` stage or `native-library.ast` (only the ELF stages) a build uses the direct emitter and a warning.
- `lower` keeps only the library functions the program can reach (`YERUX_NO_PRUNE=1` turns it off). A build of a small
  program takes 72-108 ms instead of 140-190 ms.
- Native code measured with a plain `yerux build` (`python3 bench/run.py --all`, 17 programs, against the saved reference
  of `bench/baseline.json`): geometric mean 0.96x.
- Leaf-function inlining, range analysis (bounds-check elimination) and SROA (`YERUX_NO_SROA=1`, `YERUX_NO_INLINE=1`,
  `YERUX_NO_RANGES=1` turn them off), faster `Map` hashing and probing, and a clean `panic: out of memory` (exit 101)
  when the heap is exhausted on x86-64 and AArch64.
- New tests: `struct_loop`, `bench_default`, `sroa_structs`, `range_ir`, `inline_ir` and an optimizer fuzzer.

## 3.0.0

Yerux has one compiler: the selfhost one, written in Yerux. The language does not change: programs written for 2.x keep
compiling. What changes is how the compiler is built, installed and tested; see
[docs/MIGRATION-3.0.md](docs/MIGRATION-3.0.md).

- The previous compiler and the previous backend were removed. `VERSION` is the only version source.
- `yerux --separate` was removed: use `yerux obj build` and `yerux build --obj`.
- The compiler is native on Linux x86-64 and AArch64 (ELF) and on Windows x86-64 (PE), built from a signed binary seed
  pinned in `selfhost/seed.pin` (`tools/native_from_seed.sh`, `tools/fetch_seed.sh`).
- `tests/ci.sh`, `scripts/release.sh` and the workflows need no external toolchain.
- The frameworks (Yoke, Yurt, Yawl, Yarrow, Yonder) were checked with the selfhost compiler.
- Fixed: a capitalized constant before a block was read as a struct literal when the file has imports; a call
  `name(args)` was taken for the call of a parameter or annotated `let` of that name even when its type cannot be
  called; keep-alive connections of `std.http.server` were closed at startup on a loaded machine.

## 2.3.0

- The Linux release ships the selfhost compiler on x86-64 and AArch64. The next signed x86-64 bootstrap seed can be
  packed from the released bundle.
- The Windows selfhost CI bundle supports manifests, locked path and Git dependencies, and `test --locked` and
  `bench --locked` without POSIX tools.
- `tests/clean_install.sh` installs the archive on a machine with an empty HOME and runs `yerux new`, `build`, `run` and
  `test`, including a program that serves and requests over `std.http`.

## 2.2.0

- `yerux fmt` writes a qualified generic call without spaces (`yawl.router<Site>()`).
- A generic function with its types named is a value: `let f = identity<Int>`.
- `clone()` on a `shared fn` value copies it.
- `std.http.server`: `remote_addr(req)` gives the client's IP.
- `yerux new NAME --template` scaffolds Yoke, Yawl, Yurt, Yarrow, Yonder, library and CLI projects.

## Earlier versions

2.1.2 and earlier are recorded in the git history of the repository.
