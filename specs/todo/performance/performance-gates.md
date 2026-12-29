---
category: Performance
---

# Performance gates

The core rewrite is measured by gates: throughput, native throughput, tail
latency, ownership costs and rebuild time. They report how far the core is
from its eventual targets and stop no work. This spec builds the fixtures, the measurement method and the scripts that
report each gate as passed, failed or unavailable, and records today's
numbers as the baseline every later phase is judged against.

```sh
bench/gates/run --gate throughput build/gates
```

## Requirements

- Report every gate in the
  [rewrite plan's gates](../planning/rewrite-core.md#gates) from one
  command, as pass, fail or unavailable, with the numbers behind the
  verdict.
- Run reference implementations of the same programs beside Nupp's, each
  checked against the others' results, so no column wins by computing
  something else.
- Measure throughput at steady state and latency without coordinated
  omission, so a warmed JIT and an ahead-of-time binary are measured alike.
- Measure compile time the way a developer feels it: a cold self-build, a
  body edit, an interface edit, and peak memory.
- Record each process's retired instructions and cycles beside its time, as a
  second signal that never decides a gate.
- Record a baseline for today's compiler before the rewrite changes it.
- Run on two pinned machines, an Apple M1 Mac mini and one x86-64 Linux host,
  and never on hosted CI runners, whose timings are noise to a gate.

## Design

### Gate harness

`bench/gates/run --gate NAME OUT` checks the machine, runs the fixtures
the gate names, and hands their results to `gates.main`, the Nupp program
under `bench/gates/src/`, which applies the statistics below and writes
`report.json` and `report.md` under OUT. `--report NAME OUT` reports on
the results already in OUT without running anything. A gate is passed or failed only when every
fixture it names produced a result on that machine. A gate whose input
does not exist yet, such as the collector fallback report before a
compiler emits one, is unavailable, and an unavailable gate is not a pass.

| Gate | Fixtures | Target |
| --- | --- | --- |
| `throughput-checkpoint` | Are We Fast Yet, with HotSpot limited to its C1 baseline compiler | Geometric mean of Nupp's time over the reference's at or below 1.0 |
| `throughput` | Are We Fast Yet, with the managed-runtime references | Geometric mean at or below 1.0 against the faster reference on each benchmark |
| `stencil-speedup` | Are We Fast Yet, interpreted and in [stitched code](../compiler/stencil-tier.md#the-speedup-gate) | Geometric mean of the interpreter's time over stitched code's at or above 2.0 |
| `native-throughput` | Benchmarks Game subset, with the native reference | Geometric mean at or below 1.2 |
| `tail-latency` | Frame and server fixtures, with the native reference | p99 and p999 each at or below 1.1 times the reference's |
| `collector-fallbacks` | Fallback report of the idiomatic fixtures | No fallback on a hot path |
| `rebuild` | Compile fixtures | The rebuild budgets in [Targets](#targets) |

Every ratio but `stencil-speedup`'s is Nupp over the reference, so lower is
better, and the report gives each ratio's 95% confidence interval beside the
point estimate. A report's `passed` or `failed` says whether the target is met,
and nothing else reads it.

### Targets

The owner approved these numbers on 26 December 2026 as eventual targets. The
new core is made correct first and then improved toward them in
[measured steps](performance-tuning.md#design), so no merge, phase or deletion
waits on one.

| Measure | Target | M1 Mac mini | x86-64 Linux |
| --- | --- | ---: | ---: |
| Throughput checkpoint, over HotSpot C1 | 1.0 | 42.3 | 56.7 |
| Throughput, over the faster managed runtime | 1.0 | 95.4 | 126.8 |
| Native throughput, over Rust | 1.2 | 42.4 | 61.3 |
| Frame p99, over Rust | 1.1 | 63.7 | 17.1 |
| Frame p999, over Rust | 1.1 | 41.4 | 20.8 |
| Server p99 and p999 at 50% load, over Rust | 1.1 | Can't keep up | Can't keep up |
| Server p99 and p999 at 80% load, over Rust | 1.1, on x86-64 Linux only | Not usable | Can't keep up |
| Legacy fallbacks on hot paths | 0 | No report yet | No report yet |
| Body edit to first diagnostic | 0.1 s | 9.23 s | 12.46 s |
| Body edit to a runnable dev binary | 0.5 s | 82.26 s | 109.83 s |
| Cold self-build | 120 s | 213.83 s | 275.88 s |
| Self-build after a body edit | 20 s | 77.59 s | 106.36 s |
| Self-build after a layout edit | 45 s | 95.31 s | 121.93 s |
| Peak memory of the self-build | 2.5 GiB | 2.30 GiB | 2.21 GiB |

- The two machine columns are the baselines under `bench/gates/results/`, from
  the compiler at b932b5e9e.
- `bench/gates/budgets.json` holds the last six rows, one number for both
  machines.
- On the Mac mini Rust's own p99 at 80% load ranged from 3.4 ms to 300 ms, so
  that row counts only on x86-64 Linux. The report still prints it on both.
- Rust's frame p99 differed between runs by 9% on the Mac mini and 66% on
  x86-64 Linux, so a frame ratio near 1.1 needs more than three runs.

### Fixture results

Each fixture's runner, `bench/gates/fixtures/FIXTURE/run RESULT`, writes
one JSON document, and the harness reads `OUT/results/FIXTURE.json`. Times
and latencies are in whatever unit the fixture chooses, the same on both
sides, since every gate compares ratios.

| Fixture | Shape |
| --- | --- |
| `awfy`, `benchmarks-game` | `benchmarks[]` of `name` and `runs`, where `runs.IMPLEMENTATION` lists one series of iteration times per process, for `nupp` and each reference that ran |
| `frame`, `server` | `configurations[]` of `name`, `gated` (false for a configuration reported but not gated) and `runs.nupp` and `runs.rust`, each a list of runs of `[value, count]` histogram rows |
| `fallbacks` | `fixtures[]` of `name`, `report` and `profile`, as [Collector fallbacks](#collector-fallbacks) describes |
| `compile` | `measures[]` of `name`, `value` and `unit`, checked against the budget of the same name in `bench/gates/budgets.json`: `cold-self-build`, `body-self-build`, `layout-self-build`, `first-diagnostic` and `dev-binary` in seconds and `peak-rss` in GiB |

`awfy`, `benchmarks-game`, `frame` and `server` entries may also hold
`instructions`, with the same implementation names as `runs`, each a list of
`{instructions, cycles}` per process or null where no counter could be read.

### Instruction counts

Counts barely move on a busy machine, so they show a change that noise hides
in the times. They can't stand alone, since fewer instructions can take as
long. The report lists each implementation's mean per process and says
"unavailable" where there is none, and no verdict reads them.

- A count covers a whole process, start-up included. Compare it only between
  Nupp builds on the same machine at the same sizes and iterations.
- `bench/gates/fixtures/counters.py` reads them from `/usr/bin/time -l` on
  macOS and `perf stat` on Linux, user mode only. It first tries the counter
  on a trivial command, because many virtual machines expose none.
- Neither the x86-64 baseline nor the compile fixtures have counts. macOS
  leaves out child processes, and a build is a tree of them.

### Toolchains

The reference toolchains are pinned in `bench/gates/toolchain.pins` with a
digest per host, and `bench/gates/toolchain` prints each one's prefix. They
live apart from `scripts/toolchain.pins` because CI keys its caches on that
file and builds nothing with these. The pinned hosts are arm64 macOS, x86-64
Linux and arm64 Linux:

| Toolchain | Reference role | Pin |
| --- | --- | --- |
| HotSpot | Managed runtime | The newest JDK LTS release (JDK 25 at the time of writing), run with C2 and default flags apart from a fixed heap size |
| HotSpot C1 | Baseline compiler | The same JDK with `-XX:TieredStopAtLevel=1`, so only its C1 tier compiles: a fast compiler for statically typed bytecode, and the checkpoint before the optimizing tier |
| GraalVM | Managed runtime | GraalVM Community for the same JDK, its JIT on the JVM |
| Rust | Native | The newest stable `rustc`, built with `-O` (`--release`) and no target-specific flags |
| Load generator | Harness | wrk2, an open-loop HTTP generator that records HdrHistogram output with coordinated-omission correction, built from source against the repository's pinned LuaJIT, OpenSSL and zlib |

### Are We Fast Yet

[Are We Fast Yet](https://github.com/smarr/are-we-fast-yet) (Marr,
Daloze and Mössenböck, "Cross-Language Compiler Benchmarking: Are We Fast
Yet?", DLS 2016) defines fourteen benchmarks once and implements them in
several languages under one set of rules, including Java. Its micro
benchmarks are Bounce, List, Mandelbrot, NBody, Permute, Queens, Sieve,
Storage and Towers, and its macro benchmarks CD, DeltaBlue, Havlak, Json and
Richards.

- The Java versions are vendored from a pinned commit under
  `bench/awfy/`, with the project's MIT license under `notices/`.
- The Nupp versions are ports that follow the same rules and are written
  as idiomatic typed Nupp: records and structural interfaces where the
  original uses classes, typed collections where it uses arrays.
- Rust versions are written to the same rules and reported beside the
  others. They are reported but not gated, since the native throughput
  gate uses the Benchmarks Game.
- Each version runs the benchmark's own `verifyResult`, and the run stops
  when any version's answer differs.

### Benchmarks Game subset

Eight programs from the Computer Language Benchmarks Game cover allocation,
integer and float loops, hashing and byte processing: binary-trees,
fannkuch-redux, fasta, k-nucleotide, mandelbrot, n-body,
reverse-complement and spectral-norm.

- Each has a Nupp, a Java and a Rust version, single-threaded, using
  neither explicit SIMD intrinsics nor `unsafe`. The game's fastest
  entries are tuned by hand; these are the plainest correct programs, so
  the gate measures the compiler rather than the author.
- Output is compared with the game's reference output for the input size.

### Frame fixture

The frame fixture runs a game at 60 Hz and records how long each frame
takes. It extends `bench/snapshot-baseline` from the snapshot policies
work: 10,000 entity records, four numeric columns of 10,000 values,
module globals and ten suspended scripts, where each frame updates a tenth
of the entities.

- One run is 36,000 frames, ten minutes at 60 Hz, after 600 frames of
  warm-up, so p999 rests on 36 frames.
- A frame is timed from its start to the end of its update, including any
  destruction work and safepoint the runtime performs in it. A snapshot
  capture is a separate configuration, reported apart, so its pause is not
  folded into update time.
- The Rust version has the same world, the same update and the same
  allocation pattern, using `Vec` and `HashMap` where Nupp uses `Array`
  and `Map`.

### Server fixture

The server fixture is an HTTP/1.1 service that parses a JSON request,
updates an in-memory map and returns a JSON response, on libuv in Nupp and
on tokio and hyper in Rust.

- The load generator holds 64 keep-alive connections and sends at a fixed
  rate, open loop, so a slow response delays the measurement rather than
  the next request.
- Each run lasts five minutes at 50% and then 80% of the Rust server's
  saturation throughput on that machine, measured first.
- Latency is recorded in an HdrHistogram corrected for coordinated
  omission, and the report gives p50, p99, p999 and max.

### Compile fixtures

The compile fixtures reuse `bench/compiler-reuse`, which already measures
the self-build's cold, noop, body and layout cases, and add the two
numbers a developer waits on:

- **Time to first diagnostic** after a private body edit introduces a
  type error, through `nupp check --json` on a warm cache.
- **Time to a runnable dev binary** after a private body edit, through the
  build a developer runs.
- **Interface edit,** the existing layout case, and peak RSS of the
  largest process, which `bench/compiler-reuse` already records.

### Collector fallbacks

The gate name `collector-fallbacks` and older reports describe the
transition. The target compiler must have zero collector paths, even in
cold code. That is checked separately from speed. The replacement gate
measures avoidable independent sharing and records the reasons in the
[storage contract](../../design/planning/rewrite-core/placement-and-collector.md).
Keep the legacy input readable, version the new records and never combine
counts with different meanings. An absent report is unavailable.
The gate reads it for the idiomatic fixtures (Are We Fast Yet, the
Benchmarks Game subset, the frame and server fixtures) and counts the
allocations it lists on a hot path, which is any function the fixture's
profile places above 1% of samples. An allocation hot in several programs counts
once.

The report is JSON with `fallbacks[]` of `function`, `site` (`FILE:LINE`)
and `reason`, and the profile is `samples`, a count per function under the
same names. `bench/gates/fixtures/fallbacks/run` makes both for every program
of the fixtures, each benchmark of a suite being a program of its own, so a
long benchmark does not hide a short one's hot functions. The report comes
from `nupp bc --fallbacks` over the fixture's sources, and over a standard
library file when one of its functions is hot.

The profile counts bytecode instructions, not time: the program runs in a
thread stepped 1,009 instructions at a time, and each stop counts the function
the innermost frame is in. The result is then the same on every machine, but
the time a library call spends in native code counts for nothing. The server
fixture's program is its request handling without the socket.

### Statistics

Throughput follows Kalibera and Jones, "Rigorous Benchmarking in Reasonable
Time" (ISMM 2013): repeat at the process level and the iteration level, and
size both from the variance a pilot run measures. Each process runs its
benchmark for a fixed number of in-process iterations, and steady state is
found per process by changepoint analysis, classifying each run as flat,
warm-up, slowdown or no steady state, as Barrett et al., "Virtual Machine
Warmup Blows Hot and Cold" (OOPSLA 2017) does.

- A benchmark's time is the mean of its final steady segment across
  processes. A run with no steady state is reported as such, uses the
  median of its last tenth of iterations, and is marked in the report.
- Geometric means take one ratio per benchmark, and the confidence
  interval is bootstrapped over processes.
- Latency fixtures report percentiles from merged histograms, with the
  interval bootstrapped over runs.

### Machine control

A run records the host's model, core count, operating system, toolchain
versions and load. On Linux it reads `/proc/loadavg`, as `bench/compare`
does, and refuses to start above 0.5 per core; on macOS it reads
`vm.loadavg` the same way. Each machine's last accepted run is kept under
`bench/gates/results/` with its raw numbers.

### Baselines

These numbers predate the gate reports and set the scale of the work. The
M5 Pro ones come from an 18-core MacBook that runs no gate, so they don't
compare with a report from the Mac mini. The reports under
`bench/gates/results/` are the baselines.

| Measure | Before the gates | Source |
| --- | --- | --- |
| JIT on six loop workloads, relative to LuaJIT | 5.3x to 39.3x the time | `bench/compare/results.md`, Graviton3, 16 December 2026 |
| Cold self-build | 238 s wall, 609 s CPU | `bench/compiler-reuse/baseline.md`, M5 Pro, 12 December 2026 |
| Self-build after a private body edit | 67.6 s wall, 1 of 663 modules redone | Same |
| Self-build after an exported layout edit | 95.5 s wall, 70 of 663 modules redone | Same |
| Peak RSS of the self-build | 2.30 GiB | Same |
| Full snapshot capture at 60 Hz | 11.2 ms p50, 17.8 ms p99, 21.1 ms max | `bench/snapshot-baseline`, M5 Pro, 22 December 2026 |

### Limits

- The gates measure single-threaded throughput. Worker scaling is
  measured by the specs that build workers.
- Hosted CI runs no fixture. A target is met when a run on both pinned
  machines reports it, apart from the server at 80% load.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_gates_harness["gates-harness Build the gate harness"]
    gates_toolchains["gates-toolchains Pin the comparison toolchains"]
    gates_statistics["gates-statistics Implement the throughput and latency statistics"]
    gates_report["gates-report Report each gate as passed, failed or unavailable"]
  end
  subgraph phase_gates_fixtures["gates-fixtures Build the fixtures"]
    gates_awfy["gates-awfy Port Are We Fast Yet"]
    gates_benchmarks_game["gates-benchmarks-game Write the Benchmarks Game subset"]
    gates_frame_fixture["gates-frame-fixture Build the frame fixture"]
    gates_server_fixture["gates-server-fixture Build the server fixture"]
    gates_compile_fixtures["gates-compile-fixtures Add compile-time fixtures"]
    gates_fallback_reader["gates-fallback-reader Read the collector fallback report"]
  end
  subgraph phase_gates_baselines["gates-baselines Record the baselines"]
    gates_c1_reference["gates-c1-reference Hold the checkpoint to HotSpot C1"]
    gates_instruction_counts["gates-instruction-counts Record instruction counts beside the times"]
    gates_baseline_runs["gates-baseline-runs Run every gate on today's compiler"]
    gates_bars_approval["gates-bars-approval Fix the gate bars against the baselines"]
  end
  gates_toolchains --> gates_statistics
  gates_statistics --> gates_report
  gates_report --> gates_awfy
  gates_report --> gates_benchmarks_game
  gates_report --> gates_frame_fixture
  gates_report --> gates_server_fixture
  gates_report --> gates_compile_fixtures
  gates_report --> gates_fallback_reader
  gates_awfy --> gates_c1_reference
  gates_benchmarks_game --> gates_c1_reference
  gates_frame_fixture --> gates_c1_reference
  gates_server_fixture --> gates_c1_reference
  gates_compile_fixtures --> gates_c1_reference
  gates_fallback_reader --> gates_c1_reference
  gates_c1_reference --> gates_instruction_counts
  gates_instruction_counts --> gates_baseline_runs
  gates_baseline_runs --> gates_bars_approval
```
<!-- /task-graph -->

## Tasks

- [x] `gates-harness` Build the gate harness (**PHASE**)
  - [x] `gates-toolchains` Pin the comparison toolchains
    - `bench/gates/toolchain.pins` pins HotSpot, GraalVM, Rust and the load generator with a SHA-256 per host for the M5 Pro, x86-64 Linux and arm64 Linux, and `bench/gates/toolchain java`, `graalvm`, `rust` and `loadgen` print each prefix after verifying its digest.
  - [x] `gates-statistics` Implement the throughput and latency statistics
    - An in-process Nupp test classifies synthetic series that are flat, warm up, slow down and never settle, and each gets the classification Barrett et al. would give it.
    - An in-process test checks the bootstrapped geometric-mean interval against a closed-form case, and that merging HdrHistograms and correcting for coordinated omission give the expected percentiles on a recorded series.
  - [x] `gates-report` Report each gate as passed, failed or unavailable
    - `bench/gates/run --gate NAME OUT` writes `report.json` and `report.md` with each fixture's numbers, ratio, interval and verdict, and `--schema` prints the JSON Schema of `report.json`.
    - A gate missing a fixture result reports unavailable, and an in-process test holds each gate in [Gate harness](#gate-harness) to its bar on recorded inputs at, just under and just over it.
    - The run refuses to start on a loaded machine, as [Machine control](#machine-control) says.
- [x] `gates-fixtures` Build the fixtures (**PHASE**) (**PARALLEL**)
  - [x] `gates-awfy` Port Are We Fast Yet
    - `bench/awfy/` holds the fourteen benchmarks in Nupp and Rust, and the Lua and Java versions vendored from a pinned commit with the MIT license under `notices/`.
    - Every version passes `verifyResult` at the default and the smallest input size, and a run stops when two versions disagree.
  - [x] `gates-benchmarks-game` Write the Benchmarks Game subset
    - `bench/benchmarks-game/` holds binary-trees, fannkuch-redux, fasta, k-nucleotide, mandelbrot, n-body, reverse-complement and spectral-norm in Nupp, Java and Rust, single-threaded, without explicit SIMD or `unsafe`.
    - Each program's output matches the reference output for its input size.
  - [x] `gates-frame-fixture` Build the frame fixture
    - The Nupp and Rust versions run 36,000 frames after 600 frames of warm-up and report p50, p99, p999 and max frame time, with snapshot capture as a separate configuration.
    - Both versions reach the same world checksum after the last frame.
  - [x] `gates-server-fixture` Build the server fixture
    - The Nupp server on libuv and the Rust server on tokio and hyper answer the same requests with byte-identical responses.
    - A run measures the Rust server's saturation throughput, then reports p50, p99, p999 and max at 50% and 80% of it for both servers from coordinated-omission-corrected histograms.
  - [x] `gates-compile-fixtures` Add compile-time fixtures
    - `bench/gates/run --gate rebuild` reports the cold self-build, body-edit and layout-edit self-builds and peak RSS from `bench/compiler-reuse`, plus time to first diagnostic and time to a runnable dev binary after a private body edit.
  - [x] `gates-fallback-reader` Read the collector fallback report
    - The `collector-fallbacks` gate counts fallbacks on hot paths from a recorded report in an in-process test, and reports unavailable when no compiler emits the report.
- [x] `gates-baselines` Record the baselines (**PHASE**)
  - [x] `gates-c1-reference` Hold the checkpoint to HotSpot C1
    - The `throughput-checkpoint` gate compares Nupp with HotSpot run with `-XX:TieredStopAtLevel=1`, the AWFY fixture times that configuration, and `rulestest` holds the gate to it.
    - `bench/awfy/` vendors only the Java versions, and no gate or fixture runs LuaJIT.
  - [x] `gates-instruction-counts` Record instruction counts beside the times
    - The four program fixtures record each process's instructions and cycles, the report lists them, and `rulestest` holds that they change no verdict and that a missing count reads "unavailable".
  - [x] `gates-baseline-runs` Run every gate on today's compiler
    - `bench/gates/results/m1-mac-mini.md` and `bench/gates/results/x86-64-linux.md` hold a report for every gate with today's fastest Nupp configuration, HotSpot C1, HotSpot, GraalVM and Rust, and the host details [Machine control](#machine-control) lists.
  - [x] `gates-bars-approval` Fix the gate bars against the baselines (**MANUAL**)
    - The owner fixes the rebuild budgets as numbers and confirms each other target, and [Targets](#targets) records them as eventual targets that no work waits on.
