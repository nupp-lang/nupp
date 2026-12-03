---
repo: nupp
category: Language
---

# Design: LuaJIT struct semantics with safer references

## Design

The reference, assignment, identity and checked foreign-lifetime rules are the core design. LuaJIT-specific storage and conformance sections describe the legacy main baseline. Check core behavior against the language contract and current fixtures.

Status: adopted design; implementation and migration remain open

Date: 2026-10-19

Source baseline: `codegen-experiment` at `a6a5d00a2`

Related: [runtime contracts](nupp-runtime-contracts.md#design) 1.2, 2.2, 2.9,
4.2, 7.2; runtime plan G04 (removed);
[partial escape contracts](../../performance/nupp-allocation-elimination.md#recovery-and-partial-escape-contracts).

### Decision

Keep LuaJIT's combination of Lua object semantics and C-layout storage.
Reduce the surprises with named construction, managed nullable references,
rooted interior views, consistent struct identity in table keys, and
checked foreign lifetimes.

The destination determines what assignment does: a Lua value slot holds a
reference to an aggregate; a physical inline slot holds its contents. A
`struct` declaration already requests physical layout. It needs no new
`inline` modifier, and its nested struct fields remain embedded by default.

| Destination or operation | Meaning for a struct `s` |
| --- | --- |
| Local binding, ordinary Nupp argument or return | Pass the reference; no content copy |
| Ordinary record field, Lua table field or Lua array entry | Store the reference; subsequent mutation of `s` is visible |
| Struct field declared `T`, where `T` is a struct | Copy contents into the embedded place |
| Element of physical struct storage, including `T[N]` and `carray` | Copy contents into the element |
| Read an embedded struct or physical array element | Return a reference to that place; writes through it modify the owner |
| Managed struct field declared `T?`, where `T` is a struct | Store a managed reference or nil; keep its owner alive |
| C parameter declared by value or by pointer | Follow the declared C ABI and lifetime contract |

This distinction is intentional. Changing a holder from `record` to
`struct` may change its aggregate field stores from references to copies.
Named construction makes the source similar while preserving the layout
that a struct requests.

The previous proposal for references in every aggregate field, an explicit
`inline` modifier, and mandatory declared zeros is withdrawn. Neither
`NUPP2625` nor a zero-initialization lint is needed for this design.

### Records keep Lua semantics

An ordinary record field of struct type stores a reference, including when
the type is nonnullable. Both `rec.pos = s` and `table.pos = s` preserve
`s`'s identity. Packing a physical record slot may optimize that reference;
it may not copy the referent merely because its type is known.

For a record field or local, `T?` adds nil; both `T` and `T?` already
refer to an object when `T` is a struct. Inside a struct, `T?` selects a
reference slot in its physical layout. The scope of that layout rule must
be explicit in the reference and LSP field descriptions.

Contracts 2.2 and 2.9 are amended with this decision. G04 must preserve
reference identity while packing ordinary record slots. The earlier claim
that `rec.pos = s` copies was a design inconsistency. Audit existing code
and persisted layouts; this amendment does not establish that every
backend already implements it.

### Structs retain physical storage

Plain structs keep C layout, embedded structs, fixed arrays, bitfields,
alignment, and existing species eligibility checks. `types.layoutof` and
`export-c` continue to describe that layout. Physical arrays remain
contiguous; ordinary Lua arrays of structs hold references.

In a struct, `pos: Point` embeds a `Point`, while `next: Node?` holds a
managed nullable reference. Assigning `pos` copies contents; assigning
`next` shares the target. A managed reference field does not require
turning every struct field into a pointer.

Managed classification is transitive through embedded structs and fixed
arrays. A managed struct retains physical inline fields but is refused at
the C ABI and as a species. Its reference slots use VM representation,
not C pointer representation. Copying an embedded managed struct copies
its contents and reference values, without recursively copying their
targets. Bulk copies must carry references and apply destination barriers.
Recursive by-value layouts remain invalid; a reference breaks the cycle.

### Nullable fields and interior references

On the VM, an optional managed slot is a 64-bit `Value`, including on
32-bit Wasm. Nil is `Value::NIL`, not zero bits. `int32?` stores a numeric
value or nil without a separate allocation; exact wide values follow
contract 1.2. Managed layouts describe their own slot sizes and reference
maps. No presence bits or managed fields are added to C structs.

A managed reference can target a standalone object, a physical array
element or an embedded field. Interior references retain their owner;
`p.next = arr[i]` is admitted in v1. Existing VM storage views
(`storage.rs:1046`, `make_view`) provide a path without collector lookup
of an object header from an interior address.

Rooting does not authorize access after an explicit arena reset, resource
release or other invalidation. Existing loan rules still apply to borrowed
storage. A naked foreign address cannot become a managed reference merely
because its pointee type matches.

Reading a nil field returns nil. Dereferencing it is rejected where the
checker can prove it, or raises the ordinary nil-access error at runtime.
GC initialization, scanning, barriers, checkpoints and worker transfer must
agree on managed slots across every execution tier.

### Identity, equality and table keys

Default equality is identity, never a comparison of aggregate contents.
Records and ordinary tables use object identity. A struct uses the identity
of its storage place: the underlying allocation owner and absolute byte
offset. Standalone structs use their own allocation at offset zero. Nested
views normalize to the original owner and accumulate offsets; wrapper
allocation, caching and allocation sinking cannot change the answer.

Two views of one place compare equal; independently allocated structs with
identical fields do not. Mutating a struct or copying new contents into an
existing embedded place does not change that place's identity. Overlapping
views at the same owner and offset identify the same location; their type,
bounds and access permissions remain separate and are still enforced.

Ordinary table keys use that same built-in struct identity. Hashing and raw
key comparison both use owner and offset, so a freshly read view retrieves,
updates or removes an entry inserted with another view of the same place.
Hash collisions are resolved by identity comparison. No program-supplied
hash function or equality method runs during ordinary table lookup.

Illustrative behavior, where `storage` is a physical array of structs:

```lua
local a, b = storage[i], storage[i]
local keys = { [a] = "found" }
assert(a == b)
assert(rawequal(a, b))
assert(keys[b] == "found")
assert(keys[storage[i]] == "found")
a.x = 99
assert(keys[storage[i]] == "found")
keys[b] = nil
assert(keys[a] == nil)
```

This deliberately fixes LuaJIT's cdata-wrapper key behavior. LuaJIT already
compares the referenced location for default struct `==`, but its raw table
keys compare wrappers. In Nupp, built-in raw identity for struct values,
including `rawequal`, identifies the storage place. Typed and erased keys,
table constructors, `rawget`, `rawset`, iteration and `next` continuation
must all agree. Ordinary table and record keys keep their object identity.

Existing `__eq` behavior still applies to `==` where declared. As in Lua,
custom equality does not change ordinary table-key identity: an `__eq` that
equates two different storage locations does not merge their keys. No new
`__hash`, `equals` or `hashCode` protocol is introduced.

The owner denotes an allocation lifetime, not merely a reusable backing
buffer or process address. Reuse after reset/release must not revive an old
identity; existing safe-view lifetime checks remain required. Strong table
keys keep their storage owner alive. Weak-key tables follow the lifetime of
the referenced place, not a temporary wrapper. Identity metadata and caches
must not keep otherwise unreachable owners or cycles alive. Checkpoint
restore rebuilds hashing from relocated owners and preserves aliases; saved
process addresses are not identities.

A custom `Map` accepting a hash callback, with `==` for collision checks
and an optional equality callback, is a possible later library feature.
Equal keys under its chosen comparison must hash alike. It is entirely
opt-in and deferred: no Map API, implementation or dependency belongs in
this plan. The ordinary-table struct-key fix is required now on its own.

### Named construction and defaults

Support `new T(field = value, ...)` for records and structs. Evaluate
supplied expressions exactly once in written order before initializing
their destinations. The Lua generator emits struct bindings in list order
today (`gen.nupp:7742`); removing the rejection at `calls.nupp:1890`
alone would misplace reordered named arguments.

Both lowerings must preserve evaluation, roots and the copy/reference
distinction. Fill omitted positions explicitly in a positional ctype call.
Cover an omitted first field, reversed fields, defaults, unions and copy
construction. Apply the existing record argument-mixing policy; changing
that policy is outside this task.

Positional field construction remains legal with `NUPP2512` and a named
quick fix. A user-declared constructor keeps its signature. Explicit copy
construction is not a positional-field-construction warning.

Plain structs keep existing zero-initialization, including `new Vec2()`.
Declared defaults take precedence over implicit zeros. Record missing-field
rules remain unchanged. No mandatory-zero-default migration is planned.

Managed initialization follows representation: numeric and boolean fields
receive zero values, optional fields receive nil, and required managed
references need arguments or declared defaults (`NUPP2208`). Apply this
recursively to embedded managed fields. Initialize traced slots before GC
can see them; raw zero-fill alone does not initialize optional VM values.
Constructor failure must leave neither invalid roots nor leaked retention.

### Foreign pointers stay explicit

`cdef struct` preserves C layout: nested structs are inline and pointers
remain `T*` or `T*?`, with depth and `const` preserved. A bare struct
optional `T?` is not pointer sugar inside `cdef`. Existing nullable
pointer and callback forms remain valid. Managed fields and scalar
optionals such as `int32?` remain refused with `NUPP2201`.

`import-c` keeps faithful declarations and adds safe wrappers where counts,
ownership and other contracts are established. Do not infer a string,
array or retention contract from a pointer alone. Keep the existing
nullability-review policy. `out point: Point**` retains its levels; VM out
lowering already removes the output-slot level (`metadata.nupp:228`).

Refuse unrooted escaping conversions from structs to raw addresses
(`NUPP2623`). This closes the LuaJIT lifetime exposure while preserving
call-scoped `borrows`/`exclusive`, explicit retained pinned handles and
`@unsafe`. Check aliases and interior views as well as direct `new`
expressions.

A foreign pointer-field store needs active retention on a named pinned
handle or a proven bounded borrow. Passing the holder as `borrows` does
not bound the address left in its field. A nonescaping scratch holder,
guaranteed clearing/restoration on every exit, or an explicit dependency
tying the holder's usable lifetime to the source can establish a bound.
The dependency must name the actual source roots. Otherwise refuse the
safe store.

Overwrite, aggregate copy and C copying or rewriting the address do not
release retention; only the declared release operation does. Retention
must cover every foreign use. It does not make a managed struct's layout
C-compatible: the exposed storage must independently satisfy the ABI.

Keep VM pointer-field ephemeron rooting (`storage.rs:20`, `write_pointer`
at `:1377`). Test it with the target reachable only through the holder,
separately from testing that a retained handle outlives its holder. The
VM behavior is not evidence that LuaJIT raw pointers retain targets.

Postfix `*` remains valid in `cdef`, `extern`, `.d.nupp` and `@unsafe`.
`NUPP2624` reports other written uses, initially as a migration warning.
Enforce unsafe operations when a raw address arrives through inference or
an alias too. Ordinary replacements include managed references, spans,
contracted outputs and opaque handles. No new `Address<T>` is required;
add it only if its contract improves on the permitted unsafe `T*` form.

### Backend work

The VM needs managed storage descriptors with slot kinds, offsets and
composed reference maps. Construction, typed/untyped stores and bulk copy
must enforce the same field contracts. The verifier must reject treating
traced slots as raw bytes or bypassing required stores. Layout identity
includes representations and trace metadata; stale images, native code
and snapshots must be rejected or migrated deliberately.

LuaJIT plain physical payloads remain cdata and keep their C layout.
Language-visible struct handles must also meet the identity and rooting
contracts. Managed structs need an owning representation containing
physical payload and strong Lua references. An
owner wrapper with payload and reference storage, plus owner-retaining
views, is the starting implementation candidate. Embedded copies carry
reference slots as well as bytes. A global weak-key side table is not
accepted by analogy with VM ephemerons: self-references and cycles must
be collectible on the actual pinned LuaJIT. Prove the concrete
representation before claiming bootstrap support.

The VM must implement built-in struct identity consistently in comparison,
key hashing and collision checks, across the interpreter, JIT, AOT and
typed/untyped paths. Existing storage views already carry owner and offset
(`storage.rs:990`, `make_view` at `:1046`); the current raw `Value` hash
(`value.rs:31`) cannot by itself identify different wrappers as one key.
Use shared identity primitives for insertion, lookup, deletion, raw access,
iteration and restoration. Keep the stored key as a usable struct reference,
not an exposed integer hash or synthetic owner/offset tuple.

On a retained LuaJIT backend, an `__eq` method alone is insufficient because
raw tables ignore it. Before declaring support, prove either backend raw
identity/hash support for Nupp struct handles or canonical handles that make
all same-place views share raw identity. A canonicalization scheme must cover
standalone/interior aliases, nested paths and exposed raw operations without
merging access permissions or leaking owners. Rewriting only typed `t[k]`
accesses, or replacing keys by hash integers, does not satisfy the contract.
Raw foreign pointers retain their separate FFI contract; do not infer an
owner or merge allocation lifetimes from a numeric address alone.

Automatic rooting of escaping interior views is a Nupp improvement over
raw FFI references and must work on the bootstrap backend. Provably bounded
views can keep their existing cheaper path. Compiler sources adopt new
managed-field forms only after the published stage zero can lower and run
them correctly.

### Landing order

1. **Escaping address-of:** focused checker fix and tests, preserving
   valid call borrows, retained handles and VM pointer-field rooting.
2. **Named construction:** both lowerings, defaults and zero-fill,
   evaluation-order tests, positional lint and quick fix. Independent of
   managed-field implementation.
3. **Lua slot versus physical slot conformance:** audit record stores
   against amended contracts 2.2 and 2.9; coordinate with G04. Earlier
   scoped acceptance does not establish completion of this design.
4. **Managed fields, views and identity keys:** checker admission,
   default/raw identity, ordinary-table hashing and lookup on every VM tier
   and the retained bootstrap backend, lifecycle and serialization tests.
   Prove the bootstrap identity path before relying on it. Add `NUPP2624`
   as a warning with usable replacements. A custom Map is not a gate.
5. **Release and pin:** validate, publish working support, then update
   the stage-zero tag and digest and run fixpoint from the new pin.
6. **Migrate and enforce:** migrate disallowed pointers and preferred
   constructor forms in compiler sources and tests; keep permitted C
   declarations and negative tests; promote `NUPP2624` after migration.
   Recount the earlier 55-use/33-file inventory semantically.

These documents record design decisions, not completed implementation.
Compiler work still uses isolated worktrees and the repository's checks.

### Acceptance

- Local assignment, ordinary argument/return, record fields and Lua
  arrays preserve struct identity and mutation through aliases. Test
  record construction and typed/untyped field stores separately.
- Embedded struct fields and physical array stores copy contents.
  Changing the source does not change the copy; changing a view read
  from the destination changes that destination.
- Struct fields `T` and `T?` demonstrate the intended copy/reference
  distinction. Record fields `T` and `T?` both retain references, with
  nil permitted only for the latter.
- Named construction preserves written evaluation order, placement,
  omitted-field zero-fill and defaults; `new Vec2()` remains valid.
  The positional quick fix round-trips through the formatter.
- A managed linked list retains an array element or embedded field
  after other owner references disappear. Unreachable self-cycles and
  mutual cycles are collected. Explicit storage reset cannot invalidate
  a still-usable safe view.
- `int32?` stores need no separate box. Required references cannot be
  omitted; nil reads return nil; invalid dereferences fail normally.
- Incremental GC survives construction, overwrite, embedded managed
  copy and bulk copy. Checkpoints and worker transfer preserve shared
  graphs and reject unsupported foreign addresses. Use the LuaJIT oracle
  for unchanged behavior; assert Nupp's deliberate struct raw-identity and
  table-key improvements against this contract instead.
- Repeated views, nested paths to the same place, and standalone/interior
  aliases agree under default `==`, `rawequal` and ordinary table lookup.
  Different locations with identical contents remain different keys;
  field mutation and copy-into-place leave existing keys retrievable.
- Insert, overwrite, delete and reinsert through fresh views and through
  `any`; cover table constructors, `rawget`, `rawset`, `next` and iteration.
  Forced hash collisions must not conflate different places. A custom
  `__eq` may equate different places without merging their table entries.
- Strong keys retain owners under GC stress; weak keys do not vanish just
  because a wrapper dies while its place is live, and do not leak dead
  owners. Checkpoint/restore preserves key aliases and rebuilds placement.
  Reset/reuse cannot make a stale view identify a new allocation, and
  identity normalization never widens a view's access permissions.
- Escaping addresses are checked through constructors, field stores,
  aliases and returns. Call borrows and retention remain accepted.
  Test ephemeron rooting and explicit retention independently.
- Plain layouts match C sizes, offsets and alignment on supported
  targets. Managed layouts are marked non-C and refused at the ABI.
  Imported signatures preserve pointer depth, qualification and ABI;
  keep emitted-declaration fixtures unchanged for unchanged inputs.
- Run conformance on LuaJIT and VM interpreter, JIT and AOT, including
  Wasm at its supported scope. Pin migration requires actual bootstrap
  execution and fixpoint, not only syntax acceptance.
- Use `@noalloc` for effects and counters/timings for cost. Assigning
  an existing object and constructing one are separate tests. Measure
  interior-view materialization and GC costs; neither a performance
  conclusion nor view caching is mandated here.

### Diagnostics and documentation

Extend `NUPP2512` for positional field construction, `NUPP2208` for
missing required references and `NUPP2201` for invalid physical layouts.
`NUPP2623` and `NUPP2624` are free at the stated baseline; recheck the
registry before implementation. Do not reuse `2609`–`2622`.

Update the language reference, records-and-structs page, diagnostic examples
and LSP field inspection together. Explain the destination rule with the
table above and show copying, aliasing and owner lifetime in one example.
Explain default identity equality and ordinary struct keys with the example
above, including the distinction from declared `__eq`. Distinguish existing
LuaJIT behavior from the managed-reference and struct-key improvements that
still need implementation. Keep the optional custom Map out of this work.

Sources: [Lua object semantics](https://www.lua.org/manual/5.1/manual.html#2.2),
[LuaJIT FFI conversions](https://luajit.org/ext_ffi_semantics.html#convert),
[LuaJIT cdata lifetimes](https://luajit.org/ext_ffi_semantics.html#gc),
[LuaJIT cdata keys](https://luajit.org/ext_ffi_semantics.html#cdata_keys).

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
