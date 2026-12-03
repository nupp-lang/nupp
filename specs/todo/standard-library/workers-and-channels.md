---
repo: nupp
category: Standard library
---

# Workers and channels

## Design

Use one worker foundation for pooled jobs and dedicated, long-lived programs,
with typed channels for communication during execution. The public
contract is on main and the worker foundation has landed on the core.

WC-M1 through WC-M5 landed on main at
`e8b2fe5cc9c6958cee4eda1e87fbd1b544dd36d4` on 2026-11-07. On
[`core-dev` at `e0b815c24`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2),
the core runs pooled and dedicated workers on isolated native instances
and supports typed channels and endpoint moves. Both `awaits-core` cases
passed separately on macOS ARM64. The worker-channel gates passed on
[Linux ARM64](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143761729855)
and [Windows x64](https://github.com/nupp-lang/nupp/actions/runs/46960473712/job/143756551314).
Coordinated worker and channel checkpoint state, channel stress acceptance,
and Tecs integration remain open. The plan started from main `b5646cb02`.

The public contract is documented in the
[workers and channels guide](https://github.com/nupp-lang/nupp/blob/main/docs/learn/runtime/concurrency/workers.md).
The [acceptance record](https://github.com/nupp-lang/nupp/blob/main/bench/workers/results/macos-arm64-workers-and-channels.md)
contains native and real-browser evidence, the before/after measurements, and
remaining transfer and memory costs. All 2,463 final shared-suite checks pass;
the pinned-bootstrap compiler fixpoint rebuilds byte-identically. The initial
broad run's 12 distinct failed cases pass after correction; four unavailable
Wasm/browser checks are recorded separately from the real Chromium channel
acceptance run.

The proposed calls have this shape (API sketch, not compilable examples):

```text
scope:work(arguments..., job)       -> Task<F>  # existing pooled work
scope:worker(arguments..., entry)   -> Task<F>  # dedicated execution
scope:channel<T>(messages, bytes)   -> Sender<T>, Receiver<T>
```

Both execution methods accept the same sendable functions and return the
same task contract. Channels are explicit arguments, independent of the
task's final result. A pair of channels supplies two-way communication.

### Starting point

At the plan's baseline, main ran sendable functions in isolated LuaJIT states on OS threads,
or in isolated browser workers. `coroutine.Scope.work` submits jobs to a
shared, bounded pool. A lane runs one job at a time and replies after its
entry function returns. A long loop can occupy a lane, but the public API has
no channel through which that loop can communicate while running.

The existing mechanisms are the starting point:

- `src/nupp/tasks.nupp` owns task scopes, admission, cancellation and the
  public `work` surface.
- `src/nupp/workers/contracts.nupp` checks sendable signatures and defines
  worker task contracts.
- `src/nupp/runtime/provider/workers.nupp` owns the native lane scheduler,
  private channels, value transfer and the task/reply protocol.
- `native/crates/host/src/worker_adapter.rs` and
  `native/crates/host/c/worker_shim.c` connect isolated states to native
  channels and threads; `native/crates/host/src/workers.rs` supplies bounded
  queues and thread machinery.
- `src/nupp/runtime/browser/workers.nupp` and
  `runtime/wasm/worker-pool.mjs` implement the browser job pool. Its existing
  page-mediated transport is not sufficient for independent audio delivery.

These are current source locations, not instructions to preserve each layer.
The runtime plan's older `scope:worker` description meant pooled work. Main
has since settled on `scope:work`; this plan keeps that name and proposes
`scope:worker` for dedicated execution.

### Worker model

A worker is an isolated execution state on an OS thread or a Web Worker. It
boots the application's verified code and runs an entry function. The entry
may return immediately or maintain state and run until asked to stop.

The pool runs a dispatcher as its entry function: receive a job, execute it,
publish the result, repeat. Dedicated execution runs the user's entry
directly. Both use the same bootstrap, transfer implementation, wait
integration, cancellation representation and cleanup machinery. Keep the
existing scalar and storage-transfer fast paths where measurements justify
them; unification must not serialize every scalar through a general codec.

Dedicated execution allocates a separate worker, subject to an explicit host
resource limit. It never enters the CPU pool's queue. Exceeding that limit
returns a specific admission error; it must not silently run on the caller
or wait behind pooled CPU jobs. Scope child limits still apply, and a
dedicated child occupies its slot for its full lifetime.

No second public worker-handle hierarchy is needed. Main keeps `Task<F>` and
its `await`, `status`, `isdone` and `cancel` methods. `coroutine.Worker`
already names a sendable callable constraint; do not repurpose it as a
thread handle. The core's eventual `thread<F>` representation follows
Decision 18 for both modes together.

Channels may also be passed to pooled jobs. This does not make blocking
pooled jobs safe from pool exhaustion: dependencies must not require a job
queued behind all blocked lanes. Persistent services use dedicated workers.
Initially retain the current prohibition on a worker creating more workers;
local cooperative tasks inside a dedicated worker are supported. Nested
worker creation is a separate admission-policy change.

### Channel contract

Channels carry typed messages with explicit bounds on queued message count
and retained payload bytes. Require positive, finite limits initially;
unbounded queues and zero-capacity rendezvous channels are outside this plan.
Oversized messages fail immediately rather than waiting for impossible room.

Use public `coroutine.Sender<T>` and `coroutine.Receiver<T>` endpoint types,
with affine cleanup. The first implementation supports one sender and one
receiver per channel. Each endpoint can move to another worker; it cannot
be copied. This covers duplex workers, pool lane transport and direct audio
connections without adding endpoint cloning or multi-consumer scheduling.
Fan-in and fan-out can be added separately when a concrete user requires
them. Public implementation modules stay internal.

The scope owns the channel resource and bounds its lifetime. Endpoint moves
preserve that lifetime: neither an endpoint nor a child borrowing access to
it may escape the owning scope. Runtime validation also enforces live
capabilities at dynamic boundaries. The compiler's existing transferable
owner rule must be extended deliberately for endpoints; they are not plain
records containing queue addresses.

Proposed operations and their required behavior:

| Operation | Behavior |
| --- | --- |
| `sender:send(value)` | Wait for capacity, then accept one complete message. Raise on closure or cancellation. |
| `sender:trysend(value)` | Return `sent`, or `full`/`closed` with the unsent value. Never wait. |
| `receiver:receive()` | Wait for a message or end of stream. Return a tagged `value` or `closed` result. |
| `receiver:tryreceive()` | Return tagged `value`, `empty` or `closed`. Never wait. |
| `endpoint:close()` | Consume that endpoint and perform its directional close. |

Tagged receive results allow `nil` to be an actual message. A send accepts
ownership of a movable payload at the call boundary. A successful send moves
it into the queue; a failed `trysend` returns it intact. If blocking `send`
raises, its payload is cleaned up exactly once during unwinding. A rejected
dynamic value produces a transfer diagnostic with its field path.

Messages are FIFO and delivered at most once within the running process.
Acceptance means queue ownership, not that the receiver processed a message.
There is no retry or persistence guarantee. Successful receives transfer the
payload to the receiving state. Published immutable storage can be shared;
mutable tables cross as copies, and supported affine storage crosses by move.
Borrowed spans, arbitrary pointers and Lua heap identity cannot cross.

Initially endpoints may move in worker start arguments, not inside channel
messages or task results. This bounds the first capability-transfer design
and avoids queued endpoint cycles. Worker-to-worker routes are established
by the scope that starts them. Directional handles carry generation-checked
identity; serialization cannot manufacture one from a number or address.

Closing the sender prevents further sends and lets the receiver drain
accepted messages before returning `closed`. Closing the receiver discards
queued messages, releases their storage, and wakes blocked senders with
closure. Worker failure drops its endpoints by the same rules. Native and
browser transports must settle races identically.

### Waiting and shutdown

Waiting on a channel suspends the current task through the existing wait
mechanism. It does not busy-spin or block unrelated cooperative tasks in that
state. A native state with nothing runnable may sleep in the host wait. A
browser wait must return control to its worker event loop so messages and
cancellation can arrive. Nonblocking operations retain their `nosuspend`
contract.

Cancellation wakes capacity waits and receive waits, including waits reached
inside a dedicated worker. Completion, cancellation and endpoint closure
must have one defined winner and release every payload and registration
exactly once. Task completion and failure use a separate control path, so a
full application channel cannot prevent settlement.

Keep main's structured lifetime semantics. Normal scope exit joins children;
it does not invent a stop command for a still-running service. The caller
must close its command sender or cancel the child before leaving a scope
that owns a persistent service. Failure, deadlines and explicit scope
cancellation request cancellation of children, then join them. Resource
teardown follows child settlement; channels remain usable while children
perform cleanup.

A graceful shutdown protocol closes commands, drains or closes the event
receiver, and awaits the worker before releasing devices and scope-owned
resources. Closing the event receiver prevents a blocked event producer
from deadlocking shutdown. Document the ordering in the first example.
An infinite CPU loop without checkpoints remains uninterruptible; do not
claim a safe forced-thread-kill facility. Bounded shutdown tests use
cooperative entries and cancellable waits.

### Native and browser implementations

Native main reuses the existing host primitives where possible, separating
raw channel operations and worker entry from task/reply framing. Worker
states need their own suspension and I/O readiness integration; merely
passing the parent state's scheduler or host objects across is invalid.
Bootstrap the same artifact and sendable descriptors in both execution modes.

Browser workers establish direct `MessagePort` connections at startup.
After setup, worker-to-worker traffic and device-bound sample traffic must
not require the page or the main Nupp state to relay each message. A
dedicated worker owns its event loop and services channel readiness locally.
Retain manifest verification and existing startup-failure behavior.

Browser message transport needs credits for both message count and bytes.
Account for accepted messages in transit as well as messages already queued;
`postMessage` alone is not a bounded queue. Bound serialization staging and
pending sends too. Return credits on consumption or discard, and reconcile
them on closure without waiting for the page. Ordinary copied messages have
the same public semantics on both targets. Do not promise native pointer
moves or zero-copy `SharedBytes` across isolated browser guests; preserve
explicit target capability checks for those payloads.

No `SharedArrayBuffer` or cross-origin isolation requirement is introduced
for general channels. A future shared-memory transport is an optimization
with its own measured benefit and deployment requirements.

### Tecs audio consumer

Tecs uses these general facilities behind its existing audio backend
abstraction. Gameplay calling code is shared between native and browser
targets. The mixer, synthesis, fades, voice state and audio scheduling live
in Nupp; native code supplies platform mechanisms and optional codec bindings.

```text
game thread --commands--> Nupp audio worker --PCM blocks--> device adapter
            <--events---                                  / AudioWorklet
```

The audio worker follows the device sample clock, keeps a bounded amount of
audio prepared, and continues producing when no commands arrive. Loading
and streaming decoders must not block the render loop on file I/O. The
device-facing path consumes preallocated sample buffers without waiting on
game state, allocating or taking a mixer mutex. A reusable block pool or
single-producer/single-consumer PCM ring belongs behind the device stream;
general serialized message channels are for commands and events, not a
mandatory PCM transport.

Browser setup can happen on the page and may require user activation, but
steady sample delivery connects the producer directly to the AudioWorklet.
The current `runtime/wasm/audio.mjs` page relay must change for this consumer.
Provide a common readiness/resume contract for browser startup. Port the
existing Rust mixer behavior to Nupp with offline sample-output comparisons;
adding a Nupp worker around the Rust mixer does not complete that migration.

Commands are bounded and ordered. Related changes can be submitted as one
batch. Status can be coalesced; completion events need an explicit policy
that never stalls sample production when the game stops draining events.
Playback scheduling, looping and fades continue through a game-frame stall;
new commands the stalled game has not sent cannot take effect yet.

Buffer depth is a latency budget to measure, not a fixed promised number.
Test deliberate stalls of both the main Nupp state and the browser page,
separately and together, for longer than the PCM buffer duration. Count
underruns while the producer remains live, under CPU pressure as well as an
idle main thread. Report device format, buffer depth, callback deadlines,
worker pause times and end-to-end command latency. Real device and browser
tests are required before claiming uninterrupted playback.

This is a separate Tecs integration after Nupp's worker/channel acceptance;
the generic library has no audio-specific worker class or command protocol.

### Main milestones

Each milestone lands independently with focused coverage. These changes are
not all library-only: endpoint transfer, native bootstrap and browser
transport need host and checker work. Verify the pinned stage zero can
compile new library declarations before using them in compiler sources.

- [x] **WC-M1: Contracts.** Add checked API examples and diagnostics for
  dedicated execution, scope lifetime, typed endpoints, ownership moves and
  failed sends. Finalize tagged result declarations against the current
  checker. Keep existing `work` behavior and names. Add the public surfaces
  to the builtin namespace and package discovery together.
- [x] **WC-M2: Shared foundation.** Extract worker bootstrap, transfer and
  channel mechanisms from job scheduling. Run existing pooled tests on the
  extracted implementation; preserve scalar, `SharedBytes` and array paths.
  Remove the replaced private implementations rather than keep two engines.
- [x] **WC-M3: Native services.** Add dedicated execution, endpoint transfer,
  readiness, bounded admission and cancellation-aware waits. Exercise real
  stamped applications, not only mocked providers. No new language syntax.
- [x] **WC-M4: Browser services.** Add dedicated guests, direct ports,
  bounded credits, worker-local waits and cleanup. Test actual browser
  packages, including a blocked page after connections are established.
- [x] **WC-M5: Acceptance and docs.** Publish one workers/channels guide,
  migrate pool plumbing to the common contract, and document lifetime,
  closure and target-specific payload restrictions. Record before/after
  pooled throughput, latency, startup cost and retained memory using the
  same workloads. Run formatter, applicable suites and compiler fixpoint
  for checker/compiler changes; validate native and browser packaging.

Do not present a public API as portable before WC-M4 passes. Each commit
must either implement its exposed behavior or keep incomplete entry points
internal. Development can stage the contracts as fixtures before exports.

### Core adoption

The new core implements the same public contract in Nupp under W3. The
main LuaJIT host may gain the mechanisms its implementation needs; this does
not authorize adding a second service runtime to the frozen Rust VM.

- [ ] **WC-C1: Merge the API.** Bring each main milestone into the native
  branch with main's API winning. Keep the frozen tool able to build the
  compiler using only necessary compatibility support. New worker behavior
  is tested on the core, not declared supported by an unexecuted VM stub.
  Follow the branch's current integration and validation rules.
- [ ] **WC-C2: Core workers.** Implement the common worker entry, dedicated
  execution, pooled dispatcher and per-heap event loop in Nupp. Keep OS
  thread creation and necessary host waits in the minimal bridge. Preserve
  worker isolation and owning-heap publication of compiled code.
- [ ] **WC-C3: Core channels.** Implement queues, identities, endpoint moves,
  roots, resource bounds and cancellation using core storage. Run the main
  contract suite with scheduling and allocation stress. Follow
  [byte-types.md](../runtime/nupp-native-runtime/byte-types.md#design): `io.SharedBytes` stays on main until long
  strings can share storage across workers; channels alone do not remove it.
- [ ] **WC-C4: Checkpoints and reload.** Include dedicated workers, endpoints,
  queued messages, pending waits, credits and cancellation state in
  coordinated snapshots. Recreate identities and routes rather than persist
  OS handles. Live device streams require the runtime's external-resource
  policy; an audio device is not silently checkpointable. Apply reload at
  each worker's safe points under the existing reload contract.

W3 cannot be called complete with only task/reply workers. Performance tuning
on the core follows the runtime plan's existing phase rules; main's pooled
regression measurements do not create a new core performance gate.

### Acceptance cases

Use common observable contracts with native and real-browser adapters:

1. Existing pooled jobs preserve result packs, failures, cancellation,
   bounded admission and supported storage transfers.
2. A dedicated entry exchanges many messages before returning its final
   typed result. Saturating the CPU pool cannot prevent its admission within
   the dedicated-worker limit or queue it behind pooled jobs.
3. Full/empty channels park without spinning; `try` operations never park.
   `nil` messages, oversize payloads and exact count/byte limits behave alike
   on both targets, including in-flight browser messages.
4. Cancel, close, failure and scope cleanup wake blocked operations and
   release unread or failed-transfer payloads exactly once. Stress every
   acceptance/closure race. Invalid, stale or forged endpoints are rejected.
5. Endpoint moves preserve direction and type; use after move and scope
   escape are refused. Unsupported borrows and pointer payloads remain
   refused. Failed `trysend` returns owned storage usable by its caller.
6. Browser worker-to-worker progress continues while the page is blocked.
   Test worker crashes, startup failure, page teardown and credit recovery.
7. Repeated service startup/shutdown returns thread, endpoint, queue,
   retained-storage and wait-registration counts to baseline. Core runs
   additionally collect at every allocation and randomize scheduling.
8. A synthetic periodic producer and consumer make progress while main is
   busy without unbounded buffering. This proves worker independence, not
   audio quality; Tecs's real-device tests supply the latter evidence.

### References

See [nupp-native-runtime.md](../runtime/nupp-native-runtime/nupp-native-runtime.md#design), Decision 18 and W3,
for core scheduling and adoption. See [byte-types.md](../runtime/nupp-native-runtime/byte-types.md#design) for
storage transfer and the eventual removal of `io.SharedBytes`.

The proposed worker model resembles
[LÖVE threads and channels](https://www.love2d.org/wiki/love.thread), with
Nupp's typed transfers and structured lifetimes. The audio consumer follows
the separate rendering and device-consumption paths described in
[Unreal's audio mixer](https://dev.epicgames.com/documentation/unreal-engine/audio-mixer-overview-in-unreal-engine)
and [FMOD's threading documentation](https://www.fmod.com/docs/2.04/api/studio-api-threads.html).

## Tasks

### Core concurrency

- [ ] `worker-core-channels` Core channels and endpoint ownership (**MANUAL**)
  - The native worker and channel foundation is shipped. Exercise queue bounds, moved identity, roots and endpoint teardown under allocation and scheduling stress.
  - Record checkpoint-based cancellation and the lifetime of endpoints dropped outside a scope, including expected close and refusal behavior.

### Core snapshots

- [ ] `worker-core-checkpoints` Worker state in checkpoints and reload (**MANUAL**)
  - The owner resolves the recorded deferred state before confirming the acceptance below.
  - Capture endpoints, queued messages, pending waits, credits and cancellation, reconstructing identities instead of OS handles.

## Completed work

These tasks were marked complete before the toolkit migration. Their IDs
and acceptance criteria are kept with the spec.

- [x] `plan-95b10caf1a7e109118` WC-M1: Contracts. Add checked API examples and diagnostics for
- [x] `plan-598828b1f8bcac36c1` WC-M2: Shared foundation. Extract worker bootstrap, transfer and
- [x] `plan-4f02d9f2dad8e3754c` WC-M3: Native services. Add dedicated execution, endpoint transfer,
- [x] `plan-19428de2de4f2bf6d6` WC-M4: Browser services. Add dedicated guests, direct ports,
- [x] `plan-7c329a0f9c8a47746e` WC-M5: Acceptance and docs. Publish one workers/channels guide,
- [x] `worker-core-contract` Core worker API contract adoption (**MANUAL**)
  - The owner resolves the recorded deferred state before confirming the acceptance below.
  - Main APIs and thread<F> declarations are merged; core execution and frozen-tool compatibility remain scoped to explicit supported behavior.

- [x] `worker-core-entry` Common core worker execution (**MANUAL**)
  - The owner resolves the recorded deferred state before confirming the acceptance below.
  - Implement the worker entry, dedicated execution, pooled dispatcher and per-heap event loop in Nupp; preserve isolated heaps and owning-heap code publication.
