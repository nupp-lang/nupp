---
category: Runtime
---

# Native core landing

## Design

The native core rollout replaced the Rust executor on core-dev.
The [runtime spec](../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md)
tracks post-landing work.

### Native runtime landing

On 2026-12-02 the owner accepted `nr-combined-acceptance`, called
`combined-acceptance` in this spec, for
[`e0b815c24bc79777a6c373be17a758d300dd89b2`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2).
That revision landed on `core-dev`. Generated C is the default on the five
supported bootstrap targets. The Rust executor and the
Cranelift/CLIF paths were removed.

- macOS ARM64 passed 3,048 shared, 1,039 shell, 1,424 isolated and both
  single-worker `awaits-core` cases. The malformed-slot selection passed
  2,942 assertions and the named catalog CI selection passed 5,872
  assertions in normal and spill modes. The five previously hanging
  runner suites passed all 75 tests.
- All 25 macOS compiler and runtime outputs matched across three stages.
  The measured self-build took 388.04 seconds. A new seed passed a cold
  bootstrap. The SHA-256 digests are recorded below.
- The [published bootstrap pins](https://github.com/nupp-lang/nupp/blob/e0b815c24bc79777a6c373be17a758d300dd89b2/scripts/toolchain.pins)
  use verified native archives in seed releases .4 through .7.
- The macOS from-empty no-Rust proof passed in 1h00m23s cold and 32m42s
  warm, with 21 cases per pass, two offline relocations and a clean
  invocation audit. The [hosted no-Rust job](https://github.com/nupp-lang/nupp/actions/runs/46955427017/job/143729039288)
  passed too.
- The pinned Linux x64 VM passed all 131 native tests. The
  [Linux ARM64 fixpoint](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143760909138)
  passed in 13m48s. [Windows x64 native CI](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143756551299)
  passed. [Windows ARM64](https://github.com/nupp-lang/nupp/actions/runs/46947899012/job/143732523520)
  passed all 19 guest cases and 57 focused compiler cases with one skip.
- [Required post-push CI](https://github.com/nupp-lang/nupp/actions/runs/46960473712)
  finished with 40 successful jobs and four skips. All
  [four supplemental hosted macOS catalog shards](https://github.com/nupp-lang/nupp/actions/runs/46955427017)
  reached the 330-minute job limit. Their batch watchdogs fired
  after 14,280 seconds, and the jobs spent the remaining time
  retrying cases individually.

| Output | SHA-256 |
| --- | --- |
| macOS ARM64 seed archive | `e660336f893e6a9da5da98f32a6122a2469c8b7391a7bbd3b4ba2359b5bd1b31` |
| Compiler bundle | `32581ef2869098e45343c60b626cbf6cda82bb374006a4ca989c3cd892f1fb76` |
| Runtime | `70f38698aa74fcebaaae6d1a3fba878045cfc970efab409475a46a657ac35160` |

### Main changes since the merge base

These main commits since the merge base
[`556c815bb`](https://github.com/nupp-lang/nupp/commit/556c815bb4f401cc39b9775ee183ca435b5f19ae)
are ported to core-dev or not needed there. Each entry names the parts
not needed, the reason and the core-dev equivalent.

#### Logical native libraries

Core-dev builds only `binary` targets: `src/nupp/tools/build/project.nupp`
refuses `modules`, `bundle` and `component` builds because they produced
Lua, and `reload` is valid only for a `component` target
(`src/nupp/tools/build/manifest.nupp`). A main test that builds one of
those targets is ported as a direct call to the code it reaches.

- [`7519e4f0d`](https://github.com/nupp-lang/nupp/commit/7519e4f0d4a990e30b9e2dc22af8e9f9b9050d80)
  Resolve logical native libraries from project manifests. Core-dev
  carries it as
  [`d3afb9f40`](https://github.com/nupp-lang/nupp/commit/d3afb9f40a2e9c05e3d3dec38581910de9236a96),
  adapted to VM programs, with its eight `projectmanifesttest` cases.
  Its Cargo dependency libraries, their target check and the Cargo lines
  of those cases are not needed: #754 removed Cargo dependencies with the
  Rust VM, so a logical library comes only from `libraries` or a C
  dependency.
- [`c9a50386c`](https://github.com/nupp-lang/nupp/commit/c9a50386c3569595688436a21446ee56f267999f)
  Load checked native libraries through their resolved paths. It changes
  the Lua generator's `__nuppLib` loader, which
  [`f3af15545`](https://github.com/nupp-lang/nupp/commit/f3af155452ba6f2832a2dfbdf4a5c0370f9e304d)
  deleted from core-dev, and its five `cdeftest` cases assert on that
  loader's text or run it against a fake FFI. They are not needed.
  - On core-dev, VM lowering binds each declaration to its binding's
    resolved reference and refuses an unresolved one with NUPP2912
    (`src/nupp/compiler/vm/legacylower.nupp`,
    `src/nupp/compiler/vm/taggedforeign.nupp`,
    `src/nupp/compiler/vm/nativeos.nupp`).
    `projectmanifesttest/nativeForeignDescriptorsUseResolvedIdentitiesAndRejectMissingInputs`
    covers the resolved identity and the refusal, in place of
    `checkedLibraryPathsDriveOrdinaryAndCountedBindings` and
    `missingLogicalLibrariesFailOnlyWhenTheirBindingsAreEmitted`.
  - The core bridge loads an absolute Windows path with `LoadLibraryExW`
    and the DLL's own directory (`native/corebridge/hostwin64.h`), in
    place of the Lua preload that
    `windowsLibraryPathsPreloadTheirExactAbsoluteFileAndStayRooted`,
    `nativeLibraryFailuresKeepLogicalNamesPathsAndLoaderReasons` and
    `windowsLibrariesFindAnAdjacentDllAfterRelocation` checked.
- [`e2b20f847`](https://github.com/nupp-lang/nupp/commit/e2b20f847aab7cbb7ba8841a0ca65f25a601ce0a)
  Stage logical native libraries with their target artifacts. Core-dev
  carries its staging, sidecar and test-build input code as `d3afb9f40`
  (`src/nupp/tools/build/libraries.nupp`). Its `projectclinktest` cases
  build Lua modules, bundles and components, so each is ported to
  `projectnativetest` as a direct call or covered there:
  - `logicalLibrariesStageTheirUsedClosureAndRefreshChangedFiles`,
    `logicalLibraryDestinationCollisionsAreRefused`,
    `logicalLibraryCollisionsFollowTheTargetFileSystem` and
    `standaloneLogicalLibrariesRefuseSharedSidecars` are ported as
    `libraries.stage` and `libraries.input` calls.
  - `logicalLibrariesTravelBesideBundlesAndComponents` is ported as
    `logicalLibrariesTravelBesideTheirArtifact`, a `libraries.beside` call.
  - `aLogicalCDependencyNeedsNoGeneratedBinding` is not needed.
    `projectmanifesttest/projectResolutionReadsCompletedNativeDependencyRecords`
    covers a C dependency resolved under its own name, and
    `projectnativetest/logicalLibrariesTravelWithCoreBinariesAndSurviveBothCaches`
    covers a moved output loading its library.
  - `standaloneLogicalLibrariesUseStaticDependencies` is not needed: core
    binary targets refuse `standalone` (`src/nupp/tools/build/project.nupp`).
  - `projectcargotest/aLogicalCargoDependencyUsesItsActualCrateLibrary` is
    not needed: #754 removed Cargo dependencies.
- [`9f234f819`](https://github.com/nupp-lang/nupp/commit/9f234f819b983672b43a495afbe5060a77cdae06)
  Preserve logical library identity during reload and cleanup.
  - Core-dev carries its Windows case-alias cleanup as `d3afb9f40`, now
    in `project.retireOutputs` (`src/nupp/tools/build/project.nupp`).
    `removingACaseAliasKeepsTheLibraryTheTargetStillOwns` is ported to
    `projectnativetest` as a direct call to it.
  - Core-dev carries its static binding check in
    `src/nupp/compiler/check/foreigndecls.nupp`. Its NUPP2904 case in
    `projectmanifesttest/checkedCdefIdentityUsesTheResolvedLibrary` is
    ported as written.
  - Its watch session changes are ported in
    `src/nupp/tools/hotsession.nupp`: the authored name is decoded as the
    checker decodes it, an explicit `hotreload.libraries` pin replaces a
    logical resolution even when the file is missing, and a logical
    library's declared companions are watched.
    `projectLogicalLibrariesPinAndObserveTheirCompanions` and
    `explicitHotLibraryPinsOverrideLogicalResolutionIncludingMissingFiles`
    are ported to `hotreloadtest`. The session half of
    `rawDefaultLibraryNameStillUsesTheLoaderAndCanBePinned` is ported as
    `rawDefaultLibraryNameCanBePinned`.
  - Not needed: its Lua generator half, which is
    `logicalLibraryPinsPreferDecodedAuthoredNames`, the loader text in
    `rawDefaultLibraryNameStillUsesTheLoaderAndCanBePinned` and the
    `cdeftest/fromClauseBindsNamedLibrary` quoting change. Also not
    needed: its reload component pins (`config._reloadLibraries`, the
    `compilerRuntime` guard and the generator's `hotLibraries`) with
    `reloadComponentsStageTheirConfiguredLogicalLibrary` and
    `reloadComponentsPinFreshNativeProducers`. Core-dev builds no
    `component` target, the only kind `reload` is valid for.

#### Other compiler project changes

These are main's other commits in `src/nupp/compiler/project/` and
`tests/compiler/project/`. Main's merges
[`872c73c2e`](https://github.com/nupp-lang/nupp/commit/872c73c2e5de18d2a875e13f7de8c969b6bd76c0),
[`9cc0d1d47`](https://github.com/nupp-lang/nupp/commit/9cc0d1d47f021d755bd420ef8c4aee4f8789e936),
[`94a189096`](https://github.com/nupp-lang/nupp/commit/94a189096565a1e267aa534343d04759b46e96f9)
and
[`066abea37`](https://github.com/nupp-lang/nupp/commit/066abea377465e09a1decddfda29b091dca2a7df)
resolve nothing there of their own.

- [`25956088b`](https://github.com/nupp-lang/nupp/commit/25956088b7b7dc4fa6649c7b15f7e6644152d899)
  Recheck modules after reading incomplete cycle interfaces. Core-dev
  carries it as
  [`fb39ec2b1`](https://github.com/nupp-lang/nupp/commit/fb39ec2b11af729f563715f36db891eb3079bcd1),
  with `projectmoduletest/moduleChecksAgainstPartialCycleInterfacesAreCheckedAgain`.
- [`12e58aa03`](https://github.com/nupp-lang/nupp/commit/12e58aa030deea04aa398998fba4668dea46fdc9)
  Stamp stored checks with the carried library sources. Ported: the
  carried maps live in `src/nupp/compiler/project/carried.nupp`, and
  `fingerprint.declarationFingerprint` covers every carried `.nupp` source
  but templates, and every file those maps name. Its two `cachestamptest`
  cases are ported as written.
  - On core-dev the native core runs its compiler out of `src`, where
    `nupp.compiler.bundledlist` listed the compiler's own directory as the
    carried root. It now lists the checkout there, as
    `nupp.compiler.bundled.source` reads it.
    `theCarriedTreeHoldsEveryCheckedLuaModuleTheStampCovers` covers it.
- [`f77edc0b2`](https://github.com/nupp-lang/nupp/commit/f77edc0b2e184c05f80eb9a3730ff145081c6812)
  Resolve carried declarations to the worker's own copy. Ported as
  written, with `interfaceimagetest/usesTheReadersOwnCarriedDeclaration`.
- [`6db25a5a4`](https://github.com/nupp-lang/nupp/commit/6db25a5a4c8a15f2386ec564f3d7d9ea8a7d2790)
  Keep a carried module's types when the runtime compiles it. Ported in
  `envMod.checkModuleSource`. Main's `nupp run` case in `runtimetest` is
  ported as `projectmoduletest/recheckingACarriedModuleKeepsItsTypes`, a
  direct check of the carried `events` module and two modules checked
  after it.
- [`e839d52c0`](https://github.com/nupp-lang/nupp/commit/e839d52c0ff7169f5964e8040f8f2252ad89a36a)
  Run a task from the current directory on Windows. Ported as written,
  with `projecttasktest/aTaskFromTheCurrentDirectoryChangesNoDirectory`.
- [`6dd7cadce`](https://github.com/nupp-lang/nupp/commit/6dd7cadcebe71348da4cb0a138fe453cca70ff5a)
  Compare the test command's output across line endings. Ported as
  written in `projecttestcommandtest`.
- [`704c75919`](https://github.com/nupp-lang/nupp/commit/704c759195dfb5f54b7e2b8c6fe6c2c5c89d75e3)
  Start the prelude cache check through `process.capture`. Not needed: it
  edits `preludecachetest/theNextCommandReadsWhatThisOneWrote`, which #754
  ([`52a108edf`](https://github.com/nupp-lang/nupp/commit/52a108edfc49414fb5d23efd163c8827e5e6075f))
  removed from core-dev. `aCachedPreludeAnswersLikeAFreshlyCheckedOne`
  covers a stored prelude that a second environment reads back.
- [`77e9dabf7`](https://github.com/nupp-lang/nupp/commit/77e9dabf7fbc20c7cec65ccabb8457e9fb51c46b)
  Keep optimized warning startup independent of runtime storage. Its
  project part is not needed: it edits a message in
  `projectbundlelayouttest`, which core-dev does not carry, because core
  builds refuse `bundle` targets (`src/nupp/tools/build/project.nupp`).
  Its other paths belong to the later port phases.
- [`3ee7290e1`](https://github.com/nupp-lang/nupp/commit/3ee7290e14fad50d0123c35ea9cb50e463b057f3)
  Run the build contract suite again. Not needed: it moves
  `contracts/build/projecttest.lua` out of a directory the runner skips,
  and core-dev carries that suite as
  `tests/compiler/project/contracts/compilation/projecttest.nupp`, which the
  runner finds.
- [`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b)
  Require self-contained inputs for independent resource lifetimes. Its
  `interfaceimage` decode case and `interfaceimagetest` case need its type
  and check changes, so it is ported whole, as
  [Self-contained inputs](#self-contained-inputs) records.

#### Compiler check changes

These are main's commits in `src/nupp/compiler/check/` and
`tests/compiler/check/`. Main's merges `872c73c2e`, `9cc0d1d47`,
`94a189096` and `066abea37` resolve nothing there of their own.
[`7519e4f0d`](https://github.com/nupp-lang/nupp/commit/7519e4f0d4a990e30b9e2dc22af8e9f9b9050d80)
and
[`9f234f819`](https://github.com/nupp-lang/nupp/commit/9f234f819b983672b43a495afbe5060a77cdae06)
are recorded under logical native libraries, and
[`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b)
under other compiler project changes.

- [`de7b67679`](https://github.com/nupp-lang/nupp/commit/de7b67679159b676e17acf0319100a539b4bc663)
  Keep intermediate holders through long fluent reborrow chains. Ported
  as written in `src/nupp/compiler/check/calls.nupp`, with its two
  `ownershiptest` cases.
- [`193e1835e`](https://github.com/nupp-lang/nupp/commit/193e1835e0861760a036b0953a57a14c8c95c29d)
  Refuse own.manage of a value that borrows its root. Ported as written
  in `src/nupp/compiler/check/callexpr.nupp`, with
  `ownershiptest/managedCellsRejectBorrowedWriters`.
- [`064e5970d`](https://github.com/nupp-lang/nupp/commit/064e5970d764671d1416e948a2595eca99a0f2a7)
  Lower builtin-rooted cleanup terminals in registrations. Not needed.
  - Its check part records a builtin terminal's module projection
    beside its registration, for the Lua generator's
    `pluck.emitRegistrations`, which wrote the terminal's written path
    at each registration. Core-dev has no Lua generator. Its VM sets a
    registry entry only where a declaration binds its function: the
    `cleanupRegistrations` profile in
    `src/nupp/compiler/vm/taggedprofile.nupp`, `registerCleanups` in
    `src/nupp/compiler/pe/evaluate.nupp` and the cdef binding in
    `src/nupp/compiler/vm/taggedforeign.nupp`. A destroy reads the
    terminal by its key (`plan.keys` in
    `src/nupp/compiler/vm/taggedstatements.nupp`), so no written path is
    lowered.
  - Its reinitialization fix keeps a call's other results in
    `owner, count = f()`. Core-dev's assignment lowering spreads a call
    over its targets and refills the owner from its own result.
    `automaticdestructiontest/anOwnerMovedIntoAReinitializedOwnerClosesOnce`
    covers it with `held, size = pair('cc')`.
  - Its `builtinextensions.nupp` part only serves the check part. Its
    `bundleschedulertest` case belongs to `core-main-port-tools`.
- [`465fce8f2`](https://github.com/nupp-lang/nupp/commit/465fce8f2e639acdbdb31747f9c110b7077295a6)
  Clear a moved source's flag when it reinitializes an owner. Its
  `automaticdestructiontest` case is ported as written and passes on
  core-dev unchanged. Its Lua generator fix is not needed: core-dev's
  `reinitialize` passes the
  moved owner's obligation to the target through `transferExpression`,
  which clears the source's live flag.
- [`3c40f1d6b`](https://github.com/nupp-lang/nupp/commit/3c40f1d6b20fe07403be232a1e181445210afc82)
  Let a @nosuspend call keep suspension known in effect summaries.
  Ported with its `src/nupp/compiler/analysis.nupp` part, which sets
  `topYields` at each widening main sets it, and with its six
  `nosuspendtest` cases. Core-dev's unknown summary also carries a
  conservative escape summary, which stays.
- [`519555066`](https://github.com/nupp-lang/nupp/commit/519555066717aa224a428f6b7645cfb690e494ae)
  Use suspension summaries for exports and cleanup. Ported with its
  `src/nupp/compiler/annotations.nupp` part and its
  `effecttransporttest` and `nosuspendtest` cases.
  `noSuspendBuiltinCallsStillPublishNoSuspend` returns `number`, because
  core-dev's `math.floor` returns `number`
  (`vm/prelude/globals.nupp`).

#### Self-contained inputs

[`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b)
Require self-contained inputs for independent resource lifetimes. Ported
whole: its type, check, project, library, docs and test parts, with every
test case it adds.

- Its `src/nupp/compiler/lua/methodslots.nupp` and
  `src/nupp/compiler/lua/typewitness.nupp` hunks are ported to
  `src/nupp/compiler/check/methodslots.nupp` and
  `src/nupp/compiler/typewitness.nupp`, where core-dev carries those
  modules, and the `interfaceimagetest` case reads `methodslots` there.
- Core-dev's interface image schema is 15 and its reflection schema 7, one
  past core-dev's own, as main moves each by one. The
  `fieldcodecmaterializetest` case keeps core-dev's `int64` field.
- Core-dev's VM reads checked signatures, where main's Lua generator did
  not. The graph contracts (`scalar` in
  `src/nupp/compiler/vm/coregraphcontracts.nupp`) and graph calls
  (`invokeScalar` and `sameValue` in `src/nupp/compiler/vm/graphcalls.nupp`)
  pass a self-contained type as its payload, since the requirement is
  checked at the call and has no runtime form.
  `coregraphcontractstest/selfContainedParametersPassAsTheirPayload`
  covers it.
- `logtest/everyPathCallRunsFromAModule` declares `module amb` and
  exports its function. On core-dev a fragment without module syntax runs
  as a body whose results are `...any` (the `tests.program` helper), and a
  function with a self-contained input cannot be erased into `any`.

#### Other compiler and library changes

These are main's commits in the rest of `src/` and `tests/compiler/`. Main's
merges `872c73c2e`, `9cc0d1d47`, `94a189096` and `066abea37` resolve nothing
there of their own. The parts of
[`7519e4f0d`](https://github.com/nupp-lang/nupp/commit/7519e4f0d4a990e30b9e2dc22af8e9f9b9050d80),
[`c9a50386c`](https://github.com/nupp-lang/nupp/commit/c9a50386c3569595688436a21446ee56f267999f)
and
[`9f234f819`](https://github.com/nupp-lang/nupp/commit/9f234f819b983672b43a495afbe5060a77cdae06)
in `src/nupp/compiler/syntax/cst.nupp`, main's Lua generator and
`tests/compiler/interop/cdeftest.nupp` are recorded under logical native
libraries: `d3afb9f40` carries the `cst.CdefFunc` fields, and the generator
and `cdeftest` parts are not needed.
[`e839d52c0`](https://github.com/nupp-lang/nupp/commit/e839d52c0ff7169f5964e8040f8f2252ad89a36a)
and
[`f77edc0b2`](https://github.com/nupp-lang/nupp/commit/f77edc0b2e184c05f80eb9a3730ff145081c6812)
are recorded under other compiler project changes;
[`519555066`](https://github.com/nupp-lang/nupp/commit/519555066717aa224a428f6b7645cfb690e494ae),
[`3c40f1d6b`](https://github.com/nupp-lang/nupp/commit/3c40f1d6b20fe07403be232a1e181445210afc82),
[`465fce8f2`](https://github.com/nupp-lang/nupp/commit/465fce8f2e639acdbdb31747f9c110b7077295a6)
and
[`064e5970d`](https://github.com/nupp-lang/nupp/commit/064e5970d764671d1416e948a2595eca99a0f2a7)
under compiler check changes; and
[`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b)
under self-contained inputs.

- [`e3f3108bf`](https://github.com/nupp-lang/nupp/commit/e3f3108bff5f6125b3d71eeb13ecb1712a313063)
  Read derive data and initializers through types.reflect. Ported whole,
  with its docs, its `derivereflectconsumer` fixture and
  `derivepublicprovidertest/aPackageReadsItsDeriveDataThroughReflection`.
  Core-dev's helper names its own `customderive` fixture, beside which the
  new one is listed.
  - Main's `derivereflect_consumer` fixture is `derivereflectconsumer` and
    declares `module tests.fixtures.derivereflectconsumer`. On the core a
    program that declares no module runs as `main`
    (`src/nupp/tools/cli/run.nupp`), so its declarations' qualified names
    would not be the ones the fixture asserts, and a module segment cannot
    hold `_`. Its struct field is `float64`, as a core struct field cannot be
    `number`.
  - `types.reflect` finds the derive registry on the program's own namespace
    (`nupp.runtime.provider.corenamespace`) when `_G.nupp` has none, since
    `nupp.runtime.provider.corederive` registers derived declarations there.
- [`44cce23ef`](https://github.com/nupp-lang/nupp/commit/44cce23ef856a7c71bee34d557f96d379115d9db)
  Save plain values through serde.native without a binding. Ported, with
  its docs and its three `serdetest` cases. Core-dev's serde.native writes
  no LuaJIT buffer (`71952536a`), so `encodeplain` and `decodeplainprefix`
  in `src/nupp/serde/internal/native/wire.nupp` write and read LuaJIT's
  format in place of main's `binarycodec.decodeprefix`, which is not needed.
  - The core's integers have no int64 type of their own. One within 2^53 of
    zero is written as LuaJIT writes a number, and a wider one as LuaJIT's
    int64. A whole number within that range reads back as an integer, but for
    -0, since the format doesn't tell 3 from 3.0. An int64 or uint64 reads back as an integer with its bits, and a
    complex number, which the core has no value for, is refused.
  - A table's other keys are written in `pairs` order, so the cases compare
    bytes with LuaJIT's for values whose tables have at most one such key and
    read LuaJIT's own bytes for the others.
  - `decodevaluefrom` reads a copy of the buffer's unread bytes, as core-dev's
    `bytes.Buffer` publishes no borrowed span a decoder can walk.
- [`442730082`](https://github.com/nupp-lang/nupp/commit/4427300821e7bf89d443da76f5b9916894ab881b)
  Load debug.log on the first warning instead of in every module. Not
  needed. Its generator and managed runtime parts serve the Lua generator's
  per-module `debug.log` prologue, which core-dev does not emit. The core
  carries `warn` as a library value of `nupp.runtime.luawarn`
  (`graphcalls.libraryModule`), which a program carries only when it names
  `warn` (`readswarn` in `src/nupp/core/guestbuild.nupp`). Core-dev does not
  carry the `perfbudgettest` case it removes.
- [`77e9dabf7`](https://github.com/nupp-lang/nupp/commit/77e9dabf7fbc20c7cec65ccabb8457e9fb51c46b)
  Keep optimized warning startup independent of runtime storage. Its
  `src/nupp/runtime/managed.nupp` part edits the `installWarn` that
  `442730082` added, so it is not needed either.
- [`100d7cdf1`](https://github.com/nupp-lang/nupp/commit/100d7cdf115ab30481cc4c5ff90ab9dcdc65f13d)
  Start a checkout from cmd.exe and CreateProcess on Windows. Its
  `src/nupp/compiler/process.nupp` part is not needed. On core-dev every
  compiler runs through `scripts/core-cli`, which exports
  `NUPP_CORE_RUNTIME` and `NUPP_CORE_COMPILER`, and `coreArgs` starts a
  checkout's `bin/nupp` on that pair on every platform, so no compiler hands
  the shell script to `CreateProcess`. Its `bin/`, its test runner and
  `clitest` parts belong to `core-main-port-tools`, and its docs and
  `.gitattributes` parts to `core-main-port-platform-ci`.
- [`f6c480bac`](https://github.com/nupp-lang/nupp/commit/f6c480bacc6cfd1e1dec2321cb4417e9be1d2b6f)
  Name native-only AOT units by the host's default tier. Not needed: it
  edits `aotnativeonlytest` and `aotvectorfieldtest`, which
  [`68f4d7f08`](https://github.com/nupp-lang/nupp/commit/68f4d7f0856e08cf276b4f86c946a40c511bb5bc)
  removed from core-dev with the LLVM CPU AOT backend.
- [`a46d44e74`](https://github.com/nupp-lang/nupp/commit/a46d44e7413fb7350a6fe9662430000a8eab84b4)
  Give a stamped Windows hello world its own size ceiling. Not needed:
  core-dev's `perfbudgettest/aStampedHelloWorldStaysSmall` holds every host
  to 6 MiB, above its 4 MB x64 Windows binary.
- [`a692bac4a`](https://github.com/nupp-lang/nupp/commit/a692bac4a07397d319a7064fb3bb3b61a7d3383e)
  Use the canonical launcher path in the external derive test. Not needed:
  core-dev's `deriveexternalprovidertest` already starts `NUPP` as given.
- [`8ebbf1d07`](https://github.com/nupp-lang/nupp/commit/8ebbf1d07c502a56a0456e79add365768100e1b9)
  Document Nupp C interfaces with Doxygen comments, and its revert
  [`07a2b3160`](https://github.com/nupp-lang/nupp/commit/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6).
  Not needed: together they change no file.

## Main tooling and test runner port

This inventory covers tooling changes from the merge base through
[07a2b3160](https://github.com/nupp-lang/nupp/commit/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6).
The platform section below covers the editor, site and platform files.

| Main commits | Core-dev disposition |
|---|---|
| [`915efea9d`](https://github.com/nupp-lang/nupp/commit/915efea9d6596edee74aed1314288c901f56fc50), [`38f210e11`](https://github.com/nupp-lang/nupp/commit/38f210e119c39b275638f9f1e57eff79dc5ed140), [`880b499ff`](https://github.com/nupp-lang/nupp/commit/880b499ff1151ec1e266cfe1613f509238905505) | Ported the API item badges, annotation groups, and overview borders to the core documentation renderer and theme. |
| [`596c4e926`](https://github.com/nupp-lang/nupp/commit/596c4e92657182cfb9f76a75b90eab42018b5d2f), [`8f83f7e45`](https://github.com/nupp-lang/nupp/commit/8f83f7e45aa969160f6c28fe3f810b59e7c21ace), [`191d2efc6`](https://github.com/nupp-lang/nupp/commit/191d2efc6547b8f59f0453ce2de81485274b5074) | Ported the theme's font fallbacks, wider content rail, and JetBrains Mono for code. The site assets and editor files belong to the platform, CI and docs phase. |
| [`3ee7290e1`](https://github.com/nupp-lang/nupp/commit/3ee7290e14fad50d0123c35ea9cb50e463b057f3) | The native build contracts live under `tests/compiler/project/contracts/compilation`. The suite is selected as `projecttest` in the test groups file. |
| [`f77edc0b2`](https://github.com/nupp-lang/nupp/commit/f77edc0b2e184c05f80eb9a3730ff145081c6812) | `checkBatch` in `src/nupp/tools/build/parallelcheckservice.nupp` passes the worker's `session.inc.env.carriedDeclaration` into interface decoding. |
| [`064e5970d`](https://github.com/nupp-lang/nupp/commit/064e5970d764671d1416e948a2595eca99a0f2a7) | The native core packages a dedicated worker guest. Its test exercises checked array ownership transfers in both directions, including empty arrays and rejected transfers. |
| [`09a59359b`](https://github.com/nupp-lang/nupp/commit/09a59359b3bbabb1352c7f00f94272a17e0e953a), [`100d7cdf1`](https://github.com/nupp-lang/nupp/commit/100d7cdf115ab30481cc4c5ff90ab9dcdc65f13d), [`e1383a283`](https://github.com/nupp-lang/nupp/commit/e1383a2831744634bc04805919978d1a006906da) | Ported the Windows checkout launcher and the runner's stable Git Bash operations. The old POSIX process assertion belonged to the removed launcher path. The core also checks that `version` and `--version` produce the same output. |
| [`af25df9d7`](https://github.com/nupp-lang/nupp/commit/af25df9d7a7ef8ccedcab958c0d9f2c8acd39f59) | The core UUID provider under `src/nupp/runtime/provider/coreuuid.nupp` supplies the native binding. |
| [`77e9dabf7`](https://github.com/nupp-lang/nupp/commit/77e9dabf7fbc20c7cec65ccabb8457e9fb51c46b) | The Rust-host standalone Lua packaging and its optional warning bootstrap were removed. The core warning route and its source-level checks are recorded above. |
| [`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b) | The core reference already describes `own.SelfContained<T>` and reflection schema 7. |
| [`e3f3108bf`](https://github.com/nupp-lang/nupp/commit/e3f3108bff5f6125b3d71eeb13ecb1712a313063), [`96d9bca75`](https://github.com/nupp-lang/nupp/commit/96d9bca75d9b7390828af52f8cb6f326755e3720) | The native core fixture moved to `tests/fixtures/derivereflectconsumer.nupp`. The derive helper checks it as part of the strict batch, including data, declarations, and initializers. |
| [`8c5e35211`](https://github.com/nupp-lang/nupp/commit/8c5e352116e60240f590c0ff6b8c2c7f9300b096), [`0bfd6fe4b`](https://github.com/nupp-lang/nupp/commit/0bfd6fe4b17fe450ba44f0a2ab7663c5c809226a) | Ported shared-process module retention and retention of exported references that replace existing globals. Isolated process pieces still start fresh. The queue test also checks that globals introduced by a suite are removed. |
| [`ee5439a4b`](https://github.com/nupp-lang/nupp/commit/ee5439a4bb0f7f6bb1e5c24fe683bbcd008eecc7), [`53746cd95`](https://github.com/nupp-lang/nupp/commit/53746cd95fbfa8332cacf64b043ced96c563473e) | The native runner compiles typed suites as module instances in the project environment. Its runtime loader resolves carried modules from the image and checks project modules by source type. Focused runner coverage exercises both routes. |
| [`b3e405741`](https://github.com/nupp-lang/nupp/commit/b3e405741738921e3fe14938fd315d8c19a0dbd9) | Ported the bundled-resource checks before copying a checkout's compiler outputs, including the core's shard-planning resource. A core launcher that runs from a checkout reads runner, result-cache, and shard-planning sources through `nupp.compiler.bundled` from that checkout. |
| [`6602d00b2`](https://github.com/nupp-lang/nupp/commit/6602d00b22788a29decd35a1b5593718a4b7b5e7) | The Rust-host bundle component suite was removed. The core runner restores globals between pieces and has a separate contract for references owned by modules it keeps. |
| [`7519e4f0d`](https://github.com/nupp-lang/nupp/commit/7519e4f0d4a990e30b9e2dc22af8e9f9b9050d80), [`e2b20f847`](https://github.com/nupp-lang/nupp/commit/e2b20f847aab7cbb7ba8841a0ca65f25a601ce0a), [`9f234f819`](https://github.com/nupp-lang/nupp/commit/9f234f819b983672b43a495afbe5060a77cdae06) | The logical native library phase above already records these manifest, build, packaging and reload changes and their native tests. |
| [`f356f5ec4`](https://github.com/nupp-lang/nupp/commit/f356f5ec48eb23e3e6c5cde3b4bb499210342d6a) | The native dedicated worker fixture uses `nupp.vm.clock.sleep(2)` at the same join boundary. Both native hosts use that clock provider. |
| [`3d80d40b5`](https://github.com/nupp-lang/nupp/commit/3d80d40b523d96a215997ca4f60343a90d2abff3), [`b780f1a79`](https://github.com/nupp-lang/nupp/commit/b780f1a79d6d9759aa3490ee870803b387ba429d), [`4d6e3c6b1`](https://github.com/nupp-lang/nupp/commit/4d6e3c6b1fd49f04b827b1e5582fb669e9d21280) | The core result cache resolves MSYS command paths with `cygpath -m`. The runner sends the `@nupp:test-cache` chunk's commands through Git Bash. |
| [`ed8a84ab4`](https://github.com/nupp-lang/nupp/commit/ed8a84ab423345edff712091f9c3b19cb010b6ed), [`73c2c3a74`](https://github.com/nupp-lang/nupp/commit/73c2c3a7436dc33a5f52fa443d64155dae424a91) | Ported the real-runner cache diagnostics and the shell pipe's idempotent close and affine drop. |
| [`5b474cc39`](https://github.com/nupp-lang/nupp/commit/5b474cc394967b5a056cf39ee28821f304cfadd4) | The temporary construction migration command was removed after the migration, so its Windows path adjustment has no caller. |
| [`8ebbf1d07`](https://github.com/nupp-lang/nupp/commit/8ebbf1d07c502a56a0456e79add365768100e1b9), [`07a2b3160`](https://github.com/nupp-lang/nupp/commit/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6) | The fixture comment edits and their revert cancel out. |
| [`066abea37`](https://github.com/nupp-lang/nupp/commit/066abea377465e09a1decddfda29b091dca2a7df), [`94a189096`](https://github.com/nupp-lang/nupp/commit/94a189096565a1e267aa534343d04759b46e96f9), [`9cc0d1d47`](https://github.com/nupp-lang/nupp/commit/9cc0d1d47f021d755bd420ef8c4aee4f8789e936), [`872c73c2e`](https://github.com/nupp-lang/nupp/commit/872c73c2e5de18d2a875e13f7de8c969b6bd76c0) | The Windows runner merge combines Git Bash selection and standard I/O setup. The shell proxy above preserves that behavior. The other merges have no combined changes to tooling paths. |

## Main platform, CI and documentation port

This inventory covers the 49 commits that changed the remaining paths through
[`07a2b3160`](https://github.com/nupp-lang/nupp/commit/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6),
including the two merges with resolutions on those paths.

| Main commits | Core-dev disposition |
|---|---|
| [`596c4e926`](https://github.com/nupp-lang/nupp/commit/596c4e92657182cfb9f76a75b90eab42018b5d2f), [`191d2efc6`](https://github.com/nupp-lang/nupp/commit/191d2efc6547b8f59f0453ce2de81485274b5074), [`38f210e11`](https://github.com/nupp-lang/nupp/commit/38f210e119c39b275638f9f1e57eff79dc5ed140) | Carried the site's Atkinson fonts and license, font choices, and overview border treatment. The native documentation renderer combines the public stylesheet with its bundled theme. The old playground widgets and browser matrix were removed, including their separate stylesheet. |
| [`62a71d83a`](https://github.com/nupp-lang/nupp/commit/62a71d83abcfbd089370627b89a9c7d8a03941c1), [`5b29de057`](https://github.com/nupp-lang/nupp/commit/5b29de057ea1acaa314ada38ccb97f7e5ce5a94a), [`5d3fa9a19`](https://github.com/nupp-lang/nupp/commit/5d3fa9a19a893486b245a8beafb56200a1418340) | The old playground application, LuaJIT browser guest job, and application fixture were removed. Their job and WebKit page deadlines applied to those executions. |
| [`100d7cdf1`](https://github.com/nupp-lang/nupp/commit/100d7cdf115ab30481cc4c5ff90ab9dcdc65f13d) | Carried the Windows batch launcher line endings and documented its shell selection and process lifetime. The tooling port checks automatic Git Bash selection and an explicit Bash path. The MSVCRT temporary path workaround concerned LuaJIT's `os.tmpname`. |
| [`2d22b96af`](https://github.com/nupp-lang/nupp/commit/2d22b96af2acb49acd2756d90ecb661e261b18cd), [`66412f065`](https://github.com/nupp-lang/nupp/commit/66412f0657951ac415a04189622745aa2808480a) | The macOS matrix splits the shell lane into two jobs with 300-minute limits. The shared lane bounds worker memory by starting fresh workers every 15 suites, making the one-worker limit unnecessary. The [deadline measurements](../../../docs/evidence/ci-job-deadlines/README.md) record a 72.2-minute shared run against a 150-minute limit. |
| [`c27e1e4b6`](https://github.com/nupp-lang/nupp/commit/c27e1e4b6222ccaafce64a1302a01bb0f8f246d8) | Carried the stalled macOS worker diagnostics. They now read the last suite and case markers from the native runner's process-private stderr reports. |
| [`4103c308d`](https://github.com/nupp-lang/nupp/commit/4103c308deda6ed1910081c39128535ef7c9f027) | Carried the real loopback readiness case as `netnativetest/aQuietStreamParksUntilItsPeerWrites`. The peer writes inside the pending read's park. The native coroutine host polls for readiness in place of the Rust host's generation counter. |
| [`741f2e116`](https://github.com/nupp-lang/nupp/commit/741f2e1164db12346c075ae62d58306f2af22fef), [`c4bedb0a3`](https://github.com/nupp-lang/nupp/commit/c4bedb0a386ab263c40e5bd427cd6b0d6b119669), [`50d64e13e`](https://github.com/nupp-lang/nupp/commit/50d64e13e69be46e2539c4c5289728e6aa354ccc), [`a8e053de0`](https://github.com/nupp-lang/nupp/commit/a8e053de0df684a8ac02fa51e4695506b43cec67), [`14cb70718`](https://github.com/nupp-lang/nupp/commit/14cb707184bd00ad969df46d39da9297499fbafe), [`3417c8938`](https://github.com/nupp-lang/nupp/commit/3417c89389b0f966327a571b43a045e9fc3e6189) | These Windows paths, timer, and browser rewrites belonged to the removed LuaJIT hostevents fixture. Native worker channels have their own product path and the compiler matrix's worker-channel leg. The remaining browser channels fixture does not start the deleted hostevents program. |
| [`26783c21c`](https://github.com/nupp-lang/nupp/commit/26783c21c4ab2541bd8cb587e5e6df353ee30d4a), [`5390a9c87`](https://github.com/nupp-lang/nupp/commit/5390a9c87d4c97fe51844042936eaab3b36b0bc8), [`a6afdd07f`](https://github.com/nupp-lang/nupp/commit/a6afdd07fc2dbfa446d829f3202832c22684c0de), [`1a8f18e97`](https://github.com/nupp-lang/nupp/commit/1a8f18e973eb7a4e6208417b7e4ff09d23acc4e7), [`f57953239`](https://github.com/nupp-lang/nupp/commit/f5795323914bb621d2353f65ca63423d0db58395), [`84e3db7bb`](https://github.com/nupp-lang/nupp/commit/84e3db7bb237b5ef3ab63a90646746e5dad8929c), [`f0b1d2db6`](https://github.com/nupp-lang/nupp/commit/f0b1d2db64451e118e3e86e2d6d838fc11a386ed) | These changes target the old Wasm browser build, Wasmtime conformance drivers, and their shard inputs. The [SIMD and Wasm pack spec](../../todo/testing/simd-and-wasm-packs.md) records the separate native route and the graph-to-Wasm dependency. The native compiler matrix does not run the old manifest or its Rust cross builds. |
| [`4ea9a8115`](https://github.com/nupp-lang/nupp/commit/4ea9a811557d6e8d72a1f9490cf8028f68b9d989), [`94b47fd60`](https://github.com/nupp-lang/nupp/commit/94b47fd60464f5eac829c4d1c845d21f9b746ff7), [`69ba421aa`](https://github.com/nupp-lang/nupp/commit/69ba421aa5902bcdbc4dc7c2353e0f57a342e0fe), [`c2e1dbb6f`](https://github.com/nupp-lang/nupp/commit/c2e1dbb6f926aa09916c6367e535384e00121f5b), [`34bed58e7`](https://github.com/nupp-lang/nupp/commit/34bed58e7c1d063a1f358a9fbdc2cc15dbf936d9) | The fused JSON and SIMD algorithm differential changes build deleted benchmark targets and adapters. The core has its own serde benchmark contracts and standard library tests. |
| [`9897bee9f`](https://github.com/nupp-lang/nupp/commit/9897bee9fcac5e020b16fb6eaa4ae36fe8b007aa) | Carried the close-before-replace contract in the serde ergonomics fixture. It closes each input immediately after reading it. |
| [`7519e4f0d`](https://github.com/nupp-lang/nupp/commit/7519e4f0d4a990e30b9e2dc22af8e9f9b9050d80), [`9f234f819`](https://github.com/nupp-lang/nupp/commit/9f234f819b983672b43a495afbe5060a77cdae06) | The logical libraries section above records the port and the native tests. The C dependency guide links to the logical-library use and relocation rules, and the C interop diagnostics include NUPP2912. |
| [`af25df9d7`](https://github.com/nupp-lang/nupp/commit/af25df9d7a7ef8ccedcab958c0d9f2c8acd39f59) | The Rust embedding SDK feature flag, host exports, and embedding fixture were removed with the Rust workspace. The core binds `nupp.runtime.uuidprovider` to `nupp.runtime.provider.coreuuid` during graph lowering. The [system guide](../../../docs/learn/runtime/system.md) covers both versions of `os.uuid`. |
| [`25956088b`](https://github.com/nupp-lang/nupp/commit/25956088b7b7dc4fa6649c7b15f7e6644152d899), [`6db25a5a4`](https://github.com/nupp-lang/nupp/commit/6db25a5a4c8a15f2386ec564f3d7d9ea8a7d2790), [`96d9bca75`](https://github.com/nupp-lang/nupp/commit/96d9bca75d9b7390828af52f8cb6f326755e3720), [`e3f3108bf`](https://github.com/nupp-lang/nupp/commit/e3f3108bff5f6125b3d71eeb13ecb1712a313063) | The native runtime suite checks both orders of cyclic imports and derived declarations in carried modules. The derive reference covers the initializer and runtime data exposed by the compiler and tooling ports. |
| [`d3aa6fb1b`](https://github.com/nupp-lang/nupp/commit/d3aa6fb1b2ddca72a0c70d5e000b5fc08951042b), [`442730082`](https://github.com/nupp-lang/nupp/commit/4427300821e7bf89d443da76f5b9916894ab881b), [`77e9dabf7`](https://github.com/nupp-lang/nupp/commit/77e9dabf7fbc20c7cec65ccabb8457e9fb51c46b), [`6602d00b2`](https://github.com/nupp-lang/nupp/commit/6602d00b22788a29decd35a1b5593718a4b7b5e7) | The lifetime port and borrowing guide cover self-contained sinks. Restored the prior `warn` global when the sink test reloads `debug.log`. The core uses `nupp.runtime.luawarn` for warnings and finalizer errors, so the old Lua 5.1 stub, its bootstrap tests and the JSON schema assertion about emitted Lua files do not apply. The native logger test checks that loading it leaves byte I/O uninitialized. |
| [`1df8d90ad`](https://github.com/nupp-lang/nupp/commit/1df8d90adecd5bd4cd4c6a715f7f8b08fd0314b1) | The changed coroutine access was in the removed Lua 5.1 compatibility fixture. Its global-discovery workaround applied to that host's preprocessing route. |
| [`09a59359b`](https://github.com/nupp-lang/nupp/commit/09a59359b3bbabb1352c7f00f94272a17e0e953a), [`ab24c5a86`](https://github.com/nupp-lang/nupp/commit/ab24c5a867f23f809a58feb81e797c9f0680c5ee) | The core bridge passes shell text verbatim to `cmd.exe` and the process provider preserves the missing-program error number. The native process suite uses the Windows shell for text streams. The tooling phase preserves the runner's shell proxy. The native collector has no LuaJIT traces to flush. |
| [`44cce23ef`](https://github.com/nupp-lang/nupp/commit/44cce23ef856a7c71bee34d557f96d379115d9db) | The native serde suite already covers plain value round trips, streams shared with raw bytes, and failed reads that preserve the input. Its golden bytes verify the portable codec against the established LuaJIT wire format, and the guide identifies that compatibility. |
| [`8ebbf1d07`](https://github.com/nupp-lang/nupp/commit/8ebbf1d07c502a56a0456e79add365768100e1b9), [`07a2b3160`](https://github.com/nupp-lang/nupp/commit/07a2b3160bbfd25297fe6e42f0b7b2b43bd165a6) | The documentation changes and their revert leave the same source and test files. |
| [`872c73c2e`](https://github.com/nupp-lang/nupp/commit/872c73c2e5de18d2a875e13f7de8c969b6bd76c0), [`9cc0d1d47`](https://github.com/nupp-lang/nupp/commit/9cc0d1d47f021d755bd420ef8c4aee4f8789e936) | Their merge resolutions affect the removed SIMD driver and the self-contained log sink covered above. |

## Native core promotion candidate

On December 21, 2026 the owner approved
[`f788fe6ee`](https://github.com/nupp-lang/nupp/commit/f788fe6eeaafd8aa17398cb9cdcacb56807a700d)
after the checks below passed. We fast-forwarded `main` to that revision,
enabled the merge queue and made `main` the default branch. The previous
`main` remains on `luajit`. We froze `core-dev` at `81d44a4e9`.

[`f788fe6eeaafd8aa17398cb9cdcacb56807a700d`](https://github.com/nupp-lang/nupp/commit/f788fe6eeaafd8aa17398cb9cdcacb56807a700d) contains the native trunk at `81d44a4e9` and the
prior main at `07a2b3160`, preserved as `luajit`.
[Required CI](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156665022203) passed on the candidate. The
[macOS results](../testing/ci-reliability-and-speed.md#native-core-ci-follow-up)
cover the same revision.

| Native check | Job time |
| --- | ---: |
| [Build from the pinned seed / Windows ARM64](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156496960894) | 17m04s |
| [Build the compiler / Linux arm64](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156496961500) | 0m31s |
| [Build the compiler / Linux x64](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156496960898) | 15m15s |
| [Build the compiler / Windows ARM64](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156502917921) | 3m40s |
| [Build the compiler / macOS arm64](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156496961640) | 48m19s |
| [Self-hosting fixpoint](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156497168258) | 15m33s |

The pinned core seed built stage one. Stage three reproduced the stage
two compiler and runtime outputs byte for byte. The compiler bundle's
SHA-256 was `9b684862c4fe4a2c86656956c9c5867003090744845b4a4007e8ae63192d97ae`.

## Tasks

- [x] `combined-acceptance` Whole-core acceptance (**MANUAL**)
  - The owner resolves the recorded blocked state before confirming the acceptance below.
  - Full fresh suite, stress modes, supported platforms and three-stage compiler rebuild on the core. Current component success does not satisfy this gate.
  - The work meets the relevant [W6 The flip design](#design) criteria.
