# Math extensions

The `math` table includes scalar helpers, fixed-width operations, and
two-dimensional vector operations.

```nupp
assert(math.lerp(10, 20, 0.25) == 12.5)
local degree = math.pi / 180
local turn = math.dtangle(350 * degree, 10 * degree)
assert(math.abs(turn / degree - 20) < 0.000001)
```

## Scalar operations

`math.atan(y)` returns the arc tangent of `y` in radians. Use
`math.atan(y, x)` to keep the quadrant. For example, `math.atan(1, -1)`
returns `3 * math.pi / 4`. On the negative horizontal axis, `0.0` and
`-0.0` for `y` give `math.pi` and `-math.pi` respectively.

`x ^ y` raises `x` to the power `y`. It converts both operands to binary64
and returns a `float`. For example, `9007199254740993 ^ 1` rounds the base
to `9007199254740992`.

`lerp(from, to, t)` interpolates linearly without clamping `t`, so
factors outside `[0, 1]` extrapolate. It returns `from` exactly at zero
and `to` exactly at one, because it returns the endpoints without computing them.

`wrapangle(radians)` returns the equivalent angle in `[-π, π)`, and
`dtangle(from, to)` returns the shortest signed rotation from one
angle to another.

## Fixed-width arithmetic

Use `float32` for binary32 arithmetic, `int32` for signed 32-bit integers
and `uint32` for unsigned ones. An `as` assertion alone cannot establish a
fixed-width value.

```nupp
local flags: uint32 = 0x12
local rotated = math.u32.rotateleft(flags, 7)
```

### Establishing a fixed-width value

Use `math.f32.narrow` to round a number to binary32 and `math.i32.wrap`
or `math.u32.wrap` to keep the low 32 bits of an integer. The `math.f32`
operations round each result to binary32.

```nupp
local distance = math.f32.narrow(10 / 3)
local rate = math.f32.narrow(60)
local speed = math.f32.mul(distance, rate)
```

`int32` and `uint32` widen to `integer`. Mixing an established 32-bit value
with an ordinary `integer` variable loses the narrower type. Use the same
width for both operands when the result must wrap.

Aliasing a standard member preserves its intrinsic identity. A local that
merely reuses the name is an ordinary call and receives no fixed-width
intrinsic treatment.

### Integer namespaces

`math.i32` and `math.u32` provide arithmetic modulo 2^32. A right shift
with `>>` fills the high bits with zeros. For example, the top byte of
`0xffffffff` is `255`.

```nupp
local all: uint32 = math.u32.wrap(-1)
assert(all >> 24 == 255)
```

For explicit unsigned wraparound, `math.u32.add(4294967295, 1)` returns
`0`. The functions `math.u32.div` and `math.u32.mod` return zero for a
zero divisor. Integer `//` and `%` raise an error in that case.

`math.u32` and `math.u64` also provide rotations, `popcount`, `trailingzeros`
and `leadingzeros`. `math.u64.prefixxor` computes inclusive prefix parity
over all 64 bits.

### Binary32 namespace

`f32` rounds every input and result to nearest, ties to even. It preserves
signed zero, subnormals, and infinities, canonicalizes NaNs, and makes `fma` one
fused operation. `frombits` and `tobits` expose that canonical bit contract.
`f32.narrow` performs one binary32 store and load without changing a NaN
payload, and `f32.round` retains the canonical-NaN contract.

### Narrower storage names

The `int8`, `int16`, `uint8`, and `uint16` names describe physical storage
rather than ordinary values. See
[Numbers](../language/types/primitives.md#numbers) for the positions
they are allowed in and how a load behaves.

## Random sequences

Use `math.Random(seed)` to repeat a sequence without affecting
`math.random` or another generator.

```nupp
local dice = math.Random(42)
local saved = dice:state()
local roll = dice:integer(6)
dice:setstate(saved)
assert(dice:integer(6) == roll)
```

The generator uses the low 32 bits of an integer seed. Omitting the seed
gives a fixed sequence. `reseed(seed)` restarts the generator in place.
Keep the Nupp release and seed to replay the same calls across targets.
The sequence can change between releases.

`next()` returns a number in `[0, 1)`. `integer(m)` draws from 1 through
`m`. `integer(m, n)` includes both bounds. Bounds must lie within ±2^53
and the interval must contain 1 through 2^53 integers. `range(a, b)`
includes the first endpoint and excludes the second in either direction.
Equal endpoints return that value. `shuffle(list)` shuffles a list in
place and returns it.

`state()` returns an opaque string. Save it unchanged to resume on this
generator or another. An invalid or incompatible checkpoint raises an
error without changing the sequence. To migrate from `math.Xoshiro128`,
pass the old array to `setstate` once and save the string from `state()`.

`math.randomseed` restarts the default sequence in the current instance.
Use `os.randombytes` for host entropy.

## Two-dimensional vectors

`math.vec2` represents a vector as an `(x, y)` number pair rather than an
allocated object, so multiple return values compose directly:

```nupp
local vec2 = math.vec2

local x, y = vec2.normalize(3, 4)
assert(x == 0.6 and y == 0.8)

x, y = vec2.rotate(x, y, math.pi / 2)
local projectedX, projectedY = vec2.project(x, y, 1, 0)
```

| Operation | Signature shape |
| --- | --- |
| `add`, `sub` | (ax, ay, bx, by) -> x, y |
| `scale` | (x, y, factor) -> x, y |
| `dot`, `cross` | (ax, ay, bx, by) -> number |
| `len`, `lengthsquared` | (x, y) -> number |
| `dist`, `distancesquared` | (ax, ay, bx, by) -> number |
| `normalize` | (x, y) -> x, y |
| `lerp` | (ax, ay, bx, by, t) -> x, y |
| `movetowards` | (ax, ay, bx, by, maxDistance) -> x, y |
| `rotate` | (x, y, radians) -> x, y |
| `angle` | (x, y) -> radians |
| `anglebetween`, `signedanglebetween` | (ax, ay, bx, by) -> radians |
| `project`, `reflect` | (x, y, axisX, axisY) -> x, y |

A zero vector has no direction, so the operations that would need one
return a defined value rather than a NaN: `normalize(0, 0)` and
projection onto the zero vector return `(0, 0)`, an angle involving a
zero vector is zero, and reflection across a zero normal returns the
original vector.

For every other vector, `vec2.angle(x, y)` returns `math.atan(y, x)`.
Two positive infinite coordinates give π/4. A NaN coordinate gives NaN.
For opposite directions, `anglebetween` returns π and
`signedanglebetween` returns −π.

`movetowards` snaps exactly to the destination when the remaining distance is
within the requested step, and a nonpositive step leaves the start unchanged.
`lerp` is unclamped, like the scalar one. Compare squared lengths and distances
where only the ordering matters, to avoid a square root that cannot change it.
