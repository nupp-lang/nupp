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
    `src/nupp/compiler/check/cdef.nupp`. Its NUPP2904 case in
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

## Tasks

- [x] `combined-acceptance` Whole-core acceptance (**MANUAL**)
  - The owner resolves the recorded blocked state before confirming the acceptance below.
  - Full fresh suite, stress modes, supported platforms and three-stage compiler rebuild on the core. Current component success does not satisfy this gate.
  - The work meets the relevant [W6 The flip design](#design) criteria.
