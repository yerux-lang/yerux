# Yerux master roadmap

State at version 3.17.1. The history of each release is in [CHANGELOG.md](../CHANGELOG.md); current behaviour is described in
[SPEC.md](../SPEC.md), [BACKEND.md](../BACKEND.md) and [STDLIB.md](STDLIB.md).

## Where the project is

| Area | State |
|---|---|
| Language | Core, generics, traits, closures, ownership and borrows, ranges, compile-time evaluation, arrays and slices, threads. Stability per feature in [COMPATIBILITY.md](COMPATIBILITY.md) |
| Compiler | Written in Yerux, built from a signed binary seed; optimizing IR route by default, `--direct` for a faster build |
| Targets | Linux x86-64 and AArch64 (ELF); Windows x86-64 (PE, with the limits of [WINDOWS.md](WINDOWS.md)); macOS on Apple Silicon (Mach-O, experimental: [DESIGN-MACOS.md](DESIGN-MACOS.md)) |
| Library | Prelude and 44 `std.*` modules |
| Tools | `check`, `lint`, `build`, `run`, `test`, `bench`, `fmt`, `doc`, `lsp`, `obj`, `new`, `add`, `lock`; VS Code extension |
| Frameworks | Yoke, Yawl, Yurt, Yarrow and Yonder, each in its own repository |
| Graphics and GUI (M4-M6, M8, M10, M11) | Not started: design documents only |

## 4.0

The API freeze for 4.0 is prepared in [COMPATIBILITY.md](COMPATIBILITY.md) and the upgrade notes in
[MIGRATION-4.0.md](MIGRATION-4.0.md). The one planned breaking change is the values of `Int.hash()`. The rest of the
list is additive; an item that is not ready does not block the freeze of what already is.

| Item | Today | Done when |
|---|---|---|
| `catch_panic` | experimental: `std.recover.catch` (SPEC 4.0) runs the body on a thread of its own; an `RwLock` is not released | a boundary in the calling thread itself, a settled API and the rules for owned values promoted from Experimental |
| SQLite | experimental: `std.sqlite` over the system library ([STDLIB_SQLITE.md](STDLIB_SQLITE.md)), Linux x86-64/AArch64 and macOS; not on Windows | a `std` module over the system library, linked only by programs that import it, with hostile-input tests |
| TLS | experimental: `std.tls` and `std.https` over the system's OpenSSL, Linux x86-64 only, not reviewed; no streaming or WebSocket over TLS, no ALPN, no client certificates ([TLS.md](TLS.md)) | reviewed, the gaps closed and other targets covered ([TLS_PLAN.md](TLS_PLAN.md)) |
| Project-wide LSP | experimental: the server reads the workspace for symbols, references and rename of top-level items ([LSP.md](LSP.md#project-wide-features-experimental)) | members across files without a written type, an index kept between requests, and promotion from Experimental |
| DWARF on AArch64 and Windows | AArch64: functions, lines, unwinding; Windows: symbol names ([DEBUGGING.md](DEBUGGING.md)) | locals on AArch64, lines and variables for PE |
| CI on Windows and ARM | on each push: the test suite runs on x86-64 Linux, natively on an AArch64 runner (`full-arm`), where the AArch64 archive also installs, and natively on `windows-2022` (`windows-suite`), with what Windows leaves out listed in `tests/windows.skip` ([WINDOWS.md](WINDOWS.md#the-test-suite-on-windows)) | the listed cases that are gaps of the Windows build, not of Windows, are closed |
| macOS | decided: supported on Apple Silicon, experimental. Programs, threads, sockets, processes, `extern` and `std.sql` run, and the compiler runs there (`check`, `build`, `run`, `test`); every push runs them on a real macOS runner | DWARF, `bench` and `lsp`, and the tests that assume Linux ([COMPATIBILITY.md](COMPATIBILITY.md)); Intel Macs are out of scope |

## Long-term milestones (M1..M12)

The plan for the framework work beyond 4.0. Tracks: **L** language, **B** compiler/backend, **S** stdlib, **T** tooling,
**P** platform layer, **R** rendering, **F** framework. Effort in person-months (pm) for one experienced engineer; see
FFI.md and RENDERING.md for the basis. Releases are no longer tied to a milestone.

| M | Name | Contents | Depends on | Effort | Done when |
|---|---|---|---|---|---|
| **M1** | Native backend foundations | x86-64 Linux, AArch64 Linux and Windows PE emitters are implemented with documented platform gaps. `yerux build` uses optimizing IR by default; the AST emitter is an x86-64 Linux opt-in. | substantially complete | — | See `BACKEND.md` for supported features and target-specific gaps. |
| **M2** | Systems types and language core | Sized integers, `Float`/`Float32`, `Ptr<T>` construction, `String`, generic `List<T>`, `Option`/`Result`/`?`, modules, formatting, ranges, compile-time evaluation, fixed-size arrays `[T; N]` and second-class slices `view [T]`/`mut [T]` are implemented (docs/ARRAYS.md: owned elements, `==`/`print`, `const` items, `const N: Int` parameters, chunks/windows/split_at, arrays in comptime). | substantially complete | — | See `SPEC.md` and `docs/STDLIB.md`. |
| **M3** | Stdlib core + FFI | `std.io` has an implemented first slice, extended by `std.fs` (directories, metadata), `std.env` and the clocks/calendar of `std.time` (Linux x86-64 and AArch64 native), then by file handles (explicit close), binary/buffered I/O, links, `env.set` and `time.Duration` (docs/STDLIB_SYSTEM.md), and `std.process` on both Linux native targets (docs/STDLIB_PROCESS.md). native FFI works through eager dynamic ELF imports on both Linux native targets. `std.net` provides TCP sockets with configurable timeouts and endpoint queries (docs/NET.md) and `std.http` a small HTTP/1.1 client; also `std.log`, `std.kv`, `std.compress` (run-length), `std.unicode`, `std.sync`, and the text/encoding/regex/csv/toml/hash/sort/iter/collections modules (docs/STDLIB.md). The broader syscall, polling and capability design remains future work. | partial | — | See `docs/STDLIB_IO.md` and `docs/FFI.md`. |
| **M4** | Window + pixels (Linux) | Wayland client from scratch, memfd+shm, xdg-shell, events; first CPU fill; headless Weston CI + golden images | M3 (sockets only; no FFI needed) | 3-5 | Solid-colour window, closes cleanly |
| **M5** | Text and first widgets | Closures and function values (done); interfaces/traits with dynamic dispatch (done: `Box<dyn Trait>`); TTF reader, outline rasterizer, glyph cache; display list; pointer/keyboard input; box-constraint layout core; "counter" app | M4, language work | 6-9 | Line of text and clickable button (Linux Wayland, CPU) |
| **M6** | Framework core + X11 | Element/render tree, rebuild/state model (decision on diff vs signals), gestures, focus, scroll, animation ticker/vsync; X11 backend; hot restart | M5 | 8-12 | Todo-list app with text field (Latin) runs on Wayland and X11 |
| **M7** | Self-hosting and tooling | Done: the compiler is written in Yerux and is the only one; formatter, LSP server and VS Code extension, package manager (SemVer, path and Git dependencies, pinned locks), DWARF on x86-64 Linux, module objects (`yerux obj`), disassembler check, fuzzing. Open: project-wide LSP (experimental), DWARF on the other targets (see "4.0"). | M2-M5 | 10-14 | Compiler builds itself (done); incremental builds |
| **M8** | GPU | Vulkan RHI via `dlopen`, shader IR + SPIR-V, SDF primitive renderer, tessellated paths, glyph atlas, layer compositor, partial present; CPU renderer kept as fallback | M6, FFI F2, M7 helpful | 10-14 | Same demo at 60-120 fps on GPU, identical output within tolerance |
| **M9** | Second OS: Windows | PE writer (imports, `.pdata`), Win64 convention + probes, callbacks, Win32 window, IME (TSF), DPI, Vulkan on Windows | M3 (F0-F3), M8 | 8-12 | Demo + text field on Windows |
| **M10** | World text, IME, accessibility | Shaping engine (GSUB/GPOS, Arabic, Hebrew, bidi), CJK + emoji/color fonts, hyphenation, Wayland text-input-v3 IME, AT-SPI and UIA trees, selection/caret everywhere | M6, M9 | 15-25 | RTL and CJK editing; screen reader reads buttons and fields |
| **M11** | Widget library, hot reload, devtools | ~40-100 widgets (lists, nav, dialogs, menus, theming), design system, patchable hot reload (relocatable modules), inspector, perf overlay, image codecs (PNG/JPEG/GIF/WebP) | M6, M7, M10 | 20-30 | Non-trivial app built entirely in Yerux |
| **M12** | Apple, mobile, web | AArch64 Linux (done), Mach-O + signing + ObjC bridge (macOS, iOS), Android `.so` + APK + JNI, wasm backend; Metal RHI; per-OS IME/a11y | M8-M11 | 40-60 | Same app on macOS, Android, iOS (and web) |

### Dependency sketch

This sketch describes ordering for the proposed framework work. Language and
backend items already implemented are summarized in the milestone table above and
their linked reference docs; this is not a current implementation dependency
graph.

```
 B: N2 regalloc --> N3 aggregates/ptrs/allocator --> F0 sized ints, floats, Ptr --> F1 dynamic ELF --> PE --> aarch64 --> Mach-O
 L: generics, String, Option/Result, modules --> closures + interfaces --> threads/effects --> self-host
 S: syscalls, bytes, fmt --> collections --> sockets/time/threads --> unicode tables, inflate, codecs
 P: Wayland (no FFI) --> X11 --> Windows --> macOS --> Android/iOS ; IME and a11y follow each
 R: CPU raster + TTF text --> display list/layers --> Vulkan RHI + GPU renderer --> complex text --> color fonts
 F: layout + button demo --> widget core --> widget library --> hot restart/reload --> devtools
 Gates: F needs closures+interfaces; GPU needs F1 (dlopen); macOS/iOS need aarch64 + Mach-O + signing
```

## Rules of thumb for sequencing

1. **Every milestone ends with a visible demo** and a golden-image or run test. Never do two infrastructure milestones in a row without a demo.
2. **Language features are pulled by the framework**, not designed ahead: add closures, interfaces and generics when M5 code needs them, with the ownership model (no lifetimes, second-class borrows) tested against real UI code early (it is the biggest design risk: shared mutable state for reactivity).
3. **CPU rendering before GPU, Linux before others, x86-64 before aarch64.** Each choice delays risk (drivers, signing, second ISA) until the architecture has stabilised.
4. **Keep the static no-libc target as the reference.** Dynamic linking is an additional output mode (FFI.md), required for GPU on Linux and for every non-Linux OS.
5. **Re-estimate at M5.** Text and platform effort have the widest uncertainty (RENDERING.md section 3); calibrate against actual M4-M5 velocity before committing to M9-M12.

## Open decisions

The macOS decision (above) and the replacement function for `Int.hash` are open. Older ones that the graphics work
will need: the policy on system libraries (dynamic linking, `dlopen`), the scope of "from scratch" for text (own shaping
for all scripts or OS text services), and reactivity (SIGNALS.md is a design). The concurrency model is decided
(CONCURRENCY.md).
