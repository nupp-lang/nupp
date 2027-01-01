# Private edits to native code

The [first executable slice](../../specs/design/planning/rewrite-core/compiler-reset.md#a-complete-first-edit)
lowers [integer functions](terminal.nupp) to portable typed IR and then to
ARM64 and x64 Mach-O objects. Run these commands in order from the root of
the checkout on the MacBook Pro.

```bash
./bin/nupp test firstedittest
./bin/nupp run bench/first-edit/run.nupp
REOPEN=1 ./bin/nupp run bench/first-edit/run.nupp
FOUR=1 ./bin/nupp run bench/first-edit/run.nupp
SAMPLE=1 ./bin/nupp run bench/first-edit/run.nupp
SAMPLE=1 FOUR=1 ./bin/nupp run bench/first-edit/run.nupp
```

The [driver](run.nupp) compares each revision with a clean build and the
IR evaluator. The executable writes 15 signed 64-bit results to stdout.
The three timed entry functions each receive the minimum integer, -1, 0, 1 and
the maximum integer. The second argument is 0 where needed. Outside
the timer the driver checks 25 signed comparisons against independent
expected values, seven [checked arithmetic cases](values.nupp) and five
array bounds cases on each target, with sharing off and on. The test suite
also opens the new writer's image in the existing portable IR verifier and
interpreter. The replacement imports neither.

## Check a rewrite edit

Run [the focused check](verify) from the repository root on the MBP.

```sh
./bench/first-edit/verify
```

This checks the rewrite modules and runs `firstedittest` in process with
fresh results. For repeated edits to the rewrite alone, run
`NUPP_CORE_AUTO_REBUILD=0 ./bench/first-edit/verify` to reuse the installed
bootstrap compiler. The suite loads the edited rewrite modules from disk.
Use the default command after changing the host compiler. Repeated timing,
native launches and cross-architecture transfers run nightly or during
an explicit measurement.

For edits confined to the rewrite, `scripts/test-changed` selects
`firstedittest`. It adds `nogclibrarytest` when the heap inventory changes
with the rewrite. Changes outside these paths keep the usual selection.

## Compiler modules

[The module driver](realmodule.nupp) reads the production worker limits
and x64 register encoders and follows their imports. The bootstrap host
still needs `integer`. Before the timer, the [reader](../realmodules.nupp)
maps supported numeric and collection annotations to `i64`, `Array` and
`Map`. It turns field tables into nominal records and migrates simple
aliases and callback signatures. It preserves the source files, function
bodies, comments and line numbers. The replacement parser rejects the
retired numeric annotation.

```sh
./bin/nupp run bench/first-edit/realmodule.nupp
MODULE_TIMINGS=1 ./bin/nupp run bench/first-edit/realmodule.nupp
```

Both commands check a cold build, an imported constant edit and undo on
ARM64 and x64. Each counts modules parsed and bound, declarations checked
and selected, changed fragments and total code bytes for the module. The linker reports bytes written separately. The timed run adds
five samples per compile and seven launches per target and entry point.
Each timed launch makes one million calls. See the
[measurements](../../specs/design/planning/rewrite-core/unified-backend.md#milestone-9-compiler-modules).

## Reachable functions in the source scanner

Run `./bin/nupp run bench/first-edit/sourcetokens.nupp` to compile and
sign the scanner for ARM64 and x64. The three entry points read a file,
walk the token ranges and check literal decoding. The driver checks
four results, including the failure site of a missing file.

Set `NUPP_COMPARE_ENTRIES=1` to alternate six pairs of cold builds
with and without reachability. Each `build` row gives the target,
whether the entry set was closed, declarations checked, functions
selected, body bytes, milliseconds to parse and bind, and milliseconds
to compile the bound declarations. Each `signed` row gives the path,
file size and milliseconds from launch through exit. The driver runs
each final executable once.

## One-buffer edits

Run `./bin/nupp run bench/first-edit/lexedits.nupp` to edit a comparison
in the real scanner. The `parse` row gives source bytes, token count,
reused rows, reused function bodies and median milliseconds for a clean parse and an edit over
nine alternating pairs. The `compile` rows give the target, function
count, emitted bytes and elapsed milliseconds for a fresh build, an edit
and undo. The driver checks the token columns and native fragments
against a clean build. It excludes linking and launch.

[The scaling driver](scaling.nupp) changes one private function with 1,
32 or 128 unrelated modules reachable from the root. It compares
`workspace.edit` and a full `workspace.refresh` against a clean build on
both targets. It checks the patched native code, undo and rejection of
a modified executable.

```sh
./bin/nupp run bench/first-edit/scaling.nupp
SCALE_TIMINGS=1 ./bin/nupp run bench/first-edit/scaling.nupp
```

The `counts` rows give the target, unrelated module count, method,
modules visited, parsed and bound, declaration keys built, functions
checked and selected, and unpadded code bytes. The `link` rows give
image size, bytes read, slot bytes written, patch time and signing time.
Times are in milliseconds. See the
[measurements](../../specs/design/planning/rewrite-core/unified-backend.md#milestone-11-one-buffer-edits).

Use `SCALE_WORKERS=1 ./bin/nupp run bench/first-edit/scaling.nupp` to
compare worker limits without launching native programs. The
`workers_ms` rows give the target, unrelated module count, worker limit,
sample number, fresh build, local edit and undo times, then background
task counts for those three operations. This mode checks all fragments
against one-worker builds. See the
[worker measurements](../../specs/design/planning/rewrite-core/unified-backend.md#milestone-12-selection-batches).

Use `SCALE_PHASES=1 ./bin/nupp run bench/first-edit/scaling.nupp` for
six pairs of cold builds at one and four workers. Each pair reverses
the previous order. The [phase measurements](../../specs/design/planning/rewrite-core/incremental-compiler.md#measuring-a-cold-build)
cover a small-body workload that stays serial and a mixed workload that
starts three background tasks. Neither links or launches a program.

Use `./bin/nupp run bench/first-edit/batchslots.nupp` to move a checked
call, a tail jump and array runtime calls across a slot boundary. The
[driver](batchslots.nupp) signs and runs four revisions of 263 functions
on each target. It starts with a two-slot string, shrinks it to one slot,
restores the original string and repeats the shrink from a mapped cache.
Each row gives the target, revision, bodies selected, transfers patched,
fragments whose bytes changed, bytes written, keys built and worker tasks,
followed by optimization, encoding and elapsed compilation time in
milliseconds. The timer starts after parsing and stops before linking.

## Signed edits, replay and bootstrap coverage

Run the following from the repository root on the MBP. Run the two
closure commands in order. The second starts with an empty in-memory
cache and opens the first process's mapped file. A cold lookup maps
the file, searches the directory and copies the candidate bytes. It
unmaps the file before checking the digest and returning to the
compiler. The mapped counter sums the sizes of these mappings. It can
exceed the file size. The touched counter counts requested bytes.

```sh
SCALE_LAUNCH=1 ./bin/nupp run bench/first-edit/scaling.nupp
./bin/nupp run bench/first-edit/closure.nupp
REOPEN=1 ./bin/nupp run bench/first-edit/closure.nupp
./bin/nupp run bench/first-edit/lifetime.nupp
PATCH_ONLY=1 ./bin/nupp run bench/first-edit/resume.nupp
./bin/nupp run bench/first-edit/selfhost.nupp
./bin/nupp run bench/first-edit/rowcode.nupp
./bin/nupp run bench/first-edit/predicates.nupp
./bin/nupp run bench/first-edit/stringabi.nupp
./bin/nupp run bench/first-edit/widegraph.nupp
./bin/nupp run bench/first-edit/widespills.nupp
./bin/nupp run bench/first-edit/fieldio.nupp
./bin/nupp run bench/first-edit/mixedrecords.nupp
./bin/nupp run bench/first-edit/recordlinks.nupp
./bin/nupp run bench/first-edit/bootstrap.nupp
```

The [scaling driver](scaling.nupp) reports two launches of the same
newly patched program per sample. In `launch` rows, the target and round
precede times for compilation, patching, signing and verification,
first launch, second launch and total time through the first output
check. The `parts` rows give slot copy, clone, base comparison, write and
page signing times, followed by bytes read, function bytes written and
signature bytes written. Times are in milliseconds. Run without flags
for the separate cold-image, undo, grouped patch and tamper checks.

The [lifetime driver](lifetime.nupp) tracks explicitly released leases,
task cleanup and the bootstrap host's heap. On macOS, `memory` rows report
open or closed state, edit count, cache bytes, collected guest heap bytes,
resident bytes and physical footprint bytes for the host process. The
[replay driver](resume.nupp) checks a compatible patch, a refused migration
and replay from an earlier checkpoint in each direction. It records effects in a single-writer file.

The [layout driver](branchlayout.nupp) exercises the replacement compiler's
[slot assignment and symbol binding](../../src/compiler/edit/branchslots.nupp).
It checks the end of a variable-width image, the number of transfers
bound and the entry address of the digest range adapter. The same driver
checks x64 local branch relaxation on both targets.

The [encoder driver](selfhost.nupp) runs the production branch,
register and ARM64 memory operand encoders. It checks a mixed batch
of [branch patches](../../src/compiler/edit/branchpatch.nupp) in
non-address order. The [template writer](../../src/compiler/edit/branchsplice.nupp)
fills adjacent call and jump slots without changing the surrounding
bytes. A second executable uses the tail jump it emits for the actual
source and destination slots. The driver also compares each 64-byte
window of the native array, digest, file reader and publisher
routines with the original instruction fixtures. The encoder and [digest](digestcases.nupp)
drivers check both external relocations in each installed stub.
The [file reader driver](fileread.nupp) captures the standalone reader
in overlapping 64-byte windows. It links those bytes with the relocation
pairs and UTF-8 names returned by the native writer, then runs the file
fixtures through the result. It also checks the span adapter's six
relocations.

The encoder driver checks the 312-byte Mach-O header and relocation
and symbol rows separately, then all 473 bytes of the complete object.
It lends the writer the unmodified text span and a separate word
array of call pairs and length-prefixed import names. Each window
checks five releases, including the two temporary metadata arrays.
The [row driver](rowcode.nupp) changes the imported
`Block` declaration, compares the signed patch with a clean build and
checks both clients again after undo. The [predicate driver](predicates.nupp)
runs the compiler's own range and bitwise tests on each architecture.
Set `PREDICATE_TIMINGS=1` to collect five samples after warmup. Each
`predicate_ms` row reports target, round, native function bytes, fresh
workspace refresh time and launch through exit for 250,000 calls to
`inRange`. Both times are in milliseconds. Capture and linking are
outside the timers.

The [string driver](stringabi.nupp) passes borrowed UTF-8 inputs to the
production arithmetic and bitwise classifiers. It checks edits to both
a comparison and a constant map entry, verifies undo, then
exercises embedded zeros, a changed input of the same length and jumps
over a long literal. A separate leaf returns an absent integer, zero,
the signed minimum or another input. Each optional integer writes its
payload followed by the presence flag. See the [calling convention](../../specs/design/planning/rewrite-core/unified-backend.md#borrowed-string-input).

The same driver runs the [simple escape fixture](../escapes.nupp).
For [static string results](../../specs/design/planning/rewrite-core/unified-backend.md#static-string-results)
it checks presence, length and the first eight bytes after validating
the returned address against the callee's fragment.

The [loop driver](sourceloops.nupp) checks the production integer literal
parser, the UTF-8 scanner, multiplication overflow and read-only byte
spans. Use a small
run on the MacBook Pro to include timing of the decimal limits group.

```sh
PILOT=1 LITERAL_TIMINGS=1 ./bin/nupp run bench/first-edit/sourceloops.nupp
```

`literal-compile` times one fresh workspace refresh after capture.
`literal-size` gives bytes before padding. In group 2, `literal-launch`
reports the median of three warm launches with 25,000 calls on each of
four inputs. The total includes launching the program, resetting the
task frame and writing the final results. Other groups run once.

Run the [record and scalar argument driver](records.nupp) with
`./bin/nupp run bench/first-edit/records.nupp`. It compares aliased
and disjoint record storage, checks visible mutation and a failed
addition, then edits an executable. It also runs the compiler's
work budget and three-part hash-consing key on both targets. The
four-argument case keeps all inputs live across checked arithmetic.
The same driver checks a boolean guard on the hash calculation and
the [bucket update fixture](../../bench/probe.nupp) over an
integer array, including growth, exact budgets and exhaustion.
The driver checks assertion positions relative to the declaration.

Run these signed checks with `./bin/nupp run bench/first-edit/NAME.nupp`,
substituting the driver name for `NAME`.

| Driver | What the executable checks |
| --- | --- |
| [namekeys](namekeys.nupp) | Intern full names and token slices across collisions, growth, invalid UTF-8 boundaries and private edits |
| [recordtext](recordtext.nupp) | Return an owned string field, borrow it across a call and verify cleanup and overflow after a layout edit |
| [recordprocedures](recordprocedures.nupp) | Append and truncate parser rows, reuse terminal tokens, trap on a stale index and release all storage |
| [arrayrecords](arrayrecords.nupp) | Empty array fields, growth through a borrow and cleanup after overflow |
| [recordresults](recordresults.nupp) | Record construction, nominal type and field order |
| [commandcases](commandcases.nupp) | Mach-O entry offsets, absolute signature ranges and malformed load commands |
| [guardcases](guardcases.nupp) | Boolean byte-span readers, identifier segments and linker paths |
| [scannercases](scannercases.nupp) | Name ranges, allowed path bytes and exact decimal and hexadecimal scans |
| [keywordcases](keywordcases.nupp) | String predicates, keyword boundaries, edits and undo |
| [digestcases](digestcases.nupp) | Full SHA-256 result, release, cache reuse and report changes |
| [digestrange](digestrange.nupp) | Compile and run the native adapter writer, then use its output for full and partial CodeDirectory pages and time the range calls |
| [adhocpages](adhocpages.nupp) | Dirty-page planning for ordered edits, including page boundaries and shared pages |
| [adhoclayout](adhoclayout.nupp) | Signed signing gate and checked SHA-256 page bytes on both native targets |
| [adhoctail](adhoctail.nupp) | Signed byte-for-byte assembly of a signature tail with ordered digest replacements |
| [keywordcache](keywordcache.nupp) | Parse and classify identifiers in eight compiler modules, with paired original and cached cursor checks |
| [literaldecode](literaldecode.nupp) | Signed byte-for-byte decoding of packed scanner literals, including shared refs and partial words |
| [indexclients](indexclients.nupp) | Owned index, shared child budget and collection cleanup |
| [sharingresults](sharingresults.nupp) | Boolean budget charges and optional node IDs |
| [recordclients](recordclients.nupp) | Repeated borrows, field updates and cleanup after overflow |
| [bdd](bdd.nupp) | Shannon expansion, exact collision budgets and source-order versus selected code |
| [egraph](egraph.nupp) | Native equality saturation with two record arguments, collisions, overflow and budget exhaustion |
| [interncases](interncases.nupp) | Exact keys, collisions, budget exhaustion and record mutation through calls |
| [mapinputs](mapinputs.nupp) | Borrowed map probes, growth and malformed storage |
| [maplocals](maplocals.nupp) | Local maps, overwrite and miss handling |
| [wordmapcases](wordmapcases.nupp) | Probing and growth of ordered map storage |
| [recordmaps](recordmaps.nupp) | Direct map field access, hit guards and alias visibility |
| [paddingcases](paddingcases.nupp) | Borrowed bytes, padding, size checks and independent publication |
| [arrayresults](arrayresults.nupp) | Empty and grown byte and word results, including failure cleanup |
| [arraycallers](arraycallers.nupp) | Transfer to a caller, forwarding and failure after transfer |
| [arrayproducers](arrayproducers.nupp) | Borrowed array inputs and the compiler's binary field encoder |
| [bytecopy](bytecopy.nupp) | Independent byte storage, embedded zeros, growth and release |
| [decoderclients](decoderclients.nupp) | A borrowed input, a mutable destination and the cursor after partial writes |
| [escapedcases](escapedcases.nupp) | Plain and escaped literals, UTF-8 fault positions, empty results and release counts |
| [valuewords](valuewords.nupp) | Empty and multiword sets, an imported element width edit and undo |
| [wordpredicates](wordpredicates.nupp) | Membership, equality and disjointness with aliased and separate arrays |

Run only the signed probes for literal offsets with
`BYTE_OFFSETS=1 ./bin/nupp run bench/first-edit/sourceloops.nupp`.
This checks positions and limits on raw byte spans without running
the timing loops. It also checks both return values from the
[Unicode scanner](../../src/compiler/edit/literals.nupp), including
the first bad byte in malformed escapes. The hex escape cases check
two calls on a borrowed span, including a zero byte and invalid
digits in both positions. Two failing readers have identical local
assertion offsets. Their site words must identify different declarations
through the high 32 bits. The [mixed input probes](edition/decoderbuffers.nupp)
decode into an existing byte array. They also check the release count
after growth on a normal return and a failed assertion.
The [quoted literal probes](../decoderprobes.nupp) exercise the real
scanner from a nonzero offset, including escaped quotes, line endings,
malformed input and bytes past the closing quote.
Use `SCALAR_UTF8=1` instead to check the encoder's packed bytes,
lengths and assertion sites for invalid scalars. The same run checks
imported calls, discarded results and nested failure locations.
It appends encoded scalars to a local `Array<u8>` and checks byte
growth, aliases, narrowing and bounds failures after clearing.
The byte parameter probes pass the buffer to a helper, check the
caller's view after growth and count releases on both exits. This
run also checks the three overflow sites of a nested product and
reconstructs a signed word from two 32-bit parts. It also passes
inline, grown and borrowed arrays directly to the UTF-8 validator,
including invalid sequences and two aliases of the same array.

[Source coordinates](locations.nupp) cover struct returns and layout
edits. [Word updates](wordclients.nupp), [predicates](wordguards.nupp)
and [shared results](setsharing.nupp) cover the compiler's SSA sets.
[Binary fields](packedfields.nupp) checks byte order and ownership
transfer. Each driver builds signed ARM64 and x64 probes on the MBP.

The [bootstrap census](bootstrap.nupp) tries every replacement module
as a root, first verbatim and then after capture-time migration.
The inventory and root counts cover only `compiler.edit` modules.
Each `external` row identifies a direct import outside that set by
group, importer and dependency. Those edges remain unresolved in
both compilations, including the seed's file providers. The
`annotations` label includes declaration migration and conversion of
one-based byte reads to zero-based span accesses. It also lowers
the seed's join of two packed buffers around a span into checked
appends and one final publication. The `frontier` rows
give each blocked module's first parse error, even when its importer
fails earlier. The summary separates roots with no emitted functions
and counts a shared function variant only once. Each `combined` row
imports every successful root from the workspace and linker closure
into a single program. It counts emitted functions, selections,
code bytes and padded slot bytes in that common layout. The two times
cover binding and single-worker compilation from in-memory sources.
Neither includes linking or execution. The synthetic importer cannot
stand in for the compiler driver.

## Borrowed calls and resume slots

The [borrow driver](borrow.nupp) compiles the resume slot functions and
their imports, then checks both slot directions at lengths 0, 7 and 8.
A separate caller grows a local array and counts explicit calls to
`free` on success and failure. Run these on the MBP.

```sh
./bin/nupp run bench/first-edit/borrow.nupp
BORROW_TIMINGS=1 ./bin/nupp run bench/first-edit/borrow.nupp
ALLOCATE=1 ./bin/nupp run bench/first-edit/resume.nupp
```

The timed command adds five compile samples and seven launches per
target. See the [results](../../specs/design/planning/rewrite-core/unified-backend.md#milestone-10-borrowed-calls).
The [transfer driver](resume.nupp) checks both directions between ARM64
and x64, including reversed slot order. Set `RESUME_TIMINGS=1` for the
long timing run.

## Variable indexing

The [indexing driver](indexing.nupp) compiles eight functions with and
without proof removal. It links both versions for ARM64 and x64 and checks
the value, exit status and source position of each call. One loop clears
the array through an alias before reading the first element.

```sh
./bin/nupp run bench/first-edit/indexing.nupp
INDEX_TIMINGS=1 ./bin/nupp run bench/first-edit/indexing.nupp
```

The second command also measures a fresh compile, changing one initializer
and reverting the edit. It prints milliseconds for each step and each
executable launch. Both modes analyze the same source for effects. Only
the optimized version removes checks. The timed executable calls the
eight-element loop two million times. Keep it out of routine tests.

## Array parameters and growth

The [growth driver](growth.nupp) passes one or two arrays, sometimes
the same array twice. It checks growth from inline storage, repeated
reallocation, cleanup on failure and a tail call. A second edit sequence
links the first push, patches its argument, then removes it on undo.

```sh
./bin/nupp run bench/first-edit/growth.nupp
GROWTH_TIMINGS=1 ./bin/nupp run bench/first-edit/growth.nupp
```

The timed run compares one and four workers and requires identical
fragments. It alternates checked and optimized binaries for a borrowed
array sum and a local array grown to 65 elements. The
[measurement notes](../../specs/design/planning/rewrite-core/unified-backend.md#milestones-6-through-8)
separate function bytes from the two shared runtime helpers.

## Declaration reuse

Changing the negative result in `sign` from -7 to -18 leaves the parameter
and result types, effects and ownership unchanged. The call in `run` uses
a relative tail branch to the same slot. The compiler parses the file and
checks each declaration key. The linker visits only the changed slots.

| Revision | Bodies checked | Fragments selected | ARM64 bytes written | x64 bytes written |
| --- | --- | ---: | ---: | ---: |
| Empty cache | All four | 4 | 4096 | 4096 |
| Private edit | `sign` | 1 | 32 | 26 |
| Same source | None | 0 | 0 | 0 |
| Undo | None | 0 | 32 | 26 |
| Add an unused parameter to `run` | `run` | 1 | 0 | 0 |
| Repeat the edit after reopening | None | 0 | 32 | 26 |

Each declaration occupies one or more 1024-byte development slots.
Crossing a slot boundary triggers a new layout. Apple `ld` places
the text on the first link. An edit clones the executable on APFS, patches
the changed code, signs the copy, verifies the signature and publishes it
by rename. Counts include the ranges written in declaration slots. They
exclude the probe, object file, headers, signature and filesystem metadata.
The driver retains the signed bytes of the current executable and checks
the entire file before reuse and launch. A damaged executable fails.

The second process maps the compiler cache read-only, verifies each
selected fragment and links the original executable once. It then repeats
the edit. The file has a versioned header, a sorted directory of 72-byte
rows and a pool of machine code. A bad header or damaged entry causes a
cache miss. The cache assumes a trusted local writer. A 4 MiB limit bounds
the serialized rows and code retained in a session.

## Decision sharing

The [decision graph walkthrough](decisions.md) shows how an example
becomes a reduced graph. The [decision pass](../../src/compiler/edit/decisions.nupp) orders pure
predicates within a function and interns each node by full structural
equality. An exhausted budget of 8192 work units or 2048 nodes restores
the original decisions. Tests force a constant hash and exhaust the budget.

| Function | ARM64 off | ARM64 on | x64 off | x64 on |
| --- | ---: | ---: | ---: | ---: |
| `sign` | 44 | 32 | 34 | 26 |
| `run` | 4 | 4 | 5 | 5 |
| `same` | 40 | 32 | 27 | 21 |
| `boundary` | 48 | 48 | 27 | 27 |

These are instruction bytes before padding. Both x64 columns use short
local branches when the displacement fits. The selector keeps the
smaller of the original and reduced layouts on each target. Ties keep
the source order. In `sign`, the nested
`0 > x` disappears under `x < 0`. Both remaining branches read the flags
from one comparison. At a join the compiler reuses flags only if all
predecessors establish them with the same instructions.
In `same`, the two paths returning 5 reach the same code.

```bash
otool -tvV .nupp/edit_arm64.next.o
otool -tvV .nupp/edit_x86_64.next.o
```

## Edit latency

The timing sample predates the short local branches and size comparison.
Measurements use commit `69d26ac58b4585f5f88ff2670d709070d9ab4fea`
based on `852ec465cf5ad077fdd10d26fd2ad1edbdce47b0` and main
`5cf43b1d4e0fd67db3ffdcd532bd3cdc9079c4ac`. The host is a MacBook Pro
with an Apple M5 Pro, 48 GiB and macOS 26.6 (25G72). The checkout uses
the pinned `v0.0.15-core-seed.15` for `aarch64-apple-darwin`, SHA-256
`d345a7fd4035d8ee72d4672d77ed332684b32e35c7f6786d84083e5cadb7bfdc`.
The benchmark ran under the rebuilt bootstrap compiler with
`NUPP_CORE_AUTO_REBUILD=0` and the host's exclusive heavy job lock.

Each sample starts with an empty declaration cache inside a running
compiler process. It builds the original program, changes the return
value to a new negative integer, then builds that source unchanged.
Each step ends after the executable runs and the driver reads its output.
The separate clean build and IR comparison follow the timer. Filesystem
and OS caches stay warm.

| Execution | Worker limit | Step | Median ms | p95 ms | 95% interval for p95, ms |
| --- | ---: | --- | ---: | ---: | ---: |
| ARM64 native | 1 | Empty cache | 147.7 | 168.1 | 151.3 to 178.9 |
| ARM64 native | 1 | Edit | 141.1 | 147.4 | 143.6 to 155.3 |
| ARM64 native | 1 | Unchanged | 10.1 | 10.6 | 10.4 to 10.9 |
| ARM64 native | 4 | Empty cache | 220.0 | 232.2 | 225.5 to 246.4 |
| ARM64 native | 4 | Edit | 114.0 | 119.2 | 117.6 to 123.1 |
| ARM64 native | 4 | Unchanged | 9.8 | 10.5 | 10.2 to 14.0 |
| x64 Rosetta | 1 | Empty cache | 260.5 | 270.1 | 265.9 to 271.3 |
| x64 Rosetta | 1 | Edit | 259.0 | 267.1 | 262.6 to 274.7 |
| x64 Rosetta | 1 | Unchanged | 13.2 | 14.0 | 13.8 to 14.2 |
| x64 Rosetta | 4 | Empty cache | 341.8 | 353.2 | 348.0 to 360.5 |
| x64 Rosetta | 4 | Edit | 220.0 | 224.4 | 222.0 to 236.1 |
| x64 Rosetta | 4 | Unchanged | 13.0 | 14.5 | 13.4 to 17.3 |

Each row summarizes 20 observations. The p95 is the 19th sorted time.
The intervals use the 2.5th and 97.5th percentiles of 5000 bootstrap
resamples within a row. They describe variation within one process per
worker setting. Process startup and variation across runs remain
unmeasured. One edited function uses only the calling thread under
either limit. The measurements cannot establish a parallel speedup.

With one worker, median ARM64 edit time includes 0.074 ms for decision
sharing, 0.037 ms for encoding, 4.27 ms for linking, 16.34 ms for signing
and verification, and 117.43 ms for checking the final file and running
the executable. The driver prints these last five times after total
milliseconds in each tab-separated row.

## Bootstrap boundaries

The [language core](../../specs/design/planning/rewrite-core/language-core.md)
defines the target. The replacement reads `i64`, named struct fields and
zero-based `Array<i64>` literals. It rejects `integer`, `int64`, `number`
and brace-delimited array types. The pinned seed still builds the driver
in the bootstrap dialect. The driver reads the target fixtures as source
data and never asks the seed to execute them.

Local arrays start with inline storage. Lowering emits a guard for every
access. A separate pass checks literal widths in ownership frames and
uses the current length for [variable indexing](#variable-indexing) in
source loops. A failed check traps at the bracket after earlier effects.
Tests cover an invalid read during construction, a write at `#a`, an
empty array, prior overflow and cancellation before the access. A local
or borrowed array can shrink to zero through `clear()` and grow through
`push`. The caller retains ownership of an array argument.

The leaf ABI passes plain signed 64-bit values in `x0` and `x1` on ARM64
and in `rdi` and `rsi` on x64. Results use `x0` and `rax` respectively.
A tail branch preserves the return address. The probe calls `write` in
`libSystem` once. The native code uses no runtime value tags, allocation
or collector. The compiler itself still runs on the bootstrap host.

| Dependency | Decision | Replacement check |
| --- | --- | --- |
| Portable IR v1 | Keep | Admit the 16-byte operation records with the existing verifier and compare interpreted results |
| Existing parser and checker | Replace | Check accepted and rejected sources with the new parser alone |
| Existing native lowering | Replace | Compare both target executables with IR evaluation and byte-check reused fragments |
| Bootstrap file mapping | Isolate | Exercise mapped reopen and corrupted caches before switching the host ABI |
| Existing public compiler API | Keep | Run its clients on the replacement before changing the facade |
| Existing VM | Retire after self-hosting | Require native fixpoint, conformance and the rollback seed |

## Limits

See the [module and ownership experiment](closure.md) for the subsequent
import, generic collection and suspension results. The limits below apply
to the original single-file experiment.

The subset accepts one file, one or two signed integer parameters per
function, decimal literals, comparisons, branches, returns and tail calls
that forward parameters in order to an earlier function. Unsupported
syntax reports a line and byte column. All values use the plain integer
or boolean representation. No managed value crosses this ABI.

The results cover this fixture only. Imports, generic collections,
ownership, partial construction, cancellation, suspension, full
conformance, native x64 hardware and self-hosting remain outside the
measurement. See the [build order](../../specs/design/planning/rewrite-core/compiler-reset.md#build-order)
for the remaining checks.
