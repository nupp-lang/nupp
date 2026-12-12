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
  spec_landing_stage_2[["spec landing-stage-2"]]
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
  spec_landing_stage_2 --> direct_export_converter
  spec_landing_stage_2 --> direct_export_ledger
```
<!-- /task-graph -->

## Tasks

- [ ] `direct-export-groundwork` Prepare the converter and inventory and convert record containers (**PHASE**)
  - [ ] `direct-export-preparation` Prepare converter and inventory independently (**PARALLEL**)
    - [ ] `direct-export-tooling` Improve the converter and preserve binding identity
      - [ ] `direct-export-converter` Improve the shared direct-export converter
        - Depends on spec: `landing-stage-2`
        - Use the same transformation in the LSP action and repository tool. Cover cases that actually remain in the current inventory.
      - [ ] `direct-export-binding-identity` Preserve binding identity across direct export conversion
        - Check recursive functions, nested and generic scopes, captured values and private collisions. Return a precise refusal when identity cannot be preserved.
    - [ ] `direct-export-value-inventory` Refresh and classify the export inventory
      - [ ] `direct-export-ledger` Refresh and reconcile the export ledger
        - Depends on spec: `landing-stage-2`
        - This spec's `## Remaining file inventory` lists exactly the files under `src/` that still have a line beginning with `export =`, with deleted and already converted files removed.
      - [ ] `direct-export-classification` Classify remaining exported values and providers
        - Each entry in this spec's `## Remaining file inventory` is marked either remaining or retained, and each retained entry names its kind (true alias, mutable or callable value, or dynamic registry), its consumers and the test that protects its identity.
  - [ ] `direct-export-record-containers` Convert record-shaped namespace containers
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

The following paths come from the earlier audit. Use the batch tasks above to work through compatible changes. `direct-export-guard` updates the inventory once the batches land. Each path still uses an explicit assembled export at the recorded core revision.

- src/nupp/bench/internal/statistics.nupp: coefficientOfVariation.
- src/nupp/compiler/analysis.nupp: queries.
- src/nupp/compiler/annotatedlua.nupp: tags.
- src/nupp/compiler/annotations.nupp: Registry.
- src/nupp/compiler/aot/target.nupp: architecture.
- src/nupp/compiler/apiidentity.nupp: path.
- src/nupp/compiler/builtinextensions.nupp: require.
- src/nupp/compiler/bundled.nupp: moduleDir.
- src/nupp/compiler/check/derive.nupp: MAX_GENERATED_MEMBERS.
- src/nupp/compiler/check/expr.nupp: EXPANDS.
- src/nupp/compiler/check/init.nupp: lints.
- src/nupp/compiler/hash.nupp: digest.
- src/nupp/compiler/lints.nupp: level.
- src/nupp/compiler/native.nupp: feature.
- src/nupp/compiler/process.nupp: command.
- src/nupp/compiler/project/env.nupp: findModulePath.
- src/nupp/compiler/project/fingerprint.nupp: contentDigest.
- src/nupp/compiler/project/preludecache.nupp: origin.
- src/nupp/compiler/runtime/extensions.nupp: host.
- src/nupp/compiler/syntax/cst.nupp: FUNCTION_DECLARATIONS.
- src/nupp/compiler/syntax/lexer.nupp: arena.
- src/nupp/compiler/targetprofile.nupp: system.
- src/nupp/compiler/types/associated.nupp: declares.
- src/nupp/compiler/types/generics.nupp: normalize.
- src/nupp/compiler/types/init.nupp: identity.
- src/nupp/compiler/types/members.nupp: lookup.
- src/nupp/compiler/types/predicate.nupp: key.
- src/nupp/compiler/types/relations.nupp: isA.
- src/nupp/compiler/workerchannel.nupp: frame.
- src/nupp/derive.nupp: entry.
- src/nupp/digest/internal/streaming.nupp: sha256.
- src/nupp/io/path/pathtext.nupp: part.
- src/nupp/runtime/browser/crypto.nupp: hex.
- src/nupp/runtime/browser/effects.nupp: request.
- src/nupp/runtime/browser/host.nupp: route.
- src/nupp/runtime/browser/hostwire.nupp: reader.
- src/nupp/runtime/hotreload.nupp: module.
- src/nupp/runtime/native.nupp: bytes.
- src/nupp/runtime/provider/nativehost.nupp: route.
- src/nupp/runtime/provider/nativetime.nupp: now.
- src/nupp/serde/internal/valuebuilder.nupp: bytes.
- src/nupp/tasks.nupp: race.
- src/nupp/tools/build/modules.nupp: typeFingerprint.
- src/nupp/tools/build/native.nupp: build.
- src/nupp/tools/build/package.nupp: hostAbiVersion.
- src/nupp/tools/build/parallelcheck.nupp: plan.
- src/nupp/tools/build/platform.nupp: keys.
- src/nupp/tools/build/project.nupp: test.
- src/nupp/tools/cli/compile.nupp: settings.
- src/nupp/tools/cli/error.nupp: message.
- src/nupp/tools/cli/init.nupp: names.
- src/nupp/tools/cli/report.nupp: RANGE.
- src/nupp/tools/cli/watch.nupp: driver.
- src/nupp/tools/doc/annotationapi.nupp: items.
- src/nupp/tools/doc/assets.nupp: ICONS.
- src/nupp/tools/doc/files.nupp: exists.
- src/nupp/tools/doc/home.nupp: features.
- src/nupp/tools/doc/html.nupp: markdownHtml.
- src/nupp/tools/doc/init.nupp: json.
- src/nupp/tools/doc/markdown.nupp: overview.
- src/nupp/tools/explain.nupp: codes.
- src/nupp/tools/lsp/complete.nupp: completionWords.
- src/nupp/tools/lsp/semantic.nupp: addSemanticSpan.
- src/nupp/tools/lsp/wire.nupp: json.
- src/nupp/tools/reference.nupp: slug.
- src/nupp/tools/syntaxstyle.nupp: spans.
- src/nupp/tools/template.nupp: step.
- src/nupp/tools/terminalhighlight.nupp: palette.
- src/io/cli.nupp: TableOptions.
- src/nupp/tools/build/tasks.nupp: tasks.
- src/nupp/tools/hotsession.nupp: Session.
- src/nupp/compiler/comptime/materialize/derive.nupp: installEvaluator.
- src/nupp/compiler/comptime/materialize/fieldcodec.nupp: installEvaluator.
- src/nupp/compiler/comptime/materialize/providers.nupp: installEvaluator.
- src/nupp/compiler/comptime/materialize/typeprovider.nupp: installEvaluator.
- src/nupp/compiler/project/projectconfig.nupp: absolute.
- src/nupp/tools/build/deps.nupp: sharedLibraryName.
- src/nupp/codec/json/aot.nupp.
- src/nupp/codec/json/provider.nupp.
- src/nupp/compiler/bundledlist.nupp.
- src/nupp/compiler/check/callexpr.nupp.
- src/nupp/compiler/check/receiverintrinsics.nupp.
- src/nupp/compiler/comptime/materialize/codec.nupp.
- src/nupp/compiler/syntax/docsyntax.nupp.
- src/nupp/compiler/syntax/filedirectives.nupp.
- src/nupp/io/path/provider.nupp.
- src/nupp/io/uri/provider.nupp.
- src/nupp/runtime/browser/memory.nupp.
- src/nupp/runtime/browser/path.nupp.
- src/nupp/runtime/browser/time.nupp.
- src/nupp/runtime/browser/uri.nupp.
- src/nupp/runtime/provider/checksum.nupp.
- src/nupp/runtime/provider/digest.nupp.
- src/nupp/runtime/provider/lunajson.nupp.
- src/nupp/runtime/provider/mac.nupp.
- src/nupp/runtime/provider/nativecompression.nupp.
- src/nupp/runtime/provider/nativeuri.nupp.
- src/nupp/runtime/uuidprovider.nupp.
- src/nupp/tools/doc/annotationprose.nupp.
- src/nupp/compiler/check/surfaces.nupp.
- src/nupp/compiler/hostservices.nupp.
- src/nupp/compiler/init.nupp.
- src/nupp/compiler/shellsyntax.nupp.
- src/nupp/io/net/internal.nupp.
- src/nupp/runtime/bitops.nupp.
- src/nupp/runtime/browser/crc.nupp.
- src/nupp/runtime/browser/http.nupp.
- src/nupp/runtime/provider/nativecrc.nupp.
- src/nupp/runtime/provider/nativehttp.nupp.
- src/nupp/runtime/provider/nativenet.nupp.
- src/nupp/runtime/provider/nativeprocess.nupp.
- src/nupp/runtime/provider/nativetls.nupp.
- src/nupp/runtime/provider/scalarbitops.nupp.
- src/nupp/runtime/structvalue.nupp.
- src/nupp/tools/cli/ast.nupp.
- src/nupp/tools/cli/bc.nupp.
- src/nupp/tools/cli/bench.nupp.
- src/nupp/tools/cli/build.nupp.
- src/nupp/tools/cli/check.nupp.
- src/nupp/tools/cli/clean.nupp.
- src/nupp/tools/cli/completionscommand.nupp.
- src/nupp/tools/cli/doc.nupp.
- src/nupp/tools/cli/explain.nupp.
- src/nupp/tools/cli/exportc.nupp.
- src/nupp/tools/cli/fixpoint.nupp.
- src/nupp/tools/cli/fmt.nupp.
- src/nupp/tools/cli/importc.nupp.
- src/nupp/tools/cli/initcommand.nupp.
- src/nupp/tools/cli/lints.nupp.
- src/nupp/tools/cli/lsp.nupp.
- src/nupp/tools/cli/migrate.nupp.
- src/nupp/tools/cli/ownershipaudit.nupp.
- src/nupp/tools/cli/reference.nupp.
- src/nupp/tools/cli/run.nupp.
- src/nupp/tools/cli/task.nupp.
- src/nupp/tools/cli/test.nupp.
- src/nupp/tools/cli/version.nupp.
- src/nupp/tools/init.nupp.
- src/nupp/compiler/cinterop/cabi.nupp.
- src/nupp/compiler/comptime/init.nupp.
- src/nupp/compiler/comptime/materialize/ir.nupp.
- src/nupp/compiler/comptime/materialize/observe.nupp.
- src/nupp/compiler/comptime/worker.nupp.
- src/nupp/compiler/reflection.nupp.
- src/nupp/compiler/stable.nupp.
- src/nupp/compiler/targetlayout.nupp.
- src/nupp/compiler/types/typeblueprint.nupp.
- src/io/internal/process/init.nupp: Result.
- src/nupp/gpu/operations.nupp: Phases.
- src/nupp/gpu/types.nupp: ArtifactSet.
- src/nupp/io/http/init.nupp: FileBody.
- src/nupp/runtime/browser/suspension.nupp: Installed.
- src/nupp/runtime/browser/workers.nupp: Scope.
- src/nupp/runtime/provider/suspension.nupp: Installed.
- src/nupp/runtime/provider/workers.nupp: Scope.
- src/nupp/suspension/host.nupp: Installed.
- src/nupp/suspension/init.nupp: Context.
- src/types/init.nupp: Key.
- src/nupp/mem/span.nupp.
- src/nupp/tools/lsp/artifacts.nupp.
- src/nupp/tools/lsp/diagnostics.nupp.
- src/nupp/workers/init.nupp.
