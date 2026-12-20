## Introduction to the self-hosted compiler

### Folder map

| Folder | Holds | Read |
|---|---|---|
| `selfhost/` | the stage entry points (`lexer`, `parser`, `resolve`, `types`, `fmt`, `lower`, `yerux-self`, `package_tool`) and the shared `ir.yx` | |
| `front/` | `ast.yx`, `locals.yx`: the tree model and binding identities | [front/README.md](front/README.md) |
| `check/` | `type_terms.yx`, `ownership.yx`, `comptime.yx`, `names.yx`: what `types.yx` and `lower.yx` build on | [check/README.md](check/README.md) |
| `backend/` | `x64alloc.yx`: register allocation for `x64.yx` | [backend/README.md](backend/README.md) |
| `pkg/` | `semver.yx`, `package_*.yx`: manifests, resolution, git sources | [pkg/README.md](pkg/README.md) |
| `tooling/` | `doc.yx` extracts API documentation and renders Markdown and HTML | [docs/SELFHOST.md](../docs/SELFHOST.md#toolchain-free-cli-audit) |

Imports are written from the folder of the entry file: `import front.ast`, `import pkg.semver`; the code keeps
calling `ast.child(..)`, `semver.parse(..)` (the last segment names the module). A stage that is an entry point
stays in `selfhost/` (an entry inside a folder would not find the other folders).

`selfhost/` is the Yerux compiler written in Yerux. The compiler is self-hosted; historical oracle data is frozen in `tests/expected/oracle/`. Stages are checked against frozen oracle data where available (tokens, trees, diagnostics, IR, and output). The tests listed below validate those fixtures and current behavior. Plans and status:
[docs/SELFHOST.md](../docs/SELFHOST.md), [docs/plan-2.0/selfhost.md](../docs/plan-2.0/selfhost.md) and
[docs/plan-2.0/backend-runtime.md](../docs/plan-2.0/backend-runtime.md).

The compiler is split in the same phases as `cmd/compile` in Go: a front end (text to checked tree), an IR, and
back ends (IR to machine code or C). Each stage is a separate program that reads the previous stage's output
file and writes its own, so a stage can be run, diffed and tested alone.

### 1. Front end: lexing, parsing, resolving

| File | Does | Frozen oracle/reference |
|---|---|---|
| `lexer.yx` | source -> token rows (`--positioned` adds lines) | `src/syntax/`, `yerux tokens` |
| `parser.yx` | token rows -> canonical flat AST | `src/syntax.rs`, `yerux ast-file` |
| `front/ast.yx` | the flat tree model: a node, its `end`, accessors | |
| `resolve.yx` | imports and modules -> one linked tree (`--emit-ast`) | `src/modules.rs` |
| `fmt.yx` | token-based formatter (keeps comments and line breaks) | `src/fmt.rs` |
| `check/comptime.yx` | `comptime` evaluation | `src/comptime.rs` |

### 2. Type checking

| File | Does | Frozen oracle/reference |
|---|---|---|
| `front/locals.yx` | binding identities and closure captures | `src/check.rs` |
| `check/type_terms.yx` | canonical type spellings and substitutions | `src/check.rs` |
| `check/ownership.yx` | moved-bits per binding, joined at control-flow merges | `src/check.rs` |
| `types.yx` | the checker proper; diagnostics identical to `yerux check` | `src/check*.rs` |
| `check/names.yx` | **generated** list of library method names (see below) | |

### 3. IR construction

| File | Does | Frozen oracle/reference |
|---|---|---|
| `ir.yx` | the IR model, its textual form and a reader of it | `src/ir.rs` |
| `lower.yx` | checked tree -> IR, byte for byte equal to `yerux ir --full --no-opt` | `src/ir.rs` |

### 4. Back ends

| File | Does | Frozen oracle/reference |
|---|---|---|
| `x64.yx`, `backend/x64alloc.yx` | IR -> x86-64 ELF; linear-scan register allocation | `src/x64.rs`, `src/regalloc.rs` |
| `a64.yx` | IR -> Linux AArch64 ELF | `src/a64.rs` |
| `native.yx` | first native backend straight from the tree (a subset; older than `lower` + `x64`) | `src/x64.rs` |

### 5. Driver and packages

| File | Does |
|---|---|
| `yerux-self.yx` | the driver for `build`, `run`, `check`, `c`, `test`, `fmt`, `doc`, `new/add/remove/lock/update` and `--stage2`. Install the stage binaries beside it. |
| `pkg/package_manifest.yx`, `pkg/package_resolve.yx`, `pkg/package_git.yx`, `package_tool.yx`, `pkg/semver.yx` | manifests, version resolution, git sources, `add`/`lock` commands |
| `prelude_spawn.yx` | the piece of the prelude that `scope`/`spawn` programs need |

### Generated files

`names.yx` is written by `gen_names.sh` from `stdlib/prelude*.yx` and `stdlib/std`; it carries a
`Generated ... do not edit` line. Use `--write` to refresh it; the regular
`selfhost_names` test in `tests/run_all.sh` fails when it is stale and checks
that the Rust checker recognizes the same library names:

```sh
selfhost/gen_names.sh --write
```

### Bootstrapping

Generation 0 is the signed binary seed; the stages then build themselves.

```sh
bash selfhost/bootstrap.sh target/selfhost                 # signed seed -> stages in target/selfhost
YERUX_SEED=target/selfhost-native/yerux-self bash selfhost/bootstrap-native.sh OUT   # rebuild the stages with an installed driver
target/selfhost/yerux-self check FILE.yx                   # the self-hosted compiler on a program
```

`bootstrap.sh` rebuilds the native stages with the signed seed (`codegen.yx`, the C stage generator, was removed:
seeds up to 2.2.0 still ship a `codegen` binary, which is accepted and never used).
`bootstrap-native.sh` installs the native stages on Linux x86-64.
`yerux-self build`, `run`, and `test` use those stages by default. Use
The old C-backend options were removed in 3.0.0.

`bootstrap.sh --binary-seed SEED_DIR MANIFEST_SHA256 OUT` uses a verified
native installation to rebuild the stages without Rust or a C toolchain.
See the [binary seed prototype](../docs/plan-2.0/bootstrap-y-release.md#prototipo-de-semilla-binaria-linux-x86-64)
for packaging and verification.

### Testing

Run a subset with `tests/run_all.sh REGEX`; the selfhost scripts are listed in `tests/run_all.sh`.

| Test | What it pins |
|---|---|
| `selfhost_lexer`, `selfhost_parser` | tokens and AST equal to the saved reference output |
| `selfhost_resolve`, `selfhost_sources` | linked tree and file order equal to the saved reference output |
| `selfhost_types`, `selfhost_diagnostics`, `selfhost_parity` | accepts/rejects and diagnostics equal to `yerux check` (`selfhost_parity.known` is the ratchet) |
| `selfhost_names` | `check/names.yx` is not stale and does not deny a name the Rust checker knows |
| `selfhost_fmt` | formatter output |
| `selfhost_stage2` | generation 1 and 2 are byte-identical (the fixpoint) |
| `ir_roundtrip`, `lower_ir` | `ir.yx` reads/prints what Rust emits; `lower.yx` equals `yerux ir --full --no-opt` |
| `x64_yx`, `a64_yx`, `selfhost_native`, `selfhost_elf_fixedpoint` | emitted programs behave like the Rust native backend |
| `selfhost_package`, `selfhost_project` | package and project tools |

### Conventions

* Every `selfhost/*.yx` starts with a header comment: what it does, input -> output, what it does **not**
  cover, and the plan or doc that owns it. `lower.yx` is the model.
* A change in a stage is done when its parity test still passes; a divergence from Rust is a bug in one of
  the two, never an accepted difference (known gaps live in `tests/selfhost_parity.known`).
* Comments say *why* (invariants, ordering that must match Rust, side effects), not what the next line does.
