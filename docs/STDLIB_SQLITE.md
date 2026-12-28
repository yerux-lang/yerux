# `std.sqlite`: SQLite through the system library

**Experimental.** Databases in the SQLite format, read and written by the SQLite 3 library of the system. It does not
replace [`std.sql`](STDLIB_SQL.md), which is a separate engine with its own file format and no outside library.

```yerux
import std.sqlite

fn work() -> Result<Int, sqlite.Error> {
  var db = sqlite.open("app.db")?
  db.execute("CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")?

  var a = sqlite.args()
  a.add(sqlite.text("ana"))
  db.execute_with("INSERT INTO users (name) VALUES (?)", a)?

  var b = sqlite.args()
  b.set("min", sqlite.int(0))
  let rows = db.query_with("SELECT id, name FROM users WHERE id > :min ORDER BY id", b)?
  for i in 0..rows.len() {
    print("{rows.get_int(i, 0)} {rows.get_text(i, 1)}")
  }
  return Ok(0)
}

fn main() {
  match work() {
    Ok(_) => {}
    Err(e) => { print("{e}") }
  }
}
```

## Platforms and the library

| Target | State |
|---|---|
| Linux x86-64 | supported; needs `libsqlite3.so.0` where the program runs |
| Linux AArch64 | supported; its tests run on the AArch64 runner in CI |
| macOS (Apple Silicon) | builds against `/usr/lib/libsqlite3.dylib`; its tests run on the macOS runner in CI |
| Windows | not available: `build` stops with `std.sqlite is not available on the Windows target`; use `std.sql` |

Only programs that import the module link against the library. Building does not need it; running does
(`libsqlite3-0` on Debian and Ubuntu). No development package is needed.

## API

| Call | Result |
|---|---|
| `sqlite.open(file)` | `Database`, creating the file; `":memory:"` is a database in memory |
| `sqlite.open_read_only(file)` | `Database` over an existing file |
| `db.execute(sql)`, `db.execute_with(sql, args)` | rows changed by the statement |
| `db.query(sql)`, `db.query_with(sql, args)` | `Rows`, read whole |
| `db.prepare(sql)` | `Statement`, with `execute(args)` and `query(args)`, to run many times |
| `db.last_insert_id()`, `db.in_transaction()` | |
| `db.set_busy_timeout(ms)` | wait for another connection's lock (5000 ms at first) |
| `db.set_max_rows(n)` | row limit of the statements prepared afterwards (1000000 at first) |
| `db.close()` | close now |

`sqlite.args()` holds the values of one run: `add(value)` for each `?` in order, `set("name", value)` for `:name`
(also `@name` and `$name`). Values are `sqlite.null()`, `int(n)`, `float(x)`, `text(s)` and `blob(bytes)`. `Rows` has
`len`, `column_count`, `column_name`, `value(row, column)` (the `Value`), `is_null`, `get_int`, `get_float` and
`get_text`; a blob read with `get_text` gives its bytes.

Transactions are statements: `db.execute("BEGIN")`, `COMMIT`, `ROLLBACK`. A transaction left open is rolled back when
the connection closes.

Every failing call returns `sqlite.Error { kind, code, message }`: `kind` is one of `Sql`, `Param`, `Constraint`,
`Busy`, `ReadOnly`, `CantOpen`, `Io`, `Corrupt`, `Limit`, `Closed`, `Other`, and `code` is SQLite's extended result
code (0 when the module refused the call itself).

## Closing

`Database` and `Statement` release what they hold when they are dropped; there is nothing to call. A statement may
outlive the `Database` that made it and stays usable: the connection closes when the last of them is gone. `db.close()`
closes at once and reports it: while a statement is alive it returns `Busy` and the database stays open, and after it
every call returns `Closed`.

## Threads

`Database` and `Statement` may move to another thread, so a server keeps one connection for all its workers:

```yerux
let db = Shared.new(Locked.new(sqlite.open("app.db")?))
// in each worker, with its own `db.clone()`:
db.get().with(|db| {
  let added = db.execute("INSERT INTO visits DEFAULT VALUES")
})
```

- SQLite runs every connection in its serialized mode, and one call (binding, every row, the error message) holds the
  connection's own lock, so calls from several threads take turns. Nothing needs `unsafe`.
- `Locked` gives one thread the `Database` for a whole callback: use it to keep a transaction, or an insert and its
  `last_insert_id`, together.
- A `Statement` does not take that `Locked`. Run on another thread while the connection is inside a transaction, it
  is part of the transaction. A program that uses transactions should prepare and run inside the same `with`.
- A thread waits for the connection while another reads a large result. For readers that must not wait, open one
  connection each.
- `close()` returns `Busy` while a statement is alive on any thread.

## Safety

- There is no way to put a value into a statement other than binding it. Never build SQL text from input: table and
  column names cannot be parameters, so choose those from a list of your own.
- One call runs one statement. If anything but blanks and comments follows it, the call fails and nothing runs.
- The values must match the parameters exactly: a missing or a spare one is an error. Numbered parameters (`?2`) are
  refused.
- A NUL byte in a statement or a file name is refused; in a text or blob value it is kept.
- Limits: 16 MiB of statement text, 64 MiB per value, 256 MiB and `set_max_rows` rows per result. They do not bound
  the time a statement takes.
- Connections are opened in the library's serialized mode, with `trusted_schema` off and `cell_size_check` on.
  Extension loading stays disabled. A database file from someone else is still parsed by the system library: keep it
  updated.
- The types hold the library's pointers in private fields: a program cannot build, copy or change them, and needs no
  `unsafe`.
