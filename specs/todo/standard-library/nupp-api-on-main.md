---
category: Standard library
projected: true
---

# Nupp APIs on main

## Design

The public API batches through A41 are on `core-dev`, and the
[native runtime receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
records acceptance of the integrated engine. Changes after the branch
split are part of [main promotion](../../done/planning/rewrite-nupp.md#tasks). The
tasks below finish the last caller and reference updates, then check the
browser packages.

The [command-line application guide](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/docs/learn/projects/command-line-applications.md)
documents the shipped `io.cli` API and replaces its implementation proposal.
Current examples use `io.gpu` for GPU access, `events` for typed events,
`bytes` and `bytes.span` for byte storage and views, and `coroutine` for task
scopes and workers. The completed records use the names from each migration.

### Admission rule

Use the [Nupp language contract](../language/nupp-language-contract.md#requirements).
Check each change against the [library inventory](../../design/standard-library/nupp-library-inventory.md).
Require a Nupp use case for each public entry. Keep familiar names when
semantics fit and consolidate equivalent aliases. Test documented Nupp
results, errors and resource lifetimes. A missing Lua entry creates no task.

Settle the public name and behavior before moving callers. Reuse
portable Nupp implementations and shared checker behavior. Changes to
engine representation, parking, ownership or numeric semantics belong
to the runtime or language spec that owns the behavior. Keep each
change usable with the pinned compiler, and update its callers,
declarations, documentation and relevant compatibility tests together.

### A39 filesystem mutations and temporary names

The public filesystem surface is `os` and `io.File`, including pathname
mutations and temporary-file ownership. The
[filesystem follow-up](os-filesystem.md#tasks) owns streaming
glob and any remaining pinned-compiler cleanup.

### Remaining work

- [Direct module exports](nupp-direct-module-exports.md#tasks) owns the
  live assembled-namespace inventory.
- [Patterns](nupp-text-patterns.md#tasks) owns shared parsing, checking,
  the matcher and its specialization.
- The browser checks below are for the current packaged compiler and
  application, including rewrite-only callers.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_public_api_callers_and_reference["public-api-callers-and-reference Move the table builder callers and update the API reference"]
    public_api_table_builder["public-api-table-builder Move eligible CLI table builder callers to the public constructor"]
    public_api_reference["public-api-reference Update the public API reference for shipped behavior"]
  end
  subgraph phase_public_api_independent_checks["public-api-independent-checks Verify independent public API surfaces"]
    public_api_browser_start["public-api-browser-start Confirm a browser runtime has landed"]
    public_api_browser_lookup["public-api-browser-lookup Verify declaration lookup in the embedded browser compiler"]
    public_api_browser_bindings["public-api-browser-bindings Verify clock and worker bindings in browser packages"]
  end
  public_api_table_builder --> public_api_browser_start
  public_api_reference --> public_api_browser_start
  public_api_browser_start --> public_api_browser_lookup
  public_api_browser_start --> public_api_browser_bindings
```
<!-- /task-graph -->

## Tasks

- [x] `public-api-callers-and-reference` Move the table builder callers and update the API reference (**PARALLEL**) (**PHASE**)
  - [x] `public-api-table-builder` Move eligible CLI table builder callers to the public constructor
    - Compiler and tool callers that the pinned compiler can build use the public `io.cli.table` constructor, and one table builder implementation remains.
  - [x] `public-api-reference` Update the public API reference for shipped behavior
    - The API reference's examples and its Differences from Lua section match `core-dev`, and behavior not yet shipped is described only in its owning spec.
- [ ] `public-api-independent-checks` Verify independent public API surfaces (**PHASE**)
  - [ ] `public-api-browser-start` Confirm a browser runtime has landed (**MANUAL**)
    - `core-dev` builds a browser package that runs the native core, and a person confirms on the phase PR that the browser checks may start.
  - [ ] `public-api-browser-checks` Check the browser packages (**PARALLEL**)
    - [ ] `public-api-browser-lookup` Verify declaration lookup in the embedded browser compiler
      - A browser integration test sends a compiler request to the current packaged compiler in the browser application and shows that carried imports and the UUID example resolve to the current namespaces.
    - [ ] `public-api-browser-bindings` Verify clock and worker bindings in browser packages
      - A browser integration test runs the current browser artifact with a real worker and shows clock and worker resources are carried, independent of metadata and doc example changes.
