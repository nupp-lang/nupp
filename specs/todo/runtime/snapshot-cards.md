---
category: Runtime
---

# Track writes for snapshots

In code compiled for recording or rewind, a store marks the card its object
lies on, and a capture copies only what the marks name. Other code carries no
mark. This spec builds the layout descriptions, the snapshot card table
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
- R2. While marking is on, every store into a collected object or a held region
  marks the snapshot card its object's header lies on, scalar and vector stores
  included. A store of the value already there marks it too.
- R3. While marking is off, a store in the program's code does no extra test
  and no extra write, no card table is mapped, and the code is the same bytes
  as in a compiler without snapshot cards.
- R4. A capture takes the marks, an accepted one clears them and a failed one
  puts them back. What a capture took stays readable after the next one clears
  its own marks.
- R5. Large buffers report the ranges written, and one C can write is reported
  whole.
- R6. The collector reports each identity it frees while history is on.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.

## Design

### Layout descriptions

A type's description is two counts: its reference words and its raw words. The
lowering puts every reference first and makes each field a word, so the counts
give the size and where each reference is. The image carries them in each
instruction that allocates the type and in each typed signature that names it.
A collected object's header holds them as what it traces and its size, and a
frame, region or owned object's as its layout word.

`nupp.runtime.core.storagelayout` reads the counts from an object of any class.
Captures, saves and copies to another worker ask it. The collector traces a
collected object by the count in its header. It scans a task's data stack word
by word, because a stack also holds arrays and tables' backing, and a raw word
there can keep an object alive but never free one.

### Snapshot cards

While marking is on, each chunk maps one byte per card beside its slots, cards
starting at 512 bytes. A card stands for the objects whose headers lie in it, so
a store marks the card of its object's header wherever its field lies, and one
card names everything a capture has to copy. A chunk's header holds the address
of its table, so a marking store loads that and writes one byte. A large object
has its own mark in the prefix before its header. A held region's pages carry
the same table. Frame storage is part of a suspended task's frame, which a
capture walks whole, so its stores mark nothing.

An allocation marks the new object, so what was made since the last capture is
on the cards as well.

### When stores mark

Marking is on while a program records or keeps history to rewind. The bytecode
is the same either way, and an ordinary program runs the code it runs today:

- **A store with a barrier**, of a reference or into a table, already tests one
  byte of the heap for a running collection. Marking is another bit of that
  byte, so such a store tests nothing more while it is off.
- **A store of a raw word** has no barrier and no test. While marking is on, the
  interpreter's dispatch table sends those opcodes to a handler that marks the
  object and then runs the ordinary one. No opcode is added.
- **Stencils and optimized code** take the mark as an option of compiling a
  function. The stitcher puts a stencil that marks before each such store.
- **Code compiled ahead of time** takes the option from the build. A program
  built without it drops its native code when it turns marking on, and its
  tiers compile the marking form.
- **A runtime function that stores**, such as one that fills a table, reads
  the flag once for each call. It is outside the program's compiled code.

Turning marking on in a running program happens at a safepoint. It maps the
card tables, changes the dispatch table and retires the functions compiled
without marks, as [invalidation](../compiler/optimizing-tier.md#tasks) retires
code whose assumptions changed. A frame still inside such a function leaves it
at its next poll, call or return and never re-enters it. The frame that turns
marking on is the only one that can be inside such code then, so a program does
it from a function of its own, and marks are complete once that returns. The
first capture afterward is a full one. Turning
marking off goes the same way back.

Card size is measured again with the collector's own table in place, by
[`collector-budgets-measured`](../performance/performance-tuning.md#tasks).

### Captures

A capture takes the dirty cards of every chunk and held region and the live
objects on them, by identity, into a list of its own. It clears a card only once
its objects are on the list, and the list stays as it was while later captures
clear theirs, so a consumer such as the debugger's history can read it any time
later. A capture that fails gives its list back, which marks those objects
again. The objects the collector freed since the last accepted capture are a
second list, which the heap keeps until the capture is accepted. Moderate
untraced storage is compared byte for byte against the preceding accepted
capture, which the snapshot spec does.

A large buffer, from 64 KiB to start with and a measured parameter, has a table
with a byte for each 4 KiB page. Every write the runtime makes into its bytes
marks the pages it touches, and a capture is told the changed ranges. The table
is made once a capture has the whole buffer, so one that can't be made costs a
copy of the buffer and never loses a write.

A write C makes is seen by no store, and C may keep a pointer after the call
that lent it. So a buffer whose address C was ever given counts as changed at
every capture, and its bytes are compared with the preceding capture's. Compiled
code that writes a buffer directly marks its page the same way, inline.

### What moved here

| Here | From collector and barrier |
| --- | --- |
| `cards-layouts` | `collector-layout-descriptions` |
| `cards-tables` | The snapshot half of `collector-card-tables` |
| `cards-captured` | `collector-capture-cards` |
| `cards-page-ranges` | `collector-page-ranges` |
| `cards-freed-identities` | `collector-freed-identities` |

Later tiers take the same store forms when they land, and
`collector-barrier-every-tier` still holds every tier to them.

### Rejected alternatives

- **Waiting for the new collector.** Marking a card needs no generations,
  slices or pacing.
- **A store that always marks, into a page nobody reads while history is off.**
  Every program would pay for a store that only rewind uses.
- **A test of the history flag at each store of a raw word.** It is a load and a
  branch on the same path.
- **The card of the field.** An object wider than a card would have marks on cards
  that hold none of its header, and a capture would search back for the object.
- **Marking forms of the opcodes.** They need numbers, stencils and verifier rules
  of their own, for what one handler in the dispatch table does.
- **Write-protecting a large buffer's pages.** It needs a fault handler on each
  platform that works beside a debugger's and the program's own, the system
  refuses to read a file or a socket into a protected page, and Wasm has no page
  protection. The runtime's writes already go through a few functions.
- **Marking a borrowed range when the borrow ends.** C can keep the pointer.
- **Comparing every object at each capture.** It reads the whole heap to find
  what a one-byte store already knows.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_cards_stores["cards-stores Mark what each store changes"]
    cards_layouts["cards-layouts Walk every storage class by one layout description (R1)"]
    cards_tables["cards-tables Map a snapshot card table per chunk (R2)"]
    cards_marking_option["cards-marking-option Mark only in code compiled for it (R3)"]
  end
  subgraph phase_cards_captures["cards-captures Give captures what changed"]
    cards_captured["cards-captured Take cards per capture and keep them on failure (R4)"]
    cards_page_ranges["cards-page-ranges Record dirty ranges for large buffers (R5)"]
    cards_freed_identities["cards-freed-identities Report freed identities while history is on (R6)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  cards_layouts --> cards_tables
  cards_tables --> cards_marking_option
  cards_marking_option --> cards_captured
  cards_captured --> cards_page_ranges
  cards_page_ranges --> cards_freed_identities
  spec_core_interpreter --> cards_layouts
```
<!-- /task-graph -->

## Tasks

- [ ] `cards-stores` Mark what each store changes (**PHASE**)
  - [ ] `cards-layouts` Walk every storage class by one layout description (R1)
    - Depends on spec: `core-interpreter`
    - An in-process test reads the same two counts from a frame, a region and a collected object of the same type, and the collector's walk of the collected one finds exactly the references they name.
    - Captures, saves and worker copies of typed objects read a type's counts through `storagelayout` alone.
  - [ ] `cards-tables` Map a snapshot card table per chunk (R2)
    - While marking is on, each chunk maps the table at one byte per 512-byte card, and an in-process test reads the expected card bytes after a scalar, a vector and a reference store into a collected object.
    - A minor collection of today's collector clears no snapshot card, by an in-process test that interleaves both.
  - [ ] `cards-marking-option` Mark only in code compiled for it (R3)
    - With marking off, no chunk maps a card table, and an in-process test finds every conformance function's bytecode and compiled code the same bytes whether the compiler was asked for the marking form of another function or not. The phase PR records that they, and the ordinary dispatch table's handlers, are also the same bytes at its merge base and its head.
    - With marking on, a randomized in-process test finds every store of the interpreter, of each compiled tier on `main` by then and of the runtime's own functions on a dirty card.
    - Turning marking on inside a running loop retires the function's code at its next poll, the first capture afterward is full, and a store on either side of the switch reaches a capture, each by an in-process test.
    - The phase PR records the parser, checker and game workloads with marking off and on.
- [ ] `cards-captures` Give captures what changed (**PHASE**)
  - [ ] `cards-captured` Take cards per capture and keep them on failure (R4)
    - A capture takes every chunk's dirty snapshot cards and the identities of the live objects on them, an accepted capture clears them, and a failed one puts them back, each by an in-process test.
  - [ ] `cards-page-ranges` Record dirty ranges for large buffers (R5)
    - After a capture has a buffer of 64 KiB or more, the next one is told the 4 KiB ranges written since and nothing else, and a failed capture gives its ranges back, each by an in-process test.
    - A buffer whose address C was given, before marking was on or after, is reported whole at every capture until it is freed, by an in-process test.
    - A randomized in-process test finds every write into a buffer, by the interpreter, compiled code, a copy, a fill, a byte buffer's commit and a file or socket read, in a reported range.
  - [ ] `cards-freed-identities` Report freed identities while history is on (R6)
    - While history is on, the sweep reports each identity it frees since the last capture, and with history off it records none, each by an in-process test.
