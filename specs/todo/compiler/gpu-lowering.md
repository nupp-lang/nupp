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

It has two users, and both shape it.

- **The compiler itself.** A compiler pass written over flat arrays in
  this subset is an ordinary Nupp function on the CPU route. The same
  source can move to the GPU later without being written twice. Such a
  pass needs integers, map and gather kernels, and the routines built
  from them. Nothing in this spec moves a pass. It makes sure the subset
  can express one.
- **Game engines.** A vertex, fragment or compute entry point is a checked
  Nupp function. It needs `f32`, vectors and matrices, the shader math
  functions, textures and samplers, and typed stage inputs and outputs.

### What there is

Read at `main` `3f8f2608`.

| Part | Where | State |
| --- | --- | --- |
| New emitter | `src/compiler/gpu/` (`lane`, `wgsl`, `evaluate`) | Emits WGSL for kernel bodies built by hand, and evaluates the same bodies on the CPU: integers, booleans, `f32` and the float vectors. Nothing lowers to it from source yet |
| Old emitter | `src/nupp/compiler/gpu/` (`lower`, `kernels`, `map`, `profile`, `verify`, `wgsl`) | Works for `@gpu` map functions on the old compiler. It cannot be reused: it reads the evaluator's graph. Its element table (`profile.nupp`) and its tests carry over as the contract |
| Runtime | `src/nupp/gpu/`, `src/nupp/runtime/provider/wgpu*.nupp`, `io.gpu` | Contexts, resident buffers, `bind`, `dispatch`, `download`, snapshots. Library code, kept as it is |
| Types in the new compiler | `typesyntax.nupp` | `i64`, `u8`, `boolean`, `string`, `Array`, `Map`, `HashMap`, `Span`, `bytes`, records and structs. No `i32`, `u32`, floats, vectors or matrices |
| Operators | `infix.nupp` | `+ - *`, `& \| ~ << >>` and the six comparisons. No division or modulo |
| Control | `statements.nupp` | `if`, `while` and `for`, nested to 16. `break` and `continue` are reserved and not parsed |
| Calls | `ir.nupp`, `machine.nupp` | Direct calls. No function values, varargs or `any`, none of which a kernel needs |
| Limits | `control.nupp` | 256 values, 256 blocks and 1,024 operations in a function |
| Targets | `native.nupp`, `machine.nupp` | ARM64 and x64 machine code. No text emitter |

### The number types this needs

WGSL has `i32`, `u32`, `f32` and `bool`. It has no 64-bit integer and no
8-bit one. The new compiler's integers are `i64` and `u8`, and it has no
floats. So the first phase adds the number types below to the new
compiler, and a kernel that mentions `i64`, `u8` or `f64` is refused.
Emulating `i64` in pairs of `u32` is not done: it would make the GPU's
numbers differ in cost from the CPU's for no kernel that needs it.
Indexes into flat arrays, which is what a compiler pass holds, fit `u32`.

The first phase is built inside `src/compiler/edit` by whoever owns its
front end. Everything after it is built against this list, so the list is
the contract between the two.

| Type | Operations | Meaning |
| --- | --- | --- |
| `i32`, `u32` | `+ - *`, unary `-` on `i32` | Trap on overflow, as at every width |
| `i32`, `u32` | wrapping add, subtract and multiply | Keep the low 32 bits. Their names are not in the language core yet and are left open here |
| `i32`, `u32` | `//`, `%` | Floor division and modulo. A zero divisor traps |
| `i32`, `u32` | `& \| ~` | By bit |
| `i32`, `u32` | `<< >> ~>>` | `>>` is logical and `~>>` arithmetic. A count at or past 32 gives 0, and a negative count traps |
| `i32`, `u32`, `f32` | `== ~= < <= > >=` | Result is `boolean`. Any comparison with a NaN is false except `~=` |
| `f32` | `+ - * /`, unary `-` | IEEE 754 binary32, round to nearest even, one operation at a time. The sign and payload of a NaN are not pinned: `0 / 0` has the sign bit set on x64 and clear on ARM64 |
| `f32x2`, `f32x3`, `f32x4` | `+ - * /` by lane, with a vector or an `f32`; unary `-`; `==` and `~=` of whole vectors; lane reads `.x .y .z .w`; construction from lanes | Values, not references. Size and alignment 8, 16 and 16 bytes, with `f32x3` 12 bytes of data |
| `f32x4x4` | `*` with a matrix or an `f32x4`; column reads; construction from four columns | Column-major, 64 bytes, alignment 16 |
| conversions | `i32(x)`, `u32(x)`, `f32(x)` between these three and from `i64` and `u8`; `i64(x)` back | Explicit only, and checked: a value that does not fit traps. A float to integer conversion truncates toward zero and traps on NaN |
| conversions | `math.i32.wrap(x)`, `math.u32.wrap(x)`, `math.i32.saturate(x)`, `math.u32.saturate(x)` | Keep the low bits, or clamp to the range |
| literals | An integer or float literal takes the type its context gives | A literal that does not fit the type is a diagnostic |

These are the meanings of the
[language core](../../design/planning/rewrite-core/language-core.md#arithmetic-and-conversion).
An operator means one thing everywhere, in a kernel or out of one.

A shader cannot trap. So in a kernel or a shader function, an operation
that can trap compiles only when the bounds pass proves it cannot: `+`,
`-`, `*` and unary `-` on an integer, a checked conversion to an integer,
and `//` and `%`. Otherwise the diagnostic at the operation names the
explicit form: the wrapping operation, or the wrapping or saturating
conversion. A hash or a checksum writes the wrapping operations, which are
WGSL's own operators. A shift never traps when its count is a `u32`, so it
needs no proof.

The math functions are imported, typed over `f32` and the vectors by
lane, and known to the emitter by name: `abs`, `min`, `max`, `clamp`,
`floor`, `ceil`, `fract`, `sqrt`, `inversesqrt`, `sin`, `cos`, `tan`,
`atan`, `exp`, `log`, `mix`, `step`, `smoothstep`, and on vectors
`dot`, `cross`, `length`, `distance`, `normalize` and `reflect`.
`math.atan(y, x)` is the device's `atan2` and `x ^ y` on `f32` its `pow`:
the language has no `math.atan2` or `math.pow`, and a kernel that names
either is refused with the form to write. On the CPU each is an ordinary
Nupp function.

The spelling of the vector and matrix types belongs to the front end. The
language design's deferred decision names `f32x4` for SIMD, and the GPU
vectors should be those types, not a second set.

Other widths the language plans (`i8`, `i16`, `u16`, `u64`, `f64`) are
not needed here and are refused in a kernel.

### Loop structure

WGSL takes structured control flow only: `if`, `loop`, `break`,
`continue`. It has no jump to a label.

A shader function does not go through the portable IR (`rows.Body`),
which keeps only blocks and edges and has dropped the structure by then.
`kernelsource.nupp` parses a `@gpu`, `@vertex` or `@fragment` function
from its source straight into a lane (`src/compiler/gpu/lane.nupp`). A
lane has the portable IR's shape, dense values, blocks that end in a
terminator and arguments on edges, and keeps beside them the regions the
parser saw: each `if` and each loop, by its header, alternate and finish
block. The emitter prints regions and never searches the graph.

An earlier design carried a region for each block beside the portable IR,
so that kernels could be lowered from it. Nothing lowers a kernel from
the portable IR, so that column is not built. What its verifier was to
check falls to the lane's: that each region agrees with the edges, so
that a back edge targets its loop's header and a block is entered from
outside its region only through the header.

The front end's own checks do not carry into a lane, so the lane's
verifier trusts none of them. It works every read proof out again from
the lane, and refuses an operation that can trap unless the lane records
why it cannot.

### Kernels

A kernel is a function marked `@gpu`. Its parameters are spans and
scalars.

- A span parameter is a read-only `Span<T>` or an exclusive writable one.
  `T` is `i32`, `u32`, `f32`, `boolean`, a vector or matrix of
  [the number types](#the-number-types-this-needs), or a struct whose
  fields are those types. The struct's layout is WGSL's host-shareable
  layout, and the CPU uses the same one.
- A scalar parameter is one of those types, not a span of them.
- The first writable span is the output. The kernel runs once for each of
  its elements, and an invocation writes only its own element.

There are two shapes.

- A **map** kernel reads element `i` of each input. Leading asserts tie
  every input's length to the output's, as the old emitter requires.
- A **gather** kernel reads any element of any input, with an index it
  computes. Every read carries a bounds proof from the compiler's bounds
  pass or is refused. A pass over a tree held in flat arrays, reading a
  node's parent or child by index, is this shape.

The kernel's verifier does not take a read's proof on its word. A lane
says which spans share a length (a length class, from the leading
asserts) and the fewest elements a span can have, and whoever runs the
kernel refuses spans that break either. From those the verifier works
each read out again, and accepts an index that is:

- the element index, for a span in the output's length class;
- tested below a length of the span's class on the path to the read,
  by an `if`, a loop test, or the left side of an `and`;
- a constant below the fewest elements the class can have;
- a select whose two sides are each inside, given its condition;
- a mask, right shift, division or remainder of an index that is
  inside, or by a bound that is;
- `i - d`, where `i` is inside and a test shows `d` is at most `i`.

An index in no such form is refused, whatever the bounds pass recorded
for it. A loop invariant the tests do not state, such as the two ends of
a search staying in order, is outside these forms: the kernel tests the
index it reads instead.

Inside a kernel: locals, arithmetic, comparisons, the math functions, `if`, bounded `for` and
`while` up to a declared nesting depth, and direct calls to other `@gpu`
functions, which become WGSL functions. Refused, each with a diagnostic
at the source position: recursion, `i64`, `u8`, strings, arrays, maps,
allocation, a call to a function that is not `@gpu`, a failure that is not
proved away, suspension, and a write to any element but the invocation's
own.

### Shader entry points

A vertex or fragment entry point is a function marked `@vertex` or
`@fragment`. It is lowered by the same emitter as a kernel body and takes
the same subset. It differs only in its interface.

- Its stage input and its result are structs. Each field is a numbered
  location or a named built-in: the clip position a vertex stage writes,
  the vertex and instance index it reads, the fragment position a
  fragment stage reads. A field's location is its order unless an
  annotation gives one.
- Uniforms are a struct parameter bound as a uniform block. Read-only
  spans are storage buffers, as in a kernel.
- A texture and a sampler are opaque parameter types. The only operations
  on them are the sampling and load functions, which the emitter knows by
  name as it knows the math functions.
  `sample(texture, sampler, uv)` reads at an `f32x2`, and
  `load(texture, x, y)` reads the texel at whole `u32` coordinates, each
  held to the texture's last column and row, so a load has one answer on
  every device and on the CPU.
- A field is printed under its own name with an underscore after it. WGSL
  reserves words Nupp does not, and stages are joined by location, so the
  printed name is free to differ.
- The fields a vertex stage returns and a fragment stage takes are checked
  against each other when a pipeline is built from the pair, by name and
  type.

One struct declaration gives the WGSL struct, the bind group layout
entries and a host-side packer, which is the graphics design's
[typed shader interface](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders).
Hand-written WGSL stays a permanent input beside this.

The CPU route runs a vertex or fragment function as one native call for
one vertex or one fragment. The loop over them is the caller's. The call
takes its arguments in the task frame as a kernel's does (see
[The CPU route](#the-cpu-route)): the address of the input block, of the
output block and of the uniform block, which is 0 for a function that
reads none, then in parameter order a data address and a length in
elements for each span and a texel address, a width and a height for each
texture. A sampler takes no word. A block holds the fields of its stage
struct in declaration order where the shared layout puts them, a boolean
as a 4-byte word and a built-in as a field like any other, and a stage
whose input or result is one bare value uses a block of that value. The
uniform block is the one the shader reads. The entry refuses spans as a
kernel's does and checks nothing else.

A texture on this route is 4 bytes of RGBA a texel, row by row, and a
channel is its byte over 255. Sampling reads the nearest texel with the
edge repeated: the coordinate times the size is rounded to an `f32`, held
inside the texture and cut to a whole number. It is a test route, not a
software renderer: nothing rasterizes.

### Routines made of kernels

A pass is rarely one kernel. Prefix sums, compaction and sorting take a
number of dispatches that depends on the input's length. The loop over
dispatches is ordinary Nupp on the CPU. Only the buffers stay on the
device between steps.

The library gives `scan` (an inclusive or exclusive prefix combination),
`compact` (keep the flagged elements, in order) and `sort` (by a `u32`
key, stable), each written as kernels and a driver, each with the same CPU
definition rule as any kernel. A `@gpu` function that takes values and
gives one is a helper: a lane of its own, which a kernel that applies it
carries and the emitter prints as a function beside the entry point.
`scan` applies one to each element and the one a distance before it, the
earlier value first. They are what a parallel lexer or a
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

The body of a kernel is a function of the element index. A verified lane
is lowered to the native backend's graph as that function, and a `@gpu`
function called as an ordinary function runs it in a loop over the
output. The lane is the one thing both routes read: nothing is written
twice in source.

The lane also has an evaluator (`evaluate.nupp`), which runs a lane an
operation at a time. It defines what a lane means, and the tests compare
a device and the native code with it.

Because an invocation writes only its own element and reads only inputs,
the loop can be split across workers with no locking. That is allowed and
not required here.

A call to an `@gpu` function passes its arguments as 8-byte words in the
task frame the synchronous call chain shares: for each span in parameter
order its data address and its length, then each other parameter in
order, one word for each lane. A call carries at most 27 words; a kernel
that needs more has no native loop and is refused with the count. A
function that can suspend cannot call an `@gpu` function.

A function that takes a typed span takes its arguments as an `@gpu`
function does, in the task frame, and must be synchronous. Only such a
function can call an `@gpu` function. The span a kernel writes must be
an `exclusive` parameter of the caller and cannot be passed for another
parameter of the same call.

The native loop holds an `f32` as its bits and rounds each operation
once, as the evaluator does. The square root is one machine operation,
and `abs`, `floor`, `ceil`, `fract`, `inversesqrt`, `min`, `max`,
`clamp`, `step`, `mix`, `smoothstep` and the vector functions are built
from the arithmetic in the evaluator's order, so they agree with it to
the bit.

`sin`, `cos`, `tan`, `exp`, `log`, `atan` and `^` have no machine form.
Each is one stated algorithm (`src/compiler/gpu/mathf.nupp`): the `f32`
argument widened to `f64`, arithmetic in `f64`, and one rounding back to
`f32`. The evaluator computes that, so its answer does not depend on the
host's math library and is the same on every machine. An answer is
within one `f32` of the one nearest the true value, and the tests hold
it within one `f32` of the host's. It has two stated limits:

- `sin`, `cos` and `tan` of an angle of 2^28 or more in size give a NaN:
  past that no quarter turn can be found with `f64` arithmetic.
- `x ^ y` is the exponential of `y` logarithms of the size of `x`. A
  negative `x` has an answer for a whole `y`, with the sign the whole
  power gives it, and a NaN for any other finite `y`. Any `x` to the
  zero is one, and one to any `y` is one.

The native form of each is a routine: a graph of its own
(`kernelroutines.nupp`) that does the same `f64` operations in the same
order, so it agrees with the evaluator to the bit. The backend has no
call into a C library, which is why a routine is compiled code and not
the host's function. A loop or a shader function's call reaches a
routine with one leaf call for each lane, passing the bits of its `f32`
argument in a word, or of two arguments in the two halves. A routine
cannot fail, calls nothing and does not touch the task frame. A kernel
is lowered with those calls only when its caller asks for them and
compiles the routines beside it; without that a kernel that uses one is
refused by the function's name.

The two routes agree bit for bit on integers and booleans. To hold that:

- An operation that traps on the CPU is in a kernel only with a proof
  that it does not, so it has one result on both.
- The wrapping operations keep the low 32 bits on both.
- `<<` and `>>` are emitted with the count test that gives 0 at or past
  32, and `>>` on `i32` with the cast that makes it logical, since WGSL's
  `>>` copies an `i32`'s sign. `~>>` on `i32` is emitted with its count
  held to 31, which gives the sign in every bit at or past 32. A `u32`
  has no sign, so `~>>` on it is `>>`.
- `//` and `%` are emitted as WGSL's truncating forms plus the correction
  that makes them floor.
- Evaluation order of reads is fixed by the source and kept by the
  emitter.
- No reduction is reordered. A routine that combines elements, such as
  `scan`, is defined for an associative operation and says so.

Floats are held to a stated tolerance, not to the bit. WGSL lets a device
fuse a multiply and an add and gives the math functions error bounds, not
exact results. The compiler itself never reassociates or contracts a
float operation on either route. The harness compares `f32` results
within a tolerance named for each operation, and bit for bit where the
operation is a copy, a comparison, a lane read or a construction.

The sign and the payload of a NaN are not part of any route's answer: an
operation that makes a NaN gives different bits on ARM64, on x64 and in
the evaluator. A comparison of `f32` results takes two words as equal
when both are NaNs or their bits are equal.

A saturating conversion from `f32` is emitted with its own tests. WGSL's
conversion stops at the largest `f32` below the integer's top, and a
device may assume a comparison never sees a NaN, so the NaN test reads
the value's bits.

A differential test runs every kernel, routine and shader function both
ways and compares every output element.

### What deleting the old emitter removes

The last phase deletes the old compiler's emitter. It deletes and adds
nothing else there. This is the list, read at the time the routines
landed.

- `src/nupp/compiler/gpu/`: `kernels`, `lower`, `map`, `profile`,
  `verify` and `wgsl`, about a thousand lines.
- In `src/nupp/tools/build/`: the import and call of `kernels.checked` in
  `modules.nupp`, the import and call of `kernels.overlay` in
  `package.nupp`, and the `gpuKernels` field those fill in `modules.nupp`
  and `cache.nupp`.
- In `src/nupp/compiler/vm/graphverify.nupp`: the load of `gpu.verify`,
  its two calls, and the branches taken only for a graph whose ABI is
  `gpu`.
- `tests/stdlib/io/gpu/gpumapcases.nupp` and the five cases of
  `gpudevicetest` that call it.
- The `^src/nupp/compiler/gpu/` rule in `.github/scripts/classify-changes.nupp`
  and the two lines of `cichangeclassifiertest` that pin it and
  `gpumapcases.nupp`.

The runtime stays: `src/nupp/gpu/`, `src/io/gpu/` and the `wgpu`
providers are what the new emitter's modules run on.

Each of the old emitter's device cases has this answer.

| Old case | On the new emitter |
|---|---|
| Counted maps agree with the CPU | Loops in a lane, on the CPU in `gpulanetest` and from source on a device in `gpukerneltest`. The counted-loop cases of `bench/wgpu-spike/typed/counted.nupp` are `gpusourcecases.COUNTED`: a literal count, bounds read once, an empty range, a range that ends at the top of `u32`, and loops inside loops. Dropped from them, because the language or a kernel does not have the form: `int32` bounds (a range counts in `u32`), `break` and `continue` (refused in a kernel), an assignment to the loop's index (refused) and bounds written as blocks |
| Unsupported operations are refused at the source | `lanecheck.verify` and the source lowering's refusals, in `gpulanetest` and `gpusourcetest`. `gpusourcetest/theEarlierRefusalsStillRefuse` holds the old list: a 64-bit integer or float parameter, a union, a math function on an integer, a raise, a table, a range with a step and an `i32` bound. Dropped from it, because the language changed under them: the two refusals of `f32` arithmetic and literals, which are `f32` here, and the refusals of a `u32` bound, a span's length as a bound and a bound past the top of `i32`, which a range that counts in `u32` accepts |
| Scalar and vector elements round trip | `i32`, `u32`, `f32` and the float vectors, in `gpulanetest`. A span of booleans is one byte an element, as the old emitter kept it, with an atomic word under an output, in `gpulanetest`, from source in `gpusourcetest` and on a device in `gpukerneltest` |
| A geometry projection agrees with the CPU | `gpusourcecases.PROJECT`, the same kernel with the wrapping forms written out, against a plain loop over the same 65 points in `gpusourcetest/aProjectionMatchesAPlainLoop` and through the native loop in `firstedittest`. `gpukerneltest` runs it on a device over 301 elements with both `i32` extremes |
| A generated spec compiles, binds and dispatches through the public context | `kernelvalue.specify` makes the kernel value `io.gpu` binds from a lane, and `gpukerneltest/aCompiledModuleExportsItsKernels` compiles a module in a session and compiles, binds and dispatches two of its kernels through the public context |

### Where this stands

Read on 2 January 2027, with spans of structs counted. `gpu-cpu-route`, `gpu-gather-kernels`, `gpu-routines` and `gpu-shader-entry-points` have
every one of their conditions met and are ticked. Of the 37 conditions, 32 are met as written.

A `@gpu`, `@vertex`
or `@fragment` function is parsed from source straight into a lane
(`src/compiler/edit/kernelsource.nupp`), which keeps its own blocks,
regions and read proofs. It does not pass through the portable IR or
the bounds pass, as [Loop structure](#loop-structure) says. The lane's verifier works every read
proof out again, so the emitter trusts nothing the front end says. The
emitter, the evaluator and the routines (`src/compiler/gpu/`) read lanes
only and import nothing from the old compiler.

| Phase | Met | What works | What is missing |
|---|---|---|---|
| `gpu-number-types` | 4 of 7 | `i32`, `u32` and `f32` scalars, `//`, `%` and `~>>` in the new compiler's native functions. Every type in the table inside a kernel or shader function, with mixing refused at the operator. The shared layout of each type and of a struct, held to the earlier emitter's table (`gpulanetest/sharedLayoutsKeepTheEarlierTable`). Shader functions recorded by a module apart from its ordinary ones (`gpusourcetest/aModuleHoldsShaderFunctionsBesideOrdinaryOnes`). The edges of `i32`, `u32` and `f32` as machine code on both targets: `bench/first-edit/edgecases.nupp` runs every case of `widthcases`, `divisioncases` and `floatcases`, 165 functions, 2,813 values and 70 traps for each target, with a NaN compared as a NaN. A body that names every value's type (`rows.Body.scalars`, `lanes` and `spans`, read by `valuetypes.named`): `i32`, `u32`, `f32`, each lane of a vector or of the matrix, and the element of each typed span, checked when a graph is verified (`firstedittest/valueTypesParameters`). A vector local is its `f32` lanes, each named `f32` | Vectors, the matrix and the math functions outside a kernel. The types as `Array` elements and struct fields in native code. The edge run has no vector, matrix or struct field, and does not pass a wrapping or saturating form as a call argument |
| `gpu-wgsl-emitter` | 6 of 7 | A lane parsed from source that keeps its regions, in a module of its own. The verifier holds the regions to the edges before it trusts a read proof (`gpulanetest/regionsAgreeWithTheEdges`). Positioned refusals with a test each, explicit bind groups, one named loop depth limit, and 13 device cases in `gpukerneltest`, which is in the `gpu` test group | The guide's example run unchanged. A module a session compiles holds the specification of each exported kernel (`session.Revision.kernels`), and a device runs the guide's calling side on them (`gpukerneltest/aCompiledModuleExportsItsKernels`), but the test builds the module table itself with `kernelvalue.installed` and runs other kernels than the guide's: no compiled program reaches the table through `import`. A kernel with a matrix parameter is held back from dispatch |
| `gpu-cpu-route` | 6 of 6 | The evaluator against a plain loop for every case in `gpusourcecases`, in `gpusourcetest`. A refusal that names the wrapping or saturating form for each trapping operation. One harness, `gpukerneltest.agrees`, that runs each of the ten compute kernels in `gpusourcecases` on a device, on the evaluator and as its native call, and compares every element, with the edge cases (`EDGES`) at lengths 1, 257 and 294, an empty output, and the counted loops (`COUNTED`). A native loop for every compute kernel in `gpusourcecases`, compared with the evaluator word for word in `firstedittest`; `bench/first-edit/kernelcalls.nupp` runs the machine code of them on both targets, with three kernels that call `sin`, `cos`, `tan`, `exp`, `log`, `atan` and `^` through the routines a session compiles beside them. A call from an ordinary function for each of the 59 kernel calls in `kernelcalls.nupp`, with spans of numbers, booleans, vectors and structs and vector and matrix scalars | Past the conditions: the native call in the harness is the native graph on the graph evaluator, and the machine code is held to the evaluator in `kernelcalls.nupp`, not to the device in one process. The harness ran on one adapter. A module's resolver does not bind a kernel's name from another module |
| `gpu-gather-kernels` | 4 of 4 | Reads by a computed index with a proof the verifier re-derives, an unproved read refused at the index, lengths in the uniform block and checked at bind. A walk of 1 and of 20 parents over a tree of a million nodes on a device, against a plain loop (`gpukerneltest/aMillionNodeTreeWalkRunsOnTheDevice`). One allocation bound for reading and writing is refused when it is bound (`gpukerneltest/oneBufferForReadingAndWritingIsRefused`) | Nothing |
| `gpu-routines` | 4 of 4 | `scan` (wrapping add, exclusive or, or a caller's `@gpu` function of two values, over `u32` and `i32`; `gpuroutinestest/scanAppliesACallersFunctionInOrder`), `compact` and a stable `sort` on a `u32` key as plans of dispatches, on the evaluator and on a device, with buffers resident and only the results read back. A tokenizer of two gather kernels and `compact`, against one pass over the bytes (`gpuroutinestest/aTokenizerIsKernelsAndCompact`). Each routine at length 0 and at a million on a device, against a plain loop that the routines suite holds to the evaluator at small lengths (`gpukerneltest/routinesRunOnNothingAndOnAMillion`) | Nothing in the conditions. `io.gpu` has no routine API: the device runs go through the test harness's own device calls |
| `gpu-shader-entry-points` | 6 of 6 | `@vertex` and `@fragment` from source in an ordinary module, with stage structs, built-ins, `@location(n)`, a uniform block, textures, samplers, `sample` and `load`, and every math function in the list above by name, with a name outside it refused where it stands (`gpusourcetest/everyNamedMathFunctionLowers`). Read-only storage spans, of structs too, with their counts and offsets ahead of the uniforms (`gpusourcetest/aShaderFunctionReadsSpans`). `lanecheck.joined` refuses a pair whose fields differ, naming the field. The native graph of one call of a vertex or fragment function (`kernelnative.shader`), with spans, textures, `sample`, `load` and more than one return, compared with the evaluator word for word in `firstedittest` `binding.entries`, `binding.packed` and `binding.uniforms` give the layout entries and the words from one struct declaration, and a device draws from them what the evaluator gives (`gpudrawtest/aStructSpanIsPackedForADraw`). A textured, transformed triangle drawn to an offscreen target on a device from the two functions of `QUAD`, each pixel within 1e-5 of the evaluator and every word equal to the image hand-written WGSL draws, with either function or both written by hand (`gpudrawtest/aTexturedTriangleIsDrawn`). The CPU call of `scatter`, `tone`, `project`, `paint`, `BLUR` (texel loads) and `FADE` (early returns) held to what a device draws, in `gpudrawtest` | Past the conditions: the draw is a provider call on one adapter, not a public `io.gpu` API, with no linear filtering. `WAVES`, which calls the math routines, has no draw, and the return of `FADE` that a device clips is held to the evaluator only. The CPU call in `gpudrawtest` is the native graph on the graph evaluator, and the machine code is held to the evaluator in `kernelcalls.nupp`, not to the device in one process. Nothing binds a shader function's name in ordinary code. A shader function that uses a helper function has no native call |
| `gpu-retire-old-emitter` | 2 of 3 | The list of what goes, above. The earlier GPU spec and the graphics design's Shaders section name this emitter. Each of the old emitter's five device cases has its answer on the new one, in the table above | The deletion. After it the old compiler's `nupp build` emits no kernel for a `@gpu` function, so it waits for the guide's build example to run on the new path, and for a build of the old compiler from the pinned seed without the emitter |

What has run on hardware: the 13 cases of `gpukerneltest` on an Apple GPU
through Metal, which cover integer and float kernels from source, the
hand-built lanes, boolean spans, vectors and a matrix, the three
routines, and a kernel value compiled, bound and dispatched. Vertex and
fragment functions, spans of structs and the later source forms have run
only on a software WebGPU adapter, outside the repository's suites.

### What this spec leaves out

- Pipelines, render passes, windows and surfaces. The graphics plan owns
  them and consumes the entry points this spec emits.
- Rasterizing on the CPU.
- SPIR-V. It stays an intake format for modules a user supplies.
- Moving any compiler pass to this subset, or to the GPU.
- Atomics and writes to elements other than the invocation's own.
- 64-bit integers and 64-bit floats in kernels and shaders.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_gpu_number_types["gpu-number-types Add the 32-bit number types, vectors and matrices to the new compiler"]
    gpu_number_types["gpu-number-types Add the 32-bit number types, vectors and matrices to the new compiler"]
  end
  subgraph phase_gpu_wgsl_emitter["gpu-wgsl-emitter Emit WGSL for map kernels from a verified lane"]
    gpu_wgsl_emitter["gpu-wgsl-emitter Emit WGSL for map kernels from a verified lane"]
  end
  subgraph phase_gpu_cpu_route["gpu-cpu-route Run every kernel on the CPU and compare"]
    gpu_cpu_route["gpu-cpu-route Run every kernel on the CPU and compare"]
  end
  subgraph phase_gpu_gather_kernels["gpu-gather-kernels Accept gather kernels"]
    gpu_gather_kernels["gpu-gather-kernels Accept gather kernels"]
  end
  subgraph phase_gpu_routines["gpu-routines Add scan, compact and sort"]
    gpu_routines["gpu-routines Add scan, compact and sort"]
  end
  subgraph phase_gpu_shader_entry_points["gpu-shader-entry-points Emit vertex and fragment entry points"]
    gpu_shader_entry_points["gpu-shader-entry-points Emit vertex and fragment entry points"]
  end
  subgraph phase_gpu_retire_old_emitter["gpu-retire-old-emitter Delete the old compiler's GPU emitter"]
    gpu_retire_old_emitter["gpu-retire-old-emitter Delete the old compiler's GPU emitter"]
  end
  gpu_number_types --> gpu_wgsl_emitter
  gpu_wgsl_emitter --> gpu_cpu_route
  gpu_cpu_route --> gpu_gather_kernels
  gpu_gather_kernels --> gpu_routines
  gpu_routines --> gpu_shader_entry_points
  gpu_shader_entry_points --> gpu_retire_old_emitter
```
<!-- /task-graph -->

## Tasks

- [ ] `gpu-number-types` Add the 32-bit number types, vectors and matrices to the new compiler (**PHASE**)
  - Every type, operation and conversion in [The number types this needs](#the-number-types-this-needs) is accepted in signatures, locals, struct fields and as the element of `Span` and `Array`, and compiles on ARM64 and x64 with the meaning the table gives.
  - A test pins, on both targets: the trap at both `i32` extremes and at the `u32` ones, the wrapping operations there, logical and arithmetic shifts by 0, 31, 32 and 33, floor `//` and `%` with each sign of operand, the checked, wrapping and saturating conversions at each edge, float to integer conversion of NaN, infinities and out-of-range values, and NaN in each comparison.
  - Mixing two of these types without a conversion is a diagnostic at the operator.
  - A struct of these fields has WGSL's host-shareable size and alignment, and a test compares each layout with the table in the old `gpu/profile.nupp`.
  - The portable IR names each of these types, so a body says which a value has without reading the source.
  - `@gpu`, `@vertex` and `@fragment` are accepted on a function in an ordinary module. The module records each as a kernel, apart from the functions its CPU backends compile, which are compiled as they were.
  - The math functions the section lists exist as ordinary Nupp functions with tests of their own.
- [ ] `gpu-wgsl-emitter` Emit WGSL for map kernels from a verified lane (**PHASE**)
  - A `@gpu` function outside the subset in [Kernels](#kernels) is refused with a diagnostic at the source position of the offending operation. A test covers each refusal listed there.
  - A `@gpu` function is parsed from source into a lane that keeps its regions. The emitter refuses a lane its verifier refuses, lives in its own module and imports nothing from `src/nupp/compiler`.
  - The lane's verifier refuses a lane whose regions disagree with its edges: a back edge that does not target its loop's header, or a block entered from outside its region other than through the header. A test covers each.
  - The module declares explicit bind groups, one storage buffer for each span, one uniform block for scalars and the count, and one compute entry point for each kernel, as [Buffers, dispatch and readback](#buffers-dispatch-and-readback) says.
  - The maximum loop nesting depth is one named constant. A kernel at that depth compiles, and one level deeper is a positioned refusal.
  - The compiled module exports the kernel specification `io.gpu` takes today, and the example in `docs/learn/performance/ahead-of-time/gpu.md`, rewritten with `u32` spans, runs unchanged against the runtime.
  - A test runs each generated shader on a device and compares every output element with expected values. It runs on the MacBook and in `gpu-conformance` on Linux and Windows.
- [x] `gpu-cpu-route` Run every kernel on the CPU and compare (**PHASE**)
  - The lane evaluator runs every operation a lane can hold, and a test compares it with the same loop written in plain code for each kernel in `gpusourcecases`.
  - A `@gpu` function called as an ordinary function runs its verified lane, lowered to the native backend's graph, once for each output element, on ARM64 and x64.
  - One harness runs a kernel on a device and on the evaluator and compares every element. Every kernel in `gpusourcecases` that `io.gpu` can bind goes through it, and the native call of each agrees with the evaluator the same way.
  - The cases include both signed extremes, wrapping multiplication, shifts by 31, 32 and 33, an empty output, and an output whose length is not a multiple of the workgroup size.
  - An operation that can trap and has no proof is a positioned refusal that names the wrapping or saturating form, and a test covers each such operation.
  - The counted-loop cases the old emitter's tests hold (`bench/wgpu-spike/typed/counted.nupp`) pass through the harness.
- [x] `gpu-gather-kernels` Accept gather kernels (**PHASE**)
  - A kernel may read any element of an input span by a computed index. The read compiles only with a bounds proof, and an unproved read is a diagnostic that names the index.
  - Input lengths that differ from the output's are passed in the uniform block, and binding checks them before dispatch.
  - A test kernel walks parent links in a flat tree for a bounded number of steps and agrees with the CPU on a tree of a million nodes.
  - Binding one allocation for reading and writing in a dispatch stays refused, as it is today.
- [x] `gpu-routines` Add `scan`, `compact` and `sort` (**PHASE**)
  - Each routine is written in Nupp as lanes and a driver loop, keeps its buffers resident between dispatches, and reads back only what its caller asks for.
  - `scan` takes a wrapping add, an exclusive or, or a caller's `@gpu` function of two values that returns one, which is compiled to a lane and placed in the scan's kernels. The caller owes that the function is associative: nothing proves it, and the CPU applies it in the same tree order as the device, so the two agree whether it is or not. A function the compiler cannot place in a kernel is refused. `compact` keeps order. `sort` is stable on a `u32` key.
  - Each has a CPU definition and goes through the differential harness at lengths 0, 1, one workgroup, one more than a workgroup, and a million.
  - A worked example tokenizes a byte buffer widened to `u32` into token starts and kinds with these routines and agrees with a plain loop. It is a test of the subset, not a replacement for the compiler's lexer.
- [x] `gpu-shader-entry-points` Emit vertex and fragment entry points (**PHASE**)
  - A `@vertex` or `@fragment` function lowers through the emitter `gpu-wgsl-emitter` built, with the interface [Shader entry points](#shader-entry-points) gives: stage input and result structs with locations and built-ins, a uniform block, read-only storage spans, textures and samplers.
  - One struct declaration yields the WGSL struct, the bind group layout entries and a host-side packer that follows WGSL alignment, and a test compares packed bytes with what a device reads.
  - Each math, sampling and load function the design lists is emitted by name, and a function outside the list is a positioned refusal.
  - A pipeline built from a vertex and a fragment function whose fields disagree by name or type is refused when it is built, naming the field.
  - A test renders a textured, transformed triangle from Nupp entry points to an offscreen target on a device and compares the image with the one hand-written WGSL renders, within a stated tolerance.
  - Each entry point's CPU call agrees with values read back from the device for the same inputs, within the float tolerances of [The CPU route](#the-cpu-route).
- [ ] `gpu-retire-old-emitter` Delete the old compiler's GPU emitter (**PHASE**)
  - `src/nupp/compiler/gpu/` and its uses in `tools/build` and `vm/graphverify` are deleted, and no path emits WGSL from the evaluator's graph.
  - Every kernel test the old emitter had either passes on the new one or is listed in this spec with the reason it was dropped.
  - [GPU kernels](../../done/compiler/gpu-kernels.md) and the graphics design's [Shaders](../../design/graphics/graphics-surface/gpu-graphics-surface.md#shaders) section name this emitter.
