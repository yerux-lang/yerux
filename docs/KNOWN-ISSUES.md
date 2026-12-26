# Known issues

Inputs the compiler handles worse than it should. None of them crashes it: each ends in a result or a diagnostic.
Times are for one `yerux check` on a desktop x86-64 Linux machine.

## Time grows faster than the source

| What | Reproduction | Measured |
|---|---|---|
| Many `let` in one function | `fn main() {` + N lines `let vI = I` + `}` | 10 000: 7 s; 50 000: over 40 s |
| Many functions | N lines `fn fI() {}` | 10 000: 2 s; 50 000: 38 s |
| Long `else if` chain | `if true {} ` + `else if true {} ` × N inside `main` | 9 000: 15 s |

Workaround: split the function or the file; use `match` or a table instead of a long `else if` chain.

## Messages and limits

- A string with more than about 2 000 interpolations is rejected with `this is nested more than 2000 levels deep`,
  although nothing is visibly nested: `print("` + `{x}` × 2500 + `")`. Build it with `push_str` in a loop.
- `this source is too large to compile` (tokens or syntax tree over 64 MiB, for example one line of 900 000
  statements) points at line 1, column 1, and takes more than 10 s to be reported.
- A chain of more than 10 000 links (`&&` or `||`, calls, fields and indexes, `else if`) is a compile error.

## Memory

- A flat expression of 100 000 operators (`1+1+1+...`) compiles, using about 600 MB.
- A list literal of 200 000 elements compiles, using about 370 MB.

## Linux on AArch64

Measured on 2026-12-26 on an AArch64 runner (job `full-arm`). Each program below behaves as described after
`yerux build` on AArch64 Linux, or with `--target aarch64` and an emulator. `tests/aarch64.skip` lists the tests left
out for these reasons.

| What is missing | Reproduction | x86-64 | AArch64 |
|---|---|---|---|
| Index and length in an index panic | `var v = List<Int>.new()`, `v.push(1)`, `print(v.at(5))` | `panic: index out of range: index 5, length 1` | `panic: index out of range` |
| Position of most panics: `unwrap`, `expect`, a list or string method with a bad argument, `panic` with an interpolated message | `let o: Option<Int> = None`, `print(o.unwrap())` | the message and `  at file:line:col` | the message only |
| Deadlock report | the only thread calls `rx.recv()` while it holds the sender (tests/conc_deadlock_recv_single.yx) | `panic: deadlock: ...`, exit 101 | hangs |
| Stack overflow report | `fn down(n: Int) -> Int { return down(n + 1) + 1 }` | `panic: stack overflow`, exit 101 | segmentation fault, exit 139 |
| Removal of unreachable functions | `import std.io` and nothing from it | the binary stays about 2 KB | about 100 KB |
| Very long chains | `let x = true && true && ... && true`, 9 000 links | compiles | `check` and `build` exit 1 with no message (6 000 links compile) |
| `--native-debug-alloc` (leak counts) | `yerux build any.yx --native-debug-alloc` | works | refused |

None of these lets a program read or write out of bounds: the check is made, only the report differs.

The compiler is also slower: it is built by its own AArch64 backend, which optimises less than the x86-64 one. A full
session of `tests/lsp_real.sh` needs more than 40 minutes on a 4-core runner (about 30 on x86-64).
