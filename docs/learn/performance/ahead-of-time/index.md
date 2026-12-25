---
order: 630
---

# Ahead-of-time compilation

A [GPU map kernel](gpu.md) applies the same operation to each element of a
span. Mark the function with `@gpu` and build a native binary with
`aot = "require"` and `nativeFeatures = {gpu = true}`. The build emits WGSL
and exports a kernel specification. Compile it against an `io.gpu` context,
bind the buffers, then dispatch it.

With `aot = "off"`, the default, the same function runs on the CPU.
Ordinary CPU functions need no annotation, including functions that use
[SIMD](simd-programming.md).

## Annotation guarantees

Put `@gpu` on a top-level local function. The checker rejects nested
functions, constructor calls and unsafe operations in its body, even when
you run it on the CPU. The GPU build also checks the element types, loop
bounds and span accesses. Each invocation reads and writes its own index.

See [GPU compute](gpu.md) for a complete map and [numeric semantics](numeric-semantics.md)
for the arithmetic rules.
