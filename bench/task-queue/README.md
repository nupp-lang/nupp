# Native worker queue baseline

Build the fixture from this directory, then run one scenario per process.
The third argument selects the job count. Use more than 64 jobs to exercise
the bridge's pending queue. The fourth argument gives the parent activity
interval in milliseconds.

```sh
../../bin/nupp build --host native
./task-queue-baseline mixed poll 80 100 > mixed-poll.tsv
./task-queue-baseline tenant park 80 100 > tenant-park.tsv
./task-queue-baseline scopes compute 80 100 > scopes-compute.tsv
./task-queue-baseline cancel park 80 100 > cancel-park.tsv
node report.mjs 64 mixed-poll.tsv tenant-park.tsv scopes-compute.tsv cancel-park.tsv
```

`mixed` submits short and long CPU jobs. `tenant` gives a second tenant a
small backlog behind the first tenant's backlog. `scopes` submits pairs of
jobs from separate request scopes. `cancel` measures from the cancellation
request to the owner-side settlement of one queued task and one running task.

The parent polls the reactor and runs ready tasks, parks on a timer, or
computes after all jobs have been submitted. The wake count measures parent
reactor callbacks. The bridge starts queued workers at the native finish
boundary, independent of when the parent next handles a notification.

Each completed job records its submission, worker-body entry and exit, and
observation times using the same monotonic clock. The report includes
per-tenant delay, throughput, and idle worker-slot time while submitted work
awaits body entry. The idle-slot figure includes worker startup and teardown.
The body utilization figure measures occupied slots during the sample.
The cancellation scenario reports slot occupancy for the workers that returned
their timestamps. Its cancellation figures come from the two canceled handles.
The fixture also times a runnable parent task and reads managed memory after
collection before and after the workload.
Compiler startup and printing the samples are outside the timer.

Run the fixture on the native core where the reactor wake descriptor is
available.

## macOS ARM64 baseline

Apple M5 Pro, 18 logical CPUs, macOS 26.6 (25G72). The fixture at `552fc8caa`
used the native runtime from `1ede0597f`. The executable bundle digest was
`ea598b9ca53410c1088282821680d218db86b3fa08f7296ca1b2e2bc83cc972a`.
Each row is the median of three separate processes with 80 jobs and a 100 ms
parent interval. The run rotated the parent mode order for each repeat.

| Scenario | Parent | Jobs/s | Queue p95 (ms) | Longest idle gap (ms) | Parent wakes | Body entries during parent interval |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Mixed | Park | 271.3 | 144.10 | 163.91 | 6 | 73 |
| Mixed | Poll | 286.0 | 145.06 | 160.13 | 5 | 71 |
| Mixed | Compute | 272.9 | 166.48 | 185.42 | 0 | 15 |
| Tenant | Park | 294.1 | 120.53 | 142.62 | 3 | 76 |
| Tenant | Poll | 281.2 | 118.60 | 146.73 | 4 | 70 |
| Tenant | Compute | 292.4 | 116.49 | 140.83 | 0 | 79 |
| Scopes | Park | 126.3 | 161.98 | 199.01 | 2 | 58 |
| Scopes | Poll | 129.9 | 137.97 | 159.45 | 2 | 66 |
| Scopes | Compute | 124.7 | 173.26 | 200.89 | 0 | 74 |
| Cancel | Park | 15.25 | 2576.83 | 227.11 | 2 | 19 |
| Cancel | Poll | 15.11 | 2627.08 | 236.07 | 2 | 9 |
| Cancel | Compute | 15.19 | 2607.64 | 241.43 | 0 | 20 |

| Scenario | Parent | Waiting idle (slot-ms) | Body occupancy | Runnable delay (ms) | Retained managed memory (KiB) |
| --- | --- | ---: | ---: | ---: | ---: |
| Mixed | Park | 9,766 | 9.2% | 0.062 | 171.5 |
| Mixed | Poll | 9,565 | 8.1% | 0.093 | 171.6 |
| Mixed | Compute | 11,375 | 7.1% | 104.371 | 171.5 |
| Tenant | Park | 8,429 | 11.2% | 0.026 | 171.4 |
| Tenant | Poll | 8,624 | 10.4% | 0.093 | 171.5 |
| Tenant | Compute | 8,177 | 10.4% | 111.463 | 171.4 |
| Scopes | Park | 9,235 | 47.1% | 0.028 | 169.9 |
| Scopes | Poll | 7,779 | 49.3% | 0.217 | 170.0 |
| Scopes | Compute | 9,462 | 47.7% | 162.809 | 169.9 |
| Cancel | Park | 8,386 | 59.7% | 0.034 | 172.5 |
| Cancel | Poll | 11,514 | 59.2% | 3.388 | 172.6 |
| Cancel | Compute | 10,932 | 59.5% | 102.870 | 172.5 |

Queued cancellation settled in 0.067 ms with the parent parked, 0.159 ms
while polling, and 0.072 ms while computing. Running cancellation settled in
30.977, 20.201, and 103.018 ms in those modes. Worker bodies continued to
start during compute intervals while the parent recorded zero wake callbacks
in those intervals.

## Transport volume

Run the same executable bundle against a bridge linked with the probe. Find
the bundle from the worktree that produced the uninstrumented samples:

```sh
bench="$PWD/bench/task-queue"
generation=$(awk -F"'" '/^bundle=/ {print $2}' "$bench/task-queue-baseline")
bundle="$bench/$generation/task-queue-baseline.bundle"
```

In a separate worktree at the same source with the same compiler installed,
link the bridge and run the scenario again:

```sh
git apply bench/task-queue/worker-traffic.patch
NUPP_CORE_AUTO_REBUILD=0 scripts/core-c --no-format
build/core-c/bridge/nupp-core "$bundle" /dev/null /dev/null mixed poll 80 100 \
  > /dev/null 2> "$bench/mixed-poll.tsv.traffic"
```

`report.mjs` adds copied request and reply bytes when the `.traffic` file
exists beside the uninstrumented sample.

The probe counts accepted request frames and published reply frames, including
requests that were copied before the worker was canceled. The wakeup count
describes notifications separately. Use the uninstrumented run for timing.

The separate byte-counter run used the same macOS ARM64 executable bundle and
bridge digest `46436b200e5d70596782a362d92fcbfc57e7536c1bb46b71fb3ea903289ce152`.

| Scenario | Request bytes in each mode | Reply bytes, park | Reply bytes, poll | Reply bytes, compute |
| --- | ---: | ---: | ---: | ---: |
| Mixed | 4,171 | 10,908 | 10,896 | 10,919 |
| Tenant | 4,171 | 10,896 | 10,909 | 10,904 |
| Scopes | 4,231 | 10,905 | 10,905 | 10,909 |
| Cancel | 4,151 | 10,627 | 10,589 | 10,610 |
