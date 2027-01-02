---
category: Compiler
projected: true
---

# GPU kernels

## Design

`gpu-map-kernels` rebuilds the GPU kernel emitter over the evaluator's
graph, in the design of the
[partial-evaluation compiler](partial-evaluation-compiler.md#design). It
reads that graph before the graph stage, so it needs no other spec. The
[graphics design](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders)
was written to build on its emitter.

The emitter in use is the one
[GPU lowering](../../todo/compiler/gpu-lowering.md) builds, in
`src/compiler/gpu/`. It reads a lane parsed from source, not the
evaluator's graph, emits vertex and fragment entry points beside compute
ones, and is what the graphics design builds on. The emitter this spec
built is deleted by that spec's last phase.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
    gpu_map_kernels["gpu-map-kernels Emit GPU map kernels from the core lowering"]
  end
```
<!-- /task-graph -->

## Tasks

- [x] `gpu-map-kernels` Emit GPU map kernels from the core lowering (**PHASE**)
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
