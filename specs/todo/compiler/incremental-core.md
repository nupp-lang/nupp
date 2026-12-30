---
category: Compiler
---

# Incremental core

The compiler checks, caches and invalidates one declaration at a time, over
flat interned data, so a rebuild after an edit costs what the edit touched.
This spec builds the query engine, the per-declaration queries of the front
half, the flat data they run on, the memory model and the mapped disk cache
the [incremental compiler contract](../../design/planning/rewrite-core/incremental-compiler.md)
fixes, and then deletes the per-module machinery they replace.

```text
edit a private body of nupp.cli.internal.terminal
  parse(terminal.nupp)          reruns
  signature(requested)          reruns, equal to the last one: cutoff
  facts(requested)              reruns, equal: cutoff
  body(requested)               reruns
  every other query             reused
```

## Requirements

- R1. A private body edit reruns the edited file's parse and declarations,
  that file's signatures and facts, and the edited function's body. A query
  whose new result equals its old one stops invalidation there, so no other
  declaration reruns unless a fact it read changed.
- R2. An exported signature edit reruns only the declarations that read the
  changed signature, never every module that imports its file.
- R3. Output never depends on scheduling. Diagnostics, caches, images and
  `nupp fixpoint` are byte-identical at every worker count.
- R4. Compiler data is flat: arrays of structs indexed by 32-bit IDs, with
  interned strings, symbols, paths, types and effect paths. Peak memory is
  roughly the program's signatures and facts plus the trees of the modules
  being checked, not the program's trees.
- R5. The disk cache stores the in-memory format, mapped and read lazily, and
  stays plain data that is never load-bearing: deleting it or finding it
  corrupt costs one slow command and changes no answer.
- R6. A query kind is added in its own file, with no edit to a shared
  dispatch file, and the structure costs nothing at run time, as the rewrite's
  [extensibility requirement](../planning/rewrite-core.md#requirements) says.
- R7. Every command that compiles reports which queries reran, which were
  reused, and where the time went.
- R8. The per-module query graph, its module records, the record-tree syntax
  and the interface images are deleted once nothing reads them.
- R9. Memory stays flat across edits. With the same documents open, repeated edits
  reach a plateau in query entries, types and bytes.

## Design

### Baseline

Today's [query engine](../../../src/nupp/compiler/project/query.nupp) memoizes
per module. An input carries a revision, a derived query records its
dependencies, and a recomputation equal to the last one backdates its change
stamp, which is the early cutoff. The
[query graph](../../../src/nupp/compiler/project/incremental.nupp) keys it
per file with cutoff at the module interface, so a body edit rechecks its file
and an exported type edit rechecks every reader.
[`project.edges`](../../../src/nupp/compiler/project/edges.nupp) keeps what
each module's check read, for the next process, and fails every reader of a
module whose record does not hold, even when its interface came out the same.
[`project.interfaceimage`](../../../src/nupp/compiler/project/interfaceimage.nupp)
hands interfaces to parallel check workers by rebuilding every type node in the
receiver, and [`project.preludecache`](../../../src/nupp/compiler/project/preludecache.nupp)
numbers the prelude's table graph so it can be stored at all.

The front half is tables. A token is a record with a string `kind`, and the
[concrete syntax tree](../../../src/nupp/compiler/syntax/cst.nupp) is one
record per production holding its tokens in its array part. A
[type](../../../src/nupp/compiler/types/init.nupp) is an interned record whose
`id` doubles as identity. The checker, `src/nupp/compiler/check/`, is about
42,000 lines over these records, `syntax/` about 9,200 and `project/` about
13,400.

The [reuse benchmark](../../../bench/compiler-reuse/baseline.md) measured the
self-build on an Apple M5 Pro: 238 s cold with 90.5 s in the parallel check,
85.6 s with nothing changed, 67.6 s after a private body edit that redid 1 of
663 modules, 95.5 s after an exported field reorder that redid 70, and
2.3 GiB peak RSS. The rebuild gate's
[compile fixtures](../performance/performance-gates.md#compile-fixtures) add
the time from a body edit that is a type error to its diagnostic, which was
17.5 s through `nupp check --json` on a warm cache on the arm64 Linux
development host. The baseline phase of
[performance gates](../performance/performance-gates.md#baselines) records
every one of these on the two gate machines.

### What this spec builds

The incremental core owns the engine and the front half's queries. The
member specs that build the back half add their query kinds to it the same
way this spec adds its own:

| Query | Key | Built by |
| --- | --- | --- |
| Parse | File | This spec |
| Declarations | File | This spec |
| Signature | Declaration | This spec |
| Facts | Declaration | This spec |
| Body | Function | This spec |
| Lowering, Instantiation, Comptime | Function, generic and type arguments, block and static arguments | Core interpreter |
| Code | Function, target and profile | Native object and binding queries in [native code](native-code.md#incremental-builds) |

### Query kinds

A query kind is declared once, in
`src/nupp/compiler/queries/kinds/<kind>.nupp`: the function that computes it,
the equality that decides cutoff, the content key it is asked for and written
out under, and its record codec. A generator reads the declarations and writes
the kind numbering, the engine's dispatch over kinds, and the record codec
table. Its output is closed, with no registration or lookup by name at run
time. It is checked in, and a test fails when it is stale.

A checked-in list, `src/nupp/compiler/queries/kinds.list`, fixes each kind's
number, because records on disk carry it. A new kind appends to the list, and
the generator refuses to renumber an existing kind within a cache format
version. Adding a query kind therefore changes its own file, the list and its
tests. A test enumerates the declarations and fails when a kind lacks a codec,
a content key or a case in the engine's tests.

### Engine

The engine keeps one table per kind: a dense array of entries indexed by the
key's interned ID, each holding the result, the revision it last changed,
the revision it was last verified and the range of its recorded reads in a
shared read array. A read is a kind, a key ID and the fingerprint the value had.

A request first validates: when no read changed since the entry was verified,
the result stands without running anything. Otherwise the query reruns, and
when the new result equals the old one under its kind's equality, the change
revision stays where it was, so every reader validates without rerunning. A
recursive group of facts is solved to one fixed point, as the effect system
does today, and is one entry for cutoff.

Only signatures, facts and results that leave the compiler outlive a
session's phase, and only they are written out. Everything else is rebuilt
from them on demand.

### Letting old answers go

A session that lives through many edits keeps the answers that stand and what its
readers hold, and nothing else. The owner of the structural types a check made is its
**type revision**, `nupp.compiler.types.revisions`. A record in the project index
belongs to its declaration instead, because it is one object across checks, filled
again in place by each.

- **Opening.** The engine opens a revision around every computation that can make a
  type, and the host opens one around the rest of a request. A type made with none
  open belongs to the process for good.
- **Claims.** An entry claims the revision its value was made in. A recomputed answer
  equal to the old one keeps the old value, so it keeps the old claim, and the new
  run's revision is dropped. A revision does not hold the types it read out of another
  answer, so it claims the revision of every answer read while it was open. A reader
  that stands because a lookup came out the same thereby keeps the older answer's
  types alive after that answer was replaced.
- **Whole answers.** A module's check holds everything it hands out in its own
  revision: its exports, and the members of every declaration of the module, exported or
  not, since an exported type can name any of them. Once such an answer is replaced it
  lets go of the answers it read. Without that, two modules that import each other would
  each keep every earlier check of the other.
- **Cycles.** A module of an import cycle can read types of a check that is still
  open, and that check then reads the module's answer. Claims both ways would never be
  dropped, so the two revisions are joined as one owner when the read happens, and
  released together.
- **Dropping.** Replacing, evicting or clearing an entry drops its claim. A computation
  that raises or is cancelled drops the revision it opened, and the answers worked out
  for it have no reader until something else asks for them.
- **Holds.** A reader that keeps an answer past its request takes a hold on the
  answer's revision, and gives it back when it replaces the answer or closes. The
  language server holds two for each open document: the last check, and the last one
  that parsed. The session holds the last check that parsed of every module of the
  project, because that check filled the module's declarations.
- **Release.** Dropping the last claim or hold on a revision only lists it. The host
  ends a request with one call, outside any computation, and the engine then calls
  `release` for each listed revision that is still unclaimed, which can list more. It
  calls it at most once for a revision and never while a check runs, because the types
  are freed right away.
- **Eviction.** The same call drops entries that nothing standing reads and no request
  has asked for since the last edit, such as those keyed by a function's old name, and
  every entry that claims a declaration that left the project. Dropping an answer is
  always safe: the next request works it out again.
- **What lasts.** The environment, its prelude and the library's modules load with no
  revision open, whichever check asks for them first. A store keyed by content gets no
  entry for the text of an open document, since each edit would leave one.

Modules that import each other are not replaced together. An edit to one body replaces
one module's answer and leaves the rest standing.

The calls belong to the engine, not to one graph: the per-module graph in use today
takes them first, and the engine that replaces it keeps them.

### Per-declaration checking

Exports carry written types, so signatures come from syntax and the
signatures they name. Signatures are checked before any body, and every body
is checked against immutable signatures and facts. A facts query is separate
from the signature query, so a body edit that changes an inferred effect,
such as a function that now allocates, reruns only the callers that read
that fact. A body query reads the signatures and facts of what it names,
recorded per declaration rather than per module.

Bodies run on worker threads, one function at a time. Interned IDs are dense
integers local to one session and never written out; anything that reaches a
cache, an image or a diagnostic is keyed by content and written in source
order of declarations, which is what holds R3.

### Flat data

- **Tokens** are parallel arrays of kind, a `u8`, and start offset, a `u32`,
  with trivia as tokens of its own kinds so the source reprints exactly. Line
  and column come from a per-file array of line starts on demand.
- **Syntax** is a postorder array of kind, first token and subtree size, so a
  subtree is the contiguous range that ends at its node. Each production is
  declared once, in `src/nupp/compiler/syntax/productions/<family>.nupp`, with
  its named children, and the generator writes the parser's node builders and
  a typed accessor per child, so a pass still reads `If.cond(tree, node)` by
  name and a field belonging to another kind is still not readable. The
  formatter, the language server and the checker read syntax only through the
  accessors. Until the record tree is deleted, the accessors answer from it, and
  the arrays are built only for a reader that asks for node indexes.
- **Interning** is one pool per kind of value (strings, symbols, paths and
  effect paths), sharded by hash so workers intern without a global lock.
  Equality of interned values is an integer comparison.
- **Types** are interned into arrays of tag and operand range, so type
  equality is an ID comparison. Whether a record satisfies a structural
  interface is cached by the pair of their type IDs. The checker compares
  interned types by identity until worker tables are shared; reading types from
  the arrays comes with `incr-bodies`.

The checker moves onto these representations one layer at a time, behind the
accessors, so each step leaves the repository working.

### Memory

A check needs a module's syntax tree while it checks that module. After that its
readers need the module's types, diagnostics and what its functions were found to
do, none of which is the tree. So a session that only checks takes the few facts
a record keeps of a tree as the module's check ends, and lets the tree go there,
before the modules that import it are checked. That matters because checking a
program's entry checks everything below it first: letting trees go as each record
is made is too late. The answer still stands for everything that read it. A file
that was parsed only for its header does not keep the parse either. Peak memory is
then the signatures and facts plus the trees of the modules being checked. A session
that lowers modules, and the language server, read trees after the check and keep
them.

Measured by checking the 650 files of the compiler and its tools in one process,
with what was live after a collection at the end:

| Kept | Live |
| --- | --- |
| Every tree | 2,761 MB |
| No finished module's tree | 1,508 MB |
| Nor the trees parsed only for a header | 634 MB |

An earlier plan moved what the checker writes on a syntax node into scratch arrays
truncated after each function. It is dropped, because the same check holds little
there: about 7 MB in the 88 fields only the checker reads, and about 31 MB in the
159 that later passes read.

The disk cache writes the engine's tables in their in-memory layout, one file
per kind, sealed with a digest of itself. A process maps them read-only and
reads an entry only when a request reaches it, so a warm check touches the
signatures and facts it reads and nothing else. A seal that does not match,
an unknown format version or a different compiler fingerprint is a miss. The
runtime gains a read-only file mapping for it, with POSIX `mmap` and Windows
`MapViewOfFile` beneath one interface.

### Timing

Every query reports its time and whether it reran. `nupp check --json` keeps
`timing.compiledModules`, now the number of modules with any query that
reran, and adds `timing.queries`, the reran and reused counts by kind, and
`timing.slowest`, the slowest queries by kind and key, so a slow command names
the edit that invalidated it.

### Measurement

Counts are the acceptance of each phase, because they do not depend on the
runtime the compiler runs on: which queries reran, bytes per syntax node, and
peak memory of a check. The times in the
[rebuild gate](../planning/rewrite-core.md#gates) are eventual targets that
[performance tuning](../performance/performance-tuning.md#tasks) measures once
the compiler runs on the new core, and no phase here waits on them.

### Stage zero

The engine, the queries and the flat data are compiler sources, so they use
only what the pinned image understands, as
[the stage-zero rules](../../../AGENTS.md#the-stage-zero-compiler) say. Arrays of structs and fixed-width integers exist in
the language today.

### Deletions

| Deleted | Once |
| --- | --- |
| The module-keyed graph in `project/incremental.nupp` and the module records in `project/edges.nupp` | Every check runs through declaration queries |
| `project/interfaceimage.nupp` | Workers read signatures from the shared engine tables |
| `project/preludecache.nupp` and the plain-data prelude store | The prelude's signatures are ordinary cached queries |
| The record-tree syntax in `syntax/cst.nupp` and the record token stream | Every pass reads syntax through the accessors |
| The per-module diagnostics in the build state's `checks.buf` | Diagnostics are results of body queries |

[`project.store`](../../../src/nupp/compiler/project/store.nupp)'s sealed
plain-data files and [`project.fingerprint`](../../../src/nupp/compiler/project/fingerprint.nupp)
stay: the mapped cache uses the same sealing rule and compiler stamps.

### Rejected alternatives

- **Converting the checker in one step.** Moving 42,000 lines of checker off
  records at once leaves nothing working between the first commit and the
  last. The accessors and the interned types let it move one layer at a time.
- **A per-node allocator for syntax.** Bump allocation of nodes still leaves a
  header per node and pointers between them. A postorder array needs neither.
- **Keeping the interface image as the worker handoff.** It rebuilds every
  type in every receiver. Immutable engine tables are read in place.
- **Arenas as a language region for the compiler.** The compiler's working
  set is already arrays, so truncating them frees it. A region would make the
  first workload wait on a placement feature it does not need.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_incr_engine["incr-engine Build the query engine"]
    incr_query_kinds["incr-query-kinds Declare query kinds in their own files (R6)"]
    incr_engine_core["incr-engine-core Validate, recompute and cut off per entry (R1, R3)"]
    incr_timing["incr-timing Report queries in nupp check --json (R7)"]
  end
  subgraph phase_incr_flat["incr-flat Flatten the front half's data"]
    incr_intern["incr-intern Intern through sharded pools (R4)"]
    incr_tokens["incr-tokens Lex into parallel token arrays (R4)"]
    incr_syntax["incr-syntax Parse into postorder syntax arrays (R4, R6)"]
    incr_types["incr-types Intern types into flat arrays (R4)"]
  end
  subgraph phase_incr_declarations["incr-declarations Check one declaration at a time"]
    incr_signatures["incr-signatures Build parse, declarations and signature queries (R2)"]
    incr_facts["incr-facts Key facts apart from signatures (R1)"]
    incr_constructor_bodies["incr-constructor-bodies Leave constructor bodies out of a record's declaration (R1)"]
    incr_warm_check["incr-warm-check Check a warm check against a fresh one after random edits (R1, R2)"]
    incr_bodies["incr-bodies Check bodies per function on workers (R1, R3)"]
  end
  subgraph phase_incr_memory["incr-memory Free working sets and map the cache"]
    incr_scratch["incr-scratch Let go of finished modules' syntax trees (R4)"]
    incr_release["incr-release Let old answers and their types go after an edit (R9)"]
    incr_mapped_file["incr-mapped-file Map files read-only in the runtime (R5)"]
    incr_disk_cache["incr-disk-cache Write the engine's tables in their in-memory layout (R5)"]
  end
  subgraph phase_incr_deletions["incr-deletions Delete the per-module machinery"]
    incr_delete_module_graph["incr-delete-module-graph Delete the module graph and its records (R8)"]
    incr_delete_record_syntax["incr-delete-record-syntax Delete the record-tree syntax (R8)"]
  end
  incr_query_kinds --> incr_engine_core
  incr_engine_core --> incr_timing
  incr_timing --> incr_intern
  incr_intern --> incr_tokens
  incr_tokens --> incr_syntax
  incr_syntax --> incr_types
  incr_types --> incr_signatures
  incr_signatures --> incr_facts
  incr_facts --> incr_constructor_bodies
  incr_constructor_bodies --> incr_warm_check
  incr_warm_check --> incr_bodies
  incr_bodies --> incr_scratch
  incr_scratch --> incr_release
  incr_release --> incr_mapped_file
  incr_mapped_file --> incr_disk_cache
  incr_disk_cache --> incr_delete_module_graph
  incr_delete_module_graph --> incr_delete_record_syntax
```
<!-- /task-graph -->

## Tasks

- [ ] `incr-engine` Build the query engine (**PHASE**)
  - [x] `incr-query-kinds` Declare query kinds in their own files (R6)
    - Each kind is one file under `src/nupp/compiler/queries/kinds/`, and the generator writes the kind numbering, the engine's dispatch and the record codec table from them, with no lookup by name at run time.
    - A test fixture kind is added by a diff that touches only its file, `kinds.list` and its test, and the completeness test fails when a kind lacks a codec, a content key or an engine case.
  - [x] `incr-engine-core` Validate, recompute and cut off per entry (R1, R3)
    - In-process tests show that an unchanged input reruns nothing, that a result equal to its last value stops invalidation at that entry, and that a recursive group reaches one fixed point.
    - The engine's written records are byte-identical from a one-worker and a sixteen-worker run of the same session.
  - [x] `incr-timing` Report queries in `nupp check --json` (R7)
    - `timing.queries` gives reran and reused counts by kind and `timing.slowest` the slowest queries by kind and key, `--schema` describes both, and `timing.compiledModules` counts modules with any query that reran.
- [ ] `incr-flat` Flatten the front half's data (**PHASE**)
  - [x] `incr-intern` Intern through sharded pools (R4)
    - Strings, symbols, paths and effect paths intern into pools sharded by hash, an in-process test interns from several workers at once, and no interned ID appears in any written cache or image.
  - [x] `incr-tokens` Lex into parallel token arrays (R4)
    - The lexer writes kind and start offset arrays with trivia tokens, and reprinting every `.nupp` file in the repository from its tokens gives its bytes back.
  - [x] `incr-syntax` Parse into postorder syntax arrays (R4, R6)
    - Productions are declared under `src/nupp/compiler/syntax/productions/`, the generator writes the node builders and accessors, and the formatter, the language server and the checker read syntax only through the accessors, which may answer from the record tree until `incr-delete-record-syntax`.
    - `nupp fmt` over the repository is byte-identical before and after, and the phase PR records bytes per syntax node for the compiler's own sources before and after.
  - [x] `incr-types` Intern types into flat arrays (R4)
    - Every type has a 32-bit ID that two types share exactly when they are the same type, across tables and runs; type equality across tables is an ID comparison; structural conformance is cached by the pair of type IDs; and the checker's suites pass.
- [ ] `incr-declarations` Check one declaration at a time (**PHASE**)
  - [x] `incr-signatures` Build parse, declarations and signature queries (R2)
    - Signatures are computed from syntax and named signatures alone, every body is checked against immutable signatures, and a body that tries to shape an exported signature is a diagnostic.
  - [ ] `incr-facts` Key facts apart from signatures (R1)
    - A body edit that makes a function allocate reruns only the bodies that read its `allocates` fact, and an in-process test shows a caller that read only the signature keeps its result.
    - Check the [identity rules](../../design/planning/rewrite-core/typed-bytecode.md#image-format) for an encoding-only change, a target change and a callee body edit that alters retention through a callback. Recompute every consumed fact, including those used for inlining and suspension, and reuse unrelated units.
  - [ ] `incr-constructor-bodies` Leave constructor bodies out of a record's declaration (R1)
    - `declarationSignature` in `src/nupp/compiler/project/header.nupp` skips the body of a constructor written in a type's block, and what a reader takes from that body, such as its ownership facts, reaches the reader through a query of its own.
    - An in-process test edits a constructor's body without changing those facts and no module that names the record is checked again. A second edit that changes one of them rechecks its readers, and gives the diagnostics a fresh check gives.
  - [ ] `incr-warm-check` Check a warm check against a fresh one after random edits (R1, R2)
    - The check writes a project of a few small modules in memory, applies random edits that rename a field, change a field's type, swap a type for another module's of the same name, and add or drop an import, at one, two and three modules' distance from the reader, and after each compares the warm check's diagnostics with a fresh one's, in process.
    - With either of the two stale checks of [#808](https://github.com/nupp-lang/nupp/pull/808) put back, the check fails in at least nine of ten runs with different seeds.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and the PR body gives its time and case count in three CI runs, each at most 60 s.
  - [ ] `incr-bodies` Check bodies per function on workers (R1, R3)
    - Body queries run on worker threads against immutable signatures and facts, and diagnostics are byte-identical at one and at sixteen workers.
    - After the private body edit in `bench/compiler-reuse/edits.py`, `timing.queries` shows one body query rerun and no signature or facts change, and after its layout edit only the declarations that read the reordered type's signature rerun.
- [ ] `incr-memory` Free working sets and map the cache (**PHASE**)
  - [ ] `incr-scratch` Let go of finished modules' syntax trees (R4)
    - A check holds no syntax tree of a module whose record is made, in its own process or a worker's, and the phase PR records the self-check's peak memory before and after.
  - [ ] `incr-release` Let old answers and their types go after an edit (R9)
    - 300 edits of one file that move its declarations, rename a function and change a field's type leave as many entries in every query table and as many live types after edit 300 as after edit 48, whose text differs only in the function's name, and less than 2 KiB of memory an edit. The same holds with a dependent open, and with two files that import each other.
    - A document that stops parsing still completes members from its last good tree after 20 more edits, and that tree's revision is released once the document parses again or closes.
    - A check that raises and a cancelled request leave no revision unreleased, and a test counts each revision released at most once and none while a check runs.
    - After each release in those tests, a walk of every remaining answer and hold reaches no type that has left the arenas.
  - [x] `incr-mapped-file` Map files read-only in the runtime (R5)
    - One interface maps a file read-only with POSIX `mmap` and Windows `MapViewOfFile`, its contracts pass under `scripts/core-bridge --sanitize --test`, and the suites that cover it pass on macOS, Linux and Windows.
  - [ ] `incr-disk-cache` Write the engine's tables in their in-memory layout (R5)
    - Pin a portable generation in an LSP query while a compiler query publishes the next one. Read both through immutable views. After a private edit, count functions rechecked, sections reused and bytes written independently. After an ID shift, compare every affected reference and the final module with a fresh build. Drop old views and verify the old mapping is released.
    - A private cache with a mismatched layout is a miss. The portable module reader never treats that layout as input. Rebuilding private tables leaves the canonical portable module unchanged.
    - A warm `nupp check` of one file in the self-build reads only the entries its requests reach, as `timing.queries` reports.
    - An in-process test flips bytes in each cache file and deletes each one, and every check after it gives the same diagnostics as a cold run.
- [ ] `incr-deletions` Delete the per-module machinery (**PHASE**)
  - [ ] `incr-delete-module-graph` Delete the module graph and its records (R8)
    - The module-keyed graph in `project/incremental.nupp`, the module records in `project/edges.nupp`, `project/interfaceimage.nupp`, `project/preludecache.nupp` and the per-module diagnostics in `checks.buf` are gone, and nothing refers to them.
  - [ ] `incr-delete-record-syntax` Delete the record-tree syntax (R8)
    - `syntax/cst.nupp`'s record tree and the record token stream are gone, and `./bin/nupp duplicates` over `src/nupp/compiler/queries/`, `syntax/` and `project/` reports no duplication that should be shared.
    - The parser writes the postorder arrays through the generated builders, and the accessors read them.
