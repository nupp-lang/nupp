---
category: Compiler
---

# Optimizing tier

Tier 2 compiles a hot function by running a builder function, generated from
each instruction's handler, over the function's typed bytecode. It speculates
only through `assume`, recovers at every failed guard into tier 1 or the
interpreter, and runs the optimizations the throughput gates need. Release
builds run the same tier with facts from types alone, or from recorded
profiles, and store its code in the image. This spec builds that tier and
deletes the core-form route and generated C once the conformance suite and
fixpoint pass without them. It is phase 5 of the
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
  the canonical frame and resumes in a lower tier, following every
  [recovery contract](#leaving-compiled-code). A guard that fails three
  times is recompiled without its assumption, and no function recompiles in a
  loop.
- R3. Calls are resolved from the function they name first and profiles second,
  and inlined through every resolved call. Code loaded at run time, hot reload
  and plugins never have compiled code run a function they replaced.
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
  the image's native code section, by function id and for one runtime and backend
  version, and both run where executable mappings are denied.
- R7. A runtime function called with static arguments is specialized by its
  builders, with results cached by the hash of the static values and a fuel
  limit reported as a diagnostic. A search on a `regex` with a constant
  pattern is specialized ahead of time, as
  [text matching](../standard-library/nupp-text-patterns.md#tasks)'
  `text-regex-specialized` asks.
- R8. The old route is deleted once the conformance suite and fixpoint pass
  without it. The tier's speed is measured and improved by
  [performance tuning](../performance/performance-tuning.md#design), and no task
  here waits on a number.
- R9. Compiled code is visible to `perf` through its map and jitdump
  interfaces on Linux. A debugger stops a tier 2 frame where it already leaves
  compiled code, and changes nothing about how a function is compiled.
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
it saw in the site's profile, which the frame layout table names. A handler
spells it `ops.assume(ctx, frame, pc, fact)`, and its family declares the operand
the site is of as `profile`. `CALLF` and `CALLI` have the first two, whose fact
is the function called. The profile hangs from the function's window plan, which
is its frame layout table at run time, and is made when something is first
recorded (`src/nupp/runtime/core/profiles.nupp`). The handlers that find
stitched code count entries and back edges, so a program that records nothing
runs the interpreter as it was. In tier 2 it
emits a guard against the profile's answer, and the continuation treats the
value as static. A guard carries its frame state: the bytecode position, and
for each live slot the graph value that holds it, through every inlined frame.

A failed guard jumps to one generic exit stub per backend. The stub reads each
live value from the register or spill slot the exit map names, writes it to its
canonical slot by kind, roots every live reference before a recipe allocates,
materializes each virtual object once so every alias names it, rebuilds every
inlined frame from innermost to outermost, and resumes at the bytecode position
in a lower tier. The guard sits before any store, barrier, call or
allocation of its operation, so resuming repeats nothing. These are the
[recovery contracts](../../design/planning/rewrite-core/handlers-and-staging.md#deopt-and-recovery).

Each guard counts its failures. At the third, the function is recompiled
without that assumption and the site is marked so it is not assumed again.

The collector does not move objects and reads the frame, never a register or a
spill slot. The builders write the slots changed since the last safepoint ahead of
the next, so today every live reference is in a slot of the frame's value window.
A pass may keep a value longer than its slot does, so
`core/optimize/safepoints.nupp` finds the slot of each live reference again from
the finished graph, and refuses a graph that has one in none. An object that is
not made leaves references in its fields that no slot has held. The pass writes
them ahead of a safepoint in the slots the bytecode keeps the object in, which
hold nil otherwise, and the collector reads those as it reads any slot. When the
fields hold more references than there are such slots, the object is made there
instead. Scalars stay where the allocator put them, and an exit reads them there.

### Leaving compiled code

The canonical frame, the one the interpreter and tier 1 share, is the only thing
compiled code hands over. Code leaves at these places and no others:

| Where | What the frame holds | What happens next |
| --- | --- | --- |
| A guard on an `assume` | Every slot the guard's state lists, written by its exit block | The instruction runs again from its start in a lower tier |
| A check that raises, such as an overflow | Every slot, written in the block that raises | The error is raised there, and nothing runs again |
| A call, or a runtime function that may call, allocate or raise | Every slot, written ahead of it | It returns by dispatch to the instruction that waits on it, or lands its error there |
| A poll that has something to do | Every slot, written in the block that serves the request | As for a call |

- **What runs again.** Only a failed guard runs an instruction again, and a guard
  comes before anything its instruction does. An instruction that has stored,
  called or allocated can still raise, but it raises where it stands, so no store
  or call is repeated.
- **Runtime functions.** One that writes nothing back first is listed as pure or
  as a read in `build/declarations/builders.nupp`, and may not raise. Every other
  one may do anything.
- **Which tier.** Leaving code does not choose one. The runtime goes on at the
  instruction in tier 1 when the function has code that can be entered there and
  no breakpoint is set, and otherwise in the interpreter, whose dispatch table is
  what a breakpoint changes.
- **Invalidation.** Code can lose an assumption only while a call or a poll of its
  own runs something else, and its frame is whole then. Invalidating a function
  sends the instructions that wait on calls and polls to a lower tier, so it needs
  no state besides what they write already.
- **Dead slots.** A slot no path reads again needs no value, so a guard and a poll
  do not keep one alive once liveness over the bytecode is known. Its
  memory may hold an old value, so liveness, which is the same in every tier, says
  what a capture or the collector reads there, and a debugger says that such a
  variable is gone.
- **Budgets.** Every tier charges where the bytecode does, at calls and polls, and
  an inlined call still charges, so a budget runs out at the same instruction
  in all of them.
- **The debugger.** Compiling a function takes nothing that says whether one is
  attached, so ordinary code has no spill, poll or charge for it. A stop is a
  poll's request or a breakpoint, and a counted loop with no poll finishes first.

The frame is written in the cold block of a guard, a check or a poll, so what
those cost the path beside them is the registers that hold its values until then.
`opt-deopt` measures it before anything is said of it.

### Devirtualization and inlining

A generic function is compiled per instantiation, so a call on a type
parameter's method is direct, and a typed call names its function. Every other
call takes a function from a value or a method table.

What types a program constructs does not settle those. A cast through `any`, a
method that is replaced and code that is loaded each bring a receiver no
analysis of the program's types saw, so a call resolved that way without a test
is unsound. A call's profile site counts the first four functions it runs, and
tier 2 builds in each that it runs at least once in sixteen times, the most
usual first. Ahead of each copy, one test holds the closure's identity, the body
that function has now, the breakpoints, the budget and the room for its frames.
Where it fails, the next copy's test runs, and then the ordinary call. So the
test is not a guard: another receiver costs a call and never leaves tier 2.
Tier 2 inlines through every resolved call, and termination comes from the
fact-set cap, not a budget.

Since each call tests what it goes into, nothing records what a function was
built on, and a replaced function needs no search for the code that has a copy
of it. A frame inside a copy goes on in the body it entered, as a frame in the
interpreter does. A release build has the typed calls, and the counts of a
recorded profile (`opt-profile-guided`).

### Passes

| Pass | Does | Bounded by |
| --- | --- | --- |
| Value numbering and code motion | Merges equal pure values and loads with no store between them, and places each at its latest safe point (Click) | Graph size |
| Loop-invariant hoisting | Moves values that a loop does not change into its preheader | Loop depth |
| Range-check elimination | Removes a bounds check that refinements and induction variables prove (Bodík et al.) | The checks refinements leave |
| Partial escape analysis | Keeps an object virtual on the paths where it does not escape and allocates it only where it does (Stadler et al.) | Graph size |
| Block joining | Joins a block with the only one it goes on to, where nothing else does, so the passes that work in one block see all of it | Graph size |
| Loop vectorization | `pe/vectorize.nupp`'s rewrite of a counted reduction loop, by `loopvectors.nupp` | The shapes it recognizes |
| Superword vectorization | Packs isomorphic, independent operations on adjacent memory into the graph's vector operations (Larsen and Amarasinghe), by `superwords.nupp` | The vector operations the backend selects, and 12 vectors for each pair of stores |

Partial escape analysis places more objects than the bytecode's static
placement does, and the fallback report says which sites it moved off the
collected heap. A materialized object takes the class placement gave its site.

The pass (`core/optimize/escape.nupp`) makes an object, with those it leads to,
where something else may see it: a call that is given it or may read the frame, a
store of it into an object that is made, a guard whose frame state lists a slot
that would hold it, and an exit. Where two ways meet with different objects in
one value, or with one of them made, each is made on the way in. A slot that is
not read again keeps no object. An object is made without collecting, since the
frame may not be current there, and the collection its allocation would have paid
for runs where the bytecode allocates it.

Vectorization never reassociates or contracts a float operation unless a
named relaxation contract permits it, and no pass fuses a multiply and an add
that the source did not write as `fma`. A vector's float lanes keep the order of
their operands, so each gives the scalar operation's NaN. Range-check elimination keeps the
check's panic at the same iteration where it cannot prove the access.

### Checking compiled code

The interpreter is the reference. The graph differential and the random
graphs compare tier 2 with it on the inputs a test runs, and a checker covers
what they can miss by verifying the code of each function tier 2 compiles. It
may refuse correct code, and it never accepts a fact it cannot re-derive.

| Checks | Starts from | Adds |
| --- | --- | --- |
| Register allocation | `backend/allocationcheck.nupp`, which replays an allocation and proves that each use and edge reads the value it names | Save slots: each holds the value a use after a call reads from it. An exit writes its slots in a block of its own, so each value a frame state names is a use the replay proves |
| Safepoints | `core/optimize/safepoints.nupp`, which follows each value slot through the final graph | Every reference live across a call that may collect is in a slot of the frame there |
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

Each part takes one pass over the function. If checking stays above its 10% bar, code compiled at run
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
[x64-register-allocation](x64-register-allocation.md#design)'s.

### Tier-up

Counters on function entry and loop headers in tiers 0 and 1 request
compilation where the JIT is enabled, as `NUPP_CORE_JIT` decides today. The
background worker compiles each request, and the bridge publishes the code.
A loop past its threshold enters tier 2 at its header by on-stack
replacement, reading the canonical frame it was running in.

Tier 2 code is published where tier 1's is, so nothing else has to learn of it. A
function's word in the stitcher's table (`runtime/core/stitching.nupp`) names the
newest code it has, and each piece's `older` names the one before.

- **Entries.** The code's header gives an offset for each instruction it can be
  entered at: the first one, each loop header, and each instruction that waits on a
  call or a poll. The dispatch handlers that find tier 1 code find this the same
  way, so entering at a loop header needs no path of its own.
- **Falling back.** Where the newest code has no entry at an instruction, the
  runtime takes the entry of the code before it, and interprets when none has one.
- **A failed guard.** Its exit says so. The runtime then passes over the code it
  left for that one instruction, since entering it there would fail the same guard
  again.
- **Leaving.** Code fills the exit record its caller passed, as stitched code does.
  A record at a fixed address would be shared by every thread.
- **Replacing.** Recompiled code goes in front, and the code it replaces stays
  mapped for the frames in it, as a function stitched again does today.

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
[native code section](../../design/planning/rewrite-core/typed-bytecode.md#image-format).
It is one piece that holds no address: a function reads where its bytecode is from
its frame, leaves the byte of the instruction it stops at, and calls the runtime
through a table of addresses at the piece's end. The section's other table says,
by the image's function id, where each function's code is, and each function's
header the offsets it can be entered at. Code leaves by filling the exit record its
caller passed, so there is no exit map. The section names its machine, the
version of its backend and the digest of its runtime: the layouts of the
runtime's structs and what each handler does. Where any of them is another, the
image's bytecode runs. The section lies in the image beside the bytecode it was
compiled from, so no function's body is checked again, and the section of a chunk
`load` read, which nothing can check, never runs.

Loading takes no JIT. The runtime maps the piece once, fills in the addresses and notes
where each function's code is. Code that guesses has the mark tier 2's has, so where a
guess is wrong the interpreter goes on. Where executable mappings are denied, as on
consoles and iOS, the build writes the same piece as assembler data for the platform
linker, with its addresses in the program's data, and the runtime runs that when the
image's section is the one it was written for. The VM-free job entries
`partition-worker-lane-jobs` in
[parallel game storage](../runtime/parallel-game-storage.md#tasks) runs are
release-built functions entered this way.

A build keeps each function's code by the digest of its bytecode, of the functions that
may be built into it and of what it guesses, so the next compiles only what changed. A profile names a function by its
symbol and the digest of its opcodes.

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

A function with a breakpoint is not entered in tier 2, and a frame already in its
code [leaves](#leaving-compiled-code) at its next call or poll. Stepping and
breakpoints then keep the one-to-one map to bytecode that tier 1 and the
interpreter have. With `NUPP_PERF=map`
the runtime appends each function it publishes to `/tmp/perf-PID.map`, and
with `NUPP_CORE_PERF=jitdump` it writes a jitdump file with code bytes and line
tables. Neither is written by default.

### Vectorization and register allocation

[Vectorization](vectorization.md#design)'s `vector-loop-shapes` and
`simd-native-route`, and every open phase of
[x64-register-allocation](x64-register-allocation.md#design), wait on this
spec. `opt-retarget-specs` wrote their tasks against this tier's graph and the
`Backend` record's selection files, and re-scoped register allocation as the
release allocator on both architectures.
This spec carries only loop vectorization of the
shapes that already exist, superword vectorization, and linear scan.

### Measurement

[Performance tuning](../performance/performance-tuning.md#tasks) measures this
tier once it lands: the throughput gates, the old route's recorded baseline,
the backends against `clang -O2`, and compile latency per function and per
machine instruction, split by pass. Its agents then improve the tier one
measured change at a time.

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
    opt_type_analysis["opt-type-analysis Build in the few functions a call usually runs (R3)"]
    opt_profile_inlining["opt-profile-inlining Inline the receivers a profile names (R3)"]
    opt_invalidation["opt-invalidation Never run a function that loaded code replaced (R3)"]
    opt_hot_reload["opt-hot-reload Extend safe-point hot reload to tier 2 (R3)"]
    opt_result_destinations["opt-result-destinations Write returned records into the caller's destination"]
  end
  subgraph phase_opt_tier_up["opt-tier-up Tier up at run time"]
    opt_background_compile["opt-background-compile Compile hot functions on a background worker (R5)"]
    opt_osr["opt-osr Enter tier 2 at a loop header (R5)"]
    opt_perf["opt-perf Publish compiled code to perf and stop for the debugger (R9)"]
  end
  subgraph phase_opt_scalar_passes["opt-scalar-passes Number values, hoist and remove range checks"]
    opt_pass_check["opt-pass-check Check each pass on random graphs (R4)"]
    opt_gvn["opt-gvn Number values globally and move code (R4)"]
    opt_licm["opt-licm Hoist loop-invariant code (R4)"]
    opt_rce["opt-rce Eliminate the range checks refinements leave and check each removal (R4, R12)"]
  end
  subgraph phase_opt_checkpoint["opt-checkpoint Decide where checking runs"]
    opt_check_cost["opt-check-cost Hold checking to 10% of compile time (R12)"]
  end
  subgraph phase_opt_escape_and_vectors["opt-escape-and-vectors Remove allocations and vectorize"]
    opt_escape["opt-escape Analyze escape partially and replace scalars (R4)"]
    opt_slp["opt-slp Vectorize straight-line code by superwords (R4)"]
    opt_loop_vectorize["opt-loop-vectorize Run the loop vectorizer on tier 2 graphs (R4)"]
    opt_retarget_specs["opt-retarget-specs Rewrite the vectorization and register allocation specs against tier 2's graph"]
  end
  subgraph phase_opt_aot["opt-aot Build ahead of time"]
    opt_native_format["opt-native-format Define and load the native code section (R6)"]
    opt_native_section["opt-native-section Store release code in the image's native code section (R6)"]
    opt_profile_guided["opt-profile-guided Build ahead of time from recorded profiles (R6)"]
    opt_jit_free["opt-jit-free Run release code with executable mappings denied (R6)"]
  end
  subgraph phase_opt_static_arguments["opt-static-arguments Specialize on static arguments"]
    opt_static_parameters["opt-static-parameters Specialize a function on its static arguments (R7)"]
    opt_regex_constant["opt-regex-constant Specialize a regex with a constant pattern (R7)"]
  end
  subgraph phase_opt_deletions["opt-deletions Delete the core-form route and generated C"]
    opt_runtime_owned["opt-runtime-owned Build the runtime with the owned backends alone (R10)"]
    opt_scalar_differential["opt-scalar-differential Run the f32, sized and fma cases through tier 2 (R1, R4)"]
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
  opt_check_cost --> opt_escape
  opt_check_cost --> opt_slp
  opt_check_cost --> opt_loop_vectorize
  opt_check_cost --> opt_retarget_specs
  opt_escape --> opt_native_format
  opt_slp --> opt_native_format
  opt_loop_vectorize --> opt_native_format
  opt_retarget_specs --> opt_native_format
  opt_native_format --> opt_native_section
  opt_native_section --> opt_profile_guided
  opt_profile_guided --> opt_jit_free
  opt_jit_free --> opt_static_parameters
  opt_static_parameters --> opt_regex_constant
  opt_regex_constant --> opt_runtime_owned
  opt_runtime_owned --> opt_scalar_differential
  opt_scalar_differential --> opt_delete_route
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
    - Every conformance case compiled through tier 2 with no passes gives the interpreter's result.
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
    - An in-process test makes every check of the conformance functions raise in turn, and each run repeats no store or call, runs each cleanup once and gives the interpreter's error.
    - The conformance functions' spills, code size and run time are recorded with and without guards, and with dead slots kept and dropped.
  - [ ] `opt-safepoint-maps` Root tier 2's live references at safepoints
    - Every reference live across a tier 2 safepoint is found in a value slot of the frame from the final graph, a graph with one in none is refused, and a test that collects at every allocation during tier 2 code holding frame, region, owned and collected references gives the interpreter's result.
  - [ ] `opt-allocation-check` Check every allocation before publishing it (R12)
    - The allocation checker covers save slots and the values an exit writes, runs on every tier 2 compile in one pass over the function, and accepts every conformance function on both backends.
    - In-process tests alter one location, save slot and edge move of a valid allocation in turn, and the checker refuses each. A refused function runs in tier 1 or the interpreter to the interpreter's result, is not requested again, and is counted with its name and rule.
- [ ] `opt-calls` Devirtualize and inline (**PHASE**)
  - [ ] `opt-type-analysis` Build in the few functions a call usually runs (R3)
    - A call that runs one function, and one that runs up to four in turn, goes into a copy of each behind a test of the closure's identity, and one of a function it rarely runs is made as any call is without leaving tier 2, each in an in-process test.
  - [ ] `opt-profile-inlining` Inline the receivers a profile names (R3)
    - A call more functions reach goes into those its profile saw most and makes the rest, and an exit inside an inlined body recovers every logical frame.
  - [ ] `opt-invalidation` Never run a function that loaded code replaced (R3)
    - A receiver a module brings after a caller was compiled gets its own method, and after a function is replaced the next call from compiled code runs the new one, each in an in-process test.
  - [ ] `opt-hot-reload` Extend safe-point hot reload to tier 2 (R3)
    - After a function is replaced no tier 2 body that inlined it runs its copy, a layout change is refused or migrated as safe-point replacement does today, and a pending task and a schema keep their behavior across the replacement, each in an in-process test.
  - [ ] `opt-result-destinations` Write returned records into the caller's destination
    - The bytecode names a storage class for the result, not an address: a `CALLT` says whether the caller keeps it collected, in its own frame, in its region or wherever its own result goes, as [caller-chosen storage](nogc.md#caller-chosen-storage) defines. `NEW.RESULT` is an allocation, a call and a safepoint, and its result aliases nothing.
    - A function that returns a record it built has two bodies in one code array, one per calling convention, and a graph is built from its typed entry alone.
    - A call that returns a record builds it in the storage the caller chose, and in-process tests cover rooting the destination, a destination that aliases an argument and a panic partway through construction, which leaves no partial result visible.
- [ ] `opt-tier-up` Tier up at run time (**PHASE**)
  - [ ] `opt-background-compile` Compile hot functions on a background worker (R5)
    - A function past its entry threshold runs on in tier 0 or 1 while the background worker compiles it by linear scan, and its next call enters the published tier 2 code, shown by an in-process test.
  - [ ] `opt-osr` Enter tier 2 at a loop header (R5)
    - A loop past its threshold moves from a tier 1 frame and from an interpreter frame into tier 2 at its header and finishes with the interpreter's result, each in an in-process test.
  - [ ] `opt-perf` Publish compiled code to `perf` and stop for the debugger (R9)
    - Door: one-way: `NUPP_PERF` is a new environment variable that profiling scripts will set.
    - With `NUPP_PERF=map` each published function appears in the perf map with its address and size, and with `NUPP_PERF=jitdump` in a jitdump file with its line table, each read back by an in-process test.
    - A breakpoint set in a function running in tier 2 has its frame leave at the next call or poll, and stepping from there follows the bytecode.
    - The conformance functions compile to the same bytes with a debugger attached and with none, shown by an in-process test.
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
- [ ] `opt-checkpoint` Decide where checking runs (**PHASE**)
  - [ ] `opt-check-cost` Hold checking to 10% of compile time (R12)
    - Checking is a pass of its own in the compile latency report. Over the Are We Fast Yet functions it takes at most 10% of tier 2's compile time on both machines, or code compiled at run time skips it by default and the PR body says so with the numbers. No function in the fixtures is refused.
- [ ] `opt-escape-and-vectors` Remove allocations and vectorize (**PHASE**) (**PARALLEL**)
  - [ ] `opt-escape` Analyze escape partially and replace scalars (R4)
    - Each reference in the fields of an object that is not made is in a frame slot at every safepoint, and the safepoint check refuses a graph that has one in none.
    - An object that escapes on one path is allocated only on that path, one that never escapes has no allocation in the graph, after a deopt two aliases of a materialized object compare equal by identity, and a test that collects at every allocation while references live only in scalar-replaced objects gives the interpreter's result, each in an in-process test.
    - The fallback report for the Are We Fast Yet fixture lists fewer collected-heap sites with tier 2 than with the bytecode's placement alone.
  - [x] `opt-slp` Vectorize straight-line code by superwords (R4)
    - Isomorphic independent operations on adjacent memory become the graph's vector operations where the backend selects them, and the scalar corpus and generated programs give bit-identical results with the pass on and off, with NaN and signed zero among the cases.
  - [x] `opt-loop-vectorize` Run the loop vectorizer on tier 2 graphs (R4)
    - `pe/vectorize.nupp`'s reduction rewrite runs on tier 2's graph from `src/nupp/core/optimize/`, and `pegraphstagetest`'s `wsum` gives the scalar loop's result on both architectures.
  - [x] `opt-retarget-specs` Rewrite the vectorization and register allocation specs against tier 2's graph
    - Vectorization's `vector-loop-shapes` and `simd-native-route` and every open phase of x64-register-allocation name tier 2's graph operations and the `Backend` record's selection files, x64-register-allocation is re-scoped as the release allocator on both architectures, compared with `clang -O2` on the same graph, and the graph lint passes on both specs.
- [ ] `opt-aot` Build ahead of time (**PHASE**)
  - [x] `opt-native-format` Define and load the native code section (R6)
    - Door: one-way: images persist the section's layout, and the runtime keeps decoding it until the pin moves past it.
    - The runtime admits an image with a native code section and still reads one without. Compiled code in it is found by its module's digest and its symbol, takes its relocations, and is entered where the first compiled tier's code is.
    - The section's code runs its bytecode instead where it was compiled for another machine, runtime or backend version, from another body, or on a body or type nothing has checked, and a chunk `load` reads never runs its own section, each in an in-process test.
    - No build writes a section.
  - [ ] `opt-native-section` Store release code in the image's native code section (R6)
    - A release build's tier 2 code has no guard and holds no address, is stored by function id for one runtime and backend version, and runs from the program's start without the JIT, in a test of a built program.
    - After one function changes, a build compiles it and those it is built into, and one this compiler refuses stays bytecode and is named with the reason.
    - Tests cover a section for another runtime, machine or backend version, and one a loaded chunk carries, and the loader still reads the pinned image's format.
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
  - [ ] `opt-runtime-owned` Build the runtime with the owned backends alone (R10)
    - With generated C absent, the runtime and every bundle build through release code on the owned backends for Linux x64, Linux arm64, macOS arm64, Windows x64 and Windows arm64, and `nupp fixpoint --runtime core` passes.
    - Every library a Linux bundle ships needs no glibc newer than 2.34, as the core's own do. `libnupp_sqlite.so` built on a newer system still asks for glibc 2.38's `fmod`; `native/corebridge/glibcfloor.c` shows the redirect the core uses.
  - [ ] `opt-scalar-differential` Run the f32, sized and fma cases through tier 2 (R1, R4)
    - Once typed bytecode has f32, sized integer and `fma` operations, the conformance cases of each, `fma` rounding included, give the interpreter's result through tier 2.
  - [ ] `opt-delete-route` Delete the core-form route (R10)
    - The per-construct rules of `pe/evaluate.nupp`, `pe/coreform.nupp`, `pe/coreformtypes.nupp`, `pe/policy.nupp` and `pe/route.nupp` are gone, and the conformance suite passes.
  - [ ] `opt-delete-cemit` Delete generated C (R10)
    - Door: one-way: it removes `nupp __core-c` and `scripts/core-c`, which scripts and CI call.
    - `src/nupp/compiler/cemit/`, `nupp __core-c` and `scripts/core-c` are gone, `scripts/core-bridge` links owned code alone, and `clang-comparison`'s renderer still runs in `pegraphstagetest`.
