# Compiler architecture

Yerux is a self-hosted compiler written in Yerux. The signed seed builds the compiler stages; normal builds
use the selfhost driver and do not require compiler, compiler, a compiler, or generated native.

```text
Yerux source
   │
   ▼
lexer → parser → resolver/type checker → lowering → Yerux IR → native emitter
                                                           ├─ ELF x86-64 Linux
                                                           ├─ ELF AArch64 Linux
                                                           └─ PE x86-64 Windows
```

`yerux build` follows the IR pipeline. `yerux ir` exposes the intermediate representation, and `yerux obj`
builds reusable module objects. See [docs/BACKEND.md](docs/BACKEND.md), [docs/MODULE_OBJECT.md](docs/MODULE_OBJECT.md),
and [docs/SELFHOST.md](docs/SELFHOST.md).

Yerux supports native ABI interoperability through `extern "C"` and `link`; this is a language FFI feature,
not a compiler backend. See [docs/FFI.md](docs/FFI.md).

The compiler compiler and native code-generation backend were retired in 3.0.0. The historical tree is tagged
`compiler-last`; current architecture descriptions should not depend on it.
