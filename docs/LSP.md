# `yerux lsp`: language server

`yerux lsp` (also `yerux lsp --stdio`, which is what generic LSP clients send) speaks the Language Server Protocol (JSON-RPC 2.0, `Content-Length` framing) on stdin/stdout. It is
part of the compiler binary and reuses the compiler front end; there is no new dependency (`src/json.rs` is a small
JSON reader/writer, `src/lsp.rs` the server). The VS Code client is in [`editors/vscode`](../editors/vscode/README.md).

`yerux lsp --selfhost` selects the experimental formatter used by
`yerux fmt --selfhost --stdout FILE`. A Linux release includes the native
formatter beside the compiler. From a source checkout without the companion,
the server builds it on the first formatting request and reuses it later.
It formats the current editor buffer, including unsaved edits, and rejects
output that changes the program's tokens. The other LSP requests still use
the compiler front end.

## Selfhost progress

`yerux-self lsp [--stdio]` runs the Yerux server installed beside the driver
by the native bootstrap. It supports `initialize`, `initialized`,
`shutdown` and `exit` without any external toolchain. It accepts incremental
reads, case-insensitive `Content-Length` headers and UTF-8 JSON. It skips
invalid JSON bodies and closes the stream for invalid lengths, overlong
headers (8 KiB) or bodies over 16 MiB.

The server advertises incremental document sync and publishes lexer and parser
diagnostics for the current buffer, including unsaved files. Diagnostic spans
and edit offsets use UTF-16 columns. It checks synchronously on open, change
and save, and clears diagnostics on close. For file URIs, it then runs
the selfhost type and ownership checker on the unsaved buffer. It resolves
local imports from the package's `src` directory or, for standalone files,
the document's directory. On each check it uses open import buffers in
preference to disk, including for transitive imports. Like the compiler server,
it reports an imported file's syntax or checker error on the entry document,
with the original file and position in the message. The selfhost package resolver
reads the manifest and reuses the lockfile when available. Diagnostics also
follow transitive package dependencies and use their open buffers. Open
importers refresh when a dependency buffer changes or closes. The resolver
leaves the manifest and lockfile untouched.

`YERUX=/path/to/yerux-self python3 tests/lsp_session.py --transport` runs the
shared compiler/selfhost transport session. Use `--syntax` for buffer sync and
diagnostic messages and ranges, and `--types` for checker diagnostics in an
unsaved buffer. Use `--definition` for jumps by name to
top-level declarations in the same open buffer and `--hover` for their
source signatures. Definition resolves local bindings in lexical scope and
follows qualified names through imports. It reads an open module buffer
before consulting disk. For project dependencies it uses the package graph
from `yerux.lock`. Use `--bindings` for local jumps, `--packages` for locked
dependency imports and `--imports` for same-package imports and diagnostics.

The selfhost server formats unsaved buffers with its CLI formatter and returns
a whole-document edit when the text changes. Use `--formatting` to compare
the edit against `yerux-self fmt --stdout` and check its UTF-16 range.

## Project-wide features (experimental)

These are new: their surface and behaviour may change in any minor release.

* **Workspace.** The folders of `initialize` (`workspaceFolders`, else `rootUri`) are read from disk on each request,
  and an open buffer wins over its file. Directories that start with `.`, `target` and `node_modules` are skipped, as are
  symbolic links. At most 4000 sources of up to 1 MiB each, 16 directory levels. Without a folder only the open buffers
  are seen.
* **Definition** follows an imported type to its members: `value.method` and `value.field` (where the checker says they
  are declared) and `alias.Type.member`.
* **References** of a top-level item include its uses as `alias.item` in every file of the workspace that imports it,
  whether asked from the declaration or from a use. A member (`alias.Type.member`, `alias.Enum.Variant`) is found in
  other files only when written through its type: `value.method` in another file is not listed.
* **Rename** of a top-level item also edits the closed files that import it. It is refused when the workspace has files
  the server does not read, or an importing file cannot be tokenized. An importing file is found by its `import` lines.
* **`workspace/symbol`**: items, fields, variants and methods of the workspace whose name contains the query, ignoring
  ASCII case (at most 500).
* **`textDocument/inlayHint`**: the checked type of every `let`/`var` without an annotation. None while the file does
  not type-check.
* **Quick fixes for lint warnings**: remove an unused `import`; remove an unused `let`/`var` whose value is a literal;
  otherwise prefix the unused name with `_` (the value is still evaluated).

### Cost

The workspace is read again on each request. For `references` and `rename` the server keeps in memory the analysis of
each file it had to tokenize and parse, and uses it again while the text the server sees for that file (the open buffer,
else the file on disk) is the same: an edit is seen whatever its modification time, and deleted or renamed files are
dropped. Imports are resolved again on every request, so a change in what a file imports, or in what an import names,
is seen. At most 4 MiB of analysed source are kept (the oldest go first). Measured once on a 12-CPU x86-64
Linux machine, median of repeated requests (times vary with the machine):

| Workspace | `workspace/symbol`, first / later | `references`, `rename` | the same without a workspace folder |
|---|---|---|---|
| 195 files, 31,700 lines (`examples/real`), a declaration with 1 importing file | 1.4 s / 0.01 s | 0.09 s | 0.03 s |
| 42 files, 55,400 lines (the compiler's sources), a declaration with 9 large importing files | 3.9 s / 0.01 s | 5.2 s | 0.04 s |

The `references`, `rename` column is for a first request, which analyses every importing file; its cost grows with the
size of those files, not with the size of the workspace. Later requests with those files unchanged were measured on the
compiler's sources (same machine, later date; `references` to `ast.child`): 4.8 to 4.9 s without the kept analyses,
0.38 s with them (0.47 s with the whole repository as the workspace). The first request is unchanged (5.2 s), and so are
the results. Reading the files takes about 10 ms at these sizes (the later `workspace/symbol` column). `definition` took
under 0.05 s in all cases.

The kept analyses cost memory, about 50 times the size of their sources: after `references` to `ast.child` the server
held 114 MB instead of 43 MB. A larger server also takes longer to start subprocesses: with the whole repository as the
workspace, a first `workspace/symbol` made after `references` took 26.5 s instead of 19.6 s (made before, 16 s either
way).

## What it does

| Request / notification | Behaviour |
|---|---|
| `initialize` | capabilities: incremental sync (`change: 2`, `openClose`, `save`), completion (trigger `.`), signature help (`(` and `,`), definition, hover, code actions, references, rename (with `prepareProvider`), document symbols, formatting, semantic tokens (full) |
| `didOpen` / `didChange` / `didSave` / `didClose` | `didOpen`/`didSave` run the front end at once; `didChange` applies the ranged edits and waits for a typing pause (150 ms, `YERUX_LSP_DEBOUNCE_MS`) before publishing, so a burst of edits costs one analysis |
| `textDocument/publishDiagnostics` | the compiler's errors with ranges and notes |
| `textDocument/documentSymbol` | hierarchical outline: `fn`, `struct` (fields), `enum` (variants), `trait` and `impl` (methods), `const`, `type` |
| `textDocument/definition` | locals, parameters, loop variables, tuple-pattern names, closure parameters, `match` arm bindings, items, variants, fields and methods **by the type of the receiver**, `alias.item` of an imported module, and items of `std.*`, the prelude and the compiler builtins |
| `textDocument/hover` | the checked type of a `let`/`var` (`let total: Int`), the declaration of parameters, functions, methods, types and module items; contiguous `///` comments above declarations are included as Markdown documentation |
| `textDocument/codeAction` | quick fixes to import a missing public standard-library function or derive `Clone`, `Equal` or `Show` for a local struct/enum when the diagnostic names the missing trait |
| `textDocument/completion` | after `.`: fields and methods of the receiver's type (generics applied: `names.` on `List<String>`), items of a module (`fs.`), variants and associated functions of a type (`Shape.`); elsewhere: locals and parameters in scope, the file's items, imported modules, prelude items, types, snippets (`fn`, `struct`, `enum`, `match`, `for`, `if`, `while`, `impl`, `trait`, `test`) and keywords; after `import`: module names (`std.` lists the standard library) |
| `textDocument/signatureHelp` | the callee's signature (function, module function or method) with the active parameter |
| `textDocument/references` | every use of a declaration in its file and in the files that import it, scope-aware (a shadowing `let` is another declaration) |
| `textDocument/prepareRename`, `rename` | `WorkspaceEdit` over the file and the files that import it; refused for std/prelude/builtin names, keywords, invalid names, members shared by several types, uses whose receiver type is unknown, and when the new name would clash (another local in scope, another item, or hiding an item) |
| `textDocument/semanticTokens/full` | namespace, type, struct, enum, enumMember, function, method, parameter, variable, property, keyword, interface; modifiers `declaration` and `defaultLibrary` |
| `textDocument/formatting` | one edit replacing the whole buffer with the selected formatter's output, no edits when already formatted, or an error response if formatting fails |
| `shutdown` / `exit` | exit code 0 after `shutdown`, 1 without it |

Any other request gets a `-32601` error; an unparsable message is skipped.

## Design

* **Diagnostics are the compiler's.** `analyze` calls `modules::load` → `Parser::program` → `check::check_program`
  exactly like `yerux check`, and turns each rendered error (`error: msg`, `--> file:line:col`, the caret line,
  `= note` lines) back into a diagnostic: the range is the caret run, the notes are appended to the message,
  severity is Error. A file with no errors also gets the lint warnings (docs/CLI.md, "Warnings") with severity Warning. The checker
  reports every error it finds, the loader/parser stop at the first one.
* **Unsaved buffers.** `modules::set_overlay` makes the loader read the editor's open buffers (by path) instead
  of the disk, so an edited, unsaved `import`ed file is what the importing file is checked against.
* **Library files.** A file without `fn main()` is checked as a library: the "missing `fn main()`" error is
  dropped when the file declares no `main`. An error in *another* file (an import) is shown at 1:1 of the edited
  file with the file, line and column in the message.
* **Names are resolved lexically, types come from the checker.** `lsp.rs` has a lexer-based item scanner and the
  scope rules (`decl_at`, `visible_locals`: the locals of the enclosing blocks of a function, skipping closed
  blocks and their headers, then the parameters; closure parameters live to the end of the closure, match-arm
  and tuple names are declarations). That keeps symbols, definition and completion working while the file does not
  compile, which is when an editor needs them. `lsp/ide.rs` adds the cross-file part:
  * `Ctx` is the set of files a request can see: the edited buffer, its imports (transitively; open buffers win over
    the disk), the compiler builtins and the prelude.
  * **Types as text.** A variable's type is the checker's (`check_trace::typed_bindings`, the data of
    `yerux types-file`) when the buffer compiles; otherwise it is inferred from the declaration (parameter
    annotation, `let x: T`, or the initializer evaluated as a chain of calls / fields / methods / indexing / `?`).
    `chain_type` then walks `a.b(c).d` through `members_of`, which reads the struct fields and the `impl` blocks of
    every visible file and substitutes the impl's generics (`impl<T> List<T>` with `List<String>` gives `T = String`).
  * **Completion while typing `p.na`** leaves a file that does not compile; the server then checks the buffer
    without the line being typed, which gives the types of everything declared above it.
  * **The standard library index.** `std.*` sources are embedded in the compiler (`stdlib.rs`); `lib_doc` writes them,
    the prelude and a `builtins.yx` (signatures for the methods the checker implements itself: `List.push`,
    `String.push_str`, ...) as real files under `$TMPDIR/yerux-lsp-<version>/`, so definition works in any
    editor and the parsed documents are cached. Those files are read-only for rename.
* **Incremental sync** applies each ranged change to the stored text (UTF-16 columns), then rebuilds the document once.
  A reader thread feeds the main loop, which wakes up for the debounce deadline; requests are answered in order
  and never wait for diagnostics.
* **Positions.** The lexer counts characters; LSP counts UTF-16 units. `Doc::to_lsp`/`from_lsp` convert per line.
* A panic inside the front end is caught and shown as a diagnostic instead of killing the server.

## Limits

* Resolution is by name and receiver type, not a full type checker: generic parameters of *methods* are not
  inferred, `x.name` with an unknown receiver type jumps to the first member of the file with that name (such
  uses are guesses, and rename refuses them), trait-bound generics (`T: Show`) offer no members, and expressions
  with operators or closures in the middle of a chain are not typed.
* References and rename of locals and members stay in one file, apart from the uses written through a type (above).
  Only the analyses used by project-wide references and rename are kept between requests (see "Cost").
* Pattern names inside struct patterns are not recognised as declarations.
* No call hierarchy or range-formatting; code actions cover standard-library function imports, the built-in derives `Clone`, `Equal` and `Show` and the lint fixes above; semantic tokens are `full` only and
  skip string/number literals and comments (the TextMate grammar colors those).
* The formatter has one style, so formatting ignores the editor's tab settings.

## Tests

`tests/lsp_cases.py` (run by `tests/run_all.sh`) starts `yerux lsp` and talks JSON-RPC to it, one or more cases per
capability: initialize, didOpen, publishDiagnostics (clean, error with its range, fixed, parse error, library
without main, an import changed in an unsaved buffer), documentSymbol, definition (locals, items, fields, modules,
match/closure/tuple bindings, `std.*` files, builtins), hover, completion (by receiver type, modules, variants,
scope, imports, snippets, prefix filter), signature help, references, rename (accepted, refused, across files),
semantic tokens (decoded and checked token by token), incremental edits (ranges, UTF-16, burst of edits gives one
publication), formatting, bad input and exit codes. Fixtures are in `tests/lsp/`. `tests/lsp_vscode.sh` checks the
extension's JSON files, that every grammar regex compiles and that every compiler keyword is highlighted. Both
run from `tests/run_all.sh`. `tests/lsp_real.sh` (`tests/lsp_session.py`) drives scripted sessions over every program of
`examples/real/` (23 programs, 728 items): didOpen without error diagnostics, documentSymbol, formatting equal to `yerux fmt`,
hover/definition/references of every item (each use must resolve back to its declaration), renames of items and locals whose
WorkspaceEdit is applied to a copy and must still compile (a sample by default, `--all` renames everything: 2374 renames), didChange
sessions with syntax and type errors (diagnostic on the right line with a range, cleared by the fix), completion after `.`,
signature help and refused renames. The VS Code package was built with `vsce` and installed with
`code --install-extension` (see `editors/vscode/README.md`).
