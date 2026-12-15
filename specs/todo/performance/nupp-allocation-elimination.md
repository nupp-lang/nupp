---
category: Performance
projected: true
---

# Allocation elimination in the Nupp runtime

Temporary computation keeps values in registers or frame slots, storage with
a proven lifetime is reclaimed by its owner, and the collector handles the
remaining dynamic lifetimes. Whether collection becomes rare is a measured
workload result in bytes, objects, tracing work and time.

For example, a local fixed-shape record built only to read its scalar fields
disappears. If only one branch publishes the record, it is allocated on that
branch and nowhere else.

## Design

### Basis

The work runs on the landed native core and the shared semantic graph. It
needs no open task of the
[native runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design)
spec. That spec's `frame-layouts` and `result-destinations` tasks verify
what this spec builds, and its `gc-tuning` tunes the collector on its own
measurements.

The checker's ownership analysis supplies lifetime and write constraints. The
Nupp collector and its allocation counters supply the retained-memory and
collection baseline. The current graph, the emitted image and runtime
evidence show whether an allocation disappeared.

### Architecture decisions

1. **Runtime storage is separate from guest objects.** The runtime's stacks,
   gray queue and metadata use explicit page, arena and pool ownership.
   Guest records, closures and strings are the allocation problem here.
2. **Eliminate before relocating.** Prefer scalar replacement and unboxed
   values, then conditional materialization, then frame or region storage
   for objects that need storage.
3. **Semantic analysis stays in the Nupp graph.** Object identity, field
   uses, escape, effects and recovery are graph facts before lowering. The
   machine IR of the
   [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
   is a CPU representation. No second semantic IR or Rust service is added.
   The [partial-evaluation compiler](../compiler/partial-evaluation-compiler.md#design)
   produces graphs this plan's passes consume; its core form is desugared
   input, not a semantic IR, and escape analysis stays a graph pass.
   Bytecode and all machine code, ahead of time and in the JIT, come from
   those graphs once `derived-aot-delete` lands, so one pass here serves
   every way of running a function. Until then `functiongraph` builds the
   same graph for the runtime's native units and for functions the
   evaluator refuses.
4. **The collector contract holds.** Moving where an object lives does not
   change tagged-pointer, barrier, root, identity, weak-reference or
   persistence behavior. An arena address is never passed as an ordinary
   managed value unless every consumer supports it.
5. **Fail closed.** An unsupported use, unresolved alias or unknown helper
   effect keeps the original allocation. Feedback ranks candidates; static
   proof or a checked guard establishes correctness.
6. **Bounded passes.** Each pass ships with real candidates and existing
   fallbacks. Universal SSA, general region inference and a new collector are
   not prerequisites.
7. **Fall back, never reject; guarantee on request.** A value whose lifetime
   cannot be proven goes to the collected heap. An annotation on a region of
   code turns every fallback into a compile error, as `@nosuspend` does for
   suspension, and the checker can report each fallback with its reason.

### Recovery and partial escape contracts

These contracts preserve logical interpreter state at speculative exits.

- **Exit placement.** An exit sits only at a guarded operation and resumes
  the interpreter at that operation. The guard decides before any store,
  barrier, call or allocation, so resuming repeats nothing.
- **Recipes by slot class.** At an exit, each value live into the operation
  is written to the logical frame by class: a generic value as is, an
  integer, float or vector into its typed slot. State the interpreter
  already owns (closure, varargs, cleanups, protected calls) needs no recipe.
- **Root before computing.** A recipe that boxes a float, allocates an exact
  integer or materializes a virtual object may allocate. Every live reference
  is visible to the collector before it runs, and each result stays rooted
  across later allocations. Each new unboxed or virtual form adds its recipe
  before an optimized path may hold a value in that form.
- **Materialization keeps identity.** It allocates the object, fills its
  fields and makes every alias refer to that one object. Nested objects and
  cycles are refused until an explicit identity map and rooting order exist.
- **Inlined bodies recover every logical frame.** An exit inside an inlined
  body rebuilds each frame, innermost to outermost. A callee with `defer`, a
  protected call or a suspension point is not inlined until its cleanups can
  be recovered.
- **Conditional escape allocates only where it escapes.** Virtual objects are
  tracked across branches and loop merges and materialized before observable
  escape, foreign exposure, an unsupported operation or a recovery that needs
  a real object. Static escape proofs need no speculative recovery.

### Stages

**A0: allocation provenance.** Pin the native-core runtime, compiler image,
workload inputs, settings and source hashes, with the same core in control
and candidate. `allocation-metrics` with `NUPP_ALLOCATION_STATS=1` records
allocations by kind, requested and rounded bytes, external capacity,
reclamation, root and child visits and GC time. Its exclusions (frames, JIT
data, intern keys, shapes, host and diagnostic storage) are stated, and RSS
is measured separately. If the dominant bytes belong to long-lived syntax or
type graphs, the report says so and points to A6.

**A1: a provably local record.** The first pass runs in Nupp before register
allocation and image emission, on checked construction and field facts. It
reads graph facts, never emitted code. It admits a fixed record shape with
scalar fields in one basic block, with no calls, suspension, identity
observation, weak references, metatable behavior, foreign exposure,
finalization or cleanup while live.

**A2: control flow and calls.** Allocation identities extend across joins,
then loops; a fresh object per iteration stays fresh. Call summaries describe
argument retention, returned aliases, field mutation, allocation, reentry,
throwing and suspension. The checker infers, without annotations, whether a
function can retain each parameter or its result, and stores the fact in
module interfaces so the interpreter, compiled code and cross-module calls use it.
Non-retaining callbacks such as sort comparators and iterator bodies become
frame-allocation candidates.

**A3: exact scalars stay unboxed.** Exact signed and unsigned integers stay
in typed registers through arithmetic and understood calls. The target is
allocated boxes, not boxing opcodes: the `IBox` fast path already avoids
allocation for exactly representable values.

**A4: materialize only where an object becomes observable.** Virtual objects
follow the recovery contracts above. Static conditional materialization does
not wait for speculative recovery, but both share identity and construction
rules.

**A4b: reuse storage consumed through `takes`.** A value passed as `takes` is
uniquely owned, which the checker proves. When a function consumes it and
builds a value of the same layout, the new value is built in the old storage.
Perceus (MSR-TR-2020-42) shows the effect with reference counts; Nupp needs
none.

```nupp:fragment
local function insert(takes node: Node?, key: integer): Node
    if node == nil then
        return new Node(key = key, left = nil, right = nil)
    end
    if key < node.key then
        -- the rebuilt node lands in the consumed node's memory
        return new Node(key = node.key, left = insert(node.left, key), right = node.right)
    end
    ...
end
```

Values are freed at scope exit, not at last use: scoped storage frees in bulk
(A6), heap values belong to the collector, and a large dead value in a long
scope uses an explicit `do ... end` block.

**A5: other object kinds.** Closure environments with known nonretaining
callees, iterator state, storage views and small fixed arrays are each
considered when a measured allocation source justifies it, with their own
observable-use and lifetime rules. Unproven kinds stay on the heap.

**A6: scoped storage from proven lifetimes.** Proven lifetimes use scoped
storage; everything else uses the heap (decision 7). Goose's
[bump stacks](https://aardappel.github.io/goose/docs/goose_spec.html) are
the model. Nupp frames already live in arenas, so scoped data survives
suspension. Goose's whole-program placement and its rule against growable
locals across recursive calls are not adopted; Nupp's analysis declines and
uses the heap instead.

**A7: the collector after allocation work.** After accepted transformations,
survival rates, old-to-young edges, scanning, sweep and pause latency decide
whether a nursery or other collector change is worth a separate spec. A
moving collector needs its own audit of raw pointers, pinning, FFI, offsets
and persistence.

### Gates

Correctness, in order:

1. Analysis and malformed-proof refusal tests, then emitted-artifact checks
   for removed allocations, preserved checks and materialization sites.
2. Differential runs with the pass off and on in the interpreter and each
   compiled code, built ahead of time and at run time, comparing results, error timing and order,
   mutation and identity observations.
3. GC stress, roots and barriers, stack growth, fallback, cancellation,
   cleanup, tasks, hot replacement and snapshot restore as each admitted
   feature reaches them. Scheduler budgets and polling hold when allocations
   and safepoints disappear.
4. Focused compiler and runtime suites, then the broad runtime coverage and
   fixpoint required when compiler sources change.

Measurement:

- `nupp bench --against` with identical inputs and explicit workloads, paired
  forks chosen by a pilot, and reported uncertainty.
- Instrumented allocation diagnostics run apart from uninstrumented timing
  and RSS. Reports give objects, requested and rounded bytes, external
  payload, region and frame retention, collector work, compile cost, code and
  recovery metadata size, cold and warm latency and checksums.
- Adoption: the selected allocation-heavy workload's candidate/baseline time
  interval lies wholly below 0.98, representative workloads stay within a
  1.02 upper bound, and peak RSS stays within 2%. Inconclusive results fail.
  Cold compilation is reported separately and stays within the same bound.
- Allocation reduction at the intended site is deterministic and reported in
  total bytes as well as objects. Removing an allocation that never executes
  is not evidence.
- A candidate that cuts allocations but regresses time or retention, or
  loses a runtime observation, stays disabled.

Each accepted gate records source and artifact hashes, platform, test scope,
paired results and exclusions under `evidence/`.

Completion means admitted temporary computations allocate nothing, selected
phase-local storage has proven reclamation, and the remaining heap is handled
correctly. It does not mean no GC or a fixed share of eliminated allocations.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_allocation_measurement["allocation-measurement Measure allocation causes and remove local records"]
    allocation_pinned_baseline["allocation-pinned-baseline Pin an integrated native-core runtime, compiler image, workload inputs, feature settings and source hashes"]
    allocation_baseline_metrics["allocation-baseline-metrics Record baseline allocation metrics with NUPP_ALLOCATION_STATS=1"]
    allocation_site_attribution["allocation-site-attribution Add allocation-site attribution where kind counts cannot identify candidates"]
    allocation_candidate_report["allocation-candidate-report Report allocation candidates and refusal reasons"]
    allocation_workload_profiles["allocation-workload-profiles Profile cold compiler check, parser/checker work, repeated incremental work and VM workloads"]
    allocation_local_record_admission["allocation-local-record-admission Admit a fixed, known record shape with scalar fields and fully understood local uses"]
    allocation_local_record_scalars["allocation-local-record-scalars Replace local record allocation with scalar operations"]
    allocation_joins_and_loops["allocation-joins-and-loops Extend allocation identities and field values across joins, then loops"]
    escape_summary_inference["escape-summary-inference Infer conservative call summaries"]
    escape_summary_identities["escape-summary-identities Tie summaries to function-body/dependency identities"]
    escape_parameter_retention["escape-parameter-retention Infer, in the checker, whether each function can retain each parameter"]
    allocation_exact_integers["allocation-exact-integers Preserve exact signed/unsigned integers in typed registers through arithmetic and understood calls"]
  end
  subgraph phase_scoped_storage_task_track["scoped-storage-task-track Capture scheduled tasks, then give them data stacks"]
    native_scheduled_task_capture["native-scheduled-task-capture Capture and restore scheduled tasks in native Core snapshots"]
    scoped_storage_task_stacks["scoped-storage-task-stacks Task data stacks"]
  end
  subgraph phase_scoped_storage_task_stack_snapshots["scoped-storage-task-stack-snapshots Capture task data stacks in snapshots"]
    scoped_storage_task_stack_capture["scoped-storage-task-stack-capture Capture and restore task data stacks with their task"]
  end
  subgraph phase_scoped_storage_task_stack_placement["scoped-storage-task-stack-placement Place a first value kind on task data stacks"]
    scoped_storage_task_stack_first_kind["scoped-storage-task-stack-first-kind Place block-scoped objects that frame slots cannot hold on a task data stack"]
  end
  subgraph phase_escape_object_materialization["escape-object-materialization Materialize virtual objects at observable boundaries"]
    escape_virtual_objects["escape-virtual-objects Represent virtual objects by identity, shape and field values"]
    escape_guarded_exit_ready["escape-guarded-exit-ready Confirm a guarded native exit runs in a real workload"]
    escape_recovery_recipes["escape-recovery-recipes Add recovery recipes for virtual objects and unboxed values"]
    escape_suspension_materialization["escape-suspension-materialization Materialize before suspension/checkpoint/debugger inspection whenever those interfaces require concrete objects"]
  end
  subgraph phase_escape_scoped_storage["escape-scoped-storage Implement scoped storage and validate placement"]
    scoped_storage_frame_objects["scoped-storage-frame-objects Frame-resident objects"]
    scoped_storage_regions["scoped-storage-regions Ownership regions allocate"]
    scoped_storage_nested_inline["scoped-storage-nested-inline Nested data inline for typed data"]
    scoped_storage_stack_assignment["scoped-storage-stack-assignment Stack assignment like register allocation"]
    scoped_storage_growable_top["scoped-storage-growable-top One growable value on top, checked at run time"]
    scoped_storage_destination_results["scoped-storage-destination-results Results built at their destination"]
    scoped_storage_comparison["scoped-storage-comparison Compare scoped and collected execution"]
  end
  subgraph phase_allocation_owned_reuse["allocation-owned-reuse Reuse storage with proven unique ownership"]
    allocation_construction_reuse["allocation-construction-reuse Reuse construction storage under unique ownership"]
    allocation_operator_reuse["allocation-operator-reuse Reuse owned operands in operators and compound assignment"]
    allocation_struct_in_place["allocation-struct-in-place Verify consumed structs update in place"]
    allocation_functional_updates["allocation-functional-updates Measure recursive functional updates against in-place versions"]
  end
  subgraph phase_allocation_jit_destinations["allocation-jit-destinations Specialize result destinations in the JIT"]
    allocation_jit_destinations["allocation-jit-destinations Specialize result destinations in the JIT"]
  end
  spec_graph_stage[["spec graph-stage"]]
  spec_compiled_tiers[["spec compiled-tiers"]]
  allocation_pinned_baseline --> allocation_baseline_metrics
  allocation_baseline_metrics --> allocation_site_attribution
  allocation_site_attribution --> allocation_candidate_report
  allocation_pinned_baseline --> allocation_workload_profiles
  allocation_candidate_report --> allocation_local_record_admission
  allocation_workload_profiles --> allocation_local_record_admission
  allocation_local_record_admission --> allocation_local_record_scalars
  allocation_local_record_scalars --> allocation_joins_and_loops
  allocation_candidate_report --> escape_summary_inference
  allocation_workload_profiles --> escape_summary_inference
  escape_summary_inference --> escape_summary_identities
  escape_summary_inference --> escape_parameter_retention
  allocation_joins_and_loops --> allocation_exact_integers
  escape_summary_identities --> allocation_exact_integers
  escape_parameter_retention --> allocation_exact_integers
  allocation_exact_integers --> native_scheduled_task_capture
  native_scheduled_task_capture --> scoped_storage_task_stacks
  scoped_storage_task_stacks --> scoped_storage_task_stack_capture
  scoped_storage_task_stack_capture --> scoped_storage_task_stack_first_kind
  scoped_storage_task_stack_first_kind --> escape_virtual_objects
  escape_virtual_objects --> escape_guarded_exit_ready
  escape_guarded_exit_ready --> escape_recovery_recipes
  escape_virtual_objects --> escape_suspension_materialization
  escape_recovery_recipes --> scoped_storage_frame_objects
  escape_suspension_materialization --> scoped_storage_frame_objects
  escape_recovery_recipes --> scoped_storage_regions
  escape_suspension_materialization --> scoped_storage_regions
  escape_recovery_recipes --> scoped_storage_nested_inline
  escape_suspension_materialization --> scoped_storage_nested_inline
  scoped_storage_frame_objects --> scoped_storage_stack_assignment
  scoped_storage_regions --> scoped_storage_stack_assignment
  scoped_storage_nested_inline --> scoped_storage_stack_assignment
  scoped_storage_frame_objects --> scoped_storage_growable_top
  scoped_storage_regions --> scoped_storage_growable_top
  scoped_storage_nested_inline --> scoped_storage_growable_top
  scoped_storage_frame_objects --> scoped_storage_destination_results
  scoped_storage_regions --> scoped_storage_destination_results
  scoped_storage_nested_inline --> scoped_storage_destination_results
  scoped_storage_stack_assignment --> scoped_storage_comparison
  scoped_storage_growable_top --> scoped_storage_comparison
  scoped_storage_destination_results --> scoped_storage_comparison
  scoped_storage_comparison --> allocation_construction_reuse
  allocation_construction_reuse --> allocation_operator_reuse
  allocation_construction_reuse --> allocation_struct_in_place
  allocation_construction_reuse --> allocation_functional_updates
  allocation_operator_reuse --> allocation_jit_destinations
  allocation_struct_in_place --> allocation_jit_destinations
  allocation_functional_updates --> allocation_jit_destinations
  spec_graph_stage --> escape_guarded_exit_ready
  spec_compiled_tiers --> allocation_jit_destinations
```
<!-- /task-graph -->

## Tasks

The phases land in order because each stage builds on the analysis of the
one before it, and A0 picks the candidates every pass starts from.

- [ ] `allocation-measurement` Measure allocation causes and remove local records (**PHASE**)
  - [x] `allocation-pinned-baseline` Pin an integrated native-core runtime, compiler image, workload inputs, feature settings and source hashes
    - A checked-in baseline names the runtime, image, inputs, settings and source hashes, and control and candidate use the same core.
  - [ ] `allocation-diagnostic-paths` Measure allocation causes (**PARALLEL**)
    - [ ] `allocation-attribution` Keep and refine diagnostic attribution
      - [x] `allocation-baseline-metrics` Record baseline allocation metrics with NUPP_ALLOCATION_STATS=1
        - The baseline report gives allocations by kind, requested and rounded bytes, external capacity, reclamation, root and child visits and GC time, states the metrics' exclusions, and gives RSS from a separate uninstrumented run.
      - [x] `allocation-site-attribution` Add allocation-site attribution where kind counts cannot identify candidates
        - Diagnostic runs attribute allocations to source, function, body and operation, consistently across the interpreter and supported compiled tiers, without counting a failed fast path and its fallback twice.
      - [x] `allocation-candidate-report` Report allocation candidates and refusal reasons
        - The analysis report lists each candidate with an explicit refusal reason: unknown call, retained argument, publication, dynamic field, identity, cleanup, suspension, unsupported join or another named reason.
    - [x] `allocation-workload-profiles` Profile cold compiler check, parser/checker work, repeated incremental work and VM workloads
      - Profiles cover cold compiler check, parser and checker work, repeated incremental work, six VM workloads and a task/checkpoint workload, and name one real workload and one mechanism fixture for A1.
  - [ ] `allocation-local-and-summaries` Remove local records and build call summaries (**PARALLEL**)
    - [ ] `allocation-local-record` Remove a provably local record
      - [x] `allocation-local-record-admission` Admit a fixed, known record shape with scalar fields and fully understood local uses
        - The analysis admits a fixed record shape with scalar fields in one basic block, with no calls, suspension, identity observation, weak references, metatable behavior, foreign exposure, finalization or cleanup while live.
        - It tracks the allocation's definition and aliases through permitted moves and either proves every use or refuses the site with a reason; a register name alone is not an allocation identity.
      - [x] `allocation-local-record-scalars` Replace local record allocation with scalar operations
        - Field stores and loads become scalar definitions and uses, and the construction is deleted, using the existing scalar and register representations with no stack-object representation.
        - Initializer order, exceptions, checks, evaluation count and numeric semantics are unchanged, and refused sites behave as before.
        - The emitted image no longer contains the fixture's allocation, results and errors match in every tier, and the A1 workload passes the measurement gates.
      - [x] `allocation-joins-and-loops` Extend allocation identities and field values across joins, then loops
        - Admitted branch and loop cases allocate nothing, and a fresh object per iteration is never merged with another iteration's object.
    - [ ] `escape-call-summaries` Establish reusable retention and effect summaries
      - [x] `escape-summary-inference` Infer conservative call summaries
        - Summaries describe argument retention, returned aliases, field mutation, allocation, reentry, throwing and suspension, computed to a bounded fixpoint for recursion, with unresolved cases treated as escaping.
        - Returning a value escapes the callee, not necessarily the optimized caller; resolved callees and small allocation-removing inlining candidates come first, within code-size and compile-time limits.
        - Analysis and lowering read one effects description, and unknown effects include retention and exposure.
      - [ ] `escape-summary-uses` Apply summaries across bodies and modules (**PARALLEL**)
        - [x] `escape-summary-identities` Tie summaries to function-body/dependency identities
          - Hot replacement invalidates summaries that a new body breaks or forces a checked entry, and a test shows a direct call does not keep an old callee's nonretention proof.
        - [x] `escape-parameter-retention` Infer, in the checker, whether each function can retain each parameter
          - Module interfaces record whether each function can retain each parameter or its result, inferred without annotations, and the interpreter, AOT code and cross-module calls use the fact.
          - Hot replacement checks that a new body keeps the facts its callers rely on, with tests for aliases, mutation, recursion and unknown callbacks.
  - [x] `allocation-exact-integers` Preserve exact signed/unsigned integers in typed registers through arithmetic and understood calls
    - Values are boxed only where an observable generic value is needed, preserving overflow, rounding, shifts and signedness.
    - Immediate NaN-boxed numbers are counted apart from allocated exact-integer objects.
    - Roots and exact values are preserved at interpreter boundaries, and boxing stays before any boundary the current recipes cannot rebuild.
    - A measured workload shows fewer allocated boxes and helper calls, with tests beyond the exact-double range and across interpreter, JIT and AOT crossings.
- [x] `scoped-storage-task-track` Capture scheduled tasks, then give them data stacks (**PHASE**)
  - [x] `native-scheduled-task-capture` Capture and restore scheduled tasks in native Core snapshots
    - Door: one-way: adds task and scheduler state to the snapshot format, which a fresh process restores.
    - A task parked at a checkpoint inside a scheduler scope is captured with its scheduler state and restored in the same process and in a fresh one, and it resumes to the same result. Today the checkpoint operations reject `FLAG_TASK` at capture.
    - Capture follows the snapshot plan's [whole-game capture requirement](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#requirements), and a task that cannot be captured is refused with a reason rather than dropped.
  - [x] `scoped-storage-task-stacks` Task data stacks
    - Each task owns a small fixed number of data stacks beside its frame stack: reserved address space committed on touch, a bump pointer and a guard gap.
    - The guard gap is a page primitive in the bridge on every supported host, and a reservation that would cross it is refused with nothing written.
    - A frame saves its data marks at call and restores them at return. Stacks pop at scope exit, survive suspension, and pop to the scope's mark on cancellation and raises.
    - Managed references in them are traced through the stack's root range, and in-process runtime tests cover push, pop, guard refusal, raise, cancellation and suspension under GC stress.
    - A checkpoint that finds a non-empty data stack refuses the capture with a reason.
- [x] `scoped-storage-task-stack-snapshots` Capture task data stacks in snapshots (**PHASE**)
  - [x] `scoped-storage-task-stack-capture` Capture and restore task data stacks with their task
    - Door: one-way: adds each task's data stacks to the snapshot format, which a fresh process restores.
    - A parked task's data stacks are captured with their marks, managed roots and raw bytes, and frame references into them are rebased on restore, in the same process and in a fresh one, and the task resumes to the same result.
    - A stack that cannot be captured is refused with a reason rather than dropped, and the loader refuses bad bounds, overlapping marks and a reference outside a live reservation.
- [x] `scoped-storage-task-stack-placement` Place a first value kind on task data stacks (**PHASE**)
  - [x] `scoped-storage-task-stack-first-kind` Place block-scoped objects that frame slots cannot hold on a task data stack
    - Door: one-way: adds the user-visible `NUPP_TASK_STACKS` setting, which defaults on and is turned off with `0`; scripts and users will rely on its name.
    - Door: one-way: adds the shipped opcode ids `DataGet`, `DataPut` and `DataNew` as 244-246 and lowers `CORE_ONLY_FIRST` from 247 to 244; a published image and the pinned seed carry them, so they never move.
    - With `NUPP_TASK_STACKS` on, an object proven not to outlive its block, whose size frame slots cannot hold, is reserved on a task data stack and popped at block exit in the interpreter and in compiled code. Any other object stays where it lives today.
    - Differential runs with scoped storage on and off match under GC stress, suspension, cancellation and snapshot restore, and the emitted artifact shows the removed heap allocation.
- [ ] `escape-object-materialization` Materialize virtual objects at observable boundaries (**PHASE**)
  - [x] `escape-virtual-objects` Represent virtual objects by identity, shape and field values
    - Virtual objects with scalar fields and simple aliases are materialized once before publication, unknown or retaining calls, foreign exposure or any unsupported use, and every alias refers to that object.
    - Live managed values are rooted before materialization can allocate, partly built objects stay rooted across later allocations, and the graph is published only after initialization and barriers.
    - Nested cycles, weak or finalizable objects and identity-sensitive uses are refused.
    - The nonescaping path allocates zero objects and the escaping path allocates each object exactly once, under GC stress.
  - [ ] `escape-materialization-extensions` Add recovery and suspension materialization (**PARALLEL**)
    - [ ] `escape-recovery-at-exits` Recover virtual objects at guarded native exits
      - [ ] `escape-guarded-exit-ready` Confirm a guarded native exit runs in a real workload (**MANUAL**)
        - Depends on spec: `graph-stage`
        - `graph-function-compile` in the [graph stage plan](../compiler/graph-stage.md#tasks) is checked on core-dev, and a guarded exit in native Core returns to the interpreter's current body, resume point and live values in a workload that executes it.
      - [ ] `escape-recovery-recipes` Add recovery recipes for virtual objects and unboxed values
        - Each recipe is checked against the current body, resume point and live-value map, every exit is forced in tests, and an allocating recovery does not recursively deoptimize.
    - [x] `escape-suspension-materialization` Materialize before suspension/checkpoint/debugger inspection whenever those interfaces require concrete objects
      - Suspension, checkpoint and debugger inspection see concrete objects, and a guard failure keeps pre-operation state so fallback replays no side effect.
- [ ] `escape-scoped-storage` Implement scoped storage and validate placement (**PHASE**)
  - [ ] `scoped-storage-kinds` Add scoped storage kinds (**PARALLEL**)
    - [x] `scoped-storage-frame-objects` Frame-resident objects
      - An object proven not to outlive its function lives in its frame's object area, is freed by the return and is traced with the frame's root range.
      - No heap object points to it, frame stores need no barrier because the collector rescans frames before marking ends, and differential runs match with the feature on and off.
    - [ ] `scoped-storage-regions` Ownership regions allocate
      - Values created in a region scope are freed together when it closes, the ownership checker proves none escapes, and managed references in the region are traced while it is open.
      - Checkpoint, cancellation, raises, foreign borrows and cross-worker transfer have tested behavior for regions, and no object still registered with the collector is freed individually.
    - [ ] `scoped-storage-nested-inline` Nested data inline for typed data
      - A record may end in one growable tail, and a typed container stores an array of strings as one block of bytes plus offsets; dynamic tables keep pointers.
      - The work is that layout. Packing the compiler's catalog output into one buffer is not it: a one-worker cold self-build measured no time or memory gain from it (nupp-lang/nupp#224).
  - [ ] `scoped-storage-placement` Place values in scoped storage (**PARALLEL**)
    - [ ] `scoped-storage-stack-assignment` Stack assignment like register allocation
      - Within a function and its inlined callees, values live at the same time get distinct data stacks and values live one after another share one, using the owned backend's linear scan; values go to the heap when stacks run out.
    - [ ] `scoped-storage-growable-top` One growable value on top, checked at run time
      - Growing a value whose end is its stack's top bumps the pointer and moves nothing; otherwise it moves to the heap, and string building and loop-built arrays use this path.
    - [ ] `scoped-storage-destination-results` Results built at their destination
      - The calling convention carries a hidden destination (caller frame, task data stack or heap), unknown callers, C and `any` call sites pass the heap, and a callee that retains its result ignores the destination.
      - Escape analysis picks the destination per call site.
  - [ ] `scoped-storage-comparison` Compare scoped and collected execution
    - Tracing skips scoped storage holding no managed references, and a GC stress run across every storage kind finds no dangling or missed reference.
    - On the selected phase, scoped storage reduces allocations and tracing and whole-process time under the gates, without excessive retained memory, including incremental edits and cache reuse.
- [ ] `allocation-owned-reuse` Reuse storage with proven unique ownership (**PHASE**)
  - [x] `allocation-construction-reuse` Reuse construction storage under unique ownership
    - A construction reuses the consumed value's storage when it is uniquely owned (`takes`, or a local owner with no live alias), its layout fits, and it has no weak references, finalizers, identity keys or cleanups.
    - Every needed field of the old value is read before the first new field is written, with temporaries where needed, and the site is refused when that order cannot be kept.
    - The graph transformation serves the interpreter, JIT and AOT; no free and allocate pair reaches the collector and new fields use the ordinary store barrier.
    - Refused cases name their reason (aliasing, identity use, layout, field order), and results and errors match the non-reusing build in every tier.
  - [ ] `allocation-reuse-consumers` Evaluate independent reuse consumers (**PARALLEL**)
    - [x] `allocation-operator-reuse` Reuse owned operands in operators and compound assignment
      - `a = a | b` on a uniquely owned set dead after the operation updates `a` in place ([Set plan](../../done/language/nupp-set.md#design) decision 7), compound assignment does the same, and a loop growing a set or map this way allocates nothing per step.
    - [x] `allocation-struct-in-place` Verify consumed structs update in place
      - A test shows a struct whose source is consumed is updated in place by move semantics, with no new allocation.
    - [ ] `allocation-functional-updates` Measure recursive functional updates against in-place versions
      - Tree insert and delete and list map over an owned list allocate nothing new per rebuilt object, measured against the same algorithms written to mutate in place.
- [ ] `allocation-jit-destinations` Specialize result destinations in the JIT (**PHASE**)
  - Depends on spec: `compiled-tiers`
  - The JIT specializes a call site's result destination only where the site is hot, and differential runs with the specialization on and off match under GC stress.
