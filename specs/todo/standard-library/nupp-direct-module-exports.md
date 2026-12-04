---
repo: nupp
category: Standard library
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

## Tasks

- [ ] `direct-export-preparation` Prepare converter and inventory independently (**PARALLEL**)
  - [ ] `direct-export-tooling` Improve the converter and preserve binding identity
    - [ ] `direct-export-converter` Improve the shared direct-export converter
      - Use the same transformation in the LSP action and repository tool. Cover cases that actually remain in the current inventory.
    - [ ] `direct-export-binding-identity` Preserve binding identity across direct export conversion
      - Check recursive functions, nested and generic scopes, captured values and private collisions. Return a precise refusal when identity cannot be preserved.
  - [ ] `direct-export-value-inventory` Refresh and classify the export inventory
    - [ ] `direct-export-ledger` Refresh and reconcile the export ledger
      - Compare the current source inventory with the per-file work, record verified conversions and explicit retained values, and remove deleted or already converted files.
    - [ ] `direct-export-classification` Classify remaining exported values and providers
      - Record true aliases, mutable or callable values and dynamic registries with their consumers, identity contract and acceptance coverage.
- [ ] `direct-export-record-containers` Convert record-shaped namespace containers
  - Separate namespace containers from public instantiated types and constructors. Validate nominal identity and checked callers.
- [ ] `direct-module-export-batches` Convert independently validated module families (**PARALLEL**)
  - [ ] `direct-export-compiler` Reconcile compiler namespaces
    - Batch compatible compiler declarations and preserve binder, type and retained interface identity. Verify the affected checker and compiler builds.
  - [ ] `direct-export-tools` Reconcile CLI and tool namespaces
    - Preserve command descriptors, discovery, LSP and tool initialization. Use focused tool coverage for each batch.
  - [ ] `direct-export-runtime` Reconcile library, runtime and provider namespaces
    - Preserve nominal, callable and target provider identity. Record the required retained values and check the relevant native, browser or library behavior.
- [ ] `direct-export-guard` Add a guard for new assembled namespace exports
  - Allow explicit retained values. Exercise the converter, checker/LSP behavior and tooling or runtime behavior affected by each batch.

## Remaining file inventory

The following entries record paths and original task IDs from the earlier audit. Use the batch tasks above to work through compatible changes and update the inventory as each lands. Each path still uses an explicit assembled export at the recorded core revision.

- `plan-26047c5949db7b7397` src/nupp/bench/internal/statistics.nupp: coefficientOfVariation.
- `plan-7a7885f39fa6d66fb8` src/nupp/compiler/analysis.nupp: queries.
- `plan-32c89e0f5e80606bba` src/nupp/compiler/annotatedlua.nupp: tags.
- `plan-4916f817ac732f8542` src/nupp/compiler/annotations.nupp: Registry.
- `plan-399e9f9370cc8462cb` src/nupp/compiler/aot/target.nupp: architecture.
- `plan-535ce935b749fc30d5` src/nupp/compiler/apiidentity.nupp: path.
- `plan-056c92cec4c31228a1` src/nupp/compiler/builtinextensions.nupp: require.
- `plan-5b9fd6950a112fc53b` src/nupp/compiler/bundled.nupp: moduleDir.
- `plan-422963ff59bdbea65c` src/nupp/compiler/check/derive.nupp: MAX_GENERATED_MEMBERS.
- `plan-f9586af3d28c943001` src/nupp/compiler/check/expr.nupp: EXPANDS.
- `plan-7391395a85d7fe9cd2` src/nupp/compiler/check/init.nupp: lints.
- `plan-b0c64650b53b88d51e` src/nupp/compiler/hash.nupp: digest.
- `plan-83f69ffbac8ad784fa` src/nupp/compiler/lints.nupp: level.
- `plan-809683c81fafb988d0` src/nupp/compiler/native.nupp: feature.
- `plan-2375c2a9214ec662f0` src/nupp/compiler/process.nupp: command.
- `plan-77506cbc90d45c3a32` src/nupp/compiler/project/env.nupp: findModulePath.
- `plan-e3b2587ccee16eaafd` src/nupp/compiler/project/fingerprint.nupp: contentDigest.
- `plan-99762cba7d1a186e91` src/nupp/compiler/project/preludecache.nupp: origin.
- `plan-1285dd882ea99fa5c3` src/nupp/compiler/runtime/extensions.nupp: host.
- `plan-e7ad19ce580cb80dbb` src/nupp/compiler/syntax/cst.nupp: FUNCTION_DECLARATIONS.
- `plan-a4624fe2b2aaec24c6` src/nupp/compiler/syntax/lexer.nupp: arena.
- `plan-ad03aa658dccadca66` src/nupp/compiler/targetprofile.nupp: system.
- `plan-5fcd196befe30f4398` src/nupp/compiler/types/associated.nupp: declares.
- `plan-c9c5dd94df2d313567` src/nupp/compiler/types/generics.nupp: normalize.
- `plan-ef36cd889125edd7bd` src/nupp/compiler/types/init.nupp: identity.
- `plan-aa1f140d3339b3592d` src/nupp/compiler/types/members.nupp: lookup.
- `plan-f3b0c770e42b338359` src/nupp/compiler/types/predicate.nupp: key.
- `plan-9d1cbb04fba8a69b0e` src/nupp/compiler/types/relations.nupp: isA.
- `plan-db44d141deb0b027e8` src/nupp/compiler/workerchannel.nupp: frame.
- `plan-a33b42cd28ed38ae73` src/nupp/derive.nupp: entry.
- `plan-3d8e5b154f8b5fd705` src/nupp/digest/internal/streaming.nupp: sha256.
- `plan-5ed7ac79f2573e94a8` src/nupp/io/path/pathtext.nupp: part.
- `plan-5244699ff4c119da33` src/nupp/runtime/browser/crypto.nupp: hex.
- `plan-8367fe2c9b82cbc696` src/nupp/runtime/browser/effects.nupp: request.
- `plan-40d42cd026e361e753` src/nupp/runtime/browser/host.nupp: route.
- `plan-f721a96fc807260acf` src/nupp/runtime/browser/hostwire.nupp: reader.
- `plan-899b5ad7e40d4f5224` src/nupp/runtime/hotreload.nupp: module.
- `plan-c6394d48c5a14892f9` src/nupp/runtime/native.nupp: bytes.
- `plan-c74e68813d87cda87d` src/nupp/runtime/provider/nativehost.nupp: route.
- `plan-258430939e0c6e71cd` src/nupp/runtime/provider/nativetime.nupp: now.
- `plan-6ee0f878dcabb77df4` src/nupp/serde/internal/valuebuilder.nupp: bytes.
- `plan-044d9c67b70519e55f` src/nupp/tasks.nupp: race.
- `plan-16ffcbc4d971a3a5a4` src/nupp/tools/build/modules.nupp: typeFingerprint.
- `plan-8e577dec39775e0b6f` src/nupp/tools/build/native.nupp: build.
- `plan-50f35f8272405fbc65` src/nupp/tools/build/package.nupp: hostAbiVersion.
- `plan-22f171f268da9f7a3e` src/nupp/tools/build/parallelcheck.nupp: plan.
- `plan-8bf3a3ec9b73b2088d` src/nupp/tools/build/platform.nupp: keys.
- `plan-f7584b04eae053bcd6` src/nupp/tools/build/project.nupp: test.
- `plan-7cc78ccfbdbe59a339` src/nupp/tools/cli/compile.nupp: settings.
- `plan-27ee2e19502e1ffa88` src/nupp/tools/cli/error.nupp: message.
- `plan-f92a16e367de45a454` src/nupp/tools/cli/init.nupp: names.
- `plan-bfc686f220472c63d2` src/nupp/tools/cli/report.nupp: RANGE.
- `plan-8a1a8a920622acc608` src/nupp/tools/cli/watch.nupp: driver.
- `plan-95dd4b0879cceff94b` src/nupp/tools/doc/annotationapi.nupp: items.
- `plan-c7bd01a1f858cb1fa8` src/nupp/tools/doc/assets.nupp: ICONS.
- `plan-a5e8dd62d6e89a5cac` src/nupp/tools/doc/files.nupp: exists.
- `plan-a59e032bcf7e828781` src/nupp/tools/doc/home.nupp: features.
- `plan-af168b87bd4d1cf34a` src/nupp/tools/doc/html.nupp: markdownHtml.
- `plan-c06b08df98df7d77a0` src/nupp/tools/doc/init.nupp: json.
- `plan-4380cb59b95d53ef5c` src/nupp/tools/doc/markdown.nupp: overview.
- `plan-6e328f1809e2a644df` src/nupp/tools/explain.nupp: codes.
- `plan-dfafd2674164bcf08a` src/nupp/tools/lsp/complete.nupp: completionWords.
- `plan-486dbee3fd5ee61ee1` src/nupp/tools/lsp/semantic.nupp: addSemanticSpan.
- `plan-4a9de8c34142bc6756` src/nupp/tools/lsp/wire.nupp: json.
- `plan-3754213ae424c76625` src/nupp/tools/reference.nupp: slug.
- `plan-45debe7949e2dfb370` src/nupp/tools/syntaxstyle.nupp: spans.
- `plan-50f587103e3b4e6613` src/nupp/tools/template.nupp: step.
- `plan-5a5fe69563702ebecd` src/nupp/tools/terminalhighlight.nupp: palette.
- `plan-037616cd4194e19ae8` src/io/cli.nupp: TableOptions.
- `plan-97e195e1c631081b4e` src/nupp/tools/build/tasks.nupp: tasks.
- `plan-ff161d13d4685851fe` src/nupp/tools/hotsession.nupp: Session.
- `plan-2ea0845c1ce71b47c3` src/nupp/compiler/comptime/materialize/derive.nupp: installEvaluator.
- `plan-20594e5d7812d6c7eb` src/nupp/compiler/comptime/materialize/fieldcodec.nupp: installEvaluator.
- `plan-a17a56042d68193b44` src/nupp/compiler/comptime/materialize/providers.nupp: installEvaluator.
- `plan-b8d18f67687b599c2c` src/nupp/compiler/comptime/materialize/typeprovider.nupp: installEvaluator.
- `plan-04b60d6a0216f74684` src/nupp/compiler/project/projectconfig.nupp: absolute.
- `plan-a9cef70d2ea7d0498b` src/nupp/tools/build/deps.nupp: sharedLibraryName.
- `plan-0187604ac511fb586c` src/nupp/codec/json/aot.nupp.
- `plan-9c5f53affeeca479fe` src/nupp/codec/json/provider.nupp.
- `plan-171fb84776529c62e6` src/nupp/compiler/bundledlist.nupp.
- `plan-716cf84fc5fbf411e5` src/nupp/compiler/check/callexpr.nupp.
- `plan-f53c668ff68b781456` src/nupp/compiler/check/receiverintrinsics.nupp.
- `plan-94093f3bd7f805ec0a` src/nupp/compiler/comptime/materialize/codec.nupp.
- `plan-813e5e3416524df48d` src/nupp/compiler/syntax/docsyntax.nupp.
- `plan-4bc95f529b4ac2df78` src/nupp/compiler/syntax/filedirectives.nupp.
- `plan-b2ccc0c71c02582f29` src/nupp/io/path/provider.nupp.
- `plan-94d4cc67e09e85281c` src/nupp/io/uri/provider.nupp.
- `plan-40ead14126d0a5ba77` src/nupp/runtime/browser/memory.nupp.
- `plan-6c84aedc46a28a369f` src/nupp/runtime/browser/path.nupp.
- `plan-f148e3cd76501fd8c0` src/nupp/runtime/browser/time.nupp.
- `plan-9fcde0dfaf3541268b` src/nupp/runtime/browser/uri.nupp.
- `plan-e990070031d7682103` src/nupp/runtime/provider/checksum.nupp.
- `plan-eaf68ed780f1883d64` src/nupp/runtime/provider/digest.nupp.
- `plan-e1466076061a3a26f0` src/nupp/runtime/provider/lunajson.nupp.
- `plan-1432269ef6daaece2c` src/nupp/runtime/provider/mac.nupp.
- `plan-9a9d2573b21cbdeceb` src/nupp/runtime/provider/nativecompression.nupp.
- `plan-02f49dc0876bb4b055` src/nupp/runtime/provider/nativeuri.nupp.
- `plan-7472a139f2dfe7966d` src/nupp/runtime/uuidprovider.nupp.
- `plan-7ac118c6e04558bb66` src/nupp/tools/doc/annotationprose.nupp.
- `plan-0786e953e48fa31bba` src/nupp/compiler/check/surfaces.nupp.
- `plan-2b09f796c8a35ca14e` src/nupp/compiler/hostservices.nupp.
- `plan-cc77c0e9a2db868a42` src/nupp/compiler/init.nupp.
- `plan-d9ee0791e2b2634b63` src/nupp/compiler/shellsyntax.nupp.
- `plan-9688c16822f348229e` src/nupp/io/net/internal.nupp.
- `plan-8dd9952546fbf31f8f` src/nupp/runtime/bitops.nupp.
- `plan-be363b5080a2ce57b8` src/nupp/runtime/browser/crc.nupp.
- `plan-8c0bcc46417c64e033` src/nupp/runtime/browser/http.nupp.
- `plan-a9cdab425af4198ba9` src/nupp/runtime/provider/nativecrc.nupp.
- `plan-8a6a8a3713a2fd336c` src/nupp/runtime/provider/nativehttp.nupp.
- `plan-06d2ff4719519ead2d` src/nupp/runtime/provider/nativenet.nupp.
- `plan-daacfbc21fe0d57a31` src/nupp/runtime/provider/nativeprocess.nupp.
- `plan-8a3719fc2796b98a17` src/nupp/runtime/provider/nativetls.nupp.
- `plan-48dd6bffe05a556e25` src/nupp/runtime/provider/scalarbitops.nupp.
- `plan-ede5617c2082e0986d` src/nupp/runtime/structvalue.nupp.
- `plan-13fb3deb54df948f3e` src/nupp/tools/cli/ast.nupp.
- `plan-bfc49a331e2c462183` src/nupp/tools/cli/bc.nupp.
- `plan-5d21740db0cb6d91d1` src/nupp/tools/cli/bench.nupp.
- `plan-e6c281c0053fd16807` src/nupp/tools/cli/build.nupp.
- `plan-3a441468c0f71073a5` src/nupp/tools/cli/check.nupp.
- `plan-118d8b74fa4e0418b6` src/nupp/tools/cli/clean.nupp.
- `plan-30e119e2d228363849` src/nupp/tools/cli/completionscommand.nupp.
- `plan-2ce06816cbc79253df` src/nupp/tools/cli/doc.nupp.
- `plan-72d80d778a63a57fd6` src/nupp/tools/cli/explain.nupp.
- `plan-0f032e6cff7c22b3c1` src/nupp/tools/cli/exportc.nupp.
- `plan-a2ada82c0b776a2983` src/nupp/tools/cli/fixpoint.nupp.
- `plan-95ae5cb2677bd1f087` src/nupp/tools/cli/fmt.nupp.
- `plan-a3020b6b342052aac3` src/nupp/tools/cli/importc.nupp.
- `plan-016e87355451861700` src/nupp/tools/cli/initcommand.nupp.
- `plan-a28e0dbd016f2c74c5` src/nupp/tools/cli/lints.nupp.
- `plan-8c8d3b1b9dd307284e` src/nupp/tools/cli/lsp.nupp.
- `plan-849352265dd81bc422` src/nupp/tools/cli/migrate.nupp.
- `plan-79de86880bb2fc1e92` src/nupp/tools/cli/ownershipaudit.nupp.
- `plan-a9fb34874f76ace016` src/nupp/tools/cli/reference.nupp.
- `plan-1c75a57f57c5339954` src/nupp/tools/cli/run.nupp.
- `plan-da7b981189058678e4` src/nupp/tools/cli/task.nupp.
- `plan-97cbeb554bca980738` src/nupp/tools/cli/test.nupp.
- `plan-184a97d53e61e6ffdf` src/nupp/tools/cli/version.nupp.
- `plan-2ebb1af3afb21f026d` src/nupp/tools/init.nupp.
- `plan-9b7bbf9297a3d87d08` src/nupp/compiler/cinterop/cabi.nupp.
- `plan-bf59d09f115b060bee` src/nupp/compiler/comptime/init.nupp.
- `plan-60810d8b55379e58ba` src/nupp/compiler/comptime/materialize/ir.nupp.
- `plan-a37b28e43e7ab46a0b` src/nupp/compiler/comptime/materialize/observe.nupp.
- `plan-abc74151c2917571e2` src/nupp/compiler/comptime/worker.nupp.
- `plan-705d9a2c5483bc4871` src/nupp/compiler/reflection.nupp.
- `plan-d27f54d210eda2eb46` src/nupp/compiler/stable.nupp.
- `plan-4f82af9158c0a14c17` src/nupp/compiler/targetlayout.nupp.
- `plan-4931d22cb3dbf00142` src/nupp/compiler/types/typeblueprint.nupp.
- `plan-151b2c55a629a5cb2d` src/io/internal/process/init.nupp: Result.
- `plan-b706aaebd486f43a46` src/nupp/gpu/operations.nupp: Phases.
- `plan-2ee5691a5b0ef4f386` src/nupp/gpu/types.nupp: ArtifactSet.
- `plan-f18eef95a24e89d02e` src/nupp/io/http/init.nupp: FileBody.
- `plan-4de9d2388b0945ab89` src/nupp/runtime/browser/suspension.nupp: Installed.
- `plan-695f8f1fc0c9487239` src/nupp/runtime/browser/workers.nupp: Scope.
- `plan-e837ad34c210af549c` src/nupp/runtime/provider/suspension.nupp: Installed.
- `plan-8c0bb8272268522871` src/nupp/runtime/provider/workers.nupp: Scope.
- `plan-e3a4c026b5bda60de4` src/nupp/suspension/host.nupp: Installed.
- `plan-044e14dc1cc3da1adf` src/nupp/suspension/init.nupp: Context.
- `plan-5ecf3dcd691bbdee98` src/types/init.nupp: Key.
- `plan-c774fbd7faa3394b92` src/nupp/mem/span.nupp.
- `plan-ca8ae5508dffc671c9` src/nupp/tools/lsp/artifacts.nupp.
- `plan-9108f056bce99940b2` src/nupp/tools/lsp/diagnostics.nupp.
- `plan-fc08c76464774062a9` src/nupp/workers/init.nupp.

## Completed work

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-430d16d3b38a4bc9a1` src/nupp/runtime/bindings/files.nupp
- [x] `plan-52e6ecfe356595ffe1` src/nupp/runtime/bindings/http.nupp
- [x] `plan-1568d6b83c5a55eddb` src/nupp/runtime/bindings/gpu.nupp
- [x] `plan-cf1d7827bc8dcdc317` src/nupp/runtime/bindings/host.nupp
- [x] `plan-a2a96f246e4762b8ef` src/nupp/runtime/bindings/suspension.nupp
- [x] `plan-af1218e73a5e922eeb` src/nupp/runtime/bindings/system.nupp
- [x] `plan-5ce6e60e4e4e3aa569` src/nupp/runtime/bindings/entropy.nupp
