# Polls

Run `yerux run --locked` for the in-process tour, or `yerux test tests` for the browser and persistence checks.

To serve it, set `POLLS_SESSION_KEY` to a random secret of at least 32 bytes and run
`yerux run src/main.yx -- serve 8000`. Set `POLLS_STAFF_HASH` to the output of
`std.crypto.hash_password` for the `staff` account. The admin generates a title editor with a CSRF token
for operators with change permission.

Use `yerux run src/main.yx -- migrate polls.kv` and
`yerux run src/main.yx -- rename polls.kv 1 "New title"` to maintain the stored catalogue offline.
Set `POLLS_DATABASE=polls.kv` before starting the server to persist votes and admin edits. The application
creates and migrates the file on first use. A successful POST commits the snapshot before redirecting.
A failed write returns 503 and leaves the previous state visible. Keep one server process per database and
stop it before running management commands against the same file. Use a file dedicated to Polls. Without
`POLLS_DATABASE`, the example uses memory only.

### SQLite on Linux

With the SQLite 3 shared library (`libsqlite3.so.0`) installed, run
`POLLS_DATABASE=polls.db yerux run src/sqlite_main.yx -- 8000` with the same session and staff
environment settings. This entry point uses SQLite through C FFI and requires the C backend. The native x86-64 runtime
replaces libc TLS in programs with workers, which can make SQLite crash. Each write commits a versioned
model snapshot in one statement with a bound parameter. SQLite stores the snapshot in a single row;
the QuerySet still filters and orders in Yerux. Use a different file from the KV store and run one
server process per database. The default entry point continues to use KV or memory.

The JSON views at `/api/polls/` and `/api/polls/<id>/` use the framework's generic list and detail
helpers. The test client verifies that a vote and a staff edit survive reopening the SQLite file, and
that missing, duplicate and stale CSRF tokens never modify it.
