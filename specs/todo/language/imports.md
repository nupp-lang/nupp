---
category: Language
---

# Imports

A module names what it depends on in `import` statements at its top. An
import binds the module's last path segment, or the types it lists in
braces, always under the declared name, so plain text search for
`files.read` finds every qualified use. `require` is deleted. Modules may still
import each other in a cycle, and top-level code that would read a module in
its own cycle before that module has initialized is a check error.

```nupp
import io.files
import geom.shapes
import geom.shapes.{Mesh, Point}

export function load(path: string): Mesh, files.FsError?
    local text = files.read(path) or return
    return shapes.parse(text, Point(0, 0))
end
```

## Requirements

- R1. `import a.b` binds `b` to module `a.b`, and `import a.b.{X, Y}`
  binds `X` and `Y` to those types of `a.b`. One type still takes braces, so
  a path without them always names a module. No import renames what it binds.
- R2. Imports come before every other statement of a module and name modules
  by literal paths. Together with the exports that
  [publish an internal declaration](canonical-names.md), which follow them,
  they are the module's complete list of static dependencies.
- R3. A qualified path through an imported module reaches its child
  modules, so `import app` makes `app.files` the module `app.files`. A
  module path that does not start at an imported name is refused.
- R4. Two imports that bind the same name are refused, with a diagnostic
  that names the parent to import instead.
- R5. `require` is deleted. Code loaded by a name chosen at run time goes
  through `compiler.load<T>`, which checks it against a declared signature.
- R6. Modules may import each other in a cycle. A module's top-level code
  may copy a function that a module in its own cycle declares with
  `export function`. It may not call one, or read any other export of such
  a module, which is reported at check time with the cycle and the
  reference.
- R7. A migration tool rewrites every `require` the checker can resolve
  into an import, renaming the local bindings it replaces, and reports each
  one it cannot rewrite with its reason.
- R8. Only types go inside the braces: records, structs, interfaces and
  type aliases a module exports as types. Functions and other values are
  reached through their module, as in `shapes.parse`.
- R9. Nupp never loads a `.lua` file. No import, tool or running program
  reads one as a module, and the repository's own are ported to `.nupp` or
  deleted.

## Design

### Binding names

`import io.files` binds `files`, the last segment of the path. The module
is reached through that one name in every file that imports it, so a
rename of the module or a search for `files.read` finds every use without
an LSP. `import geom.shapes.{Mesh, Point}` binds the types under their own
names, for the ones a file uses often enough to write bare. The path comes
first in both forms, so searching for `import geom.shapes` finds the files
that import the module or its types.

The braces always hold at least one name, may span lines, and may end with a
comma. They are what tells `import geom.shapes.Point`, a module, from
`import geom.shapes.{Point}`, a type. A module's dependencies can therefore
be read without looking anything up. The braces bind only the types: a file
that also calls `shapes.parse` imports `geom.shapes` too.

The built-in libraries `coroutine`, `debug`, `io`, `math`, `os`, `string` and
`table` are in scope in every file and are never imported. `import io` is an
error that says to delete the import, even in a package that holds modules
below `io`, because the import would bind `io` to nothing and hide the
library. A module below one is imported by its whole path, such as
`import io.files` or `import coroutine.host`.

### Types only

A function called by its bare name hides where it comes from, and a common
name such as `install` or `new` matches too much to search for. Through its
module it is `gpu.install`, which finds the calls. So a function, a constant
or any other value inside the braces is refused, and the diagnostic says to
import the module and write `gpu.install`.

A record, struct or interface may be listed because it is a type. Its name
also constructs it, so `Point(0, 0)` works after
`import geom.shapes.{Point}`. A module that passes on another module's record
must export it as a type. One that exports it only as a value, with
`export const Point = other.Point`, exports no type to list.

The import itself never renames. A file can still bind a value to a local
name that says what it is for, as `const onReady = gpu.install` does.
[Canonical names](canonical-names.md#local-names) covers those.

There is no `as`. A name that collides is resolved by importing the
parent and qualifying through it, as a fully qualified name does in Java:

```nupp
import io.files
import app

files.read(path)
app.files.load(path)
```

Importing `app.files` beside `io.files` reports:

```text
error: `files` is already imported from `io.files`; import `app` and write `app.files`
```

A type import that collides with a module import, or two type imports of the
same name from different modules, is refused the same way, naming the module
to qualify through. So is a name listed twice.

### Imports are the dependency list

An import is a statement with a literal path, and every import precedes
the module's other statements. The project index reads them in the
parser-only header pass, so the dependency graph is syntax: no call has to
be resolved to find out whether it is the builtin `require`, and a file's
dependencies are its first lines.

A dotted path elsewhere in the file starts at a bound name. `app.files`
resolves only when `app` is imported, and that use is a static dependency
on `app.files` recorded in the same pass. Naming a module by its whole path
with nothing imported, which is valid source today, is refused, and the
`inline-module-path` lint that asks for an import there is deleted with it.

Exports are unchanged. A module may export a name it imported, so a module
that gathers others' names under one path keeps working.

### Deleting `require`

`require` serves two purposes today. A literal call is a static import,
and every one becomes an `import`. A computed name loads code chosen at
run time and returns `unknown`; that case goes through
`compiler.load<T>`, which the
[library inventory](../../design/standard-library/nupp-library-inventory.md#changes-and-replacements)
already names for run-time loading and which checks the loaded code
against the signature `T`. `package.loaded`, `package.path` and the other
loader machinery go with `require`.

No path for `.lua` files stays behind. The loader that finds and runs them is
deleted with `require`, and `import` resolves only `.nupp` modules. The `require`
calls in the repository's `.lua` files, about 1,300, are not rewritten as imports,
since each of those files is ported to `.nupp` or deleted.

### Cycles

Modules in a cycle are checked as a group, and each module's interface is
known from its syntax, so mutually importing modules keep their real types
with no interface module between them. That stays.

What a cycle cannot do is compute with itself while it loads. Each module
in a cycle runs its top-level code in load order, and a module that reads a
constant or calls a function of another module in the same cycle at top
level may see it before it is initialized. The
[modules guide](../../../docs/learn/language/modules.md#grouped-checking-and-cycles)
leaves that to fail at run time today. It becomes a check error:

```nupp:refused
-- a.nupp
import b

export const scale = b.base * 2      -- refused: b is in a's cycle
```

```text
error: top-level code in `a` reads `b.base`, and `a` and `b` import each other
help: compute it inside a function, or move `base` out of the cycle
```

One read is safe in either load order and is accepted: a copy of a function
the other module declares with `export function`. A module in a cycle
publishes those as it starts, before it loads anything, so the copy holds the
function whichever module was entered first.

```nupp:fragment
-- statements.nupp
import expressions

const expr = expressions.expression  -- accepted: a function statement in `expressions`
```

A call through the copy at top level is still a call and is refused. A
constant that names a function (`export const f = compute`) is stored when
its statement runs, so copying it is refused like any value. A call that
reaches a copy at run time before its module has started raises
"m.f was called before m finished starting: they import each other, and
top-level code ran first".
Start-up is not reordered: two modules where one reads the other's constant
at top level stay an error in both directions.

Inside a function body every reference is allowed, because no function
runs until the cycle has loaded. Types are always allowed, since naming a
type evaluates nothing. Constructing another cycle member's record at top
level is a call and is refused like any other. A module outside the cycle
is unaffected, because it loads before or after the whole group.

### Migration

The migration tool rewrites each resolved `require`:

| Today | Rewritten |
| --- | --- |
| `const files = require("io.files")` | `import io.files` |
| `local fs = require("io.files")` | `import io.files`, with `fs` renamed to `files` in the file |
| `const {type Point, type Mesh as Shape} = require("geom.shapes")` | `import geom.shapes.{Mesh, Point}`, with `Shape` renamed to `Mesh` |
| `const {origin} = require("geom.shapes")` | `import geom.shapes`, with `origin` rewritten to `shapes.origin` |
| `const {Point} = require("geom.shapes")`, where `Point` is a type | `import geom.shapes.{Point}` |
| `require("a")` mid-file | An import at the top, and the binding rewritten |
| A computed `require` | Reported, for a hand rewrite to `compiler.load<T>` |

A rename that would collide with a name already in the file is reported
rather than made. `src/` has about 5,600 `require` calls. They bind about 120
functions and constants by bare name, which become uses through their module,
and 51 renamed members. The change is mechanical, so the tool runs over the
repository in one pull request, as the
[edition flip](editions-and-migration.md) does. It leaves `.lua` files alone.

### Order and the stage-zero rule

`import` is new syntax, so the checker learns it while `require` still
works, and `src/` moves to it only after a seed that parses it is
published and pinned. `require` is deleted after the repository has moved.
These are language features, which
[rewrite-core](../planning/rewrite-core.md#correct-first) holds until the
conformance suite passes on the new interpreter, so the first task waits on
[core-interpreter](../compiler/core-interpreter.md#tasks).

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_imports_checker["imports-checker Teach the checker imports"]
    imports_syntax["imports-syntax Parse and bind imports (R1, R2, R3, R8)"]
    imports_collisions["imports-collisions Refuse colliding imports (R4)"]
    imports_cycles["imports-cycles Refuse cross-cycle reads at top level (R6)"]
  end
  subgraph phase_imports_migration["imports-migration Build the migration tool"]
    imports_migrate_tool["imports-migrate-tool Rewrite require to imports (R7)"]
  end
  subgraph phase_imports_seed["imports-seed Make a seed that knows imports"]
    imports_seed_release["imports-seed-release Publish a seed that parses imports"]
    imports_pin_move["imports-pin-move Pin the imports seed"]
  end
  subgraph phase_imports_flip["imports-flip Move the repository to imports"]
    imports_flip_repo["imports-flip-repo Rewrite every require in the repository (R7)"]
  end
  subgraph phase_imports_retire["imports-retire Delete require"]
    imports_lua_files["imports-lua-files Port or delete every .lua file (R9)"]
    imports_require_removed["imports-require-removed Delete require and the loader (R5, R9)"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  imports_syntax --> imports_collisions
  imports_collisions --> imports_cycles
  imports_cycles --> imports_migrate_tool
  imports_migrate_tool --> imports_seed_release
  imports_seed_release --> imports_pin_move
  imports_pin_move --> imports_flip_repo
  imports_flip_repo --> imports_lua_files
  imports_lua_files --> imports_require_removed
  spec_core_interpreter --> imports_syntax
```
<!-- /task-graph -->

### Loading by a name known at run time

A name the source does not spell cannot be an import. Those loads go through
`nupp.internal.loading`, an internal module with two functions: `image(name)`
answers a module of the program's own image, and `program(name)` answers what
the program's loader would, `package.loaded` and a file included. A file that
calls either says which modules it may load in its `@requires-dynamically`
line, and a build carries those.

Three places cannot import that module either, and keep a direct call until the
loader they call is itself replaced. This is the whole list; a direct call
anywhere else is a defect.

- **`runtime/provider/corerecord.nupp`.** Its text is copied into the opening of
  every loaded module, where only function statements are accepted and no
  import can stand.
- **The compiler's by-name loaders.** The files that load
  `"nupp.compiler." .. name` (`project/env.nupp`, `project/incremental.nupp`,
  `cinterop/cheader.nupp`, `diagnosticsource.nupp`, `hash.nupp`,
  `project/fingerprint.nupp`, `project/store.nupp` and the others with that
  line) build the name so that the dependency scan does not follow it: the
  module may be absent from the image, and the load is tried under `pcall`.
- **`compiler/runtime/reflect.nupp`.** It loads the module a type descriptor
  names, before the runtime that `nupp.internal.loading` itself needs is up.

The compiler also writes `require(...)` into code it generates, at about thirty
places in seventeen files (`check/resolve.nupp`, `constructors.nupp`,
`stdlib.nupp`, `targetbindings.nupp`, the three generators in `src/nupp/core`
and others). Generated code is not source, and each of those is rewritten to
the loader's own entry when `require` is deleted.

### What the flip left on `require`

The flip converted every file the tool could convert and the pinned compiler could
build. These stay on `require` until the work named with each is done. None needs a
new pinned compiler.

- **Load cycles.** An import loads its module when the importing file loads, where a
  `require` inside a function loaded it at the call. Lifting such a call closes a
  cycle, and a module in it that copies a value out of another at its top level reads
  nil. The pairs, with the top-level read: `compiler.cemit.statements` and
  `compiler.cemit.expressions` (`expressions.expression`); `compiler.vm.graphcalls`
  and `compiler.vm.graphnative` (`graphnative.nativeContract`); `tools.lsp` with
  `tools.lsp.semantic` and `tools.lsp.complete`; `tools.lsp.navigate` with
  `tools.lsp.complete`; `nupp.vm` and `runtime.provider.coregames`
  (`coregames.spawn`); `compiler.types.relations`, whose late load of
  `compiler.types.generics` keeps `compiler.types.narrowing` from copying `isA`
  early. Break each by moving the shared declarations into a module of their own, or
  by reading through the module where the value is used.
- **Loads made for their effect, or only when wanted.** `runtime/provider/corereflection.nupp`
  loads three compiler modules inside functions because a runtime image may not carry
  them. `luaio`, `luaos`, `luacoroutine`, `objecthash` and `guestscope` are loaded
  only to run. `digest/digest.nupp` and `digest/mac.nupp` load
  `nupp.digest.internal.context` inside the functions that use it, so that loading
  `digest` does not load an algorithm family. Each needs the internal loader the
  retire phase names, not an import.
- **A module a test's fixed module list leaves out.** `runtime/libraryvalues.nupp` loads
  `nupp.compiler.runtime.math` by `require`. `scalartypeoftest` hands the program graph
  a fixed list of ten modules without it, so as an import the reference has nothing to
  resolve to. A real build collects its modules; the test's list wants the module
  before the file converts.
- **A fixture loaded as a fragment.** `tests/fixtures/native_foundations.nupp` keeps
  `require`: loaded through the fragment helper and `program.run`, its first-line
  import is refused as not at the top.
- **Outside this work, found on the way.** The seed package leaves `catalog-facts`
  out, so a packaged compiler falls back to untyped code and accepts calls a normal
  build refuses. The guest `threadsclose` expects function records at byte 160; they
  start at 168, on main too: `v4Bytes` in `tests/core/guests/run.nupp` wants `168`, and
  `callarguments` uses it as well.
- **Lua files.** `nupp/array/internal/storage.lua` and `nupp/serde/internal/identity.lua`
  are reached by `require`; the checker follows a folder path only to a Nupp module.
  They go with `imports-lua-files`.
- **Generated files.** `runtime/core/scalarkinds.nupp`, `runtime/core/librarytexts.nupp`
  and `runtime/corecallvalues.nupp` are written by generators in `src/nupp/core` that
  still write `require`.
- **Text the compiler copies.** `runtime/provider/corerecord.nupp` is copied into the
  opening of a loaded module, which accepts function statements only.
- **A name already taken.** Where a file uses both a module's last name and its
  parent's for something else, the tool leaves the call. Rename the local.
- **`@derive` through a required module.** About twenty files under `tools/cli` name
  their provider through `const terminal = require("io.cli")`; the tool does not
  rename an annotation's argument.
- **Tests.** Test files that load an internal module of another package (NUPP2144),
  the `tests/core` catalog files that use `setmetatable` or `rawget`, and the tests
  of `require` itself.

## Tasks

- [ ] `imports-checker` Teach the checker imports (**PHASE**)
  - [ ] `imports-syntax` Parse and bind imports (R1, R2, R3, R8)
    - Depends on spec: `core-interpreter`
    - Door: one-way: `import` becomes a statement and a reserved word in packages outside this repository.
    - `import a.b` and `import a.b.{X, Y}` bind what the design says,
      a function or constant in the braces is refused with a fix,
      an import after another statement is refused, and a dotted path
      through an imported parent resolves to its child module, in
      in-process tests.
    - The project index reads imports in the header pass, and an
      in-process test shows a module's dependencies come from its
      imports without checking a body.
    - The modules reference documents `import`, and `nupp fmt` formats it.
  - [ ] `imports-collisions` Refuse colliding imports (R4)
    - Each collision in the design is refused with a diagnostic naming the
      parent to import, with a fix and an `explain` entry.
  - [ ] `imports-cycles` Refuse cross-cycle reads at top level (R6)
    - Top-level code that reads or calls an export of a module in its own
      cycle is refused with the cycle and the reference, while the same
      reference inside a function, a type reference and a reference to a
      module outside the cycle are accepted, in in-process tests.
    - The modules reference replaces its run-time failure description with
      the check.
- [ ] `imports-migration` Build the migration tool (**PHASE**)
  - [ ] `imports-migrate-tool` Rewrite `require` to imports (R7)
    - Each row of the design's migration table has an in-process test, and
      a rename that would collide is reported rather than made.
    - Running the tool on its own output changes nothing.
- [ ] `imports-seed` Make a seed that knows imports (**PHASE**)
  - [ ] `imports-seed-release` Publish a seed that parses imports (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, each built from a `main` that has every
      `imports-checker` task.
  - [ ] `imports-pin-move` Pin the imports seed
    - `scripts/toolchain.pins` names the new seed, and
      `nupp fixpoint --runtime core` passes from it.
- [ ] `imports-flip` Move the repository to imports (**PHASE**)
  - [ ] `imports-flip-repo` Rewrite every `require` in the repository (R7)
    - No `.nupp` source in the repository calls `require` with a literal
      path, every computed one goes through `compiler.load<T>`, and every
      suite and `nupp fixpoint --runtime core` pass on the pull request's
      head.
- [ ] `imports-retire` Delete `require` (**PHASE**)
  - [ ] `imports-lua-files` Port or delete every `.lua` file (R9)
    - The repository has no `.lua` file, and the scripts, tests and
      benchmarks that used one still pass or are deleted with it.
    - The generated `nupp.lua` manifests go with them: `check`, `build`,
      `test`, `grep`, `doc`, `run` and `clean` read `package.nupp` alone
      (`edition-lua-manifest-removed` in the editions spec).
  - [ ] `imports-require-removed` Delete `require` and the loader (R5, R9)
    - Door: one-way: removes `require` and `package`, which programs outside this repository call.
    - `require`, `package.loaded`, `package.path` and the loader are gone,
      and nothing reads a `.lua` file as a module. A call to `require`
      reports a diagnostic whose fix writes the import, a whole module path
      with nothing imported is refused, and the `inline-module-path` lint is
      deleted.
    - The library inventory has no row for `require`, and the modules
      reference describes only imports.
