# Comparison results

Measured run of `bench/compare` (see its [README](README.md)); the raw numbers,
with every process's value, are in `results.json`.

- Nupp: `core-dev` at `473138c6e` plus this change. Interpreted and jit are the
  bundle runtime on the bridge `scripts/core-bridge` builds, in the `nupp-dev`
  container, with `NUPP_CORE_JIT` unset and set to 1. That runtime is compiled
  ahead of time to arm64 by Nupp's own backend. The cemit column runs the same
  bundle on the bridge `scripts/core-c` builds, whose runtime is the C that
  `cemit` emits, built by the container's C compiler.
- Host: Neoverse-V1 (AWS Graviton3 class), 32 cores, Linux 6.12 aarch64,
  2026-12-16, the run ending at 04:51:15 UTC (`results.json` `date`). The
  one-minute load average was 10.2 to 14.7 before the seven runs and 12.1 after
  them: other builds shared the machine, about 0.4 per core.
- LuaJIT: 2.1.1785763465, the revision `scripts/toolchain.pins` pins (built by
  `scripts/toolchain luajit`, with the repository's patch).
- C: `clang -O2`, Ubuntu clang 18.1.3 from the `nupp-dev` image (compiles
  `workloads.c` in 94 ms).
- Time is the process's CPU time in every column. ns per op, the least of 7
  fresh processes, each the least of 5 timed runs. Every column's answer is
  checked against the others, the jit's against the interpreter's too.

| workload | ops | interpreted | interpreted, cemit runtime | jit | luajit | c -O2 | interpreted/cemit | jit/c | luajit/c | jit/luajit | jit compile ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sumsq | 3000000 | 161.57 | 162.61 | 167.74 | 8.87 | 3.85 | 0.99 | 43.58 | 2.30 | 18.91 | 81 |
| lcg | 3000000 | 175.05 | 174.39 | 180.70 | 8.16 | 4.23 | 1.00 | 42.68 | 1.93 | 22.15 | 131 |
| branchy | 3000000 | 78.25 | 76.97 | 36.91 | 7.03 | 1.71 | 1.02 | 21.57 | 4.11 | 5.25 | 5825 |
| floats | 3000000 | 45.20 | 45.18 | 20.55 | 0.79 | 0.77 | 1.00 | 26.70 | 1.03 | 25.88 | 1918 |
| fib | 2692537 | 120.42 | 120.11 | 119.28 | 3.35 | 0.99 | 1.00 | 120.74 | 3.39 | 35.57 | 0 |
| sieve | 2000000 | 266.69 | 265.87 | 303.50 | 7.72 | 3.12 | 1.00 | 97.22 | 2.47 | 39.33 | 202 |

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
  time (81 and 131 ms) is that of a refused compile.
- The runtime built by Nupp's backend and the runtime built from `cemit`'s C
  by clang interpret at the same speed: `interpreted/cemit` is 0.99 to 1.02 on
  every workload, inside the 1.00 to 1.06 spread of the interpreted column. At
  the level of the interpreter loop, the owned backend is at parity with clang
  on the same graph. This says nothing about guest code, which neither
  compiles ahead of time.
- The jit compile time is the program's own compiler running as bytecode,
  CPU time of `tierup.poll`, for all of a workload's loops. 2 to 6 seconds for
  a loop of a few instructions is the compiler's speed today.
- `floats`: LuaJIT (0.79) and C (0.77) match, since the float sum is one
  dependency chain neither may reorder. The JIT is 26x behind both.
- `sieve`'s jit time is 14% above the interpreter's. The process runs with
  tier-up counting on; the extra is not explained.
- There is no AOT column for guest code. Guest code is not compiled ahead of
  time yet (the optimizing tier in `specs/todo/planning/rewrite-core.md`), so there
  is nothing native to time. The `@aot` functions the language has run on the
  same bytecode runtime as their callers. The cemit column is the runtime's
  ahead-of-time build, not an AOT build of the workload, and is labeled so.

## Paired protocol, A/A

`paired-aa.json` holds `nupp bench --file bench/compare/workloads.bench.nupp
--forks 12 --margin 2 --against ./bin/nupp`, with the same executable on both
sides, run at the same head. It measures what the protocol reports when
nothing changed: every case's verdict is `unchanged`, the change is within
0.22% and every 95% interval is within 0.6% of zero. A real change of 2% or
more would stand out from that. These numbers come from `nupp bench`'s own
runtime, not the bridge's, so they say nothing about the columns above.

## Noise

- The "Worst over best" table in the run's own output (`results.json` holds
  every value) gave, over the 7 processes, 1.00 to 1.08. The widest are jit
  `branchy` (1.08) and interpreted `floats` (1.06). The ratios above are
  meaningful to about that much within this run.
- `c -O2` is under 4 ns per op on every workload, and the loop overhead
  matters more there. `sieve` in C uses bytes, while the Nupp and Lua tables
  hold booleans, which is the representation each language gives.
- LuaJIT numbers are doubles throughout, C is `int64`/`double`.
- One machine, one session, with other work on the machine. There is no
  hosted-runner run: hosted runners are too noisy to time anything.

## Not measured

- AOT of guest code (above), and a statically typed managed language's JIT,
  which the `jit-goals` task also names. That task stays open.
- x86-64: there is no JIT there.
