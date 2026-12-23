---
category: Language
---

# Retire metatables

Nupp no longer runs plain Lua, so nothing a Nupp program does needs a
metatable. A record's behavior is in its declaration, a weak table is
weak from creation, and a marker value is a record of its own. This spec
removes `setmetatable`, `getmetatable` and the `metamethod` declaration
from the language and gives each use a typed replacement.

```nupp
local record Vec
    x: number
    y: number

    function __add(self, other: Vec): Vec
        return Vec(x = self.x + other.x, y = self.y + other.y)
    end
end

local seen = table.weak<{any}, boolean>("k")
local sum = Vec(x = 1, y = 2) + Vec(x = 3, y = 4)
assert(sum.x == 4 and sum.y == 6)
seen[{}] = true
```

## Requirements

- A `.nupp` module outside the standard library cannot attach, read or
  replace a metatable. `setmetatable`, `getmetatable`, `rawequal`,
  `rawget`, `rawset` and `rawlen` are refused with a diagnostic that names
  the replacement. Without metatables `rawget` and `rawset` are ordinary
  indexing, so their fix rewrites them to it.
- The `metamethod` declaration is refused. A record or class gets an
  operator, a call, a length, a concatenation or a string form by defining
  the method in its body. Calling or applying an operator to such a value
  resolves statically when its type is known and through the declaration
  otherwise. No assignment after the declaration can change it.
- A weak table is created weak. `table.weak<K, V>(mode)` returns a
  `{[K]: V}` whose keys (`"k"`), values (`"v"`) or both (`"kv"`) are weak.
  The mode never changes afterwards.
- Every replacement exists before its removal reaches a caller, and each
  diagnostic carries a fix where the rewrite is mechanical.
- `.lua` files are legacy input under the
  [language contract](nupp-language-contract.md#source-and-tooling) and
  keep their current behavior until `.lua` itself is retired.

## Design

### What replaces each use

| Lua use | Nupp replacement |
| --- | --- |
| `__index` method tables and class patterns | records, classes and interfaces |
| `__add`, `__eq`, `__lt`, `__le`, `__unm`, `__concat`, `__len`, `__call`, `__tostring` | a method of that name in the record or class body |
| `__index` and `__newindex` fallbacks and proxies | an interface, or an explicit lookup function |
| `__mode` | `table.weak` |
| `__gc` | scoped ownership and `defer`, as the [lifetime tasks](nupp-language-contract.md#introspection-and-lifetime) already say |
| `__close` | scoped close |
| Marker metatables, such as `json.NULL` and array markers | a record type for the marker |
| A callable module table | an exported function, or a record with `__call` |
| `__pairs` | an `iterate` method on the type |

An operator method is an ordinary method with a reserved name. Its
signature is checked against the operator: `__eq` and `__lt` take two
values of the type and answer `boolean`, `__add` answers the type, and so
on. Equality on a record without `__eq` stays identity.

### Stage zero

The pinned stage-zero seed builds `src/`, the standard library and the
runtime, so they can only use what the seed already understands. Until
the pin moves past this spec's first phase:

- The standard library and runtime reach metatables only through one
  internal module, `nupp.internal.metatable`. It wraps the primitive the
  seed knows, and offers `weak(mode)` for weak tables. Its functions are
  the only callers of `setmetatable` and `getmetatable` left in `src/`.
  The checker allows the module nowhere else.
- The seed knows neither `table.weak` nor operator methods, so `src/` keeps
  its `metamethod` declarations and calls the internal module for weak
  tables until then. Programs outside the standard library get the new
  surface at once. `table.weak` and operator methods are built over the
  internal module, and a record's method table is still its metatable
  inside the runtime.
- The runtime keeps the globals for the seed and for `.lua` input.

Once the pin moves:

- `src/` moves onto `table.weak` and operator methods.
- A record becomes a fixed shape whose header names its type, and no record
  carries a metatable.
- A weak table is a flag the collector reads.
- `nupp.internal.metatable` leaves the standard library. The globals stay
  only for `.lua` input.

The snapshot encoder then reads a record's schema from its header.

### Diagnostics

The refusals use one new code each for a metatable call, a `raw*` call and
a `metamethod` declaration. Each has an `explain` entry, a reference
section and a fix where one exists. A check of the repository after the
first phase reports none of them outside `nupp.internal.metatable` and
`.lua` files.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_metatables_replace["metatables-replace Replace metatables in Nupp source"]
    metatables_operators["metatables-operators Define operators and calls in the declaration"]
    metatables_weak["metatables-weak Create weak tables with table.weak"]
    metatables_internal["metatables-internal Route the standard library through one internal module"]
    metatables_refuse["metatables-refuse Refuse metatables in Nupp programs"]
    metatables_docs["metatables-docs Document the replacements"]
  end
  subgraph phase_metatables_remove["metatables-remove Remove metatables from the runtime"]
    metatables_seed["metatables-seed Publish a seed that carries the replacements"]
    metatables_adopt["metatables-adopt Move the standard library onto the replacements"]
    metatables_shapes["metatables-shapes Give records fixed shapes instead of metatables"]
    metatables_delete["metatables-delete Delete the internal module"]
  end
  metatables_operators --> metatables_weak
  metatables_weak --> metatables_internal
  metatables_internal --> metatables_refuse
  metatables_refuse --> metatables_docs
  metatables_docs --> metatables_seed
  metatables_seed --> metatables_adopt
  metatables_adopt --> metatables_shapes
  metatables_shapes --> metatables_delete
```
<!-- /task-graph -->

## Tasks

- [ ] `metatables-replace` Replace metatables in Nupp source (**PHASE**)
  - [ ] `metatables-operators` Define operators and calls in the declaration
    - A record or class method named `__add`, `__sub`, `__mul`, `__div`, `__mod`, `__unm`, `__idiv`, `__pow`, `__band`, `__bor`, `__bxor`, `__shl`, `__shr`, `__bnot`, `__concat`, `__len`, `__eq`, `__lt`, `__le`, `__call` or `__tostring` is checked against its operator and applies to every value of the type. A test applies each operator to a typed value and to the same value through `any`. Assigning to the record's table after its first value fails.
  - [ ] `metatables-weak` Create weak tables with `table.weak`
    - `table.weak<K, V>(mode)` accepts `"k"`, `"v"` and `"kv"` and refuses any other mode. Tests show a weak key, a weak value and an ephemeron cycle collected, and a strong entry kept.
  - [ ] `metatables-internal` Route the standard library through one internal module
    - `nupp.internal.metatable` is the only module in `src/` that names `setmetatable` or `getmetatable`. Every other standard library, runtime and compiler use moves onto the internal module, marker records, records or explicit lookups. `./bin/nupp fixpoint` passes from the pinned seed.
  - [ ] `metatables-refuse` Refuse metatables in Nupp programs
    - Door: one-way: `setmetatable`, `getmetatable`, the `raw*` functions and `metamethod` leave the Nupp language.
    - A `.nupp` module outside the standard library that calls `setmetatable`, `getmetatable`, `rawequal`, `rawget`, `rawset` or `rawlen`, or declares a `metamethod`, gets the new diagnostic, with a fix for `raw*` and for a `metamethod` whose installation is in the same module. `.lua` input is unchanged. Every `.nupp` test is migrated, and `nupp check` of the repository reports none of the new codes.
  - [ ] `metatables-docs` Document the replacements
    - The language contract, the reference, `explain`, the library inventory, `lua-differences.md` and a rewritten metamethods page describe operator methods and `table.weak` and list the retired names with their migrations. No page teaches `setmetatable` for Nupp code.
- [ ] `metatables-remove` Remove metatables from the runtime (**PHASE**)
  - [ ] `metatables-seed` Publish a seed that carries the replacements (**MANUAL**)
    - A person cuts a core seed release from a trunk commit that holds the `metatables-replace` phase, and the `STAGE0_CORE_*` pins move to it.
  - [ ] `metatables-adopt` Move the standard library onto the replacements
    - `src/` declares no `metamethod` and calls `table.weak` and operator methods instead of the internal module's `weak` and installed metamethods. `./bin/nupp fixpoint` passes from the new seed.
  - [ ] `metatables-shapes` Give records fixed shapes instead of metatables
    - A record's header names its type, and its methods and operators resolve from the declaration. No record carries a metatable, and `table.weak` sets a collector flag. The snapshot encoder reads a record's schema from its header. The runtime still loads the previous seed's image format.
  - [ ] `metatables-delete` Delete the internal module
    - `nupp.internal.metatable` is gone, and no module in `src/` attaches a metatable. `setmetatable`, `getmetatable` and the `raw*` functions remain only for `.lua` input. `./bin/nupp fixpoint` passes from the new seed.
