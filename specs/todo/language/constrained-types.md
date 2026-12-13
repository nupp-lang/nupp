---
category: Language
projected: true
---

# Constrained types with `is` and decoder checks

A constrained scalar type is a base type narrowed to an inclusive value range
or byte-length range. A literal that fits needs nothing written, a literal
that violates is a compile-time error, and any other value of the base is
refused until the source writes `types.admit` or tests it with `is`. A serde
decode into a constrained field is the one place a check is inserted for the
program.

```nupp
local type ShiftCount = types.range(integer, 0, 31)

local good: ShiftCount = 7 -- decided at compile time; nothing emitted
local bad: ShiftCount = 32 -- compile-time error

local function checkedCount(value: integer): ShiftCount
    return types.admit(value) -- written; raises on 32
end
```

## Design

### Current state

`types.range(base, min, max)` and `types.len(base, min, max)` are comptime
type functions with inclusive bounds. `nupp.compiler.types.constrain` builds
both, whether the bounds are written in a type or computed by a comptime
builder such as `Between` below, so the two spellings make one type. The
checker interns a constraint as a resolved base and a normalized predicate
key built on `predicate.Node`.

`types.admit` takes its constraint from the destination and emits a check
unless the value is already proved; a proved admission emits nothing. `is`
tests a constrained value through the resolved type, checking integrality
before numeric bounds, and narrows on success.

`serde.binding(T)` has no adapter for a constrained field yet, so decoding
such a record fails with a `model` error asking for a typed construction
adapter. Constrained types cannot be used within `src/` until a release
carrying them is pinned as stage zero.

### Constraints

```nupp
local type Percent = types.range(integer, 0, 100)
local type ShortText = types.len(string, 0, 64)
local type Digit = types.range(Percent, 0, 9) -- narrows, and keeps the base

@comptime
local function Between(T: type, low: integer, high: integer): type
    return types.range(T, low, high)
end

local type Range<T, const Low: integer, const High: integer> = Between(T, Low, High)
local type SmallCount = Range<integer, 0, 31>
```

- A range's base is `integer`, `int32` or `uint32`, and a length's base is
  `string`, or a constrained alias of one. A constrained alias of a
  constrained alias intersects; a disjoint intersection is a declaration
  error.
- Bounds are exact integers within the base's domain, in ascending order.
- A range admits only integral values, so a fraction, an infinity and NaN
  fail it. A length counts bytes: embedded NUL bytes count, and code points
  and graphemes do not.

### Admission rule

| What checking establishes | Result |
| --- | --- |
| The value satisfies the constraint | Accept, with no runtime check |
| A value known at compile time violates the constraint | Compile-time error |
| Anything else | Compile-time error: write `types.admit` or test with `is` |

The rule is the ordinary assignability check, so it holds at every typed
position: bindings, assignments, arguments, results, record fields and
collection elements. A constrained type is a subtype of its base, and a
narrower constraint is a subtype of a wider one by containment; nothing
else establishes one. `unknown` is refused like the base, and `any` enters
unchecked, as it does everywhere. `as` cannot establish a constraint: an
unproved cast to a constrained type is refused with help naming
`types.admit` and `is`.

The compiler inserts no check on the program's behalf except in a serde
decode (see [Decoders](#decoders)). A JIT speculation guard is not such a
check: it exits to the interpreter and never changes which programs are
accepted or how they fail. This matches `int32`: `NUPP2011` refuses an
unestablished `int32` and names `math.i32.wrap` and the other establishing
forms.

`types.admit(value)` raises on failure. `value is Type` tests membership and
narrows on success, for recoverable validation.

### Type semantics

- Two aliases with the same base and normalized predicate are the same type,
  however the bounds were computed. Hover and diagnostics show the alias
  name.
- `ShiftCount?` admits nil or a valid count. A union arm of unconstrained
  `integer` admits integers outside the range.
- The constraint travels on the type across modules in the interface image.

### Runtime failure

A kept admission reads its value once and raises `value is not established
as ShiftCount` when the test fails. Because it may raise, a `noraise` region
refuses it at the call; it allocates nothing, so a `noalloc` region allows
it.

### Decoders

A binding made with `serde.binding(T)` checks each decoded value against the
constraint of the field it fills, after the codec has produced a value of
the field's base. A failure is the existing serde `Error` with code `model`,
the field's path, and a message naming the field declaration and the
constrained alias, so it adds no error code, field or rule name. This is the
only inserted check in the language.

### Not in scope

User-supplied predicates, grammar-constrained strings, code point and
grapheme lengths, floating-point and boxed `int64`/`uint64` ranges, and
checks inserted anywhere but a serde decode.

<!-- task-graph -->
```mermaid
graph TD
  ct_decoder_admission["ct-decoder-admission Check constrained fields in serde decodes"]
  spec_landing_stage_2[["spec landing-stage-2"]]
  spec_landing_stage_2 --> ct_decoder_admission
```
<!-- /task-graph -->

## Tasks

The task extends the existing serde and type-level suites.

- [ ] `ct-decoder-admission` Check constrained fields in serde decodes
  - Depends on spec: `landing-stage-2`
  - A JSON or other serde decode through `serde.binding(T)` into a constrained field validates the value, a failure names the field declaration, and no other construct inserts a check.
  - Tests cover inclusive endpoints of a range and a length, empty strings, embedded NULs and multibyte UTF-8 counted by bytes, and NaN, infinities and nonintegral numbers rejected by a range field.
