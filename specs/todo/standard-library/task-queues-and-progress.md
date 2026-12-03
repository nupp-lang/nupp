---
repo: nupp
category: Standard library
---

# Task queues and progress reporting

## Design

Status: proposed; implementation has not started. API names below are illustrative.
Date: 2026-10-08.
Source baseline: Nupp `c33cac98c`.

### Decision

Let applications share bounded scheduling queues across task scopes and inspect
why their work is pending, running, or waiting. Add optional application progress
reports without changing task completion or cancellation semantics.

Keep scope ownership separate from scheduling policy. A request scope owns its
children and settles them before returning; a shared queue decides admission and
which eligible pending work starts next. A server can share a tenant-aware queue
across requests without joining their failure domains.

No actors, mailboxes, supervision system, automatic preemption, or VM replacement
are part of this plan. Queue customization and progress reporting can ship
independently.

### Existing behavior

These are source observations, not latency measurements:

- `nupp.tasks.open` owns coroutine and worker children, supports bounded fan-out
  and deadlines, and lends capacity when a child submits dependent work.
- Coroutine scheduling uses FIFO runnable queues and a bounded number of
  activations per host turn. One activation can still run indefinitely.
- Native worker submission chooses a lane by its unsettled task count. A lane
  executes one job at a time; equal counts do not imply equal remaining work.
- Native and browser worker transports already have bounds. Application-level
  admission must compose with those bounds rather than replace them.
- `checkpoint()` observes cancellation and deadlines. It does not currently
  accept progress fields. Audit the browser lane checkpoint exchange alongside
  the documented non-suspension contract before extending the API.
- Task names and lifecycle states exist. A public snapshot of task ancestry,
  current waits, queue times, cancellation times, and progress does not.

Commit `685c012ad`, already on main, retains secondary sibling failures and
captures native/browser worker tracebacks. Those changes are prerequisites
already complete, not work to repeat. Stripped bytecode cannot recover names or
line information removed during packaging.

Implementation entry points:

- [Task scopes](https://github.com/nupp-lang/nupp/blob/core-dev/src/nupp/tasks.nupp)
- [Suspension API](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/coroutine/host.nupp)
- [Core worker provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/coreworkers.nupp)
- [Browser worker provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/browser/workers.nupp)
- [Task tests](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/stdlib/coroutine/taskstest.lua)
- [Failure regression tests](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/stdlib/coroutine/taskfailuretest.lua)
- [Packaged worker scheduler test](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/tools/packaging/bundle/scheduler/bundleschedulertest.lua)

### Shared queues

A server creates a queue and assigns request scopes to it. Nested scopes inherit
queue membership and the scheduling key unless the application explicitly
selects another queue. Creating more nested scopes must not buy more scheduling
weight.

Illustrative scope attachment:

```nupp
with scope = tasks.open(queue = requests, key = request.tenantId) do
    scope:fork(input, jobs.process):await()
end
```

The queue outlives scopes borrowing it. Queue membership does not allow a task
handle to escape its scope, give the queue ownership of results, or make one
request's failure cancel unrelated requests. Specify and check that lifetime
relationship before freezing a public constructor.

#### Admission and dispatch

Define these separately:

1. Admission bounds pending and admitted work across participating scopes.
2. Dispatch selects eligible jobs when execution capacity is available.

A scope's existing `limit` remains a local bound. The shared queue adds an
aggregate bound, so many individually bounded requests cannot collectively
create an unbounded backlog. State explicitly whether each configured bound
counts queued submissions, admitted unsettled tasks, or executing worker jobs.
A parked admitted request still consumes its admission capacity; parking alone
must not admit an unlimited number of live requests.

Offer waiting admission and immediate rejection. Waiting must be cancellable
and deadline-aware; rejection must be distinguishable from failure inside an
accepted job. The application chooses how to translate rejection into a server
response. Bound queued worker bytes as well as job count, and avoid eagerly
copying inputs before admission. Account for retained input memory explicitly.

Cancellation removes queued work promptly and releases reservations and moved
resources exactly once. Keep capacity for completion replies; progress updates
must not compete away that capacity. Admission must settle safely if submission
fails partway through transferring ownership.

Extend slot lending through shared admission so a parent awaiting children does
not occupy the capacity those children require. Cover nested scopes, different
queues, and mixed `spawn`/`fork` trees before promising a deadlock-free API. Do
not replace this with an unbounded bypass for descendants.

#### Standard and custom policies

Start with FIFO and fairness between scheduling keys. With 100 pending jobs for
tenant A and one for tenant B, B gets a turn without waiting behind A's backlog.
Weights describe selection opportunities, not a guaranteed CPU-time share:
non-preemptive jobs can have very different durations.

Priority with aging and deadline ordering are later standard policies. Expired
jobs are removed by the runtime even if a policy would otherwise select them.
A deadline orders or cancels work; it is not a completion-time guarantee.

Keep an extension boundary for application policies, then publish it once the
standard policies exercise it. The proposed operations are enqueue, select, and
remove, with optional settlement feedback. Policies receive opaque job tokens
and typed, bounded scheduling metadata, not executable closures or mutable task
internals. Hooks do not suspend and run outside native queue locks. The runtime
validates eligibility and prevents duplicate execution. Define policy-error
handling so a throwing hook cannot strand owned work.

The first queue API controls admission and worker job selection. It does not
promise a replacement for host coroutine scheduling or fairness within a
running job.

#### Worker dispatch

A policy cannot reorder work already buried in another lane's FIFO queue. Keep
pending jobs under dispatcher control until a lane is ready, with at most a
measured, bounded prefetch window. Compare that approach with the existing lane
assignment before committing to its synchronization and transport costs.

Do not assume a Lua dispatcher that needs the parent to poll can keep every lane
fed while the parent computes. Measure dispatch wakeups and idle gaps. Choose
where dispatch lives from those results, preserving host integration and
browser portability. No new pool or native thread per request scope.

### Task inspection and progress

Expose copied snapshots rather than mutable runtime records. Task inspection
includes its stable identifier, name, parent scope, lifecycle state, current
wait when known, enqueue/start/settlement times, and cancellation-request time
and reason. Scope inspection lists active descendants and admission waits.
Unknown information remains absent; a running job is not proof that it is making
progress.

Use existing suspension operation names and task dependencies to record waits.
Do not invent stack locations or treat sampled state as a synchronized global
snapshot. Include capture time and observation freshness. Use monotonic clocks
and define timestamp ownership across workers; do not subtract unrelated clock
origins.

Completed task handles retain their final snapshot for their existing lifetime.
Long-lived scopes must not retain every completed child merely for inspection.
Make retention and instrumentation costs bounded, and keep ordinary tasks cheap
when detailed inspection is disabled.

#### Reporting surface

Keep application detail separate from lifecycle state:

```nupp
tasks.checkpoint(phase = "indexing", completed = i, total = count)
```

Plain `checkpoint()` keeps its current behavior and inexpensive cancellation
path. A reporting overload checks cancellation, then updates the latest report.
Provide `tasks.report(...)` for an update without an added cancellation check.
Reporting itself must not introduce a new suspension point, including inside a
`@nosuspend` region. Reconcile the existing browser checkpoint behavior before
claiming that guarantee for the combined overload.

A report contains a phase, completed units, an optional total, an optional unit
label, and freshness information. Define replacement semantics: supplying a new
phase resets previous counts unless the new report supplies them. Require finite
nonnegative counts and a total no smaller than completed work. An absent total
means unknown, not zero. Phase changes may reset progress; percentages need not
be globally monotonic.

Derive a percentage only when the total is positive. Reaching 100% does not
settle a task; return or failure does. Parent percentages require explicit
weights and comparable units. Do not average arbitrary child percentages.
Reporting outside a task is a no-op, matching the usefulness of libraries that
also run synchronously. Validate the final API against allocation and effect
contracts; optional named parameters should not require a fresh table per call.

#### Worker transport

Retain the latest report, not an event log. Coalesce native and browser worker
updates with bounded memory and a configurable observation cadence. Job IDs and
sequence numbers prevent stale reports from overwriting later state or a final
outcome. Retain the last accepted report through settlement; ignore later updates.

The worker never calls a parent UI callback. A blocked observer must not stall
computation, cancellation, or result delivery. Begin with task/scope snapshots;
subscriptions can be added later through the same snapshot model if a caller
needs them. Document that worker observations may lag until the parent polls.

### Delivery and acceptance

#### 1. Establish baselines and contracts

- [ ] Measure short jobs competing with long CPU jobs, uneven tenant backlogs,
      many request scopes, and cancellation while queued and running.
- [ ] Record throughput, queue-delay percentiles, runnable-task delay, worker
      utilization, cancellation latency, retained memory, and transport volume.
- [ ] Freeze queue accounting, lifetime rules, nesting/slot lending, overflow
      behavior, policy failures, and native/browser effect differences.
- [ ] Set acceptable performance regressions from measured baselines before
      implementing scheduler changes. Keep projections separate from results.

#### 2. Ship inspection and local reporting

- [ ] Add task/scope snapshots using existing names, wait descriptions, and
      lifecycle events; retain final state only through existing handles.
- [ ] Add report fields and checkpoint convenience without changing completion,
      failure, cancellation, or suspension semantics.
- [ ] Test unknown totals, phase transitions, zero totals, invalid counts,
      no-task calls, nested scopes, final snapshots, and retention bounds.
- [ ] Measure disabled inspection, plain checkpoints, frequent reports, and
      snapshot reads. Profile the native core if the hot path regresses.

#### 3. Ship worker reporting

- [ ] Implement bounded, coalesced transport in native and browser providers.
- [ ] Test delayed polling, stale updates, cancellation races, settlement races,
      worker failure, full transport queues, and observers that never read.
- [ ] Verify actual separate-state transport, not only a mocked callback path.

#### 4. Ship shared admission and fair dispatch

- [ ] Add shared FIFO and scheduling-key fairness with bounded admission.
- [ ] Prove tenant selection order with deterministic tests; measure latency and
      throughput separately under mixed-duration jobs.
- [ ] Test rejection/waiting, expired pending jobs, input ownership, canceled
      queue entries, nested dependencies, queue lifetimes, and transport bounds.
- [ ] Verify that one request failure leaves unrelated request scopes running.
- [ ] Compare lane utilization against the existing scheduler when the parent
      polls frequently, parks, and computes without polling.

#### 5. Publish policy extensions and finish

- [ ] Implement priority aging and deadline ordering through the extension
      boundary; publish a server example with a genuinely custom policy.
- [ ] Test invalid tokens, duplicate selection, throwing hooks, cancellation
      during policy operations, and bounded starvation behavior of built-ins.
- [ ] Document queue accounting and non-preemption, observation freshness,
      reporting effects, and costs with concrete examples.
- [ ] Follow repository worktree, formatting, focused validation, type-check,
      and fixpoint requirements. Preserve the landed failure-reporting tests.
- [ ] Record the final APIs, measurements, and landed commits here. Move the
      plan to `done/` only after every accepted item is implemented and verified.

Implement stages 2 and 3 independently of queue dispatch. Do not require users
who only need progress reporting to configure a queue.

## Tasks

- [ ] `task-queue-proposal-inputs` Prepare independent queue design inputs (**PARALLEL**)
  - [ ] `task-queue-baseline` Build measurements and set performance tolerances
    - [ ] `plan-16e66373a10c5236fa` Measure representative task queue workloads
      - Measure short jobs competing with long CPU jobs, uneven tenant backlogs, many request scopes, and cancellation while queued and running.
    - [ ] `plan-099d5559ec6562151e` Record throughput, queue-delay percentiles, runnable-task delay, worker
      - Record throughput, queue-delay percentiles, runnable-task delay, worker utilization, cancellation latency, retained memory, and transport volume.
    - [ ] `plan-42c3005cce7a7ca013` Set acceptable performance regressions from measured baselines before implementing scheduler changes
      - Set acceptable performance regressions from measured baselines before implementing scheduler changes. Keep projections separate from results.
  - [ ] `plan-704b9d3e167dae0ae6` Freeze queue accounting, lifetime rules, nesting/slot lending, overflow
    - Freeze queue accounting, lifetime rules, nesting/slot lending, overflow behavior, policy failures, and native/browser effect differences.
- [ ] `task-queue-delivery` Advance progress reporting and queue scheduling (**PARALLEL**)
  - [ ] `task-progress-delivery` Expose progress and test separate-state transport
    - [ ] `plan-9aa959e0789e2d621c` Expose inspectable task and scope state
      - Add task/scope snapshots using existing names, wait descriptions, and lifecycle events; retain final state only through existing handles.
    - [ ] `plan-0bc2e19cbb19cb570d` Add report fields and checkpoint convenience without changing completion, failure, cancellation, or suspension semantics
      - Add report fields and checkpoint convenience without changing completion, failure, cancellation, or suspension semantics.
    - [ ] `task-progress-checks` Verify local progress and provider transport (**PARALLEL**)
      - [ ] `plan-0f31ea835c166c0fcd` Exercise progress reporting edge cases
        - Test unknown totals, phase transitions, zero totals, invalid counts, no-task calls, nested scopes, final snapshots, and retention bounds.
      - [ ] `plan-6421fdf07d023c42bd` Measure disabled inspection, plain checkpoints, frequent reports, and snapshot reads
        - Measure disabled inspection, plain checkpoints, frequent reports, and snapshot reads. Profile the native core if the hot path regresses.
      - [ ] `task-progress-transport` Implement and verify coalesced worker transport
        - [ ] `plan-439a3388c7ebc2f432` Implement bounded, coalesced transport in native and browser providers.
          - Implement bounded, coalesced transport in native and browser providers.
        - [ ] `plan-77587556f7abd491d0` Test progress transport ordering and races
          - Test delayed polling, stale updates, cancellation races, settlement races, worker failure, full transport queues, and observers that never read.
        - [ ] `plan-846c5ce05cd141b432` Verify actual separate-state transport, not only a mocked callback path.
          - Verify actual separate-state transport, not only a mocked callback path.
  - [ ] `fair-queue-delivery` Implement fair admission and scheduling policy
    - [ ] `plan-40eb4d6342c1b28ec0` Add shared FIFO and scheduling-key fairness with bounded admission.
      - Add shared FIFO and scheduling-key fairness with bounded admission.
    - [ ] `fair-queue-fifo-checks` Verify independent FIFO and admission properties (**PARALLEL**)
      - [ ] `plan-115b530bdaae021298` Verify scheduling order and measure fairness
        - Prove tenant selection order with deterministic tests; measure latency and throughput separately under mixed-duration jobs.
      - [ ] `plan-7fa79d42441173530d` Test rejection/waiting, expired pending jobs, input ownership, canceled
        - Test rejection/waiting, expired pending jobs, input ownership, canceled queue entries, nested dependencies, queue lifetimes, and transport bounds.
      - [ ] `plan-8fca2df5705983f245` Verify that one request failure leaves unrelated request scopes running.
        - Verify that one request failure leaves unrelated request scopes running.
      - [ ] `plan-bcd59af8d39341f689` Compare lane utilization against the existing scheduler when the parent
        - Compare lane utilization against the existing scheduler when the parent polls frequently, parks, and computes without polling.
    - [ ] `plan-475e855a8214750ce7` Implement priority aging and deadline ordering through the extension
      - Implement priority aging and deadline ordering through the extension boundary; publish a server example with a genuinely custom policy.
    - [ ] `plan-ef85b0293304e6f87e` Test invalid tokens, duplicate selection, throwing hooks, cancellation
      - Test invalid tokens, duplicate selection, throwing hooks, cancellation during policy operations, and bounded starvation behavior of built-ins.
- [ ] `task-queue-publication` Document and validate the resulting task APIs (**PARALLEL**)
  - [ ] `plan-869774b64bf8833cac` Document queue accounting and non-preemption, observation freshness, reporting effects, and costs with concrete examples
    - Document queue accounting and non-preemption, observation freshness, reporting effects, and costs with concrete examples.
  - [ ] `plan-7593af7b9423937316` Follow repository worktree, formatting, focused validation, type-check, and fixpoint requirements
    - Follow repository worktree, formatting, focused validation, type-check, and fixpoint requirements. Preserve the landed failure-reporting tests.
- [ ] `plan-ffe3449e9db0fa68ca` Record the final APIs, measurements, and landed commits here
  - Record the final APIs, measurements, and landed commits here. Move the plan to `done/` only after every accepted item is implemented and verified.
