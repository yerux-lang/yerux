> Historical engineering report: backend and compiler comparisons below describe the toolchain at the time of each entry. Yerux is now self-hosted and has no C code-generation backend or Rust compiler.

# Friction from the real programs

These cases came up while writing the [calculator and key-value CLI](../examples/real/README.md).

## Fixed

### A final `while true` triggered a missing-return error

```yx
fn one() -> Int {
  while true { return 1 }
}
fn main() { print(one()) }
```

`yerux check` used to report that `one` must return on every path. The
calculator needed an unreachable fallback after its parsing loop. The checker
now recognizes a final literal `while true` with no reachable break to that
loop. Tests cover local and labeled breaks as well as nonconstant conditions.

### Owned map lookup suggested methods that do not exist on maps

```yx
fn main() {
  let m = Map<String, String>.new()
  print(m.get("key"))
}
```

The lookup still requires `V: Copy`. The help now points first at
`collections.map_with` (a borrowed read that returns an Option), then at the
removing lookup `m.take(key)` (test `e1511_map_get_owned_help`).

### `read_line` discarded a final CR at EOF

```yx
import std.io
fn main() {
  match io.read_line() {
    Ok(line) => { print(line.unwrap().len()) }
    Err(e) => { print("{e}") }
  }
}
```

Feed the executable with `printf 'a\r'`. It used to print `1`. It now prints
`2`, preserving the CR as input data. CRLF still ends a line and is stripped.

### Owned map lookups no longer need an index or a storage field

A caller that needed to read an owned value without removing it used `find`
and checked for `-1` before borrowing `vals.at(i)`. Now
`collections.map_with(m, k, f)` returns `Option<R>`: `f` receives the value by
`view` and its result is wrapped in `Some`, or `None` when the key is missing.
The map keeps the value. `Option<view V>` itself is not expressible, so the
borrow stays inside the callback. Test: `std_map_with`.

### 284. Fixed: The root specification omitted Text expressions accepted by `view String`

`fn pat() -> Text { return "aa" }` can supply `pat()` directly to a `view String`
parameter. The root specification listed only literals and variables, although
the compiler and the borrow rules in [docs/SPEC.md](SPEC.md#33-temporaries-and-place-borrows)
already covered call results and other expressions. Both specifications now describe
the supported forms. Regression test: `tests/text_result_to_view_string.yx`.

## Open

### Selfhosted clone derivation fails on generic fields

```yx
struct Pair<A, B> { a: A, b: B }
derive Clone for Pair
fn main() {
  let pair = Pair { a: 7, b: String.from("owned") }
  let copy = pair.clone()
  print(copy.a)
}
```

`bash tests/selfhost_codegen.sh` reports a mismatch while compiling
`tests/selfhost/codegen/derive_clone.yx`. The selfhosted generator disagrees
with the bootstrap compiler on clone/inference errors for this generic derive.
The failing fixture also exercises cloning a generic enum payload containing
the cloned struct. This repro is recorded for the selfhost compiler work.

### Built-in string borrows require a named place

```yx
fn main() {
  let part = String.from("key=value")
  var message = String.new()
  message.push_str(part.slice(0, 3))
}
```

`yerux check` asks for a variable. The workaround binds the slice to a local
before appending. User-defined `view` parameters can already borrow a
temporary, so the closely related call forms have different rules.

### Fixed: a negative `from` in `String.find_from` panics or leaked the negative index

```yx
fn main() {
  let s = String.from("abc")
  print(s.find_from("", -5))   // prints -5
  print(s.find_from("b", -1))  // panic: index out of range
}
```

The documented result is a byte index or `-1`, but `find_from` does not
validate `from`: with the empty pattern it returns the negative start
unchanged, and with a non-empty pattern `byte(from)` panics. A negative
`from` should be rejected (or clamped to `0`) consistently. The same
out-of-range value then reaches `slice` as an index. `find` and `contains`
pass `0`, so they are unaffected. Found by
`tests/edge_string_empty_ops.yx` / `tests/edge_string_utf8_boundaries.yx`
work.

*Fixed:* every negative `from` panics (`tests/panic_find_from_negative.yx`).

### Integer operators do not offer a recoverable overflow result

```yx
fn add(a: Int, b: Int) -> Int { return a + b }
fn main() { print(add(9223372036854775807, 1)) }
```

This exits with panic status 101. Wrapping operations are available, but
there is no arithmetic API returning `Option` or `Result` on overflow.
The calculator bounds its operands so it can report out-of-range results as
ordinary errors and continue processing input.

### Standard stdin I/O limits the available targets

```yx
import std.io
fn main() { let line = io.read_line() }
```

`yerux build repro.yx --target windows` rejects the Linux-only module.
The same restriction applies to the aarch64 target. Both examples use the
existing Linux C and native x86-64 implementations. See [Standard I/O](STDLIB_IO.md).

## MiniLang

See [MiniLang](MINILANG.md) for example scripts and usage.

### Fixed: negating the minimum integer in an array index

```yx
fn main() {
  let xs = [1, 2]
  print(xs[-(-9223372036854775808)])
}
```

The debug compiler panicked during static index checking. The release
compiler reported the wrapped negative number as an out-of-bounds index.
The checker now leaves this overflowing negation to the ordinary checked
operator. Both backends report `panic: integer overflow in negation` with
exit status 101. In-range literal negations still participate in static
index checking.

### Fixed: a slice range over a temporary array or List

```yx
fn first(xs: view [Int]) -> Int { return xs[0] }
fn main() { print(first([4, 5][0..1])) }
```

Previously `[4, 5][0..1]` was rejected with "cannot take a slice of a
temporary". Now a temporary array or List in a slice range is kept alive in a
hidden variable for the call, the same way `first([4, 5])` already worked, so
`make()[0..2]` and `[1, 2, 3][2..]` are accepted for `view [T]` parameters.
`mut [T]` parameters still need a variable (e1507: the temporary would be
modified and thrown away). Slices remain parameter-only. Test:
`slice_temp_array`.

### Fixed: payload-free enums need no explicit equality implementation

```yx
enum Kind { Word, End }
fn main() {
  let a = Kind.Word
  let b = Kind.End
  print(a == b)
}
```

Previously the compiler asked for an `Equal` implementation even for a
payload-free enum. Now a non-generic enum whose variants carry no payload is
`Equal` implicitly: `==` and `!=` work on variables, fields, list elements and
variant literals (`Kind.End == k`). A hand-written `impl Equal for E` or a
`derive Equal for E` line still wins. Enums with a payload keep requiring an
`Equal` implementation (`yerux check` error e1506). Test: `enum_implicit_equal`.

### Fixed: whole-file reads have no size argument

```yx
import std.fs
fn main() {
  let source = fs.read_to_string("script.mini", 1048576)
}
```

The compiler reports that `read_to_string` takes one argument. The
interpreter can reject oversized source only after reading it. A bounded
read would let callers enforce a byte limit during I/O.

*Fixed:* `fs.read_to_string_limit(path, limit)` (`tests/std_fs_limit_reader.yx`).

## JSON

See [JSON](JSON.md) for the parser, serializer and CLI.

### Fixed: signed Yerux Char escapes were accepted as hexadecimal

```yx
fn main() { print('\u{+41}') }
```

The compiler printed `A` because the integer parser accepts a leading
plus sign. Character escapes now require hexadecimal digits. The
regression checks the diagnostic for this malformed escape.

### Open: JSON fixtures in Yerux literals require brace doubling

```yx
fn main() { print("{\"key\": 1}") }
```

The lexer treats the opening brace as interpolation, even though the quotes
inside the literal are escaped. The lookup regression doubles both braces.
The CLI's sample document is stored as a separate JSON file.

### Documented: Unicode escapes are available for Char, with a narrower escape set for Text

```yx
fn main() { print("\u{1F600}") }
```

The lexer rejects this as an unknown string escape. The JSON codec uses
`Char.from_int` with `String.push_char` to append decoded scalars, and keeps
the JSON escape rules in the parser.

The bounded-read gap from MiniLang also applies to JSON. Both
`std.fs.read_to_string` and `std.io.read_all` return entire strings.

## HTTP

See [HTTP](HTTP.md) for the loopback server and client.

### Fixed: socket writes could return a short count

`std.net.write` formerly returned after one syscall despite its write-all
contract. It now shares a send loop with the binary writer, retries
interrupted calls and reports peer write failures without SIGPIPE.

### Fixed: socket framing had only a String interface

A TCP read can split a UTF-8 character, and HTTP bodies can be binary.
The codec now passes slices to `net.read_into` and `net.write_bytes`,
and uses `io.write_stdout_bytes` to emit the body. Byte containers
currently need a scratch copy for direct socket I/O.

### Fixed: blocking sockets lack timeouts and a bound-address query

`net.listen` can bind port zero, and `listener_local_addr(listener)` returns
the kernel-assigned port (`local_addr(stream)` and `peer_addr(stream)` query
connected stream endpoints). Sockets now support configurable timeouts via
`connect_timeout(addr, ms)`, `set_read_timeout(stream, ms)`, and
`set_write_timeout(stream, ms)` (test `net_timeouts`). See [NET](NET.md#timeouts-and-addresses).

### Open: path lookup and file open are separate operations

The file API does not provide descriptor-relative traversal with
no-follow flags. The example checks each path component with
`fs.symlink_metadata` before opening and assumes a trusted static tree
that is not being modified concurrently.

### Partly fixed: a sized conversion written with .from gives a missing-variable error

```yx
fn main() { let b = UInt8.from(0) }
```

The diagnostic still says the variable `UInt8` does not exist, but its help now
says that it is a type and gives the suffixed literal `0u8` or the conversion
`n.to_uint8()` (test `e1509_type_name_as_value`). Both forms work in a
fixed-size buffer initializer.

### Fixed (help text): four error messages gave weak next steps

- `print(p)` on a struct: the error now suggests `print("{p}")`, which works for any type with `Show` (`e1510_print_struct_help`).
- `s.lenn()` on a String: an unknown method close to a built-in one now gets `help: did you mean `len`?` (`e1512_string_method_typo`).
- `UInt8.from(0)` and the other sized types: the help says it is a type and gives `0u8` or `n.to_uint8()` (`e1509_type_name_as_value`).
- `Map.get` on an owned value: the help points at `collections.map_with` first (`e1511_map_get_owned_help`).

### Fixed: formatting an escaped apostrophe desynchronized later Char tokens

```yx
fn main() {
  print('\'')
  print('^')
}
```

The compiler accepted the code but the formatter stopped at the escaped
apostrophe and then treated later characters as separate tokens. The
formatter now consumes the escape together and tests the resulting text
against a formatting golden.

## minimake (`examples/real/minimake.yx`: std.process + std.fs)

Found while writing a small `make`. Open unless marked.

- **`match` is a statement, not an expression** (`let lines = match r { Ok(l) => l, Err(e) => { return .. } }` is
  "unexpected keyword 'match'"). Every `Result` unwrap needs `var x = default` plus an assignment inside the arm
  (`x = move l`), which also forces a throw-away initial value for owned types.
- **`List<String>` has no `copy()`** (fixed: use `clone()`, see below) (it needs `T: Copy`), so cloning a list of strings needs a hand-written
  helper. Needed here because iterating `ctx.rules.at(i).deps` while `build(ctx, ..)` takes `ctx` as `mut`
  conflicts with the borrow.
  The `Clone` trait (docs/CLONE.md) now covers `List<T: Clone>`, Map, Set, Option and user impls.
- **Elements cannot be bound with `let x = list.at(i)`** ("cannot move 'argv.at(..)' out of its List"); it has to
  be `String.from(list.at(i))` even to just compare it. `for x in list` borrows fine, so index loops over
  `view List<String>` are the awkward case.
- **`push(x)` of a local String needs `move x`** every time, including as the last use of a loop variable
  (`out.push(move t)`), and a struct literal field too (`deps: move deps`). Consistent, but noisy in parsers.
- **A call result cannot be an argument to a `view` parameter** (`out.push_str(deps.join(" "))` needs a `let`
  first), and a method cannot be chained on a call result (`time.now().since(..)` earlier, `a.min(b).as_millis()`).
- **`spawn` is a reserved word**, so a module cannot export a function called `spawn` (`std.process.start`
  instead); the error now says the name is reserved (fixed).
- **Methods named like a stdlib module alias** (`c.env(..)`) are avoided on purpose (`set_env`): unqualified
  names are rewritten per file, and the rules are subtle (see the `modules.rs` fixes for `FileKind.File`).
- **No early `return` value from `match` arms inside `for`** is fine, but a `let` of a *statement* `match` result
  is not available; a `Result<Option<T>, E>` is easiest to read through nested statement matches.
- **`print` writes through stdio in the C backend and straight to fd 1 natively**; child processes that
  inherit stdout therefore interleave correctly only because `nx_syscall` flushes before each raw syscall.
  Worth documenting as a guarantee of `std.process`.

## sumtool (`examples/real/sumtool.yx`: std.args, std.hash, std.hex, std.base64, std.fmt, std.fs, std.path)

### Fixed: string literals inside an interpolation

```yx
print("{fmt.pad_left("ab", 5, '.')}|")   // was: this `{` in a string is never closed
```

An interpolation may now contain plain string literals; the scanner skips them as a whole, so the closing `}` is
the first one outside any nested literal (inside a nested literal braces still follow the normal rules: write
`"a}}b"`). Changed in the Rust lexer (`syntax.rs`), the formatter's lexer (`fmt.rs`) and the self-hosted lexer
(`selfhost/lexer.yx`, incl. its `print(".."{..}..)` detection); tests `interp_quotes`, `e1400_interp_unclosed_nested`,
`tests/selfhost_lexer.sh` (622 files, 0 mismatches).

### Fixed: hashing and encoding raw bytes

`std.hash` provides `fnv1a32_bytes`, `crc32_bytes`, and `sha256_bytes` on `view [UInt8]`.
`std.hex.encode_bytes` takes the same input and `std.hex.decode_bytes` decodes hex text to
`List<UInt8>`. Sumtool passes the list from `fs.read_bytes` directly to the hash and hex functions.

### Still open

- **A pair out of an `Option<(A, B)>` pattern is not movable field by field**: `let want = pair.0` still fails (its
  error now names `pair.0` and suggests `let (x0, x1) = move pair`, test `e1508_tuple_field_in_option`). Work around it
  with `match move o { Some(pair) => { let (want, name) = move pair } .. }` (test `match_move_option_tuple`): a plain
  `match o` binds `pair` as a borrow, so `move pair` is refused ("only borrows").
- **Closures cannot be passed where a named function would do without a signature**: `each_file(files, sha_line)`
  needs `sha_line` declared with exactly `view String` parameters, and the nested-quote limitation made inline
  closures with interpolation impractical until the fix above.

## Fixed: calls nested into `view` arguments and chained on call results

`s.push_str(args.help_line(..))` ("pass a variable here") and `d.len().show()` / `a.min(b).as_millis()` /
`time.now().since(t)` ("expected a variable or a field here") now compile. Owned `String` temporaries given to a
`view String` parameter of the built-in String methods (`push_str`, `starts_with`, `find`, `contains`, `==`
arguments, ...) are bound to a hidden variable that lives for the call (the mechanism user functions already had),
and a Copy receiver that is not a place (Int, Float, Bool, small structs and enums) is bound to a hidden
variable like an Option/Result receiver was. Char and `Ptr` receivers keep their built-in handling. Test:
`tests/chain_temps.yx` (C, native, ASan, leakcheck).

## Fixed: locals named like an imported module

`let path = ..`, `fn f(path: String)` and `for path in ..` used to be rejected ("'path' is already the name of an
imported module", or "module has no item called 'len'" for a parameter) when `std.path` was imported. The module
loader now tracks such declarations by block: inside the scope the name is the variable, after it (and in the
initializer of the declaring `let`) it is the module again. Match-arm bindings (`Ok(path)`), closure parameters
(`|path: view String| { .. }`) and unpack bindings (`let (path, n) = ..`) are tracked the same way. Tests:
`tests/mod_ok/shadow_module`, `tests/mod_ok/shadow_pattern`, `tests/mod_err/shadow_hides_module` (the module is
hidden inside the scope: the error is the ordinary "no method"). The self-hosted resolver (`selfhost/resolve.yx`)
follows the same scoping (`tests/selfhost_resolve.sh`, 0 mismatches).

## Fixed: moving a tuple element named the internal field

`let first = p.0` on an owned tuple reported `cannot move 'p._0' out of its struct` with generic advice. Tuple
elements are now printed as `p.0` in every place diagnostic, and the note suggests the fix that works:
`let (a, b) = move p`. Test: `tests/e1401_move_tuple_element.yx`. (The goldens of `e33` and `e35` were refreshed:
`Clone`, added to the known traits list by the derive work, was missing from them.)

## Documented: `io.exit` skips destructors and defers

The language has no unwinding, so `io.exit` cannot run the cleanup of its callers. It is now documented in
[STDLIB_IO.md](STDLIB_IO.md#ending-the-process-exit-exit_clean-run_status), with two additions: `io.exit_clean` (same
call, explicit name) and `io.run_status(f)`, which runs `f: fn() -> Int` to completion (destructors and defers run)
and then exits with its status. Tests `io_exit_drop`, `io_exit_skips_drop`. Not done: an `exit` that unwinds.

# Round 2: Markdown converter, in-memory database, JSON API server

Written as `examples/real/md2html.yx`, `minidb.yx` and `apiserver.yx` (about 400, 570 and 500 lines).

## Fixed in round 2

- **`kv` had no delete or key listing.** `kv.delete(store, key)` (a tombstone record) and `kv.keys(store)` were added
  ([STDLIB_KV.md](STDLIB_KV.md); test `std_kv`). The database needed them to purge saved tables.
- **`std.http` could only GET and POST.** `http.put_json` and `http.delete` were added (test: the API server's client).
- **`yerux run file.yx a b` ignored the arguments.** The program saw an empty command line. Now
  `yerux run file.yx [flags] -- a b` passes them (`tests/run_args.sh`).
- **`==` on a call result gave a misleading error.** `text.to_upper(s) == "HEY"` said "cannot compare values of type
  String" (Strings are comparable) and then blamed the other operand. It now says that the left side is a String value
  that is not a variable, and suggests `let` first or `.eq` (test `eq_on_temporary` (was `e1410_eq_on_temporary`, an error test until `f(x) == ".."` was accepted in round 25b)), like `<` already did.

## Open in round 2 (minimal cases)

1. **Fixed: `if` and `match` expressions.** `let x = if ok { 1 } else { 2 }` and `match` with bare-expression arms are
   values now (book chapter 4, SPEC; tests `if_expr`, `e1500_ifexpr_no_else`, `e1501_ifexpr_branch_no_value`).
2. **Fixed: a borrowed list element can be named.** (`let line = lines.at(i)` now borrows the element until the end of the block; tests `borrowed_elem`, `e1502_borrowed_elem_frozen`, `e1503_borrowed_elem_move`.) Was: A borrowed list element cannot be named. `let line = lines.at(i)` is "cannot move 'lines.at(..)' out of its
   List"; the only ways are `String.from(lines.at(i))` (a copy) or passing `lines.at(i)` straight to a `view`
   parameter. Every loop over rows of a table copied each row or went through a helper taking `view Table`.
3. **Fixed: dropped `JoinHandle` in a loop.** A handle owned by a loop body and not joined or moved by the end of
   the iteration is now a compile error that explains that dropping a handle joins its worker, and a
   `List<JoinHandle<T>>` is allowed (start N workers in a loop, `push(move h)`, join after the loop; handles left in
   the list are joined when it drops). Tests `thread_handles_list`, `e1414_joinhandle_dropped_in_loop`.
4. **Fixed: struct-literal shorthand.** `Task { title, tags }` now means `Task { title: title, tags: tags }`, with the
   same move rules as the explicit form (tests `struct_shorthand`, `e1412_struct_shorthand_move`).
5. **Fixed: raw string literals.** `r"..."` and `r#"..."#` (any number of `#`) are verbatim: no escapes, no
   interpolation, no doubled braces, so JSON and regexes read as written. One line only. Lexer in Rust and mirrored in
   `selfhost/lexer.yx` and both formatters (tests `raw_string`, `e1413_raw_unterminated`).
6. **Fixed: `std.args` is thin** (`parse_with` + typed accessors, see STDLIB; test `std_args_schema`). Was: Options only take the `--key=value` form (`--title TEXT` is a positional), the first
   positional word lands in `subcommand`, and there is no typed accessor.
7. **Partly fixed: the "String has no method" error now points to the `std.text` function of that name** (test `e1505_string_method_in_std_text`; `lines`/`to_upper` are methods already). Was: Methods versus functions are inconsistent. `s.split(..)` and `s.trim()` are methods but `s.lines()`,
   `s.to_upper()` and `s.is_alnum` are `text.lines(s)`, `text.to_upper(s)`; the error ("String has no method 'lines'")
   does not mention `std.text`.
8. **Fixed: `list.remove(i)` / `list.pop()` as a statement drop the element** (test `list_discard`). Was: A removed list element must be used. `list.remove(i)` as a statement is "a String is created and immediately
   discarded (memory leak)"; write `let gone = list.remove(i)`. Same for `list.pop()`, which also returns the element
   itself rather than an `Option` (an empty list panics).
9. **Fixed: no cascade after the `==` error** (test `eq_temp_no_cascade` (was `e1504_eq_no_cascade`, an error test until round 25b)). Was: The cascade after the `==` error. The fixed message is followed by a second error about the right operand
    ("'word' is a String and is not copied") that is a consequence of the first.


# Round 3: CSV report, word counter and mini echo

Written as `examples/19_csv_parser.yx`, `examples/20_word_count.yx` and `examples/21_mini_echo.yx`.

## Open

### Updating a map value through `vals.at` needs a read and a `set`

```yx
let entry = counts.find(word)
if entry >= 0 {
  counts.vals.at(entry) = counts.vals.at(entry) + 1
}
```

The checker rejects the assignment ("cannot assign to 'counts.vals.at(..)' directly") and suggests
`l.set(i, value)`. The word counter spells the update as `let next = counts.vals.at(entry) + 1` followed
by `counts.vals.set(entry, next)`. This is the ordinary increment idiom, so the diagnostic could name the
`counts.vals.set(entry, next)` form for a map.

### `split_ws` is a free function while the other token helpers are methods

```yx
for token in line.split_ws() { print(token) }        // no method 'split_ws'
for token in text.split_ws(line) { print(token) }    // needs `import std.text`
```

`line.lines()` and `line.trim()` are methods, but splitting on arbitrary whitespace requires importing
`std.text` for one call. The word counter mixes the two styles because of this.

### `read_line`'s `Result<Option<String>, IoError>` needs two nested matches

```yx
match io.read_line() {
  Ok(Some(line)) => { print(line) }
  Ok(None) => { print("eof") }
  Err(e) => { print("{e.message}") }
}
```

The combined pattern is rejected: "cannot look inside an owned payload in `match move`". The echo loops
through `match io.read_line() { Ok(line) => match line { Some(body) => .., None => break }, Err(e) => .. }`.
The help says to bind and match the name, which is exactly the extra level of nesting.

### `std.csv` reports no parse error

```yx
let rows = csv.parse(String.from("\"unterminated,field\n"))
// rows.len() == 1, rows.at(0).at(0) == "unterminated,field"
```

`parse` returns `List<List<String>>`, so an unbalanced quote is accepted as field data and an oversized
input (over 16 MiB or 100000 cells) silently becomes an empty list. The report cannot tell malformed CSV
from an empty file. A `Result` or at least a parsed/error flag would let a real importer explain the problem.
Also, `csv.write` always ends every record with CRLF, including the last one, so a write→parse round-trip
returns the data but not the exact input text.

# Round 4: JSON linter, directory inventory and meal planner

Written as `examples/22_json_lint.yx`, `examples/23_directory_inventory.yx` and `examples/24_meal_planner.yx`.

## Open

### There is no `std.json`, only the example CLI

`docs/JSON.md` describes `examples/real/json/`, but importing `std.json` fails: the embedded modules contain no
JSON reader or writer. A program that needs to validate or read JSON must either copy the 340-line tree codec or
hand-roll a scanner, as `22_json_lint.yx` does for validation and counting. A `std.json` module (at least string
escaping and a `Value` enum) would let the example reuse the standard library instead of duplicating grammar.

### A `Text` literal has no `String` methods

```yx
let pad = "  ".repeat(depth)
```

This reports "type Text has no method 'repeat'" and then a cascade of "cannot infer the type parameter T of
'std__fmt_val'" errors in every `print` that uses `pad`. The fix is `String.from("  ").repeat(depth)`, but the
first diagnostic does not say so, and the cascade hides the one real error. A `Text` literal looks like a
`String` everywhere else (interpolation, `push_str`, `view String` parameters).

### Every ordinary string is a format string, including diagnostics

```yx
return Err("expected ',' or '}'")
```

This is "a lone `}` in a string"; the escape is `"}}`". The JSON linter has to write `"expected ',' or '}}'"`,
which reads like an unbalanced literal in the output. A raw string avoids it, but the same rule made the
earlier CSV example avoid braces in messages. Error text that contains JSON syntax should not need doubling.

### File-existence helpers are split across `std.io` and `std.fs`

`io.file_exists(path)` exists, `fs.file_exists(path)` does not (the `std.fs` name is `fs.exists`, and
`fs.is_file`/`fs.is_dir` follow symlinks). The inventory example first used the `fs.` spelling and got a list of
40 public items without a hint that `exists` is the one it wanted; the docs table in STDLIB_IO lists
`io.file_exists` and a later section introduces `fs.exists`.

# Round 5: beginner mistakes in the error tests

## Open

### `=` in an `if` condition reports a missing `{`

```yx
fn main() {
  var x = 1
  if x = 2 {
    print("dos")
  }
}
```

The diagnostic is `error: expected '{'` pointing at the `=`, and it never
mentions `==`. A beginner who wrote an assignment where a comparison belongs
is told to add a brace, which sends them looking in the wrong place. Test
`e2019_assign_in_if`.

## Fixed

### Fixed: a missing return said "a Int" and gave no next step

```yx
fn double(n: Int) -> Int {
  let result = n * 2
}
```

The message is now `error: function 'double' must return an Int on every path`,
with the article chosen from the type name, and it carries
`help: add a 'return' on every path, so every branch produces a value`. Test
`e2004_missing_return`.

### Fixed: a value returned from a function without `->` had no hint

```yx
fn log() { return 1 }
```

The error `this function returns no value` now names the function and gives
both fixes: declare its result type with `-> Int` (the type of the returned
value) or remove the value. Test `e2012_return_from_void`.

## Round 26: differential fuzzing, Rust against self-host

Seed 261000 (2400 cases) of `tools/fuzz/fuzz_selfhost.py` plus a `check` of every program in `tests/`,
`examples/` and `selfhost/` with both compilers.

268. **A temporary made for `==` or for a `view String` parameter was evaluated once per statement.** In the Rust
     compiler `while next(n) == "a"` called `next` once, before the loop, and never ended; the right side of
     `&&` / `||` and an `else if` condition ran their call even when they should not run; and a `Text` variable
     lent to a `view String` in a `while` condition was copied once, so the loop never saw it change. *Fixed:* the
     hidden variable belongs to the expression. Test: `tests/temp_in_condition.yx`.
269. **Self-host lacked what the Rust compiler had just gained** (`==` on a `String` call result, `Text.eq` /
     `Text.cmp`, which text constants need). *Fixed.* Tests: `tests/string_temp_compare.yx`, `tests/const_text.yx`.
270. **Self-host accepted programs the Rust compiler rejects.** *Fixed:* integer literals used as `Float`
     (`g(2)`, `a + 1`), owned values discarded by a statement, Bool columns of a tuple `match`, `link ""`,
     `extern` parameter types, missing or extra trait methods, overlapping `Drop` and generic impls, `spawn`
     outside `scope`, unknown types, oversized arrays and float literals, range bounds outside `Int`, `for mut`
     over a `let`, `var x = list.at(i)`, nested patterns in `match move`, a misspelled receiver variable and a
     missing `main` (these two printed `codegen: ..` messages).
271. **Still accepted by self-host only** (pending): range flow ("may be outside `Int<a..b>`", `e760`-`e788`,
     `e1978`) and range exhaustiveness (`e772`); `comptime` errors `E-K1`/`E-K3`/`E-K6` (`e50`, `e51`, `e54`,
     `e966`, `e1027`, `e1028`); the same variable twice in one call (`e707`, `e736`); a second trait bound or a
     forwarded bound (`e1972`, `e1973`); moves through closures and `dyn` (`e726`, `e1019`, and a `move` closure
     capturing an already moved value); `.at(i) = v`, which has the same AST as `[i] = v` (`e1513`); `e1033`,
     `e1514`, `e2059`, `e729`, `e738`, `e741`.
272. **Still rejected by self-host only** (outside its subset): `Ptr` methods (`ptr_rw`, `ptr_null_read`,
     `pe_ffi`), `Option` / `Result` combinators such as `and_then` (`option_result_methods`), the HTTP server
     programs (`http_server_*`, `std_extra_server`, `std_http_util`) and `eq_left_call_non_string`.
273. **Diagnostics that still differ** (both reject): `Char.x()` / `List.x()` unknown associated functions and
     calls of unknown functions end in a `codegen:` message; a few parse errors name another expected token;
     a late `import` prints the internal `error:@:late-import`.

## asmvm, elevator, libshelf, orderbook, buildplan (`examples/real/`)

### 274. Fixed: a list or module function called as a method gave no way forward

`l.any(f)`, `l.sort_by(f)` and `rng.range(0, 4)` (with `import std.rand`) only said there is no such
method. The help now names the function: `iter.any(list, ..)`, `sort.stable_by(list, ..)`,
`rand.range(value, ..)`. Tests `e2347_list_module_function`, `e2348_module_function_as_method`.

### 275. Fixed: a `Box<dyn Trait>` passed where `dyn Trait` is borrowed did not mention `.get()`

Test `e2349_boxed_dyn_argument`.

### 276. Fixed: `for (a, b) in pairs` only said "expected a name"

It now says a `for` loop takes one name and shows `p.0` / `p.1`. Test `e2350_for_tuple_pattern`.

### 277. Fixed: `for k in map` did not say how to visit a map

The help shows `m.keys.at(i)` (and `s.items.keys.at(i)` for a set). Test `e2351_loop_over_map`.

### 278. Fixed: handing an owned variable to a field of the same name

`Node { name }` suggested only `move name`, and `Node { move name }` then said "expected a name". Both now
give `name: move name`. Tests `e2352_shorthand_owned_field`, `e2353_move_in_shorthand`.

### 279. Open: two fields of one struct cannot be lent to the same call

`fill(self.asks, self.trades)` reports "'self' appears twice in the same call" although the fields are
disjoint. `examples/real/orderbook` returns the matches and books them afterwards.

### 280. Open: an `Option` of an owned value cannot be moved out of a field

There is no `Option.take()`, and `move` of a `mut` place is rejected, so `examples/real/libshelf` clones
the borrower and then assigns `None`.

### 281. Open: `std.cli` accepts a misspelled subcommand as a positional argument

`tool frobnicate` parses with `ok(m)` true and an empty `subcommand(m)`. This follows the documented rule
(the first positional that names a subcommand selects it), so each program rejects the word itself.

### 282. Open: `match` has no string patterns

A command dispatcher is an `if`/`else if` chain (`examples/real/asmvm`). The diagnostic already says so.

### 283. Fixed: LSP rename broke the short form of struct literals

Renaming the variable in `Line { number, words }` rewrote the field too ("missing field(s) in Line: number"),
and renaming the field left the literal untouched. The edit is now `number: new` or `new: number`. Found by
`tests/lsp_real.sh` on the new programs; test `renaming_a_local_keeps_the_field_of_a_struct_shorthand`.

# Round 6: doc-test runner and guide/book audit

## Fixed

### 285. `tests/doctests.sh` skipped comparing ```` ```output ```` blocks

`tests/doctests.sh` wrote each `.yx` snippet to a per-document subdirectory
(`$tmp/d<n>/<id>.yx`) while writing the adjacent ```` ```output ```` block to
`$tmp/<id>.out`. Because `[ -e "$b.out" ]` checked `$tmp/d<n>/<id>.out`, the
runner never compared actual stdout against any ```` ```output ```` block and
reported 129 passes without verifying output. Writing `.out` into `ddir`
restores stdout verification across `docs/GUIDE.md`, `docs/STDLIB.md`, and
`docs/book/*.md`.

### 286. Stale cross-target, DWARF, and version claims in `GUIDE.md` and `docs/book`

Running every snippet and CLI example on v1.1.0 showed that all `yx`/`yerux`
blocks compile and match their outputs on both backends, while prose and shell
examples in `docs/GUIDE.md` and `docs/book` (`01-getting-started.md`,
`14-stdlib.md`, `15-concurrency.md`, `16-tools.md`, `17-windows-and-targets.md`)
still stated `v1.0.0`/`0.9.0-rc1`, `yerux-0.2.0.vsix`, missing native DWARF, and
compile-time rejection of `std.io` and threads on `--target windows` and
`--target aarch64` (e.g. `tools/copy.yx` rejecting `std__io__fill`). Updated to
match v1.1.0 and replaced the obsolete Windows rejection with the current
`examples/23_directory_inventory.yx` (`std__fs__symlink`) diagnostic.


## Stdlib audit (kiro-1)

### 287. Open: `unicode.is_letter` omits the main CJK Unified Ideographs block

```yx
import std.unicode
fn main() { print(unicode.is_letter('界')) }  // prints: false
```

`is_letter` covers Latin, Greek, Cyrillic, Indic scripts, Hangul syllables (U+AC00–U+D7A3), and Extension B
(U+20000–U+2FA1D) but misses the main CJK block (U+4E00–U+9FFF, codepoints 19968–40959). The function is
documented as "curated ranges, not a full Unicode database" so this is expected scope, but the gap is not
called out in the docs. `docs/UNICODE.md` now notes the gap and the workaround. Test: `tests/std_unicode.yx`.

### 288. Open: importing an unused stdlib module with `import std.fs` pulls in `std.sort` and can produce a
misleading borrow-conflict error pointing at `sort.yx:303`

```yx
import std.fs
import std.io
import std.net

struct Store { items: List<Int> }
fn dispatch(store: mut Store, body: view String) -> (Int, String) { ... }
fn handle(peer: view net.TcpStream, store: mut Store) { ... }
fn main() { ... }
```

Compiling the above with `import std.fs` active (even though none of its APIs are called) produces:
```
error: 'store' appears twice in the same call and one use modifies or moves it
   --> <std>/sort.yx:303:28
```
Removing the unused `import std.fs` makes the error disappear. The root cause is that the error checker
reports the conflict using the location of the closure in `sort.upper_bound` (which `std.fs.read_dir` uses),
not the location in user code. Workaround: remove unused `import std.fs`. Discovered while writing
`examples/real/http_api.yx`.

### 289. Open: `std.path.relative` not documented in `docs/STDLIB.md`

`path.relative(from, to) -> Result<String, String>` exists in `stdlib/std/path.yx` and is tested in
`tests/std_path_complete.yx` but was missing from the `std.path` section of `docs/STDLIB.md`. Fixed in this
audit: the function is now listed with its behaviour note (both paths must be absolute or both relative).

### 290. Open: no tests for `std.hex`, `std.fmt`, or `std.path` core functions

The modules had no dedicated test files. Added: `tests/std_hex.yx`, `tests/std_fmt.yx`, `tests/std_path.yx`
(covering `encode/decode`, all formatting helpers, all path predicates and transformations). Panic-boundary
tests added: `tests/std_fmt_panic_base.yx`, `tests/std_fmt_panic_fixed.yx`,
`tests/std_math_panic_clamp.yx`, `tests/std_math_panic_isqrt.yx`, `tests/std_rand_panic_range.yx`.

### 291. Fixed: self-host dropped the location of a panic raised inside an imported module

Self-host had one file name for the whole program: a panic in `std` printed no `at` line (or the user's file with
the module's line). The resolver now marks the positions of imported modules and the location table names each file
like the Rust compiler (`<std>/math.yx`, or the path beside the entry). Test: `tests/mod_panic`. Left over: inside a
`yerux.toml` project Rust prints the absolute module path, self-host the path beside the entry.

### 292. Fixed: `tests/http_server_fuzz.yx` panicked when built by self-host

`split` built each piece with the checked `slice`, and `push_slice` checked character boundaries too, so a
separator that cut a multi-byte sequence stopped with `String.slice start is not a character boundary`. The Rust
runtime copies the bytes. Both self-host helpers now check only the byte range (`lines` and `trim` stay checked, as
in Rust). Test: `tests/split_non_utf8.yx`.

### 293. Fixed: self-host ran out of memory on any program that imports `std.json`

Cloning a recursive type was expanded inline, once per level, without end. A type already being cloned now calls an
emitted `sc_clone_value_N` function. `examples/real/{jql,jsonq,kvstore,taskmgr,tmpl,httpsuite}` build and behave
like the Rust build.

### 294. Fixed: `yerux-self check` took minutes on its own sources

Two quadratic walks: `types.yx` rescanned the whole tree on every query for a narrowed type (73% of the code
generation time), and `lexer.yx` recounted lines from the top of the file for every interpolation and the column
from the start of the line for every token. `check selfhost/codegen.yx` went from 198 s to 7 s (80 MB).

### 295. Open: the self-hosted `fmt` rewrites string literals inside an interpolation

`print("a {id("")}|{id("v")}")` comes out of `selfhost/fmt` as `print("a {id(" ")}|{id(" v ")}")`, which still
compiles and prints something else. The Rust `yerux fmt` leaves the line alone. Workaround: bind the call to a `let`
before interpolating it. Found while writing `selfhost/ir.yx`. The CLI and LSP wrappers now reject the changed
output. Running the standalone formatter directly still reproduces the bug.

### 296. Open: self-host diagnostics still differ from the Rust compiler on some error programs

Checker errors carry notes and help lines, underline whole expressions and point at declarations, written types
and statements: the light parity set went from 72 to 159 identical programs (of 438). Still different: errors of
the resolver (private or missing module items) and of `impl` blocks have no position, unary operators are not
underlined, the lock-wait chain, `Text` method, closure and type-parameter notes are missing, and the later errors
of some programs are not reported.
For example, `pub const N = 3` is rejected with `pub-const-untyped` by selfhost, while Rust explains that
the declaration needs an explicit type. Reproduced by the negative example in
[book chapter 13](book/13-modules.md).

### 297. Open: the self-host rejects calling a function that shares its name with a local variable

`let twice = 5; print(twice(twice))`, with `fn twice` declared, prints 10 with the Rust compiler; `yerux-self`
reports that `twice` is a variable and cannot be called. Workaround: rename the variable. Found in `selfhost/x64.yx`.

### 298. Fixed: the self-host tree gave no position for `for` or for a unary operator

The linked tree carried `Pos` on expressions but not on `for` statements or on `-x` and `!x`, whose panic
positions the Rust compiler reports. Both now carry one when building with columns: `for` at the keyword, a unary
operator from its sign. `selfhost/lower.yx` reads that `Pos` and searches the entry source line for older artifacts.


### 299. Fixed: the self-host did not type check statements after a `return`

`fn f() -> Int { return 1\n return true }` was rejected by `yerux check` (`expected Int but this is Bool`) and accepted
by `yerux-self check`, and the unreachable statements got no types, so `selfhost/lower.yx` refused such a program
(`a value of type ?`). The checker now goes on after a statement that leaves the block (no range needs proving there,
and a `break` or `continue` there does not reach its loop), as the Rust compiler does. The code generator also stopped
counting such a `break`: `while true { return 1\n break }` needs no `return` after the loop
(`tests/e2404_after_return.yx`, `tests/unreachable_break.yx`).

### 300. Fixed: the self-host rejected lending one field while changing another in a method call

`p.right.push_str(p.left)`, with two String fields of a `var p`, was accepted by `yerux check` and rejected by
`yerux-self check` (`'p' appears twice in the same call`): it counted the loans of the built-in String methods by
variable, as for a call to a function. Like the Rust compiler, it now only rejects appending the very place that grows
(`cannot append 'p.left' here: it may be the string being modified`). `tests/append_other_field.yx`,
`tests/e2405_append_own_field.yx`.

### 301. Fixed: `swap` on a `List<Bool>` corrupted the list with the native backend

`List<Bool>` packs one byte per element, but the native lowering of `swap` (`list_method` in `src/ir.rs`) loaded and
stored whole words: with `[true, false, true, true]`, `swap(0, 1)` printed `false true false true` with `--native` and
`false true true true` with the C backend. It now moves one byte (`tests/list_bool_swap.yx`).

### 302. Fixed: linking a qualified call dropped its source position

In `main.yx`, put `import counter` on line 1 and
`fn main() { print(counter.total(3) + 1) }` on line 2, with `pub fn total(n: Int) -> Int { return n }`
in the adjacent `counter.yx`. `yerux-self build main.yx --emit-ast` rewrites the parser's
`Method(..., Pos(...))` to `Call(counter__total, [Int(...)])` (names decoded for readability).
Consequently the checked addition points at column 13 (the enclosing `print`) in the lowered IR,
while `yerux ir main.yx --full --no-opt` points at column 19 (the qualified call).

The early return in `selfhost/resolve.yx`'s `linked_node` should carry the trailing `Pos` into the
rewritten `Call` or `Var`, letting the normal `Pos` handling attach the calling module as needed.
The linked artifact also lacks an ordered source table. Its per-node module tags identify where
instructions came from, while a source table in import discovery order is needed for Rust's file
numbering and entries with no emitted positions.

Fixed: `linked_node` carries the `Pos` into the rewritten node, and the repro gives the same IR as `yerux ir`
(`tests/lower_ir/qualified_call.yx`). The ordered table of source files landed separately in
[friction 309](#309-fixed-the-linked-tree-had-no-ordered-table-of-source-files).

### 304. Fixed: the self-host name lists did not match the library

`yerux-self` lists the built-in methods and functions by hand. It denied `s.hash()`, answered `sqrt(x)` with a bad
argument with `function 'sqrt' does not exist`, could not compile a reached `todo()` or `unreachable()`, and accepted
names the Rust compiler does not know (`list.first()`, `s.rfind()`, `drop(s)`, `list.map()`).
`tests/selfhost_names.sh` now asks both compilers about every name the Rust checker and the library mention and fails
on a name only the self-host denies. What the library declares is no longer written by hand: `selfhost/gen_names.sh`
reads it from `stdlib/prelude*.yx` and `stdlib/std` into `selfhost/names.yx`, and the same test fails when that file is
stale; only what the compiler itself builds in is still listed in `types.yx`. Still accepted only by the self-host: `chunks`, `windows`, `split_at` with
no arguments, `copy` and `slice` on a List<String>.

### 305. Fixed: the self-host accepted invalid declarations

Found by writing one program per Rust error message the self-host did not have (plan 2.0, H5). `yerux-self check`
accepted a struct or enum that contains itself, `impl Copy`, a trait implemented twice, a generic `main`, `[value; N]`
over a value that owns memory, and an impl whose method does not match the signature its trait declares. All are
rejected now with the Rust compiler's message (`tests/e2407_struct_contains_itself.yx` to `tests/e2417_*`).
A second batch closed the same kind of hole in `match`: a name bound twice in a pattern, `name @ pattern` moving an
owned value, `match` on a Float, a struct or a tuple that owns memory, and `match mut` on a temporary were accepted
(`tests/e2418_*` to `tests/e2429_*`).
A third batch: `step` over a list, loops over a temporary slice or `chars()`, and `?` inside `defer` were accepted;
`panic` with two arguments, `*` on an Int, operators on a type parameter and `unchecked` of a Text came out as
`codegen:` internal errors; the numeric messages differed (`tests/e2430_*` to `tests/e2445_*`).
A fourth batch of calls: a bare `return` where a value is due, an undefined function with `__` in its name, a missing
static function of a struct and a generic function used as a value now give the compiler's errors
(`tests/e2446_*` to `tests/e2456_*`).
A fifth batch: owned tuple assignments, a generic struct's function without type arguments, `List { .. }`, a repeated
loop label, an array of nothing, a field moved out of a temporary, `with` without a closure literal, `slice` of a
`List<String>` and calls to `__parallel_range` were accepted or worded otherwise, and the second errors of a
mistyped closure were missing (`tests/e2457_*` to `tests/e2476_*`). A name imported twice, a module used as a value
and an untyped `pub const` no longer print the resolver's internal codes, but they still carry no position, like the
other errors of the resolver.
A sixth batch: a name imported twice, a module used as a value, an untyped `pub const`, an unqualified name of an
imported module and a missing module now carry their position and notes (the last one used to print only a line of the
driver). Methods that do not exist on numbers and function values, struct literals of `Shared` and the other runtime
types, misused `JoinHandle`s, `impl` blocks on `List` and `String`, a value branch without a value and other programs
were accepted or came out as `codegen:` errors (`tests/e2477_*` to `tests/e2503_*`).
A seventh batch: indexing a number, `chunks` of one, `match move` over a tuple that owns memory, an or-pattern with
too many alternatives, slicing a number for a generic parameter and calling `__spawn_owned` with a stored closure were
accepted or came out as `codegen:` errors (`tests/e2504_*` to `tests/e2515_*`).
The C pipeline now reports a growing generic at the call that started its expansion and includes the recursive
call's line and instantiated type (`tests/e2569_generic_expansion.yx`). Its limit of 400 applies along an expansion
chain, while Rust counts instantiations across the whole program.
A literal zero step, including `0i64`, points to the offending expression. A computed zero step panics at the
step expression in the self-hosted C pipeline, matching the Rust backends
(`tests/e2567_step_zero.yx`, `tests/e2568_step_typed_zero.yx`, `tests/step_zero_runtime.yx`).

These messages of the Rust checker have no program in the self-host because none reaches them:

- `thread result packing requires a Box`: only accepted from the prelude, which always passes a Box.
- `Result is not available here`: `Result` is built in.
- `§ is not an enum`: the branch is taken only for names already known to be generic enums.
- `§ is not available for §`: every type a math function lacks is rejected earlier by its own message.
- `type § has no methods`: every receiver tried gets `type § has no method 'm'` or `expected a variable or a field`.
- `only a Box can be dereferenced`: `*x` and `x.get()` are rejected earlier.
- `cannot bind '§' here`: the owned patterns that would arrive there are rejected earlier (tuples that own memory,
  `name @ pattern`, payloads taken apart).
- ``the `Drop` bounds for § depend on its own destructor``: a bound only asks about type arguments, which are smaller
  than the type itself.

The last five rest on the programs tried and on reading the checker, not on a proof.

### 306. Fixed: the self-host typed every `x.show()` as `String`

With `struct C { n: Int }` and a method `fn show(view self) -> Int`, `let s: Int = a.show()` passes `yerux check`
and the self-hosted checker rejected it: it took the name for the one of `Show`. A `show` the type defines now wins
(`tests/self_user_show.yx`).

### 307. Fixed: the self-host did not know what a `-> Self` method returns

With `fn new() -> Self` in `impl C`, `let d: Int = C.new()` is rejected by `yerux check` (`expected Int but this is
C`). The self-hosted checker accepted it and left the type unknown, which later stages reported as `type ?`. `-> Self` is now
the type of the impl (`tests/e2600_self_return_type.yx`).

### 308. Fixed: the position of a call on a parenthesised receiver differed in the self-host

In `(n + 1023).to_uint64() * 5u64` the Rust compiler places the method and the product where the receiver starts, and
the self-hosted parser one column before, at the parenthesis. Only a checked operation's position shows it.
The parser now starts the postfix expression where the group's inner expression does, and `lower.yx` no longer
corrects for it (`tests/lower_ir/parenthesized_receiver.yx`).

### 309. Fixed: the linked tree had no ordered table of source files

`yerux ir` numbers source files in import discovery order. The linked tree previously tagged individual positions
with their module. That left `lower.yx` to number files by first use and omit imports without positions.

The resolver writes the `sources` line after `File([..])`, with tab-separated module names or package source paths.
`lower.yx` registers these entries before lowering, with the entry source at index 0.
`tests/selfhost_sources.sh` checks the resolver's table. `tests/lower_ir/source_order.yx` checks nested imports and
a file with no emitted positions against Rust IR, including the file indices in location records.

### 310. Fixed: cloning an array of owned values could crash the compiler

`fn f(b: view [String; 100]) { let c = b.clone() }`, and the clone of an array whose element does not implement
`Clone`, ended in `internal error: entered unreachable code` (`src/check.rs`) instead of the error that had just been
reported: the failed rewrite left a literal behind and the checker went on into it. It stops there now
(`tests/e2501_clonebig.yx`, `tests/e2502_clonenc.yx`).

### 311. Fixed: the self-host could not compile an or-pattern that moves owned payloads

`match move e { E.A(s) | E.B(s) => {} _ => {} }` with `String` payloads passes `yerux check`; `yerux-self` answered
`codegen: owned or borrowed bindings in alternative patterns`. The binding is now declared empty (with its cleanup) and
filled by the alternative that matched (`tests/selfhost_or_owned.yx`).

### 312. Fixed: the self-host accepted copies of owned arrays and changes through immutable `match` bindings

`let u = c` with `c: [String; 2]` (two owners of the same strings), and changing a name bound by `match move x` or by a
`match` over a temporary, passed `yerux-self check`; `yerux check` rejects both. Found while comparing error counts for
H6 (`tests/e2516_array_of_strings_copy.yx`, `tests/e2517_match_move_binding_immutable.yx`,
`tests/e2518_temporary_match_binding_immutable.yx`).

### 313. Fixed: the self-host accepted programs `yerux check` rejects (found by the H7 differential fuzzer)

`print` of a `List`, a `Box` or a function name, `match` over a sized integer, a function name left alone as a statement,
`Map<Float, V>.new()` and other keys without `Hash`, and a `struct`, `enum`, `trait` or alias named like a built-in type
passed `yerux-self check` (some then stopped in code generation with `codegen: ...`). Functions that the built-in types
do not have (`Int.new()`, `Char.from(..)`, `List<Int>.len()`) stopped in code generation without a diagnostic. Seeds
700000 and 711000 of `tools/fuzz/fuzz_selfhost.py`, 300 cases each (`tests/e2519_*` to `tests/e2530_*`).

### 314. Fixed: `yerux check` accepted the same variant twice when the matched enum owns memory

A `match` over a copyable enum rejected a repeated arm (`variant 'A' is matched twice`); over an enum with a `String` or
another owned payload the second arm was silently dead code. Both report it now (`tests/e2522_owned_enum_arm_twice.yx`).

### 315. Fixed: more first-message differences and one valid program the self-host rejected (H7)

`a.eq(b)` on numbers, `Char` and `Bool` ended in `codegen: type ?` (a valid program); assigning to a call (`f(1) = 2`)
was accepted; `f<T>.x`, `String.name` and a temporary given to a `mut` parameter reported another error first; a boxed
`Bool` in an `if` condition said `expected Bool`; the library's `List` mutators (`sort`, `reverse`, `insert`, ..) on a `let`
list said `cannot modify` instead of `cannot lend .. as mut`. Found with the new semantic mutators of
`tools/fuzz/mutators_semantic.py` (seed 720000); `tests/e2531_*` to `e2536_*`, `tests/number_eq_method.yx`.

### 316. Fixed: valid programs the self-host rejected or could not generate, and four more accepted errors (H7)

`x.to_string()` on numbers, `Bool`, `Char`, `Text`, `String`, `List`, `Option`, `Result` and user types with `Show` was
rejected or stopped in code generation; `a.eq(b)` on `Char` and `Bool` too. Accepted without error: an unknown method of
an array, a literal given to a generic `mut` parameter, and a value that the range analysis could not follow through `/`
and `%` (`x = x / 10` under `match x { 1 => .. }`). Seed 730000 (`tests/e2537_*` to `tests/e2539_*`,
`tests/to_string_show.yx`).

### 317. Fixed: constant indexes, `for` variables lent as `mut`, and wording of built-in methods (H7)

`a[N]` with a `const N` past the end of an array, and a `for` variable (`for c in s.chars() { f(c) }`) given to a `mut`
parameter, passed `yerux-self check`; `x.hash()` on a `Float` stopped in code generation. The arity errors of the built-in
`List` and `String` operations read `'at' expects 1 argument(s)`, and a generic enum names its arguments
(`enum Option<Int> has no variant 'len'`). Seed 740000 (`tests/e2540_*` to `tests/e2544_*`).

### 318. Fixed: four more crashes in code generation and the place of a mistyped assignment (H7)

`Self.f()` outside an `impl` of a trait, `for x in box`, `Slice<T>.f()` and a call on a `Float` stopped in code generation
with `codegen: ...`; now they report what `yerux check` does. A value of the wrong type in `i = i + 1.5` is drawn where it
is written and named by its first variable. Seed 750000 (`tests/e2545_*` to `tests/e2548_*`).


### 319. Fixed: generic impl field access loses the type returned by a generic method

The Rust checker and both Rust backends accept the reduced case below; `yerux-self` fails with
`codegen: method eq on ?`. The cause is in the self-hosted type checker, before code generation: `self.items` has type
`List<T>`, and member inference correctly substitutes `List<T>.at`'s result to `T`. Then `infer_field` receives `T`
as the receiver of `.name`. Since `shape_index` only resolves declared concrete shapes, it cannot find a shape for
the symbolic type parameter `T`; it returns `?` without retaining the pending field access. The subsequent `.eq(n)`
therefore has an unknown receiver and codegen rejects it. This checker does not re-check the generic method body for
each concrete `Bench<Rec>` call, so codegen cannot reliably recover the field type from an instantiation after the
type information has already been discarded. A complete fix needs deferred field resolution (or equivalent generic
body checking against concrete substitutions), not just a codegen fallback. The related `.name.len()` form fails the
same way. Repro: `tests/selfhost_generic_impl_field.yx` (Rust backends pass; the self-hosted compiler rejects it and
it remains `rejects` in `tests/selfhost_parity.known`).

Fixed in `selfhost/codegen.yx` (`node_type`): the type of a field of a type parameter, and of a method called on it, is read
from the concrete type of the receiver when the instance is generated, so no deferred resolution is needed in the checker.

```yerux
struct Rec { name: String }
struct Bench<T> { items: List<T> }
impl<T> Bench<T> {
  fn has(view self, n: view String) -> Bool { return self.items.at(0).name.eq(n) }
}
fn main() {
  var b = Bench<Rec> { items: List<Rec>.new() }
  b.items.push(Rec { name: String.from("x") })
  print(b.has("x"))
}
```
### 320. Fixed: the three open first messages of the parser (H7, batch 5)

`Option.label` / `Result.foo(1)` without type arguments now ask for them (`cannot infer the type argument(s) T of
Option.label`) and `String.at` reads `type String has no method 'at'`, as `yerux check` does. `expected '{'` vs
`missing '{'` was not a parser difference: the driver appends the prelude when the source names `Map`/`List`, which
moves the point where the braces run out. Seed 760000 (250 cases, 235 matched) leaves 14 first-message differences open:
`Box<..>` field/method access, `Int.new`/`Int.from` read as an array type, `Result` without `.Variant`, a missing `)`,
a `const` computed from a non-literal, and the `Int<0..99>` range shown in `Option<..>`. Tests `tests/e2549_*` to `tests/e2551_*`.

### 321. Fixed: the 14 open fuzz differences of seed 760000 (H7, batch 6)

`yerux-self check` now rejects what `yerux check` rejects in these groups: a field of a `Box`, `List`, number, `Bool`, `Char` or
`Text` (`type Box<Point> has no fields`), a method `Box` does not have, `Box`/`Ptr` written without a type argument (the parser,
unless the program defines its own `Box`), `[Int; 3].new()` (one error, the missing variable `Int`), `Option`/`Result` named
without `.Variant`, a name that is no struct followed by `{ id: 1 }` (`f(id { id: 1 })` closes at the name), `Point {,}`, a
Float in a `const` initializer, `==`/`!=` on a type parameter without the `Equal` bound, and `Map<Int, Int>.new(5)` naming the
full type. Type parameters, `Option` and array literals hold plain `Int` for a value of `Int<lo..hi>`. A compile-time panic
(`integer overflow in addition`) on `a <= 9223372036854775807` in a condition is gone. Tests `tests/e2552_*` to `tests/e2566_*`.
Seed 760000 now has 0 first-message differences; seed 770000 (250 cases) shows 10 new ones (`import` after a declaration, a
non-constant range bound, missing patterns of a tuple/variant payload, `dyn Trait` outside `Box`, `to_string(x)` arity, the
literal bound of `Int<..MAX-1>`).

### 322. Fixed: eight of the ten open fuzz differences of seed 770000 (H7, batch 7)

`yerux-self check` now names `missing \`fn main()\`` first when a program has no `main` (it was only found after code generation),
keeps `Int<{}` as a range-bound error, accepts `dyn Show`/`dyn Hash` as traits (and reports `Equal`/`Ordered`/`Clone` as not
object-safe), counts the arguments of `x.to_string(a)`, spells a variant that holds a function `Run(_)`, reports `import(..)` in
a body as a late import, says `'t' is a Team and is not copied` for an owning struct used in arithmetic, and builds the witness
of a tuple `match` like the Rust checker (first variant of an uncovered enum column, `true` before `false`). Still open: the
literal-range wording of `i = i + 9223372036854775808` (Rust names the range of `i`), and `fn f` defined twice in a program with
no `main` (the parser stops at the duplicate before `missing fn main()`). Tests `tests/e2567_*` to `tests/e2577_*`.

### 323. Fixed: `std.net.read` is a single socket read, not a complete request read

The HTTP router example needs to assemble a header until `\r\n\r\n`; one call to `net.read(stream, limit)` returns only
the bytes from one `read(2)` call. TCP can split a request header across reads, so parsing that returned string directly
can miss the request target or reject a valid request. `net.read_into` has the same one-read behavior.
`std.net.read_until` now reads through a delimiter with a bound and retains any over-read bytes in the stream;
`read_exact` consumes exactly a requested byte count, including buffered bytes. Both report EOF and socket errors as `IoError`. `examples/26_http_router.yx` uses the bounded header reader,
and `tests/net_read_complete.yx` checks fragmented headers and subsequent body reads on C and native backends.
### 324. Fixed: the two differences left open by seed 770000 (H7, batch 8)

A literal past the end of `Int` next to a variable is read with the range the variable is known to hold, as the Rust checker
does (`does not fit Int<0..0>`), and it is underlined at the literal: the parser dropped the position of an unsuffixed big
literal. A function written twice is now a type-checking error instead of a parse error, so it is listed with the others and
a missing `fn main()` still comes first. Tests `tests/e2578_*` to `tests/e2582_*`.

### 325. Fixed: first differences of fuzz seed 780000 (H7, batch 9)

`yerux-self check` now says `'n' is a String and is not copied` for a `String` or `Box` used as a range bound or in
arithmetic, checks the signature of `impl Show` (`fn show(view self) -> String`), answers `Bool`/`Int` for `List.eq`/`cmp`,
names the element type in the arity error of `sort`, rejects a `String` method on a number (`type UInt64 has no method
'trim'`) and asks for `.name` after `Int<..>` in a value position. Still open (4 of 250 cases): calling a method of
`Map<Float, Int>` statically when its bound is unmet, two print/generic errors reported in another order, a lone `Map<` (the
driver appends the prelude), and the range of a negative literal past `Int`. Tests `tests/e2583_*` to `tests/e2589_*`.

### 326. Fixed: HTML escaping and shared worker queues

`std.text.escape_html` now handles HTML text and quoted attributes. The template
example in `examples/29_template_engine.yx` uses it for text nodes. Frameworks
still need separate validation or encoding for URL, script and style data.

The worker-pool example now gives cloned receivers of one bounded channel to its
workers. Dropping one clone leaves the others live. Dropping the last receiver
or calling `close()` on any endpoint stops new sends. Existing `select2` polls
two channels of the same element type. A future blocking selection across more
channels would need to register a waiter with each queue, recheck queues after
registration to avoid missed wakeups, and unregister after receipt or timeout.
The test-runner example in `examples/31_test_runner.yx` shows that generic traits and callback closures are sufficient
for a small runner, so it exposed no additional blocking friction.

### 327. Fixed: reading a JSON request body took a hand-written `match`; `json.Error` was not `Show`

A mini notes service (`std.http.server` router + `std.json`, GET/POST/DELETE) and a CLI with subcommands (`std.cli`)
both worked at the first try apart from small things. Fixed: `json.get(v, key)` and `json.as_str(v)` read an object
member without matching `Value.Obj` and calling `find` by hand (`tests/std_json_get.yx`); `json.Error` now implements
`Show` ("unexpected end of JSON at byte 3"), so `json.parse(text).unwrap()` and `{e}` work; the `std.http.server`
example in `docs/NET.md` did not compile (the `Summary` of `serve` must be used: `let _ = server.serve(..)`).

### 328. Partly fixed: small frictions of framework-style programs

- (Fixed) A JSON literal in a string needs `{{` and `}}` (`"{{\"text\": \"hi\"}}"`); `json.object(..)` and `json.member(..)`
  now build JSON values without embedding the literal in a string (`tests/json_object_builder.yx`).
- (Fixed) `match` on a `String` or `Text` takes string literal patterns, alone or with `|`, and needs a `_` or name arm
  (`tests/match_string_patterns.yx`, `tests/e2601_string_match_not_exhaustive.yx`). The checker turns each literal into
  `subject == "text"`, so the backends see nothing new. The self-host parses, checks and lowers it (C and native;
  `tests/lower_ir/match_string_patterns.yx` has the same IR as Rust, `tests/x64_yx/match_string_patterns.yx` the same output).
- (Fixed) `server.param(m, "id")` is an `Option<String>`: `server.param_or(m, "id", "")` returns the captured value or
  a fallback string. `tests/http_server/parse.yx` covers both branches; `examples/real/webkv/app.yx` and
  `examples/real/httpsuite/main.yx` use it instead of unwrapping captures. Showing an `Option` remains legal by design.
- The router is rebuilt inside `handle` for every request; a `Router` kept in the handler struct was not tried.

### 329. Partly fixed: form frameworks must parse encoded fields and collect validation errors themselves

`std.text.parse_urlencoded` parses `application/x-www-form-urlencoded` pairs, applies plus/percent decoding, validates
UTF-8, rejects NUL and malformed escapes, and preserves repeated keys and empty values (`tests/text_urlencoded.yx`).
`std.validation.Errors` now accumulates ordered `(field, message)` entries and can be returned through
`Result<T, Errors>`; `tests/validation_errors.yx` checks multiple errors in one pass. The remaining friction is integration:
`std.http.server.Request` exposes the body as a `String`, so applications still call the parser and map pairs into typed
fields themselves. Field-specific rules remain application-defined.
### 330. Fixed: three of the four differences left open by seed 780000 (H7, batch 10)

`yerux-self check` says `Map<Float, Int> has no function 'get'` when a method of an `impl` whose bounds are not met is called
on the type, gives no value to a generic call whose type parameter received two types (so `print` no longer complains about it
first) and reads a negative literal past `Int` with the range of the variable beside it. Still open: a stray `}` at the end of
a file that uses `Map` says `expected 'fn', ..` instead of `missing '{'`, because the driver appends the prelude after it.
Tests `tests/e2590_*` to `tests/e2592_*`.

### 331. Fixed: first differences of fuzz seed 790000 (H7, batch 11)

`yerux-self check` no longer rejects `Stack { items: List<Int>.new() }` (the element stayed unknown), names the element in
`List<String> has no function 'at'`, rejects `Option`/`Result` written without type arguments, treats a `match` on a number,
`Char` or text without a catch-all arm as not returning, and says `is not copied` for `-s` on a `String` and for
`let x: Int = value` when `value` owns memory. The fuzzer compares against `target/release/yerux` by default: pass
`--yerux target/debug/yerux` unless the release build is current. Tests `tests/e2593_*` to `tests/e2597_*`.

### 332. Partly fixed: web middleware configuration and access logging need application glue

Added `std.config` for validated TOML loading and typed getters with explicit environment-variable precedence, and
`std.log.configured` for minimum-level filtering and stdout/stderr selection. Tests cover TOML defaults, env overrides,
bad values and both logging sinks on C, native and ASan. Structured log fields and arbitrary sinks (files/callbacks)
remain application-specific; the config loader also requires callers to name each key and environment variable.

### 328 (point 1). Fixed: constructing JSON objects was verbose

Before this change, callers had to construct `json.Member` values and the `Value.Obj` variant directly. `std.json.member`
now copies a key into an owned member, and `std.json.object` wraps an ordered `List<Member>` as a JSON object. The
`tests/json_object_builder.yx` example builds and serializes a nested object and array on both backends.

### 333. Partly fixed: cookie sessions and handler tests needed an in-process HTTP client

`std.http.server.cookie` reads a named request cookie; `set_session_cookie` emits a constrained HttpOnly/SameSite cookie,
and `test_client(handler).request(raw)` dispatches one parsed request without sockets. `set_signed_session_cookie` and
`signed_session_cookie` add HMAC-SHA-256 authentication; `std.hash.hmac_sha256` provides the underlying primitive.
`examples/34_http_sessions.yx` shows cookie-backed state. There is still no server-side session store, expiry, `Secure`
policy, encryption, key rotation or replay protection; callers must protect and rotate keys and store session data safely.
Cookie names are capped at 256 bytes and values at 4096 bytes. The test client uses the same parser but does not simulate
real socket timing, connection state or worker behavior. Covered by `tests/std_http_server_helpers.yx` on C, native and ASan.

### 334. Fixed: first differences of fuzz seed 800000 (H7, batch 12)

`yerux-self check` asks for `.name` after `List<..>` in a value position, reports `print expects exactly 1 argument` at the call
and words the arity of `eq`/`cmp` on numbers, `Char` and `Bool` like `yerux check`. Still open (2 of 250 cases): a module item
check that Rust makes before a parse error, and `fn Clone` after a `derive`. Tests `tests/e2598_*` to `tests/e2600_*`.

### 335. Partly fixed: framework-style app composition

`examples/real/frameworkapp/` composes config, routes, validation, signed cookies and logging, with an in-process end-to-end test.
`std.http.server.form_urlencoded(req)` now validates the media type and decodes URL-encoded request bodies. The app still
spells out mapping pairs and config getters into domain structs; there is no schema-driven request binding or config-to-struct
loader. A design sketch for possible `FromForm`/`FromConfig` traits and derives is in [`REQUEST_BINDING.md`](REQUEST_BINDING.md).
The example uses one-request `test_client` calls and does not exercise socket lifecycle or multiple-worker behavior (see 333).

### 336. Fixed: findings of fuzz seed 810000 (H7, batch 13)

`yerux-self` rejected a valid program with `codegen: type ?`: `to_string()` on an impl's type parameter. It also accepted
`dyn Trait` as a generic argument of anything (`List<dyn Show>`, `Option<dyn Show>`), `l == 0` on a List, and
`show()` on a function's type parameter whose bound does not promise it. First messages now match `yerux check` for
a String or List next to a number or in `&&`/`||`, a variable called `print`, `Option()`, `Bool<..>`,
`List<String>.from`, and an unknown variant on an enum that owns memory. Still different: a wrong `Option.concat(..)`
and `Shared pop()` (both far-fetched fuzz inputs), a module item checked before a parse error, `fn Clone` after a
`derive`, and `x.show()` on a type parameter whose concrete type has no `Show` (rejected as `codegen: Show for Q`).
Tests `tests/e2602_*` to `tests/e2612_*`, `tests/generic_impl_to_string.yx`.

### 337. Fixed: remaining differences of seed 810000 and findings of seed 820000 (H7, batch 14)

`yerux-self` now reports, with the Rust compiler's message, notes and position, a type without `Show` that reaches
`to_string`, `show`, `{..}` or `print` inside a generic `impl` (it said `codegen: Show for Q`). It also matches
`yerux check` on the name of a generic struct used as a value (`Shared pop()`), `Option.concat(c)` with an owned
argument, `move` of a borrow inside a generic body, an `import` after the header next to a syntax error, and a stray
`}` in a program that uses `Map`. Still different (1 of 250 cases in seed 820000): Rust reports an unknown type such
as `fnInt` before the syntax error that follows it. Tests `tests/e2613_*` to `tests/e2621_*`.

### 338. Fixed: 37 failures of the `--fast` run with the selfhost driver

27 of them were one problem: `tests/run_all.sh` copied `target/selfhost/runtime`, which only a bootstrap refreshes, so
programs linked against old preludes (no `Shared`, channels, `thread_pool_new`, `Result.context`, closure
combinators). The runner now builds the runtime from the checkout. The other ten printed no `at file:line:col` under
`YERUX_LOCS`: the C backend only knew the positions of a plain build.

### 339. Added: `derive FromForm` and `derive FromConfig`

Every handler and every settings loader mapped decoded pairs and config getters into a struct by hand. The two
derives write that mapping (see `docs/REQUEST_BINDING.md`). Found on the way:

- `derive` is expanded twice, on tokens in `src/syntax.rs` and as source text appended by `yerux-self`, so each
  new derive is written twice and has to agree.
- Neither expansion can report an error of its own. A derive that cannot be generated writes
  `impl derive_error__<Trait>__<why> for T {}` and the checker turns that name into the message. The selfhost
  linked tree has no `import`s, so only the front end can know that one is missing.
- The IR of `yerux-self` gives derived code its own positions, past the end of the file, while `yerux` gives it the
  place of the `derive`: the `loc` table of a program with a `derive Show` already differs between them. Only panic
  positions inside derived code are affected. Left as it is.

### 340. Added: server-side sessions in `std.http.server`

The cookie helpers signed a value, but every app had to invent the id, the table and the expiry. `SessionStore` does
that in memory. Found on the way:

- `yerux` rejects a statement call of a user method named `remove` that returns nothing (`this expression produces no
  value`); `yerux-self check` accepts it. The method is called `unset` to avoid it. Fixed in 342.
- The standard library has no secure random source (`std.rand` is a simulation generator), so ids are an HMAC of a
  counter and the clocks under the store's key.
- Nothing combines a read and a write of a session atomically: a visit counter built on `get` and `set` can lose an
  increment between two requests of the same client.

### 341. Added: `sync.select` over any number of channels

`select2` only takes two receivers. `std.sync` now has `select` and `select_timeout` over a `List<Receiver<T>>`.
They live in a module and not next to `select2` in the prelude on purpose: both checkers treat prelude functions as
leaves and name the ones that wait (`src/lockwait.rs`, `selfhost/types.yx`), so a new waiting prelude function is
accepted inside a `with` closure until it is added to both lists. Module functions are followed down to the
`io.sleep_ns` they call, with no compiler change. Not covered: heterogeneous element types and `send` arms.

### 342. Fixed: a method called `remove` or `pop` without a result could not be a statement

To let `list.remove(i)` and `list.pop()` drop the element, the checker rewrote every such statement to `let _ = ...`
by method name alone, so a method of the program with that name and no result was rejected with `this expression
produces no value`. `yerux-self` accepted it, which is the right answer: the rewrite now falls back to a plain call
when there is no value. A written `let _ =` of nothing is still an error.

### 343. Added: `examples/real/panel/`, and what it found

- `yerux-self` rejected explicit type arguments on a function of another module (`repo.table<User>()`:
  `expected an expression`); only unqualified calls were read as generic. Fixed in `selfhost/parser.yx`,
  `tests/module_generic_call.yx`.
- A handler cannot read another handler's state, so a middleware that needs the sessions gets its own
  `Shared<server.SessionStore>`. Nesting middleware also spells the whole type (`Audit<SecurityHeaders<Csrf<Panel>>>`)
  wherever it is named; the app wraps it in one struct.
- The standard library has no password KDF and no secure random source; the example says so.

### 344. Added: the web application guide

Writing `docs/WEB_GUIDE.md` with every block compiled showed no new compiler problem. What a guide has to work
around: each block is a program of its own, so a handler that only needs a test client still spells the request
text by hand (there is no helper that builds a form post or reads a `Set-Cookie` back), and every example repeats
that code.

### 345. Audit: using Yerux without Rust or `cc`

Checked with a native installation and no toolchain in `PATH` (`docs/TOOLCHAIN_FREE.md`). Found, all in the compiler (fixed by 346 and 347):

- `yerux-self build` stops with `lower: unsupported: a borrowed place of this kind after an owned argument in a
  program with workers` for the server examples (10 of the 12 `examples/` that fail; the other two are `for`
  over a `List` in `rxdfa` and a method of a temporary in `gradebook`).
- `yerux new` and `yerux-self new` write a `src/main.yx` that their own `fmt --check` rejects.
- `yerux-self version` and `doctor` are taken as a file name (`yerux.toml not found`).
- `docs/CLI.md`, generated from `data/cli_commands.tsv`, still says that `yerux-self fmt` takes explicit files only.
- Without `timeout` in `PATH`, `yerux-self test` reports each test as failed.
- `tests/selfhost_diagnostics.sh` still runs `step_zero_runtime` on the C backend, saying native lowering lacks ranges
  with a step; the native build now gives the same output.

### 346. Native selfhost lowering stopped at server programs

With workers, the operands before a borrowed place are held while its indexes are evaluated and the place is checked.
`selfhost/lower.yx` only handled a variable, a field chain, or one element of one, so `request.headers` of a list
element stopped 10 examples with `a borrowed place of this kind after an owned argument`. It now mirrors
`capture_place_inputs` of the Rust checker: every element index in the chain is evaluated once, and what is under a
slice is left to the place itself. The reproducer also showed that the C backend emitted `&` of a slice header there
(`lvalue required`); the check now evaluates the slice. Tests: `tests/lower_ir/worker_borrowed_places.yx`,
`tests/worker_borrowed_slice.yx`.

### 347. Toolchain-free gaps found by the audit of friction 345

Fixed: both `new` templates indent with 2 spaces, as `fmt` does; `yerux-self version` reads `runtime/VERSION`
(installed with the runtime and kept in binary seeds) and `yerux-self doctor` checks the stages and host tools;
`yerux-self test` runs the tests without a limit, and says so, when `timeout` is missing; `docs/CLI.md` no longer
says that `yerux-self fmt` takes explicit files only; `tests/selfhost_diagnostics.sh` runs `step_zero_runtime` on the
default backend.

### 348. The last two examples that did not build natively

`rxdfa` iterates a list that is an element of another (`for pc in d.raw.at(s)`) and `gradebook` takes a byte of a
returned String (`s.letter().byte(0)`). `selfhost/lower.yx` now lowers both, with the same IR as Rust
(`tests/lower_ir/for_element_list.yx`), so every numbered and `examples/real/` program builds natively.

### 349. Test programs that did not build natively

A survey of `tests/` and `examples/` (without the `e*` ones) found 14 programs that the Rust compiler builds and
native lowering rejected. Fixed, with the same IR as Rust: math functions of Float32, conversions between UInt64 and
the floats, `unchecked(x)` (the type stage left it without a type) and `A(s) | B(s)` patterns. Open, 9:
arrays in `==` and interpolation (2), `clone` of a derived tuple holding an array, a field or `to_string` of a type
parameter in a generic impl (2), a user iterator's `map`, a nested pattern over a moved payload, a generic `sort`
with a named function, and an owned assignment before `?` in its target.

### 350. The last 9 test programs that did not build natively

All of friction 349's open list now lowers. Two were wrong code, not only missing cases: a fixed array field lent as a
slice started at the struct, and an owned array returned by a call and lent was passed without a header and never
released. Generic impl bodies are typed per instance in `selfhost/lower.yx` (`retype`), only for fields, methods and
operators; a `let` of a value of a type parameter still has no type there. The IR that still differs
from Rust's with the same behaviour (`clone` of a tuple, `Iter` methods on a user iterator) is listed in
`docs/SELFHOST.md`.

### 351. `examples/real/docshare`: an API with tokens, uploads and static files, and what is missing

Written to find gaps (nothing was added to the library or the compiler). It builds on both backends and with the
self-hosted native driver. What the app had to carry or work around:

- **No `multipart/form-data` parser.** `multipart.yx` is ~90 lines. A body is a `String` of raw bytes, but `slice`
  panics inside a UTF-8 character, so a binary part is copied byte by byte.
- **No static file serving:** no content types by extension, no safe join of a root and a client path (`path.join`
  accepts `..`), no ETag or `304`. `assets.yx` does it. Reading a binary file means `fs.read_bytes` and then a
  `push_byte` loop: there is no direct way to a `String` of arbitrary bytes.
- **No constant-time comparison** to check a signature or a password, no password KDF and no secure random source.
- **JSON is verbose:** an object is a `List<json.Member>` and one `push` per field; reading a text field is two nested
  `match`es (`json.get`, `json.as_str`).
- **No typed query parameter** with a default and limits, and no `Authorization: Bearer` helper.
- **The router only gives an `Int` back:** authentication per route is a chain of `if m.id == N`.
- **`max_body` is one value for the whole server**, the body is buffered, and the `413` is plain text, not JSON.
- **Tests:** there is no helper to make a `server.Request`; testing a function that takes one means writing all its
  fields (or raw HTTP bytes through `test_client`).
- **Diagnostics:** naming `io.IoError` (what `fs.write` returns) without `import std.io` says `unknown type 'io'`
  and does not suggest the import. `yerux build --native file.yx` says `could not read --native`: the flag only works
  after the file.
- **Self-hosted lowering:** for this program the table of panic texts in the IR differs from the Rust one (4 lines);
  the program's output is the same. Not reduced yet.

### 352. The gaps of 351 closed in the library and the compiler

- `std.crypto` (constant-time comparison, `/dev/urandom` bytes, PBKDF2-HMAC-SHA256). Yerux has no bit operators, so
  both compilers got an internal `__and`; without it a hash took seconds per thousand iterations. With 600000
  iterations a `hash_password` still costs one to three seconds.
- `server.multipart`, `server.static_file`, `server.Routes<K>`, `Config.limit_body`.
- A table of handler functions cannot live in a `Handler`: a function value may be a closure, so it does not cross
  threads. `Routes<K>` names an enum instead.
- The two diagnostics: the missing import is suggested, and options may precede the file.
- Found on the way, in the self-hosted compiler: its C backend did not know the type of `clone()` on a type
  parameter inside a generic method unless the `let` said it (`expected ?, got Page`). Fixed (353).
- Still missing from 351: JSON helpers, typed query parameters, a bearer-token helper and a JSON `413`.

### 353. Fixed: two of the three differences left by the diagnostics fuzzer (H7)

The Rust compiler appends the impls of `derive` (and of enums that are `Equal` by themselves) after the program. An
unfinished last item took them as its continuation, so `fn m` at the end of a file was reported at the `derive` line
(`expected '('` instead of `missing '{'`). It now appends nothing after an unfinished item. `yerux-self` reported the
syntax error after an unknown lowercase type such as `fnInt`; like `yerux`, it now reports the type. Tests
`tests/e2627_*` and `tests/e2628_*`.

Left as it is: in a file that is both truncated and names a module item that does not exist (`text.c` and then the
end of the file), `yerux` says there is no such item, because it rewrites qualified names before parsing, and
`yerux-self` says a `}` is missing, because it resolves modules from the tree. Both are true; matching would need a
second resolver that works without a tree.
### 354. JSON helpers, a typed query, bearer tokens and JSON errors

- `json.get_str` and friends, `json.record()`, `server.query_pairs` (with the existing `derive FromForm`),
  `server.bearer_token`/`bearer_required`, `server.json_error` and `Config.json_errors`. `docshare` uses them.
- A method cannot be called `text` in a module that imports `std.text` (`'text' is a module, not a value`), so the
  record's is `to_json`.
- The selfhost C backend now types `clone()` of a type parameter (352).

## Rewriting Flask (`frameworks/yoke`)

### 355. Fixed: a `type` alias could not be used before its line

`struct S { r: A }` followed by `type A = Int` said `unknown type 'A'`, while a struct may be used before it is
written. Worse, generic types are checked first, so a generic struct could never name an alias: the framework's
`App<S>` failed on `fn(view S) -> Response`, with `Response` re-exported from `std.http.server`. The Rust compiler now
resolves aliases before that (aliases of generic types keep the order of the file); `yerux-self` already did. Test
`tests/type_alias_forward.yx`.

### 356. Fixed: `impl Trait for module.Type` said `unknown type`

The module rewriter took the `for` for a loop and `module` for its variable, which hides the import. Only the Rust
compiler had it. Test `tests/mod_ok/impl_module_type`.

### 357. Open: there is no way to keep a route table in a server

Function values and `dyn` can not go to another thread, and a handler is shared by all of them. The framework rebuilds
the table for each request (`Application.setup`). A kind of function value that captures nothing and may be shared
would remove that, and is what a decorator would be here.

### 358. Open: smaller frictions of the same work

- A literal brace in a string is written `{{` / `}}`; `"{%"` and `"{{{{"` make a template engine hard to read.
  There is no raw string.
- A name that is a keyword (`scope`) gives `expected a name`, which does not say why.
- A method cannot have the name of an imported module (`fn json`, `fn template`): `'json' is a module, not a value`.
- `derive FromConfig` wants `import std.config` without `as`, and then no function of the module may be named
  `config`. The message says the import is missing when it is only renamed.
- A package whose root is `src/lib.yx` can not be imported by its own other modules (`import yoke` looks for
  `src/yoke.yx`).
- `yerux test` in a package looks only in `tests/`, and says `cannot read tests/` when the tests are in `src/`.
- The standard library has no HTML escape and no percent encoder (the framework has both).
- Added: `Router.add_owned`, because `Router.add` takes only literals (`Text`).


### 359. Open: a library String method on a field of a temporary is "not a method"

`mk().s.contains("b")` and `client.get("/").body.find("x")` say `String has no method 'find'`, and the note below
lists `find` among the methods. With the value in a variable first it works. The message should at least ask for the
variable, as the one for `.at(i)` on a temporary does.

### 360. Phase 1 done: `shared fn(..)`, a function value that can cross threads (see 357)

**Today.** `Ty::Fn` is never thread-transferable (`thread_transferable`, `src/check_fn.rs`): the type `fn(A) -> B` says
nothing about what the environment holds. So no handler, router or middleware chain can keep functions, and a web
framework has to rebuild its table in every request (yoke) or make the user `match` on route ids. Axum's
`Router::new().route("/x", get(handler))`, built once, can not be written. The message is also poor: it says
`Shared<T> cannot contain T`, naming neither the field nor the function value.

**Proposed.** A second function type, `shared fn(A, view B) -> C`, with `shared` a contextual word only before `fn`
in a type.

- It is thread-transferable; `fn(..)` stays as it is.
- It is made where that type is expected: from a named function (Yerux has no mutable globals, so one is safe to call
  from any thread), or from a closure. Phase 1: only closures that capture nothing. Phase 2: `move` closures whose
  captures are all thread-transferable and never assigned, lent as `mut` or moved out in the body (the rules `spawn`
  already has, plus no mutation: today `move || { n = n + 1 .. }` keeps state, which two threads would race on).
- `shared fn` converts to `fn` of the same signature (the guarantee is dropped); never the other way.
- Calls, layout and drop are unchanged (the same code and environment pair), so no backend changes: parser, type
  interning, one conversion, `thread_transferable` and diagnostics, in both compilers.

**Not proposed.** Inferring it from the value (the type of a field would depend on every assignment to it), or a
separate code-only pointer type (smaller, but middleware such as a timeout or a CORS origin wants captured values, and
it would become a third kind of function). `dyn Trait` has the same limit and could take the same word later; it is
not needed for routes.

**What it gives.** `Router<S> { routes: List<shared fn(view S, Request) -> Response> }` built once in `main`, put in
`Shared`, with the same for layers.

**Done (phase 1)** in both compilers, as approved: named functions and closures that capture nothing. Rules and tests in
[SPEC.md](SPEC.md) section 2.8. A survey of `check` over every program in the repository gives the same output before
and after, with both compilers.

**Phase 2 waits for a layer that needs captured configuration.** The criterion: a framework or library has to keep, in
something shared between threads, a function whose behaviour depends on values known only at run time, and neither of
these does it without distorting the API: (a) keeping the values in the shared state the function already receives,
(b) a data type (`enum Layer { Timeout(Int), .. }`) that the library interprets. A CORS origin or a timeout passes
with (b); a user's own `from_fn` middleware with its own captured values would not.

Also left: the message of `Shared.new` on a struct that holds a plain `fn` says `Shared<T> cannot contain T` or the
struct's name, not the field.

### 361. Fixed in the self-hosted compiler: two things met on the way

- `return name_of_a_function` failed to lower (`unsupported: moving double`).
- `let f: fn(..) = value` was not followed by the lock check (the annotation hid the value), so it said "the function
  called here is not known" where `yerux` names it.

### 362. Open

- `x.get().f(2)`, a call of a function field through `get()`, is `type T has no method 'f'`; through a `view`
  parameter it works. Both compilers.
- `yerux-self`: a program with its own `struct T` gets "not thread-transferable" and "'T' is not defined" errors from
  the prelude, whose type parameters are also named `T`.
- A named function that waits is `'wait.fnv' may wait` in `yerux` (the thunk's name shows) and `'wait' may wait` in
  `yerux-self`.
- `yerux-self` follows fewer function values into lock closures than `yerux`: a captured one is "not known".


## Rewriting Axum (`frameworks/yawl`)

With `shared fn` (360) the router is built once, as in Axum. No layer has needed phase 2: CORS origins, limits,
timeouts and static folders are values the library interprets.

### 363. Fixed: `?` could not use a conversion across modules

A handler returns `Result<_, yawl.Rejection>` and fails with the application's own error: `?` asks for a function
with a compiler-generated package prefix, which application code cannot name. The conversion is looked up
under the mangled name of the target type, in both compilers. Now the name uses the types without their modules and
the function is found in any module (SPEC.md 4.2); two that fit and belong to neither type's module are an error.
`yerux-self` also says now when a function of that name has the wrong signature, as `yerux` did.

### 364. Fixed: a variant with the name of a struct of its module

`enum Layer { Cors(Cors) }` with `struct Cors` in a module gave `enum yawl.Layer<S> has no variant 'yawl.Cors'`: the
Rust module rewriter qualified the variant in a pattern too. `Name(..)` is never a use of a struct (structs are built
with braces), nor is a unit variant nested in a pattern, so both keep their name. The self-hosted resolver did not have
the bug. Test: `tests/mod_ok/variant_type_names`.

### 365. Open: missing for a web framework

- Closed: server-sent events (`Handler.streams`/`stream`) and gzip (`compress.gzip`/`gunzip`,
  `server.gzip_response`). A stream holds one of the `workers`; many idle subscribers need an event loop.
- Closed: WebSocket (`Handler.upgrades`/`upgraded`, `std.websocket`, `tests/std_websocket.yx`). It holds a worker
  like a stream, so many idle sockets still need an event loop.
- A running call can not be cancelled, so a timeout only replaces a late answer.
- `derive FromForm` is not a trait: a generic `query<T>(req)` can not be written.
- No generic type alias (`type Handler<S> = shared fn(..)`), so the handler signature is written out in the library.

## Rewriting Django (`frameworks/yurt`)

### 366. Model projections cannot be derived in a library

The typed table works with `derive Clone for Question` and forms with `derive FromForm for VoteForm`. The admin
also needs field names and selected values. Yerux has no user-defined derives or field reflection (SPEC §8.4), so
`Question` declares its projection with `impl admin.Model`; the table is generated from that projection and the
registered columns.

### 367. Fixed: an explicitly specialized function is not a function value

Given `fn identity<T>(x: T) -> T { return move x }` and `fn use(f: view fn(Int) -> Int) { print(f(1)) }`,
`use(identity<Int>)` and `let g = identity<Int>` fail with “expected an expression”. A closure (`|x| identity(x)`,
which the diagnostic of `use(identity)` suggests) does the job, including as a `shared fn` in `yurt.as_view`.
The second, false “variable 'identity' does not exist” that followed that diagnostic is fixed
(`tests/e2635_generic_function_as_argument.yx`).

Proposal: parse `name<Types>` not followed by `(`, `.` or `{` as a function item with explicit type arguments (the
parsers already back out of `a < b` when no `>` closes a type list); the checker instantiates it as a call with
`ExplicitTypes` would and builds the same thunk as for a plain named function. It touches both parsers, both checkers
and the self-hosted monomorphiser, so it is a feature rather than a fix.

`identity<Int>` is now a function value in both compilers (C and native), including where a `shared fn` is asked for
(`tests/generic_function_item.yx`). Only an unqualified name, and only where an expression can end after the `>`
(`)`, `,`, `]`, `}`, `;` or the end of the line): `f(a < b, c > d)` stays two comparisons.

### 368. A library cannot return a borrowed row

`fn at(view self, index: Int) -> view R { return self.rows.at(index) }` in a `QuerySet<R>`
is rejected at `view`. Unlike the built-in list accessor, a user method cannot tie the lifetime of its
return value to `self`. The toolkit exposes `rows.at(index)` on the snapshot and clones for `get()`.

### 369. Fixed: tuple literals lost their Text-to-String coercion through `List.set`

With workers, `list.set(i, v)` of an element that owns memory becomes a call of a generic library function, which did
not type `v` by the list: `args.set(0, ("id", "x"))` was rejected in `yerux`. The value is now typed by the list.
`yerux-self` native code could not build such a program either (the function was cut from the library it links).
Test `tests/worker_list_set_literals.yx`. The IR of `set` in this case still differs between the two lowerers, with
the same behaviour.

### 370. Fixed: an interpolated integer could be inferred as the app's generic parameter

Adding `print("listening on http://localhost:{port}")` before `server.serve` in the generic `yurt.serve<S>` failed
with “argument 2 of `std__fmt_val` is Int but T was already fixed to S”. It no longer reproduces: that `print` now
builds with the Polls example. `tests/mod_ok/generic_interpolation` keeps the case (an imported generic function that
interpolates an integer, in a program with workers).

### 371. Fixed: a test with the same basename as a `src` module imported itself

`tests/polls.yx` with `import polls` gave an import cycle on the test file, although the package module is
`src/polls.yx`: the local-before-`src` search order (SPEC §6.4) found the importing file itself. In a package, both
compilers now take the `src` module in that case. Outside a package, a file that imports itself is still an error.
Tests: `tests/project_self_import.sh`, `tests/selfhost_test.sh`.

### 372. The Rust CLI separates project locks from native tests and run arguments

In the Polls package, `yerux test --locked` works, but `yerux test --native --locked` rejects
`--locked` despite listing the two flags together. The CLI routes those invocations to separate runners.
Likewise, the project form of `run` takes no program arguments. The tutorial runs
`yerux test --native` separately and passes server arguments via `yerux run src/main.yx -- serve 8000`.

## Rewriting Reflex (`frameworks/yarrow`)

### 373. Embedding generated JavaScript requires escaped line-by-line literals

A quoted string that spans multiple source lines raises “unterminated string”, and braces in string literals
must be doubled to disable interpolation (see 358). `client_script` in `frameworks/yarrow/src/yarrow.yx`
builds its dependency-free browser client one escaped line at a time. A raw multiline string would make it
possible to check and edit the same JavaScript directly without a second build input.

### 374. A tuple element of a borrowed list cannot be named as a borrowed local

In the form reader, `let key = form.at(i).0` asks to move a String out of the tuple. Binding the whole
borrowed tuple with `let pair = form.at(i)` and using `pair.0` directly works. The framework only clones
the fields it stores in the event. A local borrow annotation would retain the name without cloning or moving.

### 375. Closed: no streaming transport for reactive views

`std.http.server` now streams answers (365); `yarrow` pushes live pages over server-sent events. A WebSocket is
still missing, and each open stream holds a worker thread.

## Rewriting Flutter (`frameworks/yonder`)

### 376. A public value type cannot hide individual fields

Following the field-visibility decision in 70, `pub struct Widget { ... }` exposes its fields and a struct
field cannot use a visibility annotation. An attempted wrapper still permits `w.data.x = 2` in an
importer when `pub struct Widget { data: Data }` wraps a private `struct Data { x: Int }`.
Widget factories and modifiers return descriptions by value, and the mounted tree only borrows them.

### 377. `match move` on a method result can try to move its receiver

With `ui: mut Tree`, `match move ui.pointer_up(x, y) { Some(event) => { ... } None => {} }` reports
that `ui` is borrowed and cannot be moved, even though the method returns an owned `Option<Event>`.
Binding the result separately and using `match move outcome` works and leaves the tree available.

### 378. `!=` still requires a named String on the left

`nav.current() != route` fails with “the left side is a String value that is not a variable”.
`!nav.current().eq(route)` works. The existing change for equality on a temporary (the
`eq_on_temporary` regression) does not cover this form.

## Standalone framework packages

### 379. Yurt has no standard SQLite driver

Polls has an opt-in Linux adapter using the system SQLite library through C FFI. It commits the
versioned snapshot with a bound parameter, and KV remains available without external dependencies.
A portable `std.sqlite` could expose prepared statements, typed parameters and scoped transactions
with one connection owner. Then Yurt could map records to SQL rows, query them without copying whole
tables, and import the KV snapshot and migration version in one transaction.

### 380. File writes cannot run in a Locked.with closure

In Polls, `questions.with(|table| storage.save(store, "polls", table))` is rejected because `std.kv.set`
may wait via `std.fs.write`. This deadlock check stays in place. Polls now serializes each read/modify/write
operation with a process-local atomic gate. It takes a copy under the table lock, writes the replacement
outside the lock and publishes the new table after the write succeeds.

### 381. Multipart uploads carry arbitrary bytes in String

`std.http.server.Part.data` is a `String` containing the original bytes, even when they are not UTF-8.
Yoke validates textual multipart fields and preserves file bytes when saving attachments. Flaskr
also validates its text draft before saving it. A byte-buffer API would distinguish file data from
validated text and make it harder to pass a file accidentally to a text function.

### 382. Streaming responses cannot set their own HTTP headers

`std.http.server.Stream.start(status, content_type)` writes a fixed header set. For example, a Yawl SSE
handler cannot attach `Access-Control-Allow-Origin` for a permitted browser origin. Yawl applies buffered
response middleware to buffered routes and authorizes streams in their callbacks. A streaming start API that
accepts validated response headers would let both styles share CORS policy.

### 383. x86-64 native programs with workers replace libc TLS

Polls with SQLite uses the C backend. On Linux x86-64, native programs containing a worker set
the main thread's FS base to the Yerux thread context at startup. SQLite can then fault inside
libc's open wrapper when it reads the libc thread descriptor. The following prints 0 through
the C backend and crashes with `--native` on the tested glibc. Removing the `scope` makes
both backends work.

```yerux
link "libsqlite3.so.0"
extern "C" {
  fn sqlite3_open(path: Text, output: Ptr<Ptr<UInt8>>) -> Int32
  fn sqlite3_close(db: Ptr<UInt8>) -> Int32
}
fn main() {
  scope {
    let worker = spawn move { return 1 }
    assert(worker.join().unwrap() == 1)
  }
  unsafe {
    let output = Ptr<Ptr<UInt8>>.alloc(1)
    let status = sqlite3_open("/tmp/yerux-sqlite-repro.db", output)
    print(status.to_int())
    let _ = sqlite3_close(output.read())
    output.free()
  }
}
```

For ELF with libc, preserve its thread pointer and store the Yerux runtime context separately.
Start FFI-capable workers through pthread so each worker receives initialized libc TLS, similar
to the AArch64 dynamic lane.

## Making yarrow a package of its own

### 400. A method on a field of a temporary does not see the library methods

`assert(testing.open(app, visitor, "/chat").body.contains("x"))` is "String has no method 'contains'" (add
`import std.text`), while `let page = testing.open(..)` then `page.body.contains("x")` works with the same imports.

### 401. A test file named like a module of its package imports itself

With `src/hola.yx` and `tests/hola.yx`, `import hola` in the test is "import cycle: tests/hola.yx ->
tests/hola.yx". The message does not say that the file's own name shadows the module under `src/`.


### 402. Channel receives busy-wait, so an idle HTTP server burns every core

**Fixed.** `recv` and a `send` on a full channel sleep on a futex; `recv_timeout` and `select2` pause up to 1 ms
between polls. `ThreadPool`, `RwLock` and `std.sync` (`Once`, `Barrier`, `Semaphore`) sleep on a futex too
(`tests/channel_idle.sh` measures all of them).

`Receiver.recv` (`stdlib/prelude_threads.yx`) is a `while true` over `__channel_try_recv` with no wait or yield;
`recv_timeout`, `send` on a full channel and `select2` are written the same way. Each idle worker of
`http.server.serve` sits in `recv`, so a listening server with no clients uses all the processor: a yarrow example
(40 workers, Yerux 2.0.0, no connections) held about 1100% CPU for nine minutes, one thread in `accept` and the
others running. It affects every program built on channels. Expected: receivers block (futex or condition
variable) until a send or a close.

### 403. `derive FromForm for A, B` reports a misleading error

The list form is "expected 'fn', 'struct', ..." at a later line. Either accept the list or say that `derive` takes
one type per line.

### 404. A package cannot be tested with the import paths its users write

In the root tests of a package, `import yawl.testing` is not found and only `import testing` works, while every
dependent writes `import yawl.testing`.

### 405. Fixed: a `shared fn` value cannot be copied or cloned

A router that registers one handler for several methods (`any`) cannot store the same `shared fn` twice: it is
"not copied" and has no `clone`. Yawl stores an index to the first entry instead.

`f.clone()` now copies a `shared fn`: it captures nothing, so the copy is the same function. A plain `fn` may carry
an owned environment and still has no `clone` (`tests/shared_fn_clone.yx`).

### 406. A user method named `at` is not found

`impl Fields { fn at(view self, name: view String) -> String }` compiles, but calling `self.at(name)` reports
"type typed.Fields has no method 'at'". Renaming it fixes it.

### 407. Traits cannot declare constructors

Every trait method must take `self`, so generic code cannot build a `T` (`T.from_json(..)`, `T.extract(req)`).
Libraries ask the caller for a blank value instead, and a web framework cannot build handler arguments by type.

### 411. Library methods are not found on a field of a temporary

`make().body.find("b")` fails with "String has no method 'find'" (also `starts_with`), with or without
`import std.text`, and the help text names `find` among the methods that exist. `let b = make()` followed by
`b.body.find("b")` compiles. A web test hits it with `client.get("/").body.find(..)`.
401 does not reproduce on 2.0.0 with a `yerux.toml`: it is 371, fixed there.

### 408. A diagnostic names the hidden receiver of a method called on a temporary

With `fn bump(mut self)`, `F { n: 1 }.bump()` says "cannot lend '$receiver1' as `mut`: it was declared with `let`"
and suggests `var`. `$receiver1` is a name of the compiler; the message should speak of the temporary. Found while
writing builder methods in Yurt (they take `view self` and return a copy).

### 409. A keyword used as a name is only "expected a name"

`fn depth(scope: view String)` says "expected a name" under `scope`, without saying that `scope` is a keyword.
Naming it would save the search. Seen on 2.0.0 and on main.

### 410. Two fields of `mut self` cannot be lent in one call

`self.items.remove(self.name)`, with `items` and `name` different fields, is refused: "'self' appears twice in the
same call and one use modifies or moves it". The two places do not overlap; the workaround is
`let name = self.name.clone()` first. Seen while writing the Yoke test client.

### 412. A generic method on a temporary built from a `view` argument says "remove `move`"

With `pub fn queue(d: view Db) -> Q` and `fn run<W: t.Worker>(view self, w: view W) -> Int` in other modules,
`print("{q.queue(d).run(w)}")` is refused with "this function only borrows: remove `move`" under `q.queue(d)`,
though no `move` is written. `let queue = q.queue(d)` and then `queue.run(w)` works. Seen on 2.1.0 with Yurt's
`jobs.queue(database).run_due(worker)`.

### 413. Fixed: `server.Request` does not carry the peer address

A server cannot limit or log requests by client: `Request` has no address, so Yurt's API throttle can only
count anonymous visitors together, or trust a proxy header.

`server.remote_addr(req)` returns it for requests served by `serve` (`tests/http_server_remote_addr.yx`). A new field
would have broken every `server.Request { .. }` literal (Yawl and Yoke build one), so it is a header whose name
(`:remote-addr`) a client cannot write.

### 414. A `String` method on a temporary needs `import std.text`

`make().unwrap().body.contains("x")` is refused with "String has no method 'contains'" in a file that does not
import `std.text`, while `let page = make().unwrap()` followed by `page.body.contains("x")` compiles. The same
value should find the same methods. Seen on 2.1.2.

### 415. Multipart media type accepts a prefix match

`std.http.server.multipart` in Yerux 2.1.2 accepts media types that merely
start with `multipart/form-data`. A direct call with an unsupported subtype
and an otherwise valid empty multipart body returns `Ok`. The URL-encoded
parser already splits the media type from its parameters, trims it, and
compares it case-insensitively. Apply the same check to multipart before
reading the boundary so callers can rely on one media-type contract.

### 416. `build` accepts a function defined twice that `check` rejects

`fuzz_selfhost.py` (native properties, seed 1, case 3, a copy of `tests/generic_function_item.yx` with
`fn show<T: Show>(x: view T) -> String { ... }` written twice) gives `error: function 'show' is defined twice` from
`yerux-self check` but `yerux-self build` accepts the file and produces an executable. For a duplicate generic
function the two commands should agree: `build` has to run the same duplicate-definition check as `check`.

Fixed: the duplicate-function check in `selfhost/types.yx` used `user_lines`, which is 0 for the native lowering, so every
function counted as library code; it now uses `source_lines`. Tests: `tests/e2637_duplicate_generic_function.yx` and
`tests/e2036_duplicate_function.yx` through `tests/selfhost_diagnostics.sh` (native `build` gives the `check` diagnostic).
