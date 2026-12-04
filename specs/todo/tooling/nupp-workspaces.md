---
repo: nupp
category: Tooling
---

# Workspaces and project dependencies

One repository can hold several Nupp projects that depend on each other. A
project names the sibling projects it uses, and Nupp works out the rest:
the transitive closure, the build order, and which projects a change
affects. Each project's sources are checked once per build, and the
projects that depend on it reuse that result. A workspace manifest at the
repository root runs any command across every member.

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
  `tests/core/` and `native/crates/vm/tests/`.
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
from:

- **D1 Project dependencies.** Add a dependency kind instead of a new
  top-level key: `dependencies = { model = { kind = "project", path =
  "../smithy-model" } }`. That puts Nupp projects beside the existing C,
  Cargo and LuaRocks dependency kinds and needs no workspace. Reject a
  path with no `nupp.lua`, a dependency cycle, and a project that depends
  on itself, naming the whole chain in each error.
- **D2 Visibility.** A project imports modules from itself and its direct
  dependencies. Transitive dependencies are loaded at run time but can't be
  imported unless they are declared. The design confirms or replaces this
  rule.
- **D3 Interface consumption.** A dependency is built first in its own
  outDir. A dependent reads the dependency's recorded module headers
  instead of its sources. The design picks the artifact, either an
  existing state record or a new interface file, and its invalidation key.
- **D4 Test dependencies.** Add `test.dependencies` with the same entries
  as D1. A project publishes test helpers through a declared root, such as
  `test.helpers = { "tests/helpers" }`, which only `test.dependencies` can
  reach.
- **D5 Workspace.** Add a top-level `workspace = { members = { "packages/*",
  "services/slice" } }`. A workspace root may also be a project. Members are
  the directories its globs match that hold a `nupp.lua`. Add `--member
  NAME` (repeatable) and `--affected REV` to the fan-out commands.
- **D6 Discovery.** A command walks up from the current directory to the
  nearest `nupp.lua`. From a workspace root it runs across the members.
  Keep a single `--root DIR` flag that every command accepts, as `nupp lsp`
  does today.

## Tasks

- [ ] `workspaces-design` Record the workspace design decisions
  - A `design.md` beside this spec resolves D1 to D6, including the D3
    interface artifact and its cache key, the D2 visibility rule, and the
    exact error codes and messages for each D1 failure.
  - It shows the smithy-nupp layout written in the new manifests, and says
    which parts of its `bootstrap.sh` and `check-all.sh` the design
    replaces.
  - It describes how the new keys ship under the pinned-image rule in R9.
- [ ] `workspaces-foundations` Build the project model (**PARALLEL**)
  - [ ] `workspaces-project-graph` Resolve project dependencies
    - [ ] `workspaces-project-deps` Add `kind = "project"` dependencies
      - The manifest validator accepts the new dependency kind and rejects
        a missing manifest, a cycle and a self-dependency with the codes
        the design names. Tests cover each case.
      - A three-project chain `a -> b -> c` resolves in that order, and `a`
        does not list `c`.
      - A project with no project dependencies has the same source set and
        build state as before.
    - [ ] `workspaces-interface-check` Check dependents against the interface
      - Checking `a` checks `b` and `c` once each. The `b` and `c` sources
        are not compiled as `a`'s modules, and a second run with no edits
        rechecks nothing.
      - An edit to a private function body in `c` does not recheck `a`. An
        edit to an exported signature in `c` does.
      - Importing a module from an undeclared transitive dependency fails
        as the design specifies.
      - A module name defined in both `a` and `c` reports both paths and
        both project names.
  - [ ] `workspaces-boundaries` Stop at nested manifests
    - The source walk and the project index skip any subdirectory that
      holds its own `nupp.lua`. Tests cover an outer project with no
      `include` and one whose include root contains a nested project.
    - This repository's root build and check source sets are unchanged,
      or the PR lists each file that leaves them and why.
  - [ ] `workspaces-discovery` Find the project from any subdirectory
    - `check`, `build`, `test`, `run`, `task`, `fmt`, `clean`, `lints` and
      `doc` run from a subdirectory use the nearest `nupp.lua` above it.
      Without one they keep today's no-manifest behavior.
    - Every one of those commands accepts `--root DIR`, and the CLI
      reference documents it.
- [ ] `workspaces-composition` Compose projects (**PARALLEL**)
  - [ ] `workspaces-test-deps` Add test-only dependencies
    - A suite imports a module from `test.dependencies` and from another
      project's published test helpers. `nupp build` and `nupp check` of
      that project do not.
    - A test helper module is not reachable from a project that lists its
      owner only in `dependencies`.
  - [ ] `workspaces-members` Add the workspace manifest and fan-out
    - At a workspace root, `nupp check`, `build`, `test` and `fmt` cover
      every member in dependency order, run independent members in
      parallel, and print a per-member result line and a combined exit
      status.
    - `--member NAME` limits a run to the named members and their
      dependencies. `--affected REV` limits it to members whose files, or
      whose dependencies' files, changed since `REV`.
    - A glob that matches a directory without `nupp.lua` is ignored. A
      dependency path outside the workspace still works.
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
  - [ ] `workspaces-monorepo-fixture` Test a monorepo modeled on smithy-nupp
    - A checked-in fixture with at least five members, a diamond
      dependency, shared test helpers and a member outside the root
      `packages/` glob passes `nupp check`, `build` and `test` from the
      workspace root and from inside a member.
    - The test records that each member is checked once per root run.
