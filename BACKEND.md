# Native code generation

Yerux is self-hosted. `yerux build` checks, lowers and emits a native executable through the IR pipeline;
it does not generate C or invoke a C compiler. The command line has one supported code-generation path.

The compiler emits ELF executables for Linux x86-64 and AArch64, and PE executables for Windows x86-64.
The Linux x86-64 path is the primary host target. AArch64 is cross-checked with emulation and Windows
targets use the PE runtime described in [docs/WINDOWS.md](docs/WINDOWS.md). Host-side Windows support for
running the compiler is tracked separately in [docs/WINDOWS_SELFHOST.md](docs/WINDOWS_SELFHOST.md).

The language can call external C ABI functions through `extern "C"` and `link`; that FFI is a language
feature and does not make C a compiler backend. See [docs/FFI.md](docs/FFI.md) for supported targets and
limitations.

For the implementation layout, see [ARCHITECTURE.md](ARCHITECTURE.md) and [docs/BACKEND.md](docs/BACKEND.md).
