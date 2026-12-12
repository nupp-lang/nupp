---
repo: nupp
category: Standard library
---

# Matrix and three-dimensional vector math

## Design

Status: proposed. The current core is the implementation target.

Date: 2026-09-20

Source baseline: Nupp `3182575387693a9ab2145404247a459a7df11d63`,
Tecs `282df34a181e18b45eef17aadd3c3c2e6b9a1f90`

Relationship to other plans:

- [Everyday geometry](../../../todo/standard-library/math-everyday-geometry/math-everyday-geometry.md#design) proposes a typed `math.geometry`
  with `Vec3`, `Mat4`, `Transform3` and bounds. This plan is strictly smaller
  and lands underneath it: the arithmetic in the representation every current
  consumer actually holds. It is not an alternative to that plan and does not
  decide its type questions.

### Decision

Add `mat4` and `vec3` families to the public `math` surface,
operating on flat `{number}` storage at a caller-supplied offset, column-major,
matching the convention `math.quat.tomatrix` already established.

Do not introduce a `Mat4` value type in this work. The typed surface belongs to
`math.geometry`, over this arithmetic rather than beside it.

### Why the offset form is the primitive

`everyday-geometry.md` says "Supply caller-destination forms for aggregate
results in hot code, alongside convenient returned-result forms," which reads
as an optimization over a value-returning default. For 4x4 matrices that has
the relationship backwards, and the evidence is every existing consumer.

Inspected in Tecs at the baseline above, the complete set of 4x4 matrix code is
four sites, and not one of them holds a matrix as a value:

- `src/tecs/gfx/camera3d.nupp:200` computes world-to-clip by folding the
  projection into the inverse camera transform algebraically and writing sixteen
  floats directly. Its own comment at line 237 says "without temporary
  matrices." The clip-to-world inverse beside it is written closed-form; no
  general matrix inverse is called, and Tecs has no caller for one anywhere.
- `src/tecs/gfx/models.nupp:282`, `multiply(a, ao, b, bo, out, oo)`, is the only
  4x4 product in the engine. It takes three arrays and three offsets because it
  walks a glTF node hierarchy —
  `multiply(worlds, (node.parent - 1) * 16 + 1, locals, offset, worlds, offset)`
  at line 565 — where every matrix lives packed in one array indexed by node.
- `src/tecs/gfx/models.nupp:294`, `compose(pose, po, out, offset)`, builds a
  matrix from a ten-float TRS pose at an offset and writes it at another, for
  the same reason.
- `src/tecs/gfx/models.nupp:336`, `writeTransform`, decomposes the other
  direction, glTF's authored 4x4 into TRS, including the determinant test at
  line 340 that flips one scale axis for a mirrored basis.

Downstream, `src/tecs/internal/meshpacket.nupp:247` takes the camera matrix and
immediately narrows it lane by lane into an f32 writer bound for a GPU buffer.
Joint palettes at `models.nupp:594` are the same shape: many matrices, packed,
written once, uploaded.

A value type serves none of these without a copy at every boundary. The offset
form serves a single-matrix caller with `offset = 1`. That asymmetry is the
whole argument, and it is specific to matrices — `vec2` already returns its
components as multiple values and there is no reason `vec3` should not.

### Existing capability and the remaining boundary

`math` supplies `i32`, `u32`, `u64`, `f32`, `vec2` and `quat`
(`src/nupp/compiler/runtime/math.nupp:308`, `:375`, `:494`, `:559`, `:777`,
`:944`), declared as `nupp.MathLibrary` at
`src/nupp/compiler/decls/prelude.d.nupp:2889`. There is no `vec3` and no `mat4`.

`quat` landed on `main` between `0f803472` and `31825753` and already reaches
across the boundary this plan closes:

- `quat.basis(x, y, z, w)` answers nine numbers, a 3x3 in column-major order,
  for a caller folding a rotation into something larger.
- `quat.tomatrix(x, y, z, w, out: {number}, offset: integer): nil`
  (`src/nupp/compiler/runtime/math.nupp:1269`) writes a complete column-major
  4x4 — sixteen floats, rotation in the upper 3x3, `(0, 0, 0, 1)` in the fourth
  column — at an arbitrary offset into caller storage.

`tomatrix` is therefore already `mat4`'s first operation, shipped, with the
convention fixed. What is missing is everything that would consume what it
writes. The conventions this plan inherits rather than chooses:

- Column-major, sixteen contiguous numbers.
- Offsets are caller-supplied and base-agnostic; the library never assumes 0 or
  1. `models.nupp` uses 1-based (`(index - 1) * 16 + 1`) and `camera3d.nupp`
  uses 0-based (`m[0]` through `m[15]`); both work against the same operations.
- Right-handed world, `(x, y, z, w)` quaternion order, local-to-world
  orientation, `[0, 1]` clip depth — the conventions `camera3d.nupp:1-27`
  documents and `everyday-geometry.md:50` already cites as the reference.

### Library design

#### `math.mat4`

All destinations are `out: {number}` with an `offset: integer`. Aliasing between
a source and the destination is permitted only where noted.

| Operation | Signature | Notes |
| --- | --- | --- |
| `identity` | `(out, offset): nil` | |
| `multiply` | `(a, ao, b, bo, out, oo): nil` | Tolerates `out` aliasing either input; `models.nupp:565` writes back into `worlds` |
| `transpose` | `(m, mo, out, oo): nil` | Tolerates an in-place transpose |
| `compose` | `(x, y, z, qx, qy, qz, qw, sx, sy, sz, out, offset): nil` | TRS to matrix; the quaternion must be unit length, as it must for `quat.basis` |
| `decompose` | `(m, mo, out, oo): boolean` | Writes a ten-number TRS pose; false for a zero scale axis or shear, leaving `out` unchanged |
| `transformPoint` | `(m, mo, x, y, z): (number, number, number)` | Applies translation |
| `transformDirection` | `(m, mo, x, y, z): (number, number, number)` | Ignores translation |
| `project` | `(m, mo, x, y, z): (number, number, number)` | Transforms and divides by w; raises when w is zero rather than producing a backend-dependent infinity or NaN |
| `perspective` | `(verticalFov, aspect, near, far, out, offset): nil` | Column-major, `[0, 1]` depth; requires `0 < verticalFov < pi`, `aspect > 0`, `near > 0`, and `far > near` |
| `perspectiveInverse` | `(verticalFov, aspect, near, far, out, offset): nil` | The closed-form inverse of `perspective`, with the same validation |
| `invert` | `(m, mo, out, oo): boolean` | Alias-safe; false for a singular matrix, leaving `out` unchanged |

`decompose` accepts affine TRS matrices, not every affine matrix. It rejects a
zero scale axis and shear under the same tolerances as the Tecs implementation.
For a mirrored basis it puts the determinant's negative sign on x. That is a
canonical representation, not a promise to recover which authored scale axes
were negative. The destination form fits the packed pose the demonstrated
caller already holds, avoids ten simultaneous returns, and gives failure a
place to go without raising a Tecs-specific error from a general math library.

`invert` has no demonstrated consumer and is proposed on general grounds rather
than evidence. It is deferred to MM-4 and may be dropped if that milestone
finds no caller. `orthographic` is deferred with it: a plausible 2D or UI caller
is not the same thing as a current one.

`lookAt` is deliberately absent because no current consumer asks for it.
`quat.fromTo` is not a substitute for a look-at operation with an up vector: it
leaves roll underdetermined. Add that second rotation construction only when a
caller establishes its exact convention.

#### `math.vec3`

Mirror `vec2`'s representation and shared contracts: component arguments,
multiple return values, and no storage. Supply `add`, `subtract`, `scale`,
`multiply` (componentwise), `dot`, `cross`, `length`, `lengthSquared`,
`normalize`, `distance`, `distanceSquared`, `lerp`, `moveTowards`, `reflect`
and `project`. The three-dimensional `cross` answers three components rather
than `vec2.cross`'s scalar. Rotation and signed-angle operations are not copied:
in three dimensions they require an axis or another convention this family
does not choose.

Inherit `vec2`'s degenerate-value contract verbatim
(`src/nupp/compiler/decls/prelude.d.nupp:212`): normalizing a zero vector
answers `(0, 0, 0)`, and reflection across a zero normal answers the original
vector. Two families disagreeing about zero would be worse than either rule.

#### Where it lives

`src/nupp/compiler/runtime/math.nupp` with a declaration in
`src/nupp/compiler/decls/prelude.d.nupp`, as `Vec3Library` and `Mat4Library`
records added to `nupp.MathLibrary` beside `vec2` and `quat`.

Note what this commits to. That module's header states the contract: the
compiler recognizes qualified `math` paths and lowers them, so the Lua
half is "the same arithmetic written twice ... and the two have to agree bit for
bit." Nothing here needs a lowering on day one — `vec2` and `quat` are already
library-only — but adding to `math` rather than to a new module is what
makes a later lowering a compiler change rather than a surface change.

The stage-zero rule applies: this is `src/`, so the implementation uses only
what the pinned release understands, and `nupp fixpoint` is what catches a
violation.

### How this simplifies Tecs

Tecs deletes its private matrix arithmetic and keeps its conventions, which it
is already the written reference for.

- `src/tecs/gfx/models.nupp:282` `multiply` and `:294` `compose` are deleted
  outright and replaced by `math.mat4.multiply` and `.compose`. The two
  are ~30 lines of the hottest untested-in-isolation code in the model path.
- `src/tecs/gfx/models.nupp:336` `writeTransform` becomes a call to
  `mat4.decompose` into the packed pose already used by the model path, followed
  by assignment into a `mesh.Transform3D`. Its existing zero-scale and shear
  errors remain Tecs errors at the adapter boundary. The determinant sign
  handling — the part most likely to be subtly wrong and least likely to be
  noticed — moves to a library with its own coverage.
- `src/tecs/gfx/camera3d.nupp` keeps its fused write. This is the case where the
  port removes no code, and saying so is the honest accounting: the fused form
  is faster than `multiply(perspective, inverseView)` and should stay. What it
  gains is that `mat4.perspective` and `mat4.perspectiveInverse` become an
  independent second implementation of the same result, so a Tecs test can
  assert the fused path against the general one. Today the fused path is checked
  only against itself.
- `src/tecs/gfx/camera3d.nupp:212` keeps its explicit rejection of a zero
  orientation quaternion, then uses `quat.normalize` and `quat.basis`. The
  precheck matters because `quat.normalize(0, 0, 0, 0)` deliberately answers
  the identity while Camera3D has always rejected that state.

Net: roughly 120 lines removed from Tecs, one piece of hand-rolled numerics
(matrix decomposition) moved under test, and a cross-check for the camera that
does not exist today. No Tecs behavior changes, which is what makes this
verifiable — see MM-5.

The larger effect is on `everyday-geometry.md`. That plan cites camera3d as its
reference implementation; after this it cites a library, and its remaining work
is the typed surface and the storage question rather than the arithmetic.

### Milestones

- **MM-1.** `vec3`, carrying `vec2`'s representation, shared operations and
  degenerate-value rules. Independent of everything below; can land alone.
- **MM-2.** `mat4` core: `identity`, `multiply` and `transpose` with aliasing,
  `compose`, destination-form `decompose`, and the three transform/project
  operations. This is the set with demonstrated consumers apart from the small
  general transform helpers surrounding them.
- **MM-3.** `mat4` projections: `perspective` and `perspectiveInverse`, with the
  validation contract above.
- **MM-4.** `invert` and `orthographic`, or a written decision not to add either,
  justified by whether MM-5 or another caller wanted them.
- **MM-5.** Tecs adoption: delete `multiply`, `compose` and `writeTransform`
  from `models.nupp`; route `camera3d.nupp`'s quaternion handling through
  `quat`; add the fused-versus-general camera cross-check.

### Verification

- Element-exact agreement with the code being replaced. MM-5 is a refactor with
  no intended behavior change, so the Tecs model and mesh suites passing
  unchanged is the primary evidence, and any diff in rendered output is a
  defect in this work rather than an improvement.
- Independent references for each operation, in the manner
  `4ca506b6 Cover nupp.math.quat with independent references` established for
  quaternions.
- Round-trip properties: `compose`/`decompose` through a matrix, including a
  mirrored basis and a non-uniform scale; rejection of zero-scale and sheared
  matrices without changing the destination; `perspective` composed with
  `perspectiveInverse` reaching identity within tolerance at several viewport
  aspect ratios; `multiply` against a naive transposed-operand implementation.
- Projection validation, including a projective transform whose output w is
  zero.
- Aliasing: in-place `multiply`, `transpose`, and `invert` must equal their
  non-aliased results; failed inversion must leave the destination untouched.
- `nupp fixpoint`, because this is `src/` and touches the prelude declaration.

### Open questions

1. Whether `mat3` is needed. `quat.basis` covers the rotation case, which is
   the only 3x3 in Tecs. Defer until something asks.
2. Whether `f32` variants belong here. `meshpacket.nupp:249` narrows every lane
   on the way to the GPU, so an `f32`-computing family would remove a pass —
   but it doubles the surface and `everyday-geometry.md` already proposes
   explicit `f32`/`f64` family selection as a library-wide rule. Decide there,
   not here.

## Implementation

This document gives design context for
[Everyday geometry](../../../todo/standard-library/math-everyday-geometry/math-everyday-geometry.md#tasks), which holds the tasks.
