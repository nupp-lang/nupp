# Regression thresholds and the receipts they come from

[`receipts.tsv`](receipts.tsv) holds one row for each leg of two full
merge-queue runs: [#720's](https://github.com/nupp-lang/nupp/actions/runs/48590140216)
of 2026-12-10 16:14 UTC and [#708's](https://github.com/nupp-lang/nupp/actions/runs/48559911149)
of 13:45 UTC. That is 224 legs, 84 on Linux arm64 and 140 on Windows x64. No
macOS leg runs in the queue. [`receipts.py`](receipts.py) rebuilds the file
from the job list and the job logs.

Each receipt keeps:

- **Workload and scope:** the leg's name, which names its lane and shard, and
  its tests.
- **Worker count:** the `jobs` from `compose-integration-matrix.nupp`, where 0
  means one per core, 4 on both runners.
- **Timing:** the job's minutes, the suite wall time and the suite work. Suite
  work is the sum over workers.
- **Resources:** the lowest available memory, the runner's memory and the peak
  swap. Only the Linux legs log them.
- **Cache state:** the caches restored and the caches missed. Every leg missed
  its own `leg-caches` entry, because the queue commit is new. More than half also
  rebuilt the core CLI, because `nupp-corecli` missed.

## Per lane, the largest of the two runs

| Platform | Lane | Legs | Workers | Minutes | Suite work, minutes | Lowest free MB |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Linux arm64 | bundle cases | 12 | 2 | 8.3 | 6.7 | 12143 |
| Linux arm64 | isolated | 16 | 2 | 8.9 | 14.4 | 10032 |
| Linux arm64 | native core | 8 | 2 | 3.5 | 3.2 | 10692 |
| Linux arm64 | native gates | 2 | 1 | 16.0 | 1.8 | not logged |
| Linux arm64 | shared | 8 | 4 | 20.0 | 56.5 | 2217 |
| Linux arm64 | shared cases | 14 | 1 | 8.8 | 7.3 | 10851 |
| Linux arm64 | shell | 8 | 4 | 12.0 | 24.8 | 5814 |
| Linux arm64 | shell cases | 12 | 1 | 13.8 | 11.9 | 9184 |
| Linux arm64 | worker channels | 4 | 1 | 5.5 | 4.2 | 12455 |
| Windows x64 | bundle cases | 16 | 2 | 11.9 | 9.1 | not logged |
| Windows x64 | isolated | 20 | 4 | 11.8 | 33.9 | not logged |
| Windows x64 | native gates | 2 | 1 | 12.0 | 2.5 | not logged |
| Windows x64 | native preflight | 4 | 2 | 5.2 | 4.4 | not logged |
| Windows x64 | runner | 4 | 2 | 6.2 | 3.4 | not logged |
| Windows x64 | shared | 36 | 4 | 22.2 | 49.8 | not logged |
| Windows x64 | shared cases | 24 | 1 | 15.4 | 12.9 | not logged |
| Windows x64 | shell | 16 | 2 | 11.8 | 17.3 | not logged |
| Windows x64 | shell cases | 14 | 1 | 17.9 | 14.1 | not logged |
| Windows x64 | worker channels | 4 | 1 | 8.3 | 5.6 | not logged |

## Thresholds

- **Time.** A leg regresses when it runs past its healthy p99 in
  [`../ci-job-deadlines`](../ci-job-deadlines/README.md). It fails at its
  deadline, twice that p99. Hosted runner times vary, so the p99 is a
  regression signal and only the deadline stops a run.
- **Memory.** A Linux leg regresses when its lowest available memory falls
  below 1,000 MB of the runner's 15,941. The lowest receipt is 2,217 MB, in
  `shared 2/4`. Runners were shut down on 8 and 9 December once four workers
  held 15.4 of 15.9 GB, about 500 MB free (`compose-integration-matrix.nupp`).
  1,000 MB sits between the two. No leg used swap.
- **Worker counts.** A leg's worker count changes only with new receipts at
  the new count. The shared and shell lanes run four workers. Their memory
  sets how many suites one set of workers lives through, which is `batch` in
  the composer.

These thresholds are recorded here and not enforced by a check. Only the
deadlines stop a run. Windows legs log no memory, so the memory threshold
covers Linux only.
