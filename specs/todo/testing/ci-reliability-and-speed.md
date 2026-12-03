---
repo: nupp
category: Testing
---

# CI reliability and build speed

## Design

Use the affected-surface classifier to select the necessary checks. Run
the affected checks locally before integration. The aggregate
`required-ci` result records the hosted checks for the exact pushed
commit. Keep platform-sensitive fixes on their affected hosts and
preserve the independent scheduled macOS coverage.

Build the compiler and test runner once per platform when suitable and
reuse validated artifacts between jobs. Share measured suite timings
across shards, and size package-heavy workers from actual memory
pressure. Reuse expensive test fixtures when the shared setup preserves
isolation, negative-path assertions and ownership coverage.

Use the [native landing receipt](../../done/runtime/native-core-landing.md#native-runtime-landing)
for the cold and warm no-Rust runs and the
[measurement job](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143761729981)
for the Linux fixture reuse baseline. Compare like workloads and report the platform, suite selection and cache state.

### Native core CI follow-up

The [`b0b437c80` matrix](https://github.com/nupp-lang/nupp/actions/runs/47197511688)
finished in about 58 minutes with 39 passing jobs, five skips, and zero
failures or timeouts. The same 17 Linux ARM64 packaging and snapshot
cases went from [50m42s serial](https://github.com/nupp-lang/nupp/actions/runs/47172906593/job/144492195452)
to [26m16s with two workers](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144585014005).
Linux limits this lane to two workers because concurrent native package
builds can consume substantial memory. Windows also passed the
[YAML closure checks](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144591253265)
with a shared package build.

The four earlier hosted macOS catalog jobs hit their 330-minute limit.
The follow-up splits the catalog and compiler workloads, emits progress
per case, and prepares compiled kernels once for reuse across shards.
The same 72-case shard passed locally in 40m11s cold and 20m23s when a
fresh checkout restored the kernel cache. The full repaired hosted
catalog and the multi-run p95 targets remain open.

## Tasks

- [ ] `ci-independent-followups` Advance independent CI reliability work (**PARALLEL**)
  - [ ] `macos-hosted-catalog-followup` Complete the repaired hosted macOS catalog
    - Use one exact current source revision and run every configured catalog and compiler-workload shard, keeping normal and spill coverage.
    - Record job durations, cache reuse and any diagnosed failure or timeout. Publish the run and the selected inventory.
  - [ ] `ci-platform-cost-and-deadlines` Measure platform costs and tune healthy deadlines
    - [ ] `ci-independent-measurements` Measure platform baselines, cache, latency and resource costs (**PARALLEL**)
      - [ ] `plan-57dd69507bf878ce27` Measure native CI baselines by platform
        - Record the required workflow and the expensive supplemental jobs on representative revisions with source, cache state, queue time and suite timing.
      - [ ] `plan-ed95656d35713d1d20` Measure cache transfer and reuse costs
        - Compare restored cache cost with the exact work skipped, and bound disk and memory growth.
      - [ ] `plan-c4f10a9e708acbb9d4` Measure ordinary CI feedback against the 20-minute p95 target
        - Use at least 30 representative ordinary changes, with queue and execution time recorded separately.
      - [ ] `plan-1eec170ab3836e7de4` Measure broad CI against the 45-minute p95 target
        - Use at least 15 broad compiler/runtime changes and include all required platform jobs in the critical path.
      - [ ] `plan-bd04dcce11f8a9a79c` Reduce broad CI runner time
        - Compare the required workflow with the 175-runner-minute target, excluding independently scheduled measurements.
      - [ ] `plan-2d4214a866468dc6df` Keep normal queue delay below five minutes at p95
        - Report superseded runs separately and preserve results for revisions that still require validation.
    - [ ] `ci-measured-limits` Set workflow deadlines and regression thresholds (**PARALLEL**)
      - [ ] `plan-66162e916d4ed4eb64` Set and verify job deadlines from healthy runs
        - Use measured runner variance and investigate every timeout before changing its bound. Preserve useful per-case progress and retained logs.
      - [ ] `plan-752882457083089452` Set regression thresholds from representative measurements
        - Retain timing and resource receipts with worker counts, workload, scope and cache state.
  - [ ] `ci-flake-and-trunk-reliability` Fix reproducible flakes and observe trunk reliability
    - [ ] `plan-92ed7c3f41ae881387` Repair reproducible nondeterministic failures
      - Retain a deterministic test for the underlying cause where possible and keep genuine failures visible.
    - [ ] `plan-4d2be3cc7ff616f29a` Measure reliability across consecutive trunk revisions
      - Record 30 consecutive revisions and classify genuine assertion failures, interruptions, and nondeterministic failures.
  - [ ] `ci-routing-and-coverage` Maintain change routing and required coverage
    - [ ] `ci-routing-checks` Check documentation and classifier routing (**PARALLEL**)
      - [ ] `plan-fa75c8f609c838ad00` Keep docs-only routing focused
        - Verify docs-only changes avoid unrelated compiler, native, GPU and delivery provisioning.
      - [ ] `plan-12a57fb0e443916a9a` Maintain affected-surface classifier coverage
        - Exercise compiler, runtime, browser, GPU, packaging, toolchain, test-harness and workflow changes through the current classifier.
    - [ ] `plan-fc7110d279c0bb7705` Verify retained platform and fixpoint obligations
      - For each affected boundary, retain the exact source, byte-identical fixpoint evidence and the platform or release checks required by the classifier.

## Completed work

<details>
<summary>Earlier completion records</summary>

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-55cb651fb0f17cc254` Add a repository ruleset for main requiring the stable aggregate status
- [x] `plan-52ace818d206f665bb` Ensure the gate tests the exact revision that will advance main; do not
  - Ensure the gate tests the exact revision that will advance `main`; do not inherit a result from a different parent revision. There is no queue to do this: the revision pushed to the trunk is the revision `required-ci` ran on, because it is the same commit object.

- [x] `plan-ecc71b0e1d2b6275f2` Make required-ci depend only on jobs selected as correctness obligations
- [x] `plan-8312e6bc410a9b2582` Cancel superseded runs
  - Cancel superseded runs. Grouped per commit rather than per branch, so a newer push never discards an older one's answer -- which matters more now that a branch run is what lets its commit reach the trunk.

- [x] `plan-4f7876c3e22759bf6c` Do not build a serial post-merge backlog
  - Do not build a serial post-merge backlog. There is nothing to run after a merge: the trunk commit was tested before it arrived, so the `push` to `main` finds its own result already recorded. The originally-proposed post-merge smoke check has nothing left to smoke.

- [x] `plan-ad72826e5a297feafd` If every main revision must retain a result for release provenance,
- [x] `plan-29c24e2e8083e408d4` Record queue time, execution time, conclusion, failed step, and revision for every required run.
- [x] `plan-3e85e2928b2f06d179` Reproduce and repair the HTTP early-response/body-read race using protocol state rather than scheduling timing.
- [x] `plan-d8c32281688b115247` Reproduce and repair pipe-backpressure assertions using an observed full or blocked state.
- [x] `plan-ed4fde5f27277d8c34` Find and repair the Windows worker segmentation fault, including process ownership and teardown.
- [x] `plan-fcafa4d897752eab66` Verify module/global restoration between every process queue piece and
  - Verify module/global restoration between every process queue piece and add a deterministic state-contamination regression.

- [x] `plan-bc419b042eac1468b2` Reproduce the generator timeout under maximum local test concurrency and
  - Reproduce the generator timeout under maximum local test concurrency and distinguish deadlock, starvation, and an insufficient diagnostic deadline.

- [x] `plan-27fca3375257ad85d1` Search recent CI history for every failure signature that passed after an
  - Search recent CI history for every failure signature that passed after an unchanged rerun; give each a tracked root-cause fix.

- [x] `plan-da48019a582aed5ece` Stress each repaired case on every affected platform, then remove any diagnostic repetition from the normal workflow
- [x] `plan-78bccd76ddba1733bc` Capture per-test setup, build, execution, and teardown time in the five dominant suites.
- [x] `plan-14ff0c9c24190a9013` In aotbuildtest, group assertions by target, optimization profile,
- [x] `plan-1cbae3fb8787482d58` In bundletest, reuse each compatible bundle/project build for all
- [x] `plan-37cb9561973abcc96f` In aotclitest, group CLI assertions that can operate on one prepared
- [x] `plan-1774095cfc4e186d8d` In templatetest, generate each template/profile once and validate all
- [x] `plan-60aa16009e11cebf7f` In lsptest, reuse initialized workspaces and language servers across
- [x] `plan-9adc9cf28a1df04a1b` Apply the same setup-sharing audit to every test taking at least ten seconds.
- [x] `plan-ab07c94f6411e0466e` Keep precise assertion labels and include the shared fixture identity in failure output.
- [x] `plan-34907a922fbafc8350` Add explicit fresh-process/state-reset cases wherever consolidation
  - Add explicit fresh-process/state-reset cases wherever consolidation removes incidental isolation that was actually required.

- [x] `plan-bbf90a3530e1379b14` Add phase timings for checking, lowering, optimization, emission,
  - Add phase timings for checking, lowering, optimization, emission, external compilation, linking, and artifact reuse to structured build output.

- [x] `plan-2368590e8e3182a5e8` Establish cold, unchanged, and one-unit-edit baselines for small,
  - Establish cold, unchanged, and one-unit-edit baselines for small, medium, multi-source, multiversion, and Wasm AOT projects.

- [x] `plan-488b906254959c7479` Key native object files by generated C, target tier, compiler identity,
  - Key native object files by generated C, target tier, compiler identity, compile flags, and compiler ABI inputs; reuse every unchanged object when another unit changes.

- [x] `plan-3c1f644af178b3b596` Relink only when the selected object set, link flags, linkage form, or relevant ABI inputs change.
- [x] `plan-f1f7b67e880c3cb429` Compile independent dirty native objects and target tiers concurrently,
  - Compile independent dirty native objects and target tiers concurrently, with a measured bound that avoids C compiler contention.

- [x] `plan-0343f2cc4d23986314` Key Wasm side modules by generated source, Emscripten identity, target
  - Key Wasm side modules by generated source, Emscripten identity, target tier, flags, and ABI inputs; invoke Emscripten only for dirty modules.

- [x] `plan-947de9e4110303d215` Compile independent dirty Wasm modules concurrently with the same resource-bound policy.
- [x] `plan-1cfcefff445b7aa1a5` Measure the approximately one-second CLI/startup floor after artifact
  - Measure the approximately one-second CLI/startup floor after artifact reuse is fixed; consider a persistent compiler process only if startup still dominates representative interactive builds.

- [x] `plan-cf5d8cc9bd06667e79` Preserve deterministic artifacts, staged installation, exact cache
  - Preserve deterministic artifacts, staged installation, exact cache invalidation, and byte-identical compiler fixpoint while adding reuse and concurrency.

- [x] `plan-6c3b73cb4c7b642b6f` Produce a machine-readable map from each workflow step to the suites,
  - Produce a machine-readable map from each workflow step to the suites, platforms, compiler modes, and guarantees it covers.

- [x] `plan-85569688795d76ceec` Stop rerunning a focused suite unchanged inside the later full-suite invocation.
- [x] `plan-ecfc2003e5360326af` Give the test runner named groups or exclusions so workflow composition
  - Give the test runner named groups or exclusions so workflow composition is explicit rather than encoded as overlapping command lines.

- [x] `plan-77b3ab8af090c79e85` Build the compiler once per compatible operating-system/toolchain profile
  - Build the compiler once per compatible operating-system/toolchain profile and pass a content-identified artifact to test shards.

- [x] `plan-56b66b305cda325496` Share prepared platform artifacts between the Rust-native gate and Nupp
  - Share prepared platform artifacts between the Rust-native gate and Nupp suites when their feature set and build mode are identical.

- [x] `plan-056eb4eab045fcbc30` Retain separate runs where the difference itself is under test, including
  - Retain separate runs where the difference itself is under test, including GCC versus the default C compiler and cold versus incremental construction.

- [x] `plan-c19f1b21b391af82f4` Define a conservative change classifier for documentation/site,
  - Define a conservative change classifier for documentation/site, Nupp-worker-only library code, compiler/checker, AOT/native runtime, browser/Wasm, packaging, and workflow/toolchain changes.

- [x] `plan-37fa37540c2096a247` Make documentation/style-only changes run documentation generation, link,
  - Make documentation/style-only changes run documentation generation, link, and generated-asset checks without entering compiler/native/GPU matrices.

- [x] `plan-fcf407e8bb95695174` Run the fast checker and Nupp-worker suites for every source change.
- [x] `plan-227217a1b45b050893` Require Linux integration tests for ordinary compiler and library changes.
- [x] `plan-45ff1cbd9bb9dfd1da` Require macOS and Windows integration tests when shared compiler/runtime,
  - Require macOS and Windows integration tests when shared compiler/runtime, platform code, toolchains, packaging, or affected tests change.

- [x] `plan-06118a74565728c4c0` Require browser/Wasm, GPU, AOT, fixpoint, and packaging checks whenever their inputs or shared compiler stages change
- [x] `plan-2b8b65f8cf16378a76` Add a classifier regression suite proving that representative files select every job capable of observing their effects
- [x] `plan-fdb4d1e71606ec3a98` Run the broadest correctness matrix on a schedule as a backstop; any
  - Run the broadest correctness matrix on a schedule as a backstop; any failure remains a bug and must be fixed before the next release.

- [x] `plan-66b2b5a449c8cbaca5` Restore the content-validated compiler cache in CI with operating system,
  - Restore the content-validated compiler cache in CI with operating system, compiler inputs, toolchain pins, and relevant options in its identity.

- [x] `plan-9352b785990f2eb259` Restore compatible Rust build outputs using Cargo.lock, Rust toolchain,
  - Restore compatible Rust build outputs using `Cargo.lock`, Rust toolchain, target, profile, and feature set in the identity.

- [x] `plan-325aa5360be1cd553b` Persist .nupp-test-times.json so process shards start balanced rather
- [x] `plan-0b2dc93b8392cc0d47` Save useful caches after a failing test run when build outputs were completed and remain content-valid.
- [x] `plan-dcfdccc56a833d8bb0` Keep deliberate cold-build measurement in an empty task-local cache and out of ordinary correctness caches.
- [x] `plan-122990ff17eba38113` Run formatting, static workflow validation, change classification, and
  - Run formatting, static workflow validation, change classification, and the fastest checker failures before provisioning expensive platform jobs.

- [x] `plan-a2ae0f41e9c269c8f1` Shard process-isolated suites using persisted timings and report each
  - Shard process-isolated suites using persisted timings and report each shard's predicted versus actual critical-path duration.

- [x] `plan-ed87f0cd0a0f764cee` Start expensive platform jobs after the cheap gate unless doing so would
  - Start expensive platform jobs after the cheap gate unless doing so would make the p95 target worse than starting them speculatively.

- [x] `plan-7d84a95071153c559a` Stop downstream work after a prerequisite build or required fixture has
  - Stop downstream work after a prerequisite build or required fixture has failed; retain already-produced logs and artifacts.

- [x] `plan-7e243df4b5dc71cbd6` Keep independent failures visible when jobs were already running, rather
  - Keep independent failures visible when jobs were already running, rather than cancelling evidence needed to identify a shared root cause.

- [x] `plan-8bec6662200b732e99` Move native-runtime cold-build and public-performance measurements to a named measurement workflow.
- [x] `plan-87b042149ea1e20e88` Validate benchmark sources and required artifacts in a small correctness check when their inputs change.
- [x] `plan-140d7e11d982974772` Report latency, throughput, memory, artifact size, and cold/incremental
  - Report latency, throughput, memory, artifact size, and cold/incremental build values without making ordinary unrelated changes wait for them.

- [x] `plan-0e104863e6129267bb` Treat a threshold regression, harness failure, or missing measurement as
  - Treat a threshold regression, harness failure, or missing measurement as a real owned failure in that workflow; do not silently discard it.

- [x] `plan-7403dffee12399b7c8` main cannot advance without required-ci passing for the exact merged
- [x] `plan-4a1c69efc5bfb49793` Warm local full-suite wall time is at most five minutes on the baseline
  - Warm local full-suite wall time is at most five minutes on the baseline host, with the command, revision, test count, aggregate work, and host load recorded.

</details>
