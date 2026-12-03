---
repo: nupp
category: Standard library
---

# Nupp APIs on main

## Design

The public API batches through A41 are represented on `core-dev`.
For example, [A8](https://github.com/nupp-lang/nupp/commit/5f2b87763),
[target bindings](https://github.com/nupp-lang/nupp/commit/3eaf561a0),
[storage and layout](https://github.com/nupp-lang/nupp/commit/fd8768925), and
[the CLI builder](https://github.com/nupp-lang/nupp/commit/1ea9c97fd) are
ancestors of the current core. The [native runtime receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
records acceptance of the integrated engine. Changes after the branch
split are part of [main promotion](../planning/rewrite-nupp.md#tasks).

The [command-line application guide](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/docs/learn/projects/command-line-applications.md)
documents the shipped `io.cli` API and replaces its implementation proposal.

### Admission rule

Settle the public spelling and behavior before moving callers. Reuse
portable Nupp implementations and shared checker behavior. Changes to
engine representation, parking, ownership or numeric semantics belong
to the runtime or language spec that owns the behavior. Keep each
change usable with the pinned compiler, and update its callers,
declarations, documentation and relevant compatibility tests together.

### A39 filesystem mutations and temporary names

The public filesystem surface is `os` and `io.File`, including pathname
mutations and temporary-file ownership. The
[filesystem follow-up](nupp-io-files-removal-options.md#tasks) owns streaming
glob and any remaining pinned-compiler cleanup.

### Remaining work

- [Direct module exports](nupp-direct-module-exports.md#tasks) owns the
  live assembled-namespace inventory.
- [Patterns](nupp-text-patterns.md#tasks) owns shared parsing, checking and
  generated matching.
- The browser checks below are for the current packaged compiler and
  application, including rewrite-only callers.

## Tasks

- [ ] `public-api-independent-checks` Verify independent public API surfaces (**PARALLEL**)
  - [ ] `plan-58cee0af3bf6505ab9` Verify declaration lookup in the embedded browser compiler (**MANUAL**)
    - Exercise the current packaged compiler request and browser application. Confirm carried imports and the UUID example use the current namespaces.
  - [ ] `plan-7b706414d4f136f305` Verify clock and worker bindings in browser packages (**MANUAL**)
    - Use the current browser artifact and an actual worker. Verify clock and worker resources are carried and unaffected by metadata or doc example changes.
  - [ ] `plan-9308575fd30bb1b873` Move eligible CLI table builder callers to the public constructor (**MANUAL**)
    - Check that the current pinned compiler accepts the public io.cli.table declaration before switching any remaining compiler/tool caller. Keep one implementation.
  - [ ] `plan-03c2c20d8040e536ca` Update the public API reference for shipped behavior (**MANUAL**)
    - Check refreshed examples and Differences from Lua against the branch they document. Put future behavior in the owning spec.

## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-f4c36beec2772be3be` Record current main/rewrite heads, supported targets, pinned seeds and the exact public member inventory
  - Record current main/rewrite heads, supported targets, pinned seeds and the exact public member inventory. Capture `fca53ef82` as the historical LuaJIT performance control before main's APIs evolve; retain its source/artifact identity. The historical source and verified v0.0.14 seed are now preserved in the control receipt. The reconstructed executable control now self-builds from the unchanged source: stages two and three match all 808 compiler/resource files. The archive records its source, builder and engine hashes. Its reused current native provider is identified separately; this is an exact historical compiler control, not a historical native-runtime control. The original pinned-seed failure remains recorded.

- [x] `plan-55ce8dca803ee6567a` Index the current source declarations and root prelude fields
  - Index the current source declarations and root prelude fields. The member inventory (`reports/main-api-public-members-2026-10-31.json`) records main `cccdc05d8`, parser provenance, source paths and extracted members. It retains private implementation exports for auditing; it is not a deletion list. The final documented inventory (`reports/main-api-final-public-members-2026-11-01.json`) records 97 generated public module pages and 2,703 documented exports/members, including builtin extension declarations. It supplements the original parser inventory; it does not infer runtime support from a documentation page.

- [x] `plan-f44a09c69b649b8627` Assign capabilities absent from the source layout table: Copyable and
  - Assign capabilities absent from the source layout table: `Copyable` and `AliasError` move with A3 to `own`; A14 moves constrained admission and C ABI layout queries to `types.admit`, `types.sizeof`, `types.alignof` and `types.offsetof`. Core admission semantics stay with R6 and layouts with R2/R6; sampling, zones and JIT trace diagnostics move to `debug.profile` in A13; their core implementation stays with R8.

- [x] `plan-376647f1e108661843` Preserve current admission and layout-query behavior while A14 moves
  - Preserve current admission and layout-query behavior while A14 moves their public names to `types`. R6 and R2/R6 implement the core contracts. A13 moves existing profiling to its final `debug.profile` home while preserving behavior; R8 replaces its engine. Audit moved callers, dynamic import strings and generated references alongside the accepted source and member inventories.

- [x] `plan-3cb25385192369cc90` Reconcile the current main-only commit with the rewrite through a normal merge before the first API batch
  - Reconcile the current main-only commit with the rewrite through a normal merge before the first API batch. Do not rebase the rewrite's entire history or cherry-pick a long API series. Baseline merge `1945c2052` retains the native seed;

- [x] `plan-0f743f9b905023b74e` Assign main and rewrite ownership for shared changes
  - Assign final public API files and declarations to the main lane; assign runtime layouts, services, lowering and native bindings to the rewrite lane. Coordinate before concurrent edits to prelude, call checking, intrinsic tables or formatter/parser files.

- [x] `plan-87d99140edb258d50b` Establish canonical declaration/intrinsic identities for moved APIs
  - Establish canonical declaration/intrinsic identities for moved APIs. Update lazy library installation, root lookup, user shadowing, type exports, dynamic requires, comptime materialization, module caches, standard-surface/native-feature tables, language tools and docs. Preserve one implementation and one module instance per capability.

- [x] `plan-89ab017806b8cc3ffe` Close accepting-compiler regressions before publishing the next seeds:
  - Close accepting-compiler regressions before publishing the next seeds: imported compiler namespaces in persisted helpers, final `own.adopt` parsing, nil-environment type-builder identity, declared extension ownership, and extension types referenced before their first value read. Keep all original refusal and shadowing assertions; final adoption cannot rely on local build snapshots or implicit Lua helper modules.

- [x] `plan-bdd3f2d687525c988a` Bootstrap the current compiler before building changed runtime targets
  - Bootstrap the current compiler before building changed runtime targets. Give the compiler target an explicit source set covering private compiler/tooling modules and their dependency closure; preserve ordinary whole-project checks, standalone file builds, nested builds and generation locking. Verify the cold and stale-compiler paths with the actual published seed.

- [x] `plan-2bf5d1ffcde2a58f44` Load carried standard-library implementations when a bounded compiler installation has no compiled library artifact
  - Load carried standard-library implementations when a bounded compiler installation has no compiled library artifact. Reuse the normal checker and generator, preserve preload/project/compiled-module priority and one-time initialization, and retain the compiler's reentrancy guard. A warm whole-source test-runner build must not hide missing runtime dependencies.

- [x] `plan-85d16b655660f7f2d8` Include compiled public-root dependencies in compiler fingerprints and cache
  - Include compiled public-root dependencies in compiler fingerprints and cache invalidation after they move outside `nupp/`. Keep unrelated build outputs and other target generations outside that fingerprint; test mutation and reuse.

- [x] `plan-90bbeee29c5d4b8140` Emit valid value-discard statements for standalone builtin imports
  - Emit valid value-discard statements for standalone builtin imports. Preserve one module initialization, raw argv identity and ordinary require side effects; verify generated code loads before building the test-runner host.

- [x] `plan-57b2759745ebac75e6` Keep runtime import collection out of compile-time function/block bodies, including marked aliases
  - Keep runtime import collection out of compile-time function/block bodies, including marked aliases. Preserve layout, collision and assignment scans, ordinary runtime imports and `arg` primitive laziness after formatting.

- [x] `plan-673915197ee4d1cfcc` Run tests against the selected test-runner module generation
  - Run tests against the selected test-runner module generation. Keep copied runners and fixture output directories independent, refill the original argv object between worker jobs, and install the native source loader before loading its private OS module. Verify normal host startup before broad tests.

- [x] `plan-99ee0787eda68ed386` Publish the accepting release before moving the seed
  - Publish any required reader/compiler release and move the appropriate seed pin before compiler/library sources adopt a newly supported form. Check both branches' pinned seeds: a main seed update must not replace the rewrite's native seed accidentally. Until both can consume a new grammar form, keep compiler sources in seed-supported syntax.

- [x] `plan-2c1e4fe0bc9359cfb9` Define the per-batch merge receipt: main commit, forward-merge commit, tests on each branch, seed/fixpoint status and remaining runtime work. Store it in the plans evidence directory.
- [x] `plan-17f0a3bcc94025d976` Report failed test cases and captured output to stderr as their suites finish,
  - Report failed test cases and captured output to stderr as their suites finish, including `--json` runs, while keeping stdout as one JSON document. Main `cccdc05d8` and native merge `5428ac652` are pushed; focused checks pass on both fresh runners.

- [x] `plan-628966902e2dbcc671` Complete the native published-pin fixpoint, current-image runner and
  - Complete the native published-pin fixpoint, current-image runner and grammar checks, fresh owned-core workloads, normal active-branch launcher check, and accepted normal merge/push at `48a14b034`. Retain exact image/source/bridge identities.

- [x] `plan-71f4ee9ca2271974cf` Repair synthesized module bindings and select stock assertions explicitly in the portable corpus
  - Repair synthesized module bindings and select stock assertions explicitly in the portable corpus. Main `41d15b37f` passes all 20 compatibility cases, available runtime executions and the published-pin fixpoint; the public facade and authored runtime-const refusals remain covered.

- [x] `plan-fb3f46b8a43426fa6a` Annotate the portability guide's returned stock-assert value and pass
  - Annotate the portability guide's returned stock-assert value and pass `examplestest/everyGuideExampleChecks` at `2c3bcd50b`; the separate doctest pass did not cover its strict exported-value check.

- [x] `plan-3ac28e24f0ff3336fa` Migrate the 15 platform-guarded assert.skip callers to
- [x] `plan-d75c233e5b1a0f1efd` Start API namespace branches collapsed, including the current branch,
  - Start API namespace branches collapsed, including the current branch, and put builtin libraries at the top level with standalone functions under Globals. The initial cut landed at `a901bbb4e`; A8's `4e18c4038` removes declaration leaves and retains only module/submodule and content links. Both cuts pass their recorded three-browser desktop/mobile checks. Native forward integration remains tracked separately below.

- [x] `plan-01dc007a769d23f751` Combine Lua builtin declarations and Nupp additions in each canonical
  - Combine Lua builtin declarations and Nupp additions in each canonical module page at `a87865934`, including builtin-only modules and callable/array globals with owned facades. The shared model drives all formats: 108 modules, 2,902 declarations, 110 doctests and 618 sidebar targets pass. Desktop/mobile checks pass in all three browsers. Historical legacy-anchor receipts remain archived; A8 removes that compatibility requirement.

- [x] `plan-1fe58516e0198f13f6` Finish the browser compiler repair at 5aac5e128 within its existing
- [x] `plan-fdbc770589644d9ca5` Move user-package nupp.spi.load(Interface) to package.providers(Interface) and nupp.spi.select(...) to package.select(...), preserving iteration order, laziness, priority/tie behavior and interface identities.
- [x] `plan-f85fdcca2a99391c71` Keep canonical package.providers and package.select ahead of similarly named project modules, while preserving local shadowing and member aliases. Exercise this in an executable fixture.
- [x] `plan-510bcaad14ec7c0e4f` Keep nupp/spi.json as the existing manifest format. Update discovery, navigation, fixtures and generated indexes consistently; do not add a seed-incompatible manifest key.
- [x] `plan-5506c95acb68596f36` Move the public implementation once, migrate all public callers/docs, then remove its old public entry. Keep any still-required bootstrap provider selection private; do not undertake the core's builtin-provider deletion here.
- [x] `plan-220e2a1d8c9930cd30` Replace the compiler's glob, shell-word and depfile grammars with scanners, retaining their caller contracts and edge-case coverage.
- [x] `plan-b40e204e14631c7f7a` Delete nupp.peg, its materialization frontend, runtime, intrinsic selection, prelude declarations and bootstrap hooks.
- [x] `plan-6fdbb381bc7140a2ca` Delete PEG-only docs, examples, editor support and benchmarks. Retain generic materialization and nominal-identity regressions using other providers.
- [x] `plan-155c9229bb2f34d819` Delete the public re documentation page and navigation references.
- [x] `plan-4551a4cc95db0642ba` Delete src/re.nupp, its bundled declaration, resource registration,
- [x] `plan-44d637f36ec2b470ec` Validate the original PEG removal and merge it into the rewrite
  - Validate the original PEG removal and merge it into the rewrite. Retain upstream LPeg and `re.lua` required by the documentation toolchain. The documentation build bundles the LuaRocks copy of `re.lua`.

- [x] `plan-d58911a50b20cf8fc2` Implement and validate shared-private ownership and bundled-root lookup for serde and binary.
- [x] `plan-06a9c8e99cba13ffa7` Accept the final value-builder AOT identities in the seed, then retain only canonical final identities in the API composition.
- [x] `plan-c1ab904e454587e070` Publish the explicitly approved Lua v0.0.15-api-seed.1 and native v0.0.15-native-api-seed.1 candidates and verify their downloaded digests.
- [x] `plan-1733047b98e7d27cea` Package and verify all three unchanged pinned host runtimes with the native image. Linux and Windows pass the packaging workflow; macOS passes local verification and is published after GitHub's scheduled runner brownout.
- [x] `plan-5d5bd6e8ccef61d1f2` Land each branch's actual pin and accepted API composition, then forward-merge main into the active rewrite.
- [x] `plan-87c3f812e9c87312d4` Set the final JSON member layout before moving callers
  - Set the final JSON member layout before moving callers. `serde.json.encode` and `decode` keep the typed binding contracts. Schema-free operations become `serde.json.encodeValue(value, nullValue?)` and `decodeValue(bytes, nullValue?)`, preserving their results and errors. Other noncolliding members keep their names.

- [x] `plan-2fb0a84bb199b0f33a` Move shared serialization into serde
  - Move shared serde bindings, adapters, schema-free values, JSON codecs and builders into `serde`; A21 places Base64 and hex under `binary`. Preserve model identity, declaration/derive behavior, error paths, streaming and existing data contracts.

- [x] `plan-1fa0d851a938bbcfe3` Preserve separate checksum, digest and MAC catalogs, contracts and members
  - Preserve separate checksum, digest and MAC catalogs, contracts and members. A17 records their final homes directly under `binary`, including `binary.fnv1a64`. Importing the root initializes no algorithm family or storage.

- [x] `plan-0df916269972776e2d` Move the existing hash families, contexts, provider contracts, shared validation and FNV to that layout, preserving exact checksum integers and consuming digest/MAC finalization.
- [x] `plan-c458765d0238180040` Move compression declarations into binary.compress
  - Move the unchanged compression facade and codec declarations into `binary.compress`; retain current foreign implementations without adding a new provider or executor. Do not redesign Reader EOF or asynchronous compression in this batch.

- [x] `plan-88d4d4a8cf30c3af35` Keep native persistence format changes and whole-runtime saves with R4. Namespace work must not silently change serialized bytes or promise cross-engine compatibility of an engine-local format.
- [x] `plan-446ad4e27cee759862` Migrate compiler/tool/model-library callers, derives, docs, module maps and fixtures in the same batch
  - Migrate compiler/tool/model-library callers, derives, docs, module maps and fixtures in the same batch. Preserve already-landed rewrite fixes for exact integers, carriers and numeric validation; do not recreate them on main from scratch.

- [x] `plan-83bb16d63b6a15aef1` Add final types/own identity and package-ownership support while the old declarations remain, validate old/new-name fixtures, publish accepting seeds, and move the actual pins before migrating compiler/library sources.
- [x] `plan-69acab77e2af418f38` Set the final type, reflection, and derive layout
  - Set the final type layout: types holds type construction, Debug, Key, Store and their factories; types.reflect holds reflection; types.derive holds the closed recipe API and its contracts. Keep type-builder types.array/types.error separate…

- [x] `plan-ca38d6918782c8198a` Move type construction, reflection, and derive to types
  - Move existing reflection, type construction, derive entry points, Debug/Key/Store contracts and their factories to `types`. Keep private compiler implementation paths. Resolve annotation lookup, generated references, generic witnesses and diagnostics to the new canonical declarations.

- [x] `plan-de01d80a3a6ce51056` Move ownership operations and contracts to own
  - Move current ownership operations and contracts to `own`: drop/manage/release/adopt/recovery/group operations and Closeable/Copyable/Affine/Alias/AliasError/Managed/ManagedGroup. Preserve the existing ownership checker and cleanup semantics.

- [x] `plan-cd51a568efc92997aa` Migrate public callers and examples; test local shadowing and direct imports. Remove the migrated old public names after the seed transition required by A0.
- [x] `plan-28082940edaaa6af5d` Leave new managed-struct layouts, arbitrary-type pools, destination passing, frame allocation and FFI rooting with R2/R6/R8. A namespace change is not evidence those implementations exist.
- [x] `plan-b21b433d6bf3e2f0b0` Reuse src/nupp/test.nupp for assert.equal, notEqual, deepEqual, matches, raises and the final assert.suite protocol
  - Reuse src/nupp/test.nupp for assert.equal, notEqual, deepEqual, matches, raises and the final assert.suite protocol. Preserve sentinel identities and each existing suite operation; direct assert(value, ...) keeps Lua's results/errors, argu…

- [x] `plan-eecce5112f17f8d9a5` Bind callable-assert recognition to its canonical declaration
  - Bind callable-assert recognition to its canonical declaration. Test calls, taking the callable value, local shadowing, members, failure paths and materialized generic code. Do not rely on the literal text `assert` or install a Lua-only replacement that the final core cannot use.

- [x] `plan-626b261f916f6216e7` Move CLI parsing and derives to arg
  - Move CLI argument parsing, Arguments/Command derives, application framework and completion to `arg`'s metatable. Raw elements remain exactly argv: `pairs`, `#`, `ipairs`, negative indexes where supported and serialization must not expose library members.

- [x] `plan-8f253c433c2307f0c9` Move shared terminal formatting, color policy, declarations and
  - Move shared terminal formatting, color policy, declarations and application-tool callers to `io.cli`. A41 records the fluent table contract; keep its row and cell operations on `io.cli.Table`.

- [x] `plan-75d10929ada1f1fa1d` Set arg.parse<T>(subject: Type<T>, argv: {string}): (T?, DecodeError?)
- [x] `plan-43313702b9daeb6f28` Keep direct assert calls on Lua's full-pack result and error contract.
- [x] `plan-fcaa9121ec61b93822` Move logging and benchmarks to debug
  - Move shared logging to debug.log (A20) and benchmarking to debug.bench, preserving lazy log argument evaluation, formatting checks, module/line metadata, sink/formatter contracts and benchmark protocol/checksums. Preserve the rewrite's exi…

- [x] `plan-f61aa0bfde3de8711d` Move warn's shared argument/control-string routing only if it can use the final log sink directly on both engines. Runtime warnings from GC/close errors remain R6. Do not call a print-only replacement complete.
- [x] `plan-ca292eba1fd30e8e7a` Migrate the runner and application/tool callers and remove the old public helpers
  - Migrate the runner and application/tool callers and remove the old public helpers. This includes doctests and test snippets, not just `.nupp` library sources.

- [x] `plan-cc77a2a16e7f57496f` Move UTF-8 validation and decoding to utf8
  - Move existing UTF-8 validation, byte-boundary truncation and forward/backward decoding to `utf8`, retaining binary-string behavior and borrowed-view contracts. Do not implement a new buffer or regex engine.

- [x] `plan-9b037723bde1e321ef` Move unchanged path and URI APIs to their public homes, preserving identities, path/URL semantics and portable tests
  - Move unchanged path and URI APIs to their public homes, preserving identities, path/URL semantics and portable tests. A18 moves paths directly under `io`; A19 does the same for URIs. The rewrite still replaces its provider implementation and resolves its recorded URI divergences.

- [x] `plan-0533ecb9cd77f0ae1d` Set os.info() to return os.Info, a typed record with platform, arch, endianness,
- [x] `plan-2cd6f73a6e8d90c660` Move the settled facts/UUID surface and callers
  - Move the settled facts/UUID surface and callers. The core's entropy/clock service remains R3; add no new host bridge.

- [x] `plan-09f67111be16f7cf58` Set the existing clock contracts: os.monotonic(): number returns
- [x] `plan-feccfae82fc2b37b6d` Move the existing clock implementations and callers to those settled names.
- [x] `plan-3a19d96e588c7757e6` Move existing scalar math utilities only where the final signature and semantics are unchanged
  - Move existing scalar math utilities only where the final signature and semantics are unchanged. New fixed-width names, subtype-directed results, F32 operators, exact mixed arithmetic and the final random generators remain R6. A new numeric implementation is not an API relocation.

- [x] `plan-323a1009438d2d5413` Move GPU, SIMD, and events declarations and callers
  - Move existing gpu, simd and events public names/declarations/callers without changing storage, ownership, host support or dispatch. Keep their existing internal implementation modules; target enablement and new native/SIMD behavior are R7/…

- [x] `plan-4e216c6e6eb74e6d7c` Parse and format protocol clauses before the result type in function declarations and function types, retaining the same checked parameters/results/yield/resume fields and callable meaning.
- [x] `plan-06d0fa12bc37913128` Allow one final function literal after named arguments. Preserve all other positional-after-named refusals and NUPP2006; retain named-argument evaluation/binding semantics.
- [x] `plan-4ac03d9c372c5d1aad` Verify grammar changes on main and the rewrite
  - Test both changed grammar forms against main execution and the rewrite's current lowering contract; the seven native execution/refusal cases pass. If a change requires a new execution operation rather than the same checked representation, move that part to R6.

- [x] `plan-00033c72d157c54365` Update formatter, diagnostics, explain/reference, generated language skill and user examples; stage compiler-source adoption and removal of old syntax through A0's seed release rule.
- [x] `plan-ada0f4e7ddf396a00a` Inventory and preview the type-member naming proposal, including existing
  - Inventory and preview the type-member naming proposal, including existing approved short forms, collisions and metadata/protocol dependencies.

- [x] `plan-4dad1cd6cb26f797cc` Audit all multiword API names, ranked by word count, with per-name
  - Audit all multiword API names, ranked by word count, with per-name recommendations, collision checks, globals/intrinsic types, annotation fields, named parameters and enum/tag values. The the earlier naming audit covers 1,029 API spellings; project configuration keys are separate. This remains report-only and does not authorize source renames.

- [x] `plan-3ca3cb6db0b1664fd1` Merge the two reports into one rename map with one target per access path,
- [x] `plan-4ef545c8a49bfb4539` Mark as frozen until R6, without a rename on main, every name the rewrite
  - Mark as frozen until R6, without a rename on main, every name the rewrite deletes or replaces: LuaJIT spellings (`loadstring`, `setfenv`, `getfenv`, `gcinfo`, `bit.*`, `jit.*`) and the per-type `math.*` functions other than `wrap`, `fit`, `min` and `max`. Renaming them on main changes callers that R6 then deletes, and adds forward-merge conflicts for nothing. The final map records 590 frozen access paths, including `vec2` and `quat`, and retains current main names without undoing earlier landed short forms.

- [x] `plan-f3ae6241ffc3eb1d2f` Land the A0 accepting compiler for the final naming rule, including
- [x] `plan-96ae77367e14aaeb3e` After both accepting pins are verified, adopt the final compiler-owned
  - After both accepting pins are verified, adopt the final compiler-owned names and remove every transitional public key in the same source-adoption cut. Private metadata, native operation IDs and wire formats retain explicit adapters.

- [x] `plan-fe8bb40a1795de520f` Apply the rename map, coordinating generated keys, opaque compiler
- [x] `plan-86847c104bbc051013` Move the settled io, binary.span and coroutine names and provider
  - Move the settled io, binary.span and coroutine names and provider contracts to their final public homes on main at `20dfc9f44`, preserving canonical identity, current behavior, callers and published-pin bootstrap. Native forward-integration acceptance is tracked by the separate gate below.

- [x] `plan-3325371add68ff95ea` Move the remaining settled names independently of the multiword naming
  - Move the remaining settled names independently of the multiword naming proposals: `nupp.util.Bitset` to `binary.Bitset`; the current record-only Pool/newpool to `table.Pool`/`table.newpool`; and `nupp.random.randombytes` to `os.randombytes`. Preserve current behavior and provider identities. Existing record/struct pool unification can land on main; final any-type storage, bitset optimization and random-generator semantics remain R2/R6/R8. Main commit `12bed1bbf` is pushed; namespace acceptance records focused, shared, portability and published-seed fixpoint proof. Native forward integration is the next independent acceptance cut.

- [x] `plan-115ca43b9f0b0c0fd0` Make module and plain-namespace functions lowercase; keep nominal type
  - Make module and plain-namespace functions lowercase; keep nominal type static and instance methods camelCase, type/constructor names PascalCase, data/options fields unchanged, and required metamethod names exact. Handle comptime value providers separately from same-named types. Resolve the `arg.Command`/`arg.command` collision as provider `arg.command` and descriptor query `arg.descriptor`.

- [x] `plan-38a954d87101b17bea` Finish the public naming pass with assert.eq, assert.ne,
- [x] `plan-ea4c07e26955f8ae04` Move the existing watch-installed nupp.hotreload generation/poll table
- [x] `plan-b4851f4d5fbd5d2a50` Verify coroutine.Scope, Task and Scope:fork in the generated API;
- [x] `plan-816f9c85247595e928` Retire the remaining public nupp.util module: try, trywith and
- [x] `plan-9d946dd28dc5b421e3` Group terminal formatting, color mode and CLI table helpers under `io.cli`, using lowercase module functions.
- [x] `plan-24211db4836a53527f` Make API reference the combined top-level index for every documented module, globals and intrinsic types
  - Make API reference the combined top-level index for every documented module, globals and intrinsic types. Remove the separate LuaJIT index and retired wrapper/URL compatibility machinery at `8d8844d7c`. All 108 indexbody module links, 110 doctests and three-browser desktop/mobile checks pass.

- [x] `plan-196afcda003349c2c3` Badge exact Lua function names as Lua, including owned implementations, globals and file methods
  - Badge exact Lua function names as Lua, including owned implementations, globals and file methods. Use authoritative Lua APIs rather than library prefixes; Nupp-only and LuaJIT-only additions are not standard Lua. All 123 current expected functions pass the independent rendered badge audit at `8d8844d7c`;

- [x] `plan-65cafc478959703c62` Document builtin and user-defined annotations through the same API model
  - Document builtin and user-defined annotations through the same API model with an Annotation badge at `21b64d605`, pushed to main. The separate annotation reference route is removed; the language guide and all 30 prior examples are retained. The 27 built-in/directive declarations, 115 doctests, CLI/LSP/reference coverage, 200 link targets and three-browser presentation checks pass, along with the published-pin fixpoint. See the annotation archive.

- [x] `plan-0ca52a11267e91ed8e` Classify the parsed public declarations and documentation callable
  - Classify the parsed public declarations and documentation callable flags at `8d8844d7c`. The callable audit preserves 1,913 callable/access paths, 539 source files, 2,902 model declarations and 15 independent controls. Candidate contracts and bodies were read; this does not claim manual body review of every implementation. Official Lua evidence distinguishes exact names, naming analogies and mathematical or C abbreviations.

- [x] `plan-878c0b581b0c957471` Reconcile the original export surface against the actual checker before
- [x] `plan-51f65d8ddb95dae636` Apply the November 1 approved shortening families and update callers,
  - Apply the November 1 approved shortening families and update callers, conformance tests, generated references and examples: `utf8.length` and the Buffer, ByteView, sharedbytes Region, valuebuilder, vec2 and quat length queries become `len`; `math.quat.multiply` becomes `mul`; heap/SoA `allocate` becomes `alloc`; `io.path.separator` becomes `sep`; `math.vec2.distance` becomes `dist`. Keep `types.length`, which constructs a bounded type. Preserve private native operation identities and remove old public aliases after the accepting seed transition. The earlier audit remains a historical report-only checkpoint; these changes now have explicit user authorization.

- [x] `plan-a25cf8c5c526ca6a56` Remove callable, type, constant and other declaration leaves from the left navigation
  - Remove callable, type, constant and other declaration leaves from the left navigation. Retain the qualified module/submodule content tree and category links, with branches collapsed by default. Keep full symbol contents in API pages, the right outline, search and JSON. Main `4e18c4038` passes all 113 link targets and three-browser desktop/mobile checks.

- [x] `plan-c7de337316a39a5e9a` Correct parenthesized overload classification so table.insert appears
  - Correct parenthesized overload classification so `table.insert` appears as a function, and add the missing typed `table.move` declaration and docs. The pinned LuaJIT already supplies both functions and retains its handles. `Values` was a documentation category, not a `table.Values` API. Main `772adf6dc` also carries a portable Nupp fallback installed only when the host lacks `move`, including ordinary standalone bundles. Overlap, destination, nil-hole, negative-key, empty-range, raw access, numeric-boundary and error controls pass. The same body passes eight checks on the unchanged frozen VM. The provisional `560561930` image also executes ordinary canonical `table.move` calls, including adjacent int64 endpoint keys. Its candidate stages two and three match; final native integration and owned-core acceptance remain pending. See the scoped native receipts.

- [x] `plan-3ad000f0d3c1159529` Delete with acquisition parsing, CST nodes, checker regions, lowering
- [x] `plan-d1a023d6e7a3da9643` Migrate every source, test, benchmark, template and embedded example to
  - Migrate every source, test, benchmark, template and embedded example to ordinary `do`/`end` blocks and local owners. Preserve acquisition order, reverse cleanup, early drop, transfer, borrowing and control-flow behavior through the existing affine machinery; retain targeted refusal coverage.

- [x] `plan-f8b967997c54198e03` Delete the exact-scopes page and all syntax-specific grammar, reference,
  - Delete the exact-scopes page and all syntax-specific grammar, reference, diagnostic, documentation and editor entries or links. Document lexical owners directly; retain no historical syntax or migration route.

- [x] `plan-53c4980164d8957a7c` Format the coherent cut, check all source, run focused ownership,
- [x] `plan-4623b5fd6cc0b8f17c` Compare canonical coroutine, suspension, workers, io, terminal, debug,
  - Compare canonical coroutine, suspension, workers, io, terminal, debug, events, binary, types, own and serde facades with their backing exports and contracts. Record concrete mismatches; preserve valid private implementation names and explicitly deferred public homes.

- [x] `plan-f03536b6b0a79ea50f` Correct stale names, missing public alias prose and examples that lack their required context or network peer
  - Correct stale names, missing public alias prose and examples that lack their required context or network peer. Verify generated API descriptions, signatures, links and navigation against the current source.

- [x] `plan-0c6725d831e5e61f5b` Extend example checks to every docs page and both fence markers, parse
  - Extend example checks to every docs page and both fence markers, parse complete Lua examples, check the tour with earlier declarations, and execute selected safe facade examples plus the real loopback network example.

- [x] `plan-5fb696e4667226dc2b` Run affected documentation/runtime tests, render the configured site,
  - Run affected documentation/runtime tests, render the configured site, verify the published-pin fixpoint for the bundled declaration comments, then land and push the coherent main cut. Archive exact evidence and remove the audit worktree after integration.

- [x] `plan-e419ed6da148fd8cf1` Move the real filesystem implementation and contracts to io.files;
  - Move the real filesystem implementation and contracts to `io.files`; remove `nupp.io.files`. Use `setappid`, `appid`, and `AppPath` throughout app ID APIs, implementations, tests, and docs.

- [x] `plan-1225fed947d7997961` Combine argument parsing, derives, applications, terminal styles, and
  - Combine argument parsing, derives, applications, terminal styles, and tables in `io.cli`. Expose the host argument table as `io.cli.args`, keep it synchronized when runners replace argv, and remove the checked `arg` global and the old `arg`/`io.terminal` modules.

- [x] `plan-a8536aa11568866a65` Move the GPU namespace and its public children to io.gpu, retaining
  - Move the GPU namespace and its public children to `io.gpu`, retaining target identifiers, provider behavior, and private implementation identities.

- [x] `plan-2b03f28a2851fabb36` Move the real TLS implementation and contracts under io.net; A16 records
  - Move the real TLS implementation and contracts under `io.net`; A16 records the final factories, prefixed types and consolidated provider contract. Delete `io.tls` and `nupp.io.tls` forwarding/implementation copies.

- [x] `plan-774180aa5a69a37d45` Expose current structured process creation as io.popen(options), with
  - Expose current structured process creation as `io.popen(options)`, with public process types and provider contracts on `io`. Keep Lua's `io.popen(string, mode)` result pack, failures, and file cleanup. Move its implementation to `io.internal.process` and delete `nupp.io.process`. Final parked process semantics remain R3.

- [x] `plan-4c72b3db16fd70dea4` Use io.newreader for string, queue, buffer, and view sources;
- [x] `plan-f90f04bc71b9e6359b` Make authored builtin examples use direct namespaces
  - Make authored builtin examples use direct namespaces. Preserve user-module imports and truthful generated Lua, and prevent the formatter from adding builtin imports. Check this policy in all Nupp documentation fences.

- [x] `plan-a2be91ab8ef64a20b4` Keep byte I/O and clock namespace installers from selecting unused process or UUID providers
  - Keep byte I/O and clock namespace installers from selecting unused process or UUID providers. Preserve direct, aliased, and private-owner feature edges, Lua pipe behavior, provider selection, and loader-error identity. Advertise the existing static clock ABI needed by standalone pipe programs.

- [x] `plan-dea641211231c45a6f` Derive bounded AOT scope from executable imports, including generated prologues and discovered providers
  - Derive bounded AOT scope from executable imports, including generated prologues and discovered providers. Keep erased type imports in checking and invalidation, and retain actual path AOT units when their values are used. The native and Wasm SIMD compilation-unit checks must pass unchanged.

- [x] `plan-77eeef58c12dc6e155` Make launcher codegen detection use the provisioner's exact LLVM availability query
  - Make launcher codegen detection use the provisioner's exact LLVM availability query. Verify the actual exported codegen capability before accepting native or Wasm checks; a stale marker is not capability evidence.

- [x] `plan-531f0db5510971ba2b` Build an accepting Lua bootstrap whose source includes the frozen private
  - Build an accepting Lua bootstrap whose source includes the frozen private files/process/TLS modules only for the preceding seed's dependency closure. Publish and pin the verified artifact before final-source cold acceptance; keep those frozen copies out of the final main cut. A source-only seed4 run proved its retired staged-source fallback is incompatible after deletion. Coordinate the native counterpart with R5's separately authorized endpoint.

- [x] `plan-a41e74fcbc5bfd7e3b` Format, run focused namespace/runtime/docs coverage, check the wider
  - Format, run focused namespace/runtime/docs coverage, check the wider compiler/runtime boundary, and prove a cold published-pin rebuild/fixpoint. Render the API and verify canonical homes, links, and navigation.

- [x] `plan-6154d6fee3fd1bee57` Commit, integrate, push to main, archive exact evidence, and remove both task worktrees and their merged local branches
- [x] `plan-edddd2cf724bd4217b` Audit Markdown and source examples, remove redundant scope wrappers, and
  - Audit Markdown and source examples, remove redundant scope wrappers, and preserve required loans, task settlement, reducer regions and generated Lua.

- [x] `plan-7a054d2c9afd668793` Rename the buffer capacity method, update its contract, implementation,
  - Rename the buffer capacity method, update its contract, implementation, callers and docs, and verify reserved capacity preserves length and contents.

- [x] `plan-a18a8855e262bf3c9c` Format, run affected buffer/scalar and documentation/example checks, render
  - Format, run affected buffer/scalar and documentation/example checks, render the docs, and verify the pinned compiler fixpoint.

- [x] `plan-65fd2482bc674412d0` Commit, integrate and push to main; archive the receipt and remove the task worktree after integration.
- [x] `plan-7b12c7ad214d8fc12a` Move profiling implementation, compiler/intrinsic identities, consumers,
  - Move profiling implementation, compiler/intrinsic identities, consumers, source resources, CLI tooling and documentation to `debug.profile`.

- [x] `plan-ff015f61ea943d50a2` Consolidate declarations and discovery identities, update providers and
  - Consolidate declarations and discovery identities, update providers and fixtures, delete the seven retired contract modules without aliases.

- [x] `plan-94937c75b2c19bcb59` Format and validate affected compiler, provider, profiling, shadowing and
  - Format and validate affected compiler, provider, profiling, shadowing and cache controls; complete a cold build and published-pin fixpoint.

- [x] `plan-59725ff2ab787a50f7` Build and audit documentation, including canonical API pages, collapsed
  - Build and audit documentation, including canonical API pages, collapsed module navigation and removal of empty `nupp.system/time/util` branches.

- [x] `plan-85eeb47b641332716d` Land A13 profiling and preserve its evidence
  - Commit, integrate and push main; archive evidence and remove the task worktree after integration.

- [x] `plan-20737a493ecfd3e1a5` Move declarations, compiler recognition, diagnostics and callers to the
  - Move declarations, compiler recognition, diagnostics and callers to the approved `types` names; remove old `nupp` members.

- [x] `plan-fd805db80f7fc818aa` Update reference prose, examples, playground source and module docs.
- [x] `plan-32ae86255b996abbbc` Format, run focused and integration controls, verify a source-only cold
  - Format, run focused and integration controls, verify a source-only cold build and published-pin fixpoint, and build/audit the docs.

- [x] `plan-7508400563a669275b` Land A14 layout queries and preserve their evidence
  - Commit, integrate and push main; archive evidence and remove the task worktree after integration.

- [x] `plan-0f518c66300faf0b7a` Prepare and verify a bootstrap prerequisite carrying the new type names
  - Prepare and verify a bootstrap prerequisite carrying the new type names. Publish a Lua prerelease before the compiler's own sources use those names.

- [x] `plan-94edc3b42c7cf9a4c5` Migrate declarations, namespace exports, compiler lookup and all callers.
- [x] `plan-ec44227662dc1b5b78` Update examples and module documentation; keep file methods' Lua badges
  - Update examples and module documentation; keep file methods' Lua badges and keep the left navigation limited to content branches.

- [x] `plan-e97d54f02d414d06c4` Format, run focused and shared coverage, build/audit docs and verify the
  - Format, run focused and shared coverage, build/audit docs and verify the final tree cold-builds and reaches a three-stage fixpoint from its published pin.

- [x] `plan-b95c29c6b9de26d502` Commit, integrate and push main; archive receipts.
- [x] `plan-f5184f7650e62fbbb9` Remove the task tree after the approved A16/A17 follow-ups finish.
- [x] `plan-05a1f445a583a45c90` Move the API, provider contract and callers; delete the old public module.
- [x] `plan-5b7da0bca9e33a591e` Update module docs, examples, manifests, namespace discovery and tests.
- [x] `plan-e9d7e61cb08d368931` Format and run TLS, networking, provider and documentation coverage;
  - Format and run TLS, networking, provider and documentation coverage; verify cold build and fixpoint if compiler-owned resources change.

- [x] `plan-d17b8ade47b86692da` Land A16 TLS on main and preserve its evidence
  - Commit, integrate and push main; archive evidence.

- [x] `plan-36722a037018b7c55e` Remove the A16 TLS worktree after integration
  - Remove the task tree after integration.

- [x] `plan-f7be1d486855b86137` Move modules, namespace exports, manifests, provider contracts and callers.
- [x] `plan-9519db3587ca8604d7` Update docs, examples and navigation; remove binary.hash references.
- [x] `plan-0fbee45bcbfdaa548a` Format and run hashing, provider, compiler and docs coverage; verify the
  - Format and run hashing, provider, compiler and docs coverage; verify the source-only cold build and fixpoint after bundled paths change.

- [x] `plan-5df2dd02d85c78592e` Land A17 hashing on main and preserve its evidence
  - Commit, integrate and push main; archive evidence.

- [x] `plan-f432c70c13b141783d` Remove the A17 hashing worktree after integration
  - Remove the task tree after integration.

- [x] `plan-afe6c37cf0c47b4859` Move the type, factories, callers, bundled resources, provider identity, and API documentation together.
- [x] `plan-b1d7f8ed736118a09c` Accept string | io.Path in io.open and io.lines, and accept paths
- [x] `plan-b66b137e8cf73b7fea` Preserve existing path support in filesystem, HTTP file body, and process
  - Preserve existing path support in filesystem, HTTP file body, and process working-directory APIs; do not convert arbitrary string arguments to paths.

- [x] `plan-05e4cba7b935651f61` Keep path-provider initialization lazy when byte I/O alone is loaded.
- [x] `plan-18202c2445f869cc7d` Pass focused and shared checks, generated docs, and the published-pin fixpoint; push the accepted source to main.
- [x] `plan-0ca67aeb45d64ffacc` Remove the accepted task tree and source-only build after saving receipts.
- [x] `plan-0ff9acc34a60967aea` Move URI factories, canonical type identity, nested components, provider
  - Move URI factories, canonical type identity, nested components, provider identity, callers, bundled resources, and inline documentation together.

- [x] `plan-a130a8f1a45b2b0b6f` Nest Error and Process contracts and migrate all callers and provider IDs.
- [x] `plan-11c6c69f57f3bf75d9` Replace the exit factory and method with plain data, preserving killed and timed-out semantics in success tests.
- [x] `plan-098cc7859e7115a359` Move line adaptation to the Reader default method and remove its factory.
- [x] `plan-fe931e35aa68fc6a3a` Verify pure byte I/O still initializes no URI or process provider.
- [x] `plan-1e825ef2633aa07aac` Pass focused and shared checks, generated docs, cold published-pin build,
  - Pass focused and shared checks, generated docs, cold published-pin build, and fixpoint; push the accepted cut to main and save evidence.

- [x] `plan-6298506b43a582bfc1` Remove the accepted task worktree and source-only validation build.
- [x] `plan-bc3589f28fa2182f07` Move the module, compiler identities, bundled source paths, callers, and documentation to `debug.log`.
- [x] `plan-d039f270955af3eb57` Verify lazy argument evaluation, format checks, aliases, lexical shadowing,
  - Verify lazy argument evaluation, format checks, aliases, lexical shadowing, module/line metadata, shared warning routing, and component packaging.

- [x] `plan-1de9b7f662d5281058` Pass shared checks and the published-pin fixpoint; rebuild and audit docs.
- [x] `plan-738f0c260c067b222f` Land A20 logging and close its worktree
  - Push main, save evidence, and remove the integrated worktree.

- [x] `plan-170dad5523ba823940` Implement and migrate the byte/scalar adapters and duplex file behavior.
- [x] `plan-60da1dec0e165f6bec` Move hex/Base64 and update live callers, manifests, tests, and docs.
- [x] `plan-d722692ceac6822188` Suppress nil-only result sections and indent generated detail lists.
- [x] `plan-64c62ed0a0ca9ce614` Pass focused/shared checks, published-pin fixpoint, and rebuilt-site audit.
- [x] `plan-354cbdd4163bd89bff` Land A21 byte encodings and close their worktree
  - Push main, save evidence, and remove the integrated worktree.

- [x] `plan-55437175c6a6fc349c` Move the implementation, imports, bundled resources, and CI path rule.
- [x] `plan-480df608efc980864d` Verify provider behavior, application import refusal, packaging, docs, and the pinned compiler fixpoint.
- [x] `plan-9248362c1217c54007` Push main at 5178a9caa and rebuild the docs.
- [x] `plan-a27ce345fb2c887c16` Implement the three namespace moves and migrate live callers.
- [x] `plan-ee058697c57040b033` Validate random calls and generators, SPI discovery and packaging, editor
  - Validate random calls and generators, SPI discovery and packaging, editor navigation, host embedding/browser channels, shared checks and fixpoint.

- [x] `plan-cc13f038a4493d9412` Build and audit the docs, push main, and save acceptance evidence.
- [x] `plan-51260a4214dabff691` Move the public modules, wait operation, metadata and live callers.
- [x] `plan-e435706a7025b35f07` Validate typing, effects, waits, cancellation, providers and fixpoint.
- [x] `plan-73fa93fec66f458c6a` Build and audit docs, push main and save acceptance evidence.
- [x] `plan-01c7f1d9f4b1aed72e` Audit current namespace, provider, and storage-lifetime descriptions against
  - Audit current namespace, provider, and storage-lifetime descriptions against main's implementations; correct stale logging and intrinsic references.

- [x] `plan-5491b4f6d15580fdf4` Check complete guide and API examples, parse Lua examples, and execute ten
  - Check complete guide and API examples, parse Lua examples, and execute ten self-contained facade, memory, and text examples. Initialize SoA storage before reading it in both published examples.

- [x] `plan-25e2596181b9b99ada` Repair recursive public member paths and explicit outline targets
  - Repair recursive public member paths and explicit outline targets. Keep callable module headings, group headings, and member summaries distinct from public declaration anchors, with regression checks.

- [x] `plan-cb876c2cab26bbbada` Build and audit the full site, verify the published-pin fixpoint, push main, and save the acceptance evidence.
- [x] `plan-68bc11bd7c2bf3a154` Move the 274 suites out of the flat test root into compiler/, tools/,
  - Move the 274 suites out of the flat test root into `compiler/`, `tools/`, `stdlib/`, and `integration/`; use current public API names for suite IDs.

- [x] `plan-85414aec33a33df436` Move subject-specific harnesses and fixtures with their tests, retain
  - Move subject-specific harnesses and fixtures with their tests, retain shared fixtures and helpers, and update scripts, workflows, and documentation.

- [x] `plan-a87486be4d5bef7662` Discover nested Lua and Nupp suites, reject duplicate IDs, exclude
  - Discover nested Lua and Nupp suites, reject duplicate IDs, exclude fixture/artifact directories, and preserve worker catalogs and execution lanes.

- [x] `plan-0793157a57fde91474` Compare the discovered catalog with all 274 original suites and pass the
  - Compare the discovered catalog with all 274 original suites and pass the focused runner/CI checks, including nested serial and parallel execution.

- [x] `plan-b3c9eb8e2637acbd8e` Complete broad local acceptance and focused repairs, pass the pinned
  - Complete broad local acceptance and focused repairs, pass the pinned fixpoint and docs build, and push main as `f48f0013b`.

- [x] `plan-1a98169b2534e028c7` Flatten assert, own, and io.cli; update bundled
- [x] `plan-063c1f96f37173f6a6` Verify module resolution, affected APIs, docs, and the pinned fixpoint;
  - Verify module resolution, affected APIs, docs, and the pinned fixpoint; confirm no other leaf module contains only `init.nupp`, then push main as `5660a82b7`. Evidence: `evidence/main-flatten-init-modules-2026-11-03/`.

- [x] `plan-a894ea96f754bcc50c` Add a reusable syntax-aware conversion shared by LSP code actions and a
  - Add a reusable syntax-aware conversion shared by LSP code actions and a batch preview/write script, with tests for binding and identity preservation.

- [x] `plan-e257202eb3ae2c5f7e` Convert 149 modules accepted by the syntax-aware refactor; record the
  - Convert 149 modules accepted by the syntax-aware refactor; record the remaining inventory in `reports/direct-module-exports-audit-2026-11-03.md`.

- [x] `plan-7f048c307605cc1ef1` Extend the refactor to promote typed local functions published under their
  - Extend the refactor to promote typed local functions published under their own names; convert six documentation modules and their 28 local function publications. Landed as `14b6161af`; 282 focused tests, docs build, and pinned fixpoint passed. Evidence: `evidence/main-direct-export-functions-2026-11-03/receipt.md`.

- [x] `plan-192a4498f29806a711` Convert the seven remaining automatically eligible compiler/tool modules,
  - Convert the seven remaining automatically eligible compiler/tool modules, including direct declarations for both named highlighting implementations. Landed as `e8c417d42`; shared and focused tests, benchmark CLI smoke, docs, and pinned fixpoint passed. Evidence: `evidence/main-direct-export-seven-2026-11-03/receipt.md`.

- [x] `plan-c4b45f917e45eeffbc` Verify affected APIs, the compiler, docs, and the pinned fixpoint; push main
  - Verify affected APIs, the compiler, docs, and the pinned fixpoint; push main. Landed as `f0e8ae604`; evidence: `evidence/main-direct-module-exports-2026-11-03/receipt.md`.

- [x] `plan-78c7ee011408f98826` Move all 399 descriptions across source, benchmarks, and test fixtures; preserve their text and annotations.
- [x] `plan-3e7df475ec356aa638` Read module documentation above the declaration, keep imports below it,
  - Read module documentation above the declaration, keep imports below it, and update the documentation rules, examples, and reference harness.

- [x] `plan-0b228519551e491c35` Verify description and executable-token preservation, focused tests,
  - Verify description and executable-token preservation, focused tests, documentation builds, formatting, and the pinned fixpoint; push main as `f99001f98`. Evidence: `evidence/main-module-doc-placement-2026-11-03/receipt.md`.

- [x] `plan-cb133259d4a7e75b6e` Remove builtin providers/select calls from every library facade,
- [x] `plan-2956565d097eab79e8` Emit direct target imports for native/browser bindings
  - Emit direct target imports for native/browser bindings. Preserve one implementation identity and optional clock/worker facilities without making unused native services part of the artifact.

- [x] `plan-fc7fdba119d8b34afd` Move implementation contracts private, remove public builtin .spi
  - Move implementation contracts private, remove public builtin `.spi` modules and the public `package.nupp` declarations, and preserve functional public types on their subject APIs.

- [x] `plan-a2ae4dd5f1383619ac` Keep descriptor validation, error identity, ownership, and resource cleanup checks
  - Keep descriptor validation, error identity, ownership, and resource cleanup checks. Replace builtin override fixtures with direct implementation fixtures and target-conformance checks; preserve user-package discovery.

- [x] `plan-3a2675a439edabe5f5` Verify application imports refuse private contracts and generated bindings carry only the target's implementation.
- [x] `plan-a1d15f033e15947bb2` Update docs, pass focused/shared tests, packaged-target checks, docs
  - Update docs, pass focused/shared tests, packaged-target checks, docs generation, and the pinned compiler fixpoint; publish any accepting bootstrap required by removed source paths before changing its pin.

- [x] `plan-2c4be2ddca13852339` Push main as 3eaf561a0 and record the source/artifact receipts.
- [x] `plan-e67f75c76e521515ae` Consolidate public FIFO construction and typing at string.buffer and
  - Consolidate public FIFO construction and typing at `string.buffer` and `string.buffer.Buffer`. Delete public `nupp.text` and its duplicate Buffer declaration; retain the private table FIFO implementation for conformance. Preserve native constructor/object identity, pointer operations and codecs.

- [x] `plan-2512d3100c0b2f8c14` Move nupp.mem.sharedbytes.Region to io.Bytes, with factories
- [x] `plan-e696db59f35ffcf6d1` Consolidate record/struct pooling at table.newpool(T, size) and
- [x] `plan-1abd5508ee5018f229` Migrate callers, examples, test locations, source resources, public type identities and docs
  - Migrate callers, examples, test locations, source resources, public type identities and docs. Remove retired names without public aliases. Keep private native bridge IDs unchanged; no native engine ABI change is part of this cut.

- [x] `plan-ca1dfc9a6ddbbbaf5d` Pass focused pool/FIFO/Bytes/JSON/provider checks, the shared lane, packaged
  - Pass focused pool/FIFO/Bytes/JSON/provider checks, the shared lane, packaged worker/transfer checks, documentation generation, formatting and pinned three-stage compiler fixpoint.

- [x] `plan-34c7d5fd00c7f0ef36` Push main, save source/artifact receipts and remove the task worktree
  - Push main, save source/artifact receipts and remove the task worktree. Main `a44b773d1`; evidence: `evidence/main-storage-surface-2026-11-03/receipt.md`.

- [x] `plan-7b2cf141552d6f461a` Move the existing runtime query to types.layoutof(T), document it with
- [x] `plan-83a06d0be65ceb715d` Fold os.host.pump into os.host.newpump, os.host.Pump and nested
- [x] `plan-841cccc37a764074a5` Move nupp.mem.array, nupp.mem.heap and nupp.mem.soa intact to
- [x] `plan-cfd2ac3bdcc8d35696` Document own.drop and every other public ownership intrinsic missing
- [x] `plan-e4a0316b02828faccf` Pass focused/shared checks, target lowering checks, host embedding,
  - Pass focused/shared checks, target lowering checks, host embedding, documentation examples/build and pinned compiler fixpoint. Save evidence, push main and remove the task worktree.

- [x] `plan-8057846b9168457d7a` Recognize direct builtin pcall and xpcall operands by their resolved
- [x] `plan-ad242c51258365474a` Preserve successful nil/false, handler error types, raised-value identity,
  - Preserve successful nil/false, handler error types, raised-value identity, single evaluation, discarded-owner checks, first-result ownership and cleanup on return/break/continue. Preserve ordinary suffix rules and shadowed names.

- [x] `plan-d1a704845f8a14df83` Update the language page, CLI reference and diagnostic guidance
  - Update the language page, CLI reference and diagnostic guidance. Keep ordinary protected-call behavior unchanged outside the suffix.

- [x] `plan-912b9f5fda4e3deba5` Pass focused/shared, ownership, documentation and pinned fixpoint checks;
  - Pass focused/shared, ownership, documentation and pinned fixpoint checks; rebuild docs, save evidence, push main and remove the task worktree. Main `021f19a4f` is pushed; 42 focused, 715 targeted and 2,320 shared cases pass with zero skips, as do the pinned fixpoint and main documentation build.

- [x] `plan-854e002660f17ff3cf` Mark filesystem declarations internal and verify checked application
  - Mark filesystem declarations internal and verify checked application imports/qualified paths refuse access while `io.files` retains its types.

- [x] `plan-a1d020931a8c9202ec` Move and document coroutine.Worker; migrate callers, runtime-feature
- [x] `plan-31ef1e57cc9062d593` Flatten cancellation helpers, preserving task/provider recognition,
  - Flatten cancellation helpers, preserving task/provider recognition, cancellation cleanup and provider initialization without cycles.

- [x] `plan-fb2aa834b86da20318` Pass affected tests, shared checks, pinned fixpoint and docs build;
  - Pass affected tests, shared checks, pinned fixpoint and docs build; save evidence, push main and remove the integrated task worktree.

- [x] `plan-601e0689216ce3ef6f` Extract explicit callable initializer casts as function contracts, preserving
  - Extract explicit callable initializer casts as function contracts, preserving annotations, outer casts and source-owned signatures when Lua declarations merge.

- [x] `plan-5d5c454b061f95c9c5` Include every named overload parameter and each result alternative in
  - Include every named overload parameter and each result alternative in callable-binding documentation instead of describing only its widest arm.

- [x] `plan-c8314a9624b05019d0` Document Path inputs and both popen forms with public names and examples;
  - Document Path inputs and both popen forms with public names and examples; verify the public Path factory in native process tests and run a real program.

- [x] `plan-f6155f39d925fe5b66` Pass focused documentation/I/O tests and pinned fixpoint; build and inspect
  - Pass focused documentation/I/O tests and pinned fixpoint; build and inspect the generated site, save evidence, push main and remove the task worktree.

- [x] `plan-38382ec098097d68b6` Preserve forms through extraction, callable namespaces, public projections, JSON output, link rewriting, and search text
- [x] `plan-7130baad90a4d82c92` Render separate contracts under one entry without mixing argument/result
  - Render separate contracts under one entry without mixing argument/result alternatives; retain normal declaration rendering and omit nil-only results.

- [x] `plan-bb7560f0cbf03a3e28` Apply the layout to both existing io.popen contracts and document authoring.
- [x] `plan-307939508ca598d88a` Pass focused docs/heading tests and pinned fixpoint, inspect desktop/mobile
  - Pass focused docs/heading tests and pinned fixpoint, inspect desktop/mobile output, rebuild main docs, push main, and remove the integrated worktree.

- [x] `plan-37b5acb676fd3b60f5` Implement the single acquisition contract, File methods, wrappers, native status details and private consuming cleanup
- [x] `plan-ac06268cd8543e5336` Migrate compiler/tool/test callers and current documentation examples.
- [x] `plan-a1df7116a44ca1293e` Pass process, checker, documentation and native tests, then the shared lane
  - Pass process, checker, documentation and native tests, then the shared lane and pinned-seed fixpoint; build the API docs and publish main.

- [x] `plan-5fd115f50eff33201a` Implement the unified File contract, borrowing byte views, browser routing,
  - Implement the unified File contract, borrowing byte views, browser routing, standard streams and canonical prelude File cleanup. Source-defined instance methods preserve the existing File identity.

- [x] `plan-19ba4e35e04809359f` Delete the duplicate acquisitions and whole-file conveniences, migrate
  - Delete the duplicate acquisitions and whole-file conveniences, migrate callers and documentation, and preserve private backend boundary tests.

- [x] `plan-23b7434d272e0615d5` Pass native/browser adapter, ownership, filesystem, Process, documentation
  - Pass native/browser adapter, ownership, filesystem, Process, documentation and affected tooling checks; pass the shared lane and pinned-seed fixpoint; build docs and push main.

- [x] `plan-8df20e775fa0ef3c7d` Extend the canonical OS functions, delete their filesystem copies and
  - Extend the canonical OS functions, delete their filesystem copies and migrate callers, and remove public transfer accounting.

- [x] `plan-4c10165d4b97d53c26` Add temporary-name deprecation and preserve its declaration metadata.
- [x] `plan-c7add528f9021f0f47` Pass shared and focused checks, all optimization-level dependency checks,
  - Pass shared and focused checks, all optimization-level dependency checks, the final pinned-seed fixpoint, browser bundle, and generated docs checks.

- [x] `plan-fcb6c5182ff627e0c2` Consolidate UUID runtime and checked exports, feature discovery, callers,
  - Consolidate UUID runtime and checked exports, feature discovery, callers, docs, and examples; remove both old public names without aliases.

- [x] `plan-974529bc9833f9c3c2` Verify the OS suite, affected integration cases, GPU-cost routing,
  - Verify the OS suite, affected integration cases, GPU-cost routing, exact-source pinned fixpoint, and generated docs; push to main.

- [x] `plan-6913f97744e29d82c3` Restrict the UUID version parameter to the literal union 4 | 7;
  - Restrict the UUID version parameter to the literal union `4 | 7`; accept union-typed inputs and reject other literals or unrestricted integers. Keep runtime validation for unchecked Lua calls. Pushed at `13e2ff889`; the final combined pinned fixpoint and docs pass with A41.

- [x] `plan-7be768bbf01fea4e3b` Migrate the eval libraries and CLI entry points to os, including
  - Migrate the eval libraries and CLI entry points to `os`, including temporary directories, tuple directory iteration and `stat` kind checks. Cover recursive copying and cold logger loading. Pushed at `ad5ba5990`;

- [x] `plan-31cd832a5531c41cdd` Implement the builder and migrate every production caller
  - Implement the builder and migrate every production caller. Delete `writetable`, root-level cell helpers, and the old cell/column/options types without aliases. Implementation commit: `1ea9c97fd`.

- [x] `plan-a86fa5507e0dbd2ddc` Update the guide and generated API contracts
  - Update the guide and generated API contracts. Pass 13 focused checks, the 12-case integration rerun, and the five UUID/docs follow-up checks. Refilling 4,096 warmed rows/cells measures 0 KiB allocated on LuaJIT.

- [x] `plan-481cd352754eee5568` Complete the final combined pinned fixpoint, rebuild docs and push both
  - Complete the final combined pinned fixpoint, rebuild docs and push both commits to main (`1ea9c97fd` and `13e2ff889`).

</details>
