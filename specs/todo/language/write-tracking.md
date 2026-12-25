---
category: Language
---

# Write tracking

A program can learn which elements of a collection it wrote, without
writing the bookkeeping at every store and without paying for reads. An
indexed write calls the collection's `__indexmut`, a read calls `__index`,
and a library `Tracked` wrapper records the writes in a dirty set whose
granularity is a type parameter. A loop over a large column marks its range
once, whether it borrows the range as a span or the optimizing tier
coalesces its per-element marks.

```nupp
import Tracked, ChunkBits from tracking

local positions: Tracked<Vec2, ChunkBits> = Tracked.new(count, ChunkBits.new(64))

positions[target].x = 0            -- marks the chunk holding `target`
local speed = positions[target].x  -- marks nothing

local view = positions:writable(0, #positions)   -- marks every chunk once
for index = 0, #view - 1 do
    view[index].x = view[index].x + velocities[index].x
end

for first, count in positions.dirty:ranges() do
    upload(positions:view(first, count))
end
positions.dirty:clear()
```

## Requirements

- R1. When an indexed element is the target of an assignment to one of its
  fields, a compound assignment, an argument to a writable borrow or the
  receiver of a method that writes `self`, the checker calls the
  container's `__indexmut` to reach it. Every other use of `x[k]` calls
  `__index`.
- R2. A whole-element assignment `x[k] = v` calls `__newindex` when the
  type declares it and writes through `__indexmut` when it declares only
  that. A type that declares neither keeps today's rules.
- R3. A library `tracking` module provides a sealed `Dirty` interface and
  three implementations of it, `RowBits`, `ChunkBits` and `ColumnBit`,
  which differ only in granularity. A consumer reads any of them as row
  ranges.
- R4. Every `Dirty` implementation obeys three laws: marking is idempotent
  and order-free, `markrange(first, count)` marks what marking each of
  those rows would, and the set holds every row written since the last
  `clear`, with extra rows allowed.
- R5. `Tracked<T, D>` wraps an `Array<T>` with a dirty set `D`. Its
  `__indexmut` marks the key's row, its `__index` marks nothing, and its
  `writable(first, count)` marks the range once and returns a writable
  span that borrows the wrapper.
- R6. The optimizing tier replaces the per-row marks a counted loop makes
  with one `markrange` before the loop, wherever the loop marks
  consecutive rows on every iteration and does not read the dirty set, and
  every tier leaves the same dirty set.
- R7. A benchmark measures what marking costs on a 10,000-row column loop
  at each granularity, against the same loop untracked.

## Design

### Why a protocol method

A collection with a `__newindex` sees a whole-element store, but not a
write into an element in place. Reading a nested struct field or an
element in place is a borrow of the owner, so `positions[i].x = 0` reads
`positions[i]` through `__index` and stores into the borrowed bytes. The
container never learns of the write, and a wrapper that tracks writes has
to make every caller say so.

`__indexmut` closes that gap. Its signature is
`(self, key: K): V`, with the result a writable borrow of `self`, and the
checker calls it wherever the element is written, using the place
analysis it already does for borrows:

| Use of `x[k]` | Calls |
| --- | --- |
| `x[k].field = v`, `x[k].a.b = v` | `__indexmut` |
| `x[k] += v`, `x[k].field += v` | `__indexmut` |
| `move(x[k])` where the parameter is a writable borrow | `__indexmut` |
| `x[k]:advance()` where `advance` writes `self` | `__indexmut` |
| `x[k] = v` | `__newindex`, else `__indexmut` |
| Any read, copy, `const` borrow or method that only reads `self` | `__index` |

The root interface `IndexMut<K, V>` names `__indexmut`. `Array<T>`, `T[N]`
and `Span<T>` declare it as the same in-place access they use today, so
it costs nothing on an untracked collection and only changes behavior for
a type that gives it a body.

Whether a method writes `self` comes from its signature, not its summary,
so the choice of protocol is stable while the method's body changes. A
method that takes `self` as a writable borrow and never writes is
conservatively a write, which over-marks and never misses one.

### Dirty sets

The `tracking` module declares the dirty set as a sealed interface:

```nupp
export sealed interface Dirty
    mark: function(self, row: i64): nil
    markrange: function(self, first: i64, count: i64): nil
    resize: function(self, count: i64): nil
    any: function(self): boolean
    ranges: function(self): Iterator<i64, i64>
    clear: function(self): nil
end
```

`ranges` yields `first, count` pairs in ascending order with no two
adjacent, so a consumer copies, uploads or replicates contiguous runs.
Its three implementations trade marking cost and memory for precision:

| Type | One bit per | Marking a row | `ranges` yields |
| --- | --- | --- | --- |
| `RowBits` | Row | Set one bit | Each run of written rows |
| `ChunkBits` | Chunk of a power-of-two size chosen at construction | Shift, set one bit | Each run of written chunks, clipped to the row count |
| `ColumnBit` | Whole column | Set one flag | The whole column, or nothing |

A consumer that reads only `ranges` and `any` works with all three, so
moving a column from one granularity to another changes its type and
nothing that reads it. That is the open door between coarse and granular
tracking: Tecs starts coarse, with `ChunkBits` of 64 rows for component
columns and `ColumnBit` for singletons, and a column that turns out to
need precision moves to `RowBits` alone.

`Dirty` is sealed so the laws in R4 hold by construction, which is what
lets the optimizing tier rewrite marks without proving anything about the
implementation. A new granularity, such as a sparse list of rows for a
huge column that rarely changes, is another implementation in the module.

### Tracked storage

`Tracked<T, D>` holds an `Array<T>` and its dirty set, and forwards
`__len`, `__index` and `__iter` to the array:

```nupp
export record Tracked<T, D is Dirty>
    storage: Array<T>
    dirty: D

    function __index(self, row: i64): T
        return self.storage[row]
    end

    function __indexmut(self, row: i64): T
        self.dirty:mark(row)
        return self.storage[row]
    end
end
```

The `return` in `__indexmut` hands on a writable borrow, so it reaches
the element through the array's own `__indexmut`, which is the plain
in-place access.

### Marking a range once

A system that rewrites a whole column should not pay a mark per row, even
a cheap one. `Tracked:writable(first, count)` marks the range once with
`markrange` and returns a writable `Span<T>` over it, whose element access
is the plain in-place access with no mark. `Tracked:view(first, count)`
returns a `const` span and marks nothing.

The span borrows the wrapper, so while it lives nothing else can read the
wrapper or its dirty set. Marking at the borrow and marking when the
borrow ends are therefore indistinguishable to any program, and the
module marks at the borrow, which leaves the set correct even if the loop
breaks early or panics: the rows are over-marked, never missed.

This is the coarse path, and it needs nothing from the compiler beyond
the borrow rules that already hold. A Tecs system whose query takes a
component column as a writable span marks that column's range when the
query hands the span out, and one that takes it as a `const` span marks
nothing. Tecs decides that from the system's parameter types, so the
column a system can write is marked without the system's body saying so.

### Coalescing per-row marks

Code that writes through the wrapper row by row, rather than taking a
span, still marks every row through `__indexmut`:

```nupp
for index = 0, #positions - 1 do
    positions[index].x = positions[index].x + velocities[index].x
end
```

After inlining `__indexmut`, the optimizing tier sees a `mark(index)` on
the induction variable in every iteration. When a counted loop marks a
`Dirty` set with an affine function of its induction variable of stride
one on every path through its body, and nothing in the loop reads that
set, the tier removes the marks and emits one `markrange` over the
loop's rows before it. The test that nothing reads the set uses the
loop's effect summary. Hoisting before the loop is the same over-marking
the span path does, so an early exit leaves a superset.

The rewrite is keyed on the declaration identity of `Dirty.mark` and
`Dirty.markrange`, as the compiler's other intrinsics are, so a local
function named `mark` is never rewritten. The interpreter and the
stencil tier mark row by row, and by R4 every tier leaves the same set.
A loop the rule does not match, such as one that writes every other row
or only some rows, keeps its marks, which is correct and costs a bit
operation per write.

### Relation to snapshot tracking

[Placement and collector](../../design/planning/rewrite-core/placement-and-collector.md#dirty-tracking)
and `snapshot-dirty-tracking` in [snapshot policies](../runtime/snapshot-policies.md)
mark every store for the runtime's own captures, below the language and
out of the program's reach. A `Dirty` set is the program's own record,
which it reads and clears on its own schedule, for render uploads,
network replication or reactive systems. The two share no state, and a
write through a tracked span reaches both.

### Doors left open

- Granularity is a type argument, and consumers read only row ranges, so
  moving a column between coarse and granular tracking is two-way.
- Field-level tracking, which field of an element changed, is not built.
  A component split into one tracked array per field gets per-field sets
  today; a later spec can add a tracked `Columns<T>` with a set per field,
  or pass a field path to `__indexmut`, if that proves too coarse.
- A comptime query of a function's inferred effects, which would let Tecs
  derive a system's written columns from its body instead of its
  parameter types, is not built. Effect summaries are already facts the
  checker holds, so it adds a reader rather than a new analysis.

### Order

`__indexmut` is a language feature, which
[rewrite-core](../planning/rewrite-core.md#gates) holds until its
throughput gate passes, so the first task waits on that gate. The
`tracking` module is library code under the stage-zero rule, so it waits
for a seed that knows `__indexmut`. Coalescing waits for the optimizing
tier's inlining and loop passes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_write_tracking_protocol["write-tracking-protocol Call __indexmut for indexed writes"]
    write_tracking_gate["write-tracking-gate Wait for the throughput gate"]
    write_tracking_indexmut["write-tracking-indexmut Route indexed writes through __indexmut (R1, R2)"]
  end
  subgraph phase_write_tracking_seed["write-tracking-seed Make a seed that knows __indexmut"]
    write_tracking_seed_release["write-tracking-seed-release Publish a seed with __indexmut"]
    write_tracking_pin_move["write-tracking-pin-move Pin the __indexmut seed"]
  end
  subgraph phase_write_tracking_library["write-tracking-library Track writes in the library"]
    write_tracking_dirty["write-tracking-dirty Add dirty sets at three granularities (R3, R4)"]
    write_tracking_tracked["write-tracking-tracked Wrap storage with Tracked (R5)"]
  end
  subgraph phase_write_tracking_coalesce["write-tracking-coalesce Coalesce per-row marks"]
    write_tracking_hoist["write-tracking-hoist Hoist loop marks into one range (R6)"]
    write_tracking_bench["write-tracking-bench Measure marking cost (R7)"]
  end
  spec_optimizing_tier[["spec optimizing-tier"]]
  write_tracking_gate --> write_tracking_indexmut
  write_tracking_indexmut --> write_tracking_seed_release
  write_tracking_seed_release --> write_tracking_pin_move
  write_tracking_pin_move --> write_tracking_dirty
  write_tracking_dirty --> write_tracking_tracked
  write_tracking_tracked --> write_tracking_hoist
  write_tracking_hoist --> write_tracking_bench
  spec_optimizing_tier --> write_tracking_hoist
```
<!-- /task-graph -->

## Tasks

- [ ] `write-tracking-protocol` Call `__indexmut` for indexed writes (**PHASE**)
  - [ ] `write-tracking-gate` Wait for the throughput gate (**MANUAL**)
    - `core-throughput-measured` is ticked in
      `specs/todo/planning/rewrite-core.md` on `main`, or that spec is
      under `specs/done/`.
  - [ ] `write-tracking-indexmut` Route indexed writes through `__indexmut` (R1, R2)
    - Door: one-way: `__indexmut` and `IndexMut<K, V>` become protocol names that programs outside this repository declare.
    - Each row of the design's table calls the protocol it names, on a
      type that declares `__indexmut` with a body that records its calls,
      in in-process tests, and a type with neither method keeps today's
      behavior, which the existing suites show.
    - `Array<T>`, `T[N]` and `Span<T>` declare `__indexmut`, and the
      bytecode of an untracked indexed write is unchanged.
    - The protocol methods reference documents `__indexmut` and its
      table.
- [ ] `write-tracking-seed` Make a seed that knows `__indexmut` (**PHASE**)
  - [ ] `write-tracking-seed-release` Publish a seed with `__indexmut` (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, each built from a `main` that has
      `write-tracking-indexmut`.
  - [ ] `write-tracking-pin-move` Pin the `__indexmut` seed
    - `scripts/toolchain.pins` names the new seed, and
      `nupp fixpoint --runtime core` passes from it.
- [ ] `write-tracking-library` Track writes in the library (**PHASE**)
  - [ ] `write-tracking-dirty` Add dirty sets at three granularities (R3, R4)
    - Door: one-way: the `tracking` module, `Dirty` and its implementations become public library names.
    - `RowBits`, `ChunkBits` and `ColumnBit` meet `Dirty`, and a
      randomized in-process test of marks, ranges, resizes and clears
      holds each to the three laws against a reference set.
    - `ranges` yields ascending, non-adjacent runs clipped to the row
      count at every granularity.
  - [ ] `write-tracking-tracked` Wrap storage with `Tracked` (R5)
    - The design's opening example marks what its comments say, for
      each granularity, in in-process tests.
    - `writable` marks its range once, `view` marks nothing, and a loop
      that breaks early or panics after `writable` leaves the range
      marked.
    - The library reference documents the module and says which
      granularity to start from.
- [ ] `write-tracking-coalesce` Coalesce per-row marks (**PHASE**)
  - [ ] `write-tracking-hoist` Hoist loop marks into one range (R6)
    - Depends on spec: `optimizing-tier`
    - The design's row-by-row loop compiles under tier 2 to one
      `markrange` before the loop and no mark inside it, and a loop that
      reads the dirty set, skips rows or marks on only some paths keeps
      its marks, in in-process tests.
    - A randomized test runs tracked loops in the interpreter, the
      stencil tier and tier 2 and finds the same dirty set from each.
  - [ ] `write-tracking-bench` Measure marking cost (R7)
    - `bench/write-tracking.bench.nupp` times a 10,000-row column update
      untracked, through `writable`, and row by row at each granularity,
      and the phase PR records the results on the M1 Mac mini and the
      x86-64 Linux host.
