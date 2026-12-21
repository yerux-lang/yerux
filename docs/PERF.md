# Performance

Yerux builds use the optimizing IR route by default. The optimizer performs leaf inlining, range analysis and scalar replacement; `YERUX_NO_INLINE=1`, `YERUX_NO_RANGES=1` and `YERUX_NO_SROA=1` disable individual passes for diagnosis.

The loop pass (`selfhost/opt_loops.yx`, off with `YERUX_NO_LOOPS=1`) shares loads of list header words, element loads and bounds checks along straight paths, moves loop-invariant code out of loops, runs counted loops in two copies and copies loops with a small literal count in front of themselves (`YERUX_NO_UNROLL=1` turns off only the last). It never changes where a panic happens: a checked operation moves out of a loop only when it is the first thing the first iteration would do, and the unchecked copy of a counted loop runs only when a guard that cannot fail has shown that no check in it can trigger.

The loop pass also rotates small loops (the test of the header is copied to the end of the body; `YERUX_NO_ROTATE=1`) and replaces the product of a counter and a loop invariant by a running value that grows by addition (`YERUX_NO_REDUCE=1`). Only the wrapping operations take part, so neither can change a result or move a panic. After rotation, a counter that only feeds sums with an invariant (`a.get(i * n + k)`) is dropped: the sum is kept in a register that grows by one and the loop tests it against `n + i * n` with an inequality, which is the same test because the loop is entered only when `k < n` and `k` grows by one (`YERUX_NO_LFTR=1`). The literals that the copies of a loop assign to one register are assigned once at the start of the function, so the backend keeps no register for them (`YERUX_NO_CONSTS=1`). Code layout matters on some CPUs: moving a hot loop by a few bytes changed one benchmark by 20 percent in either direction, so compare more than one program.

Three more steps of the loop pass keep the same rule (a failing check fails in the same iteration, with the same message and position):

- Unswitching (`YERUX_NO_UNSWITCH=1`): a small innermost loop with a branch on a register that the loop never writes runs in two copies chosen once in front of them, so the branch disappears from each copy.
- Magnitude bounds (`YERUX_NO_MAGNITUDE=1`): in the guarded copy of a counted loop, a checked sum, difference or product whose operands are all bounded (the counter and the values the guard checks are below 2^27, literals by themselves, `%` by a literal, division by a literal) runs without the overflow check. Values that are not bounded, such as loaded elements and running totals, keep their check.
- The guard itself is folded when the loop bound is a literal (`YERUX_NO_GUARD_FOLD=1`), and rotation accepts latches up to 24 instructions.

If-conversion (`selfhost/opt_select.yx`, off with `YERUX_NO_SELECT=1`): a branch whose arms only compute up to three values with arithmetic that cannot fail (copies, constants, comparisons, wrapping and unchecked sums) becomes straight-line code ending in a `select`, which the x86-64 emitter turns into `cmp` + `cmov` (the comparison that made the test and the select are fused). An arm that can fail, store or call stays behind its branch, so no panic moves. A running maximum or a clamp on random data no longer pays a pipeline flush per miss.

Allocator notes: in threaded programs the bump allocator starts every block on a multiple of its size (at most 64 bytes), so blocks that different threads own never share a cache line. Single-threaded programs have a short path for blocks of 64 bytes (payloads of 25 to 56 bytes). A list of 19 to 56 byte elements starts with a 120-byte block.

Run `python3 bench/run.py --all` for timings on the current machine. Results vary with CPU frequency, kernel scheduling and memory pressure. Compare repeated runs on the same host; do not treat saved measurements as portable guarantees.

The benchmark corpus is in `bench/src/`. `bench/run.py --check` validates outputs and `tests/bench_default.sh` checks the ordinary build route.
