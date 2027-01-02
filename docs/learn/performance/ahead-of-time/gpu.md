---
order: 637
---

# GPU compute

A function marked `@gpu`, `@vertex` or `@fragment` compiles to a WGSL
shader. The same source has one meaning on the CPU, and every shader is
tested against it.

This page describes those functions as the replacement compiler
(`src/compiler/edit`) reads them. That compiler parses them, checks them
and prints their shaders, and the runtime binds and dispatches the
result. It does not build a program yet, so
[a program cannot call one of these functions today](#what-does-not-work-yet).
Until it does, `nupp build` compiles the
[earlier form of `@gpu`](#what-nupp-build-compiles-today).

## Kernels

A kernel is a `@gpu` function. Its parameters are spans and scalars, and
one span is `exclusive`: the output. The body is one loop over the
output, and each turn of it writes only its own element.

```nupp:fragment
@gpu
export function brighten(exclusive out: Span<u32>, pixels: Span<u32>, amount: u32): nil
    assert(#out == #pixels)
    for i in range(#out) do
        out[i] = math.u32.wrapadd(pixels[i], amount)
    end
end
```

The leading `assert(#out == #pixels)` says the two spans have one length.
Binding refuses buffers that break it, so `pixels[i]` needs no test in
the loop.

A kernel can also read any element of an input, by an index it computes.
Such a read compiles only where the code around it shows the index is
inside the span.

```nupp:fragment
@gpu
export function roots(exclusive out: Span<u32>, parents: Span<u32>, hops: u32): nil
    for i in range(#out) do
        local at = i
        for hop in range(hops) do
            if at < #parents then
                at = parents[at]
            end
        end
        out[i] = at
    end
end
```

Here `parents[at]` is inside `if at < #parents`. The test may also be a
`while` loop's test, or the left side of an `and` whose right side
reads. Without one the read is refused, and the message names the index
and the test to write.

A span holds `i32`, `u32`, `f32`, `boolean`, a vector `f32x2`, `f32x3` or
`f32x4`, or a struct of those and `f32x4x4`. A scalar parameter is any of
them but a struct.

```nupp:fragment
local struct Particle
    position: f32x3
    age: f32
    velocity: f32x3
    kind: u32
    alive: boolean
end

@gpu
export function step(exclusive to: Span<Particle>, from: Span<Particle>, leaders: Span<u32>, dt: f32): nil
    assert(#from == #to)
    assert(#leaders == #to)
    for i in range(#to) do
        local p = from[i]
        p.position = p.position + p.velocity * dt
        p.age = p.age + dt
        if p.age > 2.0 then
            p.alive = false
        end
        local leader = leaders[i]
        if leader < #from and from[leader].alive then
            p.velocity.y = from[leader].velocity.y
            p.kind = math.u32.wrapadd(from[leader].kind, 1)
        end
        to[i] = p
        to[i].age = p.age * 0.5
    end
end
```

`from[i]` reads a whole particle into a local, a field is changed by
name, one lane of a vector by `.x`, `.y`, `.z` or `.w`, and `to[i] = p`
stores every field. A struct in a span is laid out as the device shares
it with the host: each field starts at a multiple of its alignment, an
`f32x3` takes twelve bytes at an alignment of sixteen, and a boolean
field is a `u32`. A `Particle` is 48 bytes.

## Numbers in a shader

A shader cannot stop part way, so an operation that can fail on the CPU
is not allowed to fail in a kernel.

- `+`, `-` and `*` on `i32` and `u32` are refused unless nothing can
  overflow. Write `math.u32.wrapadd(a, b)`, `wrapsub` or `wrapmul`, which
  keep the low 32 bits on both sides.
- `//` and `%` take a literal divisor above zero.
- `i32(x)` and `u32(x)` of a value that might not fit are refused. Write
  `math.i32.wrap(x)` to keep the low bits or `math.i32.saturate(x)` to
  clamp. Saturating a NaN gives 0.
- `>>` fills with zeros and `~>>` copies an `i32`'s sign. A shift by 32
  or more gives 0, or all sign bits for `~>>`.
- Two number types do not mix. Convert one side.

Integer results are the same on the CPU and the device, bit for bit.
`f32` results are held to a tolerance: a device may fuse a multiply and
an add, and its math functions have error bounds.

The math functions are `abs`, `floor`, `ceil`, `fract`, `sqrt`,
`inversesqrt`, `sin`, `cos`, `tan`, `exp`, `log`, `min`, `max`, `atan`
with one value or with `y` and `x`, `step`, `clamp`, `mix` and
`smoothstep` on an `f32` or a vector, with `x ^ y` for a power,
and `length`, `normalize`, `dot`, `cross`, `distance` and `reflect` on
vectors. A vector has `+`, `-`, `*` and
`/` by lane, with another vector or an `f32`, and `==` and `~=` as a
whole. `v.xy` and the like pick up to four lanes in any order. A matrix
multiplies a matrix or an `f32x4`, and `m[0]` to `m[3]` are its columns.

On the CPU, `sin`, `cos`, `tan`, `exp`, `log`, `atan` and `^` are
computed in `f64` and rounded to `f32` once, by the same steps on every
machine. `sin`, `cos` and `tan` of an angle of 2^28 or more in size give
a NaN there. A negative `x` in `x ^ y` has an answer only for a whole
`y`.

## Shader functions

A `@vertex` or `@fragment` function is a function from its stage input to
its result. Both are structs, or the result is one `f32x4` color.
`@position` marks the clip position a vertex function writes and the
pixel position a fragment function reads, `@builtin(name)` names another
built-in, and the other fields take locations in order. `@location(n)`
sets one, and the fields after it count on from there.

```nupp:fragment
local struct Camera
    transform: f32x4x4
end

local struct VertexIn
    position: f32x3
    uv: f32x2
end

local struct VertexOut
    @position clip: f32x4
    uv: f32x2
end

local struct Material
    tint: f32x4
end

@vertex
export function project(input: VertexIn, camera: Camera): VertexOut
    return VertexOut(clip = camera.transform * f32x4(input.position, 1.0), uv = input.uv)
end

@fragment
export function paint(input: VertexOut, material: Material, image: Texture2D, filter: Sampler): f32x4
    local texel = sample(image, filter, input.uv)
    local color = texel * material.tint
    if input.uv.y > 2.0 then
        color = -color
    end
    return math.mix(color, material.tint, input.uv.x)
end
```

A struct parameter after the stage input is a block of uniforms. A
`Texture2D` and a `Sampler` are bound in the order they are declared, and
`sample(image, filter, uv)` reads a texel, and `load(image, x, y)` reads
the one at whole `u32` coordinates, held to the last column and row. A
`Span` parameter is a buffer
the function reads by index, under the same rule as a kernel: a read
stands inside a test such as `if input.instance < #blobs then`. It holds
what a kernel's span holds, a struct included, and a shader function
writes none. A shader function can return
early from an `if` outside a loop, hold a struct in a local and change
its fields, and return it.

A fragment function follows a vertex function when it takes the fields
the vertex function returns: the same names and types in the same order.
A pair that differs is refused, and the message names the field.

These functions sit in an ordinary module beside its other functions and
structs. A struct needs `local` or `export`, and is declared above the
function that names it.

## What is refused

Each refusal is reported at the source position of what caused it.

| In a kernel or shader function | Why |
|---|---|
| A second `exclusive` span, a write to another element than `out[i]`, or a read of the output | Every element is written by one invocation, and none sees another's write |
| `return`, `break`, `continue` or `goto` in a kernel | Every invocation runs to its end |
| `return` inside a loop in a shader function | The shader's control flow stays structured |
| A call other than a conversion or a math function | A shader has no calls to ordinary functions yet |
| An integer operation that could trap | A shader cannot trap. The message names the wrapping or saturating form |
| A read by an index nothing shows is inside the span | A device does not check bounds as the CPU does |
| A loop test with `and` or `or` | Move the second test into the body |
| Loops nested more than four deep | A fixed limit, named in one place |
| An `exclusive` span, or a write to a span, in a shader function | A shader function only reads its spans |
| A string, an array, a closure or an allocation | Only plain data crosses to a device |

## What does not work yet

- **Calling one from a program.** The replacement compiler does not build
  a program, so nothing puts a kernel where `import` finds it. The tests
  make the kernel value directly and then compile, bind and dispatch it
  as the [calling side below](#resident-buffers) does.
- **The CPU call.** A `@gpu` function cannot be called as an ordinary
  function yet. The tests run it on the CPU with an evaluator of the
  compiled form.
- **Spans of structs at run time.** They compile to a shader, and the
  shader has run on a software WebGPU adapter. `io.gpu` has no buffer of
  structs to bind to one.
- **Drawing.** A vertex and a fragment function compile to shaders, and
  there is no pipeline, render pass or surface to run them in. Those
  belong to the graphics work.
- **Scan, compact and sort.** They exist as plans of kernel dispatches
  inside the compiler, with no public module.
- **Hardware coverage.** Integer and float kernels, boolean spans,
  vectors and a matrix run in the test suite on an Apple GPU. Shader
  functions and spans of structs have run only on a software adapter.

## What `nupp build` compiles today

A native binary target with `aot = "require"` compiles `@gpu` map
functions in the earlier form to WGSL. The compiled module exports a
typed kernel specification that dispatches through `io.gpu`. It has map
kernels only, over `int32`, `uint32`, `float32`, `boolean` and vectors of
two, three or four `float32` lanes, with counted loops four deep. This
form goes away when the replacement compiler builds programs.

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

A target with `aot = "off"` keeps the ordinary CPU function value.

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
