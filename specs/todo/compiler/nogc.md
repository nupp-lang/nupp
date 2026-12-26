---
category: Compiler
---

# Code that stays off the collected heap

Every allocation gets a storage class with a recorded reason, the compiler
reports each one that falls back to the collected heap, and `@nogc` on a
function turns a fallback into a compile error. Ordinary code keeps the
collector and writes nothing. This spec follows placement in the
[core rewrite](../planning/rewrite-core.md#phases), ahead of the collector
that serves what is left, and it builds what
[placement and collector](../../design/planning/rewrite-core/placement-and-collector.md#placement-in-bytecode)
fixes for the lowering and the checker.

```nupp
@nogc
local function tick(world: Level, input: Input): nil
    local hits: Array<Hit> = {}
    collide(world, hits)
    resolve(world, hits)
end
```

## Requirements

- R1. Every expression that allocates has a storage class and the reason each
  earlier class refused it. No allocation is missing from the record.
- R2. A function that returns a fresh value builds it in storage its caller
  chose, in every tier.
- R3. Frame storage grows as a function needs it and is freed when the
  function returns.
- R4. The fallback report lists each allocation placed on the collected heap,
  with its site and reason, from the bytecode's placement alone.
- R5. `@nogc` refuses a function that can reach a collected-heap allocation,
  in its own body or in any call, and names the site and the reason. Its
  answer is the same on every tier and in every build.
- R6. CI fails when a standard library function that stays off the collected
  heap starts falling back.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires, so `@nogc` reaches `src/` only a release after it lands.

## Design

### Every kind of allocation

[`interp-lower-placement`](core-interpreter.md#tasks) decides record
constructions. This spec decides the rest: `Array`, `Map` and `Set` literals
and their growth, strings built at run time, closures and their captured
cells, `any` boxes, and coroutines. The lowering refuses an allocating
operation that carries no decision, so a kind added later cannot go
unreported.

Library code allocates through the same sites. An array's backing store takes
the class of the array it belongs to, so an array in frame storage grows in
frame storage. The store it outgrew stays until the frame returns.

A string in frame storage has its own bytes and is not interned. It equals and
hashes as an interned string with the same bytes does, so no program can tell
where a string lives.

### Caller-chosen storage

A function whose result is fresh takes a hidden destination: the caller's
frame, a region or the collected heap. The caller passes the class its own
proof admits for the result, and the callee's allocations that reach only the
result go there. A callee compiled once serves every destination. Tier 2's
[`opt-result-destinations`](optimizing-tier.md#tasks) writes into the same
destination without the copy.

Without this, a helper that returns a new value puts it on the collected heap,
and `@nogc` would refuse most code that calls one.

### Frame storage

Each task reserves 64 MiB of addresses for frame storage and commits the pages
its frames reach. A return gives back the pages past the caller's, except
for the first 1 MiB or so, which the next call is likely to use.
Objects never move. Storage a program exhausts panics, as any failed
allocation does.

An array's backing store grows by a copy to a longer store above it, and the
store it outgrew stays until the frame returns, with nothing left in it for the
collector to find.

### The report

The compiler writes the report that
[collector fallbacks](../performance/performance-gates.md#collector-fallbacks)
defines: `function`, `site` and `reason`. It reads the bytecode's placement.
Tier 2 moves more objects off the collected heap and says which, but those
moves never enter the answer `@nogc` gives. `nupp bc --fallbacks FILE` lists one
file's.

An integer too wide for a value's own bits is boxed when it is kept as a value.
The bytecode writes `BOX.I` for every integer it keeps as one, so the report
leaves `BOX.I` out rather than list every such integer as a fallback.

### `@nogc`

`@nogc` is written on a function, as `@noalloc`, `@noraise` and `@nosuspend`
are. It changes no code.

Each function's summary gains one fact: whether it can allocate on the
collected heap, and through which site. The fact is inferred, joined over
calls and carried across modules as `allocates` is. A function that adds to a
collection it was given grows it wherever the caller keeps it, so the fact
names the parameter and each caller answers for its own argument. Raising an
error is not counted. An interface method and a
function type have no body to infer from, so a call through one is refused
unless its type says `@nogc`. An unknown call is refused.

A callee that builds its result in the caller's storage keeps the fact clear
when the caller's class is not the collected heap.

### The standard library

`src/` cannot write `@nogc` until the pinned seed understands it. Until then a
checked-in list names the public functions that stay off the collected heap,
and CI compares it with the report.
[`regions-library-annotated`](../runtime/regions.md#tasks) replaces the list
with the annotation once the pin moves.

### What moved here

`nogc-report` and `nogc-annotation` take over `collector-fallback-report` from
[collector and barrier](../runtime/collector-and-barrier.md#tasks). It sat
behind the whole collector, and needs only placement.

### Rejected alternatives

- **`@nogc` on a block.** A function says the same thing, and `@unsafe do` is
  the only annotated block.
- **Judging `@nogc` by the best tier.** The same source would compile in one
  build and fail in another.
- **A chain of separate pages.** It has no limit, but every reader of the stack
  (the collector, a snapshot, an array over raw storage) would have to walk the
  chain, and a frame's mark would name a page as well as a depth.
- **A report of record constructions alone.** It would read as clean while
  arrays, strings and closures still fell back.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_nogc_placement["nogc-placement Place every kind of allocation"]
    nogc_sites["nogc-sites Decide a class for every allocating operation (R1)"]
    nogc_frame_growth["nogc-frame-growth Grow frame storage by pages (R3)"]
    nogc_destinations["nogc-destinations Build a fresh result in the caller's storage (R2)"]
  end
  subgraph phase_nogc_fallbacks["nogc-fallbacks Report and refuse fallbacks"]
    nogc_report["nogc-report Report every collected-heap fallback (R4)"]
    nogc_fact["nogc-fact Infer whether a function can use the collected heap (R5)"]
    nogc_annotation["nogc-annotation Refuse a fallback under @nogc (R5)"]
    nogc_library_list["nogc-library-list Hold the standard library to its list (R6)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  nogc_sites --> nogc_frame_growth
  nogc_frame_growth --> nogc_destinations
  nogc_destinations --> nogc_report
  nogc_report --> nogc_fact
  nogc_fact --> nogc_annotation
  nogc_annotation --> nogc_library_list
  spec_core_interpreter --> nogc_sites
```
<!-- /task-graph -->

## Tasks

- [ ] `nogc-placement` Place every kind of allocation (**PHASE**)
  - [ ] `nogc-sites` Decide a class for every allocating operation (R1)
    - Depends on spec: `core-interpreter`
    - In-process tests give an array, a map, a set, a built string, a closure and an `any` box that stays in its function a `NEW.FRAME` or a scalar replacement, and one of each that escapes a `NEW.GC` with its reason.
    - The lowering fails on an allocating operation with no decision, shown by an in-process test that removes one kind's rule.
    - A string in frame storage equals, hashes and sorts as an interned string with the same bytes, by an in-process test.
  - [x] `nogc-frame-growth` Grow frame storage by pages (R3)
    - A function that builds more than one page of frame objects keeps every object at its address and gives the pages back when it returns, by an in-process test that counts mapped pages across 1,000 calls.
    - An array in frame storage that grows past a page keeps its elements, and collecting at every allocation finds the references in every page, each by an in-process test.
  - [ ] `nogc-destinations` Build a fresh result in the caller's storage (R2)
    - Door: one-way: the calling convention and the image format gain a result destination.
    - One compiled function returns its value into the caller's frame and onto the collected heap, by an in-process test that reads the class of each result.
    - In-process tests cover a destination that aliases an argument, a result returned through two calls, and a panic partway through construction, which leaves no partial result visible.
- [ ] `nogc-fallbacks` Report and refuse fallbacks (**PHASE**)
  - [ ] `nogc-report` Report every collected-heap fallback (R4)
    - The compiler writes the fallback report for each idiomatic fixture, and `bench/gates/run --gate collector-fallbacks` reports a count in place of `unavailable`.
    - The report is the same with tier 2 on and off, by an in-process test.
  - [x] `nogc-fact` Infer whether a function can use the collected heap (R5)
    - In-process tests carry the fact through a direct call, an import, recursion and a generic call, and refuse an unknown call, an interface method and a function value.
  - [ ] `nogc-annotation` Refuse a fallback under `@nogc` (R5)
    - Door: one-way: `@nogc` on a function becomes public, and what it accepts cannot shrink later.
    - An in-process test refuses a function in which one site falls back and one whose callee falls back, each naming the site and the reason, with a `nupp explain` entry.
    - A call through an interface method or a function type declared `@nogc` passes, by an in-process test.
    - A function that allocates only frame storage passes, and its bytecode is the same with and without the annotation.
  - [ ] `nogc-library-list` Hold the standard library to its list (R6)
    - A checked-in list names every public standard library function whose report is empty, and an in-process test fails when one gains a fallback or a listed name is missing.
