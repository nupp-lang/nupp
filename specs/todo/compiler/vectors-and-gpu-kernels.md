---
category: Compiler
projected: true
---

# Vectors and GPU kernels

## Design

This work adds vector operations to the graph stage and the owned backend,
and rebuilds the GPU kernel emitter. The stages are E6 of the
[owned backend](../../design/compiler/partial-evaluation-compiler/nupp-owned-backend.md#e6-simd).

`gpu-map-kernels` reads the evaluator's graph before the graph stage, so it
needs no other spec.

`graph-vectorize` vectorizes one loop shape on ARM64, after the
[graph stage](graph-stage.md#design). `vector-x86-64` selects the vector
operations on x86-64, after the
[x86-64 backend](owned-backend-x86-64.md#design). `vector-loop-shapes` adds
float reductions, map loops and the other integer reductions, and
`simd-native-route` compiles explicit `nupp.simd` values to the same
operations.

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

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
    gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
  end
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
  gpu_map_kernels --> graph_vectorize
  graph_vectorize --> vector_x86_64
  vector_x86_64 --> vector_loop_shapes
  vector_loop_shapes --> simd_native_route
  spec_graph_stage --> graph_vectorize
  spec_owned_backend_x86_64 --> vector_x86_64
```
<!-- /task-graph -->

## Tasks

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
- [ ] `graph-vectorize` Vectorize integer reduction loops (**PHASE**)
  - Depends on spec: `graph-stage`
  - The graph stage has native-only vector operations (load, splat, lane-wise binary and reduction) that `graph.verify` checks, and the owned backend selects them with NEON on ARM64. The pass runs only for a target whose backend selects them.
  - A `vectorize` pass after `rotate` rewrites an innermost counted loop that reduces a contiguous integer array with a wrapping sum into a vector loop and a scalar remainder, and leaves every other loop as it was.
  - The scalar corpus and generated programs agree with the interpreter with the pass on and off, and a `wsum` workload in `pegraphstagetest` is no slower than `clang -O2` on the same graph.
- [ ] `vector-x86-64` Select the vector operations on x86-64 (**PHASE**)
  - Depends on spec: `owned-backend-x86-64`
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
