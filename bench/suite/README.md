# Benchmark suite

The same six workloads in four forms, to see where Nupp stands:

| column | what runs |
| --- | --- |
| interpreted | `workloads.nupp` as a bundle on the bridge, `NUPP_CORE_JIT` unset |
| jit | the same bundle with `NUPP_CORE_JIT=1`, after its hot loops tiered up |
| luajit | `workloads.lua` on the LuaJIT `scripts/toolchain.pins` pins |
| c | `workloads.c` built with `clang -O2` |

There is no AOT column: guest code is not compiled ahead of time yet (the
`guest-aot` task in `specs/todo/compiler/compiled-tiers.md`). Add one when it
lands.

The workloads are `sumsq`, `lcg`, `branchy` and `floats` (integer and float
loops), `fib` (calls) and `sieve` (a table). Each checksum must agree in every
column, or the run stops. `ops` is what one ns is per: loop turns, calls of
`fib`, or sieve slots.

Numbers are the least ns per op over `BENCH_RUNS` fresh processes, each the
least of `BENCH_REPS` timed runs. The JIT column also reports the compile time
of the program's own compiler (running as bytecode) for all of a workload's
loops.

Time is the process's CPU time in all four columns. `results.json` also holds `jit-cold`: the interpreted runs inside the JIT
process, before its code is published, with tier-up counting on. It is kept to
compare with `interpreted`, and is not a table column. The JIT runs on ARM64
only. Do not run this on a pull request: a hosted or shared machine's timings
are noise to a gate. Run it by hand on a quiet machine; the hosted-runner
workflow's numbers are labeled as such and are not kept in `results.md`.

## Running it

```sh
./bin/nupp run bench/suite/stage.lua build/bench-stage   # prints the bridge path
sh scripts/toolchain luajit                              # prints the LuaJIT prefix
BENCH_BRIDGE=<bridge> BENCH_STAGE=build/bench-stage \
BENCH_LUAJIT=<prefix>/bin/luajit BENCH_CC=clang \
  <prefix>/bin/luajit bench/suite/run.lua build/bench-suite
```

It writes `results.md` and `results.json` there. The `Benchmark suite`
workflow does the same on a hosted ARM64 runner, by hand or weekly.
`results.md` in this directory is the last measured run kept in the repository.

## Limits

- `stage.lua` repeats the staging of `tests/compiler/pe/petieruptest.lua`
  rather than sharing it. Share it when that test moves it into a helper.
- The tier-up compiler handles a few opcodes. Loops that use others, calls
  and tables stay interpreted, so the jit column equals the interpreted one
  for them. That is a measurement, not a harness fault.
