---
repo: nupp
category: Runtime
---

# Nupp runtime contracts

## Design

These are the architecture contracts for the
[native runtime](../../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#design). The shipped core uses
Nupp handlers, generated C and a C platform bridge; the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)
replaces generated C with the owned backend (`owned-runtime`). The
[landing receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records compiler, bootstrap and runtime acceptance on core-dev.

The design is one route to machine code, for code built ahead of time and
code built while a program runs. Source becomes the
core form, the partial evaluator turns it into the shared graph, the
[graph stage](../../../done/compiler/partial-evaluation-compiler.md#graph-stage)
specializes native graphs, and the
[owned backend](../../compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
emits the code. Generated C still builds the runtime until the
partial-evaluation-compiler task `delete-cemit` lands. No running
program enters compiled code until `graph-retire-stitching`. No guest code is compiled ahead of time until
`guest-aot`.

How to read the older terms in the sections below:

- "The lowering" that produces a graph is the evaluator and the graph
  passes after it. "The lowering" that emits bytecode instructions, as in
  section 3 and 5.3, is the shared graph-to-bytecode step
  `coregraphexecutable.derive`.
- "The JIT", "AOT", "frame JIT and frame AOT entries" and "JIT/AOT policy"
  are graph-stage code, compiled at run time or stored in a bundle at build
  time.
- "The typed tier", "all three tiers" and "the C core" (2.12, 2.13, 10.4)
  name the tiers of the Rust VM. Read them as compiled code and the
  interpreter.
- "Kernel" and "kernel IR" (3.4a, 3.4b) name the deleted kernel emitter's
  input. Read them as a function's graph.

Prototype names and measurements in the sections below are history and are
kept as written.

Parties include checked graph lowering, image admission, interpreter
handlers, derived native tiers, collection, scheduling and host
services. Keep ownership, recovery and lifetime contracts common.

### 1. Values

The [language core](../../planning/rewrite-core/language-core.md) defines
values for the new core. This section describes the current core.

1.1 A value is 64 bits. A binary64 float is itself; other values occupy
quiet-NaN space with a 3-bit tag at bits 48..50 and a 48-bit payload. The tags
are nil, false, true, function handle, heap object, parked execution, and signed
integer. The integer payload is signed 48-bit two's complement and is sign
extended when read. Larger integers use a heap integer object containing the
same signed 64-bit bits. There is one runtime integer subtype; static `uint64`
interpretation does not add an unsigned dynamic subtype. A computed NaN is
canonicalized to the bare quiet NaN so it cannot alias a tag. A function handle
resolves through a runtime table to an image and its image-local function index
(3.1a), allowing values to cross plugin boundaries without changing the word.

1.2 `integer` and `int64` name the signed 64-bit integer type; `float` and
`float64` name IEEE binary64; `float32` is the distinct binary32 refinement.
`number` holds either runtime subtype and has no implicit binary64
representation. Integer `+`, `-` and `*` wrap at 64 bits. `/` and exponentiation
produce floats; `//` and `%` keep integers for two integer operands. Mixed
integer/float comparisons are exact, including beyond 2^53; equality retains
its ordinary value semantics for missing optional results. Integral floating
keys and equivalent integer keys identify the same table entry. Floats print
shortest round-trip text while retaining their float subtype, including `5.0`.

Typed registers are not values: integer and floating windows hold raw bits,
and vectors occupy their species' vector windows. Boxing a signed integer uses
the immediate tag when it fits and a canonical signed heap integer otherwise;
boxing a float preserves a float even when whole-valued. Generic `number`
registers and slots preserve the tagged value. `uint64` shares integer bits;
unsigned arithmetic, ordering, formatting and conversion are chosen statically.
Physical storage and foreign calls retain their declared widths and signedness.
Checked numeric conversions enforce range and integrality. Raw unsigned
register/storage transfers preserve all 64 bits rather than applying a signed
mathematical range check. Snapshots preserve subtype, integer bits, floating
signed zero and identity, and never encode a second unsigned runtime subtype.

1.3 Strings are heap objects, immutable, hashed at creation, interned when at
most 40 bytes; two interned strings are equal iff their pointers are. Field
names are interned strings, so a shape lookup is pointer comparison.

### 2. Objects, shapes, and typed access

The [language core](../../planning/rewrite-core/language-core.md) defines
records, structs and collections for the new core, and [placement and the
collector](../../planning/rewrite-core/placement-and-collector.md) defines
where they live. This section describes the current core.

2.1 Every heap object has a header at a fixed layout: kind, color, epoch,
a pointer to its payload (slots, array part, storage, bytes) and that
payload's length, and size. Compiled code reads the kind and the payload
through the header with no runtime call; the runtime keeps the mirrored
pointer and length current whenever a payload moves. Integer heap objects
carry the canonical signed bits described in 1.1; immediate integers are never
heap pointers. The prototype's hot
path went from 87 us to 62 us when its helper calls became these loads. Kinds: string, table,
record, storage, closure, task, foreign handle. Storage is the non-moving
numeric memory spans borrow; it is never in a nursery (see 4.9).

2.2 A record type has one shape: an ordered list of field names and, per
slot, a declared slot type from {any, number, boolean, string, record of
shape S, int8..uint64, float32, float64, vector of species, reference to
struct of layout L}. Primitive-typed slots are stored unboxed at their
width; aggregate references remain values. Ordinary record fields of struct
type hold references, never implicit inline copies. Construction and
typed/untyped stores preserve that identity; packing and allocation sinking
must preserve observable aliasing. A record's slots never hold a value
outside the slot's declared type. This is the invariant everything below
protects. (Amended 2026-10-18: the earlier struct-slot wording was ambiguous
and 2.9 incorrectly described record stores as copies. G04 implementation
and compatibility acceptance remain required.)

2.3 Typed reads and writes by offset (`GETSLOT`, `SETSLOT`) carry no check.
They are emitted only where the lowering has proved the receiver's shape
statically, and the verifier re-checks that proof (3.4).

2.4 Untyped reads by name (`GETFIELD`) look the name up in the receiver's
shape, or in the hash part of a shapeless table, and return nil for an
absent key or field. Amended 2026-10-11: an absent record field reads as
nil rather than raising, because the compiler's own code tests `x.trivia
~= nil` on `any` to tell a token from a node; the write side (2.5) keeps
the shape closed.

2.5 Untyped writes by name (`SETFIELD`) into a record check the value against
the slot's declared type and raise on mismatch; the check is the
`slot_type_ok` predicate. A write naming a field the shape
lacks raises. Decided here: no demotion to dictionary mode. A record's shape
is permanent.

2.6 A table created untyped has no shape. It may be passed to a parameter of
table type `{V}` or `{[K]: V}` only through a `TAGCHECK` that walks it once
and then stamps it with the element types, after which untyped writes into
it check those types as 2.5 does. An adapter for a dynamic provider
checks its promised interface the same way at the first typed boundary.

2.7 Nominal acceptance: a parameter of record type R accepts an object whose
shape is R or a declared subtype whose layout extends R's as a prefix. Field
access is then an offset. Structural and interface acceptance: a parameter
of interface type accepts any shape with the required members; access goes
through the shape's descriptor, a per-shape table from member to slot
offset or method, built when the shape is created, with one indirection per
access as the baseline. The JIT may specialize an interface site on the
shapes it observes, behind a guard whose failure takes this descriptor path
or deoptimizes (runtime plan, JIT, "Specialization and deoptimization");
the descriptor stays the semantics. Generic functions monomorphise per instantiation
at lowering, so a generic over R gets offsets.

2.8 Foreign values (pointers, structs by reference, handles) boxed into `any`
may be stored, passed and compared for identity from untyped code and nothing
else; any operation on them from the untyped tier raises.

2.9 A `struct` keeps LuaJIT's combination of Lua references and physical
storage. A plain struct is a place with C-layout bytes, owned by its
standalone allocation, a physical storage array or an enclosing struct.
Locals, ordinary Nupp arguments and returns hold references to that place;
assignment between locals aliases. Ordinary record fields, Lua table fields
and Lua array entries also hold references: `rec.pos = s` preserves `s`'s
identity and mutations through either reference are visible.

An embedded field declared `T`, where `T` is a struct, and an element of
physical struct storage contain bytes. `body.pos = s` and `storage[i] = s`
copy contents into that existing place. Reading either destination yields
a reference to the place, never a contents copy. Ordinary Lua arrays are
separate from physical storage arrays. An explicit `new T(s)` copies the
contents. A by-value C parameter copies according to the ABI.

Plain struct field construction keeps zero-initialization and declared
defaults. Named construction evaluates supplied expressions once in written
order and puts each result in its named destination. Records keep their
existing missing-field rule. Required managed references need initializers
or defaults; optional managed slots initialize to `Value::NIL`, not zero
bits, before GC can observe them.

The managed extension is a nullable struct field `T?`: it holds a reference
or nil instead of embedding `T`. The VM stores it as one 64-bit value,
including on Wasm. Scalar optionals follow 1.2; `int32?` needs no separate
box. This field-layout rule does not turn local or record-field `T` into an
inline value. A `cdef struct` keeps `T`, `T*` and `T*?`; a bare struct
`T?` is not pointer sugar there, and managed fields are refused.

A standalone struct owns its physical payload. Typed interior references
can carry owner and offset in registers, materialized as owner-retaining
views when stored as managed values. A managed reference or escaping safe
view keeps its owner reachable. Rooting does not override explicit release,
arena reset or borrowed-storage invalidation; those lifetime rules still
apply. Automatic owner retention improves on raw LuaJIT FFI lifetimes and
must work on the bootstrap backend too.

Default aggregate equality is identity, never contents. Ordinary records
and tables use object identity; structs use the original allocation owner
and absolute byte offset, with a standalone allocation at offset zero.
Nested views normalize to that owner and accumulate offsets. Fresh wrappers
of the same place compare equal; field mutation and copy-into-place preserve
identity. Type, bounds and permissions remain access checks, not identities.

Ordinary table keys and `rawequal` use this same built-in struct identity.
Hashing and collision comparison recognize owner and offset, independently
of wrapper allocation. Typed/erased access, table construction, `rawget`,
`rawset`, deletion, iteration and `next` continuation agree. Declared `__eq`
still affects `==` as in Lua; it does not alter ordinary table keys. There
is no new per-type hashing/equality protocol. A callback-based custom Map is
deferred and is not required for the ordinary-table fix.

An owner identifies an allocation lifetime, not a reusable address. Strong
keys retain owners; weak keys track the referenced place's lifetime without
leaking unreachable cycles. Relocation preserves aliases and rebuilds hash
placement. All backends must satisfy the key contract; adding only view
`__eq` is insufficient. This intentionally replaces LuaJIT's wrapper identity
for struct keys while preserving its default place equality.

Plain versus managed is transitive. Plain structs hold numeric, boolean,
raw pointer, fixed-array and embedded plain-struct fields: they have C
layout, cross the C ABI, qualify as species when their layout does, and
their raw bytes are not traced. Managed structs contain managed value slots
or embedded managed storage. Their reference maps are walked wherever they
live; writes and copies apply destination barriers, and checkpoints relocate
references. They cannot cross the C ABI or be species. Embedded copies are
shallow in reference values, not deep copies of the targets. Storage
descriptors carry stride, offsets and slot kinds for scanning, verification,
copying and serialization. Existing VM pointer-field ephemeron rooting
stays until a replacement is proven; it does not make raw C pointers
managed references.

(Amended 2026-10-18 by [struct references](struct-references.md#design): ordinary
record slots retain Lua reference semantics; only physical inline stores
copy. The earlier assertion that record slots contain struct bytes is
withdrawn. Managed nullable fields and rooted views are adopted design,
with backend implementation and migration still open. Amended 2026-10-19:
struct raw identity and ordinary table keys now use owner and offset; the
earlier box/view-wrapper key rule is withdrawn. No custom Map or per-type
hash protocol is added. The 2026-10-13 and
2026-10-14 reversals of `@layout record` and copying on local assignment
still stand: the `struct` keyword stays and the baseline is LuaJIT.)

2.10 Structural object types. A table constructor the checker types as a
closed set of named fields is an object with a shape keyed by that field
set, shared by every constructor with the same fields: `NEWRECORD` plus
slot stores. A read through a structural type is `GETFIELD` by name with
a per-site cache of (shape, slot): a hit is a slot load, a miss resolves
by name and refills the cache. Measured on the lexer's tokens
(prototype, 2026-10-11): the constructor and the cache together took the
lexer from 1.66 to 1.45 ms. A structural shape's record carries an
overflow map for a field of the declared type the constructor did not
name (an optional written later); a nominal record has none.

2.11 A record type that declares ordered children (`{cst.Node | lexer.Token}`
inside the record) carries them as an array part after its slots: `#`,
numeric index, `ipairs` and `table.insert` address it, and the marker and
the serializer walk it.

2.12 Sparse storage. A proposed sparse storage object for a plain struct `L`
and a power-of-two page size holds a native table of page pointers. Allocate a
page on first write and free it when its live count reaches zero. Each
unallocated or freed page index points at one
shared read-only page of the dead sentinel, so a read is two dependent loads
and never branches on a missing page. The typed tier lowers `s[id]` to those
loads; `id & (pageSize - 1)` is a proved index. The collector never walks it,
a checkpoint writes only allocated pages with their indices, and it iterates
in the same order after a restore because it holds no addresses. Storage of
this kind is in the non-moving space (4.9). It exists for monotonically keyed
data such as never-reused entity IDs; it carries no entity semantics.

2.13 Iteration order is insertion order, never address order. `pairs`,
`next` and the serializer visit a table's hash part in the order keys were
first inserted; a key whose value is set to nil keeps its position until the
next rehash drops it, and the rehash points are a function of the operation
sequence alone, so the order a program observes is the same in every run,
on every platform, and after a checkpoint is restored. The hash function
that places a key for lookup may still use its value bits, the address for
an object, because placement is never observable; a restore rebuilds
placement from the relocated keys and keeps the entry order. Record
overflow parts are the same table. The array part and `#` are unchanged.
Decided 2026-10-14 over content hashing with a per-object serial, which
would have needed a header word the 32-byte layout does not have; a serial
for snapshot deltas (snapshot plan section 4) is decided in 4.15.
Representation: a dense entry array of (key, value) in insertion order and
an index of entry positions probed by the hash; `next` finds the entry
through the index and continues from the following position. Gate: the
parser and checker workloads on all three tiers, since the C core and the
typed tier probe the table inline.

### 3. Bytecode and the verifier

The [typed bytecode contract](../../planning/rewrite-core/typed-bytecode.md)
defines the new core's bytecode, image format and verifier. This section
describes the current core.

3.1 The image is a list of functions, each with a signature, register counts
per class, a constant pool, a code array, a debug map from instruction to
source position, and a table of cited facts (3.4). Functions are referred to
by image-local index. A closed application image is self-contained except for
host-service imports named by string; a plugin image also declares named Nupp
module imports and exports.

3.1a The loader verifies each image before linking it. Before initializing a
plugin module, it resolves imports and checks the runtime ABI, public
signatures, nominal shape identities, and dependency digests. Cross-image
function values identify both image and function, rather than treating a local
index as process-global. An incompatible or missing import is a load error;
it cannot silently become an `any` call. Source-only plugins are checked and
compiled to this same image format before loading. Resolve imports for
each instance before publishing its bindings. Installing an independent
instance leaves linked imports intact. Explicit replacement invalidates
dependent code (5.3). See the [runtime evaluation rules](../../../todo/language/nupp-language-contract.md#runtime-evaluation)
for source units, imports and diagnostics.

3.2 Register classes: value, integer, float, vector-by-species. An operand
names a class by the opcode and an index within the class. The verifier
type-checks the code array by abstract interpretation over register classes
and, for value registers, over an optional static shape; it rejects any
opcode whose operand class or shape requirement is not met on every path.
This is linear in code size and runs once per image load. Prototype:
`verify_classes` (operands by class against the counts, branch and switch
targets, constants, callees), run by the image loader and the IR path;
12 us for a 356-instruction function together with the fact re-derivation.

3.3 Typed arithmetic opcodes are suffixed by width and never check overflow.
The lowering emits `CHECKED.*` or `SAT.*` only where the source wrote the
checked or saturating operation.

3.4 Bounds elision. A `LOAD`/`STORE`/`VLOAD`/`VSTORE` carries either a
`BOUNDS` check or a citation of a fact in the verifier's fragment. The
fragment is the checker's existing room proof restricted to what the
bytecode makes visible: a loop region whose cursor register is an induction
variable with a constant positive step, whose region entry is dominated by a
compare of `cursor + room` against a count register, where the count was
loaded from a span's count field before the region and the span is reached
through a `borrows` or `exclusive` parameter or a local the region does not
reassign; the room is the species' lane count times a constant, or one.
Within that region an access at `cursor + k`, `0 <= k < room`, cites the
fact. The verifier re-derives each citation from the bytecode alone, in
linear time, and rejects an image whose citation it cannot re-derive; the
lowering then falls back to `BOUNDS` for that access. The prototype
(`addr_proved` versus `addr_checked`) is the two emitted forms; the
re-derivation is not written yet and is the first thing P3's verifier does.

3.4a Entry relations are instructions. A relation between two spans'
counts that the body relies on (`#a <= #b`, which the source establishes by
an explicit length check before the kernel runs) is emitted as `GUARDLENLE`
in the prologue; the interpreter and the JIT enforce it by refusing the
call, and the verifier may carry a fact proved on `a` to an access on `b`
only through a chain of such guards. Found by the verifier itself: the map
kernel's loop condition proves the bound for `input`, and the store to
`output` was refused until the relation existed as an instruction.

3.4b Byte access and constant lookups. Byte-level loads and stores on a
string or byte buffer carry a bounds check unless the verifier can prove
the index from the bytecode. One proof is cheap and common: the object
register holds a constant-pool string whose length the image states, and
the index register was defined by a bitwise and with a constant below that
length, neither register redefined between. The lowering emits the proven
form for a table lookup such as `ALPHABET[x & 63]`, and the verifier
re-derives it per access (prototype: `LoadU8K`, 3.4b).
Measured on the Base64 encoder: the sixteen lookups per twelve input bytes
were 40% of the time checked; the remaining checked word reads and stores
on the input and the scratch cost nothing measurable. Helper functions the
kernel IR lists without bodies (`math.u32`) lower by name to the
integer opcodes.

3.5 Aliasing. An elided bound and a hoisted load may rely on a span's count
only if the span's storage cannot be resized or replaced during the region.
Storage is immutable in size, so a count read before the region is stable;
the only way to invalidate it is reassigning the local that holds the span,
which 3.4 excludes syntactically. `exclusive` additionally lets the JIT keep
a loaded element in a register across a store to another span, since no
other reference writes the storage during the call. Untyped code cannot
obtain an `exclusive` reference, so it cannot violate a fact typed code
cites.

3.6 Every heap store of a value into a heap object is an opcode that includes
the barrier (`SETSLOT`, `SETFIELD`, `SETIDX`, table and closure
construction). There is no separate `WRITEBARRIER` the lowering could forget;
the JIT inlines the barrier's fast path (color check) and calls the slow
path.

3.7 Calls: `CALL` names an image-local function index and the verifier checks
arity and operand classes against the callee's signature. `CALLIMPORT` names a
plugin image's declared import slot; the verifier checks its recorded
signature, and the loader resolves that slot to another image only after
checking the exported signature. Both use typed register classes. `CALLDYN`
takes a function value and the callee's arguments are all values, with the
callee's own `TAGCHECK`s at its entry when it is typed. The register-window
convention is the prototype's: the callee's window starts at the caller's
result slot, so the callee's first register is the first argument and the
result lands where the window began. `CALLIMPORT` is a planned plugin opcode,
not implemented by the prototype.

3.7a `SWITCH` takes an integer register and a jump table in the function:
a default offset and offsets by index, each relative to the next
instruction. An index outside the table takes the default; the verifier
checks every offset lands on an instruction and the register's class. The
lowering emits it for a `switch` whose static cases are all small
non-negative integers, which a closed literal union or an enum-like record
field numbering provides, and an ordered equality chain otherwise. Compiled
code sends negative and oversized indexes to the default, by a jump table
or a compare chain; the owned backend selects no jump table yet. Prototype
(Cranelift `br_table`): `Op::Switch`, `emit.lua` `emitSwitch`; measured 25%
faster than the chain on an eight-way dispatch.

3.8 Debug: every instruction maps to a source position; the map is what the
reference's bytecode listing shows beside the source line, replacing the
line-identical Lua property.

### 4. Collector

[Placement and the
collector](../../planning/rewrite-core/placement-and-collector.md) defines
the new core's allocation placement, barrier and collector. This section
describes the current core.

4.1 Precise, incremental, non-moving tri-color mark-sweep, one heap per
worker, no concurrent mutation of a heap by another thread.

4.2 Marking invariant: no black object points to a white object. Maintained
by an insertion barrier on every heap store (3.6): storing a white child into
a black parent greys the child. Prototype: `Heap::barrier`, validated by
6,820 promotions under interleaved marking with the oracle.

4.3 Allocation color: white when no cycle is in progress; black while any
phase of a cycle is in progress, so a cycle never frees what it did not scan
and a sweep in progress never frees what was allocated after marking ended.
The sweep whitens black objects as it passes. Prototype: found by the oracle,
fixed in `alloc_raw`.

4.3a Initial references obey the insertion barrier too. A closure, cell,
slice, or iterator allocated black during marking must gray its white children
when its payload is initialized. The compiler-image workload exposed this;
`initialized_black_objects_trace_their_children` tests transferring the last
reference from an unscanned object into each constructor.

4.4 Safepoints, the only places a collector step may run: an allocation; a
loop back-edge in either tier (the interpreter polls every 256th back-edge;
compiled code polls at every back-edge against a per-worker flag);
`CHECKPOINT`, `PARK`, `RESUME`; return from a host service call. Native code
reached through `CCALL` is never interrupted.

4.5 Roots: every task's value registers up to its live top, every frame's
closure, every task's result slot, every function's constant pool, every
worker's globals, every open handle scope, every channel buffer, every shape's
field names. Integer, float and vector registers hold no references.
Compiled frames publish live managed values at safepoints. Walk the
frames of parked tasks through the logical frame stack. A park in
compiled code requires valid roots and a restorable continuation.

4.6 Root rescan: when the grey set empties, the roots are scanned once more,
because registers are not heap objects and carry no barrier; marking ends
only when the rescan adds nothing. Prototype: `step`.

4.7 Handle scopes: a native callback opens a scope on entry; values it
receives or creates are pushed into it and are roots until it returns and
the scope closes. A native function that wants to keep a value across calls
takes a registered handle, a separate root table with explicit release.
Prototype: `open_scope`/`close_scope` and `register`/`release` on the
interpreter; the ad hoc push-and-pop root list they replaced is how a
reused scratch buffer lost its root once, which is the failure this rule
exists to make impossible.

4.8 Floating garbage: an object allocated during a cycle that dies before
the sweep survives that cycle and no more. The exact oracle is therefore run
only after an atomic cycle; the safety oracle, every reachable object
survived, is run after every cycle. Prototype: `check_oracle_with`.

4.8a The core's `marking` flag (2026-10-11) is exact for this collector:
a store needs the barrier only during a marking cycle. A generational
nursery (4.9) would need old-to-young stores tracked outside any cycle
too, so that flag becomes a "barrier needed" bit the collector owns, not
a marking bit.

4.9 Non-moving preserves addresses, not liveness. A borrowed pointer into
storage is valid while the storage is reachable; the ownership rules keep the
owner live across the borrow and the borrower's frame publishes it as a
root (4.5). When a generational nursery exists, ordinary objects may move
but storage is allocated directly in the non-moving space, so this rule
survives it.

4.10 Pacing: a cycle starts when allocation debt since the last cycle exceeds
a threshold set to twice the live bytes at the end of the previous cycle,
with a floor; each safepoint pays debt with marking or sweeping work
proportional to the debt. Finalizers do not exist; affine cleanup is the
language's.

4.12 Weak tables need read barriers, and white has two meanings. The
intern table, and any other lookup structure that is not a root but returns
references, is a weak table. A hit during marking on a white object greys
it. During sweeping, a white object is dead only if it was whitened by an
earlier cycle; one the current sweep has already passed and whitened is a
survivor. Objects therefore carry the epoch that last whitened or allocated
them, and a sweeping-phase hit on a white object from an earlier epoch is a
miss, never a resurrection. Treating every white hit as dead duplicated a
live interned string and broke lookup by identity.
Found by the interleaved oracle on the whole-language slice: the second run
interned a string the first run had created and the current cycle had
condemned.

4.11 Verification modes, all permanent in the runtime, not test-only: stress
(a whole cycle at every allocation), interleaved (one small step at every
allocation with the oracle at every cycle end), quarantine (freed objects
retained as tombstones so a use-after-free is an error), and the oracle
itself. The full corpus runs under stress and interleaved in CI.

4.14 Runtime structures with managed fields (2026-10-26). The runtime's own
records (tasks, channels, the collector's state, JIT metadata) live in
arenas and pools over mapped pages, never in the collected heap. A record
that holds heap references is registered as a root while it is live and
unregistered when its `with` extent ends; the collector walks that root
stack as it walks frames. Not chosen: heap-resident runtime records traced
by shape. Measured on 1,024 task records with two managed slots: a barrier
check costs the same as a plain store with root push and pop (1.01 against
1.00 ns), and the root-stack walk is cheaper than the heap walk (0.54
against 0.79 ns per object); the deciding fact is that runtime data never
enters the heap.

4.15 Snapshot identity (2026-12-22). Objects never move (4.1, 4.9), so an
address names one object for its whole life and only slot reuse can confuse
it. A small object's snapshot identity is its heap's owner, the heap's
epoch, its slot address and that slot's reuse count; a large object's
replaces the count with a serial it takes when mapped, since a later mapping
may land at the same address. The counts are one `uint32` per slot in a
side array each chunk maps, recorded in `ChunkHeader.counts`, and the
allocator raises a slot's count when it hands the slot out again. The header
stays 32 bytes. Identity is off unless `heap.enableIdentity` turns it on for
a heap; off, no array is mapped and the allocator only tests one pointer
when it reuses a slot. A count at its limit restarts at 0 and raises the
epoch, which changes every identity in the heap at once, so no identity
repeats and a history consumer takes a keyframe. Identities are per heap,
because heaps exchange copied values, never references (10.10).
Not chosen: an 8-byte header word holding a serial. Measured on an Apple
M5 Pro (macOS 26.7) on the parser workload (18 largest compiler, tool and
core sources, 2.7 MB) and the checker workload (`project/query.nupp`, median
of seven), three alternating runs each: parse and check times stayed within
run-to-run noise for both (0.91 to 1.02 s, 35 to 39 ms). Peak RSS was
328.5 MiB with identity off, 335.2 MiB (+2.0%) with the counts on, and
352.5 MiB (+7.3%) with the header word emulated as 8 more bytes per object,
which also grew chunk mappings from 115.9 to 142.6 MiB as objects moved up a
size class. The word pays that on every heap whether history is on or not.

### 5. Interpreter and execution transfer

[Handlers and staging](../../planning/rewrite-core/handlers-and-staging.md)
defines the new core's interpreter, tiers and deoptimization. This section
describes the current core.

5.1 Frames are records on a per-task frame stack, not native frames. A frame
is inline on one stack of words per task: four header words (function and
pc; caller frame start and the caller's result slot; the closure; the
float result slot, the result class and the frame's own size), then the
value, integer, float and vector windows. A call places the callee after
the caller's whole frame and copies the value arguments; nothing of any
class overlaps. No register is cleared on push or pop: the root walk
follows the caller chain through the headers, scans each frame's value
window, and accepts a word as a root only if it addresses a live slot of
the chunked allocator, so a stale word of another class is at worst a
floating-garbage hit. Prototype: `push_frame`, `pop_frame`, `HDR`,
`Heap::is_live_slot`. Measured worth 5-10% on the call path; the rest of
that path is dispatch. The interpreter never recurses on the native stack.
Varargs (2026-10-11): a vararg function's surplus arguments lie just below
its header, their count in header word 3; a trailing `...` in a call copies
them into the callee; nothing is allocated and the root walk scans them.

5.2 Dispatch is tail-call threaded. Within an interpreted segment each Nupp
handler tail-calls the next instruction's handler through the opcode table,
carrying the pc, window pointers, context and frame explicitly. Calls and
returns either continue that chain or publish the changed frame to the same
frame driver, which selects its native or compiled entry.

Guest instructions select linked Nupp handlers. The shipped handler
build uses generated C and enters through the native bridge, until the
owned backend builds the runtime. Cold
build starts with a digest-verified runtime and seed pair. Compiled
code preserves the same logical frame behavior.

5.2b One frame policy (updated 2026-10-27). Every task runs under the frame
driver. A call or return that changes the frame settles through that driver,
which decides whether the new frame enters compiled code or the shared
Nupp handlers. There is no second execution mode or second frame-entry
policy. `entries` is only the compiled direct-call table; the interpreter
never enters it as a separate dispatch policy. Protected calls always
have logical frames.

Budgets use one counter per task, charged at calls and taken back edges,
from the smaller of the execution limit and a scheduled task's slice. An
inlined call still charges where the call would have.
Ordinary protected-frame pushes do not charge; a protected method call
charges once before resolving its target. The Nupp handlers select the
exhaustion transfer: park for a slice or raise for an execution limit.
Later-phase named services retain scheduler, cleanup and protection state,
but none may execute an arbitrary guest instruction.

Compiled boundaries and observation mode invoke the same Nupp one-handler
entry. Observation still prepares the normal encoded instruction metadata.
The `single_step` context flag prevents instruction fusion across that
boundary. Before a helper or boundary can collect, suspend or change the
frame, live state is published; after it returns, frame and window pointers
are derived again. Resumed execution uses the published pc and result count,
so a callback or compiled continuation cannot replay an instruction.

5.2a Known callees. A call through a name bound by `local function` that
the module never assigns to carries the function id: `CALLK fid callee
base nargs nres`. The interpreter runs it as `CALLDYN`. Compiled code
guards the closure (object tag, closure kind, the id in the closure
header, a compiled entry in the flat entry table) and calls the entry
with the arguments in registers; a failed guard is the dynamic call, so
the verifier checks only that the id is inside the image. Results past
the first travel through `extra`, which the caller NIL-fills for the
count it wants before the call. Measured 2026-10-11: 2.5 to 2.05 ms on
the lexer. Library bindings the module never reassigns (`local byte =
string.byte`) are recognized the same way and lower to intrinsics where
one exists (`STRBYTE`: string tag and kind check, bounds, one load; nil
past the end).

5.3 Loop-header transfer: every `LOOP` header of a function the JIT has
compiled is also a compiled entry point whose prologue takes a pointer to
the interpreter's frame record and loads each live register from it. The
lowering emits, per loop header, the list of live registers by class; the
verifier checks it against its own liveness. The interpreter counts
back-edges per loop header; when a counter trips it requests compilation of
the function, and on the next back-edge at a header with a compiled entry it
tail-calls that entry with the frame record. Compiled code may transfer
back to the interpreter (amended 2026-10-26): it exits with a pc, after
writing the live registers the interpreter reads back to the frame record,
and the interpreter resumes at that pc. A failed guard is such an exit.
Calls go to compiled callees directly, or through the frame driver for
callees not yet compiled or that may suspend. Every compiled tier's code, its exits included, is
derived from the handlers (amended 2026-12-04): handlers and compiled tiers
both derive from the definitional interpreter of the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design).
An exit also rebuilds inlined frames and materializes virtual objects before
the interpreter resumes. There is one compiled tier: a
function's handler graphs specialized on its bytecode by the graph stage and
lowered by the owned backend, at build time into the bundle or at run time
after a counter trips. Both are entered the same way and leave through the
same exits. At run time the code is a loop's, from its hot header to its
last back edge, made by the compiler the program carries; a program that
carries none, and a loop that compiler refuses, goes on interpreting.
That compiler writes through the bridge's code export, which takes a
store only into pages it mapped and has not yet write-protected or freed,
and into the request records the compiler took.
Compiled code speculates on call
targets and hot paths in typed code, never on the tag, shape or metamethods
of an `any` value. Checked Nupp functions loaded at run time follow the
same tiering rules as bundled functions. Replacing a recorded call target
at a safe point invalidates dependent code. Active frames leave through
its exits. Loading unrelated code leaves those assumptions intact.

5.4 Typed registers in compiled code are machine registers and spill slots;
their values enter the interpreter's frame record only at a park (5.6) or a
transfer in. Value registers in compiled frames are described by stack maps
(4.5).

5.5 The typed calling convention. A function's signature classes each
parameter and its result as float, integer, vector or value by declared
type. Float parameters are the callee's first float registers in
declaration order among float parameters, value parameters its first value
registers likewise, and so on per class; the result returns in the
caller's window of its class. The interpreter copies the typed windows on
a call and delivers typed results unboxed; compiled code follows the one
Nupp convention the owned backend shares with the handlers (platform ABIs
apply only at C boundaries), under which typed
values travel in the frame windows today and in machine registers between
compiled functions once typed calls land; the interpreter reaches compiled
code through a generated boxed wrapper per function, so the handoff stays a
per-arity trampoline. `CALLDYN` and `PCALL` remain all-value, with the
callee's own tag checks at entry. Nothing boxes between typed functions.

### 6. Suspension, tasks, cancellation

6.1 A task is a frame stack and nothing else: no native stack is reserved
for it, whichever tier its frames run on. A coroutine is the same object
whose resumer is a frame rather than the scheduler.

6.2 `PARK` is a frame-stack switch for interpreted frames: the task's state
becomes parked-on-key and `run` returns. Prototype: 9 ns per park and
resume including the scheduler. Compiled code parks the same way, as a
lowering: a function the checker marks `suspends` is compiled as a
frame-record entry (the loop-transfer entry of 5.3, generalised to any
pc), `PARK` stores the registers it names into the frame record, writes
the following pc into the header and returns a sentinel, and the
interpreter resumes it through the entry at that pc. A call from compiled
code to a `suspends` callee goes through a frame record rather than a
direct typed call, so the callee has somewhere to park; a parked callee
returns the sentinel up through its compiled caller, which spills and
returns likewise. No native stack is switched anywhere, on any tier, so
the browser parks compiled frames identically. Prototype: `park-compiled`,
12.5 ns per park and resume under the same scheduler, with entries
indexed by pc and only named registers spilled; the liveness pass
(`lower_ir::liveness`, def/use per opcode, backward dataflow) tightened
that the same day to the registers live after the park and live at the
entry: 13.1 to 12.3 ns on a five-register worker.

6.2a Real VM follow-up (2026-10-12): tasks suspend directly on their heap
frame stacks; no reusable Lua coroutine is required. Frame JIT and frame AOT
entries load live-in registers at their continuation PC and spill live registers
before runtime operations. The frame helper returns an immediate-completion or
frame-transfer status. Immediate completion continues native execution and only
reloads live result registers; a park/frame transfer returns to the driver before
another task runs. Neither native activations nor transient transfer status are
serialized. Existing registers retain values across partial multi-result writes;
the liveness pass must account for padding, trailing spreads and typed windows.
Released stack buffers may be pooled without reusing a task's logical identity.
The legacy Lua/browser providers remain distinct from this VM mechanism.
Measured warmed control workloads now favor compiled execution; regressions
against the same interpreter workloads block release. JIT startup cost is
reported separately and remains relevant for short-lived programs.

6.3 Which native calls may park: none reached through `CCALL`. Host services
are the enumerated parking surface: file and network I/O, process waits,
timers, channels, GPU submission waits. Each is a runtime operation that
parks the task and resumes it from the host crate's completion through the
host channel. Prototype (2026-10-11, `host` mode): requests as plain data
to a pool of host threads, completions on a channel, values made on the
interpreter's thread and written into the registers the call named; the
round trip is 3.6-7 us against a 9 ns park, so the host crate's job is
to amortise wake-ups (a reactor), and timers belong to the scheduler.
A parking service reached from a frame that cannot park is an error.

6.4 Callback reentry: a callback from C runs on the calling task's current
stack inside a handle scope (4.7), may not park (an attempt raises), may
raise, and a raise unwinds to the `CCALL` that entered C, which returns an
error to its caller; C frames are never unwound through.

6.4a Raises cross the native boundary as status and a pending error.
Check helper and callee results before continuing. The logical frame
driver runs cleanup and resumes the nearest protected call.

6.5 Cancellation is observed only at `CHECKPOINT`, `PARK`, `AWAIT` and scope
exit, where the runtime raises the cancellation error. Unwinding executes the
affine drop regions of every frame it leaves, interpreted or compiled, in
order; drop regions are instructions in the image so the verifier sees them
and the JIT emits them. A task inside a `CCALL` is cancelled when it returns.
Deadlines are checked at the same points. `coroutine.scope`, `coroutine.run`,
`coroutine.checkpoint`, `coroutine.deadline`, and the methods of
`coroutine.Scope` and `coroutine.Task` use this contract.

6.5a The embedding scheduler is implemented (2026-10-12). It dispatches FIFO
batches until park/completion and isolates terminal errors. `TaskId` carries a VM
slot and generation; release recycles the slot only after pending native I/O has
drained. Stale handles and cancellation tokens never apply to the replacement.
Results stay rooted until release, and frame stacks use the bounded pool. A
thread-safe cancellation request is observed at scheduled entry/exit, CHECKPOINT,
PARK and host-call boundaries. The initial source facade and affine-region
implementation are recorded separately in 6.5b.

Scheduler time is an explicit monotonic millisecond clock driven by the host.
Scheduled host.sleep requests use timers, with zero delay yielding until the next
batch; equal-time deadlines cancel before sleepers execute again. No host thread
is reserved for a timer. Ordinary native completions are drained in batches,
including late completions of cancelled tasks, which cannot resurrect them.
Ordinary code is not instruction-preempted, and the logical clock does not advance
independently while application code runs.


6.5b Initial source and compiled task path (2026-10-12). The native VM facade
supports open/spawn/await/status/isDone/cancel/close/checkpoint/deadline/isCancelled.
Waiting stores a generation-tagged task ID and retries the bytecode instruction;
cycles are rejected. Terminal handles own their results after scheduler-slot
release. Scope close joins children, and exceptional exit cancels and drains them.
Child failure is observed at scope prune/close; immediate fail-fast notification
on arbitrary child completion is still open.

The emitter uses resolved ownership facts for with, automatic locals and explicit
drop. Defer/DeferMethod root callbacks and receivers; Unwind closes a lexical
region, and DisarmAt transfers a particular slot even when values compare equal.
Callbacks run in reverse region order. The original error remains primary;
secondary cleanup errors are not aggregated yet. Ordinary cleanup callbacks may
not park; the native scope-close path can. Affine captures and conditional field
cleanup remain open, as do the rest of the public task combinators and full
cancellation operation/reason metadata.

A compiled entry publishes frame windows at exit boundaries. Restoring
a parked task requires logical code identity, protected-call state and
cleanup regions. A derived tier may reattach its compiled entries
after validating restored code identity and root metadata.

6.6 Workers are OS threads with their own heap, scheduler and frame stacks;
values use checked transport, including ownership moves or shared backing where the channel contract permits. A `fork` runs a
body on a worker lane and its `await` parks the caller.

### 7. FFI

7.1 A `cdef function` in an ordinary module declares the symbol and its
signature. The binding identifies the library. The compiler computes the C layout
of every struct it mentions with `targetlayout`. `CCALL` carries a signature
id; the JIT emits a direct call under the platform ABI; the interpreter
calls through a per-signature trampoline generated at load.

7.2 Parameter modes carry the retention contract: `retains` means C keeps
the pointer past the call and the storage must be registered-handle-rooted
until `releases`; `borrows` means the pointer dies with the call. The
verifier checks that a `CCALL` with a `retains` parameter is preceded by a
handle registration for that argument.

7.3 Callbacks are trampolines with explicit lifetimes created by `CALLBACK`
and released by the affine rules; a callback invoked after release traps.

### 7a. Lowering peepholes that the contract expects

The evaluator emits straightforwardly, so the items below are graph
passes, with two exceptions that are selection patterns of the owned
backend: testing a comparison's machine condition in a branch, and fusing
add-of-mul. The vector items belong to `graph-vectorize` and
`vector-loop-shapes`.

Between them, the graph passes and those two patterns are responsible for: recognizing the IR's
1-based float index `int_to_f64(u32_add(cursor, 1))` as the cursor register
so no conversion runs per access; emitting moves for assignments rather
than arithmetic identities; hoisting splats of uniforms and other
loop-invariant pure expressions to the prologue; fusing add-of-mul where the
program's contraction flag permits; unrolling species-wide reductions into
independent accumulators. Each was measured on the image pipeline (2.0x to
1.6x, 2.1x to 1.3x, and so on); none is optional.

Two more from the handler experiment: a comparison keeps its machine
condition so a branch on the resulting boolean register tests the
comparison rather than the boxed word; and an array-part store whose value
is not an object is inline with no barrier, since only a reference can
need one. Dynamic arithmetic on values lowers to a number fast path with
the other cases in a cold block calling the runtime.

### 8. Prototype scope

The early core exercised image admission, barrier-carrying stores,
collector verification, the frame interpreter and the host services
needed for checking projects. The current
[native release receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing)
records the compiler and runtime that shipped.

### 9. Checker workload contracts

The checker workload motivated guards on typed field offsets, named
lookup for a different shape, and preserving result counts through
varargs, protected calls and cleanup. Keep those behaviors in the
compiler and loader test corpus. The source loader validates and
lowers accepted code through the current runtime path. Use versioned
admission for published images and plugin data.

### 10. Binary graphs and checkpoints (implemented 2026-10-12)

10.1 `persist` writes the runtime's object graph using object IDs and the
collector's child enumeration. All current kinds, including cycles, sharing,
object keys, slices, cells, closures and iterators, are relocated on load.
Storage and bytes are little-endian spans. Interned strings are arbitrary byte
strings, never assumed to be UTF-8. Native payload capacities are charged on
allocation/growth and released exactly, including during graph restoration.

10.2 Versioned framing carries a length and CRC32; code identity uses SHA-256.
Lengths, references, shape fields/types and closure captures are checked. The
current bounded format is experimental, capped at 256 MiB, and is not an
untrusted-code security boundary. Closure/code compatibility conservatively
requires the complete code context to match. Records without closures may load
under an explicit durable-name policy with identical fields/types.

10.3 The per-operation Policy supplies durable names, fields and hooks.
Resolve references and validate typed fields before publishing roots.
Preserve supported in-place record identity. The
[snapshot spec](vm-snapshots-rewind-tecs.md#design) owns hook ordering,
failure behavior, resource restoration and migration.

10.4 A checkpoint requires an embedding safepoint outside active VM/native calls
and propagating errors. Roots include loaded modules, constants, shape methods,
registered/scoped handles, external resource identities, task results, value
windows, closures, varargs and park keys. Typed numeric/vector windows and frame
control state are preserved separately. The code loading recipe travels with
the checkpoint; restore does not execute module initializers. JIT addresses,
stack pools and caches are discarded. Restore starts interpreted; the embedding
host may reattach its JIT/AOT policy. The real typed tier currently refuses Park.

10.5 External resource identities are explicitly registered. A value graph
refuses them; a VM checkpoint requires a named save/restore codec. Restore fills
that identity in place. All resource restores complete before record after-load
hooks run, and all hooks complete before a task can resume. Codecs own external lifetime
and failure cleanup. Missing codecs name the resource kind. Pending host work
must be drained; an idle host pool is recreated with its request sequence.
Native worker threads and channels have shipped. Coordinated worker and
channel capture remains open in the worker spec.

10.6 Current acceptance covers packaged graph and record snapshots,
suspended coroutine state, supported file and timer resources, supervised
replacement and fork, and open socket refusal. See the
[current snapshot evidence](vm-snapshots-rewind-tecs.md#current-state).

10.7 Saved state retains logical code and resource identity. Restore
resolves entry pointers, shape probes, maps and metadata in the current
process.

10.8 Compiled runtime helpers restore the outer GC frame pointer on every exit,
including raises, using a drop guard. A save/restore hook may catch a callback
error and allocate again without leaving the collector an expired native frame.

10.9 An enabled scheduler is included in the VM checkpoint: queue order, logical
clock, deadlines/timers, requested cancellation, terminal statuses, per-task result
counts, free slots and generation sequence. The timer index and cancellation
handles are recreated after validating task/queue references. A saved 20 ms sleep
at time 5 has 15 ms remaining after restart; time while the process is absent does
not consume it. Pending OS requests must still drain before save. The scheduler
extension is optional and versioned: new readers accept older files without it,
and older readers reject its trailing data. Worker coordination is specified in 10.10 below.


10.10 Worker continuations and bounded channel queues can participate in a VM
checkpoint. The host pauses in-flight worker turns before saving. Each worker
owns its interpreter and heap on an OS thread; transfer copies serialized value
graphs and code identities, while channel codecs share a queue through the
checkpoint group's registry. Restore reconstructs workers and shared queue
identity; it never restores thread, heap or native-code addresses. Pending OS
requests retain the existing drain requirement. Failed result transfer finishes
one task and cannot silently restart its worker from an older checkpoint.

10.11 Scheduled cleanup is a continuation. Its callback, primary error, secondary
errors, pending child and resume point remain rooted in the VM graph. A callback
may suspend and restore before finishing; cancellation is masked during its
cleanup and propagated through nested resumers. Called or dropped affine closures
consume their captured cleanup obligations exactly once. Conditional field moves
are tested by lexical cleanup slot, not by value equality.

10.12 Ahead-of-time code is a prefilled code cache. A guest function
compiled at build time is stored in its bundle, keyed by graph identity and
backend version, checked at load, and entered and left the same way as code
compiled at run time (the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#design)'s
Decision 11). No object code is linked into the host, and no process-global
address table is shared by workers. Bytecode stays authoritative: a load
whose compiled code is absent or stale runs interpreted with the same
results. The loader maps bundled code, which needs executable memory. Where
executable memory is denied the bundled code is not mapped and the program
runs interpreted, on a runtime linked as assembler data. Workers enter the
same mapped code as their parent. Compiled helper context, current closure
and GC helper-frame roots are thread-local. Compiled loop backedges honor
the worker turn budget. VM teardown unregisters stack maps and frees
compiled code.

10.13 Coroutine resumers and typed generators use saved scheduler frames;
nested host parking and yield survive whole-VM checkpointing. Standalone graph
serde and worker transfer refuse coroutine continuations. Channel creation and
Nupp's coroutine create/wrap APIs return affine owners, so ordinary lexical scope
exit closes them and drains cleanup; explicit close consumes the owner. Generators
follow the same rule. A channel's shareable send/receive endpoints may cross worker
boundaries, while its owner closes the queue. Queued messages remain drainable;
native queue references are released when managed endpoints become unreachable.
The VM checker preserves ownership during protocol refinement and permits yield
with live resources because its runtime owns cancellation and cleanup. The private
unowned coroutine provider is reserved for an owning facade such as generators.

## Implementation

This document provides design context. The owning spec tracks its implementation work.
