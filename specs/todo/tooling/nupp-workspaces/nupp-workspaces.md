---
category: Tooling
projected: true
---

# Workspaces and project dependencies

One repository can hold several Nupp projects that depend on each other. A
project names the sibling projects it uses, and Nupp works out the rest:
the transitive closure, the build order, and which projects a change
affects. Each project's sources are checked once per build, and the
projects that depend on it reuse that result. A workspace manifest at the
repository root runs any command across every member.

[Editions and migration](../../language/editions-and-migration.md) owns the
manifest format, including `package.nupp` replacing `nupp.lua`. A manifest key
this spec adds lands in that format, and both specs agree on it before
either changes the manifest.

## Background

Today a project is the directory `nupp` starts in. Every CLI command uses
the current directory as the root and has no `--root` flag
(`src/nupp/tools/cli/check.nupp`, `build.nupp`, `test.nupp`, `task.nupp`).
Projects share code in only one way: an include root that climbs out of
the project, such as `include = { "src", "../smithy-model/src" }`.
`env.nupp` accepts any string as an include root. This repository already
does it in `bench/serde-spike/traversal/nupp.lua`, `bench/native-runtime`
and `tests/core/guests`.

[smithy-nupp](https://github.com/nupp-lang/smithy-nupp) builds a 14-package
monorepo on top of that and shows what is missing:

- Its `scripts/bootstrap.sh` generates every package's `nupp.lua` from
  hand-written tables of transitive source roots. `smithy-codegen` lists
  the `src` of five other packages, and adding a dependency means editing
  those tables and regenerating.
- Each dependent compiles its dependencies' sources as its own, so
  `smithy-model` is checked again inside each of the 13 packages above it.
  Build state lives in each project's own `outDir/.nupp-state.json`, keyed
  by module name, so none of that work is shared. `NUPP_CACHE_DIR` shares
  only the header and format stores.
- The manifest has no test-only include. Test helper roots such as
  `../smithy-client/tests/helpers` sit in a package's normal include
  list, which puts them in its build too.
- `scripts/check-all.sh` hard-codes a dependency order and runs
  `cd packages/<pkg> && nupp check/build/test` for each package.

Two more problems apply to every project:

- A nested `nupp.lua` is not a boundary. The source walk skips only dot
  directories, the outDir and `cache/runtime-source`
  (`env.nupp` `listProjectFiles`). The project index always includes the
  root itself, so an outer project indexes the files of every nested
  project, and an outer project with no `include` compiles them too. This
  repository has more than 30 nested manifests under `bench/`,
  `tests/core/` and `tests/fixtures/`.
- The language server already treats the deepest `nupp.lua` as a file's
  project (`src/nupp/tools/lsp/init.nupp`). It gives each project every
  other open project as a search root, so editor imports resolve where the
  CLI's would fail.

## Requirements

- **R1** A project can depend on another Nupp project by path. The
  dependency's own project dependencies come with it, so a manifest lists
  only the projects it uses directly.
- **R2** One invocation checks each project's sources once. A dependent
  checks against the dependency's checked interface and does not recompile
  the dependency's sources as its own modules. A dependency that has not
  changed is not checked again.
- **R3** A project can declare dependencies that only its tests use,
  including test helper modules that another project publishes. They are
  not part of its build.
- **R4** A workspace manifest at the repository root names its member
  projects. `check`, `build`, `test` and `fmt` run at the workspace root
  cover every member in dependency order, and a flag selects members.
  Members that don't depend on each other can run in parallel.
- **R5** Run from inside a project, a command uses that project, so a
  command works from any subdirectory of a member.
- **R6** A directory that holds a `nupp.lua` belongs to that project. An
  enclosing project neither compiles nor indexes its files.
- **R7** A module name is unique across a project and its dependencies.
  A clash reports both files and the project each one belongs to.
- **R8** The language server resolves an import from a project only
  through that project's declared dependencies, the same way the CLI does.
- **R9** Existing single-project manifests and `../` include roots keep
  working unchanged. The new keys are not used in this repository's own
  manifests, or any manifest the pinned stage-zero image reads, until the
  pin moves to a release that knows them (AGENTS.md, "The stage-zero
  compiler").

## Design direction

The design task records the decisions. These are the proposals it starts
from. The examples show the proposed behavior, not what Nupp does today.
Error codes are written `NUPPxxxx` until the design assigns them.

The examples share one layout, a cut-down smithy-nupp:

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

### D1 Project dependencies

Add a dependency kind instead of a new top-level key. That puts Nupp
projects beside the existing C and LuaRocks dependency kinds and
works without a workspace. The dependency's key is the name the project
uses for it in diagnostics and on the command line. Its `path` is relative
to the declaring manifest.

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

Today the same client manifest has to list the source root of every
project in the closure, and smithy-nupp's `bootstrap.sh` generates it:

```lua
return { include = { "src", "../model/src", "../schema/src", "../http/src" }, build = { outDir = "build" } }
```

The validator rejects a path with no manifest, a cycle and a
self-dependency. Each error names the full chain:

```text
packages/client/nupp.lua: NUPPxxxx: dependency "http" has no nupp.lua at packages/htpp
packages/model/nupp.lua: NUPPxxxx: project dependency cycle: smithy-model -> smithy-schema -> smithy-model
packages/model/nupp.lua: NUPPxxxx: project "smithy-model" depends on itself through "model"
```

### D2 Visibility

A project imports modules from itself and its direct dependencies. A
transitive dependency is loaded at run time, but its modules can't be
imported unless the project declares it. In `packages/client`:

```nupp
module smithy.client

local schema = require("smithy.schema")    -- direct dependency: allowed
local request = require("smithy.http.request")
local shape = require("smithy.model.shape")  -- model comes only through schema
```

```text
src/smithy/client/init.nupp:5:15: NUPPxxxx: module "smithy.model.shape" belongs to
  project "smithy-model", which smithy-client does not depend on directly
  (it arrives through smithy-schema). Add it to dependencies to import it.
```

A module name that two projects in one closure both define is an error in
the project that brings them together:

```text
packages/client/nupp.lua: NUPPxxxx: module "smithy.util" is defined twice:
  packages/schema/src/smithy/util.nupp (smithy-schema)
  packages/http/src/smithy/util.nupp (smithy-http)
```

The design confirms or replaces this visibility rule.

### D3 Interface consumption

Each dependency is checked and built first, in its own outDir. A
dependent reads the dependency's checked interface (its exported types,
signatures and records) instead of compiling its sources again. The
design picks the artifact, either an existing state record or a new
interface file such as `build/.nupp-interface.buf`, and its cache key.

Checking `dynamic` with nothing built yet checks each project in its
closure once:

```text
$ cd packages/dynamic && nupp check
checked smithy-model    (12 modules)
checked smithy-http     (9 modules)
checked smithy-schema   (31 modules)
checked smithy-client   (18 modules)
checked smithy-dynamic  (7 modules)
```

A second run with no edits rechecks nothing. A private edit stops at the
edited project, and a change to an exported signature reaches its
dependents:

```text
$ $EDITOR packages/model/src/smithy/model/shape.nupp   # private function body
$ nupp check
checked smithy-model    (1 module)
up to date smithy-http, smithy-schema, smithy-client, smithy-dynamic

$ $EDITOR packages/model/src/smithy/model/shape.nupp   # exported signature
$ nupp check
checked smithy-model    (1 module)
checked smithy-schema   (4 modules importing smithy.model.shape)
up to date smithy-http, smithy-client, smithy-dynamic
```

`smithy-client` is up to date in the last run because the interface it
reads from `smithy-schema` did not change.

### D4 Test dependencies

`test.dependencies` takes the same entries as `dependencies` and applies
only to test suites. A project publishes test helpers through
`test.helpers`, and only projects that reach it through
`test.dependencies` can import those modules.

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
local transport = require("fakes.transport")   -- allowed in a test suite
```

```nupp
-- packages/dynamic/src/smithy/dynamic/init.nupp
local transport = require("fakes.transport")
```

```text
src/smithy/dynamic/init.nupp:3:19: NUPPxxxx: module "fakes.transport" is a test
  helper of smithy-client and can only be imported from smithy-dynamic's tests
```

Today smithy-nupp puts `../smithy-client/tests/helpers` in smithy-dynamic's
`include`, so the fakes are part of its build.

### D5 Workspace

A top-level `workspace` key names member directories by path or glob. A
member is a matched directory that holds a `nupp.lua`. A workspace root
can also be a project of its own. Here it is only a workspace with tasks:

```lua
-- smithy/nupp.lua
return {
   include = { "scripts" },
   workspace = {
      members = { "packages/*", "services/slice" }
   },
   tasks = {
      ["check-all"] = {
         description = "Check, build, and test every member",
         argv = { "nupp", "test" }
      }
   }
}
```

From the workspace root, `check`, `build`, `test` and `fmt` cover every
member in dependency order and run independent members in parallel:

```text
$ nupp test
ok    smithy-model     41 tests
ok    smithy-http      22 tests
ok    smithy-schema    63 tests
FAIL  smithy-client    1 of 35 tests failed (tests/clienttest.nupp:88)
skip  smithy-dynamic   depends on smithy-client, which failed
skip  slice            depends on smithy-dynamic, which was skipped
4 of 6 members passed; exit status 1
```

`--member` selects members and their dependencies, and `--affected`
selects members whose files, or whose dependencies' files, changed since
a revision:

```text
$ nupp check --member smithy-client
checked smithy-model, smithy-http, smithy-schema, smithy-client

$ git diff --name-only origin/main
packages/http/src/smithy/http/request.nupp
$ nupp test --affected origin/main
ok    smithy-http      22 tests
ok    smithy-client    35 tests
ok    smithy-dynamic   14 tests
ok    slice            6 tests
```

smithy-nupp's `check-all.sh`, with its fixed `PACKAGES` order and its
`cd packages/$pkg && nupp check && nupp build && nupp test` loop, becomes
`nupp check && nupp build && nupp test` at the root.

### D6 Discovery and boundaries

A command walks up from the current directory to the nearest `nupp.lua`,
and `--root DIR` overrides the walk on every command, as `nupp lsp` already
allows. From a workspace root, a command runs across the members:

```text
$ cd packages/client/src/smithy/client
$ nupp check                      # project: packages/client
$ nupp test --root ../../../../model   # project: packages/model
$ cd ~/smithy && nupp check       # workspace: all six members
```

A directory with its own `nupp.lua` is a project boundary. An enclosing
project skips it while walking sources and building its index, whether or
not it is a workspace member:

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

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_workspaces_boundaries["workspaces-boundaries Stop at nested manifests"]
    workspaces_boundaries["workspaces-boundaries Stop at nested manifests"]
  end
  subgraph phase_workspaces_model["workspaces-model Build the workspace project model"]
    workspaces_design["workspaces-design Record the workspace design decisions"]
    workspaces_project_deps["workspaces-project-deps Add kind = project dependencies"]
    workspaces_interface_store["workspaces-interface-store Store dependency interfaces"]
    workspaces_visibility["workspaces-visibility Enforce import visibility across projects"]
    workspaces_discovery["workspaces-discovery Find the project from any subdirectory"]
  end
  subgraph phase_workspaces_delivery["workspaces-delivery Compose projects, test a monorepo and make workspaces usable"]
    workspaces_test_deps["workspaces-test-deps Add test-only dependencies"]
    workspaces_members["workspaces-members Add the workspace manifest and fan-out"]
    workspaces_monorepo_fixture["workspaces-monorepo-fixture Test a monorepo modeled on smithy-nupp"]
    workspaces_lsp["workspaces-lsp Resolve editor imports through declared dependencies"]
    workspaces_docs["workspaces-docs Document workspaces and project dependencies"]
  end
  workspaces_boundaries --> workspaces_design
  workspaces_design --> workspaces_project_deps
  workspaces_project_deps --> workspaces_interface_store
  workspaces_interface_store --> workspaces_visibility
  workspaces_design --> workspaces_discovery
  workspaces_visibility --> workspaces_test_deps
  workspaces_discovery --> workspaces_test_deps
  workspaces_test_deps --> workspaces_members
  workspaces_members --> workspaces_monorepo_fixture
  workspaces_monorepo_fixture --> workspaces_lsp
  workspaces_monorepo_fixture --> workspaces_docs
```
<!-- /task-graph -->

## Tasks

- [x] `workspaces-boundaries` Stop at nested manifests (**PHASE**)
  - The source walk and the project index skip any subdirectory that
    holds its own `nupp.lua`. Tests cover an outer project with no
    `include` and one whose include root contains a nested project.
  - An include root inside another project, such as `../model/src`, is
    still walked as before.
  - This repository's root build and check source sets are unchanged,
    or the PR lists each file that leaves them and why.
- [x] `workspaces-model` Build the workspace project model (**PHASE**)
  - [x] `workspaces-design` Record the workspace design decisions
    - A `design.md` beside this spec resolves D1 to D6, including the D3
      interface artifact and its cache key, the D2 visibility rule, and the
      exact error codes and messages for each D1 failure.
    - It shows the smithy-nupp layout written in the new manifests, and says
      which parts of its `bootstrap.sh` and `check-all.sh` the design
      replaces.
    - It describes how the new keys ship under the pinned-image rule in R9.
    - Each example under Design direction is either confirmed or rewritten to
      match the decision, including real codes in place of `NUPPxxxx`.
  - [x] `workspaces-foundations` Build the project model (**PARALLEL**)
    - [x] `workspaces-project-graph` Resolve project dependencies
      - [x] `workspaces-project-deps` Add `kind = "project"` dependencies
        - Door: one-way: the manifest dependency kind `kind = "project"`
          and the codes `NUPP0007` and `NUPP0008` are public surface that
          smithy-nupp's manifests and tooling will rely on, and no existing
          key or code covers them.
        - The manifest validator accepts the new dependency kind and rejects
          a missing manifest, a cycle and a self-dependency with the codes
          the design names. Tests cover each case.
        - A three-project chain `a -> b -> c` resolves in that order, and `a`
          does not list `c`.
        - A project with no project dependencies has the same source set and
          build state as before.
        - A repository test fails when the root `nupp.lua` or any manifest
          the stage-zero image or `nupp fixpoint` reads uses `workspace`,
          `test.dependencies`, `test.helpers` or `kind = "project"` while
          `STAGE0_IMAGE_TAG` predates the release that adds them, and its
          message names the tag the pin must reach.
      - [x] `workspaces-interface-check` Check dependents against the interface
        - [x] `workspaces-interface-store` Store dependency interfaces
          - Checking `a` checks `b` and `c` once each. The `b` and `c`
            sources are not compiled as `a`'s modules, and a second run with
            no edits rechecks nothing.
          - An edit to a private function body in `c` does not recheck `a`.
            An edit to an exported signature in `c` does.
        - [x] `workspaces-visibility` Enforce import visibility across projects
          - Door: one-way: the import visibility rule and the code
            `NUPP2103` decide which imports compile, and smithy-nupp's
            manifests will rely on them; no existing rule or code covers it.
          - Importing a module from an undeclared transitive dependency fails
            as the design specifies.
          - A module name defined in both `a` and `c` reports both paths and
            both project names.
    - [x] `workspaces-discovery` Find the project from any subdirectory
      - Door: one-way: `--root DIR` is a new flag on every project command,
        and the nearest-manifest rule changes which root each command picks;
        smithy-nupp's scripts will call commands from member directories,
        and no existing flag sets the root.
      - `check`, `build`, `test`, `run`, `task`, `fmt`, `clean`, `lints` and
        `doc` run from a subdirectory use the nearest `nupp.lua` above it.
        Without one they keep today's no-manifest behavior.
      - Every one of those commands accepts `--root DIR`, and the CLI
        reference documents it.
- [ ] `workspaces-delivery` Compose projects, test a monorepo and make workspaces usable (**PHASE**)
  - [ ] `workspaces-composition` Compose projects
    - [ ] `workspaces-test-deps` Add test-only dependencies
      - Door: one-way: the manifest keys `test.dependencies` and
        `test.helpers` are public surface that smithy-nupp's shared test
        helpers will rely on, and no existing key covers them.
      - A suite imports a module from `test.dependencies` and from another
        project's published test helpers. `nupp build` and `nupp check` of
        that project do not.
      - A test helper module is not reachable from a project that lists its
        owner only in `dependencies`.
    - [ ] `workspaces-members` Add the workspace manifest and fan-out
      - Door: one-way: the top-level `workspace` key and the `--member` and
        `--affected` flags are public surface that smithy-nupp's root
        manifest and CI will rely on, and no existing key or flag covers
        them.
      - At a workspace root, `nupp check`, `build`, `test` and `fmt` cover
        every member in dependency order, run independent members in
        parallel, and print a per-member result line and a combined exit
        status.
      - `--member NAME` limits a run to the named members and their
        dependencies. `--affected REV` limits it to members whose files, or
        whose dependencies' files, changed since `REV`.
      - A glob that matches a directory without `nupp.lua` is ignored. A
        dependency path outside the workspace still works.
  - [ ] `workspaces-monorepo-fixture` Test a monorepo modeled on smithy-nupp
    - A checked-in fixture with at least five members, a diamond
      dependency, shared test helpers and a member outside the root
      `packages/` glob passes `nupp check`, `build` and `test` from the
      workspace root and from inside a member.
    - The test records that each member is checked once per root run.
  - [ ] `workspaces-adoption` Make workspaces usable (**PARALLEL**)
    - [ ] `workspaces-lsp` Resolve editor imports through declared dependencies
      - In an editor workspace holding the `a -> b -> c` fixture, go-to
        definition from `a` into `b` works. An import of an undeclared
        project's module reports the CLI's diagnostic.
      - Opening a file in a workspace member uses the member's manifest for
        lint levels and strictness.
    - [ ] `workspaces-docs` Document workspaces and project dependencies
      - `docs/learn/projects/workspaces.md` covers project dependencies, test
        dependencies, workspaces, discovery and member selection, and links
        to the build guide and the manifest reference.
      - The language server guide's "A workspace of packages" section matches
        the new resolution rule.
      - Each page has runnable examples for its section, taken from the
        monorepo fixture where one exists. Each diagnostic code has an
        example in `docs/reference/diagnostics.md`.
