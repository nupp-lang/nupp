---
category: Compiler
---

# Native code

Nupp builds native applications and libraries ahead of time with its own
backend. The optional interpreter executes the same portable typed IR.

```text
source -> incremental checks -> typed SSA with ownership and continuations
                                |-> Nupp selector -> registers -> native code
                                |-> serialize -> verify -> interpret directly
```

## Requirements

- R1. One [portable IR](../../design/planning/rewrite-core/typed-bytecode.md)
  supplies every executor. There is no separate bytecode or reverse
  translation from VM instructions.
- R2. Nupp owns instruction selection, register allocation and encoding
  for ARM64 and x86-64 in development and release builds.
- R3. Applications never generate machine code while running. No JIT,
  stencil stitching, tier promotion, speculation or deoptimization.
- R4. A native package can omit the interpreter. Plugins, evaluation and
  debugging declare their requirements before loading code.
- R5. Native calls preserve inferred ownership and suspension. Durable
  snapshots resume across supported platforms and execution modes.
- R6. Reuse unchanged machine code safely, without a required daemon.
  The same inputs produce identical artifacts regardless of worker count.
- R7. Preserve stage-zero compatibility and prove self-hosting before
  retiring the old route.

## Design

### One graph

Extend the checked graph in
[programgraph](../../../src/nupp/compiler/vm/programgraph.nupp) and its
[flat representation](../../../src/nupp/compiler/vm/graphflat.nupp).
Preserve types, effect and alias summaries, field paths and failure edges
before any value becomes a machine location. Solve ownership first. Emit
initialization, transfers, borrows, releases and cleanup on every exit.
Assign logical suspension points before target-dependent rewrites.

The compiler and interpreter read the same [mapped tables][mapped].
Feed the selection pass from verified immutable rows by dense ID.
A transformation can build private working data for the functions
it changes. Track that work separately from loading. Keep relocations,
binding indices and native addresses out of the portable mapping.
The backend may derive disposable machine IR.
Neither register allocation nor execution introduces a second portable
language. The verifier also checks cached and imported functions.

[mapped]: core-interpreter.md#mapped-access

### Native lowering

Select from typed values. Use unboxed arguments and results, direct
calls where proven, caller storage for fresh aggregates and checked
indirect entries at dynamic boundaries. Remove an allocation only if
its identity, effects and all required claims survive. Emit code for
failure and cancellation even when the build includes no interpreter.

Both build profiles use the [owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md).
Development bounds optimization work per changed function. Release adds
inlining, loop and vector passes when their proofs hold. The target owns
layout, alignment, calling convention, relocations and register choices.
A platform assembler, linker or C library can remain a packaging input.
There is no production LLVM writer, LLVM release mode, Clang invocation
for Nupp function bodies or required LLVM comparison. A test-only external
comparison can measure code quality independently of the build.

### Suspension

Compute suspension through calls, waits and yields. A poll is no suspension point.
Ordinary source uses no `async` or `await`. A straight-line function with
no suspension point uses a normal native frame. A suspendable call can
return a status with its result. On suspension, save values needed after
that call and propagate the status to its callers. Each caller records
its own continuation and outstanding work before unwinding its physical
frame. No native stack is copied.

```text
run -> load -> read     run waits for load, load waits for read
save                    run #2, load #1, read #4
resume                  read #4 -> load #1 -> run #2
```

Generate native resume entries keyed by the semantic function revision,
point and schema. Materialize an inlined frame or virtual object at most
once. A native entry can restore a task without first entering an
interpreter. Cancellation drops the initialized result and remaining
claims once. Keep foreign callbacks outside a suspension boundary.
See [portable snapshots](../../design/runtime/portable-snapshots.md).

The verifier checks logical live types and obligations at a point.
The native location map describes how to recover those values from
this particular artifact. Generate it after register assignment and
keep it out of the portable section. Check coverage after inlining and
scalar replacement. See [continuations][continuations] for the transfer
of a partially initialized result.

[continuations]: ../../design/compiler/portable-ir-examples.md#continuations

### Ahead-of-time code

A native executable includes its required runtime helpers, stable entry
table, constants and resume schemas. Code that cannot be resolved statically
needs a checked dispatch path. Artifact identity includes the target and
ABI. Logical program identity excludes those details. Native-only packages
can strip IR bodies, retaining all reachable normal and resume entries.

A host may admit trusted, compatible prebuilt libraries under its platform
policy. It can include the IR interpreter to run verified portable modules.
Source evaluation additionally needs the front end. A runtime request
never invokes native lowering, even on a cache miss. Reject incompatible
code before initialization. Report a missing capability at package time
when known, otherwise at load time. The compiler can include the interpreter
for comptime without linking it into applications.

An edit can install a compatible artifact built outside the application.
Retain existing frames and the definitions they use. Validate changed
inlining and ownership assumptions as one transaction. Old frames finish
on their original code or migrate explicitly. A restricted host can use
a prebuilt interpreter. WebAssembly support requires its own compliant
target or interpreter host.

### Patched replay

Build candidate code outside the debugged process. Resolve the original
semantic revision on the destination and check the local artifact's
integrity, target, ABI and required features independently. Another
target can supply different machine bytes for the same revision.

The incremental dependency graph identifies inliners, specializations
and consumers of changed ownership, suspension and effect summaries.
Prepare all replacements and verify the entry table, live captures,
resume schemas and pending cleanup together. Stop affected tasks at a
safe point before publishing. If the active code would bypass an edit
or rely on stale facts, select an earlier point or refuse the candidate.

Use native entries to restore and replay the original prefix and
activate the prebuilt edit in a copy. Compare the result against the
edited IR at shared logical boundaries. A debugger with verified IR can
run in a separate process or on another machine. The native application
needs neither that component nor a compiler. See
[patched replay](../../design/runtime/patched-replay.md#native-verification)
for the comparison rules.

### Incremental builds

Key the portable graph by semantic inputs. Separately key native objects
by graph, consumed summaries, inlined bodies, target, ABI, CPU features,
profile and backend revision. Record relocations by symbol. Reuse other
objects and relink the affected output. Count linking and packaging in
edit-to-executable latency. A cache miss must never change the result.
See [incremental compilation](incremental-core.md).

### Cutover

Ship only after the compiler and language server run as native programs,
cross-host saves round trip and the seed can build a compatible successor.
Keep the supported old decoder until its last pinned consumer moves.
See [migration](../planning/rewrite-core.md#deletion-schedule) and the [bootstrap rules](../../../AGENTS.md#the-stage-zero-compiler).

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_native_graph["native-graph Lower verified functions directly"]
    native_input["native-input Connect the typed graph to both targets (R1, R2)"]
    native_continuations["native-continuations Generate native resume entries (R5)"]
  end
  subgraph phase_native_products["native-products Package applications and libraries (R2, R3, R4)"]
    native_profiles["native-profiles Use the same backend in both build profiles"]
    native_standalone["native-standalone Run with the interpreter omitted"]
    native_plugins["native-plugins Admit precompiled or interpreted plugins"]
  end
  subgraph phase_native_reuse["native-reuse Rebuild only affected units (R6)"]
    native_objects["native-objects Persist per-function artifacts and bindings"]
    native_reload["native-reload Install externally built replacements"]
  end
  subgraph phase_native_parity["native-parity Verify native applications (R5, R7)"]
    native_portable_resume["native-portable-resume Exchange saves between hosts"]
    native_self_host["native-self-host Run the native compiler and language server"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_nogc[["spec nogc"]]
  spec_incremental_core[["spec incremental-core"]]
  native_input --> native_continuations
  native_continuations --> native_profiles
  native_profiles --> native_standalone
  native_standalone --> native_plugins
  native_plugins --> native_objects
  native_objects --> native_reload
  native_reload --> native_portable_resume
  native_portable_resume --> native_self_host
  spec_core_interpreter --> native_input
  spec_nogc --> native_input
  spec_incremental_core --> native_objects
```
<!-- /task-graph -->

## Tasks

- [ ] `native-graph` Lower verified functions directly (**PHASE**)
  - [ ] `native-input` Connect the typed graph to both targets (R1, R2)
    - Depends on spec: `core-interpreter`
    - Depends on spec: `nogc`
    - Inspect the build graph and emitted calls. Neither target consumes bytecode or builds a graph from handlers. The compiler rejects a missing operation implementation.
    - Compile directly from mapped functions on both targets. Compare outputs with buffered and compiler-built views. The loader copies zero payload bytes. Account separately for machine IR and any mutable optimization tables.
    - Check history-enabled and ordinary builds. Exercise a shared update, raw store and vector write across a save and compare the portable deltas.
    - Run integer, float, aggregate, closure, generic, vector and foreign-call fixtures on ARM64 and x86-64. Compare results, errors, float bits and side effects with direct IR interpretation.
  - [ ] `native-continuations` Generate native resume entries (R5)
    - Exercise each outcome in the [continuation example](../../design/compiler/portable-ir-examples.md#continuations). Change register allocation and result layout between targets. Restore with the source artifact and its location map absent. Never register the wait twice.
    - Test inlining, partial results, cancellation, bound checks, an error after a call and an outstanding borrow. Compare identities and outstanding claims at each named point with the interpreter.
- [ ] `native-products` Package applications and libraries (R2, R3, R4) (**PHASE**)
  - [ ] `native-profiles` Use the same backend in both build profiles
    - Build and run the compiler, server and conformance fixtures with no LLVM tools available for Nupp lowering. Record external platform link dependencies separately.
  - [ ] `native-standalone` Run with the interpreter omitted
    - Inspect symbols and run native-only fixtures with the interpreter, IR bodies, compiler services and executable-memory generation absent. Exercise startup, dynamic dispatch, exceptions, cancellation and restore.
  - [ ] `native-plugins` Admit precompiled or interpreted plugins
    - Check trusted prebuilt modules, interpreted IR and checked source. A native-only host refuses IR-only input without effects. A restricted host runs a hot loop without generating code. Restore rejects an unavailable revision.
- [ ] `native-reuse` Rebuild only affected units (R6) (**PHASE**)
  - [ ] `native-objects` Persist per-function artifacts and bindings
    - Depends on spec: `incremental-core`
    - Renumber a type and function after a declaration edit. Rebind imports, constants and resume entries by stable identity. Keep the old generation valid for suspended frames and release it after its final reader exits.
    - Compare warm and fresh artifact bytes after body, ownership, static argument and ABI changes. Verify single and parallel builds. Measure changed functions and total elapsed time to runnable output.
  - [ ] `native-reload` Install externally built replacements
    - Reject a stale inliner or missing continuation before publication. Verify old and new readers across a successful replacement.
    - Prepare a body edit with an inlined copy, a specialized caller and changed ownership and suspension summaries. Omit each dependent in turn. Every partial set fails without changing a binding. A complete set switches future calls together.
    - Restore a compatible original on another target. Activate a prebuilt patch before the selected call with no interpreter or compiler linked. A suspended incompatible caller requires earlier activation or refusal. Check cancellation and one drop per claim in both copies.
- [ ] `native-parity` Verify native applications (R5, R7) (**PHASE**)
  - [ ] `native-portable-resume` Exchange saves between hosts
    - Run the [acceptance matrix](../../design/runtime/portable-snapshots.md#acceptance-matrix) including native-only hosts and both directions with interpreted IR. Transfer actual files and compare replay state and resource actions.
  - [ ] `native-self-host` Run the native compiler and language server
    - Compare diagnostics on the cold check and replies on repeated document edits, cancellation and close. Build with the pinned seed and run `nupp fixpoint --runtime core`. Record any capability the compiler itself needs for comptime.
