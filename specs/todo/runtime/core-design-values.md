---
repo: nupp
category: Runtime
---

# Core values

## Design

The accepted core uses the value and identity contract below. The bounded first-entry probes document earlier proof scope. Keep the raw load and executable catalog lifetime requirement for remaining work.

Choice, October 28: retain the runtime contract's eight-byte NaN-boxed value.
Binary64 floats occupy their IEEE bits; a quiet NaN prefix, three tag bits,
and a 48-bit payload represent nil, booleans, function handles, objects,
parked state, and immediate signed integers. Typed integer and floating
windows hold raw bits and are never scanned as tagged roots. This choice
carries the existing Nupp handlers into the core without a Rust layout owner.

Signed immediate integers use a sign-extended 48-bit payload. Larger signed
integers use the existing canonical integer object. There is one runtime
integer subtype; uint64 is a static interpretation of the same bits, not a
second dynamic subtype. Integer addition, subtraction and multiplication wrap
at 64 bits. Exact mixed comparisons must not round integers through a double.
Computed NaNs are canonicalized before boxing; signed zero and floating subtype
survive storage, calls and snapshots. Foreign and physical-storage conversions
obey their declared widths and signedness.

An object address must fit 48 payload bits. The Nupp allocator validates the
mapping before publishing a tagged pointer and refuses an unrepresentable
address; masking off high bits is forbidden. Function values resolve through
a Nupp table to image-local function identity. No guest value contains a
compiled entry address. The bridge transports opaque buffers and pointers and
never decodes tags or performs boxing.

Rejected alternatives: a 16-byte tagged union doubles ordinary array/slot
traffic and complicates reuse of the existing handlers. Treating every integer
as a double loses exactness above 2^53. Boxing every integer adds allocation
and tracing to common arithmetic. A separate unsigned runtime subtype grows
dynamic dispatch without improving the typed raw-register route.

Performance reasoning: eight-byte values keep array and record traffic compact;
small integers avoid allocation, while static windows avoid boxing entirely.
This is a design choice, not a new speed claim. The first integer-only core
milestone uses raw windows and allocates no objects. Before enabling boxed
values, test all tags, integer endpoints, signed zero, NaN canonicalization,
exact mixed equality/ordering, and rejection of oversized addresses.

Source of requirements: runtime contracts 1.1-1.3; runtime Decisions 13, 19
and 21. No Rust compatibility export or generated mirror is required.

### Tagged allocation gate

Before tagged heap values are enabled, the Nupp allocator validates that the
mapped extent can supply only object addresses representable by the 48-bit
payload. Check extent arithmetic without overflow before publishing any header
or tagged reference; reject an unrepresentable mapping through the Nupp failure
path. Checking or masking only the final tagged word is not sufficient. The
existing `heap.objectValue` ORs the address into `TAG_OBJ` and does not yet enforce
this gate. Native tests must cover the maximum admitted address, an extent that
crosses it, arithmetic overflow, and refusal without publication or lost mapping
ownership. The bridge remains unaware of tags and guest object layout.

### Bit representation and boundaries

`nupp.runtime.vm.values` owns tag constants and bit conversions. The current
allocation is a bare quiet NaN at `0x7ff8000000000000`, followed by nil (`7ff9`),
false (`7ffa`), true (`7ffb`), function handle (`7ffc`), object (`7ffd`), parked
internal state (`7ffe`) and integer (`7fff`) in the high 16 bits. The tag mask
excludes the sign bit; the low 48 bits are the payload. This table describes
the Nupp definitions, not a second source of constants for the bridge.

Small integers span -2^47 through 2^47-1 inclusive. Sign extension happens when
unboxing, never by converting through binary64. A canonical integer object holds
all signed 64-bit bits outside that interval. Static uint64 uses those same bits:
0xffffffffffffffff is the runtime integer -1 when erased, while an explicitly
unsigned operation interprets it unsigned. Boxing must not invent an unsigned
dynamic kind. Arithmetic overflow wraps only where the numeric contract says
it does; conversion checks and allocation arithmetic never borrow that rule.

Every operation that introduces a floating value into a tagged slot canonicalizes
NaNs first, including foreign results and physical-storage loads. Negative and
signaling NaN payloads cannot become tags. Finite floats, infinities and signed
zero keep their IEEE bits; whole-valued floats remain floats. Raw floating
windows may retain their computation bits until the boxing boundary. Snapshot
encoding preserves the resulting dynamic subtype and signed zero. Nil and
false use their canonical words; zero-filled memory is floating zero, not nil.

Function handles are logical entries in the Nupp function registry. Each entry
retains image identity and image-local function identity; a closure additionally
retains its capture environment. Handle widths/counts are checked before image
publication. A callable value never embeds a native address, so entry replacement,
collection of code owners and snapshot relocation can share the same identity.
Parked-state words are internal control state, not ordinary guest numbers.

### Equality, keys and hashing

Integer/float comparison first establishes exact mathematical equality or order.
It cannot round the integer through a double and compare that rounded value.
Cover both signs around 2^53, the signed 64-bit endpoints, infinities and NaNs.
NaN is unequal to every value, including itself. Positive and negative zero
compare equal, but storing or returning a float does not erase its sign.

A table key is normalized separately from its stored value. Nil and NaN keys
are rejected. An integral float that is exactly representable as a signed
integer uses that integer key, including either zero sign. The conversion must
prove the signed interval before casting: binary64 2^63 is outside it even
though converting the rounded int64 maximum to double yields 2^63. Nonintegral
and out-of-range finite floating keys retain floating identity. Equal keys must
hash equally across boxed/immediate integers, integral floats and erased typed
access. Canonical integer allocation may accelerate equality; semantic equality
and hashing still follow integer bits rather than accidental wrapper identity.

Strings compare by length and bytes, with the interned-pointer fast path where
both operands qualify. Tables, records and closures have object identity.
Struct places use original owner plus absolute offset, including independently
materialized views. Hashing must use the same identity as raw equality. A view's
layout, permissions or wrapper address is not a different place. Foreign values
keep their declared opaque identity and do not acquire arithmetic on erasure.

### Publication, roots and allocation failure

Constructors root all managed inputs before an allocation that may collect.
New objects remain unpublished until every visitor-visible managed field holds
a valid tagged value, normally nil. Install payload extent, kind-specific
metadata and required initial references before publishing the object into a
frame, table, module or closure. Apply the collector's insertion-barrier policy
to initial references too. Failure releases unpublished backing or leaves an
explicitly owned cleanup action; no half-valid object may become reachable.

Guest integer/floating/vector windows are not scanned. Tagged windows, pending
results, constructor input handles, module constant pools and capture cells are
explicit roots. An internal native helper may physically pass tagged bits as
uint64; its service/root contract must still identify that managed value. A
primitive machine type alone cannot prove a value survives an allocation.

The 48-bit address gate covers every object header that could be tagged in a
mapped extent, including size-class slot starts and large allocations. Checked
extent arithmetic precedes publication. Payload buffers may use full-width raw
addresses because they are owned through their object, not independently tagged.
Frame-resident objects, when enabled, need the same address gate and an
owner-aware trace contract. The ordinary heap marker must not receive an arena
address and assume it belongs to a heap chunk. Until that contract is complete,
unknown or escaping object lifetimes use the heap; raw arena frames already
remain outside collection.

### Acceptance before the object workloads

Keep representation tests independent of Rust: derive sizes/offsets from Nupp
and execute constructors, boxing and visitors through the owned backend. Cover
all tags; immediate boundaries and neighboring boxed integers; wrapping bits;
NaNs of both signs and payloads; signed zero; mixed comparisons and key identity;
binary strings; struct-view identity; and refused unrepresentable mappings.
Force collection before and after every allocation and during constructor input
and result transport. Check partial allocation failure, black-to-white initial
references, code-owner retention and exact reclamation after roots disappear.
These are correctness gates. No pre-flip tuning or speed threshold follows from
choosing the representation.

Plain `TAG_FUNC` handles also retain their image/code owner when transported
through a frame, table, cell, constant or pending result. Existing object-only
marking does not establish that retention. Resolve a checked logical handle
through the final registry; do not treat its packed image/function indices as
a traced owner or a native pointer. Cover owner survival after the original
module reference drops, insertion barriers and eventual bounded reclamation.

### Zero-capture function identity

A logical code target is not a closure instance. Each evaluation of `Closure`,
including zero captures, creates a distinct function value. Copying that value
preserves its identity; evaluating the same code target again must not silently
reuse it. The present Nupp `closures.NewClosure` always constructs a fresh heap
closure, so a bare catalog ID cannot replace that behavior.

The bounded first-call design may use fresh opaque function-instance handles
resolved through a retained Nupp registry. Each entry binds the instance to its
logical code target and catalog owner. Entry-lifetime caller-provided storage,
checked capacity and no reuse within the run keep this initial subset independent
of general heap metadata. Reserve disjoint instance-ID ranges from a retained
Nupp-owned world counter, checking the shared 48-bit payload bound without wrap.
A new run must not restart IDs while an older handle could be presented; checking
only an index against the current run would falsely accept a stale or foreign
same-world value. Lookup checks the used-entry range, exact stored handle and
live catalog owner before FunctionInfo access. Independent worlds can still
produce identical words, so the initial boundary must reject handle inputs,
outputs and imports; lookup alone cannot prove a word came from another world. Publication follows complete initialization; exhaustion
refuses before exposing a handle. No guest handle contains a native address.

- [x] Native-prove bounded registry mechanics at `d0cd11095`: repeated creation
  versus copy identity, used/live/owner/target lookup, exhaustion, stale same-world
  values and atomic refusal pass in normal/forced-spill probes. Trusted mapped
  descriptors and immutable catalog lifetime remain caller preconditions; retirement
  only changes registry phase. Receipt `native/core/receipts/instances-2026-10-29.json`.
- [x] Bind actual guest callee authentication and entry/catalog lifetime to the
  trusted checked-source catalog, enforcing that handles cannot escape the run.
  Accepted at `65e638015`; current gate status and receipt are in the
  [native runtime validation](nupp-native-runtime/nupp-native-runtime.md#post-landing-validation).
- [ ] Bind native raw-loader output to the same authenticated executable/entry
  lifetime. Persistent graph validity alone does not establish executable authority.
General heap storage, snapshots, code-owner tracing and eventual reclamation
still need the full registry/collector contract; retaining the whole run cannot
close those gates. Target-provenance analysis is not an equality or CSE proof.

## Tasks

- [ ] `plan-4b89044e8dfa2313c7` Bind native raw-loader output to the same authenticated executable/entry lifetime
  - Bind native raw-loader output to the same authenticated executable/entry lifetime. Persistent graph validity alone does not establish executable authority.

## Completed work

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-28ba3e8ac4984c6fe2` Native-prove bounded registry mechanics at d0cd11095: repeated creation
  - Native-prove bounded registry mechanics at `d0cd11095`: repeated creation versus copy identity, used/live/owner/target lookup, exhaustion, stale same-world values and atomic refusal pass in normal/forced-spill probes. Trusted mapped descriptors and immutable catalog lifetime remain caller preconditions; retirement only changes registry phase. Receipt `native/core/receipts/instances-2026-10-29.json`.

- [x] `plan-14b415ca15abbe259d` Bind actual guest callee authentication and entry/catalog lifetime to the
  - Bind actual guest callee authentication and entry/catalog lifetime to the trusted checked-source catalog, enforcing that handles cannot escape the run. Accepted at `65e638015`; current gate status and receipt are in the [native runtime validation](nupp-native-runtime/nupp-native-runtime.md#post-landing-validation).
