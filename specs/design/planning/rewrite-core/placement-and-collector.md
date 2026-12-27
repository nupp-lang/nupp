---
repo: nupp
category: Runtime
---

# Placement and collector

Every allocation site gets a storage class when it is compiled, and the
collected heap holds only what no proof could place anywhere else. This record
decides the storage classes, the write barrier, the collector, and the rules
that keep collection invisible to programs, replays and snapshots.

```nupp:fragment
local function nearest(world: World, at: Vec2): Entity?
    local hits: Array<Entity> = {}
    world:query(at, hits)
    return closest(hits, at)
end
```

`hits` never escapes: `query` does not retain its argument, and `closest`
returns an element rather than the array. The array is placed in `nearest`'s
frame and freed when the frame returns, in the interpreter, in stencil code
and in optimized code alike. The `Entity` records it holds were allocated
elsewhere and stay where they are.

## Design

### Storage classes

| Class | Holds | Freed | Traced |
| --- | --- | --- | --- |
| Unboxed | A value that needs no identity: scalars, structs, scalar-replaced records | Never allocated | No |
| Frame | A value that does not outlive its function | When the frame returns | Its managed fields are roots |
| Region | A value that does not outlive a scope: a request, a frame of a game, a level | When the scope ends, all at once | Its managed fields are roots |
| Owned | An affine value with `__drop` or `__close` | At its cleanup, exactly once | No |
| Shared | A deeply immutable graph frozen at run time, read by every worker | When the last handle to it is released | No |
| Collected | Everything no proof places above | By the collector | By its type's layout |

The classes are ordered. A site takes the first class its proof admits, and an
unproven site takes the collected heap. Placement fails closed: an unresolved
alias, an unknown callee or an effect summary that widened to `top` keeps the
allocation on the collected heap, as allocation elimination
already requires.

### Placement in bytecode

The checker decides placement from types, ownership and the effect facts it
already infers: `escapes` and `returns` aliases say whether a value outlives a
call, `allocates` and `suspends` say what a callee may do while the value is
live. The decision is an operand of the allocation opcode in the
[typed bytecode](typed-bytecode.md), so every tier honors it: the interpreter
running code loaded at run time on a console, stencil code, and optimized
code built ahead of time or by the JIT.

Optimized code adds what only it can do. The
optimizing tier runs partial
escape analysis over the graph: a value that escapes on some paths stays
virtual and is materialized on the collected heap only on the path where it
escapes. Materialization keeps identity and follows the recovery contracts
that [handlers and staging](handlers-and-staging.md) owns.

A function that returns a fresh value builds it in storage its caller chose, so
a helper's result can take the caller's frame or region. The
[`nogc` spec](../../../todo/compiler/nogc.md) builds this in the bytecode, for
every kind of allocation.

A record whose type has a restore policy always takes the collected heap, in
any function and inside any other record. A save finds a policy by the type of
an object it walks, and words in a frame or a region name no type. `@nogc`
refuses such a construction with that reason.

Owned storage carries a value the checker proves uniquely owned. Consuming one
through `takes` and building a value of the same layout reuses its memory, as
stage A4b of allocation elimination describes.

`@nogc` on a function is a compile-time check like `@noalloc`. It admits every
class but the collected heap, so a frame function may allocate frame and region
storage and still be refused the moment one site falls back. It changes no
code. The compiler reports each fallback with its reason, whether or not a
region asks for the guarantee.

The check covers the function's body and everything it calls. It reads the
bytecode's placement alone, so its answer never depends on the tier.

### Regions

A program names a region by owning a `Region<T>`, a value whose drop frees
everything in it at once. Level-scoped data is a region held in a field and
dropped when the level unloads. Frames already live in arenas, so frame and
region data survive suspension. Nothing on the collected heap may reference a
region's values, as [Pointer direction](#pointer-direction) says.

A function needs no region for memory that dies with it: that is frame storage.
`Region<T>` is the only public name for arena storage, and it replaces
`bytes.allocator`. The [regions spec](../../../todo/runtime/regions.md) builds
it and lists the questions the owner has not answered.

### Pointer direction

A collected object never points into frame, region or owned storage. Frame,
region and owned objects may point at collected objects, and the collector
scans them as roots. The checker enforces the rule with the same `escapes`
facts placement uses: storing a frame or region value into a collected object
is an escape, so the value is placed on the collected heap instead. A region
object with managed fields registers its range as a root while the region is
open, as runtime records do under
[runtime contracts 4.14](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#4-collector).

This raises the allocation-elimination rule that an arena address is never
passed as an ordinary managed value from a runtime convention to a type rule.

### Write barrier

Every store of a field into a collected object runs one barrier. It marks the
card the field lies in, in a side table each chunk maps beside its slots: one
byte per card, written with no load or test first. The header's `flags` byte has no free bit, so no mark lives in the header.

A chunk keeps two card tables. The collector's table records old objects that
may hold young references and replaces the per-object remembered list and the
card bits of large old tables. The snapshot table records objects changed since
the last accepted capture. A minor collection clears the first and a capture
clears the second, so neither can lose the other's marks. Only code compiled
for recording or rewind writes the snapshot table, and other code carries no
store and no test for it, as
[snapshot cards](../../../todo/runtime/snapshot-cards.md#when-stores-mark) says.

Card size is a measured parameter that starts at 512 bytes. A delta capture
copies every live object on a dirty snapshot card.

While a marking cycle runs, the same store also greys a white child stored into
a black parent, the insertion barrier of runtime contracts 4.2. The collector
owns the "barrier needed" state that 4.8a anticipates.

### Barrier elision

The typed store opcode knows the field's type and the object's storage class,
so the compiler emits the barrier only where it can matter.

| Store | Collector card | Snapshot card |
| --- | --- | --- |
| Reference into an old collected object | Yes | While history is on |
| Reference into an object allocated since the last safepoint | No | While history is on |
| Scalar into a collected object | No | While history is on |
| Any store into a region | No | While history is on |
| Any store into frame or owned storage | No | No |
| Any store into untraced space | No | See [Dirty tracking](#dirty-tracking) |

An object allocated since the last safepoint is young by construction, and no
collection can have run between its allocation and the store. Scalar stores
reaching the snapshot card closes the gap the snapshot design records, that
the generational barrier "sees only reference stores".

### Untraced space

Objects with no references inside are allocated in chunks the collector never
scans: `Array`, `Map` and `Set` of scalars or plain-data structs, strings, which
are immutable UTF-8 with no references, and plain-data structs on their own.
They are collected when unreachable and counted in the heap's bytes. A
collection type's layout decides its tracing, so `Array<f32>` costs nothing to
trace and `Array<Entity>` traces its references and nothing else.

### Dirty tracking

Snapshot deltas find what changed without asking the barrier for everything:

- Small collected objects and objects in a region: the snapshot card table. A
  region's pages carry their own.
- Numeric columns and moderate untraced storage: compare against the preceding
  accepted capture on the same branch, byte for byte, so a value that returns
  to its keyframe value still emits a change.
- Large byte buffers: 4 KiB dirty ranges by page protection, which costs no
  store.
- Writable native borrows: mark the borrowed range, or dirty the whole
  allocation.

Snapshot cards land before the collector, in
[their own spec](../../../todo/runtime/snapshot-cards.md). A region's object is
identified by the region's serial and its offset. A region dropped while
history is on keeps its last state until that history is evicted.

These are the snapshot design's own tiers. This record moves the first onto the
shared barrier.

### Collector

The collector is precise, non-moving and generational, one heap per worker,
with no other thread mutating a heap. Generations use sticky mark bits: an
object's age lives in its header, a minor collection marks from the roots and
the dirty collector cards, and a young object left unmarked returns to its
size class. Old objects are marked and swept by full collections.

Objects never move. The snapshot identity of
[runtime contracts 4.15](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#4-collector)
is a slot address plus that slot's reuse count, and foreign borrows hold raw
addresses, so a moving nursery would break both. Memory comes in 256 KiB chunks
aligned to themselves and divided into size classes, with free lists kept per
page so a page's allocations stay together.

Minor collections are rare, because placement removes the short-lived objects
a nursery exists for. Fragmentation in a heap that never compacts is answered
by placement too: data that lives as long as a level goes in a region.

### Old-generation marking

Full collections mark incrementally, in slices of fixed length that the host
schedules at a point it chooses in each frame, as Metronome schedules its
collector by time. The host owns the scheduling decision, as it does for
suspension. Slicing works on consoles and Wasm, where a helper thread may not
exist. A concurrent marker on a helper thread is a later decision with its own
measurements.

Pacing counts collected-heap bytes only. Frame, region and owned storage are
outside it. A cycle starts when allocation since the last cycle passes a
threshold derived from the live bytes at the end of the previous one, as 4.10
does today, and each slice pays down that debt.

### Safepoints

A poll stays only where something can need it:

- every allocation on the collected heap;
- the back edge of a loop that allocates on the collected heap or may suspend;
- the back edge of a loop with no static trip bound, so a capture or
  cancellation request waits at most one iteration;
- `CHECKPOINT`, `PARK`, `RESUME` and the return from a host service call.

A counted loop that neither allocates on the collected heap nor suspends has no
poll. A capture or cancellation request reaching it waits for the loop to
finish. This amends 4.4, under which compiled code polls at every back edge.

### Frozen start-up region

Comptime results, assets and the state a program builds at start-up go into a
frozen region written into the image. Its objects are deeply immutable, so none
points into a mutable heap. The collector never traces it and no store reaches
it, so it needs no barrier. Every worker maps it read-only and shares it. A
durable save refers to its objects by identity instead of storing them, which
makes it the snapshot's start-up base.

The [typed bytecode](typed-bytecode.md) image format holds the region in the
snapshot's typed encoding, so one encoder writes images, saves and comptime
results.

### Shared immutable heap

`freeze` copies a deeply immutable graph once, out of the worker's collected
heap into one shared arena, and returns a handle to its root. Every worker
reads the same objects. No store reaches them, so they need no barrier, and no
worker's collector traces them: a handle is a leaf to the collector that
finds it.

The arena is freed as a unit when the last handle is released. Only handles
carry counts, adjusted atomically when one is copied, sent or dropped, never
on a read, and objects inside the arena carry none, so a cycle inside one
graph costs nothing. A graph may hold handles to other frozen graphs and
references into the start-up region, never into a mutable heap. A handle held
by a collected object is released when the collector finds that object dead,
without running application code, so release timing stays unobservable. A
save stores each graph a worker reaches once, by identity, the way it stores
the start-up region.

This is Pony's `val` sharing ([Clebsch et al.](#sources)) with the freeze
proved by the checker instead of a capability on every reference.

### Worker heaps

Each worker owns its heap and collects it on its own thread. A collected value
crossing to another worker is copied, and the destination rebuilds its
identity and sharing. An owned value moves: its storage is outside every
collected heap, so the sender gives it up and the receiver takes it with no
copy. Start-up data and frozen graphs are shared, never copied. No reference crosses from one
collected heap to another.

### Unobservable collection

A program cannot tell when the collector ran. Replay from inputs depends on
it: collection timing differs between runs and between tiers, because
optimized code removes allocations the interpreter makes, so anything a program
could observe about a collection would make a replay diverge.

- No finalizer runs application code. `__gc` is retired, and native resources
  are reclaimed without reentering the program.
- A weak reference is cleared only at a deterministic point, a capture or a
  keyframe, or the state holding it is excluded from replayable state.
- Hashing, ordering and iteration never depend on an address. A map or set
  iterates in an order fixed by its keys, its hash seed and its operations,
  and the seed is captured state.
- Collector statistics are diagnostics. A program that branches on them has no
  replay guarantee.

### Weak references

The collector offers one weak-reference primitive, and weak collections are
library types over it. Ephemerons are added only if a weak map needs them.
Runtime-internal weak tables, such as the intern table, keep the read barrier
and the epoch rule of runtime contracts 4.12.

### Snapshots and collection

A capture walks from the roots, so marks in progress and objects not yet swept
never reach it. A restore starts the collector fresh: every restored object is
old and no cycle is running. Deletions between keyframes need no record: an
object unreachable once a delta is applied is garbage in the restored heap.

### Layout descriptions

Each type has one layout description: how many reference words and how many raw
words it has, references first. Tracing, worker transfer and snapshot walks all
read it, in every storage class, so a suspended coroutine's frame and region
objects are walked the same way as collected ones.

### Budgets

| Budget | Target |
| --- | --- |
| Capture pause, 10,000-entity fixture at 60 Hz | Under 2 ms p99 and 5 ms maximum, keyframes included |
| Marking slice | A fixed length the host sets, measured so that pause and slice fit the frame's headroom |
| Barrier cost with history off | One byte store per store into a collected object, measured on the parser, checker and game workloads |
| Barrier cost with history on | The snapshot mark added, measured on the snapshot baseline fixture |
| Fallbacks | Zero collected-heap fallbacks on the hot paths of the idiomatic fixtures, with no annotation |

These are eventual targets, reported by the gates in
[the rewrite plan](../../../todo/planning/rewrite-core.md#gates), and no phase
waits on one. Collector and barrier builds the collector side of this record.

### Changes to existing records

| Record | Section | Change |
| --- | --- | --- |
| [Runtime contracts](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#4-collector) | 4.4 | Changed by [Safepoints](#safepoints) |
| Runtime contracts | 4.8a | Realized by the collector card table |
| Runtime contracts | 4.9 | Changed: no generational nursery moves objects, so ordinary objects never move either |
| Runtime contracts | 4.10 | Changed: pacing counts collected-heap bytes only, and slices are host-scheduled |
| Runtime contracts | 4.12 | Kept for runtime-internal weak tables. Public weak references follow [Weak references](#weak-references) |
| Runtime contracts | 4.1, 4.2, 4.14, 4.15 | Kept |
| [Snapshots, rewind and Tecs](../../runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#incremental-representation) | Incremental representation, dirty tracking item 1 | Changed: the "changed since last capture" mark is the snapshot card table, set by every store including scalar stores |
| Snapshots, rewind and Tecs | Identity | Added: a region's object is named by its region's serial and its offset, and history keeps a dropped region's last state |
| Snapshots, rewind and Tecs | Identity, dirty tracking items 2 and 3, keyframes off the game thread | Kept |

### Rejected alternatives

- **A copying nursery.** It gives bump allocation and cheap death to objects
  that die young, but placement removes most of those, and moving would break
  snapshot identity and foreign borrows. Blackburn, Cheng and McKinley found
  that copying nurseries improve the running program's locality, so the
  non-moving heap's locality is measured on the game and compiler workloads
  rather than assumed.
- **Elimination as a pass over the graph only.** That is today's plan. Only
  optimized code would benefit, and the interpreter and stencil code would
  allocate every object on the collected heap.
- **A mark in the object header.** The `flags` byte is full, and a header word
  costs 8 bytes per object, which the identity measurements in 4.15 already
  rejected.
- **Reference counting as the fallback.** It cannot reclaim cycles without a
  tracing backup, and its count updates cost more than a card store on the
  write-heavy game world.
- **Region inference over the whole program.** Region systems that infer every
  lifetime leak through regions that live too long, as the retrospective on
  them records. Nupp's regions are values the program owns, and inference
  declines to the collected heap instead of widening a region.
- **Clearing weak references whenever the collector runs.** It makes replay
  diverge between runs and between tiers.

### Sources

Placement and regions:

- Tofte and Talpin, "Region-Based Memory Management", *Information and
  Computation* 132(2), 1997.
- Hallenberg, Elsman and Tofte, "Combining Region Inference and Garbage
  Collection", PLDI 2002. The closest prior design: regions where they are
  proven, collection for the rest, and the dangling-pointer problem between
  them.
- Elsman and Hallenberg, "Integrating Region Memory Management and Tag-Free
  Generational Garbage Collection", *Journal of Functional Programming* 31,
  2021.
- Tofte, Birkedal, Elsman and Hallenberg, "A Retrospective on Region-Based
  Memory Management", *Higher-Order and Symbolic Computation* 17(3), 2004.
- Grossman, Morrisett, Jim, Hicks, Wang and Cheney, "Region-Based Memory
  Management in Cyclone", PLDI 2002.
- Arvidsson, Castegren, Clebsch, Drossopoulou, Noble, Parkinson and Wrigstad,
  "Reference Capabilities for Flexible Memory Management", OOPSLA 2023
  (PACMPL 7).
- Reinking, Xie, de Moura and Leijen, "Perceus: Garbage Free Reference
  Counting with Reuse", PLDI 2021.

Escape analysis:

- Choi, Gupta, Serrano, Sreedhar and Midkiff, "Escape Analysis for Java",
  OOPSLA 1999.
- Stadler, Würthinger and Mössenböck, "Partial Escape Analysis and Scalar
  Replacement for Java", CGO 2014.

Barriers and tracing:

- Zee and Rinard, "Write Barrier Removal by Static Analysis", OOPSLA 2002.
- Blackburn and Hosking, "Barriers: Friend or Foe?", ISMM 2004.
- Yang, Blackburn, Frampton and Hosking, "Barriers Reconsidered, Friendlier
  Still!", ISMM 2012.
- Appel, "Runtime Tags Aren't Necessary", *Lisp and Symbolic Computation*
  2(2), 1989.
- Goldberg, "Tag-Free Garbage Collection for Strongly Typed Programming
  Languages", PLDI 1991.
- Boehm and Weiser, "Garbage Collection in an Uncooperative Environment",
  *Software: Practice and Experience* 18(9), 1988. Pointer-free allocation that
  is never scanned.
- Jones, Hosking and Moss, *The Garbage Collection Handbook*, second edition,
  2023. Card marking, generations and incremental collection.

Non-moving generational collection and allocation:

- Demers, Weiser, Hayes, Boehm, Bobrow and Shenker, "Combining Generational
  and Conservative Garbage Collection: Framework and Implementations", POPL
  1990. Sticky mark bits.
- Blackburn and McKinley, "Immix: A Mark-Region Garbage Collector with Space
  Efficiency, Fast Collection, and Mutator Performance", PLDI 2008.
- Zhao, Blackburn and McKinley, "Low-Latency, High-Throughput Garbage
  Collection", PLDI 2022.
- Leijen, Zorn and de Moura, "Mimalloc: Free List Sharding in Action", APLAS
  2019.
- Ungar, "Generation Scavenging: A Non-disruptive High Performance Storage
  Reclamation Algorithm", SDE 1984.
- Blackburn, Cheng and McKinley, "Myths and Realities: The Performance Impact
  of Garbage Collection", SIGMETRICS 2004.

Incremental marking:

- Bacon, Cheng and Rajan, "A Real-Time Garbage Collector with Low Overhead and
  Consistent Utilization", POPL 2003.
- Yuasa, "Real-Time Garbage Collection on General-Purpose Machines", *Journal
  of Systems and Software* 11(3), 1990.
- Dijkstra, Lamport, Martin, Scholten and Steffens, "On-the-Fly Garbage
  Collection: An Exercise in Cooperation", *Communications of the ACM* 21(11),
  1978.

Worker heaps, frozen data and weak references:

- Doligez and Leroy, "A Concurrent, Generational Garbage Collector for a
  Multithreaded Implementation of ML", POPL 1993.
- Johansson, Sagonas and Wilhelmsson, "Heap Architectures for Concurrent
  Languages Using Message Passing", ISMM 2002.
- Domani, Goldshtein, Kolodner, Lewis, Petrank and Sheinwald, "Thread-Local
  Heaps for Java", ISMM 2002.
- Clebsch, Franco, Drossopoulou, Yang, Wrigstad and Vitek, "Orca: GC and Type
  System Co-Design for Actor Languages", OOPSLA 2017.
- Westrick, Arora and Acar, "Entanglement Detection with Near-Zero Cost",
  ICFP 2022, and Arora, Westrick and Acar, "Provably Space-Efficient Parallel
  Functional Programming", POPL 2021: per-task heaps collected locally under
  fork-join parallelism.
- Sivaramakrishnan, Dolan, White, Jaffer, Kelly, Sahoo, Parimala, Dhiman and
  Madhavapeddy, "Retrofitting Parallelism onto OCaml", ICFP 2020 (PACMPL 4).
- Yang, Campagna, Ağacan, El-Hassany, Kulkarni and Newton, "Efficient
  Communication and Collection with Compact Normal Forms", ICFP 2015.
- Hayes, "Ephemerons: A New Finalization Mechanism", OOPSLA 1997.
