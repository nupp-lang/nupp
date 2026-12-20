---
category: Standard library
projected: true
---

# Task queues and progress reporting

## Design

The proposed API adds `coroutine.queue` and `coroutine.report`, plus the
queue's `keyed` method, a `queue` argument for `coroutine.scope` and report
fields for `coroutine.checkpoint`.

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

- `coroutine.scope` owns coroutine and worker children, supports bounded fan-out
  and deadlines, and lends capacity when a child submits dependent work.
- Coroutine scheduling uses FIFO runnable queues and a bounded number of
  activations per host turn. One activation can still run indefinitely.
- Native worker submission chooses a lane by its unsettled task count. A lane
  executes one job at a time; equal counts do not imply equal remaining work.
- Native and browser worker transports already have bounds. Application-level
  admission must compose with those bounds rather than replace them.
- `coroutine.checkpoint()` observes cancellation and deadlines. It does not currently
  accept progress fields. Audit the browser lane checkpoint exchange alongside
  the documented non-suspension contract before extending the API.
- Task names and lifecycle states exist. A public snapshot of task ancestry,
  current waits, queue times, cancellation times, and progress does not.

Task scopes already retain secondary sibling failures and capture native and
browser worker tracebacks; keep their failure-reporting tests passing.
Stripped bytecode cannot recover names or line information removed during
packaging.

Implementation entry points:

- [Task scopes](https://github.com/nupp-lang/nupp/blob/core-dev/src/nupp/tasks.nupp)
- [Suspension API](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/coroutine/host.nupp)
- [Core worker provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/provider/coreworkers.nupp)
- [Browser worker provider](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/src/nupp/runtime/browser/workers.nupp)
- [Task tests](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/stdlib/coroutine/taskstest.lua)
- [Failure regression tests](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/stdlib/coroutine/taskfailuretest.lua)
- [Packaged worker scheduler test](https://github.com/nupp-lang/nupp/blob/b0b437c80307f3096088327b9a77b3abe4f27331/tests/tools/packaging/bundle/scheduler/bundleschedulertest.lua)

### Shared queues

A server creates a queue and assigns request scopes to it through a keyed
handle. `requests:keyed(id)` returns a handle to the same queue with the
scheduling key `id`, and a scope takes it as its one `queue` argument:

```nupp
local requests = coroutine.queue(limit = 256)

with scope = coroutine.scope(queue = requests:keyed(request.tenantId)) do
    scope:work(input, jobs.process):await()
end
```

A handle is a cheap view of its queue. It adds no capacity, admission bound or
scheduling weight. Passing the bare queue uses one default key. Nested scopes
inherit the handle unless the application explicitly passes another queue or
handle. All handles for one key share one fairness turn, so creating more
handles or more nested scopes must not buy more scheduling weight.

The queue outlives scopes borrowing it. Queue membership does not allow a task
handle to escape its scope, give the queue ownership of results, or make one
request's failure cancel unrelated requests. The queue contract task writes
that lifetime relationship into this section before the constructor ships.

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
queues, and mixed `spawn`/`work` trees before promising a deadlock-free API. Do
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
standard policies exercise it. The operations are enqueue, select, and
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
coroutine.checkpoint(phase = "indexing", completed = i, total = count)
```

Plain `coroutine.checkpoint()` keeps its inexpensive cancellation path.
A reporting overload checks cancellation, then updates the latest report.
Provide `coroutine.report(...)` for an update without an added cancellation check.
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

### Delivery

Progress reporting and worker reporting ship independently of queue
dispatch. Users who only need progress reporting do not configure a queue.
The scheduler changes are judged against tolerances set from measured
baselines; projections stay separate from results.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_task_progress_delivery["task-progress-delivery Expose progress and test separate-state transport"]
    task_progress_inspection["task-progress-inspection Expose inspectable task and scope state"]
    task_progress_report_fields["task-progress-report-fields Add report fields and checkpoint convenience without changing completion, failure, cancellation, or suspension semantics"]
    task_progress_edge_cases["task-progress-edge-cases Exercise progress reporting edge cases"]
    task_progress_overhead["task-progress-overhead Measure disabled inspection, plain checkpoints, frequent reports, and snapshot reads"]
    task_progress_coalesced_transport["task-progress-coalesced-transport Implement bounded, coalesced transport in the native provider."]
    task_progress_transport_ordering["task-progress-transport-ordering Test progress transport ordering and races"]
    task_progress_separate_state["task-progress-separate-state Verify actual separate-state transport, not only a mocked callback path."]
  end
  subgraph phase_fair_queue_design["fair-queue-design Gather the queue proposal inputs and build the FIFO queue"]
    task_queue_workloads["task-queue-workloads Measure representative task queue workloads"]
    task_queue_metrics["task-queue-metrics Record throughput, queue-delay percentiles, runnable-task delay, worker utilization, cancellation latency, retained memory and transport volume"]
    task_queue_tolerances["task-queue-tolerances Set acceptable performance regressions from measured baselines before implementing scheduler changes"]
    task_queue_contract["task-queue-contract Write the queue contract into the Design section"]
    fair_queue_fifo_keys["fair-queue-fifo-keys Add the shared queue with FIFO and scheduling-key fairness"]
    fair_queue_bounded_admission["fair-queue-bounded-admission Bound queued jobs and bytes with waiting and rejecting admission"]
    fair_queue_dispatch["fair-queue-dispatch Keep pending jobs under dispatcher control"]
  end
  subgraph phase_fair_queue_finish["fair-queue-finish Check the fair queue, add policies and document it"]
    fair_queue_order["fair-queue-order Verify scheduling order and measure fairness"]
    fair_queue_admission["fair-queue-admission Test rejection/waiting, expired pending jobs, input ownership, canceled queue entries and queue lifetimes"]
    fair_queue_failure_isolation["fair-queue-failure-isolation Verify that one request failure leaves unrelated request scopes running."]
    fair_queue_lane_utilization["fair-queue-lane-utilization Compare lane utilization against the existing scheduler"]
    fair_queue_aging_deadlines["fair-queue-aging-deadlines Implement priority aging and deadline ordering through the extension boundary"]
    fair_queue_policy_errors["fair-queue-policy-errors Test invalid tokens, duplicate selection, throwing hooks and cancellation during policy operations"]
    task_queue_docs["task-queue-docs Document queue accounting and non-preemption, observation freshness, reporting effects, and costs with concrete examples"]
  end
  subgraph phase_task_progress_browser["task-progress-browser Carry progress reports in the browser"]
    task_progress_browser_start["task-progress-browser-start Confirm a browser runtime has landed"]
    task_progress_browser_transport["task-progress-browser-transport Carry progress reports through the browser provider"]
  end
  task_progress_inspection --> task_progress_report_fields
  task_progress_report_fields --> task_progress_edge_cases
  task_progress_report_fields --> task_progress_overhead
  task_progress_report_fields --> task_progress_coalesced_transport
  task_progress_coalesced_transport --> task_progress_transport_ordering
  task_progress_coalesced_transport --> task_progress_separate_state
  task_progress_edge_cases --> task_queue_workloads
  task_progress_overhead --> task_queue_workloads
  task_progress_transport_ordering --> task_queue_workloads
  task_progress_separate_state --> task_queue_workloads
  task_queue_workloads --> task_queue_metrics
  task_queue_metrics --> task_queue_tolerances
  task_queue_tolerances --> task_queue_contract
  task_queue_contract --> fair_queue_fifo_keys
  fair_queue_fifo_keys --> fair_queue_bounded_admission
  fair_queue_bounded_admission --> fair_queue_dispatch
  fair_queue_dispatch --> fair_queue_order
  fair_queue_dispatch --> fair_queue_admission
  fair_queue_dispatch --> fair_queue_failure_isolation
  fair_queue_dispatch --> fair_queue_lane_utilization
  fair_queue_dispatch --> fair_queue_aging_deadlines
  fair_queue_aging_deadlines --> fair_queue_policy_errors
  fair_queue_order --> task_queue_docs
  fair_queue_admission --> task_queue_docs
  fair_queue_failure_isolation --> task_queue_docs
  fair_queue_lane_utilization --> task_queue_docs
  fair_queue_policy_errors --> task_queue_docs
  task_queue_docs --> task_progress_browser_start
  task_progress_browser_start --> task_progress_browser_transport
```
<!-- /task-graph -->

## Tasks

Progress reporting ships first. The queue track runs after it, because both
change `src/nupp/tasks.nupp` and the worker lanes in
`src/nupp/runtime/provider/coreworkers.nupp`. The queue track and the docs
make a chain, because each needs the one before: the tolerances come from
the measurements, the shared queue is judged against them, the custom
policies run through its extension boundary, and the docs describe the
finished queue.

- [x] `task-progress-delivery` Expose progress and test separate-state transport (**PHASE**)
  - [x] `task-progress-inspection` Expose inspectable task and scope state
    - Door: one-way: adds public task and scope snapshot fields that applications showing progress read.
    - Task and scope snapshots report the fields in "Task inspection and progress" from existing names, wait descriptions and lifecycle events, and a completed task's final snapshot is kept only through its existing handle.
  - [x] `task-progress-report-fields` Add report fields and checkpoint convenience without changing completion, failure, cancellation, or suspension semantics
    - Door: one-way: adds `coroutine.report` and report fields on `coroutine.checkpoint`, which libraries that report progress call.
    - `coroutine.checkpoint` accepts report fields and `coroutine.report` updates the latest report. Existing completion, failure, cancellation and suspension tests pass unchanged, and reporting adds no suspension point inside `@nosuspend`.
  - [x] `task-progress-checks` Verify local progress and provider transport (**PARALLEL**)
    - [x] `task-progress-edge-cases` Exercise progress reporting edge cases
      - Tests cover unknown totals, phase transitions, zero totals, invalid counts, no-task calls, nested scopes, final snapshots and retention bounds.
    - [x] `task-progress-overhead` Measure disabled inspection, plain checkpoints, frequent reports, and snapshot reads
      - A benchmark reports disabled inspection, plain checkpoints, frequent reports and snapshot reads on the native core, with a profile of any hot path that regresses.
    - [x] `task-progress-transport` Implement and verify coalesced worker transport
      - [x] `task-progress-coalesced-transport` Implement bounded, coalesced transport in the native provider.
        - Door: one-way: adds the public observation-cadence option, which applications that poll progress set to trade freshness for transport volume.
        - The native provider carries the latest report with bounded memory, a configurable cadence and sequence numbers that stop stale reports from overwriting later state.
      - [x] `task-progress-transport-checks` Test worker report transport (**PARALLEL**)
        - [x] `task-progress-transport-ordering` Test progress transport ordering and races
          - Tests cover delayed polling, stale updates, cancellation races, settlement races, worker failure, full transport queues and observers that never read.
        - [x] `task-progress-separate-state` Verify actual separate-state transport, not only a mocked callback path.
          - A test sends reports from a real separate worker state on the native provider, with no mocked callback path.
- [ ] `fair-queue-design` Gather the queue proposal inputs and build the FIFO queue (**PHASE**)
  - [ ] `task-queue-proposal-inputs` Prepare queue design inputs
    - [ ] `task-queue-baseline` Build measurements and set performance tolerances
      - [x] `task-queue-workloads` Measure representative task queue workloads
        - A benchmark runs short jobs competing with long CPU jobs, uneven tenant backlogs, many request scopes, and cancellation while queued and running.
        - The benchmark reports dispatch wakeups and lane idle gaps under the existing lane assignment when the parent polls, parks and computes without polling.
      - [x] `task-queue-metrics` Record throughput, queue-delay percentiles, runnable-task delay, worker utilization, cancellation latency, retained memory and transport volume
        - The benchmark reports throughput, queue-delay percentiles, runnable-task delay, worker utilization, cancellation latency, retained memory and transport volume for each workload.
      - [ ] `task-queue-tolerances` Set acceptable performance regressions from measured baselines before implementing scheduler changes
        - The Design section's Delivery part states the allowed regression for each reported metric, derived from the measured baseline.
        - The Worker dispatch part of the Shared queues section states where worker dispatch lives and its bounded prefetch window, citing the dispatch wakeup and lane idle gap measurements.
    - [ ] `task-queue-contract` Write the queue contract into the Design section
      - The Shared queues section states queue accounting, lifetime rules, nesting and slot lending, overflow behavior, policy failures and native/browser effect differences, with the `coroutine.queue` parameters.
  - [ ] `fair-queue-fifo` Add shared FIFO and scheduling-key fairness with bounded admission.
    - [ ] `fair-queue-fifo-keys` Add the shared queue with FIFO and scheduling-key fairness
      - Door: one-way: adds `coroutine.queue`, the queue's `keyed` method and the `queue` argument of `coroutine.scope`, which the server example in "Shared queues" uses.
      - `coroutine.queue` provides FIFO with fairness between scheduling keys: with 100 pending jobs for one key and one for another, the second key's job starts before the first key's backlog drains.
    - [ ] `fair-queue-bounded-admission` Bound queued jobs and bytes with waiting and rejecting admission
      - Door: one-way: adds the waiting and rejecting admission modes and the rejection result that servers turn into a response.
      - Waiting and rejecting admission bound queued jobs and bytes across scopes, waiting is cancellable and deadline-aware, and cancellation releases each reservation once.
    - [ ] `fair-queue-dispatch` Keep pending jobs under dispatcher control
      - Pending jobs stay under dispatcher control until a lane is ready, with the prefetch window the Shared queues section states.
- [ ] `fair-queue-finish` Check the fair queue, add policies and document it (**PHASE**)
  - [ ] `fair-queue-followups` Check the shared queue and add policies (**PARALLEL**)
    - [ ] `fair-queue-fifo-checks` Verify independent FIFO and admission properties (**PARALLEL**)
      - [ ] `fair-queue-order` Verify scheduling order and measure fairness
        - Deterministic tests prove tenant selection order, and the benchmark reports latency and throughput separately under mixed-duration jobs.
      - [ ] `fair-queue-admission` Test rejection/waiting, expired pending jobs, input ownership, canceled queue entries and queue lifetimes
        - Tests cover rejection and waiting, expired pending jobs, input ownership, canceled queue entries, nested dependencies, queue lifetimes and transport bounds.
      - [ ] `fair-queue-failure-isolation` Verify that one request failure leaves unrelated request scopes running.
        - A test fails one request scope on a shared queue and shows the other request scopes keep running and complete.
      - [ ] `fair-queue-lane-utilization` Compare lane utilization against the existing scheduler
        - The benchmark compares lane utilization with the existing scheduler when the parent polls frequently, parks, and computes without polling.
    - [ ] `fair-queue-policies` Add standard and custom policies
      - [ ] `fair-queue-aging-deadlines` Implement priority aging and deadline ordering through the extension boundary
        - Door: one-way: publishes the policy extension boundary (enqueue, select, remove) and the standard policy names. It is public, not internal, because the server example's custom policy runs through it, and the standard policies here exercise it first, as "Standard and custom policies" says.
        - Priority aging and deadline ordering run through the policy extension boundary, and a server example uses a custom policy.
      - [ ] `fair-queue-policy-errors` Test invalid tokens, duplicate selection, throwing hooks and cancellation during policy operations
        - Tests cover invalid tokens, duplicate selection, throwing hooks, cancellation during policy operations and bounded starvation of the built-in policies.
  - [ ] `task-queue-docs` Document queue accounting and non-preemption, observation freshness, reporting effects, and costs with concrete examples
    - The task docs describe queue accounting and non-preemption, observation freshness, reporting effects and measured costs with runnable examples.
- [ ] `task-progress-browser` Carry progress reports in the browser (**PHASE**)
  - [ ] `task-progress-browser-start` Confirm a browser runtime has landed (**MANUAL**)
    - `core-dev` builds a browser program that runs the native core, and a person confirms on the phase PR that the browser work may start.
  - [ ] `task-progress-browser-transport` Carry progress reports through the browser provider
    - The browser provider carries the latest report with the native provider's memory bound, cadence option and sequence numbers.
    - A test sends reports from a real separate worker state on the browser provider, with no mocked callback path.
