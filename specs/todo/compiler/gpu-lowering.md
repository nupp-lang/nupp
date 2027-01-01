---
category: Compiler
projected: true
---

# GPU lowering

## Design

The new compiler (`src/compiler/edit`) compiles a data-parallel subset of
Nupp two ways from one source: to WGSL compute shaders that run through
`io.gpu`, and to ordinary loops on the CPU. The CPU result is the
definition, and every kernel is tested against it.

This replaces the emitter of [GPU kernels](../../done/compiler/gpu-kernels.md),
which reads the old compiler's evaluator graph (`src/nupp/compiler/gpu/`) and
goes away with that compiler. The
[graphics design](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders)
builds its typed shader interfaces and shader entry points on this emitter
in place of that one. The
[GPU subset](../../design/planning/rewrite-core/language-core.md#deferred-decisions)
the owner accepted, plain data with no dynamic allocation, closures or
strings, is the subset here.

The second purpose is the compiler itself. A compiler pass written over
flat arrays in this subset is an ordinary Nupp function that the CPU route
compiles today. The same source can move to the GPU later without being
written twice. Nothing in this spec moves a pass. It makes sure the subset
can express one.

### What there is

Read at `main` `3f8f2608`.

| Part | Where | State |
| --- | --- | --- |
| Old emitter | `src/nupp/compiler/gpu/` (`lower`, `kernels`, `map`, `profile`, `verify`, `wgsl`) | Works for `@gpu` map functions on the old compiler. It cannot be reused: it reads the evaluator's graph. Its element table (`profile.nupp`) and its tests carry over as the contract |
| Runtime | `src/nupp/gpu/`, `src/nupp/runtime/provider/wgpu*.nupp`, `io.gpu` | Contexts, resident buffers, `bind`, `dispatch`, `download`, snapshots. Library code, kept as it is |
| Types in the new compiler | `typesyntax.nupp` | `i64`, `u8`, `boolean`, `string`, `Array`, `Map`, `HashMap`, `Span`, `bytes`, records and structs. No `i32`, `u32` or floats |
| Operators | `infix.nupp` | `+ - *`, `& \| ~ << >>` and the six comparisons. No division or modulo |
| Control | `statements.nupp` | `if`, `while` and `for`, nested to 16. `break` and `continue` are reserved and not parsed |
| Calls | `ir.nupp`, `machine.nupp` | Direct calls. No function values, varargs or `any`, none of which a kernel needs |
| Limits | `control.nupp` | 256 values, 256 blocks and 1,024 operations in a function |
| Targets | `native.nupp`, `machine.nupp` | ARM64 and x64 machine code. No text emitter |

### The integer gap

WGSL has `i32`, `u32`, `f32` and `bool`. It has no 64-bit integer and no
8-bit one. The new compiler's integers are `i64` and `u8`. So the first
task adds `i32` and `u32` with wrapping 32-bit arithmetic, and a kernel
that mentions `i64` is refused. Emulating `i64` in pairs of `u32` is not
done: it would make the GPU's numbers differ in cost from the CPU's for
no kernel that needs it. Indexes into flat arrays, which is what a
compiler pass holds, fit `u32`.

Integer-only kernels are enough for compiler passes. `f32` and its vectors
wait for floats in the new compiler and are the last phase.

### Loop structure

WGSL takes structured control flow only: `if`, `loop`, `break`,
`continue`. It has no jump to a label.

The new compiler has the structure and then drops it. Parsing records
every `if`, `while` and `for` in region rows (`regionrows.nupp`: a header,
an alternate and a finish for each region, counted in actions).
`sourcegraph.nupp` turns the actions and those rows into blocks and edges,
and the portable IR (`rows.Body`) keeps only `blocks` and `edges`. A loop
there is a back edge to a header block with parameters.

Every graph the front end can build is reducible, because the source has
no `goto` and `break` is not parsed. So there are two ways to give the
emitter its structure:

- Carry the region of each block beside the body: one more column, filled
  where `sourcegraph` already knows it. The emitter then prints regions
  and never searches the graph.
- Rebuild regions from dominators and back edges in the emitter.

This spec takes the first. It costs one column, keeps the emitter a single
walk, and a pass that rewrites blocks has to keep the column true, which
the verifier checks. Rebuilding is a search the front end already did.
When `break` and `continue` arrive they are exits of a named region, which
WGSL has directly.

### Kernels

A kernel is a function marked `@gpu`. Its parameters are spans and
scalars.

- A span parameter is a read-only `Span<T>` or an exclusive writable one.
  `T` is `i32`, `u32`, `boolean`, or a struct whose fields are those
  types. The struct's layout is WGSL's host-shareable layout, and the CPU
  uses the same one.
- A scalar parameter is `i32`, `u32` or `boolean`.
- The first writable span is the output. The kernel runs once for each of
  its elements, and an invocation writes only its own element.

There are two shapes.

- A **map** kernel reads element `i` of each input. Leading asserts tie
  every input's length to the output's, as the old emitter requires.
- A **gather** kernel reads any element of any input, with an index it
  computes. Every read carries a bounds proof from the compiler's bounds
  pass or is refused. A pass over a tree held in flat arrays, reading a
  node's parent or child by index, is this shape.

Inside a kernel: locals, arithmetic, comparisons, `if`, bounded `for` and
`while` up to a declared nesting depth, and direct calls to other `@gpu`
functions, which become WGSL functions. Refused, each with a diagnostic
at the source position: recursion, `i64`, `u8`, strings, arrays, maps,
allocation, a call to a function that is not `@gpu`, a failure that is not
proved away, suspension, and a write to any element but the invocation's
own.

### Routines made of kernels

A pass is rarely one kernel. Prefix sums, compaction and sorting take a
number of dispatches that depends on the input's length. The loop over
dispatches is ordinary Nupp on the CPU. Only the buffers stay on the
device between steps.

The library gives `scan` (an inclusive or exclusive prefix combination),
`compact` (keep the flagged elements, in order) and `sort` (by a `u32`
key, stable), each written as kernels and a driver, each with the same CPU
definition rule as any kernel. They are what a parallel lexer or a
parallel tree pass is built from.

### Buffers, dispatch and readback

The emitted module follows the old emitter's contract, so the runtime
does not change.

- Each span is one storage buffer in one bind group, read-only or
  read-write as declared. Scalars and the element count are one uniform
  block.
- One compute entry point for each kernel, with a fixed workgroup size.
  Dispatch covers the element count rounded up, and the entry point
  returns at once for an index past the count.
- Buffers stay resident between dispatches. Readback is `download`, and a
  routine reads back once, at its end.
- WGPU validates the module. A module it refuses is a compiler defect and
  is reported as one, not as a user error.

### The CPU route

The body of a kernel is a function of the element index. The CPU route
compiles that function with the ordinary backend and calls it in a loop
over the output. Nothing is written twice and no second emitter exists.

Because an invocation writes only its own element and reads only inputs,
the loop can be split across workers with no locking. That is allowed and
not required here.

The two routes agree bit for bit on integers. To hold that:

- `i32` and `u32` arithmetic wraps on both.
- A shift count is reduced modulo 32 on both.
- Evaluation order of reads is fixed by the source and kept by the
  emitter.
- No reduction is reordered. A routine that combines elements, such as
  `scan`, is defined for an associative operation and says so.

A differential test runs every kernel and routine both ways and compares
every output element.

### What this spec leaves out

- Vertex and fragment entry points and typed shader interfaces. The
  graphics design owns them. They build on `gpu-wgsl-emitter`.
- SPIR-V. It stays an intake format for modules a user supplies.
- Moving any compiler pass to this subset, or to the GPU.
- Atomics and writes to elements other than the invocation's own.
- 64-bit integers and 64-bit floats in kernels.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_gpu_narrow_integers["gpu-narrow-integers Add i32 and u32 to the new compiler"]
    gpu_narrow_integers["gpu-narrow-integers Add i32 and u32 to the new compiler"]
  end
  subgraph phase_gpu_region_column["gpu-region-column Keep each block's region beside the portable IR"]
    gpu_region_column["gpu-region-column Keep each block's region beside the portable IR"]
  end
  subgraph phase_gpu_wgsl_emitter["gpu-wgsl-emitter Emit WGSL for map kernels from the portable IR"]
    gpu_wgsl_emitter["gpu-wgsl-emitter Emit WGSL for map kernels from the portable IR"]
  end
  subgraph phase_gpu_cpu_route["gpu-cpu-route Run every kernel as a CPU loop and compare"]
    gpu_cpu_route["gpu-cpu-route Run every kernel as a CPU loop and compare"]
  end
  subgraph phase_gpu_gather_kernels["gpu-gather-kernels Accept gather kernels"]
    gpu_gather_kernels["gpu-gather-kernels Accept gather kernels"]
  end
  subgraph phase_gpu_routines["gpu-routines Add scan, compact and sort"]
    gpu_routines["gpu-routines Add scan, compact and sort"]
  end
  subgraph phase_gpu_retire_old_emitter["gpu-retire-old-emitter Delete the old compiler's GPU emitter"]
    gpu_retire_old_emitter["gpu-retire-old-emitter Delete the old compiler's GPU emitter"]
  end
  subgraph phase_gpu_float_kernels["gpu-float-kernels Accept f32 and its vectors"]
    gpu_float_kernels["gpu-float-kernels Accept f32 and its vectors"]
  end
  gpu_narrow_integers --> gpu_region_column
  gpu_region_column --> gpu_wgsl_emitter
  gpu_wgsl_emitter --> gpu_cpu_route
  gpu_cpu_route --> gpu_gather_kernels
  gpu_gather_kernels --> gpu_routines
  gpu_routines --> gpu_retire_old_emitter
  gpu_retire_old_emitter --> gpu_float_kernels
```
<!-- /task-graph -->

## Tasks

- [ ] `gpu-narrow-integers` Add `i32` and `u32` to the new compiler (**PHASE**)
  - `i32` and `u32` are accepted in signatures, locals, struct fields and as the element of `Span` and `Array`, with wrapping arithmetic, the bit operations and the comparisons.
  - A shift count is reduced modulo 32, and a test pins that on ARM64 and x64.
  - Mixing widths without a conversion is a diagnostic at the operator. Conversions to and from `i64` are explicit, and a narrowing one that can lose bits names what it does.
  - A struct of these fields has WGSL's host-shareable size and alignment, and a test compares each layout with the table in the old `gpu/profile.nupp`.
- [ ] `gpu-region-column` Keep each block's region beside the portable IR (**PHASE**)
  - A body carries, for each block, the region it belongs to and that region's kind (`if`, `else`, `while`, `for`), filled where `sourcegraph` builds the block.
  - The verifier refuses a body whose column disagrees with its edges: a back edge that does not target its loop's header, or a block reached from outside its region other than through the header.
  - Every pass that adds, removes or merges blocks keeps the column, and a test runs the verifier after each such pass.
  - The column is not part of native fragment identities, so machine code and cache keys are unchanged. A test compares the bytes of a build before and after.
- [ ] `gpu-wgsl-emitter` Emit WGSL for map kernels from the portable IR (**PHASE**)
  - `@gpu` on a function is accepted by the new compiler, and a `@gpu` function outside the subset in [Kernels](#kernels) is refused with a diagnostic at the source position of the offending operation. A test covers each refusal listed there.
  - The emitter reads the verified body and its region column after the bounds pass and before machine selection. It lives in its own module and imports nothing from `src/nupp/compiler`.
  - The module declares explicit bind groups, one storage buffer for each span, one uniform block for scalars and the count, and one compute entry point for each kernel, as [Buffers, dispatch and readback](#buffers-dispatch-and-readback) says.
  - The maximum loop nesting depth is one named constant. A kernel at that depth compiles, and one level deeper is a positioned refusal.
  - The compiled module exports the kernel specification `io.gpu` takes today, and the example in `docs/learn/performance/ahead-of-time/gpu.md`, rewritten with `u32` spans, runs unchanged against the runtime.
  - A test runs each generated shader on a device and compares every output element with expected values. It runs on the MacBook and in `gpu-conformance` on Linux and Windows.
- [ ] `gpu-cpu-route` Run every kernel as a CPU loop and compare (**PHASE**)
  - A kernel called on a target without a GPU, or through its CPU entry, runs its body once for each output element through the ordinary backend.
  - One differential harness runs a kernel both ways and compares every element. Every kernel test in this spec goes through it.
  - The harness's cases include both signed extremes, wrapping multiplication, shifts by 31, 32 and 33, an empty output, and an output whose length is not a multiple of the workgroup size.
  - The counted-loop cases the old emitter's tests hold (`bench/wgpu-spike/typed/counted.nupp`) pass through the harness.
- [ ] `gpu-gather-kernels` Accept gather kernels (**PHASE**)
  - A kernel may read any element of an input span by a computed index. The read compiles only with a bounds proof, and an unproved read is a diagnostic that names the index.
  - Input lengths that differ from the output's are passed in the uniform block, and binding checks them before dispatch.
  - A test kernel walks parent links in a flat tree for a bounded number of steps and agrees with the CPU on a tree of a million nodes.
  - Binding one allocation for reading and writing in a dispatch stays refused, as it is today.
- [ ] `gpu-routines` Add `scan`, `compact` and `sort` (**PHASE**)
  - Each routine is written in Nupp as kernels and a driver loop, keeps its buffers resident between dispatches, and reads back only what its caller asks for.
  - `scan` takes an associative `@gpu` function and is refused for one the compiler cannot call as a kernel function. `compact` keeps order. `sort` is stable on a `u32` key.
  - Each has a CPU definition and goes through the differential harness at lengths 0, 1, one workgroup, one more than a workgroup, and a million.
  - A worked example tokenizes a byte buffer widened to `u32` into token starts and kinds with these routines and agrees with a plain loop. It is a test of the subset, not a replacement for the compiler's lexer.
- [ ] `gpu-retire-old-emitter` Delete the old compiler's GPU emitter (**PHASE**)
  - `src/nupp/compiler/gpu/` and its uses in `tools/build` and `vm/graphverify` are deleted, and no path emits WGSL from the evaluator's graph.
  - Every kernel test the old emitter had either passes on the new one or is listed in this spec with the reason it was dropped.
  - [GPU kernels](../../done/compiler/gpu-kernels.md) and the graphics design's [Shaders](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders) section name this emitter.
- [ ] `gpu-float-kernels` Accept `f32` and its vectors (**PHASE**)
  - Waits on `f32` in the new compiler, which no spec schedules yet. This phase adds nothing to the front end.
  - Kernel elements and scalars may be `f32` and vectors of two, three and four `f32` lanes, with the layouts the old `gpu/profile.nupp` gives.
  - No float operation is reassociated or contracted on either route. The harness compares floats bit for bit for `+ - *` and comparisons, and a named tolerance applies only to operations WGSL does not define exactly, each listed.
  - A 64-bit float in a kernel is a positioned refusal.
