---
order: 180
---

# Standard library

Nupp's standard library provides types, text, data formats, I/O, and application
tools. Its APIs live in builtin tables such as `math` and in declared modules
such as `bytes`.

```nupp
local digest = bytes.digest("sha256"):computehex("payload")
print(#digest, math.lerp(10, 20, 0.25))
```

## Intrinsics and declared modules

Compiler intrinsics live in their subject namespaces, such as `types`, `simd`,
and `own`. The compiler selects their implementations from the members checked
source reaches. Typed storage uses [](table.Array); [](bytes.Buffer) owns growable
byte buffers. See [bytes.md](bytes.md) for storage, spans, ownership, and copies.

Nupp-authored libraries outside that surface are ordinary declared modules on
disk. A qualified module path loads one only when the source uses it:

```nupp
const span = bytes.span

const text = "four"
local bytes = span.fromstring(text)
```

The full qualified form reaches the same declared file without the short
binding:

```nupp
const text = "four"
local bytes = bytes.span.fromstring(text)
```

It lowers to one hidden import in the containing module. It does not build a
global `bytes.span` table and does not add a load check at every call. The same
rule applies to a dependency root such as `tecs`. See [modules.md](../../language/modules.md)
for how a declared module is named and resolved.

## Library modules

These libraries are available by name.

- [](bytes.digest) provides incremental MD5, SHA-1, SHA-256 and SHA-512
  with algorithm lookup, output-size metadata and consuming finalization.
- [](bytes.checksum) provides Adler-32 and explicitly named CRC variants
  as numeric values; protocols choose their serialization byte order.
- [](bytes.mac) provides keyed authentication, including HMAC-SHA256.
- [](bytes.fnv1a64) hashes bytes with FNV-1a.
- [](serde.json) and [](bytes) encode and decode
  representations. [](serde.valuebuilder) supports codec authors.
- [](utf8) validates and walks UTF-8 text.
- `regex.compile` builds a reusable pattern using the syntax of Rust's
  `regex` crate. Use `pattern:find(text)` for the first match or
  `pattern:each(text)` for all non-overlapping matches.
- [](serde) binds application types to reusable serialization schemas.
- `table.createset` builds a counted set. See
  [sets.md](../../language/types/sets.md) for membership, operators, and
  in-place updates.
- [](bytes.Bitset) is a growable set of bit positions. [](table.Pool) leases
  cleared records or zero-filled struct rows of one declaration. Released instances become reusable immediately,
  and an idle pool resets without discarding its allocations.
- [](types.Store) is a bag of values indexed by the typed keys [](types.Key)
  creates.
- `os.info()` reports execution platform, architecture, endianness, pointer
  width and available parallelism. `os.uuid(4)` and `os.uuid(7)` generate
  identifiers; `os.monotonic()` and `os.walltime()` read the host clocks. See
  [System services](../system.md) for their contracts.
- [](os.host) asks whatever runs the program, a page or an embedding
  application, for something by kind, and carries streams between them.
  [](os.host) runs an embedded component's operations for a host-owned
  loop. See [host.md](../host.md).
- [](bytes.Buffer) owns growable byte storage. [](io) provides readers, writers,
  and typed scalar reads and writes. [](bytes.SharedBytes) shares immutable
  engine storage across workers and lends byte views without copying.
- [](os) owns the filesystem: metadata, directories, links, temporary paths, and app storage roots.
- [](io.net) owns listeners, plain connections, and TLS sessions.
- [](io) models filesystem paths and resource identifiers.
- [](debug.log) owns leveled logging over a swappable destination.
- [](math) owns scalar and two-dimensional vector helpers.
- [](bytes.span) owns rooted, bounds-checked shared and writable C array views.
- [](table.Array) holds mutable typed elements, with packed and
  [columnar](structure-of-arrays.md) layouts.
- [](io.gpu) owns resident buffers, generated kernel dispatches, and tensor views.
  [](io.gpu.Layout) provides checked layout transformations.
- `io.window` opens one window and pumps its frames on the process main thread.
- `io.gamepad` reports attached gamepads by slot, with typed events and level queries.
- [](os.randombytes) provides cryptographically secure random bytes.
  `math.Random` generates [repeatable sequences](../math.md#random-sequences).
- [](coroutine.suspend) waits for a callback result. [](coroutine) owns
  application task scopes, and [](coroutine.Scope.work) provides isolated worker
  lanes. [](coroutine.source) registers readiness sources.
  [](coroutine.host) polls them and installs the handler that decides which
  coroutine runs while something is parked.
- [](os) provides monotonic and wall clocks. [](coroutine) owns sleeps and
  deadlines.

See [gpu.md](../../performance/ahead-of-time/gpu.md) for GPU kernels, and [workers.md](../concurrency/workers.md) for the worker
scheduler and sendable values.

### Filling a table range

`table.fill(t, value, first, last)` assigns the same value to an inclusive range
of integer keys in a mutable general table. The bounds default to 1 and the raw
length at entry. Supply both bounds when filling a sparse range. Each bound
you supply must be a positive integer. A nonempty range covers
`last - first + 1` keys. Reversed bounds select an empty range. The runtime
checks the bounds and the range size before writing any keys.

Passing nil clears the selected keys. Reference values remain shared. The
operation never calls `__index`, `__newindex` or `__len`. Sets,
closed records, and packed storage require their own operations.

```nupp
local states: {string} = {"queued", "queued", "queued"}
table.fill(states, "ready", 1, 2)
```

### Reserving table capacity

`table.reserve(t, nseq, nrec)` requests a minimum number of sequence slots and
space for at least `nrec` hash entries. Omit either count to leave that region's
requirement unchanged. Counts must be nonnegative integers. The core may round
them up. Reserving space preserves all entries, and failure leaves the table's
existing storage intact.

`table.capacity(t)` returns the allocated sequence slots and the number of hash
entries the table can accommodate under its load policy. It reads both counts
without scanning entries or allocating. The counts include unused slots and
use the same units as `table.reserve`. Frozen general tables allow inspection.

These operations support general tables with open integer keys on the native
core. Packed arrays, sets, and closed records use their own operations.
`table.fill`, `table.reserve`, and `table.capacity` are available on macOS
ARM64, Linux ARM64 and x86-64, and Windows ARM64 and x86-64. The browser host profile excludes these operations.

## Availability and initialization

Compiler namespaces and builtin-table extensions use canonical declarations.
Use builtin libraries through their qualified names. The compiler inserts the
module loads those references need. The build binds builtin implementations for
the selected target.

### Selection follows use

A member's implementation is emitted only when checked source resolves that
member, and an alias stays as precise as the name it came from:

```nupp
const uuid = os.uuid
print(uuid(4))
```

A `binary` target's runtime links a native facility, such as compression or
the HTTP client, only when the program's image reaches a module that needs it;
see [Native runtime](../../../reference/native-runtime.md#facility-selection).
SHA-256 needs none: it is Nupp rather than a native provider.

## Byte positions

Offsets in `bytes.Buffer`, `bytes.SharedBytes` and open files count bytes
from zero. Specify a range with an offset and a byte count.

In the default edition, the first element of an array, [span](bytes.md#index-bases)
or [SoA view](structure-of-arrays.md) is at position 1. String positions
also start at 1. Subtract one from a `string.find` result before using it
as a byte offset into a buffer containing the same text.

In [edition 2](../../projects/build.md#editions), every position starts at
0: an array, `string.sub`, `string.byte`, and the positions `string.find`,
`utf8.decodeat` and `utf8.decodebefore` take and report. A position from
`string.find` is then the byte offset of the same text in a buffer.

Edition 2 checks UTF-8 when creating strings from bytes, files or C.
Use `bytes.Buffer` or `bytes.SharedBytes` for binary data.

## Strings

The `string` table's helpers work on plain text, with no pattern syntax, and
each is also a method of every string. An `init` argument reads as
`string.sub`'s start does: a negative one counts from the end.

```nupp
local path = "src/main.nupp"
local name, isnupp = path:cutsuffix(".nupp")
print(name, isnupp, path:index("/"), path:rindex("/"), path:has("main"))
print(table.concat(("a,,b"):split(","), "|"), #(" a  b "):fields(), (" x "):trim())
print(("a.b.c"):replace(".", "/"), ("banana"):count("an"))
for offset, code in ("h\u{e9}"):codes() do
    print(offset, code)
end
```

`index` and `rindex` answer where text starts, or nil; `has`, `startswith` and
`endswith` test for it; `cutprefix` and `cutsuffix` answer the rest and whether
the affix was there. `replace` and `count` read non-overlapping occurrences left
to right, and `split` keeps the empty piece between adjacent separators: none of
`replace`, `count` and `split` takes empty text to look for. `fields` and the
trims use Unicode white space unless a trim is given the set of scalars to
remove. `lines` yields each line without its `"\n"` or one `"\r"` before it,
and `fromcodes` encodes scalars as UTF-8.

`byteat` reads one byte at an offset counted from zero in every edition, and
always answers an integer: an offset outside the string is an error, where
`string.byte` answers nothing. `bytes.u16le`, `u16be`, `u32le`, `u32be`, `u64le`
and `u64be` read a wider unsigned value from a string the same way.

An edition 1 string may hold bytes that are not UTF-8. `codes` yields a byte
that starts no valid sequence on its own, negated, so `"\xff"` yields `-255`;
the trims treat such a byte as a unit of its own.

## Errors and ownership

Check each operation's return signature before handling a failure. The typed
file, process, network, TLS and HTTP services use [](io.Error), whose `kind`
identifies failures such as `"notfound"`. The stream function `io.open`
and `bytes.SharedBytes.readfile` return string reasons. Invalid arguments may
raise instead of returning a failure value.

A result declared `affine(...)` has a cleanup obligation: its local scope drops
it, and `own.drop` ends its lifetime early. Other values have different storage
lifetimes. `table.Array` and struct pool pages use managed storage; shared-byte
regions retain engine references. `bytes.Buffer` is affine and releases its
storage when its owner is dropped.

A writer that buffers output reports delivery failures through `flush`. Check
that result before closing when delivery matters. See
[ownership.md](../ownership/index.md) for affine ownership and borrowing.
