# Iterator state, read-only empty tables and returned results

Allocation sites (`NUPP_ALLOCATION_SITES=1`) from a cold `nupp check` of
`src/nupp/compiler/pe/graphsimplify.nupp` with one worker named three causes
that no escape analysis of records reaches, because none of them is a record:

| Cause | Share of 77M allocations |
| --- | ---: |
| The state table of each `pairs` loop | 6.8% |
| `x or {}` whose value is only read | 8.4% |
| The pack a library wrapper returns `string.find` and its kin in | about 11% |

## What changed

- A `pairs` loop keeps its key as the loop's control and asks for the next
  (`PAIRS_NEXT`). It makes no state table.
- An empty constructor whose value is only read, by an index, `#`, a truth
  test, a raw read or a `pairs` step, stands for one frozen empty table
  (`EMPTY_TABLE`, `nupp.compiler.vm.emptytables`). Any other use keeps the
  allocation: a store, a call, a comparison, a return or a capture.
- A function that returns a library call's every result leaves them in the
  scope's one result pack (`fills`), which the return reads at once.
  `next` gained the same form (`NEXT_FILL`).

## Measurements

The same check, one worker, empty caches, on arm64 macOS 26.6 (Apple M5
Pro). The compiler before is `main` at 6a28eef6a.

| | Before | After |
| --- | ---: | ---: |
| Allocations | 71,528,523 | 53,932,082 |
| Tables | 58,101,334 | 39,092,125 |
| Strings | 3,742,735 | 4,507,200 |
| Closures | 2,937,725 | 3,103,524 |
| Cells | 5,991,777 | 6,366,833 |
| Boxed integers | 15,588 | 15,503 |
| Objects swept | 71,958,571 | 55,646,144 |
| Minor collections | 262 | 209 |

Counts other than tables move by a few percent between runs, because the
check's own worker scheduling does. The two runs were taken on a host busy
with other builds, so their times are not given; see
[the collector's shares](../../../docs/evidence/generational-gc/minor-collection-shares.md)
for times from a quieter run.

Three loops of 100,000 iterations each, over a one-entry table with
`pairs`, over `m.x or {}` with `ipairs`, and `#(m.x or {})`, report no
allocation site in the program after the change. Each allocated one table
per iteration before it. A method call `s:find(...)` through the library
wrapper allocates nothing either.

## What is left

Tables are still 72% of what a check allocates. The largest remaining
causes, from the site profile, are plain constructors that escape (32% of
the earlier total), cells of captured locals (8%) and closures (4%).
Wide integers that live across a loop's back edge are boxed each
iteration (36M boxes in an 18M-iteration multiply-and-add loop); keeping them needs
typed registers in the backend, not a wider `EXACT_INTEGER_CHAIN`, which
would add a library call to every small-integer expression.
