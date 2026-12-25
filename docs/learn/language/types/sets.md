---
order: 265
---

# Sets

A `Set<T>` holds distinct elements of type `T`. Use `table.createset` to
create a `table.Set<T>` and `table.contains` to test membership on any set.

```nupp
local primary = table.createset("red", "blue")
local warm = table.createset("red", "orange")
local common = primary & warm
assert(#common == 1 and table.contains(common, "red"))
```

## Counted tables

A `table.Set<T>` stores each member as a key with the value `true`. Assign
`true` to add a member and `nil` to remove it. The table maintains the count
for `#`, and each iteration with `pairs` returns a member and `true`.

```nupp
local members = table.createset("red", "red")
members.blue = true
members.red = nil
assert(#members == 1 and members.blue)

for color, present in pairs(members) do
    assert(color == "blue" and present)
end
```

Call functions in `table` with the set as an argument. A field access such
as `members.add` checks for a member named `"add"`.

```nupp:refused
local members = table.createset("add")
members:add("blue") -- NUPP2005
```

The checker accepts only `true` and `nil` for writes through a
`table.Set<T>` reference. If an unchecked alias stores another value, the
runtime converts the set to an ordinary table.

```nupp:refused
local members = table.createset("red")
members.red = false -- NUPP2001
```

## Set operators

Use the same element type on both sides of a set operator. Each default
operation that produces a set returns a counted table, including when
the operands use different implementations.

| Expression | Result |
| --- | --- |
| `a \| b` | Union |
| `a & b` | Intersection |
| `a - b` | Difference |
| `a ~ b` | Symmetric difference |
| `a <= b`, `a < b` | Subset or proper subset, respectively |
| `a >= b`, `a > b` | Superset or proper superset, respectively |
| `a == b`, `a ~= b` | Membership equality or inequality, respectively |

```nupp:refused
local colors = table.createset("red")
local numbers = table.createset(1)
local combined: table.Set<string> = colors | numbers -- NUPP2003
return combined
```

`tostring` displays a counted set as `Set{...}` in iteration order, with
quoted strings and `<object>` for object keys.

```nupp
local members = table.createset("red", "blue")
assert(tostring(members) == "Set{\"red\", \"blue\"}")
```

## In-place updates

`table.setunion`, `table.setintersect`, and `table.setsubtract` modify and
return their first argument, a `table.Set<T>`. The second argument can be
any `Set<T>`. Every alias of the destination sees the update.

```nupp
local members = table.createset("red")
local alias = members
table.setunion(members, table.createset("blue"))
assert(#alias == 2 and alias.blue)
```

Use `table.freeze` to make a set read-only. In-place updates of a frozen
destination raise a runtime error.

## Equality and table keys

Set equality compares membership. Table keys use object identity even
when two sets compare equal. Use `rawequal` to test whether two references
point to the same set.

```nupp
local left = table.createset("red")
local right = table.createset("red")
assert(left == right and not rawequal(left, right))

local labels: {[table]: string} = {}
labels[left] = "first"
labels[right] = "second"
assert(labels[left] == "first" and labels[right] == "second")
```

## Implementing the Set contract

A record declares `is Set<T>` and implements the inherited
[metamethod contracts](../metamethods.md#contract-inheritance-and-bounds).
`__contains` serves `table.contains`, `__len` returns the number of
members, and `__pairs` returns an iterator, its state, and its initial key.
The iterator returns each member with exactly `true` and ends with `nil`.

```nupp
local record Prefix is Set<integer>
    limit: integer
end

function Prefix:__contains(value: integer): boolean
    return value >= 1 and value <= self.limit
end

function Prefix:__len(): integer
    return self.limit > 0 and self.limit or 0
end

local function nextmember(state: any, previous: any): ((integer, true) | (nil))
    local prefix = state as Prefix
    local index = (previous or 0) as integer
    if index < prefix.limit then
        return index + 1, true
    end

    return nil
end

function Prefix:__pairs(): (function(any, any): ((integer, true) | (nil)), Prefix, nil)
    return nextmember, self, nil
end

local prefix = Prefix(limit = 3)
local common = prefix & table.createset(2, 4)
assert(#prefix == 3 and #common == 1 and table.contains(common, 2))
```

Record fields and membership are independent. A set over strings can have
a field named `count` while using `table.contains(set, "count")` to test
for a member of that name. The element passed to `table.contains` must
fit the set's element type.

```nupp:refused
local colors = table.createset("red")
local found: boolean = table.contains(colors, 1) -- NUPP2006
return found
```

The element type carries through the inherited contract. An incompatible
metamethod declaration is refused.

```nupp:refused
local record Prefix is Set<integer>
    metamethod __contains: function(self, element: string): boolean -- NUPP2118
end
```

## Overriding default operators

The default operators use the three primitives. To specialize an
operation, declare its metamethod on the record and install a matching
method. Add `__band` to `Prefix` to intersect two prefixes by comparing
their bounds.

```nupp:fragment
local record Prefix is Set<integer>
    limit: integer
    metamethod __band: function(self, right: Prefix): Prefix
end
```

```nupp:fragment
function Prefix:__band(right: Prefix): Prefix
    return Prefix(limit = math.min(self.limit, right.limit))
end

local overlap: Prefix = Prefix(limit = 3) & Prefix(limit = 5)
assert(overlap.limit == 3)
```

With two operands of the same implementation, the operator uses its
override and returns the declared result. Operations between
implementations use the default.
