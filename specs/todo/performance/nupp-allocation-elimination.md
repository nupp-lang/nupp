---
repo: nupp
category: Performance
---

# Allocation elimination in the Nupp runtime

## Design

> Current direction: this document retains allocation and recovery contracts, but its VM-in-Nupp migration stages, Rust/CLIF implementation locations, and register-form lowering account are historical. Apply surviving work to the shared semantic graph and Nupp core after establishing a current measured baseline; the native runtime rewrite owns execution and delivery.

Status: proposed, 2026-10-25; A6 redesigned 2026-10-27 from Goose's memory
model ([native runtime](../runtime/nupp-native-runtime/nupp-native-runtime.md#design) Decision 19). No
allocation-elimination implementation or performance acceptance is claimed by
this plan.

Reduce allocation before improving collection: temporary computation should
keep values in registers or frame slots, bounded-lifetime storage should be
reclaimed by its owner, and the collector should handle the remaining dynamic
lifetimes. Whether GC becomes rare is a workload result, measured in bytes,
objects, tracing work and time, not a language-wide promise.

For example, a local fixed-shape record constructed only to read its scalar
fields should disappear entirely. If a later stage proves that only one branch
publishes that record, allocate it on that branch; do not allocate it on every
execution merely because one path escapes.

### Implementation basis

Start with the shared graph and the accepted native runtime. The
[checked ownership analysis](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/check/ownership.nupp)
supplies constraints for lifetimes and writes. The
[Nupp collector](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/vm/collector.nupp)
and the existing allocation counters supply a baseline for retained
memory and collection work. Use the current graph, emitted image and
runtime evidence to determine whether an allocation disappeared.

This spec owns allocation elimination, partial escape analysis and
recoverable materialization. A bounded scalar-replacement pass can
ship before speculative recovery. Pin the compiler, runtime, workload
and relevant settings before comparing timings.

### Architecture decisions

1. **Separate runtime storage from guest objects.** The Nupp runtime's stacks,
   gray queue and metadata follow the migration's explicit page/arena/pool
   ownership. They must not acquire a recursively managed heap just because
   their implementation is Nupp. Guest records, closures and strings are a
   separate allocation problem. A compiler written in Nupp still creates guest
   objects when run through the VM unless a transformation removes them.
2. **Eliminate before relocating.** Prefer scalar replacement and keeping
   values unboxed; then conditional materialization; then frame/region storage
   for objects that genuinely need storage. Stack allocation alone still pays
   construction and field-access costs.
3. **Keep semantic analysis in Nupp.** Keep object identity, field uses,
   escape, effects and recovery descriptions in the Nupp graph before
   lowering. The machine IR of the [owned backend](../compiler/single-ir-cfg/nupp-owned-backend.md#design), and
   CLIF if Cranelift stays, are CPU representations, not the guest
   optimization database. Add no second semantic IR or permanent semantic Rust
   service.
4. **Preserve the collector contract.** Changing where an object lives must
   not silently change tagged-pointer, barrier, root, identity, weak-reference
   or persistence behavior. Do not pass an arena address as an ordinary
   managed value unless every relevant consumer supports that representation.
5. **Fail closed.** An unsupported use, unresolved alias or unknown helper
   effect retains the original allocation. Feedback prioritizes candidates;
   static proof or a checked guard establishes correctness.
6. **Do not turn the port into an optimizer rewrite.** Deliver bounded passes
   with real candidates and existing execution fallbacks. No universal SSA
   conversion, general region inference or collector replacement is a
   prerequisite for the first allocation removed.

7. **Fall back, never reject; guarantee on request.** A value whose lifetime
   cannot be proven goes to the collected heap, so no program is rejected to
   stay fast. Where the owner wants Goose's certainty, an annotation on a region
   of code turns every fallback into a compile error, as `@nosuspend` does for
   suspension. The checker can also report every fallback with its reason, in
   the spirit of `nupp bc --check`.

### Recovery and partial escape contracts

These are proposed recovery contracts for derived native tiers. They
preserve logical interpreter state at speculative exits without
binding the implementation to a previous JIT or machine ABI.

**Exit placement.** An exit sits only at a guarded operation and resumes the
interpreter at that operation's own position. The guard decides before any
effect of its operation: no store, barrier, call or allocation happens first.
Resuming at the same position therefore repeats nothing, and no exit is ever
placed after an effect.

**Recipes by slot class.** At an exit, every value live into the operation is
written back to the logical frame by its class: a generic value as is, an
integer, float or vector value into its typed slot. State the interpreter
already owns (the closure, varargs, registered cleanups and protected calls)
needs no recipe. Inferred: the core frame's typed slot classes follow the
native runtime plan's handler contract; the frame code on `core-dev` does not
expose them yet.

**Computing recipes root first.** A recipe that computes a value (boxing an
unboxed float with NaN canonicalized, allocating an exact integer, or
materializing a virtual object) may allocate. Before it runs, every live
reference is visible to the collector, and each materialized result stays
rooted across later allocations. Allocation order alone does not establish
this. Each new unboxed or virtual representation adds its recipe before any
optimized path may hold a value in that form.

**Materialization keeps identity.** Materializing allocates the object, fills
its fields, and makes every alias refer to that one object. Objects are
materialized in an order that keeps each reachable; nested objects and cycles
are refused until an explicit identity map and rooting order exist (A4).

**Inlined bodies recover every logical frame.** When one compiled activation
stands for several logical frames, an exit inside an inlined body rebuilds each
frame the interpreter would have had: function, position, closure and
per-slot recipe, innermost to outermost. Until cleanups registered by an
inlined callee can be recovered, a callee with `defer`, a protected call or a
suspension point is not inlined.

**Conditional escape allocates only where it escapes.** A temporary record
used only through its fields stays individual values. If a rare branch
publishes it, it is allocated and filled on that branch; an escape on one path
never forces allocation on every path. Virtual objects are tracked across
branches and loop merges, and are materialized before observable escape,
foreign exposure, an unsupported operation, or recovery that needs a real
object. Checkpoints, weak references, identity observations, cleanup and
suspension keep their specified behavior. Static escape proofs need no
speculative recovery; recovery recipes are added only when a speculative path
needs them. Stack storage is a fallback for addressable temporaries; scalar
replacement removes the object altogether.

Acceptance for these contracts is A4's: a nonescaping temporary has zero heap
allocations, a conditionally escaping one allocates only on the escaping path,
and both paths, aliases, joins, loop-carried values and forced recovery are
tested under GC stress.

### A0: Establish allocation provenance

- [ ] Pin an integrated native-core runtime, compiler image, workload inputs,
      feature settings and source hashes. Keep the same core in control and
      candidate; allocation work must not inherit unrelated port speedups.
- [ ] Use `allocation-metrics` with `NUPP_ALLOCATION_STATS=1` for diagnostic
      runs. Record allocations by kind, requested and rounded bytes, external
      capacity, reclamation, root/child visits and GC time. Explicitly account
      for the metrics' exclusions: frames, JIT data, intern keys, shapes, host
      allocations and diagnostic storage. Measure whole-process RSS separately.
- [ ] Add diagnostic allocation-site attribution if the existing kind counts
      cannot identify candidates: source/function/body/operation identity,
      mapped consistently across the interpreter and supported compiled tiers. Do not count a
      failed fast path and its allocating fallback twice.
- [ ] Produce an analysis report with each candidate's refusal reason:
      unknown call, retained argument, publication, dynamic field, identity,
      cleanup, suspension, unsupported join, or other explicit reason.
- [ ] Profile cold compiler check, parser/checker work, repeated incremental
      work, six VM workloads and a task/checkpoint workload. Select one real
      workload and one mechanism fixture for A1 before editing the optimizer.

Acceptance: a reproducible baseline and an allocation site with a plausible,
statically supported elimination path. If the dominant bytes belong to
long-lived syntax/type graphs, report that and evaluate A6 instead of claiming
local escape analysis will remove them. Kind counts alone do not prove escape.

### A1: Remove a provably local record

Implement the first pass in Nupp before register allocation/image emission
where feasible, using checked construction/field facts and the existing block
representation. Preserve source identities for diagnostics and verification.
Do not infer object operations by matching emitted CLIF strings.

- [ ] Admit a fixed, known record shape with scalar fields and fully understood
      local uses. Initially require a single basic block and no calls,
      suspension, identity observation, weak references, metatable behavior,
      foreign exposure, finalization or cleanup obligations while it is live.
- [ ] Track the allocation's definition and aliases through permitted moves;
      either prove every use or refuse the site. A mutable register name alone
      is not an allocation identity.
- [ ] Replace field stores/loads with scalar definitions/uses and delete the
      construction when no observable object use remains. Preserve initializer
      order, exceptions, checks, evaluation count and numeric semantics.
- [ ] Use the existing scalar/register representations; do not add a
      stack-object runtime representation for this first pass.
- [ ] Run the transformed image on the native core and any affected compiled tier. Confirm that
      the emitted image itself no longer contains the candidate allocation,
      rather than relying on native code generation to remove it.

Acceptance: zero allocations at the fixture's admitted site, identical results
and errors in every execution tier, refusals leave behavior unchanged, and a
measured improvement on the chosen real workload under the gates below.
Removing an allocation that never executes is not acceptance evidence.

### A2: Extend proven lifetimes across control flow and calls

- [ ] Extend allocation identities and field values across joins, then loops.
      A fresh object on each iteration remains fresh: never merge distinct
      identities merely because the allocation instruction is the same.
- [ ] Add conservative call summaries for argument retention, returned aliases,
      field mutation, allocation, reentry, throwing and suspension. Compute
      recursive summaries to a bounded fixpoint; unresolved cases escape.
- [ ] Treat returning a value as escape from that callee, not necessarily from
      the whole optimized caller. Start with resolved callees and small,
      allocation-removing inlining candidates, with code-size and compile-time
      limits.
- [ ] Tie summaries to function-body/dependency identities. Hot replacement
      must invalidate assumptions or force an appropriate checked entry; a
      direct call cannot silently rely on an old callee's nonretention proof.
- [ ] Infer, in the checker, whether each function can retain each parameter
      or its result, without annotations, and store the fact in module
      interfaces. The interpreter, AOT code and calls across modules then use
      it, not only inlined JIT code. Non-retaining callbacks such as sort
      comparators and iterator bodies become frame-allocation candidates. Hot
      replacement checks that a new body keeps the facts its callers rely on.
- [ ] Reuse one effects description for analysis and lowering. Unknown effects
      include retention/exposure until proved otherwise; the current coarse
      allocation/mutation/throw/reentry flags alone do not describe escape.

Acceptance: allocation-free admitted branch/loop/call cases and differential
tests for aliases, mutation, recursion, unknown callbacks and patched callees.
Do not add general inlining solely to make this milestone appear complete.

### A3: Keep scalar values unboxed longer

Use allocation provenance to decide whether this runs alongside A1 or after
A2. Target actual allocated boxes, not the number of boxing opcodes.

- [ ] Preserve exact signed/unsigned integers in typed registers through
      arithmetic and understood calls. Box only where an observable generic
      value is required; preserve overflow, rounding, shifts and signedness.
- [ ] Distinguish immediate NaN-boxed numbers from allocated exact-integer
      objects. The current `IBox` fast path can already avoid allocation for
      exactly representable values; deleting that opcode is not automatically
      a heap-allocation win.
- [ ] Preserve roots and exact values at interpreter boundaries. Initially
      retain boxing before any boundary the current recovery recipes cannot
      reconstruct; extend recipes only through A4's protocol.

Acceptance: fewer allocated boxes and helper calls on a measured workload,
with edge-value tests beyond the exact-double integer range and correct
interpreter/JIT/AOT crossings. No numeric semantics relaxation.

### A4: Materialize only where an object becomes observable

Build on the [recovery contract](#recovery-and-partial-escape-contracts) above. Static
conditional materialization need not wait for speculative deoptimization, but
both must share the same object-identity and construction rules.

- [ ] Represent virtual objects by identity, shape and field values. Insert
      materialization before publication, unknown/retaining calls, foreign
      exposure or any unsupported observable use.
- [ ] Support scalar fields and simple aliases first. Every alias must refer
      to the same materialized object; allocate once, not once per alias.
- [ ] Root all live managed values before any materialization can allocate.
      Root partially built objects across subsequent allocations; publish the
      completed graph only after required initialization and barriers.
- [ ] Add recovery recipes for virtual objects and unboxed values. Check each
      recipe against the current body, resume point and live-value map.
- [ ] Materialize before suspension/checkpoint/debugger inspection whenever
      those interfaces require concrete objects. Preserve pre-operation state
      on guard failure so fallback cannot replay side effects.
- [ ] Initially refuse nested cycles, weak/finalizable objects and unsupported
      identity-sensitive uses. Admit them only with explicit identity maps,
      initialization/rooting order and dedicated tests.

Acceptance: the nonescaping path allocates zero objects; the escaping path
allocates the required objects exactly once. Force every exit, allocation
failure path supported by the runtime, GC stress, suspension and restoration.
An allocating recovery path must not accidentally recursively deoptimize.

### A4b: Reuse storage consumed through `takes`

Perceus (Reinking, Xie, de Moura and Leijen, MSR-TR-2020-42) reuses an object's
memory in place when its reference count is one at its last use; Koka's purely
functional tree insertion runs within 10% of C++'s mutating `std::map` that way.
Nupp needs no counts: a value passed as `takes` is uniquely owned, which the
checker already proves. When a function consumes such a value and builds a new
value of the same layout, the compiler builds the new one in the old storage.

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

- [ ] Admit a construction when the consumed value is uniquely owned (`takes`,
      or a local owner with no live alias), has the same layout or a layout the
      new value fits, and has no observable identity use after the
      construction begins: no weak references, finalizers, identity keys or
      cleanup obligations of its own.
- [ ] Order the reads: every field of the old value the construction needs is
      read before the first field of the new value is written, keeping
      temporaries where a field feeds a later one. Refuse when the order
      cannot be established.
- [ ] Reuse is a graph transformation, so the interpreter, JIT and AOT all get
      it. The reused object keeps its allocation; no free and allocate pair
      reaches the collector, and the write barrier rules for the new fields
      are the ordinary store rules.
- [ ] Operators that build a new value from an owned operand of the same kind
      reuse it too: `a = a | b` on a uniquely owned set that is dead after the
      operation updates `a` in place ([Set plan](../language/nupp-set.md#design) decision 7), and
      the same holds for compound assignment. Loops that grow a set, map or
      other accumulator through such operators then allocate nothing.
- [ ] Structs need no new machinery: a struct whose source is consumed is
      already updated in place by move semantics (Decision 14 of the native
      runtime plan); verify the lowering does so.
- [ ] Recursive functional updates (tree insert and delete, list map over an
      owned list) are the acceptance workloads, compared with the same
      algorithm written to mutate in place.

Acceptance: the admitted cases allocate nothing new per rebuilt object, results
and errors match the non-reusing build in every tier, and refused cases name
their reason (aliasing, identity use, layout, field order).

Freeing memory at last use instead of scope exit was considered and not
adopted: scoped storage frees in bulk at scope exit (A6), heap values are the
collector's, and a large dead value in a long scope is handled by an explicit
`do ... end` block.

### A5: Extend to other object kinds when measurements justify it

Consider closure environments with known nonretaining callees, iterator state,
storage views and small fixed-size arrays individually. Each needs its own
observable-use and lifetime rules; successful record elimination is not proof
for a mutable table or closure cell. String interning, object identity and
mutable captures require explicit treatment.

Acceptance per kind: a real measured allocation source disappears, all aliases
and observations remain correct, and metadata/compile-time costs remain within
the budget. Keep unproven kinds on the existing heap.

### A6: Scoped storage from proven lifetimes

Goose ([spec](https://aardappel.github.io/goose/docs/goose_spec.html)) keeps all
dynamic data on compiler-assigned bump stacks, with no heap. Nupp adopts the
parts that fit a dynamic language with a collector, per Decision 7: proven
lifetimes use scoped storage, everything else uses the heap. Goose keeps call
frames on the native stack; Nupp's frames are already in arenas, which is what
lets scoped data survive suspension here.

Storage:

- [ ] **Task data stacks.** Each task owns a small fixed number of data stacks
      beside its frame stack: reserved address space committed on touch, a bump
      pointer and a guard gap. They are popped at scope exit, survive
      suspension, and are captured by snapshots with their task. Cancellation
      and raises pop them to the scope's mark.
- [ ] **Frame-resident objects.** An object proven not to outlive its function
      lives in its frame's object area, is freed by the return, and is traced as
      part of the frame's root range. Nothing on the heap may point to it, which
      the escape proof establishes. The collector rescans frames before marking
      ends, so frame stores need no barrier.
- [ ] **Ownership regions allocate.** A region scope becomes an arena: values
      created in it are freed together when it closes, and the existing
      ownership checker proves nothing escapes. This is the explicit way to say
      "I know this lifetime", for per-tick game data, per-request work and
      compiler phases.

Placement:

- [ ] **Stack assignment like register allocation.** Within a function and its
      inlined callees, values live at the same time get distinct data stacks and
      values live one after another share one, using the backend's linear scan.
      Goose does this over the whole program; Nupp's modules, hot reload and JIT
      rule that out. When stacks run out, values go to the heap.
- [ ] **One growable value on top, checked at run time.** Growing a value whose
      end equals its stack's top is a pointer bump, and nothing moves. Otherwise
      it copies or moves to the heap. This covers string building and arrays
      built in a loop without Goose's whole-program proof.
- [ ] **Results built at their destination.** The Nupp calling convention
      carries a hidden destination: the caller's frame, a task data stack or the
      heap. A function builds its result there; source code does not change.
      Unknown callers, C and `any` call sites pass the heap. A callee that
      retains its result ignores the destination, per A2's facts. Escape
      analysis picks the destination per call site, and the JIT per hot path.
      Goose specializes each function per destination; Nupp passes it as one
      argument and specializes only hot sites.

Layout:

- [ ] **Nested data inline for typed data.** A record may end in one growable
      tail, building on the core's record tails. A typed container stores an array of
      strings as one block of bytes plus offsets. Dynamic tables keep pointers.

Not adopted: Goose's rule that no growable local may be in scope across a call
into a recursive cycle. Nupp's analysis declines there and uses the heap.

Correctness:

- [ ] GC references inside scoped storage are traced through their frame or
      task data stack's root range; storage holding no managed references is
      skipped. Checkpoint, cancellation, raises, foreign borrows and cross-worker
      transfer have explicit ownership behavior for each storage kind. Never
      individually free an object still registered with the collector.
- [ ] Differential runs compare each program with scoped storage on and off,
      across the interpreter and supported compiled tiers, under GC stress, suspension, cancellation
      and snapshot restore.

Acceptance: the selected phase demonstrably reduces allocations/tracing and
whole-process time without dangling references or excessive retained memory.
Measure incremental edits and cache reuse as well as one-shot compilation.
Do not convert all compiler graphs to regions before this proof succeeds.

### A7: Reassess the collector after avoiding allocations

Porting the existing collector under N05 and changing its algorithm are
separate changes. After accepted allocation transformations, measure survival
rates, old-to-young edges, root/child scanning, sweep cost and pause latency.
Consider a nursery or other collector changes only if the remaining cost
justifies them. A nursery makes remaining short-lived allocations cheaper;
it does not eliminate them. A moving policy requires its own audit of raw
pointers, pinning, FFI, generated offsets and persistence.

Acceptance: a separately specified collector candidate beats the integrated
allocation-reduced baseline under the same runtime contracts and workload
gates. If collection is no longer material, stop here.

### Correctness and performance gates

Every implementation uses an isolated worktree from the then-current migration
integration revision. Preserve other lanes' edits. Keep baseline, candidate,
images, inputs, target and flags identifiable; serialize performance runs.

Correctness gates, in order:

1. Analysis and malformed-proof refusal tests, followed by emitted-artifact
   checks for removed allocations, preserved checks and materialization sites.
2. Differential execution with the pass off and on in the interpreter and supported compiled tiers;
   compare results, error timing/order, mutation and identity observations.
3. GC stress/interleave/oracle/quarantine, roots and barriers, stack growth,
   fallback/deopt, cancellation, cleanup, tasks, hot replacement and
   snapshot/restore as each admitted feature reaches them. Preserve scheduler
   budgets and required polling when allocations/safepoints disappear. Audit
   the contract for observability of memory exhaustion and allocation limits.
4. Focused compiler/runtime suites, then the broad runtime coverage and
   bootstrap/fixpoint required when changing compiler sources. Execute on the
   migration's supported targets before deleting the old implementation.

Measurement gates:

- Use existing `nupp bench --against` with identical inputs and explicit
  workload selection. Check its current help/schema before recording commands;
  do not mix its interval/round protocol with the historical experiment's
  bootstrap/best-of-three figures. Use a pilot to choose independent paired
  forks and report uncertainty.
- Separate instrumented allocation diagnostics from uninstrumented timing and
  RSS. Record objects, requested/rounded bytes, external payload memory,
  region/frame retention, collector work, compilation cost, code and recovery
  metadata size, cold/warm latency and checksum results.
- Default adoption gate: the selected allocation-heavy real workload has a
  candidate/baseline time interval wholly below 0.98; representative workloads
  remain within a 1.02 upper bound. Peak RSS must remain within 2% unless a
  different memory ceiling was justified and fixed before measurement.
  Inconclusive results do not pass. Report cold compilation separately and
  keep it within the noninferiority gate; a JIT-only pass must repay added
  compilation cost within the measured use case, not hypothetical future runs.
- Require deterministic allocation reduction at the intended site as well as
  time improvement. Report total bytes, not only object counts: eliminating
  many tiny wrappers may leave most heap traffic intact.
- Reject or keep disabled a candidate that reduces allocations but regresses
  end-to-end time, increases unacceptable retention, or cannot preserve the
  required runtime observations. Do not broaden the pass to compensate for a
  failed first gate without new evidence.

### Delivery and first implementation

The first deliverable is A0's attributed baseline and A1's local-record pass,
written in Nupp, with one real workload, a negative-case matrix and one
reproducible acceptance report. It must not depend on porting the whole JIT,
building a nursery, adding virtual-object recovery, or adopting a universal SSA
IR. If no worthwhile A1 candidate exists, retain the report and choose the next
measured source of allocation rather than inventing one.

Record each accepted gate's source/artifact hashes, platform, test scope,
paired results and remaining exclusions under `evidence/`. Link evidence here
and to the owning migration/JIT gate. Delete superseded pass implementations
and migration scaffolding only after equivalent validation, preserving the
unoptimized execution path as a differential control while it remains useful.

Completion means the admitted temporary computations allocate nothing, selected
phase-local storage has proven reclamation, and the remaining heap is handled
correctly and efficiently. It does not mean no GC, no allocations, or a fixed
percentage of eliminated allocations across every Nupp program.

## Tasks

- [ ] `plan-330e13137891a2a1e9` Pin an integrated native-core runtime, compiler image, workload inputs, feature settings and source hashes
  - Pin an integrated native-core runtime, compiler image, workload inputs, feature settings and source hashes. Keep the same core in control and candidate; allocation work must not inherit unrelated port speedups.
- [ ] `allocation-diagnostic-paths` Measure allocation causes (**PARALLEL**)
  - [ ] `allocation-attribution` Keep and refine diagnostic attribution
    - [ ] `plan-96d4d6b7b65e283d7a` Use allocation-metrics with NUPP_ALLOCATION_STATS=1 for diagnostic
      - Use allocation-metrics with NUPP_ALLOCATION_STATS=1 for diagnostic
    - [ ] `plan-499e699b620f4bc96a` Add diagnostic allocation-site attribution if the existing kind counts
      - Add diagnostic allocation-site attribution if the existing kind counts cannot identify candidates: source/function/body/operation identity, mapped consistently across the interpreter and supported compiled tiers. Do not count a failed fast path and its allocating fallback twice.
    - [ ] `plan-1ff10a0004fdc79e30` Report allocation candidates and refusal reasons
      - Produce an analysis report with each candidate's refusal reason: unknown call, retained argument, publication, dynamic field, identity, cleanup, suspension, unsupported join, or other explicit reason.
  - [ ] `plan-882be8967dd982d8f4` Profile cold compiler check, parser/checker work, repeated incremental
    - Profile cold compiler check, parser/checker work, repeated incremental work, six VM workloads and a task/checkpoint workload. Select one real workload and one mechanism fixture for A1 before editing the optimizer.
- [ ] `allocation-core-tracks` Advance independent allocation improvements (**PARALLEL**)
  - [ ] `allocation-scalar-and-escape` Eliminate local allocations and derive escape facts
    - [ ] `plan-36754f5cd5b6bd0b85` Admit a fixed, known record shape with scalar fields and fully understood local uses
      - Admit a fixed, known record shape with scalar fields and fully understood local uses. Initially require a single basic block and no calls, suspension, identity observation, weak references, metatable behavior, foreign exposure, finalization or cleanup obligations while it is live.
    - [ ] `plan-8a4aeebc6a7ee53fb4` Track the allocation's definition and aliases through permitted moves; either prove every use or refuse the site
      - Track the allocation's definition and aliases through permitted moves; either prove every use or refuse the site. A mutable register name alone is not an allocation identity.
    - [ ] `plan-07fe723a2d8dcb4262` Replace local record allocation with scalar operations
      - Replace field stores/loads with scalar definitions/uses and delete the construction when no observable object use remains. Preserve initializer order, exceptions, checks, evaluation count and numeric semantics.
    - [ ] `plan-5cec6487b082aa43c5` Use the existing scalar/register representations; do not add a stack-object runtime representation for this first pass
      - Use the existing scalar/register representations; do not add a stack-object runtime representation for this first pass.
    - [ ] `plan-8d37a4eee4d82eb1c9` Run the transformed image on the native core and any affected compiled tier
      - Run the transformed image on the native core and any affected compiled tier. Confirm that the emitted image itself no longer contains the candidate allocation, rather than relying on native code generation to remove it.
    - [ ] `escape-control-and-calls` Extend local and cross-call escape analysis (**PARALLEL**)
      - [ ] `plan-e7a73a911d3a462e71` Extend allocation identities and field values across joins, then loops
        - Extend allocation identities and field values across joins, then loops. A fresh object on each iteration remains fresh: never merge distinct identities merely because the allocation instruction is the same.
      - [ ] `escape-call-summaries` Establish reusable retention and effect summaries
        - [ ] `plan-320c810e15b10cb88c` Infer conservative call summaries
          - Add conservative call summaries for argument retention, returned aliases, field mutation, allocation, reentry, throwing and suspension. Compute recursive summaries to a bounded fixpoint; unresolved cases escape.
        - [ ] `plan-0e36473d0ba412395e` Treat returning a value as escape from that callee, not necessarily from the whole optimized caller
          - Treat returning a value as escape from that callee, not necessarily from the whole optimized caller. Start with resolved callees and small, allocation-removing inlining candidates, with code-size and compile-time limits.
        - [ ] `plan-89c5726561a6c5d4e2` Tie summaries to function-body/dependency identities
          - Tie summaries to function-body/dependency identities. Hot replacement must invalidate assumptions or force an appropriate checked entry; a direct call cannot silently rely on an old callee's nonretention proof.
        - [ ] `plan-8fa5ab477f932583c0` Infer, in the checker, whether each function can retain each parameter
          - Infer, in the checker, whether each function can retain each parameter or its result, without annotations, and store the fact in module interfaces. The interpreter, AOT code and calls across modules then use it, not only inlined JIT code. Non-retaining callbacks such as sort comparators and iterator bodies become frame-allocation candidates. Hot replacement checks that a new body keeps the facts its callers rely on.
        - [ ] `plan-5bace75401ae9945f8` Reuse one effects description for analysis and lowering
          - Reuse one effects description for analysis and lowering. Unknown effects include retention/exposure until proved otherwise; the current coarse allocation/mutation/throw/reentry flags alone do not describe escape.
    - [ ] `escape-recovery-and-storage` Extend recovery and scoped storage (**PARALLEL**)
      - [ ] `escape-object-materialization` Materialize virtual objects at observable boundaries
        - [ ] `plan-79a9d6cf1f03f492d8` Represent virtual objects by identity, shape and field values
          - Represent virtual objects by identity, shape and field values. Insert materialization before publication, unknown/retaining calls, foreign exposure or any unsupported observable use.
        - [ ] `plan-936d882707ab8d1dab` Support scalar fields and simple aliases first
          - Support scalar fields and simple aliases first. Every alias must refer to the same materialized object; allocate once, not once per alias.
        - [ ] `plan-e5eed6dc212f79f837` Root all live managed values before any materialization can allocate
          - Root all live managed values before any materialization can allocate. Root partially built objects across subsequent allocations; publish the completed graph only after required initialization and barriers.
        - [ ] `plan-64551feb838962ee65` Add recovery recipes for virtual objects and unboxed values
          - Add recovery recipes for virtual objects and unboxed values. Check each recipe against the current body, resume point and live-value map.
        - [ ] `plan-ed2c0606780dc5f8d6` Materialize before suspension/checkpoint/debugger inspection whenever those interfaces require concrete objects
          - Materialize before suspension/checkpoint/debugger inspection whenever those interfaces require concrete objects. Preserve pre-operation state on guard failure so fallback cannot replay side effects.
        - [ ] `plan-77ce15c64b4d0c991d` Initially refuse nested cycles, weak/finalizable objects and unsupported identity-sensitive uses
          - Initially refuse nested cycles, weak/finalizable objects and unsupported identity-sensitive uses. Admit them only with explicit identity maps, initialization/rooting order and dedicated tests.
      - [ ] `escape-scoped-storage` Implement scoped storage and validate placement
        - [ ] `plan-2042cb6671801e2681` Task data stacks. Each task owns a small fixed number of data stacks
          - Task data stacks. Each task owns a small fixed number of data stacks
        - [ ] `plan-205d551db6c89d8ee8` Frame-resident objects. An object proven not to outlive its function
          - Frame-resident objects. An object proven not to outlive its function
        - [ ] `plan-5afde5314d1470e7cf` Ownership regions allocate. A region scope becomes an arena: values
          - Ownership regions allocate. A region scope becomes an arena: values
        - [ ] `plan-36e5c02115390fdee4` Stack assignment like register allocation. Within a function and its
          - Stack assignment like register allocation. Within a function and its
        - [ ] `plan-7040ad3aa6377c999a` One growable value on top, checked at run time. Growing a value whose
          - One growable value on top, checked at run time. Growing a value whose
        - [ ] `plan-b4648061ec07b7f013` Results built at their destination. The Nupp calling convention
          - Results built at their destination. The Nupp calling convention
        - [ ] `plan-7f08630c5bf855f92c` Nested data inline for typed data. A record may end in one growable
          - Nested data inline for typed data. A record may end in one growable
        - [ ] `plan-97f0a548ed3e4201a6` Trace managed references in scoped storage
          - GC references inside scoped storage are traced through their frame or task data stack's root range; storage holding no managed references is skipped. Checkpoint, cancellation, raises, foreign borrows and cross-worker transfer have explicit ownership behavior for each storage kind. Never individually free an object still registered with the collector.
        - [ ] `plan-03e71eac6e1cff6960` Compare scoped and collected execution
          - Differential runs compare each program with scoped storage on and off, across the interpreter and supported compiled tiers, under GC stress, suspension, cancellation and snapshot restore.
  - [ ] `allocation-exact-scalars` Keep exact scalar values unboxed
    - [ ] `plan-71fe320820917e50b1` Preserve exact signed/unsigned integers in typed registers through arithmetic and understood calls
      - Preserve exact signed/unsigned integers in typed registers through arithmetic and understood calls. Box only where an observable generic value is required; preserve overflow, rounding, shifts and signedness.
    - [ ] `plan-a6797a6b9ab58bc002` Distinguish immediate NaN-boxed numbers from allocated exact-integer objects
      - Distinguish immediate NaN-boxed numbers from allocated exact-integer objects. The current `IBox` fast path can already avoid allocation for exactly representable values; deleting that opcode is not automatically a heap-allocation win.
    - [ ] `plan-40f12a372e6d960b20` Preserve roots and exact values at interpreter boundaries
      - Preserve roots and exact values at interpreter boundaries. Initially retain boxing before any boundary the current recovery recipes cannot reconstruct; extend recipes only through A4's protocol.
  - [ ] `allocation-owned-reuse` Reuse storage with proven unique ownership
    - [ ] `plan-6e72884d7d97fe57c0` Reuse construction storage under unique ownership
      - Admit a construction when the consumed value is uniquely owned (`takes`, or a local owner with no live alias), has the same layout or a layout the new value fits, and has no observable identity use after the construction begins: no weak references, finalizers, identity keys or cleanup obligations of its own.
    - [ ] `plan-5d5942ed44e7a6f0b1` Order the reads: every field of the old value the construction needs is
      - Order the reads: every field of the old value the construction needs is read before the first field of the new value is written, keeping temporaries where a field feeds a later one. Refuse when the order cannot be established.
    - [ ] `plan-fa59b62709758a600f` Share the reuse transformation in the graph across execution tiers
      - Share the reuse transformation in the graph across execution tiers. The reused object keeps its allocation; no free and allocate pair reaches the collector, and the write barrier rules for the new fields are the ordinary store rules.
    - [ ] `allocation-reuse-consumers` Evaluate independent reuse consumers (**PARALLEL**)
      - [ ] `plan-754c8d72f2f5a0977c` Operators that build a new value from an owned operand of the same kind
        - Operators that build a new value from an owned operand of the same kind reuse it too: `a = a | b` on a uniquely owned set that is dead after the operation updates `a` in place ([Set plan](../language/nupp-set.md#design) decision 7), and the same holds for compound assignment. Loops that grow a set, map or other accumulator through such operators then allocate nothing.
      - [ ] `plan-a381ac688b8323fbf4` Structs need no new machinery: a struct whose source is consumed is
        - Structs need no new machinery: a struct whose source is consumed is already updated in place by move semantics (Decision 14 of the native runtime plan); verify the lowering does so.
      - [ ] `plan-a4aec93ab8d71acec7` Recursive functional updates (tree insert and delete, list map over an
        - Recursive functional updates (tree insert and delete, list map over an owned list) are the acceptance workloads, compared with the same algorithm written to mutate in place.
