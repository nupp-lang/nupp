---
category: Standard library
---

# Faster strings

Strings are checked, searched and compared a word or a vector at a time, read
a byte at a time without a call, joined with one allocation, and hashed only
when something needs the hash. No program changes to get this.

```nupp
local function field(line: string, name: string, value: string): string
    local at = 0
    while at < #line and line:byte(at) ~= 58 do     -- reads the byte in place
        at = at + 1
    end

    return `${line:sub(0, at)}: ${name}=${value}`   -- one join
end
```

## Requirements

- R1. Checking that text is UTF-8, plain search, equality and ordering read at
  least 8 bytes at a time wherever that many are left, on every target.
- R2. Typed code reads a byte of a string without a library call. The read
  gives an integer, never `nil`, and an index outside the string is an error.
- R3. A chain of `..`, an interpolated string, a run of `..=` on one local
  with no branch between them, or a `string.format` whose format is a
  literal, makes one string and no others, whatever its number of pieces.
- R4. A string's bytes are hashed at most once, and only for a string that is
  interned or used as a key.
- R5. `serde.json` decodes with the vector parser, and a decoded string makes
  one copy of its bytes at most.
- R6. A program prints, compares, sorts and iterates as it does today, except
  that the order of a plain table's `next` may change with the hash.
- R7. Everything this spec adds to `src/` uses only what the pinned seed
  understands, as [AGENTS.md](../../../AGENTS.md#the-stage-zero-compiler)
  requires.
- R8. A string with one owner that a loop appends to grows in place, so a
  loop of appends copies each byte a bounded number of times.
- R9. Where an assertion or a loop's condition proves that several byte reads
  are in range, none of them is checked again, and reads of neighbouring
  bytes that are joined into one number become one load.
- R10. `bytes.Buffer` appends a fixed-width integer at its end in one call,
  for 8, 16, 32 and 64 bits in both byte orders.

## Design

### Current state

Measured on 28 December 2026 with the seed 13 compiler, interpreted, on a
shared 2.1 GHz Xeon. Each is the best of several samples.

| Operation | Time |
| --- | ---: |
| `utf8.isvalid` of 1,000 bytes | 87,000 ns |
| A loop over 1,000 bytes with `s:byte(i)` | 271,000 ns |
| A plain `find` that misses in 7,200 bytes | 6,700 ns |
| `==` on two equal strings of 1,024 bytes | 680 ns |
| Six short pieces joined with `..` | 460 ns |
| The same six with `table.concat` | 280 ns |
| `sub` of 1,024 bytes | 1,500 ns |
| `sub` of 4,096 bytes | 5,600 ns |
| `serde.json.decodevalue` of one string of 1,000 bytes | 118,000 ns |

The causes, from the source:

- `utf8.isvalid` is library code that walks the text a byte at a time. It is
  most of the JSON time above.
- `string.byte` goes through the general library call.
- `corestrings.equal`, `corestrings.less` and the plain search in
  `gueststrings.search` compare single bytes.
- The lowering makes one `CONCAT2` call for each `..`, and for each piece of an
  interpolated string. Each call copies its bytes into a builder and then into
  the result, so all but the last result are thrown away.
- `corestrings.make` hashes every string of up to 4,096 bytes as it is made, a
  byte at a time. One of up to 40 bytes that is new is hashed a second time as
  it is interned.
- `nupp.codec.json.provider` selects the portable decoder, which is the only
  one.

### Scanning

One module of the core holds the scans: valid UTF-8, the first of a byte or of a
text, equality and order. Each works on 8-byte words, which every target has,
and takes vectors where the runtime's own backends have them. The bytes past
the last whole word are read one by one, never past the string's end.

The UTF-8 check skips words that are all ASCII and falls back to the byte
decoder for the rest. In edition 2 every string that is built from bytes
passes through it, so it is a core call, and `utf8.isvalid`, the string
constructors and the codecs all use it. A string cut from a valid one at
code point boundaries, or joined from valid ones, isn't checked again.

### Reading a byte

An instruction gives the byte at an index of a string as an `i64`, and leaves
the bounds and type cases to the instructions after it, as `LISTGET` does. The
interpreter and both native profiles each have it. Where a loop's bounds prove
the index, the optimizer leaves the check out, as it does for an `Array`.
`s:codes()` and the string helpers read through it too.

A string's bytes never move while the string is live, so a loop keeps their
address. The read is a borrow and changes no claim on the string.

The read has no `nil` answer. On 1 January 2027 the first-edit compiler's
sources wrote `assert(text:byte(at + 1))` 37 times, each to turn an optional
into an integer, and asserted the range besides. `fieldreader.little` makes
six checks for one four-byte load. With R2 and R9 that function is one
assertion and one load:

```nupp
export function little(text: string, at: integer): integer
    assert(at >= 0 and at + 4 <= #text)
    return text:byte(at) | (text:byte(at + 1) << 8) | (text:byte(at + 2) << 16) | (text:byte(at + 3) << 24)
end
```

A proof comes from a loop's condition, such as `while at < #text`, or from an
assertion that dominates the reads. A read with no proof keeps its check.
`bytes.u32le(text, at)` and its siblings for 16 and 64 bits and the other byte
order are library functions written this way, so code that reads fields of a
file doesn't write the shifts.

### Joining

The lowering collects the pieces of a `..` chain or an interpolated string
whose types are known to be strings or numbers, and makes one call with all of
them. The call adds up the lengths, allocates the result, and copies each piece
once. The pieces are evaluated in the order written.

A piece of any other type may have a `__concat` or a `__tostring` of its own, so
a chain with one keeps today's calls and their order. The two sides of it are
still joined whole.

A run of `..=` on one local, with no branch or loop between the statements,
is the same chain written down the page, and is joined the same way. Reading
the local's length between two of them, as an encoder does to find a jump's
distance, reads a running total and ends no run.

`string.format` with a literal format is split where it is compiled into its
fixed text and its directives. Those with no flags, width or precision,
which are `%s`, `%d`, `%q` and `%%`, become pieces of a join. Any other
directive keeps the library's formatter for that piece alone. Of 2,060 format
calls in `src` on 1 January 2027, 1,670 had a literal format, and fewer than
100 of their directives carried a width or a precision.

### Appending in a loop

A loop that appends to a string with one owner grows the string in place. The
string keeps spare room behind its bytes, as an `Array` does, and an append
that fits copies only the new piece. The ownership plan already says whether
another reference to the string exists. Where one does, the append copies, as
it does today.

A function that returns a string its caller appends at once, such as one that
gives an instruction's four bytes, writes into the caller's string where the
call is inlined. Otherwise it makes its own string and the caller copies it.

An explicit `bytes.Buffer` is for a value that a loop hands to other
functions to fill. `put` appends bytes, and `putu8`, `putu16le`, `putu32le`,
`putu64le` and their `be` forms append a number without making a string. The
writes at an offset that exist today, such as `writeu16be`, fill in a place
left earlier.

The first-edit compiler shows each shape. Of its 126 `..=`, 56 stood outside
any loop and 70 inside one, and 100 lines chained two or more `..`.

### Hashing

The hash reads 8 bytes at a time. A string over the intern limit is made
without one, and `corestrings.prepare` works it out when the string is first
used as a key. Interning hands the hash it looked up with to the insertion.

Compiled images hold strings with their hashes, so an image names its hash and
one that names another is hashed again as it loads. The pinned seed's images
stay readable that way. Edition 2's maps keep insertion order, and only a plain
table's `next` can show a new hash.

### JSON

`serde.json` moves to the vector parser once its results match the portable
one's over the codec's tests and it is no slower on any case of
`bench/json`. The portable decoder stays for targets the vector one can't run
on. Text the scan has already checked isn't checked again as strings are made
from it.

### Without a collector

The core is moving to
[storage with inferred owners](../../design/planning/rewrite-core/placement-and-collector.md)
and no garbage collector. A string there is freed when its last claim goes. This spec holds no claims of
its own and leaves these to the ownership work:

- a string that never leaves its function, which is
  [`nogc-strings`](../compiler/nogc.md#tasks);
- the intern table's weak entries, and a lookup that meets a string being
  freed, which are
  [`collector-weak-primitive`](../runtime/collector-and-barrier.md#tasks).

A long string cut from a longer one could share its bytes instead of copying
them. It would hold a claim on the whole source, so a short piece could keep a
large input alive. With hashing gone from `sub`, copying is cheap enough that
this isn't built until the measurement below asks for it.

### Short strings kept inline

A slot of 16 bytes could hold a string of up to about 15 bytes itself. It would
belong to `string`, so records, structs, arrays and maps would all have it.

- For it: no allocation, no intern lookup and no claim to count for a short
  string. The last of these is new with inferred owners.
- Against it: each slot is twice as wide, which loses where a few strings
  repeat, equality takes more than one comparison of addresses, and every reader
  of a string has two forms to handle.

The owner decided on 28 December 2026 to leave how strings are stored as it is.
The last task only measures, and a change of storage is a decision for the owner
with those numbers.

### Rejected alternatives

- **Short strings in the tagged value itself.** Five or six bytes fit beside a
  tag. They have no address, so every reader needs a second case, for strings
  that are already interned.
- **Joining lazily.** A string that is a tree of its pieces makes appending
  cheap and puts a check before every read of a string's bytes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_strings_scan["strings-scan Read text in words and vectors"]
    strings_scan_utf8["strings-scan-utf8 Check UTF-8 in the core (R1)"]
    strings_scan_compare["strings-scan-compare Search, compare and order in words (R1)"]
    strings_scan_timed["strings-scan-timed Record the times"]
  end
  subgraph phase_strings_hash["strings-hash Hash less"]
    strings_hash_late["strings-hash-late Hash a long string when it is a key (R4)"]
    strings_hash_words["strings-hash-words Hash 8 bytes at a time (R4, R6)"]
  end
  subgraph phase_strings_join["strings-join Join once"]
    strings_join_call["strings-join-call Join any number of pieces in one call (R3)"]
    strings_join_order["strings-join-order Keep the order around types with their own __concat (R3, R6)"]
  end
  subgraph phase_strings_bytes["strings-bytes Read a byte without a call"]
    strings_byte_opcode["strings-byte-opcode Read a string's byte in typed code (R2)"]
    strings_byte_library["strings-byte-library Read through it in the library (R2)"]
  end
  subgraph phase_strings_json["strings-json Decode JSON with the vector parser"]
    strings_json_measured["strings-json-measured Count what a decode costs (R5)"]
    strings_json_selected["strings-json-selected Select the vector parser (R5)"]
  end
  subgraph phase_strings_storage["strings-storage Measure short strings kept inline"]
    strings_storage["strings-storage Measure short strings kept inline"]
  end
  spec_collector_and_barrier[["spec collector-and-barrier"]]
  strings_scan_utf8 --> strings_scan_compare
  strings_scan_compare --> strings_scan_timed
  strings_scan_timed --> strings_hash_late
  strings_hash_late --> strings_hash_words
  strings_hash_words --> strings_join_call
  strings_join_call --> strings_join_order
  strings_join_order --> strings_byte_opcode
  strings_byte_opcode --> strings_byte_library
  strings_byte_library --> strings_json_measured
  strings_json_measured --> strings_json_selected
  strings_json_selected --> strings_storage
  spec_collector_and_barrier --> strings_storage
```
<!-- /task-graph -->

## Tasks

- [ ] `strings-scan` Read text in words and vectors (**PHASE**)
  - [ ] `strings-scan-utf8` Check UTF-8 in the core (R1)
    - The check agrees with the byte decoder on every sequence of up to 4 bytes from each class of lead and continuation byte, at each of 8 starting alignments, and at every split of a longer text around a word's edge.
    - `utf8.isvalid`, `utf8.validprefixlen` and the codecs use it, and an in-process test shows a string joined from valid ones isn't checked again.
  - [ ] `strings-scan-compare` Search, compare and order in words (R1)
    - `find` with plain text, `==` and `<` agree with a byte loop over random strings of 0 to 100 bytes that differ at each position, including bytes above 127 and embedded zeros.
    - A string that ends at the last byte of a mapped page is scanned without touching the next page, by an in-process test.
  - [ ] `strings-scan-timed` Record the times
    - `bench/strings` times each row of [Current state](#current-state), interpreted and compiled, and its README gives the times before and after this phase on both gate machines.
- [ ] `strings-hash` Hash less (**PHASE**)
  - [ ] `strings-hash-late` Hash a long string when it is a key (R4)
    - An in-process test counts hashed bytes: none for a string over the intern limit that is built, cut, compared and printed, and its length once when it is used as a key twice.
    - A new short string's bytes are hashed once.
  - [ ] `strings-hash-words` Hash 8 bytes at a time (R4, R6)
    - Door: one-way: an image names the hash its strings carry.
    - The pinned seed's image and one of today's load and find every key, and the suites pass with the hash's starting value changed, which shows that nothing depends on a plain table's order.
- [ ] `strings-join` Join once (**PHASE**)
  - [ ] `strings-join-call` Join any number of pieces in one call (R3)
    - Door: one-way: the call's id becomes part of the chunk format.
    - An in-process test counts one string made for a chain of 2, 6 and 40 pieces and for an interpolated string, and the same text as today for strings, integers and floats.
  - [ ] `strings-join-order` Keep the order around types with their own `__concat` (R3, R6)
    - A chain with such a value in each position calls the same methods with the same operands in the same order as today, including one that raises.
  - [ ] `strings-join-run` Join a run of `..=` (R3)
    - An in-process test counts one string made for five `..=` on one local, and for the same five with the local's length read between them, and two where a branch separates them.
  - [ ] `strings-join-format` Join a literal format (R3, R6)
    - A format of fixed text with `%s`, `%d`, `%q` and `%%` makes one string and calls no formatter, and gives the library's text for strings, integers, floats, `nil` and a value with `__tostring`. A directive with a width keeps the library's text.
- [ ] `strings-append` Append in place (**PHASE**)
  - [ ] `strings-append-owned` Grow a string with one owner (R8)
    - A loop of 10,000 one-byte appends allocates at most 20 times, by an in-process count, and gives the same string as `table.concat`.
    - A string that a second local also holds is left unchanged by an append through the first.
  - [ ] `strings-append-buffer` Append numbers to a buffer (R10)
    - `bufferapitest` covers each width and byte order at the end of an empty buffer, after other bytes and across a growth, and a value outside the width is an error.
- [ ] `strings-bytes` Read a byte without a call (**PHASE**)
  - [ ] `strings-byte-opcode` Read a string's byte in typed code (R2)
    - Door: one-way: the opcode becomes part of the chunk format.
    - The typed code of a loop over `s:byte(i)` makes no library call. An index outside the string, a negative one and a value that isn't a string answer as they do today, by conformance cases on the interpreter and both native profiles.
    - `load` refuses a chunk whose instruction names a slot of another kind.
  - [ ] `strings-byte-proved` Drop proved checks and merge loads (R9)
    - The typed code of `while at < #text` reading `text:byte(at)` holds no range check, and that of four reads under one assertion holds one load and no check. A read with no proof keeps its check.
    - `bytes.u32le`, `u32be` and the 16 and 64 bit forms agree with the shifts written out, over every offset of a 16-byte string, and an offset that leaves too few bytes is an error.
  - [ ] `strings-byte-library` Read through it in the library (R2)
    - `codes`, `fields`, `trim` and the JSON number scanner make no library call for a byte, and `bench/strings` gives their times before and after.
- [ ] `strings-json` Decode JSON with the vector parser (**PHASE**)
  - [ ] `strings-json-measured` Count what a decode costs (R5)
    - `bench/json` has string-heavy cases, of short distinct, short repeated and 1,000-byte strings, and reports time, allocations and bytes copied for each on both gate machines.
  - [ ] `strings-json-selected` Select the vector parser (R5)
    - Values, errors and byte positions match the portable decoder's over the codec's tests and random documents, and the string-heavy cases copy each string's bytes at most once.
    - A target without the vector parser still decodes, by an in-process test that selects the portable one.
- [ ] `strings-storage` Measure short strings kept inline (**PHASE**)
  - Depends on spec: `collector-and-barrier`
  - `bench/strings` compares today's slot with a 16-byte one on the JSON cases, an array of short strings and a map keyed by them, giving time, allocations, claims counted and bytes held, and this spec links the results.
  - The owner is given a recommendation from those numbers, and no storage changes in this phase.
