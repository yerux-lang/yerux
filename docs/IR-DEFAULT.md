# Historical study: making the IR pipeline the default on Linux x86-64

**Status for 3.1.0: complete.** Plain `yerux build` now uses the optimizing IR pipeline; `--direct` opts into the AST
emitter on Linux x86-64. This document's measurements and route counts below describe the pre-3.1 decision study,
not the current default. Data was taken on `main` 19966d92 (3.0.0) with the compiler built from the signed seed, on a
shared 12-CPU machine (load average 6 to 9 while measuring), so absolute times are noisy; ratios and counts are what to read.
Reproduce with `tools/compare_routes.sh -j 3 OUT.tsv` (the corpus) and `python3 tools/bench_routes.py` (the `bench/` programs).

## The two routes

| | direct (`--direct`, opt-in) | IR (default) |
|---|---|---|
| command | `yerux build FILE --direct` | `yerux build FILE` (also `--debug`, `--dwarf`, `--no-opt`, `--target`) |
| path | linked AST -> `selfhost/native.yx` -> ELF | linked AST -> `lower` stage (IR, inlining, range analysis, SROA) -> `x64` stage -> ELF |
| used by | Linux x86-64 only | the default on supported targets |
| falls back to the other | yes: when `native.yx` answers "unsupported", the driver goes through IR | no |

The direct route first tries the program without the library AST; if `native.yx` refuses it ("unsupported: method String.split"), it is run
again with the compiled standard library (`native-library.ast`); only if that is refused too does the driver use the IR pipeline.

## 1. Correctness over the whole suite (717 programs: `tests/*.yx`, `examples/*.yx`, `examples/real/**`)

Every program was built both ways and run, comparing stdout and exit code with the golden (first stderr line for panics).

| | direct | IR |
|---|---:|---:|
| builds and matches | 717 | 717 |
| fails or differs | 0 | 0 |

No program of the corpus differs or fails only on the IR route (`tests/native_matrix.pass` agrees: 710 of 710 for both `direct` and `ir`).
How the default route got each executable:

| class | programs | meaning |
|---|---:|---|
| D | 337 (47%) | `native.yx` alone |
| DL | 378 (53%) | `native.yx` with the library AST ("self skips 376" in the matrix are these) |
| F | 2 | fell back to the IR pipeline: `tests/conc_ffi_libc.yx`, `tests/ffi_errno_threads.yx` ("foreign calls in a program with raw threads") |

Why DL programs need the library (first refusal of `native.yx`): `String.slice` 36, `__spawn_owned` 31, `String.split` 27, `String.starts_with` 22,
`String.trim` 19, `print` of Float 15, `List<String>.join` 14, `Result<..>.unwrap` 13, `String.contains` 12, interpolation of Int 11, `print` of UInt64 11,
`String.parse_int` 10. The direct emitter is not a complete compiler: it needs the IR's library path for most real programs.

### Two defects that only the direct route has, and the corpus does not catch

1. **Memory leak with Copy structs passed by value.** `ps.set(i, step(ps.get(i)))` with `struct P { x: Int, y: Int }` allocates on every call and never frees.
   `bench/src/structs.yx` (1000 particles x 100000 steps) grows to the memory limit and dies with SIGSEGV; the IR route runs it in 11 MiB.
   A minimal loop (3M iterations of `ps.set(0, step(ps.get(0)))`) takes 138 MiB direct and 11 MiB through IR. The corpus has no program that loops long enough, and
   `--native-debug-alloc` (which would report `live` blocks) exists only on the IR route.
   Fixed arrays of scalars are no longer part of this defect: a local that nothing can keep lives in the frame, and a
   function returning such an array writes it into a block of its caller (`tests/direct_array_churn.yx`). Arrays stored
   in structs or lists, arrays of other types and the locals of recursive functions are still allocated in the bump heap.

### Why the direct emitter does not free lists (measured 2026-12-24)

`std.signature` under `build --direct` keeps about 4.9 MB per ECDSA P-256 verification and 10.2 MB per RSA-2048 one
(peak RSS of 10 verifications minus that of none), so the 1 GiB heap holds about 200 or 100 of them; the default
backend stays at 11 MB. That is why `std_signature` and `std_x509` are not in the direct emitter's corpus.

Freeing only the local lists that do not escape would not change that. The one such list in the hot loop is the
scratch `t` of `multiply`; replacing it by a frame array, which is what perfect freeing of it would save, gives
3.6 MB per ECDSA verification (27% less) and 10.0 MB per RSA one (2% less). The rest are lists that functions return
(`add_mod`, `subtract`, the result of `multiply`; RSA makes over 4000 of them to compute R^2 mod n) and the buffers a
list abandons each time it grows.

Reclaiming those needs more than a bounded change: the bump heap has no free operation at all, so it would take a
thread-safe allocator with free lists, ownership drops for lists through returns, moves, struct fields and early exits
(the emitter only runs drops for types with destructors), and proof that no slice or borrowed element outlives a grown
buffer. A mistake there is a use after free, worse than the leak. The default backend already does this, so the
decision is to leave the direct emitter as it is.

2. **`selfhost/native.yx` built by the direct route crashes.** `yerux build selfhost/native.yx` (direct) produces a stage that segfaults (write through a bad pointer
   in a list push) when it compiles a program with the library, e.g. `tests/http_server_loopback.yx` or `examples/real/webkv/main.yx`; built with `--native` it works.
   The other stages built directly (lexer, parser, resolve, types, fmt, driver) pass the lexer, parser and types goldens. Bootstrap uses the IR route, which is why nobody saw it.

## 2. Compile time and run time

### Compile time over the corpus (wall clock per `yerux build`, 3 programs in parallel)

| class | programs | median direct | median IR | total direct | total IR |
|---|---:|---:|---:|---:|---:|
| D | 337 | 27 ms | 194 ms | 22 s | 85 s |
| DL | 378 | 424 ms | 504 ms | 351 s | 407 s |
| F | 2 | 489 ms | 280 ms | 1 s | 1 s |
| all | 717 | 179 ms | 235 ms | 374 s | 492 s (+31%) |

The IR route has a fixed cost of about 135 ms: the `lower` stage reads and processes `native-library.ast` (240 KB) even for a 10-line program
(`01_lists.yx`: emit-ast 15 ms, lower 135 ms, x64 4 ms, against 19 ms for the whole direct build). For programs that use the library the two routes cost about the same.
Executable size: 32.3 MB direct against 36.3 MB IR over the corpus (IR +12%, mostly inlining).

### Run time of `bench/src` (median CPU seconds of 7 interleaved runs)

| program | build direct (ms) | build IR (ms) | run direct (s) | run IR (s) | IR/direct | same output |
|---|---:|---:|---:|---:|---:|---|
| alloc | 16 | 144 | 1.384 | 0.459 | 0.33 | yes |
| arith | 14 | 137 | 0.589 | 0.445 | 0.76 | yes |
| binary_trees | 25 | 166 | 0.074 | 0.080 | 1.09 | yes |
| dot | 18 | 152 | 1.101 | 0.333 | 0.30 | yes |
| fannkuch | 23 | 149 | 0.896 | 0.326 | 0.36 | yes |
| fib | 14 | 149 | 1.341 | 0.693 | 0.52 | yes |
| hashmap | 61 | 231 | 0.063 | 0.042 | 0.67 | yes |
| json | 18 | 150 | 0.009 | 0.008 | 0.88 | yes |
| mandelbrot | 18 | 143 | 0.325 | 0.077 | 0.24 | yes |
| matmul | 19 | 159 | 0.839 | 0.274 | 0.33 | yes |
| nbody | 34 | 188 | 1.410 | 0.265 | 0.19 | yes |
| sieve | 18 | 147 | 0.435 | 0.183 | 0.42 | yes |
| sort | 26 | 157 | 0.503 | 0.282 | 0.56 | yes |
| spectral_norm | 21 | 167 | 0.913 | 0.261 | 0.29 | yes |
| strbuild | 16 | 146 | 0.671 | 0.226 | 0.34 | yes |
| structs | 22 | 154 | 1.017 (crashes with 100000 steps; time of a partial run) | 1.068 | 1.05 | **NO** (direct segfaults) |
| textops | 151 | 168 | 0.141 | 0.081 | 0.58 | yes |

The IR route is faster on 15 of 17 programs, between 1.1x and 5.3x (geometric mean 2.4x), about equal on `binary_trees` (IR 9% slower) and, for `structs`, the direct one does not finish.
**Historical note:** the "1.9x to 5.7x slower than C" in the 3.0.0 notes was measured with `bench/run.py`, which
used the IR route explicitly. At that time plain `yerux build` selected the direct emitter; this changed in 3.1.0,
when the optimizing IR route became the default. (The native times in `bench/baseline.json` come from another machine,
so a ratio to native is not repeated here.)

## 3. What the IR pipeline lacks to be the default

For correctness, nothing found: it built and ran all 717 programs and is already the only route on AArch64 and Windows. What it lacks is about cost and
a few modes:

- **Latency of small programs.** 150 to 190 ms against 20 to 30 ms for programs that the direct route builds without the library (47% of the corpus). Cause: the
  `lower` stage processes the whole library AST each run. A cache of the lowered library, or pruning the library to what the program reaches, should remove most of it.
- **The `unsupported:` list of `lower.yx`** has 130 sites, almost all guards for programs that do not type-check or for combinations the checker already rejects. The ones that
  can be reached by a valid program: an owned operand of `?` without `move`, `+` on Strings without the library, a UInt64 cast with `else`, a range tried from a UInt64,
  cloning an array of owned elements, a lock or `replace` in a program with workers without the thread prelude. None appeared in 717 programs.
- **Modes tied to the IR route already work with it** (`--debug`, `--dwarf`, `--native-debug-alloc`, `--target`); only the direct route lacks them, which is why the driver
  already sends those flags through IR.
- **Foreign calls with raw threads** are IR-only (2 programs), so the IR route is required for the `errno`/`malloc` per-thread fix of 3.0.0.

## Recommendation

**Historical recommendation, completed in 3.1.0:** make the IR route the default on Linux x86-64 and keep the
direct emitter as an opt-in path.

1. Correctness and maintenance: today the default has two routes with different behavior (the leak above, the crashes of `native.yx`), half of the programs
   already depend on the IR pipeline's library for the direct route to work, and AArch64 and Windows only have IR. One route means one set of bugs.
2. Run time: 1.1x to 5.3x faster (geometric mean 2.4x) on the programs the project itself benchmarks, and it is the figure the release notes already claim.
3. Cost: +31% build time over the corpus, concentrated in tiny programs (+170 ms). Mitigate by caching or pruning the library in `lower` (an optimization of the
   IR route, not a reason to keep two). For `yerux test`/`run` loops the extra ~150 ms is the thing to remove first.

Not recommended: porting inlining, range analysis and SROA to the direct emitter. It would duplicate in `native.yx` what `lower`/`x64` already do, on an emitter that
works from the AST without the IR those passes need, and it would leave the library problem (53% of programs) unsolved.

Historical implementation order: (a) fix the by-value struct leak and the `native.yx` crash in the direct emitter, or accept deleting it; (b) cache/prune the library in `lower`;
(c) flip `direct_ast` in `selfhost/yerux-self.yx` to opt-in (`--direct`), regenerate goldens, run `tests/ci.sh`; (d) add a long-running by-value struct test and run
the `bench/` programs in CI so a regression in either route shows.

## Status (3.1): done

The recommendation was taken on branch `mejora/claude-3-irdefault2`:

(a) The direct emitter keeps its two defects (the by-value struct leak and the `native.yx` crash); it is now opt-in, so they only affect
`yerux build --direct`. (b) `lower` prunes `native-library.ast` to the functions the program can reach: a library function (or a method of
an inherent `impl`) is kept when its name is written in what is kept so far; trait impls, structs, traits and the helpers the lowerer asks for
by name (`std__*`, `__*`, the `m__NAME` of a call `NAME`, the float printers when the program has floats) always stay. If the pruned
library fails to check, `lower` checks the whole one (`YERUX_NO_PRUNE=1` disables the pruning). The IR dumped for 1333 programs
(`tests/`, `examples/`, `bench/src`) is byte for byte the one of the unpruned library. (c) `direct_ast` needs `--direct`; goldens regenerated.
(d) `tests/struct_loop.sh` and `tests/bench_default.sh` (a plain `yerux build` of every `bench/src` program: right output, memory within
4x of the reference plus 64 MB) are rows of `tests/run_all.sh`.

Cost of the IR route, same machine, median of 3 builds (`tools/bench_routes.py`):

| program | build IR before (ms) | build IR after (ms) | run IR (s) |
|---|---:|---:|---:|
| alloc | 144 | 79 | 0.444 |
| arith | 137 | 74 | 0.445 |
| fib | 149 | 72 | 0.725 |
| nbody | 188 | 108 | 0.261 |
| structs | 154 | 85 | 1.070 |
| textops | 168 | 91 | 0.080 |
| `examples/01_lists.yx` | 180 | 82 | |

The fixed cost of `lower` fell from about 135 ms to about 55 ms: 140 KB of the 240 KB library do not reach the checker any more, and decoding,
name resolution and checking of the rest cost what remains. The IR is as before, so run times did not change.

### The gap against native with a plain `yerux build`

`python3 bench/run.py --all --runs 5 --check` (default route, 17 programs, best CPU time against the native results saved in `bench/baseline.json`,
whose native sources were removed, so the ratios are approximate): geometric mean **0.96x**; `alloc` 0.49x, `json` 0.49x, `binary_trees` 0.57x,
`sieve` 0.62x, `strbuild` 0.69x, `dot` 0.72x, `nbody` 0.77x, `mandelbrot` 0.87x, `hashmap` 0.88x, `arith` 0.97x, `sort` 0.99x, `fannkuch` 1.11x,
`textops` 1.16x, `spectral_norm` 1.20x, `matmul` 1.62x, `fib` 2.49x, `structs` 3.14x. `fib` (call overhead, no register allocation across calls) and
`structs` (by-value copies of 4-field structs) are what is left. The old "1.9x to 5.7x slower than C" is out of date.
