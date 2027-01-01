---
order: 230
---

# Records and structs

A `record` is an object with a nominal name and named fields, and a `struct` has
a fixed reifiable C layout.

```nupp
local record Point
    x: number
    y: number
end

local struct Pixel
    x: float
    y: float
end
```

## Records

A record declaration gives the name a nominal type and a runtime shape, the
fixed set of slots every instance is built with:

```nupp
local record Point
    x: number
    y: number
end

function Point.length(self): number
    return math.sqrt(self.x * self.x + self.y * self.y)
end

local p = Point(x = 3, y = 4)
print(p:length())
```

Call the declaration to construct an instance. Named fields make the
arguments independent of declaration order. The checker also accepts
positional arguments in declaration order, but the
`positional-record-construction` lint recommends named fields.

The shape is the type's identity at run time, which is what lets `p is Point`
answer without a tag field. A plain table and another record's instance both
return `false`.

### Names hold their table

`Point` is a type and also a value: the runtime table above. Its value is the
declaration's visible `Type<Point>` witness.

```nupp:fragment
local witness: Type<Point> = Point
local p: Point = Point(x = 3, y = 4)
```

Neither stands where the other is wanted. `p` may be read for its fields and
passed where a `Point` is wanted; `Point` may not. `Point is Point` is answered without running, because a
declaration's own table is never one of the values it stamps.

Reaching a member through the table reaches the record's, so `Point.length`,
`Point.make(...)` and a nested `Point.Inner` all resolve as they always did. A
function that takes a declaration's table rather than an instance says so:

```nupp:fragment
local function register<P is Shape>(shape: Type<P>)
```

### Constructor references

A declaration can be retained and called through another binding:

```nupp
local record Point
    x: integer
end

local make = Point
local point = make(x = 3)

local function build(factory: Type<Point>): Point
    return factory(4)
end

assert(build(Point).x == 4)
```

A constructor reference retains its `Type<Point>` witness. A generic `Type<T>`
needs a known construction signature; an instance `__call` contract on `T` does
not provide one. To pass construction to an API taking a function, use a lambda
such as `|x: integer| -> Point(x = x)`. Callable declarations remain type
declarations at runtime, so they do not have a function type.

Interfaces have no generated constructors. They can declare static factories
that return an implementation, including an error result pack.

### Constructors and result policies

A constructor creates `self` before its body runs, fills that instance, and
returns it after the body succeeds:

```nupp
local record File
    path: string
end

function File.constructor(self, path: string): affine(File, File.destroy)
    self.path = path
end

function File.read(self): string
    return self.path
end

function File.destroy(takes self): nil
    os.remove(self.path)
end

local file = File("scratch.txt")
print(file:read())
```

With no result annotation, `File(...)` has the ordinary `File` type. An
explicit result states a policy introduced by successful construction. It must
be one value that erases to `File`; `affine(File, File.destroy)` is valid
because it changes the obligation, not the runtime representation. A different
record, a borrowed view, a pinned view, or a result pack is rejected.

The cleanup may be an instance method on the same record. Inline signatures are
hoisted before constructor results resolve, so `File.destroy` is the ordinary
function identity stored on the record table. The affine view remains a `File`
at run time and exposes `File`'s methods directly, with no wrapper record or
shared interface.

Constructor overload selection includes the complete result policy. Overloads
must also be distinguishable by runtime argument count, primitive type, literal,
or nominal identity. Generic arguments and callback signatures are erased and
cannot distinguish bodies. Overloads never differ by result alone; after argument selection,
the winning overload determines whether the value is ordinary, affine with a
cleanup, or transfer-only. See [affine
types](../../runtime/ownership/affine-types.md#constructors-can-introduce-the-policy) for the complete
result rule.

### Field defaults

A stored record or struct field may declare a constant construction default:

```nupp
local record Settings
    host: string = "localhost"
    port: integer = 8080
    tags: {string} = {}
end

local settings = Settings(port = 9000)
```

Omitted fields use their declarations; written arguments still win. Defaults are
explicit, and types do not acquire universal zero values. A default is a closed
scalar or table literal that fits the field type, so it is stable across module
and comptime boundaries. Each construction evaluates it freshly, so a mutable
table default is never shared.

A required record field without a default must be supplied at construction
(`NUPP2208`). A field whose type admits `nil` may be omitted. To build a record
in stages, declare fields that are initially absent as optional, or use a
constructor that fills every required field before returning. Required affine
fields follow the same rule. Every path that returns an instance must initialize
each required field, including early returns. Assigning on only one branch or in
a loop that may not run is insufficient. A deferred function's assignments do
not initialize its enclosing constructor. Paths that raise or never return do
not produce an instance and need no completed fields. A bare `return` or
`return self` returns the allocated instance and runs any enclosing cleanup;
a constructor cannot return a replacement value.

A constructor begins with the same defaults already installed, then its body
runs. The body can read, refine, or replace them, and a defaulted required field
does not need another assignment merely to satisfy constructor completeness.
Interfaces describe contracts rather than stored values and therefore cannot
declare field defaults.

### Private fields

A record member whose name starts with one underscore is private to the file
that declares the record:

```nupp
record model.Box<T>
    _value: T
end

function model.Box.get(self): T
    return self._value
end
```

Code in that file may construct the record, and read, write and call the
member. Any other file sees the type and its public operations, and the checker
refuses a use of the member by name:

```text
error: NUPP2209: `Box._value` is private to src/model.nupp (module "model")
```

A record with a private field can only be constructed in its own file, so
give it a function that builds it. Privacy holds through generic instantiation
and module summaries, and private fields are left out of reflection, derived
members and generated documentation. It is a checked-language boundary, not a
runtime sandbox against dynamic access through `any`.

The rule reads the name and nothing else:

- `_count` and `_MAX` are private. `_` alone is still the throwaway name.
- A name that starts with two underscores, such as `__tag`, is public.
- Structs and C declarations are exempt, since their field names belong to a C
  layout. Interfaces declare public contracts, so their members are public
  whatever they are called.
- Top-level names are not covered. `export` decides what a module shows.

A data format whose keys start with an underscore needs no private field. Name
the field without it and give the key in the binding's
[](serde.Options), so `id` reads and writes `_id`.

State that several files of one package share does not fit a private field.
Keep it in a record with ordinary names in an `internal` module.

### Inline methods and static functions

An inline function whose first parameter is named `self` is an instance method,
emitted on the ordinary method namespace. Without that parameter it is a static
function, called through the declaration table with `.`. Inline signatures are
hoisted before any body is checked, so methods may call each other in any order.
Bodies wait until every declaration written beside their record is filled, so a
method may read a field written below it, or build a nested record or a
table-qualified one declared after it. A later `local` declaration is still out
of an earlier method's scope.

```nupp
local record Counter
    value: number
end

function Counter.increment(self, by: number): self
    self.value = self.value + by
    return self
end
```

`self` is a type binder scoped to the declaration, so a method returning `self`
returns the concrete receiver type rather than the declaring type.

A function-typed *field* is a declaration without a body, which supports late
assignment:

```nupp
local record Task
    run: function(self: Task)
end

Task.run = function(self: Task)
    print(self)
end
```

A method with a reserved name, such as `__add`, says what an operator does to
the type's values. See [The method protocol](../metamethods.md).

### Functions outside the block

A type's function can also be written after the type's block, with the type in
its name. Searching for `function Counter.increment` then finds its definition:

```nupp
local record Counter<T>
    value: integer
    label: T
end

function Counter.constructor(self, label: T)
    self.value = 0
    self.label = label
end

function Counter.increment(self, by: integer): self
    self.value += by
    return self
end

function Counter.limit(): integer
    return 100
end

local counter = Counter("steps")
print(counter:increment(2).value, Counter.limit())
```

The function goes in the same file and scope as the type, below it. A function
whose first parameter is `self` is a method, and any other is static. `self`
keeps its mode, as in `takes self`, and never has a written type. It, the type's
parameters and its nested types mean what they mean in the block, so a function
that declares `T` again is refused. The function is as visible as its type, and
takes no `export` or `local`.

`constructor` is the function that runs when the type is called. A repeated name
with other parameters makes an overload. A nested type's function names the
whole path, `function Outer.Inner.get(self)`. A `cdef struct`'s functions are
written the same way.

A function is added to its type where it is written, as any statement runs, so
its body can use the local functions above it.

`nupp migrate --methods FILE...` moves the functions in a file's blocks out of
them. It keeps comments and annotations, and lists each function it can't move
with its reason.

### Recursive and nested declarations

Inside its own body a declaration answers to its simple name:

```nupp:fragment
local record Path
    points: {Point}
    cutfrom: Path?
end
```

A generic one answers to it applied to its own parameters, so the recursive
field is the instantiation the body is describing rather than a bare
declaration nothing has bound:

```nupp
local record Node<T>
    value: T
    next: Node?
end

local tail: Node<integer> = Node(value = 2)
local head: Node<integer> = Node(value = 1, next = tail)
```

`next: Node<T>?` says the same thing. Everywhere else the parameters are
written out, and an application that writes the wrong number of them is
refused where the generic name appears.

Records may nest other declarations, which reach through the table their owner
sits on:

```nupp
local m = {}

record m.Shapes
    record Point
        x: number
    end

    type Id = uint32
end

local p: m.Shapes.Point = m.Shapes.Point(x = 1)
```

## Structs

A struct declaration defines a C layout, so the fields are offsets into real
memory:

```nupp
local struct Vec2
    x: float
    y: float
end
```

A `float` field occupies and truncates to the width of a C `float`.

Struct construction is positional in declaration order. A struct binding is
never nil and a bare declaration is complete on its own:

```nupp:fragment
local a = Vec2(1.0, 2.0) -- positional, in field order
local b: Vec2 -- zero-initialized
```

A struct may declare a [constructor](#constructors-and-result-policies) the
way a record does. Calling its declaration then runs that constructor instead
of filling fields positionally. The instance is a zero-filled allocation of the
struct's layout, so a field default is written into it before the body runs,
and the body assigns the rest:

```nupp
local struct Scaled
    x: float
    y: float = 2.0
end

function Scaled.constructor(self, x: float)
    self.x = x * 2
end

local s = Scaled(1.5)
print(s.x, s.y) -- 3 2
```

### Struct field types

The field type has to be reifiable, meaning something with a C layout:

- the numeric primitives: `number`, `float`, `boolean`, `integer`, and the
  sized integers `int8` through `uint64`;
- another struct, by value;
- any pointer `T*`, and the nullable `T*?`;
- a fixed C array `T[N]`.

Everything GC-managed is refused: `string`, `{T}`, function
types, and even `number?`, because an optional needs a representation the C
layout does not have. `cstring` and `voidptr` are allowed in a `cdef struct` but
not in a Nupp `struct`, since a GC-managed struct gives them no anchor.

#### Fixed arrays

`T[N]` sits inline, N elements in the struct's own bytes with no indirection,
which is how a C struct carries a vector:

```nupp
local struct Vertex
    pos: float[3]
    uv: float[2]
    id: int32
end

local v = Vertex()
v.pos[0] = 1.5
v.pos[2] = 3.5
print(v.pos[0] + v.pos[2])
```

`Vertex` is 24 bytes: twelve for `pos`, eight for `uv`, four for `id`, and no
padding. The elements are zero-based, like every C array.

The element may itself be a struct, and it is stored by value:

```nupp
local struct Cell
    a: float
    b: float
end

local struct Grid
    cells: Cell[4]
    n: int32
end

local g = Grid()
g.cells[0].a = 1
g.cells[3].b = 9
```

`T[?]` is **not** a field. A variable-length array has no size, so a struct
holding one would have none either, so it is refused. Use a pointer and hold
the count yourself, which is what C does.

#### Pointing at itself

A struct may hold a pointer to its own declaration, which is how a linked
structure is written:

```nupp
local struct Node
    next: Node*?
    value: int32
end

local head = Node(nil, 1)
local tail = Node(nil, 2)
head.next = tail
@unsafe do
    print(head.next.value)
end
```

By value it cannot, since `next: Node` would have to contain a copy of itself
and so has no size. That is refused, and the repair it names is the pointer.

Storing `tail` takes its address and nothing else: the pointer does not keep
`tail` alive, so once every reference to `tail` is gone the memory it
points at may be reused. That is why the field reads back as a raw `Node*`
rather than the struct that was written, and following it is confined to
`@unsafe` (`NUPP2604`), where the author vouches that the target is still
live. Keep a reference to every node the structure links, or allocate the
nodes from an arena that outlives it.

### Value or reference

A struct is a value type in native memory, and a nested struct field is stored
by value. A struct held in a local variable refers to its runtime representation,
so passing one to a function and mutating a field is visible to the caller:

```nupp:fragment
local function move(v: Vec2)
    v.x = v.x + 1
end

local origin = Vec2(0.0, 0.0)
move(origin)
print(origin.x) -- 1
```

Copy explicitly when you want a copy.

Reading a nested struct field or an element of a `T[N]` array or `carray` does
not copy either: the read is a reference into the parent's bytes. The checker
types that read as a borrow of the parent, so it may be used in place, handed to a `borrows` parameter, or
copied into another struct's field, but it cannot be returned (`NUPP2608`) or
stored through a reference (`NUPP2603`), which is where it would outlive the
memory it points into. A parent that is only a temporary has no lifetime to
borrow from, so bind it to a local before reading into it (`NUPP2619`).

```nupp:refused
local struct Inner
    v: int32
end

local struct Outer
    inner: Inner
end

local function grab(o: Outer): Inner
    return o.inner -- NUPP2608: the reference would outlive o
end

local o = Outer(Inner(1))
local view = o.inner -- a live view of o's bytes, rooted in o
view.v = 6
print(o.inner.v) -- 6
```

## Choosing

Reach for a **record** when you want identity, dynamism, arbitrary field types,
operators defined by method, or ordinary GC. That is most application code. Reach for a
**struct** when the layout matters: interop with C, a large array of small
values, or a hot field access you want to be an offset instead of a hash lookup.

|  | `record` | `struct` |
| --- | --- | --- |
| Runtime | Object with a nominal shape | Fixed C layout |
| Field access | Slot | Offset |
| Field types | Anything | C-representable only |
| Construction | `R(x = 1)` (preferred) or `R(1)` | `S(1, 2)` |
| Binding with no initializer | Rejected | Zero-initialized |
| Memory | Garbage collected | Garbage collected |
| Array field `{T}` | Allowed | Rejected |
| Property capabilities | `@readonly` / `@writeonly` | Ordinary fields only |
| Private fields | Allowed | Rejected |
| Nested declarations | Allowed | Rejected |
| Inline methods | Yes | Yes |
| Metamethod contracts | Yes | Rejected |
| `is` test | The record's shape | The struct's type |

Both are nominal. Two records with identical fields are different types, and
neither is assignable to the other. A record is assignable to a structural shape
with the same fields, so width subtyping works in that direction only.

`types.layoutof(T)` reports how a declaration is laid out, which is what lets a codec,
a snapshot writer, or a GPU vertex-attribute descriptor be derived from the
declaration rather than maintained beside it. See
[c-interop.md](../../runtime/c-interop/index.md#read-a-structs-layout) for what it
returns.
