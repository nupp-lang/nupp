---
category: Compiler
projected: true
---

# Compiled tiers

## Design

The JIT and ahead-of-time guest code run what the
[graph stage](../../done/compiler/graph-stage.md#design) compiles. Their design is in the
[partial-evaluation compiler](../../done/compiler/partial-evaluation-compiler.md#performance-goals):
the performance goals, what the JIT speculates on, and Decisions 10 to 16.

For runtime source, follow the [Nupp language contract](../language/nupp-language-contract.md#runtime-evaluation).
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
  subgraph phase_pe_specialization["pe-specialization Speculate on calls, tier up loaded Nupp and fuse generators"]
    call_target_speculation["call-target-speculation Speculate on call targets in typed code"]
    plugin_invalidation["plugin-invalidation Invalidate compiled code when loaded code breaks its assumptions"]
    runtime_nupp_tiering["runtime-nupp-tiering Tier up checked Nupp loaded at run time"]
    generator_fusion["generator-fusion Fuse generators through inlining and escape analysis"]
  end
  subgraph phase_osr_background_jit["osr-background-jit Enter compiled code on the stack and measure the JIT goals"]
    osr_entry["osr-entry Enter compiled code on the stack"]
    jit_goals["jit-goals Measure the JIT and ahead-of-time code against the performance goals"]
  end
  spec_graph_stage[["spec graph-stage"]]
  graph_regalloc_speed_start --> graph_regalloc_speed_allocator
  graph_regalloc_speed_allocator --> background_jit
  background_jit --> graph_retire_stitching
  graph_retire_stitching --> guest_aot
  guest_aot --> call_target_speculation
  call_target_speculation --> plugin_invalidation
  plugin_invalidation --> runtime_nupp_tiering
  runtime_nupp_tiering --> generator_fusion
  generator_fusion --> osr_entry
  osr_entry --> jit_goals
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
  - The compiler bundle can be compiled this way, and `nupp fixpoint` is byte-identical. The owner waived the speed criterion on 2026-12-22: with 21 compiler functions compiled, paired cold self-builds took 288.9 to 293.9 s interpreted and 290.3 to 291.4 s compiled, and the backend took 69.5 to 69.8 µs and 69.9 to 70.5 µs per machine instruction. `jit-goals` measures the speed.
- [ ] `pe-specialization` Speculate on calls, tier up loaded Nupp and fuse generators (**PHASE**)
  - [ ] `call-target-speculation` Speculate on call targets in typed code
    - A typed call site, interface site or method call whose profile shows one or a few targets compiles to guarded direct calls that the graph stage inlines, and a failed guard takes the dynamic call or exits to the interpreter.
    - Values typed `any` get no speculative tag, shape or metamethod guards. Record guard counts by kind for typed and dynamic Nupp calls in `bench/jit/results.md`. Stable imports need no guard against ambient replacement.
  - [ ] `plugin-invalidation` Invalidate compiled code when loaded code breaks its assumptions
    - A compiled function records the call targets it assumed or inlined. A test under `nupp run --watch` hot-reloads one of them at `debug.reload.poll()`: the compiled function is invalidated, frames running it exit to the interpreter at the same pc with the same values, and the function compiles again once it is hot.
    - Loading a separate module or reloading an unrelated target invalidates nothing. A rejected replacement leaves the old code callable.
  - [ ] `runtime-nupp-tiering` Tier up checked Nupp loaded at run time
    - Load an eligible checked module after startup. Under `NUPP_CORE_JIT=1` its hot loop enters compiled code and agrees with the same module bundled at build time and with interpretation. Without a JIT it stays interpreted.
    - A retained closure survives collection. A rejected image publishes no callable target or compiled code.
  - [ ] `generator-fusion` Fuse generators through inlining and escape analysis
    - Compare yielded values, cleanup and suspension under fused and unfused execution.
- [ ] `osr-background-jit` Enter compiled code on the stack and measure the JIT goals (**PHASE**)
  - [ ] `osr-entry` Enter compiled code on the stack
    - Validate on-stack entry, invalidation and recovery.
    - A test enters compiled code at a loop back edge of a running interpreter frame, invalidates it, and recovers to the interpreter at the same pc with the same frame values.
  - [ ] `jit-goals` Measure the JIT and ahead-of-time code against the performance goals
    - `bench/jit/results.md` records the warmed typed workloads the runtime plan names, JIT-compiled and built ahead of time, beside `clang -O2` builds of the same algorithms and at least one production JIT for a statically typed managed language and one for a dynamic language, each named with its version, and names the cause of each gap against the [performance goals](../../done/compiler/partial-evaluation-compiler.md#performance-goals).
