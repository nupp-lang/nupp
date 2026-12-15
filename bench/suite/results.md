# Benchmark suite results

First measured run of `bench/suite` (see its [README](README.md)); the raw
numbers are in `results.json`.

- Nupp: `core-dev` at `13cb85646`. Interpreted and jit are the bundle runtime
  on the C bridge, in the `nupp-dev` container, with `NUPP_CORE_JIT` unset
  and set to 1.
- Host: Neoverse-V1 (AWS Graviton3 class), 32 cores, Linux 6.12 aarch64,
  2026-12-15 16:44 to 16:49 UTC. Other builds and test runs shared the
  machine: the load average was 25 to 27 for most of the run and 8 at its end.
- LuaJIT: 2.1.1785763465, the revision `scripts/toolchain.pins` pins (built by
  `scripts/toolchain luajit`, with the repository's patch).
- C: `clang -O2`, Ubuntu clang 18.1.3 from the `nupp-dev` image (compiles
  `workloads.c` in 98 ms).
- ns per op, the least of 7 fresh processes, each the least of 5 timed runs.

| workload | ops | interpreted | jit | luajit | c -O2 | jit/c | luajit/c | jit/luajit | jit compile ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| sumsq | 3000000 | 164.01 | 170.51 | 8.87 | 3.85 | 44.29 | 2.30 | 19.22 | 85 |
| lcg | 3000000 | 176.67 | 182.12 | 8.17 | 4.23 | 43.01 | 1.93 | 22.30 | 131 |
| branchy | 3000000 | 79.11 | 36.78 | 7.03 | 1.72 | 21.37 | 4.08 | 5.23 | 6808 |
| floats | 3000000 | 47.17 | 20.54 | 0.79 | 0.77 | 26.70 | 1.03 | 25.90 | 2269 |
| fib | 2692537 | 119.52 | 120.92 | 3.32 | 0.97 | 124.80 | 3.43 | 36.40 | 0 |
| sieve | 2000000 | 265.33 | 303.40 | 9.32 | 3.16 | 96.15 | 2.95 | 32.57 | 226 |

## Where Nupp stands

- The JIT is far from both goals. On the one loop kind it speeds up (`floats`,
  `branchy`) it is 2.3x and 2.2x faster than the interpreter, and 21x to 27x
  slower than `clang -O2` and 5x to 26x slower than LuaJIT. The goals are
  parity with `clang -O2` (AOT) and with the best JITs.
- `sumsq`, `lcg`, `fib` and `sieve` do not speed up. The tier-up compiler
  reported two refusals: "no loop is left in the code" and "the header's
  opcode has no handler graph". `fib` has no loop and `sieve` reads tables,
  so those two are expected. Why `sumsq` and `lcg` stay interpreted is not
  investigated; they differ from the two that speed up by multiplying
  integers (`i * i`, `x * 75`) inside the loop. That would be the first
  thing to look at, and may be a compiler bug or a missing handler graph.
  Their compile time (85 and 131 ms) is that of a refused compile.
- The jit column's compile time is the program's own compiler running as
  bytecode on one loop set, and it is CPU time of `tierup.poll`. 2 to 7
  seconds for a few instructions of loop is the compiler's speed today, not
  the JIT's steady state.
- `floats`: LuaJIT (0.79) and C (0.77) match, since the float sum is one
  dependency chain neither may reorder. The JIT is 26x behind both.
- There is no AOT column. Guest code is not compiled ahead of time yet
  (`guest-aot` in `specs/todo/compiler/compiled-tiers.md`), so there is
  nothing native to time. The `@aot` functions the language has run on the
  same bytecode runtime as their callers.

## Noise

- The two complete runs of this suite agree to within 3% on every compiled
  column (luajit, c, jit) and within 6% on the interpreted column: `branchy`
  75 and 79, `floats` 46 and 47, `sieve` 266 and 265.
- The host was not quiet. The load was 25 to 27 on 32 cores, so about 0.8 per
  core, below the 0.9 line the dev desktop uses. Least-of-N removes most of the
  effect of that, not the cache and memory-bandwidth sharing of the other
  work. Treat differences under 10% as noise.
- `c -O2` for `branchy`, `floats`, `fib` and `sieve` is under 4 ns per op, so
  the clock's granularity and loop overhead matter more there. `sieve` in C
  uses bytes, while the Nupp and Lua tables hold booleans, which is the
  representation each language gives.
- LuaJIT numbers are doubles throughout, C is `int64`/`double`. All checksums
  agree in every column; `run.lua` stops when one differs.
- Only one machine, one run. ARM64 hosted-runner numbers come from the
  `Benchmark suite` workflow and are not in this file yet.

## Not measured

- AOT (above), and a statically typed managed language's JIT, which the
  `jit-goals` task also names. The task stays open.
- x86-64: there is no JIT there.
