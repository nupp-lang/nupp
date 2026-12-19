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
        - This spec's `## Remaining file inventory` lists exactly the files under `src/` that still have a line beginning with `export =`, with deleted and already converted files removed.
      - [x] `direct-export-classification` Classify remaining exported values and providers
        - Each entry in this spec's `## Remaining file inventory` is marked either remaining or retained, and each retained entry names its kind (true alias, mutable or callable value, or dynamic registry), its consumers and the test that protects its identity.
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
    - [ ] `direct-export-tools` Reconcile CLI and tool namespaces
      - [ ] `direct-export-cli` Reconcile CLI command namespaces
        - No file under `src/nupp/tools/cli/` has a line beginning with `export =` unless the inventory marks it retained.
        - Command descriptors and discovery are preserved, and `tests/tools/cli/clitest.lua` passes.
      - [ ] `direct-export-tools-rest` Reconcile the other tool namespaces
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

Entries marked remaining are ordinary namespaces or descriptors that still need
a binding audit before conversion. Retained entries rely on the existing module
value's identity or behavior. Keep this list in lockstep with source when
converting a module.

- `src/assert.nupp` — retained, callable value. The global and `require("assert")` share the helper table and its call metamethod. Protected by `asserttest.theCallableIsTheGlobalAndRequiredModule`.
- `src/debug/internal/clock.nupp` — retained, callable value. `debug.log` calls the selected clock value directly to cache its timestamps. Protected by `logtest.theTimestampIsCachedToTheSecond`.
- `src/events.nupp` — remaining.
- `src/io/cli.nupp` — remaining.
- `src/io/internal/process/init.nupp` — remaining.
- `src/nupp/bench/internal/statistics.nupp` — remaining.
- `src/nupp/codec/json/aot.nupp` — remaining.
- `src/nupp/codec/json/provider.nupp` — retained, true alias. JSON value and compiled serde consumers use the original portable codec provider and its shared markers. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/compiler/analysis.nupp` — remaining.
- `src/nupp/compiler/annotatedlua.nupp` — remaining.
- `src/nupp/compiler/annotations.nupp` — remaining.
- `src/nupp/compiler/aot/target.nupp` — remaining.
- `src/nupp/compiler/apiidentity.nupp` — remaining.
- `src/nupp/compiler/builtinextensions.nupp` — remaining.
- `src/nupp/compiler/bundled.nupp` — remaining.
- `src/nupp/compiler/bundledlist.nupp` — remaining.
- `src/nupp/compiler/check/callexpr.nupp` — remaining.
- `src/nupp/compiler/check/derive.nupp` — remaining.
- `src/nupp/compiler/check/expr.nupp` — remaining.
- `src/nupp/compiler/check/init.nupp` — remaining.
- `src/nupp/compiler/check/receiverintrinsics.nupp` — remaining.
- `src/nupp/compiler/check/surfaces.nupp` — remaining.
- `src/nupp/compiler/cinterop/cdecl.nupp` — retained, true alias. C header importers use the same model table extended with declaration operations. Protected by `cdecltest.declarationFunctionsExtendTheModelTableInPlace`.
- `src/nupp/compiler/cinterop/model.nupp` — retained, mutable value. `nupp.compiler.cinterop.cdecl` installs its declaration operations into this exact table. Protected by `cdecltest.declarationFunctionsExtendTheModelTableInPlace`.
- `src/nupp/compiler/comptime/materialize/codec.nupp` — remaining.
- `src/nupp/compiler/constructors.nupp` — remaining.
- `src/nupp/compiler/hash.nupp` — remaining.
- `src/nupp/compiler/hostservices.nupp` — remaining.
- `src/nupp/compiler/init.nupp` — remaining.
- `src/nupp/compiler/lints.nupp` — remaining.
- `src/nupp/compiler/native.nupp` — remaining.
- `src/nupp/compiler/process.nupp` — remaining.
- `src/nupp/compiler/project/env.nupp` — remaining.
- `src/nupp/compiler/project/fingerprint.nupp` — remaining.
- `src/nupp/compiler/project/preludecache.nupp` — remaining.
- `src/nupp/compiler/project/projectconfig.nupp` — remaining.
- `src/nupp/compiler/runtime/extensions.nupp` — remaining.
- `src/nupp/compiler/s0/allocate.nupp` — remaining.
- `src/nupp/compiler/s0/allocationcheck.nupp` — remaining.
- `src/nupp/compiler/s0/arm64.nupp` — remaining.
- `src/nupp/compiler/s0/arm64target.nupp` — remaining.
- `src/nupp/compiler/s0/ir.nupp` — remaining.
- `src/nupp/compiler/s0/link.nupp` — remaining.
- `src/nupp/compiler/s0/literal.nupp` — remaining.
- `src/nupp/compiler/s0/nativegraph.nupp` — remaining.
- `src/nupp/compiler/s0/oracle.nupp` — remaining.
- `src/nupp/compiler/s0/reader.nupp` — remaining.
- `src/nupp/compiler/s0/select.nupp` — remaining.
- `src/nupp/compiler/shellsyntax.nupp` — remaining.
- `src/nupp/compiler/stable.nupp` — retained, callable value. Checker and build caches invoke the memoization formatter directly. Protected by `cachestamptest.stableTextDoesNotDependOnCollidingKeyInsertionOrder`.
- `src/nupp/compiler/syntax/cst.nupp` — remaining.
- `src/nupp/compiler/syntax/docsyntax.nupp` — remaining.
- `src/nupp/compiler/syntax/filedirectives.nupp` — remaining.
- `src/nupp/compiler/syntax/lexer.nupp` — remaining.
- `src/nupp/compiler/targetprofile.nupp` — remaining.
- `src/nupp/compiler/types/associated.nupp` — remaining.
- `src/nupp/compiler/types/generics.nupp` — remaining.
- `src/nupp/compiler/types/init.nupp` — remaining.
- `src/nupp/compiler/types/members.nupp` — remaining.
- `src/nupp/compiler/types/predicate.nupp` — remaining.
- `src/nupp/compiler/types/relations.nupp` — remaining.
- `src/nupp/compiler/workerchannel.nupp` — remaining.
- `src/nupp/derive.nupp` — remaining.
- `src/nupp/digest/internal/streaming.nupp` — remaining.
- `src/nupp/gpu/operations.nupp` — remaining.
- `src/nupp/gpu/types.nupp` — remaining.
- `src/nupp/io/http/init.nupp` — remaining.
- `src/nupp/io/net/internal.nupp` — retained, dynamic registry. The network stream implementation installs the handle accessor that TLS subsequently reads from the same table. Protected by `tlstest.aVerifiedHandshakeCarriesBytesBothWays`.
- `src/nupp/io/path/pathtext.nupp` — remaining.
- `src/nupp/io/path/provider.nupp` — retained, true alias. `nupp.io.path` shares the selected environmental path provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/io/uri/provider.nupp` — retained, true alias. `nupp.io.uri` shares the selected URI parser by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/mem/span.nupp` — remaining.
- `src/nupp/runtime/bindings/entropy.nupp` — retained, true alias. `nupp.runtime.entropy` uses the selected entropy provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/files.nupp` — retained, true alias. `io.internal.files` and `io.internal.portablefile` use the selected file provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/gpu.nupp` — retained, true alias. `io.gpu` loads the selected GPU provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/host.nupp` — retained, true alias. `os.host` uses the selected host-services provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/http.nupp` — retained, true alias. `nupp.io.http` uses the selected HTTP transport by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/suspension.nupp` — retained, true alias. `nupp.suspension.selected` shares the selected provider with the suspension facade and host API by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bindings/system.nupp` — retained, true alias. `nupp.runtime.system` uses the selected system provider by identity. Protected by `providerconformancetest.targetBindingsReturnTheSelectedProviderByIdentity`.
- `src/nupp/runtime/bitops.nupp` — retained, true alias. Compiler and standard library consumers use the built-in `bit` table directly. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/browser/crc.nupp` — remaining.
- `src/nupp/runtime/browser/crypto.nupp` — remaining.
- `src/nupp/runtime/browser/effects.nupp` — remaining.
- `src/nupp/runtime/browser/host.nupp` — remaining.
- `src/nupp/runtime/browser/hostwire.nupp` — remaining.
- `src/nupp/runtime/browser/http.nupp` — remaining.
- `src/nupp/runtime/browser/memory.nupp` — retained, true alias. Browser HTTP, files and GPU borrow memory through the active guest transport, including its installed lease bookkeeping. Protected by `hostfacadestest.browserMemoryIsTheActiveGuestTransport`.
- `src/nupp/runtime/browser/path.nupp` — remaining.
- `src/nupp/runtime/browser/suspension.nupp` — remaining.
- `src/nupp/runtime/browser/time.nupp` — remaining.
- `src/nupp/runtime/browser/uri.nupp` — remaining.
- `src/nupp/runtime/browser/workers.nupp` — remaining.
- `src/nupp/runtime/coveragecounter.nupp` — retained, mutable value. Probe writes use the dynamic file and site metatables read by the test runner. Protected by `coveragetest.theCountersModuleCountsWhereTheRunnerReads`.
- `src/nupp/runtime/hotreload.nupp` — remaining.
- `src/nupp/runtime/native.nupp` — remaining.
- `src/nupp/runtime/provider/bufferfallback.nupp` — retained, dynamic registry. The VM maps the native-buffer module onto an open empty table so optional hooks select the checked buffer path. Protected by `bufferapitest`.
- `src/nupp/runtime/provider/checksum.nupp` — retained, dynamic registry. The checksum facade loads the provider and retains dynamically keyed algorithm descriptors. Protected by `digestprovidertest.builtinChecksumProviderRetainsCanonicalDescriptors`.
- `src/nupp/runtime/provider/corelogclock.nupp` — retained, callable value. Core-built logging calls the clock function directly for timestamps. Protected by `corewarnlogtest.currentLoggerRetainsTimestampControls`.
- `src/nupp/runtime/provider/coreuri.nupp` — remaining.
- `src/nupp/runtime/provider/digest.nupp` — retained, dynamic registry. The digest facade retains the provider and its canonical algorithm descriptors across operations. Protected by `digestprovidertest.builtinDigestProviderRetainsCanonicalDescriptors`.
- `src/nupp/runtime/provider/lunajson.nupp` — remaining.
- `src/nupp/runtime/provider/mac.nupp` — retained, dynamic registry. The MAC facade retains the keyed provider catalog across operations. Protected by `digestprovidertest.checksumAndMacRetainCatalogsDuringOperations`.
- `src/nupp/runtime/provider/nativecompression.nupp` — retained, dynamic registry. The compression facade resolves and retains the catalog of native format instances. Protected by `compressionprovidertest.targetBindingRetainsCatalogWithoutDiscovery`.
- `src/nupp/runtime/provider/nativecrc.nupp` — retained, true alias. The native CRC facility receives the exact selected C symbol namespace. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/provider/nativegpu.nupp` — remaining.
- `src/nupp/runtime/provider/nativehost.nupp` — remaining.
- `src/nupp/runtime/provider/nativehttp.nupp` — remaining.
- `src/nupp/runtime/provider/nativenet.nupp` — remaining.
- `src/nupp/runtime/provider/nativeprocess.nupp` — remaining.
- `src/nupp/runtime/provider/nativesqlite.nupp` — remaining.
- `src/nupp/runtime/provider/nativetime.nupp` — retained, mutable value. The scheduler and core-clock facade share one timer provider instance, including its pending wakeups. Protected by `timerstest.timeSelectsTheRustBaseProvider`.
- `src/nupp/runtime/provider/nativetls.nupp` — remaining.
- `src/nupp/runtime/provider/nativeuri.nupp` — remaining.
- `src/nupp/runtime/provider/scalarbitops.nupp` — remaining.
- `src/nupp/runtime/provider/suspension.nupp` — retained, true alias. The native suspension binding reuses the internal provider and its handler registrations. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/provider/workers.nupp` — remaining.
- `src/nupp/runtime/structvalue.nupp` — retained, true alias. Struct lowering uses the selected memory representation's exact struct constructor table. Protected by `providerconformancetest.directAliasesKeepTheProviderObject`.
- `src/nupp/runtime/uuidprovider.nupp` — retained, true alias. The UUID facade loads the selected provider once and calls its original operations. Protected by `hostfacadestest.hostAndVmBindingsSelectTheTargetImplementationOnce`.
- `src/nupp/serde/internal/valuebuilder.nupp` — remaining.
- `src/nupp/suspension/host.nupp` — remaining.
- `src/nupp/suspension/init.nupp` — remaining.
- `src/nupp/tasks.nupp` — remaining.
- `src/nupp/tools/build/deps.nupp` — remaining.
- `src/nupp/tools/build/libraries.nupp` — remaining.
- `src/nupp/tools/build/modules.nupp` — remaining.
- `src/nupp/tools/build/native.nupp` — remaining.
- `src/nupp/tools/build/package.nupp` — remaining.
- `src/nupp/tools/build/parallelcheck.nupp` — remaining.
- `src/nupp/tools/build/platform.nupp` — remaining.
- `src/nupp/tools/build/project.nupp` — remaining.
- `src/nupp/tools/build/tasks.nupp` — remaining.
- `src/nupp/tools/build/testbuild.nupp` — remaining.
- `src/nupp/tools/cli/ast.nupp` — remaining.
- `src/nupp/tools/cli/bc.nupp` — remaining.
- `src/nupp/tools/cli/bench.nupp` — remaining.
- `src/nupp/tools/cli/build.nupp` — remaining.
- `src/nupp/tools/cli/check.nupp` — remaining.
- `src/nupp/tools/cli/clean.nupp` — remaining.
- `src/nupp/tools/cli/compile.nupp` — remaining.
- `src/nupp/tools/cli/completionscommand.nupp` — remaining.
- `src/nupp/tools/cli/doc.nupp` — remaining.
- `src/nupp/tools/cli/duplicates.nupp` — remaining.
- `src/nupp/tools/cli/error.nupp` — remaining.
- `src/nupp/tools/cli/explain.nupp` — remaining.
- `src/nupp/tools/cli/exportc.nupp` — remaining.
- `src/nupp/tools/cli/fixpoint.nupp` — remaining.
- `src/nupp/tools/cli/fmt.nupp` — remaining.
- `src/nupp/tools/cli/importc.nupp` — remaining.
- `src/nupp/tools/cli/init.nupp` — remaining.
- `src/nupp/tools/cli/initcommand.nupp` — remaining.
- `src/nupp/tools/cli/lints.nupp` — remaining.
- `src/nupp/tools/cli/lsp.nupp` — remaining.
- `src/nupp/tools/cli/migrate.nupp` — remaining.
- `src/nupp/tools/cli/ownershipaudit.nupp` — remaining.
- `src/nupp/tools/cli/reference.nupp` — remaining.
- `src/nupp/tools/cli/report.nupp` — remaining.
- `src/nupp/tools/cli/run.nupp` — remaining.
- `src/nupp/tools/cli/task.nupp` — remaining.
- `src/nupp/tools/cli/test.nupp` — remaining.
- `src/nupp/tools/cli/version.nupp` — remaining.
- `src/nupp/tools/cli/watch.nupp` — remaining.
- `src/nupp/tools/doc/annotationapi.nupp` — remaining.
- `src/nupp/tools/doc/annotationprose.nupp` — remaining.
- `src/nupp/tools/doc/assets.nupp` — remaining.
- `src/nupp/tools/doc/constructors.nupp` — remaining.
- `src/nupp/tools/doc/files.nupp` — remaining.
- `src/nupp/tools/doc/home.nupp` — remaining.
- `src/nupp/tools/doc/html.nupp` — remaining.
- `src/nupp/tools/doc/init.nupp` — remaining.
- `src/nupp/tools/doc/markdown.nupp` — remaining.
- `src/nupp/tools/duplicates.nupp` — remaining.
- `src/nupp/tools/explain.nupp` — remaining.
- `src/nupp/tools/hotsession.nupp` — remaining.
- `src/nupp/tools/init.nupp` — remaining.
- `src/nupp/tools/lsp/artifacts.nupp` — remaining.
- `src/nupp/tools/lsp/complete.nupp` — remaining.
- `src/nupp/tools/lsp/diagnostics.nupp` — remaining.
- `src/nupp/tools/lsp/semantic.nupp` — remaining.
- `src/nupp/tools/lsp/wire.nupp` — remaining.
- `src/nupp/tools/reference.nupp` — remaining.
- `src/nupp/tools/syntaxstyle.nupp` — remaining.
- `src/nupp/tools/template.nupp` — remaining.
- `src/nupp/tools/terminalhighlight.nupp` — remaining.
- `src/nupp/tools/vm/project.nupp` — remaining.
- `src/nupp/workers/init.nupp` — remaining.
- `src/simd.nupp` — remaining.
- `src/types/init.nupp` — remaining.
- `src/warn.nupp` — retained, true alias. The global and the module are the same debug logger function and share the warning controls. Protected by `warntest.checkedGlobalAndRequireShareOneFunction`.
