# Comparison results

First measured run of `bench/compare` (see its [README](README.md)); the raw
numbers, with every process's value, are in `results.json`.

- Nupp: `core-dev` at `7ca449f0b` plus this suite. Interpreted and jit are the
  bundle runtime on the C bridge, in the `nupp-dev` container, with
  `NUPP_CORE_JIT` unset and set to 1.
- Host: Neoverse-V1 (AWS Graviton3 class), 32 cores, Linux 6.12 aarch64,
  2026-12-15, the run ending at 17:52:57 UTC (`results.json` `date`). The one-minute load average was 2.9
  to 3.8 before the seven runs and 3.3 after them. That is a quiet machine for
  one process at a time, not an idle one.
- LuaJIT: 2.1.1785763465, the revision `scripts/toolchain.pins` pins (built by
  `scripts/toolchain luajit`, with the repository's patch).
- C: `clang -O2`, Ubuntu clang 18.1.3 from the `nupp-dev` image (compiles
  `workloads.c` in 91 ms).
- Time is the process's CPU time in every column. ns per op, the least of 7
  fresh processes, each the least of 5 timed runs. Every column's answer is
  checked against the others, the jit's against the interpreter's too.

| workload | ops | interpreted | jit | luajit | c -O2 | jit/c | luajit/c | jit/luajit | jit compile ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sumsq | 3000000 | 163.73 | 170.55 | 8.87 | 3.85 | 44.31 | 2.30 | 19.23 | 80 |
| lcg | 3000000 | 176.13 | 182.35 | 8.17 | 4.23 | 43.07 | 1.93 | 22.33 | 130 |
| branchy | 3000000 | 78.52 | 36.84 | 7.03 | 1.71 | 21.58 | 4.12 | 5.24 | 5747 |
| floats | 3000000 | 45.62 | 20.54 | 0.79 | 0.77 | 26.70 | 1.03 | 26.03 | 1882 |
| fib | 2692537 | 119.99 | 119.03 | 3.32 | 0.99 | 120.67 | 3.37 | 35.85 | 0 |
| sieve | 2000000 | 266.20 | 301.46 | 7.70 | 3.12 | 96.49 | 2.46 | 39.16 | 199 |

## Where Nupp stands

- The JIT is far from both goals. On the two loops it speeds up it is 2.2x
  (`floats`) and 2.1x (`branchy`) faster than the interpreter, and 22x to 27x
  slower than `clang -O2` and 5x to 26x slower than LuaJIT. The goals are
  parity with `clang -O2` and with the best JITs.
- `sumsq`, `lcg`, `fib` and `sieve` do not speed up. The tier-up compiler
  reported two refusals: "no loop is left in the code" and "the header's
  opcode has no handler graph". `fib` has no loop and `sieve` reads tables,
  so those two are expected. Why `sumsq` and `lcg` stay interpreted is not
  investigated; they differ from the two that speed up by multiplying
  integers (`i * i`, `x * 75`) inside the loop. That is the first thing to
  look at, and may be a compiler bug or a missing handler graph. Their compile
  time (80 and 130 ms) is that of a refused compile.
- The jit compile time is the program's own compiler running as bytecode,
  CPU time of `tierup.poll`, for all of a workload's loops. 2 to 6 seconds for
  a loop of a few instructions is the compiler's speed today.
- `floats`: LuaJIT (0.79) and C (0.77) match, since the float sum is one
  dependency chain neither may reorder. The JIT is 26x behind both.
- `sieve`'s jit time is 13% above the interpreter's. The process runs with
  tier-up counting on; the extra is not explained.
- There is no AOT column. The interpreted column's runtime is compiled ahead
  of time to arm64 by Nupp's own backend; `cemit` (the C runtime of
  `scripts/core-c`) is not on this path, and it emits the runtime, not the
  workload. Guest code is not compiled ahead of time yet
  (`guest-aot` in `specs/todo/compiler/compiled-tiers.md`), so there is
  nothing native to time. The `@aot` functions the language has run on the
  same bytecode runtime as their callers.

## Noise

- The table under "Worst over best" in the run's own output (`results.json`
  holds every value) gave, for the 7 processes of this run, worst over best
  of 1.00 to 1.07 in every column, except 1.14 for LuaJIT `fib` and 1.06 for
  interpreted `floats`. The ratios above are meaningful to about that much
  within this run.
- `c -O2` is under 4 ns per op on every workload, and the loop overhead
  matters more there. `sieve` in C uses bytes, while the Nupp and Lua tables
  hold booleans, which is the representation each language gives.
- LuaJIT numbers are doubles throughout, C is `int64`/`double`.
- One machine, one session. There is no hosted-runner run: hosted runners
  are too noisy to time anything.

## Not measured

- AOT (above), and a statically typed managed language's JIT, which the
  `jit-goals` task also names. That task stays open.
- x86-64: there is no JIT there.
