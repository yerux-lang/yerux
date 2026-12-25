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
