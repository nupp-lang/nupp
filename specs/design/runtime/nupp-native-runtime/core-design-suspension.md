---
repo: nupp
category: Runtime
---

# Core suspension

For the target [native calling convention](../../../todo/compiler/native-code.md#suspension),
suspension records logical continuations. The [save format](../portable-snapshots.md)
excludes native addresses, stack layouts and interpreter slots.
The material below records the current runtime and its earlier design.

## Design

The native runtime and worker gates passed. This note specifies the logical continuation contract. Use coroutine.suspend and coroutine.host for the public surface, and the worker plan for coordinated restore.

Choice, October 28: a suspension records a logical continuation in its task's
arena frame; it never captures a native stack or relies on a compiled return
address. One frame/entry protocol serves interpreted and future compiled
execution. A task owns its frames and data stacks while parked, so references
into scoped storage survive until their scopes actually finish.

Before parking, Nupp publishes the resumable PC, active cleanup records, live
windows/root description, result destination and pending-operation identity.
The scheduler roots the parked task and its pending buffers. Resumption checks
the continuation's code/body identity and reinstalls context/frame/dispatch
state. Heap or frame storage is not reset until cleanup and pending borrows
have discharged every reference. An error unwinds logical cleanup records in
order and preserves protected-call/result-pack semantics.

A coroutine and a scheduled task are one Lua thread object. Yield transfers to
a resumer; I/O or sleep parks through resumers to the scheduler. Closing a
parked task requests cancellation and waits for its cleanups. A running task
observes cancellation at a checkpoint. Finite work/memory/deadline budgets are
checked at calls, back edges and park boundaries; an unlimited budget does not
require meaningless decrement traffic. Workers remain isolated heaps, not
threads sharing a green-thread heap.

The Nupp reactor owns pending I/O, timers, waiters and completion ordering.
The bridge supplies page/thread/platform primitives, not a second scheduler.
Per-target implementations are chosen at build time. io/os/coroutine are the
public surfaces; new runtime services are written directly
for that model as the test ladder needs them.

Snapshots serialize logical identities, code offsets, roots, arena contents and
resource recipes, never native pointers, thread IDs or JIT addresses. Restore
validates resources before publication. Files reopen at their saved offsets;
network resources are not restored and report precise errors. Timers use the
restored scheduler time. Event recording supports replay without repeating
external writes; requested operations must match the recorded event stream.

Rejected alternatives: native-stack copying ties suspension to machine ABI and
blocks relocation. Separate coroutine/task representations duplicate cleanup
and ownership rules. Rust/Tokio scheduling under an opaque handle keeps core
policy outside Nupp. A generic provider lookup per operation conflicts with
static target selection and adds an unnecessary dispatch boundary.

Performance reasoning: parking preserves arenas instead of copying frames,
logical state makes roots exact, and one continuation format avoids cross-tier
conversion. This note reserves the design; the first program runner has no
park/call/scheduler capability. Before enabling suspension, test nested
resumers, cancellation at every park, randomized schedules, cleanup order,
callback reentry, owner release while parked, snapshot/restore, and failure atomicity.
Smoke benchmarks report loop mistakes but never block correctness progress.

Source of requirements: runtime contracts 6, allocation elimination A6, and snapshot/rewind resource policy.

## Implementation

This document provides design context. The owning spec tracks its implementation work.
