---
repo: nupp
category: Language
---

# Constrained types through refinement predicates

## Design

The current core checks [typed admission](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/check/callexpr.nupp) and [lowers its obligations](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/compiler/vm/taggedpredicate.nupp). CT-3 onward describes proposed extensions. The initial evidence table measures its dated source baseline.

Date: 2026-09-18 (revised).

Source baseline: Nupp `9cd1abc8`. Every "already exists" claim below was run
against that tree, not read; the evidence table names what was run.

### Decision

Add constrained scalar types built on the refinement predicate representation
the compiler already carries, `src/nupp/compiler/predicate.nupp`. A constraint
is an immutable base type plus a normalized `predicate.Node`, so it follows the
type through parameters, results, assignments, imports, and further aliases.

One representation, reached three ways:

| Surface | For | Status |
| --- | --- | --- |
| `types` predicate combinators | generated, generic, and library code | core, new intrinsics |
| `types.range` / `.length` | the common cases, as sugar | core, new intrinsics |
| A refinement clause on an alias | a human writing one alias | new syntax, deferred to CT-5 |

The combinators are the core because they are the only form that composes under
a const parameter: `Between(T, Low, High)` builds its nodes from values. The
sugar and the clause both reduce to the same nodes, so they are not three
implementations that have to keep agreeing.

Grammar constraints are **not** part of this representation. See "PEG is a
separate construct".

Use one admission rule:

| What checking establishes | Result |
| --- | --- |
| The value satisfies every constraint | Accept, with no runtime check |
| The value definitely violates a constraint | Compile-time error |
| The value might satisfy the constraints | Compile-time error: write the admission |

`predicate.satisfiedBy` already returns exactly these three answers: `true`,
`false`, and `nil` for unknown. The third row is the decision that separates this
from the earlier drafts: **checks are never inserted on your behalf.** A value
the compiler cannot prove is not silently validated and not silently trusted --
it is refused, naming the admission you have to write.

That is the rule `int32` already follows. `NUPP2011` reports "int32 is not
established as int32" and its help names the ways to establish one:
`nupp.math.i32.wrap`, a reified load, an exact literal, or an established
result. A constrained type says the same thing with the same shape, so the
language has one answer to "this value may not fit this refinement" instead of
three.

`types.admit(value)` raises on failure; `value is Type` tests membership and
narrows on success, for recoverable validation. Both are written.

This supersedes both the earlier static-only proposal and the earlier
annotation-based one. Annotations would have built a second constraint
vocabulary beside the predicate IR, with its own normalization, transport, and
evaluator; there is no need for one.

### What already exists

Verified against `9cd1abc8`:

| Fact | Evidence |
| --- | --- |
| A normalized, transportable predicate IR | `predicate.Node` in `src/nupp/compiler/predicate.nupp`: `and`/`or`/`not`/`cmp`/`truthy`/`typeis`/`const`, `cmp` over `==`, `~=`, `<`, `<=`, `>`, `>=` |
| A predicate can address the subject itself | that record's `path` field: "Empty means the subject" |
| The literal is kept as a value, not a spelling | its `constant` field, "so a declared literal type can be compared against it without parsing the spelling back" |
| Three-valued static evaluation | `predicate.satisfiedBy` (`predicate.nupp:434`) returns true / false / nil |
| Always-same-answer detection | `predicate.constant` (`predicate.nupp:507`) |
| Node constructors | `predicate.equals` (`:298`), `predicate.both` (`:316`) |
| Lua emission, inline and as a standalone test | `predicate.render` (`:542`), `predicate.test` (`:583`); used at `gen.nupp:2921` and `gen.nupp:6395-6415` |
| Cross-module transport | the module header: the clause "travels between modules on the nominal, the way metamethod contracts already do" |
| A predicate already grants `is` a runtime identity | `check/expr.nupp:1311` counts `typeNode.wherePredicate` |
| A predicate is already derived, not only written | `check/declare.nupp:2683` |
| Comptime type functions, generic aliases over them | `local type Range<T, const Low: integer, const High: integer> = Between(T, Low, High)` checks clean today |
| A compiler-only handle kind beyond type/typepack | `check/resolve.nupp:925` tests `declared.tag ~= "typeHandle"` |
| `const Name: function` binders | `src/nupp/simd.nupp:1248`, `src/nupp/mem/span.nupp:296` |
| A const scalar parameter used as a value's type | `decodeFused<const Variant: integer>(..., variant: Variant, ...)`, `src/nupp/codec/json/internal/decoder/fused.nupp:75` |

And the limits that shape the design, each reproduced:

| Limit | Diagnostic |
| --- | --- |
| A comptime type function cannot take a record | `NUPP2421`, `check/resolve.nupp:920`: "type-function parameters must be type, typepack, const function, string, boolean, or integer" |
| Comptime cannot construct | `NUPP2130`: "a construction is unavailable at comptime" |
| Comptime cannot define a function | `NUPP2411`: "defining a function inside a comptime block is unavailable at comptime" |
| `is` on an alias of a primitive is refused | `NUPP3001` on `v is Count` where `local type Count = integer` |
| A refinement cannot use `#self` | `NUPP2122`: "a refinement cannot be a comparison of two things that are not the declaration's own fields" |
| A refinement cannot call | `NUPP2122`: "a refinement cannot be a call" |
| An interface cannot refine a primitive | `NUPP2117`: "interface may inherit contracts only from interfaces" |
| A lambda cannot be a type-position argument | `NUPP1005`: "type expected; found `|`" |
| An alias has no refinement clause | `NUPP1004`/`NUPP1005` at the clause; the alias statement ends at its type |

The first three are why predicate nodes must be compiler-only handles rather
than user values. The rest are the work.

### The predicate handle

Extend the type-function parameter domain at `check/resolve.nupp:895-925` with a
third compiler-only handle beside `type` and `typepack`. Call it `predicate`. It
carries a `predicate.Node` and nothing else: no scope, no free variable but the
subject, no identity of its own beyond its normalized form.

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
```

`and`, `or` and `not` are keywords, so the connectives are spelled `allOf`,
`anyOf` and `negate`. `allOf` and `anyOf` are binary, matching
`predicate.both`; a variadic form is a later convenience, not a semantic change.

`len` is the one IR extension: an accessor that applies its inner predicate to
the subject's byte length rather than the subject. It stays inside the subset's
contract -- total, allocation-free, cheap enough to inline -- which is why the
current `NUPP2122` refusal of `#self` is a checker rule worth relaxing rather
than a wall. Length counts bytes, matching Nupp/Lua string length. Embedded NUL
bytes count normally. It does not count code points or grapheme clusters.

Sugar over the same nodes, because two comparisons is the overwhelmingly common
shape:

```text
types.range(T: type, min: integer, max: integer): type
types.length(T: type, min: integer, max: integer): type
```

`range(T, lo, hi)` is `refine(T, allOf(gte(lo), lte(hi)))` and normalizes
identically. Bounds are inclusive.

```nupp
local type ShiftCount = types.range(integer, 0, 31)
local type Percent = types.range(integer, 0, 100)
local type ShortText = types.length(string, 0, 64)
local type Digit = types.range(Percent, 0, 9) -- narrows, and keeps the base

local comptime function Between(T: type, low: integer, high: integer): type
    return types.range(T, low, high)
end

local type Range<T, const Low: integer, const High: integer> = Between(T, Low, High)
local type SmallCount = Range<integer, 0, 31>
```

That generic alias shape checks clean today over an ordinary comptime builder;
only the builder is new. `Range` is an ordinary alias: renaming or moving it
does not change its meaning, and a user can call `Between` in type position
instead.

Applicability:

- Initial bases are `integer`, `int32`, `uint32`, and `string`. A constrained
  alias of a constrained alias intersects; a provably empty intersection is a
  declaration error, detected with `predicate.constant`.
- Bounds must be exactly representable compile-time integers within the base's
  admitted domain, in ascending order.
- Floating-point bases, boxed `int64`/`uint64`, and storage-only types such as
  `uint8` are outside the initial scope. Their precision, conversion, or storage
  rules need an explicit extension rather than accidental support.
- Restrict a refinement's base to a supported scalar or a constrained alias of
  one. A refinement on a record or struct base is refused: a record already
  answers `is` by the metatable `new` stamps and a struct by its ctype, so a
  predicate beside either is a second answer to a settled question. That is the
  same rule `NUPP2122` states for interfaces, and it is why this feature refines
  primitives only.
- Large intervals store bounds. They never enumerate inhabitants.

### The alias refinement clause

The combinators are how generated and generic code builds a constraint. They
are also, spelled out, the assembly language of this feature:

```nupp
local type ZeroToTen = types.refine(integer, types.allOf(types.gte(0), types.lte(10)))
```

The human spelling is a refinement clause on the alias, reusing the vocabulary
`satisfies` already has on an interface:

```nupp
local type ZeroToTen = integer
    satisfies |self| -> self >= 0 and self <= 10

local type ShortText = string
    satisfies |self| -> #self <= 64
```

It is read by `predicate.build`, which already takes a CST node, and produces
the identical nodes the combinators do. Nothing downstream can tell them apart.

This is new grammar, not a parser bug: today the alias statement ends at its
type and `satisfies` begins a new statement, reported as "expression is not a
statement". It is deferred to CT-5 so the semantics land first and the syntax
follows the representation rather than the other way round.

A lambda passed to a type-position call, `refine(integer, |i| -> i <= 10)`, is a
third entry into `predicate.build` and needs the same treatment. It is reported
today as `NUPP1005: type expected; found "|"`, because a type-position argument
list is parsed as types -- scalar literals are accepted there, other expression
forms are not. Note what this spelling cannot do even once it parses: it cannot
close over a const parameter, because comptime cannot define a function at all
(`NUPP2411`), so the compiler would have to read it as syntax rather than
evaluate it. It is sugar, never the core.

### The admission operator

Admission is a generic intrinsic whose type argument comes from the destination:

```text
types.admit<T>(value: T's base): T
```

It raises when the predicate fails, carrying the boundary location, the alias,
and the failed constraint. It needs no new syntax. Verified on the current tree:
a generic function's return type parameter is inferred from an annotated local,
from a return slot, and from a parameter slot, all three checking clean. The
alternative spelling with an explicit type argument is not available --
`first<integer>({1, 2})` does not parse, it is read as a pair of comparisons --
so inference from the destination is the mechanism, not a convenience.

There is no lowering novelty here. `types.admit` renders the same predicate
`predicate.test` already renders for `is`, followed by a raise on false.

### Admission examples

```nupp
local good: ShiftCount = 7 -- proved; nothing emitted
local bad: ShiftCount = 32 -- compile-time error, by predicate.satisfiedBy
local copy: ShiftCount = good -- evidence carries through

local function addDigits(a: Digit, b: Digit): Percent
    return a + b -- 0..18 fits in 0..100; proved, nothing emitted
end

local function checkedCount(value: integer): ShiftCount
    return types.admit(value) -- unprovable, so written; raises on 32
end

local function increment(value: Percent): Percent
    return types.admit(value + 1) -- may produce 101, so the admission is written
end
```

`increment` was valid without the admission in the earlier draft, and that was
the strongest argument against implicit checks: `value + 1` turned a pure
function into a raising one with nothing at the call site or in the body saying
so. Written out, the raise is where the reader is.

`checkedCount`'s parameter stays an ordinary integer. A call such as
`checkedCount(32)` need not be diagnosed through interprocedural execution: the
declared parameter admits it, and the written admission raises. Later
optimization may turn that into an unconditional runtime failure, but must not
change which programs type-check merely because it inlined a call.

A proved admission is not an error. `types.admit(7)` where 7 is provably in range
compiles to the value, contributes no raise, and is worth writing where a bound
may later change -- the same way `i32.wrap` on a literal is legal.

#### Recoverable validation

```nupp
local function parseCount(value: unknown): ShiftCount?
    if value is ShiftCount then
        return value
    end
    return nil
end
```

`is` evaluates its subject once and checks base membership before the predicate.
A constraint mismatch returns false, not an error. `32 is ShiftCount` can simply
be proved false; it is not an invalid assignment and must not become a
compile-time error.

`is` on a constrained alias is refused today: `v is Count`, where `local type
Count = integer`, reports `NUPP3001`. The gate at `check/expr.nupp:1291-1316`
decides reifiability **syntactically**, matching the spelled `tname` base text
against a list of builtin names, so `v is string` passes and `v is Text` does
not even when `Text` is an alias of `string`. It already admits
`typeNode.wherePredicate` at `:1311`, so attaching a predicate to the resolved
type is most of the fix; the rest is making the gate consult the resolved type
instead of the spelling. This is a prerequisite, not part of the feature.

### Type semantics

- A constrained type is a subtype of its base. This is what an interface
  refinement could never provide: `interface C is integer` is `NUPP2117`, and a
  value narrowed to such an interface fails `NUPP2003` on `v + 1` and `NUPP2002`
  where the base is expected.
- Two aliases with equivalent normalized predicates denote the same type. Keep
  display names and diagnostic origins separately from semantic identity; an
  alias is not a new nominal brand.
- Interval containment and byte-length containment establish subtyping.
- A broad base value entering a narrower constraint undergoes admission; that
  operation is not ordinary subtyping.
- Repeated constraints conjoin and normalize. Normalization is canonical, so
  `allOf(gte(0), lte(10))` and `allOf(lte(10), gte(0))` are one type.
- Preserve existing union and optional semantics. `ShiftCount?` admits nil or a
  valid count. A union containing unconstrained `integer` also admits integers
  outside the range; the constraint must not escape that union arm.
- Transport the predicate on the type the way the nominal already carries one.
  Include base identity and the normalized node in type fingerprints and cache
  keys. Retain it in reflection and type inspection, including when built by a
  combinator rather than written.

#### Fixed-width bases

`int32` and `uint32` are refinements with their own admission discipline:
entering one requires an exact literal, a reified load, an established value, or
`nupp.math.i32.wrap` / `u32.wrap`, and `as` cannot manufacture it
(`NUPP2011`). A constrained alias over one of them meets that rule head-on, and
the plan must answer it rather than assert that representation is unchanged.

Decide it this way: **a passed range check establishes the fixed-width fact.**
For a value proved to lie inside the base's domain, `wrap` is the identity, so
the range predicate is strictly stronger than the establishing conversion and
saying otherwise would leave `range` on a fixed-width base nearly unusable --
every use would need a `wrap` first and a bound test after. The emitted check is
still one comparison pair, not a conversion. Record this explicitly in CT-1;
it is the interaction most likely to be discovered late.

### Where admission is required

A value entering a constrained scalar position must be proved or admitted.
Unproved and unwritten is a compile-time error at:

- initialization or reassignment of a constrained binding;
- arguments passed to constrained parameters;
- constrained return slots;
- typed stores into constrained record fields or collection elements;
- values read from `any`, `unknown`, FFI, or a foreign caller.

The error names the position, the alias, and the constraint that is not
established, and offers `types.admit` and `is` the way `NUPP2011` offers `wrap`
and the other establishing forms. A quickfix wrapping the expression in
`types.admit` is worth having from the first release; it is the whole migration
story for a codebase adopting a constrained alias.

A written admission evaluates its subject once and sits where it is written, so
none of the evaluation-order machinery the implicit design needed exists here:
no reordering rules, no left-to-right slot discipline, no rule about finishing a
right-hand side before inserting a check, no risk of making multiple assignment
transactional. The operator is an ordinary call in an ordinary argument
position.

A successful admission establishes evidence for the value and its current
binding version. It is not needed again because the value is read, copied,
passed onward, or given another compatible alias. Operations and writes either
preserve the evidence by a checked rule or produce a value needing admission
again.

#### Functions and dynamic callers

A Nupp function may escape to Lua, an `any` call, a callback, or another
separately compiled caller, and such a caller can pass anything.

**Do not validate constrained parameters on entry.** A Lua caller can already
pass a string to an `integer` parameter today and nothing checks it; a
constrained parameter carries exactly the trust an `integer` parameter carries,
which is the trust the gradual boundary gives. Validating one and not the other
would make a constrained type the only declaration in the language whose
callers are policed, and it would reintroduce compiler-inserted checks through
the back door -- in the one position where the programmer cannot see them.

This deletes the validating and private entry pair the earlier draft needed,
with its dual lowering, its stable-identity requirement and its reachability
rules. A function that wants a guarantee about an untrusted caller writes the
admission in its body, the same as any other defensive check.

Return admission is written by the implementation producing the result, so a
caller reuses it as an ordinary declared type. Admission is not a license to
change function variance: do not adapt incompatible function types by wrapping
their parameters or results. An explicit forwarding function does that.

#### Declared but unseen functions

A bodyless `.d.nupp` declaration is trusted everywhere else in Nupp: `@effects`
on one may establish a fact with a trusted contract, checked only when a body is
visible. Trust a declared constrained return the same way. A `.d.nupp` author
who writes `function(): Identifier` has made the kind of promise `@effects`
makes and carries the same responsibility.

A value crossing a *foreign* boundary is different, and is covered by the rule
above rather than by an exception here: a read from FFI, an `any` call, or a
decoder produces a base-typed value, and putting it in a constrained position
requires an admission like any other unproved value. No special case is needed
because nothing is inserted anywhere.

#### Gradual typing and casts

Preserve ordinary base-type compatibility. This feature does not silently
convert `number` into `integer`, or box a Lua number as `uint64`.

`any` cannot supply constraint evidence. `types.admit` from `any` validates the
base and every unresolved constraint. Preserve `unknown`'s requirement for
explicit narrowing; `value is ConstrainedType` is the normal route from it.

Ordinary `as` remains erased and cannot manufacture evidence. Reject an unproved
assertion to a constrained type, following `NUPP2011`, and say `types.admit` in
the help. `v as integer` still erases unchecked, which is the one asymmetry that
survives: `integer` is a refinement the language has always let you assert your
way into, and this feature does not revisit that.

#### Mutable containers and physical storage

Constrained values here are immutable scalars, but containers holding them may
be mutable. Preserve existing mutable-container invariance. Do not accept an
existing `{integer}` as `{Percent}` by scanning it once: an alias could
subsequently write an invalid integer. Fresh literals may validate each element
under their expected type; existing read-only views follow ordinary variance
without acquiring writable privileges.

A typed store into a constrained field or element is an admission position like
any other: proved, or written, or refused. If a container escapes to `any`, Lua,
or a foreign writer, invalidate the affected stored-value evidence, so a later
read is unproved again and its use has to be admitted. Never infer trust solely
from a field's declared constrained type after an untracked mutation.

Native struct layout, C arrays, spans, pointers, and raw FFI signatures are
outside the first release. Diagnose constrained aliases in unsupported physical
positions. A Nupp wrapper can read an ordinary base value and admit it into a
constrained return.

#### Derives are the one authorized inserter

`@derive(nupp.derive.Serde)` and the JSON derive generate the decoders where
foreign bytes become typed record fields. That is the untrusted boundary this
feature exists for, and it is the one place the explicit rule cannot reach:
there is no source site at which a user could write the admission, because the
store is in generated code.

So a generated decoder admits on your behalf, and it is the only thing in the
language that does. A decoded value entering a constrained field is checked by
the generated code and attributed to the field declaration. Making this the sole
exception is what keeps "checks are never inserted on your behalf" a rule a
reader can rely on rather than a tendency.

### Targets and regions

Every admission is written, so every one of these refusals names a construct in
the source. That is most of what made this section hard in the implicit draft.

- **GPU kernels.** `@aot(target = "gpu")` lowers to SPIR-V or WGSL, which have
  no raise, so `types.admit` in a kernel body is unrepresentable and refused at
  the call, in the same voice as `NUPP2903`. A constrained *type* in a kernel
  signature is fine: admit on the host before upload, and inside the kernel the
  value is proved with nothing to emit. This is the case that would have been
  worst under implicit admission, where the check the target could not carry was
  one nobody wrote.
- **`@simd` loops.** The mark is a requirement and a loop that cannot run in
  lanes fails the build naming the construct that refused it. A written
  `types.admit` inside one either lanes or refuses by that existing rule. It must
  not silently descalarize.
- **`noraise do`.** A written admission is a modeled raise and fails the region,
  reported at the call. Hoist it above the region.
- **`noalloc do`.** A comparison predicate allocates nothing, so an admission
  against a range or length constraint is admissible inside one. This is a real
  return on keeping grammar matching out of the predicate IR.
- **AOT C.** Guards are already expressible: `lower.GuardForm` reads both
  `assert(ok, m)` and `if not ok then error(m) end`, so the scalar AOT path
  needs no new failure mechanism.

### Proof rules

Keep the prover bounded and predictable. Mandatory checking, including rejection
of invalid literals, must be independent of optimization level.

Initial evidence comes from:

1. Literal values and completed comptime results, decided by
   `predicate.satisfiedBy` against the known value.
2. A successful `is` test or a successful `types.admit`.
3. Verified parameter, result, and storage boundaries.
4. Compatible constrained types with established provenance.
5. Supported arithmetic, length operations, and control-flow facts.

Implement interval containment, intersection, join, and simple integer
addition/subtraction first. Recovering an interval from a node is a closed
pattern match over a conjunction of `cmp` nodes against constants -- small
precisely because the IR is already normalized. A node no rule recognizes is an
opaque predicate: still emitted, still evaluated on literals, never used to
prove a later operation. Support comparisons and guard clauses using the
existing stable-binding narrowing model. Invalidate facts on writes and effects
that may change their subject. Join branches conservatively, use bounded loop
analysis, and leave a runtime check when a proof budget runs out.

For strings, literals provide exact byte length. Concatenation adds length
bounds when the addition itself is sound. Add summaries for other operations
only when their contracts justify them.

#### Numeric semantics are part of a proof

Do not use mathematical-integer reasoning over operations that can round, wrap,
overflow, or produce NaN or infinity in the actual backend. Arithmetic
propagation initially requires finite, exactly representable integer inputs and
results throughout the relevant calculation; otherwise preserve a runtime check.
Width-specific operations use their actual wrapping semantics or discard the
interval fact -- `+` between two established `uint32` values is
`nupp.math.u32.add` and wraps modulo 2^32.

Nupp permits integer-typed `%` and `//` results without proving a nonzero
divisor: `function(a: integer, b: integer): integer return a % b end` checks
clean today, and `1 % 0` is NaN. So the broad `integer` type alone is not proof
of a finite result. Generated range predicates must reject NaN, infinities, and
nonintegral dynamic values correctly. In particular, `x < min or x > max` is not
a sufficient rejection test for NaN. Elide base-membership checks only with
appropriate evidence, not an erased assertion.

### PEG is a separate construct

Grammar validation does not belong in the predicate IR, and the module says why
in its own header: the subset "has to be evaluable wherever `is` is written,
cheap enough to inline, and free of side effects, which rules out calls,
arithmetic and anything reaching outside the subject". A PEG match is a call
into a materialized matcher. Materialization allocates, matching can exhaust
resources, and neither is free where `is` is written. `NUPP2122` already refuses
a call in a refinement, and relaxing that rule would cost every other refinement
its guarantees.

So a grammar-constrained string type is its own construct, sharing the admission
model and the check placement rules but not the representation:

- Base is `string`. Reuse Nupp's textual PEG grammar and byte semantics.
- Require a match of the entire string starting at byte 1. Verified: a compiled
  recognizer is start-anchored -- `Ident("1abc")` and `Ident(" abc")` are nil --
  and `!.` is what forces end-of-subject, `Ident("abc!")` being nil. `isMatch`
  **searches**: `Ident:isMatch("1abc")` is true. So `isMatch` is not the
  required operation, and whole-value matching is the anchored call against a
  graph carrying its own end assertion.
- Apply the end assertion through the validated canonical graph Nupp already
  owns, not by concatenating text onto arbitrary grammar source.
- Admit pure recognizer grammars, including self-contained rules. Reject
  captures, host callbacks, external actions, and anything doing more than
  recognizing. A grammar taking `%name` definitions materializes as a factory
  and is out of scope.
- Parse and validate the grammar at compile time; an invalid one is `NUPP2417`
  at the source application. Materialize a recognizer only when runtime
  validation is needed, once, never per assignment or call.
- Implication means identity of the same validated grammar and options. Do not
  claim equivalence from grammar rewriting or solve general containment.
- Known strings can be matched during checking within deterministic budgets; a
  definite mismatch is a diagnostic. If the mandatory compile-time parse exceeds
  its budget, report the limit rather than silently deferring a constant
  obligation to runtime.
- Arbitrary transformations of a grammar-constrained string discard that fact
  unless a preservation rule proves otherwise; even concatenation can invalidate
  it.

Stacked with a length constraint, the conjunction runs cheap first: base, then
length, then the recognizer.

### Runtime failure, effects, and optimization

Use Nupp's existing error mechanism for a failed `types.admit`. No wrapper value,
clamping, truncation, coercion, or new exception hierarchy. Attach the call
location, the alias, and the failed constraint, and preserve both use site and
declaration origin for tooling. Programmatic recovery uses `is` or existing
protected-call facilities; message text is not a new stable parsing API.

Predicate scheduling inside one admission is deterministic: base membership,
then the predicate in normalized order, then any grammar recognizer. Canonical
semantic identity does not depend on presentation order. A failed early
conjunct must not evaluate a later one.

An admission is an ordinary call, so its effects are ordinary too: it
contributes a possible raise to the function that writes it, and a grammar
recognizer contributes its provider effects. The earlier draft needed a rule
splitting parameter-admission effects onto the calling conversion and return
admission onto the body; there is nothing to split now, because every admission
belongs to the function whose source contains it. A `noraise` contract fails
when the body writes one that cannot be proved. A proved admission contributes
nothing.

Use one checked obligation representation across the core, supported compiled tiers, and
supported browser and portable targets. It records the source value, the
destination predicate, proof or pending check, established facts, effects, and
source locations. Emit from those obligations rather than rediscovering them per
backend.

An optimizer may remove an admission only when it preserves behavior, including
failure ordering and value evaluation. It may not turn a required one into an
unchecked assumption. Do not move one across effects, earlier failures, or a
loop iteration where its input can change. No optimization level removes a
required admission. A later optimization that discovers an inevitable failure
preserves a runtime failure; it does not introduce new type errors after
checking.

### Constant generics and assembly

A range describes allowed values, not whether a value is known at compilation.
Extend supported scalar const-parameter domains to constrained aliases in a
separate step. Both requirements then apply:

```nupp
local function immediate<const N: ShiftCount>(value: N): N
    return value
end
```

That shape is idiomatic, not novel: `decodeFused<const Variant: integer>(...,
variant: Variant, ...)` at
`src/nupp/codec/json/internal/decoder/fused.nupp:75` is the same, called as
`decodeFused(source, 0, ...)`. It is also the better motivating example --
`Variant` genuinely wants `range(integer, 0, 2)`, and today nothing says so.

A runtime-validated `ShiftCount` does not become a const argument. Unknown const
arguments remain compile-time errors. Inline assembly is not part of this
proposal.

### Tooling and diagnostics

- Display the alias and its normalized constraint in hover, inspection, and
  diagnostics. Prefer the alias name over expanding an interval into a literal
  union.
- Distinguish three things a reader confuses at their peril: a definite
  violation, a value that is merely unproved, and an unsupported base or
  predicate combination. Report conflicting bounds at their declaration, using
  `predicate.constant` to name the contradiction.
- Say why a value is unproved when the prover gave up for a reason it can name
  -- a budget, a write that invalidated a fact, a branch join -- because under
  explicit admission that message is what the programmer acts on.
- Report through existing artifact and inspection mechanisms which written
  admissions survived and which the prover discharged. Informational, not a
  warning. It is how a hot path is audited, and it is cheap once the obligation
  representation exists.
- Allocate diagnostic codes during implementation; this plan reserves none. Type
  errors remain errors and cannot be suppressed by `@allow`, which reports
  `NUPP2108` when one is named.
- Reuse PEG embedded-language highlighting for a grammar argument. Grammar
  errors point into the literal.
- Include constraint changes in exported type fingerprints, incremental
  dependencies, reflected descriptors, comptime caches, and emitted artifacts.

### Implementation sequence

Each milestone is unchecked until implemented and verified. Range and length
admission through the combinators are the first useful deliverable. Unsupported
uses must diagnose rather than silently accept an unproved value.

- [x] CT-0: Prerequisites. Make the `is` reifiability gate at
  `check/expr.nupp:1291-1316` consult the resolved type rather than the spelled
  name, so an alias of a primitive is testable. Add `len` to `predicate.Node`,
  its evaluation in `satisfiedBy`, its rendering in `render`/`test`, and relax
  the `NUPP2122` rule that refuses it.
- [~] CT-1: Define the `predicate` compiler-only handle and extend the
  type-function parameter domain at `check/resolve.nupp:895-925`. Implement the
  combinator intrinsics and the `range`/`length` sugar, canonical normalization,
  equality and subtyping, union and optional behavior, alias preservation,
  applicability rules, and the fixed-width establishment decision. Add
  reflection and cache transport.
- [~] CT-2: `types.admit` and its lowering; the refusal diagnostic at every
  admission position with its `types.admit` quickfix; `is` on a constrained
  alias; base checks; error attribution; casts and gradual boundaries; effects.
- [ ] CT-3: Record and collection stores, derive-generated decoders as the one
  authorized inserter, untrusted reads, higher-order calls, cross-module
  functions, and conservative escape handling. Until then, reject those refined
  positions when their guarantees cannot be maintained.
- [ ] CT-4: The shared obligation path in AOT and other supported backends, with
  the GPU and `@simd` refusals and the `noraise`/`noalloc` region interactions.
  Interval and length proofs, and removal of admissions the prover discharges.
- [ ] CT-5: Syntax, as a followup to the working feature. The alias refinement
  clause, read by `predicate.build` into the same nodes the combinators produce
  -- new grammar, since today the alias statement ends at its type and
  `satisfies` after it is reported as "expression is not a statement". Then the
  lambda argument form, which needs type-position argument lists to accept
  expression arguments and not only scalar literals; it is refused today as
  "type expected; found `|`". Neither changes semantics, which is why they come
  after the representation rather than before it. Note the admission operator
  needs none of this: `types.admit` works by ordinary inference today.
- [ ] CT-6: Whole-value PEG validation as its own construct: grammar identity,
  constant validation, runtime materialization, target capability reporting, and
  pattern tooling.
- [ ] CT-7: Constrained scalar const domains, language and reference examples,
  and cross-tier validation.

The validating and private function entry pair the earlier draft carried is
gone, with the decision not to police a constrained parameter's dynamic callers.
That removed the one milestone that touched calling conventions and function
identity in `gen.nupp`.

#### What landed

The checker interns type constraints using a resolved base and a
normalized predicate key. Range and length constraints take inclusive
bounds. Checked admission obtains its constraint from the destination
and emits a check when static proof is unavailable. A retained check
can raise. Literal proof needs neither a check nor an allocation.

The shipped core tests primitive aliases and constrained values through
the resolved type, including integrality checks before numeric bounds.
The current implementation still needs the general predicate handles,
deferred const arguments for builders, artifact inspection and an
admission quick fix. Verify the current source and pinned seed before
expanding use in compiler sources.

### Verification and completion criteria

Cover behavior, representation, and written work, not just accepted syntax:

1. Inclusive endpoints; invalid and contradictory declarations; negative and
   oversized values; overlapping versus disjoint source intervals; unsupported
   bases; base representation unchanged; a fixed-width base admitted through a
   range admission without a separate `wrap`.
2. Byte lengths with empty strings, embedded NULs, and multibyte UTF-8.
3. Combinator, sugar, and clause equivalence: all three produce one normalized
   node and one fingerprint. Generated and imported aliases. Large ranges stored
   as bounds. Optionals, unions, and constrained const arguments.
4. The refusal itself: every admission position reports when a value is
   unproved, names the constraint, and offers a quickfix that compiles. A proved
   value at the same position reports nothing and emits nothing. A definitely
   violating value reports a violation, not a missing admission.
5. `types.admit` inference from an annotated local, a return slot, and a
   parameter slot. One evaluation of its subject. Multiple returns, calls and
   reassignment, and stable error attribution.
6. Dynamic callers: a Lua or `any` caller passing an out-of-range value to a
   constrained parameter is **not** checked, matching how the gradual boundary
   treats every other type. A body wanting that guarantee writes the admission
   and it raises.
7. Opaque results, `any`, `unknown`, erased casts, function variance, container
   alias writes, mutation through foreign code, and invalidation of facts across
   calls and branches. A declared `.d.nupp` constrained return is trusted; a
   value read from FFI or a decoder into a constrained position requires an
   admission.
8. Derived decoders: a JSON or Serde decode into a constrained field validates,
   attributed to the field declaration, and is the only inserted check in the
   language.
9. Real numeric semantics: NaN, infinities, nonintegral input, signed zero,
   division and modulo by zero, exact-representation limits, and wrapping.
10. Effects include written admissions; discharged ones remove them only when
    valid. A `noraise do` region containing an unproved admission is refused at
    the call. A `noalloc do` region containing a range or length admission is
    accepted.
11. Identical checking outcomes at all optimization levels, and matching runtime
    behavior across the native core, supported compiled tiers, and browser lanes. A `types.admit` in
    a GPU kernel body and one in a `@simd` loop each produce a clear,
    construct-named build error; a constrained type in a kernel signature with
    no admission in the body compiles.
12. Artifact assertions show nothing emitted for proved operations, a guard for
    each written admission, no grammar parsing per use, and no repeated match
    after established evidence. Measure representative loop and call costs
    before claiming overhead or its absence.
13. Editing a bound, a predicate, or a grammar invalidates every affected
    checked module and artifact. Rebuilding unchanged reuses valid cache
    entries.

Extend the existing annotation, type-level, comptime, effect, runtime, and AOT
suites. New language documentation needs doctest coverage. Follow repository
formatting and compiler validation requirements, including stage-zero
compatibility and byte-identical fixpoint, when implementation changes the
compiler. Note that constrained types cannot be used *within* `src/` until a
release carrying them is pinned as stage zero.

### Decided

**Explicit admission, with proof where proof is possible.** A value the compiler
can prove passes needs nothing written. A value it cannot prove is refused and
the admission is written. Nothing is inserted anywhere except a derived
decoder's generated store.

What that bought, relative to the implicit draft: the validating and private
entry pair is gone; the evaluation-order, slot-ordering and
non-transactionality rules for inserted checks are gone; the effect-splitting
rule between a calling conversion and a body is gone; and the GPU, `@simd` and
`noraise` refusals all name a construct someone wrote instead of one the
compiler introduced. What it cost is `increment`, which no longer compiles
without an admission around `value + 1`.

The reason it is the right trade is consistency rather than any of those
individually. The language already refuses to convert `number` to `integer`
implicitly and already makes you call `wrap` to enter `int32`. Inserting checks
for constrained aliases would have made them the one refinement in Nupp that
validates behind your back.

### Deliberately deferred

General user-supplied refinement predicates and proof plugins -- structurally
deferred, since combinators are intrinsics and a user cannot hand the compiler
an arbitrary function. Automatic grammar implication; Unicode character and
grapheme lengths; mutable collection length invariants; floating-point and boxed
wide range domains; native physical storage refinements; implicit higher-order
conversion wrappers; and `T[low..high]` syntax.

Each can be added behind the same representation and admission model when its
own semantics and enforcement rules are specified. None is necessary to deliver
useful checked integer ranges and byte-string constraints.

## Tasks

- [ ] `refinement-independent-paths` Advance scalar and PEG refinements (**PARALLEL**)
  - [ ] `scalar-refinement-delivery` Extend checked scalar refinement
    - [ ] `plan-28b5748218844b3034` CT-3: Record and collection stores, derive-generated decoders as the one
      - CT-3: Record and collection stores, derive-generated decoders as the one authorized inserter, untrusted reads, higher-order calls, cross-module functions, and conservative escape handling. Until then, reject those refined positions when their guarantees cannot be maintained.
    - [ ] `plan-fe86cf7d4aaa794cfc` Share refinement obligations across backends
      - CT-4: The shared obligation path in AOT and other supported backends, with the GPU and `@simd` refusals and the `noraise`/`noalloc` region interactions. Interval and length proofs, and removal of admissions the prover discharges.
    - [ ] `scalar-refinement-frontends` Add scalar syntax and const-domain support (**PARALLEL**)
      - [ ] `plan-2df928f15c1de4879f` CT-5: Syntax, as a followup to the working feature
        - CT-5: Syntax, as a followup to the working feature. The alias refinement clause, read by `predicate.build` into the same nodes the combinators produce -- new grammar, since today the alias statement ends at its type and `satisfies` after it is reported as "expression is not a statement". Then the lambda argument form, which needs type-position argument lists to accept expression arguments and not only scalar literals; it is refused today as "type expected; found `|`". Neither changes semantics, which is why they come after the representation rather than before it. Note the admission operator needs none of this: `types.admit` works by ordinary inference today.
      - [ ] `plan-670e233bb54a6bc4d2` CT-7: Constrained scalar const domains, language and reference examples, and cross-tier validation.
        - CT-7: Constrained scalar const domains, language and reference examples, and cross-tier validation.
  - [ ] `plan-a9fdc42003f7858603` Specify whole-value PEG refinement
    - CT-6: Whole-value PEG validation as its own construct: grammar identity, constant validation, runtime materialization, target capability reporting, and pattern tooling.

## Completed work

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-3d984e903d40f36655` CT-0: Prerequisites. Make the is reifiability gate at
