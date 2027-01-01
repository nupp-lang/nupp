---
order: 637
---

# GPU compute

A native binary target with `aot = "require"` compiles
`@gpu` map functions to WGSL. The compiled module exports a
typed kernel specification that dispatches through `io.gpu`.

```nupp
local span = bytes.span

@gpu
local function offsetKernel(exclusive output: span.WriteSpan<uint32>, borrows input: span.Span<uint32>, extra: uint32): nil
    assert(#output == #input)
    for index = 1, #output do
        output[index] = input[index] + extra
    end
end

export const offset = offsetKernel
```

## Resident buffers

Use `kind = "binary"`, `stub = "nupp"`, `aot = "require"`, and
`nativeFeatures = {gpu = true}` in the build target. Bind buffers in the
declared span order, then pass scalar uniforms to `dispatch`.
For a boolean buffer, use `ffi.typeof<boolean>()` as the element witness.
Pass it directly to `table.Array.alloc` for host storage and as
`Type<boolean>` to `context:buffer` for resident storage.

```nupp:fragment
import io.gpu.device
import kernels

local array = table.Array
local context = device.open()
local input = context:buffer(array.uint32, 1024)
local output = context:buffer(array.uint32, 1024)
local source = array.scalar(array.uint32, 1024)
local result = array.scalar(array.uint32, 1024)

context:upload(input, source:read())
local kernel = kernels.offset:compile(context)
local binding = kernel:bind(output, input)
binding:dispatch(5)
context:download(output, result:write())
```

`download` waits for the GPU and copies the result. To choose where to wait,
use `enqueuedownload`, `synchronize`, and `readdownloaded` separately.
Intermediate buffers can stay resident between dispatches. Buffers and kernels
borrow their context. A binding borrows its kernel and binds live buffers.
`device.available()`, from `import io.gpu.device`, checks whether a device can open.

## Buffers in snapshots

A [snapshot](../../runtime/data/snapshot-policies.md#gpu-buffers) of a program
saves its GPU context, kernels, bindings and buffers. A buffer's contents are
read back, unless the program chooses `nupp.snapshot.recompute` or
`nupp.snapshot.lose` for it. A browser cannot save GPU resources yet.

## Map kernels

A kernel runs one invocation per element of a writable span. Each invocation
can access only its own element. Leading `assert(#output == #input)` checks
connect every other span to the primary output, and binding checks the counts
before dispatch. The current element types are `int32`, `uint32`, `float32`,
`boolean`, and vectors of two, three or four `float32` lanes. Boolean spans
keep one byte per element. Ordinary scalar floating-point arithmetic requires
binary64 and is refused in a GPU kernel.

Within a lane, a counted loop takes an implicit step of one and signed
`int32` bounds. The bounds are evaluated once, left to right. Empty ranges,
`break`, `continue`, and a final iteration at the upper `int32` endpoint
follow the CPU definition. A lane can nest counted loops four levels deep.

A target with `aot = "off"` keeps the ordinary CPU function value.

## Tensor layouts and fixed-width storage

`Context:tensor(element, shape)` allocates dense row-major storage.
`io.gpu.Layout(shape, strides, offset?)` validates and copies a layout without
allocating device storage. Its `:subview`, `:transpose`, `:broadcast`, and
`:asstrided` methods return new layouts and leave the original unchanged.

```nupp
local rows = io.gpu.Layout({4, 4}, {4, 1})
local column = rows:subview({0, 2}, {4, 1}):transpose({2, 1})
assert(column.count == 4)
```

`buffer:view(layout)` applies a layout while preserving the buffer element
type. Host transfers and map bindings require dense layouts. One allocation
cannot be bound for both reading and writing in a dispatch, even through
disjoint views.

A dense Boolean view can bind at any byte offset. For a direct host copy,
the start must be four-byte aligned, and the length must be a multiple of
four unless the view reaches the end of its allocation.

## Inspection and limits

WGPU validates the emitted WGSL and translates it for the selected adapter.
A kernel can use checked scalar control flow and its declared storage.
Allocation, suspension, and dynamic calls receive diagnostics at the source
operation.

## Native GPU costs

Set `NUPP_GPU_COSTS` to a JSONL path when starting an application. For benchmark
forks, `nupp bench --gpu-costs DIRECTORY` allocates a separate file per case,
fork, and comparison candidate.

The provider records host API time as `hostMs`. On adapters with usable
timestamp queries, `kernelExecution.gpuMs` measures the compute pass on the
device. Join the execution record to its dispatch by `context` and
`dispatch`. The provider resolves queries at synchronization and reports
unavailable device measurements as `gpuMs: null`. Collect instrumented runs
separately from uninstrumented comparisons because recording incurs overhead.
