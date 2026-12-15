---
category: Compiler
projected: true
---

# Partial-evaluation compiler

## Design

Nupp's semantics are written once, as a definitional interpreter in Nupp,
and every way of running code is derived from it by online partial
evaluation. What differs between the compiler, the JIT, compile-time
evaluation and the interpreter's own handlers is only which inputs are known
when the evaluator runs.

| Known when the evaluator runs | Result | Replaces |
| --- | --- | --- |
| Everything | The value: interpretation | `comptime/` evaluation, const specialization |
| The program, at build time | A graph of each function: the compiler | The hand-written lowering in `vm/`, starting with `functiongraph` |
| Only the opcode | One graph per handler: the interpreter | Hand-maintained handler semantics |
| The handlers and a function's bytecode | A native graph of the function: compiled code, ahead of time or at run time | Generated C, copy-and-patch stitching and a hand-written guest lowering |
| The same, a profile and the loaded plugins | Native graphs that speculate on call targets and hot paths, with exits: the JIT | Separate metamethod, shape and OSR tiers |

The first three rows evaluate the core form and need source. The last two
evaluate graphs and need none: they are the [graph stage](#graph-stage).

The interpreter row specializes a bytecode step function, not core syntax.
`step(opcode, frame, pc)` is written in Nupp against the handler ABI: it
decodes the instruction's operands, updates the frame window, applies the
shared semantics rule for the operation, advances the pc and dispatches.
Each opcode's handler is that function evaluated with the opcode known and
everything else unknown. The semantics rules are shared between it and the
core-form evaluator, so an operation means the same thing in both.

The output is always the shared [semantic graph](#the-semantic-graph).
Below it there is one route to machine code: graph passes, then the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design), for code built
ahead of time and code built while a program runs. Generated C is retired
once that backend builds the runtime (`owned-runtime`).

### Performance goals

- **Ahead-of-time Nupp matches `clang -O2`.** Code built ahead of time is no
  slower than `clang -O2` on the same algorithm written in C. The owned
  backend's [parity goal](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#design)
  holds its share: on the same graph, its code is no slower than clang's.
- **JIT-compiled Nupp is as fast as the best production JITs, or faster.**
  That holds against the leading JITs for statically typed managed languages
  and for dynamic languages alike, and JIT-compiled Nupp approaches
  optimized C.
- **Lua that arrives at run time is not a performance goal.** It runs
  correctly in the interpreter and is never compiled (D16).

### What the JIT speculates on

Nupp is an open world: a running program loads plugins, which declare a
typed ABI ([runtime contracts 3.1a](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)).
The JIT speculates on what typed code does, not on what type its values
have (D15).

- **Typed Nupp.** The checker's types are facts, so typed code needs no
  tag or metamethod guards. The JIT speculates on call targets, hot
  paths and inlining, as profiles show them, behind guards whose failure
  exits to the interpreter. An interface site's guard on an observed shape
  is one of these call-target guards (D15). A typed plugin's code tiers up the same way.
- **Loading code invalidates.** A compiled function records the call
  targets it assumed or inlined. Loading code that replaces or adds a
  target at one of them, a hot reload or a plugin, invalidates the
  function, and frames running it leave through its exits. A plugin image
  takes the same path as a hot reload.
- **`any` is an opaque boundary.** Values typed `any`, and plain Lua known
  at build time, compile like the rest of the program, but on their generic
  paths: neither the JIT nor the compiler speculates on their tags, shapes
  or metamethods.
- **Lua loaded at run time is interpreted.** Chunks from `load`,
  `loadstring`, `loadfile`, `dofile` and Lua plugins run in the
  interpreter, never request compilation and never tier up.

### Prior evidence

The spike on branch `spike-partial-evaluation` (head `bda878af7`,
`src/nupp/compiler/pespike/`) runs a 700-line evaluator over checked Nupp:
`int64` and boolean values, locals, `if`/`elseif`, `while`, `and`/`or`/`not`,
calls and recursion. For twelve functions it lowers each one twice, through
`functiongraph` with the native leaf profile and through the evaluator, and
both outputs pass `graph.verify` and agree with interpretation.

- Graphs are the same size as `functiongraph`'s or smaller, with the same
  number of instructions run or fewer. `mul` is the same instructions and
  block structure.
- A bytecode interpreter written in Nupp, specialized on a known program,
  becomes five straight-line instructions: 24 executed against the lowered
  loop's 295. That is the first Futamura projection on real source.
- The differential check against interpretation caught two miscompiles
  within seconds.
- Unrolling every loop with a known bound was the wrong default twice. It
  doubled `run`'s code to halve its instructions run, and grew
  `countIn(10, ?, ?)` sevenfold for no gain.

The spike's code does not grow into this design. It mixes semantics, graph
construction and policy in one walker, copies environments at every branch,
inlines through prefixed hidden variables, and rolls back speculative
emission. The architecture below replaces each of those.

Three parts of the spike carry over. Its differential harness,
`compare.nupp`, lowers checked source through both `functiongraph` and the
evaluator, verifies both graphs, runs them and compares them with
interpretation: it is the migration gate below, already working. Its two
fixtures and their recorded sizes and instruction counts are the starting
corpus and baseline for the scalar semantics. Its evaluation rules are
correct and the new layers reproduce them: compute when every input is
known and emit otherwise; inline, but emit a residual call to the generic
version on recursion with unknown arguments; and read function parameters
directly rather than threading them through block parameters.

### Architecture

Five layers. Each knows nothing about the ones beside it.

1. **Core form.** The front end desugars checked syntax once into a small
   typed core: `elseif`, `and`/`or`, compound assignment, numeric and generic
   `for`, and method calls are expressed in fewer constructs. Variables are
   numbered by their checker definitions; types, effects and constraint
   obligations ride along as facts. The core form is input, not an IR: no
   pass transforms it and no decision is recorded in it (D2).
2. **Semantics.** One rule per core construct, written as an interpreter
   would be. A rule computes when its inputs are known and otherwise asks the
   builder to emit. Rules contain no blocks, parameters or policy. This layer
   is the language's definition, and the other layers exist to keep it short.
3. **Builder.** Owns graph construction: on-demand SSA in the style of Braun
   et al., *Simple and Efficient Construction of SSA Form*, with block
   sealing, so a block gets parameters only for values that are read; closed
   blocks; value kinds; source positions; inlined frame records; and the
   structured region identities the [semantic graph](#the-semantic-graph)
   shares with its consumers. It knows nothing about Nupp's semantics.
4. **Policy.** Decides unrolling, inlining, specialization and
   generalization within deterministic code and work budgets, with one
   profile each for build-time compilation, the JIT and compile-time
   evaluation. The same inputs make the same decisions on every host, so
   `nupp fixpoint` stays byte-identical.
5. **Specialization cache.** Keyed by function, the pattern of known
   arguments, and the body and dependency identities that
   [shared incremental compilation](shared-incremental-compiler.md#design)
   uses. Known values in a key compare by representation, not by `==`: the
   value's kind and exact bits, so `+0.0` and `-0.0` are different keys and
   integers and floats never share one. Tables and other references key by
   identity. The cache gives polyvariance, makes termination structural, and
   makes repeated compile-time work cheap. Its retained entries and bytes
   are bounded; past the bound it evicts or falls back to the generic
   version. Compile-time results are not reusable merely because a process
   stays alive.

### The semantic graph

The graph is the one semantic IR. The evaluator builds it from the core
form, the [graph stage](#graph-stage) specializes native graphs from it, and
the owned backend lowers them, for ahead-of-time builds and for the JIT. The
graph owns effects, lifetimes, source identity and recovery. Its structured
regions, with their short-circuit joins, terminal arms, and loop entry, test
and continue identities, are shared by every graph consumer.

Untrusted images and loaded programs cross a validation boundary: graph
references, version and bounds are validated before publication. New trusted
graph operations get behavioral coverage. The pinned image decoder and its
recorded format guarantees stay.

### Graph stage

The evaluator's input is the core form, which exists only beside source. A
loaded program has its persisted graph, its catalog and the bytecode derived
from them. The graph stage is partial evaluation whose input is a native
graph, so it runs wherever a graph is: at build time, at load time and in a
running program.

- **Subject.** A native graph. For a guest function it is the handler graph
  of each of its instructions, in bytecode order. The handler graphs are the
  interpreter row's output, so guest semantics are not restated: a compiled
  function is the interpreter's own handlers with the instruction known.
- **Rules.** One per native operation, a small closed set. A rule computes
  when its inputs are known and otherwise emits, through the same builder
  and under the same policy and cache as the core-form evaluator.
- **What is known.** Every instruction read (`ProgramLoad`) is, once the
  instruction is. Operand decoding folds, a dispatch to a pc inside the
  function becomes a jump, and a register read or write at a known slot of
  the frame window becomes a read or write of an SSA variable. The window is
  written back only at a safepoint, an exit and a call that reads the frame.
- **Facts.** A value is known, unknown, or unknown with a known fact: its
  tag, its shape or its callee. A fact comes from an operation that
  establishes it, from a fact the bytecode verifier re-derives, which is how
  the checker's types arrive, or from a guard. A profile only chooses which
  guards to emit (D5): call-target and branch guards in typed code, never a
  guess at a value's tag, or at its shape outside an interface site's call
  target (D15).
- **Output.** A native graph with a safepoint at every point the interpreter
  would charge and an exit map at every guard, lowered by the owned backend.

Runtime code goes through the same stage. A runtime function's native graph
is specialized, with its small callees inlined, before the backend sees it,
which is the inlining and folding a C compiler supplied.

### Graph-stage evidence

A prototype (`nupp.compiler.pe.graphstage`, 2026-12-11) composes a run of
bytecode into one handler-ABI native graph. It evaluates each instruction's
derived handler graph with the instruction known, and:

- turns a dispatch to a pc inside the run into a jump;
- inlines the leaf graphs of the runtime helpers a handler calls
  (`guestarith`, `coreintegers`), so that an operation the instruction fixes
  folds through them;
- promotes the value window's slots to SSA values, written back before a
  call and before an exit;
- speculates: a branch edge that leads only to code that calls the runtime
  or fails, taken before the instruction has had an effect, becomes an exit
  that has the interpreter run the instruction;
- merges straight-line blocks, numbers values within a block, threads a
  branch whose condition an edge decides, and drops loads nothing reads.

No rule names a guest opcode. It has no recovery records beyond the
written-back window, and takes "calls the runtime" and `options.integers`
as its only profiles. `graphstage.emit` lowers the graph through the owned
backend unchanged, straight to machine code: a dispatch goes through the
context's table, and a call of a runtime function is bound by name where
`graphstage.place` puts the code. `pegraphemittest` pins that entry, and
`pegraphstagetest` holds its code to the interpreter's derived handlers on
generated programs. Only tests and the background compile service
(`nupp.compiler.pe.background`) call it: nothing yet publishes its code
into a running program.

#### Against clang

Nanoseconds per iteration, owned backend and `clang -O2` in the same run,
Apple M5 Pro. "clang" is the same composed graph through
`cemit.handlergraph`; `clang-comparison` moves that C rendering out of
`compiler/cemit/` into a test tool, so the comparison stays when
`delete-cemit` lands. The first three loops and `cells` move, negate and
branch on window slots; `sum` and `sums` are integer `Add`, `Lt` and `JmpIf`;
`wsum` sums an array of 64-bit words and is timed per word. "Speculating"
is `options.integers`, which takes an operand's integer test to pass and
leaves to the interpreter where it does not.

| loop | owned backend | clang -O2 | owned / clang |
| --- | --- | --- | --- |
| toggle | 0.43 | 0.42 | 1.02 |
| moves | 0.25 | 0.44 | 0.57 |
| branchy | 0.22 | 0.40 | 0.55 |
| sum | 2.87 | 2.33 | 1.23 |
| sum, speculating | 0.69 | 0.97 | 0.71 |
| sums | 5.30 | 3.94 | 1.35 |
| sums, speculating | 1.28 | 1.55 | 0.83 |
| cells | 0.53 | 0.47 | 1.13 |
| wsum, per word | 0.056 | 0.056 | 1.00 |

The owned backend is ahead of clang on `moves`, `branchy` and both
speculating arithmetic loops, level on `toggle` and `wsum`, and behind on
`cells` and on `sum` and `sums` without speculation. Each loop where it is
behind is a defect against the parity goal, to be recorded with its cause.

#### First run

The prototype's first run, on 2026-12-11, before the work listed under
[Steps](#steps). Nanoseconds per iteration, 10,000,000 iterations, median
of 5. The interpreter is the handlers as generated C under `clang -O2`,
with the arithmetic helpers inlined for `sum` and `sums`. These numbers
compare with each other and not with the table above, which a later
backend and a later harness produced.

| loop | bytecodes | interpreter | stitched | graph stage | speculating on calls | the same, clang | interpreter / speculating |
| --- | --- | --- | --- | --- | --- | --- | --- |
| toggle | 3 | 3.30 | 4.21 | 2.09 | 2.05 | 0.89 | 1.61 |
| moves | 8 | 4.53 | 4.39 | 1.12 | 1.10 | 0.70 | 4.10 |
| branchy | 5 | 2.62 | 2.89 | 1.13 | 1.15 | 0.70 | 2.28 |
| sum | 3 | 3.01 | 5.63 | 3.75 | 3.04 | 2.29 | 0.99 |
| sums | 5 | 6.11 | 10.87 | 7.15 | 5.41 | 3.90 | 1.13 |
| cells | 4 | 2.60 | 3.35 | 2.66 | 2.66 | 0.93 | 0.98 |

In that run the graph-stage code beat the stitched code on every loop, by
1.2 to 3.4 times, and under clang the composed graph beat the interpreter
on every loop. Under the owned backend it lost on arithmetic, where it was
1.9 to 2 times slower than clang on the same graph. The steps below closed
that gap.

#### Steps

In the order they landed. Each step's numbers are its own run against the
run before it, so they show what the step was worth and are not the
current speeds.

- **Across blocks.** A branch an earlier branch decided becomes a jump
  (`decide`), a block that only branches on a value its paths carried is
  copied per path (`split`), and a small loop's first iteration is copied
  before it (`peel`). These took `sum` from 0.80 to 0.99 of the
  interpreter's speed and `sums` from 0.86 to 1.13. Peeling the arithmetic
  loops doubled their code for no gain, so it is bounded by size.
- **Compiling on a worker.** A compile is data in and data out, so a worker
  runs it (`nupp.compiler.pe.backgroundservice`): one long-lived worker is
  sent the handler graphs once and then a kilobyte per request. Its code is
  word for word what the asking task would have compiled, and sending a
  request holds that task under a tenth of a millisecond, in place of 24 to
  480 ms.
- **More than one entry.** A function is entered at more than its first
  instruction, and has one graph for each entry, holding what that entry
  reaches (`compose`'s `entry`): every generated program entered a third
  and two thirds of the way in agrees with the interpreter entered there.
  Entry at a pc with no graph is the interpreter's.
- **Effect summaries.** A runtime function a handler calls has an effect
  summary made from its own graph (`graphstage.summarize`): one with no
  store and no call of its own only reads, and a call of it leaves promoted
  slots where they are. Nine of the 21 functions these handlers call only
  read. A call still marks a path kept out of line whatever it writes, so
  summaries do not change which edges speculation leaves by.
- **Preserved registers.** The owned backend's internal convention
  preserves x24 to x28: a function saves the ones it uses on entry and
  loads them again before it leaves, and a value live across a call in a
  loop is given one, the loop's own values first. A handler is exempt: its
  chain is entered from outside Nupp code and left by dispatch. That took
  the `cells` loop, which called the runtime each iteration, from 2.56 to
  1.70 ns.
- **Exits through the dispatch table.** A speculation's exit always goes
  through the dispatch table: linked as a branch to the code of its
  instruction, an exit at the code's own entry came straight back. With the
  test harness's cell a real one, the check that a value is a cell is
  inlined into `GetCell`, and the `cells` loop ran at 1.15 ns with no call
  left in it.
- **Integer speculation.** `options.integers` marks the float and
  metatable paths cold, which call nothing, so nothing else did. It stands
  in for the checker's integer types. `sum` went from 3.04 to 2.09 ns and `sums` from
  5.55 to 4.28. With the way an object takes cold as well, and a `bits`
  pass that decides a comparison for equality that the bits known of its
  operands settle (a value tagged as an integer is never nil), `sum` ran at
  1.70 ns and `sums` at 3.38.
- **A pass manager.** The graph stage's optimizations run under
  `nupp.compiler.pe.graphpasses`: a pass is a named function that answers
  how many changes it made, a pipeline is stages of pass names run to a
  fixed point, a budget bounds rounds and work, and the report gives each
  pass's runs, changes and time. `quick` promotes the window and tidies;
  `full` adds numbering and threading. Tests hold every pass to leaving a
  closed graph, and run a cheaper pipeline, a spent budget and a disabled
  pass against the interpreter. On `sums` the full pipeline was 42 thousand
  instruction visits and about 110 ms, half of it one pass (`parameters`).
- **Vectors.** A `vectorize` pass (`nupp.compiler.pe.vectorize`) rewrites a
  loop that sums an array of integers into a vector loop and a scalar
  remainder, and the owned backend selects the vector operations on ARM64.
  That is `wsum` in the table above.

#### What it shows

- The graph is right, and the owned backend can match an optimizing C
  compiler on it. The first run's disassembly of `sum` named the backend's
  part of the gap (a comparison made a value and tested again in place of a
  fused compare and branch, a constant built at each use, a known slot
  index not folded into the address) and the graph's part, which is what
  crosses blocks (a tag test on a slot the loop never writes was not
  hoisted, and repeated in later blocks). Selecting a compare with its
  select or branch and a mask test in place came first; the table above is
  where the rest has reached.
- An arithmetic handler does its work in a call (`guestarith.arithmetic`),
  so nothing improves until the helper's graph is inlined. With it inlined
  and the operation known, an `Add` keeps the integer and float paths and
  drops modulo.
- Speculating on calls alone removes every runtime call from an `Add` (20
  exits become 6) and nearly halves the code without changing its speed.
  What remains is tag tests on values of unknown type, and a type fact is
  what removes them: integer speculation, which stands in for the checker's
  integer types, is worth 4 times on `sum` and `sums` in the table above.
- Promotion is most of the gain where a loop moves values. It was a loss on
  `cells` while a call wrote the window back every iteration, which effect
  summaries and inlining the cell check removed.
- Carrying a known value across a block parameter mattered: without it no
  slot index was known past a block boundary and promotion did not apply.
- Compiling cost 8 to 11 ms for the small loops and 190 to 440 ms for the
  arithmetic ones in the first run, with the compiler running as bytecode.
  Register allocation was most of it and grew faster than the code: it was
  five times worse before blocks were merged. The graph stage itself was 3
  to 150 ms. `guest-aot` is what compiles the compiler.

### Decisions

1. **The definitional interpreter is the canonical semantics.** Handlers,
   compiled tiers, exits and the loader's admission tables derive from it.
   [Runtime contracts 5.3](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)
   and [frames and calls](../../done/runtime/core-design-frames-and-calls.md#design)
   are amended to say so. Equivalence with today's handlers is a migration
   gate, not a permanent obligation.
2. **The graph stays the only semantic IR.** The core form is desugared
   input to the evaluator: nothing optimizes it, caches it as a contract or
   reads it below the evaluator. Evaluation without source reads graphs
   (the [graph stage](#graph-stage)), never a persisted core form.
   [Allocation elimination's Decision 3](../performance/nupp-allocation-elimination.md#design)
   holds unchanged.
3. **The evaluator does not optimize.** It emits straightforwardly. Dead
   code, redundancy and escape analysis stay graph passes. Partial escape
   analysis is the [allocation-elimination](../performance/nupp-allocation-elimination.md#design)
   pass over evaluator output. Tracking field values inside the evaluator is
   added only where a measured function shows the graph pass cannot reach
   the same result. The graph stage tracks one thing: the frame window's
   slots, which are interpreter state and not guest objects. Folding reads
   of a known, deeply immutable guest object is a rule that
   [text patterns](../standard-library/nupp-text-patterns.md#design)'
   `patterns-dynamic-templates` adds, as a fold and not as object tracking.
4. **The core-form evaluator stops at the graph; bytecode derives from the
   graph.** The graph stage starts from the persisted graph and its derived
   bytecode, so it may run in the loader and in a running program.
   The evaluator turns checked core into the persisted graph at build time.
   The source-free loader never runs it: it starts from the persisted graph
   and catalog, as [frames and calls](../../done/runtime/core-design-frames-and-calls.md#design)
   requires, and derives bytecode through the one shared graph-to-bytecode
   step, `coregraphexecutable.derive(g, catalog)`. The compiler uses the same
   step, so loader-derived bytecode stays authoritative and cached bytecode
   still matches fresh derivation byte for byte, slot and PC maps included.
5. **Profiles never become verifier facts.** The bytecode verifier
   re-derives every elision from bytecode alone. A JIT speculation is a guard
   with an exit, and JIT machine code is checked by the graph verifier, the
   owned backend's allocation checker and differential runs, not by the
   bytecode verifier.
6. **Inlining keeps logical calls observable.** Inlined calls still charge
   the per-call budget at the point the call would have. A park or capture
   inside inlined code materializes every logical frame and virtual object
   first, so suspension, snapshots and the one continuation format see
   exactly the frames an uninlined run would.
7. **A failed guard exits to the interpreter.** It writes live registers,
   rebuilds inlined frames and materializes virtual objects in source order
   under the allocation-elimination rooting, identity and barrier rules,
   then resumes at the pc. The `CALLK` dynamic fallback is one such exit
   target. Speculation guards never change which programs are accepted or
   how they fail.
8. **Compile-time evaluation keeps today's language.** All-known evaluation
   replaces `comptime/` with its current refusals intact: no records,
   construction or function definition (`NUPP2421`, `NUPP2130`, `NUPP2411`).
   Module initializers never run at build time. Lifting either is a language
   change with its own spec.

   Explicit `comptime` blocks run with their existing builtin environment,
   which differs from the runtime's on purpose: `pairs` answers in sorted
   key order there, where the runtime contracts require insertion order.
   Folding ordinary code that happens to be fully known uses the runtime's
   semantics and environment, so it keeps its runtime result. An explicit
   block needs a value during compilation, so it never falls back to
   residual code: an endless loop or exceeded call depth stays the
   `NUPP2412` diagnostic it is today.
9. **Specialize on what the contracts name.** Generic functions monomorphize
   per instantiation, as the runtime contracts require; erased associated
   types stay erased and are never tested. Virtual objects count as
   allocated for snapshot allocation counters, and materialization marks
   them dirty, so counters and dirty tracking agree across tiers.
10. **One compiled tier, derived per function.** Compiled code is the
    handler graphs specialized on a function's bytecode by the graph stage,
    so it reuses the one definition of the language (D1) and no hand-written
    map from bytecode to constructs exists. The interpreter is the baseline.
    Build-time compilation, run-time compilation and speculation differ only
    in their policy profile and in what is known. The tree holds no
    per-opcode baseline templates, which `baseline-stitch` built.
11. **Ahead-of-time code is a prefilled code cache.** A guest function
    compiled at build time is stored in its bundle, keyed by graph identity
    and backend version, checked at load, entered through `native.enter` and
    left through the same exits as code compiled at run time. Bytecode stays
    authoritative. A program that compiles at run time carries the graph
    stage and the backend as ahead-of-time compiled guest code and runs them
    on a worker; a program that does not carries neither. Copy-and-patch
    is not kept beside it: its stitched code ran no faster than the
    interpreter (`baseline-measure`).
12. **The bridge publishes code.** One bridge export maps, write-protects,
    flushes and frees compiled code, amending the owned backend's
    Decision 7. The JIT is opt-in; the no-JIT gate stays the default, and
    compiled code has an arena owner the collector traces.
13. **Tier-up follows contracts 5.3.** Per-loop-header back-edge counters in
    `Jmp` request compilation and the frame driver enters compiled code.
    A compiled function uses the handler ABI, reads its operands from the
    frame windows, and exits by writing live slots and returning the exit pc
    to the handler. Tier-up compiles nothing until
    `graph-retire-stitching`: the handlers keep the call that will count
    (`tiering.backEdge`), which counts nothing yet, and a hot header goes on
    interpreting. From then on the code entered is graph-stage code. The counter
    may take the derived `Jmp`, `JmpIf` and `JmpIfNot` handlers past `residual-graphs`' gate of one instruction over
    the shipped handler. Only the counter's own instructions are exempt, and
    they are measured and reported. Every other handler, and every other
    instruction of those three, keeps the gate.
14. **Derived handlers switch over one opcode at a time.** `__core-c` emits a
    handler from its derived graph when the step function covers its opcode,
    and from source otherwise, under the same name and dispatch slot. The
    switch lives in the step function, not in `nupp.lua`, which the pinned
    image reads. Derived graphs are issued through the same native frame and
    service contracts as shipped handler graphs. The switch is complete:
    every handler is derived and the shipped ones are deleted
    (`residual-shipped-handlers`). `__core-c` itself goes with `delete-cemit`,
    when the owned backend lowers the handler graphs.
15. **Speculate on code, not on value types.** In typed code the checker's
    types are facts, and the JIT guards only call targets and branches,
    which loading code invalidates ([What the JIT speculates
    on](#what-the-jit-speculates-on)). Values typed `any` and Lua compile on
    their generic paths, with no tag, shape or metamethod speculation, so
    the JIT has no metamethod or shape tier. Specializing an
    interface site on the shapes it observes
    ([runtime contracts 2.7](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design))
    is call-target speculation.
16. **Lua loaded at run time is interpreted.** `load` and its relatives keep
    compiling text with the compiler a program carries when it names it
    (`nupp.compiler.vm.corechunk`, through `@requires-dynamically`), into
    bytecode the interpreter runs. That bytecode never tiers up. Lua known
    at build time is ordinary build input and is compiled with the program.

### Contracts the evaluator inherits

- **Values.** NaN-boxed words, canonical NaNs at every boxing point, floats
  that stay floats, signed zero, exact mixed comparisons past 2^53, wrapping
  `+ - *`, and `CHECKED`/`SAT` only where the source wrote them. Folding at
  compile time uses exactly these rules.
- **Identity.** Repeated evaluation creates distinct identity. Struct
  identity is owner plus offset. Allocation sinking preserves observable
  aliasing. Table insertion order, tombstones and rehash order survive
  materialization.
- **Exits and recovery.** The allocation-elimination rules hold: fail
  closed, exits only at guards before any store, root before computing, and
  no inlining of callees with `defer`, `pcall` or suspension until their
  recovery is established.
- **Execution.** Compiled code polls at back edges and publishes stack maps
  at safepoints. A back edge removed by unrolling or loop specialization
  keeps its logical operations: the residual code still charges the budget,
  polls, and services pending finalizers once per original iteration, so a
  task parks at the same iteration with the same visible state as the
  interpreter. Where that cannot be kept, the loop is not unrolled. Frames stay in arenas and continuations stay logical. Raises
  cross native code as status plus a pending error. JIT metadata lives in
  arenas and code has a traced owner.
- **Snapshots.** No guest value holds a compiled address; restore starts
  interpreted; virtual objects are concrete at a capture.
- **Bootstrap.** The evaluator lives in `src/` and uses only features the
  pinned stage-zero image understands.

### Fast

- **Linear in output.** Evaluator cost is proportional to the code it emits
  plus the known work it does. Numbered variables, on-demand SSA and budgets
  keep it at a hand-written lowerer's cost. No environment is copied per
  branch.
- **Measured from the first commit.** Evaluator time per module is reported
  beside `functiongraph`'s on the same functions, through the existing check
  timing, so a slow rule shows up in the commit that adds it.
- **The run-time compiler is compiled ahead of time.** A program that
  compiles at run time carries the graph stage and the backend as
  ahead-of-time compiled guest code and runs them on a worker (D11), so a
  compile costs neither interpretation of the compiler nor the asking task's
  time.

### Correct

- Every graph passes `graph.verify` in tests.
- Every rule is differential-tested against all-known interpretation, and a
  random program generator does the same for whole functions, shrinking
  failures to committed regression cases.
- An oracle independent of the evaluator guards against a wrong rule that
  interpretation and compilation share: reference Lua 5.5 for the Lua subset,
  and `functiongraph` while both exist.

### Small

Each component has a line budget, counted as maintained Nupp lines without
tests. Exceeding one triggers a design review before more code lands.

| Component | Budget |
| --- | --- |
| Core form and desugaring | 2,500 |
| Semantics rules | 6,000 |
| Builder | 1,500 |
| Policy and specialization cache | 1,200 |

### Migration

The evaluator lands beside `functiongraph` and takes over one construct at a
time. From `pe-route-functions` on, the real build sends every function the
evaluator supports through it, and each later compiler task deletes
`functiongraph`'s handling of the constructs it moves, so
`derived-aot-delete` is the last deletion rather than a single switch. A construct moves when its graphs verify, its results agree with the
lowerer and with interpretation, its graphs are no larger, and its compile
time is no slower, all on the same corpus. The lowerer's handling of a
construct is deleted when the evaluator owns it, so a pause at any point
leaves both halves working.

`functiongraph` is the only other lowering left. The legacy lowerer and
emitter, the CLIF text lowerer and the kernel and GPU emitters are deleted,
and every build lowers through the evaluator first. The evaluator builds
every native unit of the runtime, and a unit it refuses is an error that
names the unit. `functiongraph` still builds the user functions the
evaluator refuses and the units of a closed final frame construction, and
`derived-aot-delete` removes it once both go through the evaluator.

The compiler this tree builds sends none of its own functions or
initializers to `functiongraph` when it builds the tree: the route summary
(`build/reports/evaluator/corecompiler.json`) and the fixpoint's second and
third stages record 0 through `functiongraph`. Only the first stage, which
the pinned seed's compiler builds, reaches the fallback in `programgraph`
for the core compiler. What keeps the fallback live is the pinned seed and
the user programs the evaluator refuses.

### Retiring legacy opcodes

Some opcode definitions and handlers survive only to run the deleted legacy
emitter's output, and `cfg-retire-legacy-lowering` removes them. The
[opcode audit at `core-dev@094159c83`](https://github.com/nupp-lang/nupp/blob/094159c836ce4ae07ec2d90922d528b355fcd022/src/nupp/compiler/vm/corebytecode.nupp#L105-L125)
found 168 named graph and legacy VM opcodes: 37 with no compiler emitter and
24 emitted only by the legacy lowerer. Those counts are a baseline. The task
repeats the writer and reader inventory before it removes anything, and
checks image usage by instruction records, because name pools also hold
ordinary strings.

Native bytecode IDs stay fixed. The final-core byte recipes give explicit
IDs, admission metadata is generated from them, and the C emitter and the
native guest shim dispatch on the same IDs. A removed opcode leaves its slot
reserved: the pinned arm64 macOS bootstrap bundle uses none of the 37, but
deleting their rows from the ordered table would renumber 14 IDs it does
use, among them `CallK` (50), `Ret` (56) and `NewClosure` (100). The
archived VM seed uses 14 of the 24 legacy-only instructions, and checked-in
legacy images use some as well, so archived-format decoding stays while a
pinned or otherwise supported reader needs it.

The older f64 vector operations are the clearest redundant group. The
compiler uses the typed `VOp`, `VSplatN`, `VExtractN` and span operations
for those roles, and `graph-vectorize` and `gpu-map-kernels` add their own
operations to the graph stage. Signed and unsigned integer comparisons both
stay. The graph image's `gpu` block (`vm/graphimage.nupp`) is left over from
the deleted GPU emitters, for `gpu-map-kernels` to reuse or remove.

Language behavior does not change. Core lowering already handles
concatenation and exponentiation through library calls, varargs through
argument packs and affine cleanup through the current cleanup protocol, and
execution tests cover those paths and the other legacy-only feature
families. Fixtures that test only language behavior move to the core;
fixtures that exercise retained compatibility or rejection stay.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_pe_foundations["pe-foundations Build the core form, the graph builder and scalar evaluation"]
    pe_core_form["pe-core-form Desugar checked syntax into the typed core form"]
    pe_builder["pe-builder Build graphs with on-demand SSA construction"]
    pe_scalar_semantics["pe-scalar-semantics Evaluate scalar core constructs"]
    bounded_specialization["bounded-specialization Add the policy layer and specialization cache"]
    pe_program_generator["pe-program-generator Generate random programs for differential runs"]
  end
  subgraph phase_pe_tiers["pe-tiers Build the compiler, the baseline JIT and the interpreter"]
    pe_compile_records["pe-compile-records Compile records and tables through the evaluator"]
    pe_route_functions["pe-route-functions Route supported functions through the evaluator in the real build"]
    pe_compile_closures_errors["pe-compile-closures-errors Compile closures, errors and cleanup through the evaluator"]
    pe_compile_casts["pe-compile-casts Compile casts and parameter modes through the evaluator"]
    pe_compile_suspension["pe-compile-suspension Compile suspension and coroutines through the evaluator"]
    numeric_loop_specialization["numeric-loop-specialization Specialize statically known numeric loops"]
    derived_aot_closures["derived-aot-closures Find the core function of every anonymous closure"]
    derived_aot_module_state["derived-aot-module-state Read module state through the evaluator"]
    derived_aot_cleanups_scope["derived-aot-cleanups-scope Release owners at return and on error through the evaluator"]
    derived_aot_cleanups_control["derived-aot-cleanups-control Release owners when control leaves a scope"]
    derived_aot_cleanups_transfer["derived-aot-cleanups-transfer Return and move owners through the evaluator"]
    derived_aot_cleanups_drop["derived-aot-cleanups-drop Drop, release and reassign owners through the evaluator"]
    derived_aot_cleanups["derived-aot-cleanups Build every function that acquires cleanups, but for or-exits, through the evaluator"]
    derived_aot_varargs["derived-aot-varargs Compile varargs and multiple results through the evaluator"]
    derived_aot_tagged_hooks["derived-aot-tagged-hooks Lower the remaining tagged profile hooks through the evaluator"]
    derived_aot_syntax_start["derived-aot-syntax-start Confirm the evaluator routes may go on"]
    derived_aot_syntax["derived-aot-syntax Compile the remaining statements and expressions through the evaluator"]
    derived_aot_units["derived-aot-units Route the runtime's native units through the evaluator"]
    residual_loader["residual-loader Validate residual template loading"]
    residual_step["residual-step Derive the first handlers from the bytecode step function"]
    residual_graphs["residual-graphs Replace the shipped handlers with derived ones"]
    pe_core_seed["pe-core-seed Publish a core seed that builds without the shipped handlers"]
    residual_shipped_handlers["residual-shipped-handlers Delete the shipped handlers"]
    baseline_stitch["baseline-stitch Stitch per-opcode templates into compiled functions"]
    baseline_safepoints["baseline-safepoints Charge, poll and service finalizers in compiled code"]
    baseline_measure["baseline-measure Measure the baseline JIT"]
    baseline_publish["baseline-publish Publish compiled code at run time"]
    baseline_enter["baseline-enter Enter handler-ABI code at an address"]
    baseline_runtime_templates["baseline-runtime-templates Stitch templates at run time"]
    baseline_enter_seed["baseline-enter-seed Publish a core seed whose builder lowers native.enter"]
    baseline_tier["baseline-tier Tier up hot functions in the running runtime"]
    pe_region_merges["pe-region-merges Accept selections whose arms all leave in the region tree"]
  end
  subgraph phase_derived_aot_units_pointers["derived-aot-units-pointers Build units that hold typed pointers through the evaluator"]
    derived_aot_units_pointers["derived-aot-units-pointers Build units that hold typed pointers through the evaluator"]
  end
  subgraph phase_derived_aot_units_proofs["derived-aot-units-proofs Build the units whose proofs record the lowering through the evaluator"]
    derived_aot_units_proofs["derived-aot-units-proofs Build the units whose proofs record the lowering through the evaluator"]
  end
  subgraph phase_units_proofs_heap_services["units-proofs-heap-services Build the reviewed heap services through the evaluator"]
    units_proofs_heap_services["units-proofs-heap-services Build the reviewed heap services through the evaluator"]
  end
  subgraph phase_graph_regalloc_speed["graph-regalloc-speed Make register allocation grow linearly with code size"]
    graph_regalloc_speed_allocator["graph-regalloc-speed-allocator Allocate registers in time about linear in code size"]
  end
  subgraph phase_derived_aot_delete["derived-aot-delete Lower every function through the evaluator and delete functiongraph"]
    derived_aot_delete["derived-aot-delete Lower every function through the evaluator and delete functiongraph"]
  end
  subgraph phase_cfg_consumer_contracts["cfg-consumer-contracts Reconcile remaining graph consumer contracts"]
    cfg_consumer_contracts["cfg-consumer-contracts Reconcile remaining graph consumer contracts"]
  end
  subgraph phase_cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the opcodes and handlers only the legacy emitter used"]
    cfg_retire_legacy_lowering["cfg-retire-legacy-lowering Remove the opcodes and handlers only the legacy emitter used"]
  end
  subgraph phase_derived_aot_cold_load["derived-aot-cold-load Derive authoritative bytecode in the loader"]
    derived_aot_cold_load["derived-aot-cold-load Derive authoritative bytecode in the loader"]
  end
  subgraph phase_pe_comptime["pe-comptime Replace compile-time evaluation with all-known evaluation"]
    pe_comptime["pe-comptime Replace compile-time evaluation with all-known evaluation"]
  end
  subgraph phase_graph_stage["graph-stage Compile a guest function through the graph stage and the owned backend"]
    pe_tier_experiments_start["pe-tier-experiments-start Confirm the tier experiments may start"]
    graph_specializer["graph-specializer Specialize native graphs"]
    graph_function_compile["graph-function-compile Compile a guest function from its bytecode"]
  end
  subgraph phase_graph_background_jit["graph-background-jit Compile hot functions in the background"]
    background_jit["background-jit Compile hot functions in the background"]
  end
  subgraph phase_graph_retire_stitching["graph-retire-stitching Tier up through the graph stage and delete copy-and-patch"]
    graph_retire_stitching["graph-retire-stitching Tier up through the graph stage and delete copy-and-patch"]
  end
  subgraph phase_graph_vectorize["graph-vectorize Vectorize integer reduction loops"]
    graph_vectorize["graph-vectorize Vectorize integer reduction loops"]
  end
  subgraph phase_guest_aot["guest-aot Compile guest functions ahead of time"]
    guest_aot["guest-aot Compile guest functions ahead of time"]
  end
  subgraph phase_owned_x86_64["owned-x86-64 Build the x86-64 backend"]
    owned_x86_64["owned-x86-64 Build the x86-64 backend"]
  end
  subgraph phase_owned_runtime_arm64["owned-runtime-arm64 Build the ARM64 runtime through the owned backend"]
    owned_runtime_arm64["owned-runtime-arm64 Build the ARM64 runtime through the owned backend"]
  end
  subgraph phase_owned_runtime_x86_64["owned-runtime-x86-64 Build the x86-64 runtime through the owned backend"]
    owned_runtime_x86_64["owned-runtime-x86-64 Build the x86-64 runtime through the owned backend"]
  end
  subgraph phase_owned_runtime["owned-runtime Publish a seed built without generated C and delete generated C"]
    clang_comparison["clang-comparison Keep the clang -O2 comparison outside generated C"]
    owned_runtime_accept["owned-runtime-accept Accept the owned runtime's measured difference"]
    owned_runtime_seed["owned-runtime-seed Publish a core seed built without generated C"]
    delete_cemit["delete-cemit Delete generated C"]
  end
  subgraph phase_gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
    gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
  end
  subgraph phase_vector_x86_64["vector-x86-64 Select the vector operations on x86-64"]
    vector_x86_64["vector-x86-64 Select the vector operations on x86-64"]
  end
  subgraph phase_vector_loop_shapes["vector-loop-shapes Vectorize float reductions, map loops and the other integer reductions"]
    vector_loop_shapes["vector-loop-shapes Vectorize float reductions, map loops and the other integer reductions"]
  end
  subgraph phase_simd_native_route["simd-native-route Compile explicit nupp.simd values to the vector operations"]
    simd_native_route["simd-native-route Compile explicit nupp.simd values to the vector operations"]
  end
  subgraph phase_pe_specialization["pe-specialization Speculate on call targets, keep run-time Lua interpreted and fuse generators"]
    call_target_speculation["call-target-speculation Speculate on call targets in typed code"]
    plugin_invalidation["plugin-invalidation Invalidate compiled code when loaded code breaks its assumptions"]
    runtime_lua_interpreted["runtime-lua-interpreted Keep Lua loaded at run time in the interpreter"]
    generator_fusion["generator-fusion Fuse generators through inlining and escape analysis"]
  end
  subgraph phase_osr_background_jit["osr-background-jit Enter compiled code on the stack and measure the JIT goals"]
    osr_entry["osr-entry Enter compiled code on the stack"]
    jit_goals["jit-goals Measure the JIT and ahead-of-time code against the performance goals"]
  end
  pe_core_form --> pe_builder
  pe_builder --> pe_scalar_semantics
  pe_scalar_semantics --> bounded_specialization
  bounded_specialization --> pe_program_generator
  pe_program_generator --> pe_compile_records
  pe_compile_records --> pe_route_functions
  pe_route_functions --> pe_compile_closures_errors
  pe_compile_closures_errors --> pe_compile_casts
  pe_compile_casts --> pe_compile_suspension
  pe_compile_suspension --> numeric_loop_specialization
  numeric_loop_specialization --> derived_aot_closures
  derived_aot_closures --> derived_aot_module_state
  derived_aot_module_state --> derived_aot_cleanups_scope
  derived_aot_cleanups_scope --> derived_aot_cleanups_control
  derived_aot_cleanups_control --> derived_aot_cleanups_transfer
  derived_aot_cleanups_transfer --> derived_aot_cleanups_drop
  derived_aot_cleanups_drop --> derived_aot_cleanups
  derived_aot_cleanups --> derived_aot_varargs
  derived_aot_varargs --> derived_aot_tagged_hooks
  derived_aot_tagged_hooks --> derived_aot_syntax_start
  derived_aot_syntax_start --> derived_aot_syntax
  derived_aot_syntax --> derived_aot_units
  pe_program_generator --> residual_loader
  residual_loader --> residual_step
  residual_step --> residual_graphs
  residual_graphs --> pe_core_seed
  pe_core_seed --> residual_shipped_handlers
  residual_step --> baseline_stitch
  baseline_stitch --> baseline_safepoints
  baseline_safepoints --> baseline_measure
  baseline_measure --> baseline_publish
  baseline_publish --> baseline_enter
  baseline_enter --> baseline_runtime_templates
  baseline_runtime_templates --> baseline_enter_seed
  baseline_enter_seed --> baseline_tier
  pe_program_generator --> pe_region_merges
  derived_aot_units --> derived_aot_units_pointers
  residual_shipped_handlers --> derived_aot_units_pointers
  baseline_tier --> derived_aot_units_pointers
  pe_region_merges --> derived_aot_units_pointers
  derived_aot_units_pointers --> derived_aot_units_proofs
  derived_aot_units_proofs --> units_proofs_heap_services
  units_proofs_heap_services --> graph_regalloc_speed_allocator
  graph_regalloc_speed_allocator --> derived_aot_delete
  derived_aot_delete --> cfg_consumer_contracts
  cfg_consumer_contracts --> cfg_retire_legacy_lowering
  cfg_retire_legacy_lowering --> derived_aot_cold_load
  derived_aot_cold_load --> pe_comptime
  pe_comptime --> pe_tier_experiments_start
  pe_tier_experiments_start --> graph_specializer
  graph_specializer --> graph_function_compile
  graph_function_compile --> background_jit
  background_jit --> graph_retire_stitching
  graph_retire_stitching --> graph_vectorize
  graph_vectorize --> guest_aot
  guest_aot --> owned_x86_64
  owned_x86_64 --> owned_runtime_arm64
  owned_runtime_arm64 --> owned_runtime_x86_64
  owned_runtime_x86_64 --> clang_comparison
  clang_comparison --> owned_runtime_accept
  owned_runtime_accept --> owned_runtime_seed
  owned_runtime_seed --> delete_cemit
  delete_cemit --> gpu_map_kernels
  gpu_map_kernels --> vector_x86_64
  vector_x86_64 --> vector_loop_shapes
  vector_loop_shapes --> simd_native_route
  simd_native_route --> call_target_speculation
  call_target_speculation --> plugin_invalidation
  plugin_invalidation --> runtime_lua_interpreted
  runtime_lua_interpreted --> generator_fusion
  generator_fusion --> osr_entry
  osr_entry --> jit_goals
```
<!-- /task-graph -->

## Tasks

### Evaluator foundation

- [x] `pe-foundations` Build the core form, the graph builder and scalar evaluation (**PHASE**)
  - [x] `pe-core-form` Desugar checked syntax into the typed core form
    - The core form covers the spike subset plus `for` loops and method calls, with variables numbered by checker definitions and type and effect facts attached.
    - A test interprets the core form of each corpus function with every input known and matches the shipped interpreter's results.
  - [x] `pe-builder` Build graphs with on-demand SSA construction
    - Block parameters exist only for values read in or after the block, every graph passes `graph.verify`, and the structured region identities the [semantic graph](#the-semantic-graph) names are emitted.
    - Builder time grows linearly with emitted instructions on generated functions of increasing size.
  - [x] `pe-scalar-semantics` Evaluate scalar core constructs
    - Integers, floats and booleans fold with the runtime contracts' exact numeric rules, including wrapping, signed zero and mixed comparisons.
    - Locals, branches, loops, calls and recursion produce graphs no larger than `functiongraph`'s on the scalar corpus, and agree with interpretation and with `functiongraph`.
    - The corpus includes the spike's fixtures, run through its differential harness. On ops, blocks and instructions run, every function is at or under `functiongraph`, and at or under the spike's recorded numbers except where the spike traded one measure for another by unrolling, inlining or branch-free logic.
  - [x] `bounded-specialization` Add the policy layer and specialization cache
    - Unrolling, inlining and specialization stay within deterministic code and work budgets. Build-time compilation and the JIT fall back to residual code when a budget is exhausted; the all-known profile for explicit `comptime` reports `NUPP2412` instead.
    - Cache keys include body and dependency identity and compare known values by kind and exact bits. A warm-cache test specializing `1.0 / x` on `+0.0` and `-0.0` in both orders gets both infinities right.
    - Retained cache entries and bytes stay under a deterministic bound. A stream of fresh keys past it evicts or falls back, and retained size stays bounded.
    - Two builds of the same input are byte-identical, and inlined calls still charge the per-call budget.
    - Unrolled loops, loops run at evaluation time and inlined calls record a safepoint with a stack map at every point the interpreter would charge, so a running tier can charge, poll and service finalizers per original iteration. A short-slice test on a model budget parks at the same charge with the same frames and values as the interpreter.
  - [x] `pe-program-generator` Generate random programs for differential runs
    - Generated core programs run through interpretation, the evaluator and reference Lua 5.5 where they are in the Lua subset, and a failure shrinks to a minimal committed case.

### Tiers

The compiler, the stitched baseline and the derived interpreter need only
the evaluator foundation, so they run side by side. The compiler's last
steps are one phase each after `pe-tiers`, since each is one PR: the unit
routes (`derived-aot-units-pointers`, `derived-aot-units-proofs`,
`units-proofs-heap-services`), the
register allocator's compile time (`graph-regalloc-speed`), the
deletion of `functiongraph` (`derived-aot-delete`), the loader
(`derived-aot-cold-load`) and compile-time evaluation (`pe-comptime`). The
graph-stage phases and the Specialized JIT tasks follow them, since phases
land in order.

The stitched baseline (`pe-baseline-track`) is built and closed. Compiled
code is the graph stage's (Decision 10), and the tree holds no templates
and no stitcher. The phase and group titles keep "baseline JIT" because the
slugs and their issues do.

Of what the closed track built, the tree holds this:

- No runtime carries templates or stitches at run time, which is what
  `baseline-runtime-templates` and `baseline-tier` built. A hot loop stays
  in the interpreter, with or without `NUPP_CORE_JIT=1`: the back edges of
  `Jmp`, `JmpIf` and `JmpIfNot` keep the call to their counter
  (`runtime/core/tiering.nupp`), which counts nothing and holds no state,
  and tier-up compiles nothing until `graph-retire-stitching`.
- No stitcher and no code templates exist, in the compiler process or in a
  runtime, which is what `baseline-stitch` built. `baseline-measure`'s
  measurements of them cannot be run again.
- The suites of `baseline-safepoints`, `baseline-publish` and
  `baseline-enter` (`pesafepointtest`, `pepublishtest`, `peentertest`) run
  graph-stage code, which leaves to the derived handlers lowered by the
  owned backend.
- No template loader exists, the residual one `residual-loader` built or a
  per-opcode one, and nothing checks recovery descriptors.

A group is ticked once every task under it is.

- [x] `pe-tiers` Build the compiler, the baseline JIT and the interpreter (**PARALLEL**) (**PHASE**)
  - [x] `pe-compiler-track` Compile Nupp through the evaluator
    - [x] `pe-compile-records` Compile records and tables through the evaluator
      - Record and table construction, field access and method calls lower through the evaluator, and the allocation-elimination graph pass removes non-escaping objects from its output.
      - Identity, aliasing, insertion order and barriers match the runtime contracts under collect-at-every-allocation stress.
    - [x] `pe-route-functions` Route supported functions through the evaluator in the real build
      - Every function whose constructs the evaluator supports compiles through it in the real build; the rest fall back to `functiongraph`, and the build records which path each function took.
      - `nupp fixpoint` is byte-identical, the full suite passes, and self-build time is within 5% of the generated-C baseline.
      - The narrow `pe` CI rule and `pewiringtest` are removed, so evaluator changes select the compiler's checks.
    - [x] `pe-compile-closures-errors` Compile closures, errors and cleanup through the evaluator
      - Closures, captures, `error`, `pcall`, `defer` and metamethod dispatch lower through the evaluator and agree with `functiongraph` and interpretation, including error order.
      - Functions using them route through the evaluator in the real build whenever their other constructs are supported, and `functiongraph`'s handling of a construct is deleted once no function using it still falls back.
    - [x] `pe-compile-casts` Compile casts and parameter modes through the evaluator
      - Casts, parameter modes, implicit method receivers and records declared in other modules lower through the evaluator and agree with `functiongraph` and interpretation.
      - Functions using them route through the evaluator in the real build whenever their other constructs are supported, and `functiongraph`'s handling of a construct is deleted once no function using it still falls back.
    - [x] `pe-compile-suspension` Compile suspension and coroutines through the evaluator
      - Parks, resumes and coroutines lower through the evaluator, and a park inside inlined code materializes every logical frame first.
      - Functions using them route through the evaluator in the real build whenever their other constructs are supported, and `functiongraph`'s handling of a construct is deleted once no function using it still falls back.
    - [x] `numeric-loop-specialization` Specialize statically known numeric loops
      - Eliminate unreachable arms using checked facts and preserve overflow, zero-step diagnoses and exact numeric behavior.
    - [x] `derived-aot` Self-build the compiler through the evaluator
      - [x] `derived-aot-routes` Move every remaining function to the evaluator
        - [x] `derived-aot-closures` Find the core function of every anonymous closure
          - `evaluate.ownerGraph` finds the core function of every function owner whose module has a core form, including anonymous and module-level closures, and the route summary records no `no core function` refusal.
          - Those functions agree with `functiongraph` and interpretation, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-module-state` Read module state through the evaluator
          - Reads and writes of a module's own top-level locals lower through the evaluator and agree with `functiongraph` and interpretation, including state a module initializer sets after the reading function is defined.
          - The route summary records no `read of module state` refusal, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-cleanups-scope` Release owners at return and on error through the evaluator
          - A local that binds a fresh affine value registers its owner, and the evaluator releases it on every path out of the function (return, falling off the end, and the failure edge after a raising call) and releases statement temporaries; calls that create cleanups are never inlined or run at build time.
          - `route` sends a function with cleanups to the evaluator when these are its only cleanup constructs, and refuses any other by name; those functions release in the same order as `functiongraph` and interpretation, on return and on error.
          - The `acquires cleanups` count goes down, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-cleanups-control` Release owners when control leaves a scope
          - `break`, `continue`, the end of each loop iteration, nested block scopes, conditions that bind an owner and owners made inside an `if` branch release in the same order as `functiongraph` and interpretation.
          - The refusals for those exits are gone, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-cleanups-transfer` Return and move owners through the evaluator
          - Returned owners, moves of an owner, moves into calls, fresh owners a call or a taking method's receiver takes, and intrinsics that take an argument's cleanup obligation (`ctx.takeArgument`) pass the obligation on through the evaluator; an owner moved on some paths only keeps a live flag the evaluator folds where it is known and joins where paths meet; they release in the same order as `functiongraph` and interpretation, on error and on return.
          - The refusals for those constructs are gone, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-cleanups-drop` Drop, release and reassign owners through the evaluator
          - `drop`, the `release`, `borrow`, `borrowFrom` and `manage` ownership intrinsics, assignment over an owner and automatic re-initialization lower through the evaluator and release in the same order as `functiongraph` and interpretation, on error and on return.
          - The refusals for those constructs are gone, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-cleanups` Build every function that acquires cleanups, but for or-exits, through the evaluator
          - Captures that take ownership, closures that own, affine aggregates, partly moved owners, conditional owners and owning temporaries in a condition lower through the evaluator and release in the same order as `functiongraph` and interpretation, on error and on return.
          - The route summary records no `acquires cleanups` refusal but for or-exits, `cleanupGraph` is gone, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-varargs` Compile varargs and multiple results through the evaluator
          - Variadic parameters, `...` expressions, the tagged `varargPack` hook and calls whose every result a list takes lower through the evaluator and agree with `functiongraph` and interpretation, including `select('#')` and trailing nils.
          - The route summary records none of those refusals, fewer functions fall back to `functiongraph`, and `nupp fixpoint` is byte-identical.
        - [x] `derived-aot-tagged-hooks` Lower the remaining tagged profile hooks through the evaluator
          - The tagged `loop`, `select`, `write`, `when`, `trackTemporary` and `afterCall` hooks lower through the evaluator and agree with `functiongraph` and interpretation.
          - The route summary records no `tagged lowering through` refusal.
        - [x] `derived-aot-syntax-start` Confirm the evaluator routes may go on (**MANUAL**)
          - A person ticks this task on the phase PR once the graph specializer work has landed or the owner lifts the hold.
        - [x] `derived-aot-syntax` Compile the remaining statements and expressions through the evaluator
          - Module expressions, or-exits (including those that release owners), binops outside their checked binop, pragmas, switch expressions, binding conditions, assignment to globals, `goto`, local type aliases, local function statements, `~>>` and unsigned 64-bit literals lower through the evaluator and agree with `functiongraph` and interpretation.
          - The route summary records none of those refusals and no `acquires cleanups` refusal, `route.forOwner`'s cleanup variant is gone, and the evaluator's graphs pass every gate `route.refusal` checks, so no function falls back for a require-site mismatch, an unresolved value or an evaluator error.
      - [x] `derived-aot-units` Route the runtime's native units through the evaluator
        - `units.graph` (`pe/units.nupp`) builds each native unit of the runtime through the evaluator where it supports the unit, as a handler is derived: the unit's core function evaluated into the graph the native profile issues for its owner, with every call lowered by the native profile's own rule. `functiongraph` builds the rest, and the unit runner, the x64 runtime emitter and the final frame producers all lower through it.
        - A scoped service leaf that holds no owner is built with its return staged under the service's return-tail proof, and a `cdef function` is called as the profile calls it.
        - The build records the path each unit took and why (`build/reports/evaluator/runtime-units.json`) and says the count on the progress log; `peunitstest` holds the count to a floor, and every unit the evaluator builds verifies and selects under the owned backend.
  - [x] `pe-runtime-track` Derive the handlers and the baseline JIT
    - [x] `residual-loader` Validate residual template loading
      - Check template operands, provenance, layouts and recovery descriptors before publishing executable code.
    - [x] `residual-step` Derive the first handlers from the bytecode step function
      - The bytecode step function binds the handler ABI to the runtime's guest-value operations, which the evaluator evaluates rather than reimplements. `Move` derived with unknown operands decodes its registers, updates the frame window, advances the pc and dispatches, and matches the shipped handler.
      - The handlers for `Move`, `Nil`, `Not`, `JmpIf`, `JmpIfNot` and `GetCell` come from evaluating the step function with the opcode known and every operand unknown, run through generated C, and leave the same frame windows, results and dispatch as the shipped handlers.
    - [x] `pe-handlers-and-baseline` Replace the handlers and build the baseline JIT (**PARALLEL**)
      - [x] `pe-handlers-track` Replace the interpreter handlers
        - [x] `residual-graphs` Replace the shipped handlers with derived ones
          - Every dispatched handler comes from the step function, issued through the native frame and service contracts, and `__core-c` emits it under the shipped name.
          - Derived handlers replace the shipped ones in the generated runtime, the full suite passes, and the derived handlers compile to no more instructions in total than the shipped ones, with none more than one instruction over its shipped handler.
        - [x] `pe-core-seed` Publish a core seed that builds without the shipped handlers (**MANUAL**)
          - Door: one-way: publishes the core seed release that `scripts/toolchain.pins` names.
          - The `STAGE0_CORE_URL_*` lines in `scripts/toolchain.pins` name a core seed whose first stage builds without `src/nupp/runtime/core/guesthandlers.nupp`.
        - [x] `residual-shipped-handlers` Delete the shipped handlers
          - Derived handlers are no slower than the shipped ones on `bench/vm/workloads.bench.nupp`, run with the paired `--against` protocol (`--forks 12 --margin 2`) on the reference Mac with the target, host and settings recorded, and the shipped handler bodies are deleted.
      - [x] `pe-baseline-track` Build the baseline JIT
        - [x] `baseline-stitch` Stitch per-opcode templates into compiled functions
          - Per-opcode templates are lowered through the owned backend at build time into ARM64 code with holes for slot offsets, branch targets and exit pcs, and a stitcher copies and patches them into one handler-ABI function per hot function.
          - Stitched functions read operands from the frame windows, exit by writing live slots and returning the exit pc to the handler, run through the bridge's bundle loader, and agree with the shipped interpreter on generated programs.
        - [x] `baseline-safepoints` Charge, poll and service finalizers in compiled code
          - Stitched code charges the budget and polls where the interpreter's handlers do, and resumes at any instruction through per-instruction entries. A multi-slice test shows a task parks at the same pc with the same window and remaining budget as the interpreter at every slice.
        - [x] `baseline-measure` Measure the baseline JIT
          - Report compile latency per instruction, split by pass, and run time against the interpreter and generated C.
        - [x] `baseline-publish` Publish compiled code at run time
          - A bridge export maps, write-protects, flushes and frees compiled code, the JIT is opt-in with the no-JIT gate as the default, and compiled code has an arena owner the collector traces.
          - A test installs, runs and frees stitched code inside a running program.
        - [x] `baseline-tiering` Tier up hot functions in the running runtime
          - [x] `baseline-enter` Enter handler-ABI code at an address
            - A step-function intrinsic tail-calls handler-ABI code at an address, through the owned backend, cemit and the evaluator that derives handlers, with no native frame nested per entry (contracts 5.1, 6.1).
            - A test shows a handler entering stitched code at an address and the code exiting back to the interpreter at a pc.
          - [x] `baseline-runtime-templates` Stitch templates at run time
            - The bundle runtime carries the per-opcode templates evaluated at build time and a table of the runtime functions they call, ARM64 only, and typed runtime code under `src/nupp/runtime/core/` stitches and places them, with call veneers for callees out of `bl` range.
            - A `Jmp` template exists, and run-time stitching matches the compiler-process stitcher byte for byte on generated programs.
          - [x] `baseline-enter-seed` Publish a core seed whose builder lowers `native.enter` (**MANUAL**)
            - Door: one-way: publishes the core seed release that `scripts/toolchain.pins` names.
            - The `STAGE0_CORE_URL_*` lines in `scripts/toolchain.pins` name a core seed built from a `core-dev` with `native.enter`, and the core build compiles runtime code that calls it.
          - [x] `baseline-tier` Tier up hot functions in the running runtime
            - Per-loop-header back-edge counters in `Jmp`, `JmpIf` and `JmpIfNot` request compilation behind `NUPP_CORE_JIT=1`, and the next back edge at a header with compiled code enters it, as contracts 5.3 describes, without the compiler process.
            - Frames, roots, exits and suspensions stay intact: a hot loop tiers up, agrees with the interpreter, and nothing compiles without the variable.
            - The counter's instructions in the derived `Jmp`, `JmpIf` and `JmpIfNot` handlers are measured and reported, and may exceed `residual-graphs`' one-instruction gate as Decision 13 allows; every other handler keeps the gate.
  - [x] `pe-region-merges` Accept selections whose arms all leave in the region tree
    - `graph.regions` and the GPU region walk accept a selection with no merge block because every arm returns or jumps out, and the builder test walks the region tree for that shape instead of asserting the missing merge.

- [x] `derived-aot-units-pointers` Build units that hold typed pointers through the evaluator (**PHASE**)
  - A typed pointer, a struct and an owner have the native kind the physical profile gives them, and the builder carries a value's physical descriptor to the parameter that carries the value and through its renumbering, so a physical graph is built with its sidecar whole.
  - Parameter and local bindings, reads that refine a pointer's checked type, pointer casts, field reads and stores, local constructions and physical returns lower through the native profile's own hooks (`initializeBinding`, `writeBinding`, `readBinding`, `cast`, `construction`, `fieldRead`, `assignTarget`, `returnStatement`), given the evaluator's operands, as `guest` lowers a tagged construct.
  - A scoped leaf that holds owners releases them through the cleanup profile's plan, in `functiongraph`'s order, on return and on failure.
  - The unit route summary records no `without a native kind`, `physical pointer value`, `cast from` or `function-body binding` refusal.
  - The evaluator refuses what `functiongraph` refuses in a unit: a pointer used as a truth value, a nil written to a `uint64?` local (refused with its source position, not raised from the builder), and a cast of an un-narrowed `voidptr?`. `peunitstest` holds a fixture for each.
  - `peunitstest` holds a fixture for a scoped unit that makes an owner through a call result, and one that fails its staged-return proof when `builder.finish` copies an operand list; today only `pepublishtest` catches the second.
- [ ] `derived-aot-units-proofs` Build the units whose proofs record the lowering through the evaluator (**PHASE**)
  - The final frame producers (`nativeframecontract`), but for the reviewed heap services `units-proofs-heap-services` builds, and the services that keep their operations by block and place (`recordArena`) record what the evaluator emits, so their owners build through the evaluator.
  - The step function's own handler unit is built by the evaluator with its opcode unknown, and the remaining scalar refusals (a word compared with an integer, a store statement, a `takes` parameter) are closed.
  - The unit route summary records no unit through `functiongraph`.
- [ ] `units-proofs-heap-services` Build the reviewed heap services through the evaluator (**PHASE**)
  - The reviewed source list in `nupp.compiler.vm.nativeservice` names every module the runtime's current service closure reaches, so the reviewed catalog builds.
  - `peunitstest` builds the reviewed heap services (`nativeframecontract.buildHeapServices`) from a snapshot the test writes in process, and every owner it issues is the evaluator's and verifies.
- [ ] `graph-regalloc-speed` Make register allocation grow linearly with code size (**PHASE**)
  - [ ] `graph-regalloc-speed-allocator` Allocate registers in time about linear in code size
    - `bench/jit/results.md` records the compile time of each pass for each loop `petieruptest` compiles at run time, measured on one host with the compiler running as bytecode, before and after the change.
    - Register allocation (`nupp.compiler.s0.allocate`) takes time about linear in the size of the code it allocates, which a table of allocation time against instruction count in `bench/jit/results.md` shows, and on the `toggle`, `moves`, `branchy`, `sum`, `narrow` and `floats` loops it is no longer the pass that takes the longest.
    - Each loop's compiled code runs no slower than before the change, and `nupp fixpoint` stays byte-identical.
    - Tests of the allocator are direct in-process calls.
- [ ] `derived-aot-delete` Lower every function through the evaluator and delete `functiongraph` (**PHASE**)
  - Every user function and every native unit of the runtime lowers through the evaluator and no route refuses.
  - A watched chunk reports the top level changed when the value of a top-level local nothing reads is edited, as the `functiongraph` build did, and reports no change for a rename of one.
  - `vm/functiongraph.nupp`, `vm/lower.nupp`, `programgraph`'s fallback to `functiongraph.compile` and `nativegraph.compile` are deleted.
  - `nupp fixpoint` is byte-identical from the pinned stage-zero image, and self-build time is within 5% of the generated-C baseline in the native core landing receipt.
- [ ] `cfg-consumer-contracts` Reconcile remaining graph consumer contracts (**PHASE**)
  - Identify differences in resume/recovery and retained cache consumers. Preserve logical identities, roots and versioned image constraints. The GPU consumer's contract belongs to the partial-evaluation compiler's `gpu-map-kernels`, which builds it over the evaluator's graph.
  - `docs/evidence/graph-consumer-contracts/` lists each resume/recovery and retained cache consumer difference and its resolution, and a test per consumer covers each resolved difference.
- [ ] `cfg-retire-legacy-lowering` Remove the opcodes and handlers only the legacy emitter used (**PHASE**)
  - Door: one-way: removing legacy-only opcode handlers and admission entries makes the runtime reject images that use those instructions.
  - Use the [opcode retirement design](#retiring-legacy-opcodes) to remove unused definitions in `vm/opcodes.nupp`, handler cases, admission entries, and graph signatures across their consumers. Regenerate derived tables from their source.
  - Keep supported archived image decoding and dedicated rejection coverage. Exercise retained fixtures, prove cold self-build and core fixpoint, and verify that the shipped opcode IDs stay fixed.
- [ ] `derived-aot-cold-load` Derive authoritative bytecode in the loader (**PHASE**)
  - The loader derives authoritative bytecode with the same evaluator and policy.
  - A cold load with source and checker state absent derives bytecode, slot maps and PC maps from the persisted graph and catalog that match the compiler's byte for byte.
  - Compiler and loader derivation agree exactly for every admitted operation and CFG case, including parallel-copy cycles, malformed graph mutations and rejected capabilities, as [frames and calls](../../done/runtime/core-design-frames-and-calls.md#persistent-graph-and-bounded-loader) requires.
- [ ] `pe-comptime` Replace compile-time evaluation with all-known evaluation (**PHASE**)
  - `comptime/` evaluation runs through the evaluator with the current refusals and diagnostics unchanged, including `NUPP2412` for an endless loop and for exceeded helper call depth, and module initializers never run at build time.
  - The same `pairs` loop iterates in sorted order inside a `comptime` block and in insertion order when ordinary runtime code is folded.

### Graph stage and one compile path

`graph-function-compile` is the gate: no later phase starts until its code
beats the interpreter. Each phase below is one PR. `gpu-map-kernels` needs
only the evaluator's graph, and it comes after `owned-runtime` so that
removing generated C does not wait on it.

`graph-vectorize` vectorizes one loop shape on ARM64. The rest of the
vector work is the three phases at the end of this list:
`vector-x86-64` selects the vector operations on x86-64 and so follows
`owned-x86-64`, `vector-loop-shapes` adds float reductions, map loops and
the other integer reductions, and `simd-native-route` compiles explicit
`nupp.simd` values to the same operations. They come after
`gpu-map-kernels` so that removing generated C does not wait on them.

The owned backend is held to `clang -O2` on the same graph. The C
rendering of a graph that clang compiles is `cemit.handlergraph` until
`clang-comparison` keeps one as a test tool outside `compiler/cemit/`;
`delete-cemit` follows it in the same phase, so the comparison is never
without a home.

`pe-tier-experiments-start` is the owner's hold on the phases after it.
The hold is lifted and those phases are open. They are the tier
experiments (#588 to #594): a typed function is the graph stage's with
type facts, and no phase builds on stitched code.

These phases extend what #781 left in the tree rather than rebuild
it. For `graph-specializer`, the passes in `pe/graph*.nupp` run from
`pe/graphstage.nupp`, without the builder, the policy or the
specialization cache, and `s0/inline.nupp` is still present. For
`graph-function-compile`, `compose` in `pe/graphstage.nupp` composes
graphs and `pegraphstagetest` checks that generated programs agree
with the interpreter; safepoints, entry and exit records, the scalar
corpus through the stage, an exit forced at every instruction boundary
and the bench record are still to build.

For `graph-vectorize`, the vector operations, their `graph.verify`
rules in `vm/graphnative.nupp` and their NEON selection in
`s0/select.nupp` exist, covered by `nativegraphcontracttest`,
`s0selectiontest` and `s0arm64test`. The pass is `pe/vectorize.nupp`,
covered by `pevectorizetest`, and `test_sums_of_an_array_are_vectorized`
runs the `wsum` programs with the pass on and off; the table under
Against clang records `wsum` at 1.00. The `full` pipeline's `vectorize`
stage does not yet ask the target, `pegraphstagetest` does not yet run
its generated programs with `vectorize` disabled, and the scalar corpus
(`tests/compiler/pe/corpus/scalar.nupp`) does not yet go through the
graph stage.

- [ ] `graph-stage` Compile a guest function through the graph stage and the owned backend (**PHASE**)
  - [x] `pe-tier-experiments-start` Confirm the tier experiments may start (**MANUAL**)
    - A person ticks this task on the phase PR once the owner lets the tier experiments start.
  - [ ] `graph-specializer` Specialize native graphs
    - Folding, branch pruning, inlining of known callees and promotion of frame window slots run over native graphs through the builder, the policy and the specialization cache, and every output passes `graph.verify`.
    - Derived handlers and runtime functions lowered through the owned backend on ARM64 go through it first, agree with the generated-C runtime on the full suite, and no handler compiles to more instructions than before.
    - `s0/inline.nupp` is deleted.
  - [ ] `graph-function-compile` Compile a guest function from its bytecode
    - A function's handler graphs are specialized on its instructions and composed into one native graph with a safepoint wherever the interpreter charges and the frame window written back at each exit.
    - The scalar corpus and generated programs agree with the interpreter, with an exit forced at every instruction boundary in turn.
    - On `bench/vm/workloads.bench.nupp` the compiled code is faster than the interpreter, by the paired `--against` protocol, and `bench/jit/results.md` records compile time per instruction by pass.
- [ ] `graph-background-jit` Compile hot functions in the background (**PHASE**)
  - [ ] `background-jit` Compile hot functions in the background
    - Validate publication. Measure scheduling cost and generated code separately.
    - A test compiles hot functions off the running task, publishes them while the program runs, and the program's results match the no-JIT run.
    - `bench/jit/results.md` records scheduling cost and generated code size as separate tables.
    - A tier-up compile runs through `nupp.compiler.pe.backgroundservice`, and the task whose loop asked is held for under 0.1 ms per request.
- [ ] `graph-retire-stitching` Tier up through the graph stage and delete copy-and-patch (**PHASE**)
  - Door: one-way: the tier-up kit that `NUPP_TIERUP_KIT` names has a data shape a program reads at run time, which kits built elsewhere will rely on.
  - Door: one-way: `CODE_MAP` answers 0 when its page list cannot grow, and callers will rely on that answer.
  - A hot loop tiers up into graph-stage code behind `NUPP_CORE_JIT=1`, agrees with the interpreter, and nothing compiles without the variable.
  - `pe/codetemplate.nupp` and `pe/stitch.nupp` are deleted, with the template modules that only they used.
- [ ] `graph-vectorize` Vectorize integer reduction loops (**PHASE**)
  - The graph stage has native-only vector operations (load, splat, lane-wise binary and reduction) that `graph.verify` checks, and the owned backend selects them with NEON on ARM64. The pass runs only for a target whose backend selects them.
  - A `vectorize` pass after `rotate` rewrites an innermost counted loop that reduces a contiguous integer array with a wrapping sum into a vector loop and a scalar remainder, and leaves every other loop as it was.
  - The scalar corpus and generated programs agree with the interpreter with the pass on and off, and a `wsum` workload in `pegraphstagetest` is no slower than `clang -O2` on the same graph.
- [ ] `guest-aot` Compile guest functions ahead of time (**PHASE**)
  - Door: one-way: adds compiled code to the persisted bundle format, which a shipped loader must keep reading.
  - A bundle carries compiled code for its functions, the loader checks its key and maps it, and a cold load with the code absent or stale runs interpreted with the same results.
  - The compiler bundle is compiled this way: self-build time and the backend's time per machine instruction both drop, and `nupp fixpoint` is byte-identical.
- [ ] `owned-x86-64` Build the x86-64 backend (**PHASE**)
  - The owned backend's stage E4 passes on Linux x64 and Windows x64.
- [ ] `owned-runtime-arm64` Build the ARM64 runtime through the owned backend (**PHASE**)
  - The runtime's native graphs go through the graph stage and the owned backend, linked as assembler data by the platform linker, and the full suite passes on macOS, Linux and Windows ARM64.
  - `docs/evidence/backend-quality/` records the VM workloads and self-build time against the generated-C runtime, and names the cause of each one that is slower.
- [ ] `owned-runtime-x86-64` Build the x86-64 runtime through the owned backend (**PHASE**)
  - The runtime's native graphs go through the graph stage and the owned backend on Linux x64 and Windows x64, linked as assembler data, and the full suite passes there.
  - `docs/evidence/backend-quality/` records the same measurements for x86-64.
- [ ] `owned-runtime` Publish a seed built without generated C and delete generated C (**PHASE**)
  - [ ] `clang-comparison` Keep the `clang -O2` comparison outside generated C
    - A C rendering of a native graph lives under `tests/` or `bench/` as a tool that only tests and benchmarks load: it requires no module under `compiler/cemit/`, and no module under `src/` requires it.
    - `scripts/toolchain.pins` names the clang version the comparison uses, and the measurement refuses to report a clang number from any other version.
    - `pegraphstagetest` compiles its measured loops (`toggle`, `moves`, `branchy`, `sum`, `sums`, `cells` and `wsum`) with that `clang -O2` from the rendering of the same graph the owned backend compiles, without requiring `nupp.compiler.cemit.handlergraph`, and reports owned backend, clang and their ratio for each loop.
    - `docs/evidence/backend-quality/` records each loop through `cemit.handlergraph` and through the rendering in one paired run, and the two clang numbers agree within the run's margin.
  - [ ] `owned-runtime-accept` Accept the owned runtime's measured difference (**MANUAL**)
    - A person ticks this task on the phase PR once the owner accepts the differences from the generated-C runtime that `docs/evidence/backend-quality/` records.
  - [ ] `owned-runtime-seed` Publish a core seed built without generated C (**MANUAL**)
    - Door: one-way: publishes the core seed release that `scripts/toolchain.pins` names.
    - The `STAGE0_CORE_URL_*` lines in `scripts/toolchain.pins` name a core seed whose runtime the owned backend built, and its first stage builds with no generated C.
  - [ ] `delete-cemit` Delete generated C
    - Door: one-way: removes `scripts/core-c` and the `--c-runtime` option of `scripts/core-bridge`, and the generated-C runtime that seeds before `owned-runtime-seed` build with.
    - `compiler/cemit/`, `scripts/core-c` and the `--c-runtime` bridge option are gone, and `nupp fixpoint` is byte-identical from the new seed.
    - With `compiler/cemit/` gone, `pegraphstagetest` still compiles its measured loops with the pinned `clang -O2` from `clang-comparison`'s C rendering of the same graph and reports the clang column for each.
- [ ] `gpu-map-kernels` Emit GPU map kernels from the core lowering (**PHASE**)
  - The kernel emitter deleted with the legacy lowerer (`compiler/gpu/`, `vm/kernels.nupp`) is rebuilt as a WGSL emitter over the evaluator's graph of a map kernel, and no path builds a kernel from `functiongraph`.
  - The emitter emits WGSL only. SPIR-V stays an intake format for modules a user supplies, and nothing emits it.
  - The emitter reads the evaluator's graph before the graph stage and before `vectorize`, so no pass of either has rewritten it.
  - Kernel elements are `int32`, `uint32`, `float32`, `bool` and the float vectors of two, three and four lanes. The emitted entry points are compute entry points. Vertex and fragment entry points are the follow-on phase that the [graphics design](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders) names.
  - A verifier profile for the GPU target refuses `int64`, `float64`, tagged values, calls that were not inlined, raises and allocation, each with a diagnostic at the source position, and a test covers each refusal.
  - The emitted module declares explicit bind groups and one entry point for each stage. The positional slots of `compileGenerated` and `bindKernel` are a compatibility form expressed over those bind groups.
  - A test runs a generated shader on a device and compares every output element with the kernel's CPU definition.
  - The counted-loop differential recorded under `bench/wgpu-spike/results/counted-loops/` runs as a test: the cases of `bench/wgpu-spike/typed/counted.nupp`, nested loops and both signed extremes among them, agree with the CPU, its refused forms are positioned refusals, and the loop completion flag stays outside the `continuing` block. The emitter declares one maximum loop nesting depth as a named constant, a test at that depth agrees with the CPU, and a test one level deeper is a positioned refusal.
  - `gpu-conformance` passes on Linux and Windows.
  - The [graphics plan](../graphics/graphics-surface/graphics-surface.md) is a consumer: its typed shader interfaces and shader entry points build on this emitter.
- [ ] `vector-x86-64` Select the vector operations on x86-64 (**PHASE**)
  - The owned backend's x86-64 target selects the graph stage's vector operations (load, splat, lane-wise binary and reduction) with SSE2, each form has golden encoding data, and the Win64 C boundary saves the vector registers its convention names.
  - The `vectorize` pass runs on x86-64, and the scalar corpus and generated programs agree with the interpreter with the pass on and off on Linux x64 and Windows x64.
  - `pegraphstagetest`'s `wsum` on x86-64 is no slower than the pinned `clang -O2` on the same graph, measured through `clang-comparison`'s rendering, and `docs/evidence/backend-quality/` records the run.
- [ ] `vector-loop-shapes` Vectorize float reductions, map loops and the other integer reductions (**PHASE**)
  - The graph stage's vector operations gain float64 lanes and a store that `graph.verify` checks, and the owned backend selects them on ARM64 and x86-64.
  - The `vectorize` pass rewrites an innermost counted loop that stores an element-wise result of contiguous arrays into a contiguous array. It proves the destination does not overlap a source or guards on it at loop entry, and a test with overlapping arrays gets the scalar loop's result.
  - It rewrites integer reductions by wrapping sum over 8, 16 and 32-bit elements and by `and`, `or`, `xor`, minimum and maximum.
  - It rewrites a float64 sum only where a named relaxation contract permits reassociation. Without one the loop stays scalar, and a test shows its result is bit-identical with the pass on and off.
  - The scalar corpus and generated programs agree with the interpreter with the pass on and off, with empty arrays, lengths that leave a remainder, NaN and signed zero among the cases.
  - `pegraphstagetest` has one workload for each shape, and each is no slower than the pinned `clang -O2` on the same graph through `clang-comparison`'s rendering.
- [ ] `simd-native-route` Compile explicit `nupp.simd` values to the vector operations (**PHASE**)
  - Operations on explicit `nupp.simd` values reach the graph stage as its vector operations, for the integer and float lanes the standard surface declares, and the owned backend selects them on ARM64 and x86-64.
  - Compiled code calls the scalar lane runtime (`src/nupp/compiler/vm/scalarlanes.nupp`) only for an operation or width the target does not select. A test lists those and shows that compiled code for every other operation makes no such call.
  - Compiled and interpreted runs of the suites under `tests/integration/simd/` agree bit for bit, and the interpreter keeps the scalar lane runtime.
  - A float operation is never reassociated or contracted unless a named relaxation contract permits it, and a test compares lane results with the scalar operations in their documented order.

### Specialized JIT

- [ ] `pe-specialization` Speculate on call targets, keep run-time Lua interpreted and fuse generators (**PHASE**)
  - [ ] `call-target-speculation` Speculate on call targets in typed code
    - A typed call site, interface site or method call whose profile shows one or a few targets compiles to guarded direct calls that the graph stage inlines, and a failed guard takes the dynamic call or exits to the interpreter.
    - Values typed `any` and Lua compiled at build time get no tag, shape or metamethod guards, and `bench/jit/results.md` records guard counts by kind on a typed corpus and a Lua corpus.
  - [ ] `plugin-invalidation` Invalidate compiled code when loaded code breaks its assumptions
    - A compiled function records the call targets it assumed or inlined. A test under `nupp run --watch` hot-reloads one of them at `debug.reload.poll()`: the compiled function is invalidated, frames running it exit to the interpreter at the same pc with the same values, and the function compiles again once it is hot.
    - A hot reload that replaces no recorded target invalidates nothing.
  - [ ] `runtime-lua-interpreted` Keep Lua loaded at run time in the interpreter
    - Chunks from `load`, `loadstring`, `loadfile` and `dofile` run interpreted under `NUPP_CORE_JIT=1`, their hot loops request no compilation, and their results match the no-JIT run.
  - [ ] `generator-fusion` Fuse generators through inlining and escape analysis
    - Compare yielded values, cleanup and suspension under fused and unfused execution.
- [ ] `osr-background-jit` Enter compiled code on the stack and measure the JIT goals (**PHASE**)
  - [ ] `osr-entry` Enter compiled code on the stack
    - Validate on-stack entry, invalidation and recovery.
    - A test enters compiled code at a loop back edge of a running interpreter frame, invalidates it, and recovers to the interpreter at the same pc with the same frame values.
  - [ ] `jit-goals` Measure the JIT and ahead-of-time code against the performance goals
    - `bench/jit/results.md` records the warmed typed workloads the runtime plan names, JIT-compiled and built ahead of time, beside `clang -O2` builds of the same algorithms and at least one production JIT for a statically typed managed language and one for a dynamic language, each named with its version, and names the cause of each gap against the [performance goals](#performance-goals).
