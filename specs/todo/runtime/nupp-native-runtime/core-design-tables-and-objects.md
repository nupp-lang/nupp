---
repo: nupp
category: Runtime
---

# Core tables and objects

## Design

Use this document as a layout and ownership contract. The accepted core already runs tables, typed records and closures. Early physical-row and first-workload evidence below is dated.

Choice, October 28: Nupp owns nonmoving object headers and layout descriptors,
with eight-byte tagged references and separately owned payload storage. A
record's descriptor gives ordered field identities, byte offsets, static slot
kinds, and tracing information. Proven typed field reads use the offset; an
interface uses its descriptor mapping, and an untyped field name uses the
ordinary lookup path. No Rust structure or export defines the layout.

Keep a dense array part and hash part for ordinary tables. Array entries are
plain eight-byte values; hash keys use the language's exact integer/float key
identity, canonical zero, and object identity rules. Field names are interned
strings. A shaped record never silently becomes a dictionary. Its descriptor
contains the contracts needed to check writes crossing an untyped boundary.
Table growth updates the Nupp-owned payload pointer and length together before
publication; a raw payload borrow may not outlive a growth operation.

Typed numeric storage is a nonmoving byte allocation with width, alignment,
owner, and extent. Struct locals and ordinary arguments are references;
assignment aliases. Embedded struct fields and physical-storage elements copy
bytes into an existing place. A retained interior reference identifies its
owner and offset, preserving identity and keeping the owner reachable.
Optional managed fields hold nil before the collector can see them.

Decision 19 reserves a distinct frame object area and task data stacks. Objects
whose lifetime is proven to fit may live there and are traced through the
frame/task root description. Heap references into shorter-lived regions are
forbidden by the escape proof. Unknown lifetimes use the heap. Typed container
specializations may hold nested bytes plus offsets; ordinary dynamic tables
keep reference semantics. No layout forces a later bulk operation to copy
through a provider wrapper: table.fill/move/clone operate on the array region,
while io.Buffer and string.buffer share growable storage.

Rejected alternatives: Rust HashMap/Vec payload ownership keeps runtime policy
in the bridge. Treating structs as implicit value copies breaks observable
aliasing. Inline heterogeneous dynamic objects complicate tracing and growth;
the typed-tail case remains a deliberate specialization. Moving all payloads
would invalidate foreign borrows and physical-storage views.

Performance reasoning: direct typed offsets, dense arrays, interned field
identity, and width-specific storage give the future compiler useful facts
without runtime speculation. Nonmoving owners simplify references and the
first collector. No hash-table redesign or small-object tuning is required for
the first programs. Before allocation lands, record actual header/descriptor
sizes and test table key identity, rehash/growth, typed writes, aliasing,
interior-owner lifetime, and tracing under collect-at-every-allocation stress.

Source of requirements: runtime contracts 2; Decisions 11 through 15, 19 and 21;
allocation elimination A6. Concrete layout constants live in Nupp source.

### Physical ownership and headers

Retain `nupp.runtime.vm.heap.Header` as the single header definition while its
fields have these roles: kind/color/size-class/flags, collector epoch, allocation
size, kind-specific u32 identity, and payload pointer/count. Its current Nupp
layout is 32 bytes. Code generation obtains size, alignment and offsets from
Nupp `sizeof`/`fieldOffset`; the bridge neither duplicates this structure nor
knows which header kind a mapped page contains. Check object/descriptor counts
and byte arithmetic before converting to the bounded physical fields.

The header address is stable for the object's lifetime. Separately owned array,
hash and byte backing may grow, with an explicit release owner. A growth builds
and validates new backing before changing published pointers/counts; failure
leaves the original object and every ownership handle intact. Commit without a
safepoint between dependent fields. Releasing an object releases backing through
Nupp actions, not the old Rust released-object adapter. A raw backing borrow
cannot cross growth, collection that can release it, explicit release or arena
reset. An interior managed view retains its allocation owner and absolute offset.

Descriptors contain ordered fields, byte offsets/widths, exact kinds, managed
reference maps and method/interface mappings. A nominal record stays closed;
unknown reads return nil and unknown writes fail. Structural records may use
their declared overflow map. Primitive fields use their declared widths;
ordinary struct-valued fields hold place references. Only physical embedded
struct fields and storage elements copy bytes into an existing place. Every
managed optional field starts as tagged nil, including nested managed storage.

### Table array and ordered hash parts

An ordinary table owns a dense eight-byte tagged array and an ordered hash
part. Keep logical lengths separate from capacities. The array addresses
positive integer keys from one; holes are nil, not uninitialized words. A
nonpositive, sparse or too-large integer key remains a hash key. Typed table
stamps and metatable identity are retained independently of payload growth.

Choose array capacity deterministically from integer-key occupancy. At rebuild,
use the largest admitted power of two with more than half of its one-based
integer positions occupied; larger sparse keys stay hashed. Growing a full dense
array or inserting a key that changes that split rebuilds transactionally and
migrates eligible keys. Deletion clears a slot and updates the selected length
border; it need not shrink capacity immediately. No operation allocates an array
as large as an isolated huge integer key. Capacity limits and the chosen border
algorithm live in Nupp and have overflow/budget checks.

For a dense sequence, `#`, append and removing its final entry give the usual
sequence behavior. For holes, return a valid Lua length border chosen by the
Nupp algorithm; do not claim that Lua's unspecified hole border matches a
particular reference build. The differential generator excludes such observations.
Physical storage arrays and a record's ordered children remain separate layouts.

The hash part has an insertion-ordered dense sequence of 16-byte key/value
entries and a power-of-two index of entry positions. Index words are u32 with
explicit empty/deleted sentinels, so the admitted entry count leaves those
sentinels unavailable as real positions. Probe by normalized key hash, compare
semantic keys, and resolve the bucket to an entry index. Keep occupancy at most
three quarters and minimum index capacity eight, following the existing Nupp
bounded-probe discipline. A full probe is a checked failure, never an endless
loop or an out-of-bounds access.

A live replacement updates the existing entry. Setting a value to nil preserves
its ordered position until deterministic compaction/rehash; reinserting that
still-known key reuses its position. A new key appends. Rehash copies live entries
in insertion order and rebuilds indices without sorting by address or bucket.
`next` resolves its supplied key through the index and scans following ordered
positions; array iteration retains its integer-index rules. Hash seed, pointer
placement and collector timing cannot reorder surviving entries. Snapshots keep
logical order and rebuild placement after relocating keys.

Deleted lifetime-identity keys (tables, records, closures and owner/offset
places) are not strong roots merely to retain a tombstone position. If such a
key becomes unreachable, weak cleanup removes its lookup identity before its
allocation address can be reused, leaving an ordered gap. Probe-chain continuation
remains valid. A caller still holding that deleted key keeps it alive and may
continue `next`.

Value-identity keys are different. An equal string or boxed integer can be
recreated after its last external reference disappears. Keep its exact value-key
identity until deterministic rehash: initially retain the immutable key object
as a tombstone root, while retaining no deleted value. Charge those bytes to the
table's retained memory. A future compact identity representation must still
retain enough bytes/bits for exact equality, not rely on a collision-prone hash.
This makes delete/recreate/reinsert choose the same ordered position with and
without intervening GC. Weak-mode handling preserves numeric/string value-key
semantics too; a boxed integer cannot disappear merely because its representation
uses an allocation.

GC cleanup must not compact/reorder entries or change operation-based capacity
and rehash counters. Deterministic rehash/clear releases retained value-key
identities. Cover GC/no-GC delete/recreate/reinsert for short/long strings and
boxed integers, lifetime-key address reuse, dead-key continuation, charged
retention and snapshot gaps. The value-key retention tradeoff is deliberate;
collector timing is not permitted to change table order.

Canonicalize keys as specified in `values.md`: integral floats share integer
keys, zero signs share a key, nil/NaN are refused, strings use byte identity,
and struct places use owner/offset. Strong tables retain live key/value owners.
Weak-key/value modes use the collector's weak/ephemeron rules; an ordinary
insertion barrier alone is insufficient for a weak-key value that reaches its
own key. Array moves, clone/fill and bulk stores apply destination barriers and
type stamps just as scalar writes do.

### Strings, interning and mutable bytes

Strings are immutable byte sequences with an explicit length and stored content
hash. Embedded zero and non-UTF-8 bytes are ordinary content; a trailing host NUL
is not part of their value. Length/hash comparisons precede byte comparison.
A short string of at most 40 bytes is interned, matching the value contract;
field/descriptor names are always interned, including longer names. Arbitrary
long strings need not be interned and still compare/hash by bytes.

The intern index is weak. A lookup hit during marking shades an otherwise-white
object before returning it. An allocation roots its source owner/view across
collection, initializes bytes/hash completely, and then publishes into the weak
index under the collector's epoch policy. If an entry dies, clear it before
sweeping/reusing its address. No dictionary may retain a stale intern pointer.
Creating a long string and an interned string with the same bytes must preserve
equality and table-key identity even if their allocations differ.

`io.Buffer` and `string.buffer` own growable mutable byte storage; they are not
mutable string objects. Freezing, slicing and foreign borrows have explicit
owner/extent contracts. A retained slice traces its owner and cannot allow an
unrelated reserve to invalidate its bytes. First correctness may copy when
freezing; later sharing or SIMD is separate measured work, not a requirement
for this workload rung.

### Closures, cells and module ownership

The program catalog reserves logical function identities before lowering bodies,
so recursion and forward references do not depend on emission order. A function
with no environment can use a fresh function-instance handle, distinct from its
logical code target. Repeated evaluation still creates distinct identity; see
`values.md`. An environment-bearing closure
has a stable header, its logical function identity, a code/image owner and an
ordered capture array. Captures name checked declaration identities; equal
variable names in nested scopes are never interchangeable. Capture order and
parent forwarding are deterministic source/definition order, not hash order.

Ordinary captured locals use shared cells so reads and later assignments observe
the same location. A proven immutable constant may be copied by value only when
that proof and its source identity survive the graph. Explicit `takes` captures
move the value/owner once; explicit borrows retain their lifetime proof and may
not outlive the owner. The catalog carries each mode rather than deriving it
later from a physical slot. A grandchild capture is forwarded through each
required parent environment using the same cell/owner identity.

For recursive local functions, reserve and nil-initialize the cell, create the
closure with that cell, then store the closure into it with the insertion
barrier. Mutual recursion reserves all required cells first. Constructor inputs,
new cells and the unpublished closure stay rooted across every allocation.
The closure visitor traces capture owners/cells and the code owner; raw function
indices are not heap roots and cannot by themselves keep an image alive. A
cell-to-closure cycle is an ordinary collectable cycle after external roots drop.

Module initialization is an ordered graph operation, not selecting a function
from an otherwise unexecuted source file. Module states distinguish uninitialized,
initializing, initialized and failed. Require cycles see only exports published
at that point, according to the module contract. Failed initialization runs its
cleanup and cannot expose an invalid capture or half-initialized object. Actual
root entry resolves the checked image/module/function catalog and retains all
owners through call/return completion. Initial single-function probes do not
establish these semantics.

Frame-resident cells/objects require the final arena lifetime and tracing proof.
A closure that escapes its creating frame cannot retain a pointer into retired
storage. Allocate into the caller's proven result destination or the heap, or
materialize/forward the complete owner graph before retirement. Never copy a
cell merely because a frame returns: that would split shared mutation identity.
Unknown lifetimes keep the heap fallback reserved in the frame design.

### Acceptance before the six workloads

Record actual Nupp header/body/descriptor sizes and offsets in the executable
receipt before publication. Cover empty/dense/sparse tables, numeric key
normalization, collisions, bounded probes, replacement/deletion/reinsertion,
rehash order, nil holes, typed writes and metatables. Cover binary/short/long
strings, long interned field names, duplicate intern hits across a mark cycle,
view owners and backing allocation failure. Cover direct/forwarded/shadowed
captures, recursion, shared mutable cells, take/borrow rules and code-owner roots.

Run allocation and growth with collection before/after every allocation; mutate
black objects to point to white children, exercise weak/ephemeron cycles, and
prove exact reclamation and backing release after dropping roots. Inject failure
at each constructor/growth allocation and check original state, ownership and
canaries. These tests precede normal/stress workload acceptance. Timings are
reported without a gate, and no Rust layout reader or behavior is the oracle.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
