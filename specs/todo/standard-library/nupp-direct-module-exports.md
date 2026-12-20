---
category: Standard library
projected: true
---

# Remaining direct module exports

## Design

Use direct declarations for ordinary namespaces. Retain real exported
values when their identity, initialization, shared state, callability
or dynamic keys matter. A retained entry records its consumers, the
behavior that needs the value and the tests that protect it.

At [`core-dev` b0b437c80](https://github.com/nupp-lang/nupp/tree/b0b437c80307f3096088327b9a77b3abe4f27331),
198 source modules contain a line beginning with `export =`.
Nupp `main` at `07a2b3160` has 225. These counts include
legitimate retained values. Of the old per-file task entries,
10 paths are absent on the core branch and 6
still exist but have no such export.

Use [the existing converter](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/tools/moduleexports.nupp)
and its LSP action. Preserve binding identity, nominal types, public names,
tool discovery, lazy or ordered initialization and provider behavior.
In particular, the A30 target-binding aliases must preserve the exact
selected value. Do not synthesize forwarding wrappers to satisfy a source
pattern. Refresh the inventory at the working revision before converting
a file. New modules join the inventory after a binding and identity audit.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_direct_export_groundwork["direct-export-groundwork Prepare the converter and inventory and convert record containers"]
    direct_export_converter["direct-export-converter Improve the shared direct-export converter"]
    direct_export_binding_identity["direct-export-binding-identity Preserve binding identity across direct export conversion"]
    direct_export_ledger["direct-export-ledger Refresh and reconcile the export ledger"]
    direct_export_classification["direct-export-classification Classify remaining exported values and providers"]
    direct_export_record_containers["direct-export-record-containers Convert record-shaped namespace containers"]
  end
  subgraph phase_direct_export_conversion["direct-export-conversion Convert the module families and guard new exports"]
    direct_export_compiler_checker["direct-export-compiler-checker Reconcile the checker, type, comptime and syntax namespaces"]
    direct_export_compiler_rest["direct-export-compiler-rest Reconcile the other compiler namespaces"]
    direct_export_cli["direct-export-cli Reconcile CLI command namespaces"]
    direct_export_tools_rest["direct-export-tools-rest Reconcile the other tool namespaces"]
    direct_export_runtime_core["direct-export-runtime-core Reconcile the runtime namespaces"]
    direct_export_runtime_rest["direct-export-runtime-rest Reconcile the library and other namespaces"]
    direct_export_guard["direct-export-guard Add a guard for new assembled namespace exports"]
  end
  direct_export_converter --> direct_export_binding_identity
  direct_export_ledger --> direct_export_classification
  direct_export_binding_identity --> direct_export_record_containers
  direct_export_classification --> direct_export_record_containers
  direct_export_record_containers --> direct_export_compiler_checker
  direct_export_compiler_checker --> direct_export_compiler_rest
  direct_export_record_containers --> direct_export_cli
  direct_export_cli --> direct_export_tools_rest
  direct_export_record_containers --> direct_export_runtime_core
  direct_export_runtime_core --> direct_export_runtime_rest
  direct_export_compiler_rest --> direct_export_guard
  direct_export_tools_rest --> direct_export_guard
  direct_export_runtime_rest --> direct_export_guard
```
<!-- /task-graph -->

## Tasks

- [x] `direct-export-groundwork` Prepare the converter and inventory and convert record containers (**PHASE**)
  - [x] `direct-export-preparation` Prepare converter and inventory independently (**PARALLEL**)
    - [x] `direct-export-tooling` Improve the converter and preserve binding identity
      - [x] `direct-export-converter` Improve the shared direct-export converter
        - Use the same transformation in the LSP action and repository tool. Cover cases that actually remain in the current inventory.
      - [x] `direct-export-binding-identity` Preserve binding identity across direct export conversion
        - Check recursive functions, nested and generic scopes, captured values and private collisions. Return a precise refusal when identity cannot be preserved.
    - [x] `direct-export-value-inventory` Refresh and classify the export inventory
      - [x] `direct-export-ledger` Refresh and reconcile the export ledger
        - The [export inventory](../../design/direct-module-export-inventory.md) lists exactly the files under `src/` that still have a line beginning with `export =`, with deleted and already converted files removed.
      - [x] `direct-export-classification` Classify remaining exported values and providers
        - Each entry in the [export inventory](../../design/direct-module-export-inventory.md) is marked either remaining or retained, and each retained entry names its kind (true alias, mutable or callable value, or dynamic registry), its consumers and the test that protects its identity.
  - [x] `direct-export-record-containers` Convert record-shaped namespace containers
    - Separate namespace containers from public instantiated types and constructors. Validate nominal identity and checked callers.
- [ ] `direct-export-conversion` Convert the module families and guard new exports (**PHASE**)
  - [ ] `direct-module-export-batches` Convert independently validated module families (**PARALLEL**)
    - [ ] `direct-export-compiler` Reconcile compiler namespaces
      - [ ] `direct-export-compiler-checker` Reconcile the checker, type, comptime and syntax namespaces
        - No file under `src/nupp/compiler/check/`, `src/nupp/compiler/types/`, `src/nupp/compiler/comptime/` or `src/nupp/compiler/syntax/` has a line beginning with `export =` unless the inventory marks it retained.
        - Binder, type and retained interface identity are preserved, and the checker and compiler build and pass their tests.
      - [ ] `direct-export-compiler-rest` Reconcile the other compiler namespaces
        - No file under `src/nupp/compiler/` has a line beginning with `export =` unless the inventory marks it retained.
        - Binder, type and retained interface identity are preserved, and the checker and compiler build and pass their tests.
    - [x] `direct-export-tools` Reconcile CLI and tool namespaces
      - [x] `direct-export-cli` Reconcile CLI command namespaces
        - No file under `src/nupp/tools/cli/` has a line beginning with `export =` unless the inventory marks it retained.
        - Command descriptors and discovery are preserved, and `tests/tools/cli/clitest.lua` passes.
      - [x] `direct-export-tools-rest` Reconcile the other tool namespaces
        - No file under `src/nupp/tools/` outside `src/nupp/tools/cli/` has a line beginning with `export =` unless the inventory marks it retained.
        - LSP, doc, build and tool initialization are preserved, and the tests under `tests/tools/` pass.
    - [ ] `direct-export-runtime` Reconcile library, runtime and provider namespaces
      - [ ] `direct-export-runtime-core` Reconcile the runtime namespaces
        - No file under `src/nupp/runtime/` has a line beginning with `export =` unless the inventory marks it retained.
        - Nominal, callable and target provider identity are preserved, and the native, browser and library tests for the changed modules pass.
      - [ ] `direct-export-runtime-rest` Reconcile the library and other namespaces
        - No file under `src/` outside `src/nupp/compiler/` and `src/nupp/tools/` has a line beginning with `export =` unless the inventory marks it retained.
        - Nominal, callable and target provider identity are preserved, and the native, browser and library tests for the changed modules pass.
  - [ ] `direct-export-guard` Add a guard for new assembled namespace exports
    - The inventory lists only files that still use `export =`, each marked as retained.
    - A check that CI runs fails when a file not marked retained in the inventory has a line beginning with `export =`, and passes on the current tree.

## Remaining file inventory

See the [export inventory](../../design/direct-module-export-inventory.md).
