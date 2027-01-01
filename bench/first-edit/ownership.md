# Removing local claims and sharing cleanup

[The program](owned.nupp) copies a struct, mutates a record through an
alias and builds a two-element list. It can overflow during construction,
during the update or after resuming. The caller can also cancel it.

## What disappears

The verifier admits integer fields, constant indices and local owners.
The address of a record or list cannot reach a callee, a field or the
return value. There are no user destructors in this subset. That is the
proof that lets the [compiler](../../src/compiler/edit/cleanup.nupp)
replace storage with values.

A field write changes the value number for that owner and field. A read
takes the number current at the read. For example, after saving `a[0]` and
writing through an alias, a later use of the saved number still sees the
old value. The backward liveness scan follows these numbers through
suspension. Here only the checked sum and product survive the yield.
Checks stay at the original operation even when nobody reads its result.

The original backend gave each owner private storage in a caller frame.
The new one emits no field writes, reads or clears for either owner.
The frame ABI still reserves the same maximum space. There were no heap
allocations or reference-count calls to remove in this example. Borrow
inference across calls and destruction of managed fields remain open.

## What remains

The IR still names each end of ownership. The verifier reconstructs the
live stack independently and checks the reverse release order. Two
function-local indexes use the [same hash-consing implementation](../../src/compiler/edit/cons.nupp)
as the BDD and e-graph. A hash hit always compares the full key.

1. Intern each ordered tail by owner, initialized prefix and next tail.
   A sealed object differs from a partial object with zero fields.
   On this body both list states share the tail for the older record.
2. Once storage is gone, only the status and two counters are observable.
   Intern those triples separately. Count prior explicit releases too.
   The source offset of an overflow travels in a separate register.

| Exit | Status | Owners ended | Fields discarded |
| --- | ---: | ---: | ---: |
| Overflow while building the list | 3 | 2 | 1 |
| Overflow during update or after resume | 3 | 2 | 0 |
| Cancel after yield | 4 | 2 | 0 |

These nine bytes follow the instructions in the native fragment. One
decoder per function reads the three bytes addressed by the exit and
zero-extends each into its frame word. The address is relative to the
instruction, so moving the fragment needs no new relocation. Returning
normally writes the known count directly. Pausing before any release
only changes status. A pause after an explicit release uses a record.

The selector prices both forms including the decoder, data and padding.
Inline cleanup wins ties. Exhausting the work budget keeps the original
verified body. Tests force all keys into a single bucket. The native
driver checks the result, status, release count, discarded prefix and
original operator position against the independent IR interpreter.

## Native size

Fragment bytes include the instructions, exit records and alignment,
before padding to a development slot.

| Body | Target | Original | Scalar only | With cleanup data | Reduction |
| --- | --- | ---: | ---: | ---: | ---: |
| Two owners | ARM64 | 496 | 348 | 244 | 50.8% |
| Two owners | x64 | 742 | 486 | 335 | 54.9% |
| Three owners with explicit release | ARM64 | 608 | 408 | 244 | 59.9% |
| Three owners with explicit release | x64 | 925 | 580 | 347 | 62.5% |

The two-owner function uses 232 instruction bytes on ARM64 and 326
on x64. Add nine bytes of records and three alignment bytes on ARM64.
The three-owner case needs five records. No new external relocations or
unwind sections are required. The signed benchmark executables stayed
at 51,344 bytes on ARM64 and 26,768 on x64 because each function has a
fixed 1 KiB slot. A compact release link is still needed to measure
file size savings.

## Execution time

Each cell in the first three timing columns gives median milliseconds
for ten million invocations of the two-owner function. The last two
columns show the change in elapsed time and its 95% interval in percent.
Negative values mean less time.

| Target and path | Original | Scalar only | With data | Data vs scalar | Combined vs original |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 success | 51.48 | 31.32 | 31.57 | +0.8 [−0.4, +1.7] | −38.7 [−38.9, −38.5] |
| ARM64 cancel | 43.38 | 31.01 | 29.08 | −6.3 [−9.4, −5.0] | −32.8 [−36.2, −31.7] |
| ARM64 partial overflow | 37.32 | 26.83 | 24.88 | −6.9 [−8.0, −6.4] | −33.5 [−33.8, −33.0] |
| x64 success | 66.45 | 47.51 | 46.16 | −2.7 [−3.4, −2.2] | −30.6 [−30.8, −30.2] |
| x64 cancel | 58.33 | 45.25 | 43.71 | −3.4 [−3.9, −3.1] | −25.1 [−25.3, −24.9] |
| x64 partial overflow | 47.51 | 36.95 | 35.97 | −2.6 [−2.7, −2.1] | −24.1 [−24.4, −24.0] |

Scalar replacement accounts for most of the speedup. In an earlier
24-group trial, routing successful returns through the decoder took
7.9% longer on ARM64 than scalar replacement alone. Writing the count
directly costs 12 more bytes on that target and brings the difference
inside the 5% margin. The shared records still reduce size substantially.
They also help on ARM64 cancellation and partial overflow. The x64 time
changes from the second step alone are all within the margin.

## Edit latency and coverage

The [module driver](closure.md) exercises the actual selector and linker.
Changing subtraction to addition patched 244 bytes on ARM64 and 335 on
x64. After reopening the cache, the same edit required no checking.
Changing the record layout still invalidated only the function that used it.

For the timing run each edit adds a different constant to the record
update. This adds another possible overflow. The 20 edits per configuration
each rebuilt one declaration. ARM64 patched 288 bytes per edit, down from
572. x64 patched 408, down from 856. Each cell below shows the median and
p95 in milliseconds, including signing where needed and process launch.
The last column gives a 95% bootstrap interval for the edit p95.

| Target | Workers | Cold | Edit | Unchanged | Edit p95 interval |
| --- | ---: | ---: | ---: | ---: | ---: |
| ARM64 | 1 | 157.3 / 160.5 | 153.2 / 168.1 | 7.7 / 8.2 | 155.9 to 192.1 |
| ARM64 | 4 | 323.1 / 333.1 | 124.7 / 132.6 | 7.5 / 7.9 | 126.8 to 134.4 |
| x64 | 1 | 280.7 / 298.4 | 280.4 / 299.6 | 12.3 / 12.9 | 285.2 to 375.1 |
| x64 | 4 | 426.1 / 437.4 | 240.1 / 249.6 | 12.3 / 12.7 | 243.6 to 253.3 |

Comparing both encodings costs compiler time. The median for optimization
plus encoding with one worker rose from 0.89 to 1.12 ms on ARM64 and
from 0.77 to 0.95 ms on x64 versus the [previous run](closure.md#measurements).
Those runs were separate. They do not establish an edit latency speedup.

The [historical source survey](decisions.md#how-often-can-the-compiler-use-either-pass)
accepted two of 19,620 compiler bodies in isolation. Neither had
an eligible owner. Measured savings on that set were zero bytes.

## Reproducing the measurements

The [driver](ownership.nupp) compares the old inline emitter, scalar
replacement with inline release counts, and scalar replacement with
shared cleanup data. All three use the same verified body, locations
and calling convention. The e-graph is off in this comparison. The
driver checks the original bytes against a compilation with sharing
disabled and the last variant against the frame selector. It also
exercises alias mutation, release before suspension and failure after
zero, one or two initialized elements.

The recorded revision predates the migration of the source fixtures to
zero-based arrays. Use that revision for the original source offsets.
Run from the repository root on the MacBook Pro under the exclusive
heavy job lock. The code revision is
`33c68493e53a669d7b9eef18a396a7ea701c9ea1` on `ea79081b3`. The old
emitter is retained from `877f1e0dc`. See the [host and seed](README.md#edit-latency)
for the M5 Pro configuration. One worker compiled the timing probes.
ARM64 ran natively. x64 ran under Rosetta.

```sh
./bin/nupp --version
export NUPP_CORE_AUTO_REBUILD=0
./bin/nupp test firstedittest --jobs=1
PILOT=1 ./bin/nupp run bench/first-edit/ownership.nupp
./bin/nupp run bench/first-edit/ownership.nupp
SAMPLE=1 ./bin/nupp run bench/first-edit/closure.nupp
```

Each variant runs once to warm up. Then 24 matched groups of three
fresh processes cycle through all six orders four times. The timer
includes process launch, ten million repetitions of argument and frame
setup, call, any resume, saving the observable results, and one final
write per process. Linking, signing and output comparison are outside
the timer. The pilot uses two million repetitions and six groups.
Each path repeats fixed inputs, so this measures predictable branches.

Each change is the median of the paired elapsed time ratios minus one,
expressed as a percentage. Resample entire pairs with replacement 10,000
times and take the 2.5th and 97.5th percentiles of the medians. Use a
5% practical margin. The bootstrap measures variation across launches
on this host. These measurements do not predict compiler-wide savings.
