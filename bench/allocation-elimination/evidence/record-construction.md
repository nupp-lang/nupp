# What building a record costs

A loop that builds a three-field record, stores it and reads one field,
20 million times, on arm64 macOS 26.6 (Apple M5 Pro), interpreted. Times
are per iteration from `os.clock`, two runs each; the host's load average
was 7.

| Loop body | ns | Over the loop alone |
| --- | ---: | ---: |
| A store and an add, no table | 43 to 44 | |
| `{}` | 45 to 50 | 2 to 6 |
| `{x = i}` | 86 to 87 | 42 |
| `{x = i, y = 2}` | 102 to 104 | 59 |
| `{x = i, y = 2, z = 3}` | 119 to 127 | 80 |
| `Point(x = i, y = 2, z = 3)` | 150 to 155 | 109 |
| `{x = i, y = 2, z = 3, w = 4}` | 148 to 154 | 108 |

A record is a table of 128 bytes, a 32-byte header and a 96-byte body,
with a list of two-word entries beside it that starts at two entries
and grows to three, four, six, eight and twelve.

## Where the time goes

- Allocating and collecting the table: about 5 ns.
- The first field: about 40 ns. Half is the `K` and `SetIdx` every field
  takes, half is taking the list from its pool.
- Each further field: 17 to 25 ns, two interpreted instructions. The
  empty loop runs about 7 ns an instruction.
- Growing the list, once for three fields and twice for four: under
  10 ns each.
- The class: about 30 ns for `setmetatable`, a library call and the two
  moves that stage its operands.

The allocator and the collector are a twentieth of the cost. The rest is
ten interpreted instructions and one library call, so the cuts are the
compiler's: native code for the stores
([the owned backend](../../../specs/design/compiler/partial-evaluation-compiler/nupp-owned-backend.md)),
and no instance at all where a record does not escape (stage A1 to A3 of
[allocation elimination](../../../specs/todo/performance/nupp-allocation-elimination.md)).

## Considered and left

- A size on `NewTable`, so the list is taken once at its final room.
  It saves the growth, under 10 ns of 109, for a new operand on a core
  instruction that every reader of the bytecode would have to learn.
- Starting every list at four entries. It saves the same growth and
  adds 32 bytes to every table of one or two keys.
