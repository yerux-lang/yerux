# Documentation index

Start here according to what you are doing:

- **Using Yerux:** start with the [guided tour](TOUR.md), then [getting started](book/01-getting-started.md), the [book](book/README.md), or the short [guide](GUIDE.md). Use the [CLI reference](CLI.md), [standard library reference](STDLIB.md), and [glossary](GLOSSARY.md) as lookups.
- **Contributing:** read [CONTRIBUTING.md](../CONTRIBUTING.md), [testing](TESTING.md), and [compatibility policy](COMPATIBILITY.md). For a bug, check the [friction log](FRICTION.md); for release work, see [releasing](RELEASING.md).
- **Toolchain-free use:** [what `yerux-self` does today](TOOLCHAIN_FREE.md).
- **Implementing the compiler:** begin with the root [architecture overview](../ARCHITECTURE.md), then [backend status](../BACKEND.md), [backend design](BACKEND.md), [self-host status](SELFHOST.md), and [migration notes](MIGRATING_2.0.md).

## Project and language

- [Language specification](../SPEC.md) · [specification copy](SPEC.md) · [glossary](GLOSSARY.md) · [migration to 2.0](MIGRATING_2.0.md) · [migration to 4.0 (plan)](MIGRATION-4.0.md) · [compatibility policy](COMPATIBILITY.md) · [roadmap](ROADMAP.md) · [known friction](FRICTION.md)
- [Design notes](DESIGN.md) · [minimal language reference](MINILANG.md) · [arrays and slices](ARRAYS.md) · [ranges](RANGES.md) · [generics and traits](GENERICS.md) · [iterators](ITERATORS.md) · [closures and ownership](DROP.md) · [clone and derive](CLONE.md)
- [Compile-time evaluation](COMPTIME.md) · [errors](ERRORS.md) · [panic diagnostics](PANIC_DIAGNOSTICS.md) · [debugging](DEBUGGING.md) · [Unicode](UNICODE.md) · [concurrency](CONCURRENCY.md) · [signals](SIGNALS.md)

## Standard library and integrations

- [Standard library overview](STDLIB.md) · [compressed API notes](STDLIB_COMPRESS.md) · [time zones](STDLIB_TIME.md) · [tar and ZIP](STDLIB_ARCHIVE.md) · [I/O](STDLIB_IO.md) · [system](STDLIB_SYSTEM.md) · [processes](STDLIB_PROCESS.md) · [termination signals](STDLIB_SIGNAL.md) · [SQL database](STDLIB_SQL.md) · [SQLite](STDLIB_SQLITE.md) · [synchronization](STDLIB_SYNC.md) · [key-value storage](STDLIB_KV.md)
- [Networking](NET.md) · [HTTP](HTTP.md) · [JSON](JSON.md) · [regex, CSV, and TOML](REGEX_CSV_TOML.md) · [FFI](FFI.md) · [module object format](MODULE_OBJECT.md) · [packages](PACKAGES.md)
- [Building a web application](WEB_GUIDE.md) · [request/config binding design](REQUEST_BINDING.md)

## Tools and operations

- [CLI](CLI.md) · [developer tools](TOOLS.md) · [language server](LSP.md) · [VS Code extension](../editors/vscode/README.md) · [Windows and targets](WINDOWS.md) · [rendering](RENDERING.md) · [Android study](DESIGN-ANDROID.md) · [iOS and web study](DESIGN-IOS-WEB.md)
- [Testing](TESTING.md) · [performance](PERF.md) · [robustness](ROBUSTNESS.md) · [panic audit](AUDIT-panics.md) · [real program coverage](REAL_PROGRAMS.md)
- [Release process](RELEASING.md) · [changelog](../CHANGELOG.md) · [API compatibility snapshot](../api/yerux3.3.txt)

## Tutorial book

The [guided tour](TOUR.md) gives a concise, doctested overview of the language.

The [book contents](book/README.md) link the chapters in order. It starts with [installation and a first program](book/01-getting-started.md), then covers [values and types](book/02-values-and-types.md), [functions](book/03-functions.md), [control flow](book/04-control-flow.md), [structs and enums](book/05-structs-enums-match.md), [ownership](book/06-ownership.md), [Drop](book/07-drop.md), [generics and traits](book/08-generics-and-traits.md), [Clone](book/09-derive-and-clone.md), [closures and iterators](book/10-closures-and-iterators.md), [errors](book/11-errors.md), [collections](book/12-collections.md), [modules](book/13-modules.md), [stdlib](book/14-stdlib.md), [concurrency](book/15-concurrency.md), [tools](book/16-tools.md), and [platforms](book/17-windows-and-targets.md).

## Compiler implementation and project plans

- [backend status](../BACKEND.md) · [backend architecture](BACKEND.md) · [self-host compiler guide](../selfhost/README.md) · [self-host status and coverage](SELFHOST.md) · [capabilities by target](CAPABILITIES.md)
- [Benchmarks: analysis](../bench/ANALYSIS.md) and [results](../bench/RESULTS.md)

## Repository-specific documentation

- [Contributing](../CONTRIBUTING.md) · [test fixtures and scripts](../tests/README.md) · [real examples](../examples/real/README.md) · [work-in-progress examples](../examples/wip/README.md) · [fuzzing tools](../tools/fuzz/README.md)
- [GUI plan](GUI_PLAN.md)
