---
category: Compiler
---

# Optimizing tier

Tier 2 compiles a hot function by running a builder function, generated from
each instruction's handler, over the function's typed bytecode. It speculates
only through `assume`, recovers at every failed guard into tier 1 or the
interpreter, and runs the optimizations the throughput gates need. Release
builds run the same tier with facts from types alone, or from recorded
profiles, and store its code in the image. This spec builds that tier, passes
the throughput checkpoint with it, and deletes the core-form route and
generated C once it matches their speed. It is phase 5 of the
[core rewrite](../planning/rewrite-core.md#phases), beside the
[arm64 owned backend](owned-backend-arm64.md#design), and it builds what
[handlers and staging](../../design/planning/rewrite-core/handlers-and-staging.md#tier-2)
fixes for tier 2 and ahead-of-time code.

```text
typed bytecode, profiles
  build       one linear walk calling each instruction's builder; assume becomes a guard
  optimize    devirtualize and inline, value numbering and code motion, hoisting,
              range checks, partial escape analysis, vectorization
  allocate    linear scan on SSA
  check       re-derive each removed bounds check and replay the allocation
  lower       the Backend record: selection, encoder, object writer
  publish     the bridge at run time; the image's native code section ahead of time
```

## Requirements

- R1. Tier 2 builds a graph by calling the builder of each instruction once
  per fact set, in one walk over the bytecode. The builders are generated from
  the handlers, so nothing else says what an instruction does, and a position
  takes at most four fact sets before it generalizes. No unroll or inline
  budget decides termination.
- R2. A runtime value becomes static only through `assume`. Every guard
  carries the frame state at its bytecode position, and a failed guard writes
  the canonical frame and resumes in tier 1, or in the interpreter where no
  tier 1 exists, following every recovery contract. A guard that fails three
  times is recompiled without its assumption, and no function recompiles in a
  loop.
- R3. Calls are resolved from types first and profiles second, and inlined
  through every resolved call. Code loaded at run time, hot reload and plugins
  invalidate exactly the compiled code whose assumptions they break.
- R4. Tier 2 runs global value numbering and code motion, loop-invariant
  hoisting, range-check elimination, partial escape analysis with scalar
  replacement, and superword vectorization. With each pass on or off, tier 2
  gives the interpreter's results on the conformance suite, and no pass
  reassociates or contracts a float operation unless a named relaxation
  contract permits it.
- R5. Code compiled at run time is allocated by linear scan on SSA form.
  Counters in tiers 0 and 1 request it, a background worker compiles it, and
  a long-running loop enters it at its header by on-stack replacement.
- R6. Release builds compile with types as the only facts and contain no
  guards. Profile-guided builds speculate from recorded profiles, and their
  exits resume in existing code and generate none. Both store their code in
  the image's native code section, keyed by function identity and backend
  version, and both run where executable mappings are denied.
- R7. A runtime function called with static arguments is specialized by its
  builders, with results cached by the hash of the static values and a fuel
  limit reported as a diagnostic. A search on a `regex` with a constant
  pattern is specialized ahead of time, as
  [text matching](../standard-library/nupp-text-patterns.md#tasks)'
  `text-regex-specialized` asks.
- R8. The throughput checkpoint passes on both machines before partial escape
  analysis, vectorization and ahead-of-time code land, and the tier matches
  today's route on Are We Fast Yet and the Benchmarks Game subset before that
  route is deleted.
- R9. Compiled code is visible to `perf` through its map and jitdump
  interfaces on Linux, and a tier 2 frame being debugged deoptimizes to tier 1
  first.
- R10. The last phase deletes the core-form route and generated C, and the
  owned backends then build the runtime on every CI target.
- R11. Everything this spec adds to `src/` uses only what the pinned seed
  understands, and the runtime keeps loading the pinned image's format, as
  [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler) requires.
- R12. A checker separate from the passes and the allocator verifies each
  compiled function's register allocation, exit maps, safepoint maps and
  removed bounds checks before its code is published. A function it refuses
  stays in the lower tier. Checking takes at most 10% of tier 2's compile
  time, or code compiled at run time skips it by default.

## Design

### Baseline

Today's tier 2 is the graph stage behind the core-form route. The checker's
output becomes a program catalog and the core form (`pe/coreform.nupp`),
the partial evaluator (`pe/evaluate.nupp`, 4,774 lines, with
`pe/policy.nupp`'s unroll and inline heuristics) specializes it into a graph
(`vm/graph.nupp`) whose values are all of the boxed class `v`, and
`pe/graphstage.nupp` lowers that graph through the owned backend in
`compiler/backend/`. Its passes are `pe/graphinline.nupp`, `pe/graphloops.nupp`,
`pe/graphsimplify.nupp` and `pe/vectorize.nupp`. A hot loop header asks the
bridge for code (`runtime/core/tiering.nupp`), and
`pe/backgroundworker.nupp` and `pe/tierup.nupp` compile the request. Nothing
counts unless `NUPP_CORE_JIT=1`.

Generated C (`compiler/cemit/`, `nupp __core-c`, `scripts/core-c`) still
builds the runtime on every target, and the owned backend's code is held to
`clang -O2` on the same graph through `clang-comparison`'s C rendering
(`src/nupp/core/stencils/render.nupp`), recorded under
[`docs/evidence/backend-quality/`](../../../docs/evidence/backend-quality/README.md).

The [core interpreter](core-interpreter.md#design) and the stencil tier
replace the input. Tier 2 reads typed bytecode, and tiers 0 and 1 share the
canonical frame, so this spec starts once the stencil tier is on `main`.

### Where it lives

| Directory | Holds |
| --- | --- |
| `src/nupp/core/optimize/` | The tier 2 driver: specialization keys, guards and frame states, devirtualization, the passes, deopt metadata and the native code section writer |
| `build/generated/nupp/` | The builder of each handler, written by `src/nupp/build/declarations/` beside the typed step function and never checked in |
| `src/nupp/compiler/vm/graphflat.nupp` | Tier 2's graph: the operations of `vm/graph.nupp` in flat arrays, with typed block parameters. `graphflatverify.nupp` verifies it and converts it to the nested form both backends lower |
| `src/nupp/runtime/typed/` | Profiles, the canonical frame writer, on-stack replacement entry and the native code section loader, which are runtime code |
| `src/nupp/compiler/backend/` | The `Backend` record and both backends, which the [arm64 owned backend](owned-backend-arm64.md#design) spec builds |

The core-form route keeps the nested graph of `vm/graph.nupp` until it is
deleted, so neither route's graph changes under the other.
`graphflatverify.nested` is the bridge: it hands tier 2's graph to the lowering
in `backend/nativegraph.nupp`, which reads the flat form directly once the
core-form route is gone.

The graph passes move from `pe/` to `src/nupp/core/optimize/` as each one
starts running on tier 2's graph, and the rest of `pe/` goes with the
core-form route.

### Builder functions

The generator compiles each handler a second time into a builder, as
[builder functions](../../design/planning/rewrite-core/handlers-and-staging.md#builder-functions)
says. Its static parts run while building, and each dynamic operation appends
a node. Building a graph is one walk over a function's bytecode that calls
each instruction's builder in native code, and the graph builder keeps its
on-demand SSA construction. A call into the runtime module is opaque to a
builder and becomes a call node, so slow paths are never inlined.

Each point the walk reaches is keyed by its bytecode position and the facts
assumed on the way there. A position takes at most four fact sets. The fifth
drops the assumed facts and takes the generic path, so code size is bounded by
function size times handler size. Frames virtualize by construction: a slot
operand is an SSA variable while building, and the frame is written back only
at an exit, a safepoint or a call that reads it.

### Speculation and recovery

`assume(value, profile)` returns its value in tiers 0 and 1 and records what
it saw in the site's profile, which the frame layout table names. In tier 2 it
emits a guard against the profile's answer, and the continuation treats the
value as static. A guard carries its frame state: the bytecode position, and
for each live slot the graph value that holds it, through every inlined frame.

A failed guard jumps to one generic exit stub per backend. The stub reads each
live value from the register or spill slot the exit map names, writes it to its
canonical slot by kind, roots every live reference before a recipe allocates,
materializes each virtual object once so every alias names it, rebuilds every
inlined frame from innermost to outermost, and resumes at the bytecode position
in tier 1 or the interpreter. The guard sits before any store, barrier, call or
allocation of its operation, so resuming repeats nothing. These are the
[recovery contracts](../../design/planning/rewrite-core/handlers-and-staging.md#deopt-and-recovery).

Each guard counts its failures. At the third, the function is recompiled
without that assumption and the site is marked so it is not assumed again.

A safepoint in tier 2 code lists the spill slots of its live references. The
collector does not move objects, so it reads these slots as roots and never
updates them. Spill slots are frame slots in the arena frame, so a reference
held only by a scalar-replaced object is still found. Scalars stay where the
allocator put them, and an exit reads them there.

### Devirtualization and inlining

A generic function is compiled per instantiation, so a call on a type
parameter's method is direct. In a closed program rapid type analysis over the
types the program constructs, refined by class hierarchy analysis, turns a call
through a structural interface with one possible receiver into a direct call
and one with up to four into a type switch, with no guard and no profile.
Release builds rely on this alone.

A profile covers what the proof leaves: code loaded at run time, hot reload,
plugins and a call more than four types reach. It picks the receivers to
inline behind a type-id guard, and the rest go through the interface method
table. Tier 2 inlines through every resolved call, and termination comes from
the fact-set cap, not a budget.

Each compiled function records the assumptions it was built on: the receiver
sets its resolutions used and the functions it inlined. Loading a module that
adds a receiver type, replacing a function by hot reload, or loading a plugin
invalidates exactly the functions whose records name what changed, and a frame
running one deoptimizes at its next safepoint.

### Passes

| Pass | Does | Bounded by |
| --- | --- | --- |
| Value numbering and code motion | Merges equal pure values and loads with no store between them, and places each at its latest safe point (Click) | Graph size |
| Loop-invariant hoisting | Moves values that a loop does not change into its preheader | Loop depth |
| Range-check elimination | Removes a bounds check that refinements and induction variables prove (Bodík et al.) | The checks refinements leave |
| Partial escape analysis | Keeps an object virtual on the paths where it does not escape and allocates it only where it does (Stadler et al.) | Graph size |
| Superword vectorization | Packs isomorphic, independent operations on adjacent memory into the graph's vector operations (Larsen and Amarasinghe) | The vector operations the backend selects |
| Loop vectorization | `pe/vectorize.nupp`'s rewrite of a counted reduction loop | The shapes it recognizes |

Partial escape analysis places more objects than the bytecode's static
placement does, and the fallback report says which sites it moved off the
collected heap. A materialized object takes the class placement gave its site.

Vectorization never reassociates or contracts a float operation unless a
named relaxation contract permits it, and no pass fuses a multiply and an add
that the source did not write as `fma`. Range-check elimination keeps the
check's panic at the same iteration where it cannot prove the access.

### Checking compiled code

The interpreter is the reference. The graph differential and the random
graphs compare tier 2 with it on the inputs a test runs, and a checker covers
what they can miss by verifying the code of each function tier 2 compiles. It
may refuse correct code, and it never accepts a fact it cannot re-derive.

| Checks | Starts from | Adds |
| --- | --- | --- |
| Register allocation | `backend/allocationcheck.nupp`, which replays an allocation and proves that each use and edge reads the value it names | Exit maps and safepoint maps: each location a frame state names holds that value, and every live reference is listed. Save slots, which it trusts today |
| Removed bounds checks | The bytecode verifier's re-derivation of fact citations, [runtime contracts 3.4](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#3-bytecode-and-the-verifier) | The facts range-check elimination uses, checked on the final graph |

An access with no bounds check cites the fact that proves it: the bytecode's
own citation, or the compare, induction variable or refinement a pass used.
Later passes carry the citation with the access, and a vector access cites a
fact that covers every lane. The checker re-derives each citation from the
final graph, so moving an access above the compare that proves it is caught
too. It shares no analysis with the passes or the allocator.

It runs on every compile, in tests, at run time and in release builds. In
tests a refusal fails the test. At run time the function stays in tier 1 or
the interpreter and is not requested again until its code changes. In a
release build it stays bytecode. Both count refusals and name the function and
the rule, so a refusal is not mistaken for slow code.

Each part takes one pass over the function with bit sets for liveness.
Today's allocation check scans every value at every edge, which is too slow to
run on each compile. If checking stays above its 10% bar, code compiled at run
time skips it by default, and tests and release builds keep it.

It does not check selection, encoding or value numbering. Per-operation tests,
the encoder's golden data and `opt-pass-check` cover those. Proving whole
compiled functions is out of scope, because the tier makes new code on every
run.

### Register allocation

Tier 2 keeps the owned backend's allocator: linear scan over the block
parameters' SSA form with edge moves and the allocation checker, as
[E1](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e1-arm64-encoding-and-execution)
built it. Code compiled at run time and release builds both use it here. The
stronger allocator release builds need on both architectures, held to
`clang -O2` on the same graph, is
[x64-register-allocation](x64-register-allocation.md#design), rewritten
against this tier's graph by `opt-retarget-specs`.

### Tier-up

Counters on function entry and loop headers in tiers 0 and 1 request
compilation where the JIT is enabled, as `NUPP_CORE_JIT` decides today. The
background worker compiles each request, and the bridge publishes the code.
A loop past its threshold enters tier 2 at its header by on-stack
replacement, reading the canonical frame it was running in.

### Ahead-of-time code

A release build runs tier 2 with types as the only facts, so its code has no
guards. A profile-guided build feeds it profiles recorded by earlier runs.
`nupp run --write-profile FILE` writes the run's profiles, keyed by function
identity and bytecode position, and `nupp build --profile FILE` reads them. A
profile entry whose function changed is dropped. Every speculation is
guarded, so a stale profile costs speed and never changes a result. Exits
resume in the interpreter, or in stencils where they exist, so profile-guided
code generates no code at run time.

Both store their code in the image's
[native code section](../../design/planning/rewrite-core/typed-bytecode.md#image-format),
keyed by function identity and backend version, with each function's
relocations, safepoint maps and exit maps. A loader finding another backend
version ignores the entry and runs the bytecode. Where executable mappings
are allowed, the loader maps the section and enters it like code compiled at
run time. Where they are denied, as on consoles and iOS, the backend's object
writer emits the section as assembler data for the platform linker, and the
loader binds each function to its linked symbol by function identity. The
VM-free job entries `partition-worker-lane-jobs` in
[parallel game storage](../runtime/parallel-game-storage.md#tasks) runs are
release-built functions entered this way.

### Static arguments

A runtime function with a static parameter is specialized by its builders on
the argument's value, as
[comptime](../../design/planning/rewrite-core/handlers-and-staging.md#comptime)
says. Specializations are cached by the hash of the static values, so a second
call with equal values reuses the first, and building stops at a fuel limit
reported as a diagnostic at the call.

A value is static when it comes from the bytecode, a static type or `assume`.
An object in the frozen region is deeply immutable, so a load from one reached
through a constant is static too. That is what makes a constant `regex`
specializable: its compiled program is frozen data, and the matcher's walk
over it becomes straight-line code over the subject. Dynamic patterns
specialized at run time are text matching's `text-regex-specialized`.

### Debugging and profiling

A tier 2 frame being debugged deoptimizes to tier 1 first, so stepping and
breakpoints keep tier 1's one-to-one map to bytecode. With `NUPP_PERF=map`
the runtime appends each function it publishes to `/tmp/perf-PID.map`, and
with `NUPP_PERF=jitdump` it writes a jitdump file with code bytes and line
tables. Neither is written by default.

### Vectorization and register allocation

[Vectorization](vectorization.md#design)'s `vector-loop-shapes` and
`simd-native-route`, and every open phase of
[x64-register-allocation](x64-register-allocation.md#design), wait on this
spec. Once tier 2's graph and the `Backend` record exist, `opt-retarget-specs`
rewrites their tasks against that graph and its selection files, and
re-scopes register allocation as the release allocator on both architectures.
This spec carries only what its own gates need: loop vectorization of the
shapes that already exist, superword vectorization, and linear scan.

### Measurement

`bench/gates/run --gate throughput-checkpoint` runs with tier 2 enabled once
tier-up lands, on both machines, and the phase PR records both reports.
`opt-route-speed` compares `throughput` and `native-throughput` reports with
the baseline that [`core-baselines`](../planning/rewrite-core.md#tasks)
recorded for today's route. The throughput and native throughput gates
themselves belong to the core rewrite's `core-throughput-measured`. Compile
latency per function and per machine instruction, split by pass, is reported
beside each run.

### Agent optimization loop

Once tier 2 runs, agents tune it in a loop. An agent profiles the gate
fixtures, changes one pass, selection rule or runtime routine, and runs
`bench/optimize/judge BASE`, which prints keep or reject with the reason. It
keeps a change only when all of these hold:

- the graph differential, `opt-pass-check` and the conformance suite pass, and
  the checker refuses no function it accepted on BASE;
- the change edits none of the tests, checkers, fixtures or `judge` itself;
- the target benchmark runs fewer instructions, its time is no worse, and
  neither gets worse on any other fixture or in tier 2's compile time, beyond
  the noise of BASE measured against itself.

Instruction counts pick out small changes that time cannot, and time stops a
change that runs fewer but slower instructions. Where the machine has no
instruction counter, time decides alone. Each kept change is one commit with
its numbers, and a run lands as one PR.

[Doppio](https://leanprover.github.io/doppio/) worked this way: its agents
kept a change only when its proof checked and it ran fewer instructions, which
cut the count by 43.9% in 40 hours.

### Deleted

The last phase deletes:

- the per-construct rules of `pe/evaluate.nupp`, the core form
  (`pe/coreform.nupp`, `pe/coreformtypes.nupp`), `pe/policy.nupp` and the
  route from core form to graph (`pe/route.nupp`);
- generated C: `compiler/cemit/`, `nupp __core-c` and `scripts/core-c`.

`clang-comparison`'s renderer stays as a test tool. The step function and the
untyped bytecode are the stencil tier's to delete.

### Rejected alternatives

- **Keeping whole-program partial evaluation as tier 2.** Its termination and
  code size depend on `pe/policy.nupp`'s budgets, and it rediscovers what the
  types say. Builders over typed bytecode make both structural.
- **A tracing JIT.** Traces multiply on branchy code, and performance falls
  off cliffs that are hard to explain.
- **Sea of nodes.** The graph is already a control-flow graph in SSA form.
- **One optimizing compiler with a fast mode for code compiled at run time.**
  It either caps the ceiling or slows rebuilds. The stencil tier is the fast
  mode.
- **Platform object files for ahead-of-time code.** The bridge and the bundled
  C libraries already need the platform assembler and linker, so assembler
  data reaches them without a Mach-O, ELF or COFF writer, as the
  [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#non-goals)
  rules out.
- **Keeping generated C for release builds.** It leaves two routes to match
  and a C toolchain on every build, and release code would not share tier 2's
  graph.
- **Trusting tests alone for removed checks and allocation.** A wrong removed
  check reads or writes out of bounds only on the input that reaches it, which
  a random program may never produce.
- **Writing every live value back at every safepoint.** It costs a store per
  live value per safepoint. Safepoint maps of reference spill slots cost a
  table, and exits read scalars where the allocator left them.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_opt_graph["opt-graph Build tier 2 graphs from the handlers"]
    opt_stencils_landed["opt-stencils-landed Wait for stencil-tier on main"]
    opt_typed_graph["opt-typed-graph Give the graph flat storage and typed parameters (R1)"]
    opt_builders["opt-builders Generate a builder from each handler (R1)"]
    opt_graph_differential["opt-graph-differential Run tier 2 graphs against the interpreter (R1, R4)"]
  end
  subgraph phase_opt_speculation["opt-speculation Speculate with guards and recover at exits"]
    opt_profiles["opt-profiles Record profiles at every assume site (R2)"]
    opt_guards["opt-guards Emit guards with frame states (R2)"]
    opt_deopt["opt-deopt Resume in tier 1 or the interpreter at a failed guard (R2)"]
    opt_safepoint_maps["opt-safepoint-maps Root tier 2's live references at safepoints"]
    opt_allocation_check["opt-allocation-check Check every allocation before publishing it (R12)"]
  end
  subgraph phase_opt_calls["opt-calls Devirtualize and inline"]
    opt_type_analysis["opt-type-analysis Resolve interface calls by rapid type analysis (R3)"]
    opt_profile_inlining["opt-profile-inlining Inline the receivers a profile names (R3)"]
    opt_invalidation["opt-invalidation Invalidate code that loaded code breaks (R3)"]
    opt_hot_reload["opt-hot-reload Extend safe-point hot reload to tier 2 (R3)"]
    opt_result_destinations["opt-result-destinations Write returned records into the caller's destination"]
  end
  subgraph phase_opt_tier_up["opt-tier-up Tier up at run time"]
    opt_background_compile["opt-background-compile Compile hot functions on a background worker (R5)"]
    opt_osr["opt-osr Enter tier 2 at a loop header (R5)"]
    opt_perf["opt-perf Publish compiled code to perf and deoptimize for the debugger (R9)"]
  end
  subgraph phase_opt_scalar_passes["opt-scalar-passes Number values, hoist and remove range checks"]
    opt_pass_check["opt-pass-check Check each pass on random graphs (R4)"]
    opt_gvn["opt-gvn Number values globally and move code (R4)"]
    opt_licm["opt-licm Hoist loop-invariant code (R4)"]
    opt_rce["opt-rce Eliminate the range checks refinements leave and check each removal (R4, R12)"]
  end
  subgraph phase_opt_checkpoint["opt-checkpoint Pass the throughput checkpoint"]
    opt_check_cost["opt-check-cost Hold checking to 10% of compile time (R12)"]
    opt_agent_loop["opt-agent-loop Tune tier 2 in a gated agent loop"]
    opt_checkpoint_measured["opt-checkpoint-measured Measure tier 2 against HotSpot limited to C1 (R8)"]
  end
  subgraph phase_opt_escape_and_vectors["opt-escape-and-vectors Remove allocations and vectorize"]
    opt_escape["opt-escape Analyze escape partially and replace scalars (R4)"]
    opt_slp["opt-slp Vectorize straight-line code by superwords (R4)"]
    opt_loop_vectorize["opt-loop-vectorize Run the loop vectorizer on tier 2 graphs (R4)"]
    opt_retarget_specs["opt-retarget-specs Rewrite the vectorization and register allocation specs against tier 2's graph"]
  end
  subgraph phase_opt_measured["opt-measured Measure what the passes and the backends do"]
    opt_graph_optimizations["opt-graph-optimizations Measure frame write-back, typed calls and grouped exits"]
    opt_backend_quality["opt-backend-quality Measure tier 2 code against clang -O2 on the same graph"]
  end
  subgraph phase_opt_aot["opt-aot Build ahead of time"]
    opt_native_section["opt-native-section Store release code in the image's native code section (R6)"]
    opt_profile_guided["opt-profile-guided Build ahead of time from recorded profiles (R6)"]
    opt_jit_free["opt-jit-free Run release code with executable mappings denied (R6)"]
  end
  subgraph phase_opt_static_arguments["opt-static-arguments Specialize on static arguments"]
    opt_static_parameters["opt-static-parameters Specialize a function on its static arguments (R7)"]
    opt_regex_constant["opt-regex-constant Specialize a regex with a constant pattern (R7)"]
  end
  subgraph phase_opt_deletions["opt-deletions Delete the core-form route and generated C"]
    opt_route_speed["opt-route-speed Match today's route before deleting it (R8)"]
    opt_runtime_owned["opt-runtime-owned Build the runtime with the owned backends alone (R10)"]
    opt_delete_route["opt-delete-route Delete the core-form route (R10)"]
    opt_delete_cemit["opt-delete-cemit Delete generated C (R10)"]
  end
  spec_owned_backend_arm64[["spec owned-backend-arm64"]]
  opt_stencils_landed --> opt_typed_graph
  opt_typed_graph --> opt_builders
  opt_builders --> opt_graph_differential
  opt_graph_differential --> opt_profiles
  opt_profiles --> opt_guards
  opt_guards --> opt_deopt
  opt_deopt --> opt_safepoint_maps
  opt_safepoint_maps --> opt_allocation_check
  opt_allocation_check --> opt_type_analysis
  opt_type_analysis --> opt_profile_inlining
  opt_profile_inlining --> opt_invalidation
  opt_invalidation --> opt_hot_reload
  opt_hot_reload --> opt_result_destinations
  opt_result_destinations --> opt_background_compile
  opt_background_compile --> opt_osr
  opt_osr --> opt_perf
  opt_perf --> opt_pass_check
  opt_perf --> opt_gvn
  opt_perf --> opt_licm
  opt_perf --> opt_rce
  opt_pass_check --> opt_check_cost
  opt_gvn --> opt_check_cost
  opt_licm --> opt_check_cost
  opt_rce --> opt_check_cost
  opt_check_cost --> opt_agent_loop
  opt_agent_loop --> opt_checkpoint_measured
  opt_checkpoint_measured --> opt_escape
  opt_checkpoint_measured --> opt_slp
  opt_checkpoint_measured --> opt_loop_vectorize
  opt_checkpoint_measured --> opt_retarget_specs
  opt_escape --> opt_graph_optimizations
  opt_slp --> opt_graph_optimizations
  opt_loop_vectorize --> opt_graph_optimizations
  opt_retarget_specs --> opt_graph_optimizations
  opt_escape --> opt_backend_quality
  opt_slp --> opt_backend_quality
  opt_loop_vectorize --> opt_backend_quality
  opt_retarget_specs --> opt_backend_quality
  opt_graph_optimizations --> opt_native_section
  opt_backend_quality --> opt_native_section
  opt_native_section --> opt_profile_guided
  opt_profile_guided --> opt_jit_free
  opt_jit_free --> opt_static_parameters
  opt_static_parameters --> opt_regex_constant
  opt_regex_constant --> opt_route_speed
  opt_route_speed --> opt_runtime_owned
  opt_runtime_owned --> opt_delete_route
  opt_delete_route --> opt_delete_cemit
  spec_owned_backend_arm64 --> opt_guards
```
<!-- /task-graph -->

## Tasks

- [ ] `opt-graph` Build tier 2 graphs from the handlers (**PHASE**)
  - [ ] `opt-stencils-landed` Wait for stencil-tier on main (**MANUAL**)
    - `specs/done/compiler/stencil-tier.md` exists on `main`, so the compiler builds itself on the new core and tiers 0 and 1 share the canonical frame.
  - [x] `opt-typed-graph` Give the graph flat storage and typed parameters (R1)
    - `vm/graphflat.nupp` keeps blocks, operations and arguments in flat arrays and block parameters default to typed classes, `graphflatverify.verify` refuses a typed value reaching a boxed parameter without `ANYBOX`, and the existing graph and backend tests pass.
  - [x] `opt-builders` Generate a builder from each handler (R1)
    - The generator writes a builder for every handler into `build/generated/`, and an in-process test builds the graph of every conformance function with one builder call per instruction per fact set.
    - A position reached with a fifth fact set takes the generic path, and a loop over dynamic data is never unrolled, each shown by an in-process test.
  - [ ] `opt-graph-differential` Run tier 2 graphs against the interpreter (R1, R4)
    - Every conformance case compiled through tier 2 with no passes gives the interpreter's result, including the f32, sized integer and `fma` rounding cases.
    - The collected-heap fallback report (`nupp bc --fallbacks`) is the same with tier 2 on and off, by an in-process test.
- [ ] `opt-speculation` Speculate with guards and recover at exits (**PHASE**)
  - [ ] `opt-profiles` Record profiles at every `assume` site (R2)
    - Tiers 0 and 1 record what each `assume` site observed and count function entries and loop headers, and an in-process test reads the profile a run left through the frame layout table.
  - [ ] `opt-guards` Emit guards with frame states (R2)
    - Depends on spec: `owned-backend-arm64`
    - In tier 2 `assume` emits a guard with the frame state at its bytecode position, both backends select it, and an in-process test checks that every guard of the conformance functions sits before any store, barrier, call or allocation of its operation.
  - [ ] `opt-deopt` Resume in tier 1 or the interpreter at a failed guard (R2)
    - An in-process test fails every guard of the conformance functions in turn, with inlined frames live, and each run gives the interpreter's result, resuming in tier 1 and, with stencils off, in the interpreter.
    - A site whose type alternates is recompiled once, at its third failure, and never assumed again, shown by an in-process test.
  - [ ] `opt-safepoint-maps` Root tier 2's live references at safepoints
    - Each tier 2 safepoint lists the spill slots of its live references, and a test that collects at every allocation during tier 2 code holding frame, region, owned and collected references gives the interpreter's result.
  - [ ] `opt-allocation-check` Check every allocation before publishing it (R12)
    - The allocation checker covers save slots, exit maps and safepoint maps, runs on every tier 2 compile in one pass over the function, and accepts every conformance function on both backends.
    - In-process tests alter one location, save slot, exit map entry and safepoint entry of a valid allocation in turn, and the checker refuses each. A refused function runs in tier 1 or the interpreter to the interpreter's result, is not requested again, and is counted with its name and rule.
- [ ] `opt-calls` Devirtualize and inline (**PHASE**)
  - [ ] `opt-type-analysis` Resolve interface calls by rapid type analysis (R3)
    - In a closed program a structural interface call with one constructed receiver type compiles to a direct call and one with up to four to a type switch, with no guard, each read from the graph by an in-process test.
  - [ ] `opt-profile-inlining` Inline the receivers a profile names (R3)
    - A call more than four types reach inlines its profiled receivers behind a type-id guard and dispatches the rest through the interface method table, and an exit inside an inlined body recovers every logical frame.
  - [ ] `opt-invalidation` Invalidate code that loaded code breaks (R3)
    - Loading a module that adds a receiver type of a devirtualized interface invalidates exactly the tier 2 functions whose resolution it changes, and a frame running one deoptimizes at its next safepoint, each in an in-process test.
  - [ ] `opt-hot-reload` Extend safe-point hot reload to tier 2 (R3)
    - Replacing a function invalidates every tier 2 body that inlined it, a layout change is refused or migrated as safe-point replacement does today, and a pending task and a schema keep their behavior across the replacement, each in an in-process test.
  - [ ] `opt-result-destinations` Write returned records into the caller's destination
    - The bytecode names a storage class for the result, not an address: a `CALLT` says whether the caller keeps it collected, in its own frame, in its region or wherever its own result goes, as [caller-chosen storage](nogc.md#caller-chosen-storage) defines. `NEW.RESULT` is an allocation, a call and a safepoint, and its result aliases nothing.
    - A function that returns a record it built has two bodies in one code array, one per calling convention, and a graph is built from its typed entry alone.
    - A call that returns a record builds it in the storage the caller chose, and in-process tests cover rooting the destination, a destination that aliases an argument and a panic partway through construction, which leaves no partial result visible.
- [ ] `opt-tier-up` Tier up at run time (**PHASE**)
  - [ ] `opt-background-compile` Compile hot functions on a background worker (R5)
    - A function past its entry threshold runs on in tier 0 or 1 while the background worker compiles it by linear scan, and its next call enters the published tier 2 code, shown by an in-process test.
  - [ ] `opt-osr` Enter tier 2 at a loop header (R5)
    - A loop past its threshold moves from a tier 1 frame and from an interpreter frame into tier 2 at its header and finishes with the interpreter's result, each in an in-process test.
  - [ ] `opt-perf` Publish compiled code to `perf` and deoptimize for the debugger (R9)
    - Door: one-way: `NUPP_PERF` is a new environment variable that profiling scripts will set.
    - With `NUPP_PERF=map` each published function appears in the perf map with its address and size, and with `NUPP_PERF=jitdump` in a jitdump file with its line table, each read back by an in-process test.
    - A breakpoint set in a function running in tier 2 deoptimizes its frame to tier 1 before stopping, and stepping from there follows tier 1's bytecode map.
- [ ] `opt-scalar-passes` Number values, hoist and remove range checks (**PHASE**) (**PARALLEL**)
  - [x] `opt-pass-check` Check each pass on random graphs (R4)
    - The check makes small random tier 2 graphs, including blocks that branch to themselves, a store after a load a pass carries and words with bits set above a mask, and runs each before and after every pass tier 2 runs, applied alone, and after each backend's lowering, comparing the answer and the memory.
    - A pass added later joins the check through its registration, with no edit to the check, and seeds work as `interp-random-programs`' do, with a fixed range of their own in the nightly run.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and the PR body gives its time and case count in three runs, each at most 60 s.
  - [x] `opt-gvn` Number values globally and move code (R4)
    - An in-process test reads one load and one arithmetic value where the graph had two equal ones with no store between, and the conformance suite agrees with the interpreter with the pass on and off.
  - [x] `opt-licm` Hoist loop-invariant code (R4)
    - A value a loop does not change is computed in its preheader, read from the graph by an in-process test, and the conformance suite agrees with the interpreter with the pass on and off.
  - [x] `opt-rce` Eliminate the range checks refinements leave and check each removal (R4, R12)
    - A counted loop over a `Span<T>` indexed by its induction variable has no bounds check in its graph, and an index that leaves the span still panics at the same iteration, each in an in-process test.
    - Every access without a bounds check cites its fact, and the checker re-derives each one from the final graph of every conformance function and random graph. In-process tests move an access above its compare, widen its index and swap its span, and the checker refuses each.
- [ ] `opt-checkpoint` Pass the throughput checkpoint (**PHASE**)
  - [ ] `opt-check-cost` Hold checking to 10% of compile time (R12)
    - Checking is a pass of its own in the compile latency report. Over the Are We Fast Yet functions it takes at most 10% of tier 2's compile time on both machines, or code compiled at run time skips it by default and the PR body says so with the numbers. No function in the fixtures is refused.
  - [ ] `opt-agent-loop` Tune tier 2 in a gated agent loop
    - `bench/optimize/judge BASE` applies the rules in [Agent optimization loop](#agent-optimization-loop). It rejects a planted wrong removed check, a change that runs fewer instructions in more time, a slower compile and an edit to a test, each shown once in the PR body.
    - One run of at most 8 hours, on a machine and at a time no gate is running, records every change tried under `docs/evidence/agent-loop/` with its counts, times and verdict, and lands the kept ones.
  - [ ] `opt-checkpoint-measured` Measure tier 2 against HotSpot limited to C1 (R8)
    - `bench/gates/run --gate throughput-checkpoint` with tier 2 enabled reports a geometric mean at or below 1.0 on the M5 Pro and the x86-64 Linux host, and the phase PR records both reports with compile latency per machine instruction.
- [ ] `opt-escape-and-vectors` Remove allocations and vectorize (**PHASE**) (**PARALLEL**)
  - [ ] `opt-escape` Analyze escape partially and replace scalars (R4)
    - An object that escapes on one path is allocated only on that path, one that never escapes has no allocation in the graph, after a deopt two aliases of a materialized object compare equal by identity, and a test that collects at every allocation while references live only in scalar-replaced objects gives the interpreter's result, each in an in-process test.
    - The fallback report for the Are We Fast Yet fixture lists fewer collected-heap sites with tier 2 than with the bytecode's placement alone.
  - [ ] `opt-slp` Vectorize straight-line code by superwords (R4)
    - Isomorphic independent operations on adjacent memory become the graph's vector operations where the backend selects them, and the scalar corpus and generated programs give bit-identical results with the pass on and off, with NaN and signed zero among the cases.
  - [ ] `opt-loop-vectorize` Run the loop vectorizer on tier 2 graphs (R4)
    - `pe/vectorize.nupp`'s reduction rewrite runs on tier 2's graph from `src/nupp/core/optimize/`, and `pegraphstagetest`'s `wsum` stays no slower than the pinned `clang -O2` on the same graph on both architectures.
  - [ ] `opt-retarget-specs` Rewrite the vectorization and register allocation specs against tier 2's graph
    - Vectorization's `vector-loop-shapes` and `simd-native-route` and every open phase of x64-register-allocation name tier 2's graph operations and the `Backend` record's selection files, x64-register-allocation is re-scoped as the release allocator on both architectures held to `clang -O2` on the same graph, and the graph lint passes on both specs.
- [ ] `opt-measured` Measure what the passes and the backends do (**PHASE**) (**PARALLEL**)
  - [ ] `opt-graph-optimizations` Measure frame write-back, typed calls and grouped exits
    - Paired runs with each optimization on and off, in code built ahead of time and at run time, are recorded with host and settings under `docs/evidence/graph-optimizations/`, and the recovery tests pass with each one on.
  - [ ] `opt-backend-quality` Measure tier 2 code against `clang -O2` on the same graph
    - The hot functions of the Are We Fast Yet and Benchmarks Game fixtures, rendered through `clang-comparison` and compiled by the pinned `clang -O2`, are timed against the owned backends' code on both architectures, with compile time per function, under `docs/evidence/backend-quality/`, and each function slower than clang's is recorded as a defect with its cause.
- [ ] `opt-aot` Build ahead of time (**PHASE**)
  - [ ] `opt-native-section` Store release code in the image's native code section (R6)
    - Door: one-way: images persist the section's layout, and the runtime keeps decoding it until the pin moves past it.
    - A release build's tier 2 code has no guard, is stored keyed by function identity and backend version with its relocations, safepoint maps and exit maps, and is entered on load, and a loader given another backend version's entry runs the bytecode instead, each in an in-process test.
    - In-process tests cover code identity, source positions and plugin loading at the loader's boundary, and the loader still reads the pinned image's format.
  - [ ] `opt-profile-guided` Build ahead of time from recorded profiles (R6)
    - Door: one-way: `nupp run --write-profile`, `nupp build --profile` and the profile file's layout are new public surfaces.
    - Code built with a profile speculates on it, its exits resume in the interpreter or stencils without generating code, and a profile naming a function that has since changed drops that entry and leaves results unchanged, each in an in-process test.
  - [ ] `opt-jit-free` Run release code with executable mappings denied (R6)
    - With the bridge refusing every executable mapping, a release and a profile-guided image whose native code section was linked as assembler data run to the interpreter's results, and an in-process test shows that no page was mapped executable.
- [ ] `opt-static-arguments` Specialize on static arguments (**PHASE**)
  - [ ] `opt-static-parameters` Specialize a function on its static arguments (R7)
    - A call with static arguments runs a specialization built by the builders, a second call with equal values reuses it, and a specialization that exhausts its fuel reports a diagnostic at the call, each in an in-process test.
    - A load from a frozen-region object reached through a constant folds to its value in the graph.
  - [ ] `opt-regex-constant` Specialize a regex with a constant pattern (R7)
    - A search on a `regex` built from a constant pattern compiles ahead of time to code whose graph reads no instruction of the pattern's program, and gives the unspecialized search's matches, captures, errors and offsets over the corpus under `tests/stdlib/regex/`.
- [ ] `opt-deletions` Delete the core-form route and generated C (**PHASE**)
  - [ ] `opt-route-speed` Match today's route before deleting it (R8)
    - `bench/gates/run --report throughput` and `--report native-throughput` on both machines show tier 2 at or below the baseline `core-baselines` recorded for today's route by geometric mean, and the phase PR records the reports.
  - [ ] `opt-runtime-owned` Build the runtime with the owned backends alone (R10)
    - With generated C absent, the runtime and every bundle build through release code on the owned backends for Linux x64, Linux arm64, macOS arm64, Windows x64 and Windows arm64, and `nupp fixpoint --runtime core` passes.
  - [ ] `opt-delete-route` Delete the core-form route (R10)
    - The per-construct rules of `pe/evaluate.nupp`, `pe/coreform.nupp`, `pe/coreformtypes.nupp`, `pe/policy.nupp` and `pe/route.nupp` are gone, and the conformance suite passes.
  - [ ] `opt-delete-cemit` Delete generated C (R10)
    - Door: one-way: it removes `nupp __core-c` and `scripts/core-c`, which scripts and CI call.
    - `src/nupp/compiler/cemit/`, `nupp __core-c` and `scripts/core-c` are gone, `scripts/core-bridge` links owned code alone, and `clang-comparison`'s renderer still runs in `pegraphstagetest`.
