---
category: Runtime
projected: true
---

# Parallel access to game storage

## Design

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
- [Columnar `table.Array` storage](https://github.com/nupp-lang/nupp/blob/core-dev/docs/learn/runtime/data/structure-of-arrays.md)
  already supplies typed row and column views; direct native CPU field
  access is implemented.
- [Workers](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/docs/learn/runtime/concurrency/workers.md) have bounded
  scheduling and structured lifetimes. They isolate Lua states, copy ordinary
  values, move supported owned buffers, and share immutable byte regions.
  Because a worker gets a copy or takes ownership, workers cannot update
  slices of one owner's storage in place at the same time. They stay the
  copying and moving controls for this plan.
- [Heap transport](https://github.com/nupp-lang/nupp/blob/f99001f9867513170542b6291e493e68ab782cd1/src/nupp/mem/heap.nupp) moves one allocation's ownership;
  it does not lend several mutable parts concurrently.
- The core's [worker lanes](https://github.com/nupp-lang/nupp/blob/e35155f19533123e0317cf8978e24f5e3ee69c21/native/corebridge/worker.h)
  run a bounded thread pool with start, poll, join and cancel. Each lane runs
  a separate core instance and exchanges only copied bytes.

The missing connection is a checked, joined lifetime for borrowed regions on
VM-free native jobs. This plan does not add basic borrowing, SoA, workers, or
owned-buffer transfer again.

### Odin comparison

[Odin's thread pool](https://pkg.odin-lang.org/core/thread/) accepts native task
procedures and raw user-data pointers. It can directly update shared storage;
its callers manage lifetime and synchronization. This plan supplies that access
pattern while retaining Nupp's checked loans and joined cleanup. Odin does not
provide the corresponding static disjoint-borrow contract.

### Relationship to other plans

- One CPU budget covers every supported worker path. Measure disjoint
  borrowed views on the current platform runtime.
- Jobs run native entries compiled ahead of time. Effectful
  borrowed helper calls are outside this plan.
- `partition-worker-lane-jobs` waits on the
  [offline optimizer](../compiler/optimizing-tier.md#ahead-of-time-code),
  which compiles those entries ahead of time on the new core.
- [Allocator policy](../../done/standard-library/allocator.md#design) remains independent. Existing owners and
  preallocated scratch suffice for the first workloads. A borrowed job never
  takes over responsibility for freeing an arena interior pointer.
- [Everyday geometry](../standard-library/math-everyday-geometry/math-everyday-geometry.md#design) supplies reusable transform/culling
  operations. The first job corpus can use scalar field operations before that
  library lands.

### Public execution model

Explicitly shared native work is an ordinary library surface, `coroutine.jobs`.
Jobs submitted through `coroutine.Scope.work` and `coroutine.Scope.worker` stay
isolated. The names and signatures are settled, and the module is
`coroutine.internal.jobs` until `partition-sync-execution` runs its jobs on
lanes and publishes it.

```nupp:fragment
--- Runs `kernel` over chunks of `rows` and answers their results in order.
export function each<T, const Layout: string, R, A...>(
    exclusive rows: span.WriteSpan<T, Layout>,
    size: span.ChunkSize,
    borrows kernel: @nosuspend function(exclusive rows: span.WriteSpan<T, Layout>, A...): R,
    ...: A...
): {R}

--- Opens a scope to start jobs in.
export function batch(): affine(Batch, finish)

export record Batch
    function start<T, const Layout: string, R, A...>(
        borrows self: Batch,
        borrows kernel: @nosuspend function(exclusive rows: span.WriteSpan<T, Layout>, A...): R,
        exclusive rows: span.WriteSpan<T, Layout>,
        ...: A...
    ): affine(Job<R>, join) borrows (self, rows)

    function cancel(borrows self: Batch): nil
end

export record Job<R>
    function wait(borrows self: Job<R>): ("done" | "cancelled", R?)
end
```

`each` divides one writable view into chunks, runs the kernel on every chunk
and joins before it returns. Shared inputs and scalar uniforms are explicit
arguments after the region:

```nupp:fragment
@nosuspend
local function move(
    exclusive bodies: span.WriteSpan<Body, "columnar">,
    borrows wind: span.Span<float>,
    step: number
): integer
    for index = 1, #bodies do
        bodies[index].x += wind[1] * step
    end
    return #bodies
end

local moved = jobs.each(bodies, 1024, move, wind, 1 / 60)
```

`batch` groups jobs started one by one. A job is an owner that borrows its
batch, its region and whatever its shared arguments borrow, so the existing
rules for borrows carry the whole contract and jobs add none of their own.
`wait` blocks and reads the result. Dropping a job joins it and gives back what
it borrowed, which every way out of its block does:

```nupp:fragment
local halves = bodies:splitat(#bodies // 2)
do
    local batch = jobs.batch()
    local left = batch:start(move, halves.left, wind, step)
    local right = batch:start(move, halves.right, wind, step)
    local status, moved = left:wait()
end
```

`WriteSpan.chunks(size)` is the audited constructor for as many regions as a
count asks for. Its `size` is `ChunkSize`, from one through the largest
addressable count, so a chunk's byte size cannot overflow and an oversized
constant is refused at check. An empty view has no chunks.
`chunks[1]` and `chunks[2]` are disjoint; two indexes the checker cannot tell
apart overlap.

These are refused:

| Program | Code |
|---|---|
| `batch:start(move, rows, ...)` twice over one region | `NUPP2607` |
| `batch:start(move, chunks[one], ...)` and `chunks[two]`, with `one` and `two` computed | `NUPP2607` |
| Writing `rows[1]`, or reading the owner, while a job writes `rows` | `NUPP2607` |
| Opening a writer over a job's shared input | `NUPP2607` |
| Opening a writer over the region after `cancel` or `wait`, before the job is dropped | `NUPP2607` |
| Dropping the writer, the storage or the batch while a job is live | `NUPP2602` |
| Storing a job in a table | `NUPP2603` |
| Returning a job as `any` | `NUPP2611` |
| Returning a chunk past its writer | `NUPP2608` |
| A kernel that captures storage another job or its own region overlaps | `NUPP2607` |
| A kernel that may suspend | `NUPP2701` |
| `rows:chunks(0)` | `NUPP2006` |

A kernel's type says only that it does not suspend, because `@noalloc` and
`@noraise` are not part of a function type. Submission checks the rest of the
kernel's eligibility against the exact function it names, which
`partition-worker-lane-jobs` adds with the native entry.

Begin with blocking joins; integration with a suspending host scheduler is
separate work. An unrelated caller region may be used while jobs run when
disjointness is proved.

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
range arithmetic once and creates sibling region witnesses. Reuse `splitat`'s
provenance model. Do not upgrade arbitrary `own.region` bounds from unknown to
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
after joining; retain other failures for inspection. No C panic or Lua
longjmp may cross the callback ABI. Runtime shutdown cannot detach live jobs.

Do not reassociate reductions implicitly. First use disjoint outputs or explicit
per-job results merged in source order. Ordered reducers keep their order;
pairwise/algebraic contracts can gain parallel lowering only when their specific
contract permits the grouping. Full simulation determinism is not inferred from
race freedom.

Unsupported targets report a capability refusal at check or build time.

### Runtime and Tecs integration

Jobs run on the core's worker lane thread pool and share its
`NUPP_WORKER_THREADS` budget with instance workers and async executor work.
A job is a VM-free native entry on a lane thread, not a core instance.
There is no independently sized pool. Generated jobs have versioned
descriptors, typed layout fingerprints, capability/region metadata, native
entry pointers, cancellation state, and join-owned result storage. Extending
the bridge's worker calls for job entries updates every participant of that
ABI together.

Nested work must help execute or run serially under a documented policy; it
must not deadlock waiting for all occupied lanes. Pin native code artifacts
until their jobs join so reload/unload cannot invalidate entry pointers.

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
GPU synchronization is separate.

### Testing and limits

Add native stress tests with adversarial scheduling and race checking where
supported, plus lifetime/error-path tests independent of timing. Existing
owned moves and isolated-worker behavior stay covered. Run Tecs acceptance
against its unchanged serial baseline.

Follow the [performance skill](https://github.com/nupp-lang/nupp/blob/0b8748fef88c966cdd9afc3d5d79aac0e880acdc/.agents/skills/nupp-performance/SKILL.md).
Measure only during coordinated quiet windows, prove the native path executed,
and report inconclusive results honestly. Parallelism is useful only where its
observed overhead fits the workload; no fixed speedup is promised.

Automatic arbitrary-loop parallelization, general shared Lua heaps, browser
shared-memory execution, and GPU jobs are outside this plan.

### Task order

The longest chain is six leaves because each step uses the previous result:
the checker needs the settled API, execution needs the checker and the job
runtime, and the Tecs phase runs on that execution.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_partition_runtime_and_checker["partition-runtime-and-checker Build workload controls and the checker"]
    partition_serial_workloads["partition-serial-workloads Retain serial transform/culling and independent component-update workloads"]
    partition_operation_surface["partition-operation-surface Specify the synchronous partition operation and structured batch surface using current ownership syntax"]
    partition_dynamic_borrows["partition-dynamic-borrows Implement trusted dynamic partitions and submission/join borrow retention."]
    partition_overlap_refusal["partition-overlap-refusal Refuse overlapping access and premature owner mutation"]
    partition_disjoint_admission["partition-disjoint-admission Admit disjoint sibling fields/partitions and overlapping readers, including nonzero offsets and empty regions"]
  end
  subgraph phase_partition_runtime_foundations["partition-runtime-foundations Prepare the shared scheduler and descriptor checks"]
    partition_worker_lane_jobs["partition-worker-lane-jobs Run VM-free jobs on the core's worker lane thread pool"]
    partition_descriptor_checks["partition-descriptor-checks Validate job descriptors and join-time memory visibility"]
    partition_root_code_retention["partition-root-code-retention Retain roots and native code until join"]
    partition_backpressure_scratch["partition-backpressure-scratch Bound job scratch and queue depth"]
    partition_nested_shutdown["partition-nested-shutdown Run nested work and shut down with joined jobs"]
  end
  subgraph phase_partition_execution["partition-execution Implement synchronous partition execution, then structured batches"]
    partition_sync_execution["partition-sync-execution Implement the synchronous partition operation"]
    partition_batch_execution["partition-batch-execution Implement the structured batch scope"]
  end
  subgraph phase_partition_delivery_checks["partition-delivery-checks Check failure, adopt in Tecs, measure and document"]
    partition_cancellation["partition-cancellation Test cancellation and partially submitted jobs"]
    partition_tecs_phase["partition-tecs-phase Adapt one Tecs-shaped phase to typed borrowed columns"]
    partition_structural_mutation["partition-structural-mutation Exercise structural mutation attempts while jobs run and publication after join"]
    partition_ordering_merge["partition-ordering-merge Verify conflicting-system ordering and deterministic command/result merge."]
    partition_submission_cost["partition-submission-cost Measure submission, joining and data movement"]
    partition_execution_comparison["partition-execution-comparison Compare serial native-core execution, partitioned native work, current worker transport where"]
    partition_load_imbalance["partition-load-imbalance Measure load imbalance, false sharing, nested work, and small-job crossover"]
    partition_contract_docs["partition-contract-docs Document the partitioned execution contract"]
  end
  spec_optimizing_tier[["spec optimizing-tier"]]
  partition_operation_surface --> partition_dynamic_borrows
  partition_dynamic_borrows --> partition_overlap_refusal
  partition_overlap_refusal --> partition_disjoint_admission
  partition_serial_workloads --> partition_worker_lane_jobs
  partition_disjoint_admission --> partition_worker_lane_jobs
  partition_worker_lane_jobs --> partition_descriptor_checks
  partition_descriptor_checks --> partition_root_code_retention
  partition_root_code_retention --> partition_backpressure_scratch
  partition_backpressure_scratch --> partition_nested_shutdown
  partition_nested_shutdown --> partition_sync_execution
  partition_sync_execution --> partition_batch_execution
  partition_batch_execution --> partition_cancellation
  partition_batch_execution --> partition_tecs_phase
  partition_tecs_phase --> partition_structural_mutation
  partition_tecs_phase --> partition_ordering_merge
  partition_batch_execution --> partition_submission_cost
  partition_batch_execution --> partition_execution_comparison
  partition_batch_execution --> partition_load_imbalance
  partition_batch_execution --> partition_contract_docs
  spec_optimizing_tier --> partition_worker_lane_jobs
```
<!-- /task-graph -->

## Tasks

- [x] `partition-runtime-and-checker` Build workload controls and the checker (**PARALLEL**) (**PHASE**)
  - [x] `partition-serial-workloads` Retain serial transform/culling and independent component-update workloads
    - Retain serial transform/culling and independent component-update workloads over existing spans/SoA columns, with explicit read/write sets and results.
    - The same workloads run through current worker copying or owned moves as distinct controls.
  - [x] `partition-checked-borrows` Specify and check partition borrowing
    - [x] `partition-operation-surface` Specify the synchronous partition operation and structured batch surface using current ownership syntax
      - Specify the synchronous partition operation and structured batch surface using current ownership syntax. Include valid and intentionally invalid examples.
      - Door: one-way: settles the partition operation and structured batch names and signatures that Tecs and other game code will call, and adds the public `WriteSpan.chunks`, `WriteChunks` and `ChunkSize`.
      - The examples compile or fail with the diagnostics the design's region, eligibility and cancellation rules call for.
    - [x] `partition-dynamic-borrows` Implement trusted dynamic partitions and submission/join borrow retention.
      - Implement trusted dynamic partitions and submission/join borrow retention.
      - `nupp check` accepts sibling regions from the audited partition constructor, including empty and nonzero-offset partitions, refuses a partition whose byte size overflows, and keeps the owner loaned from submission until join.
    - [x] `partition-positive-and-negative` Cover disjoint and overlapping accesses
      - [x] `partition-overlap-refusal` Refuse overlapping access and premature owner mutation
        - Reject overlapping writers, read/write overlap, owner reset/drop/resize, escaped handles, temporary-root escape, hidden captured aliases, and unsafe conversions that attempt to bypass an ordinary checked submission.
        - The checker rejects the Tecs-shaped race and lifetime counterexamples before execution.
      - [x] `partition-disjoint-admission` Admit disjoint sibling fields/partitions and overlapping readers, including nonzero offsets and empty regions
        - Admit disjoint sibling fields/partitions and overlapping readers, including nonzero offsets and empty regions. Cover early returns and every cleanup path.
        - The checker accepts the actual Tecs-shaped borrowing pattern.
- [ ] `partition-runtime-foundations` Prepare the shared scheduler and descriptor checks (**PHASE**)
  - [ ] `partition-worker-lane-jobs` Run VM-free jobs on the core's worker lane thread pool
    - Depends on spec: `optimizing-tier`
    - A job runs as a native entry on a worker lane thread and counts against the same `NUPP_WORKER_THREADS` budget as instance workers. No second pool is added.
  - [ ] `partition-descriptor-validation` Validate job descriptors and retain what jobs use
    - [ ] `partition-descriptor-checks` Validate job descriptors and join-time memory visibility
      - Add descriptor validation and memory visibility.
      - `tests/integration/runtime/partitiondescriptortest.nupp` refuses a descriptor with a bad version, layout fingerprint, region extent or entry before any job starts, and reads every job's writes from the owner after join.
    - [ ] `partition-root-code-retention` Retain roots and native code until join
      - Add root/code retention.
      - `tests/integration/runtime/partitionretentiontest.nupp` shows each retained root and code artifact released exactly once on success, submission refusal, queue failure, cancellation and shutdown.
    - [ ] `partition-backpressure-scratch` Bound job scratch and queue depth
      - Add bounded scratch and queue backpressure.
      - `tests/integration/runtime/partitionqueuetest.nupp` fills the job queue and shows submission waits or refuses at the stated bound, and shows no scratch allocation after warmup.
    - [ ] `partition-nested-shutdown` Run nested work and shut down with joined jobs
      - Add the nested-work policy and joined shutdown.
      - `tests/integration/runtime/partitionshutdowntest.nupp` submits nested work with every lane busy and finishes without deadlock, and shuts the runtime down with jobs outstanding and returns only after every job has joined.
- [ ] `partition-execution` Implement synchronous partition execution, then structured batches (**PHASE**)
  - [ ] `partition-sync-execution` Implement the synchronous partition operation
    - Implement synchronous partition execution, and publish `coroutine.internal.jobs` as `coroutine.jobs`.
    - Jobs update the original storage concurrently with no payload copy and no worker VM entry.
    - It adds no public name or signature beyond what `partition-operation-surface` settled.
  - [ ] `partition-batch-execution` Implement the structured batch scope
    - Implement structured batches.
    - `tests/integration/runtime/partitionbatchtest.nupp` shows the batch scope joins every submitted job before it releases their loans on scope exit, early return, cancellation and error, and no handle or descriptor escapes the scope.
    - It adds no public name or signature beyond what `partition-operation-surface` settled.
- [ ] `partition-delivery-checks` Check failure, adopt in Tecs, measure and document (**PARALLEL**) (**PHASE**)
  - [ ] `partition-cancellation` Test cancellation and partially submitted jobs
    - Test cancellation before start and during work, partial submission failure, nested jobs, runtime shutdown, and result ordering under adversarial scheduling.
    - Every cleanup path ends with zero outstanding storage loans.
  - [ ] `partition-tecs-adoption` Port one Tecs phase and verify its ordering
    - [ ] `partition-tecs-phase` Adapt one Tecs-shaped phase to typed borrowed columns
      - Adapt one transform/culling or component-update phase to typed borrowed columns without changing entity identity, query meaning, or storage layout.
      - `tests/integration/runtime/partitiontecsphasetest.nupp` stands for the Tecs phase, modeled on `bench/events/reference/tecs/`, and its partitioned run matches its serial run on the same world.
    - [ ] `partition-tecs-verification` Check storage lifetime and deterministic merge (**PARALLEL**)
      - [ ] `partition-structural-mutation` Exercise structural mutation attempts while jobs run and publication after join
        - Exercise structural mutation attempts while jobs run and publication after join. Preserve the serial phase as a correctness oracle and small-work option.
      - [ ] `partition-ordering-merge` Verify conflicting-system ordering and deterministic command/result merge.
        - Verify conflicting-system ordering and deterministic command/result merge.
        - The same initialized world reaches equivalent supported state under one lane, several lanes, forced serial execution, and reordered job completion.
  - [ ] `partition-submission-cost` Measure submission, joining and data movement
    - Record submission/join latency, allocation counts, payload-copy counts, retained memory, throughput curves, and frame-time distributions by job size.
  - [ ] `partition-execution-comparison` Compare serial native-core execution, partitioned native work, current worker transport where
    - Compare serial native-core execution, partitioned native work, current worker transport where applicable, and a matching native control on the same workloads.
  - [ ] `partition-load-imbalance` Measure load imbalance, false sharing, nested work, and small-job crossover
    - Measure load imbalance, false sharing, nested work, and small-job crossover. Keep parallelism explicit here; feed evidence into automatic-loop selection.
  - [ ] `partition-contract-docs` Document the partitioned execution contract
    - Document failure/lifetime semantics, target support, supported job types, examples, and the division between Nupp checks and Tecs scheduling policy.
