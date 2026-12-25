# `std.sql`: an embedded SQL database

**Experimental.** A small SQL engine written in Yerux, with no external library. The database is one file.

**It is not SQLite.** The file format is Yerux's own (described below): SQLite cannot read these files and
`std.sql` cannot read SQLite files. The SQL accepted is a subset, and it is stricter than SQLite about types.

Supported on Linux x86-64 and, experimentally, on Windows x86-64 (the `tests/std_sql_*.yx` programs pass on Windows
Server 2022; the directory of a new file is not synced there). It compiles for AArch64 Linux but has not been run there.

```
import std.sql

fn work() -> Result<Int, sql.Error> {
  var db = sql.open("app.db")?
  db.execute("CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)")?

  var a = sql.args()
  a.add(sql.text("ana"))
  db.execute_with("INSERT INTO users (name) VALUES (?)", a)?

  var b = sql.args()
  b.set("min", sql.int(0))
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

## API

| | |
|---|---|
| `sql.open(path) -> Result<Database, Error>` | open or create; locks the file until the handle is dropped |
| `db.execute(sql)`, `db.execute_with(sql, args)` | run a statement; rows inserted, updated or deleted |
| `db.query(sql)`, `db.query_with(sql, args)` | run a statement and give its `Rows` |
| `db.in_transaction()` | between `BEGIN` and `COMMIT`/`ROLLBACK` |
| `sql.args()`, `a.add(v)`, `a.set(name, v)` | values for `?` (in order) and `:name` |
| `sql.null()`, `int(n)`, `float(x)`, `text(s)`, `blob(bytes)` | make a `sql.Value` |
| `rows.len()`, `rows.columns` | size and column names |
| `rows.value(r, c)`, `is_null`, `get_int`, `get_float`, `get_text` | read a cell (`get_*` give 0, 0.0 or the written form) |

`sql.Value` is `Null`, `Int(Int)`, `Float(Float)`, `Text(String)` or `Blob(String)`. `Error` has a `kind`
(`Syntax`, `Schema`, `Type`, `Constraint`, `Param`, `Limit`, `Busy`, `Io`, `Corrupt`) and a `message`.

**Never build SQL from input text.** Pass values as parameters: they are not parsed as SQL. One call runs one
statement, and every parameter given must be used.

## SQL

```
CREATE TABLE [IF NOT EXISTS] t (col TYPE [NOT NULL] [PRIMARY KEY] [UNIQUE] [DEFAULT constant], ...)
DROP TABLE [IF EXISTS] t
ALTER TABLE t ADD [COLUMN] col TYPE [NOT NULL] [DEFAULT constant]
ALTER TABLE t DROP [COLUMN] col | RENAME TO name | RENAME [COLUMN] col TO name
CREATE [UNIQUE] INDEX [IF NOT EXISTS] name ON t (col, ...)
DROP INDEX [IF EXISTS] name
INSERT INTO t [(col, ...)] VALUES (expr, ...), ...
UPDATE t SET col = expr, ... [WHERE expr]
DELETE FROM t [WHERE expr]
SELECT [DISTINCT] * | t.* | expr [AS name], ...
  [FROM t [alias] { [INNER] JOIN t2 [alias] ON expr | LEFT [OUTER] JOIN t2 [alias] ON expr }]
  [WHERE expr] [GROUP BY expr, ...] [HAVING expr]
  [ORDER BY expr|name|number [ASC|DESC], ...] [LIMIT n [OFFSET m]]
BEGIN [TRANSACTION] | COMMIT | ROLLBACK
```

- **Types**: `INTEGER` (`INT`), `FLOAT` (`REAL`), `TEXT`, `BLOB`. A column holds its type or NULL. The only
  conversion is integer to float. `INTEGER PRIMARY KEY` is the row id: NULL or omitted takes the next one, and
  ids are not reused.
- **Expressions**: `+ - * / %`, `||`, `= == != <> < <= > >=`, `AND OR NOT`, `IS [NOT] NULL`, `IN (...)`,
  `[NOT] LIKE` (ASCII case insensitive, `%` and `_`), `BETWEEN`, `length lower upper abs coalesce`,
  `count sum avg min max` (with `DISTINCT`). Literals: `'text'`, `x'0aff'`, `NULL`, `TRUE`, `FALSE`.
- **NULL** follows three-valued logic. NULLs sort first and never collide in a unique index. Division by zero
  gives NULL.
- **Stricter than SQLite**: comparing a number with text is an error; integer overflow is an error; in a grouped
  query every column outside an aggregate must appear in `GROUP BY`. `lower` and `upper` change ASCII only.
- Not supported: subqueries, views, triggers, foreign keys, `CHECK`, `UNION`, `WITH`, `RIGHT`/`FULL JOIN`,
  `INSERT ... SELECT`, `OR REPLACE`, savepoints, composite `PRIMARY KEY`.

## Transactions and durability

Outside `BEGIN` every statement commits on its own. A statement is all or nothing: one that fails changes
nothing, and inside a transaction the earlier statements stay. A transaction still open when the handle is
dropped is discarded.

A commit is atomic under a power cut or a killed process: it writes only pages the last committed state does not
use, calls `fsync`, writes a header page, and calls `fsync` again. There is no journal or log file and no
recovery step: opening picks the newest header that passes its checksum.

On macOS (experimental target) `fsync` only reaches the drive's cache, so each sync asks for `F_FULLFSYNC` and uses
`fsync` where the file system refuses it.

This relies on `fsync` doing what it says and on the file system keeping a synced file's data. If a commit
reports an `Io` error, its outcome is unknown and the handle refuses further work: open the database again.
Do not copy the file while another process writes it. The lock (`flock`) is advisory, and network file systems
are not covered.

## Damaged and hostile files

Every page has a CRC-32, and every page number, length, count and type read from the file is checked. `open`
visits every page in use once and rejects cycles and shared pages. A damaged file gives an error of kind
`Corrupt`. A checksum does not authenticate: a file edited on purpose can hold wrong data.

## Limits and performance

| | limit |
|---|---|
| file | 4 GiB |
| row, text or blob | 16 MiB |
| indexed value (all columns of the index) | 512 bytes |
| columns, tables, indexes per table | 256, 1000, 32 |
| identifier, statement text, expression depth | 128 bytes, 1 MiB, 200 |
| rows read from a table or produced by a query | 1 000 000 |
| pairs of rows examined by joins | 20 000 000 |

Correctness and safety came first; speed did not. `open` reads every page. A query reads rows into memory before
joining, grouping or sorting them. An index (or the row id) narrows what is read for conditions of the form
`column = constant` (also `<`, `<=`, `>`, `>=`, combined with `AND`) on its first column, in the first table of
a query and in `UPDATE` and `DELETE`; `BETWEEN`, `IN` and `OR` read the whole table. Joins on an equality use a
hash table. Deleting does not merge half empty pages, and the
file does not shrink (freed pages are reused).

## File format (version 1)

All integers are big endian. The file is an array of 4096-byte pages.

**Header pages** (pages 0 and 1): `"YERUXSQL"`, format `u32`, page size `u32`, transaction number `u64`,
catalog root page `u64`, page count `u64`, CRC-32 of the preceding 40 bytes `u32`; the rest is zero. Commit
number *n* goes to page *n* mod 2. The valid header with the higher number is current.

**Other pages**: CRC-32 of bytes 4..4096 `u32`, own page number `u64`, type `u8`, then:

- type 1, B+tree leaf: count `u16`; per entry key length `u16`, key, flag `u8`; flag 0: value length `u16` and
  value (at most 768 bytes); flag 1: total length `u32` and first overflow page `u64`.
- type 2, B+tree internal node: count `u16`, first child `u64`; per entry key length `u16`, key, child `u64`.
  A child holds the keys from its separator up to the next one.
- type 3, overflow: data length `u16`, next page `u64`, data.

**Trees**. The catalog maps a table name (ASCII lower case) to its definition: name, root page, next row id,
row id column, columns (name, type, flags, default) and indexes (name, flags, root page, column numbers). A
table tree maps the row id (8 bytes, sign bit flipped) to the row: column count `u16` and the values, each a tag
(0 null, 1 integer, 2 float, 3 text, 4 blob) with 8 bytes, or `u32` length and bytes. An index tree has as keys
the order preserving encoding of the indexed values followed by the row id key, with empty values.

Free pages are not recorded: they are the pages no tree reaches, computed at `open`.

`db.simulate_power_cut(writes, torn)` exists for tests only (`tests/std_sql_crash.yx`).
