---
order: 90
---

# Modules

Every `.nupp` file is a module named by its path. `export` makes a
declaration available to callers.

```nupp
--[[
Shapes provide points in two dimensions.
]]

local type Coordinate = number

export record Point
    x: Coordinate
    y: Coordinate
end

export const originname: string = "origin"

export function origin(): Point
    return Point(x = 0, y = 0)
end
```

Module documentation is the comment that opens the file. See
[documentation.md](../tooling/documentation.md#doc-comments) for comment forms.

The file has its own private lexical scope. It does not create a global `geom`,
share locals with another file, or need a companion declaration file. The
compiler creates and returns a stable export table, so a file that exports its
declarations ends without a `return`.

## Canonical names

A module's name is its path below the file's configured include root:
`geom/shapes.nupp` there is `geom.shapes`. A final `/init` is erased. The
path is the only place the name is written: a `module` line is refused, with a
fix that deletes it. A file outside every include root, such as a
script, can export too, but has no name to import it by. See
[build.md](../projects/build.md) for where a project's include roots are
configured.

Only that canonical name may be used by static imports. This prevents one file
from being initialized twice under different `package.loaded` keys. Keep the interface
with the [source that provides it](file-types.md#migrating-a-declaration-file).

One name belongs to one file. When two files derive the same name -- the same
path under two include roots, or `util.nupp` beside `util/init.nupp` -- neither
takes precedence: each of them reports `NUPP1002` naming the other.

Module segments use luacase: lowercase words run together, such as
`geom.shapes` and `app.imagecodec`.

## Exports and privacy

Declarations are private unless marked `export`:

```nupp
local function clamp(value: integer): integer
    return math.max(0, value)
end

export type Count = uint32

export interface Reader
    read: function(self: Reader): Count
end

export function normalize(value: integer): integer
    return clamp(value)
end
```

Functions, [records](types/records-and-structs.md),
[interfaces](types/interfaces.md), structs, type aliases, and constants
can be exported. An exported alias or interface exists only for checking.
Records and structs also export their runtime constructor value. Exported
functions must write their parameter and result types so a dependent never
learns a public contract by inspecting its body.

Use `export` for a module's public surface and `local` or `const` for private
names. Exporting a nominal does not change the visibility of members inside that
declaration.

### Publishing an internal declaration

`export` followed by a module path and braces publishes declarations another
module of the package holds, under the names they have there:

```nupp:fragment
export geom.internal.vectors.{Vec2, Vec3}
```

In `geom/init.nupp`, this makes `geom.Vec2` and `geom.Vec3` public. It publishes
functions, constants and types alike, and a record or struct with its
constructor. It doesn't bind the names in the file: a file that also uses `Vec2`
imports it.

A declaration has one public name. Giving one a second reports `NUPP2168`, an
error in edition 2 and a warning in edition 1:

- `export const install = gpu.install`, also when it goes through a local.
- `export type Buf = gpu.Buffer`. `export type IntPool = Pool<integer>` fixes an
  argument, so it is a type of its own.
- `export const gpu = require("foo.gpu")`. A module already has its own name.
- The export form with a module that is public already, or in two public modules
  for the same declaration.

A function with its own body is a new declaration, and so is a constant that
copies a number, a string or a boolean. Modules that are internal can name
things as they like.

## Internal modules

A leading `@!internal` restricts checked imports to the package namespace that
owns the module. The owner is its first canonical segment: `paint` owns
`paint.render`, `paint.internal.cache`, and `paint.tools.builder`. Another
namespace, such as `app`, cannot statically require their internal modules or
name their values or types through qualified paths (`NUPP2144`).

The standard library is one package with several public roots. Modules such as
`serde`, `bytes`, `io`, and `table` share private implementations under `nupp`;
application modules cannot import those implementations.

An `internal` segment and an underscored module basename also mark a module
internal. On `init.nupp`, `@!internal` applies to the namespace and every
module below it. Public modules can use and wrap their own internal modules;
the implementation types of a public return value do not make the public
import illegal.

This is a checked API boundary. A dynamic or shadowed `require` remains
unchecked; it is not an access-control sandbox.

A module with children lives in `name/init.nupp`. Keeping `name.nupp` beside
`name/child.nupp` is rejected during project registration. A leaf module stays
in a single named file until it acquires children.

## Imports

`import` names what a file depends on. It stands above every other statement of
the file.

```nupp:fragment
import geom.shapes
import geom.shapes.{Point}

export function makepoint(): Point
    return shapes.origin()
end
```

`import geom.shapes` binds the module to the last part of its path, `shapes`.
`import geom.shapes.{Point}` binds the types in the braces under their own names.
One type still takes braces, so a path without them always names a module. An
imported record or struct also constructs: `Point(x = 1, y = 2)`.

Only types go in the braces. A function or a constant is read through its
module, as `shapes.origin()` is, so a search for `shapes.origin` finds every use.
Listing one reports `NUPP2165`.

An import never renames what it binds. When two imports would bind one name,
the second reports `NUPP2166` and says which parent to import instead:

```nupp:fragment
import io.files
import app

files.read(path)
app.files.load(path)
```

A path that goes on from an imported name reaches the modules below it, as
`app.files` does here. `import app` works when `app` has no file of its own and
only holds other modules. Nothing is loaded for it then.

A file that uses an imported type only in annotations doesn't load the module
for it. An import below another statement reports `NUPP2164`, with a fix that
moves it, and one that names no module reports `NUPP2167`.

### Importing with `require`

`require` with a literal name is the older form of the same dependency:

```nupp:fragment
const shapes = require("geom.shapes")
```

A literal call through the unshadowed builtin is a static dependency and is
checked against the declared interface. A dynamic name is a boundary nothing
declared: what comes back is `unknown`, to be narrowed or cast before it is
used. A locally shadowed `require` is an ordinary call of a function declared
to return `any`.

### Naming a member from another file

A project file does not put its basename into every other file's scope. In a
project with a module `lib.mathutil`, this is reported:

```nupp:fragment
local answer: number = mathutil.double(21)
```

Bind the module first, and the diagnostic names the exact `require` call that
makes the program valid:

```nupp:fragment
local mathutil = require("lib.mathutil")
local answer: number = mathutil.double(21)
```

### Brace selection

Brace selection imports several values without repetitive field reads:

```nupp:fragment
const {origin, originname as label} = require("geom.shapes")
```

`as` changes the local binding name. The syntax is the same generic shallow
selection accepted by `local` and `const` for records and structural tables; it
is not a module-only destructuring form.

Binding patterns are shallow, and they are not allowed in function parameter
declarations. Braces at a call site instead pluck named parameters from an
existing value:

```nupp:fragment
draw({x, y} = point, color = "blue")
```

See [calls.md](named-arguments.md) for the argument forms that brace stands for.

### Type-only selection

An erased type selection is available for declared modules:

```nupp:fragment
const {
    type Point as ShapePoint,
    origin as makeorigin,
} = require("geom.shapes")
```

A statement containing only `type` selections emits no runtime `require`.
Selecting a record without `type` binds its runtime declaration value. Select
its type separately with `type` when both are needed; the two bindings may use
the same name. An erased alias must be selected with `type`.

## Qualified module paths

Qualified paths are valid source syntax with the resolution rules below. The
[`inline-module-path`](../../reference/lints.md#inline-module-path) lint asks for
an import instead of a path to a project module, and its fix writes the import.

A registered package root lets an unshadowed dotted path name a declared module
directly:

```nupp
export function view(borrows text: string): bytes.span.Span<uint8> borrows (text)
    return bytes.span.fromstring(text)
end
```

The compiler resolves the longest registered module prefix. The remaining
segments must be exported members; a miss is diagnosed rather than falling back
to `any`. The facility is generic, so dependency roots such as
`tecs.world.query.each(...)` work the same way as `bytes.span`. See
[](bytes.span) for the module the example names.

A lexical binding wins:

```nupp:fragment
local tecs = stub()
tecs.world.query -- ordinary field access on the test double
```

Language intrinsics such as `own.pin`, `own.borrow`, `types.sizeof`, and
`types` keep their compiler meaning and are reserved against module or
export collisions.

A qualified reference to a module value creates a direct import. Repeated
references in the same file share that import. The selected module loads
when the importing module initializes. A type-only reference requires no
runtime import.

## Grouped checking and cycles

The compiler checks mutually dependent modules as a group. Each file
keeps its own lexical scope, cache and module identity.

Before checking bodies, the group publishes written exported type and function
signatures. Mutually referring exported types and functions therefore keep their
real types instead of degrading to `any`:

::: code-group

```nupp:fragment [a.nupp]
const b = require("b")

export function froma(value: integer): integer
    return b.fromb(value)
end
```

```nupp:fragment [b.nupp]
const a = require("a")

export function fromb(value: integer): integer
    return value + 1
end

export function througha(value: integer): integer
    return a.froma(value)
end
```

:::

Runtime initialization is still eager. Each module publishes its stable export
table and hoisted function closures before loading dependencies. That makes the
cycle above safe: neither function is called until both modules finish loading.

Top-level code can copy a function that a module in its own cycle declares with
`export function`, because that function is published before anything loads:

```nupp:fragment
import b

const area = b.area                  -- accepted: `area` is a function statement in `b`
```

Anything else it reads there, and any call it makes, is refused, because that
module may not have initialized yet. It reports `NUPP2169`:

```nupp:fragment
import b

export const scale = b.base * 2      -- refused: `b` imports this module too
```

Compute the value inside a function, or move `base` to a module outside the
cycle. A constant that names a function, `export const area = compute`, is a
value like `base`: export the function statement itself to copy it. An import
of types alone loads nothing, so it never closes a cycle. A module bound with
`require` isn't checked this way, and such a read fails when the program runs.

A copy holds the function before its module has started. If something calls
through the copy that early, which top-level code outside the two files can
arrange, the call raises an error that names both:

```text
b.area was called before b finished starting: they import each other, and top-level code ran first
```

An initialization failure clears the partial `package.loaded` entry and rethrows
the original error rather than leaving a half-loaded module cached.

## Incremental checking

The project index first extracts parser-only headers: canonical name, raw
exports, written signatures, locations, and dependencies. The checker then
elaborates those headers into typed interfaces. Recursive requests inside an
active group see the already-published interface rather than an `any`
placeholder.

Changing a private function body rechecks that module without changing its
public interface. Changing an exported signature invalidates dependents. Each
module remains its own cache and build output even when several interfaces are
checked together.

## Migrating a table-shaped module

A module can build a table and return it directly.

```nupp
local shapes = {}

record shapes.Point
    x: number
    y: number
end

function shapes.origin(): shapes.Point
    return shapes.Point(x = 0, y = 0)
end

return shapes
```

A file that exports nothing does not gain cycle
behavior or qualified namespace access. Qualified paths resolve only files that
do, so an arbitrary table is never read as a package tree.

The value is evaluated once and becomes the module value itself, preserving
table identity, mutable fields, and callable metatables. It adds no loader,
proxy, field copy, or wrapper to exported calls, and preserves initialization order. Avoid reading the value
from a module that is still initializing.

The two forms do not mix for anything that carries a runtime value. A module
either exports its declarations, and the compiler builds the table, or it names
its value, and that value is the module; an `export record`, `export function`
or `export const` beside a returned value has no table of the compiler's to land on,
and reports `NUPP2143`. Write it as a member of the value instead, the way
`record shapes.Point` does above. An `export interface` or `export type` is
erased and stays legal beside one, because it contributes a type and no value.

Prefer individual `export` declarations in new code. Their compiler-created
stable table and written interfaces participate fully in grouped cycle checking,
which the migration form does not.

## Tooling

Formatting, semantic highlighting, definitions, rename, and completion
understand `export`, brace selection, and qualified paths. Completion
on a registered namespace lists child modules and exports. Definition on an
export reaches its declaration, and an exact module segment reaches the module
declaration.
