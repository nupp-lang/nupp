---
category: Runtime
---

# Regions

A value that outlives a call but dies all at once, such as a level, lives in a
`Region<T>`: storage the program owns and frees by dropping it. The checker
refuses anything that would outlive the region, with no lifetime to write.
Memory that dies with a call needs no region, because
[frame storage](../../design/planning/rewrite-core/placement-and-collector.md#storage-classes)
already holds it. This spec builds the region class of
[placement and collector](../../design/planning/rewrite-core/placement-and-collector.md#regions)
in the [core rewrite](../planning/rewrite-core.md#phases), replaces
`bytes.allocator` with it, and ends with a program that carries no collector.

```nupp
local region = require("region")

local record Game
    level: region.Region<Level>?
end

local function change(exclusive game: Game, path: string): nil
    if game.level ~= nil then
        own.drop(game.level)
    end
    game.level = region.create(loadlevel, path)
end
```

## Requirements

- R1. `Region<T>` is the one public name for arena storage. The runtime's own
  arenas stay private.
- R2. `region.create` builds a value and what it reaches in a new region, and
  dropping the region frees all of it at once, after the cleanups of the owned
  values inside it.
- R3. A program that would use a region's value after the region is gone does
  not compile. The error names the value, the region and the place that
  outlives it, and no signature states a lifetime.
- R4. A region holds the bytes of arrays, buffers and strings, with their
  alignment, and can hold them to a limit.
- R5. `bytes.allocator` and the `allocator` option are deleted once R4 holds.
- R6. A region can be captured, restored, captured as a delta and rewound past
  its own drop.
- R7. A program built with no collected-heap fallback contains no collector.
- R8. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### The type

`Region<T>` is an owned value with one root of type `T`:

| Operation | Does |
| --- | --- |
| `region.create(build, arguments...)` | Calls `build(arguments...)` with a new region as its [result destination](../compiler/nogc.md#caller-chosen-storage) and keeps the result as the root |
| `level.root` | Borrows the root of `level`. The region cannot be dropped while the borrow is live |
| `own.drop(level)` | Runs the cleanups of owned values inside it in reverse order, then frees its pages |

Until [`regions-owned-values`](#tasks) lands, a region's values are on the
collected heap and its drop only ends their use, so `create` refuses a value with a
cleanup and takes no limit.

It is the mutable, uniquely owned partner of `Frozen<T>`. A region is an
ordinary owned value, so a field, a collection or a suspended task can hold
one, and a region can own other regions. Dropping it drops those too.

`create` takes `build` first, as `pcall` does, so it can pass on any number of
arguments. How it takes its [limit](#storage) is settled once pages count bytes.

If `build` panics, the region is dropped as the panic leaves `create`.

### Where values go

An allocation goes in a region when its proof says the value is reachable only
from that region. A value built and then stored into `level.root` is
allocated in that level, whether or not the function storing it knows the
object is in a region.

`NEW.HELD` places an object in the region a value slot names, by its handle or by
an object that lives in it. A typed call can say its result goes in such a region,
which the callee's `NEW.RESULT` then allocates in
([caller-chosen storage](../compiler/nogc.md#caller-chosen-storage)). The runtime
finds an object's region from the header of the block of pages the object lies in.
`NEW.REGION` is a different class: it allocates on the task's frame storage, in the
region a loop's pass opens, and has no region to name.

The verifier follows which region each slot's object is in, and refuses a store that
may put a reference into one region in another. The handle of an owned region is the
one reference it accepts. `load` refuses `NEW.HELD` in a chunk until
`regions-owned-values` gives it a check.

### What the checker proves

A function's summary already says which parameters escape. It gains where:
a parameter stored into another parameter, returned, or kept somewhere else.
The facts are inferred and cross modules as today's do, and need only the
checker, so they land first. With them,
`world.enemies:push(enemy)` is accepted when both are in one region. An
interface method and a function type state the fact with `borrows`, because they
have no body.

```text
error: `boss` can't be stored in `hud.target`, which can outlive `game.level`
  hud.nupp:41   hud.target = boss
  game.nupp:12  `boss` lives in this region
help: store its id, or copy the fields you need
```

A value that is already in a region is never moved to the collected heap to
make a program compile. That would hide a leak, and objects never move.

A borrow into a region may be live across a suspension only in a task whose
scope ends before the region can be dropped. A region moves to another worker
without a copy when its `T` is `Send`.

### Storage

A region allocates by bumping through its own pages, apart from the task's
frame storage and the collected heap. Dropping one returns its pages to a
cache the next region draws from, so a region made and dropped each frame does
not reach the operating system. The cache keeps up to 64 MiB, and a drop unmaps what lies free
past that.

Objects with references go in blocks of their own, apart from raw data. The collector
scans those blocks as roots and never reads the raw ones.

`limit` caps the bytes of pages a region holds, owned regions included. An
allocation past it panics, which unwinds to the task boundary and drops the
region on the way.

An array or buffer that grows leaves its old store behind until the region
drops. Reclaiming dead objects inside a live region is a later addition, a
method that runs only when called, and it waits for a workload that needs it.

### Replacing `bytes.allocator`

| `bytes.allocator` | Region |
| --- | --- |
| `allocator = arena` on an array or buffer | Build it inside a region |
| `arena:reset()` | Drop the region and create another |
| An arena over a budgeted backing | `limit` |
| `limit(allocator, maximum)`, a cap on each request | `limit`, a cap on the total |
| A custom `Allocator` | A writable `Span<T>` over the caller's memory |

`events.Allocator`, which leases and recycles event objects, is a different
interface and stays.

### Snapshots

A region's pages carry
[snapshot cards](snapshot-cards.md#snapshot-cards), and a region with
no dirty card adds nothing to a delta but its identity. An object in a region
is identified by its region's serial and its offset, which never repeats
because a region reuses no slot. A dropped region's last state stays in
history until that history is evicted, so a rewind past the drop restores it.

### No collector

A target that sets `nogc = true` in `nupp.lua` holds every function it reaches
to `@nogc`, and its image and runtime leave the collector out. Such a program
cannot box an `any` that escapes its function, and it loads only plugins built
the same way.

### Working decisions

`regions-questions-answered` records the owner's answer to each before
`Region<T>` is public. Until then the work goes on with these:

- **A region may not reference the collected heap.** The collector then never
  scans a region for collected objects, and every region can move between workers and
  be captured alone. A program that stores a collected object in a region does not
  compile, and the error names the field that holds it and suggests storing an id
  or copying the fields. Refusing first can be relaxed later. Allowing first
  could not be tightened. The adopted
  [pointer direction](../../design/planning/rewrite-core/placement-and-collector.md#pointer-direction)
  allows such a reference, and changes when the owner agrees.
- **A loop body is a region.** What one pass makes and the next cannot see is
  freed at the end of the pass, so a `main` loop that never returns keeps
  nothing from it. This is
  [allocation in a loop](../compiler/nogc.md#allocation-in-a-loop), which is built.

### Rejected alternatives

- **A `region` block.** A level is not a block, so the held form is needed
  anyway, and a function already gives a block's lifetime.
- **Naming the region at each allocation.** Every function that allocates
  would take a region parameter, and so would every library. Go put its arena
  proposal on hold over that cost
  ([memory regions](https://go.googlesource.com/proposal/+/HEAD/design/70257-memory-regions.md)).
- **A storage policy per region**, as Verona's `new iso<Arena>`, `<RC>` and
  `<GC>` ([Arvidsson et al.](https://arxiv.org/pdf/2309.02983)). It is one more
  thing to choose at every creation, and `@nogc` would depend on it.
- **Keeping `bytes.allocator` beside `Region<T>`.** Two public answers to one
  question, one of which covers only bytes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_regions_facts["regions-facts Say where a value is stored"]
    regions_store_facts["regions-store-facts Infer where a value is stored (R3)"]
  end
  subgraph phase_regions_storage["regions-storage Give regions storage of their own"]
    regions_pages["regions-pages Allocate and free a region's pages (R2, R4)"]
    regions_destinations["regions-destinations Name the region in the allocation opcode (R2)"]
    regions_cards["regions-cards Mark a region's stores for snapshots (R6)"]
  end
  subgraph phase_regions_type["regions-type Make Region<T> public"]
    regions_questions_answered["regions-questions-answered Answer the open questions"]
    regions_create["regions-create Add Region<T>, create, root and drop (R1)"]
    regions_escape["regions-escape Refuse a value that outlives its region (R3)"]
    regions_owned_values["regions-owned-values Keep a region's values in its own pages (R2, R4)"]
    regions_workers["regions-workers Move a region between workers"]
  end
  subgraph phase_regions_bytes["regions-bytes Hold bytes and retire the allocator"]
    regions_byte_stores["regions-byte-stores Back arrays, buffers and strings from a region (R4)"]
    regions_delete_allocator["regions-delete-allocator Delete bytes.allocator (R5)"]
  end
  subgraph phase_regions_game["regions-game Run a game frame with no fallback"]
    regions_snapshots["regions-snapshots Capture, restore and rewind a region (R6)"]
    regions_tecs_frame["regions-tecs-frame Run a real Tecs frame under @nogc"]
  end
  subgraph phase_regions_program["regions-program Build a program with no collector"]
    regions_library_annotated["regions-library-annotated Annotate the standard library"]
    regions_nogc_target["regions-nogc-target Leave the collector out of a target (R7)"]
  end
  spec_nogc[["spec nogc"]]
  spec_snapshot_cards[["spec snapshot-cards"]]
  spec_snapshot_policies[["spec snapshot-policies"]]
  regions_store_facts --> regions_pages
  regions_pages --> regions_destinations
  regions_destinations --> regions_cards
  regions_cards --> regions_questions_answered
  regions_questions_answered --> regions_create
  regions_create --> regions_escape
  regions_escape --> regions_owned_values
  regions_owned_values --> regions_workers
  regions_workers --> regions_byte_stores
  regions_byte_stores --> regions_delete_allocator
  regions_delete_allocator --> regions_snapshots
  regions_snapshots --> regions_tecs_frame
  regions_tecs_frame --> regions_library_annotated
  regions_library_annotated --> regions_nogc_target
  spec_nogc --> regions_pages
  spec_snapshot_cards --> regions_cards
  spec_snapshot_policies --> regions_snapshots
```
<!-- /task-graph -->

## Tasks

- [ ] `regions-facts` Say where a value is stored (**PHASE**)
  - [x] `regions-store-facts` Infer where a value is stored (R3)
    - In-process tests infer a store into another parameter, a return and an escape, carry each through an imported function, and read the fact from an interface method's declaration.
- [ ] `regions-storage` Give regions storage of their own (**PHASE**)
  - [x] `regions-pages` Allocate and free a region's pages (R2, R4)
    - Depends on spec: `nogc`
    - In-process tests allocate past one page with every object at a fixed address, honor each alignment up to a page, drop a region with an owned region inside it, and create and drop 1,000 regions without mapping more pages than the first used.
    - Collecting at every allocation while a region holds references gives the same result as with the collector stopped.
  - [x] `regions-destinations` Name the region in the allocation opcode (R2)
    - Door: one-way: `NEW.HELD` joins the image format's opcodes, `ref.held` its slot kinds, and `CALLT` gains a fifth place for its result.
    - In-process tests allocate through a handle, beside an object already in a region, and through a caller's result destination.
    - The verifier refuses a store between two regions unless the stored value is the handle of an owned region, by an in-process test.
  - [ ] `regions-cards` Mark a region's stores for snapshots (R6)
    - Depends on spec: `snapshot-cards`
    - Scalar, vector and reference stores into a region mark its cards while history is on, and a region with no store since the last capture reports none, by an in-process test.
- [ ] `regions-type` Make `Region<T>` public (**PHASE**)
  - [ ] `regions-questions-answered` Answer the open questions (**MANUAL**)
    - [Working decisions](#working-decisions) records the owner's answer to each, and [placement and collector](../../design/planning/rewrite-core/placement-and-collector.md#regions) agrees with it.
  - [x] `regions-create` Add `Region<T>`, `create`, `root` and drop (R1)
    - Door: one-way: `Region<T>`, `region.create` and `root` become public.
    - In-process tests hold a level in a field across calls and drop it.
    - `level.root` borrowed across `own.drop(level)` does not compile, and neither does a region of a value with a cleanup.
  - [x] `regions-escape` Refuse a value that outlives its region (R3)
    - In-process tests refuse a store into a collected object, a module variable, another region and a longer-lived task, each naming the value, the region and the place, with a `nupp explain` entry.
    - A borrow live across a suspension passes only in a task whose scope ends before the drop, by an in-process test of both.
  - [ ] `regions-owned-values` Keep a region's values in its own pages (R2, R4)
    - Door: one-way: the limit `region.create` takes becomes public.
    - In-process tests run an owned value's cleanup once at the drop, drop the region when `build` panics, free a cyclic graph, and panic at the limit with the region dropped.
  - [ ] `regions-workers` Move a region between workers
    - A worker builds a region and hands it over, and the receiver reads the root at its original address, by an in-process test. A region whose `T` is not `Send` is refused.
- [ ] `regions-bytes` Hold bytes and retire the allocator (**PHASE**)
  - [ ] `regions-byte-stores` Back arrays, buffers and strings from a region (R4)
    - An array, a columnar array, a `bytes.Buffer` and a built string placed in a region take their bytes from its pages, grow there and keep their alignment, and dropping the region leaves no system allocation behind, by in-process tests.
    - The sixteen-stream workload of `bench/allocator` runs in a region with a 512 KiB limit and gives the same bytes, and the phase PR records its time beside the arena's.
  - [ ] `regions-delete-allocator` Delete `bytes.allocator` (R5)
    - Door: one-way: `bytes.allocator` and the `allocator` option on arrays and buffers are removed.
    - The module, the option, their fixtures and their [library inventory](../../design/standard-library/nupp-library-inventory.md#bytes-and-storage) rows are gone, and the generated reference shows a region wherever it showed an allocator.
- [ ] `regions-game` Run a game frame with no fallback (**PHASE**)
  - [ ] `regions-snapshots` Capture, restore and rewind a region (R6)
    - Depends on spec: `snapshot-policies`
    - A randomized in-process test restores a chain of deltas over two regions equal to an independent full capture after each tick, and a rewind past a drop restores the dropped region.
  - [ ] `regions-tecs-frame` Run a real Tecs frame under `@nogc`
    - A Tecs world built by this compiler runs its frame function under `@nogc` with history on, and rewinding 300 ticks and replaying their inputs gives the same state hash at each tick.
    - The phase PR records the capture pause at 60 Hz against the [budget](../../design/planning/rewrite-core/placement-and-collector.md#budgets).
- [ ] `regions-program` Build a program with no collector (**PHASE**)
  - [ ] `regions-library-annotated` Annotate the standard library
    - The stage-zero pin names a seed that understands `@nogc`, every function on the list `nogc-library-list` keeps carries the annotation, and the list is gone.
  - [ ] `regions-nogc-target` Leave the collector out of a target (R7)
    - Door: one-way: a target's `nogc` key becomes public.
    - A target with `nogc = true` builds an executable with no collector symbol in it that runs the game fixture to the same checksum, and one with a single reachable fallback fails to build, naming the site.
