---
category: Compiler
projected: true
---

# Vectorization

## Design

Compiled code computes on several lanes at once. This is E6 of the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e6-simd).

`graph-vectorize` and `vector-x86-64` are done. They brought the first vector
operations to the graph and both backends, and `pe/vectorize.nupp`, which
goes with the core-form route.

The open phases work on tier 2's graph, which release builds use too. Its
[optimizing tier](optimizing-tier.md#passes) spec brings the two vector passes
these phases extend, so they wait on it. Tests build a small graph and read
what a pass left, as `vectorpassestest` does, and the random check
(`tests/compiler/checks/passes.nupp`) holds each pass and both backends to the
scalar results. No phase waits on a speed.

### What there is

| Part | Where | Holds |
| --- | --- | --- |
| Operations | `src/nupp/compiler/vm/graphflat.nupp`, kinds in `vm/graphsignatures.nupp` | `NativeVLoad`, `NativeVStore`, `NativeVPair`, `NativeVSplat`, `NativeVBinary` and `NativeVReduceI` over the kinds `int64x2` and `float64x2` |
| Rules | `vm/graphflatverify.nupp` | The kinds and lane operators each operation takes |
| Meaning | `backend/oracle.nupp`, `tests/compiler/checks/passgraphs.nupp` | What each lane gives, for the machine IR and for the graph |
| Lowering | `backend/nativevectors.nupp` | From the graph to the machine IR's vector instructions |
| ARM64 selection | `backend/arm64/memory.nupp`, `backend/arm64/encode.nupp` | NEON |
| x86-64 selection | `backend/x64/memory.nupp`, `backend/x64/encode.nupp` | SSE2 |
| Superwords | `src/nupp/core/optimize/superwords.nupp` | Two adjacent stores of a word and what they are made of become one vector's |
| Loops | `src/nupp/core/optimize/loopvectors.nupp` | A counted loop that sums an array of 64-bit integers, wrapping, runs through a vector loop first |
| Proof | `src/nupp/core/optimize/boundscheck.nupp` | Every lane of a vector access to a span is inside it |

A new lane kind or operator is one row in `vm/graphsignatures.nupp`, one in each
backend's table of lane encodings, and one in the oracle. Neither backend
falls back: a form it does not select is refused when the graph is lowered, so
a pass asks for nothing else.

### Rules every pass keeps

- A float operation is never reassociated or contracted unless a named
  relaxation contract permits it, and a float lane keeps the order of its
  operands, because that decides which NaN it gives.
- A loop pass leaves the scalar loop as it was and runs the vector loop ahead
  of it, so the scalar loop takes the last turns, the exit and any panic.
- A vector access cites the compare that covers its last lane, and the checker
  proves every lane from that citation without the pass's analysis.
- Memory operations move only past others whose addresses are known to be
  apart (`src/nupp/core/optimize/addresses.nupp`), and never past a call, a
  safepoint or a guard.
- A vector has nowhere to spill, and no call keeps one. A pass keeps no more
  than 12 live at once, and none across a call, until
  [register allocation](x64-register-allocation.md#design) gives them slots.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_graph_vectorize["graph-vectorize Vectorize integer reduction loops"]
    graph_vectorize["graph-vectorize Vectorize integer reduction loops"]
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
  spec_graph_stage[["spec graph-stage"]]
  spec_owned_backend_x86_64[["spec owned-backend-x86-64"]]
  spec_optimizing_tier[["spec optimizing-tier"]]
  graph_vectorize --> vector_x86_64
  vector_x86_64 --> vector_loop_shapes
  vector_loop_shapes --> simd_native_route
  spec_graph_stage --> graph_vectorize
  spec_owned_backend_x86_64 --> vector_x86_64
  spec_optimizing_tier --> vector_loop_shapes
```
<!-- /task-graph -->

## Tasks

- [x] `graph-vectorize` Vectorize integer reduction loops (**PHASE**)
  - Depends on spec: `graph-stage`
  - The graph stage has native-only vector operations (load, splat, lane-wise binary and reduction) that `graph.verify` checks, and the owned backend selects them with NEON on ARM64. The pass runs only for a target whose backend selects them.
  - A `vectorize` pass after `rotate` rewrites an innermost counted loop that reduces a contiguous integer array with a wrapping sum into a vector loop and a scalar remainder, and leaves every other loop as it was.
  - The scalar corpus and generated programs agree with the interpreter with the pass on and off, and a `wsum` workload in `pegraphstagetest` is no slower than `clang -O2` on the same graph.
- [x] `vector-x86-64` Select the vector operations on x86-64 (**PHASE**)
  - Depends on spec: `owned-backend-x86-64`
  - The owned backend's x86-64 target selects the graph stage's vector operations (load, splat, lane-wise binary and reduction) with SSE2, each form has golden encoding data, and the Win64 C boundary saves the vector registers its convention names.
  - The `vectorize` pass runs on x86-64, and the scalar corpus and generated programs agree with the interpreter with the pass on and off on Linux x64 and Windows x64.
  - `pegraphstagetest`'s `wsum` on x86-64 is no slower than the pinned `clang -O2` on the same graph, measured through `clang-comparison`'s rendering, and `docs/evidence/backend-quality/` records the run.
- [ ] `vector-loop-shapes` Vectorize float reductions, map loops and the other integer reductions (**PHASE**)
  - Depends on spec: `optimizing-tier`
  - `loopvectors.nupp` rewrites an innermost counted loop that stores an element-wise result of contiguous arrays into a contiguous array, with `NativeVLoad`, `NativeVBinary` and `NativeVStore`. It proves the destination does not overlap a source, or tests for it in the block ahead of the vector loop, and a test with overlapping arrays gets the scalar loop's result.
  - It rewrites integer reductions by wrapping sum over 8, 16 and 32-bit elements and by `and`, `or`, `xor`, minimum and maximum. The lane kinds and operators these need are rows in `vm/graphsignatures.nupp`, selected in `backend/arm64/memory.nupp` and `backend/x64/memory.nupp`, each with golden encodings.
  - It rewrites a float64 sum only where a named relaxation contract permits reassociation. Without one the loop stays scalar, and a test shows its result is bit-identical with the pass on and off.
  - `boundscheck.nupp` proves every lane of each new form over a span, and refuses it with its margin one short.
  - The random check draws each shape, with empty arrays, lengths that leave a remainder, NaN and signed zero among the cases, and agrees with the scalar loop with the pass on and off on both architectures.
  - The backend comparison has one workload for each shape, rendered from the same graph by `src/nupp/core/stencils/render.nupp` for the pinned `clang -O2`. Its speed is recorded and stops nothing.
- [ ] `simd-native-route` Compile explicit `nupp.simd` values to the vector operations (**PHASE**)
  - Operations on explicit `nupp.simd` values reach tier 2's graph as its vector operations, for the integer and float lanes the standard surface declares, and `backend/arm64/memory.nupp` and `backend/x64/memory.nupp` select them. A width the target has no register for is several vectors.
  - Compiled code calls the scalar lane runtime (`src/nupp/compiler/vm/scalarlanes.nupp`) only for an operation or width the target does not select. A test lists those and shows that compiled code for every other operation makes no such call.
  - Compiled and interpreted runs of the suites under `tests/integration/simd/` agree bit for bit, and the interpreter keeps the scalar lane runtime.
  - A vector a program holds across a call or under pressure is kept, in a spill slot of its own size that `backend/allocationcheck.nupp` checks.
  - A float operation is never reassociated or contracted unless a named relaxation contract permits it, and a test compares lane results with the scalar operations in their documented order.
