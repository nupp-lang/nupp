# Trunk reliability and the `Linux arm64 / shared 1/4` leg

Source: every `compiler.yml` run from 2026-12-07 06:26 to 2026-12-10 18:39 UTC
that has job data (364 runs, listed in
[`../ci-run-history/runs.tsv`](../ci-run-history/runs.tsv)) and the logs of each
failed job. Of those runs, 17 `core-dev` pushes, 21 merge-queue runs, 8 pull
request runs, 3 scheduled runs and 1 dispatch run failed.

## 30 consecutive trunk revisions

The 30 newest `core-dev` revisions with a finished push run, from `b97301463`
(2026-12-09 16:20 UTC) to `ba598e884` (2026-12-10 16:13 UTC). The queue
lands several revisions in one push, and the push event names only the last,
so a revision that is not the last in its push shows "in the next push".
"Queue runs" counts the merge-queue runs of its pull request, and "failed" how
many of them failed.

| Revision | Pull request | Push run | Queue runs | Failed |
| --- | --- | --- | ---: | ---: |
| `ba598e884` | #720 | success | 1 | 0 |
| `0182a13e2` | #726 | success | 1 | 0 |
| `de3c1916d` | #708 | in the next push | 3 | 1 |
| `602c0dfae` | #712 | success | 3 | 2 |
| `deb010df1` | #724 | success | 2 | 0 |
| `9db28a58b` | #709 | success | 3 | 1 |
| `800c2b6b4` | #717 | success | 2 | 1 |
| `314fa7ea1` | #711 | success | 1 | 0 |
| `c43d57bba` | #705 | success | 3 | 1 |
| `1e4c6a96c` | #706 | success | 2 | 0 |
| `078cc1b9d` | #715 | success | 2 | 0 |
| `96d2116eb` | #710 | success | 2 | 0 |
| `73f2f5077` | #702 | success | 4 | 3 |
| `5a03de369` | #703 | success | 3 | 1 |
| `dc6bea6b5` | #692 | in the next push | 1 | 0 |
| `0f7a36250` | #707 | success | 1 | 0 |
| `34511e86e` | #695 | in the next push | 4 | 1 |
| `de9469328` | #704 | success | 2 | 0 |
| `ac986af2e` | #694 | success | 1 | 0 |
| `c6b2cef14` | #390 | in the next push | 5 | 2 |
| `7fa542eff` | #688 | success | 1 | 0 |
| `72556e920` | #689 | in the next push | 1 | 0 |
| `378224fb3` | #684 | success | 2 | 1 |
| `df331dc6e` | #685 | success | 1 | 0 |
| `387e7d73f` | #681 | in the next push | 2 | 1 |
| `02dcaeece` | #686 | success | 1 | 0 |
| `bddd9749b` | #674 | in the next push | 2 | 0 |
| `134b2d569` | #679 | success | 1 | 0 |
| `f17eea816` | #682 | in the next push | 2 | 0 |
| `b97301463` | #677 | success | 1 | 0 |

No push run of these 30 failed. The trunk was green, but 15 queue runs for
these pull requests failed before the one that landed (60 queue runs).
That is where failures show up, so the classification below is of every failed
run in the window.

## Classes of failure

Genuine assertion failures: the candidate was broken and a later commit fixed
it. Interruptions: the runner or network went away and the same commit passes
on a rerun. Nondeterministic failures: the same commit can pass and fail.

| Class | Cause | Runs | Where | Fixed by |
| --- | --- | ---: | --- | --- |
| Interruption | Linux arm64 runner shut down mid-leg: `shared 1/4` (12 runs, last 2026-12-08 17:02) and `shell 1/3` or `2/3` (10 runs, last 2026-12-10 06:39) | 22 | push, queue, pull request | #393 for `shared 1/4`, #706 for the shell legs, which measured four workers holding 15.4 of the runner's 15.9 GB |
| Interruption | `curl: (7) Failed to connect to www.nasm.us` on Windows legs | 2 | queue, 2026-12-08 00:13 | Not fixed. See the follow-up in the flake repairs task |
| Interruption | macOS scheduled legs hit their 330-minute limit | 2 | nightly, 2026-12-07 and 2026-12-08 | Owned by the native rollout spec, which splits the macOS catalog |
| Nondeterministic | Windows `bootstraptest / aPackagedCoreSeedInstallsColdAndRuns`: `cp: cannot create regular file` over a running `runtime.exe` | 6 | queue, 2026-12-09 17:31 to 2026-12-10 12:23 | #708, which copies the seed probe before `runtime.exe` exists |
| Nondeterministic | `runnertest / reportsWhereTheTimeWent` expects a case's measured spin to be the slowest | 3 | queue, 2026-12-10 01:13 to 10:42 | #712, which checks the slowest case against the run's own case times |
| Nondeterministic | macOS `httpnativetest`: `HTTP request timed out` | 1 | nightly, 2026-12-07 | Not fixed, a network wait on the macOS leg |
| Genuine | Build or suite assertion on a broken candidate (`pe` numeric `unknown core library call`, `requireCapability must be called while a test case is running`, `Particle is not a Particle`, `processnativetest` on Windows, example blocks that do not check, a core compiler that did not build) | 12 | push, queue, pull request | the next commit of each pull request |
| Genuine | `unzip: command not found` on Windows legs | 2 | push and queue, 2026-12-09 | #673, which unpacks NASM with Windows `tar` |
| Unclassified | The log is no longer served for `Windows x64 / bundle cases 2/8` in the queue run of 2026-12-10 02:36. The `shared 1/4` queue run of 2026-12-08 12:33 has none either and is counted with the shutdowns by its leg and time | 1 | queue | |

A run counts once per cause. The class counts add to 51 because run 48446558825 failed on two causes (the seed copy and `reportsWhereTheTimeWent`); there are 50 failed runs. Runs and job counts differ: one failed run can
fail many legs.

## The `Linux arm64 / shared 1/4` leg

[`shared-leg.tsv`](shared-leg.tsv) lists every completed run of the leg in
the window, 226 runs, with its event, ref and job id.

| Period | Completed runs | Failed |
| --- | ---: | ---: |
| 2026-12-07 07:10 to 2026-12-08 17:02, before #393 merged at 17:42 | 102 | 12 |
| After the last failure, to 2026-12-10 18:39 | 124 | 0 |

The 124 runs after the last failure are 56 ready pull request runs, 55 merge
groups, 11 `core-dev` pushes and 2 nightly runs. The 122 that are not nightly are the
events the task counts, and all passed, so 30 consecutive completed runs of
the leg pass with a wide margin. Each of the 12 earlier failures was a runner
shutdown, and #393 dealt the two memory-heavy suites by case.

The same shutdown then moved to `shell 1/3` and `shell 2/3`, 10 runs through
2026-12-10 06:39, until #706. No leg has failed with a shutdown since.
