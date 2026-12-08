# Native CI baseline

Broad compiler and runtime pull requests took a median of 46m 15s to reach
`required-ci`. The baseline keeps job execution, runner wait, and merge-queue
admission as separate clocks.

```bash
jq -r '.pulls[] | select(.cohort == "broad") |
  [.pull, .head.runId, .head.feedbackSeconds] | @tsv' \
  docs/evidence/native-ci-baseline/baseline.json
```

## Pull request feedback

The sample contains pull requests merged into `core-dev` between December 1 and
December 7 at 16:00 UTC. All 72 rows pair the final PR head with its own passing
`Compiler matrix` run and completed `required-ci` job. Another 18 PRs lacked
that match and three lacked the exact-attempt job data. Each row counts once.
This is a sample of successful final heads that landed. Open work, revisions
that never passed, and earlier canceled or replaced heads have different costs.

| Changed paths | PRs | Median feedback | p95 feedback | Median runner-minutes |
| --- | ---: | ---: | ---: | ---: |
| Broad compiler and runtime | 17 | 46m 15s | 83m 02s | 775 |
| Ordinary source and tests | 11 | 25m 47s | 71m 13s | 259 |
| Documentation and specs | 39 | 54s | 30m 33s | 0.7 |
| Workflow and automation | 5 | 58m 51s | 86m 00s | 754 |

Broad changes touch `src/nupp/compiler/`, `src/nupp/core/`, `src/nupp/runtime/`,
`native/`, `runtime/` or `scripts/core-*` and build on Linux and Windows.
Documentation and spec rows touch only `docs/`, `specs/`, repository Markdown,
or the Avoozl policy. The other rows distinguish workflow changes from source
or test changes that run the compiler. Keep these groups separate when
comparing later PRs. A burst of short spec edits can move the pooled median
without improving compiler feedback.

Feedback starts when GitHub creates the workflow and ends when `required-ci`
completes. `initialRunnerWaitSeconds` ends when the first executed job starts.
`maxJobRunnerWaitSeconds` is the largest individual job wait in a run. The
interval after the first start includes later runner waits. Runner-minutes
sum elapsed time for executed jobs and can exceed wall time when jobs overlap.
The p95 is the nearest-rank value and is sensitive to individual runs in small
samples.

## Merge-queue admission

The 18 successful queue runs whose final SHA and PR number match the landing
had a median admission delay of 14m 08s and a p95 of 90m. For the six broad
changes in that set, the median was 49m 40s. Admission runs from the last
queue entry for that candidate to workflow creation. Across all 44 merge-group
workflow runs in the window, 20 succeeded, 21 were canceled and three failed.
Those are workflow runs, including replaced candidates for the same PR. The
runner costs of the superseded runs remain unmeasured here.

The queue rebuilt and then merged PR #243 at
`27e77058c516d95e23ec8716d8a4b600a691ad0d`.
On the same SHA, the queue and `core-dev` push both missed the same exact
fixpoint cache key and produced the same verified output digest. The fixpoint
jobs took 14m 23s in the queue and 39m 01s on the push.
[Queue fixpoint](https://github.com/nupp-lang/nupp/actions/runs/47731669571/job/146349593948)
[Push fixpoint](https://github.com/nupp-lang/nupp/actions/runs/47737618042/job/146368350311)

PR #280 reached its first required result in 74m 06s. The Windows shell
shard that finished last waited 36m 14s for a runner and ran for 9m 49s. Its
retained case timing puts the native runtime project check at 4m 10s. The
same PR waited another 59m 22s from queue entry to merge-group creation.
[Branch result](https://github.com/nupp-lang/nupp/actions/runs/47771592707/job/146480805496)
[Merge-group result](https://github.com/nupp-lang/nupp/actions/runs/47792033494)

## Platform and cache state

The prepare time includes SDK and cache setup, artifact transfer, source
validation and any compiler build. The cache state comes from the linked job
logs. The `core-dev` merge-queue Mac job sometimes runs the bridge smoke
test with no compiler prepare step, so its compiler prepare sample is small.

| Workflow and platform | Prepare samples | Median prepare | p95 prepare |
| --- | ---: | ---: | ---: |
| PR, Linux arm64 | 46 | 5m 01s | 22m 51s |
| PR, Windows x64 | 26 | 25m 08s | 42m 02s |
| Merge group, Linux arm64 | 11 | 26m 51s | 30m 40s |
| Merge group, Windows x64 | 9 | 36m 01s | 46m 22s |
| Merge group, macOS arm64 | 3 | 48m 39s | 50m 41s |

The #286 branch Windows prepare job hit the toolchain cache but missed the
exact compiler and module-piece keys. Its 30m 35s build job includes a second
lowering to repair mismatched runtime catalog facts. The #278 branch Windows
prepare step hit the exact compiler key and took 30s. Match the source,
platform and cache state before attributing a timing difference to a fix.
[#286 cold compiler](https://github.com/nupp-lang/nupp/actions/runs/47853014469/job/146746894061)
[#278 cached compiler](https://github.com/nupp-lang/nupp/actions/runs/47765988167/job/146451467258)

On Linux arm64 the #243 `isolated 2/4` shard took 14m 16s. Its timing artifact
records 4m 49s in `stdlibtest` and 3m 42s in `bundleforktest`.
[Linux shard](https://github.com/nupp-lang/nupp/actions/runs/47727607051/job/146337155263)

## Scheduled measurements

The independent array-of-structs workflow is outside `required-ci`. A scheduled
revision at `afdceb39bb91fdef6b827c05482827b337e6fb86` spent 46m 22s on Linux
x64, 29m 29s on macOS arm64 and 3m 12s on Windows x64. Its runner waits were
2m 01s, 47s and 16s respectively. Linux and macOS missed the compiler and module
piece caches and built from the pinned seed. Windows restored a compiler.
[Scheduled run](https://github.com/nupp-lang/nupp/actions/runs/47659465708)
[Windows job](https://github.com/nupp-lang/nupp/actions/runs/47659465708/job/146113427263)

## Reproducing the clocks

The adjacent `baseline.json` lists the source SHA, workflow run and attempt,
per-platform preparation and shard summaries, and queue event timestamps.
Use the job endpoint for the pinned attempt rather than the latest job list
when a rerun exists. GitHub exposes admission times in `AddedToMergeQueueEvent`
from the PR timeline.

```bash
gh api 'repos/nupp-lang/nupp/actions/runs/47771592707/attempts/1/jobs' \
  --paginate --jq '.jobs[] | select(.name == "required-ci")'
```
