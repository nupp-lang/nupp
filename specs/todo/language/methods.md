---
category: Language
---

# Methods outside the block

Every function that belongs to a type is written outside the type's block,
with the type in its name. The block says what the type holds. Searching for
`function File.close` finds the one place it is defined, and reading that
line says which type it belongs to.

```nupp
export interface Reader
    read: function(exclusive self, count: integer): string?
    close: function(takes self): nil
    readAll: function(exclusive self): string
end

@default
function Reader.readAll(exclusive self): string
    local parts: {string} = {}
    while const part = self:read(4096) do
        parts[#parts + 1] = part
    end
    return table.concat(parts)
end

export record File is Reader
    handle: integer
end

function File.read(exclusive self, count: integer): string?
    return readFrom(self.handle, count)
end

function File.close(takes self): nil
    closeHandle(self.handle)
end
```

## Requirements

- R1. A function body inside a record, struct or interface block is always
  refused, with a fix that moves it out. This has no exceptions.
- R2. A type's function is written `function Type.name(...)`, in the same
  file and scope as the type. Other declarations, such as helper functions,
  may come between them. `function Type:name(...)` is refused with a fix.
- R3. A function whose first parameter is `self` is a method, and any other
  is static. `self`, the type's parameters and the names declared in its
  block come from the type, and aren't declared again.
- R4. A record's or struct's block doesn't repeat the signature of a
  function written outside it.
- R5. An interface's block lists the signature of every function it has. A
  default body is written outside and marked `@default`. Its name and
  signature must match one the block lists.
- R6. A listed method with no default is required. A record or struct that
  names the interface with `is` and lacks one is refused, and the error
  names each missing method.
- R7. Constructors, protocol methods such as `__add`, overloads, nested
  types and types declared inside a function all follow the same rules.
- R8. A tool rewrites a whole repository, and reports each function it can't
  move with its reason.
- R9. Moving a method changes neither what a program does nor the code its
  callers compile to.

## Design

### One form

| Today | Rewritten |
| --- | --- |
| `function close(takes self)` in the block | `function File.close(takes self)` |
| `function File:next()` | `function File.next(self)` |
| `function File.next(self: File)` | `function File.next(self)` |
| `function Pool.get<T>(self: Pool<T>): T` | `function Pool.get(self): T` |
| `function make(n: integer)` in the block | `function File.make(n: integer)` |

`self` never has a written type. Its mode stays: `takes self`,
`exclusive self`, `borrows self`. Inside the function, the type's parameters
and nested types mean what they mean in its block. A function may add
parameters of its own, as in `function Pool.map<U>(self, ...)`, and is
refused if one repeats a parameter of the type.

A function has the visibility of its type, so it takes no `export` or
`local`. Annotations such as `@nosuspend` and `@inline` go above it, as on
any function. A function whose name starts with `_` is private to its folder,
as a field is. A helper no type needs is a
`local function`.

A type may be written with its owner, as `function shapes.Point.area(self)`
is. The part before the last dot must name a type declared in the same
scope. When it names a plain table, the declaration is an ordinary function
on that table, and this spec doesn't change it. A type from another module
can't be given a function.

### Order

The checker reads every signature in a scope before it checks a body. So
methods can call each other in any order, a constructor's result can name
`File.close`, and `is` is checked against all of a type's functions.

At run time a function is added to its type where it is written, as any
statement runs. A body can therefore use the local functions above it. A
statement that calls a method above its definition is refused when the
checker can see it. Otherwise it fails at run time, naming the method.

A type copies its interface's defaults when it is declared. A default
written below a type that uses it also has to reach that type, so its
statement adds it to every type above it in the file that lacks an override.

### Interfaces

The block of an interface shows everything it offers, so nothing has to be
gathered from the rest of the file. The signature of a default is written
twice on purpose. The two must agree in parameter names, types and modes,
in results and in effects. The doc comment stays with the signature in the
block.

| Written | Result |
| --- | --- |
| Listed, no `@default` body | Required |
| Listed, with a `@default` body | Optional to implement |
| A body on an interface without `@default` | Refused |
| `@default` on a name the block doesn't list | Refused, naming the nearest one |
| `@default` with a different signature | Refused, showing both |
| `@default` on a record or struct | Refused |

A static function works the same way. The block lists
`create: function(options: Options?): Client`, and the body is
`@default function Client.create(options: Options?): Client`.

`@override` keeps its meaning: it goes on the function that replaces an
inherited default. A child interface that replaces its parent's default
lists the signature in its own block and marks the body with both.
`@default` says this interface supplies a body, and `@override` says one was
inherited. Each still catches its own mistake, so neither implies the other.
A child that supplies a body for a method its parent only required uses
`@default` alone.

The documentation, `nupp lsp` and `nupp grep Reader` mark which methods have
a default.

### Missing methods

Today `is` is trusted: a record that names an interface and lacks its method
passes the checker, on the promise that something installs it later. R6 ends
that for methods. A record that has a method installed at run time declares
it as a field, `update: function(self): nil`, which already means that it is
assigned later. A method that a `@derive` adds counts as present. A missing
field is still trusted.

### Constructors

A constructor is a function named `constructor`:

```nupp
function File.constructor(self, path: string): affine(File, File.close)
    self.handle = openHandle(path)
end
```

It is called as `File("a.txt")`, never by name. Nothing else about it
changes: defaults are filled in first, every required field has to be set,
and several constructors are overloads. A field or an ordinary function
named `constructor` is refused.

### Protocol methods, overloads and nested types

A protocol method is an ordinary method with a reserved name:
`function Vec2.__add(self, other: Vec2): Vec2`. The `metamethod` signature
declaration has no body and leaves with
[metatables](retire-metatables.md).

Repeating a name with other parameters makes an overload, as it does in the
block today. The set is complete when its last body has been added.
Repeating the same parameters is refused. An interface lists each signature,
and each `@default` body matches one of them by its parameters.

A nested type's functions follow the outermost block and name the whole
path: `function Outer.Inner.get(self)`. A type declared inside a function
has its methods in that same function.

A `cdef struct` block holds only fields already. Its functions are written
outside like any struct's, as `function Pair.sum(self)`.

A `@derive` adds methods without source, so R1 doesn't reach it. A function
that repeats a derived name is refused, as today.

### What today's compiler accepts

Small programs on the seed.12 sources show what has to change:

| Form | Today |
| --- | --- |
| `function File.of(n: integer)`, static | Works |
| `function File:next()` on a record, a struct, a `cdef struct` or a type in a function | Works |
| `function Vec2:__add(other: Vec2)` | Works |
| `function File.next(self)` | Compiles, but isn't a method unless the block declares it, and `self` has no type |
| `function Pool.get(self): T` | `T` is unknown |
| `function Greeter:greet()` on an interface | Passes the checker, then fails to compile |
| `@override` on an outside method | Passes the checker, then fails to compile |
| `function Outer.Inner:get()` | Isn't a method |
| A second `function O.of` with other parameters | Refused |
| A constructor outside the block | No form for it |
| `read: function(exclusive self, count: integer)` in a block | Doesn't parse: a mode needs `self: Type` |

A call to a method compiles to the same IR whether the method is
written inside or outside, in a small program. R9 holds the rest of `src` to
that.

### Migration

The tool puts each body directly after the outermost block it came from, in
its old order, with its doc comment and annotations. Nothing runs between a
type and the functions after it, so the program does what it did. For an
interface it leaves the signature and doc comment in the block.

A line scan finds this much to move:

| Where | Record methods | Interface defaults | Struct methods | Constructors |
| --- | --- | --- | --- | --- |
| `src` | 1,500 | 96 | 1 | 16 |
| `tests` | 350 | 24 | 5 | 89 |

The docs have about 74 more in their examples. `src` also has 492 functions
already outside that belong to a type in the same file. Of those, 97 use
`:`, and 66 repeat a signature in the block that has to go.

Nearly all of it needs the new compiler: `function File.next(self)` isn't a
method in today's. So the compiler accepts the new form beside the old one,
that compiler becomes the pinned seed, and the tool then runs over the
repository in one pull request. The old form is refused in that same pull
request. Seed 12 doesn't change.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_methods_form["methods-form Accept functions outside the block"]
    methods_owner["methods-owner Take self and type parameters from the type (R2, R3, R7)"]
    methods_constructors["methods-constructors Write constructors and overloads outside (R7)"]
    methods_defaults["methods-defaults Mark interface defaults (R5, R7)"]
    methods_tool["methods-tool Move functions out of blocks (R8, R9)"]
  end
  subgraph phase_methods_seed["methods-seed Make a seed that accepts them"]
    methods_seed_release["methods-seed-release Publish a seed with the new form"]
    methods_pin_move["methods-pin-move Pin that seed"]
  end
  subgraph phase_methods_only["methods-only Refuse bodies in blocks"]
    methods_move["methods-move Move the repository (R9)"]
    methods_refused["methods-refused Refuse the old forms (R1, R2, R4)"]
    methods_required["methods-required Refuse a missing method (R6)"]
  end
  methods_owner --> methods_constructors
  methods_constructors --> methods_defaults
  methods_defaults --> methods_tool
  methods_tool --> methods_seed_release
  methods_seed_release --> methods_pin_move
  methods_pin_move --> methods_move
  methods_move --> methods_refused
  methods_refused --> methods_required
```
<!-- /task-graph -->

### Left after the flip

- **A typed receiver with no listed signature.** `function Outer.peek(self: const Outer)`
  written after the block is the type's method only when the block lists
  `peek: function(self: const Outer): integer`; with a bare `self` it always is. Without
  the listed line it is a plain function, and `o:peek()` reports "no field" with nothing
  that names the fix. The call's diagnostic should say "list `peek`'s signature in the
  block of `Outer`".

## Tasks

- [x] `methods-form` Accept functions outside the block (**PHASE**)
  - [x] `methods-owner` Take self and type parameters from the type (R2, R3, R7)
    - Door: one-way: `function Type.name(self)` declares a method in packages outside this repository.
    - Methods, static functions and protocol methods on records, structs,
      `cdef struct`s, generic types, nested types and types inside a function check and run
      in in-process tests, with every mode of `self`.
    - Methods that call each other in either order keep their real types.
    - A repeated type parameter, a type from another module and a type in
      another scope are each refused.
  - [x] `methods-constructors` Write constructors and overloads outside (R7)
    - A constructor with a cleanup result, two constructor overloads and
      three method overloads check and run in in-process tests, and
      `File.constructor(...)` as a call is refused.
  - [x] `methods-defaults` Mark interface defaults (R5, R7)
    - Door: one-way: `@default` is a public annotation.
    - Each row of the interface table has an in-process test, for a method,
      a static function and an overload.
    - A default reaches a type declared above it, one declared below it and
      one in another module, and a child interface replaces its parent's
      default with `@default` and `@override`.
    - A block accepts `function(exclusive self, count: integer)`.
  - [x] `methods-tool` Move functions out of blocks (R8, R9)
    - The tool rewrites each row of the design's first table, constructors,
      defaults, overloads and nested types, with comments and annotations,
      in in-process tests. Running it on its own output changes nothing.
    - A function it can't move is reported with its reason.
- [ ] `methods-seed` Make a seed that accepts them (**PHASE**)
  - [ ] `methods-seed-release` Publish a seed with the new form (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, built from a `main` that has `methods-tool`.
  - [ ] `methods-pin-move` Pin that seed
    - `scripts/toolchain.pins` names the seed, and
      `nupp fixpoint --runtime core` passes from it.
- [ ] `methods-only` Refuse bodies in blocks (**PHASE**)
  - [ ] `methods-move` Move the repository (R9)
    - The tool finds nothing to move in `src`, `tests`, `bench` and the
      docs' examples, and the PR body gives the number it moved.
    - Every suite and `nupp fixpoint --runtime core` pass, and the call
      sites of moved methods in the `bench` programs compile to the same
      IR.
  - [ ] `methods-refused` Refuse the old forms (R1, R2, R4)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A body in a record, struct or interface block, a constructor in a
      block, `function File:next()`, a written type on `self` and a
      repeated signature are each refused with a fix, in in-process tests.
    - The language reference, the grammar and `explain` show only the new
      form.
  - [ ] `methods-required` Refuse a missing method (R6)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - A record that lacks two required methods gets one error naming both.
      One that declares the method as a field, and one that derives it, are
      accepted.
