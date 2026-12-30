---
category: Performance
---

# Performance tuning

The new core is made correct first. This spec then improves its speed one
measured step at a time, with agents making the changes and the
[performance gates](performance-gates.md#targets) showing how far each step
moved. Nothing waits on this spec: a missed target is the next step's work, not
a reason to hold a merge, a phase or a deletion.

```sh
bench/gates/run --gate throughput build/gates   # what is slow, and by how much
bench/optimize/judge BASE                       # keep or reject one change
```

## Requirements

- R1. An implementation is tuned only once it is correct: its member spec has landed with
  its tests, the conformance suite and fixpoint passing.
- R2. No spec depends on this one, and no other spec's task waits on a number
  from it.
- R3. Every kept change passes the correctness checks first and is then judged
  by measurement against the commit before it, on the same machine.
- R4. Each measurement is recorded with its host, commit and settings, met or
  missed.

## Design

### The loop

Tuning repeats from the largest gap to a
[target](performance-gates.md#targets). An agent profiles the gate fixtures,
changes one pass, selection rule or runtime routine, and runs
`bench/optimize/judge BASE`, which prints keep or reject with the reason. It
keeps a change only when all of these hold:

- the graph differential, `opt-pass-check` and the conformance suite pass, and
  the checker refuses no function it accepted on BASE;
- the change edits none of the tests, checkers, fixtures or `judge` itself;
- the target benchmark runs fewer instructions, its time is no worse, and
  neither gets worse on any other fixture or in release compile time, beyond
  the noise of BASE measured against itself.

Instruction counts pick out small changes that time cannot, and time stops a
change that runs fewer but slower instructions. Where the machine has no
instruction counter, time decides alone. Each kept change is one commit with
its numbers, and a run lands as one PR.

[Doppio](https://leanprover.github.io/doppio/) worked this way: its agents
kept a change only when its proof checked and it ran fewer instructions, which
cut the count by 43.9% in 40 hours.

That is why correctness comes first: the loop needs checks it can trust before
it can change code quickly.

### What is measured

| Implementation | Measured against | Task |
| --- | --- | --- |
| Interpreter | Today's guest interpreter | `interp-measured` |
| Portable IR | Mapped, buffered and eager access on the same corpus | `ir-layout-measured` |
| Development | The dev-binary budget and plugin costs | `native-dev-measured`, `ir-load-measured` |
| Compiler on the new core | The rebuild budgets | `core-rebuild-measured` |
| Owned backends | `clang -O2` on the same graph | `arm64-clang-comparison`, `arm64-compile-latency`, `opt-backend-quality` |
| Release builds | HotSpot C1, then the managed runtimes and Rust, and the old route's baseline | `opt-checkpoint-measured`, `opt-route-speed`, `core-throughput-measured` |
| Ownership | Storage and release costs, and Rust's tail latency | `collector-budgets-measured`, `core-latency-measured` |

A measuring task is done when its numbers are recorded, whether or not they meet
the target. Its phase PR lists the largest gaps, which the loop takes next.

### Portable IR measurements

The [migration](../compiler/stencil-tier.md#migration) fixes the public
format before seed publication. Repeat the [layout benchmarks][ir]
on the finished paths and records regressions. Keep candidate writers
and the eager control in the benchmark harness. Production accepts only
declared wire versions. Use the same workloads and admission policy in
each pair. A skipped verifier or unmeasured first call changes the work.

[ir]: ../../design/compiler/portable-ir-layout.md

### Limits

- Timed runs use the two gate machines, one at a time, with nothing else
  running on them.
- A target changes only when the owner changes it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_tune_interpreter["tune-interpreter Measure the interpreter"]
    interp_measured["interp-measured Measure the interpreter against today's"]
  end
  subgraph phase_tune_native["tune-native Measure native builds and optional interpretation"]
    native_dev_measured["native-dev-measured Measure development builds on both machines"]
    ir_layout_measured["ir-layout-measured Compare portable IR layouts on both machines"]
    ir_load_measured["ir-load-measured Measure portable modules and native packages"]
    core_rebuild_measured["core-rebuild-measured Measure the rebuild gate"]
  end
  subgraph phase_tune_optimizer["tune-optimizer Tune the backends and offline optimization"]
    arm64_clang_comparison["arm64-clang-comparison Measure arm64 against clang -O2 on the same graph"]
    arm64_compile_latency["arm64-compile-latency Report compile latency by pass on both backends"]
    opt_checkpoint_measured["opt-checkpoint-measured Measure release builds against HotSpot limited to C1"]
    opt_route_speed["opt-route-speed Compare release builds with the previous compiler"]
    opt_graph_optimizations["opt-graph-optimizations Measure scalar replacement, typed calls and inlining"]
    opt_backend_quality["opt-backend-quality Measure release code against clang -O2 on the same graph"]
    opt_agent_loop["opt-agent-loop Tune release builds in an agent loop"]
    core_throughput_measured["core-throughput-measured Measure the throughput gates"]
  end
  subgraph phase_tune_collector["tune-collector Measure ownership and tail latency"]
    collector_budgets_measured["collector-budgets-measured Measure allocation and destruction costs"]
    core_latency_measured["core-latency-measured Measure the tail-latency gate"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_native_code[["spec native-code"]]
  spec_incremental_core[["spec incremental-core"]]
  spec_owned_backend_arm64[["spec owned-backend-arm64"]]
  spec_optimizing_tier[["spec optimizing-tier"]]
  spec_collector_and_barrier[["spec collector-and-barrier"]]
  spec_regions[["spec regions"]]
  interp_measured --> native_dev_measured
  native_dev_measured --> ir_layout_measured
  ir_layout_measured --> ir_load_measured
  ir_load_measured --> core_rebuild_measured
  core_rebuild_measured --> arm64_clang_comparison
  arm64_clang_comparison --> arm64_compile_latency
  arm64_compile_latency --> opt_checkpoint_measured
  opt_checkpoint_measured --> opt_route_speed
  opt_route_speed --> opt_graph_optimizations
  opt_graph_optimizations --> opt_backend_quality
  opt_backend_quality --> opt_agent_loop
  opt_agent_loop --> core_throughput_measured
  core_throughput_measured --> collector_budgets_measured
  collector_budgets_measured --> core_latency_measured
  spec_core_interpreter --> interp_measured
  spec_native_code --> native_dev_measured
  spec_incremental_core --> core_rebuild_measured
  spec_owned_backend_arm64 --> arm64_clang_comparison
  spec_optimizing_tier --> opt_checkpoint_measured
  spec_collector_and_barrier --> collector_budgets_measured
  spec_regions --> collector_budgets_measured
```
<!-- /task-graph -->

## Tasks

- [ ] `tune-interpreter` Measure the interpreter (**PHASE**)
  - [ ] `interp-measured` Measure the interpreter against today's
    - Depends on spec: `core-interpreter`
    - `bench/gates/run --report throughput-checkpoint` with `AWFY_NUPP_CORE=typed` on both machines gives the ratio of the new interpreter to today's guest interpreter by geometric mean, and the phase PR records both reports.
- [ ] `tune-native` Measure native builds and optional interpretation (**PHASE**)
  - [ ] `native-dev-measured` Measure development builds on both machines
    - Depends on spec: `native-code`
    - Report private body edit to runnable binary with verification, compilation, linking and packaging broken out. Count reused and changed objects.
  - [ ] `ir-layout-measured` Compare portable IR layouts on both machines
    - Run the [production workloads](../../design/compiler/portable-ir-layout.md#workloads-for-the-production-writer) over the control and 12-, 16- and 20-byte layouts. Compare cold and warm mappings, buffered reads and eager reconstruction. Check semantic equivalence, malformed inputs and identical results after incremental edits.
    - Record the harness revision, raw trials, practical margins and paired intervals. Break out serialization, admission, first result, traversal, native compilation, total space, live mappings and copy counts. Include the compiler, LSP and plugin on each architecture. Report a missing cold-cache measurement explicitly.
    - Require zero loader payload copies and zero per-operation heap allocations on the compatible mapped path. Report scratch, mutable optimization tables, mapping failures and fallback copies separately. Publish the evidence under `docs/evidence/portable-ir/`.
  - [ ] `ir-load-measured` Measure portable modules and native packages
    - Compare module size, verification time, startup, first call and peak memory for a portable plugin and its prebuilt equivalent. Record the interpreter's contribution to application size.
  - [ ] `core-rebuild-measured` Measure the rebuild gate
    - Depends on spec: `incremental-core`
    - The rebuild gate's report on both machines is recorded with the compiler running on the new core.
- [ ] `tune-optimizer` Tune the backends and offline optimization (**PHASE**)
  - [ ] `arm64-clang-comparison` Measure arm64 against `clang -O2` on the same graph
    - Depends on spec: `owned-backend-arm64`
    - `docs/evidence/backend-quality/` records `pegraphstagetest`'s `toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum` on arm64 beside the pinned `clang -O2` on the same graph, on the M1 Mac mini and on Linux arm64.
  - [ ] `arm64-compile-latency` Report compile latency by pass on both backends
    - The measurement reports compile latency per function and per machine instruction, split by pass, for both backends, against a target of 6 µs per machine instruction.
  - [ ] `opt-checkpoint-measured` Measure release builds against HotSpot limited to C1
    - Depends on spec: `optimizing-tier`
    - `bench/gates/run --gate throughput-checkpoint` with the release profile runs on both machines, and the phase PR records both reports with compile latency per machine instruction.
  - [ ] `opt-route-speed` Compare release builds with the previous compiler
    - The phase PR gives the release build's `throughput` and `native-throughput` reports on both machines beside the baselines under `bench/gates/results/`.
  - [ ] `opt-graph-optimizations` Measure scalar replacement, typed calls and inlining
    - Paired runs with each optimization on and off, in development and release builds, are recorded with host and settings under `docs/evidence/graph-optimizations/`, and the resume tests pass with each one on.
  - [ ] `opt-backend-quality` Measure release code against `clang -O2` on the same graph
    - The hot functions of the Are We Fast Yet and Benchmarks Game fixtures, rendered through `clang-comparison` and compiled by the pinned `clang -O2`, are timed against the owned backends' code on both architectures, with compile time per function, under `docs/evidence/backend-quality/`, and each function slower than clang's is listed with its cause.
  - [ ] `opt-agent-loop` Tune release builds in an agent loop
    - `bench/optimize/judge BASE` applies the rules in [The loop](#the-loop). It rejects a planted wrong removed check, a change that runs fewer instructions in more time, a slower compile and an edit to a test, each shown once in the PR body.
    - One run of at most 8 hours, on a machine and at a time no gate is running, records every change tried under `docs/evidence/agent-loop/` with its counts, times and verdict, and lands the kept ones.
  - [ ] `core-throughput-measured` Measure the throughput gates
    - The throughput and native throughput gates' reports on both machines are recorded after the loop's run.
- [ ] `tune-collector` Measure ownership and tail latency (**PHASE**)
  - [ ] `collector-budgets-measured` Measure allocation and destruction costs
    - Depends on spec: `collector-and-barrier`
    - Depends on spec: `regions`
    - Version the ownership report and its gate. Read the original `collector-fallbacks` format in a compatibility test. Never count a missing input as zero.
    - Compare compiler cold checks, edits, semantic tokens, formatting, independent readers, rewind and a server on both machines. Separate requested bytes, retained guest bytes, RSS, queue depth, RC, owner writes, history marks and release latency.
    - Count graph visits and cycle searches separately from explicit snapshot walks. The production reclamation path must do neither. Confirm that eliminating an edge removes all of its bookkeeping.
    - Record fixed boundaries and normal execution with fixed live readers. Publish the raw series, including plateaus after eviction and shutdown. See the [baseline](../../design/planning/ownership-evidence.md).
  - [ ] `core-latency-measured` Measure the tail-latency gate
    - The tail-latency gate's report on both machines is recorded, with a request's time at one and at 256 parked tasks.
