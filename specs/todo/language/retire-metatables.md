---
category: Language
---

# Retire metatables

Nupp source is a language of its own, not plain Lua, so nothing a Nupp
program does needs a metatable. A type's behavior is in its
declaration: a fixed set of methods with reserved names says how its
values compare, hash, order, compute, index, iterate, construct from a
literal, close and drop, and the checker binds each one from the
declaration at compile time. This spec removes `setmetatable`,
`getmetatable` and the `metamethod` declaration from the language and
gives each use a typed replacement. The protocol is the [language
core's](../../design/planning/rewrite-core/language-core.md#method-protocol),
and this spec builds it in the current compiler, under both editions.

```nupp
local protocol = require("nupp.protocol")

local record Vec
    x: float64
    y: float64

    function __eq(self, other: Vec): boolean
        return self.x == other.x and self.y == other.y
    end

    function __hash(self): uint64
        return protocol.combine(protocol.hash(self.x), protocol.hash(self.y))
    end

    function __add(self, other: Vec): Vec
        return Vec(x = self.x + other.x, y = self.y + other.y)
    end
end

local function keyOf<K is Hash>(key: K): uint64
    return protocol.hash(key)
end

local sum = Vec(x = 1, y = 2) + Vec(x = 3, y = 4)
assert(sum == Vec(x = 4, y = 6))
assert(keyOf(sum) == keyOf(Vec(x = 4, y = 6)))
```

## Requirements

- A `.nupp` module outside the standard library cannot attach, read or
  replace a metatable. `setmetatable`, `getmetatable`, `rawequal`,
  `rawget`, `rawset` and `rawlen` are refused with a diagnostic that names
  the replacement. Without metatables `rawget` and `rawset` are ordinary
  indexing, so their fix rewrites them to it.
- The `metamethod` declaration is refused. A record or class gets each
  behavior below by defining the method of that name in its body. The
  checker holds each method to its protocol signature, resolves its use
  statically when the operand's type is known and through the declaration
  otherwise, and no assignment after the declaration can change it.
- An operator uses the left operand's method. When the left has none and
  the order of the operands doesn't matter, it uses the right's, so `2 * v`
  is `v`'s `__mul` given `2`. A method's `self` is always its own value.
  `-`, `/`, `//`, `%`, `^`, `..` and the shifts need the method on the left,
  where the method could not tell `2 - v` from `v - 2`.
- A record without `__eq` compares by identity. A struct compares and
  hashes field by field unless it defines `__eq` and `__hash`. Primitives satisfy `Eq`,
  `Hash` and `Ord` without methods.
- The protocol's structural interfaces are root types, beside `Set`. Any
  type with the methods satisfies one, with no `is` clause, and a local
  declaration of the same name shadows a root one. `nupp.protocol` holds
  the functions that answer for primitives as well.
- There is no public weak table API. Weak collections will be library
  types over a collector weak-reference primitive, which another spec
  adds. Weak tables inside `src/` stay behind the internal module.
- Every replacement exists before its removal reaches a caller, and each
  diagnostic carries a fix where the rewrite is mechanical.
- `.lua` files are legacy input under the
  [language contract](nupp-language-contract.md#source-and-tooling) and
  keep their current behavior until `.lua` itself is retired.

## Design

### The method protocol

Each method is an ordinary method with a reserved name, written in the
body of a record or class. `R` and `O` below are any types the method
names, and `self` is the declaring type. The table spells types as edition 2
does. Edition 1 spells the same types `uint64`, `int32` and `int64`, and
its `integer` stands for either signed one.

| Method | Used by | Signature and rules |
| --- | --- | --- |
| `__eq` | `==`, `~=` | `(self, other: self): boolean`. `~=` is its negation. |
| `__hash` | keys of hashed collections | `(self): u64`. Defined together with `__eq`: either alone is an error. |
| `__cmp` | `<`, `<=`, `>`, `>=`, sorting | `(self, other: self): i32`, negative, zero or positive. All four comparisons derive from it, and it requires `__eq`. |
| `__add`, `__sub`, `__mul`, `__div`, `__idiv`, `__mod`, `__pow` | arithmetic | `(self, other: R): O` |
| `__unm` | unary `-` | `(self): O` |
| `__band`, `__bor`, `__bxor`, `__shl`, `__shr` | bitwise | `(self, other: R): O` |
| `__bnot` | unary `~` | `(self): O` |
| `__concat` | `..` | `(self, other: R): O` |
| `__len` | `#` | `(self): i64` |
| `__index` | `x[k]` | `(self, key: K): V`. Real indexing, not a fallback lookup. |
| `__newindex` | `x[k] = v` | `(self, key: K, value: V)`, with `__index`'s `K` and `V` when both are defined. |
| `__call` | `x(...)` | any signature |
| `__iter` | `for a, b in x` | `(self): I`, where `I` has `__next` |
| `__next` | each step of a loop | `(self): (A?, B?)`. The loop ends when the first result is nil, as Lua's generic `for` does. |
| `__tostring` | `tostring`, `print`, formatting | `(self): string`. Without one a record prints a generated form. |
| `__literal` | `{...}` where the type is expected | static `(count: i64): self`, which pre-sizes. Then `__push(self, value: T)` takes each positional entry in order and `__newindex` each keyed `[k] = v` entry. |
| `__close` | the end of the scope that owns the value | `(takes self)`. The value is affine with `__close` as its cleanup. |
| `__drop` | an affine value released by its owner | `(takes self)`, exactly once. The value is affine with `__drop` as its cleanup. |

`__lt` and `__le` are not protocol methods: they are refused with a fix
that defines `__cmp` from them. The standard library's own sets keep them
until they move onto the protocol, since inclusion is no total order. `__gc`, `__mode`, `__pairs` and
truthiness overloading are left out on purpose, and `__indexmut` is
[write tracking's](write-tracking.md) to build. Snapshot restore policies
stay `snapshot.policy` declarations.

Keying by value belongs to the explicit
[collections](../../design/planning/rewrite-core/language-core.md#collections):
`HashMap<K, V>` and `HashSet<T>` take any `K` that satisfies `Hash`, and
sorted collections take `Ord`. They are library types over this protocol,
with nothing intrinsic a user type could not do, which the tests show by
building a hash map and an array from it. Nothing here gives a `{}` table
value keys: edition 2 has no untyped table, and an edition 1 table keeps the
keying it has until edition 1 is deleted.

An indexing method takes every `x[k]`, whatever the key. A name after a dot
or a colon is always a member, so a map with a method `get` still holds a
key `"get"`. A value reached through `any` has only its key at run time, so
there a string that names a member reads the member.

### Interfaces

The prelude declares the protocol as structural interfaces at the root,
with `self` read as the satisfying type:

| Interface | Methods |
| --- | --- |
| `Eq` | `__eq` |
| `Hash` | `Eq` and `__hash` |
| `Ord` | `Eq` and `__cmp` |
| `Add<R, O>`, `Sub<R, O>`, `Mul<R, O>`, `Div<R, O>`, `IDiv<R, O>`, `Mod<R, O>`, `Pow<R, O>` | the matching method |
| `Neg<O>` | `__unm` |
| `Numeric` | `Add`, `Sub`, `Mul`, `Div` and `Neg` over `self` |
| `Bits` | the six bitwise methods over `self` |
| `Concat<R, O>` | `__concat` |
| `Len` | `__len` |
| `Index<K, V>` | `__index` |
| `IndexMut<K, V>` | `Index<K, V>` and `__newindex` |
| `Iterator<A, B>` | `__next` |
| `Iterable<A, B>` | `__iter` |
| `ToString` | `__tostring` |
| `FromLiteral<T>` | `__literal` and `__push` |
| `FromMapLiteral<K, V>` | `__literal` and `__newindex` |
| `Close` | `__close` |
| `Drop` | `__drop` |

`Ordered` belongs to the collections and comes with them.

`protocol.hash(value)` and `protocol.compare(a, b)` in `nupp.protocol`
answer for any `Hash` or `Ord` value, a primitive's included, so a generic
collection needs no case for primitives. `protocol.combine(a, b)` mixes two
hashes, order included. A record without `__eq` satisfies `Eq` and
`Hash` by identity. A hash never depends on an address: an identity hash is
a number the record is given the first time it is asked for. A NaN has no hash:
`protocol.hash` raises for it, as a hashed collection refuses the key.

### What replaces each Lua use

| Lua use | Nupp replacement |
| --- | --- |
| `__index` method tables and class patterns | records, classes and interfaces |
| Operator, `__call`, `__len`, `__concat`, `__tostring` and `__close` metamethods | the protocol method of that name |
| `__lt` and `__le` | `__cmp` |
| `__index` and `__newindex` fallbacks and proxies | `__index` and `__newindex` methods, or an explicit lookup function |
| `__mode` | nothing public yet; `nupp.internal.metatable.weak` inside `src/` |
| `__gc` | `__drop`, scoped ownership and `defer`, as the [lifetime tasks](nupp-language-contract.md#introspection-and-lifetime) already say |
| Marker metatables, such as `json.NULL` and array markers | a record type for the marker |
| A callable module table | an exported function, or a record with `__call` |
| `__pairs` | `__iter` |

### Stage zero

The pinned stage-zero seed builds `src/`, the standard library and the
runtime, so they can only use what the seed already understands. Until
the pin moves past this spec's first phase:

- The standard library and runtime reach metatables only through one
  internal module, `nupp.internal.metatable`. It wraps the primitive the
  seed knows, and offers `weak(mode)` for weak tables. Its functions are
  the only callers of `setmetatable` and `getmetatable` left in `src/`.
  The checker allows the module nowhere else.
- The seed knows none of the protocol, so `src/` keeps its `metamethod`
  declarations and does not depend on the protocol. The root interfaces,
  `nupp.protocol` and the runtime pieces behind the protocol are written only with features
  the seed understands. Programs outside the standard library get the
  protocol at once. A record's method table is still its metatable inside
  the runtime, and the runtime installs what the protocol derives, such
  as `__lt` from `__cmp`, on that table.
- The runtime keeps the globals for the seed and for `.lua` input.

Once the pin moves:

- `src/` moves onto the protocol.
- A record becomes a fixed shape whose header names its type, and no record
  carries a metatable.
- `nupp.internal.metatable` keeps only `weak`, and a weak table is a flag
  the collector reads. The globals stay only for `.lua` input.

The snapshot encoder then reads a record's schema from its header.

### Diagnostics

The refusals use one new code each for a metatable call, a `raw*` call and
a `metamethod` declaration. A method that breaks its protocol, such as
`__hash` without `__eq` or a `__lt`, is reported with the code that holds
a record's members to their contract. Each has an `explain` entry, a
reference section and a fix where one exists. A check of the repository
after the first phase reports none of them outside
`nupp.internal.metatable` and `.lua` files.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_metatables_replace["metatables-replace Replace metatables in Nupp source"]
    metatables_operators["metatables-operators Define operators and calls in the declaration"]
    metatables_internal["metatables-internal Route the standard library through one internal module"]
    metatables_equality["metatables-equality Define equality, hashing and order by method"]
    metatables_indexing["metatables-indexing Define indexing and iteration by method"]
    metatables_literals["metatables-literals Construct values from table literals"]
    metatables_interfaces["metatables-interfaces Publish the protocol interfaces"]
    metatables_cleanup["metatables-cleanup Close and drop values by method"]
    metatables_refuse["metatables-refuse Refuse metatables in Nupp programs"]
    metatables_docs["metatables-docs Document the replacements"]
  end
  subgraph phase_metatables_remove["metatables-remove Remove metatables from the runtime"]
    metatables_seed["metatables-seed Publish a seed that carries the replacements"]
    metatables_adopt["metatables-adopt Move the standard library onto the replacements"]
    metatables_shapes["metatables-shapes Give records fixed shapes instead of metatables"]
    metatables_delete["metatables-delete Shrink the internal module to weak tables"]
  end
  metatables_operators --> metatables_internal
  metatables_internal --> metatables_equality
  metatables_equality --> metatables_indexing
  metatables_indexing --> metatables_literals
  metatables_literals --> metatables_interfaces
  metatables_interfaces --> metatables_cleanup
  metatables_cleanup --> metatables_refuse
  metatables_refuse --> metatables_docs
  metatables_docs --> metatables_seed
  metatables_seed --> metatables_adopt
  metatables_adopt --> metatables_shapes
  metatables_shapes --> metatables_delete
```
<!-- /task-graph -->

## Tasks

- [x] `metatables-replace` Replace metatables in Nupp source (**PHASE**)
  - [x] `metatables-operators` Define operators and calls in the declaration
    - A record or class method named `__add`, `__sub`, `__mul`, `__div`, `__mod`, `__unm`, `__idiv`, `__pow`, `__band`, `__bor`, `__bxor`, `__shl`, `__shr`, `__bnot`, `__concat`, `__len`, `__call` or `__tostring` is checked against its protocol signature and applies to every value of the type. A test applies each operator to a typed value and to the same value through `any`. Assigning to the record's table after its first value fails.
    - `+`, `*`, `&`, `|` and `~` whose left operand has no method use the right operand's, statically and through `any`, so `2 * v` works. Every other operator with a method only on its right is an error.
    - A record without `__tostring` prints a generated form naming its type and fields.
  - [x] `metatables-internal` Route the standard library through one internal module
    - `nupp.internal.metatable` is the only module in `src/` that names `setmetatable` or `getmetatable`. Every other standard library, runtime and compiler use moves onto the internal module, marker records, records or explicit lookups. `./bin/nupp fixpoint` passes from the pinned seed.
  - [x] `metatables-equality` Define equality, hashing and order by method
    - `__eq`, `__hash` and `__cmp` are checked against their signatures. `__hash` without `__eq`, `__eq` without `__hash` and `__cmp` without `__eq` are errors. `__lt` and `__le` are refused with a fix that rewrites them into `__cmp`.
    - All four comparisons derive from `__cmp`, typed and through `any`, and `table.sort` orders a list of such values. A record without `__eq` compares by identity.
    - A struct compares and hashes field by field unless it defines `__eq` and `__hash`, and a test shows both.
  - [x] `metatables-indexing` Define indexing and iteration by method
    - `x[k]`, `x[k] = v`, `#x` and `for a, b in x` call `__index`, `__newindex`, `__len`, and `__iter` with its iterator's `__next`, typed and through `any`. `__newindex` must agree with `__index` on its key and value types. A method or field of the type is still reached by name.
  - [x] `metatables-literals` Construct values from table literals
    - A `{...}` literal where a type with `__literal` is expected calls `__literal` with its entry count, then `__push` for each positional entry in order and `__newindex` for each keyed entry. A literal whose entries the type cannot take is refused.
  - [x] `metatables-interfaces` Publish the protocol interfaces
    - The prelude declares every interface in the design at the root, each satisfied structurally with `self` read as the satisfying type, and primitives satisfy `Eq`, `Hash` and `Ord`. `protocol.hash` and `protocol.compare` answer for primitives and protocol types alike.
    - A test builds a `HashMap<K is Hash, V>` and an `Array<T>` only from the protocol, with indexing, `#`, iteration and literal construction, and uses each typed and through `any`. A record with `__eq` and `__hash` keys the map.
  - [x] `metatables-cleanup` Close and drop values by method
    - A type with `__close` or `__drop` is affine with that method as its cleanup: its owner's scope closes it, or its owner releases it, exactly once. A type that defines both is an error.
  - [x] `metatables-refuse` Refuse metatables in Nupp programs
    - Door: one-way: `setmetatable`, `getmetatable`, the `raw*` functions and `metamethod` leave the Nupp language.
    - A `.nupp` module outside the standard library that calls `setmetatable`, `getmetatable`, `rawequal`, `rawget`, `rawset` or `rawlen`, or declares a `metamethod`, gets the new diagnostic, with a fix for `raw*` and for a `metamethod` whose installation is in the same module. `.lua` input is unchanged. Every `.nupp` test is migrated, and `nupp check` of the repository reports none of the new codes.
  - [x] `metatables-docs` Document the replacements
    - The language contract, the reference, `explain`, the library inventory, `lua-differences.md` and a rewritten metamethods page describe the method protocol, its root interfaces and `nupp.protocol`, and list the retired names with their migrations. No page teaches `setmetatable` for Nupp code.
- [ ] `metatables-remove` Remove metatables from the runtime (**PHASE**)
  - [ ] `metatables-seed` Publish a seed that carries the replacements (**MANUAL**)
    - A person cuts a core seed release from a trunk commit that holds the `metatables-replace` phase, and the `STAGE0_CORE_*` pins move to it.
  - [ ] `metatables-adopt` Move the standard library onto the replacements
    - `src/` declares no `metamethod` and uses the method protocol instead of installed metamethods. `./bin/nupp fixpoint` passes from the new seed.
  - [ ] `metatables-shapes` Give records fixed shapes instead of metatables
    - A record's header names its type, and its methods and protocol methods resolve from the declaration. No record carries a metatable. The snapshot encoder reads a record's schema from its header. The runtime still loads the previous seed's image format.
  - [ ] `metatables-delete` Shrink the internal module to weak tables
    - `nupp.internal.metatable` keeps only `weak`, whose tables carry a flag the collector reads, and no module in `src/` attaches a metatable. `setmetatable`, `getmetatable` and the `raw*` functions remain only for `.lua` input. `./bin/nupp fixpoint` passes from the new seed.
