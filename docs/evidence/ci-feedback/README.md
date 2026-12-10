# CI feedback against the 20-minute and 45-minute p95 targets

Feedback is run creation to the end of the `required-ci` job. Runner wait is
a job's start minus its creation. Execution is feedback minus the first
runner wait. The two are kept apart. Source:
[`../ci-run-history/runs.tsv`](../ci-run-history/runs.tsv), printed by
`python3 docs/evidence/ci-run-history/stats.py`. Runs span 2026-12-07 06:26
to 2026-12-10 18:39 UTC and are successful runs only. A failed or canceled
run has no matching `required-ci` end.

## Ordinary changes, target p95 20 minutes

An ordinary change is a ready pull request run that executed 30 to 89 jobs:
the ordinary profile of about 45 jobs, with no whole matrix. Only 15 merged
pull requests since 2026-11-20 touched ordinary source or tests alone, so the
unit is a pushed pull request head that went through CI, 56 runs from 40
distinct branches. Docs-only runs (under 10 jobs) are not ordinary.

Minutes.

| Sample | Runs | Mean | Median | p95 | Max |
| --- | ---: | ---: | ---: | ---: | ---: |
| Feedback, all | 56 | 34.3 | 28.3 | 74.9 | 138.1 |
| First runner wait, all | 56 | 1.3 | 0.1 | 3.4 | 28.7 |
| Longest job wait, all | 56 | 10.8 | 7.1 | 29.9 | 74.7 |
| Execution, all | 56 | 33.1 | 28.1 | 72.2 | 119.8 |
| Feedback, before 2026-12-09 07:33 | 15 | 55.6 | 48.5 | 138.1 | 138.1 |
| Feedback, 2026-12-09 07:33 to 2026-12-10 04:19 | 28 | 26.8 | 24.5 | 51.5 | 51.5 |
| Feedback, after 2026-12-10 04:19 | 13 | 26.0 | 24.5 | 36.9 | 36.9 |
| Longest job wait, after | 13 | 5.2 | 3.9 | 15.0 | 15.0 |
| Execution, after | 13 | 25.4 | 24.5 | 35.4 | 35.4 |

The p95 is 36.9 minutes after the changes, and the target of 20 is not met.
Runner wait is no longer the cost: the median first wait is 6 seconds and the
longest job wait has a p95 of 15 minutes. Execution is: a median 24.5
minutes. The p95 of the 13 recent runs is the sample's 12th value and moves
with one run.

## Broad changes, target p95 45 minutes

A broad change is a merge-queue run that executed at least 90 jobs. Since the
pull request run takes the ordinary profile, the queue run is the one that
runs every required platform job, and it is the critical path to `core-dev`.
The Windows legs finish last.

Minutes.

| Sample | Runs | Mean | Median | p95 | Max |
| --- | ---: | ---: | ---: | ---: | ---: |
| Feedback, all | 64 | 78.2 | 75.7 | 135.7 | 189.7 |
| Feedback, before 2026-12-09 07:33 | 36 | 100.3 | 101.7 | 147.2 | 189.7 |
| Feedback, 2026-12-09 07:33 to 2026-12-10 04:19 | 20 | 50.5 | 49.4 | 75.3 | 88.8 |
| Feedback, after 2026-12-10 04:19 | 8 | 47.4 | 48.4 | 79.1 | 79.1 |
| First runner wait, after | 8 | 0.2 | 0.1 | 1.2 | 1.2 |
| Longest job wait, after | 8 | 10.9 | 9.6 | 15.7 | 15.7 |
| Linux legs finish, after | 8 | 25.8 | 28.9 | 40.6 | 40.6 |
| Windows legs finish, after | 8 | 46.3 | 47.9 | 78.6 | 78.6 |

The 28 runs since 2026-12-09 07:33 have a median of 49 minutes and a p95 of
about 79. The target of 45 is not met. The `required-ci` job waits for the
Windows legs, so they are the critical path; Linux is done by minute 29 at
the median. macOS legs run on the nightly schedule, not in this event, so no
macOS job is on this path. The queue median is 49 minutes and cutting the
Windows legs is the lever.

## Limits

The sample is four days. Runs that failed are left out, which flatters the
numbers: a queue run that fails and runs again costs the PR both runs.
