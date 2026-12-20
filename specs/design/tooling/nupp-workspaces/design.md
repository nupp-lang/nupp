# Workspaces and project dependencies: design

This records the decisions for D1 to D6 in the
[workspaces spec](../../../todo/tooling/nupp-workspaces/nupp-workspaces.md). Each section gives the decision, the
alternative it replaces, and examples of the resulting manifests, source,
command output and diagnostics. The last sections cover smithy-nupp, the
stage-zero pin, and a status for each example in the spec.

All examples use the spec's cut-down smithy-nupp layout:

```text
smithy/
  nupp.lua                    workspace root
  packages/
    model/      nupp.lua  src/smithy/model/shape.nupp
    schema/     nupp.lua  src/smithy/schema/init.nupp        uses model
    http/       nupp.lua  src/smithy/http/request.nupp
    client/     nupp.lua  src/smithy/client/init.nupp        uses schema, http
                          tests/helpers/fakes/transport.nupp
                          tests/clienttest.nupp
    dynamic/    nupp.lua  src/smithy/dynamic/init.nupp       uses client
                          tests/dynamictest.nupp             uses client's fakes
  services/
    slice/      nupp.lua  src/slice/main.nupp                uses dynamic
```

## What exists today

These facts on `core-dev` shape the decisions:

- `nupp.compiler.project.interfaceimage` (schema 14) already encodes a
  module's checked interface: its declarations, exports, private and borrow
  state, and overloads. `nupp.compiler.project.checkinputs` digests each
  image to decide which modules to check again. A module is checked again
  only when an interface it read has changed. Project dependencies reuse
  that machinery across project boundaries.
- A header (`nupp.compiler.project.header`) comes from the parse alone.
  The header store `cache/headers.buf` keys headers by path and text, and
  the project index is built from headers.
- An unresolved `require` checks as `unknown` and reports nothing. Today
  `local x = require("nowhere.thing")` passes `nupp check`. So visibility
  needs an error of its own, because a module that fails to resolve would
  otherwise pass quietly.
- Manifest failures are reported as `NUPP0002` with a message.
  `dependencies.NAME.kind` accepts only `c`, `luarocks` and
  `types`. Any other kind is a `NUPP0002`.
- Two files that derive the same module name each report `NUPP1002`
  (`incremental.nupp`, `projectRegistrations`).

## D1 Project dependencies

**Decision.** Add `kind = "project"` to `dependencies`, with one other key,
`path`. The path is relative to the declaring manifest's directory and
names a directory that holds a `nupp.lua`.

- A project is identified by the real path of its directory. Diagnostics
  and the CLI label it with its `name`, or with its directory relative to
  the invoking root when it has no `name`.
- The dependency's key (`model` below) is used only for this manifest's
  own diagnostics. Imports go by module name, not by key.
- Project dependencies are transitive. A dependency's own
  `dependencies` entries of kind `project` come with it, but its
  `test.dependencies` don't.
- Each project in the closure is checked under its own manifest: its own
  include roots, lints, strictness and target. A project's `c`
  and `luarocks` dependencies stay its own. A binary or bundle target of a
  dependent includes them, along with the closure's compiled modules.

*Rejected:* a top-level `projects` or `uses` key. Every other kind of
dependency already lives in `dependencies`, and that table already has
per-kind key validation.

```lua
-- packages/schema/nupp.lua
return {
   name = "smithy-schema",
   include = { "src" },
   dependencies = {
      model = { kind = "project", path = "../model" }
   },
   build = { outDir = "build" }
}
```

```lua
-- packages/client/nupp.lua: lists schema and http, not model
return {
   name = "smithy-client",
   include = { "src" },
   dependencies = {
      schema = { kind = "project", path = "../schema" },
      http = { kind = "project", path = "../http" }
   },
   build = { outDir = "build" }
}
```

### Errors

The design adds two codes to the "outside source" family, beside
`NUPP0002`. Neither has a source range; each names the manifest that
declares the dependency.

| Code | Summary |
| --- | --- |
| `NUPP0007` | A project dependency names no usable project. |
| `NUPP0008` | Project dependencies form a cycle. |

A missing directory or manifest is `NUPP0007`:

```text
packages/client/nupp.lua: error: NUPP0007: dependency "http" names packages/htpp, which has no nupp.lua
help: point dependencies.http.path at a directory that holds a nupp.lua
```

A dependency whose own manifest can't be used is also `NUPP0007`. The
dependency's own `NUPP0002` follows it as a note:

```text
packages/client/nupp.lua: error: NUPP0007: dependency "http" names packages/http, whose manifest cannot be used
note: packages/http/nupp.lua: NUPP0002: build has no key "outdir"; did you mean "outDir"?
```

A cycle is `NUPP0008`, reported once at the manifest where the walk first
returns to a project it has already visited. The message lists every
project in the cycle:

```text
packages/model/nupp.lua: error: NUPP0008: project dependency cycle: smithy-model -> smithy-schema -> smithy-model
help: remove one of the dependencies in the cycle
```

A self-dependency is a cycle of length one, so it has the same code and
its own message:

```text
packages/model/nupp.lua: error: NUPP0008: project "smithy-model" depends on itself through dependencies.model
help: remove dependencies.model
```

`dependencies.NAME.kind` validation gains `"project"`. A project entry
with any key other than `kind` and `path` is `NUPP0002`, like every other
misspelled key:

```text
packages/client/nupp.lua: error: NUPP0002: dependencies.schema has no key "paht"; did you mean "path"?
```

## D2 Visibility

**Decision.** Confirm the spec's rule. A module can import:

- modules of its own project
- modules of its direct project dependencies
- in test suites only, the modules and published helpers of its
  `test.dependencies` (D4)

A transitive dependency is still in the closure. It is built, loaded at
run time and bundled into binaries. But a module in it can't be imported
unless the importing project declares that dependency itself.

The new code is `NUPP2103`, which is free and sits beside the existing
module and name resolution codes `NUPP2101`, `NUPP2102` and `NUPP2104`:

| Code | Summary |
| --- | --- |
| `NUPP2103` | A module belongs to a project this file cannot import from. |

Only a module that some project in the closure owns can trigger it. A
`require` of a name no project owns behaves as it does today, so a
Lua-shaped require of an installed rock or a builtin is unaffected.

*Rejected:* letting every module in the closure be imported, which is
today's `../src` behavior. That lets a project depend on another by
accident. smithy-nupp lists transitive roots only because the compiler
needs their sources, not because every package imports from all of them.

```nupp
module smithy.client

local schema = require("smithy.schema")         -- direct dependency: allowed
local request = require("smithy.http.request")  -- direct dependency: allowed
local shape = require("smithy.model.shape")     -- model comes only through schema
```

```text
packages/client/src/smithy/client/init.nupp:5:15: error: NUPP2103: module "smithy.model.shape" belongs to project "smithy-model", which smithy-client does not depend on directly
 5 | local shape = require("smithy.model.shape")     -- model comes only through schema
   |               ^~~~~~~
note: smithy-client reaches smithy-model through smithy-schema
help: add model = { kind = "project", path = "../model" } to dependencies in packages/client/nupp.lua
```

The `help` line comes with a fix that adds the entry. Its `path` is
relative to the importing manifest. The language server offers the same
fix as a code action.

### Duplicate module names across projects

Two files that derive one module name are still `NUPP1002`, the code the
rule already uses. A clash across projects is reported in each project
whose closure contains both files. The message names both files and both
projects:

```text
packages/client/nupp.lua: error: NUPP1002: module "smithy.util" is defined twice in smithy-client's dependencies
note: packages/schema/src/smithy/util.nupp (smithy-schema)
note: packages/http/src/smithy/util.nupp (smithy-http)
help: rename one module; every module name in a project's closure belongs to one file
```

A clash inside one project keeps its current report at the file.

## D3 Interface consumption

**Decision.** Each project in the closure is checked in dependency order
with its own output directory and check state. A dependent reads two
things the dependency publishes in `OUTDIR/cache/interfaces.buf`:

1. **The dependency's project index:** the header of each of its source
   files. They are the entries already in its `headers.buf`, copied and
   tagged with the owning project. The dependent adds them to its own
   index as foreign entries for import resolution. The project closure
   uses the owning entries to report both sides of an `NUPP1002` conflict.
2. **One interface image per module:** the existing `interfaceimage`
   encoding, together with the digest that `checkinputs` already computes
   for it.

The store's stamp has three parts:

- the module-compiler hash, the same one `checks.buf` uses
- `interfaceimage.SCHEMA`
- a digest of the dependency's resolved manifest

A store whose stamp doesn't match is ignored, and the dependency is
checked again before its dependents read it. The store is written to a
temporary file and renamed, so a reader never sees a partial write.

Invalidation uses the reader mechanism the compiler already has. A
dependent's `checks.buf` records, for each of its modules, the digest of
every interface that module read, foreign interfaces included. A
dependent module is checked again only when one of those digests changes.
An edit to a private function body leaves the dependency's interface
digest unchanged, so dependents stay up to date. An edit to an exported
signature changes that digest, so only the modules that read the
interface are checked again.

A native binary follows the entry's imports through the owning projects.
Each module is checked in its owner's session and lowered to a program
piece. The binary links the reached pieces, including modules reached
through transitive imports and their used native libraries. The bundle
cache records the owning projects' inputs and native bindings. A private
dependency edit can reuse its dependents' checked interfaces while a
rebuild links the changed implementation.

*Rejected:*

- **Reading `headers.buf` alone.** A header is only the parse, without
  checked or inferred types, so every dependent would have to check the
  dependency's bodies again.
- **A shared global build directory.** It would break the rule that a
  project's state is reset when its recorded root differs, and two
  checkouts of the same project would trample each other.

```text
$ cd packages/dynamic && nupp check
checked smithy-model    (12 modules)
checked smithy-http     (9 modules)
checked smithy-schema   (31 modules)
checked smithy-client   (18 modules)
checked smithy-dynamic  (7 modules)

$ nupp check
up to date smithy-model, smithy-http, smithy-schema, smithy-client, smithy-dynamic

$ $EDITOR ../model/src/smithy/model/shape.nupp   # private function body
$ nupp check
checked smithy-model    (1 module)
up to date smithy-http, smithy-schema, smithy-client, smithy-dynamic

$ $EDITOR ../model/src/smithy/model/shape.nupp   # exported signature
$ nupp check
checked smithy-model    (1 module)
checked smithy-schema   (4 modules read smithy.model.shape)
up to date smithy-http, smithy-client, smithy-dynamic
```

`smithy-client` stays up to date after the signature edit because the
`smithy-schema` interfaces it reads did not change. `--verbose` prints the
module names behind each count.

Like `nupp check`, `nupp build` and `nupp test` bring the closure up to
date first. `nupp test` runs only the invoking project's suites, unless
it runs at a workspace root (D5).

## D4 Test dependencies

**Decision.**

- **`test.dependencies`** takes the same entries as `dependencies`. They
  apply only when the project's suites are checked and run.
- **`test.helpers`** is an array of directories relative to the project,
  each of them a module root. A project publishes test helpers by listing
  them there.
- **Who can import helpers:** a project's own suites can import its own
  helpers. A project's suites can import another project's helpers only
  when that project is in its `test.dependencies`. Source modules never
  can.
- **What `nupp test` checks:** it checks helpers along with the suites.
  `nupp build` and `nupp check` don't check suites or helpers, but
  `nupp check --tests` does.
- **No propagation:** `test.dependencies` are not transitive, and a
  dependency's helpers never reach the dependency's own dependents.

`TEST_KEYS` grows from `argv`, `build` and `env` to also include
`dependencies` and `helpers`.

*Rejected:* a general test-only include. That would put helpers on every
test path, with no owning project for `NUPP2103` to name.

```lua
-- packages/client/nupp.lua
return {
   name = "smithy-client",
   include = { "src" },
   dependencies = {
      schema = { kind = "project", path = "../schema" },
      http = { kind = "project", path = "../http" }
   },
   test = {
      helpers = { "tests/helpers" }   -- publishes fakes.transport
   },
   build = { outDir = "build" }
}
```

```lua
-- packages/dynamic/nupp.lua
return {
   name = "smithy-dynamic",
   include = { "src" },
   dependencies = {
      client = { kind = "project", path = "../client" }
   },
   test = {
      dependencies = {
         -- the same project again, to reach its test helpers
         client = { kind = "project", path = "../client" }
      }
   },
   build = { outDir = "build" }
}
```

```nupp
-- packages/dynamic/tests/dynamictest.nupp
local transport = require("fakes.transport")   -- allowed in a suite
```

A source module that imports a helper gets `NUPP2103`, with a message for
the helper case:

```text
packages/dynamic/src/smithy/dynamic/init.nupp:3:19: error: NUPP2103: module "fakes.transport" is a test helper of smithy-client and can only be imported from smithy-dynamic's tests
 3 | local transport = require("fakes.transport")
   |                   ^~~~~~~
help: move the import into a suite, or move fakes.transport into smithy-client's include roots
```

A suite that imports a helper of a project missing from its
`test.dependencies` gets `NUPP2103` too:

```text
packages/slice/tests/slicetest.nupp:2:19: error: NUPP2103: module "fakes.transport" is a test helper of smithy-client, which slice's test.dependencies do not name
help: add client = { kind = "project", path = "../../packages/client" } to test.dependencies in services/slice/nupp.lua
```

## D5 Workspace

**Decision.** Add a top-level `workspace` key with one key, `members`.

- **Members:** `members` is an array of paths and globs relative to the
  workspace root. `*` matches within one path segment, and there is no
  `**`. A member is a matched directory that holds a `nupp.lua`, and
  other matches are ignored. A member may not have a `workspace` key of
  its own (`NUPP0002`), so workspaces don't nest.
- **The root as a member:** the workspace root is a member too, named
  `.`, when its manifest has `include`.
- **Fan-out commands:** at a workspace root, `check`, `build`, `test`,
  `fmt`, `clean` and `lints` run across every member. They visit members
  in dependency order and run members that don't depend on each other in
  parallel, up to `--jobs N`. Each project in the combined closure is
  checked once per run, even when several members depend on it.
- **Dependencies outside the workspace:** a project dependency outside
  the workspace is built as part of the closure but not reported as a
  member.
- **Results:** each member prints one result line. The exit status is `0`
  when every member succeeds and `1` otherwise. A member whose dependency
  failed is reported as `skip` and is not run.
- **`--member NAME`** (repeatable) matches a member's `name` or its path
  relative to the root. The run covers those members and the projects
  they depend on, but reports only the named members.
- **`--affected REV`** selects members that have a file which differs
  between `REV` and the working tree, untracked files included. A member
  is also selected when one of its dependencies has such a file. A
  changed file under the workspace root that belongs to no member selects
  every member. The root manifest is one such file.

*Rejected:* a separate `nupp-workspace.lua`. The pinned image would never
read it, which has some appeal, but it would make "which file is the
project" depend on the directory. The R9 shipping rule below handles the
pin instead.

```lua
-- smithy/nupp.lua
return {
   workspace = {
      members = { "packages/*", "services/slice" }
   },
   tasks = {
      ci = {
         description = "Check, build, and test every member",
         argv = { "sh", "-c", "nupp check && nupp build && nupp test" }
      }
   }
}
```

```text
$ nupp test
ok    smithy-model     41 tests
ok    smithy-http      22 tests
ok    smithy-schema    63 tests
FAIL  smithy-client    1 of 35 tests failed (tests/clienttest.nupp:88)
skip  smithy-dynamic   depends on smithy-client, which failed
skip  slice            depends on smithy-dynamic, which was skipped
4 of 6 members passed
$ echo $?
1
```

```text
$ nupp check --member smithy-client
checked smithy-model, smithy-http, smithy-schema
ok    smithy-client

$ git diff --name-only origin/main
packages/http/src/smithy/http/request.nupp
$ nupp test --affected origin/main
ok    smithy-http      22 tests
ok    smithy-client    35 tests
ok    smithy-dynamic   14 tests
ok    slice            6 tests
4 of 4 affected members passed
```

## D6 Discovery and boundaries

**Decision on discovery.**

- Every project command walks up from the current directory to the
  nearest directory that holds a `nupp.lua`, and that directory is the
  root. The project commands are `check`, `build`, `test`, `run`, `task`,
  `fmt`, `clean`, `lints`, `doc`, `importc` and `exportc`.
- The walk stops at the first manifest it finds. It does not continue
  upward to look for a workspace, so running a command inside a member
  acts on that member and its closure.
- Without a manifest anywhere above, a command keeps today's no-manifest
  behavior.
- `--root DIR` skips the walk on every one of those commands.
- File arguments resolve against the current directory, not the root.
- The command prints the root it chose when it differs from the current
  directory, as `project: packages/client`.

**Decision on boundaries.** A directory below the root that holds a
`nupp.lua` is a project boundary. The source walk and the project index
skip it. The root itself never counts as a boundary.

- **Include roots elsewhere:** an include root that names a directory
  inside another project, such as today's `../model/src`, is still walked
  as before, because it is an explicit root (R9).
- **Effect on this repository:** none of its 43 nested manifests sits
  under its include roots (`src`, `tests/tools/test/runner`, `evals/lib`),
  so the root's build and check source sets don't change. Its project
  index stops listing the files of nested projects such as `bench/*` and
  `tests/core/*`, so a module name inside one of them can no longer clash
  with the root's.

*Rejected:* stopping the walk at a `.git` directory. A checkout is not a
project boundary in a monorepo of submodules, and the nearest-manifest
rule already gives the right answer.

```text
$ cd packages/client/src/smithy/client
$ nupp check
project: packages/client
checked smithy-model, smithy-http, smithy-schema
ok    smithy-client

$ nupp test --root ../../../../model
project: packages/model
ok    smithy-model     41 tests

$ cd ~/smithy && nupp check
ok    smithy-model
ok    smithy-http
ok    smithy-schema
ok    smithy-client
ok    smithy-dynamic
ok    slice
6 of 6 members passed
```

```text
repo/
  nupp.lua                        include = { "src", "bench" }
  src/app.nupp                    part of repo
  bench/
    harness.nupp                  part of repo
    spike/
      nupp.lua                    a separate project
      spike.nupp                  part of spike only; today also part of repo
```

## smithy-nupp in the new manifests

The root manifest becomes a workspace:

```lua
-- nupp.lua
return {
   include = { "scripts" },
   workspace = {
      members = { "packages/*", "services/slice" }
   },
   tasks = {
      ["test-wrapper"] = {
         description = "Test the compiler wrapper",
         argv = { "sh", "scripts/test-wrapper.sh" }
      }
   }
}
```

Each package declares only its direct dependencies. These are the three
with the most roots today:

```lua
-- packages/smithy-aws/nupp.lua (10 include roots today)
return {
   name = "smithy-aws",
   include = { "src" },
   dependencies = {
      binding = { kind = "project", path = "../smithy-binding" },
      client = { kind = "project", path = "../smithy-client" }
   },
   test = {
      dependencies = {
         transport = { kind = "project", path = "../smithy-transport" }
      }
   },
   build = { outDir = "build" }
}
```

```lua
-- packages/smithy-transport/nupp.lua
return {
   name = "smithy-transport",
   include = { "src" },
   dependencies = {
      http = { kind = "project", path = "../smithy-http" }
   },
   test = { helpers = { "tests/helpers" } },
   build = { outDir = "build" }
}
```

```lua
-- packages/smithy-codegen/nupp.lua
return {
   name = "smithy-codegen",
   include = { "src" },
   dependencies = {
      endpoints = { kind = "project", path = "../smithy-endpoints" },
      compiler = { kind = "project", path = "../smithy-endpoint-compiler" }
   },
   test = {
      dependencies = {
         aws = { kind = "project", path = "../smithy-aws" }
      }
   },
   build = { outDir = "build" }
}
```

The direct dependencies shown are the smallest set whose closure covers
each package's source roots today. The migration checks them against
what each package actually imports. `smithy-codegen`'s test roots
include the sources of `smithy-codec`, `smithy-binding`, `smithy-client`
and `smithy-aws`, but under D2 only `aws` is visible to its suites. So
the migration adds a `test.dependencies` entry for each other package
the suites import, and the `NUPP2103` fix writes each entry.

What the design replaces:

| smithy-nupp today | Replaced by |
| --- | --- |
| `bootstrap.sh` `src_roots` and `test_roots` tables | `dependencies` and `test.dependencies` in each package |
| `bootstrap.sh` manifest generation, `--verify` and `--force` | hand-written manifests that `nupp check` validates (`NUPP0007`, `NUPP0008`) |
| `bootstrap.sh` and `check-all.sh` hard-coded `PACKAGES` order | the dependency order D5 derives |
| `check-all.sh` loop of `cd packages/$pkg && nupp check && nupp build && nupp test` | `nupp check && nupp build && nupp test` at the root |
| `check-all.sh` exit 66 for an unlisted package | `members` globs, which pick up a new package automatically |
| `../smithy-client/tests/helpers` in another package's `include` | `test.helpers` on smithy-client and `test.dependencies` on its users |
| CI's `actions/cache` of each package's `build/` keyed on all of `packages/**` | the same cache. D3 then skips unchanged dependencies inside a run, instead of compiling them in every dependent |

`scripts/pkg.sh` is still useful for its `--jobs` default, but it can
become `nupp test --member NAME` at the root.

## Shipping under the stage-zero pin (R9)

The pinned image's manifest validator has closed key lists, and it accepts
only the dependency kinds `c`, `luarocks` and `types`. A manifest
with `workspace`, `test.dependencies`, `test.helpers` or
`kind = "project"` therefore fails under that image with `NUPP0002`
before anything is compiled. The shipping rules:

1. The new keys land in the compiler, the docs and tests under
   `tests/tools/` the usual way. Test fixtures are separate projects that
   the current compiler builds, so they can use the keys at once.
2. This repository's own manifests don't use the keys: the root
   `nupp.lua` and every manifest the stage-zero image or `nupp fixpoint`
   reads. The native self-build starts from the repository root. When its
   `nupp.lua` uses one of the four keys, the repository test asks the
   verified native core seed from `scripts/toolchain.pins` to read it.
   If the seed rejects the manifest, the failure names the pin to update
   and preserves the compiler's diagnostic.
3. After a release carries the keys and the pin moves to it, the test
   stops failing, and this repository may adopt them, for example to make
   `bench/` and `tests/core/` workspace members.
4. A downstream project pins a compiler commit, as smithy-nupp does
   through `nupp.pin.json`. It can adopt the keys as soon as its pin
   reaches the commit that lands them.

No compatibility shim is needed: an older compiler that meets a new key
already fails with a clear message.

```text
nupp.lua: error: NUPP0002: dependencies.model.kind must be "c", "luarocks", or "types"
```

## Examples in the spec

| Spec example | Status |
| --- | --- |
| Shared layout | Confirmed. |
| D1 schema and client manifests | Confirmed, with `name` added to each. |
| D1 errors (missing manifest, cycle, self-dependency) | Changed: real codes `NUPP0007` and `NUPP0008` with `help` lines. An unusable dependency manifest is `NUPP0007` with the inner `NUPP0002` as a note. |
| D2 transitive import | Changed: code `NUPP2103`, the full caret form, a note naming the path through `smithy-schema`, and a fix. |
| D2 duplicate module | Changed: stays `NUPP1002`, the code the rule already uses, with the projects as notes. |
| D3 check runs | Changed: a no-edit run that prints `up to date`, and the reason for each recheck. |
| D4 manifests and suite import | Confirmed. |
| D4 helper import from source | Changed: code `NUPP2103` with a `help` line. A second example covers a suite missing `test.dependencies`. |
| D5 root manifest | Changed: the task runs the three commands instead of `nupp test` alone. The root has no `include`, so it isn't a member. |
| D5 `nupp test` output | Confirmed, with the exit status shown separately. |
| D5 `--member` and `--affected` | Changed: dependencies outside the selection print as `checked`, members as `ok`, and each run ends with a count. |
| D6 discovery | Changed: a `project:` line and member result lines. |
| D6 boundary tree | Confirmed. |
