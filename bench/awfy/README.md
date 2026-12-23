# Are We Fast Yet

The fourteen benchmarks of [Are We Fast Yet](https://github.com/smarr/are-we-fast-yet)
(Marr, Daloze and Mössenböck, "Cross-Language Compiler Benchmarking: Are We
Fast Yet?", DLS 2016) in Nupp, Lua, Java and Rust, for the throughput gates
in the [performance gates spec](../../specs/todo/performance/performance-gates.md).
The micro benchmarks are Bounce, List, Mandelbrot, NBody, Permute, Queens,
Sieve, Storage and Towers; the macro benchmarks are CD, DeltaBlue, Havlak,
Json and Richards.

| Directory | What it holds |
| --- | --- |
| `lua/` | The suite's Lua versions and harness, copied unchanged |
| `java/` | The suite's Java versions and harness, copied unchanged |
| `nupp/` | Ports to typed Nupp: records and structural interfaces for the classes, typed collections for the arrays, and the suite's `som` library as `awfy.som`; `nupp.lua` and `tests/` make `bench/awfy` their project |
| `rust/` | Ports to safe Rust (`#![forbid(unsafe_code)]`), with no dependencies |
| `notices/` | The suite's MIT license and authors |
| `sizes` | Each benchmark's default, smallest and quick inner iterations |

`awfy.pins` names the commit the Lua and Java files come from. To move it,
copy `benchmarks/Lua/*.lua` and `benchmarks/Java/src/` from the new commit,
then carry any change over into the Nupp and Rust ports.

The ports follow the suite's rules: the same algorithms and data structures,
the `som` collections in place of the language's own, and each benchmark's own
`verifyResult` deciding whether a run counts. Each Rust module says where it
had to differ in spelling, such as an arena of nodes linked by index where
Java links objects that point back at each other.

## Running

Every harness takes `BENCHMARK [NUM_ITERATIONS [INNER_ITERATIONS]]` and prints
`BENCHMARK: iterations=1 runtime: Nus` for each iteration, exiting nonzero
when an answer is wrong.

```sh
(cd bench/awfy && ../../bin/nupp build) && bench/awfy/build/nupp/awfy Richards 10 100
(cd bench/awfy/lua && "$(sh ../../../scripts/toolchain luajit)/bin/luajit" harness.lua Richards 10 100)
(cd bench/awfy/rust && R=$(sh ../../gates/toolchain rust) && PATH=$R/bin:$PATH cargo run --release -- Richards 10 100)
```

Java builds with `javac -d OUT $(find bench/awfy/java/src -name '*.java')`
from `bench/gates/toolchain java` and runs as `java -cp OUT Harness Richards
10 100`.

`bench/gates/fixtures/awfy/run RESULT` builds every version, checks each
answer at the smallest size, times them and writes the result
`bench/gates/run --gate throughput-checkpoint OUT` reads. Its header lists
the environment variables that set the process and iteration counts;
`AWFY_QUICK=1` is the smoke run.

`nupp test` in `bench/awfy` checks every Nupp benchmark's answer at its
smallest size, except Havlak, which takes seconds there and which the
fixture's own check covers.

## Timing

The Lua harness times with `os.clock`, processor time, since LuaJIT has no
wall clock finer than a second; the others time wall-clock. The benchmarks
are single-threaded, so the two agree apart from time spent waiting, which a
quiet machine — the gate refuses a loaded one — does not have.
