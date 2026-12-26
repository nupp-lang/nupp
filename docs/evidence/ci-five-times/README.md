# Runner time and wall time of each `compiler.yml` event

Wall time is run creation to the run's last update. Pull request runs count
only ready pull requests, since a draft run is skipped. Only runs that
concluded `success` are counted. Pushes are `core-dev` pushes. Every number
comes from [`../ci-run-history/runs.tsv`](../ci-run-history/runs.tsv), one row
per run with its jobs, and
`python3 docs/evidence/ci-run-history/stats.py` prints each table below.

## Windows compared

Runs are successful runs. The changes landed between 2026-12-09 07:33 UTC and
2026-12-10 04:19 UTC.

| Window | From | To | Runs |
| --- | --- | --- | ---: |
| Before | 2026-12-07 06:26 | before #666 merged, 2026-12-09 07:33:37 | 183 |
| Between | 2026-12-09 07:33:37 | before #695 merged, 2026-12-10 04:19:50 | 85 |
| After | #695 merged, 2026-12-10 04:19:50 | 2026-12-10 18:39 | 46 |

The changes are #666 (a queue-covered trunk push skips the checks the queue
ran), #670 (a case-sharded leg starts without listing every case suite),
#695 (a change that touches only suite files runs only the reached suites)
and the other CI changes that landed between them: #669, #671, #677, #679,
#684, #685 and #704. The earliest run with job data is 2026-12-07 06:26, so
nothing older is compared.

## Wall time, run creation to last update

Minutes.

| Event | Window | Runs | Mean | Median | p95 |
| --- | --- | ---: | ---: | ---: | ---: |
| `core-dev` push | before | 21 | 58.7 | 58.8 | 125.2 |
| `core-dev` push | after | 14 | 22.5 | 18.5 | 60.1 |
| `merge_group` | before | 49 | 78.4 | 82.2 | 142.0 |
| `merge_group` | after | 14 | 29.6 | 24.2 | 79.1 |
| ready pull request | before | 41 | 32.2 | 20.1 | 123.1 |
| ready pull request | after | 18 | 20.5 | 23.4 | 36.9 |

The pooled numbers mix runs that select the whole matrix with runs that
select a few jobs, such as a docs-only change, so a change in how many of
each arrive moves them. Compare like with like in the next two tables.

Full-matrix runs, at least 90 executed jobs. A push of a commit the queue
passed no longer runs the matrix, so only one push after qualifies and no
push qualifies between.

| Event | Window | Runs | Mean | Median | p95 | Median runner-minutes |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `merge_group` | before | 36 | 100.4 | 101.7 | 147.2 | 1179 |
| `merge_group` | between | 20 | 50.5 | 49.4 | 75.3 | 936 |
| `merge_group` | after | 8 | 47.4 | 48.5 | 79.1 | 1064 |
| `core-dev` push | before | 12 | 77.0 | 76.2 | 127.4 | 840 |
| `core-dev` push | after | 1 | 60.1 | 60.1 | 60.1 | 985 |

Ordinary ready pull request runs, 30 to 89 executed jobs, wall time from run
creation to the end of `required-ci`:

| Window | Runs | Mean | Median | p95 | Median runner-minutes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Before | 15 | 55.6 | 48.5 | 138.1 | 337 |
| After | 13 | 26.0 | 24.5 | 36.9 | 314 |

A ready pull request ran the same ordinary profile of about 45 jobs in both
windows, so the fall comes from runner waits, not from fewer jobs: the longest
job wait in these runs was a median 16.5 minutes before and 3.9 after.

## Runner-minutes

Runner-minutes sum the elapsed time of every job that ran. Median per run:

| Event | Before | After |
| --- | ---: | ---: |
| `core-dev` push | 770 | 18 |
| `merge_group`, whole matrix | 1179 | 1064 |
| ready pull request, ordinary profile | 337 | 314 |

The push drop is the queue-covered push. The whole-matrix queue run is the
largest single cost and the least changed, a 10% drop.

## A suite-only change against a full run

#712 changed one suite file, `tests/tools/test/runnertest.nupp`. Its two runs
are the only suite-only runs after #695 merged.

| Run | Jobs | Runner-minutes | Wall minutes |
| --- | ---: | ---: | ---: |
| [#712 queue run](https://github.com/nupp-lang/nupp/actions/runs/48557124360) | 118 | 769 | 20.8 |
| Full queue runs after #695, median of 8 | 121 | 1064 | 48.5 |
| [#712 pull request run](https://github.com/nupp-lang/nupp/actions/runs/48542276821) | 46 | 275 | 12.6 |
| Ordinary pull request runs after #695, median of 13 | 48 | 314 | 24.5 |

In the queue the suite-only run used 28% fewer runner-minutes and finished in
43% of the wall time. The pull request run finished in half the wall time and
used 12% fewer runner-minutes. The comparison is one change. Compare again
once more suite-only changes have gone through the queue.

## Does it reach five times?

No. Against the 2026-12-07 to 2026-12-09 runs, median wall time fell 3.2 times
for a push, 2.1 times for a full queue run and 2 times for an ordinary pull
request run. Runner-minutes of a full queue run fell 1.1 times. The queue run
is bound by its Windows legs, which finish a median 48 minutes in. See
[../ci-feedback](../ci-feedback/README.md) for where the time goes.
