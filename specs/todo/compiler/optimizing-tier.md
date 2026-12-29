---
category: Compiler
---

# Ahead-of-time optimization

Development and release use the same Nupp backend. The optimizer spends
more time on release builds without changing the execution model.

```text
typed graph -> proven simplifications -> target selection -> native artifact
```

## Requirements

- R1. Start from verified typed IR and preserve every exceptional edge.
- R2. Preserve logical identities, cleanup and snapshot resume points.
- R3. Exclude runtime compilation and speculative recovery.
- R4. Verify each optimization independently on both supported targets.
- R5. Reuse compiled code only while its assumptions hold.
- R6. Keep supported native sections readable during migration.

## Design

### Passes

Use existing graph passes where they preserve typed semantics. Fold
constants, devirtualize proven calls, inline small bodies, propagate
ranges and remove redundant bounds checks. Scalar replacement and claim
elision require alias and lifetime proofs. Check vector tails, overlap,
float order and failures against the original graph. Do not move work
across a poll or observable release without proof.

### Speculation and recovery

An uncertain call retains its ordinary dynamic dispatch. Release code
has no speculative guards or deoptimization path. Capture materializes
each logical identity once. A suspended inline chain restores through
the [portable frame schema](../../design/planning/rewrite-core/typed-bytecode.md#canonical-suspended-frame).

### Register allocation

Use target constraints, live ranges and call clobbers to place values.
Preserve the values an exit needs in locations the target map describes.
No slot number or register belongs in a save. Check register pressure
and spill costs on real compiler and server functions.

### Static arguments

Key specializations by declaration, semantic inputs and static argument
values. Bound expansion. Record the bodies and summaries an inliner
consumes for incremental invalidation.

### Ahead-of-time code

Both profiles go through [native code](native-code.md). The optimizer
can maintain private derived graphs and pass-specific tables. No such
representation becomes a second portable image. Checked tasks preserve
the record of work on the existing compiler.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_opt_graph["opt-graph Optimize verified IR before selection"]
    opt_typed_graph["opt-typed-graph Give the graph flat storage and typed parameters (R1)"]
    opt_builders["opt-builders Generate a builder from each handler (R1)"]
    opt_graph_differential["opt-graph-differential Check passes on generated typed functions (R1, R4)"]
  end
  subgraph phase_opt_scalar_passes["opt-scalar-passes Apply scalar passes to typed functions"]
    opt_ir_proofs["opt-ir-proofs Preserve effect and ownership ordering (R2)"]
    opt_pass_check["opt-pass-check Check each pass on random graphs (R4)"]
    opt_gvn["opt-gvn Number values globally and move code (R4)"]
    opt_licm["opt-licm Hoist loop-invariant code (R4)"]
    opt_rce["opt-rce Eliminate the range checks refinements leave and check each removal (R4, R12)"]
  end
  subgraph phase_opt_escape_and_vectors["opt-escape-and-vectors Check scalar replacement and vectorization"]
    opt_logical_frames["opt-logical-frames Materialize only what the continuation needs"]
    opt_slp["opt-slp Vectorize straight-line code by superwords (R4)"]
    opt_loop_vectorize["opt-loop-vectorize Run the loop vectorizer on tier 2 graphs (R4)"]
    opt_retarget_specs["opt-retarget-specs Rewrite the vectorization and register allocation specs against tier 2's graph"]
  end
  subgraph phase_opt_aot["opt-aot Compile optimized artifacts"]
    opt_native_output["opt-native-output Exercise both owned targets (R3, R5)"]
    opt_native_format["opt-native-format Define and load the native code section (R6)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_native_code[["spec native-code"]]
  opt_typed_graph --> opt_builders
  opt_builders --> opt_graph_differential
  opt_graph_differential --> opt_ir_proofs
  opt_ir_proofs --> opt_pass_check
  opt_pass_check --> opt_gvn
  opt_gvn --> opt_licm
  opt_licm --> opt_rce
  opt_rce --> opt_logical_frames
  opt_logical_frames --> opt_slp
  opt_slp --> opt_loop_vectorize
  opt_loop_vectorize --> opt_retarget_specs
  opt_retarget_specs --> opt_native_output
  opt_native_output --> opt_native_format
  spec_core_interpreter --> opt_graph_differential
  spec_native_code --> opt_native_output
```
<!-- /task-graph -->

## Tasks

- [ ] `opt-graph` Optimize verified IR before selection (**PHASE**)
  - [x] `opt-typed-graph` Give the graph flat storage and typed parameters (R1)
    - `vm/graphflat.nupp` keeps blocks, operations and arguments in flat arrays and block parameters default to typed classes, `graphflatverify.verify` refuses a typed value reaching a boxed parameter without `ANYBOX`, and the existing graph and backend tests pass.
  - [x] `opt-builders` Generate a builder from each handler (R1)
    - The generator writes a builder for every handler into `build/generated/`, and an in-process test builds the graph of every conformance function with one builder call per instruction per fact set.
    - A position reached with a fifth fact set takes the generic path, and a loop over dynamic data is never unrolled, each shown by an in-process test.
  - [ ] `opt-graph-differential` Check passes on generated typed functions (R1, R4)
    - Depends on spec: `core-interpreter`
    - Compare unoptimized IR with optimized results, errors, floating-point bits, observable stores, aliases and cleanup. Inject a wrong transform and show the test finds it.
- [ ] `opt-scalar-passes` Apply scalar passes to typed functions (**PHASE**)
  - [ ] `opt-ir-proofs` Preserve effect and ownership ordering (R2)
    - Exercise early exits, calls that retain a field, overflow, partial construction and a poll inside a loop. Check rejected and successful transformations.
    - Compare observable effects and cleanup before and after claim elision. Reject moving a last release past a weak observation, reordering a panic before a store or changing an unrelaxed floating-point result.
  - [x] `opt-pass-check` Check each pass on random graphs (R4)
    - The check makes small random tier 2 graphs, including blocks that branch to themselves, a store after a load a pass carries and words with bits set above a mask, and runs each before and after every pass tier 2 runs, applied alone, and after each backend's lowering, comparing the answer and the memory.
    - A pass added later joins the check through its registration, with no edit to the check, and seeds work as `interp-random-programs`' do, with a fixed range of their own in the nightly run.
    - It is a file under `tests/compiler/checks/` that stops at 60 s and fails below its floor, as [test-suite-reset](../testing/test-suite-reset.md#review-checks) says, and the PR body gives its time and case count in three runs, each at most 60 s.
  - [x] `opt-gvn` Number values globally and move code (R4)
    - An in-process test reads one load and one arithmetic value where the graph had two equal ones with no store between, and the conformance suite agrees with the interpreter with the pass on and off.
  - [x] `opt-licm` Hoist loop-invariant code (R4)
    - A value a loop does not change is computed in its preheader, read from the graph by an in-process test, and the conformance suite agrees with the interpreter with the pass on and off.
  - [x] `opt-rce` Eliminate the range checks refinements leave and check each removal (R4, R12)
    - A counted loop over a `Span<T>` indexed by its induction variable has no bounds check in its graph, and an index that leaves the span still panics at the same iteration, each in an in-process test.
    - Every access without a bounds check cites its fact, and the checker re-derives each one from the final graph of every conformance function and random graph. In-process tests move an access above its compare, widen its index and swap its span, and the checker refuses each.
- [ ] `opt-escape-and-vectors` Check scalar replacement and vectorization (**PHASE**)
  - [ ] `opt-logical-frames` Materialize only what the continuation needs
    - Save inside an inlined body with two aliases to one virtual object. Restore without an interpreter, continue and check the final release count.
    - Compare the portable continuation schema before and after inlining, scalar replacement and register allocation. Each required value has a location or an infallible reconstruction recipe. Removing one fails the map check.
  - [x] `opt-slp` Vectorize straight-line code by superwords (R4)
    - Isomorphic independent operations on adjacent memory become the graph's vector operations where the backend selects them, and the scalar corpus and generated programs give bit-identical results with the pass on and off, with NaN and signed zero among the cases.
  - [x] `opt-loop-vectorize` Run the loop vectorizer on tier 2 graphs (R4)
    - `pe/vectorize.nupp`'s reduction rewrite runs on tier 2's graph from `src/nupp/core/optimize/`, and `pegraphstagetest`'s `wsum` gives the scalar loop's result on both architectures.
  - [x] `opt-retarget-specs` Rewrite the vectorization and register allocation specs against tier 2's graph
    - Vectorization's `vector-loop-shapes` and `simd-native-route` and every open phase of x64-register-allocation name tier 2's graph operations and the `Backend` record's selection files, x64-register-allocation is re-scoped as the release allocator on both architectures, compared with `clang -O2` on the same graph, and the graph lint passes on both specs.
- [ ] `opt-aot` Compile optimized artifacts (**PHASE**)
  - [ ] `opt-native-output` Exercise both owned targets (R3, R5)
    - Depends on spec: `native-code`
    - Check linking, call conventions, preserved registers, relocations, errors and slow paths on ARM64 and x86-64. A changed inlined body invalidates its native callers. An incompatible target artifact is rejected.
  - [x] `opt-native-format` Define and load the native code section (R6)
    - Door: one-way: images persist the section's layout, and the runtime keeps decoding it until the pin moves past it.
    - The runtime admits an image with a native code section and still reads one without. Compiled code in it is found by its module's digest and its symbol, takes its relocations, and is entered where the first compiled tier's code is.
    - The section's code runs its bytecode instead where it was compiled for another machine, runtime or backend version, from another body, or on a body or type nothing has checked, and a chunk `load` reads never runs its own section, each in an in-process test.
    - No build writes a section.
