---
repo: nupp
category: Standard library
---

# Byte types: four concepts

## Design

Owner decision, 2026-11-05. The audit behind it is
byte-types-audit-2026-11-05 (removed; see Git history).

The agreed target has four byte concepts. Representation and lifetime belong to the
runtime and the type system; they are not separate types.
Read-only byte views use `Span<uint8>` directly, without a dedicated alias.

| Concept | Is | Replaces |
|---|---|---|
| `string` | Immutable bytes. Long strings are stored out of line in shared, refcounted storage. | `bytes.SharedBytes`, `io.ByteView` |
| `{T}` (written as `table.Array<T>` while the migration runs) | Mutable typed elements. Ownership comes from `affine(...)`, and the runtime picks the storage. | `nupp.array.Array`, `nupp.array.Bytes`, `heap.Array`; `soa` becomes a layout option |
| `Span<T>` / `WriteSpan<T>` | A borrowed window over a string (read-only) or an array. | `io.ByteView`, `SharedBytes:view`, `Buffer:readspan()` |
| `io.Reader` / `io.Writer` | Streams over any of the above. | (kept) |

`bytes.Buffer` is a growable `{uint8}` with a read cursor. It replaces
`string.buffer` and the former byte builder. Its `tostring()` makes the string
without copying the bytes. `carray` stays the FFI's raw array.
Custom byte sources implement `io.Reader`; there is no separate queue protocol.

### The `bytes.Buffer` surface

Storage is `{base, len, cap, read}`. The readable bytes are `[read, len)`.
Buffer and SharedBytes storage offsets are zero-based. Span indices and
`Buffer:span(first, last)` endpoints are one-based and inclusive, relative to
the unread window; `buffer:span(1, 3)` views its first three unread bytes.

The public types are `bytes.Buffer`, `bytes.BufferWriteLease` and
`bytes.SharedBytes`; `io.Reader` and `io.Writer` remain streams. Main's typed
lazy `bytes.Buffer` facade retains the canonical nominal origin
`nupp.io.internal.bytes`, including freeze effects.

- `Buffer.create(initial: integer | string?)`; `#buf`; `reset()`. The affine destroy frees it.
- `put(...)` appends strings, numbers, spans and buffers; `putf(fmt, ...)`
  appends formatted text.
- `reserve(n)` returns a lease with `span()` and `commit(n)`. Its span is
  `Writable<uint8>`, an affine `WriteSpan<uint8>`. End that borrow before
  committing. It is the only reserve shape.
- `get(n?)` returns a string and `skip(n)` consumes. Both move `read`.
- `span(first?, last?)` returns a borrowed `Span<uint8>`.
- `tostring()` / `tostring(buf)` makes a string from `[read, len)`.
- `reader()` reads from the buffer; `writer()` appends to it. A writer that
  clears first is `reset():writer()`.
- Luau's typed reads and writes, `copy` and `fill` (Decision 11) stay as
  methods. Serialization (`encode`/`decode`) moves to serde.

**The no-copy rule:**
- `tostring()` and `get(n)` make a long-string header over the buffer's
  storage and mark that range shared.
- A shared range is never written in place:
  - appends into unshared slack past `len` do not detach;
  - consuming moves only `read`;
  - `reset()` and compaction take fresh storage;
  - only a write overlapping a shared range detaches first. It copies the
    Buffer's initialized bytes `[0, len)`, excluding unused capacity, then writes
    into that fresh storage. Immutable string bytes and their borrowed pointers
    stay at their original addresses.
- Results at or under the intern limit (40 bytes) are copied and interned.
- A result covering less than a quarter of its storage block is copied, so a
  small string does not pin a large block. `SHARE_MIN_FRACTION` is a named
  constant.

Native ownership clarification (2026-11-06): the owner delegated this choice
for Nupp's future. Stable pointers are part of `Span:ref()`'s native-call
contract, not just LuaJIT's implementation. Keeping Buffer contiguous and
moving its mutable backing on overlap preserves immutable strings and spans
without retargeting readers across workers. Current typed Buffer reads still
expose consumed prefix bytes, so `[0, len)` includes those bytes until reset or
an explicit operation removes them. Track active shared ranges so writes into
unshared space do not detach; consuming changes only `read`.
Shrinking changes the logical length without copying. Active shared ranges may
still extend beyond that length, so a later append or zero-fill checks its
actual written range and detaches if it overlaps one of them.

### Landed API and remaining transport work

The main namespace move at
[`fd28715ad`](https://github.com/nupp-lang/nupp/commit/fd28715ad)
places byte storage and views under bytes, with streams under io.
The [byte facade](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/bytes/init.nupp)
and [type declarations](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/bytes/internal/bytestypes.nupp)
are present in the accepted native core. The
[worker plan](../../standard-library/workers-and-channels.md#design) records shipped move and channel
behavior. Validate aliasing, borrow lifetime and copy cost with the
current provider before claiming the target no-copy model.

### Differences from Lua

None. `string.buffer` is a LuaJIT extension, so its removal joins
Decision 12's list of removed LuaJIT extensions. Long strings not being
interned cannot be observed from Lua.

## Implementation

This spec provides design or historical context. Its implementation work is tracked in the owning spec.
