---
category: Testing
projected: true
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
A threshold regression, harness failure or missing measurement is a
real failure of its workflow. Warm local full-suite wall time stays
at most five minutes on the baseline host.

A trunk push of a commit the merge queue passed repeats nothing the
queue ran: it keeps only the work that saves the trunk's caches, and the
nightly run keeps the whole matrix. Runner time is the limit on every
event's wall time, because jobs wait for a free runner, so a check moves
to a cheaper form before it moves off a gate.

`Linux arm64 / shared 1/4` failed 17 times in the 300 `compiler.yml`
runs from 2026-12-07 17:41Z to 2026-12-09 02:12Z, and the sampled log
shows a runner shutdown. It passed all 26 of its completed runs after
`8c8fa3df9` (#393), so its task watches for a recurrence before it
changes anything.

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
fresh checkout restored the kernel cache.

The [hosted candidate run](https://github.com/nupp-lang/nupp/actions/runs/50715757129) at [`f788fe6eeaafd8aa17398cb9cdcacb56807a700d`](https://github.com/nupp-lang/nupp/commit/f788fe6eeaafd8aa17398cb9cdcacb56807a700d) passed all eight guest shards
and four compiler workload shards on macOS ARM64. The inventory in that
revision's [acceptance program](https://github.com/nupp-lang/nupp/blob/f788fe6eeaafd8aa17398cb9cdcacb56807a700d/tests/core/guests/acceptance.nupp)
covered 322 distinct cases in normal and spill modes. The job records and
cost reports account for all 644 executions. Durations include setup and
exclude the wait for a runner. Cache columns report restores from job logs.

| Shard | Passed | Job time | Kernels | Selection |
| --- | ---: | ---: | --- | --- |
| [compiler 1/4](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496256) | 2 | 37m51s | hit | miss |
| [compiler 2/4](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496344) | 2 | 41m24s | hit | miss |
| [compiler 3/4](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496360) | 2 | 48m42s | hit | miss |
| [compiler 4/4](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496378) | 2 | 38m23s | hit | miss |
| [guests 1/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496125) | 70 | 100m45s | hit | miss |
| [guests 2/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496153) | 78 | 124m53s | hit | miss |
| [guests 3/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496150) | 80 | 181m52s | hit | miss |
| [guests 4/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496172) | 82 | 78m01s | hit | miss |
| [guests 5/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496163) | 82 | 93m48s | hit | miss |
| [guests 6/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496232) | 82 | 84m25s | hit | miss |
| [guests 7/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496152) | 80 | 68m03s | hit | miss |
| [guests 8/8](https://github.com/nupp-lang/nupp/actions/runs/50715757129/job/156514496244) | 82 | 77m02s | hit | miss |

The acceptance program keeps `compilerselfbuild` and `fixpointcompiler` for
explicit selection. Their four normal and spill entries fall outside these
12 configured shards. The separate bootstrap job verified fixpoint.

### Windows on ARM64

Every Windows job in `compiler.yml` runs on `windows-11-arm`, as the
Linux ARM64 legs do on their host. The Windows ARM64 compiler builds on
that runner from the pinned core seed (`aarch64-pc-windows-gnullvm` in
`STAGE0_CORE_HOSTS`), with the C libraries `scripts/native-libraries`
builds under MSYS2 clangarm64, and no Windows job calls a Rust tool. The
integration matrix deals the same suites and shell cases to the ARM64
legs that the x64 legs run. A build that runs past GitHub's 6-hour job
limit is split into chained jobs that hand their output on as
artifacts. The DX12 GPU conformance job uses a pinned `wgpu-native`
asset for `aarch64-pc-windows-msvc`. The x64 Windows legs in
`compiler.yml` and the dispatch-only `windows-arm64.yml` workflow go in
the same phase, once its own Compiler run passes the ARM64 legs. The
release, C library and measurement workflows keep their x64 Windows
jobs, so the `nupp-windows-x86_64` release artifact stays.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_ci_five_times["ci-five-times Cut the runner time every event waits on, keeping its coverage"]
    ci_queue_covered_push["ci-queue-covered-push Let a queue-covered trunk push skip the checks the queue ran"]
    ci_case_shard_listing["ci-case-shard-listing Start a case-sharded leg without listing every case suite again"]
    ci_slow_cases["ci-slow-cases Speed up the slowest suite cases"]
    ci_shared_leg_reliability["ci-shared-leg-reliability Keep Linux arm64 / shared 1/4 from failing"]
    ci_test_changed_suites["ci-test-changed-suites Let scripts/test-changed run only the suites a suite-only change can reach"]
    ci_queue_suite_slices["ci-queue-suite-slices Run only the reached suites in CI when a change touches only suite files"]
    ci_five_times_measure["ci-five-times-measure Measure each event's wall time before and after"]
  end
  subgraph phase_ci_independent_followups["ci-independent-followups Advance independent CI reliability work"]
    ci_native_baselines["ci-native-baselines Measure native CI baselines by platform"]
    ci_cache_costs["ci-cache-costs Measure cache transfer and reuse costs"]
    ci_ordinary_feedback["ci-ordinary-feedback Measure ordinary CI feedback against the 20-minute p95 target"]
    ci_broad_feedback["ci-broad-feedback Measure broad CI against the 45-minute p95 target"]
    ci_broad_runner_time["ci-broad-runner-time Reduce broad CI runner time"]
    ci_queue_delay["ci-queue-delay Keep normal queue delay below five minutes at p95"]
    ci_job_deadlines["ci-job-deadlines Set and verify job deadlines from healthy runs"]
    ci_regression_thresholds["ci-regression-thresholds Set regression thresholds from representative measurements"]
    ci_trunk_reliability["ci-trunk-reliability Measure reliability across consecutive trunk revisions"]
    ci_flake_repairs["ci-flake-repairs Repair the nondeterministic failures ci-trunk-reliability classified"]
    ci_docs_routing["ci-docs-routing Keep docs-only routing focused"]
    ci_classifier_coverage["ci-classifier-coverage Maintain affected-surface classifier coverage"]
    ci_platform_obligations["ci-platform-obligations Verify retained platform and fixpoint obligations"]
  end
  subgraph phase_ci_windows_pr_subset["ci-windows-pr-subset Run the runtime, bridge, process and bundle Windows legs on pull requests"]
    ci_windows_pr_surface["ci-windows-pr-surface Run the Windows subset on a pull request that reaches the windows-pr surface"]
    ci_windows_pr_label["ci-windows-pr-label Let a ci:windows label ask for the Windows subset on any pull request"]
  end
  subgraph phase_ci_windows_arm64["ci-windows-arm64 Run the Windows CI legs on ARM64"]
    ci_windows_arm64_chained_jobs["ci-windows-arm64-chained-jobs Keep each Windows ARM64 job under GitHub's 6-hour limit"]
    ci_windows_arm64_compiler["ci-windows-arm64-compiler Build the Windows ARM64 compiler on windows-11-arm from the seed"]
    ci_windows_arm64_matrix["ci-windows-arm64-matrix Add Windows 11 ARM64 legs to the integration matrix"]
    ci_windows_arm64_gpu["ci-windows-arm64-gpu Pin wgpu-native for Windows ARM64 and move the DX12 job"]
    ci_windows_arm64_drop_x64["ci-windows-arm64-drop-x64 Drop the x64 Windows legs and the dispatch-only workflow"]
  end
  ci_test_changed_suites --> ci_queue_suite_slices
  ci_queue_covered_push --> ci_five_times_measure
  ci_case_shard_listing --> ci_five_times_measure
  ci_slow_cases --> ci_five_times_measure
  ci_shared_leg_reliability --> ci_five_times_measure
  ci_queue_suite_slices --> ci_five_times_measure
  ci_five_times_measure --> ci_native_baselines
  ci_five_times_measure --> ci_cache_costs
  ci_five_times_measure --> ci_ordinary_feedback
  ci_five_times_measure --> ci_broad_feedback
  ci_five_times_measure --> ci_broad_runner_time
  ci_five_times_measure --> ci_queue_delay
  ci_native_baselines --> ci_job_deadlines
  ci_cache_costs --> ci_job_deadlines
  ci_ordinary_feedback --> ci_job_deadlines
  ci_broad_feedback --> ci_job_deadlines
  ci_broad_runner_time --> ci_job_deadlines
  ci_queue_delay --> ci_job_deadlines
  ci_native_baselines --> ci_regression_thresholds
  ci_cache_costs --> ci_regression_thresholds
  ci_ordinary_feedback --> ci_regression_thresholds
  ci_broad_feedback --> ci_regression_thresholds
  ci_broad_runner_time --> ci_regression_thresholds
  ci_queue_delay --> ci_regression_thresholds
  ci_five_times_measure --> ci_trunk_reliability
  ci_trunk_reliability --> ci_flake_repairs
  ci_five_times_measure --> ci_docs_routing
  ci_docs_routing --> ci_classifier_coverage
  ci_classifier_coverage --> ci_platform_obligations
  ci_job_deadlines --> ci_windows_pr_surface
  ci_regression_thresholds --> ci_windows_pr_surface
  ci_flake_repairs --> ci_windows_pr_surface
  ci_platform_obligations --> ci_windows_pr_surface
  ci_windows_pr_surface --> ci_windows_pr_label
  ci_windows_pr_label --> ci_windows_arm64_chained_jobs
  ci_windows_arm64_chained_jobs --> ci_windows_arm64_compiler
  ci_windows_arm64_compiler --> ci_windows_arm64_matrix
  ci_windows_arm64_matrix --> ci_windows_arm64_gpu
  ci_windows_arm64_gpu --> ci_windows_arm64_drop_x64
```
<!-- /task-graph -->

## Tasks

- [x] `ci-five-times` Cut the runner time every event waits on, keeping its coverage (**PHASE**)
  - [x] `ci-five-times-changes` Make the changes that cut runner time (**PARALLEL**)
    - [x] `ci-queue-covered-push` Let a queue-covered trunk push skip the checks the queue ran
      - A `core-dev` push whose commit has a successful `merge_group` run of `compiler.yml` runs only `classify`, the compiler builds, the fast checks, the fixpoint receipt check and `required-ci`.
      - After a queue-covered push, every cache and trunk artifact a later run restores from the trunk is still saved, or the PR names the run that saves it instead.
      - Every other push, the nightly run and a dispatch select the same jobs as before.
      - `cichangeclassifiertest` covers the narrowed selection and the workflow's lookup of the queue run.
    - [x] `ci-case-shard-listing` Start a case-sharded leg without listing every case suite again
      - A case-sharded leg (`--case-shards=`) runs its first case within 90 seconds of its suite step starting.
      - The shards of one selection still run every case it lists exactly once between them.
    - [x] `ci-slow-cases` Speed up the slowest suite cases
      - Each of these cases, the ten slowest on either platform in the 2026-12-09 core-dev suite timings (Linux arm64 and Windows x64 seconds), takes at most half its listed time on each platform, or the PR names what bounds it: `bundleprovidertest/aBinarySelectsOneProviderForItsMixedNativeClosure` (269, 1358), `bundlescopetest/taskScopesOwnAndCancelWorkerTasks` (361, 1248), `builtinclosuretest/xmlIsCarriedOnlyWhereItIsReached` (466, 1242), `bundlebuffertest/bufferFreezeSelectsTheEngineAndFeedsReaders` (291, 1197), `bundleforktest/aSpawnedChildForkingOnAFullScopeDoesNotDeadlock` (325, 1119), `bundlelifetimetest/aLongLivedScopeListsOnlyTheWorkerTasksItStillOwes` (226, 1117), `bundlechanneltest/aStampedBinaryParksChannelWaitsWithoutBlockingSiblingTasks` (347, 1047), `bundletest/packagedCheckpointResumesACoroutineInAnotherProcess` (349, 1043), `bundletest/supervisedCoreRefusesAnOpenSocket` (98, 1017) and `bundletest/aFileCheckpointReopensWithoutTruncatingAndRefusesChangedContents` (213, 987).
      - A test is removed only when another test still covers its behavior, and the PR names that test for each one removed.
    - [x] `ci-shared-leg-reliability` Keep `Linux arm64 / shared 1/4` from failing
      - In 30 consecutive completed runs of the leg on `core-dev` pushes, merge groups and ready PRs, none fails, or each failure has a fix for its cause.
    - [x] `ci-suite-selection` Select suites by what a change reaches, locally then in CI
      - [x] `ci-test-changed-suites` Let `scripts/test-changed` run only the suites a suite-only change can reach
        - When every changed path is a suite file under `tests/`, `scripts/test-changed` runs those suites and each suite file that requires or loads one of them, and nothing else.
        - Any other changed path keeps today's selection.
        - `cichangeclassifiertest` covers a suite-only change, a suite another suite requires, and a change that also touches a helper.
        - The PR gives `scripts/test-changed` wall times on this repository's Mac for one suite-only change, before and after.
      - [x] `ci-queue-suite-slices` Run only the reached suites in CI when a change touches only suite files
        - When every path a pull request, merge group or trunk push changes is a suite file under `tests/`, each selected platform runs its native gates, every shard of each lane that deals a reached suite by case, and the other suites `scripts/test-selection.lua` reaches in legs dealt by recorded time, and no other lane.
        - The nightly run and a dispatch run every lane, and any other changed path keeps the full lanes.
        - `cichangeclassifiertest` covers that matrix and the workflow's hand-off of the suites.
  - [x] `ci-five-times-measure` Measure each event's wall time before and after
    - `docs/evidence/ci-five-times/README.md` gives the mean and median `compiler.yml` wall time, run creation to last update, for `core-dev` pushes, `merge_group` runs and ready-PR runs, measured the same way on the runs before the changes and on at least 10 runs per event after them.
    - The same file gives the runner-minutes and wall time of a suite-only change's run against those of a full run.
- [x] `ci-independent-followups` Advance independent CI reliability work (**PARALLEL**) (**PHASE**)
  - [x] `ci-platform-cost-and-deadlines` Measure platform costs and tune healthy deadlines
    - [x] `ci-independent-measurements` Measure platform baselines, cache, latency and resource costs (**PARALLEL**)
      - [x] `ci-native-baselines` Measure native CI baselines by platform
        - Record the required workflow and the expensive supplemental jobs on representative revisions with source, cache state, queue time and suite timing.
      - [x] `ci-cache-costs` Measure cache transfer and reuse costs
        - Compare restored cache cost with the exact work skipped, and bound disk and memory growth.
      - [x] `ci-ordinary-feedback` Measure ordinary CI feedback against the 20-minute p95 target
        - Use at least 30 representative ordinary changes, with queue and execution time recorded separately.
      - [x] `ci-broad-feedback` Measure broad CI against the 45-minute p95 target
        - Use at least 15 broad compiler/runtime changes and include all required platform jobs in the critical path.
      - [x] `ci-broad-runner-time` Reduce broad CI runner time
        - Compare the required workflow with the 175-runner-minute target, excluding independently scheduled measurements.
      - [x] `ci-queue-delay` Keep normal queue delay below five minutes at p95
        - Report superseded runs separately and preserve results for revisions that still require validation.
    - [x] `ci-measured-limits` Set workflow deadlines and regression thresholds (**PARALLEL**)
      - [x] `ci-job-deadlines` Set and verify job deadlines from healthy runs
        - Each job in `.github/workflows/*.yml` has a `timeout-minutes` set from its recorded healthy p99 plus a stated margin, and `docs/evidence/ci-job-deadlines/README.md` names the runs used and the margin for each job.
      - [x] `ci-regression-thresholds` Set regression thresholds from representative measurements
        - Retain timing and resource receipts with worker counts, workload, scope and cache state.
  - [x] `ci-flake-and-trunk-reliability` Observe trunk reliability and fix the flakes it finds
    - [x] `ci-trunk-reliability` Measure reliability across consecutive trunk revisions
      - Record 30 consecutive revisions and classify genuine assertion failures, interruptions, and nondeterministic failures.
    - [x] `ci-flake-repairs` Repair the nondeterministic failures `ci-trunk-reliability` classified
      - Each nondeterministic failure that `ci-trunk-reliability` classified has a fix with a deterministic regression test for its cause, or a linked issue that says why it cannot be fixed yet.
  - [x] `ci-routing-and-coverage` Maintain change routing and required coverage
    - [x] `ci-routing-checks` Check documentation and classifier routing
      - [x] `ci-docs-routing` Keep docs-only routing focused
        - Verify docs-only changes avoid unrelated compiler, native, GPU and delivery provisioning.
      - [x] `ci-classifier-coverage` Maintain affected-surface classifier coverage
        - Exercise compiler, runtime, browser, GPU, packaging, toolchain, test-harness and workflow changes through the current classifier.
    - [x] `ci-platform-obligations` Verify retained platform and fixpoint obligations
      - `.github/ci-coverage.json` maps each classifier boundary (compiler sources, runtime, native C, toolchain and release packaging) to the platform and byte-identical fixpoint jobs it requires, and `.github/scripts/validate-ci-coverage.lua` fails when a boundary has no such job.
- [x] `ci-windows-pr-subset` Run the runtime, bridge, process and bundle Windows legs on pull requests (**PHASE**)
  - [x] `ci-windows-pr-surface` Run the Windows subset on a pull request that reaches the `windows-pr` surface
    - The classifier's `windows-pr` surface covers the runtime, the C bridge, child processes and bundles, as the `macos-platform` surface does for macOS. `classifier.forPullRequest` keeps `windows-integration` for a pull request that reaches it, and for no other pull request or task-branch push.
    - A pull request that keeps it runs only the legs `compose-integration-matrix.lua` marks `pr` (the native gates, preflight, runner, worker channels, process and bundle cases), not the whole Windows matrix. The merge queue, trunk pushes and the nightly run keep the full Windows matrix.
    - `required-ci` waits on those legs through the classifier's selection, and no ruleset changes.
    - `cichangeclassifiertest` calls the classifier and the composer directly and fails when the keep is removed.
  - [x] `ci-windows-pr-label` Let a `ci:windows` label ask for the Windows subset on any pull request
    - Door: one-way: adds the `ci:windows` repository label, which workflows and authors rely on.
    - A pull request with the `ci:windows` label runs the same marked legs whatever paths it changes, as `ci:macos` asks for the macOS suite on a pull request. `compiler.yml` passes the label to the classifier, and `classifier.forPullRequest` keeps `windows-integration` for a labeled pull request that reaches no `windows-pr` path. AGENTS.md names the label beside `ci:macos` and says which paths run the subset without it.
    - The `pull_request` trigger in `compiler.yml` lists `labeled` and `unlabeled` beside `opened`, `synchronize`, `reopened` and `ready_for_review`, so a label added to or removed from an open pull request starts a run that keeps or drops the subset without a push.
    - `cichangeclassifiertest` covers a labeled pull request that changes no `windows-pr` path and an unlabeled one that changes none, and fails when the label check is removed.
- [x] `ci-windows-arm64` Run the Windows CI legs on ARM64 (**PHASE**)
  - [x] `ci-windows-arm64-chained-jobs` Keep each Windows ARM64 job under GitHub's 6-hour limit
    - The Windows ARM64 seed build, which runs past the limit in run [47966592829](https://github.com/nupp-lang/nupp/actions/runs/47966592829), is split into chained jobs that pass their output on as artifacts.
    - Each Windows ARM64 job has a `timeout-minutes` under 360, and a run on `windows-11-arm` finishes every one of them inside it.
    - Part of [#134](https://github.com/nupp-lang/nupp/issues/134).
  - [x] `ci-windows-arm64-compiler` Build the Windows ARM64 compiler on `windows-11-arm` from the seed
    - The Windows ARM64 compiler job runs on `windows-11-arm` and builds from the pinned core seed, and no Linux ARM64 job lowers the Windows compiler.
    - The job's Rust tool tripwires (cargo, rustc, rustup, cargo-c) record no call.
    - Part of [#134](https://github.com/nupp-lang/nupp/issues/134).
  - [x] `ci-windows-arm64-matrix` Add Windows 11 ARM64 legs to the integration matrix
    - `.github/scripts/compose-integration-matrix.lua` has a Windows 11 ARM64 entry, built from the pinned seed, whose legs select the same suites and shell cases as the Windows x64 legs, and `compiler.yml` runs them on `windows-11-arm`.
    - The ARM64 entry has its own `platform.key`, `windows-arm64`, until `ci-windows-arm64-drop-x64`, and the composer's Windows subset test accepts both `windows` and `windows-arm64`, so the entry's `pr`-marked legs run for a pull request's Windows subset.
    - `cichangeclassifiertest` covers the ARM64 entry's legs and their selection.
    - Part of [#134](https://github.com/nupp-lang/nupp/issues/134).
  - [x] `ci-windows-arm64-gpu` Pin `wgpu-native` for Windows ARM64 and move the DX12 job
    - `scripts/wgpu-native.pins.json` has an `aarch64-pc-windows-msvc` target with its asset, archive hash, library and file hashes.
    - `GPU conformance / Windows DX12` runs on `windows-11-arm` with that asset and passes.
    - Part of [#134](https://github.com/nupp-lang/nupp/issues/134).
  - [x] `ci-windows-arm64-drop-x64` Drop the x64 Windows legs and the dispatch-only workflow
    - No job in `compiler.yml` runs on a Windows x64 runner, and the phase PR's own Compiler run passes every Windows leg on `windows-11-arm`.
    - `release.yml`, `c-libraries.yml` and `measurements.yml` keep their x64 Windows jobs, and the `nupp-windows-x86_64` release artifact is unchanged.
    - The phase's author disables `windows-arm64.yml` with `gh workflow disable` before the phase PR merges, and the PR deletes its file.
    - No Windows job in `compiler.yml` calls a Rust tool.
    - Fixes [#134](https://github.com/nupp-lang/nupp/issues/134).
