# `std.signal`: stopping in order

A service is asked to end with SIGTERM (`kill`, service managers, containers) or SIGINT (Ctrl-C). By default the
program ends on the spot. These calls let it finish what it is doing first. Linux x86-64 and AArch64.

## A server

```
let stop = server.stop_handle()
match stop.on_signals() {          // before `serve`, and before starting any thread
  Ok(_) => {}
  Err(e) => { print("{e}") }       // Windows, macOS: the server runs, a signal ends it
}
let summary = server.serve(listener, handler, server.config(), stop)
// reached after SIGINT or SIGTERM: the requests under way have been answered
```

`std.https.serve` takes the same `Stop`. The signal is noticed within about a tenth of a second. What `serve` does
then is what `stop.request()` does: no new connections, queued ones are answered, requests under way finish. A
handler that takes long, or a WebSocket or streamed answer that never looks at the stop, delays the return.
**A second SIGINT or SIGTERM ends the program** without waiting.

## Without a server

| Call | What it does |
|---|---|
| `signal.catch_termination() -> Result<Bool, io.IoError>` | hold SIGINT and SIGTERM until they are read |
| `signal.received() -> Int` | without waiting: `signal.INTERRUPT` (2), `signal.TERMINATE` (15) or 0 |
| `signal.wait(timeout_ms) -> Int` | the same, waiting; a negative time waits as long as it takes |
| `signal.release()` | this thread stops holding them |

```
match signal.catch_termination() { Ok(_) => {} Err(e) => { print("{e}") } }
while signal.received() == 0 {
  do_one_job()
}
```

Each arrival is reported once, to one caller. After it, the thread that read it no longer holds the signals, so
the next one ends the program. To ask again for an orderly stop, call `catch_termination` again.

## Rules

- Call `catch_termination` (or `on_signals`) **before starting any thread**. A thread started earlier would still
  be ended by the signal, taking the program with it, so the call answers an error (it reads `/proc`; where that
  is not mounted the check is skipped).
- No signal handler runs. The two signals are blocked and read when the program asks, so no system call is
  interrupted and nothing happens behind the program's back. A program that never asks can only be ended with
  SIGKILL or a second request after the first was read.
- Signals are held even when the program was started with them ignored (a background job of a shell script
  ignores SIGINT).
- Programs started with `std.process` do not inherit the held signals.
- Other signals are not touched.

## Windows and macOS

`catch_termination` and `on_signals` answer an error that says the signals are not supported there yet, `received`
and `wait` answer 0, and Ctrl-C ends the program as usual.
