# `src/`: Rust compiler and runtime

- `main.rs` owns the CLI; `syntax`, `check*`, `modules`, and `project` implement the Rust frontend and project loading.
- `cgen.rs` emits C; `ir.rs`, `x64.rs`, and `a64.rs` implement the IR and native backends.
- `lsp.rs` and `lsp/` implement the language server; `std/` and `prelude*.yx` provide built-in library sources.
- Runtime headers and C support live beside the compiler modules (`c_runtime.h`, `c_selfhost_*.h`).
- Start with the repository [architecture](../ARCHITECTURE.md) and [backend overview](../BACKEND.md).
- Run focused compiler unit tests with `cargo test`; CLI and LSP integration tests are under [`tests/`](../tests/README.md).
- Run language behavior and backend parity tests with `tests/run_all.sh PATTERN` from the repository root.
