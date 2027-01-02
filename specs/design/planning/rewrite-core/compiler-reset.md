---
repo: nupp
category: Compiler
---

# A new Nupp compiler and runtime

Build the new compiler and runtime in Nupp under `src/compiler/`.
Prove the design with a private edit that reaches a runnable program.

```text
Edit a private function in the terminal module.
    Parse the changed file.
    Check the edited function against its declared signature.
    Compare its effects, ownership summary and body dependencies.
    If the summaries match, reuse every unrelated caller.
    Replace the affected native fragment in a development build.
    Run the new executable and compare it with a clean build.
```

The edit finishes when the executable runs. A fast checker followed by a
whole-program rebuild fails this test.

## Start on the MacBook Pro

Run the rewrite, builds, measurements and integration from the MacBook Pro.
Keep this work off the mini and greendream. Build both target encoders on
the MacBook. Report which code actually ran natively, under emulation or
only through encoding tests. An encoder test cannot certify another host.
Leave a cross-host check outstanding until a suitable run is available.

Start from the `compiler-reset` branch. Its original base is
`5cf43b1d4e0fd67db3ffdcd532bd3cdc9079c4ac`. Fetch it into the MBP checkout,
put it in a separate worktree and merge current main. Use the repository
worktree helper on a fresh checkout with a new implementation branch.

```sh
cd /Users/dowling/projects/nupp
git fetch origin main compiler-reset
./scripts/worktree compiler-first-edit /private/tmp/nupp-first-edit origin/compiler-reset
cd /private/tmp/nupp-first-edit
git merge origin/main
```

If the worktree already exists, inspect and resume it. Record the exact
base and pinned seed. Use the existing
pinned bootstrap until the new seed passes verification.

The first [executable edit](../../../../bench/first-edit/README.md)
landed in `ea79081b3`. The [module edit](../../../../bench/first-edit/closure.md)
adds ownership and suspension. The [cleanup measurements](../../../../bench/first-edit/ownership.md)
compare three encodings of the same verified function. The experiments
use no generated files, cache, binaries or credentials from the mini.

## Cutover decision

Keep the [language server memory fix](https://github.com/nupp-lang/nupp/pull/1208).
Leave the other [batch 17 changes](https://github.com/nupp-lang/nupp/pull/1207)
on their branch. Freeze the legacy implementation for bootstrap. Accept only fixes
that block building the replacement. Archive other work in progress. Stop
typing the old sources, converting imports, optimizing old rebuilds, making
the legacy compiler self-host natively, removing its collector and starting
batch 18. The new implementation owns those outcomes.

Keep work on the portable IR, new native lowering, ownership rules, the
new type boundary for `any` and the library and tooling inventory. Record
each dependency as keep, replace, isolate or retire, with the test that
allows its old implementation to go. Preserve the last working release.

Use Nupp's own AOT backend from the first milestone. An LLVM-first path
would defer measurement of fragment reuse, sharing and code quality on the
backend that ships. LLVM may be an independent comparison when available.
No build, tool, plugin, snapshot or release depends on it. There is one
portable typed IR, an optional direct interpreter, no separate bytecode,
no JIT and no tracing collector in the replacement.

Carry over the language contract, the portable typed IR contract, required
external interfaces, conformance cases, real projects and measurements. Start
the new dependency graph empty. An existing module enters with a named
purpose, a small public interface, tests and an inventory of dependencies.
Reject any transfer that brings back an old execution path.

Judge the replacement against the adopted [language core](language-core.md)
and [Nupp language contract](../../../todo/language/nupp-language-contract.md).
Lua compatibility is retired. Use the old compiler for counterexamples and
differential tests only where the semantics still agree. When they differ,
test the adopted rule directly. A question the spec leaves open needs a
language decision. Agreement between compilers cannot overrule the spec.

Do not carry Lua globals into the replacement or add aliases for them.
This includes `pcall`, `xpcall`, `select`, `warn`, `require`, `rawset` and
`rawget`. Resolve dependencies through imports. Follow the adopted
[error model](../../../todo/language/error-handling.md) for expected
failures, task boundaries and tests. The editor returns cancellation
explicitly. A client panic propagates even if its message happens to
match a cancellation diagnostic. A corrupt cache is a miss. Finish
converting the bootstrap census to typed errors before cutover.

### What the experiments establish

The executable and module edits prove a path through the backend and
incremental database for a small subset. They do not establish front-end
conformance or self-hosting. Keep the bootstrap language used to write
the compiler separate from the language it accepts as input.

Use the [edition 2 type requirements](../../../todo/language/edition-two-types.md#requirements)
as implementation tasks. The [first array cases](../../../../bench/first-edit/README.md#bootstrap-boundaries)
cover `i64`, named struct fields, `Array<i64>` and zero-based indexing.
Test the first and last elements, out-of-range access, overflow and
cancellation. Reject retired source forms. Run the same checks through
the IR interpreter and both native encoders.

| Spec area | Demonstrated subset | Next evidence |
| --- | --- | --- |
| Numbers and values | Checked signed 64-bit arithmetic, bitwise operations with constant shifts, named struct copies and record aliases | All widths, conversions, mixed-width diagnostics and copies across calls |
| Collections | Local and borrowed arrays, growth, bounds proofs, a generic length helper for byte and word spans and cleanup across calls | Generic element access, more element types, array results, maps and sets |
| Incremental compilation | Migrated compiler modules and their imports, unchanged binding reuse, layout and suspension changes, mapped reopen | Invalidate only dependent callers when public contracts change |
| Execution | Native ARM64 and x64 fragments, one yield, cancellation and partial construction | General managed fields, portable suspension, user FFI and durable replay |
| Bootstrap | The pinned host builds and tests the experimental modules | The replacement compiles itself and reproduces its own output |

Score progress by supported language rules and whole modules written for
the adopted edition. The old source survey measures potential optimizer
use on that corpus only.

## First implementation

All compiler implementation code belongs in `src/compiler/` relative to
the repository, including the parser, database, type system, ownership,
IR, compiler runtime, native code generation, object writers and driver.
New modules use `compiler.*`. Add nothing under `src/nupp/`. Tests, specs
and fixtures stay in their normal repository locations.

The checkout already has `src/compiler/init.nupp` and
`src/compiler/internal/units.nupp`. They expose the public compiler library
and import the legacy implementation. Preserve that API while building
isolated submodules. Switch the facade only when the new implementation
passes its contract. Reject dependencies from new modules to the legacy
compiler, VM, guest builder or tagged value representation. Move accepted
kernels into the new tree after an audit.

### A complete first edit

1. Compile a file containing several typed integer functions. Start with
   signed comparisons, literals, nested branches and returns. Parse and
   type-check actual Nupp text. Reject syntax outside the slice with a
   source diagnostic. Surface the rejection to the caller without silent
   fallback to the old compiler.
2. Lower directly into the adopted typed IR. Preserve source positions
   separately from shared semantic nodes. Reject malformed graphs. Run
   the same cases through the IR evaluator and native code, including
   negative values, equality boundaries and both integer extremes.
3. Generate native object code and link it ahead of time. Verify that
   repeated equivalent tests disappear and a shared tail occurs once.
   The working graph used by the optimizer is private to a function.
   It never becomes another wire language or interpreter format.
4. Change one function body, repeat it unchanged, undo it, then change
   its signature. Compare output with a clean build after each operation.
   Count the exact declarations checked, fragments selected again and
   bytes rewritten. A no-op reuses everything. An isolated body edit
   regenerates one function. Undo should hit the previous content key
   while its entry is retained.
5. Exit, reopen the stored results in a fresh process and repeat the edit.
   The common case uses read-only mapped tables. A corrupt cache causes
   safe recomputation. An invalid executable artifact fails verification.
6. Grow the slice through a real module, its imports and one generic
   collection. Include an ownership error, cleanup after partial
   construction, a cancellation and a suspendable call. Publish the gaps
   against full conformance alongside each performance result.

### Sharing and native lowering

Use reduced ordered binary decision diagrams (BDDs) for pure, total tests
with a stable predicate order. Intern equivalent nodes by full structural equality after a hash hit.
The key includes the predicate, operand identities, types, representations
and both successors. Fold a node with identical successors only if dropping
its test preserves all observable behavior. Normalize reversed comparisons
and branch polarity when legal. Keep source and replay identities separate.

```text
select(p, X, X)                              -> X
select(p, select(p, A, B), C)                -> select(p, A, C)
cleanup(a, cleanup(b, done))                 -> a then shared tail T
cleanup(c, cleanup(b, done))                 -> c then shared tail T
T                                            = cleanup(b, done)
```

A hash collision must never change generated code. Test with a deliberately
constant hash. Scope interning to an owner with bounded retention. Verify
that edits and reordered workers produce identical serialized IDs.

Treat effectful control flow separately. Share a cleanup tail only when
the outstanding claims, destruction order, partially initialized fields,
failure state and continuation are equivalent. Keep lifetime, alias,
trap and memory dependencies. Never duplicate an effect to normalize a
decision. Preserve distinct observable function identities.

Select compact instructions directly. Carry widths, signedness, ownership,
failure and suspension facts into instruction selection. Use an explicit
cost for spills, saves, register moves, helper calls and branches. Minimize
hot fall-through cost and share uncommon paths. Recheck concrete operands,
relocations, register liveness, ABI and stack state after allocation.

Give development builds a fixed work budget per changed function. Start
with source order, merge equal tails and remove tests the path already
answered. Keep the canonical BDD for equivalence. Compare emitted bytes
after branch relaxation, keeping the original on a tie or budget exhaustion.
Skip standalone order search. Measure switch lowering and wider coverage
of framed bodies before revisiting sifting. A call needs a proof that it
can move, including operand availability, totality and effects.

### One native backend

Follow [One code generation path](unified-backend.md) for the three contracts
and the acceptance cases. A definition can be used wherever it dominates
the use. Bind block parameters simultaneously on incoming edges. Keep
checked arithmetic and its overflow branch indivisible until encoding.

1. Verify hand-built typed loops, select backward, allocate within blocks,
   check independently and encode for both targets. Exercise a critical
   edge with a swap and a non-inlined call on every iteration. Measure
   each compiler stage, edit latency, fragment bytes and execution time.
2. Keep that allocator while testing suspension, cancellation, partial
   construction and cleanup-only values. Restore fixed-slot saves in
   both directions across architectures using the logical resume schema.
3. Allocate across blocks. Measure register allocation, loop rotation,
   range proofs and block placement separately before switching over.
4. Compile source loops through the workspace. Verify calls, joins,
   failure sites, private edits and deterministic parallel selection.
5. Lower array reads and writes with explicit guards. Verify each
   removal and compare checked and optimized execution on both targets.
6. Pass borrowed `Array<i64>` descriptors in either argument position.
   Validate signatures before cache lookup and forward arguments in order.
7. Grow shared arrays with `push`. Preserve caller ownership and release
   local storage on successful and failing exits.
8. Extend the same bounds analysis to unknown lengths and mutations through
   aliases. Verify the proofs independently and measure both targets.

The [first measurements](unified-backend.md#milestone-1-measurements)
cover all three loops on ARM64 and x64 under Rosetta. The worked loop
took about 0.23 ms to compile for either target. On a matched checked
increment, the smaller fragment ran faster and the time from edit to
execution stayed within 5% of the frame path. The [suspension measurements](unified-backend.md#milestone-2-measurements)
cover both file transfer directions and reversed frame slots. The [allocator comparison](unified-backend.md#milestone-3-measurements)
reduced the ordinary loop path from 24 instructions to nine on both
targets. Keep the block allocator as a size reference and the common
checker on every selected plan. The [source measurements](unified-backend.md#milestone-4-measurements)
show the same fragment sizes and nine-instruction ordinary path from
edition 2 source. The two modules compile in under 5 ms at the median.
The [indexing measurements](unified-backend.md#milestone-5-measurements)
cover local arrays, including length changes through aliases. The
[growth measurements](unified-backend.md#milestones-6-through-8)
cover borrowed arrays, reallocation and proofs across mutation.

### Reducing native code size

Start with work the compiler can prove unnecessary. Measure each step on
identical inputs. Count code, descriptors, relocations, alignment, unwind
information and executable size separately. Record execution speed and
build latency too. The 30 MB goal is for the stripped compiler. Results on
other languages guide experiments and cannot be added up to predict it.

1. Eliminate unnecessary claims. Forward fields of local, nonescaping
   integer records and lists through aliases. Save only live scalars at
   suspension. Preserve checks, source locations and logical lifetimes.
   For calls, infer borrowed parameters to a fixed point over recursive
   groups. Require ownership for escaping stores, reuse and transfer to an
   owning parameter. Treat unknown callees conservatively. Invalidate
   callers when a summary they read changes.
2. Represent remaining cleanup as data. Use the BDD and e-graph
   hash-consing implementation with separate exact-key indexes. Intern
   ordered tails and layout descriptors, including initialized prefixes.
   A shared routine consumes the data. Keep observable destruction in
   order and retain a direct path where it wins. Compare claim removal
   alone with the combined change on success, failure and cancellation.
   The [local experiment](../../../../bench/first-edit/ownership.md)
   covers integer fields. Next test borrowed call arguments and layout
   descriptors for fields with actual destructors, including failure
   during initialization. Keep the scalar fast path independent.
3. At a full link, measure identical function folding with compatible ABI,
   relocations, unwind and replay data. Preserve distinct addresses where
   observable. Then try merging bodies that differ only in constants,
   charging for extra arguments and entry stubs.
4. Try up to three whole-program outlining rounds. Recompute savings
   after each round including helpers, calls, extra moves, spills, veneers
   and metadata. Stop when net savings disappear. Check profile-hot paths
   for regressions. Keep global searches out of a private edit.
5. Share generic bodies only for compatible representations **and**
   operations, including ownership and dispatch. Measure specialization
   of hot loops against indirect calls. Profile-guided mixed execution
   needs a measured two-way native/interpreter ABI before adoption.

Compare sharing off and on over identical IR. Count unique nodes, emitted
bytes per operation and hot versus cold machine instructions. Time the
optimizer, assembler or object writer, linker and resulting compiler
separately. Require correctness before comparing speed. A claim of an
advantage over LLVM requires a matched target, ABI, workload, semantics
and optimization budget, with build latency and execution both reported.

### Typed, mappable data

Use zero `any` in the new core. A boundary that must carry an opaque value
may only store it or cast it to an explicit type before use. Keep an
exception ledger and prohibit unchecked indexing, arithmetic, calls or
dispatch on `any`. Distinguish required source-language dynamic behavior
from the compiler's own implementation types.

Give syntax, types, symbols, declarations and IR dense integer identities.
Start with flat, fixed-width rows, offset/count pairs into contiguous pools
and length-delimited UTF-8 text. Publish immutable sections in a versioned
little-endian image. Keep mutable indexes, file handles, raw pointers and
process-local identities outside it. Use the portable IR's existing wire
contract for executable content, including 16-byte operation records.
Give cached compiler tables their own version and dependency identities.

Use one accessor interface over owned and mapped storage. Check version,
section ranges, alignment, arithmetic overflow, indexes and required
features before access. Make selective verification explicit. Track how
many bytes are mapped, touched, copied and decoded. A mapped result pins
its owning revision only while a reader needs it. Never serialize a native
pointer or rebuild a pointer graph on open.

## Evidence

The following counts describe revision [515ed92d3](https://github.com/nupp-lang/nupp/tree/515ed92d3).
Counts include comments and blank lines in tracked Nupp source files.

| Scope | Files | Lines |
|---|---:|---:|
| Compiler | 499 | 260,599 |
| Core | 150 | 51,998 |
| Runtime core and runtime VM | 204 | 75,401 |
| Combined comparison scope | 853 | 387,998 |
| All Nupp source under src | 1,582 | 605,776 |

The comparison scope leaves out the CLI, language server, most platform
providers, the rest of the runtime, native C and the standard library. Track
those separately. A dependency moved to a library still counts toward the
replacement if only the compiler uses it.

The new native path still starts with the old program graph. It normalizes
that graph, derives types with exacttypes and leaves out generic versions.
See [program.nupp](https://github.com/nupp-lang/nupp/blob/515ed92d3/src/nupp/compiler/ir/program.nupp#L43-L67)
for the conversion and [facts.nupp](https://github.com/nupp-lang/nupp/blob/515ed92d3/src/nupp/compiler/ir/facts.nupp#L157-L173)
for the fallback to any. An optional integer is one concrete example.
Inspect its present tag and payload in the replacement all the way to the
calling convention.

The sealed corecompiler IR on the mini contains 27,458 functions, 4,513,631
operations and 3,466,255 value slots. Of these slots, 1,605,398 have type
any. The operation table contains 528,914 any.of, 255,385 any.view and
68,354 call.dynamic instructions. These are static occurrences. A slot can
be a block parameter, a conversion may disappear during lowering, and a
dynamic boundary may be intentional.

The first diagnostic tool should show the source span and cause of every
dynamic conversion. Classify each one as requested in source, required by
an interface, introduced by a library ABI, introduced by a generic
representation or unexplained. Make the last category a build failure for
the compiler. Track machine bytes and executed instructions separately.

The [earlier generated-C benchmark](https://github.com/nupp-lang/nupp/blob/515ed92d3/bench/compiler-reuse/baseline.md)
measured builds of 44f2fd7ac. A private edit rechecked one of 663 modules
and took 67.63 seconds.
An unchanged retained build reused all 663 modules and took 63.76 seconds.
This is a historical example of fixed per-build cost. Rebaseline on the
current backend before quoting any speedup.

## A size budget

Treat these as engineering budgets for comparable hand-written Nupp code.
Revisit them after the first end-to-end slice and again at self-hosting.

| Responsibility | Proposed thousands of lines | Main simplification |
|---|---:|---|
| Source, parser, spans and diagnostics | 12–18 | One edition, one lossless parse |
| Resolution, typing, generics and effects | 30–45 | One typed declaration body |
| Database, revisions and project inputs | 10–16 | One dependency model across tools |
| Ownership and storage planning | 10–16 | One analysis and explicit destruction |
| IR, validation, interpretation and compile-time execution | 18–27 | One executable representation |
| Native lowering, allocation, encoders and linking | 28–40 | Two targets share the machine model |
| Runtime core and portable saves | 24–38 | Explicit claims and resumable frames |
| Total | 132–200 | About 48–66% less than the comparison scope |

A working target of 170,000 lines implies roughly 56% less source.
Track the 45,000-line core budget separately. It excludes the driver,
compile-time host, platform packaging and other work outside that core.
Count its overlapping parts once in the total. This design constraint
predicts neither delivery time nor executable size.
Report generated code, C, transitive dependencies, build time, installed
bytes and shipped runtime features alongside it. A missing debugger, FFI,
plugin path or snapshot feature does not count as simplification.

## Source to executable

```text
source revision
    tokens and lossless syntax
    declarations, imports and signatures
    checked bodies with resolved calls and explicit conversions
    effects, ownership, representation and destruction
    portable typed IR
        verifier and optional interpreter
        machine instructions, registers, native fragments
    linked executable with the runtime capabilities it uses
```

### Source and types

A revision owns source buffers and compact arrays of syntax. A syntax
reference contains a revision handle and a local index. Names, definitions,
types and spans live in separate tables. The parser writes syntax once.
Later passes read syntax and return results. A token never owns a definition
which in turn owns its token.

This would have prevented a real bootstrap mismatch. The current checker
stores a declaration location separately, while the native binding check
still expects a back pointer from the declaration token. See
[tokenarena.nupp](https://github.com/nupp-lang/nupp/blob/515ed92d3/src/nupp/compiler/syntax/tokenarena.nupp#L78-L103)
and [nativephysical.nupp](https://github.com/nupp-lang/nupp/blob/515ed92d3/src/nupp/compiler/vm/nativephysical.nupp#L736-L758).
A single definition lookup should serve both the checker and native calls.

The checker resolves overloaded calls, field identities, generic arguments,
numeric conversions, layouts and dynamic boundaries once. A temporary checked
body is a compiler data structure. Only typed IR executes or ships. The
backend must never infer what source type a value used to have.

For generics, share a body when representation and operations agree. Generate
a distinct implementation when a concrete type removes dispatch or changes
layout. Record the reason and bytes for every specialization. Refuse a
fallback which silently changes static operations into dynamic ones.

### Bounds checks and proofs

Use the typed graph for source loops and variable indexing. Follow
[Predicate refinements](language-core.md#predicate-refinements).

1. Lower every indexed read and write, including a constant index, to an
   explicit `BOUNDS` operation at the original access. Keep its source
   site, failure edge and cleanup order. Lowering never elides a check.
2. Maintain one set of facts per function in typed SSA. Track integer
   ranges, lengths and linear comparisons such as `i < #xs` at each
   program point. Learn from loop guards, branch edges, successful
   assertions and earlier checks on their success paths. At a join keep
   only what holds on every incoming path. Revisit loop back edges.
3. Invalidate a length and every fact that depends on it when an operation
   might change that length, including through aliases or a call with
   unknown effects. A fresh length read after a possible resize cannot
   reuse the old bound.
4. In a separate pass remove `BOUNDS` only with evidence for both
   `0 <= i` and `i < #xs` for this array and its current length. Record
   the operation ID and the facts that discharged it. In tests, independently
   check each removal against the original graph, including dominance,
   edge conditions and invalidation. Exercise interpreted and native code.
5. Effects and ownership query the same facts. Cache obligations by function
   revision and dependencies. Use deterministic abstract interpretation
   with a fixed work budget per function and conservative widening. Use no
   external or embedded solver. Unknown facts or exhausted work leave the
   runtime check in place. Diagnose an unmet proof only where the language
   requires one, such as a possible escaping failure in `@noraise`.
6. Start within a single function. Seed entry facts from signatures and
   carry facts between functions as
   [value contracts](../../../todo/language/value-contracts.md) says,
   which also owns the `@requires` and `@ensures` syntax.

| Acceptance case | Required result |
| --- | --- |
| Iterate from zero while `i < #xs` with stable length | No bounds check in the loop body |
| Multiply a bounded integer by a fixed factor | Drop the overflow exit only when both endpoint products fit. Reverse the range for a negative factor |
| Assert a comparison already established by the incoming facts | Omit the comparison and failure edge. Keep any failures in the operands |
| Assert the same index bound after clearing the array | Check it against the new length |
| Read `xs[0]` under `#xs > 0` after a call to a function whose body keeps every length | No bounds check. The summary is read from the callee's body and is part of the caller's key |
| Make the same read after a call that may clear an alias of `xs` | Keep the check |
| Read `xs[i]` after `assert(i >= 0 and i < #xs)` | Use both successful comparisons to discharge the check. Report a failed comparison at the assertion |
| Test `i >= 0 and i < #xs and xs[i] > 0` | Use the first two branch edges to discharge the check on the third term |
| Change the second `and` to `or` | Keep the check on the path that reaches the read without both bounds |
| Read or write at an unknown index | Keep the runtime check |
| Shrink the array between the guard and access, directly or through a possible call | Keep the check against the new length |
| Access outside the valid range | Trap at the original access after the same prior effects, with the same cleanup |

### Incrementality

A declaration has a stable key in its package. A revision has dense local
indices. A portable artifact has its own dense IDs. Keep the mappings
explicit so editing a file or changing worker count cannot change the
meaning of a saved variable.

Track facts read by each query. Split public signatures, type layouts, body
values used at compile time, ownership summaries and suspension effects.
Recompute a recursive group to a fixed point. Equality stops propagation.
A caller that inlined the changed body must be invalidated even if its
signature did not change.

Persist immutable native fragments with relocations, local constants and
source maps. In development, reuse unmodified fragments and keep stable
entry points or indirection slots where the platform permits. Produce an
ordinary AOT executable. Measure link, signing and launch costs on macOS.
A cold release can reorder, share and compact across fragments. No edit
should require global machine-code optimization by default.

A worker may discard every cache and give the same result. Share the same
database across the CLI and LSP. Bound resident results by bytes, including
type interning. A diagnostic retained by a client owns its source span or
text. Closing a document releases its last revision once active requests,
snapshots and explicitly retained results have finished with it.

Use the [cold build measurements](incremental-compiler.md#measuring-a-cold-build)
to prioritize worker scheduling, relocation, parsing and cache reuse.
Compare the same declarations and emitted bytes at one and four workers.
Keep the bootstrap interpreter and native self-build results separate.

### Ownership and execution

The programmer chooses value semantics for structs and identity for records.
The compiler chooses registers, stack, caller storage, regions or shared
claims. Borrowing is inferred. Each exit ends each outstanding claim once,
including partial construction, error, cancellation and task destruction.

Use typed owners for compiler sessions and document revisions. References
inside one region use indices. Edges across owners must be proven safe,
held by a claim or weak. Reject an ownership cycle with an actionable
diagnostic unless an allowed shared region or weak edge resolves it. Define
the dynamic store checks for erased types before admitting dynamic stores.
There is no tracing fallback and no cycle cleanup sweep.

Infer may-fail and may-suspend effects through the call graph. A caller of
an ordinary function needs no async spelling. A proven leaf should have no
suspension machinery. A function that can suspend saves the values actually
live there. Measure the cost of encoding uncommon paths with shared routines
and descriptors. Keep a direct path when it wins on a measured hot workload.

### Runtime and snapshots

Start with an allocation interface, destruction, strings, arrays, errors
and one native entry boundary. Add tasks, channels and I/O by capability.
Keep the interpreter, debugger, plugin loader and snapshot machinery
separately linkable where the program permits. Use the typed IR interpreter
for compile-time evaluation and portable plugins. Track compile-time reads
as query dependencies and enforce the host capability policy.

Treat the runtime ABI as a small versioned interface beneath the IR.
Specify value layout at each boundary, which argument is borrowed, which
claim transfers, how calls fail and how a task suspends. Give the interpreter
and both native targets the same tests. Keep C layout behind the explicit
FFI boundary. Audit native libraries and external resources individually.

A save contains logical code identities, schema versions, values and replay
inputs. A machine address, register number or process-local type ID never
crosses hosts. Test an ARM64 capture restored on x64 and the reverse.
Test a compatible patch, a required migration, a refused migration and
replay from an earlier compatible checkpoint. Check that recorded external
effects do not run twice.

## What comes across

| Part | Default | Admission test |
|---|---|---|
| Specs and conformance suite | Keep | Resolve contradictions against the adopted edition |
| Parser, checker, legacy graph and query orchestration | Replace | Port a standalone leaf only if it has no legacy state |
| Typed IR schema and binary reader | Preserve contract | Verify mapped loading, determinism and malformed input handling |
| IR implementation and interpreter | Audit | Remove dependencies on old VM library IDs and host values |
| Typed lowering | Audit by operation | Explain emitted bytes and demonstrate the new runtime ABI |
| Register allocator and target encoders | Reuse isolated kernels | Differential tests, spill bounds, relocations and large programs |
| Old optimizer | Retire with its last consumer | Port a transformation only after a measured win on the new IR |
| Native bridge and platform providers | Audit separately | No GC roots, legacy tags or VM stack assumptions across the ABI |
| Standard library, CLI and editor | Preserve public behavior | Build as clients of the new compiler and exercise real workflows |

The [current lowering](https://github.com/nupp-lang/nupp/tree/515ed92d3/src/nupp/core/lowering/own/typed)
still references VM values and core library definitions. The
[release path](https://github.com/nupp-lang/nupp/blob/515ed92d3/src/nupp/core/native/release.nupp)
still imports optimizer modules. Isolate or replace these dependencies before
deleting their providers. A directory name or an implementation's age gives
no guarantee about its independence.

## Build order

The backend milestones build pieces of steps 2 through 4.
[Milestone 9](unified-backend.md#milestone-9-compiler-modules) builds the
worker limits and x64 register encoders with their actual imports. All
four files need only their exported integer annotations migrated.
[Milestone 10](unified-backend.md#milestone-10-borrowed-calls) compiles
the [resume slot assignment](../../../../src/compiler/edit/resumeslots.nupp)
and both imports. Forward and reverse assignment share one specialization
of a generic span helper. A separate caller grows its own array and
releases it once on success and on failure. The bootstrap host still
runs the compiler and linker.

[Milestone 11](unified-backend.md#milestone-11-one-buffer-edits)
indexes signatures, slots and growth requirements. With 128 unrelated
modules, a private body edit visits one module, builds one key and
patches one fragment. Rebuilding from scratch gives identical code.
The editor still copies an array of slot references. The Darwin linker
reads two images and spends most of the elapsed time signing and
verifying the result.

[Milestone 12](unified-backend.md#milestone-12-selection-batches)
measures the edit through first launch. It also batches native selection
and avoids background tasks for simple returns and tail transfers.

[Milestones 13 through 16](unified-backend.md#milestone-13-signed-page-updates)
cover signed page updates, clean edit comparisons, editor lifetimes,
patched replay and native branch encoding. The editor verifies the old
image once and reuses the signed pages outside the edit. First launch
still dominates the measured edit to a runnable program.

### Independent bootstrap and removal gates

Run the [bootstrap census](../../../../bench/first-edit/bootstrap.nupp)
as a prerequisite to milestone 17. Count roots that compile unchanged
separately from those that need seed translation. Report empty roots,
distinct bodies, emitted bytes and whether the editor and linker entry
points compile. The [native probes](unified-backend.md#type-declarations-and-predicate-functions)
run two compiler predicates and clients of the compiler's IR rows.
The [arithmetic classifier](unified-backend.md#borrowed-string-input)
also runs natively with a borrowed UTF-8 string and an
[optional integer result](unified-backend.md#optional-integer-results).
The [integer literal parser](unified-backend.md#integer-literal-parser),
[UTF-8 scanner](unified-backend.md#utf-8-scanner) and
[static escape fixture](unified-backend.md#static-string-results)
run on both targets. The [hash-consing helpers](unified-backend.md#borrowed-records-and-wider-scalar-arguments)
exercise an aliased record update and a three-argument key. The seed
still drives compilation and linking. The [byte scans](unified-backend.md#byte-offsets-and-limits)
now handle the literal decoder's escape digits, whitespace and delimiters.
The [Unicode decoder](unified-backend.md#two-return-values) returns a
scalar or nil alongside the next byte offset. Its encoder returns up
to four packed bytes and their length. A [native caller](unified-backend.md#calling-a-two-result-helper)
now unpacks that pair and appends the bytes to a
[local byte array](unified-backend.md#local-byte-arrays).

- [ ] **16. Migrate the complete compiler.** The resolver now handles
  imported layouts and aliases, [optional callbacks and result packs](unified-backend.md#type-declarations-and-predicate-functions),
  string literal unions, flat integer struct
  arguments on leaf functions, exact integer expressions, UTF-8 string
  constants and [constant map lookups](unified-backend.md#constant-map-lookups)
  in the bitwise classifier. The integer parser exercises early returns,
  borrowed byte spans and checked multiplication. For a fixed factor
  the bounds pass checks both endpoint products. If they fit, ARM64
  needs only the low product and x64 can ignore the overflow flag.
  The [test checker](../../../../tests/compiler/ir/boundscheck.nupp)
  uses division to check all four endpoint pairs independently.
  With two products on inputs from −7 to 7, optimization reduced
  [the guarded calculation](../../../../tests/compiler/ir/sourceloops.nupp)
  from 136 to 84 bytes on ARM64 and from 109 to 77 on x64, measured
  without the two test assertions. For an unknown range the signed
  probes accepted `4611686018427387904 * -2` and reported overflow
  at the original operator for `4611686018427387905 * -2`.

  The simple escape lookup
  returns an optional static string. The diagnostic dictionary uses
  [nil tests on lookup calls](unified-backend.md#testing-a-lookup-result-for-nil)
  to share one lookup across full names and module names. The caller
  can also test an optional integer returned from a string lookup.
  The [name classifier](unified-backend.md#borrowing-a-computed-string-in-a-predicate)
  now passes a full name and its computed prefix to that predicate.
  The compiler [joins names with constant text](unified-backend.md#joining-a-name-with-constant-text)
  to represent lengths and values saved at function entry. The
  [diagnostic helpers](unified-backend.md#joining-two-borrowed-strings)
  join two independent strings. A reader can pass its input and
  earlier results in either position. The
  [full diagnostic](unified-backend.md#returning-a-diagnostic-after-an-optional-lookup)
  tests the optional hint, retries with the prefix only on a miss
  and returns the selected message. The method diagnostic can return nil.
  Synchronous helpers can grow a caller's packed byte array. The
  escape decoder consumes paired optional codes and offsets from
  both hex and Unicode readers.
  Nested integer expressions preserve checked evaluation order.
  The [guard tests](../../../../tests/compiler/ir/logicalguards.nupp)
  exercise short-circuit `and` and `or` in `if`, `elseif` and `while`.
  Each comparison runs on its own branch. A false term skips the rest
  of its `and` group. A successful group skips all later alternatives.
  The ordinary bounds pass reads those edges. The current limit is 32
  terms. Grouped logical expressions, calls and optional narrowing in
  compound guards remain open.
  [Assertions](../../../../tests/compiler/ir/assertionchains.nupp)
  accept chains of signed comparisons. For `assert(a or b and c)`,
  success of `a` skips both remaining comparisons. Otherwise `b` and
  `c` must pass in that order. A false assertion reports the call site.
  The [bounds pass](../../../../src/compiler/edit/bounds.nupp)
  tests each integer assertion before adding its success facts.
  The typed operation stays available for byte narrowing. The evaluator
  and native selector skip the proved comparison. A failing operand
  still runs and reports its own source location. The [independent checker](../../../../tests/compiler/ir/boundscheck.nupp)
  reconstructs the incoming ranges and current length identities.
  The four comparisons in the branch example in
  [the assertion tests](../../../../tests/compiler/ir/assertionchains.nupp)
  all discharge. On the M5 Pro, turning optimization on reduced that
  function from 120 to 44 bytes on ARM64 and from 107 to 42 on x64.
  Signed runs checked the minimum integer, zero and the maximum integer
  on both targets. The x64 run used Rosetta.
  A literal
  [assertion message](../../../todo/language/error-handling.md)
  lives in the revision's diagnostic data, keyed by the call's byte
  offset within its function. Relocating the function changes the
  source coordinates without rewriting its machine code. Computed
  messages and assertions on correlated result pairs remain open.
  The UTF-8 validator can read a packed array as a borrowed span.
  A [decoder](unified-backend.md#decoding-into-a-byte-array) can
  grow a separate destination without invalidating input bounds.
  The [offset reader](unified-backend.md#calling-an-offset-reader)
  supports whitespace skips and decimal byte escapes. The lexer uses
  the [quoted literal scanner](unified-backend.md#scanning-a-quoted-literal)
  for escaped literals. Its 15-function dependency closure compiles
  on both targets after the capture harness translates byte storage.
  The [lexer](unified-backend.md#lexer-offsets-and-larger-functions)
  scans token boundaries and maps invalid UTF-8 back to the source
  on both targets. The [literal decoder](unified-backend.md#forwarding-decoded-literals)
  returns validated bytes and the next source offset, or nil and
  the first error offset. Keep bytes distinct from strings. Publish
  a typed string after validation succeeds. Compile the token record,
  hash-consing index and binary writer. The [bucket selector and
  collision loop](unified-backend.md#hash-consing-collision-checks)
  compile from the production functions. A [five-input caller](unified-backend.md#borrowed-records-and-hash-bucket-calls)
  can compute the key and debit a shared budget through a child record.
  A bucket helper can mutate a borrowed array and return two integers.
  [Integer maps](unified-backend.md#integer-map-storage) support
  insertion, updates and guarded lookups on local and borrowed maps.
  A [map field](../../../../tests/compiler/ir/mapfields.nupp) accepts
  a key directly. A lookup can return early on a hit, including zero.
  [Iteration](unified-backend.md#iterating-integer-maps) visits those
  maps in insertion order and reads each value at its turn.
  [Map predicates](unified-backend.md#boolean-results-from-map-loops)
  carry a boolean through the loop. Capture specializes the seed's
  empty and singleton checks to integer keys and values. The compiler
  still needs to instantiate generic maps at their call sites.
  The [index](unified-backend.md#compiling-the-hash-consing-index)
  uses an integer map of bucket heads and a flat array of entries.
  Lookup, insertion, exact comparison and budget exhaustion compile
  together. The [budget constructor](unified-backend.md#owned-record-results)
  returns an owned record. A caller can change its fields and lend
  the same record to multiple helpers. The [index constructor](unified-backend.md#constructing-the-sharing-index)
  owns its map and array and borrows the budget. The sharing API
  distinguishes a missing result from a valid zero ID. Compile the
  callers that abandon an optimization on exhaustion. A [local budget](unified-backend.md#caller-storage-for-a-local-budget)
  now occupies one word in its caller. A verified constructor must
  store its input unchanged. The caller can lend the word to synchronous
  helpers. A budget captured by a managed record still uses the heap.
  [Borrowed records](unified-backend.md#larger-graphs-and-borrowed-records)
  support integer and boolean fields through inline structs and one
  nonoptional record reference. A [word-array field](../../../../tests/compiler/ir/fieldindexes.nupp)
  supports length, indexing, assignment, push and clear. A local can
  borrow the same descriptor. The binary writer can pass two array
  descriptors to a helper. Its [field encoders](unified-backend.md#publishing-binary-fields)
  now return bytes directly from local buffers. The writer still needs
  the digest boundary. [Padding](unified-backend.md#padding-binary-output)
  the digest stub exercises byte span publication. The
  [array runtime](unified-backend.md#building-the-array-runtime-prefix)
  emits both push widths and the release routine in one owned buffer.
  The [source location reader](unified-backend.md#returning-source-locations)
  returns a two-field struct. [Owned arrays](unified-backend.md#owned-array-results)
  can cross synchronous calls. The field encoder, three set constructors,
  three set predicates and the budgeted bucket update compile with the
  adopted array syntax. Both [immediate encoders](unified-backend.md#emitting-a-load-for-the-next-image)
  now publish a register load from two integer inputs. A second signed
  image executes that instruction sequence. The
  [stack and task frame encoders](unified-backend.md#returning-instruction-bytes)
  return the memory encoder's immutable bytes directly.
  The five [branch writers](unified-backend.md#milestone-16-compile-the-branch-encoders)
  publish complete instructions. The next executable uses their bytes
  to transfer control to the displacement encoder. The [x64 layout
  pass](unified-backend.md#choosing-short-x64-branches) settles local
  branch widths before emission. The [cached transfer reader](unified-backend.md#cached-branch-and-call-rows)
  validates branch slots and name ranges on both targets. The
  [runtime symbol lookup](unified-backend.md#resolving-runtime-symbols)
  binds named string keys to reserved ordinals. The seed still drives
  relocation and links both images. The [SSA set operations](unified-backend.md#sharing-unchanged-sets)
  reuse a borrowed input or transfer a new array. Keep the distinction
  when adding internal callers that retain a possibly borrowed result.
  [Byte publication](unified-backend.md#publishing-immutable-bytes)
  copies packed input into independent storage. The census includes the
  seed-only byte packer in the original dependencies. The [keyword check](unified-backend.md#keyword-decisions-and-token-ranges)
  compiles unchanged on both targets. The
  [digest entry](unified-backend.md#hashing-binary-input) uses the
  Darwin provider for a whole byte span. The native
  [load command reader](unified-backend.md#locating-the-signing-directory)
  locates the signing directory and validates the development layout
  for both page sizes. The UTF-8 reader borrows the snapshot.
  [Zero-based iteration](unified-backend.md#zero-based-iteration)
  covers integer ranges and index and element pairs from word arrays.
  Add general argument and result types, managed fields, calls with
  struct values, function values, optional narrowing and operations on
  strings, bytes and maps. Extend
  exact constants to the remaining numeric operators and types.
  The [byte scanners](unified-backend.md#scanning-names-and-numbers-without-patterns)
  replace pattern searches and substitutions under `src/compiler/edit`.
  The [name and path checks](unified-backend.md#boolean-results-from-byte-spans)
  return booleans from a single borrowed byte span.
  The [name extractors](unified-backend.md#checked-string-slices)
  borrow UTF-8 input and return owned text. Empty text and a missing
  name remain distinct. The parser shares a [token arena](incremental-compiler.md#revision-owned-tokens)
  across speculative reads. The
  [arena constructor](unified-backend.md#constructing-a-token-arena)
  copies the source and initializes the token columns, name pool and
  empty collections in one allocation. The [line-break query](unified-backend.md#passing-record-strings-to-span-readers)
  borrows the arena's text for the gap between two tokens, including
  any comments. The [token scanner](unified-backend.md#scanning-a-token-with-three-integer-results)
  borrows the text and a mutable byte buffer, then returns the kind
  and both byte offsets. [Lazy lookahead](unified-backend.md#advancing-the-parser-through-token-rows)
  appends rows and interns names directly from source byte ranges.
  It [interns decoded literals](unified-backend.md#interning-decoded-literals)
  from the scratch buffer before scanning another quote. The seed
  still saves new names and returns the mixed result to the cursor.
  Unchanged modules retain their token ranges and name IDs. Scalar infix expressions store their source lengths
  or generated terms in [postorder rows](unified-backend.md#postorder-syntax-storage)
  with sparse bindings for resolved operands. The constructor, append,
  truncate and both field readers compile together on both targets
  after the seed migration.
  An all-array constructor reserves the complete payload once and
  transfers its descriptors directly to the caller.
  A [parser client](../../../../tests/compiler/ir/recordprocedures.nupp)
  now constructs, fills and truncates the tree through synchronous
  calls. The [name dictionary](../../../../src/compiler/edit/textmap.nupp)
  interns exact keys in a packed insertion log. The
  [token columns](../../../../src/compiler/edit/tokenrows.nupp)
  share the same terminal row across repeated lookahead. The
  [native scanner](../../../../src/compiler/edit/sourcetokens.nupp)
  reads a source snapshot and writes token kinds, byte ranges,
  interned name IDs and shared, decoded literals. It borrows each
  identifier directly from the snapshot during lookup. Both scanners
  use [byte tests generated from ABNF](unified-backend.md#generating-the-byte-scanner).
  Only quoted tokens need a scratch buffer for decoding. The
  [column builder](unified-backend.md#importing-packed-tokens)
  compiles for both targets. It tells the seed which rows need text.
  The parser can reuse the resulting arena for the next edit.
  The [import scanner](unified-backend.md#import-headers) now compiles
  for both targets. Discovery and parsing use its token roles and ranges.
  The cursor and declaration parser still run on the seed. Compile
  them natively and keep the snapshot available for diagnostics.
  The [parser client census](unified-backend.md#parser-client-census)
  on `563ea7f4d` accepted 62 of 125 roots reachable from the editor and
  linker after translation. Seven emitted no code. One root compiled
  unchanged. Both entry points still needed the seed.
  Single-buffer edits now reuse token rows across the changed region
  when both byte content and token boundaries match. The
  [name client](unified-backend.md#consuming-owned-text-and-bytes)
  passes an owned token slice to the native dictionary.
  [Function rows](incremental-compiler.md#reusing-function-bodies)
  now track token intervals and signature boundaries. Edits can share
  unchanged syntax and bindings without retaining the old source.
  When a body edit moves later declarations, the parser and binder
  reuse their structure and shift the byte positions. The
  [position loop](../../../../src/compiler/edit/positionrows.nupp)
  compiles for both targets. Move the remaining position fields out
  of individual syntax objects and into per-declaration columns.
  Final statements now keep branch edges and operator positions in
  [columns](../../../../src/compiler/edit/statementrows.nupp) shared by
  both lowering paths. [Structured regions](unified-backend.md#structured-regions)
  keep their action boundaries in separate columns. A caller can index
  and grow a returned record’s word arrays directly. Move the remaining
  operands, action payloads and declaration data to columns.
  The parser now builds an [index operand](../../../../src/compiler/edit/tokenvalue.nupp)
  with text and a byte position. Its [native constructor](unified-backend.md#returning-text-in-a-record)
  copies the text and returns one owned allocation. A caller can lend
  the record to a reader and release it on either exit. Extend this to
  optional decoded literals and the expression ranges in a full token.
  Move remaining one-based storage and substring operations to the
  adopted collection and text APIs. Finish file access, hash calls on
  byte ranges and signing in the replacement runtime.
- [ ] **17. Prove independence before changing defaults.** Build the
  compiler driver, editor and linker from the intended sources. Use the
  pinned release only for the first build. Compare the next two native
  generations on each target and reproduce a clean build from a verified
  published seed. Exercise compiler clients with the candidate, including
  the public compiler library and editor.
- [ ] **18. Remove the old path with its last users.** Move remaining
  consumers and verify conformance, projects, plugins, FFI, release
  artifacts and snapshot commitments. Confirm no live import into the
  retired implementation and retain the last working release for rollback.

Switch the default compiler after step 6 proves an independent bootstrap.
Delete the old path at step 7 once its remaining consumers have moved.
Neither decision depends on reproducing retired syntax.

1. **Freeze the product.** Tag a working seed and reproducible release.
   Write the edition feature matrix and the runtime ABI. Inventory every
   shipped target and tool. Pair each capability with a test and a deletion
   condition for its legacy implementation. Limit old compiler changes to
   blockers for the new bootstrap. Add tests to the replacement.
2. **Build an executable path.** Compile imports, integer arithmetic, structs,
   records, mutation, failure and one generic collection from source to
   verified IR to native code. Exercise both targets. Include a negative
   ownership example and an error after partial construction. Use a
   complete module written or migrated to the adopted edition and its real
   dependency closure. Count a reduced fixture separately.
3. **Prove edits.** Implement the private edit, a type layout change, a
   body edit that changes suspension, a compile-time dependency change
   and a cancelled editor request. Verify clean and incremental results.
   Demonstrate a cold start from a second process with an empty memory
   cache. Reject a design that still traverses every function to relink.
4. **Prove the runtime.** Run a long-lived editor through edit, undo,
   cancellation, close and reopen. Exercise FFI, a suspended task and
   cross-target patched replay. Verify destruction counts, weak references
   and retained bytes after the last user of each revision is gone.
5. **Migrate the compiler itself.** Build new code in the common source
   subset accepted by the frozen seed until a new seed can build more.
   If the seed lacks a construct, isolate its bootstrap spelling. No old
   compiler module enters the new runtime to make a test pass.
6. **Prove independence.** The old seed builds stage one. Stage one builds
   stage two. Stage two builds stage three. Compare stages two and three
   byte for byte on each target with deterministic settings. Rebuild from
   a clean checkout using only the newly published and verified native seed.
7. **Delete the old path.** Require conformance, real project builds, editor
   parity, snapshots, plugin execution, FFI and correctness checks. Remove the old VM graph, bytecode reader and writer, collector,
   obsolete tooling paths and transitional adapters together with their
   last consumers. Keep the last old release available for rollback. Honor
   explicit old-format commitments with a separate migration tool.

## Measurement gates

Measure from the first slice. Timing targets guide tuning. Correctness,
structural sharing, typed boundaries and demonstrated incremental reuse
are requirements for the architecture.
Publish the hardware, revision, seed, worker count and cache state per run.
Give cold and warm builds separate distributions. Run one and four workers.

| Workload | Initial gate |
|---|---|
| Static arithmetic and member access | Zero unexplained boxing, dynamic dispatch or suspension |
| Private body edit with stable summaries | One rechecked body and one regenerated fragment unless a recorded dependency requires more |
| Warm private edit to runnable program | Aim for 500 ms at p95 including linking and launch |
| Warm editor diagnostics for a local edit | Under 100 ms at p95 on the agreed fixture |
| Unchanged build | Zero checks or regenerated functions, report launch and file validation separately |
| Editor retention | Under 3% private growth over edits 200–300, visible release on close, stable repeated cycles |
| Native size | 30 MB stretch goal for the stripped compiler, with symbols, libraries and tools reported separately |
| Correctness | No unexplained required behavior differences or snapshots that silently restore incompatible state |

Hold the architecture review after step three. Publish a trace from the edit
to the runnable output, types at every conversion, generated instructions
for representative functions and a byte breakdown. If an unchanged leaf
still has a generic call or a simple edit still visits the whole program,
fix that mechanism before multiplying the implementation.

## MBP work order

Keep the following changes independent within one integration branch.

| Work | First deliverable | Check |
|---|---|---|
| Source and types | Small source file to typed IR | No legacy imports, accurate diagnostics and no unexplained erasure |
| Incremental database | Declaration keys and stored rows | Cold, no-op, body edit, signature edit, undo and reopen |
| Native code | Shared decision tails to ARM64 and x64 fragments | Differential execution, byte accounting and bounded search |
| Runtime | Owned values, destruction and failure ABI | No tracing and exactly one end for each claim on every exit |

Use the same hand-authored IR fixtures before the producer is ready.
Integrate one end-to-end change before adding language features. Run
all sessions on the MBP. Respect the existing heavy-job lock and keep
the combined worker count at four on the shared machine. Keep builds
sequential when measuring. Publish exact revisions,
commands, machine details, cache state and confidence intervals.

## Handoff evidence

The previous ARM64 feasibility study ran on the mini. It used a standalone
C++ pass over emitted assembly, outside the new compiler. A small unit
fixture went from 1,383,112 to 1,202,152 bytes with local symbols stripped.
All 45 result, error and ownership comparisons matched. The fixture includes
repeated functions. Its 13.1% reduction does not predict compiler size or
speed.

The full compiler produced sealed IR and four assembly partitions. Runtime
generation hit a stale token identity check, then a 16,384-name ARM64
limit with a different bootstrap. The experimental helper rebuild was
stopped at handoff. Full executable size, end-to-end cost of sharing and
compiler speed remain unmeasured. The old compiler native self-build is
frozen. Reuse the measurements and ideas, leave the temporary patches
out of the new code and benchmark the new backend on the MBP.
