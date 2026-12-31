# Editing a module with owned values

The [module driver](closure.nupp) compiles five modules and seven functions.
The [worker limits](../../src/compiler/edit/limits.nupp) import
[their constants](../../src/compiler/edit/capacity.nupp).
The [input reader](../realmodules.nupp) migrates the exported integer
annotations in memory and follows imports from the working tree.
A driver imports the limits, [a query bound](edition/kinds.nupp) and
the [ownership fixture](owned.nupp). These last two inputs are fixtures.
The historical run below used bootstrap source files for the limits and
query constants. The query engine remains outside this subset.

From the repository root on the MacBook Pro, run the following in order
under the exclusive heavy job lock. Build the host before disabling
automatic rebuilds.

```sh
./bin/nupp --version
export NUPP_CORE_AUTO_REBUILD=0
./bin/nupp test firstedittest --jobs=1
./bin/nupp run bench/first-edit/closure.nupp
REOPEN=1 ./bin/nupp run bench/first-edit/closure.nupp
RETAIN=1 ./bin/nupp run bench/first-edit/closure.nupp
SAMPLE=1 ./bin/nupp run bench/first-edit/closure.nupp
```

## Sharing

The [decision graph walkthrough](decisions.md) follows a pair of
branches through Shannon expansion, hash-consing and native selection.
It also explains the limits of the canonical form and how the compiler
handles effects.

## Frame and exits

A struct copy gets independent field values. Aliases of a record refer
to one owner. The [cleanup pass](ownership.md) now forwards scalar fields
through these aliases and can eliminate the owner's storage. The fixture
specializes a generic record and a list of integers, mutates both, yields
once, then returns a checked difference.
Use after an explicit drop fails at the offending source position.
Each failure edge records the live owners in reverse construction order.
The verifier checks this list against the construction history. Overflow
while initializing the second list element discards the first and
releases the older record. Overflow after sealing has no unfinished
prefix. Both exits end two owners.

The caller supplies a frame in ARM64 x2 or x64 rdx. The first four words
hold status, release count, discarded field count and result. The fifth
word records the declaration-relative operator position on overflow.
An alignment word follows. A suspended
task resumes with a cancellation flag in x3 or rcx. Only scalar values
live across the yield use persistent slots. Other scalar temporaries
use the native stack. The frame reserves space for at most 32 values and
24 fields. Ordinary decision leaves keep their original two-register ABI.

A call that completes before yielding needs no resume. The launcher checks
status before resuming or canceling. This keeps its code stable when a
callee becomes synchronous. The compiler compares a cleanup exit's
status, ordered owners and initialized prefix before sharing it.

## Edit trace

The numbers below predate scalar replacement. See the [updated fragment
sizes and timings](ownership.md) for the same ownership fixture.

Every step compares the executable's output with IR evaluation, then
compares the native fragments and output with a fresh build. Byte counts
include slot patches and their cleared suffixes. The initial link places
seven 1 KiB slots. The [first edit](README.md) describes the file,
signing and verification costs outside those counts.

| Change | Functions checked and selected | ARM64 bytes | x64 bytes |
| --- | --- | ---: | ---: |
| Imported worker limit | workers | 32 | 26 |
| Unchanged source | None | 0 | 0 |
| Private arithmetic edit | sum | 496 | 742 |
| Additional record field | sum | 520 | 785 |
| Remove the yield | sum, run, request | 496 | 742 |
| Repeat private edit after mapped reopen | None | 496 | 742 |

Removing the yield changes the effects read by both callers. Their tail
transfers encode to the same bytes. Only the callee slot needs patching.
The second process starts with empty memory, maps cached fragments,
links once and repeats the private edit.

## Measurements

Commit `0e97568f978ed3147a6fbbf89bb4f8210a89c47a` on
`ea79081b35e49025e5cfce1bf5051cb2ad7b06c5` used the same MacBook Pro,
OS and pinned host seed as the [initial measurements](README.md#edit-latency).
ARM64 ran natively and x64 ran under Rosetta. Each target and worker
limit ran 20 cycles in a running compiler with warm filesystem caches.
Cold starts each cycle with an empty workspace. The edit adds a different
integer to the record update. Unchanged repeats that edit. The timer
includes checking, linking, signing where required, file verification,
launch and output comparison. The IR reference and clean build run
outside the timer.

| Target | Worker limit | Step | Median ms | p95 ms | 95% interval for p95, ms |
| --- | ---: | --- | ---: | ---: | ---: |
| arm64 | 1 | cold | 155.4 | 232.8 | 160.0 to 294.2 |
| arm64 | 1 | edit | 150.6 | 158.0 | 151.1 to 158.3 |
| arm64 | 1 | unchanged | 6.8 | 7.3 | 7.0 to 20.4 |
| x86_64 | 1 | cold | 272.8 | 296.8 | 281.9 to 345.2 |
| x86_64 | 1 | edit | 269.7 | 290.7 | 276.0 to 294.7 |
| x86_64 | 1 | unchanged | 11.4 | 11.7 | 11.6 to 12.0 |
| arm64 | 4 | cold | 322.1 | 340.1 | 329.5 to 390.8 |
| arm64 | 4 | edit | 124.6 | 132.3 | 128.0 to 135.8 |
| arm64 | 4 | unchanged | 6.9 | 7.4 | 7.2 to 7.4 |
| x86_64 | 4 | cold | 418.1 | 426.9 | 421.3 to 427.6 |
| x86_64 | 4 | edit | 229.8 | 250.8 | 234.2 to 377.5 |
| x86_64 | 4 | unchanged | 11.1 | 11.8 | 11.3 to 11.9 |

The p95 is the 19th sorted observation. Intervals use percentiles 2.5 and
97.5 from 5,000 bootstrap resamples of each row. The same process runs
the groups in sequence. A single changed body runs on one thread under
both limits. The timings cannot establish a parallel speedup.

Each editor run made two cycles of 300 distinct edits with undo and 30
cancellations per cycle. The p95 for checking and selecting an edit
without linking ranged from 6.36 to 6.47 ms across the four runs. The
cache retained 129,908 bytes at edit 200 and 194,308 at edit 300 on
ARM64. The corresponding x64 counts were 186,939 and 279,739 bytes.
These counts include cached directory rows and fragments for undo,
excluding table overhead. Close cleared the workspace cache and revision
references. Process-private memory growth, collection by the bootstrap
host and language server latency remain unmeasured.

## Remaining limits

This subset supports acyclic imports, decimal integer constants, earlier
callees, fixed fields, constant array indices and straight-line functions
with at most one yield. It rejects conditional transfers to a framed
function. An unchanged editor buffer set skips parsing. Changed sets
still traverse the import closure before declaration reuse. General
generics, growing arrays, cross-module type layouts, multiple suspension
points, portable task replay and full conformance remain open.

Framed operations use the typed operation columns with in-memory cleanup
and layout data. The portable image writer rejects these functions until
it can encode their effects and ownership. These measurements cover the
development path under the bootstrap host. They do not measure a
self-hosted replacement compiler or native x64 hardware.
