# Editing a module with owned values

The [module driver](closure.nupp) compiles five modules and seven functions.
Two modules belong to the new compiler itself. [Worker and decision
limits](../../src/compiler/edit/limits.nupp) import [their constants](../../src/compiler/edit/capacity.nupp).
The driver also reads the existing [query kind declarations](../../src/nupp/compiler/queries/kindnumbers.nupp)
as source data. A root module calls the limits and the [ownership
fixture](owned.nupp). This measures a small dependency closure. The query
engine and its full session are still outside the subset.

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

The [selector](../../src/compiler/edit/decisions.nupp) constructs a
multi-terminal reduced ordered binary decision diagram per pure function.
The terminals are integer returns and opaque tail transfers. A test
compares plain signed integers. Normalization orders equality operands
and uses branch polarity for negated tests. Signed less-than precedes
equality. Operand identities break ties deterministically.

For a decision with test P and children A and B, choose the earliest
predicate V among P and the roots of A and B. If V is P, the true edge
takes A restricted to P true, and the false edge takes B restricted to
P false. Otherwise, recursively select P with both children restricted
to V true, then again with both restricted to V false. Join those two
results under V. This is Shannon expansion. Because each child is
ordered, restricting by the earliest variable needs to inspect only
the child's root.

A unique table interns a predicate ID and two successor IDs after a
full comparison. Equal successors eliminate the test. A separate table
memoizes the selection problem using three 20-bit IDs. The limits on
construction keep the fields disjoint. The compiler visits the result
from the root and numbers the reachable nodes in a fixed order before
analyzing machine flags. This keeps discarded paths out of joins.

[Smithy’s BDD builder](https://github.com/smithy-lang/smithy/blob/3109c8e7815d26375dc8f123afc6edff31f8defc/smithy-rules-engine/src/main/java/software/amazon/smithy/rulesengine/logic/bdd/BddBuilder.java#L369-L420)
uses the same separation between node uniqueness and memoized
if-then-else operations. Its complemented edges support Boolean
subgraphs. Nupp uses normalized branch polarity for these comparisons.
A return value or tail call has no Boolean complement.

The [graph test](../../tests/compiler/ir/firstedittest.nupp) compiles
all 256 truth tables over three symbolic predicates in all six source
orders. It compares the numbered graphs, checks strict ordering and
uniqueness, and evaluates all 12,288 symbolic outcomes. One order
forces all node hashes to collide. These tests establish equivalence
over Boolean assignments. No arithmetic solver relates the predicates.
An exhausted work or node budget preserves the original control flow.

## Frame and exits

A struct copy gets independent field values. Aliases of a record share
its frame storage. The fixture specializes a generic record and a list
of integers, mutates both, yields once, then returns a checked difference.
Use after an explicit drop fails at the offending source position.
Each failure edge records the live owners in reverse construction order.
The verifier checks this list against the construction history. Overflow
while initializing the second list element discards the first and
releases the older record. Overflow after sealing has no unfinished
prefix. Both exits end two owners.

The caller supplies a frame in ARM64 x2 or x64 rdx. The first four words
hold status, release count, discarded field count and result. A suspended
task resumes with a cancellation flag in x3 or rcx. Only scalar values
live across the yield use persistent slots. Other scalar temporaries
use the native stack. The frame reserves space for at most 32 values and
24 fields. Ordinary decision leaves keep their original two-register ABI.

A call that completes before yielding needs no resume. The launcher checks
status before resuming or canceling. This keeps its code stable when a
callee becomes synchronous. The compiler compares a cleanup exit's
status, ordered owners and initialized prefix before sharing it.

## Edit trace

Every step compares the executable's output with IR evaluation, then
compares the native fragments and output with a fresh build. Byte counts
include slot patches and their cleared suffixes. The initial link places
seven 1 KiB slots. The [first edit](README.md) describes the file,
signing and verification costs outside those counts.

| Change | Functions checked and selected | ARM64 bytes | x64 bytes |
| --- | --- | ---: | ---: |
| Imported worker limit | workers | 32 | 34 |
| Unchanged source | None | 0 | 0 |
| Private arithmetic edit | sum | 476 | 713 |
| Additional record field | sum | 500 | 756 |
| Remove the yield | sum, run, request | 476 | 713 |
| Repeat private edit after mapped reopen | None | 476 | 713 |

Removing the yield changes the effects read by both callers. Their tail
transfers encode to the same bytes. Only the callee slot needs patching.
The second process starts with empty memory, maps cached fragments,
links once and repeats the private edit.

## Measurements

Commit `79a35ed57deebe261aae4e6c7f501a4a667b4692` on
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
| arm64 | 1 | cold | 153.4 | 158.9 | 154.5 to 181.1 |
| arm64 | 1 | edit | 150.1 | 157.7 | 150.8 to 158.1 |
| arm64 | 1 | unchanged | 6.9 | 7.4 | 7.1 to 23.4 |
| x86_64 | 1 | cold | 266.5 | 275.2 | 272.5 to 298.3 |
| x86_64 | 1 | edit | 268.5 | 274.6 | 271.0 to 284.0 |
| x86_64 | 1 | unchanged | 11.0 | 11.8 | 11.2 to 11.9 |
| arm64 | 4 | cold | 316.0 | 330.9 | 322.0 to 333.2 |
| arm64 | 4 | edit | 123.2 | 131.1 | 125.7 to 254.6 |
| arm64 | 4 | unchanged | 6.9 | 7.3 | 7.0 to 7.4 |
| x86_64 | 4 | cold | 408.0 | 415.9 | 411.5 to 417.5 |
| x86_64 | 4 | edit | 225.3 | 228.8 | 227.3 to 230.4 |
| x86_64 | 4 | unchanged | 11.3 | 11.8 | 11.5 to 11.8 |

The p95 is the 19th sorted observation. Intervals use percentiles 2.5 and
97.5 from 5,000 bootstrap resamples of each row. The same process runs
the groups in sequence. A single changed body runs on one thread under
both limits. The timings cannot establish a parallel speedup.

Each editor run made two cycles of 300 distinct edits with undo and 30
cancellations per cycle. The p95 for checking and selecting an edit
without linking ranged from 5.87 to 5.93 ms across the four runs. The
cache retained 124,296 bytes at edit 200 and 185,896 at edit 300 on
ARM64. The corresponding x64 counts were 178,740 and 267,440 bytes.
These counts include cached directory rows and fragments for undo,
excluding table overhead. Close cleared the workspace cache and revision
references. Process-private memory growth, collection by the bootstrap
host and language server latency remain unmeasured.

## Remaining limits

This subset supports acyclic imports, decimal integer constants, earlier
callees, fixed fields, literal list indices and straight-line functions
with at most one yield. It rejects conditional transfers to a framed
function. An unchanged editor buffer set skips parsing. Changed sets
still traverse the import closure before declaration reuse. General
generics, dynamic lists, cross-module type layouts, multiple suspension
points, portable task replay and full conformance remain open.

Framed operations use the typed operation columns with in-memory cleanup
and layout data. The portable image writer rejects these functions until
it can encode their effects and ownership. These measurements cover the
development path under the bootstrap host. They do not measure a
self-hosted replacement compiler or native x64 hardware.
