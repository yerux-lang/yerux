# Changelog

Compiler versions match `VERSION` and the release tag. The language roadmap is in `docs/ROADMAP.md`.

## 3.1.1

- An untyped `let` whose value is inferred no longer hides a function of the same file in `name(args)` (typechecker and
  lowering fixed; rule written in `docs/SPEC.md`; test `call_global_fn_shadowed_by_variable`). This removes the first known
  limitation of 3.1.0.
- Fuzz and robustness round: new `stdlib_fuzz_open_edges` test, corrected fuzz oracles, JSON/HTTP/parser/route fuzz clean.
- Docs describe the IR route as the default; errno with threads on AArch64 compiles, its execution still needs QEMU to verify.

## 3.1.0

- `yerux build FILE` on Linux x86-64 now goes through the optimizing IR route (`lower` -> IR passes with inlining, range
  analysis and scalar replacement -> `x64`), the route AArch64 and Windows always used. The direct AST-to-ELF emitter of
  `selfhost/native.yx` is opt-in: `yerux build --direct FILE` (it still falls back to the IR route for what it cannot
  compile). `--native` is still accepted and means the default. Why, with the measurements:
  [docs/IR-DEFAULT.md](docs/IR-DEFAULT.md). Reasons: the direct route leaked memory with Copy structs passed by value in
  loops (`bench/src/structs.yx` died with SIGSEGV), its code was 1.1x to 5.3x slower on 15 of the 17 `bench/` programs and
  its `native.yx` crashed on some programs that use the library.
- An installation without the `lower` stage or `native-library.ast` (only the ELF stages) builds with the direct emitter and a
  warning instead of failing with "install the native stages".
- `lower` no longer checks the whole of `native-library.ast` for each program: it keeps the library functions the program
  can reach (a name that is written, plus the helpers the lowerer asks for by name) and checks again against the whole
  library if the pruned one fails (`YERUX_NO_PRUNE=1` turns the pruning off). The IR is identical to the unpruned one on
  1333 programs. A build of a small program takes 72-108 ms instead of 140-190 ms (`examples/01_lists.yx`: 180 -> 82 ms).
- Native code against C, measured with a plain `yerux build` (`python3 bench/run.py --all`, ratios of the best CPU time to the
  saved C reference of `bench/baseline.json`, 17 programs): geometric mean 0.96x; between 0.49x (`alloc`, `json`) and 1.6x
  for 14 programs, 2.5x for `fib` and 3.1x for `structs`. This replaces "1.9x to 5.7x slower than C" of 3.0.0: the optimizer
  of the IR route (inlining, range analysis, SROA) landed after those notes were written.
- New tests: `struct_loop` (6.4M by-value struct calls keep the memory flat) and `bench_default` (every program of `bench/src`
  is built with a plain `yerux build`, prints the saved output and stays within 4x the memory of the reference plus 64 MB).
  `bench/run.py` builds with the default route (`--route direct` for the other one), `--all` and `--check` were added.
- Also in 3.1.0: leaf-function inlining, range analysis (bounds-check elimination) and SROA (`YERUX_NO_SROA=1`,
  `YERUX_NO_INLINE=1`, `YERUX_NO_RANGES=1` turn them off), faster `Map` hashing/probing, and a clean `panic: out of memory`
  (exit 101) when the heap is exhausted on x86-64 and AArch64.
- Known limitations: an untyped `let` still shadows a same-file function in `name(args)`; the errno fix for threaded dynamic
  programs covers x86-64 Linux only; 3.0.0 itself builds `bench/src/structs.yx` with the leaking direct emitter (fixed here).

## 3.0.0

Yerux has one compiler: the selfhost one, written in Yerux. The Rust implementation and the C backend are gone.
The language does not change: programs written for 2.x keep compiling. What changes is how the compiler is built,
installed and tested; see [docs/MIGRATION-3.0.md](docs/MIGRATION-3.0.md).

- Removed: `src/` (the Rust compiler), `Cargo.toml`, `Cargo.lock`, the C backend (`yerux build` no longer writes C or
  calls `cc`; `$YERUX_CC` and the C-only options are gone), `tests/ci_rust.sh` and the Rust CI jobs. `VERSION` is the
  only version source. The Rust sources stay reachable through the tag `rust-last`.
- `yerux --separate` was removed with the C backend: use `yerux obj build` and `yerux build --obj`.
- The compiler is native on Linux x86-64 and AArch64 (ELF) and on Windows x86-64 (PE), built from a signed binary seed
  pinned in `selfhost/seed.pin` (`tools/native_from_seed.sh`, `tools/fetch_seed.sh`). `install.sh` has no `--rust`.
- `tests/ci.sh`, `scripts/release.sh` and the workflows need no Rust, no Cargo and no C compiler.
- The frameworks (Yoke, Yurt, Yawl, Yarrow, Yonder) were checked with the selfhost compiler: their `check.sh` pass.
  Yonder's `check.sh` and CI name the compiler version they need.
- Fixed while moving the frameworks: a capitalized constant before a block (`if kind == AREA { .. } else { .. }`) was read as a
  struct literal when the file has imports; a call `name(args)` was taken for the call of a parameter or annotated `let`
  of that name even when its type cannot be called (it is now the function, as with the Rust compiler); keep-alive
  connections of `std.http.server` were closed at startup on a loaded machine. The `net_drop` test counted file descriptors
  and failed now and then; it no longer depends on the count.

Known limitations:

- Native code is 1.9x to 5.7x slower than C on the `bench/` programs: the backend has no optimizer yet (range
  analysis, inlining, scalar replacement).
- With FFI (`extern "C"`) and several threads, `errno` and `malloc` state used to be shared between the threads on
  Linux x86-64. Fixed: a Linux program linked to libc creates its threads with `pthread_create`, as on AArch64 (commit
  15ae27e8). Windows keeps `r15` as the thread register.
- A `let` without a written type that has the name of a function hides that function in a call `name(args)`; a parameter
  or `let` with a written type that is not a function does not. Only functions of the same file are considered by
  that rule, not imported ones.

## 2.3.0

- The Linux release ships the selfhost compiler on x86-64 and AArch64. The next signed x86-64 bootstrap seed can be
  packed from the released bundle without rebuilding a compiler.
- The Windows selfhost CI bundle supports manifests, locked path and Git dependencies, and `test --locked` and
  `bench --locked` without POSIX tools.
- `tests/clean_install.sh`: installs the selfhost archive with `install.sh` on a machine with an empty HOME and a PATH of
  coreutils plus shims for cargo, rustc and cc that abort, then runs `yerux new`, `build`, `run` and `test` on a hello
  project and on one that serves and requests over `std.http`. It fails if any shim is called.
- `tests/ci.sh`, `scripts/release.sh` and the GitHub workflows need no Rust and no C compiler: they build
  `target/selfhost-native/yerux-self` from the signed seed pinned in `selfhost/seed.pin` (`tools/native_from_seed.sh`,
  `tools/fetch_seed.sh`) and package the release with `tools/build_release_selfhost.sh`.

## 2.2.0

- `yerux fmt` writes a qualified generic call without spaces (`yawl.router<Site>()`; 2.1.2 wrote `yawl.router < Site > ()`). Both forms
  compile on 2.1.2 and later, but a project that runs `yerux fmt --check` in CI must reformat when it moves to 2.2.0.

- A generic function with its types named is a value: `let f = identity<Int>`, `apply(identity<Int>, x)`.
- `clone()` on a `shared fn` value copies it (it captures nothing).
- `std.http.server`: `remote_addr(req)` gives the client's IP. It travels as a header named `:remote-addr`, last in
  `req.headers`, which no client can send.
- `yerux new NAME --template` scaffolds Yoke, Yawl, Yurt, Yarrow, Yonder, library and CLI projects with tagged framework dependencies, smoke tests and CI.

## 2.1.2

Fixes a slowdown that 2.1.1 introduced in the HTTP server.

- `std.http.server`: keep-alive connections are no longer closed when a new connection arrives and a worker is free
  for it. With 16 or more busy connections this made the server about three times slower.

## 2.1.1

A panic in an HTTP handler costs one request, not the server; servers no longer stall on idle keep-alive connections.

- Fixed: when a worker thread panicked, locks taken by the destructors that ran while it unwound were left poisoned,
  so a thread that had received from a channel made the channel panic for everyone else.
- `std.http.server`: a worker whose handler panics is replaced. Before, each panic removed one worker, and two could
  end the whole process.
- `std.net.listen` queues up to 4096 pending connections instead of 128: a burst no longer waits 1 to 3 s.
- `std.http.server`: workers share one queue, and idle kept-alive connections are closed while others wait. With
  the default 4 workers, four idle connections used to stall every other client for 5 seconds.
- `docs/TLS_PLAN.md`: what TLS in the standard library needs.

## 2.1.0

WebSocket in the standard library, and servers that sleep instead of spinning.

- WebSocket (FRICTION 365): `std.websocket` (RFC 6455 server end and `ws://` client), `Handler.upgrades` and
  `upgraded` in `std.http.server`, `server.same_origin`, and `crypto.sha1`.
- The framework packages (Yoke, Yawl, Yurt, Yarrow, Yonder) moved out of this repository to `yerux-lang/<name>`.
- Channels no longer busy-wait: `recv` and a `send` on a full channel sleep until woken, `recv_timeout` and
  `select2` poll with pauses of at most 1 ms. An idle HTTP server uses almost no CPU (FRICTION 402).
- `ThreadPool`, `RwLock`, `Once`, `Barrier` and `Semaphore` sleep on a futex too. Since they are now known to wait,
  `Once.call`, `Barrier.wait` and `Semaphore.acquire` are rejected inside a lock callback.

## 2.0.0

The first release with a signed binary seed and the `YERUX_SELFHOST=1` installer; it includes everything from the 2.0.0 candidates below.

- `install.sh` with `YERUX_SELFHOST=1` installs `yerux-self` from a release's signed binary seed (published with
  every release from 2.0.0-rc3 on).
- `frameworks/yurt`: a standalone web framework with named routing, model snapshots, migrations, forms and editable admin.
- `selfhost/lower.yx` copies a by-value aggregate in the thunk of a function used as a value, like Rust.
- Fixes: a variant named after a struct of its module keeps its name in patterns; a generic function passed as an
  argument gives one error, not two; with workers, tuple literals given to `List.set` get their element type (and
  the self-hosted native stages accept the replacement); in a package, `tests/x.yx` with `import x` means `src/x.yx`.

## 2.0.0-rc3

- New logo: a raspberry shield with a black leaf-shaped Y with a keyhole, for the organization and the VS Code extension (0.4.0, new icon).

## 2.0.0-rc2

- Docs: the web guide has a section on JSON APIs with bearer tokens, with `examples/37_bearer_json_api.yx`.
- `std.json`: `get_str`/`get_int`/`get_bool`/`get_float`, `as_int`/`as_bool`/`as_float` and `record()` to write an
  object member by member. `std.http.server`: `query_pairs` (bind a query with `derive FromForm`), `bearer_token`,
  `bearer_required`, `json_error` and `Config.json_errors` (the server's own 400/408/413/431 as JSON).
- Selfhost C backend: `clone()` of a value of a type parameter no longer needs the `let` to say its type.
- A type of a module that was not imported (`io.IoError`) is named whole and the missing `import` suggested.
  `yerux build`, `run`, `check` and `c` accept their options before the file.
- `std.http.server`: `Routes<K>` (routes name your enum; 404/405 come back as the response), `Config.limit_body`
  for a body limit per route, and `test_client_with` to test with a configuration.
- `std.http.server`: `multipart` for `multipart/form-data` uploads, `static_file` (types by extension, `ETag`/`304`,
  no path escapes) and `content_type`. `examples/real/docshare` uses them instead of its own.
- `std.crypto`: `constant_time_eq`, `random_bytes`/`random_hex` from `/dev/urandom`, PBKDF2-HMAC-SHA256 password
  hashing. `std.hash` is several times faster (it uses a new internal AND instruction of both compilers).
- `examples/real/docshare`: a JSON API with bearer tokens, pages, multipart uploads and static files; what the
  library is missing for it is in `docs/FRICTION.md` (351).
- An unfinished last item in a file with `derive` is reported where it is, not at the `derive` line, and `yerux-self`
  reports an unknown lowercase type before the syntax error that follows it (friction 353).
- `yerux-self build` compiles natively every program of `tests/` and `examples/` that the Rust compiler builds:
  arrays in comparisons, `show` and `for`, `clone` of a tuple, adapters on user iterators, generic impls that read a
  type parameter's fields, and an owned assignment before `?`. A fixed array in a struct or returned by a call is now
  lent as a slice correctly (friction 350).
- `yerux-self build` lowers the math functions of Float32, UInt64 to and from the floats, `unchecked(x)` and
  or-patterns that name payloads (friction 349).
- `yerux-self build` compiles every example natively: `for` over a list that is an element (`grid.at(i)`) and
  `byte` of a temporary String are lowered (friction 348).
- `yerux-self` has `version` and `doctor`, and `test` runs without `timeout` in `PATH`. `yerux new` writes a file
  that `fmt --check` accepts (friction 347).
- `yerux-self build` compiles server programs natively: in a program with workers, any borrowed place (a field of a
  list element, nested elements, a slice) can follow an owned argument. The C backend no longer fails on a slice
  there (friction 346).
- `docs/TOOLCHAIN_FREE.md` says what works without Rust or `cc`, what does not, and how to verify a binary seed;
  stale self-hosting claims are gone from the other pages (friction 345).
- `docs/WEB_GUIDE.md` builds a web application step by step; its blocks are doc-tested (friction 344).
- `examples/real/panel/`: a web panel with sign-in, using `derive FromForm`, server sessions, middleware, typed
  tables and `sync.select`. `yerux-self` accepts `module.function<T>(..)` (friction 343).
- A statement `x.remove(..)` or `x.pop()` calling a method of the program that returns nothing compiles
  (friction 342).
- `std.sync` has `select` and `select_timeout` over a list of receivers: they sleep between polls (friction 341).
- `std.http.server` has server-side sessions: `session_store(key, session_config())` keeps the values in memory with
  idle and absolute expiry, and the cookie carries a signed id (`examples/36_server_sessions.yx`, friction 340).
- `derive FromForm for T` and `derive FromConfig for T` write `T.from_form(fields)` and
  `T.from_config(config, section, env_prefix)`, with the new helpers `validation.form_*` and `config.field_*`
  (`docs/REQUEST_BINDING.md`, friction 339).
- `selfhost/lower.yx` folds `comptime` expressions (the compile-time evaluator also takes `[v; N]` with a named `N`) and
  takes `get`, `swap`, `split_at` and `clone` of arrays and slices, and `for` over iterators whose items own memory; a
  fixed-size array parameter is lent the array.
- `tools/gen_release_key.sh`, `tools/sign_seed.sh` and `tools/verify_seed.sh` prepare a signed binary seed locally;
  `unpack-signed` now checks every step even when its function is sourced and called in a condition.
- `yerux-self` reports panic positions like `yerux` (all of them under `YERUX_LOCS`, `YERUX_BACKTRACE` or `--debug`),
  and `tests/run_all.sh` with `YERUX_BIN` builds a fresh selfhost runtime: the `--fast` run passes (friction 338).
- `selfhost/lower.yx` also takes `for` over `chunks`, `windows` and iterators, the adapters of `Iter`, arrays of owned
  elements, printing arrays and slices, calls of function values and fields, and `x as Int<..>`; a conditional `Drop`
  no longer runs when its `Copy` bound fails.
- `selfhost/lower.yx` also takes `for mut` over lists, `for` over a slice, `const` generic array lengths, constants that
  are not `Int`, tuple patterns, interpolated temporaries, `to_string()`, `assert_eq` of strings, the `Float` functions
  of the library, `todo()` and `unreachable()`.
- `yerux-self` reports panic positions like `yerux` (all of them under `YERUX_LOCS`, `YERUX_BACKTRACE` or `--debug`),
  and `tests/run_all.sh` with `YERUX_BIN` builds a fresh selfhost runtime: the `--fast` run passes (friction 338).
- `yerux-self` reports a type without `Show` inside a generic `impl` like `yerux check` instead of
  `codegen: Show for T`, and agrees on six more diagnostics (friction 337).
- `selfhost/lower.yx` (native path without Rust) also takes labelled loops, printing a `Char`, negated typed literals,
  tuple assignment, `+` on Strings, closures and match arms that give no value, and programs that declare their own
  `Box`.
- `yerux-self` accepts `to_string()` on an impl's type parameter and rejects `dyn Trait` as a generic argument outside
  `Box`, like `yerux check` (friction 336).
- `selfhost/lower.yx` (native path without Rust) takes `type` aliases, `for .. step`, `from`/`try_from` of ranges, printing
  values of a range type and generic instantiations over ranges, with the same IR as Rust.
- `match` accepts string literal patterns on a `String` or `Text` (friction 328); the checker rewrites them into `==` tests, and `selfhost/lower.yx` lowers them like Rust (native path without Rust).
- `yerux-self check` agrees on `List<..>` used as a value, `print` with two arguments and the arity of `eq`/`cmp`
  (friction 334).

- `std.json`: `get(v, key)`, `as_str(v)` and `Show` for `json.Error` (friction 327).
- Added `std.text.escape_html` for HTML text and quoted attributes, and `Receiver<T>.clone()` for shared worker queues (friction 326).
- `std.http.server.param_or(m, name, default)` returns a captured route parameter or an owned fallback string.
- `std.json.member` and `std.json.object` provide helpers for constructing JSON objects.
- Added `std.validation.Errors` for ordered field-error accumulation and conversion to `Result<T, Errors>`.
- `std.text.parse_urlencoded` parses form fields with plus/percent decoding, UTF-8 validation and duplicate-key preservation.
- `yerux-self check` accepts `List<Int>.new()` inside a generic struct literal and agrees on five more first messages
  (friction 331).

- `yerux-self check` agrees on static calls with unmet bounds, failed generic calls and negative literals past `Int`
  (friction 330).

- `std.net`: added bounded `read_exact` and delimiter-based `read_until` with buffering for over-read bytes; the HTTP router example uses `read_until`.
- `yerux-self check` agrees with `yerux check` on owned values in arithmetic and ranges, on the signature of `impl Show`
  and on `String` methods called on numbers (friction 325).

- `yerux-self check` words a literal past the end of `Int` with the range of the variable beside it, and reports a
  duplicated function together with the other errors (friction 324).

- `yerux-self check` reports a missing `main` first, counts the arguments of `to_string(x)`, treats `dyn Show` as a trait and
  builds the witness of a tuple `match` like `yerux check` (friction 322).

- `yerux-self check` types a user-defined `show` by its own signature and `-> Self` as the type of the impl (frictions
  306, 307).
- The self-hosted parser places a call on a parenthesised receiver where the receiver's expression starts, as the Rust
  one does (friction 308).
- `yerux-self` compiles an or-pattern whose alternatives move owned or borrow payloads (friction 311).
- `yerux-self check` rejects fields and unknown methods of `Box`/`List`/numbers, `Box` without a type argument, `Option`
  without `.Variant`, a float in a `const`, `==` on an unbounded type parameter and other first-message differences of the
  fuzz seed 760000; a compile-time overflow on `a <= MAX` is fixed (friction 321).

- `yerux-self check` asks for the type arguments of `Option.label` / `Result.foo(1)` and words `String.at` like
  `yerux check`; fuzz seed 760000 leaves 14 first-message differences open (friction 320).

- `yerux-self` generates code for fields of generic parameters inside `impl<T>` (`self.items.at(0).name.eq(n)`; friction 319).
- `yerux-self check` reports a constant index past the end of an array, a `for` variable lent as `mut` and `hash()` on
  a `Float`, and words the arity errors of built-in methods like `yerux check` (friction 317).
- `yerux-self` supports `to_string()` on every type that has `show`, and follows `/` and `%` in integer ranges (friction 316).
- Fuzzing: `tools/fuzz/reduce_selfhost.py` shrinks a case where the Rust and selfhost compilers disagree, and
  `tools/fuzz/mutators_semantic.py` adds mutators that break one rule of the language (modes, moves, arms, names).
- `yerux-self` compiles `a.eq(b)` and `a.cmp(b)` on numbers, `Char` and `Bool`, and reports eight more diagnostics like
  `yerux check` does (friction 315).
- `selfhost/lower.yx` lowers `dyn Trait`: `Box<dyn T>.new`, calls through the table, tables and drop glue, `for mut`; derived impls are numbered in the order of their `derive`s and the worker flags follow the checker's (`elevator`, `httprouter` identical).
- `selfhost/lower.yx` also lowers `match mut place`, the `?` conversion of any shown error to a `String`, `Int.checked_*`/`saturating_*` and discarded `remove`/`pop_*` results; the seven programs with `[T; n]` types now lower identical to Rust.
- `selfhost/lower.yx` lowers `[T; n]` types, slice equality/ordering, list interpolation and stored arrays lent as slices; `life` and `asmvm` lower identical to Rust.
- A variant matched twice is an error also when the enum owns memory; the second arm used to be dead code (friction 314).
- `yerux-self check` rejects what it accepted or only stopped on in code generation: `print` of a list, `match` over a
  sized integer, map keys without `Hash`, types named like built-in ones and unknown functions of built-in types
  (friction 313, H7).
- `yerux-self check` reports every wait under a lock where it happens, with the chain of calls that waits (H6).
- `yerux-self check` rejects copying an array that owns memory and changing an immutable `match` binding, which it
  accepted (friction 312).
- `yerux-self check` reports the same errors as `yerux check` in more programs: no repeated or cascading errors, and
  missing method, type argument count and non-exhaustive literal `match` errors (H6).
- `selfhost/x64.yx` skips blocks that only jump on and uses short immediates and displacements: `fib` runs as fast as the Rust backend (was 1.26x).
- `selfhost/lower.yx` lowers `derive Clone` of structs and enums, generic ones too, and scalar fields or lengths of owning temporaries inside any expression.
- `selfhost/lower.yx` lowers owned operands written before a `?`, `for` over `move list` or `call()?`, and `String.from(if c { "a" } else { "b" })`; the programs of `examples/real` that use `std.cli`/`std.json` lower like Rust except `apiserver` and `httprouter`.
- `selfhost/parser.yx` records the position of `scope`, `while`, `if` and `parallel for`; `lower.yx` no longer searches the source for them.
- `selfhost/lower.yx` lowers the interpolation of `Float`, and with it `std.cli` and `std.json` programs.
- `selfhost/lower.yx` lowers `for c in s.chars()`, `for` over a slice, array literals lent as slices and generic
  instances over `Box`; it queues a method's instance before those its arguments ask for, as Rust does.
- `selfhost/lower.yx` lowers `[v; n]`, element assignment, slices of arrays and scalar fields of owning
  temporaries; `std.http.server` programs give the same IR as Rust. A field of an owning temporary no longer skips the
  release silently.
- `selfhost/lower.yx` lowers `Shared`, `Locked`, `Mutex`, `Atomic`, channels, thread pools, tuple destructuring,
  `match move`, methods on temporaries and the interpolation of every integer width.
- `selfhost/lower.yx` lowers `assert`, scalar `assert_eq`, the library's `Float` functions, interpolation of types with
  their own `show` and, in programs with workers, the guard on operands already evaluated.
- `selfhost/lower.yx` lowers `scope` and `spawn move`: panic cleanup records, `JoinHandle`, `join` and the thread
  operations give the same IR as Rust. Channels and locks are not covered yet.
- `selfhost/lower.yx` lowers `to_bits` and itself: the linked `lower.yx` yields the same IR as Rust.
- `selfhost/lower.yx` lowers `if` and `match` whose value is a `String`, a list or a struct; the linked
  `yerux-self.yx` now yields the same IR as Rust.
- `yerux-self check` gives the notes and help lines of `yerux check`: number conversions, `?`, borrows and moves,
  closures, loops, constants, arrays, bounds and missing methods (H6).
- `yerux-self check` points and underlines errors where `yerux check` does: borrows and `?`, closures that assign a
  capture, `for mut`, labels, `Drop`, arrays, operands and field moves (H6).
- `yerux-self check` draws the position and notes of import, declaration, unreachable arm and moved-in-loop errors like
  `yerux check` (H6).
- `yerux-self check` rejects indexing a number, `match move` over a tuple that owns memory and other programs it
  accepted or failed on while generating C (friction 305).
- Cloning an array of more than 64 owned values, or of values without `Clone`, reports its error instead of crashing
  the compiler (friction 310).
- `yerux-self check` gives import errors their position and rejects more programs `yerux check` rejects (friction 305).
- The linked tree of `yerux-self build --emit-ast` lists its source files in the order `yerux ir` numbers them
  (friction 309).
- `yerux-self check` rejects owned tuple assignments, repeated loop labels, generic functions of a struct without type
  arguments and other programs `yerux check` rejects, and no longer prints internal codes for import errors (friction 305).
- `yerux-self check` words the errors of calls, returns and imports like `yerux check` (friction 305).
- `yerux-self check` reports misused loops, `?` in `defer`, `panic` arity, `*` and operators it only caught while
  generating C, and words the numeric errors like `yerux check` (friction 305).
- `yerux-self check` rejects the invalid patterns and `match` subjects `yerux check` rejects, with the same messages
  (friction 305).
- `yerux-self check` rejects types that contain themselves, `impl Copy`, a trait implemented twice, a generic or
  parametrised `main`, `[value; N]` over owned values and trait impls with the wrong signatures (friction 305).
- `yerux-self` knows `s.hash()`, compiles `todo()` and `unreachable()`, and rejects names that do not exist such as
  `list.first()` or `s.rfind()` (friction 304); `tests/selfhost_names.sh` compares its name lists with the compiler. The String and
  List names the library declares are generated from it (`selfhost/gen_names.sh`).
- `yerux-self check` lists its errors in source order and words more of them like `yerux check`: tuples of the wrong
  element types, trait objects with a typed receiver, discarded values and calls into modules (now positioned), and
  type parameters a failing closure leaves unknown.
- `yerux-self check` accepts `p.right.push_str(p.left)` and the other built-in String methods over distinct parts of a
  value, like `yerux check` (friction 300).
- `yerux-self check` type checks the statements after a `return`, `break` or `continue`, like `yerux check` (friction
  299), and a `break` that is never reached no longer makes a `while true` loop need a `return` after it.
- Fixed: `swap` on a `List<Bool>` spoiled neighbouring elements with `--native`.
- `selfhost/lower.yx` (experimental) lowers programs over `Int`, `Bool`, `Text`, `String`, `List`, structs and enums (`Option` and `Result` included), with `match` and its patterns, from the self-hosted
  front end to the backend IR, identical to `yerux ir --full --no-opt` (`tests/lower_ir.sh`). The `String` methods
  are lowered from the library's own source, and `panic` is covered. Closures and functions used as values are covered. The self-hosted
  lexer and parser now lower whole.
- `selfhost/x64.yx` (experimental) generates faster code: values that die in an instruction hand their register to
  its result, loads and addresses work on registers directly, and loops start on 16-byte boundaries.
  Registers go first to the real inner loops, and short copies no longer move byte by byte.
  A branch around a single copy becomes a conditional move, copies share a register when they can, and a recursion
  returns from its base case without building a frame. Parameters
  can live in any register, and programs without threads allocate without a lock.
- Selfhost project builds, checks, and runs resolve path and Git dependencies and accept `--locked`.
- Self-host now rejects a missing `Ordered` bound, a non-scalar `comptime` result, `.at` on a call result, taking
  apart an owned payload of a temporary in `match`, and a `move` that frees what another argument borrows.
- Self-host words about twenty more diagnostics like the Rust compiler (closures, `derive`, loops, imports, `*x`,
  method bounds, `return` in a function without a result).
- Self-host reports unknown methods and functions, unmet trait bounds and other errors that used to surface as an
  internal `codegen:` message.
- Self-host computes open-ended range arithmetic like the Rust compiler (`n * 2` after `n >= 5` was accepted).
- Self-host range errors say where a narrower range was lost and how to fix it; missing-return errors point at the
  function name.
- Self-host rejects `derive Clone` over a field without `clone`, assigning to `.at(i)`, lending a `Text` field of a
  temporary as `view String`, a receiver moved by its own argument and `mut` access through `Shared`.
- Self-host rejects a closure that changes a value the same call borrows, a `move` closure keeping a borrowed slice,
  a wrong `__thread_start` closure and `Shared` of a thread-bound value; closure errors point at the closure.
- Self-host `check` runs `comptime` code and rejects what fails or cannot run at compile time.
- Self-host follows integer ranges through conditions, `match`, `assert`, `as ... else` and loops, and rejects the
  out-of-range values it used to accept.
- Self-host errors show the notes and help lines of the Rust compiler and underline the whole expression.
- Self-host: a panic inside an imported module (`std` included) names its file and line like the Rust compiler.
- The experimental Yerux package tool reads simple dependency-free manifests and renders or validates format-1 locks.

- The experimental Yerux package tool resolves path and Git dependency graphs with SemVer requirements and renders or validates format-1 locks.

- The selfhost test runner resolves path and Git package imports and verifies the lock with `--locked`.

- Selfhost supports `new`, `add`, `remove`, `lock`, and `update` for its supported package manifests.

- The selfhost test runner supports `--native` with the experimental x86-64 AST backend.

- On Linux, `yerux --selfhost test` discovers, filters and runs unit tests with the selfhost C backend.

- Linux release archives and installers ship the native Yerux formatter for `fmt --selfhost` and `lsp --selfhost`.
- Experimental `yerux lsp --selfhost` shares the formatter with `yerux fmt --selfhost` and refuses edits that change program tokens.
- `yerux ir --full` prints the whole IR program (literals, vtables, externs, source locations, ranges), and
  `selfhost/ir.yx` reads it back.
- Plan 2.0: `selfhost/x64.yx`, a first x86-64/ELF emitter written in Yerux, runs integer, float, collection, trait,
  thread and `extern` programs from that dump, with a heap that reuses blocks (`--debug-alloc` counts them) and a linear-scan register allocator (integer and float registers, division by constants without `idiv`) (column `yx` of `tests/native_matrix.sh`).
- Plan 2.0: `tests/native_matrix.sh` compares the C, native and self-hosted native backends (B0), and
  `selfhost/ir.yx` models the native IR and reproduces the output of `yerux ir` (`tests/ir_roundtrip.sh`, first part
  of B1). The self-hosted `fmt` can corrupt strings inside interpolations (friction 295).
- Release packaging produces byte-identical archives from the same compiler binary and source files.
- Self-host: programs that import `std.json` no longer run out of memory, `split` / `push_slice` no longer panic on
  a cut multi-byte character, and `check` is much faster (`selfhost/codegen.yx`: 198 s to 7 s). Frictions 292-294.
- Self-host compiles `import std.http.server`, the closure combinators of `Option` / `Result` and the `Ptr<T>`
  methods and `from_addr`.
- Self-host accepts `i64`, `u8`, `f32`.. in every type position again and rejects `Float64` like the Rust compiler.
  `tests/selfhost_parity.sh` fails when either checker drifts further apart than `tests/selfhost_parity.known` lists.
- Fixed: a temporary made for `==` or for a `view String` parameter in a `while`, `&&`/`||` or `else if`
  condition was evaluated once before the statement (a loop such as `while next(n) == "a"` never ended). Self-host
  now matches the Rust compiler on many programs it wrongly accepted or rejected (differential fuzzing,
  frictions 268-273).
- LSP rename keeps struct shorthand literals (`Point { x }`) valid when the variable or the field is renamed.
- Diagnostics from five new programs in `examples/real` (frictions 274-278 in `docs/FRICTION.md`): the help names
  the std or module function behind a missing method, `.get()` for a boxed `dyn`, `name: move name` in struct
  literals, and what to write instead of `for (a, b)` or `for k in map`.
- Clarified the Stable guarantees for `Text` arguments to `view String`, structural
  equality for fieldless non-generic enums, and struct field visibility (frictions 60, 54 and 70).
- Docs/tests: fixed `tests/doctests.sh` so ```` ```output ```` blocks are actually compared against program stdout, and updated `docs/GUIDE.md` and `docs/book/` (`01`, `14`, `15`, `16`, `17`) to match v1.1.0 outputs, DWARF, and Windows/AArch64 target support (frictions 285-286).

- Project-aware module resolution now applies to `check` and LSP files even when `yerux.toml` has no dependencies.
- Self-import diagnostics explain when a test file's name resolves to itself and suggest renaming the file.
- `std.io` now names common network errno values, including `EADDRINUSE`, instead of reporting `Unknown error`.
- `const NAME: Text = ".."` (and `: String`) is accepted: a text constant holds a literal or another text
  constant above it, a use behaves like the literal (prints, compares, is lent to a `view String`) and the
  `String` form builds a fresh owned value at each use (friction 264, `tests/const_text.yx`).
- `f(x) == "text"` is accepted: a `String` call result on the left of `==`/`!=` is stored in a hidden variable
  first, so the comparison borrows a place like any other variable (friction 267, `tests/string_temp_compare.yx`).
- Diagnostics: passing a `String` where a `Text` is expected names `view String` as the parameter type that
  accepts both (265), and a nested pattern inside an owned payload of `match move` offers a nested `match`, a
  helper function and a borrowing `match` (266).
- Diagnostics: missing returns say "an Int" (article from the type name) with a help line, and returning a value from a function without `->` now names the function and suggests `-> T` or removing the value (`e2004_missing_return`, `e2012_return_from_void`).

## 1.1.0

Additions on top of 1.0.0; nothing that was Stable changed.

- Added `std.cli` (subcommands, flags and generated help on top of `std.args`), Experimental in `docs/COMPATIBILITY.md`.
- `derive Clone` now reaches through `Box`, so recursive enums and structs no longer need a hand-written `impl Clone`
  (friction 138), in the Rust compiler and in self-host.
- `yerux lsp` accepts `--stdio`, which is what LSP clients such as VS Code, Neovim and Helix append. Fixes the VS Code
  extension failing to start the server with `could not read --stdio`.
- Self-host: three acceptance bugs found by differential fuzzing (empty hex digits, invalid binary digit, non-exhaustive
  tuple `match`) and a lexer fix for Unicode spaces; the remaining differences are documented as frictions 252-260.
- `std.csv`: `csv.write` quotes a record whose only field is empty, so it reads back as one field in other tools
  (friction 248); further `std.csv`, `std.json` and `std.toml` edge cases pinned with tests.
- The installer prints the installed version and size, how to put `yerux` on the `PATH` for the user's shell, a notice
  when no C compiler is found, and next steps; colors only on a terminal (`NO_COLOR` turns them off).
- Release archives include `LICENSE-MIT` and `LICENSE-APACHE`; the project is licensed under MIT OR Apache-2.0.
- Round 21-23 work: real programs `poker`, `bencode` and `maze`, and reusable fuzzers in `tools/fuzz/` (C against
  native backend, Rust against self-host, standard library against Python oracles) with about 9000 cases run.
- Repository: issue templates and `CONTRIBUTING.md`; README and guide checked from a clean install.
- VS Code extension 0.3.0 (published on Open VSX and attached to each release): clear notice when `yerux` is not
  installed, repository links, icon. It lives in `editors/vscode`.

## 1.0.0

First stable release. The Rust compiler is the official implementation; the self-hosted compiler stays experimental.

- Froze the language and standard-library surface: the Stable entries in `docs/COMPATIBILITY.md` define the compatibility guarantee.
- Freeze decisions: `Text` stays accepted where `view String` is expected, structural `==` works on fieldless enums, and struct fields have no `pub` in 1.0.
- Hardened the checker, loader and lock analysis (rounds 14-20), with Rust and self-host kept in parity.
- Added `Int` checked and saturating arithmetic, fixed `std.json`, `std.csv`, `std.toml`, `std.args` edge cases, and clearer thread panic and spawn errors.
- Added real-program examples under `examples/real/` and fuzzing tools; documented known limits in `docs/REAL_PROGRAMS.md`.
- Verified the Windows native backend on Windows Server 2022 (ASLR, unwind info, output parity).

## 0.9.0-rc1

- Added reproducible self-host bootstrap checks and an opt-in Yerux compiler driver (`0c98ed5`).
- Added semantic version ranges, transitive path and Git dependencies, and lockfile resolution (`78f9f62`).
- Added named functions as callable values and froze standard-library API decisions (`f0aadd2`, `46d0d5f`).
- Extended native debug information with local variables and parameters (`a11d428`).
- Added AArch64 Linux process, concurrency, and C FFI support (`9986945`).
- Enabled C FFI from AArch64 workers with libc TLS and expanded Windows native support for clocks,
  arguments, environment and file operations.
- Added `std.json`, `std.http.server`, and more complete CLI help, formatter and documentation checks.
- Added an experimental self-hosted native x86-64 backend for an `Int`/`Bool` subset.
- Added cross-built Linux x86-64 and AArch64 release archives, checksum verification and explicit
  prerelease installation.

## Unreleased

- `frameworks/flutter-like` is now `frameworks/yonder`, a package of its own: tick animations, SVG palettes and
  three examples.
- `frameworks/reflex-like` is now `frameworks/yarrow`, a package of its own: live pages over SSE and three
  examples.
- `std.compress.gzip`/`gunzip`; `std.http.server` streams answers (`Handler.streams`/`stream`, server-sent
  events) and compresses them on request (`gzip_response`).
- `?` finds the error conversion `<target>_from_<source>` across modules (it asked for a mangled name).
- `frameworks/yawl`: a standalone typed HTTP router with middleware, gzip, server-sent events and graceful shutdown.
- `shared fn(..)`: a function value that crosses threads, made from a named function or a closure without captures.
- `yerux-self`: returning a named function lowers; the lock check sees through a `let` with a type.
- `frameworks/yoke`: a standalone web microframework with blueprints, signed sessions, optional CSRF and a Flaskr example.
- A `type` alias may be used before its line, and inside generic types; `impl Trait for module.Type` works.
- `std.http.server`: `Router.add_owned` takes a method and a pattern made at run time.
- `std.crypto` random bytes work on Windows (they opened `/dev/urandom`, which is not there): getrandom, and
  `RtlGenRandom` on Windows.
- Tests: added `std_hex.yx`, `std_fmt.yx`, `std_path.yx`, `std_unicode.yx` covering previously untested stdlib modules; added panic-boundary tests `std_fmt_panic_base`, `std_fmt_panic_fixed`, `std_math_panic_clamp`, `std_math_panic_isqrt`, `std_rand_panic_range`.
- Docs: `std.path.relative` added to `docs/STDLIB.md`; `docs/UNICODE.md` documents the CJK `is_letter` gap and workaround; `docs/FRICTION.md` records unused-import false borrow error and CJK gap.

## 0.5.0

### Language
- Fixed-size arrays `[T; N]` and slices (`view [T]` / `mut [T]`), `x[i]`, `x[a..b]`, bounds checks, `chunks`,
  `windows`, `split_at(_mut)`, `==`/print on arrays, owned elements, arrays in `comptime`.
- `const` items and `const N: Int` generic parameters.
- User generic `impl` blocks (`impl<T: Bound> Stack<T>`, `impl<T: Show> Show for Pair<T, T>`) and `derive Clone,
  Equal, Show for T` (also on generic types).
- `Clone` trait (String, List, Map, Set, Option, Result, tuples, arrays, user types).
- Iterators: `for` over any type with `next(mut self) -> Option<T>`, lazy `Iter<T>` adapters and consumers
  (`map`, `filter`, `filter_map`, `flat_map`, `zip`, `enumerate`, `take`, `skip`, `step_by`, `chain`, `fold`,
  `min_by`, ...); closure return types are inferred through generic type arguments.
- Errors: `?` converts Show-able errors to `String`, `context` / `with_context` / `wrap`.
- User `Drop`, `Option`/`Result` combinators, closures, modules, tuples, `defer`, `test` blocks (earlier work).

### Standard library
- `std.env`, `std.fs`, `std.process`, `std.time`, `std.net` + HTTP client/server, `std.io`, JSON, regex, CSV,
  TOML, hashes, encodings, seeded random, CLI argument parser, ordered maps, set iteration.

### Compiler and tools
- Native x86-64 backend (ELF, no linker), aarch64 and Windows PE output, C backend as the oracle, optimizer
  with range analysis, inlining and register allocation, LSP server, formatter (`yerux fmt`), `yerux test`.
- Self-hosted lexer, parser, resolver, type front end and a C-subset code generator (checked against the Rust
  implementation in the test suite).
- `yerux --version` and `yerux doctor`.
- Performance: three quadratic compile-time paths removed (30 000-statement functions check in 0.2 s).

### Project
- `tests/run_all.sh` runs in parallel (`--fast`, name patterns, `--times`, failure list with the repeat
  command), `tests/ci.sh`, GitHub Actions workflow, `scripts/release.sh` and `install.sh`.
- Docs: ARRAYS, GENERICS, CLONE, ITERATORS, ERRORS, TESTING, RANGES, CONCURRENCY, ...

## 0.1.0
- Initial import: lexer, parser, checker (types + ownership), C backend, first native backend.
