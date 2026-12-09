# Yerux architecture

Yerux is a compiled language with a Rust compiler today and a compiler being rewritten in Yerux. The Rust compiler is
both the production driver and the reference implementation for the self-hosted stages.

## Repository map

| Path | Role |
|---|---|
| `src/` | Rust CLI, parser and checker, project/LSP support, C and native backends, runtime interfaces, and stdlib sources |
| `selfhost/` | Lexer through driver, C code generator, IR lowerer, and x86-64/AArch64 native backends, all written in Yerux |
| `selfhost/front/`, `check/`, `backend/`, `pkg/` | Parts of `selfhost/` by role: tree model (`ast`, `locals`); checker helpers (`type_terms`, `ownership`, `comptime`, generated `names`); register allocation (`x64alloc`); packages (`semver`, `package_*`). Each has a README with its modules and import order |
| `tests/` | Programs, expected outputs, and shell scripts that pin language and compiler behavior |
| `examples/` | Small language examples and larger real programs |
| `docs/` | User, contributor, implementation, and migration documentation |
| `bench/` | Performance programs, measurements, and analysis |
| `editors/` | Editor integrations (currently VS Code) |
| `tools/` | Developer utilities, including fuzzing |
| `scripts/` | API/CLI generators, release and maintenance scripts |
| `api/` | Versioned snapshots of the stable public standard-library API |

## Source to executable

```text
Yerux source
    |
    v
lex -> parse -> resolve modules -> type/ownership check
    |                                      |
    | C backend                            | native backend
    v                                      v
C source -> system C compiler -> executable    typed IR -> optimize/lower -> register allocation -> machine code
                                                   |                              |
                                                   +-> x86-64 ELF                 +-> Linux AArch64 ELF
                                                   +-> Windows x86-64 PE
```

The **Rust C route** is the default: the Rust frontend in `src/` checks the program, `src/cgen.rs` emits C, and `cc`
(or the configured C compiler) links it with the runtime. The **Rust native route** uses the same frontend, lowers to
the IR in `src/ir.rs`, then emits target machine code through `src/x64.rs` or `src/a64.rs` (Windows uses the x86-64
PE path). Both routes share language semantics and are compared by the tests.

The **self-hosted route** uses the driver in `selfhost/yerux-self.yx` and stages next to it. Its lexer, parser,
resolver, checker, and C generator can compile a program through the C runtime. For native output, the newer pipeline
is `lower.yx` -> `ir.yx` -> `x64.yx` or `a64.yx`; `x64alloc.yx` handles x86-64 register allocation. `native.yx` is
an older, reduced backend that emits x86-64 directly from the checked tree. `selfhost/bootstrap.sh` builds the
self-hosted C stages from a Rust seed; `selfhost/bootstrap-native.sh` builds the native x86-64 stages.

## Where to go next

- [Documentation index](docs/README.md) routes readers by role.
- [Backend overview](BACKEND.md) and [backend details](docs/BACKEND.md) describe supported targets and runtime behavior.
- [Self-host implementation map](selfhost/README.md) documents stage contracts, Rust counterparts, and parity tests.
- [Contribution and test workflow](CONTRIBUTING.md) and [test map](tests/README.md) explain how changes are verified.
