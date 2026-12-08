---
repo: nupp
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

- [ ] `ci-independent-followups` Advance independent CI reliability work (**PARALLEL**)
  - [ ] `ci-platform-cost-and-deadlines` Measure platform costs and tune healthy deadlines
    - [ ] `ci-independent-measurements` Measure platform baselines, cache, latency and resource costs (**PARALLEL**)
      - [ ] `ci-native-baselines` Measure native CI baselines by platform
        - Record the required workflow and the expensive supplemental jobs on representative revisions with source, cache state, queue time and suite timing.
      - [ ] `ci-cache-costs` Measure cache transfer and reuse costs
        - Compare restored cache cost with the exact work skipped, and bound disk and memory growth.
      - [ ] `ci-ordinary-feedback` Measure ordinary CI feedback against the 20-minute p95 target
        - Use at least 30 representative ordinary changes, with queue and execution time recorded separately.
      - [ ] `ci-broad-feedback` Measure broad CI against the 45-minute p95 target
        - Use at least 15 broad compiler/runtime changes and include all required platform jobs in the critical path.
      - [ ] `ci-broad-runner-time` Reduce broad CI runner time
        - Compare the required workflow with the 175-runner-minute target, excluding independently scheduled measurements.
      - [ ] `ci-queue-delay` Keep normal queue delay below five minutes at p95
        - Report superseded runs separately and preserve results for revisions that still require validation.
    - [ ] `ci-measured-limits` Set workflow deadlines and regression thresholds (**PARALLEL**)
      - [ ] `ci-job-deadlines` Set and verify job deadlines from healthy runs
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
