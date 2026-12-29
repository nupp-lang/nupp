---
category: Standard library
projected: true
---

# Everyday geometry

## Design

Measure ordinary Nupp on the native core, and check native or browser tiers
where the operation has an implementation.

### Outcome

Provide compact, typed vectors, matrices, quaternions, transforms, and elementary
bounds for ordinary game code. The same mathematical operations should serve
single-object gameplay and batch updates over native AoS/SoA storage, with
explicit arithmetic precision and predictable allocation behavior.

Begin as an ordinary Nupp library. Add compiler support for concrete aggregate,
call, or representation blockers demonstrated by that library; do not start by
inventing a second vector language or making every geometry type an ISA vector.
Use the [numeric operations](../../language/nupp-language-contract.md#numeric-operations)
for scalar work. Share quadrant handling and fixed-width arithmetic where
rounding and edge cases agree. Preserve distinct geometry conventions,
including the angle of a zero vector.

### Existing capability and the remaining boundary

Nupp already supplies:

- nominal records and reifiable fixed-layout structs with ordinary methods;
- checked borrowing, spans, native SoA storage, and required scalar/SIMD AOT;
- explicit fixed-width arithmetic through `math.f32`, `i32`, and `u32`;
- an extensive SIMD vector/mask/reducer vocabulary with explicit numeric rules;
- reflection, derives, schema metadata, and serialization;
- ordinary binary64 arithmetic and named, opt-in arithmetic relaxations.

These are substantial foundations. A SIMD species describes execution lanes;
it does not supply a general three-dimensional vector, transform convention,
matrix inversion API, or quaternion interpolation contract.

The inspected source has no general geometry library equivalent to the proposed
surface. Struct metamethod declarations are currently restricted, and native
helpers do not generally carry aggregate values or borrowed containers. A plan
that merely names `Vec3` and assumes allocation-free overloaded arithmetic would
skip those actual boundaries.

Relevant implementation and documentation:

- [Records and structs](https://github.com/nupp-lang/nupp/blob/core-dev/docs/learn/language/types/records-and-structs.md),
  [metamethods](https://github.com/nupp-lang/nupp/blob/core-dev/docs/learn/language/metamethods.md),.
- [Scalar intrinsics](https://github.com/nupp-lang/nupp/blob/core-dev/src/nupp/compiler/scalarintrinsics.nupp),
  [numeric semantics](https://github.com/nupp-lang/nupp/blob/core-dev/docs/learn/performance/ahead-of-time/numeric-semantics.md),
  and [SIMD](https://github.com/nupp-lang/nupp/blob/core-dev/src/simd.nupp).
- [SoA coverage](https://github.com/nupp-lang/nupp/blob/core-dev/tests/stdlib/nupp/soatest.lua).
- [Tecs camera implementation](https://github.com/tecs-dev/tecs/blob/479256d849231d50cc9783897b88640c9592d08d/src/tecs/gfx/camera3d.nupp): right-handed
  coordinates, local-to-world orientation in `(x, y, z, w)` order, column-major
  camera matrices, and a `[0, 1]` clip-depth convention. It already performs
  geometry; the missing piece is a reusable general surface with native lowering.

### What current Nupp expresses, materializes and refuses

Measured at `1f3c50e55` on the VM with fixed-layout `float64` structs
(`Vec3`, `Quat`, `Mat4` holding `m: float64[16]`, `Transform3` holding
`Vec3`/`Quat`/`Vec3`, `Aabb3` holding two `Vec3`). "Materializes" is the managed
heap growth per call or row, from `collectgarbage("count")` around 10,000 calls
or 1,000 rows with the collector stopped. A CPU `@aot` body is lowered with the
rest of the program, so each `@aot` form measured the same as its ordinary
twin; `nupp check` is where `@aot` refuses.

| Area | Ordinary Nupp expresses | Materializes | `@aot` refuses |
| --- | --- | --- | --- |
| Vectors | Every operation in the table, as named functions over struct fields. `add`, `cross` and `copy` return a fresh struct; `addInto` writes a destination; `dot` and `length` return a number. Assignment shares the struct, so `copy` is the only independent value. | A returned `Vec3` is 32 B per call. `addInto`, `dot`, `length` and scalar multi-return chains are 0 B. | A constructor call, so every returned-result form (`return Vec3(...)`) and every local temporary (`local t = Vec3()`): `NUPP2903`. Destination forms, `dot`, `length`, `math.sqrt` and an in-place `crossInto(out, out, c)` that loads before it stores are admitted. |
| Matrices | Identity, multiply, transpose and inverse over a `float64[16]` field, written as loops or unrolled. | Each `a.m[i]` read or write of the inline array is 80 B, so a loop `mulInto` is 11,520 B per call (144 accesses). Binding `const am = a.m` once leaves one 80 B view per matrix. | A returned or temporary `Mat4`: `NUPP2903`. A destination `mulInto` over fixed-array fields is admitted. |
| Quaternions | Multiply, conjugate, normalize, axis-angle and slerp, with `math.sin`, `math.cos` and `math.acos`. | A returned `Quat` is 32 B per call; `quatMulInto` is 0 B. | A returned `Quat`: `NUPP2903`. `math.sin`, `math.cos`, `math.tan` and `error(...)` are admitted. |
| Transforms | Composition and point/direction transform over nested `Transform3` fields; the projection needs `math.tan`. | Each nested field read (`t.scale.x`) is 80 B, so a point transform is 480 B per call (6 reads). | A returned or temporary result: `NUPP2903`. Nested field reads and destination writes are admitted. |
| Bounds | Empty/expand/merge/overlap over nested `min`/`max` `Vec3` fields. | Each nested field access is 80 B, so a one-axis `expand` is 320 B per call (4 accesses). | A returned `Aabb3`: `NUPP2903`. Destination forms are admitted. |
| Batches | Points over `table.Array` AoS rows and `"columnar"` SoA fields, through `span.Span`/`span.WriteSpan`. A struct element passed to a helper needs `exclusive` on that parameter: `NUPP2603`, in ordinary code and in `@aot` alike. | SoA field reads are 0 B per row, plus about 300 B per batch for the view. An AoS element access (`rows[i].x`) is 80 B, so a three-field translate is 480 B per row. Reading a `Mat4` field inside the loop adds 80 B per entry read (960 B per row for 12). | Admitted: columnar and packed spans, a span passed to another `@aot` function, and a span element passed to an `exclusive` destination helper. |
| Precision | `math.f32` binary32 operations, which round each step; a `float32` field read widens and plain operators compute binary64. | Nothing beyond the struct costs above. | Admitted: `math.f32.add`/`mul`/`sub` on `float32` struct fields. |

Structural refusals apply to every area in the same way: a nested function, varargs,
`goto`, an interpolated string, an optional call or index, or an `@unsafe`
construct is `NUPP2903`; `@aot` on anything but a replaceable top-level local
function is `NUPP2902`. A native-only entry reached from Lua is `NUPP2910`, and
a write to a native-only aggregate's field is `NUPP2911`. A record parameter,
which a GC-managed geometry type would be, is not refused by `nupp check`.

On the native core an aliased `math.tan` (`local tan = math.tan`) and a trig call
whose argument is itself a call are nil at run time, in ordinary code and in
`@aot` (nupp-lang/nupp#296). The Tecs camera's aliasing form hits it. The
runtime spec's [`math-library-values`](../../runtime/nupp-native-runtime/nupp-native-runtime.md#tasks)
task fixes it on the core.

The missing representations are therefore a fresh or temporary fixed-layout
value inside `@aot`, and an access to a nested struct, inline array or AoS
element that does not materialize a view. Both block allocation-free
returned-result and composed forms; the destination forms already express the
operation table.

Operator convenience is a separate question. A struct cannot declare an
operator: `metamethod __add` inside a struct is `NUPP2118`, an inline
`function __add` is an ordinary method, and `a + b` on two structs is
`NUPP2003`. A record with an installed `__add` contract works in ordinary code
and costs 176 B per `+`. None of this blocks an operation, because every
operator has a named form.

### Odin comparison

[Odin's language](https://odin-lang.org/docs/overview/) has fixed-array arithmetic,
swizzles, matrix types, and quaternion types. Its
[linear-algebra library](https://pkg.odin-lang.org/core/math/linalg/) supplies
ordinary geometric operations. That is a real authoring advantage beyond SIMD.

Match convenient geometric expression and representation control through Nupp's
existing library/type machinery where possible. Adopting every Odin built-in
is not necessary to provide the same useful operations.

### Relationship to other plans

- Native composition uses the existing `@aot` subset, which the compiler
  lowers with the rest of the program. Where a geometry destination form or fixed-layout
  intermediate falls outside that subset, this spec extends the compiler for
  that measured case only. The scalar library and its reference tests do not
  wait for this work.
- [Parallel game storage](../../runtime/parallel-game-storage.md#design) composes batch geometry over
  checked partitions. A geometry operation itself need not start a worker pool.
- Native SoA lowering already exists for supported CPU fields. Reuse it; AoS
  and SoA are storage choices, not different mathematics.
- [Allocator policy](../../../done/standard-library/allocator.md#design) is not a dependency. Caller-owned values,
  spans, and reusable outputs suffice for the first library.

### Library design

#### Types and operations

The proposed namespace is `math.geometry`, with explicitly selected `f32` and `f64`
families. This avoids changing the existing compiler-owned `math` scalar
surface. One family-selection rule holds throughout the library.

Use fixed-layout `Vec2`, `Vec3`, `Vec4`, `Mat3`, `Mat4`, and `Quat` types in each
family. Add `Transform3`, `Aabb2`, and `Aabb3` where the first consumers need
them. Do not store these as arrays of Lua tables or attach hidden allocations
to component access. Do not require a new primitive type to begin the library.

The first operation set is:

| Area | Required operations |
| --- | --- |
| Vectors | Construction, explicit copy/conversion, add/subtract, scaling, component product, dot, 3D cross, length, normalization, interpolation |
| Matrices | Identity, multiplication, transpose, checked inverse, basis/translation/scale construction |
| Quaternions | Identity, normalization, multiplication, conjugate/inverse, axis-angle conversion, vector rotation, shortest-path nlerp/slerp |
| Transforms | Composition, position/direction transformation, inverse, explicit projection/divide |
| Bounds | Empty/valid bounds, expand/merge, containment/overlap, transformed bounds |

Keep scalar-returning operations simple. Supply caller-destination forms for
aggregate results in hot code, alongside convenient returned-result forms.
For example, `addInto` writes an existing destination while `add` returns a
result. The API check task confirms each signature and ownership mode.
Promise no hot-loop managed allocation for the destination/batch forms only
after their source contracts and execution evidence establish it.

Use named operations. Show an example of the desired arithmetic syntax and
the current metamethod limitation in the docs, but do not make this library
depend on a general operator-overloading redesign. Any later operator form must
have exactly the same semantics as its named operation and work consistently
outside AOT. Built-in SIMD operators are not evidence that struct operators
already satisfy that requirement.

#### Value, alias, and ownership behavior

Follow existing struct assignment and argument semantics. A convenient returned
result is fresh unless the operation explicitly returns a borrowed view; assigning
a struct reference does not silently become an independent value copy. Provide
an explicit copy operation for callers that need one. Preserve identity whenever
ordinary Nupp can observe it.

Destination operations must state whether output may overlap inputs. Default
checked calls reject incompatible exclusive/shared overlap. Where an in-place
operation is useful, give it an explicit single-owner form and load every required
input component before overwriting it. Do not depend on argument order or
unproved native `restrict` assumptions to make an alias accidentally work.

Batch operations accept spans/views, obey their relative indexes and offsets,
and keep storage ownership with the caller. Initially support fully disjoint
output/input views and deliberately defined exact in-place operations; reject
partial overlap unless a memmove-like traversal is part of that API's contract.

#### Numeric contracts

The `f32` family rounds arithmetic at explicitly defined binary32 operations;
`f64` uses ordinary binary64. Implement the reference with the existing fixed-width
surface where appropriate. A `float` field alone must not change the arithmetic
width: current ordinary Nupp operators still compute in binary64.

Conversions between families are explicit. Dot products, matrix products, and
quaternion composition have a documented evaluation/reduction order. SIMD width,
function extraction, or AOT selection must not silently reassociate or contract
them. Relaxed implementations need the existing named relaxation contracts and
must remain visibly distinct in artifacts and documentation.

Specify error behavior before implementing each routine:

- `try` normalization/inverse/projection forms report failure as ordinary result
  data and leave a supplied destination unchanged on failure.
- Zero/non-finite vectors, zero/non-finite quaternions, singular matrices, invalid
  projection parameters, and zero perspective divisors have explicit cases.
- Near-singular decisions use a documented tolerance parameter and scaling rule,
  not an unexplained library-wide epsilon. Normalize with numerically robust
  scaling where the supported arithmetic contract allows it.
- Basic arithmetic follows its underlying NaN/infinity/signed-zero contract.
  Do not turn every unchecked math operation into a catchable exception.
- Quaternion component equality differs from rotation equivalence (`q` and `-q`).
  Normalization does not silently canonicalize sign; interpolation handles the
  chosen shortest-path convention explicitly, including near-identical endpoints.
- Transcendental-based routines state an error/tolerance contract. Do not claim
  cross-platform bit identity merely because basic arithmetic is reproducible.

#### Coordinate and storage conventions

Use radians and make quaternion component order `(x, y, z, w)` explicit. Use
column-major matrix storage with column-vector mathematics, so `A * B` applies
`B` first. Align the first Tecs adapters with its right-handed, negative-Z camera
and `[0, 1]` depth convention. Other clip-space/handedness policies are explicit
constructor options or named adapters, not global mutable settings.

Distinguish positions (`w = 1`), directions (`w = 0`), normal transformation
(inverse transpose as required), and projective division. A convenience transform
must not hide a divide or normalize every direction automatically.

CPU struct layout, C ABI, SoA columns, and GPU buffer layout are different facts.
Reflect/validate the relevant layout at each boundary. A three-float vector must
not acquire a public fourth component because a CPU SIMD instruction has four
lanes; conversely, GPU alignment may require explicit padding. Never upload a
raw CPU aggregate while assuming WGSL/SPIR-V has the same offsets or stride.

### Scope

New library and compiler sources stay readable by the pinned stage zero until
its release and pin sequence permits newer syntax.

Tecs lives in its own repository. Tasks here keep a copy of the Tecs camera
and transform calculations as fixtures and benchmarks in this repository; the
change to Tecs itself is outside this spec.

CPU scalar and batch SIMD are required. Unsupported Wasm and GPU forms are
explicit refusals and do not silently change representation. Native code
for all of it comes from the one route in the
[partial-evaluation compiler](../../../done/compiler/partial-evaluation-compiler.md#tasks),
and GPU kernels are built by `gpu-map-kernels` in
[gpu-kernels](../../../done/compiler/gpu-kernels.md#tasks).
In [vectorization](../../compiler/vectorization.md#tasks), `graph-vectorize` brings the first integer vector operations,
the offline optimizer's `opt-slp` float lanes, and `simd-native-route` compiles explicit
`nupp.simd` values to them. The batch forms are written with explicit `nupp.simd` values
(`geometry-simd-batches`) and run on the scalar lane runtime until
`simd-native-route` lands; `geometry-simd-native` then checks their native
vector code. No task here adds a kernel or GPU emitter. General
collision and physics algorithms, arbitrary matrix dimensions, operator syntax
redesign and universal CPU/GPU bit identity are outside this spec.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_geometry_baseline["geometry-baseline Prepare the geometry design and comparison workloads"]
    geometry_controls["geometry-controls Retain representative geometry controls"]
    geometry_api_layouts["geometry-api-layouts Verify the proposed geometry API and layouts"]
    geometry_conventions["geometry-conventions Specify the conventions and exceptional-input behavior above with worked examples"]
    geometry_expressibility["geometry-expressibility Record what current Nupp can express, what materializes, and what AOT refuses"]
  end
  subgraph phase_geometry_operation_table["geometry-operation-table Implement the operation table using ordinary checked Nupp and fixed storage."]
    geometry_vectors["geometry-vectors Implement the vector operations"]
    geometry_matrices["geometry-matrices Implement the matrix operations"]
    geometry_quaternions["geometry-quaternions Implement the quaternion operations"]
    geometry_transforms["geometry-transforms Implement the transform operations"]
    geometry_bounds["geometry-bounds Implement the bounds operations"]
  end
  subgraph phase_geometry_correctness["geometry-correctness Verify independent geometry behavior"]
    geometry_reference_cases["geometry-reference-cases Add independent numerical reference cases"]
    geometry_edge_cases["geometry-edge-cases Test floating-point and geometric edge cases"]
    geometry_tecs_adapter["geometry-tecs-adapter Preserve existing Tecs conventions in a small adapter before any broad port."]
    geometry_tecs_replacement["geometry-tecs-replacement Replace one real Tecs geometry calculation or add its general-library adapter"]
  end
  subgraph phase_geometry_targets["geometry-targets Implement and compare independent target routes"]
    geometry_core_lowering["geometry-core-lowering Inspect the current core lowering and allocation profile on measured cases."]
    geometry_borrowed_destinations["geometry-borrowed-destinations Carry borrowed destinations and fixed-layout intermediates through @aot helpers"]
    geometry_result_identity["geometry-result-identity Preserve returned-result identity when it escapes; eliminate materialized temporaries only where valid"]
    geometry_simd_batches["geometry-simd-batches Run batches over existing AoS spans and SoA fields, with required SIMD where permitted"]
    geometry_batch_edge_cases["geometry-batch-edge-cases Cover offsets, tails, empty inputs, disjoint/in-place variants, and unchanged reduction ordering"]
    geometry_destination_effects["geometry-destination-effects Verify the destination/batch forms under existing effect checks"]
    geometry_simd_native["geometry-simd-native Run the geometry batches as native vector code"]
    geometry_scalar_routes["geometry-scalar-routes Exercise the supported scalar library on the current native routes"]
    geometry_gpu_prototype["geometry-gpu-prototype Prototype a small already-admissible GPU transform/dot subset with validated buffer layouts"]
  end
  subgraph phase_geometry_finish["geometry-finish Measure and document the geometry operations"]
    geometry_operation_timing["geometry-operation-timing Measure single operations and long batches"]
    geometry_tecs_comparison["geometry-tecs-comparison Compare current Tecs geometry against the library"]
    geometry_docs["geometry-docs Document geometry operations and layout contracts"]
  end
  subgraph phase_geometry_browser["geometry-browser Run the scalar library in the browser"]
    geometry_browser_start["geometry-browser-start Confirm a browser runtime has landed"]
    geometry_browser_routes["geometry-browser-routes Exercise the scalar library on the browser and portable routes"]
  end
  spec_vectorization[["spec vectorization"]]
  spec_gpu_kernels[["spec gpu-kernels"]]
  geometry_api_layouts --> geometry_conventions
  geometry_controls --> geometry_vectors
  geometry_conventions --> geometry_vectors
  geometry_expressibility --> geometry_vectors
  geometry_vectors --> geometry_matrices
  geometry_matrices --> geometry_quaternions
  geometry_quaternions --> geometry_transforms
  geometry_transforms --> geometry_bounds
  geometry_bounds --> geometry_reference_cases
  geometry_bounds --> geometry_edge_cases
  geometry_bounds --> geometry_tecs_adapter
  geometry_tecs_adapter --> geometry_tecs_replacement
  geometry_reference_cases --> geometry_core_lowering
  geometry_edge_cases --> geometry_core_lowering
  geometry_tecs_replacement --> geometry_core_lowering
  geometry_core_lowering --> geometry_borrowed_destinations
  geometry_borrowed_destinations --> geometry_result_identity
  geometry_reference_cases --> geometry_simd_batches
  geometry_edge_cases --> geometry_simd_batches
  geometry_tecs_replacement --> geometry_simd_batches
  geometry_simd_batches --> geometry_batch_edge_cases
  geometry_batch_edge_cases --> geometry_destination_effects
  geometry_destination_effects --> geometry_simd_native
  geometry_reference_cases --> geometry_scalar_routes
  geometry_edge_cases --> geometry_scalar_routes
  geometry_tecs_replacement --> geometry_scalar_routes
  geometry_reference_cases --> geometry_gpu_prototype
  geometry_edge_cases --> geometry_gpu_prototype
  geometry_tecs_replacement --> geometry_gpu_prototype
  geometry_result_identity --> geometry_operation_timing
  geometry_simd_native --> geometry_operation_timing
  geometry_scalar_routes --> geometry_operation_timing
  geometry_gpu_prototype --> geometry_operation_timing
  geometry_result_identity --> geometry_tecs_comparison
  geometry_simd_native --> geometry_tecs_comparison
  geometry_scalar_routes --> geometry_tecs_comparison
  geometry_gpu_prototype --> geometry_tecs_comparison
  geometry_operation_timing --> geometry_docs
  geometry_tecs_comparison --> geometry_docs
  geometry_docs --> geometry_browser_start
  geometry_browser_start --> geometry_browser_routes
  spec_vectorization --> geometry_simd_native
  spec_gpu_kernels --> geometry_gpu_prototype
```
<!-- /task-graph -->

## Tasks

The longest chain runs API check, conventions, library, native lowering,
measurement and docs. Each needs the one before: the library is written
against the checked API, native lowering needs the library, and the docs
report the measurements.

- [x] `geometry-baseline` Prepare the geometry design and comparison workloads (**PARALLEL**) (**PHASE**)
  - [x] `geometry-controls` Retain representative geometry controls
    - Fixtures in this repository reproduce the Tecs camera/transform calculations, scalar dot/cross chains and batch point/bounds transforms with their current outputs.
  - [x] `geometry-api-design` Verify proposed layouts and specify conventions
    - [x] `geometry-api-layouts` Verify the proposed geometry API and layouts
      - A checked example declares the Design's types, namespace, constructors, destination and returned forms, precision families and alias rules, and `nupp check` accepts it. Any name or signature the checker forces to change is changed in the Design section in the same PR.
    - [x] `geometry-conventions` Specify the conventions and exceptional-input behavior above with worked examples
      - Doc tests show each coordinate convention and each exceptional input from the numeric contracts with its expected result.
  - [x] `geometry-expressibility` Record what current Nupp can express, what materializes, and what AOT refuses
    - The Design section lists, per operation area, what ordinary Nupp expresses, what it materializes and what `@aot` refuses, with the diagnostic code. Operator convenience is listed apart from a missing representation.
- [x] `geometry-operation-table` Implement the operation table using ordinary checked Nupp and fixed storage. (**PHASE**)
  - [x] `geometry-vectors` Implement the vector operations
    - Door: one-way: adds the public `math.geometry` namespace with its `f32` and `f64` vector types and operations, which the Tecs camera replacement calls. It starts with the vector row only, and each later row is its own leaf. It is the typed layer over the smaller flat `math.mat4` and `math.vec3` arithmetic in `math-matrix-math.md`, not a second copy of it.
    - `math.geometry` provides the Vectors row of the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
  - [x] `geometry-matrices` Implement the matrix operations
    - Door: one-way: adds the public `math.geometry` matrix types and operations, which the Tecs camera replacement calls.
    - `math.geometry` provides the Matrices row of the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
  - [x] `geometry-quaternions` Implement the quaternion operations
    - Door: one-way: adds the public `math.geometry` quaternion types and operations, which Tecs transform code calls.
    - `math.geometry` provides the Quaternions row of the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
  - [x] `geometry-transforms` Implement the transform operations
    - Door: one-way: adds the public `math.geometry` transform types and operations, which the Tecs camera replacement calls.
    - `math.geometry` provides the Transforms row of the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
  - [x] `geometry-bounds` Implement the bounds operations
    - Door: one-way: adds the public `math.geometry` bounds types and operations, which the retained batch bounds fixture calls.
    - `math.geometry` provides the Bounds row of the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
- [x] `geometry-correctness` Verify independent geometry behavior (**PARALLEL**) (**PHASE**)
  - [x] `geometry-reference-cases` Add independent numerical reference cases
    - Analytic cases and independent reference calculations cover multiplication, inversion, rotation, composition, projection and transformed bounds. Exact operations meet their bit contracts and approximate ones meet named error bounds.
  - [x] `geometry-edge-cases` Test floating-point and geometric edge cases
    - Tests cover zeros, subnormals, extreme magnitudes, non-finite inputs, signed zero, singular/ill-conditioned matrices, quaternion antipodes and failure atomicity.
  - [x] `geometry-tecs` Match the Tecs conventions
    - [x] `geometry-tecs-adapter` Preserve existing Tecs conventions in a small adapter before any broad port.
      - Door: one-way: adds a public `math.geometry` convention adapter (right-handed, negative-Z, `[0, 1]` depth), which the Tecs camera replacement calls.
      - A `math.geometry` adapter for the right-handed, negative-Z, `[0, 1]` depth convention reproduces the retained Tecs fixture outputs.
    - [x] `geometry-tecs-replacement` Replace one real Tecs geometry calculation or add its general-library adapter
      - The retained Tecs camera calculation runs through the library and adapter with the same units, conventions, result lifetime and outputs as the fixture.
- [ ] `geometry-targets` Implement and compare independent target routes (**PARALLEL**) (**PHASE**)
  - [ ] `geometry-native-aggregation` Compose geometry helpers natively
    - [x] `geometry-core-lowering` Inspect the current core lowering and allocation profile on measured cases.
      - A benchmark reports the managed allocations and materialized temporaries of a composed transform on the native core.
    - [ ] `geometry-borrowed-destinations` Carry borrowed destinations and fixed-layout intermediates through `@aot` helpers
      - A composed `@aot` transform that calls geometry destination forms checks and runs on the native core. Each case the subset still refuses is listed with its diagnostic code, and the compiler is extended only for a refusal a measured case shows.
    - [ ] `geometry-result-identity` Preserve returned-result identity when it escapes; eliminate materialized temporaries only where valid
      - The composed transform's hot path has no per-operation managed allocation or payload repacking. Tests show an escaping returned result keeps its identity.
  - [ ] `geometry-batch-simd` Run geometry batches with SIMD
    - [ ] `geometry-simd-batches` Run batches over existing AoS spans and SoA fields, with required SIMD where permitted
      - Door: one-way: adds public batch forms over spans and SoA fields, which the retained batch point and bounds fixtures call.
      - Batch forms run over AoS spans and SoA fields, using required SIMD where the operation and arithmetic contract permit it.
      - Each batch form is written with explicit `nupp.simd` values, and a test compares it with the scalar operation applied to each element.
    - [ ] `geometry-batch-edge-cases` Cover offsets, tails, empty inputs, disjoint/in-place variants, and unchanged reduction ordering
      - Tests cover offsets, tails, empty inputs, disjoint and in-place variants, and unchanged reduction ordering across supported CPU tiers.
    - [ ] `geometry-destination-effects` Verify the destination/batch forms under existing effect checks
      - Destination and batch forms pass the existing effect checks, and no form claims `noalloc` that only an optimized build satisfies.
    - [ ] `geometry-simd-native` Run the geometry batches as native vector code
      - Depends on spec: `vectorization`
      - `simd-native-route` is ticked in the [vectorization](../../compiler/vectorization.md#tasks) task list on `core-dev`, or in its copy under `specs/done/`.
      - A test runs each batch form as compiled code on ARM64 and x86-64 and shows it makes no call into the scalar lane runtime (`src/nupp/compiler/vm/scalarlanes.nupp`) for an operation and width the target selects.
      - Compiled and interpreted runs of each batch form agree bit for bit on the `geometry-batch-edge-cases` inputs, and a benchmark reports each batch form against the scalar operation applied to each element.
  - [x] `geometry-scalar-routes` Exercise the supported scalar library on the current native routes
    - The scalar library tests pass on the native routes.
  - [x] `geometry-gpu-prototype` Prototype a small already-admissible GPU transform/dot subset with validated buffer layouts
    - Depends on spec: `gpu-kernels`
    - A GPU transform/dot subset with validated buffer layouts matches the CPU results under its numeric contract, or the subset is refused with a precise unsupported capability.
    - Kernels are emitted by `gpu-map-kernels` in [gpu-kernels](../../../done/compiler/gpu-kernels.md#tasks). The refusal is for a capability the rebuilt emitters lack, not for their absence.
- [ ] `geometry-finish` Measure and document the geometry operations (**PHASE**)
  - [ ] `geometry-performance` Measure geometry operations and compare the Tecs control (**PARALLEL**)
    - [ ] `geometry-operation-timing` Measure single operations and long batches
      - A benchmark reports single-object gameplay operations and long batches separately, with allocation counts, boundary cost, code size and full transform cost.
    - [ ] `geometry-tecs-comparison` Compare current Tecs geometry against the library
      - A benchmark compares the retained hand-written Tecs code, library calls, their native variants and equivalent C at matching precision and order, including what `-O3` already does.
  - [ ] `geometry-docs` Document geometry operations and layout contracts
    - The docs give supported operations, numeric, layout and alias contracts, examples, an operation/target capability matrix with explicit refusals, and measured outcomes without promising a universal speedup.
- [ ] `geometry-browser` Run the scalar library in the browser (**PHASE**)
  - [ ] `geometry-browser-start` Confirm a browser runtime has landed (**MANUAL**)
    - `core-dev` builds a browser program that runs the native core, and a person confirms on the phase PR that the browser work may start.
  - [ ] `geometry-browser-routes` Exercise the scalar library on the browser and portable routes
    - The scalar library tests pass on the browser and portable routes. Wasm AOT is tested on its own when admitted, not inferred from CPU success.
