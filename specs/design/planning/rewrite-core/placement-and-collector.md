---
repo: nupp
category: Runtime
---

# Storage and reclamation without a garbage collector

Nupp has no garbage collector in the target language or runtime. The compiler
infers who keeps a value alive and emits the operations that end its lifetime.

```nupp:fragment
local function nearest(world: World, at: Vec2): Entity?
    local hits: Array<Entity> = {}
    world:query(at, hits)
    return closest(hits, at)
end
```

If `query` keeps no reference to the array and `closest` returns an element,
`nearest` can drop the buffer on return. The entity may still be live in the
world. If either callee changes what it retains, callers get a new storage
plan without edits to the source.

## Design

**Decision of 29 December 2026.** This replaces the generational collector,
the opt-in `@nogc` effect and the collector-free target switch in the core
rewrite. It applies to the compiler itself, language server, libraries,
loaded code and both execution modes. The current runtime still collects.
The implementation order is in the
[core plan](../../../todo/planning/rewrite-core.md#phases). The
[compiler and language server examples](../ownership-evidence.md#two-ownership-decisions)
show where a move suffices and where sharing survives.

Ordinary programs declare neither lifetimes nor storage classes. They need no
`Owned<T>` wrapper, `own()` call, region handle or function annotation to
return, store or share a value. Resource cleanup, a writable borrow and an
explicitly bounded region remain useful contracts. `@noalloc` still forbids
allocation. A heap allocation can have a precisely known owner.

The decision trades periodic discovery of dead objects for proof work
during compilation and explicit work on the paths that change ownership.
It removes collector pauses and scanning from the target. A large final
release can still stall a frame. A shared graph can cost more to mutate
than it does today, and a coarse region can keep too much live. Count those
costs before claiming a throughput or latency win.

### What counts as a collector

A conforming build never searches from roots to discover garbage, marks or
sweeps, reconstructs the heap graph in batches, or runs a cycle detector to
find what can die. No dynamic call, failed proof, allocation limit, plugin,
debug setting or choice of executor turns one on. A reference count on an
independently shared owner is allowed. Releasing its last claim executes a
known destructor. Walking the outgoing fields of a dying value to drop them
is bounded by the ownership it releases.

Snapshots, serialization and explicit copies may walk the graph the caller
requested. Those walks decide what to save or copy. Turning history off
cannot change when the program releases its owners. A diagnostic oracle
may compare a test run against a tracing implementation out of process.
Shipping code cannot rely on it.

### Values and identity

The programmer decides which mutations are visible. See the
[language rules](language-core.md#records-structs-and-interfaces) for copies,
places and interfaces.

```nupp:fragment
local struct Position
    line: integer
    column: integer
end

local record Cursor
    at: Position
end

local a = Cursor(at = Position(line = 1, column = 2))
local b = a
local p = b.at
p.column = 8
b.at.line = 9
print(a.at.line, a.at.column) -- 9, 2
```

Copying a struct copies each field by its own semantics. Two copies can hold
the same record or array. A reference into a field cannot outlive the owner
of the storage. The compiler can pass a large value by address if neither
mutation through an alias nor retention can expose the missing copy. A record
whose identity never becomes observable can disappear altogether.

### Storage classes

Stack and heap are implementation choices. A frame allocates in nesting
order, a region releases a set together and a separately allocated owner can
survive both. A task can keep its stack in pages obtained from the heap.
Suspension keeps those pages live without making them globally owned.

| Placement | Typical use | End of storage |
| --- | --- | --- |
| Scalar or inline | A range, token index or unobserved point | Last use or containing value's drop |
| Frame | Local buffer or call-only closure | Exit or unwind of the activation |
| Iteration | Scratch unique to one pass | Every edge leaving that pass |
| Caller result | Fresh return or nested builder | Destination owner's drop |
| Region | One revision's private syntax data | Last claim on that region |
| Unique allocation | Escaping record with one owner | Move onward or drop |
| Shared allocation | Independently retained object or region | Last strong release |
| Lasting | Interned value the program never lets go of | Exit of the program |
| Frozen | Image constant or immutable shared data | Image unload or last external claim |

See [cycles](#cycles) for the types that are lasting, and until when.

A proven internal edge has no owner slot, count, publication hint, write
log or destructor of its own. A field may still need a store for its value,
a history mark, or cleanup for an independently owned payload. Reference
counts belong only on boundaries with independent lifetimes. No count is
updated for an ordinary read or a borrow covered by a live owner.

### Placement in bytecode

Extend the existing checker, effect summaries, typed lowering, placement
report, handlers and image verifier. Do not build another source compiler.
Both executors consume one verified plan. See
[portable typed IR](typed-bytecode.md#placement-in-the-bytecode).

1. Build control flow including exceptional exits, cancellation, captures,
   callback calls, suspension and stores through aliases. Track values and
   places separately. Distinguish the identity of a cell from its payload.
2. Infer a summary for each function. For every parameter and projected
   field record reads, writes, replacement, escape to a receiver, retention
   by a closure or task, and aliases in each result. Distinguish a fresh
   return from a returned argument. Include globals and exceptional returns.
3. Solve recursive call groups to a fixed point. Join the possible effects
   of interface implementations and callbacks. Unknown keys merge into a
   summary for the whole container. Invalidate dependent callers when an
   imported summary changes, even if its source type stays the same.
4. Compute last uses and which owner must outlive which reference. Prefer
   elimination and bounded storage. Forward the caller's destination through
   builders. Move a unique result or retain the smallest independently
   shared owner when aliases escape. Reject an unsafe borrow in the plan
   and retry with stable storage before publication.
5. Emit moves, retains, replacements, drops and unwind actions on the
   appropriate control-flow edges. Verify initialization, transfer, lifetime
   and cleanup on all paths, including a partially initialized return.
   Missing proof metadata never licenses a shorter lifetime.

A logical claim can move through several block parameters without
changing any runtime count. A second independent holder needs its own
claim. See the [cache example][cache] for the verified obligations on
each selected edge and the invalid variants.

[cache]: ../../compiler/portable-ir-examples.md#ownership-verification

For the diagnostic trail, see the
[compiler spec](../../../todo/compiler/nogc.md). Source location, the first
use that prevents a cheaper placement, the imported fact and the eventual
destination belong in the report. Count executed destinations separately.

### Pointer direction

A borrowed edge is valid only while its owner is necessarily live. A longer
lived location cannot hold a borrow into a shorter lived one. Build directly
in the proper destination, transfer ownership or acquire an independent
claim before the store. A later discovery that a value escapes cannot leave
a borrowed address behind. Growth either preserves the exposed address or
uses a stable indirection from the start.

On replacement, prepare the incoming claim before releasing the old one.
Self-assignment, two fields that alias, overlapping copies and a failed
allocation must preserve the old value until commit. On failure unwind
exactly the initialized portion. A move invalidates its source obligation.
At a control-flow join each incoming path accounts for the same live
obligations or supplies its own cleanup.

### Cycles

Reference counting alone leaks a pair of records that keep each other alive.
An inferred owner can contain arbitrary cycles. Internal links then carry no
counts. For example, a syntax node can point to its definition and back to
the node. A reader outside that graph holds the owner. Dropping the last
reader releases the graph, including releases to other owners, once.

Between independently reclaimed owners, strong edges must be acyclic. Prove
that by construction or owner order. Where a back edge is possible, choose
a common bounded owner before publication. An edge declared weak by the
program or an internal index with a proven live parent may break a cycle.
Never weaken a strong user reference or copy a mutable record to make a
proof succeed.

A plugin can store an older object into a newer one and later reverse the
relationship. A positive count does not prove that store safe. The dynamic
boundary needs a verified retention contract or a checked owner order.
Check before committing the mutation. An incompatible loaded unit or
foreign operation fails admission before it can expose a dangling edge.
Unknown calls must conservatively allow retention until verified.

**Decided.** Nupp permits cyclic object graphs but prohibits cyclic
ownership. The compiler infers ownership groups automatically. When it cannot
establish safe, bounded ownership, it rejects the operation with a diagnostic
explaining the cycle and how to resolve it. Nothing runs to discover or
reclaim cycles.

1. Objects with one inferred owner, or in one region, can reference each other
   arbitrarily, at no cost. Trees with parent pointers, doubly linked lists
   and recursive graphs need no annotation for each link.
2. Strong references between independently owned groups must form an acyclic
   graph. A new object can go into any number of containers, unless what it
   was built around, or was given before, leads back to one of them.
3. Weak references cross those boundaries freely. A program declares one with
   a [weak field](language-core.md#weak-fields-and-ownership-rings).
4. Where a store could make two groups own each other, the compiler first
   tries to infer a common owner for them. That owner must be bounded: its
   members must not pile up while it lives because the program let go of them
   one at a time.
5. Only when no such owner is found does the checker reject the store. The
   diagnostic shows each reference on the way round and why no common owner
   fits. It offers a `weak` field and a shared region as fixes.
   An object that the program keeps until it exits has the program as its
   owner. References to it claim nothing, so no cycle of owners runs through
   it. The compiler infers this for a record type when every module that makes
   one always appends it to a list of its own that only grows, as an interning
   table does. If one object of the type isn't kept, or something shrinks the
   list, the type is treated like any other.
6. The same rule covers a stored closure, through what it captures.
7. A store through `any` is checked when it runs. The check compares the two
   owners' order, reads no other object, and raises before anything changes.

Some programs that were legal become compile errors. Fix one with a `weak`
field, a shared region or a different structure; such a change needs no
approval of its own. Refusals, source changes and false positives are
measured across the compiler and the language server. A false positive is a
refused store that could not have closed an ownership cycle.

The check refuses 5 stores in the 1,456 files under `src/`, all in the
bounded cache's list of entries. They are real cycles, and one `weak` field
resolves them. It refuses none in the language server's own files, and no
refusal left is a false positive. Another 9,200 stores have a type the check
can't see through, and how many of those would raise is unknown until the
check runs in a test build. The compiler's types count as kept until it
exits. Once it frees unused types, an owner for each revision has to take
their place. `nupp.compiler.types.revisions` already counts who holds each
type. A check holds each type it asks for, a type holds its parts, and a
generic application is held by the checks alone, because its members lead back
to it. A type leaves the interning tables when its last holder goes. The list
that keeps every type for the process stays until this check can see that
owner.

Joining groups when the program runs, each time a store could close a cycle,
was rejected. A bounded cache would keep every entry it evicts for as long as
any one entry lives.

Test detachment after publication and cache eviction. Never silently weaken an
edge.

### Regions

A revision owns its private parse graph. The workspace owns the current
revision and the session owns its query state. An outstanding response,
diagnostic or snapshot can independently retain an older revision. A cache
entry referencing two revisions must account for both. Replacing an entry,
closing a document, cancelling a request and evicting history release their
respective claims. No operation invalidates an outstanding reader.

Do not assume a result implies a whole revision lifetime. A token or string
slice that would pin a large source needs an independent representation
when semantics allow it. Copy small immutable bytes or keep independently
owned backing. Preserve observable record identity. In a mutable session
drop overwritten children promptly. Repeated edits with fixed live readers
and bounded caches must reach a memory plateau.

The explicit `Region<T>` API, where provided, constrains a lifetime. It is
not a prerequisite for inference. See [regions](../../../todo/runtime/regions.md)
for bounded storage and the transfer rules for a self-contained region.

### Layout descriptions

Use one layout per concrete type for allocation, transfer, drops and
capture. Describe scalar and reference words, initialized ranges and the
action for each external claim. A raw byte buffer has no child operations.
Moving a unique value through `takes` can reuse storage of the same layout
once the old contents are accounted for.

Keep a record's restore policy discoverable even in a frame, nested field
or region. If an encoding cannot record its type and policy, keep a typed
object in stable independent storage until that support lands. A snapshot
must never silently bypass its policy because placement changed.

### Untraced space

Scalar arrays, raw storage and string bytes have no outgoing references.
Their layouts need no per-element drop or ownership metadata. A slice that
borrows a buffer must still keep its backing storage live.

### Write barrier

A reference store performs the ownership actions in its plan. Scalar stores
have no such obligation. There are no generations, remembered sets,
marking barriers or collector cards. Array growth, bulk copies, captured
cells, native writes and library helpers obey the same rules as a field
store.

### Barrier elision

Proven local and internal edges need no ownership traffic. Adjacent balanced
retains and releases can disappear if no observation, error or suspension
can distinguish the change. That proof says nothing about whether a
snapshot or a write observer needs the write recorded.

### Dirty tracking

Only a recording build tracks writes. An ordinary build has no card table, no
mark and no test for one. In a recording build, history records changes to
scalar and reference storage, including writes through an alias. Use the
snapshot card table and page ranges from
[snapshot cards](../../../todo/runtime/snapshot-cards.md). A failed save
cannot acknowledge changes. On disposal record retired identities before
storage reuse. Keep a serial and offset or a generation so that reusing a
page cannot give a new object the identity of a saved one.

### Snapshots and rewind

See [portable snapshots](../../runtime/portable-snapshots.md) for the wire
contract. Save logical identities, schemas, links, task frames,
result destinations, region membership, initialized fields and pending cleanup.
Do not persist addresses, physical stack slots of optimized code, live RC
values or allocator queues. A capture may share immutable pages with a
running program only while the backing has a live claim.

Restore into a private image. Allocate shells first, fix edges by stable ID,
validate owner order and reconstruct claims from restored roots and external
edges. Internal cycles add no claims. Reconnect weak handles after strong
links. Reject invalid offsets or missing owners before publishing. Failed
restore drops its partial state without touching the running one. Loading
twice must preserve sharing within each copy and isolation between them.
Evicting history drops only history's claims. Never replay a native cleanup.

### Safepoints

Keep polls for cancellation, debugging and reload. Captures and history use
[capture
points](../../runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points),
never a poll. A parked task owns its frame pages and partially constructed
results. Resuming transfers them once, cancellation unwinds them once.
Suspension is inferred and calls keep their ordinary syntax. No `async` or
`await` is required. No foreign call silently keeps a borrowed address across
suspension.

### Execution tiers

Both Nupp native builds and direct IR interpretation implement one
verified plan. The optional interpreter never supplies a missing native
slow path. At each named continuation keep enough information to restore
one object per identity, all live claims and exactly the pending drops.
Verify alternating native and interpreted saves across architectures.
See [execution](handlers-and-staging.md#deopt-and-recovery).

### Frozen start-up region

Comptime results and immutable assets use the snapshot encoding in the
image. Map the frozen region read-only. A durable save uses a stable
logical object ID and content revision. Resolve the target location anew.

### Shared immutable heap

Runtime frozen graphs have one external claim per independent owner.
The last release drops the graph and any claims it holds on other owners.

### Worker heaps

A worker cannot point a mutable field into another worker's private heap.
Worker transfers move unique graphs,
copy eligible mutable values preserving internal aliases, or share immutable
backing. Use synchronization for cross-worker counts and weak upgrades.
A send that fails retains the sender's obligation. A native library keeping
a reference beyond a call must acquire a checked handle and release it.

### Weak references

Code must observe the same weak results on replay in each executor.
An observable last use is a semantic boundary. A compiler cannot advance
or delay weak invalidation across an observation by removing an allocation
or extending a spill's lifetime. Preserve weak state in recorded history.

A weak handle never keeps its target alive. Upgrade it atomically against
last release. Invalidate it before storage reuse. Weak caches must not make
a key immortal through a strong value pointing back at the key. Migrate
such caches to owner-scoped entries or an equivalent bounded representation
and test their lookup and eviction semantics before switching.

Files, sockets and other resources keep lexical cleanup. No finalizer runs
user code or resurrects an object. Reclaiming storage cannot replace cleanup
on error, cancellation or shutdown. A bounded release queue can spread
storage work across polls, but weak invalidation and visible resource
cleanup occur at their specified point. Backpressure must bound queued
bytes, and shutdown drains the queue.

### Budgets

Preserve the 10,000-entity capture budget at 60 Hz, under 2 ms p99 and
5 ms maximum including keyframes. Measure drop latency, queued bytes,
history overhead, RC traffic and ownership writes separately. See the
[measurements](../ownership-evidence.md) for comparison rules and the
[performance gates](../../../todo/performance/performance-gates.md) for
throughput and latency. Collector removal is a correctness requirement.
Eliminating avoidable shared allocations on hot paths is a performance goal.

### Changes to existing records

| Part of Nupp | Keep | Change |
| --- | --- | --- |
| Front end and tools | Parser, binding, type checking, queries and language server protocol | Check field copies and writable places. Invalidate clients of changed ownership facts |
| Compiler | Existing call effects, typed lowering and result destinations | Infer owners, prove internal edges, schedule drops and verify the plan |
| Execution | Native builds and optional IR execution | Implement one set of transfer and release operations, including recovery |
| Runtime | Allocators, task stacks, history cards and snapshot policies | Replace collection with region release, unique drops, shared claims and weak handles |
| Bootstrap | Pinned seed and supported image decoders | Validate or reconstruct plans before running old images, then prove self-hosting |

This contract supersedes the collector, barrier, pacing and root-discovery
requirements for the target core. Keep the existing
[runtime contracts](../../runtime/nupp-native-runtime/nupp-runtime-contracts.md#4-collector)
as a description of the shipping implementation until migration. Keep the
pinned seed readable. Version the verified storage plan, invalidate incompatible
cached code and remove the old runtime only after the seed can bootstrap
without a collector. The old decoder must remain for every supported image.
