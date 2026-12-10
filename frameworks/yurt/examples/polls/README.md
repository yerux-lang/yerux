# Polls

Run `yerux run --locked` for the in-process tour, or `yerux test tests` for the browser and persistence checks.

To serve it, set `POLLS_SESSION_KEY` to a random secret of at least 32 bytes and run
`yerux run src/main.yx -- serve 8000`. Set `POLLS_STAFF_HASH` to the output of
`std.crypto.hash_password` for the `staff` account. The admin generates a title editor with a CSRF token
for operators with change permission.

Use `yerux run src/main.yx -- migrate polls.kv` and
`yerux run src/main.yx -- rename polls.kv 1 "New title"` to maintain the stored catalogue offline.
Set `POLLS_DATABASE=polls.kv` to load it on startup. The running server holds votes and browser edits in memory.
