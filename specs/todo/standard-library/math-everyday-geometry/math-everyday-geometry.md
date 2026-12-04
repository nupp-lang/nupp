---
repo: nupp
category: Standard library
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
The library uses the public names below.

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

### Odin comparison

[Odin's language](https://odin-lang.org/docs/overview/) has fixed-array arithmetic,
swizzles, matrix types, and quaternion types. Its
[linear-algebra library](https://pkg.odin-lang.org/core/math/linalg/) supplies
ordinary geometric operations. That is a real authoring advantage beyond SIMD.

Match convenient geometric expression and representation control through Nupp's
existing library/type machinery where possible. Adopting every Odin built-in
is not necessary to provide the same useful operations.

### Relationship to other plans

- Native composition uses the existing `@aot` subset, which the VM lowers with
  the rest of the program. Where a geometry destination form or fixed-layout
  intermediate falls outside that subset, this spec extends the compiler for
  that measured case only. The scalar library and its reference tests do not
  wait for this work.
- [Parallel game storage](../../runtime/parallel-game-storage.md#design) composes batch geometry over
  checked partitions. A geometry operation itself need not start a worker pool.
- Native SoA lowering already exists for supported CPU fields. Reuse it; AoS
  and SoA are storage choices, not different mathematics.
- [Allocator policy](../allocator.md#design) is not a dependency. Caller-owned values,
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
explicit refusals and do not silently change representation. General
collision and physics algorithms, arbitrary matrix dimensions, operator syntax
redesign and universal CPU/GPU bit identity are outside this spec.

## Tasks

The longest chain runs API check, conventions, library, native lowering,
measurement and docs. Each needs the one before: the library is written
against the checked API, native lowering needs the library, and the docs
report the measurements.

- [ ] `geometry-baseline` Prepare the geometry design and comparison workloads (**PARALLEL**)
  - [ ] `plan-5d99721df287aff071` Retain representative geometry controls
    - Fixtures in this repository reproduce the Tecs camera/transform calculations, scalar dot/cross chains and batch point/bounds transforms with their current outputs.
  - [ ] `geometry-api-design` Verify proposed layouts and specify conventions
    - [ ] `plan-e7ffd6136511b810eb` Verify the proposed geometry API and layouts
      - A checked example declares the Design's types, namespace, constructors, destination and returned forms, precision families and alias rules, and `nupp check` accepts it. Any name or signature the checker forces to change is changed in the Design section in the same PR.
    - [ ] `plan-66da90bdb5af0e10c7` Specify the conventions and exceptional-input behavior above with worked examples
      - Doc tests show each coordinate convention and each exceptional input from the numeric contracts with its expected result.
  - [ ] `plan-886331b0a35ce77ec8` Record what current Nupp can express, what materializes, and what AOT refuses
    - The Design section lists, per operation area, what ordinary Nupp expresses, what it materializes and what `@aot` refuses, with the diagnostic code. Operator convenience is listed apart from a missing representation.
- [ ] `plan-e74f7cd38adb506cbf` Implement the operation table using ordinary checked Nupp and fixed storage.
  - `math.geometry` provides every operation in the operation table for the `f32` and `f64` families in ordinary checked Nupp with fixed storage, and each operation has a test.
- [ ] `geometry-verify` Verify the library and lower it to each target (**PARALLEL**)
  - [ ] `geometry-correctness` Verify independent geometry behavior (**PARALLEL**)
    - [ ] `plan-f41aaa804cccf4cfc6` Add independent numerical reference cases
      - Analytic cases and independent reference calculations cover multiplication, inversion, rotation, composition, projection and transformed bounds. Exact operations meet their bit contracts and approximate ones meet named error bounds.
    - [ ] `plan-68283ce329630018dc` Test floating-point and geometric edge cases
      - Tests cover zeros, subnormals, extreme magnitudes, non-finite inputs, signed zero, singular/ill-conditioned matrices, quaternion antipodes and failure atomicity.
    - [ ] `geometry-tecs` Match the Tecs conventions
      - [ ] `plan-6589a2ef888b7e5296` Preserve existing Tecs conventions in a small adapter before any broad port.
        - A `math.geometry` adapter for the right-handed, negative-Z, `[0, 1]` depth convention reproduces the retained Tecs fixture outputs.
      - [ ] `plan-c9271845a5944346d8` Replace one real Tecs geometry calculation or add its general-library adapter
        - The retained Tecs camera calculation runs through the library and adapter with the same units, conventions, result lifetime and outputs as the fixture.
  - [ ] `geometry-targets` Implement and compare independent target routes (**PARALLEL**)
    - [ ] `geometry-native-aggregation` Compose geometry helpers natively
      - [ ] `plan-9bad136eb8b17ce544` Inspect the current core lowering and allocation profile on measured cases.
        - A benchmark reports the managed allocations and materialized temporaries of a composed transform on the native core.
      - [ ] `plan-a662fe633b8080a01e` Carry borrowed destinations and fixed-layout intermediates through `@aot` helpers
        - A composed `@aot` transform that calls geometry destination forms checks and runs on the native core. Each case the subset still refuses is listed with its diagnostic code, and the compiler is extended only for a refusal a measured case shows.
      - [ ] `plan-1acd558b4bd44fcfe1` Preserve returned-result identity when it escapes; eliminate materialized temporaries only where valid
        - The composed transform's hot path has no per-operation managed allocation or payload repacking. Tests show an escaping returned result keeps its identity.
    - [ ] `plan-50b44a7052f47a22ba` Verify the destination/batch forms under existing effect checks
      - Destination and batch forms pass the existing effect checks, and no form claims `noalloc` that only an optimized build satisfies.
    - [ ] `geometry-batch-simd` Run geometry batches with SIMD
      - [ ] `plan-24cc974611ed13b50b` Run batches over existing AoS spans and SoA fields, with required SIMD where permitted
        - Batch forms run over AoS spans and SoA fields, using required SIMD where the operation and arithmetic contract permit it.
      - [ ] `plan-7660356555dcf0a483` Cover offsets, tails, empty inputs, disjoint/in-place variants, and unchanged reduction ordering
        - Tests cover offsets, tails, empty inputs, disjoint and in-place variants, and unchanged reduction ordering across supported CPU tiers.
    - [ ] `plan-5eb6e16282c7cb9ac4` Exercise the supported scalar library on current native and browser/portable routes
      - The scalar library tests pass on the native and browser/portable routes. Wasm AOT is tested on its own when admitted, not inferred from CPU success.
    - [ ] `plan-7e53b50d92694c5dc2` Prototype a small already-admissible GPU transform/dot subset with validated buffer layouts
      - A GPU transform/dot subset with validated buffer layouts matches the CPU results under its numeric contract, or the subset is refused with a precise unsupported capability.
- [ ] `geometry-performance` Measure geometry operations and compare the Tecs control (**PARALLEL**)
  - [ ] `plan-051977a17af7cb3a60` Measure single operations and long batches
    - A benchmark reports single-object gameplay operations and long batches separately, with allocation counts, boundary cost, code size and full transform cost.
  - [ ] `plan-11ae61d1e307f5a333` Compare current Tecs geometry against the library
    - A benchmark compares the retained hand-written Tecs code, library calls, their native variants and equivalent C at matching precision and order, including what `-O3` already does.
- [ ] `plan-efec7f4622082a2d4c` Document geometry operations and layout contracts
  - The docs give supported operations, numeric, layout and alias contracts, examples, an operation/target capability matrix with explicit refusals, and measured outcomes without promising a universal speedup.
