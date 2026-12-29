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

- R1. A tier is tuned only once it is correct: its member spec has landed with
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

- the conformance suite passes in the interpreter and in native code;
- the change edits none of the tests, checkers, fixtures or `judge` itself;
- the target benchmark runs fewer instructions, its time is no worse, and
  neither gets worse on any other fixture or in compile time, beyond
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

| Tier | Measured against | Task |
| --- | --- | --- |
| Interpreter | Today's guest interpreter | `interp-measured` |
| Compiler on the new core | The rebuild budgets | `core-rebuild-measured` |
| Native code | HotSpot C1, then the managed runtimes and Rust | `core-throughput-measured` |
| Ownership | Storage and release costs, and Rust's tail latency | `collector-budgets-measured`, `core-latency-measured` |

A measuring task is done when its numbers are recorded, whether or not they meet
the target. Its phase PR lists the largest gaps, which the loop takes next.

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
  subgraph phase_tune_rebuilds["tune-rebuilds Measure rebuilds"]
    core_rebuild_measured["core-rebuild-measured Measure the rebuild gate"]
  end
  subgraph phase_tune_native["tune-native Tune native code"]
    native_agent_loop["native-agent-loop Tune native code in an agent loop"]
    core_throughput_measured["core-throughput-measured Measure the throughput gates"]
  end
  subgraph phase_tune_collector["tune-collector Measure ownership and tail latency"]
    collector_budgets_measured["collector-budgets-measured Measure allocation and destruction costs"]
    core_latency_measured["core-latency-measured Measure the tail-latency gate"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_incremental_core[["spec incremental-core"]]
  spec_native_code[["spec native-code"]]
  spec_collector_and_barrier[["spec collector-and-barrier"]]
  spec_regions[["spec regions"]]
  interp_measured --> core_rebuild_measured
  core_rebuild_measured --> native_agent_loop
  native_agent_loop --> core_throughput_measured
  core_throughput_measured --> collector_budgets_measured
  collector_budgets_measured --> core_latency_measured
  spec_core_interpreter --> interp_measured
  spec_incremental_core --> core_rebuild_measured
  spec_native_code --> native_agent_loop
  spec_collector_and_barrier --> collector_budgets_measured
  spec_regions --> collector_budgets_measured
```
<!-- /task-graph -->

## Tasks

- [ ] `tune-interpreter` Measure the interpreter (**PHASE**)
  - [ ] `interp-measured` Measure the interpreter against today's
    - Depends on spec: `core-interpreter`
    - `bench/gates/run --report throughput-checkpoint` with `AWFY_NUPP_CORE=typed` on both machines gives the ratio of the new interpreter to today's guest interpreter by geometric mean, and the phase PR records both reports.
- [ ] `tune-rebuilds` Measure rebuilds (**PHASE**)
  - [ ] `core-rebuild-measured` Measure the rebuild gate
    - Depends on spec: `incremental-core`
    - The rebuild gate's report on both machines is recorded with the compiler running on the new core.
- [ ] `tune-native` Tune native code (**PHASE**)
  - [ ] `native-agent-loop` Tune native code in an agent loop
    - Depends on spec: `native-code`
    - `bench/optimize/judge BASE` applies the rules in [The loop](#the-loop). It rejects a change that runs fewer instructions in more time, a slower compile and an edit to a test, each shown once in the PR body.
    - One run of at most 8 hours, on a machine and at a time no gate is running, records every change tried under `docs/evidence/agent-loop/` with its counts, times and verdict, and lands the kept ones.
  - [ ] `core-throughput-measured` Measure the throughput gates
    - The throughput checkpoint, throughput and native throughput gates' reports on both machines are recorded after the loop's run.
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
