---
repo: nupp
category: Compiler
---

# Incremental compiler

The new core compiles, caches and invalidates one declaration at a time, over
flat interned data that a function's arena frees once its code is built. This
record decides the query graph, the data layout, the memory model and the
language rules that keep a rebuild after an edit proportional to the edit.

```text
edit a private body of nupp.cli.internal.terminal
  parse(terminal.nupp)          reruns
  signature(render)             reruns, equal to the last one: cutoff
  body(render)                  reruns
  facts(render)                 reruns, equal ownership summary: cutoff
  lowering(render)              reruns
  code(render, target)          reruns, relink the dev image
  other semantic queries        reused
```

## Design

### Baseline

Today's [query graph](../../../../src/nupp/compiler/project/incremental.nupp)
works per file, with cutoff at the interface: a body edit rechecks its file,
and its dependents validate against the identical interned interface. An edit
to an exported type changes that interface and rechecks every reader, which
AGENTS.md's "Speed" section names as the usual reason a check is slow. The
[edge-keyed compile cache](../../../done/compiler/edge-keyed-compile-cache.md#design)
keeps a record of what each module's check read, so a new process reuses a
module whose reads still hold.

The [reuse benchmark](../../../../bench/compiler-reuse/baseline.md) measured
the self-build on one macOS trial: 238 s cold with 90.5 s in the parallel
check, 85.6 s with nothing changed and a warm cache, 67.6 s after a private
body edit that redid 1 of 663 modules, 95.5 s after an exported field reorder
that redid 70, and 2.3 GiB peak RSS. An unchanged build costs more than a
minute because the work that remains is per build, not per change: catalog
description, preparation and emission over the whole program.

### Queries per declaration

Each result the compiler produces is a query whose key names one declaration,
or one file for parsing, and whose record lists the inputs it read with the
value each had.

| Query | Key | Result |
| --- | --- | --- |
| Parse | File | Tokens and syntax nodes |
| Declarations | File | The file's declarations and their source ranges |
| Signature | Declaration | Its checked type, built from syntax and the signatures it names |
| Facts | Declaration | Effects, retention, suspension, result aliases, cleanup and bounds |
| Body | Function | Its checked body |
| Lowering | Function | Its [portable IR](typed-bytecode.md) |
| Instantiation | Generic declaration and type arguments | The specialized signature and lowering |
| Code | Function, target and profile | Native artifact and relocation records |
| Comptime | Block or call and its static arguments | Its frozen result |

The edges are the edge-keyed cache's kinds at a finer key: own text, compiler
identity, the signatures and facts of the declarations a query named, project
index reads, external inputs and settings. A query that read a declaration
records that declaration, not its module.

### Early cutoff

A query reruns when an input it recorded changed. When its new result equals
the old one, every query that read it keeps its result without rerunning.
Editing a function body reruns its body, lowering and code. Its signature
reruns too, from the same syntax, and comes out equal, so no caller reruns.

Facts are separate from signatures. A body edit that changes an inferred
effect, such as a function that now allocates, reruns the callers that read
that fact and no others. Callers that read only the signature keep their
results. This is the per-fact keying effect summaries already use across
modules, applied to every reader.

Include parameter and field retention, result aliases, suspension and
destruction facts in the exported summary. Recheck affected callers if
any fact changes, even on a body edit with an unchanged signature. Stop
when the summary stabilizes. Cache misses and stale summaries always take
a conservative path. A running frame retains the code and layouts it used.

Give revision-private nodes a common owner. Hold old results across edits
through independent claims. Drop those claims on cancellation, eviction or
close. Test a retained diagnostic, a syntax tree and one token separately.
For the limits on lifetime grouping see
[revision storage](placement-and-collector.md#regions).

When only exported integer or string constants change, the
[module binder](../../../../src/compiler/edit/modules.nupp) checks
the changed names against each unchanged importer's token dictionary.
A missing word rules out a read. A hit can be an unrelated local name,
so the binder still checks that module. A type-only import exposes
none of the values. The changed names belong to this traversal and
never enter a cached unit.

A synthetic project changed one integer constant from 1 to 2. Only
the first importer read it. The table gives medians of eight edits
from the same initial units on the M5 Pro MacBook Pro. Each run
measured parsing and binding with one worker on the bootstrap host.
The baseline used `929489a4d` and the change used base `29a90f644`.
The runs used separate processes. The one-importer case had no
unnecessary binding to remove.

| Importers | Modules rebound before | After | Before (ms) | After (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 2 | 2 | 0.087 | 0.114 |
| 32 | 33 | 2 | 0.531 | 0.231 |
| 128 | 129 | 2 | 2.292 | 0.712 |

### Interfaces from syntax

Exports carry explicit types, so a module's signatures come from its syntax
and the signatures they name, never from a body. Signatures are checked
before any body, and every body is checked against immutable signatures. Facts
are the exception that bodies produce, and they are computed per function in
dependency order, with a recursive group solved to one fixed point as the
effect system does today.

### Parallel checking

Bodies, lowerings and code run on worker threads, one function at a time,
against immutable signatures and facts. The intern pool is sharded by hash, so
workers intern without a global lock.

Output never depends on scheduling. Interned IDs are dense integers local to
one session and are never written out. Anything that reaches an image, a cache
or a diagnostic is keyed by content, and the order of anything written is the
order of declarations in source, so `nupp fixpoint` stays byte-identical
whatever the thread count.

### Compilation units

Cache the verified portable graph by declaration, instance and all
consumed facts. Depend on callee bodies only when the output uses them,
as in inlining. A body edit can change ownership or suspension without
changing the source signature. Invalidate every dependent proof and
resume schema that consumed a changed fact.

See [IR identities](typed-bytecode.md#image-format) for the distinct
keys. A wire format change invalidates the encoding and its validation
receipt. A change in target layout invalidates the native unit. Neither
alone changes the source declaration or saved continuation. A semantic
edit that preserves live field types still changes the function revision.
Treat the compiler's mapped private tables as disposable caches. Only
the portable encoder defines the interchange format.

Map portable modules through [checked views](typed-bytecode.md#verification-and-trust).
A compiler query and the language server can read the same sealed
generation without rebuilding its IR. Retain the backing with each
outstanding view. Keep mutable query state and bindings in separate
tables. Track the local ID assignments consumed by each section.
A body edit can reuse bytes if all referenced assignments and facts
still match. If canonical order shifts an ID, remap affected references
during emission even when no source recheck was needed. Compare with a
clean write. Never rewrite pages still visible to an older query.

Key native code independently by the graph, target, ABI, CPU features,
profile and backend revision. Rebuild invalidated functions, update
relocations and relink the affected image. Measure the entire edit to a
runnable program. Record a full relink when needed. Never patch a live
activation with incompatible code.

### Flat data

Compiler data lives in arrays of structs indexed by 32-bit IDs, not in trees of
tables:

- Tokens are parallel arrays of kind and source offset.
- Syntax nodes are a postorder array of kind, token and child count, so a
  subtree is a contiguous range.
- Lowered IR and graphs are arrays of instructions, operands and blocks.
- Types, strings, symbols and paths are interned. Type equality is an integer
  comparison.
- Whether a record satisfies a structural interface is cached by the pair of
  their type IDs.
- Effect paths are interned IDs rather than strings.

A node costs a few 32-bit fields, where a table node costs a header, a hash
part and a pointer per child.

### Revision-owned tokens

The [parser](../../../../src/compiler/edit/source.nupp) keeps a
[token arena](../../../../src/compiler/edit/tokenarena.nupp) with each
parsed module. The module revision and ordinal together identify a
token. Four columns hold the kind, byte start, exclusive end and a
reference. Positive references identify names. Negative references
identify decoded literals. Other tokens carry zero. The source range
retains the exact input for diagnostics.

Lookahead fills the same columns as ordinary parsing. A failed guess
leaves the cursor in place. Accepting a guess copies the ordinal,
text, byte position and decoded literal. The [cursor](../../../../src/compiler/edit/tokens.nupp)
uses the number kind from the scanner. Skipping a delimiter needs
no token object. A caller that needs the token after moving takes
a snapshot. A cursor from another arena cannot supply that position.
A lexical fault or EOF ends the array, even if later reads ask for
a larger ordinal.

On the M5 Pro bootstrap host, an instrumented comparison with
`f80fdf2e2` counted 3,986 cursor token constructions before this
change and 1,917 after it. One pass over eight captured compiler
modules read 3,656 token rows, including end markers. Lookahead
can read a row more than once. The count excludes syntax objects
constructed separately. Fourteen alternating pairs without counters
timed five passes per batch. The medians were 545 and 541 ms, with
seven wins each. The reduction in token objects is clear. The effect
on elapsed time is inconclusive.

[Name IDs](../../../../src/compiler/edit/names.nupp) start at one in
first-use order. The
[packed dictionary](../../../../src/compiler/edit/textmap.nupp)
stores the byte length, complete key and ID in an insertion log.
A hash match only identifies a candidate. Compare every byte, including
zeros and the final partial word. Composed and decomposed Unicode
sequences can therefore have different IDs. Slots contain offsets
into the log. Growth can move those offsets but preserves every ID.
The parser keeps the reverse lookup in the token arena.

[Token rows](../../../../src/compiler/edit/tokenrows.nupp) keep four
integer columns for kind, start, exclusive end and reference. The byte
offsets start at zero. A lookup returns the requested row if it exists,
zero when scanning must continue or the last row if the cursor has
already reached EOF or a lexical error. Looking ahead cannot add a
second terminal row. Quoted values and the source text still live in
the enclosing arena.
A failed edit discards the new arena. Unchanged dependencies keep their
own arenas. A completed revision can share the previous name table
and reverse lookup when scanning reaches the same unchanged suffix,
including EOF, and the names still have the same first-use order.
Each revision has its own token rows.

The unchanged prefix uses exactly the first N names. Look up each
rescanned word in the old dictionary without inserting it. An ID
through N repeats an earlier word. ID N + 1 extends the matching
prefix of names by one. An unknown word or a higher ID forces a
private dictionary. At convergence, also check the old rows that
the edit replaced. If any ID exceeds the new N, the edit removed
its first use and later IDs may change. In either case, copy the N
matching entries and assign the remaining IDs in first-use order.
An unfinished scan also needs a private dictionary because later reads
can add names. A caller must interpret IDs within the correct revision.

The [scanner edit](../../../../bench/first-edit/lexedits.nupp) changed
one comparison in `commentEnd`. On the MacBook Pro the parser reused
699 of 700 token rows. Across nine alternating pairs, the median parse
took 4.1 ms with token reuse and 11.8 ms from scratch. After adding
function rows, a second run reused five of six function bodies and
took 2.63 ms versus 15.34 ms from scratch in that run. The full edit
took 8.5 ms for ARM64 and 8.1 ms for x64. Only the edited function
needed selection. Undo reused all six fragments on each target. These
are seed-hosted measurements with source strings in memory. They
exclude linking and execution.

A paired run isolated dictionary reuse on the same 700-token input.
The driver alternated the old and new implementations in one seed
process and compared the resulting pools. Each figure is the median
of eleven batches of five arena edits, divided by five. Changing a
number took 1.37 ms per edit versus 1.86 ms before. Renaming an
identifier rebuilt the dictionary and took 1.87 ms versus 1.89 ms.
These figures exclude parsing, binding and machine code generation.

A separate cold type check of the same 113 modules by the seed took
213 seconds with structural types, 86 seconds after naming the module
and workspace records, and 29 seconds with nominal syntax records too.
These single measurements exclude loading the seed. They measure the
cost of developing the compiler with the seed.

For a single-buffer edit, the lexer compares the old and new source
to find an unchanged prefix and suffix. The prefix includes a byte of
lookahead. Editing the second minus of a comment, for example, can
change how the first minus is read. Reuse resumes only when the scanner
reaches an old token boundary with identical bytes left, including
whitespace and comments. A replacement quote can move that boundary
or prevent a match entirely.

The [boundary search](../../../../src/compiler/edit/tokenrows.nupp)
checks the next candidate first. If the new token ends earlier, the
scanner needs another token. If it ends later, a binary search finds
the first remaining end at or beyond the new offset. For example,
inserting a second minus can turn the rest of a line into a comment.
The search skips the old tokens inside it. It excludes the EOF row,
which can share its offset with the last token.

The new arena copies the unchanged rows and adjusts suffix offsets.
It remaps each previous name ID on first use, so inserting a word can
renumber names without changing the original revision. A retained
prefix or suffix remaps each distinct literal once into the new
dictionary. The new revision never writes into the old dictionary.
This saves scanning, escape decoding and repeated dictionary probes.
Copying rows and parsing the edited module still take time proportional
to its length.

The parser saves the last byte of each declared signature. The
[single-buffer path](../../../../src/compiler/edit/modules.nupp)
compares those signatures and everything between declarations. A
change from one named type to another with equal width still takes
the full binding path. A change to whitespace inside a signature also
takes that path. A comment between the signature and the first
statement belongs to the body. The binder separately checks the body
properties that affect the calling convention and the published
producer summaries.

For scalar infix expressions the parser also builds
[postorder rows](../../../../src/compiler/edit/postorder.nupp).
Each row holds three integers. The first locates the token in the file,
the second encodes the child count and word, and the third identifies
the first row of the subtree. In `x + y * 2`, the five rows refer to
`x y 2 * +`.
The multiply covers rows two through four. The addition covers all
five. The parser jumps over a complete child using its first row.
Speculative parsing discards its suffix of expression rows while the
scanned tokens remain available.

A lone operand bypasses row storage. When the statement parser
extracts the operands and operator of a single binary operation, it
releases the three temporary rows. A parenthesized leaf releases
its temporary row too. A later expression may reuse these positions
without disturbing earlier ranges. The [parser test](../../../../tests/compiler/ir/postordercases.nupp)
checks the earlier ranges after an indexed read, a qualified constant
and another expression have reused the space.

The [operator classifier](../../../../src/compiler/edit/operatorclass.nupp)
supplies the precedence levels for both constants and ordinary expressions.
It also recognizes comparisons for scalar guards and predicate trees.
Both functions compile after translating the seed integer annotation.

Each retained expression refers to a contiguous interval in its function's
array. The low byte of the second integer holds the child count.
The upper 56 bits hold a signed length. A positive length selects
bytes from the source. A negative value names a generated term.
For example, unary minus produces `neg` at the position of the minus
sign. A variable named `neg` has length three.

During parsing the positions refer to the full source. When the
declaration ends, the parser keeps its existing text and the offset of
its first byte. A later edit can reuse the rows without retaining the
previous file or token arena. Compound operands such as indexed reads
and normalized literals keep their extra data separately. When a
dependency changes the value of an imported constant, the binder
records a replacement at that operand's row. The original expression,
older bindings and operator locations stay intact. Type checking and
lowering read the bound operands in source evaluation order.

The seed now reads an ordinary word by slicing the declaration.
In 12 alternating pairs on the MBP, reading every term took 13–17%
longer than looking up stored string references. Parsing the same
pre-scanned tokens stayed within 3% of the previous time. The four
inputs covered arithmetic, a 127-row sum, a conditional and shifts.
These timings exclude scanning, binding and code generation.

### Reusing function bodies

The [function rows](../../../../src/compiler/edit/declarationrows.nupp)
store the first token, last token and exclusive signature end in bytes.
A single-buffer edit parses the name and checks for duplicates before
it can skip the rest of a function. Earlier names and the bytes between
functions must still match, including imports, constants and layouts.
The function text must match exactly. The previous token count must
reach the end of that text in the new token stream. This catches a
longer identifier such as `endx` even when its first three bytes match
the old `end`.

Changing a function can shift the token numbers and byte positions of
all later functions. Each reused function gets its current token interval,
signature end and source snapshot. If the starting byte stays the same,
the parser shares the whole body. If it moves, the
[relocation code](../../../../src/compiler/edit/syntaxshift.nupp) shares
expression shapes, subtree boundaries, branch destinations and region
indices. It copies the fields that carry byte positions, including
contracts, parameter names and the brackets in indexed operands. All
expression ranges in the declaration use one relocated set of syntax
columns. The [column loop](../../../../src/compiler/edit/positionrows.nupp)
leaves zero in place for implicit operators. A previous revision still
reports failures against its own source.

The [binder](../../../../src/compiler/edit/modules.nupp) recognizes the
shared successor column even when the positions moved. It can relocate a
bound declaration if the full outline matches, imports are unchanged and
the old module made no generic requests. It still rebuilds scope in
declaration order. Changing an array or record producer or a boolean
predicate forces later bindings to run again. A changed dependency takes
the ordinary module binding path. Hidden names for the payload and tag
of an optional call use the action number within its function, so an
earlier edit cannot change them.

On the M5 Pro, changing the first `91` to `101` in the lexer shifted
five unchanged functions. Reuse rose from zero to five and median parse
time fell from 4.11 to 1.45 ms. Changing the same literal to `90` kept
all five on both paths and took 1.06 and 1.05 ms. In the token column
module, changing the first `return 0` to `return 0 + 0` raised reuse
from one function to six and cut the median from 2.85 to 0.89 ms.
Each comparison alternated twelve pairs in one seed process, including
token reuse and excluding binding and code generation.

[Final statements](../../../../src/compiler/edit/statementrows.nupp)
keep three columns per function. The first identifies the operator's
byte position. Zero means it was implicit. The other two give the true
and false successors. Both are zero for a terminal. Recursive parsing
reserves the parent before parsing either arm and fills its edges once.
Predicate chains can share a terminal. A constant map expansion gets
its own columns so binding never changes the parsed tree.

Both decision lowering and structured lowering read these rows.
The [checks](../../../../tests/compiler/ir/postordercases.nupp)
cover nested branches, checked arithmetic at the original byte,
a repeated edge assignment and a missing child.

The seed still uses integer arrays. Structured actions, statement
operands, the remaining declaration payloads, mapped 32-bit columns and
compilation of the complete token arena through the new front end remain
open.

On the MacBook Pro, parsing 19 module inputs from the name, immediate,
literal and sharing fixtures averaged 61.2 ms before token storage and
61.5 ms after it, before adding postorder rows. The inputs totaled 29,886 bytes and 48 functions,
counting shared dependencies each time. Each run used one warmup and
eight timed passes with source strings in memory. Adjacent pairs of
passes ranged from 59.3 to 63.4 ms per pass across both runs. That
variation exceeds the difference between the means.

### Memory

Each phase and each function gets an arena. A function's syntax, checked form
and IR live in its arena, and the arena is freed once its lowering and code
are kept. Only signatures, facts and outputs outlive a phase. Peak memory is
then roughly all signatures and facts plus, per worker, the largest function's
working set, rather than the whole program's trees.

The disk cache stores the in-memory format, mapped and read lazily, so a warm
start touches only the signatures and facts it reads. The cache stays plain
data and never load-bearing: deleting it, or finding it corrupt, costs one slow
command and changes no answer.

### Language rules

The language keeps rebuilds proportional to edits by rule, and the rules hold
across the rewrite's [language core](language-core.md):

- Inference stays inside a function. Every export's signature is written.
- No signature depends on another module's body. Modules may import each other
  in a cycle as long as their signatures do not.
- Comptime blocks and type functions record every input they read, including
  files, as edges. A type function that shapes an exported signature is an
  ordinary input to that signature.
- Generic instantiations are cached across the whole build by generic and type
  arguments, under a code-size budget that falls back to dictionary passing.
- Static and dynamic values are declared, never inferred, so specialization
  never searches. [Handlers and staging](handlers-and-staging.md) owns the
  rule.

### Timing and budgets

Every query reports its time and whether it reran. `nupp check --json`'s
`timing.compiledModules` and `timing.slowest` become per-query counts and the
slowest queries, so a slow command names the edit that invalidated it.

| Budget | Target |
| --- | --- |
| Rebuild after a private body edit, to the first diagnostic | 0.1 s |
| Rebuild after a private body edit, to a runnable dev binary | 0.5 s |
| Rebuild after an exported signature edit | Proportional to the declarations that read it |
| Cold self-build | 120 s |
| Peak memory during a cold self-build | 2.5 GiB |

These are eventual [targets](../../../todo/performance/performance-gates.md#targets).
The rebuild gate reports the distance to them, and no run or phase fails on one.
Incremental core builds this record.

### Measuring a cold build

Run `SCALE_PHASES=1 ./bin/nupp run bench/first-edit/scaling.nupp` on the
MacBook Pro. Compare one and four workers on both targets. Each build
starts with a fresh workspace and fragment cache. Both inputs have 263
functions. The leaf case measures the cost of visiting many small bodies.
The mixed case clusters longer functions and requires three worker tasks
alongside the caller. Compare every key and byte with the serial build.

The columns after the target, input and worker limit are elapsed
milliseconds, parsing, keys, lowering, proofs, optimization, encoding,
keys built, bodies selected, worker tasks and unpadded bytes. Parsing
includes scanning. Lowering includes job construction and scalar checking.
Proof time includes graph verification, ownership marking, bounds analysis
and reduction during preparation. Optimization includes selection,
allocation and location checking. The last two timers sum time across
jobs, so adding the columns does not give elapsed time. Binding, cache
access and dispatch also cost time. Measure linking, signing and launch
separately.

The [batch planner](../../../../src/compiler/edit/selectionorder.nupp)
uses one link per job and one head per estimated cost. Inserting jobs
in reverse order preserves source order at equal cost. The highest
bucket also holds larger estimates. Each worker accepts up to 128 jobs.
A result replaces its link once assigned, and the dispatcher writes
back to the original index.

On the mixed input the four-worker build took 732 ms for ARM64 and
751 ms for x64, against 587 and 566 ms with one worker. Parsing alone
took 251 and 257 ms with four workers. The keys took under 5 ms.
Output was identical at both limits, 26,928 and 24,624 bytes respectively.
These are medians of six cold workspaces per cell on an M5 Pro MacBook
Pro with 48 GiB running macOS 26.6, using the bootstrap interpreter
at `96defbe64` with the timers and planner added. They include interpreter
startup for worker tasks. Prioritize parser work and measure again on
native threads before expanding dispatch.

### Cold build work order

Use the CPU techniques in the gpucc study (revision `15c7fcf`) as
experiments. Compare each change on the same sources, including an edit,
undo, reopen and clean build. Preserve diagnostics and machine code quality.

1. Give independent functions to workers in bounded windows. Use operation
   and block counts once lowered, token spans before lowering. Assign longer
   jobs first to the least busy worker, breaking ties by declaration and
   worker index. Commit results in source order. Move lowering and proofs
   into workers only when every consumed callee summary is ready. Publish
   failure, growth and constructor facts at the dependency boundary.
   Recheck transformed graphs. Never restore verifier output from a job
   belonging to another revision.
2. Keep byte addresses out of native fragment identities. Record typed
   external targets and fixed-width call or jump sites after local branch
   relaxation. Retain only the winning encoding. Compute offsets from final
   extents, patch private copies, then compare placed bytes. Logical failure
   distances still affect instruction width and must remain in the key
   until encoded independently. Exercise cross-slot growth and shrinkage,
   runtime helpers and restored fragments. Count selections separately
   from relocations and bytes written.
3. Use integer token kinds and interned names in the parser. Preserve
   first-use name numbering and source spans. Measure allocation and parse
   time before converting more columns or adding a byte classification
   table. Compare a contiguous encoder buffer against exact emitted bytes,
   including relaxed branches and both allocation candidates.
4. On reopen, look up a body's dependency list by source content and
   parsing context, then validate the consumed contracts. An outline must
   handle every nested block form and malformed input before it can skip
   parsing. Keep diagnostics for unused code. Limit native selection to
   reachable bodies only when the driver knows all roots, including
   exports, callbacks, address-taken functions and runtime entries.
5. With a session-owned mapping, validate each row on first use. Bind
   summaries, fixups and bytes to the same versioned digest. Check bounds
   and target kinds even on a digest match. A missing or invalid row is
   a miss. Measure bodies parsed and proved, bytes copied and time to first
   output before keeping a CLI workspace resident.

### Selecting reachable functions

A closed executable supplies every entry name to
[the session](../../../../src/compiler/edit/session.nupp). The list
includes any externally callable exports, runtime entries in source
and callbacks. An empty list or an unknown entry fails the build.
The editor keeps every function available because it can receive a
new request without a source edit.

[The traversal](../../../../src/compiler/edit/calltargets.nupp)
follows the same bound calls and tail transfers used to build fragment
keys. Each reached declaration enters the work list once. Selection
retains declaration order so entry order and duplicates have no effect.
The compiler still checks unused bodies, including ownership and
`@noraise` obligations. It skips their fragment keys, selection and
allocation of executable slots. A compacted call distance changes the
caller key, preserving failure locations when a helper moves. A new
entry list recomputes reachability and can reuse the same fragment
cache.

The [source scanner](../../../../bench/first-edit/sourcetokens.nupp)
used three entry points. On an M5 Pro MacBook Pro running macOS 26.6
at base `b5c63624f`, the pinned compiler ran six alternating pairs
per target with one worker and an empty fragment cache per build.
Binding includes parsing. Total time runs from parsing through native
code generation and excludes capture, linking and launch. Columns
give separate medians. Code counts body bytes before padding.
File size includes development slots and signing. Launch through
exit is one observation per image, including a file read. The x64
run used Rosetta.

| Target | Bodies | Checked | Selected | Code bytes | Bind ms | Compile ms | Total ms | File bytes | Launch ms |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| ARM64 | All | 44 | 44 | 18,324 | 168.6 | 243.1 | 400.5 | 100,880 | 206.5 |
| ARM64 | Reachable | 44 | 33 | 15,072 | 160.3 | 204.3 | 370.9 | 84,464 | 163.3 |
| x64 | All | 44 | 44 | 20,248 | 146.3 | 278.8 | 419.7 | 80,720 | 350.4 |
| x64 | Reachable | 44 | 33 | 16,765 | 114.4 | 267.6 | 388.1 | 68,336 | 279.3 |

The closed build finished sooner in all twelve pairs. The median
paired saving was 25.7 ms on ARM64 and 20.7 ms on x64. These results
cover the scanner and its probes. Launch time alone cannot establish
a change in execution speed.

### Reusing a live front end

A native fragment cache alone leaves much of the work on the next open.
In the bootstrap host, a new workspace with restored fragments spent
814 ms of 1,372 ms parsing for ARM64 and 823 ms of 1,341 ms for x64.
Both builds reused every fragment. This single run on `b1e3fa353`
included the short-key change. A synthetic importer collected 223
functions from 78 compiler modules after capture.

[Workspace forks](../../../../src/compiler/edit/workspace.nupp) let a
second target start from published source units in the same process.
Each workspace owns its maps. Refresh compares source bytes and checks
the imported scopes again. A changed export can require rebinding a
caller whose syntax still matches. A fork starts without a target
revision. A restored fragment supplies no proof that an index is safe.

After adding the packed literal decoder, the same importer built 224
functions. In six alternating pairs per row on the same M5 Pro, the
other target already had a live workspace. The workspace change ran
on `82510474f`. These medians include setup and refresh with one worker,
excluding the first build, cache decoding, linking and launch.

| Target | Native fragments | Fresh workspace | Fork |
| --- | --- | ---: | ---: |
| ARM64 | Empty | 1,620 ms | 853 ms |
| x64 | Empty | 1,646 ms | 879 ms |
| ARM64 | Restored | 1,087 ms | 281 ms |
| x64 | Restored | 1,129 ms | 342 ms |

All 79 modules including the importer skipped parsing and binding in
each fork. Keys, effects and emitted bytes matched the corresponding
clean build. A fresh process still has to parse. Measure it separately.

### Cold name lookup

The [token arena](../../../../src/compiler/edit/tokenarena.nupp) keeps
up to 256 recent name IDs during scanning. The first byte and length
choose a slot. Only a full word match can reuse its ID. On a miss the
same packed dictionary assigns IDs in first-use order. Drop the hints
at the end of the scan. An edit that changes first use must still
renumber the suffix.

On eight compiler source files with 42,521 rows including end markers,
the bootstrap scanner median fell from 975 to 872 ms in eight alternating
pairs. This times the token arena through the last row of each file.
Five parses of eight captured modules took a median 422 ms before
and 380 ms after. The cached version won ten of fourteen alternating
pairs. The paired differences ranged from a 22 ms loss to an 85 ms
saving. The scan result was more consistent. Both experiments used
the bootstrap interpreter and exclude startup.

### First workload

The compiler is the first program that needs the language's data features:
arrays of structs stored inline, fixed-width integers, interning maps and arena
allocation with proven lifetimes. The new core builds those first, because a
compiler that falls back to maps of maps cannot meet the memory budget above.

### Changes to existing records

| Record | Change |
| --- | --- |
| [Edge-keyed compile cache](../../../done/compiler/edge-keyed-compile-cache.md#design) | Built on. Its edge kinds, its rule that a miss recomputes and its plain-data records carry over, keyed per declaration instead of per module |
| [Query graph](../../../../src/nupp/compiler/project/incremental.nupp) | Its interface cutoff becomes per-declaration cutoff, with facts keyed apart from signatures |

### Rejected alternatives

- **Invalidation per module.** It is today's design, and an exported type edit
  reran 70 of 663 modules in the baseline. Declaration keys rerun only the
  declarations that read what changed.
- **Inference across module boundaries.** A signature inferred from a body
  turns every body edit into a possible interface edit, so nothing could be
  checked in parallel or cut off early.
- **A long-lived daemon as the way to be fast.** A daemon hides a slow cold
  path rather than removing it. The disk cache in the in-memory format makes a
  fresh process cheap, and a daemon is measured against that.
- **Content hashes as in-memory IDs.** They make every comparison and table
  lookup wider. Dense session-local integers are compared in one instruction,
  and content keys are computed only for what is written out.
- **Individually allocated syntax nodes.** A header and pointers per
  node scatter a function across the heap and multiply ownership work.

### Sources

- Mokhov, Mitchell and Peyton Jones, "Build Systems à la Carte", ICFP 2018
  (PACMPL 2). The vocabulary of early cutoff and recorded dependencies.
- Hammer, Phang, Hicks and Foster, "Adapton: Composable, Demand-Driven
  Incremental Computation", PLDI 2014.

The design also follows working compilers that have no paper of their own:
rust-analyzer's salsa for demand-driven queries with early cutoff, Zig's
InternPool and incremental compilation for interned data and in-place binary
patching, the Carbon toolchain for postorder syntax arrays, and Go's export
data for interfaces read without bodies.
