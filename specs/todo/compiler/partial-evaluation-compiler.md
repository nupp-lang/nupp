---
repo: nupp
category: Compiler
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
| A hot function and its profile, at run time | Speculative graphs with exits: the JIT | The planned typed, metamethod, shape and OSR tiers |
| Only the opcode | One graph per handler: the interpreter | Hand-maintained handler semantics |

The output is always the shared [semantic graph](single-ir-cfg/single-ir-cfg.md#design).
Below it nothing changes: graph passes, generated C for ahead-of-time code
and the [owned backend](single-ir-cfg/nupp-owned-backend.md#design) for
run-time code.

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
   structured region identities `cfg-structured-regions` requires. It knows
   nothing about Nupp's semantics.
4. **Policy.** Decides unrolling, inlining, specialization and
   generalization within deterministic code and work budgets, with one
   profile each for build-time compilation, the JIT and compile-time
   evaluation. The same inputs make the same decisions on every host, so
   `nupp fixpoint` stays byte-identical.
5. **Specialization cache.** Keyed by function, the pattern of known
   arguments, and the body and dependency identities that
   [shared incremental compilation](shared-incremental-compiler.md#design)
   uses. It gives polyvariance, makes termination structural, and makes
   repeated compile-time work cheap. Compile-time results are not reusable
   merely because a process stays alive.

### Decisions

1. **The definitional interpreter is the canonical semantics.** Handlers,
   compiled tiers, exits and the loader's admission tables derive from it.
   [Runtime contracts 5.3](../runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)
   and [frames and calls](../runtime/core-design-frames-and-calls.md#design)
   are amended to say so. Equivalence with today's handlers is a migration
   gate, not a permanent obligation.
2. **The graph stays the only semantic IR.** The core form is desugared
   input to the evaluator: nothing optimizes it, caches it as a contract or
   reads it below the evaluator.
   [Allocation elimination's Decision 3](../performance/nupp-allocation-elimination.md#design)
   holds unchanged.
3. **The evaluator does not optimize.** It emits straightforwardly. Dead
   code, redundancy and escape analysis stay graph passes. Partial escape
   analysis is the [allocation-elimination](../performance/nupp-allocation-elimination.md#design)
   pass over evaluator output. Tracking field values inside the evaluator is
   added only where a measured function shows the graph pass cannot reach
   the same result.
4. **The loader runs the same evaluator.** Loader-derived bytecode stays
   authoritative and cached bytecode still matches fresh derivation byte for
   byte, because derivation is the same deterministic evaluator with the
   same policy profile.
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
   target. Speculation guards are not admissions in the
   [constrained-types](../language/constrained-types.md#design) sense: they
   never change which programs are accepted or how they fail.
8. **Compile-time evaluation keeps today's language.** All-known evaluation
   replaces `comptime/` with its current refusals intact: no records,
   construction or function definition (`NUPP2421`, `NUPP2130`, `NUPP2411`).
   Module initializers never run at build time. Lifting either is a language
   change with its own spec.
9. **Specialize on what the contracts name.** Generic functions monomorphize
   per instantiation, as the runtime contracts require; erased associated
   types stay erased and are never tested. Virtual objects count as
   allocated for snapshot allocation counters, and materialization marks
   them dirty, so counters and dirty tracking agree across tiers.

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
  at safepoints. Frames stay in arenas and continuations stay logical. Raises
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
- **Second projection for the JIT.** Build-time evaluation of per-construct
  templates removes the evaluator's own overhead from run-time compilation.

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
time. A construct moves when its graphs verify, its results agree with the
lowerer and with interpretation, its graphs are no larger, and its compile
time is no slower, all on the same corpus. The lowerer's handling of a
construct is deleted when the evaluator owns it, so a pause at any point
leaves both halves working.

## Tasks

### Evaluator foundation

- [ ] `pe-core-form` Desugar checked syntax into the typed core form
  - The core form covers the spike subset plus `for` loops and method calls, with variables numbered by checker definitions and type and effect facts attached.
  - A test interprets the core form of each corpus function with every input known and matches the shipped interpreter's results.
- [ ] `pe-builder` Build graphs with on-demand SSA construction
  - Block parameters exist only for values read in or after the block, every graph passes `graph.verify`, and the structured region identities `cfg-structured-regions` names are emitted.
  - Builder time grows linearly with emitted instructions on generated functions of increasing size.
- [ ] `pe-scalar-semantics` Evaluate scalar core constructs
  - Integers, floats and booleans fold with the runtime contracts' exact numeric rules, including wrapping, signed zero and mixed comparisons.
  - Locals, branches, loops, calls and recursion produce graphs no larger than `functiongraph`'s on the scalar corpus, and agree with interpretation and with `functiongraph`.
- [ ] `bounded-specialization` Add the policy layer and specialization cache
  - Unrolling, inlining and specialization stay within deterministic code and work budgets and fall back to residual code when a budget is exhausted.
  - Cache keys include body and dependency identity, two builds of the same input are byte-identical, and inlined calls still charge the per-call budget.
- [ ] `pe-program-generator` Generate random programs for differential runs
  - Generated core programs run through interpretation, the evaluator and reference Lua 5.5 where they are in the Lua subset, and a failure shrinks to a minimal committed case.

### The compiler

- [ ] `pe-compile-records` Compile records and tables through the evaluator
  - Record and table construction, field access and method calls lower through the evaluator, and the allocation-elimination graph pass removes non-escaping objects from its output.
  - Identity, aliasing, insertion order and barriers match the runtime contracts under collect-at-every-allocation stress.
- [ ] `pe-compile-closures-errors` Compile closures, errors and cleanup through the evaluator
  - Closures, captures, `error`, `pcall`, `defer` and metamethod dispatch lower through the evaluator and agree with `functiongraph` and interpretation, including error order.
- [ ] `pe-compile-suspension` Compile suspension and coroutines through the evaluator
  - Parks, resumes and coroutines lower through the evaluator, and a park inside inlined code materializes every logical frame first.
- [ ] `numeric-loop-specialization` Specialize statically known numeric loops
  - Eliminate unreachable arms using checked facts and preserve overflow, zero-step diagnoses and exact numeric behavior.
- [ ] `derived-aot` Self-build the compiler through the evaluator
  - Every function lowers through the evaluator, `functiongraph` is deleted, and the loader derives authoritative bytecode with the same evaluator and policy.
  - `nupp fixpoint` is byte-identical from the pinned stage-zero image, and self-build time is within 5% of the generated-C baseline in the native core landing receipt.
- [ ] `pe-comptime` Replace compile-time evaluation with all-known evaluation
  - `comptime/` evaluation runs through the evaluator with the current refusals and diagnostics unchanged, and module initializers never run at build time.

### The interpreter

- [ ] `residual-loader` Validate residual template loading
  - Check template operands, provenance, layouts and recovery descriptors before publishing executable code.
- [ ] `residual-graphs` Derive interpreter handlers from the definitional interpreter
  - Each handler's graph comes from evaluating its opcode with every operand unknown, and runs through generated C.
  - Derived handlers agree with the shipped handlers on the full suite and are no slower on the native comparison suite before the shipped handlers are deleted.

### The JIT

- [ ] `baseline-tier` Build a baseline tier from build-time templates
  - Per-construct templates are evaluated at build time and stitched at run time, with frames, roots, exits and suspensions intact.
  - Report compile latency per instruction and run time against the interpreter and generated C.
- [ ] `typed-hot-code` Compile typed hot code with guards and exits
  - Measure guards and uncommon exits using representative shapes and fallback paths.
- [ ] `metamethod-specialization` Specialize metamethod and contract sites
  - Guard on observed identity and invalidate when assumptions change. Cover dynamic fallback.
- [ ] `shape-probes` Verify compiled shape probes
  - Keep probes valid across mutation, replacement and collection.
- [ ] `generator-fusion` Fuse generators through inlining and escape analysis
  - Compare yielded values, cleanup and suspension under fused and unfused execution.
- [ ] `osr-background-jit` Evaluate guarded inlining and background JIT
  - Validate on-stack entry, publication, invalidation and recovery. Measure scheduling cost and generated code separately.
