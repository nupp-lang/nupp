# Nupp comparison

The same eight workloads in five forms, to see where Nupp stands:

| column | what runs |
| --- | --- |
| interpreted | `workloads.nupp` as a bundle on the bridge, `NUPP_CORE_JIT` unset. The interpreter is the bundle runtime, compiled ahead of time to arm64 by Nupp's own backend (`scripts/core-bridge`). `cemit`'s C runtime (`scripts/core-c`) is not on this path |
| cemit | optional: the same bundle on the bridge `scripts/core-c` builds, whose runtime is the C that `cemit` emits, built by the C compiler. Set `BENCH_CBRIDGE` to it. Compares the owned backend with the C compiler on the same runtime |
| jit | the same bundle with `NUPP_CORE_JIT=1`, after its hot loops tiered up |
| luajit | `workloads.lua`, the same algorithm as plain Lua (run-time Lua is not a performance goal; this is the reference engine), on the LuaJIT `scripts/toolchain.pins` pins |
| c | `workloads.c` built with `clang -O2` |

There is no AOT column for guest code: it is not compiled ahead of time yet
(the `guest-aot` task in `specs/todo/compiler/compiled-tiers.md`). The only
ahead-of-time path for a workload is none: `cemit` emits the runtime, not
guest code, as C. The cemit column is that runtime's ahead-of-time build, not
an AOT build of the workload, and is labeled so. Add an AOT column when
`guest-aot` lands.

The workloads are `sumsq`, `lcg`, `branchy` and `floats` (integer and float
loops), `fib` (recursion), `sieve` (a table), `calls` (a loop calling a named
function) and `closures` (a loop calling a closure that writes what it
captured). Each checksum must agree in every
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
are noise to a gate. Run it by hand on a quiet Linux machine (`run.lua` reads `/proc/loadavg`;
macOS is untested).

## Running it

```sh
./bin/nupp run bench/compare/stage.lua build/bench-stage   # prints the bridge path
sh scripts/toolchain luajit                              # prints the LuaJIT prefix
sh scripts/core-c --no-format                            # optional: the cemit bridge, build/core-c/bridge/nupp-core
BENCH_BRIDGE=<bridge> BENCH_STAGE=build/bench-stage BENCH_CBRIDGE=<cemit bridge> \
BENCH_LUAJIT=<prefix>/bin/luajit BENCH_CC=clang \
  <prefix>/bin/luajit bench/compare/run.lua build/bench-compare
```

It writes `results.md` and `results.json` there. On a host that is not arm64
the Nupp columns are skipped and the table says "arm64 host pending".
`results.md` in this directory is the last measured run kept in the repository.
There is no workflow: hosted runners are too noisy to time anything, so runs
are made by hand on a quiet host.

## Paired runs

`workloads.bench.nupp` is the same eight workloads as `debug.bench` cases, for
the paired protocol: it tells whether a change to the compiler or runtime moved
them, with two Nupp executables on one source.

```sh
./bin/nupp bench --file bench/compare/workloads.bench.nupp --forks 12 --margin 2 \
  --against ./build/baseline/bin/nupp
```

It cannot compare with LuaJIT or C; `run.lua` does that. `paired-aa.json` is
the same executable against itself, which shows the protocol's noise floor.
Each case asserts its answer, so a copy that drifts from the others fails.

## Limits

- `stage.lua` repeats the staging of `tests/compiler/pe/petieruptest.lua`
  rather than sharing it. Share it when that test moves it into a helper.
- The tier-up compiler handles a few opcodes. A loop continues through its
  calls into the functions they enter and makes library calls; loops that
  use other opcodes, tables among them, stay interpreted, and `fib` has no
  loop to tier up, so the jit column equals the interpreted one for them.
  That is a measurement, not a harness fault.
