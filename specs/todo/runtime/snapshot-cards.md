---
category: Runtime
---

# Track writes for snapshots

A store marks the card its object lies on, and a capture copies only what the
marks name. This spec builds the layout descriptions, the snapshot card table
and the page ranges on today's collector, so
[snapshot deltas](snapshot-policies.md#tasks) and
[`Region<T>`](regions.md) need not wait for the new one. The
[collector and barrier](collector-and-barrier.md) adds the collector's own
card table beside this one later. It follows the
[core interpreter](../compiler/core-interpreter.md) in the
[core rewrite](../planning/rewrite-core.md#phases), and builds
[dirty tracking](../../design/planning/rewrite-core/placement-and-collector.md#dirty-tracking).

## Requirements

- R1. Each type has one layout description, and every walk of an object reads
  only it, in every storage class.
- R2. Every store into a collected object or a held region marks the snapshot
  card its field lies on, scalar and vector stores included, while history is
  on.
- R3. With history and the start-up base off, a store does no extra test and
  maps no card table.
- R4. A capture takes the marks, an accepted one clears them and a failed one
  puts them back.
- R5. Large buffers and writable native borrows report the ranges written.
- R6. The collector reports each identity it frees while history is on.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### Layout descriptions

The lowering writes one layout description per type into the image: size,
alignment and the offsets of reference fields. A collected object's header
names its description, and a frame, region or owned object's description comes
from its slot or its frame layout table. Tracing, worker transfer and snapshot
walks call one walk over it.

### Snapshot cards

Each chunk maps one byte per card beside its slots, cards starting at 512
bytes. A store writes the byte of the card its field lies in, with no load or
test first, beside today's barrier. A held region's pages carry the same
table. Frame storage is part of a suspended task's frame, which a capture
walks whole, so its stores mark nothing.

While history and the start-up base are both off, every snapshot pointer names
one shared discard page, so the store stays unconditional. The discard page is
kept only if it costs less than testing the history flag on the same
workloads.

Card size and the discard page are measured again with the collector's own
table in place, by
[`collector-budgets-measured`](../performance/performance-tuning.md#tasks).

### Captures

A capture takes the dirty cards of every chunk and held region and the live
objects on them, by identity. Moderate untraced storage is compared byte for
byte against the preceding accepted capture, which the snapshot spec does. A
large buffer, from 64 KiB to start with and a measured parameter, gets its own
pages, which a capture write-protects. The first write to a page records its
4 KiB range and unprotects it. A writable native borrow dirties its borrowed
range when it ends. Wasm has no page protection, so there a large buffer is
compared byte for byte too.

### What moved here

| Here | From collector and barrier |
| --- | --- |
| `cards-layouts` | `collector-layout-descriptions` |
| `cards-tables` | The snapshot half of `collector-card-tables` |
| `cards-captured` | `collector-capture-cards` |
| `cards-page-ranges` | `collector-page-ranges` |
| `cards-freed-identities` | `collector-freed-identities` |
| `cards-discard-page` | `collector-discard-page-measured` |

Later tiers take the same store forms when they land, and
`collector-barrier-every-tier` still holds every tier to them.

### Rejected alternatives

- **Waiting for the new collector.** Marking a card needs no generations,
  slices or pacing.
- **Comparing every object at each capture.** It reads the whole heap to find
  what a one-byte store already knows.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_cards_stores["cards-stores Mark what each store changes"]
    cards_layouts["cards-layouts Walk every storage class by one layout description (R1)"]
    cards_tables["cards-tables Map a snapshot card table per chunk (R2, R3)"]
  end
  subgraph phase_cards_captures["cards-captures Give captures what changed"]
    cards_captured["cards-captured Take cards per capture and keep them on failure (R4)"]
    cards_page_ranges["cards-page-ranges Record dirty ranges for large buffers and native borrows (R5)"]
    cards_freed_identities["cards-freed-identities Report freed identities while history is on (R6)"]
    cards_discard_page["cards-discard-page Measure the discard page against a history test (R3)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  cards_layouts --> cards_tables
  cards_tables --> cards_captured
  cards_captured --> cards_page_ranges
  cards_page_ranges --> cards_freed_identities
  cards_freed_identities --> cards_discard_page
  spec_core_interpreter --> cards_layouts
```
<!-- /task-graph -->

## Tasks

- [ ] `cards-stores` Mark what each store changes (**PHASE**)
  - [ ] `cards-layouts` Walk every storage class by one layout description (R1)
    - Depends on spec: `core-interpreter`
    - The image carries one layout description per type, and an in-process test walks a frame, a region and a collected object of the same type and finds the same references through the one walk.
    - Tracing, worker transfer and snapshot walks of typed objects call that walk, and `childwalk.nupp` and `objectwalk.nupp` serve only today's object kinds.
  - [ ] `cards-tables` Map a snapshot card table per chunk (R2, R3)
    - Each chunk maps the table at one byte per 512-byte card, and an in-process test reads the expected card bytes after a scalar, a vector and a reference store into a collected object.
    - With history and the start-up base off, every chunk's snapshot pointer names the one discard page, and turning history on maps real tables, by an in-process test.
    - A minor collection of today's collector clears no snapshot card, by an in-process test that interleaves both.
- [ ] `cards-captures` Give captures what changed (**PHASE**)
  - [ ] `cards-captured` Take cards per capture and keep them on failure (R4)
    - A capture takes every chunk's dirty snapshot cards and the identities of the live objects on them, an accepted capture clears them, and a failed one puts them back, each by an in-process test.
  - [ ] `cards-page-ranges` Record dirty ranges for large buffers and native borrows (R5)
    - A buffer from 64 KiB gets its own pages, and after a capture write-protects them, the first write to a page records its 4 KiB range, shown by an in-process test on Linux, macOS and Windows.
    - A writable native borrow dirties its borrowed range when it ends, and where page protection is unavailable, as on Wasm, a large buffer falls back to byte comparison, each by an in-process test.
  - [ ] `cards-freed-identities` Report freed identities while history is on (R6)
    - While history is on, the sweep reports each identity it frees since the last capture, and with history off it records none, each by an in-process test.
  - [ ] `cards-discard-page` Measure the discard page against a history test (R3)
    - The phase PR records the parser, checker and game workloads on both machines with the discard page and with a history-flag test, and the faster stays.
