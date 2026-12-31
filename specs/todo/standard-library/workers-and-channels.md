---
category: Standard library
projected: true
---

# Workers and channels

The core's worker channels hold up under allocation and scheduling stress,
and coordinated checkpoints capture worker and channel state.

## Design

One worker foundation runs pooled jobs and dedicated, long-lived programs,
with typed channels for communication during execution. The public contract
is on main, and the core runs pooled and dedicated workers on isolated native
instances with typed channels and endpoint moves. The
[workers and channels guide](https://github.com/nupp-lang/nupp/blob/main/docs/learn/runtime/concurrency/workers.md)
documents it, and the
[acceptance record](https://github.com/nupp-lang/nupp/blob/main/bench/workers/results/macos-arm64-workers-and-channels.md)
holds the native and real-browser measurements.

The calls have this shape:

```text
scope:work(arguments..., job)       -> Task<F>  # pooled work
scope:worker(arguments..., entry)   -> Task<F>  # dedicated execution
scope:channel<T>(messages, bytes)   -> Sender<T>, Receiver<T>
```

Both execution methods accept the same sendable functions and return the
same task contract. Channels are explicit arguments, independent of the
task's final result. A pair of channels supplies two-way communication.

### Implementation

- `src/nupp/tasks.nupp` owns task scopes, admission, cancellation and the
  public `work` surface.
- `src/nupp/workers/contracts.nupp` checks sendable signatures and defines
  worker task contracts.
- `src/nupp/runtime/provider/workers.nupp` owns the native lane scheduler,
  private channels, value transfer and the task/reply protocol.
- `native/corebridge/worker.c` connects isolated core instances to OS threads
  and the host waits they need.
- `src/nupp/runtime/browser/workers.nupp` implements the browser workers. Its
  JavaScript host, the worker pool under `runtime/wasm`, is removed.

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

`coroutine.Task<F>` exposes `await`, `status`, `isdone` and `cancel`.
`coroutine.Worker` names the sendable callable accepted by the scope.
The core's eventual `thread<F>` makes a coroutine and a task one object in both modes.

Channels may also be passed to pooled jobs. This does not make blocking
pooled jobs safe from pool exhaustion: dependencies must not require a job
queued behind all blocked lanes. Persistent services use dedicated workers.
Keep the prohibition on a worker creating more workers;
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

Operations and their required behavior:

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

### Core

The core implements the same public contract in Nupp, with OS thread creation
and the host waits it needs in the minimal bridge. Worker isolation and
owning-heap publication of compiled code hold on the core. Retain
`bytes.SharedBytes` until long strings can share storage across workers.
See the [byte types plan](../../design/runtime/nupp-native-runtime/byte-types.md#design).

Coordinated snapshots include dedicated workers, endpoints, queued messages,
pending waits, browser transport credits and cancellation state. A restore
recreates identities and routes rather than persisting OS handles. Live
device streams follow the runtime's external-resource policy; an audio
device is not silently checkpointable. Reload applies at each worker's safe
points under the existing reload contract.

A Tecs audio worker built on these channels is a Tecs change, outside this
spec. The generic library has no audio-specific worker class or command
protocol.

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

See [nupp-native-runtime.md](../runtime/nupp-native-runtime/nupp-native-runtime.md#design)
for core scheduling and adoption. See [byte-types.md](../../design/runtime/nupp-native-runtime/byte-types.md#design) for
storage transfer and the eventual removal of `bytes.SharedBytes`.

The worker model resembles
[LÖVE threads and channels](https://www.love2d.org/wiki/love.thread), with
Nupp's typed transfers and structured lifetimes.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_worker_core_channels["worker-core-channels Core channels and endpoint ownership"]
    worker_core_channels["worker-core-channels Core channels and endpoint ownership"]
  end
  subgraph phase_worker_core_channel_capture["worker-core-channel-capture Channel state in checkpoints"]
    worker_core_channel_capture["worker-core-channel-capture Channel state in checkpoints"]
  end
  subgraph phase_worker_core_checkpoints["worker-core-checkpoints Worker state in checkpoints"]
    worker_core_checkpoints["worker-core-checkpoints Worker state in checkpoints"]
  end
  subgraph phase_worker_core_reload_devices["worker-core-reload-devices Device streams and reload in worker checkpoints"]
    worker_core_reload_devices["worker-core-reload-devices Device streams and reload in worker checkpoints"]
  end
  spec_device_track[["spec device-track"]]
  worker_core_channels --> worker_core_channel_capture
  worker_core_channel_capture --> worker_core_checkpoints
  worker_core_checkpoints --> worker_core_reload_devices
  spec_device_track --> worker_core_reload_devices
```
<!-- /task-graph -->

## Tasks

- [x] `worker-core-channels` Core channels and endpoint ownership (**PHASE**)
  - A stress test runs the worker channel contract suite on the core with a collection at every allocation and randomized scheduling, covering queue bounds, moved identity, roots and endpoint teardown.
  - Tests show cancellation at checkpoints and endpoints dropped outside their scope, with the expected close and refusal behavior.
- [x] `worker-core-channel-capture` Channel state in checkpoints (**PHASE**)
  - A checkpoint taken while a channel has queued messages restores with the same observable channel state: the same messages in order, the same message and byte bounds and the same closed ends.
  - A restored endpoint is rebuilt with a new channel identity instead of the old one, and its scope still owns and closes the restored channel.
- [x] `worker-core-checkpoints` Worker state in checkpoints (**PHASE**)
  - A coordinated snapshot taken while a dedicated worker has queued messages, a pending wait and a cancellation request restores with the same observable channel and task state.
  - The restore rebuilds the worker's identity and the routes to it instead of its OS handles.
- [ ] `worker-core-reload-devices` Device streams and reload in worker checkpoints (**PHASE**)
  - Depends on spec: `device-track`
  - A snapshot that holds a live device stream is refused under the runtime's external-resource policy.
  - Reload applies at each worker's safe points.
