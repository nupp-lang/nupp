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
fresh checkout restored the kernel cache. The [rollout spec](../planning/rewrite-nupp.md#tasks)
owns the full hosted run. The measurements below track general CI costs
and feedback times.

## Tasks

- [ ] `ci-five-times` Cut the runner time every event waits on, keeping its coverage
  - [ ] `ci-five-times-changes` Make the changes that cut runner time (**PARALLEL**)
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
    - [ ] `ci-shared-leg-reliability` Keep `Linux arm64 / shared 1/4` from failing
      - In 30 consecutive completed runs of the leg on `core-dev` pushes, merge groups and ready PRs, none fails, or each failure has a fix for its cause.
    - [ ] `ci-suite-selection` Select suites by what a change reaches, locally then in CI
      - [x] `ci-test-changed-suites` Let `scripts/test-changed` run only the suites a suite-only change can reach
        - When every changed path is a suite file under `tests/`, `scripts/test-changed` runs those suites and each suite file that requires or loads one of them, and nothing else.
        - Any other changed path keeps today's selection.
        - `cichangeclassifiertest` covers a suite-only change, a suite another suite requires, and a change that also touches a helper.
        - The PR gives `scripts/test-changed` wall times on this repository's Mac for one suite-only change, before and after.
      - [ ] `ci-queue-suite-slices` Run only the reached suites in CI when a change touches only suite files
        - When every path a pull request, merge group or trunk push changes is a suite file under `tests/`, each selected platform runs its native gates, every shard of each lane that deals a reached suite by case, and the other suites `scripts/test-selection.lua` reaches in legs dealt by recorded time, and no other lane.
        - The nightly run and a dispatch run every lane, and any other changed path keeps the full lanes.
        - `cichangeclassifiertest` covers that matrix and the workflow's hand-off of the suites.
  - [ ] `ci-five-times-measure` Measure each event's wall time before and after
    - `docs/evidence/ci-five-times/README.md` gives the mean and median `compiler.yml` wall time, run creation to last update, for `core-dev` pushes, `merge_group` runs and ready-PR runs, measured the same way on the runs before the changes and on at least 10 runs per event after them.
    - The same file gives the runner-minutes and wall time of a suite-only change's run against those of a full run.
- [ ] `ci-independent-followups` Advance independent CI reliability work (**PARALLEL**)
  - [ ] `ci-platform-cost-and-deadlines` Measure platform costs and tune healthy deadlines
    - [ ] `ci-independent-measurements` Measure platform baselines, cache, latency and resource costs (**PARALLEL**)
      - [x] `ci-native-baselines` Measure native CI baselines by platform
        - Record the required workflow and the expensive supplemental jobs on representative revisions with source, cache state, queue time and suite timing.
      - [x] `ci-cache-costs` Measure cache transfer and reuse costs
        - Compare restored cache cost with the exact work skipped, and bound disk and memory growth.
      - [ ] `ci-ordinary-feedback` Measure ordinary CI feedback against the 20-minute p95 target
        - Use at least 30 representative ordinary changes, with queue and execution time recorded separately.
      - [ ] `ci-broad-feedback` Measure broad CI against the 45-minute p95 target
        - Use at least 15 broad compiler/runtime changes and include all required platform jobs in the critical path.
      - [x] `ci-broad-runner-time` Reduce broad CI runner time
        - Compare the required workflow with the 175-runner-minute target, excluding independently scheduled measurements.
      - [x] `ci-queue-delay` Keep normal queue delay below five minutes at p95
        - Report superseded runs separately and preserve results for revisions that still require validation.
    - [ ] `ci-measured-limits` Set workflow deadlines and regression thresholds (**PARALLEL**)
      - [x] `ci-job-deadlines` Set and verify job deadlines from healthy runs
        - Each job in `.github/workflows/*.yml` has a `timeout-minutes` set from its recorded healthy p99 plus a stated margin, and `docs/evidence/ci-job-deadlines/README.md` names the runs used and the margin for each job.
      - [ ] `ci-regression-thresholds` Set regression thresholds from representative measurements
        - Retain timing and resource receipts with worker counts, workload, scope and cache state.
  - [ ] `ci-flake-and-trunk-reliability` Observe trunk reliability and fix the flakes it finds
    - [ ] `ci-trunk-reliability` Measure reliability across consecutive trunk revisions
      - Record 30 consecutive revisions and classify genuine assertion failures, interruptions, and nondeterministic failures.
    - [ ] `ci-flake-repairs` Repair the nondeterministic failures `ci-trunk-reliability` classified
      - Each nondeterministic failure that `ci-trunk-reliability` classified has a fix with a deterministic regression test for its cause, or a linked issue that says why it cannot be fixed yet.
  - [ ] `ci-routing-and-coverage` Maintain change routing and required coverage
    - [ ] `ci-routing-checks` Check documentation and classifier routing
      - [ ] `ci-docs-routing` Keep docs-only routing focused
        - Verify docs-only changes avoid unrelated compiler, native, GPU and delivery provisioning.
      - [ ] `ci-classifier-coverage` Maintain affected-surface classifier coverage
        - Exercise compiler, runtime, browser, GPU, packaging, toolchain, test-harness and workflow changes through the current classifier.
    - [ ] `ci-platform-obligations` Verify retained platform and fixpoint obligations
      - `.github/ci-coverage.json` maps each classifier boundary (compiler sources, runtime, native C, toolchain and release packaging) to the platform and byte-identical fixpoint jobs it requires, and `.github/scripts/validate-ci-coverage.lua` fails when a boundary has no such job.
