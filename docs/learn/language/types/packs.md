---
order: 340
---

# Type packs

A type pack describes a sequence of values. Function parameters and
results, expanded call arguments, assignments, returns, varargs, and coroutine
transfers all use one representation for it.

```nupp
local function apply<A..., R...>(callback: function(A...): R..., ...: A...): R...
    return callback(...)
end

local function pair(): (number, string)
    return 1, "one"
end

local n, s = apply(pair)
print(n, s)
```

A tuple type such as `{number, string}` is still a table, and something holds
it. `(number, string)` is two values in a row, and nothing does.

## Syntax

A pack is written in the position that accepts a sequence, and it takes one of
these forms:

| Pack | Meaning |
| --- | --- |
| `()` | no values |
| `(number, string)` | two fixed values |
| `(boolean, R...)` | a fixed head and a generic tail |
| `...number` | zero or more numbers |
| `A...` | a heterogeneous generic pack |
| `unpackof T` | the slots of a computed tuple or array |

Pack binders follow ordinary type binders, and they are available on functions,
function types, and aliases:

```nupp
local type Adapter<A..., R...> = function(A...): R...
local type Pair = Adapter<(number, string), (boolean, integer)>
```

A pack is not a value type. Writing one as a field or a local annotation is
reported. See [generics.md](generics.md) for how a binder is bound at a call
site.

## Value-list adjustment

Every non-final expression in a list contributes one value. A final call or
`...` contributes its complete pack, and parentheses force it back to one:

```nupp:fragment
local n, s = pair() -- number, string
local first = (pair()) -- number
local a, b = pair(), true -- number, boolean
```

Missing assignment slots receive `nil`, and surplus slots are truncated. Calls
apply the same rules before generic inference and argument checking, so
expanding a two-result call into a one-parameter function is still reported:

```nupp:fragment
local function one(value: number): nil
end

one(pair()) -- NUPP2007: the second result has nowhere to land
```

## Correlated alternatives

A union of parenthesized packs selects a complete sequence, not an independent
union per column:

```nupp
local protected: function<A..., R...>(
    callback: function(A...): R...,
    A...
): ((true, R...) | (false, any))
```

Destructuring assigns a shared correlation to the bindings. Testing any result
whose type differs between the arms, for truthiness or literal equality,
narrows every sibling to the same arm. Copying the discriminator keeps the correlation, and assigning to a
correlated binding invalidates that binding's link. See
[narrowing.md](narrowing.md#narrowing-tests) for the tests that select an arm.

### A trailing error

A result list whose last type is `E?`, where `E` is an
[`Error`](interfaces.md#field-defaults), is a correlated union without being
written as one. `T, E?` means `(T, nil) | (nil, E)`, and with several values
each arm is complete: `string, integer, ParseError?` is
`(string, integer, nil) | (nil, nil, ParseError)`.

```nupp
local record ParseError is Error
    at: integer
end

local function parse(text: string): integer, ParseError?
    if text == "" then
        return nil, ParseError(at = 0)
    end

    return #text
end

local size, err = parse("abc")
if err then
    print(err.at)
else
    print(size * 2)
end
```

Test the error, since that works for every success type: a `false` or a `nil`
that a function returns on purpose is a success, and only the error slot tells
it from a failure. A result list where a value and an error can both be
present writes its pack union out. `T?, string?` is two independent results,
because a string is no `Error`.

## Pack compatibility

Fixed heads compare in order. Homogeneous tails check every remaining fixed
slot and compatible tails. Generic unification binds one binder to one complete
actual sequence, including a zero-length one:

```nupp
local function run<A...>(callback: function(A...): nil, ...: A...): nil
    return callback(...)
end

run(function(): nil end) -- A... binds to the empty pack
run(function(flag: boolean): nil end, true) -- and to (boolean) here
```

Result packs are covariant and function parameter packs are checked
contravariantly. A complete pack union fits a target only when every arm of it
fits.

Incompatible heads, tails, alternatives, `select` indices, and coroutine
transfers are reported against the pack, and misplaced binders and packs used
outside a sequence position are reported against where they were written.

## Protected calls, selection, and unpacking

The functions that take a value list apart keep the pack rather than
flattening it to `any`.

### Protected calls

`pcall` and `xpcall` preserve a callback's heterogeneous result pack. Their
success and failure sequences stay correlated, so testing `ok` reveals the
success values or the error value:

```nupp
local function parse(text: string): (integer, string)
    return #text, text
end

local ok, count, echoed = pcall(parse, "ready")
if ok then
    print(count + 1) -- count is integer and echoed is string here
end
```

The arguments a protected call forwards keep their contracts. A pack binder
such as `pcall`'s `A...` takes the mode of each argument that bound it, so a
callee reached through `pcall` is held to declaring what it is handed: an
exclusive view arrives as `exclusive`, a borrow as `borrows`, and a callee that
declares a plain parameter for either is refused where it is passed.

```nupp
local record World
    frame: integer
end

local function step(exclusive world: World, delta: integer): nil
    world.frame = world.frame + delta
end

local function advance(exclusive world: World): nil
    local ok, failure = pcall(step, world, 1) -- `world` reaches `step` exclusively
    if not ok then
        error(failure, 0)
    end
end
```

### `select`

`select("#", ...)` returns an integer. A constant positive or negative index
returns the exact suffix, and an invalid constant index is reported. A
dynamic index retains a homogeneous union of the possible elements:

```nupp:fragment
local count = select("#", pair()) -- integer
local second: string = select(2, pair()) -- the exact suffix, (string)
```

### `unpack` and `unpackof`

`unpack` returns exact slots for a tuple table and a homogeneous tail for an
array, with constant bounds producing an exact slice. `unpackof` is its type
counterpart: it appends a computed tuple or array in the final position of a
tuple construction:

```nupp
local point: {number, number} = {1, 2}
local x: number, y: number = unpack(point)

local type Prepend<Value, Values> = {Value, unpackof Values}
```

Algorithms that inspect or transform a complete pack use a `@comptime function`
with `typepack` parameters and the `types` pack API. See
[type-level-computation.md](comptime-types.md#closed-and-generic-calls)
for how such a call closes once inference supplies its arguments.

## Generic iteration

A generic iterator's computed result tail is expanded before its loop bindings
are checked. A library may therefore derive any finite number of yielded values
from a pack argument without publishing fixed-width overloads:

```nupp
local record Cell<T>
    value: T
end

@comptime
local function Values(Cells: typepack): typepack
    const cells = types.elements(Cells)
    const values = {}
    for index = 1, #cells do
        values[index] = types.arguments(cells[index])[1]
    end
    return types.pack(values)
end

local record Iterator<Cells...>
    next: function(): (integer, unpackof Values(Cells...))
end

local iterator: Iterator<(Cell<string>, Cell<number>)> = nil as any
for index, text, number in iterator.next do
    print(index, text, number)
end
```

A computed result mode of `borrowed` makes its binding a shared borrow of the
iterator triple for one execution of the body. `exclusive` makes it an
exclusive borrow. Neither may escape the body; `continue`, `break`, `return`,
and errors all end the current iteration's loans. Both modes and the pack
expansion erase, so the compiled loop is the generic loop written in source.

## Coroutine protocols

A function declares what it yields and what a resumed yield receives. The
protocol clauses follow its parameters, before the result type:

```nupp
local function worker(start: number) yields(number, string) resumes(boolean): string
    local again: boolean = coroutine.yield(start, "paused")
    return tostring(again)
end
```

Function types use the same order:

```nupp
local type Worker = function(start: number) yields(number, string) resumes(boolean): string
```

Ordinary calls carry the callee's known protocol through the caller. An
unannotated wrapper infers the union of its callees' yielded packs; its resume
inputs must satisfy every suspended callee. Explicit `yields` and `resumes`
annotations check these calls as well as direct `coroutine.yield` expressions.
Calls through a protocol-erased function type cannot recover those packs; declare
the protocol on callback contracts and forward signatures that need to carry it.
Independent generic resume packs need a common declared contract; inference
reports incompatible requirements instead of dropping one.
Creating or resuming a separate coroutine does not yield its values from the
current coroutine.

`thread<F>` derives its protocol from a function type:

```nupp:fragment
local co: thread<Worker> = coroutine.create(worker)
```

Its start arguments are `F`'s parameters, its resume and yield packs come from
the protocol clauses, and its final returns are `F`'s results. Generic aliases
can carry the function type as `local type Handle<F> = thread<F>`.

The explicit form takes the same packs in the order start arguments, resume
arguments, yielded values, and final returns:

```nupp:fragment
local co: thread<(number), (boolean), (number, string), (string)> =
    coroutine.create(worker)
```

A newly created local handle checks its first transfer against the start pack
and later transfers against the resume pack. Successful resume values are the
correlated union of the yielded and final packs, and failure is `(false, any)`.
Bare `thread` remains protocol-erased. See
[suspension.md](../../runtime/concurrency/suspension.md) for the effect side of the same
boundary.

## Ownership and provenance

Every fixed slot keeps its ownership mode, and a substituted generic pack keeps
the modes of its actual slots. Generic forwarding also carries the source of a
borrowed slot, so forwarding does not let a borrow outlive its owner.

Truncation is allowed only for non-affine values. Parenthesizing a
multi-result call, ignoring a call statement, truncating an assignment or
argument list, count-only selection, or slicing a pack is reported when any
discarded slot is owned, pinned, or a still-generic potentially affine slot:

```nupp:refused
local record Resource
end

local function release(takes value: Resource): nil
end

local function acquire(): affine(Resource, release)
    return Resource()
end

acquire() -- NUPP2605: the owner has nowhere to land

local value = acquire()
release(value) -- the obligation is discharged
```

A correlated owner returned by `pcall` becomes a live obligation only in its
success arm. See [ownership.md](../../runtime/ownership/borrowing.md) for the model the modes come
from.
