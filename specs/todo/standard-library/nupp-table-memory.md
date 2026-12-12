---
category: Standard library
projected: true
---

# Table allocation and reuse

## Design

Status: proposed. Use the Nupp core and the [table and object design](../../design/runtime/nupp-native-runtime/core-design-tables-and-objects.md#design) for the current implementation. The LuaJIT allocation helpers below record a legacy comparison, and the public fill, reserve and capacity proposals still need their own measurements and coverage.

Improve table allocation, copying, and reuse through constant range filling,
explicit reservation, and capacity inspection. Preserve Lua 5.5 APIs and reuse
existing operations instead of adding equivalent names.

Related plans:

- [Main API adoption](nupp-api-on-main.md#design), including the existing `table.move`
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

The source inspected on main was
`3b3bef23e027e6efefa679ac5801bc03781c56fc`:

- `src/nupp/compiler/decls/lua.d.nupp` declares Lua-style table operations,
  LuaJIT `new`/`clear`, and Nupp's `clone`.
- `src/nupp/compiler/lua/gen.nupp` binds `new` and `clear` to LuaJIT helpers.
  `clone` currently emits a shallow `next` loop and metatable handling.
- The main API adoption plan already tracks missing typed exposure of `move`.
  A missing declaration is adoption work, not a new copying API.

Use [Lua 5.5 table manipulation](https://www.lua.org/manual/5.5/manual.html#6.7)
as the baseline. `create(nseq, nrec)` allocates an empty table with capacity
hints; it does not fill elements. `move` already supports overlapping source
and destination ranges and returns its destination.

Recheck the source and adoption plan before implementation because other API
work is active. Do not introduce aliases or reimplement facilities already
supplied by the host. Coordinate the eventual public home of the existing
`new` with Lua 5.5 `create` through the adoption plan.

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
- Internal sentinels, the LuaJIT index-zero slot, probing slack, and separate
  bucket/index allocations are not extra user-visible entries. Record the
  precise mapping for each supported backend before exposing the operation.
- Ordinary writes may repartition integer keys between regions or rehash.
  Reservation does not freeze the table representation or guarantee that every
  possible future key mix avoids rehashing.
- For a dense sequence, `nseq - #t` describes unused sequence positions.
  For a sparse table, `#t` is not occupancy. Do not advertise a single
  "remaining slots" number for arbitrary tables.

Capacity is runtime-specific inspection. Do not make algorithms depend on exact
rounding or on matching capacities across LuaJIT and the rewritten runtime.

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

### Implementation lanes

Main owns the Lua-like public contract and shared Nupp algorithms that satisfy
the [main admission rule](nupp-api-on-main.md#admission-rule). The rewrite owns
its physical implementation. This plan does not authorize extending the frozen
Rust runtime or introducing a second temporary provider implementation.

- Complete already-tracked Lua 5.5 exposure through its existing owner.
- Implement reusable fill behavior in Nupp where main can honor the full
  contract. Preserve canonical intrinsic identity and ordinary local shadowing.
- Audit runtime support for actual reservation and capacity inspection before
  assigning those implementation tasks. Standard Lua does not provide them on
  existing tables. Do not publish executable-looking stubs, guessed capacities,
  or partial reservation guarantees on unsupported targets.
- If truthful main support requires a prohibited runtime fork or emulation,
  keep the agreed contract here and implement those operations in the Nupp-only
  rewrite. Public availability follows complete backend support.
- In the rewrite, use Nupp-owned array/hash descriptors and their transactional
  growth, tracing, weak-table, and type-enforcement machinery. General tables
  remain tagged mappings; these APIs do not promise packed numeric storage.

Named arguments erase to positional calls. Append optional parameters, preserve
existing defaults, and treat parameter names as public API. Do not introduce an
options-table allocation for these calls.

### Execution and acceptance

- [ ] T0: Refresh the source inventory and settle backend capacity-unit mappings,
  existing API ownership, receiver admission, and main/rewrite task assignment.
- [ ] T1: Add fill declarations, shared implementation, documentation, and focused
  behavior checks. Cover default and explicit ranges, nil clearing, empty ranges,
  invalid bounds, sparse keys, shared reference values, and raw-entry behavior.
- [ ] T2: Implement reserve/capacity in supporting runtimes. Cover independent
  region requests, rounded growth, already-satisfied requests, clear/refill
  cycles, overflow/refusal, unchanged entries, and allocation-failure ownership.
- [ ] T3: Optimize move/clone only where measurements show useful improvements.
  Cover both overlap directions, self-copy, distinct destinations, holes,
  metatables, weak entries, and collection stress where supported.
- [ ] T4: Measure equivalent workloads before and after: repeated fill, range
  clearing, clear/refill, growing versus reserved construction, overlapping move,
  copying into a reusable destination, and dense/hash/mixed clones.
- [ ] T5: Integrate each completed lane with documentation and required checks;
  record actual commits, benchmark evidence, and unsupported targets here.

For measurements, separate initial allocation from reuse and cold compilation
from steady execution. Include scalar and reference-valued data at small and
large sizes. Record elapsed time, allocations, copied bytes, growth/rehash counts,
GC work, and retained capacity with instrumentation appropriate to each backend.
Verify result equivalence and do not claim zero allocation from timing alone.
Report LuaJIT and rewrite results separately; benchmark growth comparisons on
the same runtime with the same operation sequence.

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
  spec_landing_stage_2[["spec landing-stage-2"]]
  table_capacity_inventory --> table_fill
  table_fill --> table_reserve_capacity
  table_reserve_capacity --> table_move_clone
  table_move_clone --> table_workload_measurements
  table_workload_measurements --> table_integration
  spec_landing_stage_2 --> table_capacity_inventory
```
<!-- /task-graph -->

## Tasks

- [ ] `table-operations` Inventory table capacities and implement the operations (**PHASE**)
  - [ ] `table-capacity-inventory` Inventory table capacities across the supported runtimes
    - Depends on spec: `landing-stage-2`
    - T0: Refresh the source inventory and settle backend capacity-unit mappings, existing API ownership, receiver admission, and main/rewrite task assignment.
    - This spec's `## Design` records the capacity units for each backend, the owner of each operation, the receiver admission rule and whether main or the rewrite implements each operation.
  - [ ] `table-operation-implementations` Implement independent table operations
    - [ ] `table-fill` T1: Add fill declarations, shared implementation, documentation, and focused behavior checks
      - Door: one-way: adds `table.fill(t, value, first?, last?)`, a standard library function user code calls.
      - T1: Add fill declarations, shared implementation, documentation, and focused behavior checks. Cover default and explicit ranges, nil clearing, empty ranges, invalid bounds, sparse keys, shared reference values, and raw-entry behavior.
    - [ ] `table-reserve-capacity` T2: Implement reserve/capacity in supporting runtimes
      - Door: one-way: adds `table.reserve(t, nseq?, nrec?)` and `table.capacity(t)`, standard library functions user code calls.
      - T2: Implement reserve/capacity in supporting runtimes. Cover independent region requests, rounded growth, already-satisfied requests, clear/refill cycles, overflow/refusal, unchanged entries, and allocation-failure ownership.
    - [ ] `table-move-clone` T3: Optimize move/clone only where measurements show useful improvements
      - T3: Optimize move/clone only where measurements show useful improvements. Cover both overlap directions, self-copy, distinct destinations, holes, metatables, weak entries, and collection stress where supported.
      - `bench/table-memory/README.md` records a before and after measurement of `table.move` and `table.clone` for each listed case, and each kept move or clone change shows a measured improvement there.
      - Every listed move and clone case has a behavior test that passes.
- [ ] `table-adoption` Measure and integrate the table operations (**PHASE**)
  - [ ] `table-workload-measurements` T4: Measure table workloads before and after the new operations
    - T4: Measure equivalent workloads before and after: repeated fill, range clearing, clear/refill, growing versus reserved construction, overlapping move, copying into a reusable destination, and dense/hash/mixed clones.
    - `bench/table-memory/README.md` records elapsed time, allocations and copied bytes for each listed workload, before and after, with LuaJIT and rewrite results separate.
  - [ ] `table-integration` Integrate the table operations with docs and tests
    - The table tests pass on each supported runtime.
    - `docs/learn/runtime/data/standard-library.md` documents `table.fill`, `table.reserve` and `table.capacity`, their range arithmetic, the capacity units and the unsupported targets.
