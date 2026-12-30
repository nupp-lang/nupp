---
category: Runtime
---

# Storage and destruction without a collector

The runtime executes verified ownership operations in both execution modes. No
shipping build depends on tracing, cycle detection or a batch pass that
reconstructs who owns each object.

```text
replace a shared field   acquire incoming, commit store, release old
replace an internal edge commit store
drop a graph owner       drop external claims, return its pages
```

Both stores also mark history when enabled. See the
[storage contract](../../design/planning/rewrite-core/placement-and-collector.md)
for the decision and [compiler plan](../compiler/nogc.md) for inference.
The spec identifier remains stable for existing dependencies. Completed
layout work below describes the earlier implementation. Retire the open
work on collector cards, insertion marking, generations, slices and pacing.

## Requirements

- R1. Implement verified ownership plans in the runtime. Unknown code
  cannot opt back into collection.
- R2. Keep byte payloads and reference-free elements free of edge work.
- R3. Reuse layout descriptions for destruction, copies and snapshots.
- R4. Preserve identity, safe replacement and exactly-once cleanup.
- R5. Eliminate all ownership traffic on proven internal edges.
- R6. Bound queued storage work and retained bytes over repeated requests.
- R7. Keep only the polls that cancellation, debugging and reload need.
- R8. Share immutable image data for the life of its mapping.
- R9. Preserve identity within graphs sent between workers.
- R10. Support weak references without resurrection or finalizers.
- R11. Reconstruct independent owners when restoring a snapshot.
- R12. Execute the same ownership semantics in native and interpreted code.
- R13. Delete the collector after compatibility and bootstrap checks.

## Design

### Storage and release

Use the existing allocator, page storage, layout tables and caller result
convention. Give a separately shared owner a strong count. Moves transfer
claims without incrementing. Borrowed and internal edges carry none. The
last release invalidates weak handles and runs the plan for initialized
payloads. Drops must survive deep chains without recursive stack overflow.
Track outstanding release work in bytes as well as items. Enforce a bound
under a producer faster than the consumer. Shutdown drains all queues.

The count takes the place of the collection number in an object's header, so
a heap either collects or counts, never both. Constants of the image carry a
count that never changes. A replacing store puts the new value in place
before it releases the old one. Freeing takes a given number of steps, each
one field or one object, and can stop inside a large object.
`nupp.runtime.vm.claims` holds this part. It can't yet release a suspended
thread, whose frames need unwinding.

A weak side of a table entry leaves a link from the object to that entry
(`nupp.runtime.vm.weaklinks`). The object's last release clears its entries
before it returns. Strings and boxed integers count as values, so a weak
side claims them. What a cleared entry owned waits with the other releases,
so an object held only by a dead one stays visible in a weak table until a
drain reaches it. Drains must therefore run at fixed points with a fixed
number of steps, or a replay sees other entries.

A `weak` field leaves the same kind of link, by the address of its slot, so
the last release empties the field before it returns. Nothing in the object
marks the slot as weak. Freeing an object asks for the link only when a field
names something that has links. A slot that moves has to be linked again.

An entry whose value leads back to its weak key never goes, as each keeps
the other. A collection freed those. Move such a value into the key itself
before the switch.

A region can own cyclic data. Track only external obligations on its
boundary. Do not collapse a whole workspace into a region. Between owners
require a proof of acyclicity or a verified order at a dynamic boundary.
A store that could close an ownership cycle, and for which inference finds no
bounded common owner, is a compile error under the
[cycle rule](../../design/planning/rewrite-core/placement-and-collector.md#cycles).
The compatibility tasks below move Nupp's own sources to that rule, and deletion
waits for them.

### Stores and history

Generate acquire, move, replace and drop from the same typed operations
that drive code generation. Destroy only the initialized prefix on failed
construction. Test bulk writes, aliasing and exceptional exits before
removing the old path. The snapshot card describes a write, independent
of whether any claim changes. Share the implementation with
[snapshot cards](snapshot-cards.md). Keep no collector card table.

### Migration

The first end-to-end milestone is a compiler-built parse, query and edit
that runs with collection unavailable. Start with private syntax storage,
caller results and closure captures. Keep a prior revision across an edit,
cancel a request, restore a snapshot, then close the document. Compare
diagnostics, aliases, outstanding claims and bytes after each step. Expand
that path to the full cold check and the self-hosting build. Do not mix
incompatible ownership rules in one process.

During development run old and new images separately against the same
oracles. Convert libraries, compiler caches, the language server, native
handles, tasks and loaded chunks before removing the old route. The pinned
seed must remain readable and able to build the next compiler throughout.
No new manifest key or lifetime syntax is required. The one new word is
`weak` on a field. The compiler's own sources can use it only after a seed
that understands it is pinned, so its checker and storage land first.

### Deleted

Remove tracing entry points, root discovery for reclamation, marking,
sweeping, generations, promotion, collector polls, remembered sets,
collector barriers, pacing controls, `__gc` and `__mode` runtime paths.
Remove the prototype's batch graph construction and cycle search from
any candidate that uses them. Preserve task recovery maps, layouts, weak
handles, explicit resource cleanup, history marks and worker polls.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_collector_layouts["collector-layouts Split out untraced space"]
    collector_untraced_space["collector-untraced-space Allocate reference-free objects in untraced chunks (R2, R3)"]
  end
  subgraph phase_collector_barrier["collector-barrier Lower stores and releases (R1, R4)"]
    ownership_runtime["ownership-runtime Execute unique and shared plans"]
    collector_barrier_elision["collector-barrier-elision Choose each store's form in the lowering (R5)"]
    ownership_queue["ownership-queue Bound deferred storage work (R6)"]
  end
  subgraph phase_ownership_compatibility["ownership-compatibility Preserve graph semantics (R1, R6)"]
    ownership_weak_fields["ownership-weak-fields Add weak fields"]
    ownership_mutable_cycles["ownership-mutable-cycles Refuse cyclic ownership"]
    ownership_revisions["ownership-revisions Bound compiler and server retention"]
    collector_verification_modes["collector-verification-modes Verify ownership in stress builds"]
  end
  subgraph phase_collector_safepoints["collector-safepoints Poll only where a request can need it"]
    collector_safepoint_elision["collector-safepoint-elision Place polls in the lowering (R7)"]
    collector_coordinated_request["collector-coordinated-request Bring every worker to a capture point"]
  end
  subgraph phase_collector_shared["collector-shared Share frozen data between workers"]
    collector_startup_region["collector-startup-region Map the frozen start-up region read-only (R8)"]
    collector_freeze["collector-freeze Freeze graphs into shared arenas (R9)"]
    collector_worker_transfer["collector-worker-transfer Copy, move and share values between worker heaps (R9)"]
  end
  subgraph phase_collector_unobservable["collector-unobservable Preserve weak and resource semantics"]
    collector_weak_primitive["collector-weak-primitive Offer one weak-reference primitive (R10)"]
    ownership_resource_release["ownership-resource-release Separate cleanup from storage release (R10)"]
    collector_address_free_order["collector-address-free-order Keep hashing and iteration free of addresses (R10)"]
  end
  subgraph phase_collector_snapshot_support["collector-snapshot-support Preserve owners through rewind (R11)"]
    collector_restore_fresh["collector-restore-fresh Rebuild claims from saved identities"]
  end
  subgraph phase_collector_tiers["collector-tiers Hold both execution modes to the store plan"]
    collector_barrier_every_tier["collector-barrier-every-tier Run the same ownership operations and polls in both execution modes (R12)"]
    collector_allocation_fast_path["collector-allocation-fast-path Inline allocation and release (R12)"]
  end
  subgraph phase_collector_deletions["collector-deletions Remove the collecting runtime (R13)"]
    ownership_bootstrap["ownership-bootstrap Validate the noncollecting compiler"]
    collector_delete_legacy["collector-delete-legacy Delete finalizers, __mode and the remembered list (R13)"]
  end
  spec_snapshot_cards[["spec snapshot-cards"]]
  spec_nogc[["spec nogc"]]
  spec_regions[["spec regions"]]
  spec_optimizing_tier[["spec optimizing-tier"]]
  spec_owned_backend_arm64[["spec owned-backend-arm64"]]
  collector_untraced_space --> ownership_runtime
  ownership_runtime --> collector_barrier_elision
  collector_barrier_elision --> ownership_queue
  ownership_queue --> ownership_weak_fields
  ownership_weak_fields --> ownership_mutable_cycles
  ownership_mutable_cycles --> ownership_revisions
  ownership_revisions --> collector_verification_modes
  collector_verification_modes --> collector_safepoint_elision
  collector_safepoint_elision --> collector_coordinated_request
  collector_coordinated_request --> collector_startup_region
  collector_startup_region --> collector_freeze
  collector_freeze --> collector_worker_transfer
  collector_worker_transfer --> collector_weak_primitive
  collector_worker_transfer --> ownership_resource_release
  collector_worker_transfer --> collector_address_free_order
  collector_weak_primitive --> collector_restore_fresh
  ownership_resource_release --> collector_restore_fresh
  collector_address_free_order --> collector_restore_fresh
  collector_restore_fresh --> collector_barrier_every_tier
  collector_barrier_every_tier --> collector_allocation_fast_path
  collector_allocation_fast_path --> ownership_bootstrap
  ownership_bootstrap --> collector_delete_legacy
  spec_snapshot_cards --> collector_untraced_space
  spec_nogc --> ownership_runtime
  spec_regions --> ownership_bootstrap
  spec_optimizing_tier --> ownership_bootstrap
  spec_owned_backend_arm64 --> ownership_bootstrap
```
<!-- /task-graph -->

## Tasks

- [x] `collector-layouts` Split out untraced space (**PHASE**)
  - [x] `collector-untraced-space` Allocate reference-free objects in untraced chunks (R2, R3)
    - Depends on spec: `snapshot-cards`
    - Strings, boxed integers and raw storage land in untraced chunks, and an in-process test shows a full collection over them reads almost none of their headers and none of their bytes, counted by `gcstats`, and frees them once unreachable. `values-array-collected` and `values-map-hash` of [edition 2 types](../language/edition-two-types.md) put arrays, maps and sets there.
- [ ] `collector-barrier` Lower stores and releases (R1, R4) (**PHASE**)
  - [ ] `ownership-runtime` Execute unique and shared plans
    - Depends on spec: `nogc`
    - Test replacement with the same value, two aliases, a failing copy, a growing array and a partially initialized result. Every obligation transfers or ends exactly once.
    - Releasing a long chain uses bounded stack. Releasing a cyclic region frees its external claims once. No search for incoming edges runs.
  - [ ] `collector-barrier-elision` Choose each store's form in the lowering (R5)
    - Count zero RC changes, hints, ownership writes and discovery work per proven internal edge. Check scalar, indexed, captured, bulk and native stores with history on and off.
  - [ ] `ownership-queue` Bound deferred storage work (R6)
    - Exercise overload, cancellation and shutdown. Verify backpressure at a documented byte limit, immediate weak invalidation and no deferred application cleanup.
- [ ] `ownership-compatibility` Preserve graph semantics (R1, R6) (**PHASE**)
  - [ ] `ownership-weak-fields` Add weak fields
    - Door: one-way: `weak` before a field's name becomes part of the language.
    - Parse, format and check a [weak field](../../design/planning/rewrite-core/language-core.md#weak-fields-and-ownership-rings). A field whose type isn't an optional shared reference is refused with a fix. A field, local or method named `weak` still compiles.
    - A read after the last release gives nil in native code and in the interpreter, also when the object's storage was reused. A read keeps the object alive until the result's last use. Copies, snapshots and replay preserve the field.
  - [ ] `ownership-mutable-cycles` Refuse cyclic ownership
    - Test a self-cycle, mutual references, cyclic closures, a callback linking two older owners, weak cache back edges and a detached cycle per edit. Preserve strong identity and show bounded retained bytes without runtime graph discovery.
    - Infer a common bounded owner before refusing a store. A tree with parent pointers, a doubly linked list and a recursive graph compile without `weak` or a region.
    - A refusal names each reference on the cycle, says why no common owner fits, and offers a `weak` field and a region as fixes. Stores of new objects pass without either.
    - Measure refusals, required source changes and false positives across the compiler and the language server.
    - A store through `any` that breaks the owner order raises before it changes anything. Count how many do so in the compiler's own test run.
    - Fix every store this refuses in the compiler, its libraries and Tecs with `weak`, a shared region or restructuring. A change of this kind needs no approval of its own. Cutover requires the migrated sources to pass, without weakening memory safety. Move values that lead back to a weak table's key into the key.
  - [ ] `ownership-revisions` Bound compiler and server retention
    - Hold old results, syntax trees, tokens and sessions across edits, replacement, cancellation and close. Compare released and retained samples to the same control, with a fixed cache, reader count and history depth.
    - Test the compiler and server with no ownership annotations beyond the `weak` fields and regions that break cycles. Include fresh diagnostics, semantic tokens, formatting and the stdio protocol.
    - Open one type revision (`nupp.compiler.types.revisions`) for each check that may be replaced, and release it at the end of a request once no answer uses it. Nothing opens one yet.
    - 300 edits of one module that move its declarations leave as many types, answers and query entries as 10 do.
    - Then drop the process's list of every type, and have the ownership check accept a type's revisions as its owner.
  - [ ] `collector-verification-modes` Verify ownership in stress builds
    - Force each error edge, quarantine released pages and compare output and identity with the existing runtime. A missing owner, duplicate release or stale read fails at its source.
- [ ] `collector-safepoints` Poll only where a request can need it (**PHASE**)
  - [ ] `collector-safepoint-elision` Place polls in the lowering (R7)
    - A counted loop that neither allocates nor suspends lowers with no `JMP.POLL`, and a loop that allocates, may suspend or has no static trip bound lowers with one, each in an in-process test.
    - The verifier refuses a `JMP.POLL` without a live-ref bitset, and the interpreter's 256th-back-edge counter is gone.
  - [ ] `collector-coordinated-request` Bring every worker to a capture point
    - A capture of a game with two workers waits until the game is at a [capture point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points) and neither worker has a running task. A worker that spins past the deadline fails the capture, which names it, and keeps running. Each is an in-process test.
    - No poll reads a capture request.
- [ ] `collector-shared` Share frozen data between workers (**PHASE**)
  - [ ] `collector-startup-region` Map the frozen start-up region read-only (R8)
    - Door: one-way: a save names a frozen object by logical ID and content revision. Repacking the image must preserve the reference.
    - Assets and module state the build evaluates ahead of time join comptime results in the frozen region, every worker maps it read-only, and an in-process test shows loading another worker copies none of its bytes.
    - The verifier refuses a store into it, and a reference into it is a leaf to every walk.
  - [ ] `collector-freeze` Freeze graphs into shared arenas (R9)
    - Door: one-way: `freeze(takes value)` and `Frozen<T>` become public.
    - The checker refuses a graph with a mutable field or a reference to mutable storage, with a diagnostic and its `nupp explain` entry.
    - In-process tests show two workers reading one frozen graph at the same addresses, a cycle inside it freed with its last handle, and a handle held by a dropped owner released with no program code running.
  - [ ] `collector-worker-transfer` Copy, move and share values between worker heaps (R9)
    - An in-process test sends a mutable graph with sharing and a cycle, which arrives copied with both kept, an owned value, which arrives at its original address, and a frozen graph, which arrives shared.
- [ ] `collector-unobservable` Preserve weak and resource semantics (**PHASE**) (**PARALLEL**)
  - [ ] `collector-weak-primitive` Offer one weak-reference primitive (R10)
    - Test upgrade before and after last release, slot reuse, concurrent upgrade, cache eviction and a key reachable only from its own value. The same operations give identical results with history off and on.
    - Move interning and compiler caches to checked weak handles or scoped entries. A cache entry cannot accidentally retain a dead key.
    - An intern lookup racing last release either keeps the original live or installs a fresh entry. Test reuse of the same slot.
  - [ ] `ownership-resource-release` Separate cleanup from storage release (R10)
    - On success, error, abandonment, cancellation and shutdown, files, processes and native allocations release exactly once. An in-process test counts entries to program code during storage release and finds none.
  - [ ] `collector-address-free-order` Keep hashing and iteration free of addresses (R10)
    - An identity hash comes from a per-heap counter, and an in-process test shows a map keyed by records iterating in the same order from two heaps whose chunks sit at different addresses.
- [ ] `collector-snapshot-support` Preserve owners through rewind (R11) (**PHASE**)
  - [ ] `collector-restore-fresh` Rebuild claims from saved identities
    - Save aliases, cycles, a suspended caller result, a pending cleanup and a dropped region in history. Restore twice. Verify identity within each restore, isolation between restores and one drop per claim.
    - Exercise a nested record with a restore policy in each supported placement. Verify policy dispatch, weak observations and cleanup across a native save and interpreted restore.
    - Reject invalid owner order and offsets before publication. A failed restore releases partial claims. Reuse an address after a delta and verify that the old identity stays retired.
- [ ] `collector-tiers` Hold both execution modes to the store plan (**PHASE**)
  - [ ] `collector-barrier-every-tier` Run the same ownership operations and polls in both execution modes (R12)
    - A randomized in-process test of a recording build shows typed, vector, native-borrow and reference writes reaching the snapshot cards and page ranges in the interpreter and both native profiles.
    - Native code preserves the IR polls in development and release builds. Run the same suspension tests in each.
  - [ ] `collector-allocation-fast-path` Inline allocation and release (R12)
    - Force slow allocation, unwind, reload and a failed restore during materialization. Preserve one object per identity and exactly one release per claim in the interpreter and both native profiles.
- [ ] `collector-deletions` Remove the collecting runtime (R13) (**PHASE**)
  - [ ] `ownership-bootstrap` Validate the noncollecting compiler
    - Depends on spec: `regions`
    - Depends on spec: `optimizing-tier`
    - Depends on spec: `owned-backend-arm64`
    - Run conformance, the full cold compiler and language server check, fixed and automatic edits, snapshot replay and native-only builds with tracing and graph discovery unavailable. Verify the pinned seed, old image decoder and `nupp fixpoint --runtime core`.
    - Report final and peak guest bytes, queued and committed bytes, RSS, reference visits, RC, ownership writes and tail latency. Show no unexplained retention increase or unbounded growth. See the [baseline](../../design/planning/ownership-evidence.md).
  - [ ] `collector-delete-legacy` Delete finalizers, `__mode` and the remembered list (R13)
    - Remove every path in [Deleted](#deleted) and verify ordinary, loaded and packaged code cannot link or call a collector. Keep decoders for all supported images. Update runtime contracts, migration guidance and diagnostics together.
    - Repeat conformance, the cold check, server replay and fixpoint on the final tree. A target manifest without memory settings is sufficient.
