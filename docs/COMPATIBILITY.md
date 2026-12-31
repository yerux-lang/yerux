# Yerux compatibility policy

This policy defines the compatibility surface that applies from Yerux 1.0 onward. The surface was reviewed at 3.2.7 to
prepare the 4.0 freeze: what 4.0 changes is in [MIGRATION-4.0.md](MIGRATION-4.0.md) (only the values of `Int.hash()`
break).
The language itself is specified in [SPEC.md](SPEC.md). The stdlib reference is
[STDLIB.md](STDLIB.md) with the per-area references [STDLIB_IO.md](STDLIB_IO.md),
[STDLIB_SYSTEM.md](STDLIB_SYSTEM.md), [STDLIB_PROCESS.md](STDLIB_PROCESS.md),
[STDLIB_SYNC.md](STDLIB_SYNC.md), [STDLIB_KV.md](STDLIB_KV.md) and
[STDLIB_COMPRESS.md](STDLIB_COMPRESS.md).

Evidence for each claim is the test named in place (tests/ is the regression suite, run by
`tests/run_all.sh`). Where no test pins a behaviour, the item is marked **experimental** until it is.

See [Migrating from 1.x to 2.0](MIGRATING_2.0.md) for the draft upgrade and rollback procedure.

## 1. Stability levels

| Level | Meaning | Change rule |
|---|---|---|
| **Stable** | Documented and tested surface covered by the freeze. | Breaking changes only in a major version, after a deprecation (sections 4 and 5). |
| **Stable-candidate** | Documented and tested surface awaiting an explicit freeze decision. | Changes require a changelog entry. The Stable rules apply once the item is promoted. |
| **Experimental** | Works and has tests, but its surface or semantics may still change in any minor release. | Any change allowed; announced in the changelog. |
| **Internal** | Reserved names, `__`-prefixed intrinsics, public helpers marked "not part of the stable API". | Not covered by any rule; may change or disappear without notice. |

A feature not mentioned in this document is **Experimental** by default.

A Stable-candidate row ends with **Pending:** and what it lacks. It is promoted when its cited tests pass, its
documents agree with the compiler and no open friction contradicts it. One entry awaits promotion: the FFI core.
The Experimental entries in sections 2, 3 and 9 remain outside the freeze. Their tests cover current
behaviour while the API, grammar, output format or backend support is still subject to change.

## 2. Language

| Area | Level | Basis |
|---|---|---|
| Core source syntax: UTF-8, comments, ordinary literals, operators, declarations and control flow for Stable features (SPEC 1) | Stable | tests/spec_01_literals.yx, tests/spec_04_ownership.yx, tests/spec_conformance.sh |
| Primitive types, copy/owned types, composite types, structs, enums (SPEC 2.1-2.4) | Stable | tests/spec_01_literals.yx, tests/spec_04_ownership.yx |
| Structural `==` and `!=` on non-generic fieldless enums (SPEC 2.5) | Stable | Decision 14 (friction 54). tests/enum_equal_fieldless.yx, tests/e2055_enum_payload_equal.yx, tests/e2056_enum_ordered.yx |
| Generics and traits (SPEC 2.5), `dyn Trait` | Stable | tests/mod_ok/generic_impls, tests/mod_ok/dyn, tests/assoc_generic_functions.yx, tests/generic_explicit_args.yx |
| `shared trait`: `dyn` values that cross threads (Trait objects) | Experimental | tests/shared_trait.yx, tests/e2735_shared_trait_impl.yx to tests/e2738_shared_trait_generic_method.yx |
| Range integers `Int<lo..hi>` (SPEC 2.6) | Stable | tests/spec_02_range_int.yx; range fixtures `tests/range_*.yx` |
| `Option`, `Result`, `?`, `defer`, `context` (SPEC 2.7, 4) | Stable | tests/spec_05_result_defer.yx, tests/spec_06_context.yx |
| Function values and closures (SPEC 2.8) | Stable | tests/spec_03_closures.yx; closure fixtures `tests/e70*.yx` |
| Ownership, moves and borrows (SPEC 3) | Stable | tests/spec_04_ownership.yx; error fixtures `tests/own_*.yx` |
| Passing `Text` to `view String` (SPEC 3.3) | Stable | Decision 13 (friction 60). tests/text_result_to_view_string.yx, tests/e2203_view_string_result_field.yx |
| User-defined destructors (`impl Drop`, SPEC 3.8) | Stable | tests/drop_generic_single_owner.yx, tests/e1967_drop_generic_copy_bound.yx, tests/drop_panic.yx, tests/drop_worker.yx, tests/drop_disjoint_impls.yx, tests/e2050_drop_overlap_generic_concrete.yx. Overlapping impls are rejected ([DROP.md](DROP.md#overlapping-implementations)) |
| Panics and exit code 101 (SPEC 4.4) | Stable | tests/spec_02_range_int.yx (`.code` 101) |
| Modules, `import`, `pub`, packages (SPEC 6, PACKAGES.md) | Stable | tests/mod_ok, tests/mod_err, tests/packages.sh |
| Struct field visibility follows the struct declaration (SPEC 6.2) | Stable | Decision 15 (friction 70). tests/mod_ok/alias_rules, tests/e2070_pub_struct_field.yx |
| Recoverable panics: `std.recover.catch`, `PanicInfo` (SPEC 4.0) | Experimental | tests/recover_catch.yx, tests/recover_locked.yx, tests/recover_state.yx. The API, what is caught and what happens to locks may change; the three tests pass on Windows Server 2022 |
| Concurrency on Linux x86-64 and AArch64 (SPEC 5): `scope`, `spawn move`, `JoinHandle<T>.join`, `ThreadPanic`, `Shared`, `Locked`/`Mutex`, `RwLock`, `Atomic`, bounded and unbounded channels, thread pools | Stable | Decisions 3, 4, 10 and 11. tests/conc_freeze_api.yx, tests/conc_spawn.yx, tests/conc_sharing.yx, tests/concurrency_channel.yx, tests/concurrency_mutex.yx, tests/concurrency_rwlock.yx, tests/concurrency_thread_pool.yx, tests/mutex_methods.yx. Not frozen: which programs that can deadlock the checker accepts ([CONCURRENCY.md](CONCURRENCY.md)), the wording of `deadlock:` panics, and scheduling |
| `parallel for`, selecting over several channels | Experimental | tests/conc_parallel.yx, tests/concurrency_select_many.yx. A panic in a parallel iteration ends the process (unless the loop runs inside `std.recover.catch`) and `step` is rejected; both may change |
| Threads on Windows | Experimental | [WINDOWS.md](WINDOWS.md): the `tests/conc_*` programs run in the Windows VM corpus; CI runs a subset (`tests/win_smoke.sh`) |
| Raw runtime intrinsics `__thread_*`, `__atomic_*`, `__futex_*` (need `unsafe` outside the standard library) | Internal | SPEC 5.6, tests/e2170_intrinsic_outside_unsafe.yx |
| FFI core on Linux x86-64 and AArch64: `extern "C"`, `link`, `unsafe` calls, scalar, `Text` and `Ptr<T>` arguments, variadic calls (SPEC 7.1-7.3) | Stable-candidate | tests/ffi_basic.yx, tests/ffi_variadic.yx, tests/ffi_text_contract.yx, tests/ptr_construct.yx, tests/ptr_rw.yx, tests/ffi_native.sh. **Pending:** [FFI.md](FFI.md) still mixes proposals with what exists, and the ABI text of SPEC 7 is written for x86-64 only |
| FFI beyond that core: the Windows runtime subset, struct by value, callbacks, `view`/`mut` extern parameters, the syntax proposed in FFI.md | Experimental | Not implemented or platform-limited; tests/pe_ffi.yx covers the Windows subset |
| `const` items and `comptime` expressions (SPEC 8.1-8.2) | Stable | tests/comptime_basic.yx, tests/const_item_basic.yx, tests/e2201_const_does_not_hide_syntax.yx |
| `comptime fn`, `comptime for/if`, reflection, comptime allocators | Not yet available | SPEC 10 |
| Effect system; manifest capabilities; compile-time capability checks; `ffi`/`threads` capabilities | Not yet available | [CAPABILITIES.md](CAPABILITIES.md) status table |
| Language server: workspace-wide definition, references and rename, `workspace/symbol`, inlay hints, lint quick fixes | Experimental | tests/lsp_cases.py (`lsp_*`); limits in [LSP.md](LSP.md#project-wide-features-experimental) |
| `yerux run -e CODE` | Experimental | tests/run_eval.sh. Which codes count as a printed expression may change |
| Module objects `.yxo` (`yerux obj`) | Experimental | tests/modobj.sh. The format carries sources and hashes and is still tied to the compiler version ([MODULE_OBJECT.md](MODULE_OBJECT.md)) |

Specific feature levels apply to their syntax. When a syntax form is promoted to Stable, add
positive coverage and use an `e*.yx` fixture for its documented rejection cases.

## 3. Standard library

The stdlib has two parts: **prelude** methods (available without import, from `stdlib/prelude*.yx`) and
**`std.*` modules** (43 files in `stdlib/std/`, imported with `import std.<name>`).
Stable entries freeze public names, signatures and documented behavior for the tested APIs.

### 3.1 Prelude

| Part | Level | Notes |
|---|---|---|
| `List<T>` core: `new`, `push`, `pop`, `len`, `at`, `get` (Copy), `set`, `remove`, `swap_remove`, `sort` | Stable | tests/edge_list_api.yx, tests/edge_list_bounds.yx |
| `String` core: `new`, `from`, `len`, `push_str`, `push_byte`, `slice`, `split`, `join` | Stable | tests/edge_string_api.yx, tests/edge_string_utf8_boundaries.yx |
| `Option`, `Result` methods (SPEC 4.1 table) | Stable | tests/edge_option_result.yx |
| `Map<K, V>`, `Set<T>` | Stable | tests/edge_map_set.yx, tests/std_map_with.yx |
| `Iter<T>` | Stable | tests/std_iter.yx |
| `Box<T>` | Stable | used by 27 tests (e.g. tests/dyn_shapes.yx); STDLIB.md "Box" section |
| `Atomic`, `Locked`, `Shared`, `RwLock`, `Mutex`, channels, thread pools | Stable | Linux x86-64 and AArch64; see the concurrency row of section 2 |
| `Arena<T>` | Experimental | tests/arena_basic.yx, tests/arena_stale.yx; the design (docs/COMPTIME.md part B) is only partly built |

### 3.2 `std.*` modules

| Module | Level | Reason |
|---|---|---|
| `std.text`, `std.fmt`, `std.unicode` | Stable | pure functions, golden tests (tests/std_text.yx, tests/std_misc.yx, tests/unicode_basic.yx), tests/std_unicode_combining.yx |
| `std.math` | Stable | tests/std_math.yx |
| `std.rand` | Stable | deterministic LCG; tests/std_rand.yx. Output sequence is part of the contract once frozen |
| `std.collections`, `std.sort`, `std.iter` | Stable | tests/std_collections.yx, tests/std_sort.yx, tests/std_iter.yx; see 6.3 for `sort` naming |
| `std.hash`, `std.hex`, `std.base64` | Stable | known-answer tests tests/std_hash.yx, tests/std_hash_hex_bytes.yx, tests/std_encoding.yx |
| `std.regex`, `std.csv`, `std.toml` | Stable | the accepted syntax, limits and errors of [REGEX_CSV_TOML.md](REGEX_CSV_TOML.md); tests/std_regex*.yx, tests/std_csv*.yx, tests/std_toml*.yx. Accepting syntax that is rejected today is an addition |
| `std.json` | Stable | `parse` to the `Value` enum (`Int`/`Float` split, source-order members, 200-level depth limit, errors with byte offset), `to_string`, `to_pretty`, `quote`, `find`, `line_col`, `type_name`; tests/std_json.yx; used by examples/real/jql |
| `std.args`, `std.env` | Stable | tests/std_args.yx, tests/std_env_typed.yx, tests/args_flags.yx |
| `std.cli` (subcommands, flags/options, generated help over `std.args`) | Experimental | new, and the layout of the generated help is not fixed; tests/std_cli.yx, tests/std_cli_errors.yx; docs/STDLIB.md |
| `std.io`, `std.fs`, `std.path`, `std.time` | Stable | docs/STDLIB_IO.md, docs/STDLIB_SYSTEM.md; tests/std_fs_metadata.yx, tests/time_duration.yx. The time zones of `std.time` ([STDLIB_TIME.md](STDLIB_TIME.md)) are Experimental; tests/std_time_zone.yx. Public helpers listed in 6.3 are Internal, tests/std_io_raw_env.yx, tests/std_fs_limit_reader.yx |
| `io.prompt` and `IoErrorKind.UnexpectedEof` | Stable | Prompt then read a UTF-8 line. `tests/io_prompt.yx` covers line endings, malformed input and EOF. |
| `std.process` | Stable | Linux x86-64 and AArch64; on Windows with the differences of section 3.4; docs/STDLIB_PROCESS.md; tests/process_*.yx, tests/std_process_*.yx |
| `std.net`, `std.http` | Experimental | TLS (docs/TLS_PLAN.md) will add to and may reshape these APIs; docs/NET.md, docs/HTTP.md; tests/net_loopback.yx, tests/std_http_client.yx |
| `std.http.server` (HTTP/1.1 server, router, worker pool; Linux x86-64 native) | Experimental | still growing (limits, sessions, TLS); docs/NET.md; tests/http_server/parse.yx, tests/http_server_loopback.yx, tests/http_server_spool.yx, tests/http_server_fuzz.yx, examples/real/webkv |
| `std.sync` | Experimental | spinning primitives that may be replaced by blocking ones, docs/STDLIB_SYNC.md; tests/std_sync.yx |
| `std.log` | Stable | tests/std_log.yx |
| `std.path_windows` (path rules of Windows on every platform) | Experimental | docs/STDLIB.md; tests/std_path_windows.yx |
| `std.caps` (run-time capability values; advisory, not a security boundary) | Experimental | the capability model is not decided; tests/caps_grant.yx, tests/caps_deny.yx; CAPABILITIES.md |
| `std.kv` | Experimental | the file format is not frozen; single-writer store, docs/STDLIB_KV.md; tests/std_kv.yx |
| `std.sql` | Experimental | new; API, SQL subset and file format (not SQLite's) may change; Linux and Windows (section 3.4), docs/STDLIB_SQL.md; tests/std_sql_*.yx |
| `std.sqlite` | Experimental | new; API may change; needs the system's SQLite 3 library; not available on Windows, docs/STDLIB_SQLITE.md; tests/std_sqlite_*.yx |
| `std.compress` | Stable | gzip and the run-length format of docs/STDLIB_COMPRESS.md (decision 1); tests/std_compress*.yx. The exact compressed bytes of `gzip` are not frozen. `deflate`/`inflate` (raw) are Experimental |
| `std.archive` | Experimental | new; tar and ZIP, docs/STDLIB_ARCHIVE.md; tests/std_archive.yx, tests/std_archive_hostile.yx |
| `std.tls`, `std.https` (TLS over the system's OpenSSL; Linux x86-64) | Experimental | new, not reviewed; docs/TLS.md; tests/tls.sh |
| `std.config`, `std.crypto`, `std.validation`, `std.websocket` | Experimental | young APIs that have not been reviewed for a freeze |

Rule for all modules: a function that no test calls is Experimental regardless of the table above.

### 3.3 Compiler and CLI

| Area | Level | Contract and tests |
|---|---|---|
| CLI help, version and core commands | Stable | `--help`, `help COMMAND`, `COMMAND --help`, `--version`, `-V`, `version`, `check`, `build`, `run`, `test`, and `fmt --check`. The supported core invocations in [CLI.md](CLI.md) include `build FILE -o OUT` and `run FILE -- ARGS...`. Usage errors exit 2, compile diagnostics exit 1, and `run` forwards the program's exit status. Tests: `tests/cli_help.sh`, `tests/run_args.sh`, `tests/fmt.sh`, `tests/spec_conformance.sh`, `tests/modules.sh`. |
| Compiler source diagnostic format | Stable | A source error goes to stderr with an `error:` headline. Its source block gives `--> FILE:LINE:COL` with 1-based positions and a caret span. Notes may follow on `=` lines. Existing diagnostic codes retain their meaning where emitted. Message wording, the choice of notes and layout whitespace may change. Tests: `tests/expected/e*.err`, including `tests/expected/e1966_drop_copy_bound.err`. |
| Canonical formatter layout | Experimental | The layout still changes and the repository itself is not formatted with it; `tests/fmt.sh` and `tests/fmt/` cover the current one. |
| Compiler internals: stages, IR dump, bootstrap layout, `--selfhost` | Experimental | Implementation, not language surface. [SELFHOST.md](SELFHOST.md) and `tests/selfhost_*.sh` describe the measured coverage and bootstrap. |
| Windows native PE backend and `--target windows` | Experimental | [WINDOWS.md](WINDOWS.md) describes supported programs and platform limits. Tests: `tests/win_smoke.sh`, `tests/pe_layout.sh`. |

### 3.4 Windows x86-64: what runs

Measured on 2026-12-25 on Windows Server 2022 (build 20348, in a VM) with `tests/windows_vm_corpus.py`: of the 668
eligible test programs, 664 build for `--target windows`. Twelve POSIX-only tests are left out beforehand. 653 print
what they print on Linux in that job, and three more (`std_config`, `std_signature`, `std_x509`) do when their data
files are copied along. The other eight need something Windows does not have: `/proc` (three), `/bin/sh` (three),
`/dev/zero` and the zone database. The CI job on `windows-2022` runs a subset (`tests/win_smoke.sh`). Windows support
as a whole is **Experimental**.

| Area | On Windows | Differences and limits |
|---|---|---|
| Language, collections, overflow and bounds panics | works | |
| Threads, channels, locks, atomics, `parallel for`, `std.recover` | works | a stack overflow inside a thread ends the process with `panic: stack overflow` (exit 101) |
| Main stack | works | 8 MiB reserved, as on Linux (threads too); recursion past it is `panic: stack overflow` (exit 101) |
| `std.io`, `std.args`, `std.env` | works | environment variable names are matched with their case (`ComSpec`, not `COMSPEC`) |
| `std.path` | Windows rules | `\` and `/`, drives and shares (`std.path_windows`); aliases such as trailing dots or `name:stream` are not recognised, so the containment of `std.caps` stays advisory |
| `std.fs` | works for files and directories | symbolic links as far as the account may create them; no POSIX modes; `fsync` of a directory succeeds without doing anything; paths go through the ANSI code page |
| `std.time` | clocks and sleep work | time zones need `/usr/share/zoneinfo`: not available |
| `std.net` TCP, IPv4 and IPv6, and Unix-domain sockets | works | raw `__syscall` socket calls of Linux (`ppoll`) are refused |
| `std.process` | works | no Unix signals (`kill` terminates); programs are Windows programs |
| `std.sql` | works | the database is locked with `LockFileEx`; the directory is not synced after creating a file, so a new database may be lost in a power cut |
| `std.sqlite` | not available | `build` says so; use `std.sql` |
| Raw Linux system calls (`mmap`, `ppoll`, ...) | refused at build time | |
| FFI | a Universal CRT subset, and functions of the system DLLs (`link "user32.dll"`, [FFI.md](FFI.md#windows-system-dlls)) | no callbacks; other symbols and `link` libraries (`libc.so.6`) are refused at build time |
| `std.config` from files, `std.signature`, `std.x509` | works | |
| AArch64 Windows, 32-bit x86 | not supported | |

### 3.5 Linux AArch64: what runs

Job `full-arm` runs the whole suite on a real AArch64 runner, with a compiler and test programs that are native
AArch64. No AArch64 seed is published: `tools/native_from_seed.sh` runs the signed x86-64 one under
`qemu-user-static` (with its binfmt entry) for the first pass of the bootstrap. Reproductions of each difference are in
[KNOWN-ISSUES.md](KNOWN-ISSUES.md).

| Area | On Linux AArch64 | Differences and limits |
|---|---|---|
| Language, collections, overflow and bounds panics | works | the same messages and positions as on x86-64 |
| Threads, channels, locks, atomics, `parallel for`, `std.recover` | works | the same deadlock report as on x86-64 |
| Stack overflow | works | `panic: stack overflow` (exit 101), in threads too |
| Standard library, `std.net`, `std.process`, `std.sql`, FFI | works | |
| Building native binaries | works | unreachable functions are not removed; no `--native-debug-alloc` |
| Language server | works | slower than on x86-64 |
| Release packaging (`scripts/release.sh`) | from x86-64 only | the AArch64 archive is cross-built |

## 4. Versioning and change rules

Versions are SemVer `MAJOR.MINOR.PATCH`, applied separately to three products:

- **Language** (SPEC.md): the syntax and the semantics of Stable items.
- **Compiler** (`yerux` binary): the Stable CLI and diagnostic contracts in section 3.3 and the
  lockfile readability guarantee below.
- **Standard library** (`std.*` and prelude): function names, signatures and documented results.

Rules, from 1.0:

1. **Patch** (1.0.x): bug fixes only. Documented behaviour does not change. Golden test output may
   change only where the golden was wrong, and that is noted in the changelog.
2. **Minor** (1.x.0): additions only. New functions, modules, flags, error codes and syntax that does
   not change the meaning of existing programs. Experimental items may change.
3. **Major** (x.0.0): removal or change of a Stable item. Each one must have gone through a deprecation
   (section 5) in at least one previous minor release, unless it fixes a soundness hole (section 5.3).
4. Before 1.0 (0.x): every minor release may change Stable-candidate items. Each change is listed in the
   changelog with the test that was updated.
5. Lockfiles: `yerux.lock` written by one compiler version must be readable by all later versions of the same major.
   4.0 also reads 3.x lockfiles.

## 5. Deprecation policy

1. A deprecated item keeps working and emits a warning that names its replacement and the release in
   which it will be removed.
2. The warning appears in the compiler diagnostic stream and in the test golden, so the change is visible
   in review.
3. Removal happens only in a major release and at least one minor release after the deprecation.
4. Soundness exceptions: an item that allows undefined behaviour, a data race or an unchecked overflow
   may be removed or changed in a minor release, with a changelog entry and a test that pins the new
   error.
5. Internal items may be removed without deprecation.

## 6. What breaks compatibility

**Breaking** (requires a major release once 1.0 is out):

- renaming or removing a Stable function, method, module or keyword;
- changing a Stable signature (argument order, types, receiver mode `view`/`mut`/owned);
- changing a documented result or panic condition of a Stable item;
- rejecting a previously accepted program that uses only Stable features, except for soundness fixes;
- changing the source diagnostic format in section 3.3, changing the meaning of an existing
  diagnostic code, or reusing a code for a different error;
- changing the exit code of a panic (101) or of a successful run (0);
- making a newer compiler unable to read a `yerux.lock` from an earlier release of the same major;
- changing the output of a Stable golden test (for example `std.rand` sequences or the layout of
  `print` for scalars).

**Not breaking**:

- adding functions, methods, modules or `pub` items;
- adding a new error diagnostic for code that was already wrong;
- changing Experimental items;
- changing internal `__` intrinsics, helper functions that the docs call "not part of the stable API",
  or the text of a diagnostic message (codes stay fixed);
- performance changes and optimisation changes that keep the documented results.

## 7. Decisions from the freeze review

These decisions settle the listed API inconsistencies. The stability levels in sections 2 and 3
govern whether each affected feature is frozen.

1. **Resolved — `std.compress` name.** Keep `std.compress` as the definitive name of the byte-oriented
   RLE module. [STDLIB_COMPRESS.md](STDLIB_COMPRESS.md) defines the format and its scope;
   `tests/std_compress_format.yx` pins the encoding and rejects zero-length runs.
2. **Two sort APIs.** `List.sort()` is in-place and not stable (STDLIB.md). `std.sort` has `stable`,
   `stable_by`, `unstable` and `unstable_by`. The prelude name `sort` means "unstable" but the word
   "unstable" appears only in the module. Decide the names before freezing either.
   **Resolved:** names are final and documented as is. `l.sort()` == `std.sort.unstable(l)`; for `Ordered`
   element types stability is unobservable, and `sort.stable`/`stable_by` cover records. Test:
   tests/sort_api_names.yx; STDLIB.md `std.sort`.
3. **Two lock APIs.** *Resolved (documented as final).* `Locked<T>` is the primitive and uses methods
   (`with`, `with_view`, `take`); `Mutex<T>` is its named facade and uses free functions (`mutex_update`,
   `mutex_with`, `mutex_with_view`). Since generic methods exist, `Mutex<T>` also has the methods `update`, `with`
   and `with_view` (tests/mutex_methods.yx); the free functions stay as aliases (not deprecated, no break). `with_view`/`mutex_with_view` give a read-only view under the same exclusive lock as `with`
   (final, no rename); shared reads are `RwLock` (`rwlock_read`). Test: tests/conc_freeze_api.yx.
4. **Channel and thread constructors.** *Resolved (documented as final).* The frozen forms are the implemented
   ones: `Sender<T>.bounded(n)` / `.unbounded()`, `thread_pool_new(n)`, `JoinHandle<T>`, `spawn move`.
   `Channel<T>.new(capacity:)`, `Task<T>` and `spawn { }` without `move` are design-only and not part of
   the surface (banner in CONCURRENCY.md).
5. **`ok_or` is a free function** (`ok_or(opt, e)`), while `context` and `ok` are methods on the same
   types. Either add the method form or document the difference as final.
   **Resolved:** `opt.ok_or("msg")` stays a method returning `Result<T, String>`: generic methods now exist, but
   making `E` generic would turn `opt.ok_or("msg")` into `Result<T, Text>` and break code annotated with `String`, so
   the compatibility rule wins. Any error type: `opt.ok_or_else(|| e)` (method, lazy) or the free function
   `ok_or(opt, e)`. Tests: tests/option_ok_or_method.yx, tests/option_result_methods.yx; STDLIB.md.
6. **Resolved — Module-level free functions vs methods.** Keep both forms. A module function is
   called through its module alias and takes all arguments explicitly. A method is declared on its
   receiver type or through a trait. See [STDLIB.md](STDLIB.md), `tests/std_free_functions.yx` and
   `tests/e1563_std_free_function_not_method.yx`.
7. **`Int<lo..hi>.from` vs `try_from`.** `from` panics and `try_from` returns `Result`. The pair is
   consistent, but the panic message names the conversion (`integer conversion out of range`); check
   that every checked conversion uses the same wording before freezing.
   **Resolved:** audited; every failed integer conversion (sized types, `as`, `from`, range types, both
   backends) starts with `panic: integer conversion out of range`; range types append `: V not in LO..HI`.
   Float to integer keeps its own message (`float is NaN or out of range for the integer type`) and exit
   code 101. Final. Test: tests/conv_panic_wording.sh.
8. **Resolved — Public helpers in `std.io`.** Keep the existing paths callable for compatibility
   and mark the helpers Internal in their declarations and in [STDLIB_IO.md](STDLIB_IO.md).
   `tests/std_io_internal_compat.yx` checks continued access and behavior.
9. **Resolved — `Text` and `String` in FFI.** Keep the `Text` ABI as a pointer to NUL-terminated UTF-8
   bytes and require explicit raw pointers for native APIs using owned buffers. See
   [STDLIB.md](STDLIB.md#text-immutable-literal), [SPEC.md](SPEC.md#71-declarations-and-calls),
   `tests/ffi_text_contract.yx` and `tests/e1560_ffi_owned_string.yx`.
10. **`ThreadPanic` is not tested by name.** *Resolved.* `JoinHandle<T>.join() -> Result<T, ThreadPanic>`;
    `ThreadPanic` is an empty struct whose `show()` is `worker panicked`. Tested by name, type and message in
    tests/conc_freeze_api.yx (plus `is_ok`/`is_err` in tests/conc_spawn.yx).
11. **Two spec sources for concurrency.** *Resolved.* CONCURRENCY.md now states at the top of the design
    sections that only the implemented forms are the frozen surface; the rest is marked not implemented.
12. **Compile-time budget.** COMPTIME.md proposes 10^8 steps; the diagnostic in
    `examples/e53_comptime_budget.yx` uses 20 000 000. Pick one number and test it.
    **Resolved:** 20 000 000 steps is final for 1.0 (what the compiler enforces); COMPTIME.md now says so and
    no longer mentions an unimplemented `--comptime-steps` flag. Test: e53_comptime_budget golden
    (message contains `20000000`).
13. **`Text` for a `view String` parameter (friction 60).** *Stable.* A `Text` value stays accepted where a `view String`
    is expected. The call borrows a hidden `String` copy. Bind a call result to a local before passing one of
    its fields. See [SPEC.md](SPEC.md#33-temporaries-and-place-borrows). Tests:
    `tests/text_result_to_view_string.yx` and `tests/e2203_view_string_result_field.yx`.
14. **`==` on fieldless enums (friction 54).** *Stable.* `==` and `!=` compare the variants of a non-generic enum whose
    variants carry no data, without `impl Equal`. Every other enum needs `impl Equal`, and ordering always
    needs `impl Ordered`. Tests: `tests/enum_equal_fieldless.yx`, `tests/e2055_enum_payload_equal.yx`,
    `tests/e2056_enum_ordered.yx`.
15. **Struct fields in 1.0 (friction 70).** *Stable.* Fields inherit the visibility of the struct.
    The compiler rejects a field-level `pub` with "a struct field takes no `pub`"
    (`tests/e2070_pub_struct_field.yx`). `tests/mod_ok/alias_rules` exercises field access from another module.
    Accepting the keyword later is compatible as long as existing programs keep their meaning.

## 8. Relation to the roadmap

[ROADMAP.md](ROADMAP.md) lists what is planned for 4.0; its milestones M2 (language core) and M3 (stdlib core) track
the language and library. The Stable commitments in this document apply from 1.0, and the promotions made for the 4.0
freeze from the release that publishes them.

## 9. Features documented only in the root SPEC.md

The root [SPEC.md](../SPEC.md) is the detailed feature reference. The features below are
described there and have no numbered section in [SPEC.md](SPEC.md) of this directory. Their level follows
the rules of section 1; the tests are the evidence. A feature not covered by a test named here is
Experimental.

| Feature (root SPEC.md section) | Level | Evidence |
|---|---|---|
| String interpolation `"{x}"`, `{{ }}` escapes, raw strings `r"..."`, `r#"..."#` (Strings) | Stable | tests/fmt_inline_blocks.yx, tests/interp_quotes.yx, tests/raw_string.yx, tests/e1413_raw_unterminated.yx, tests/interp_commas.yx, tests/interp_string_literal.yx |
| Text literal converted to `String` where a `String` is expected; temporaries for `view` parameters (Strings) | Stable | tests/conv_text_literal.yx, tests/e800_text_var_to_string.yx, tests/view_temporaries.yx, tests/text_result_to_view_string.yx, tests/e801_mut_temporary.yx, tests/tuple_text_literal.yx, tests/e2202_tuple_text_variable.yx |
| String API: `slice`, `split`, `find`, `trim*`, `to_upper/lower`, `parse_int`, `char_at`, `push_char` (Strings, Char) | Stable | tests/edge_string_api.yx, tests/string_trim_vt_ff.yx, tests/str_case_latin_ext_a.yx, tests/string_case_greek_micro.yx, tests/unicode_basic.yx, tests/string_find_from_bounds.yx, tests/panic_find_from_negative.yx |
| List API beyond the prelude core: `insert`, `swap_remove`, `truncate`, `index_of`, `slice`, `copy`, `is_sorted` (Standard collections) | Stable | tests/edge_list_api.yx, tests/edge_list_growth_edges.yx |
| `Map<K, V>` and `Set<T>` (Standard collections) | Stable | tests/edge_map_set.yx, tests/std_map_with.yx, tests/std_collections.yx |
| Fixed-size arrays `[T; N]`, slices `view [T]` / `mut [T]`, `chunks`, `windows`, `split_at_mut` | Stable | tests/slice_basic.yx, tests/slice_chunks.yx, tests/arr_const.yx, tests/comptime_arrays.yx, tests/range_array_loops.yx |
| Sized integers, checked conversions `to_int8()` etc., wrapping ops, Float semantics and shortest printing (Numbers) | Stable | tests/num_sized.yx, tests/num_float_basic.yx, tests/num_panic_conv.yx, tests/num_math.yx |
| Generics by monomorphisation, inference, bounds, generic `impl` blocks (Generics) | Stable | tests/gen_basic.yx, tests/gen_owned.yx, tests/gen_traits.yx, tests/gen_methods.yx, tests/mod_ok/generic_impls, tests/derive_basic.yx, tests/assoc_generic_functions.yx |
| Explicit type arguments on calls (`f<Int>(x)`) | Stable | tests/generic_explicit_args.yx, tests/e1518_explicit_type_args.yx |
| Generic methods (type parameters of their own, in `impl` blocks) | Experimental | tests/generic_methods.yx, tests/e1519_generic_method_in_trait_impl.yx, tests/e1520_generic_method_errors.yx |
| Generic trait methods, generic methods in trait impls, default type arguments, bounds on struct/enum parameters | Not yet available | listed as not implemented in SPEC.md |
| Traits, `Box<dyn Trait>`, built-in traits `Equal`/`Ordered`/`Show`/`Hash`/`Copy` (Traits) | Stable | tests/dyn_shapes.yx, tests/dyn_handlers.yx, tests/dyn_call_order.yx, tests/mod_ok/dyn, tests/enum_equal_fieldless.yx |
| `Box<T>` and recursive types; iterative release of box chains (Box) | Stable | 27 tests use `Box<`; release of deep chains: tests/drop_flow.yx, tests/drop_generic.yx. Mutual recursion through `dyn` and join handles: Experimental (SPEC.md says not iterative) |
| `match`: patterns, guards, ranges, or-patterns, exhaustiveness (Match, Enums and match) | Stable | tests/match_move_option_tuple.yx, tests/match_temp_text_arg.yx, tests/e772_range_match_not_exhaustive.yx, tests/e785_range_match_wildcard.yx, tests/e1514_nested_owned_payload_pattern.yx |
| `if` and `match` as expressions (Enums and match) | Stable | tests/agg_match_lists.yx, tests/agg_early_return.yx, tests/value_trailing_match.yx, tests/e2200_bare_arm_not_last.yx |
| Tuples `(A, B)` up to 6 elements, `let (a, b) = e` patterns | Stable | tests/e50_tuple_errors.yx, tests/e53_tuple_big.yx, tests/e956_tuple_one_element.yx, tests/e1401_move_tuple_element.yx |
| `Char` and UTF-8 rules (Char and UTF-8) | Stable | tests/unicode_basic.yx, tests/e1020_char_escape_plus.yx |
| Loops: `for` over ranges, `step`, labels, `break`/`continue`, `for mut`, `for x in move l` (Loops) | Stable | tests/range_features.yx, tests/e804_step_negative_literal.yx, tests/t915_defer_scopes.yx |
| `defer` and its ownership rules (defer) | Stable | tests/t915_defer_scopes.yx, tests/drop_exits.yx |
| `test "name" { }` blocks, `assert`, `assert_eq`, `yerux test` (Tests and assertions) | Stable | tests/test_cmd (directory), tests/modules.sh (the `yerux test` checks) |
| Evaluation order rules (Evaluation order) | Stable | tests/eval_order_multiple_panics.yx, tests/interp_move_order.yx, tests/fuzz_order.py |
| `yerux fmt` canonical layout (Formatter) | Experimental | tests/fmt.sh, tests/fmt/ |
| Compile-time `comptime` expressions and statements (Comptime) | Stable | tests/comptime_basic.yx, tests/e966_comptime_string.yx, tests/e1027_comptime_array_oob.yx; step budget 20 million (see section 10) |
| `Arena<T>` library type, `ArenaRef` tickets and epochs (Arenas) | Experimental | tests/arena_basic.yx, tests/arena_stale.yx |
| Imports with `as`, `<root>` lookup (Modules) | Stable | tests/mod_ok/shadow_module, tests/modules.sh, tests/mod_ok/alias_rules, tests/mod_err/alias_clash_const, tests/packages.sh |
| `std.io` and the system modules, `std.process`, `std.fs` (Standard I/O, Standard-library modules) | Stable (Windows differences in section 3.4) | tests/io_*.yx (15 files), tests/std_fs_metadata.yx, tests/process_*.yx; see the module index in [STDLIB.md](STDLIB.md) |
| Thread API: `scope`, `spawn move`, `JoinHandle`, `Shared`, `Locked`, `Atomic`, channels, pools (Threads) | Stable on Linux (section 2) | tests/conc_*.yx, tests/concurrency*.yx, tests/e729-e745 |
| `parallel for` (Threads) | Experimental | tests/conc_parallel.yx; see section 2 |
| FFI, `link`, `extern "C"`, variadics, `Ptr<T>` (native declarations) | Stable-candidate (core, section 2) | tests/ffi_*.yx, tests/ptr_construct.yx, tests/ptr_rw.yx, tests/e40-e53 |
| Panic exit code 101 and messages (Panic) | Stable | tests/panic_list_slice_past_end.yx and the `panic_*` series |

## 10. Contradictions between docs/SPEC.md, the root SPEC.md and the other design documents

Resolved on the criterion the language owner authorised: the compiler and the tests as they behave today
win, and the text that contradicts them is corrected. Each item below was checked with a probe program
before its text was changed. Evidence is a test in `tests/` or a command. Regression guards:
`tests/spec_conformance.sh` (doc text and probes; it failed before the corrections), and the
`tests/conf_*.yx` and `tests/e1960`..`e1963` programs (behaviour; they pin the behaviour that the
corrected text now states).

1. **Drop.** The specification now records user `impl Drop` in the native builds.
   `fs.File` closes on drop (`tests/conf_drop_user_fd.yx`). A move transfers cleanup to the new owner
   (`tests/drop_generic_move_order.yx`). A main-task panic skips cleanup (`tests/drop_main_panic.yx`).
   The checker rejects copies when a generic `Drop` applies, including with only Copy fields.
   Overlapping `Drop` impls are now rejected with a diagnostic ([DROP.md](DROP.md#overlapping-implementations)), and `Drop` is Stable (section 2).
2. **Const generics.** *Resolved.* `fn dot<const N: Int>(a: [Int; N], ...)` works. The root "Range integer
   types" list of unimplemented items no longer names const generics. Evidence: `tests/conf_const_generic_array.yx`
   (prints 32), `tests/arr_const.yx`, `tests/e1023_const_generic_lengths.yx`.
3. **Version and milestones.** *Resolved.* `yerux --version` agrees with `VERSION`. The root roadmap now defers to
   docs/ROADMAP.md: self-hosting is M7 and release 1.0 is M12. Evidence: `tests/spec_conformance.sh` (item 3 checks).
4. **Module root.** *Resolved.* A single file resolves its imports in its own folder (`<root>`). In a project
   the main file is `src/main.yx`, so local imports resolve in `src/`, and dependencies resolve through
   `src/<name>.yx` or `src/lib.yx`. `yerux run main.yx` in a package root does not see `src/`. Evidence:
   `tests/spec_conformance.sh` (item 4: scratch directories) and the text in docs/PACKAGES.md.
5. **Comptime budget.** *Resolved.* The step budget is 20 000 000 (E-K2) and the call depth limit is 1000
   (E-K6: 999 nested calls pass, 1000 are rejected). The 256 MiB memory budget is design only and is not
   enforced; COMPTIME.md says so. The "10^8" statement in docs/SPEC.md was wrong and is removed.
   Evidence: `tests/conf_comptime_depth_999.yx`, `tests/e1962_comptime_depth_1000.yx`, `examples/e53_comptime_budget.yx`.
6. **Comptime keyword.** *Resolved.* Plain functions need no keyword, and `comptime f(..)` works. `comptime fn`
   and `comptime for` are parse errors today, and COMPTIME.md records them as not implemented.
   Evidence: `tests/e1960_comptime_fn_keyword.yx`, `tests/e1963_comptime_for_keyword.yx`.
7. **Parallel and step.** *Resolved.* A sequential `for` accepts `step`. `parallel for` rejects it, and the
   Threads section now says so. Evidence: `tests/conf_for_step.yx` (0 3 6 9), `tests/e1961_parallel_for_step.yx`.
8. **Std module list.** *Resolved.* `stdlib/std/` has 44 modules. The root SPEC records the count, and
   docs/STDLIB.md indexes each module. Evidence:
   `tests/spec_conformance.sh` (item 8 counts the files).
9. **Generic `impl` for library and user code.** *Resolved.* User types can use generic `impl`, for example
   `impl<T: Label> Label for Pair<T, T>`. The root text no longer restricts it to the library. Evidence:
   `tests/conf_generic_impl_user.yx` (prints `(i1, i2)`).
10. **Explicit type arguments.** *Resolved.* They are accepted on the constructors (`Shared<Int>.new`,
    `Locked<Int>.new`, `Atomic<Int>.new`) and on calls of generic functions (`id<Int>(3)`, `conv<Int, Bool>(x, f)`:
    all type parameters, in order). Evidence: `tests/conf_type_args_ctor.yx`, `tests/generic_explicit_args.yx`,
    the errors in `tests/e1518_explicit_type_args.yx`.
11. **Thread handle retention.** *Resolved.* A standalone `spawn` statement is joined when its enclosing block
    exits; a spawn directly in the scope is joined at scope end. docs/SPEC.md 5.1 and docs/CONCURRENCY.md now
    say so. Evidence: `tests/conf_spawn_block_join.yx` (`after if 1`: the worker finished before the `if` block ended).
12. **Concurrency design vs implementation.** *Resolved.* docs/CONCURRENCY.md has a status note at the start of
    sections 1-12. Today `spawn { }` without `move` is an error, `Channel<T>.new(capacity:)` is a parse error,
    and `Task<T>` is an unknown type. The implemented forms are `spawn move`, `JoinHandle<T>`,
    `Sender<T>.bounded(n)`. Evidence: the three error probes in `tests/spec_conformance.sh` (item 12).

A compiler bug found while checking item 6 is fixed: a syntax error is reported even when the same file has a
const that cannot be computed, for example this one (`tests/e2201_const_does_not_hide_syntax.yx`):

```
comptime fn f(n: Int) -> Int { return n }
const X = f(4)
fn main() { print(X) }
```
