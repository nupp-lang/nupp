---
repo: nupp
category: Language
projected: true
---

# Constrained types through refinement predicates

A constrained scalar type is a base type plus a normalized refinement
predicate. A value the compiler proves fits needs nothing written, a value
that definitely violates is a compile-time error, and a value that only might
fit is refused until the source writes `types.admit` or tests it with `is`.

```nupp
local type ShiftCount = types.range(integer, 0, 31)

local good: ShiftCount = 7 -- proved; nothing emitted
local bad: ShiftCount = 32 -- compile-time error

local function checkedCount(value: integer): ShiftCount
    return types.admit(value) -- unprovable, so written; raises on 32
end
```

## Design

### Current state

The checker interns a constraint as a resolved base and a normalized
predicate key, built on `predicate.Node` in the compiler's predicate module.
`types.range` and `types.length` take inclusive bounds. `types.admit` takes
its constraint from the destination and emits a check when static proof is
unavailable; literal proof emits neither a check nor an allocation. `is`
tests primitive aliases and constrained values through the resolved type,
checking integrality before numeric bounds. `predicate.Node` has a `len`
accessor.

Still missing: the general `predicate` handle and its combinators, deferred
const arguments for builders, the admission quick fix and artifact reporting
of surviving admissions. Constrained types cannot be used within `src/`
until a release carrying them is pinned as stage zero.

### One representation, three surfaces

| Surface | For |
| --- | --- |
| `types` predicate combinators | generated, generic and library code |
| `types.range` / `types.length` | the common cases, as sugar |
| A refinement clause on an alias | a person writing one alias |

All three reduce to the same normalized nodes and the same fingerprint. The
combinators are the core because they are the only form that composes under
a const parameter. Grammar constraints use a separate construct (see
[PEG constraints](#peg-constraints)).

### Admission rule

| What checking establishes | Result |
| --- | --- |
| The value satisfies every constraint | Accept, with no runtime check |
| The value definitely violates a constraint | Compile-time error |
| The value might satisfy the constraints | Compile-time error: write the admission |

`predicate.satisfiedBy` returns exactly these three answers. The compiler
never inserts a check on the program's behalf; the only exception is a
derived decoder (see [Admission positions](#admission-positions)). A JIT
speculation guard is not such a check: it exits to the interpreter and never
changes which programs are accepted or how they fail. This
matches `int32`: `NUPP2011` refuses an unestablished `int32` and names
`math.i32.wrap` and the other establishing forms.

`types.admit(value)` raises on failure. `value is Type` tests membership and
narrows on success, for recoverable validation. A proved admission compiles
to the value and contributes no raise.

### The predicate handle

The type-function parameter domain gains a compiler-only handle beside
`type` and `typepack`, named `predicate`. It carries a `predicate.Node` and
nothing else: no scope, no free variable but the subject. Comptime cannot
take a record (`NUPP2421`), construct (`NUPP2130`) or define a function
(`NUPP2411`), so predicates are handles, not user values.

```text
types.gte(limit: integer | string): predicate
types.gt(limit: integer | string): predicate
types.lte(limit: integer | string): predicate
types.lt(limit: integer | string): predicate
types.eq(value: integer | string | boolean): predicate
types.len(inner: predicate): predicate
types.allOf(a: predicate, b: predicate): predicate
types.anyOf(a: predicate, b: predicate): predicate
types.negate(inner: predicate): predicate

types.refine(T: type, p: predicate): type
types.range(T: type, min: integer, max: integer): type
types.length(T: type, min: integer, max: integer): type
```

`and`, `or` and `not` are keywords, hence `allOf`, `anyOf` and `negate`.
`range(T, lo, hi)` is `refine(T, allOf(gte(lo), lte(hi)))` and normalizes
identically. `len` applies its inner predicate to the subject's byte length;
embedded NUL bytes count, and code points and graphemes do not.

```nupp
local type Percent = types.range(integer, 0, 100)
local type ShortText = types.length(string, 0, 64)
local type Digit = types.range(Percent, 0, 9) -- narrows, and keeps the base

local comptime function Between(T: type, low: integer, high: integer): type
    return types.range(T, low, high)
end

local type Range<T, const Low: integer, const High: integer> = Between(T, Low, High)
local type SmallCount = Range<integer, 0, 31>
```

Applicability:

- Bases are `integer`, `int32`, `uint32`, `string`, or a constrained alias
  of one. A constrained alias of a constrained alias intersects; a provably
  empty intersection is a declaration error, found with `predicate.constant`.
- Bounds are exactly representable compile-time integers within the base's
  domain, in ascending order. Large intervals store bounds and never
  enumerate inhabitants.
- Floating-point bases, boxed `int64`/`uint64` and storage-only types such as
  `uint8` are refused. A record or struct base is refused: a record already
  answers `is` by its metatable and a struct by its ctype.
- A passed range check on `int32` or `uint32` establishes the fixed-width
  fact without a separate `wrap`, because `wrap` is the identity on a value
  inside the base's domain.

### Alias refinement clause

The human spelling reuses the `satisfies` vocabulary interfaces already
have:

```nupp
local type ZeroToTen = integer
    satisfies |self| -> self >= 0 and self <= 10

local type ShortText = string
    satisfies |self| -> #self <= 64
```

`predicate.build` reads the clause into the nodes the combinators produce.
Today the alias statement ends at its type, so this is new grammar. A lambda
in a type-position call, `refine(integer, |i| -> i <= 10)`, is a second
entry into `predicate.build`; type-position argument lists then accept
expression arguments, not only scalar literals. The lambda is read as syntax
and cannot close over a const parameter.

### Type semantics

- A constrained type is a subtype of its base. Interval containment and
  byte-length containment establish subtyping between constrained types.
- Two aliases with equivalent normalized predicates are the same type.
  Display names and diagnostic origins are kept apart from semantic
  identity. Normalization is canonical, so `allOf(gte(0), lte(10))` and
  `allOf(lte(10), gte(0))` are one type.
- `ShiftCount?` admits nil or a valid count. A union arm of unconstrained
  `integer` admits integers outside the range.
- The predicate travels on the type across modules the way the nominal
  carries one. Type fingerprints, cache keys, reflection and type inspection
  include the base identity and the normalized node.

### Admission positions

A value entering a constrained scalar position is proved or admitted.
Unproved and unwritten is a compile-time error at:

- initialization or reassignment of a constrained binding;
- arguments to constrained parameters and constrained return slots;
- typed stores into constrained record fields or collection elements;
- values read from `any`, `unknown`, FFI or a foreign caller.

The error names the position, the alias and the unestablished constraint,
and offers `types.admit` and `is`. A quick fix wraps the expression in
`types.admit`. `types.admit<T>(value)` infers `T` from an annotated local, a
return slot or a parameter slot, evaluates its subject once and sits where
it is written. Admission evidence holds for the value and its binding
version; operations and writes either preserve it by a checked rule or need
admission again.

Rules at the boundaries:

- **Dynamic callers.** Constrained parameters are not validated on entry. A
  Lua or `any` caller gets the same trust an `integer` parameter gives. A
  body that wants the guarantee writes the admission.
- **Declarations.** A bodyless `.d.nupp` constrained return is trusted, like
  `@effects`. A value read from FFI, an `any` call or a decoder is base-typed
  and needs admission.
- **Casts.** `any` supplies no evidence. `as` cannot manufacture evidence;
  an unproved assertion to a constrained type is refused and the help names
  `types.admit`. Function types are not adapted by wrapping parameters.
- **Containers.** Mutable containers stay invariant: `{integer}` is not
  `{Percent}`. Fresh literals check each element. When a container escapes to
  `any`, Lua or a foreign writer, stored-value evidence is invalidated.
  Native struct layout, C arrays, spans, pointers and raw FFI signatures
  refuse constrained aliases.
- **Decoders.** Bindings made with `serde.binding(T)` admit decoded values
  into constrained fields and attribute failures to the field declaration.
  This is the only inserted check in the language.

### Targets and regions

- **GPU kernels.** `types.admit` in an `@aot(target = "gpu")` body is
  refused at the call, like `NUPP2903`. A constrained type in a kernel
  signature compiles; the host admits before upload.
- **`@simd` loops.** A written admission lanes or fails the build naming the
  construct. It never silently descalarizes.
- **`noraise do`.** An unproved admission fails the region at the call.
- **`noalloc do`.** A range or length admission allocates nothing and is
  allowed.
- **AOT C.** `lower.GuardForm` already reads `assert(ok, m)` and
  `if not ok then error(m) end`, so AOT needs no new failure mechanism.

### Proof rules

Mandatory checking is independent of optimization level. Evidence comes from
literals and completed comptime results, a successful `is` or `types.admit`,
verified boundaries, compatible constrained types, and supported arithmetic,
length and control-flow facts.

The prover handles interval containment, intersection, join and simple
integer addition and subtraction first. It recovers an interval by matching a
conjunction of `cmp` nodes against constants; any other node is opaque, still
emitted and evaluated on literals, never used to prove a later operation.
Guards use the stable-binding narrowing model. Writes and effects invalidate
facts, joins are conservative, loops are bounded, and an exhausted budget
leaves the value unproved. String literals give exact byte length, and
concatenation adds length bounds.

Proofs follow real numeric semantics. Arithmetic propagation needs finite,
exactly representable integer inputs and results. `uint32` `+` is
`math.u32.add` and wraps modulo 2^32. Integer `%` and `//` can produce
NaN (`1 % 0`), so `integer` alone does not prove a finite result. Range
checks reject NaN, infinities and nonintegral values; `x < min or x > max`
does not reject NaN.

### Runtime failure and optimization

A failed `types.admit` uses Nupp's existing error mechanism, carrying the
call location, the alias and the failed constraint. Inside one admission the
order is base membership, then the predicate in normalized order, then any
grammar recognizer, and a failed conjunct stops evaluation. An admission is
an ordinary call: it adds a possible raise to the function that writes it.

One checked obligation representation serves the core, compiled tiers and
browser and portable targets. It records the source value, destination
predicate, proof or pending check, facts, effects and source locations.
Backends emit from it. An optimizer removes an admission only when behavior,
failure order and evaluation are preserved, and never across an effect, an
earlier failure or a loop iteration that changes its input.

### Const generics

Supported scalar const-parameter domains extend to constrained aliases. A
runtime-validated value never becomes a const argument.

```nupp
local function immediate<const N: ShiftCount>(value: N): N
    return value
end
```

### Tooling

- Hover, inspection and diagnostics show the alias and its normalized
  constraint, preferring the alias name.
- Diagnostics separate a definite violation, an unproved value and an
  unsupported base or predicate. Conflicting bounds are reported at the
  declaration.
- An unproved value says why the prover gave up when it can name a reason: a
  budget, an invalidating write or a branch join.
- Artifact inspection reports which written admissions survived and which
  the prover discharged, as information.
- Diagnostic codes are allocated during implementation. Type errors cannot
  be suppressed by `@allow` (`NUPP2108`).
- Constraint changes reach exported type fingerprints, incremental
  dependencies, reflected descriptors, comptime caches and emitted artifacts.

### PEG constraints

A PEG match is a call into a materialized matcher, which the predicate
subset refuses (`NUPP2122`). A grammar-constrained string type is its own
construct that shares the admission model but not the representation:

- The base is `string`, with Nupp's textual PEG grammar and byte semantics.
- The match covers the whole string from byte 1. A compiled recognizer is
  start-anchored and `isMatch` searches, so whole-value matching is the
  anchored call on the validated canonical graph with an end assertion.
- Only pure recognizer grammars are allowed: no captures, host callbacks,
  external actions or `%name` factories.
- The grammar is parsed and validated at compile time (`NUPP2417` at the
  source). A recognizer is materialized once, only when runtime validation
  is needed.
- Implication means the same validated grammar and options. Known strings are
  matched during checking within deterministic budgets, and an exceeded
  budget is reported. Transformations, including concatenation, drop the
  fact.
- With a length constraint, the order is base, then length, then recognizer.

### Not in scope

User-supplied predicates and proof plugins, automatic grammar implication,
Unicode character and grapheme lengths, mutable collection length
invariants, floating-point and boxed wide ranges, native physical storage
refinements, implicit higher-order conversion wrappers, `T[low..high]`
syntax and inline assembly.

## Tasks

Each implementation task extends the existing annotation, type-level,
comptime, effect, runtime and AOT suites, and new language documentation
needs doctest coverage.

- [ ] `refinement-independent-paths` Advance scalar and PEG refinements (**PARALLEL**)
  - [ ] `scalar-refinement-delivery` Extend checked scalar refinement
    - [ ] `ct-scalar-foundations` Finish the predicate surface and admission positions (**PARALLEL**)
      - [ ] `ct-predicate-handle` Add the predicate handle and its combinators
        - Depends on spec: `landing-stage-2`
        - Door: one-way: the exported `types` combinators and the `predicate` type-function domain are the core surface that generated, generic and library code builds constraints with, and the only form that composes under a const parameter.
        - `types.gte`, `gt`, `lte`, `lt`, `eq`, `len`, `allOf`, `anyOf`, `negate` and `refine` build predicates, and comptime builders such as `Between` accept deferred const arguments.
        - Combinator and sugar spellings of one constraint produce one normalized node and one fingerprint, including in generated and imported aliases.
        - Tests cover inclusive endpoints, contradictory declarations, unsupported bases, empty strings, embedded NULs, multibyte UTF-8, and `int32` admitted by a range without `wrap`.
      - [ ] `ct-constrained-stores` Admit constrained stores, decoders and untrusted reads
        - Depends on spec: `landing-stage-2`
        - Door: one-way: typed stores, decodes and untrusted reads that lack proof or admission become errors, so programs that compile today stop compiling.
        - Typed stores into constrained record fields and collection elements require proof or admission, and escaping containers invalidate stored evidence.
        - A JSON or Serde decode into a constrained field validates, attributed to the field declaration, and no other construct inserts a check.
        - Higher-order calls and cross-module functions keep evidence or require admission.
        - Native struct layouts, C arrays, spans, pointers and raw FFI signatures refuse a constrained alias, and an unproved `as` to a constrained type is refused with help naming `types.admit`.
    - [ ] `ct-admission-tooling` Add the admission quick fix and artifact report
      - Every admission position's refusal offers a quick fix wrapping the expression in `types.admit`, and the fixed source compiles.
      - Artifact inspection lists each written admission as kept or discharged.
    - [ ] `ct-shared-obligations` Share refinement obligations across backends
      - [ ] `ct-obligation-emission` Emit admissions from one shared obligation representation
        - AOT and other supported backends emit admissions from the shared obligation representation, and artifact tests show nothing emitted for proved operations and one guard per kept admission.
      - [ ] `ct-region-admissions` Apply region and target rules to admissions
        - `types.admit` in a GPU kernel body and in a `@simd` loop each give a construct-named build error; an unproved admission fails a `noraise do` region; a range or length admission compiles in `noalloc do`.
      - [ ] `ct-interval-prover` Discharge admissions with interval and length proofs
        - Interval and length proofs discharge admissions, with tests for NaN, infinities, nonintegral input, signed zero, division and modulo by zero, and wrapping.
        - Checking outcomes match at every optimization level.
    - [ ] `scalar-refinement-frontends` Add scalar syntax and const-domain support (**PARALLEL**)
      - [ ] `ct-alias-refinement-syntax` Parse the alias refinement clause and lambda arguments
        - Door: one-way: the alias `satisfies` clause and expression arguments in type-position calls are new grammar; the clause is the readable form for a person writing one alias by hand, which the combinators kept for generated code and const parameters do not give.
        - `local type T = integer satisfies |self| -> ...` and `types.refine(integer, |i| -> ...)` produce the same normalized node and fingerprint as the equivalent combinators.
      - [ ] `ct-const-domains` Support constrained const domains and cross-tier validation
        - Door: one-way: const parameters accept constrained alias domains such as `<const N: ShiftCount>`, which library signatures will rely on.
        - `<const N: ShiftCount>` accepts a proved constant and refuses an unknown or runtime-validated one.
        - Admission behavior matches across the native core, compiled tiers and browser lanes, and language and reference docs show constrained aliases with doctests.
  - [ ] `ct-peg-refinement` Specify whole-value PEG refinement
    - [ ] `ct-peg-design` Pin down how a grammar-constrained type is written
      - Depends on spec: `landing-stage-2`
      - The "PEG constraints" section of this spec gives the grammar-constrained string type's spelling and one example alias with a value it admits and one it refuses.
    - [ ] `ct-peg-recognizer` Build the grammar-constrained string type
      - Door: one-way: the grammar-constrained string type is a new type construct, spelled as `ct-peg-design` records, that user and library aliases will rely on.
      - A grammar-constrained string type matches the whole value, refuses captures and callbacks, reports invalid grammars at compile time, materializes its recognizer once, and checks known strings within a reported budget.
