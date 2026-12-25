# Robustness

The selfhost compiler and native runtime are exercised by `tests/run_all.sh`, the fuzz programs under `tools/fuzz/` and `tests/fuzz_*.py`, and the fixed-point tests for compiler stages. Regression tests cover malformed input, allocation failure, stack limits, networking and filesystem errors.

Use `tests/runtime_hostile.sh` for hostile runtime inputs and `tests/selfhost_elf_fixedpoint.sh` for stage reconstruction.

## What is guaranteed

A program that passes `check` and does not use `unsafe`, `unchecked` or a foreign call behaves as follows. The behaviour is checked by tests, not proved.

- **Ownership.** A value has one owner. Use after move, a move out of a list element or struct field, a name borrowed from a collection that is then changed, two uses of one variable in a call where one changes it, and a loop that changes the list it reads are compile errors. `Drop` runs once per owned value.
- **Integers.** `+ - * / %`, negation, `abs` and every sized or range conversion are checked. Overflow, division by zero, `MIN / -1` and a value outside the target type end in a panic with exit code 101 (`integer overflow in ...`, `integer conversion out of range`). Wrapping and truncating operations exist only under their own names.
- **Ranges.** `Int<lo..hi>` values are proved by the checker or tested at the conversion. `unchecked(x)` (inside `unsafe`) is the only way to skip the test; `--check-ranges` re-verifies it.
- **Bounds.** List, array and string indexing, `slice`, `insert`, `remove`, `truncate` and `repeat` panic on a bad index, range or negative count. A failed list or array index reports both numbers (`panic: index out of range: index 7, length 5`); the text is built in a cold stub after the function, so the checked access costs the same as before. The AArch64 backend and the compile-time evaluator still print the short message. String slicing and `char_at` panic on a cut inside a UTF-8 character or on an invalid sequence.
- **Memory exhaustion.** An allocation that fails ends in `panic: out of memory` (exit 101), also for a list that grows without end. `String.repeat` panics before allocating when the result size cannot be represented.
- **Recursion.** Unbounded recursion on the main thread or on a spawned thread ends in `panic: stack overflow` (exit 101) on x86-64 Linux and Windows (see the limits below for AArch64). Dropping a very long `Box` chain does not recurse.
- **Threads.** Values moved into `spawn` must be thread-safe (`Shared`, `Mutex`, `Atomic`, `Sender`); a worker started in a loop and never joined, a borrow captured by a worker and a lock held across a wait are compile errors. `Mutex`, `Barrier`, `Semaphore` and bounded channels were stress-tested for lost updates and deadlocks.
- **Standard library input.** `std.json` limits nesting to 128 and rejects out-of-range numbers, bad escapes and trailing garbage. `std.http_server` enforces the limits in `Config` (head, headers, URI, body, chunked trailers). `static_file` refuses `..`, hidden names, NUL, backslashes, absolute names and symbolic links. `std.fs` calls reject a path that contains a NUL byte instead of cutting it. `std.path.relative` returns an error when the start path climbs out of the common prefix.

## What is not guaranteed

- Code inside `unsafe`, `unchecked(...)` and calls into foreign libraries (`extern`) can break every rule above. The compiler only bounds where they may appear.
- A panic ends the process (exit 101). Destructors of values alive in the panicking thread are not run, so a program cannot rely on `Drop` for cleanup that must survive a panic.
- A discarded temporary (`l.swap_remove(0)` as a statement) is dropped at the end of its block, not at the end of the statement.
- Deadlocks that follow from the program's own locking order, a thread that never sends, or a `Once` whose action panics are not detected, with one exception: a program in which no thread can ever be started (no `spawn`, no foreign import) panics with `deadlock: the only thread waits for a wake-up that nobody can send` instead of hanging when it would sleep on a channel (`recv` on an empty channel whose sender it holds, `send` on a full bounded channel), a held lock or a semaphore. The check runs only when the thread is about to sleep, and only in the x86-64 backend. It is not done when threads exist: telling that every thread sleeps would need a global count of live and sleeping threads, kept up to date by `spawn`, thread exit, `join`, locks, barriers and I/O, and a count that is briefly stale between a wake-up and the decrement would turn a correct program into a false panic. A panicked thread also never decrements such a count.
- Stack depth is fixed: 256 MiB for the main thread and 2 MiB for a spawned thread.
- The AArch64 backend has no alternate signal stack: unbounded recursion there, on the main thread or on a spawned one, ends in SIGSEGV (exit 139) instead of `panic: stack overflow`. It is not implemented because the code cannot be run or verified in this environment, and a hand-encoded signal handler that was never executed would be a risk worse than the documented limit. Programs linked to the system library with its own thread library also use other thread stacks, so the thread report applies only to the x86-64 backend without that library.
- Timing side channels, resource exhaustion by many small requests or connections, and the behaviour of `std.crypto` against a hostile peer are outside these checks.
- `std.path` is lexical: it does not see symbolic links, and `join` with an absolute second argument returns that argument.
- Fuzzing finds bugs, it does not prove their absence.

## Fuzz history

| Run | Seed | Result |
| --- | --- | --- |
| `fuzz_syntax.py` | 77001, 1500 cases | 0 failures |
| `fuzz_stdlib.py` | 77002, 3500 cases (json, csv, toml, text, args, fmt) | 0 discrepancies |
| `fuzz_backends.py` | 77003, 600 programs | 600 matched |
| `fuzz_unsound.py` | 880011 (400), 880012 `--soup` (300) | 0 holes |
| `fuzz_range.py` | 880013, 40 programs | OK |
| `fuzz_coll.py`, `fuzz_io.py`, `fuzz_text.py` | 880014 to 880016 | 0 mismatches |

## Bugs found by the hostile pass

- A stack overflow in a spawned thread ended with SIGSEGV (exit 139) instead of `panic: stack overflow`, because only the main thread had an alternate signal stack. Fixed in `selfhost/x64.yx`; test `tests/conc_thread_stack_overflow.yx`.
- `std.path.relative("../a", "b")` returned a wrong path, and `relative("a/..", "b")` returned `../b`. The first is now an error and the second gives `b`; test `tests/path_relative_dotdot.yx`.
- `String.repeat` with a huge count looped until memory ran out, and looped forever for an empty string. It now panics before allocating, and returns at once for an empty string; test `tests/string_repeat_overflow.yx`.
- `std.http` accepted a status such as `-12` or `+20` from a hostile server. The status must now be three digits followed by a space or the end of the line, otherwise the reply is an `InvalidData` error; test `tests/net_http_hostile_response.yx`. New hostile tests without a defect found: `tests/net_hostile_arguments.yx` (ports, limits, counts and delimiters of `std.net`) and `tests/conc_channel_hostile.yx` (close while senders or receivers wait, send after close, producers racing a close, `select` over closed channels).
- Not detected: a thread that waits on a channel whose only sender it owns itself waits forever (no deadlock detection), as listed above. `net.address` accepts a literal that only looks like an address (`999.1.1.1`) and `connect` or `listen` refuses it.

### Round `seg3`

- `std.process.run_timeout` read the child's output only after it exited, so a child that wrote more than a pipe holds (64 KiB) always stalled and was reported as timed out. Output is now drained while waiting; test `tests/process_timeout_output.yx`.
- `std.net.read_until` rescanned the whole buffer after every chunk (quadratic with a peer that sends one byte at a time). The search now resumes where it stopped; test `tests/net_read_until_split.yx`. `std.http` also has a total time limit (60 s) on reading a response.
- `io.read_file`, stdin `read_all` / `read_line`, `fs.File.read_to_string`, `Reader.read_line` and `Reader.read_to_string` (256 MiB) and `File.read_to_end` (64 MiB) were unbounded, so reading `/dev/zero` ran out of memory. They now return an `InvalidData` error; test `tests/hostile_read_unbounded.yx`.
- `std.time.utc_from_unix` panicked with an integer overflow for the extreme Unix times; test `tests/time_extreme_unix.yx`.
- `std.fmt` padding widths and precisions are bounded (`fmt.MAX_WIDTH`, 64 MiB) and panic before allocating; test `tests/fmt_width_limit.yx`.
- `std.regex` rejects a pattern with groups nested more than 200 deep instead of exhausting the stack; test `tests/regex_deep_nesting.yx`.
