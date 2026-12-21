---
category: Standard library
projected: true
---

# Table allocation and reuse

## Design

Status: proposed. The native core will implement these operations on the storage the [table and object design](../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md#design) describes. The public fill, reserve and capacity proposals still need their own measurements and coverage.

Improve table allocation, copying, and reuse through constant range filling,
explicit reservation, and capacity inspection. Preserve Lua 5.5 APIs and reuse
existing operations instead of adding equivalent names.

Related plans:

- [Main API adoption](../../todo/standard-library/nupp-api-on-main.md#design), including the existing `table.move`
  declaration/documentation task and its main admission rule.
- [Core tables and objects](../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md#design), which owns
  physical table storage, growth, tracing, and bulk-write enforcement.

### Agreed scope

1. Add `table.fill` for constant-value assignment over an integer range.
2. Add `table.reserve` for minimum sequence/hash capacities without changing
   entries.
3. Add `table.capacity`, returning separate sequence and hash capacities.
4. Retain `table.clear` as a whole-table reset that preserves capacity.
5. Use existing `table.move` for range copies, overlapping shifts, and copying
   into reusable destinations. Improve existing `table.clone` where useful.
6. Use lowercase public function and parameter names. Prefer optional bounds
   on an operation over another function with the same purpose.

Search, sorting extensions, strings, packed vectors, and C-array API design are
outside this plan. Generator-based fill or initialization is excluded: no
per-element callback. A separate ranged `clear`, `copyof`, `copyofrange`, or
`setall` is not needed for this scope. A destination-taking `clone` is deferred;
destination replacement has a different contract from allocating a clone.

Optional constant initialization on `create` was discussed but is not part of
this first implementation. Allocation plus `fill` already expresses it without
changing the meaning of Lua's capacity hints.

### Baseline and adoption

[`lua.d.nupp`](../../../src/nupp/compiler/decls/lua.d.nupp) declares
`table.move`, `table.new`, `table.clear` and `table.clone`.
[`corelibrary.nupp`](../../../src/nupp/compiler/vm/corelibrary.nupp)
binds the calls to the native implementation in
[`guesttables.nupp`](../../../src/nupp/runtime/core/guesttables.nupp).
`table.new` owns initial allocation hints, `table.clear` owns whole-table
reuse, `table.move` owns range copies, and `table.clone` owns shallow copies.

Use [Lua 5.5 table manipulation](https://www.lua.org/manual/5.5/manual.html#6.7)
as the baseline. `create(nseq, nrec)` allocates an empty table with capacity
hints; it does not fill elements. `move` already supports overlapping source
and destination ranges and returns its destination.

The [main API adoption plan](../../todo/standard-library/nupp-api-on-main.md#design) owns any
additional Lua exposure and the public home of the existing `new`.

### Native capacity units

The same general table storage serves macOS ARM64, Linux ARM64 and x86-64,
and Windows ARM64 and x86-64. For a general table,
[`coretables.nupp`](../../../src/nupp/runtime/core/coretables.nupp)
stores a `ValueArray` and a `ValueTable` in the object body. Read them
directly for capacity:

- `nseq` is `ValueArray.capacity` in tagged value slots. The logical length
  lives in a separate field. [`valuearray.nupp`](../../../src/nupp/runtime/vm/valuearray.nupp)
  can reserve backing for additions to the current length. Public
  `table.reserve` instead accepts a minimum total capacity.
- `nrec` follows the representation of the hash part in
  [`objecttable.nupp`](../../../src/nupp/runtime/vm/objecttable.nupp).
  In listed mode, `ValueTable.capacity` counts entry slots directly.
  The list rounds to a pool size and holds up to 12 entries. In hashed
  mode, the same field counts power-of-two buckets, and `nrec` is three
  quarters of that count. The insertion order and rank arrays occupy
  the same hash backing allocation. Deletions can still make the next
  insertion compact the list or rehash to reclaim order entries.
- An unallocated region reports zero. The reservation validates both
  proposed extents before allocating. When both regions need growth,
  prepare both replacement backings and publish them only after both
  are ready. Use the native backing and collector accounting for each
  region. Satisfied requests leave both descriptors alone.

Portable Lua's creation hints and the browser provider expose no supported
capacity query. The initial API has the same contract on all five native
targets.

### Receiver admission

The new operations take a general table with open integer keys. The checker
checks the receiver and the assigned value as it does for an indexed store.
A closed record, a packed array, and a set each have their own representation
contract. The mutation path validates the receiver before any write, honors
the runtime's frozen-table and snapshot checks, and uses the ordinary
raw-entry insertion and collector barriers. A dynamic receiver must pass the
same runtime representation checks. Capacity inspection reads ordinary
table descriptors without writing them.

### Public contracts

The following signatures are the proposed concrete contracts. They describe
ordinary mutable tables, not closed records or packed storage arrays.

#### fill

`table.fill(t, value, first?, last?)` returns no values.

- `first` defaults to 1; `last` defaults to the entry-time raw table length.
  Capture both bounds before any writes. Holes retain Lua's length-border
  caveat; callers needing an exact sparse range must supply the bounds.
- Bounds are positive integer keys and inclusive. Validate both bounds before
  writing; `first > last` is an empty operation. Check range arithmetic and
  implementation limits before entering the loop.
- Assign the same value to every selected key. A table or other reference value
  stays shared; fill is not deep cloning.
- `nil` removes the selected keys. This is the range-clearing operation and
  does not reserve storage for missing entries. Removing absent keys must not
  allocate storage solely to represent their absence.
- Only selected integer keys change. Hash keys outside the range, the
  metatable, and table identity remain unchanged.
- This new operation uses raw entries, bypassing `__index`, `__newindex`, and
  `__len`. Internal type checks and GC barriers still apply. Reject receivers
  or writes the language does not admit; raw access is not a way around type
  enforcement or immutability.
- A non-nil fill may grow storage. Existing capacity should be reused, and
  clearing must not shrink capacity merely because entries become absent.
- No temporary table, callback, or per-element closure is required. Ordinary
  reference barriers are still required where applicable.

An optimized non-nil fill should plan necessary growth before its write loop.
Do not promise general transactional behavior on allocation failure without
implementing and testing it; ordinary validation errors must occur before writes.

#### reserve

`table.reserve(t, nseq?, nrec?)` returns no values.

- Requests are minimum total capacities, not additional counts. Omitted
  requests leave that region's current capacity requirement unchanged.
- Counts must be nonnegative integers within checked storage limits.
- The operation may round upward. It never shrinks either region.
- It preserves every key/value association, the metatable, and table identity;
  it invokes no guest metamethods. Lua leaves hole-border selection unspecified,
  so sparse-table `#t` is not a logical-size preservation test.
- Satisfied requests require no new backing allocation or entry scan. Callers
  should not need `capacity` checks before each reservation.
- Reservation itself may rebuild storage and invalidate physical borrows. A
  failed reservation leaves entries and published storage ownership intact.
- Reserve is not simulated by writing dummy values and deleting them, keeping
  a side table of requested sizes, or replacing the caller's table with a copy.

For example, reserving 1,000 sequence slots leaves an empty table empty.
Filling those keys with zero creates entries. Filling them with nil does not
promise any reservation. These operations remain independent.

#### capacity

`table.capacity(t)` returns `(nseq, nrec)` without allocation or an entry scan.

- `nseq` reports the allocated positive-integer sequence extent.
- `nrec` reports the allocated hash-entry capacity under the runtime's supported
  load policy, not raw bucket bytes. The query and `reserve` must use the same
  units. Empty regions report zero.
- Values describe current storage, including unused space. They are not entry
  counts, byte counts, portable growth factors, or additional-insertion budgets.
- Internal sentinels, probing slack, and separate bucket/index allocations
  are not extra user-visible entries. Record the precise mapping for each
  supported target before exposing the operation.
- Ordinary writes may repartition integer keys between regions or rehash.
  Reservation does not freeze the table representation or guarantee that every
  possible future key mix avoids rehashing.
- For a dense sequence, `nseq - #t` describes unused sequence positions.
  For a sparse table, `#t` is not occupancy. Do not advertise a single
  "remaining slots" number for arbitrary tables.

Capacity is runtime-specific inspection. Do not make algorithms depend on exact
rounding or on matching capacities across targets.

#### clear, move, and clone

`clear` removes all entries, including hash entries, while keeping allocated
capacity. Test that cleared references can be collected; retaining backing
storage must not retain removed objects through stale slots.

Keep Lua's `move` contract, including overlap direction, optional destination,
return value, and indexing/metamethod behavior. Its bulk fast path must preserve
that behavior. Explicit ranges can copy through holes; no temporary copy table
is necessary. All destination stores retain required type and GC enforcement.

Keep `clone` shallow and allocating, copying whole-table entries rather than a
sequence range. Preserve its existing observable metatable behavior, including
protected-metatable cases; do not fix or redefine that behavior incidentally
while optimizing. Measure preallocation and direct runtime copying against the
current loop. Copy live entries rather than blindly retaining excess source
capacity unless measurements justify an explicit policy.

### Implementation

The public contract follows the
[main admission rule](../../todo/standard-library/nupp-api-on-main.md#admission-rule). The core
will implement it on its Nupp-owned array/hash descriptors and their
transactional growth, tracing, weak-table and type-enforcement machinery.
General tables remain tagged mappings; these APIs do not promise packed
numeric storage.

- Complete already-tracked Lua 5.5 exposure through its existing owner.
- Implement reusable fill behavior in Nupp. Preserve canonical intrinsic
  identity and ordinary local shadowing.
- Audit runtime support for actual reservation and capacity inspection
  before implementing them. Standard Lua does not provide them on existing
  tables. Do not publish executable-looking stubs, guessed capacities, or
  partial reservation guarantees on unsupported targets.

Named arguments erase to positional calls. Append optional parameters, preserve
existing defaults, and treat parameter names as public API. Do not introduce an
options-table allocation for these calls.

### Measurement and acceptance

For measurements, separate initial allocation from reuse and cold compilation
from steady execution. Include scalar and reference-valued data at small and
large sizes. Record elapsed time, allocations, copied bytes, growth/rehash counts,
GC work, and retained capacity with instrumentation appropriate to each target.
Verify result equivalence and do not claim zero allocation from timing alone.
Benchmark growth comparisons on the same target with the same operation
sequence.

Before compiler changes land, follow repository formatting, focused-suite,
bootstrap/fixpoint, and worktree integration requirements. Do not run compiler
builds merely to validate this planning document. Completion means the supported
contracts work, removed references are collectible, reuse is demonstrated, and
claimed performance improvements have recorded evidence.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_table_operations["table-operations Inventory table capacities and implement the operations"]
    table_capacity_inventory["table-capacity-inventory Inventory table capacities across the supported runtimes"]
    table_fill["table-fill T1: Add fill declarations, shared implementation, documentation, and focused behavior checks"]
    table_reserve_capacity["table-reserve-capacity T2: Implement reserve/capacity in supporting runtimes"]
    table_move_clone["table-move-clone T3: Optimize move/clone only where measurements show useful improvements"]
  end
  subgraph phase_table_adoption["table-adoption Measure and integrate the table operations"]
    table_workload_measurements["table-workload-measurements T4: Measure table workloads before and after the new operations"]
    table_integration["table-integration Integrate the table operations with docs and tests"]
  end
  table_capacity_inventory --> table_fill
  table_fill --> table_reserve_capacity
  table_reserve_capacity --> table_move_clone
  table_move_clone --> table_workload_measurements
  table_workload_measurements --> table_integration
```
<!-- /task-graph -->

## Tasks

- [x] `table-operations` Inventory table capacities and implement the operations (**PHASE**)
  - [x] `table-capacity-inventory` Inventory table capacities across the supported runtimes
    - T0: Refresh the source inventory and settle the capacity-unit mapping for each target, existing API ownership and receiver admission.
    - This spec's `## Design` records the capacity units for each target, the owner of each operation and the receiver admission rule.
  - [x] `table-operation-implementations` Implement independent table operations
    - [x] `table-fill` T1: Add fill declarations, shared implementation, documentation, and focused behavior checks
      - Door: one-way: adds `table.fill(t, value, first?, last?)`, a standard library function user code calls.
      - T1: Add fill declarations, shared implementation, documentation, and focused behavior checks. Cover default and explicit ranges, nil clearing, empty ranges, invalid bounds, sparse keys, shared reference values, and raw-entry behavior.
    - [x] `table-reserve-capacity` T2: Implement reserve/capacity in supporting runtimes
      - Door: one-way: adds `table.reserve(t, nseq?, nrec?)` and `table.capacity(t)`, standard library functions user code calls.
      - T2: Implement reserve/capacity in supporting runtimes. Cover independent region requests, rounded growth, already-satisfied requests, clear/refill cycles, overflow/refusal, unchanged entries, and allocation-failure ownership.
    - [x] `table-move-clone` T3: Optimize move/clone only where measurements show useful improvements
      - T3: Optimize move/clone only where measurements show useful improvements. Cover both overlap directions, self-copy, distinct destinations, holes, metatables, weak entries, and collection stress where supported.
      - `bench/table-memory/README.md` records a before and after measurement of `table.move` and `table.clone` for each listed case, and each kept move or clone change shows a measured improvement there.
      - Every listed move and clone case has a behavior test that passes.
- [x] `table-adoption` Measure and integrate the table operations (**PHASE**)
  - [x] `table-workload-measurements` T4: Measure table workloads before and after the new operations
    - T4: Measure equivalent workloads before and after: repeated fill, range clearing, clear/refill, growing versus reserved construction, overlapping move, copying into a reusable destination, and dense/hash/mixed clones.
    - `bench/table-memory/README.md` records elapsed time, allocations and copied bytes for each listed workload, before and after, on the core.
  - [x] `table-integration` Integrate the table operations with docs and tests
    - The table tests pass on each supported runtime.
    - `docs/learn/runtime/data/standard-library.md` documents `table.fill`, `table.reserve` and `table.capacity`, their range arithmetic, the capacity units and the unsupported targets.
