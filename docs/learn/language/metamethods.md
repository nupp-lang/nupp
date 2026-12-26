---
order: 70
title: Method protocol
---

# The method protocol

A type's behavior is in its declaration. A method with a reserved name says how
the type's values add, compare, hash, index, loop, print or close:

```nupp
local protocol = require("nupp.protocol")

local record Vec
    x: float
    y: float

    function __add(self, other: Vec): Vec
        return Vec(x = self.x + other.x, y = self.y + other.y)
    end

    function __eq(self, other: Vec): boolean
        return self.x == other.x and self.y == other.y
    end

    function __hash(self): uint64
        return protocol.combine(protocol.hash(self.x), protocol.hash(self.y))
    end
end

local sum = Vec(x = 1, y = 2) + Vec(x = 3, y = 4)
assert(sum == Vec(x = 4, y = 6))
```

The checker holds each method to its signature and types every use by it. A
value reached through `any` finds the same methods as the program runs. Nothing
can change a type's methods after its first value is made.

Nupp has no metatables. [Retired names](#retired-names) lists what replaces each
of Lua's.

## Methods

`R` and `O` stand for any types the method names.

| Method | Used by | Signature |
| --- | --- | --- |
| `__add`, `__sub`, `__mul`, `__div`, `__idiv`, `__mod`, `__pow` | `+`, `-`, `*`, `/`, `//`, `%`, `^` | `(self, other: R): O` |
| `__unm` | unary `-` | `(self): O` |
| `__band`, `__bor`, `__bxor`, `__shl`, `__shr` | `&`, `\|`, `~`, `<<`, `>>` | `(self, other: R): O` |
| `__bnot` | unary `~` | `(self): O` |
| `__concat` | `..` | `(self, other: R): O` |
| `__eq` | `==`, `~=` | `(self, other: T): boolean`, where `T` is the type |
| `__hash` | `protocol.hash` and hashed collections | `(self): uint64` |
| `__cmp` | `<`, `<=`, `>`, `>=`, `table.sort` | `(self, other: T): int32` |
| `__len` | `#` | `(self): integer` |
| `__index` | `x[k]` | `(self, key: K): V` |
| `__newindex` | `x[k] = v` | `(self, key: K, value: V)` |
| `__call` | `x(...)` | any signature |
| `__iter` | `for a, b in x` | `(self): I`, where `I` has `__next` |
| `__next` | each step of a loop | `(self): (A?, B?)` |
| `__tostring` | `tostring`, `print`, formatting | `(self): string` |
| `__literal`, `__push` | `{...}` where the type is expected | see [Table literals](#table-literals) |
| `__close`, `__drop` | the end of a value's life | `(takes self)` |

A method with the wrong signature is
[`NUPP2118`](../../reference/diagnostics.md), and so is one that needs another
beside it.

A struct can define `__eq` and `__hash`. A record can define them all.

## Operators

An operator uses the left operand's method. When the left has none, `+`, `*`,
`&`, `|` and `~` use the right operand's, and give it the left:

```nupp
local record Scale
    by: float

    function __mul(self, other: float): Scale
        return Scale(by = self.by * other)
    end
end

local scale = Scale(by = 3)
assert((scale * 2.0).by == 6)
assert((2.0 * scale).by == 6)
```

`self` is always the type's own value, so a method could not tell `2 - v` from
`v - 2`. The operators whose order matters need the method on their left.

`a += b` is `a = a + b`.

## Equality, hashing and order

A record without `__eq` equals only itself. A struct without one equals another
when every field does, and hashes the same way. A type that defines `__eq` or
`__hash` defines both, so equal values always have equal hashes.

`__cmp` answers a negative number, zero or a positive one. The four comparisons
all come from it, so they can't disagree. It needs `__eq`:

```nupp
local protocol = require("nupp.protocol")

local record Version
    major: integer
    minor: integer

    function __eq(self, other: Version): boolean
        return self.major == other.major and self.minor == other.minor
    end

    function __hash(self): uint64
        return protocol.combine(protocol.hash(self.major), protocol.hash(self.minor))
    end

    function __cmp(self, other: Version): int32
        if self.major ~= other.major then
            return self.major < other.major and -1 or 1
        end

        return self.minor < other.minor and -1 or self.minor > other.minor and 1 or 0
    end
end

local versions = {Version(major = 2, minor = 0), Version(major = 1, minor = 9)}
table.sort(versions)
assert(versions[1].major == 1)
```

`nupp.protocol` works on primitives as well as on types with the methods:

- `protocol.hash(value)` is its hash. Numbers that are equal hash alike, whatever
  their types. NaN has no hash, and raises.
- `protocol.compare(a, b)` orders two values, with `false` before `true`.
- `protocol.combine(seed, hash)` mixes a field's hash into the hash so far.

No hash depends on where a value is in memory.

## Indexing

`__index` takes every `x[k]`, whatever the key is, and `__newindex` every
`x[k] = v`. A name after a dot or a colon is always a member. When a type has
both methods, they take the same key and value types.

```nupp
local record Scores
    held: {[string]: integer}

    function __index(self, name: string): integer
        return self.held[name] or 0
    end

    function __newindex(self, name: string, score: integer): nil
        self.held[name] = score
    end
end

local scores = Scores(held = {})
scores["ada"] = 3
scores["ada"] += 1
scores["held"] = 9
assert(scores["ada"] == 4 and scores["held"] == 9)
assert(scores.held["ada"] == 4)
```

Through `any`, a string key that names a member reads or writes the member,
because the runtime has only the key.

An indexing method can be generic, so a typed key decides the type of what it
finds:

```nupp:fragment
local record Key<T>
end

local record Store
    function __index<T>(self, key: Key<T>): T
        return self:find(key)
    end
end

local name: string = store[namekey]
```

## Loops

A `for` loop over one value calls its `__iter` once, and then the answer's
`__next` for each step. The loop ends when the first result is `nil`:

```nupp
local record Steps
    at: integer
    last: integer

    function __next(self): integer?
        self.at = self.at + 1

        return self.at <= self.last and self.at or nil
    end
end

local record Range
    last: integer

    function __iter(self): Steps
        return Steps(at = 0, last = self.last)
    end
end

local sum = 0
for step in Range(last = 4) do
    sum = sum + step
end
assert(sum == 10)
```

## Table literals

A type with a static `__literal` is built by `{...}` wherever the type is
expected. `__literal` takes the number of entries. `__push` then takes each
positional entry in order, and `__newindex` each `[k] = v`:

```nupp
local record Stack
    held: {integer}

    function __literal(count: integer): Stack
        return Stack(held = {})
    end

    function __push(self, value: integer): nil
        self.held[#self.held + 1] = value
    end

    function __len(self): integer
        return #self.held
    end
end

local stack: Stack = {1, 2, 3}
assert(#stack == 3)
```

An entry the type has no method for, or of the wrong type, is an error.

## Text

`tostring`, `print` and formatting call `__tostring`. A record without one prints
its name and fields, such as `Point(x = 1, y = 2)`.

## Cleanup

A record with `__close` or `__drop` is [affine](../runtime/ownership/index.md):
each value has one owner, and the method runs once, when the owner's scope ends
or the owner gives the value up. A type defines one of the two. `__close` is for
a value that is open until it is closed, such as a file, and `__drop` for one
that is only released.

```nupp
local record Lease
    name: string

    function __drop(takes self): nil
        print("released " .. self.name)
    end
end

do
    local lease = Lease(name = "a")
    print("using " .. lease.name)
end
```

## Interfaces

The protocol's interfaces are root types, so every module can name them. A type
satisfies one by having its methods, with no `is` clause:

| Interface | Methods |
| --- | --- |
| `Eq` | `__eq` |
| `Hash` | `__eq` and `__hash` |
| `Ord` | `__eq` and `__cmp` |
| `Add<R, O>`, `Sub<R, O>`, `Mul<R, O>`, `Div<R, O>`, `IDiv<R, O>`, `Mod<R, O>`, `Pow<R, O>` | the operator's |
| `Neg<O>` | `__unm` |
| `Numeric` | `__add`, `__sub`, `__mul`, `__div` and `__unm`, each over the type itself |
| `Bits` | the bitwise methods, over the type itself |
| `Concat<R, O>` | `__concat` |
| `Len` | `__len` |
| `Index<K, V>` | `__index` |
| `IndexMut<K, V>` | `__index` and `__newindex` |
| `Iterator<A, B>` | `__next` |
| `Iterable<A, B>` | `__iter` |
| `ToString` | `__tostring` |
| `FromLiteral<T>` | `__push`, beside a static `__literal` |
| `FromMapLiteral<K, V>` | `__newindex`, beside a static `__literal` |
| `Close`, `Drop` | `__close`, `__drop` |

Numbers, strings and booleans satisfy `Eq`, `Hash` and `Ord`, and every record
and struct satisfies `Eq` and `Hash`:

```nupp
local function largest<T is Ord>(items: {T}): T
    local best = items[1]
    for _, item in ipairs(items) do
        if best < item then
            best = item
        end
    end

    return best
end

assert(largest({3, 9, 4}) == 9)
assert(largest({"b", "c", "a"}) == "c")
```

A declaration of your own with the same name as one of these shadows it.

## Retired names

A `.nupp` module can't use these. Each reports the diagnostic shown, with a fix
where the rewrite is mechanical. `.lua` files keep them.

| Retired | Use instead | Diagnostic |
| --- | --- | --- |
| `setmetatable` | A record with methods | `NUPP2161` |
| `getmetatable` | `value is T` | `NUPP2161` |
| `rawget(t, k)` | `t[k]` | `NUPP2162` |
| `rawset(t, k, v)` | `t[k] = v` | `NUPP2162` |
| `rawequal(a, b)` | `a == b` | `NUPP2162` |
| `rawlen(t)` | `#t` | `NUPP2162` |
| `metamethod __add: ...` | `function __add(self, ...) ... end` in the body | `NUPP2160` |
| `__lt`, `__le` | `__cmp` | `NUPP2118` |
| `__pairs` | `__iter` | `NUPP2160` |
| `__gc` | `__drop` | `NUPP2160` |
| `__mode` | Remove an entry when its owner is done with it | `NUPP2160` |

A fallback table under `__index` becomes a method that looks the key up, or an
[interface](types/interfaces.md) with default methods.
