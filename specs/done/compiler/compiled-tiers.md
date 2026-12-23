---
category: Compiler
projected: true
---

# Compiled tiers

## Design

The optimizing tier of the [core
rewrite](../../todo/planning/rewrite-core.md#spec-triage) carries the
speculation, invalidation, on-stack entry and JIT goals.

The JIT and ahead-of-time guest code run what the
[graph stage](graph-stage.md#design) compiles. Their design is in the
[partial-evaluation compiler](partial-evaluation-compiler.md#performance-goals):
the performance goals, what the JIT speculates on, and Decisions 10 to 16.

For runtime source, follow the [Nupp language contract](../../todo/language/nupp-language-contract.md#runtime-evaluation).
This plan owns tier eligibility for admitted code. The language plan owns
the public source API. Test the existing checked module path directly so
tiering work can proceed before that API ships. Loading an independent
unit leaves existing call targets intact.

`graph-regalloc-speed` needs no other spec. It measures the loops
`petieruptest` compiles, so `graph-regalloc-speed-start` waits for that test
to reach `core-dev`. Every later phase waits on the graph stage, whose code has to beat the
interpreter first. The JIT stays off unless `NUPP_CORE_JIT=1` is set, so
each phase lands without changing what a program does by default.

`owned-x86-64` may land before or after these phases. A phase that lands
after it runs its tests on x86-64 as well as ARM64.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_graph_regalloc_speed["graph-regalloc-speed Make register allocation grow linearly with code size"]
    graph_regalloc_speed_start["graph-regalloc-speed-start Confirm the tier-up tests have landed"]
    graph_regalloc_speed_allocator["graph-regalloc-speed-allocator Allocate registers in time about linear in code size"]
  end
  subgraph phase_graph_background_jit["graph-background-jit Compile hot functions in the background"]
    background_jit["background-jit Compile hot functions in the background"]
  end
  subgraph phase_graph_retire_stitching["graph-retire-stitching Tier up through the graph stage and delete copy-and-patch"]
    graph_retire_stitching["graph-retire-stitching Tier up through the graph stage and delete copy-and-patch"]
  end
  subgraph phase_guest_aot["guest-aot Compile guest functions ahead of time"]
    guest_aot["guest-aot Compile guest functions ahead of time"]
  end
  spec_graph_stage[["spec graph-stage"]]
  graph_regalloc_speed_start --> graph_regalloc_speed_allocator
  graph_regalloc_speed_allocator --> background_jit
  background_jit --> graph_retire_stitching
  graph_retire_stitching --> guest_aot
  spec_graph_stage --> background_jit
```
<!-- /task-graph -->

## Tasks

- [x] `graph-regalloc-speed` Make register allocation grow linearly with code size (**PHASE**)
  - [x] `graph-regalloc-speed-start` Confirm the tier-up tests have landed (**MANUAL**)
    - `petieruptest` is on `core-dev`, from [#831](https://github.com/nupp-lang/nupp/pull/831), and a person confirms on the phase PR that the phase may start.
  - [x] `graph-regalloc-speed-allocator` Allocate registers in time about linear in code size
    - `bench/jit/results.md` records the compile time of each pass for each loop `petieruptest` compiles at run time, measured on one host with the compiler running as bytecode, before and after the change.
    - Register allocation (`nupp.compiler.s0.allocate`) takes time about linear in the size of the code it allocates, which a table of allocation time against instruction count in `bench/jit/results.md` shows, and on the `toggle`, `moves`, `branchy`, `sum`, `narrow` and `floats` loops another pass takes the longest.
    - Each loop's compiled code runs no slower than before the change, and `nupp fixpoint` stays byte-identical.
    - Tests of the allocator are direct in-process calls.
- [x] `graph-background-jit` Compile hot functions in the background (**PHASE**)
  - [x] `background-jit` Compile hot functions in the background
    - Depends on spec: `graph-stage`
    - Validate publication. Measure scheduling cost and generated code separately.
    - A test compiles hot functions off the running task, publishes them while the program runs, and the program's results match the no-JIT run.
    - `bench/jit/results.md` records scheduling cost and generated code size as separate tables.
    - A tier-up compile runs through `nupp.compiler.pe.backgroundservice`, and the task whose loop asked is held for under 0.1 ms per request.
- [x] `graph-retire-stitching` Tier up through the graph stage and delete copy-and-patch (**PHASE**)
  - Door: one-way: the tier-up kit that `NUPP_TIERUP_KIT` names has a data shape a program reads at run time, which kits built elsewhere will rely on.
  - Door: one-way: `CODE_MAP` answers 0 when its page list cannot grow, and callers will rely on that answer.
  - A hot loop tiers up into graph-stage code behind `NUPP_CORE_JIT=1`, agrees with the interpreter, and nothing compiles without the variable.
  - `pe/codetemplate.nupp` and `pe/stitch.nupp` are deleted, with the template modules that only they used.
- [x] `guest-aot` Compile guest functions ahead of time (**PHASE**)
  - Door: one-way: adds compiled code to the persisted bundle format, which a shipped loader must keep reading.
  - A bundle carries compiled code for its functions, the loader checks its key and maps it, and a cold load with the code absent or stale runs interpreted with the same results.
  - The compiler bundle is compiled this way: self-build time and the backend's time per machine instruction both drop, and `nupp fixpoint` is byte-identical.
