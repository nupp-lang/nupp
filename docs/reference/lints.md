---
order: 690
---

# Lints

A lint is advice the compiler is confident enough to give but not entitled to
force. One annotation turns any of them off for one statement:

```nupp
@allow("unused-binding")
local pending = 1
```

A type error says the program does not mean what it says it means, so it is not
configurable, not suppressible, and always stops the build. A lint says the
program means something you probably did not intend, so it has a name, a default
level, and both project-wide and per-statement overrides. Being wrong about one
costs a suppression rather than changing the compiler's correctness rules.

## Severity levels

A level sets more than whether the build stops, so the columns below vary
independently rather than following from one switch.

| Level | Reported | Build | `@allow` | Editor |
| --- | --- | --- | --- | --- |
| `off` | no | - | - | - |
| `note` | yes | continue | yes | Information (3) |
| `warning` | yes | continue | yes | Warning (2) |
| `error` | yes | fails | yes | Error (1) |

- **Whether it can be waved away.** Every lint can, at any level. A lint is a
  judgement call by definition, and a project that disagrees says so. That is
  what separates a lint at `error` from a type error, which nothing silences.
- **How loudly an editor says it.** A file being typed into is half-written, so
  a lint may be shown more quietly than it is enforced. `missing-require` is an
  error in a build and a warning in an editor.

## Lint names and codes

Every lint has a name and a stable code.

| Name | Code | Category | Default |
| --- | --- | --- | --- |
| `missing-require` | `NUPP2120` | correctness | error |
| `exhaustiveness` | `NUPP2107` | correctness | warning |
| `string-pointer` | `NUPP2501` | suspicious | warning |
| `undocumented-raise` | `NUPP2506` | suspicious | warning |
| `unused-binding` | `NUPP2507` | suspicious | warning |
| `discarded-result` | `NUPP2508` | suspicious | warning |
| `reifiable-record` | `NUPP2509` | performance | off |
| `else-if` | `NUPP2510` | style | warning |
| `erased-projection` | `NUPP2511` | suspicious | warning |
| `positional-record-construction` | `NUPP2512` | style | warning |
| `deprecated` | `NUPP2513` | suspicious | warning |
| `private-export-type` | `NUPP2516` | suspicious | warning |
| `exit-suffix-binding` | `NUPP2517` | suspicious | warning |
| `prefer-comptime` | `NUPP2518` | performance | off |
| `one-growable-arena` | `NUPP2519` | suspicious | warning |
| `inline-module-path` | `NUPP2520` | style | warning |
| `false-default` | `NUPP2521` | correctness | error |
| `snapshot-field-override` | `NUPP2522` | style | warning |
| `redundant-alias` | `NUPP2523` | style | off |
| `any-use` | `NUPP2524` | suspicious | off |

The name is what you write in configuration and suppressions; the code is what
survives renaming and what tooling keys on. Either is accepted everywhere.

`nupp lints` prints each lint's name, category, effective level and summary,
marking any the project has moved. The text table has no code column;
`nupp lints --json` carries `code`, `default` and `moved` as well. See
[cli.md](cli.md#lints) for the command's options.

## Built-in lints

The captures below are `nupp check --no-color` output.

### `missing-require`

A project module must be required before its name is in scope. This project
also contains the module `lib.mathutil`.

::: code-group
```nupp:fragment [src/missing-require.nupp]
local doubled: number = mathutil.double(21)
```

```text [nupp check output]
src/missing-require.nupp:1:25: error: NUPP2120 missing-require: "mathutil" names a project module; require("lib.mathutil") to use it
 1 | local doubled: number = mathutil.double(21)
   |                         ^~~~~~~~
```
:::

### `exhaustiveness`

A returning dispatch over a closed set must handle every remaining member.

::: code-group
```nupp [src/exhaustiveness.nupp]
local type Color = "red" | "green" | "blue"

local function name(color: Color): string
    if color == "red" then
        return "red"
    end
    return "other"
end

return name
```

```text [nupp check output]
src/exhaustiveness.nupp:4:5: warning: NUPP2107 exhaustiveness: every branch returns, so this handles "blue" | "green" | "red" and leaves "blue", "green" unhandled
 4 |     if color == "red" then return "red" end
   |     ^~
help: add branches for "blue", "green" or add an else clause
```
:::

See [narrowing.md](../learn/language/types/narrowing.md) for how a closed set is narrowed
in the first place.

### `string-pointer`

A pointer into a temporary string cannot be kept after the cast.

::: code-group
```nupp [src/string-pointer.nupp]
local pointer = ffi.cast<cstring>("hello")
```

```text [nupp check output]
src/string-pointer.nupp:1:17: warning: NUPP2501 string-pointer: a pointer taken from a Lua string is only valid for the call it is passed to
 1 | local pointer = ffi.cast<cstring>("hello")
   |                 ^~~
```
:::

See [c-interop.md](../learn/runtime/c-interop/index.md) for the lifetimes a C boundary
gives a value.

### `else-if`

An `else` whose only statement is `if` is the long form of `elseif`. The lint
also recognizes adjacent `if` statements that compare the same local name to
different literals, where the first body does not assign that name.

::: code-group
```nupp:fragment [src/else-if.nupp]
if primary then
    useprimary()
else
    if fallback then
        usefallback()
    end
end
```

```text [nupp check output]
src/else-if.nupp:3:1: warning: NUPP2510 else-if: this else contains only an if; write elseif instead
 3 | else
   | ^~~~
help: replace else followed by if with elseif
```
:::

### `positional-record-construction`

A record without a declared constructor may be built either way, and both build
the same table. Naming the fields says at the call site which value lands where;
leaving it to the order says it in the declaration, so a reader has to go there,
and adding a field silently changes what an existing call means.

::: code-group
```nupp [src/positional-record-construction.nupp]
local record Point
    x: integer
    y: integer
end

local p = Point(1, 2)

return p
```

```text [nupp check output]
src/positional-record-construction.nupp:6:15: warning: NUPP2512 positional-record-construction: record Point is constructed by field order
 6 | local p = Point(1, 2)
   |               ^~~~~
help: write Point(field = value, ...) to name the fields
```
:::

A struct is exempt. It is its C layout, the ctype takes its values in that
layout's order, and naming them is an error rather than a preference. See
[records.md](../learn/language/types/records-and-structs.md#structs) for the difference.

### `undocumented-raise`

A documented function that calls `error` must say when it raises.

::: code-group
```nupp [src/undocumented-raise.nupp]
--- Reads a file.
--- @param path where to read from
local function load(path: string): string
    if path == "" then
        error("no path")
    end
    return path
end

return load
```

```text [nupp check output]
src/undocumented-raise.nupp:3:16: warning: NUPP2506 undocumented-raise: load raises, but its documentation does not say when
 3 | local function load(path: string): string
   |                ^~~~
src/undocumented-raise.nupp:4:24: note: raises here
 4 |     if path == "" then error("no path") end
   |                        ^~~~~
help: add an @raises line saying what makes it raise
```
:::

Only functions with a `---` documentation run are judged. The built-in `error`
counts but `assert` does not, nested functions own their raises, and the lint
does not propagate through calls. `nupp lsp inspect` shows a callee's documented
`@raises` at its use site.

The line it asks for is `@raises <Type> [text]`, and the type is checked: one
that names nothing where the docblock is written is `NUPP1010`, an error rather
than a lint, and not suppressible. See
[doc.md](../learn/tooling/documentation.md#raised-errors) for the tag itself.

### `unused-binding`

A `local` nothing reads is a leftover, and a `require` nothing reads is the
other half of `missing-require`. This project also contains `src/strutil.nupp`.

::: code-group
```nupp [src/unused-binding.nupp]
local strutil = require("strutil")

local function shout(text: string): string
    local prefix = "> "
    return text .. "!"
end

return shout
```

```text [nupp check output]
src/unused-binding.nupp:1:7: warning: NUPP2507 unused-binding: nothing reads strutil after requiring "strutil"
 1 | local strutil = require("strutil")
   |       ^~~~~~~
help: delete the require, or call require without binding its result when loading it is intentional
src/unused-binding.nupp:4:11: warning: NUPP2507 unused-binding: nothing uses prefix
 4 |     local prefix = "> "
   |           ^~~~~~
help: delete the binding, or name it _ if it is deliberately unused
```
:::

Three kinds of binding are left alone. A parameter's presence is dictated by the
signature it implements and a loop variable's by the iterator, so neither is a
mistake its author is free to correct; a name beginning with `_` says the
binding is deliberate and the value is not wanted. An owned value nothing reads
is `NUPP2603` instead, which is the rule with something to say about it.

Writing counts as reading, because both resolve the name the same way. A binding
only ever assigned to is a separate question, asked flow-sensitively, and this
lint does not answer it. Nor does it unpick a function that only calls itself.
Both are silences rather than false reports, which is the direction to be wrong
in. An unused require binding still reports when loading the module has effects;
call `require` without a binding to keep those effects and remove only the unread
name.

### `discarded-result`

A call written as a statement is made for what it does. A callee that does
nothing but return, called for a value that is then dropped, does nothing at
all.

::: code-group
```nupp [src/discarded-result.nupp]
local function double(value: number): number
    return value * 2
end

double(21)

return double
```

```text [nupp check output]
src/discarded-result.nupp:5:1: warning: NUPP2508 discarded-result: double has no effects, so dropping its result leaves this statement doing nothing
 5 | double(21)
   | ^~~~~~
src/discarded-result.nupp:1:16: note: declared here, and does nothing but return
 1 | local function double(value: number): number
   |                ^~~~~~
help: use the result, or delete the call
```
:::

Reads and allocation are not reasons to call: reading state and dropping the
answer is the mistake being described. Writes, shape and metatable changes,
escapes, declared callees, yielding and raising all are. A function returning
nothing, including one returning only `nil`, discards nothing and is not judged.

### `erased-projection`

A projection whose head inference never worked out is checked as `any`, and the
lint reports the erasure once per call and member:

```nupp:fragment
local erased = collect(nil as any) -- warning: erased-projection
```

An answer somebody wrote as `any` is a different thing and does not report. See
[associated-types.md](../learn/language/types/associated-types.md#erased-projections)
for what a projection is and when its head settles.

### `reifiable-record`

A record whose fields would all fit in C memory is one keyword away from being a
struct, which is the largest speedup the compiler has.

::: code-group
```nupp [src/reifiable-record.nupp]
local record Vec2
    x: float
    y: float
end

return Vec2
```

```text [nupp check output]
src/reifiable-record.nupp:1:14: note: NUPP2509 reifiable-record: record Vec2 declares only fields that reify
 1 | local record Vec2
   |              ^~~~
help: declaring it `struct` puts its instances in C memory, off the collector's graph, at the cost of a fixed layout: no fields added after construction
note: an instance is cdata, not a table: a loop needs an `__iter` method, and a serializer that walks tables will refuse it unless it is converted first
```
:::

A record is a candidate only when every entry is one a struct also accepts: a
field whose type reifies, a constructor, or a method. An indexer, an array
part, a nested declaration, a property
capability, generics, and a declared supertype each end the question. The test
asks what a struct accepts rather than listing what it refuses, so a suggestion
cannot name a change that fails to compile.

The lint is off until a project asks for it:

```lua
lints = { performance = "note" }
```

#### Struct conversion costs

The judgement stays a suggestion, because the two are not interchangeable at
runtime. A struct has a fixed layout, and an instance stops being a table.

| Operation | On a record | On a struct |
| --- | --- | --- |
| `type(v)` | `"table"` | `"cdata"` |
| a loop over `v` | needs `pairs(v)` | needs an `__iter` method |
| a table-walking serializer | works | sees no keys |

A struct that has to cross a serialization boundary needs a conversion written
for it.

[`NUPP2201`](diagnostics.md) is the other half of the pair. It fires once
`struct` is written and a field cannot live in C memory, so between them a
declaration is told both what it could gain and what it may not do.

### `deprecated`

An API marked `@deprecated` remains valid, but every use points callers toward
the migration. The annotation may carry an optional reason and replacement;
the replacement becomes diagnostic help and both appear on hover.

::: code-group
```nupp [src/deprecated.nupp]
local function current(): integer return 1 end

@deprecated(reason = "kept for compatibility", replacement = "current")
local function legacy(): integer return current() end

return legacy()
```

```text [nupp check output]
src/deprecated.nupp:6:8: warning: NUPP2513 deprecated: legacy is deprecated: kept for compatibility
 6 | return legacy()
   |        ^~~~~~
help: use current instead
```
:::

See [`@deprecated`](../api.md#annotation-deprecated) for what the annotation accepts.

### `private-export-type`

A private nominal type may cross a module boundary without becoming invalid. A
caller can infer, inspect, and forward its values, but cannot write its name in
an annotation or construct one independently. The lint calls out that
unnameable part of the API in case the missing export was accidental.

::: code-group
```nupp [src/private-export-type.nupp]
local record Coordinate
    x: number
    y: number
end

export record Point
    coordinate: Coordinate
end
```

```text [nupp check output]
src/private-export-type.nupp:8:15: warning: NUPP2516 private-export-type: exported "Point" exposes private record "Coordinate" without a public type name
 8 | export record Point
   |               ^~~~~
src/private-export-type.nupp:3:14: note: private record "Coordinate" is declared here
 3 | local record Coordinate
   |              ^~~~~~~~~~
help: export Coordinate, or suppress private-export-type when the opacity is intentional
```
:::

An exported alias for the nominal also gives callers a public name and silences
the lint. Transparent aliases such as `local type Coordinate = number` carry no
nominal identity and do not report it. Private record fields stay outside the
public surface and are not traversed.

### `exit-suffix-binding`

An exit suffix supplies its operand's first result and nothing else, however
wide the operand is. A binding list that takes a second name from one therefore
always binds nil, which reads as a pair of results and is not:

::: code-group
```nupp [src/exit-suffix-binding.nupp]
function pair(): (integer?, integer?)
    return 1, 2
end

function both(): (integer?, integer?)
    local left, right = pair() or return

    return left, right
end
```

```text [nupp check output]
src/exit-suffix-binding.nupp:6:17: warning: NUPP2517 exit-suffix-binding: "right" is always nil: an exit suffix supplies only its first result
 6 |     local left, right = pair() or return
   |                 ^~~~~
help: bind the operand's results first, then test the one that decides
```
:::

Bind the operand's results and test the one that decides when both are wanted:

```nupp:fragment
function both(): (integer?, integer?)
    local left, right = pair()
    if left == nil then
        return nil, nil
    end

    return left, right
end
```

### `prefer-comptime`

A no-input function can still repeat deterministic construction and iteration every
time it is called. When the bounded comptime evaluator proves that meaningful work
reduces to a materially smaller scalar literal, this lint suggests making that choice
explicit while preserving the function's runtime API:

::: code-group
```nupp [src/prefer-comptime.nupp]
function total(): integer
    local values: {integer} = {10, 20, 30}
    local sum: integer = 0
    for index, value in ipairs(values) do
        sum += index * value
    end
    return sum
end
```

```text [nupp check output]
src/prefer-comptime.nupp:1:10: warning: NUPP2518 prefer-comptime: this no-input function does closed deterministic work every time it is called
 1 | function total(): integer
   |          ^~~~~
help: evaluate the body with `comptime do`; it reduces to `140`
```
:::

The offered fix wraps the existing body while preserving the function's API:

```nupp
function total(): integer
    return comptime do
        local values: {integer} = {10, 20, 30}
        local sum: integer = 0
        for index, value in ipairs(values) do
            sum += index * value
        end
        return sum
    end
end
```

That compiles to:

```lua
function total()
    return 140
end
```

Functions with parameters, methods, runtime captures, unsupported or nondeterministic
operations, table results, trivial literal bodies, and computations that do not become
materially smaller are not reported. The lint is off until a project enables the
performance category or the lint by name.

### `one-growable-arena`

A growable arena (`nupp.runtime.vm.arena.openGrowable`) maps another chunk
whenever it is full, so its size is bounded by what the function allocates and
not by what it asked for. One per function is a stack: it grows with the work
and closes with the scope. Two growing side by side compete for pages with no
bound on either, which is the shape that fragments a process. Open one growable
arena and fixed ones (`arena.open`) for the rest, or move the second into the
function that owns its extent. The arena module is internal to the runtime, so
only the runtime's own modules can open one; the example shows that code.

::: code-group
```nupp:fragment [src/one-growable-arena.nupp]
const arena = require("nupp.runtime.vm.arena")

local function work(): uint64
    local stack = arena.openGrowable(4096)
    local scratch = arena.openGrowable(4096)
    return arena.used(stack) + arena.used(scratch)
end

return work
```

```text [nupp check output]
src/one-growable-arena.nupp:5:21: warning: NUPP2519 one-growable-arena: this function opens a second growable arena
 5 |     local scratch = arena.openGrowable(4096)
   |                     ^~~~~
help: open one growable arena per function and fixed arenas (arena.open) beside it
```
:::

### `inline-module-path`

A module that exports, or a type it exports, can be named by its whole dotted path
anywhere in a file. That is valid source, and it hides what the file depends on
inside an expression, so the lint asks for an import at the top instead. This
project also has a module `app.files`.

::: code-group
```nupp:fragment [src/inline-module-path.nupp]
local function load(path: string): string?
    return app.files.read(path)
end

return load
```

```text [nupp check output]
src/inline-module-path.nupp:2:12: warning: NUPP2520 inline-module-path: app.files is written as a full module path; import it instead
 2 |     return app.files.read(path)
   |            ^~~
help: add `const files = require("app.files")` and write `files`
```
:::

The fix, which `nupp check --json` reports under `fixes` and an editor offers as
a quick fix, writes the imports and shortens every path in the file to its
binding:

```nupp:fragment
const files = require("app.files")

local function load(path: string): string?
    return files.read(path)
end

return load
```

The imports follow any inner annotations; module
documentation stays above them. Repeated paths share one binding, and a
top-level module binding the file already has is reused when it is initialized
before every use, never assigned and never shadowed. A simple local type alias
becomes a type selection with the same name and position. A name already used
anywhere in the file, an inner scope included, gets a numeric suffix. A type
used only in annotations is selected with `type` and adds no runtime
dependency; a record or struct used as a value, including construction and
static methods, is selected as a value, and one used both ways gets both
selections under one name. The edits are an insertion and one replacement per
path rather than a rewritten file, so the fix composes with any other.

Only a path the checker resolved to a module is reported. Builtin namespaces and
the public modules the compiler carries keep their qualified spelling, as do
ordinary table fields, shadowed package roots, unresolved references, compiler
intrinsics and compile-time code. A path with a comment inside it is left as
written. Legacy `.lua` files and generated source are not linted, and
a file that assigns the global `require` gets no fix, since the import could not
be trusted to call the builtin.

`nupp fmt` does not rewrite imports: it lays a file out and checks nothing, so
its answer depends on the file alone. To fail a check on this lint without
moving the project's level, `nupp check --deny inline-module-path` reports it as
an error for that run.

### `redundant-alias`

A local alias that only repeats the name it copies saves a few letters and hides
where the value comes from, so a search for `gpu.install` misses its uses. The
lint asks for the qualified name at each use. It is off by default.

```nupp:fragment
import app.gpu

const install = gpu.install     -- reported
const onReady = gpu.install     -- says what the function is for
```

The fix deletes the alias and writes `gpu.install` at each use. A name that
says something else is never reported, and neither is an alias that is assigned
again.

### `any-use`

An `any` can be stored, passed on as an `any`, tested for nil or for being true, and
given a type by `as` or `is`. The lint reports everything else done with one: reading a
field or an index of it, calling it or a method of it, an operator or a comparison on
it, a loop over it, and giving it where another type is written. Each is decided only as
the program runs. It is off by default.

```nupp:fragment
local function area(shape: any): f64
    return shape.width * shape.height       -- reported, for each field and the `*`
end

local function areaOf(shape: any): f64
    const known = shape as Rectangle

    return known.width * known.height
end
```

The lint judges a file once all of it is checked, so an `@allow` on a statement does not
reach it.

### `false-default`

`and` and `or` select one of their operands, as in Lua, and the lint leaves that
alone except where an explicit `false` is silently replaced. `x or d` with `x`
of a type that may be `false` or `nil`, and a `d` that is always truthy, can
never be `false`; `??` replaces only `nil`. `c and x or y` with an `x` that may
be `false`, and a `y` that is always truthy, selects `y` when `x` is `false`;
`c ? x : y` selects `x`.

::: code-group
```nupp:fragment [src/false-default.nupp]
local function verbose(enabled: boolean?): boolean
    return enabled or true
end

return verbose
```

```text [nupp check output]
src/false-default.nupp:2:20: error: NUPP2521 false-default: `or` replaces an explicit false as well as nil, so this is never false
 2 |     return enabled or true
   |                    ^~
help: write ?? to replace only nil
```
:::

A condition only tests truthiness, which neither shape changes, so `if enabled
or true then` is not reported. Nor is a right side that may itself be falsy,
which is boolean logic, nor a chain `a and x or b and y or z`, nor
`(c and x) or y`, whose parentheses say the grouping is meant.

The cost of that is one gap: `enabled or fallback`, with `enabled: boolean?` and
`fallback: boolean`, still turns an explicit `false` into `fallback` and is not
reported, because it reads exactly like the boolean logic the lint leaves alone.
In this repository every such line was plain logic.

### `snapshot-field-override`

What a field saves follows from its type: plain data saves as it is, and a
resource saves through its type's
[restore policy](../learn/runtime/data/snapshot-policies.md). A `transient`
list in a per-shape save policy overrides that for named fields of one shape,
so the same field saves differently depending on which call saved it. The lint
reports the list. Give the resource type a restore policy instead, or suppress
the lint where the override is deliberate.

::: code-group
```nupp:fragment [src/snapshot-field-override.nupp]
local snapshot = require("nupp.snapshot")

local record Cache
    value: string
    scratch: string
end

local function save(cache: Cache): string
    return snapshot.save(cache, {policies = {{shape = "Cache", transient = {"scratch"}}}})
end

return save
```

```text [nupp check output]
src/snapshot-field-override.nupp:9:64: warning: NUPP2522 snapshot-field-override: this save policy overrides what fields of its shape save
 9 |     return snapshot.save(cache, {policies = {{shape = "Cache", transient = {"scratch"}}}})
   |                                                                ^~~~~~~~~
help: let each field's type decide what it saves: give a resource type a restore policy
```
:::

## Categories

Every lint declares one of four, which is what a project configures when it
wants to move a group of them at once.

- **correctness**: the program is very likely wrong. A project rarely turns
  these off.
- **suspicious**: legal, and probably not meant.
- **style**: it works and reads badly.
- **performance**: the code pays for something it did not have to. Its members
  default to `off` and a project asks for them as a class.

A category is a grouping, not a level: the default comes from each lint's own
registry entry, and a category setting in the manifest moves every member at once.
That is how a project opts into a whole category without listing it.

## Project configuration

A project moves levels in the manifest, by name or by category:

```lua
return {
   include = { "src" },

   lints = {
      -- by name
      ["missing-require"] = "warning",
      ["exhaustiveness"] = "off",

      -- by category, applied before names, so a name still wins
      style = "off",
   },
}
```

Resolution runs registry default, then category setting, then name setting, then
the `@allow` on the statement. The most specific wins. See
[build.md](../learn/projects/build.md) for the rest of the manifest.

## Local suppressions

`@allow` takes lint names or codes, applies to the statement it decorates and
nothing beyond it, and reaches any lint at any level:

```nupp:fragment
@allow("missing-require")
local doubled = mathutil.double(21)
```

Bare `@allow` silences every lint on that statement. It does not reach a type
error: naming one reports `NUPP2108`, and the error stands. See
[`@allow`](../api.md#annotation-allow) for the annotation's own reference entry.

## Adding a lint

Two edits. Nothing about the level lives where the lint is raised, so a default
is changed in one place and `nupp lints` cannot drift from what the checker
does.

**1. Declare it** in the `lints.all` registry in `src/nupp/compiler/lints.nupp`:

```nupp:fragment
lints.Lint(
    name = "missing-require", code = "NUPP2120",
    category = "correctness", level = "error",
    summary = "a project module is used without being required"
),
```

- `name`: kebab-case, what a person writes in `@allow` and in the manifest.
- `code`: the next free `NUPPxxxx`. It survives the name being reconsidered,
  and is what tooling keys on. Add it to the code list in the file's header
  comment too.
- `category`: one of the four declared in `CATEGORIES` beside the registry. A
  category that is not declared there is rejected at load.
- `level`: the default: `note`, `warning` or `error`. Not `off`; a lint
  nobody sees by default is one nobody knows to turn on.
- `summary`: one line, lowercase, no full stop. It is what `nupp lints`
  prints.

**2. Raise it** wherever the checker already knows enough to say so:

```nupp:fragment
diag("missing-require", node, advice)
```

`diag` takes the name or the code. Both reach the same lint, and the reported
diagnostic carries the canonical code either way. Prefer the name at the call
site: it reads as what is being said rather than as a number.

### Editor severity

A lint that a build should refuse but an editor should not shout about, one
whose fix is usually the next thing the author types, gets a row in
`EDITOR_ADVICE` in `src/nupp/tools/lsp/diagnostics.nupp`:

```nupp
local EDITOR_ADVICE = {["NUPP2120"] = "warning", -- a project module used without requiring it
}
```

The build still enforces the registry level. Only the protocol severity
changes. See [lsp.md](../learn/tooling/language-server.md#diagnostics-in-an-editor) for what an
editor does with it.

### Lint tests

`tests/compiler/check/allowtest.nupp` has the harness for level resolution.
`checkOf(src, {lints = ...})` returns the diagnostics with a project
configuration applied, which is how the level, the category override and
`@allow` are covered. A lint that spans files wants
`tests/compiler/project/projectlinktest.nupp`'s `withProject`, and one whose editor severity
differs wants an LSP session in `tests/tools/lsp/lsptest.nupp`.

Assert the `severity` as well as the code. A lint that reports at the wrong
level is a lint that fails the wrong builds.
