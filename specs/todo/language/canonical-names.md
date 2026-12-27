---
category: Language
---

# One public name for each declaration

Every exported function, type and module has one public path, such as
`foo.gpu.install`. Inside a file, ordinary bindings can still give a value a
name that explains its use.

```nupp
import foo.gpu

gpu.install()
const onReady = gpu.install
const limit = gpu.MAX_SIZE
```

A module can publish a declaration that an internal module of its package
holds, under the same name:

```nupp
-- foo/geometry.nupp
export foo.internal.vectors.{Vec2, Vec3}
```

The public name is then `foo.geometry.Vec2`.

## Requirements

- R1. A declaration has at most one public path. A second one is refused,
  and the diagnostic names both.
- R2. `export a.internal.b.{X, y}` publishes functions, types and constants
  that an internal module of the same package declares. It never renames
  them, and it is the only way to publish an existing declaration.
- R3. Publishing a record or struct publishes its type and its constructor
  together.
- R4. A function with its own body, a type alias that fixes a type argument
  and a constant with its own value are new declarations, and can have
  public names of their own.
- R5. Local bindings keep any name. No language rule limits them.
- R6. The rule follows the edition of the package that publishes the name:
  an error in edition 2 and a warning in edition 1.
- R7. A lint named `redundant-alias` reports a local alias that repeats the
  name it copies, such as `const install = gpu.install`. It is off by
  default and on in this repository. It never reports
  `const onReady = gpu.install`.

## Design

### What a public path is

A path is public when its module is public and the module exports the name.
A module is internal when its file starts with `@!internal`, when it sits
under a namespace whose `init.nupp` does, when a segment of its path is
`internal`, or when its file name starts with an underscore. An internal
path is never a second public path, so code inside a package can keep using
it.

A type's functions and nested types take their path from the type, as in
`foo.gpu.Buffer.close`. A module's path is its own, and it can't be exported
from another module.

### Publishing an existing declaration

`export` followed by a module path and braces publishes what the braces
list. It comes after the imports and before every other statement. It counts
as a dependency on that module, and it doesn't bind the names in the file. A
file that also uses `Vec2` imports it.

Unlike the braces of an [import](imports.md), these hold functions and
constants too. An import decides how one file writes a name. This decides
what the name is.

These are refused, each with a fix where one exists:

| Written | Why |
| --- | --- |
| `export const install = gpu.install` | A second path, or a published declaration without the export form |
| `const go = gpu.install` then `export const install = go` | The same, through a local |
| `export type Buf = gpu.Buffer` | The same, for a type |
| `export type Pool<T> = pools.Pool<T>` | It fixes no argument, so it is the same type |
| `export const gpu = require("foo.gpu")` | A module has its own path |
| `export foo.geometry.{Vec2}` from `foo.shapes` | `foo.geometry` is public, so it is a second path |
| `export bar.internal.x.{Y}` from package `foo` | `Y` belongs to another package |

These are new declarations, and allowed:

| Written | Why |
| --- | --- |
| `export function install(): nil gpu.install() end` | It has its own body |
| `export type IntPool = Pool<integer>` | It fixes an argument |
| `export const LIMIT = gpu.MAX_SIZE` | A number, a string, a boolean or nil is copied |

A constant that holds a table or a function shares it with the original, so
exporting a copy is a second path. That includes a marker such as
`json.NULL`.

If the module named in the export form forwards the name from another
internal module, the compiler follows it to the declaration. Two public
modules that publish it both get the diagnostic.

### Implementations chosen at run time

Some modules pick an implementation for the platform when they load, as
`nupp.suspension.selected` does. These need no rule of their own, because
every module that picks one is internal. A name such as
`coroutine.host.poll` has one public path whichever implementation runs.

What it needs is a declaration to publish. `coroutine.host` exports `poll`
today by reading a field of the chosen provider, and a field isn't a
declaration. The internal module declares `export const poll = provider.poll`,
and `coroutine.host` publishes that. The lookup shows that declaration as the
definition.

### Local names

`const onReady = gpu.install` tells a reader why the function is passed, so
nothing discourages it. The lint reports only an alias whose name is the
last part of what it copies, for values and types. Its fix writes the
qualified name at each use.

A line scan finds 430 such aliases in 114 files of `src`, and 125 that
rename.

### Lookup

`nupp grep foo.gpu.install` and
`nupp lsp references --json --symbol foo.gpu.install` answer from one
resolver, which [search by name](../tooling/nupp-grep/nupp-grep.md)
specifies and builds. The result holds the public name, the definition and
every use the checker resolves:

- `gpu.install()` in another file, and `install()` inside `foo.gpu` itself.
- `onReady()`, shown as a use through `onReady`. The resolver follows a
  `const`, or a `local` that is never assigned again, when it holds exactly
  one declaration.
- The place where `gpu.install` is passed as an argument or stored in a
  table. The calls made from there aren't followed.

A use of `bar.gpu.install` is never listed. A query for the internal path of
a published declaration gives the same result and names the public path.
Plain text search still works: `rg -F 'gpu.install'` finds every qualified
use and every handoff.

### Migration

A line scan of `src` finds 714 names in 97 modules that forward another
module's declaration. The rule reaches 399 of them, in 28 public modules.
The other 315 are in internal modules and can stay.

| Names | Change |
| --- | --- |
| 298 that keep the declaration's name | Rewritten as `export internal.module.{...}` |
| 101 that rename it | The internal declaration takes the public name, then the same |

Of the 101, 56 differ only in case or underscores, as `fromcarray` and
`fromCarray` do. The rest differ in words, as `serde.adapters.IndexedValue`
and `internal.indexed.Value` do.

Only four declarations have two public paths today: `NULL`, `asarray`,
`asobject` and `isarray`, in both `serde.json` and `serde.yaml`. They keep
their `serde.json` path, which has about 200 uses in the repository against
10 for `serde.yaml`. The YAML reference points to it.

These modules publish the most:

| Module | Forwarded | Renamed |
| --- | --- | --- |
| `serde` | 43 | 3 |
| `serde.document` | 39 | 15 |
| `serde.valuebuilder` | 37 | 21 |
| `coroutine` | 32 | 6 |
| `serde.adapters` | 31 | 8 |
| `bytes` | 26 | 0 |
| `serde.json` | 25 | 13 |

The scan reads one line at a time. The compiler's own diagnostic gives the
exact list, and the first task records it.

The export form is new syntax, so `src` can use it only after a seed accepts
it. That can be the same seed that
[methods outside the block](methods.md) needs.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_canonical_check["canonical-check Know every public name"]
    canonical_paths["canonical-paths Find second public paths (R1, R3, R4, R6)"]
    canonical_export["canonical-export Publish internal declarations (R2, R3)"]
    canonical_lint["canonical-lint Report redundant aliases (R5, R7)"]
  end
  subgraph phase_canonical_seed["canonical-seed Make a seed with the export form"]
    canonical_seed_release["canonical-seed-release Publish a seed with the export form"]
    canonical_pin_move["canonical-pin-move Pin that seed"]
  end
  subgraph phase_canonical_library["canonical-library Give the library one name for each thing"]
    canonical_move["canonical-move Rewrite the forwarded exports (R1, R2)"]
    canonical_aliases["canonical-aliases Turn the lint on here (R7)"]
  end
  canonical_paths --> canonical_export
  canonical_export --> canonical_lint
  canonical_lint --> canonical_seed_release
  canonical_seed_release --> canonical_pin_move
  canonical_pin_move --> canonical_move
  canonical_move --> canonical_aliases
```
<!-- /task-graph -->

## Tasks

- [ ] `canonical-check` Know every public name (**PHASE**)
  - [ ] `canonical-paths` Find second public paths (R1, R3, R4, R6)
    - Door: one-way: refuses source that packages outside this repository can hold.
    - Each row of the design's two tables has an in-process test, for a
      function, a type, a record with its constructor and a constant.
    - The diagnostic names both paths. It is an error for an edition 2
      package and a warning for an edition 1 package, whatever edition the
      importing package has.
    - The PR body lists every name it reports in `src`.
  - [ ] `canonical-export` Publish internal declarations (R2, R3)
    - Door: one-way: `export a.internal.b.{X}` is new syntax in packages outside this repository.
    - Functions, types, records and constants publish and run in
      in-process tests, and the generated reference shows them at their
      public path with their doc comments.
    - The export form in another package, with a public module, or with a
      name the module doesn't declare is refused.
  - [ ] `canonical-lint` Report redundant aliases (R5, R7)
    - `const install = gpu.install` is reported with a fix when the lint is
      on. `const onReady = gpu.install` never is. A project that doesn't
      turn the lint on sees neither.
- [ ] `canonical-seed` Make a seed with the export form (**PHASE**)
  - [ ] `canonical-seed-release` Publish a seed with the export form (**MANUAL**)
    - Door: one-way: a published release that later pins and outside builds fetch.
    - The release carries a core seed for every host in
      `STAGE0_CORE_HOSTS`, built from a `main` that has `canonical-export`.
  - [ ] `canonical-pin-move` Pin that seed
    - `scripts/toolchain.pins` names the seed, and
      `nupp fixpoint --runtime core` passes from it.
- [ ] `canonical-library` Give the library one name for each thing (**PHASE**)
  - [ ] `canonical-move` Rewrite the forwarded exports (R1, R2)
    - Door: one-way: `serde.yaml` loses `NULL`, `asarray`, `asobject` and `isarray`.
    - The check reports nothing in `src`, every other public name is
      unchanged, and every suite and `nupp fixpoint --runtime core` pass.
  - [ ] `canonical-aliases` Turn the lint on here (R7)
    - `nupp check` reports no `redundant-alias` in the repository, and the
      nightly run denies it.
