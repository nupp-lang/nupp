---
category: Runtime
---

# Collector and barrier

Every store into a collected object runs one barrier, an unconditional card
byte, and the collector and snapshot deltas both read it. Objects with no
references sit in space the collector never scans, start-up data is frozen
into the image and shared by every worker, full collections mark in slices
the host schedules, and loops that cannot need a poll have none. This spec
builds that collector on today's non-moving heap and deletes the paths it
keeps only for tables, metatables and `__gc`. It is phase 6 of the
[core rewrite](../planning/rewrite-core.md#phases), and it builds what
[placement and collector](../../design/planning/rewrite-core/placement-and-collector.md)
fixes for the runtime.

```text
store into a collected object
  collector card     old objects that may hold young references
  snapshot card      objects changed since the last accepted capture
  insertion grey     while a marking cycle runs
collection
  minor              roots and dirty collector cards, sticky marks
  full               fixed-length slices the host schedules
```

## Requirements

- R1. The collector is precise, non-moving and generational with sticky mark
  bits, one heap per worker, and no object moves for its whole life.
- R2. Each type has one layout description, and tracing, worker transfer and
  snapshot walks read only it, in every storage class.
- R3. An object with no references inside is allocated in untraced space,
  which the collector never scans and still frees.
- R4. Every store into a collected object runs one barrier: an unconditional
  one-byte mark into each of two card tables its chunk maps, and the
  insertion grey of runtime contracts 4.2 while marking runs. No mark lives in
  the object header.
- R5. The lowering emits only the barrier each store needs, as
  [barrier elision](../../design/planning/rewrite-core/placement-and-collector.md#barrier-elision)
  gives it, and the verifier refuses a store whose form is weaker than its
  destination needs or that points a collected object into frame, region or
  owned storage.
- R6. Full collections mark in slices of fixed length the host schedules, and
  pacing counts collected-heap bytes only.
- R7. A poll stays only where
  [safepoints](../../design/planning/rewrite-core/placement-and-collector.md#safepoints)
  keeps one, and a counted loop that neither allocates on the collected heap
  nor suspends has none.
- R8. Comptime results, assets and start-up state sit in a frozen region of the
  image that every worker maps read-only, that the collector never traces, and
  that saves refer to by identity.
- R9. `freeze` copies a deeply immutable graph into a shared arena freed with
  its last handle, and a value crossing workers is copied if collected, moved
  if owned and shared if frozen.
- R10. A program cannot tell when the collector ran: no finalizer runs program
  code, a weak reference clears only at a deterministic point, and no hash,
  order or iteration depends on an address.
- R11. The barrier gives snapshot deltas what `snapshot-dirty-tracking` and
  `snapshot-delta-capture` need: dirty cards per capture that a failed capture
  keeps, dirty page ranges for large buffers and native borrows, freed
  identities while history is on, and a fresh collector after a restore.
- R12. Every tier runs the same barrier and safepoints, and the budgets in
  [budgets](../../design/planning/rewrite-core/placement-and-collector.md#budgets)
  hold, including zero collected-heap fallbacks on the hot paths of the
  idiomatic fixtures.
- R13. The collector paths for tables, metatables and `__gc` finalizers, the
  remembered list and the table card bits are deleted, and runtime contracts
  section 4 says what this collector does.
- R14. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires. `freeze`, `Frozen<T>`, `Weak<T>` and `@nogc` reach the compiler's
  own sources only a release after they land.

## Design

### Baseline

Today's collector
([`runtime/vm/collector.nupp`](../../../src/nupp/runtime/vm/collector.nupp))
is precise, incremental, non-moving tri-colour mark-sweep, one heap per worker,
paced by allocation debt that each safepoint pays with marking or sweeping
work, with the stress, interleaved, quarantine and oracle modes of runtime
contracts 4.11. Its generations follow Lua 5.4's generational mode without
moving: a minor collection traces young objects from the roots, a list of old
objects that took a young reference (`Heap.remembered`, set by `F_TOUCHED`),
and the dirty card bits large old tables carry over 64 slots each.

The heap ([`runtime/vm/heap.nupp`](../../../src/nupp/runtime/vm/heap.nupp))
already has the shape this spec keeps: 256 KiB chunks aligned to themselves,
a 64-byte chunk header, size classes, a large-object list, a 32-byte object
header with colour and flag bytes, and the per-slot reuse counts of 4.15's
snapshot identity. The barrier is `collector.barrier`: it checks
`h.marking`, greys a white child stored into a black parent
([`runtime/vm/marking.nupp`](../../../src/nupp/runtime/vm/marking.nupp)), and
remembers an old parent taking a young child. Children are found per object
kind, `TABLE`, `RECORD`, `CLOSURE` and the rest, by `childwalk.nupp` and
`objectwalk.nupp`.

Finalizers run program code (`vm/gcfinal.nupp`,
`runtime/core/guestfinalizers.nupp`), weak tables follow `__mode`
(`vm/gcweak.nupp`, `weakentries.nupp`, `weakindex.nupp`), and
`runtime/core/guestgc.nupp` gives `collectgarbage` Lua 5.5's options and
parameters. The interpreter polls every 256th back edge and compiled code
every back edge (4.4). Runtime records with managed fields live in arenas and
register root ranges (4.14, `runtime/core/arena.nupp`, `frameroots.nupp`),
which is how frame and region storage are rooted here too.

| File | Lines |
| --- | ---: |
| `src/nupp/runtime/vm/heap.nupp` | 1,883 |
| `src/nupp/runtime/vm/collector.nupp` | 1,544 |
| `src/nupp/runtime/vm/` weak and finalizer modules | 974 |
| `src/nupp/runtime/core/` `guestgc`, `guestfinalizers`, `gcstats` | 1,048 |

### What it builds on and what it replaces

The heap's chunks, size classes, large objects, header and identity counts
stay, and so do the verification modes, root ranges, handle scopes and the
weak-table read barrier of 4.12 for runtime-internal tables. `heap.nupp` is
split along its seams, chunks and size classes apart from large objects, as
it gains card tables, since it is already past a thousand lines.

Replaced: the remembered list, `F_TOUCHED` and the table card bits, by the
collector card table; the debt-paid marking step at every safepoint, by
host-scheduled slices; the per-kind child walks, by layout descriptions; the
256th-back-edge poll, by polls the lowering places. Deleted: finalizers,
`__mode` weak tables and the table and metatable tracing paths.

### Where it lives

| Path | Holds |
| --- | --- |
| `src/nupp/runtime/vm/heap.nupp`, `chunks.nupp` | Chunks, size classes, untraced chunks and the card table pointers in the chunk header |
| `src/nupp/runtime/vm/cards.nupp` | The two card tables, the discard page, and taking and returning snapshot cards for a capture |
| `src/nupp/runtime/vm/layouts.nupp` | Layout descriptions and the walk every reader shares |
| `src/nupp/runtime/vm/collector.nupp` | Minor and full collections, slices and pacing |
| `src/nupp/runtime/vm/pageranges.nupp` | Page-protected dirty ranges for large buffers and native borrows, over `native/corebridge` |
| `src/nupp/runtime/vm/sharedarena.nupp` | `freeze`'s shared arenas and their handles |
| `src/nupp/runtime/vm/weak.nupp` | The one weak-reference primitive |
| `src/nupp/runtime/typed/frozenregion.nupp` | Mapping the image's frozen region and resolving references into it |
| `src/nupp/runtime/typed/handlers/field.nupp`, `element.nupp`, `control.nupp` | The store forms each barrier row needs and the polling jump |
| `src/nupp/core/lower/` | Choosing each store's form, placing polls and writing layout descriptions |

### Layout descriptions and untraced space

The lowering writes one layout description per type into the image: size,
alignment and the offsets of reference fields. A collected object's header
names its description, and a frame, region or owned object's description comes
from its slot or its frame layout table. Tracing, worker transfer and snapshot
walks call one walk over it, so a suspended coroutine's frame and region
objects are walked as collected ones are.

A type whose description lists no reference is allocated in untraced chunks:
strings, plain-data structs, and `Array`, `Map` and `Set` of scalars or
plain-data structs. The collector marks such an object without reading it and
frees it when unreachable, and its bytes count toward the heap's. `Array<f32>`
costs nothing to trace, and `Array<Entity>` traces its reference fields and
nothing else.

### The barrier

Each chunk maps two card tables beside its slots, one byte per card, cards
starting at 512 bytes. A store into a collected object writes the byte of the
card its field lies in, with no load or test first.

- The **collector table** records old objects that may hold young references.
  A minor collection reads and clears it.
- The **snapshot table** records objects changed since the last accepted
  capture. A capture takes and clears it. While history and the start-up base
  are both off, every chunk's snapshot pointer names one shared discard page,
  so the store stays unconditional. The discard page is kept only if it costs
  less than testing the history flag on the same workloads.

While a marking cycle runs, the store also greys a white child stored into a
black parent, as 4.2 and 4.3a require. The collector owns this "barrier
needed" state, which 4.8a anticipated.

The lowering picks each store's form from its destination's storage class,
its field type and whether the object was allocated since the last safepoint:

| Store | Form | Collector card | Snapshot card |
| --- | --- | --- | --- |
| Reference into an old collected object | `STOREF.REF.GC` | Yes | Yes |
| Reference into an object allocated since the last safepoint | `STOREF.REF.NEW` | No | Yes |
| Scalar or vector into a collected object | `STOREF.I32`, `STOREF.V128` and the rest, collected forms | No | Yes |
| Any store into frame, region or owned storage | `.FRAME`, `.REGION`, `.OWNED` forms | No | No |
| Any store into untraced space | `.UNTRACED` forms | No | No: see [snapshot support](#snapshot-support) |

"Yes" in the snapshot column goes to the discard page while history is off.
The verifier tracks which slots hold an object allocated since the last
safepoint, refuses `STOREF.REF.NEW` on any other, and refuses a store of a
`ref.frame`, `ref.region` or `ref.owned` slot into a collected object.

### Generations

An object's age is its header's old bit, which a minor collection sets on the
young objects it marks: sticky marks. A minor collection marks from the roots
and the objects on dirty collector cards, and a young object it leaves
unmarked returns to its size class. Full collections mark and sweep the old
generation. No minor collection runs while a full cycle is marking. Minor
collections are rare, because placement keeps the short-lived objects a
nursery exists for off the collected heap.

### Slices and pacing

A full collection marks in slices of a fixed length, as Metronome schedules
its collector by time. `collectgarbage("slice")` runs one slice at the point
the host calls it, such as once per frame, and the slice length is a worker
setting with a measured default. A host that never calls it gets slices at
collected-heap allocations whenever debt is due, so a server or a tool needs
no change. A slice never pays more than its length, and the debt it leaves
waits for the next.

Pacing counts collected-heap bytes only. Frame, region and owned storage are
outside it. A cycle starts when allocation since the last one passes twice the
live bytes at the end of the previous cycle, with a floor, as 4.10 does today.

### Safepoints

The lowering places a poll only at the sites
[safepoints](../../design/planning/rewrite-core/placement-and-collector.md#safepoints)
keeps: a collected-heap allocation, the back edge of a loop that allocates on
the collected heap or may suspend, the back edge of a loop with no static trip
bound, and `CHECKPOINT`, `PARK`, `RESUME` and a host-service return. A back
edge that polls is `JMP.POLL`, and the frame layout table gives a live-ref
bitset there. A capture or cancellation request sets each worker's poll flag,
so every worker stops within one iteration of an unbounded loop, and a counted
loop with no poll finishes first.

### Frozen data

The image's frozen region, in the snapshot's typed encoding that
`interp-frozen-encoding` writes for comptime results, also holds assets and
the module state the build evaluates ahead of time. Every worker maps it
read-only and shares it, no store form can name it, and the collector treats a
reference into it as a leaf. A save refers to its objects by their offset in
the region, which makes it the start-up base
[`snapshot-startup-base`](snapshot-policies.md#tasks) saves against.

`freeze(takes value)` returns a `Frozen<T>`, as
[sharing between workers](../../design/planning/rewrite-core/language-core.md#sharing-between-workers)
defines. The checker refuses a graph with a mutable field or a reference to
mutable storage. The runtime copies the graph once into a shared arena, and
only handles carry counts, adjusted atomically when one is copied, sent or
dropped. The arena is freed with its last handle. A handle held by a
collected object is released when the sweep finds that object dead, with no
program code running. Today's shallow `table.freeze` is unrelated and keeps
its meaning until the library inventory retires it.

A collected value crossing to another worker is copied by its layout
description, and the receiver rebuilds its identity and sharing. An owned
value moves with no copy. Frozen graphs and the start-up region are shared.

### Unobservable collection

- No finalizer runs program code. Native resources are released by internal
  release functions that cannot reenter the program or resurrect an object.
- `Weak<T>` is the one weak-reference primitive, and weak collections are
  library types over it. A weak reference clears only at a capture, a
  keyframe or an explicit `collectgarbage()`. With history off nothing is
  replayed, so it also clears at the end of a full cycle, which keeps the
  compiler's weak caches bounded. Ephemerons wait for a weak map that needs
  them. Runtime-internal weak tables keep 4.12's read barrier and epoch rule.
- No hash, order or iteration depends on an address. An identity hash comes
  from a per-heap counter taken at allocation, not from the slot address.
- `collectgarbage("count")` and the statistics in `gcstats` are diagnostics.

### Snapshot support

[Snapshot policies](snapshot-policies.md#tasks) builds deltas on this barrier.
This spec gives it:

- **Cards per capture.** A capture takes the dirty snapshot cards of every
  chunk and the live objects on them, by identity. An accepted capture clears
  them, and a failed one puts them back, so a failed capture keeps every mark.
- **Untraced space.** Stores into it mark no card. Moderate untraced storage
  is compared byte for byte against the preceding accepted capture, which the
  snapshot spec does. A large buffer, from 64 KiB to start with and a measured parameter, gets its own pages, which a
  capture write-protects, and the first write to a page records its 4 KiB range
  and unprotects it. A writable native borrow dirties its borrowed range when
  it ends. Wasm has no page protection, so there a large buffer is compared
  byte for byte too.
- **Freed identities.** While history is on, the sweep reports the identities
  it frees since the last capture.
- **Restore.** A restore starts the collector fresh: every restored object is
  old, no cycle runs, and both card tables are clear.

### Measurement

`bench/collector/run` measures barrier cost with history off and on, minor
collection latency and promotion, slice overrun, and resident memory, on the
parser and checker workloads, the 60 Hz game fixture and the snapshot
baseline fixture, on both machines. Card size and slice length keep their
defaults unless a measured value makes no workload worse on pause, throughput
or resident memory. The tail-latency and collector-fallbacks gates are
[performance gates](../performance/performance-gates.md#gate-harness), and
rewrite-core's `core-latency-gate` phase holds the program to them.

This spec takes over the collector tasks the core rewrite's triage removed
from the native runtime plan: `memory-stress` as
`collector-verification-modes`, `generational-gc` and `gc-tuning` as
`collector-budgets-measured`, and `allocation-fast-path` as
`collector-allocation-fast-path`.

### Deleted

The last phase deletes:

- `vm/gcfinal.nupp`, `runtime/core/guestfinalizers.nupp` and every path that
  queues or runs a finalizer;
- `__mode` handling in `vm/gcweak.nupp` and the weak-table modules that serve
  only it;
- `Heap.remembered`, `F_TOUCHED`, the table card bits and the per-kind child
  walks for tables and metatables;
- the 256th-back-edge poll counter.

### Rejected alternatives

- **A copying nursery.** It breaks the slot-address identity of 4.15 and the
  raw addresses foreign borrows hold, and placement already removes the
  short-lived objects it would collect cheaply.
- **A mark bit in the object header.** The header's flag byte has no free bit,
  and a side byte needs no load before the store.
- **A conditional snapshot mark.** A test of the history flag on every store
  costs a load and a branch where the discard page costs neither; it stays only
  if the measurement says otherwise.
- **A concurrent marker on a helper thread.** Consoles and Wasm may have no
  helper thread, and slices fit the frame on every target. It is a later
  decision with its own measurements.
- **Clearing weak references at every collection with history on.** Replay
  from inputs would diverge, because collection timing differs between runs
  and tiers.
- **Polling every back edge in compiled code.** A counted loop that neither
  allocates nor suspends gives a poll nothing to do but delay a request one
  iteration sooner.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_collector_layouts["collector-layouts Describe types once and split out untraced space"]
    collector_layout_descriptions["collector-layout-descriptions Walk every storage class by one layout description (R2)"]
    collector_untraced_space["collector-untraced-space Allocate reference-free objects in untraced chunks (R3)"]
  end
  subgraph phase_collector_barrier["collector-barrier Replace the barrier with two card tables"]
    collector_card_tables["collector-card-tables Map a collector and a snapshot card table per chunk (R4)"]
    collector_card_minor["collector-card-minor Find old-to-young references through the collector cards (R1, R4)"]
    collector_insertion_grey["collector-insertion-grey Grey stored children while a cycle marks (R4)"]
    collector_barrier_elision["collector-barrier-elision Choose each store's form in the lowering (R5)"]
  end
  subgraph phase_collector_generations["collector-generations Collect by generation and in host-scheduled slices"]
    collector_sticky_minor["collector-sticky-minor Collect minor generations with sticky marks (R1)"]
    collector_slices["collector-slices Mark full collections in fixed-length slices (R6)"]
    collector_pacing["collector-pacing Pace cycles by collected-heap bytes (R6)"]
    collector_verification_modes["collector-verification-modes Keep stress, interleaved, quarantine and oracle on the new collector (R1)"]
  end
  subgraph phase_collector_safepoints["collector-safepoints Poll only where a request can need it"]
    collector_safepoint_elision["collector-safepoint-elision Place polls in the lowering (R7)"]
    collector_coordinated_request["collector-coordinated-request Stop every worker at one safe point"]
  end
  subgraph phase_collector_shared["collector-shared Share frozen data between workers"]
    collector_startup_region["collector-startup-region Map the frozen start-up region read-only (R8)"]
    collector_freeze["collector-freeze Freeze graphs into shared arenas (R9)"]
    collector_worker_transfer["collector-worker-transfer Copy, move and share values between worker heaps (R9)"]
  end
  subgraph phase_collector_unobservable["collector-unobservable Make collection unobservable"]
    collector_weak_primitive["collector-weak-primitive Offer one weak-reference primitive (R10)"]
    collector_no_finalizers["collector-no-finalizers Release native resources without running program code (R10)"]
    collector_address_free_order["collector-address-free-order Keep hashing and iteration free of addresses (R10)"]
  end
  subgraph phase_collector_snapshot_support["collector-snapshot-support Give snapshot deltas what they need from the barrier"]
    collector_capture_cards["collector-capture-cards Take snapshot cards per capture and keep them on failure (R11)"]
    collector_page_ranges["collector-page-ranges Record dirty ranges for large buffers and native borrows (R11)"]
    collector_freed_identities["collector-freed-identities Report freed identities while history is on (R11)"]
    collector_restore_fresh["collector-restore-fresh Start the collector fresh after a restore (R11)"]
    collector_discard_page_measured["collector-discard-page-measured Measure the discard page against a history test (R4, R12)"]
  end
  subgraph phase_collector_tiers["collector-tiers Hold every tier to the barrier and the budgets"]
    collector_barrier_every_tier["collector-barrier-every-tier Run the same barrier and polls on every tier (R12)"]
    collector_allocation_fast_path["collector-allocation-fast-path Inline the collected-heap allocation fast path (R12)"]
    collector_fallback_report["collector-fallback-report Report every collected-heap fallback (R12)"]
    collector_budgets_measured["collector-budgets-measured Measure the collector against its budgets (R12)"]
  end
  subgraph phase_collector_deletions["collector-deletions Delete the table, metatable and finalizer collector paths"]
    collector_delete_legacy["collector-delete-legacy Delete finalizers, __mode and the remembered list (R13)"]
  end
  collector_layout_descriptions --> collector_untraced_space
  collector_untraced_space --> collector_card_tables
  collector_card_tables --> collector_card_minor
  collector_card_minor --> collector_insertion_grey
  collector_insertion_grey --> collector_barrier_elision
  collector_barrier_elision --> collector_sticky_minor
  collector_sticky_minor --> collector_slices
  collector_slices --> collector_pacing
  collector_pacing --> collector_verification_modes
  collector_verification_modes --> collector_safepoint_elision
  collector_safepoint_elision --> collector_coordinated_request
  collector_coordinated_request --> collector_startup_region
  collector_startup_region --> collector_freeze
  collector_freeze --> collector_worker_transfer
  collector_worker_transfer --> collector_weak_primitive
  collector_worker_transfer --> collector_no_finalizers
  collector_worker_transfer --> collector_address_free_order
  collector_weak_primitive --> collector_capture_cards
  collector_no_finalizers --> collector_capture_cards
  collector_address_free_order --> collector_capture_cards
  collector_capture_cards --> collector_page_ranges
  collector_page_ranges --> collector_freed_identities
  collector_freed_identities --> collector_restore_fresh
  collector_restore_fresh --> collector_discard_page_measured
  collector_discard_page_measured --> collector_barrier_every_tier
  collector_barrier_every_tier --> collector_allocation_fast_path
  collector_allocation_fast_path --> collector_fallback_report
  collector_fallback_report --> collector_budgets_measured
  collector_budgets_measured --> collector_delete_legacy
```
<!-- /task-graph -->

## Tasks

- [ ] `collector-layouts` Describe types once and split out untraced space (**PHASE**)
  - [ ] `collector-layout-descriptions` Walk every storage class by one layout description (R2)
    - The image carries one layout description per type, and an in-process test walks a frame, a region and a collected object of the same type and finds the same references through the one walk.
    - Tracing, worker transfer and snapshot walks of typed objects call that walk, and `childwalk.nupp` and `objectwalk.nupp` serve only today's object kinds.
  - [ ] `collector-untraced-space` Allocate reference-free objects in untraced chunks (R3)
    - Strings, plain-data structs and `Array`, `Map` and `Set` of scalars land in untraced chunks, and an in-process test shows a full collection over 100,000 of them reads none of their bytes, counted by `gcstats`, and frees them once unreachable.
    - An `Array<Entity>` is traced through its reference fields alone, and its scalar fields are never read by the collector.
- [ ] `collector-barrier` Replace the barrier with two card tables (**PHASE**)
  - [ ] `collector-card-tables` Map a collector and a snapshot card table per chunk (R4)
    - Each chunk maps both tables at one byte per 512-byte card, and an in-process test reads the expected card bytes after a store of each collected form.
    - With history and the start-up base off, every chunk's snapshot pointer names the one discard page, and an in-process test turning history on maps real tables without losing a collector mark.
    - A minor collection clears only the collector table and a capture only the snapshot table, and an interleaved in-process test of both loses no mark of either.
  - [ ] `collector-card-minor` Find old-to-young references through the collector cards (R1, R4)
    - Minor collections read dirty collector cards in place of `Heap.remembered` and the table card bits, and the corpus passes under the stress and interleaved modes with the remembered list unused.
  - [ ] `collector-insertion-grey` Grey stored children while a cycle marks (R4)
    - The barrier greys a white child stored into a black parent during marking, including initial references (4.3a), and the interleaved mode's oracle passes on the corpus with the card barrier.
  - [ ] `collector-barrier-elision` Choose each store's form in the lowering (R5)
    - The lowering emits the form [the barrier](#the-barrier)'s table gives each store, and an in-process test checks one store per row against the cards it marks.
    - The verifier refuses `STOREF.REF.NEW` on a slot not allocated since the last safepoint and a store of a `ref.frame`, `ref.region` or `ref.owned` slot into a collected object, each by an in-process test.
- [ ] `collector-generations` Collect by generation and in host-scheduled slices (**PHASE**)
  - [ ] `collector-sticky-minor` Collect minor generations with sticky marks (R1)
    - A minor collection marks from the roots and dirty collector cards and returns each unmarked young object to its size class, and an in-process test shows every surviving object at its original address with its 4.15 identity unchanged.
    - No minor collection starts while a full cycle marks, shown by an in-process test that allocates through a whole cycle.
  - [ ] `collector-slices` Mark full collections in fixed-length slices (R6)
    - Door: one-way: `collectgarbage("slice")` and the worker's slice length become public.
    - `collectgarbage("slice")` runs one slice and returns nothing, and an in-process test completes a cycle across many slices, each stopping at its work budget.
    - A host that never calls it gets slices at collected-heap allocations as debt comes due, and the corpus passes with no host call.
  - [ ] `collector-pacing` Pace cycles by collected-heap bytes (R6)
    - Frame, region and owned allocations add no debt, and a cycle starts at twice the previous live bytes with a floor, each shown by an in-process test.
  - [ ] `collector-verification-modes` Keep stress, interleaved, quarantine and oracle on the new collector (R1)
    - Each mode runs minor and full collections over cards and slices, and collect-at-every-allocation tests with explicit roots and fixed workload bounds pass in every mode.
- [ ] `collector-safepoints` Poll only where a request can need it (**PHASE**)
  - [ ] `collector-safepoint-elision` Place polls in the lowering (R7)
    - A counted loop that neither allocates on the collected heap nor suspends lowers with no `JMP.POLL`, and a loop that allocates, may suspend or has no static trip bound lowers with one, each in an in-process test.
    - The verifier refuses a `JMP.POLL` without a live-ref bitset, and the interpreter's 256th-back-edge counter is gone.
  - [ ] `collector-coordinated-request` Stop every worker at one safe point
    - A capture request stops a worker spinning in an unbounded loop within one iteration and one in a counted loop at its end, each in an in-process test with two workers.
- [ ] `collector-shared` Share frozen data between workers (**PHASE**)
  - [ ] `collector-startup-region` Map the frozen start-up region read-only (R8)
    - Door: one-way: a save refers to a start-up object by its offset in the image's frozen region, so the offset is persisted data.
    - Assets and module state the build evaluates ahead of time join comptime results in the frozen region, every worker maps it read-only, and an in-process test shows a full collection reads none of its bytes.
    - The verifier refuses a store into it, and a reference into it is a leaf to every walk.
  - [ ] `collector-freeze` Freeze graphs into shared arenas (R9)
    - Door: one-way: `freeze(takes value)` and `Frozen<T>` become public.
    - The checker refuses a graph with a mutable field or a reference to mutable storage, with a diagnostic and its `nupp explain` entry.
    - In-process tests show two workers reading one frozen graph at the same addresses, a cycle inside it freed with its last handle, and a handle held by a dead collected object released with no program code running.
  - [ ] `collector-worker-transfer` Copy, move and share values between worker heaps (R9)
    - An in-process test sends a collected graph with sharing and a cycle, which arrives copied with both kept, an owned value, which arrives at its original address, and a frozen graph, which arrives shared.
- [ ] `collector-unobservable` Make collection unobservable (**PHASE**) (**PARALLEL**)
  - [ ] `collector-weak-primitive` Offer one weak-reference primitive (R10)
    - Door: one-way: `Weak<T>` and the weak collection types over it become public.
    - With history on, a weak reference clears only at a capture, a keyframe or an explicit `collectgarbage()`, and with history off also at a full cycle's end, each shown by an in-process test.
    - The intern table keeps 4.12's read barrier and epoch rule, and its tests pass.
  - [ ] `collector-no-finalizers` Release native resources without running program code (R10)
    - Native resources release through internal release functions, and an in-process test that collects files, processes and native allocations counts no program frame entered during the sweep.
  - [ ] `collector-address-free-order` Keep hashing and iteration free of addresses (R10)
    - An identity hash comes from a per-heap counter, and an in-process test shows a map keyed by records iterating in the same order from two heaps whose chunks sit at different addresses.
- [ ] `collector-snapshot-support` Give snapshot deltas what they need from the barrier (**PHASE**)
  - [ ] `collector-capture-cards` Take snapshot cards per capture and keep them on failure (R11)
    - A capture takes every chunk's dirty snapshot cards and the identities of the live objects on them, an accepted capture clears them, and a failed one puts them back, each shown by an in-process test.
    - Scalar, vector and reference stores into a collected object each reach the next capture's cards, shown by an in-process test per form.
  - [ ] `collector-page-ranges` Record dirty ranges for large buffers and native borrows (R11)
    - A buffer from 64 KiB gets its own pages, and after a capture write-protects them, the first write to a page records its 4 KiB range, shown by an in-process test on Linux, macOS and Windows.
    - A writable native borrow dirties its borrowed range when it ends, and where page protection is unavailable, as on Wasm, a large buffer falls back to byte comparison, each by an in-process test.
  - [ ] `collector-freed-identities` Report freed identities while history is on (R11)
    - While history is on, the sweep reports each identity it frees since the last capture, and with history off it records none, each by an in-process test.
  - [ ] `collector-restore-fresh` Start the collector fresh after a restore (R11)
    - After a restore every object is old, no cycle runs and both card tables are clear, and a minor collection right after it frees no restored object, by an in-process test.
  - [ ] `collector-discard-page-measured` Measure the discard page against a history test (R4, R12)
    - `bench/collector/run` on both machines records the parser, checker and game workloads with the discard page and with a history-flag test, the phase PR records both, and the faster stays.
- [ ] `collector-tiers` Hold every tier to the barrier and the budgets (**PHASE**)
  - [ ] `collector-barrier-every-tier` Run the same barrier and polls on every tier (R12)
    - A randomized in-process test shows typed, vector, native-borrow and reference writes reaching the snapshot cards and page ranges on the interpreter, stencil code and optimized code alike.
    - Stencil and optimized code poll at the same sites the lowering placed, shown by the same safepoint tests run on each tier.
  - [ ] `collector-allocation-fast-path` Inline the collected-heap allocation fast path (R12)
    - Stencil and optimized code allocate from the size class's free list inline, and the collection accounting, safepoint and slow-path tests pass with the fast path on.
  - [ ] `collector-fallback-report` Report every collected-heap fallback (R12)
    - Door: one-way: `@nogc` on a function becomes public.
    - The compiler writes the fallback report [collector fallbacks](../performance/performance-gates.md#collector-fallbacks) defines for each idiomatic fixture, and `@nogc` refuses a function in which one site falls back, naming the reason, by an in-process test.
  - [ ] `collector-budgets-measured` Measure the collector against its budgets (R12)
    - `bench/collector/run` on both machines records barrier cost with history off and on, minor collection latency and promotion, slice overrun and resident memory, and the phase PR records them.
    - Card size and slice length keep their defaults unless a measured value makes no workload worse on pause, throughput or resident memory, and the record says why for each.
    - `bench/gates/run --gate collector-fallbacks` passes on both machines.
- [ ] `collector-deletions` Delete the table, metatable and finalizer collector paths (**PHASE**)
  - [ ] `collector-delete-legacy` Delete finalizers, `__mode` and the remembered list (R13)
    - Every path in [Deleted](#deleted) is gone, and the corpus passes under the stress and interleaved modes.
    - Runtime contracts 4.4, 4.8a, 4.9 and 4.10 and the snapshot design's dirty tracking item 1 say what [changes to existing records](../../design/planning/rewrite-core/placement-and-collector.md#changes-to-existing-records) gives them.
    - `nupp fixpoint --runtime core` passes.
