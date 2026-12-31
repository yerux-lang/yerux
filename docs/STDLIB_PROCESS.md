# `std.process`: running other programs

Supported by the Linux x86-64 and AArch64 native targets, and on Windows x86-64 with the differences below.
The Linux implementations use raw syscalls. Failures return an `io.IoError`.
The module relies on user `Drop` (docs/DROP.md).

```
import std.process

var args = List<String>.new()
args.push(String.from("hello"))
match process.run("/bin/echo", args) {
  Ok(o) => { print(o.stdout) print(o.status.show()) }       // "hello\n"   "exit code 0"
  Err(e) => { print("{e}") }
}
```

Note: **`spawn` is a language keyword** (threads), so the function that starts a child is `process.start`.

## API

| Item | Notes |
|---|---|
| `command(program) -> Command` | `program` with a `/` is used as is; a bare name is searched in `PATH` of the child's environment (`/usr/local/bin:/usr/bin:/bin` when it has none). |
| `Command` methods (`var c`) | `arg(a)`, `add_args(list)`, `set_env(name, value)`, `unset_env(name)`, `clear_env()`, `set_dir(path)`, `set_stdin(s)`, `set_stdout(s)`, `set_stderr(s)` with `s: process.Stdio` = `Inherit` (default) / `Null` (`/dev/null`) / `Piped`; `set_stdin_file(path)`, `set_stdout_file(path)`, `set_stderr_file(path)` (the file is emptied), `append_stdout_file(path)`, `append_stderr_file(path)`. |
| File streams | opened by `start` (and `run_command`), so a file that cannot be opened is an `Err`; a relative path is taken from this program's directory, not `set_dir`; a new file is mode 0644 less the umask. The same path for stdout and stderr is opened once and shared, with the mode of stdout. The child is a `Child` as any other: `wait`, `try_wait`, `kill`. |
| `c.new_session()` | the program gets a session of its own (`setsid`): out of reach of this program's terminal and of signals to its process group, such as Ctrl+C. `start` still returns a `Child` to `wait` for, signal and kill; with `detach()` it goes on by itself. On Windows: a console of its own that is not shown and a process group of its own; an `Inherit` stream that is this program's console may not reach it from there, so give a file or a pipe. |
| `c.set_umask(mask)` | the program's file mode creation mask, 0..511 (0o777), set just before it runs; without it the program has this program's mask. Stream files (`set_stdout_file`, ...) are opened by this program, under its own mask. Out of range is `InvalidInput` from `start`. No effect on Windows, which has no such mask. |
| `send_signal(pid, n) -> Result<Int, IoError>` | signals any process by its number, a child or not: `n` 1..64, or 0 to only ask whether there is such a process. `NotFound` when there is none, `PermissionDenied` when it may not be touched; 0 and negative `pid`, which name groups, are `InvalidInput`. A process that ended and was not collected still counts (Linux, macOS). Numbers are reused, so for a program you started prefer `child.signal`. On Windows only 0, 9 and 15: the last two terminate it with exit code 1. |
| `child.detach()` | dropping the `Child` no longer waits for it, nor kills it; `try_wait` and `wait` still collect its status while you hold it. A child that ended and was never collected stays listed by the system until this program ends (Linux, macOS). |
| `start(c) -> Result<Child, IoError>` | fork + exec. `NotFound`, `PermissionDenied` (also a directory or a non-executable file), `InvalidInput` (NUL in program/argument/dir, empty program, bad `set_env` name), `NotFound` for a missing `set_dir` directory (message `change directory '..'`), or the errno of `pipe2`/`fork`. The exec result comes back through a close-on-exec pipe, so a failed exec is reported by `start` itself, not as an exit code 127. |
| `start_detached(c, log) -> Result<Int, IoError>` | starts a program that stays running after this one ends and returns its process id: a session of its own (`setsid`; on Windows a console that is not shown and a process group of its own), no input, stdout and stderr written to the file `log` (mode 0600, emptied if present). The stream modes of `c` are not used. Nothing here waits for it; a parent that goes on running keeps the exit record of an ended one until it ends. A program that cannot be started is an `Err`, as with `start`. |
| `run(program, args) -> Result<Output, IoError>` | stdin empty, stdout and stderr captured, waits. |
| `run_inherited(program, args) -> Result<ExitStatus, IoError>` | Inherits stdin, stdout and stderr and waits for the child. |
| `run_command(c) -> Result<Output, IoError>` | same for a prepared Command: unset (Inherit) stdin becomes `Null`, unset stdout/stderr are captured; `Null`/`Piped` you set win. |
| `Output { status: ExitStatus, stdout: String, stderr: String }` | invalid UTF-8 is converted lossily (non-ASCII byte -> `?`); use `read_stdout_bytes` for exact bytes. |
| `ExitStatus { code, signal }` | `code` 0..255 or -1 when killed; `signal` 0 or the signal number; `success()`; `Show`: `exit code 3` / `signal 9`. |
| `id() -> Int` | this process's pid. |

`Child` (owned; use `var`): `id()`, `write_stdin(s)`, `write_stdin_bytes(b: view [UInt8])`, `close_stdin()`,
`read_stdout()`, `read_stderr()` (to end of stream, `InvalidData` when not UTF-8), `read_stdout_bytes()`,
`read_stdout_into(buf)` (read a chunk into a mutable byte slice, returning 0 at EOF or for an empty slice),
`wait()` (closes stdin first; repeating it returns the same status), `try_wait() -> Result<Option<ExitStatus>>`,
`signal(n)` (1..64), `kill()` (SIGKILL), `communicate(input) -> Result<Output>`.

`communicate` is the safe way to talk to a child that reads and writes a lot: it feeds `input` to stdin and
drains stdout and stderr in one `poll(2)` loop with non-blocking descriptors, so none of the three pipes can
fill up and stall the others (tested with 3 MB through `cat`, and 1 MB + 1.5 MB on stdout/stderr while sending
a big stdin). `write_stdin` followed by `read_stdout` by hand can deadlock when the child's output exceeds the
pipe buffer (64 KiB) while you are still writing.

## Environment

The child's environment is this process's current one, i.e. including every `env.set` / `env.remove`
(`io.env_vars()`), then `clear_env`, `set_env` and `unset_env` of the command in that order of
precedence (`clear_env` first). Entries are rebuilt as a fresh `envp` block for `execve`.

## Ownership, Drop, zombies

- `Child` has a destructor: when it is dropped it closes whatever pipe ends are still open (stdin first, so a
  child blocked reading stdin sees EOF) and, if it was never waited for, **waits for it** (blocking). No
  zombies and no leaked descriptors, also on early returns and error paths (a failed `start` reaps the
  half-started child). A child that keeps running and ignores its closed stdin makes the drop block: `kill()` it
  first. A `Child` is move-only; using it after `move` is an error.
- Internal `process.Fd` is the same idea for one descriptor (public only because `Child` has it as a field).
- Test: `tests/process_leaks.yx` (651 spawns of every kind; `/proc/self/fd` count and `wait4(-1, WNOHANG)`
  == ECHILD are checked after each group).

## Signals and pipes

- When a child gets a piped stdin the **parent ignores SIGPIPE** (process-wide, from then on) so a write to a
  child that stopped reading is `BrokenPipe`, not a fatal signal. The child gets the default SIGPIPE
  disposition back before `exec`.
- The child also starts with SIGINT and SIGTERM unblocked: a parent that holds them with `std.signal`
  ([STDLIB_SIGNAL.md](STDLIB_SIGNAL.md)) does not pass that on to the programs it runs.
- Pipes are `O_CLOEXEC`; descriptors are moved above 2 before `dup2`, so closed standard streams in the parent
  do not break the redirection.
- Exit/termination decoding follows `wait4`: low 7 bits = signal, else `(status >> 8) & 255`.

## Implementation notes

`start` builds everything the child needs before `fork` (argv, envp and PATH candidates as raw NUL-terminated
blocks, the three source descriptors, a scratch block), so the child only runs raw syscalls: `dup2` x3,
`chdir`, `rt_sigaction`, then `execve` for each candidate path (first non-ENOENT/ENOTDIR error wins), and on
failure writes the errno down the error pipe and `exit_group(127)`. The native runtime syscall path
flushes native's `stdout` before every call, so the child never inherits buffered output.

## Tests

`tests/process_basic.yx` (echo, args, PATH, exit codes, signals, kill/try_wait, cat via `communicate` and via
explicit pipes, stdio modes, cwd, bad-input errors), `env_process.yx`, `process_session.yx` (sessions, umask, signalling by number; also on Windows and macOS), `process_pipes.yx` (big data, broken
pipes), `process_leaks.yx`; checker errors `e1300`..`e1304`. All run on native, native and ASan; the first three
and `process_leaks` also under `tests/leakcheck.sh` (`env_process` uses `env.set`, which keeps its table until
exit by design, so it is not in the leak list).

## Limitations / not done

- `fork` is only safe while the program is single-threaded (use it before starting workers).
- No `Stdio` from another child's pipe (no redirect chaining), no process groups beyond those of `new_session`,
  no `setuid`, no `wait` with a timeout, no `posix_spawn`/`vfork` (the whole address space is copied lazily by
  `fork`), no shell-quoting helpers.
- stdout/stderr text is lossy in `Output`; stdin is fed as `String` or `[UInt8]` (bytes are copied).
- Windows: `CreateProcessW`. Arguments made only of letters, digits and `-_./\\:=,+@` are passed bare and the rest
  quoted by the standard Windows command-line rules, so `cmd.exe /c` works; `cmd.exe` applies rules of its own to what is inside the
  quotes. There are no signals: `signal` and `send_signal` accept 9 and 15 and terminate the process. `tests/pe_process.yx`. `program` and `set_dir` are handed to
  Windows as written: `/` and `\` both work in them.

`process.run_timeout(program, args, timeout_ms)` captures stdout/stderr and returns `Some(Output)` on exit or kills and reaps the child before returning `None` on timeout. Timeout must be positive. The pipes are drained while it waits, so a child that
writes more than a pipe holds does not block. Tests: `tests/process_timeout.yx`,
`tests/process_timeout_output.yx`.
