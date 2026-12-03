---
repo: nupp
category: Runtime
---

# Parallel access to game storage

## Design

Proposed on 2026-09-19 from Nupp `909b644dc296c6da0c11ea2aab3a3aa5f99d6852`.

### Outcome

Let game code lend disjoint mutable regions and shared immutable inputs to
native jobs, execute those jobs concurrently, and recover normal access after
joining. Jobs operate on the original storage. The owner stays alive and cannot
be reset, resized, freed, or structurally changed while a job may access it.

Tecs is the first integration consumer: independent systems or chunks update
component columns while structural ECS changes wait until the joined phase
boundary. The language/runtime owns memory and execution safety; Tecs owns
system dependencies, entity movement, phase policy, and command publication.

### Existing capability and the remaining boundary

- [Span splitting](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/src/nupp/mem/span.nupp) already supplies audited
  disjoint writable children. Arbitrary dynamic slices are not automatically
  proved disjoint.
- [Ownership analysis](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/src/nupp/compiler/check/ownership.nupp) tracks
  roots, loans, exact intervals, audited partitions, and loop-carried capabilities.
- [SoA storage](https://github.com/nupp-lang/nupp/blob/f99001f9867513170542b6291e493e68ab782cd1/src/nupp/mem/soa.nupp) already supplies typed row and
  column views; direct native CPU field access is implemented.
- [Workers](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/docs/learn/runtime/concurrency/workers.md) have bounded
  scheduling and structured lifetimes. They isolate Lua states, copy ordinary
  values, move supported owned buffers, and share immutable byte regions.
- [Heap transport](https://github.com/nupp-lang/nupp/blob/f99001f9867513170542b6291e493e68ab782cd1/src/nupp/mem/heap.nupp) moves one allocation's ownership;
  it does not lend several mutable parts concurrently.
- [Native worker ownership](https://github.com/nupp-lang/nupp/blob/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6/native/crates/host/src/workers.rs) supplies
  useful cancellation/shutdown mechanisms, but never enters another lane's VM.

The missing connection is a checked, joined lifetime for borrowed regions on
VM-free native jobs. This plan does not propose adding basic borrowing, SoA,
workers, or owned-buffer transfer again.

Source and regression inspection establishes that boundary. New execution,
race checking, and throughput measurements belong to the milestones below.
Refresh the baseline after current in-flight work lands.

### Odin comparison

[Odin's thread pool](https://pkg.odin-lang.org/core/thread/) accepts native task
procedures and raw user-data pointers. It can directly update shared storage;
its callers manage lifetime and synchronization. This plan supplies that access
pattern while retaining Nupp's checked loans and joined cleanup. Odin does not
provide the corresponding static disjoint-borrow contract.

### Relationship to other plans

- The earlier automatic multicore AOT plan is historical. Use one CPU budget across supported worker paths. Measure disjoint borrowed views on the current platform runtime.
- Broader native execution (abandoned; removed), especially NE-2,
  supplies effectful borrowed helper calls. Start with currently admitted native
  entries; do not make all native-language expansion a prerequisite.
- [Allocator policy](../standard-library/allocator.md#design) remains independent. Existing owners and
  preallocated scratch suffice for the first workloads. A borrowed job never
  takes over responsibility for freeing an arena interior pointer.
- [Everyday geometry](../standard-library/math-everyday-geometry/math-everyday-geometry.md#design) supplies reusable transform/culling
  operations. The first job corpus can use scalar field operations before that
  library lands.

### Public execution model

Use an ordinary library surface, provisionally `nupp.parallel`, for explicitly
shared native work. Keep the existing meaning of `nupp.workers` unchanged.
Public names/signatures must be settled with compilable examples in PG-1; the
following are semantic requirements, not claims of existing APIs.

The initial convenience operation partitions a supplied writable view, invokes
an exactly resolved native entry on each partition, and synchronously joins
before returning. Shared inputs and scalar uniforms are explicit arguments.

The second surface groups independent jobs in a structured scope. Submission
reserves the job's loans until completion is observed through join. Scope exit,
early return, cancellation, and error all join before releasing those loans.
Handles, returned borrows, and descriptors cannot escape the scope. Begin with
blocking joins; integration with a suspending host scheduler is separate work.
An unrelated caller region may be used while jobs run when disjointness is proved.

An ordinary call to a job function stays an ordinary serial call. Parallel
submission requires its complete reachable graph to be admitted as VM-free
native code. Check/build report the offending call if that is impossible; no
Lua worker copying or interpreted callback is silently substituted.

### Memory and effect contracts

#### Region authority

A job receives storage capabilities, not arbitrary table references. Track root
identity, byte/element extent, layout, access mode, and owner lifetime through
submission and completion. A span/SoA wrapper containing Lua bookkeeping is
unpacked on the owning thread; only native descriptors reach a job thread.

Multiple readers may overlap. A writer must be disjoint from every concurrent
reader or writer, including caller access. Check actual storage relationships,
not just different variable names, component names, or job IDs. Distinct SoA
columns and validated partitions supply proofs; unknown aliases stay conservative.
Nested pointer fields do not grant authority to their pointees automatically.

Dynamic chunk boundaries need an audited partition constructor that validates
range arithmetic once and creates sibling region witnesses. Reuse `splitAt`'s
provenance model. Do not upgrade arbitrary `nupp.region` bounds from unknown to
disjoint just because the scheduler intends to keep them apart. Handle empty
partitions, byte-size overflow, strides, slices with nonzero offsets, and SoA
field subsets explicitly. Initial support may use contiguous fields to avoid
unproved interleaved-stride claims.

Retain the backing owner from accepted submission until every touching job has
joined. The native descriptor may be stack-backed only while the enclosing
native call cannot return. An outstanding job cannot keep a pointer into a
temporary call frame. Cancellation requests do not end loans.

#### Job eligibility

Initial jobs are non-suspending, non-allocating native kernels over supplied
storage and bounded scratch. They have no managed captures, VM callbacks,
global mutable Lua state, Lua builders, or implicit resource destruction on a
foreign thread. Bind scalar constants and validated immutable native data.

Perform shape, bounds, alias, and capability preflight before starting the batch.
Initial bodies must establish that no catchable error path remains. Explicit
application failure can be represented as ordinary result/status data. A kernel
with a data-dependent raising path stays rejected until a defined native failure
ABI preserves that operation's semantics. `@unsafe` does not make a job eligible.

For a foreign call, require an admitted ABI, effect/lifetime bounds, and an
explicitly audited concurrency contract. Existing `@effects` does not describe
foreign thread safety. Initially reject unclassified foreign code instead of
inventing that fact from a missing `writes` flag.

Preallocated scratch belongs exclusively to a job or lane for its live extent.
Scratch accounting includes descriptors and results: no per-entity allocation,
and scheduler capacity is reusable after warmup. Setup allocation remains
observable; the plan does not call initialization allocation-free.

#### Completion, visibility, and cancellation

Joining establishes visibility of completed writes before owner access resumes.
Use an explicit synchronization edge in the native runtime, not an assumption
that polling a result flag is enough. Release each retained root exactly once
on success, submission refusal, queue failure, cancellation, and shutdown.

Cancellation is cooperative. Stop accepting or starting cancelled work and
drain/join work that may still touch memory. Never forcibly terminate a thread
and free its storage. Expose that cancellation can leave completed or partial
writes; the API is not a transaction and promises no automatic rollback.
The caller may reuse storage only after join, regardless of success status.

Return per-job result/status in submission order, independent of completion
order. If a convenience API reports one failure, select by stable job ordinal
after joining; retain other failures for inspection. No C/Rust panic or Lua
longjmp may cross the callback ABI. Runtime shutdown cannot detach live jobs.

Do not reassociate reductions implicitly. First use disjoint outputs or explicit
per-job results merged in source order. Ordered reducers keep their order;
pairwise/algebraic contracts can gain parallel lowering only when their specific
contract permits the grouping. Full simulation determinism is not inferred from
race freedom.

### Runtime and Tecs integration

Use one native scheduler and ownership contract for partitioned work. Generated jobs have
versioned descriptors, typed layout fingerprints, capability/region metadata,
native entry pointers, cancellation state, and join-owned result storage.
The inspected provider ABI version is 2; decide additive discovery versus an ABI
version change using the actual runtime baseline and update every participant.

Use a bounded persistent CPU facility and coordinate its budget with existing
native core worker lanes and async executor work. Do not introduce an independently
sized pool. Nested work must help execute or run serially under a documented
policy; it must not deadlock waiting for all occupied lanes. Pin native code
artifacts until their jobs join so reload/unload cannot invalidate entry pointers.

Tecs adapts queries to typed columns and freezes the relevant storage owners
through the joined phase. Queries, entity relocation, archetype growth, component
removal, snapshot restore, and world destruction must respect that freeze.
Library-level phase guards cover dynamic/foreign structural mutation that static
loans alone cannot observe. Jobs never receive the entire mutable world.

Structural commands, where needed, go to separately owned preallocated output
buffers and are applied after join in a documented stable order. Tecs determines
conflicting-system dependencies and observer/event ordering. Nupp should not
acquire engine-specific entity or scheduler syntax.

Native CPU is the initial target. Browser workers remain isolated; their current
transfer support is not proof of shared linear memory or usable native pointers.
Unsupported targets report capability refusal. GPU synchronization is separate.

### Implementation and acceptance

#### PG-1: Specify and reproduce the boundary

- [ ] Retain serial transform/culling and independent component-update workloads
  over existing spans/SoA columns, with explicit read/write sets and results.
- [ ] Specify the synchronous partition operation and structured batch surface
  using current ownership syntax. Include valid and intentionally invalid examples.
- [ ] Record why current workers/owned moves do not express concurrent borrowed
  slices without changing ownership or copying. Retain them as distinct controls.
- [ ] Freeze rules for job effects, cancellation, partial writes, results, and
  unsupported targets before implementation.

#### PG-2: Check scoped job loans

- [ ] Implement trusted dynamic partitions and submission/join borrow retention.
- [ ] Reject overlapping writers, read/write overlap, owner reset/drop/resize,
  escaped handles, temporary-root escape, hidden captured aliases, and unsafe
  conversions that attempt to bypass an ordinary checked submission.
- [ ] Admit disjoint sibling fields/partitions and overlapping readers, including
  nonzero offsets and empty regions. Cover early returns and every cleanup path.

Acceptance: the checker accepts the actual Tecs-shaped borrowing pattern and
rejects its race/lifetime counterexamples before execution.

#### PG-3: Execute and join VM-free jobs

- [ ] Reuse or implement the single shared native scheduler/ABI described above.
- [ ] Add descriptor validation, root/code retention, memory visibility, bounded
  scratch, queue backpressure, nested-work policy, and joined shutdown.
- [ ] Implement synchronous partition execution first, then structured batches.
- [ ] Test cancellation before start and during work, partial submission failure,
  nested jobs, runtime shutdown, and result ordering under adversarial scheduling.

Acceptance: original storage is updated concurrently with no payload copy and
no worker VM entry; all cleanup paths end with zero outstanding storage loans.

#### PG-4: Integrate one Tecs phase

- [ ] Adapt one transform/culling or component-update phase to typed borrowed
  columns without changing entity identity, query meaning, or storage layout.
- [ ] Exercise structural mutation attempts while jobs run and publication after
  join. Preserve the serial phase as a correctness oracle and small-work option.
- [ ] Verify conflicting-system ordering and deterministic command/result merge.

Acceptance: the same initialized world reaches equivalent supported state under
one lane, several lanes, forced serial execution, and reordered job completion.

#### PG-5: Establish costs and document limits

- [ ] Record submission/join latency, allocation counts, payload-copy counts,
  retained memory, throughput curves, and frame-time distributions by job size.
- [ ] Compare serial native-core execution, partitioned native work, current worker transport where
  applicable, and a matching native control on the same workloads.
- [ ] Measure load imbalance, false sharing, nested work, and small-job crossover.
  Keep parallelism explicit here; feed evidence into automatic-loop selection.
- [ ] Document failure/lifetime semantics, target support, supported job types,
  examples, and the division between Nupp checks and Tecs scheduling policy.

### Verification and completion

Use ownership/region/flow, span, SoA, effects, AOT, and worker regression coverage
as affected. Add native stress tests with adversarial scheduling and race checking
where supported, plus lifetime/error-path tests independent of timing. Existing
owned moves and isolated-worker behavior must remain covered. Run Tecs acceptance
against its unchanged serial baseline. Format code, run fixpoint and diff checks,
and follow each repository's worktree/integration rules during implementation.

Follow the [performance skill](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/.agents/skills/nupp-performance/SKILL.md).
Measure only during coordinated quiet windows, prove the native path executed,
and report inconclusive results honestly. Parallelism is useful only where its
observed overhead fits the workload; no fixed speedup is promised by this plan.

Complete when PG-1 through PG-5 have evidence and a Tecs phase safely borrows
existing storage across native jobs. Automatic arbitrary-loop parallelization,
general shared Lua heaps, browser shared-memory execution, and GPU jobs are
outside this delivery and remain explicit separate work.

## Tasks

- [ ] `partition-baseline-and-api` Prepare workload controls and API constraints (**PARALLEL**)
  - [ ] `plan-7a4d0954a99cef240e` Retain serial transform/culling and independent component-update workloads
    - Retain serial transform/culling and independent component-update workloads over existing spans/SoA columns, with explicit read/write sets and results.
  - [ ] `partition-api-contract` Specify partitioning and document current worker limitations
    - [ ] `plan-50ad404949cfb904fc` Specify the synchronous partition operation and structured batch surface using current ownership syntax
      - Specify the synchronous partition operation and structured batch surface using current ownership syntax. Include valid and intentionally invalid examples.
    - [ ] `plan-e26bdf73e147e4c349` Record why current workers/owned moves do not express concurrent borrowed slices without changing ownership or copying
      - Record why current workers/owned moves do not express concurrent borrowed slices without changing ownership or copying. Retain them as distinct controls.
    - [ ] `plan-c39f3cdadb0f8e44c8` Freeze rules for job effects, cancellation, partial writes, results, and unsupported targets before implementation.
      - Freeze rules for job effects, cancellation, partial writes, results, and unsupported targets before implementation.
- [ ] `partition-runtime-and-checker` Implement checker and runtime foundations (**PARALLEL**)
  - [ ] `partition-checked-borrows` Implement and test partition borrowing
    - [ ] `plan-c0e7278d400980078e` Implement trusted dynamic partitions and submission/join borrow retention.
      - Implement trusted dynamic partitions and submission/join borrow retention.
    - [ ] `partition-positive-and-negative` Cover disjoint and overlapping accesses (**PARALLEL**)
      - [ ] `plan-e0740f938fde50c374` Refuse overlapping access and premature owner mutation
        - Reject overlapping writers, read/write overlap, owner reset/drop/resize, escaped handles, temporary-root escape, hidden captured aliases, and unsafe conversions that attempt to bypass an ordinary checked submission.
      - [ ] `plan-ec4744439821e05d19` Admit disjoint sibling fields/partitions and overlapping readers, including nonzero offsets and empty regions
        - Admit disjoint sibling fields/partitions and overlapping readers, including nonzero offsets and empty regions. Cover early returns and every cleanup path.
  - [ ] `partition-runtime-foundations` Prepare the shared scheduler and descriptor checks
    - [ ] `plan-8c69f147cf63f8ebce` Reuse or implement the single shared native scheduler/ABI described above.
      - Reuse or implement the single shared native scheduler/ABI described above.
    - [ ] `plan-3ce04d9493f29b47dc` Add descriptor validation, root/code retention, memory visibility, bounded
      - Add descriptor validation, root/code retention, memory visibility, bounded scratch, queue backpressure, nested-work policy, and joined shutdown.
- [ ] `plan-2e76f0f12cf3596341` Implement synchronous partition execution first, then structured batches.
  - Implement synchronous partition execution first, then structured batches.
- [ ] `partition-delivery-checks` Check scheduler failure and adopt the API (**PARALLEL**)
  - [ ] `plan-d6e76eda29998c80ff` Test cancellation and partially submitted jobs
    - Test cancellation before start and during work, partial submission failure, nested jobs, runtime shutdown, and result ordering under adversarial scheduling.
  - [ ] `partition-tecs-adoption` Port one Tecs phase and verify its ordering
    - [ ] `plan-541a852f0f7ddc47a9` Adapt one transform/culling or component-update phase to typed borrowed
      - Adapt one transform/culling or component-update phase to typed borrowed columns without changing entity identity, query meaning, or storage layout.
    - [ ] `partition-tecs-verification` Check storage lifetime and deterministic merge (**PARALLEL**)
      - [ ] `plan-fc78cf209784b8e177` Exercise structural mutation attempts while jobs run and publication after join
        - Exercise structural mutation attempts while jobs run and publication after join. Preserve the serial phase as a correctness oracle and small-work option.
      - [ ] `plan-3f208e16b0d0547d90` Verify conflicting-system ordering and deterministic command/result merge.
        - Verify conflicting-system ordering and deterministic command/result merge.
- [ ] `partition-measurements` Measure costs and scalability (**PARALLEL**)
  - [ ] `plan-ad8d64b87554e12354` Measure submission, joining and data movement
    - Record submission/join latency, allocation counts, payload-copy counts, retained memory, throughput curves, and frame-time distributions by job size.
  - [ ] `plan-ce9484ce5f5190d3b7` Compare serial native-core execution, partitioned native work, current worker transport where
    - Compare serial native-core execution, partitioned native work, current worker transport where applicable, and a matching native control on the same workloads.
  - [ ] `plan-7220ea5e8b2f222d53` Measure load imbalance, false sharing, nested work, and small-job crossover
    - Measure load imbalance, false sharing, nested work, and small-job crossover. Keep parallelism explicit here; feed evidence into automatic-loop selection.
- [ ] `plan-fa851aa32f6006e48b` Document the partitioned execution contract
  - Document failure/lifetime semantics, target support, supported job types, examples, and the division between Nupp checks and Tecs scheduling policy.
