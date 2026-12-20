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

## Transport volume

In a separate worktree, apply `bench/task-queue/worker-traffic.patch` and build
the fixture using the same native target. Run the same scenario and write its
standard error to a `.traffic` file beside the uninstrumented sample. For
example, pair `mixed-poll.tsv.traffic` with `mixed-poll.tsv`. `report.mjs`
adds copied request and reply bytes when that file exists.

The probe counts accepted request frames and published reply frames, including
requests that were copied before the worker was canceled. The wakeup count
describes notifications separately. Use the uninstrumented run for timing.
