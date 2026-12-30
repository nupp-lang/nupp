---
repo: nupp
category: Runtime
---

# Nupp snapshots, runtime replacement, rewind, and Tecs migration

The [portable snapshot contract](../portable-snapshots.md) governs new
saves, deltas and resumes. Native pages and frame layouts can accelerate
local rewind. They cannot define a durable save.
The material below records the current runtime and its earlier design.

## Requirements

Requirements for snapshots, replacement, history, replay and the Tecs migration
in the native core. The [design](#design) gives the current state, the
decisions and the reasons. The [native runtime plan](../../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#design)
owns the implementation language, compatibility rules and order of work; its
[tasks](../../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#tasks) hold the open work. Rewritten 2026-11-12 to match today's code
and decisions; the earlier text targeted the frozen Rust VM and is in Git
history.

1. **Whole-game capture.** Capture globals, closures, suspended tasks and
   coroutines, scheduler state, clock and timers, workers and channels at a
   [capture point](#capture-points), and restore them in the same process or a
   fresh one. Module initializers do not run again.
2. **Transactional replacement.** Prepare a candidate, validate it and its
   resources, then publish it atomically. A failure at any phase leaves the old
   game running and releases the candidate. Stale handles and late completions
   from a retired generation never reach the new game.
3. **Policies and resources.** Durable names, versions, transient fields,
   sections, hooks and reports. Files reopen by path and offset; network
   resources fail precisely; timers re-arm; child processes fail or respawn by
   policy; unsupported foreign state fails with a report.
4. **Versioned saves.** One current format; other versions are rejected. Exact
   checkpoints and explicit upgrades; an upgradeable save refuses unnamed
   suspended tasks at save time.
5. **History and rewind.** Stable object identities across collection and
   address reuse, keyframes plus deltas equal to full captures, a byte budget,
   branching rewind, and holes that stop replay but not rewind.
6. **Replay.** Record every completion at the event loop; replay never repeats
   an external write and stops at the first divergence. Workers are recorded
   services. Stepping back runs in the interpreter.
7. **Tecs.** Tecs sequences become ordinary Nupp tasks; Tecs world snapshots,
   handlers and physics state map onto snapshot policies; Tecs's own codec and
   sequence format are deleted after their replacements pass.
8. **Performance gates, after the flip.** Under 2 ms p99 and 5 ms maximum
   capture pause at 60 Hz on the 10,000-entity fixture, keyframes included;
   under 10% recording overhead, interpreted and compiled; retained memory reported against the
   budget. These never block correctness work.

The native runtime spec tracks the implementation. Task status, evidence and notes stay in the Avoozl workspace
database, which remains the status authority.

## Design

For target owner reconstruction and drop semantics see
[snapshots and rewind](../../planning/rewrite-core/placement-and-collector.md#snapshots-and-rewind).
References to collector internals describe the previous implementation.
History has its own write marks and retirement log. Saved identities,
aliasing and rewind must work with no collector linked.

Rewritten 2026-11-12 against the code and plans as they are today:

- Nupp `main` at `465fce8f2` (2026-11-11), the current product.
- Nupp `core-dev` at `0b8748fef` (2026-11-10), the native runtime integration
  branch. It holds both the new Nupp core and the frozen Rust VM.
- Tecs branch `nupp-migration` at `334f2f71` (2026-09-06), the Nupp port of
  Tecs. Correction, 2026-11-13: Tecs `origin/main` (`ef7e17d8`, 2026-11-09)
  already contains `nupp-migration` plus 68 later commits, and has 261 `.nupp`
  files and no `.tl` files. The Teal/LuaJIT engine is the local `main` at
  `90e2177d` (2026-07-16), which is behind `origin/main`.
- The [native runtime plan](../../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#design) (direction of
  2026-10-28),
  the [runtime contracts](nupp-runtime-contracts.md#design), the `core-design-*`
  notes and [workers and channels](../../../todo/standard-library/workers-and-channels.md#design).

This plan supplies the behavior of snapshots, replacement, history, replay and
the Tecs migration. The native runtime plan owns the implementation language,
the compatibility rules and the order of work; where they differ, it wins.
Claims marked **Inferred** were not confirmed in code or in a recorded
decision.

### Current state

#### In the native core

The native core on
[`core-dev` at `e0b815c24`](https://github.com/nupp-lang/nupp/commit/e0b815c24bc79777a6c373be17a758d300dd89b2)
saves and restores snapshots under the generated C runtime. All 17 packaged
bundle delivery tests passed on macOS ARM64. The coverage includes closures,
distinct same-named records, suspended coroutines, isolated durable hooks,
file identity and buffered state, clocks and pending timers, supervised
replacement and fork, and refusal to capture an open socket. See the
[native runtime receipt](../../../done/runtime/native-core-landing.md#native-runtime-landing).

The same 17 packaging and snapshot cases passed on the current
[Linux ARM64 matrix](https://github.com/nupp-lang/nupp/actions/runs/47197511688/job/144585014005).
Coordinated worker and channel state, bounded history, rewind and the full
Tecs integration remain open. The earlier Rust and Tecs controls below
are dated implementation and comparison evidence.

#### Comparison and Tecs integration

The former Rust VM supported whole-runtime graph saves and coordinated
worker state. Its timing data supplies a historical comparison.
Measure the native core separately. Tecs already has world save/load,
component hooks and explicit Rapier resource handling. Verify
replacement and rewind on the actual Tecs workload before claiming
the full application integration.

### 1. Goals and boundaries

Make persistence and time travel ordinary Nupp capabilities in the core:

- Capture a whole running game: globals, closures, suspended tasks and
  coroutines, scheduler state, workers and channels.
- Prepare a replacement runtime state, inspect failures, and commit the
  replacement from Nupp code.
- Keep tick history with branching rewind, and replay recorded events to step
  back through statements.
- Support selective, versioned game saves with custom metadata, sections,
  lifecycle hooks and explicit migration.
- Replace Tecs sequences with ordinary suspendable Nupp functions.

Decisions this plan keeps:

- **One current save format.** No old-Tecs save reader and no old Rust VM
  format reader. Other versions are rejected clearly.
- **Explicit migration.** Game updates migrate explicitly. Incompatible
  execution state never silently restarts.
- **Snapshot behavior comes from types, not from annotations.** Plain data,
  closures and suspended tasks need no code. A resource type's restore policy
  is declared once, apart from the type, in the package that owns it. The
  checker refuses a capture that reaches a type with no policy. See
  [capturability](#capturability) and [restore policies](#restore-policies).
- **Rewind before replay.** Rewind begins with tick and checkpoint history,
  then adds replay to statement boundaries.
- **Tecs runs only on the core.** Suspendable closures as the scripting model
  need heap frames, which LuaJIT does not give; that is why Tecs sequences
  exist. The native core removed LuaJIT from the toolchain at the flip, so
  Tecs's Teal/LuaJIT target has no future. A browser Tecs needs the core's
  browser target (native plan, "Other targets").
- **Pause and memory are separate gates.** Both are performance gates, so they
  apply in the performance phase after the flip (native Direction 6) and never
  block correctness work:
  - Capture pause on the 10,000-entity game fixture at 60 Hz: under 2 ms at
    p99 and under 5 ms maximum, keyframes included. A keyframe every 60
    captures is 1.7% of samples, which p95 would discard.
  - Recording overhead with history on, measured as frame time with and
    without history on the same fixture: under 10%, reported separately for
    each execution tier.
  - Retained history: bytes per tick and total within the configured budget;
    no fixed number until the delta representation is measured.

What the core already decides, from the native plan's "Snapshots" section and
`core-design-suspension`:

- One set of object visitors and layout descriptors drives collection,
  transfer and snapshots.
- A checkpoint holds logical frames, code identities, roots, arena contents and
  resource recipes. It never holds native stacks, JIT addresses, pointers,
  caches or layouts from another language.
- Restore starts interpreted. No checkpoint holds a compiled address, and
  a restored frame enters compiled code only as any interpreted frame does.
  Module initializers do not run again.
- Resource restore and validation finish before publication. Failed
  preparation leaves the live runtime intact.
- The event loop is the recording point for rewind and replay.

### 2. Nupp-owned replacement

#### Supervision and isolation

A Nupp supervisor creates and manages the game's runtime state. The normal
launcher supplies the supervisor, so a game needs no host code for it.

- **The game runs in its own isolated heap.** **Inferred:** the game is a
  dedicated worker (the proposed `scope:worker`, or the worker foundation under
  it), because workers are the core's only isolated heaps and already have
  bootstrap, transfer, cancellation and coordinated checkpoint safepoints
  (workers-and-channels WC-C2 and WC-C4). The game handle is that worker; its
  checkpoint is a whole-heap capture of it.
- **The supervisor is not on the frame path.** It owns the snapshot store, the
  history, the active-game reference and the routing generation. The host's
  event source and completion queue bind to the active game directly, tagged
  with the generation. The supervisor only changes which game the binding
  points at.
- Game modules, module-local counters, context-key and event registries,
  random state and mutable globals belong to the game heap.
- Classify every piece of process-wide state as shared immutable
  infrastructure, checkpointed game state, or supervisor state. The bridge
  holds no scheduler, event loop or serializer (native plan, "Memory, frames
  and the bridge"), so this audit is of Nupp module state, Tecs module state
  and foreign libraries such as Rapier.
- Heap boundaries pass serialized values or declared capabilities, never heap
  references.
- Routing generations never rewind. A late completion from a retired
  generation is rejected even when restored task IDs match earlier ones.

#### Public operations

`nupp.snapshot` exposes graph save, load and prepared restore on the core.
Packaged supervised games use `nupp.vm` for capture, replacement and fork.
Public names for coordinated worker restore and rewind remain open. The
operations below are named by role.

| Operation | Behavior |
|---|---|
| capture(game, options) | Capture the game and its workers at its next [capture point](#capture-points) |
| prepare restore(snapshot, policy) | Return an affine, paused prepared game after reconstruction and validation |
| replace(game, prepared) | Consume the prepared game and publish it as the active game |
| fork(snapshot, options) | Create an independently runnable branch |
| close(prepared) | Discard a prepared game and release staged resources |
| self-capture(options) | Ask for a checkpoint from inside the running game |
| self-restore(snapshot, policy) | Ask for self-replacement; raise on failure, never return into the old game on success |

Self-capture is a request and a capture point in one call. It parks the
requesting task, and the supervisor captures at that park. The park answers
`{ id, restored = false }` in the original game and `{ id, restored = true }`
in any game restored from that checkpoint; restore rewrites the parked task's
result before resuming it. Snapshot bytes and history stay outside the
captured heap, so a capture never contains itself.

#### Capture points

A program says where it can be captured by calling a capture point, usually at
the end of a frame:

```nupp
while running do
    update(world)
    draw(world)
    snapshot.point()
end
```

The public name is `nupp.snapshot.point`.

- With no request waiting, the call is one test and returns. With one waiting,
  the calling task parks there until the capture is made or given up.
- `capture(game)` waits for the game's next point. Its deadline covers
  that wait and the [drain](#pending-operations), which starts at the
  point. If no point comes in time, nothing is captured and the report says
  so. The game never runs on, or stops early, to suit a capture.
- Tasks switch only at suspension points, so while one task stands at the
  capture point every other task is at a wait. No library code is halfway through
  a change, and none needs a guard for it.
- If a task waits where no save can resume it, such as inside a cleanup
  call, the capture tries again at the next points until its deadline, then
  names that task.
- A game's start is a point of its own. A finished game can't be captured.
- A point suspends, so a `@nosuspend` function can't call one. One called
  inside `nupp.snapshot.atomic` or a cleanup raises.
- A worker of the game that is still running holds the capture until its next
  wait or capture point, where none of its tasks is running. If that takes
  longer than the deadline, nothing is captured and the report names the worker.
- A recording takes its captures at these points, at every one or at every
  so many. It turns store marks on and off there as well.
- `nupp.snapshot.save` of a value is explicit already, and saves what it is
  given where it is called.
- One debugging option saves elsewhere: a
  [restorable stop](../../../todo/runtime/debugger-copies.md#restorable-stops)
  saves a program where it fails. It is off unless a person or an agent asks for
  it when starting the program, and no code of the program changes for it.

The scheduler still runs a game in slices. The end of a slice is not a
capture point.

**Rejected:** capturing wherever a slice ends. It can stop a game inside any
library function, so the capture has to run the game on until it stands
somewhere a save can resume, and every library that changes state a capture
reads has to guard each change. It also makes every loop poll a place that a save
must describe.

#### Transactional replacement

1. Bring the game and its workers to a [capture point](#capture-points). Drain
   outstanding external operations within the capture's deadline, as [pending
   operations](#pending-operations) describes.
2. Build the candidate without running gameplay tasks or rerunning module
   initializers for an exact checkpoint.
3. Restore resources, run validation and hooks, and produce a preparation
   report.
4. Atomically change the active-game reference and routing generation, and
   rebind the host's event source.
5. Resume the candidate and retire the old game.

Preparation failure, or discarding the prepared game, disposes the candidate
and resumes the old game. The old game stays paused while a candidate is
prepared; branches that advance on their own use fork.

Preparation must be reversible or isolated. A policy's `prepare` may read,
allocate and reopen an existing file without creating or truncating it.
The [effect contracts](../../../../docs/learn/language/effects.md) mark
opaque external effects. That flag alone cannot distinguish reopening a file
from truncating it. Require a trusted provider operation with a proven
reversible mode. Reject unknown modes, unclassified external calls, writes,
network requests and process creation at compile time. A host holds
named roots of a game, never its objects, because publication invalidates
every object of the retired game.

Commit performs only prevalidated binding changes. Hooks that can fail run
before commit. Failures in later notifications or in disposing old resources
are reported separately and do not claim to roll back a finished replacement.

Retiring a game revokes its effects: its host binding is removed, its
generation retired, and its worker torn down the way a finished worker is.

Hot reload is a separate, smaller operation: it replaces
function bodies by function id between frames, and refuses a layout change
with live instances unless the patch carries a migration. A game can snapshot
just before `debug.reload.apply()`.

**First deliverable:** capture, prepare, replace and fork in the core, driven
from the CLI on the 10,000-entity fixture. Its full-capture measurement at
60 Hz decides how much of section 4 to build.

### 3. Persistence policies, resources, and game-version migration

#### One mechanism, distinct capture scopes

- **Graph capture:** caller-selected roots and what they reach.
- **Whole-game capture:** every game-owned root and all execution state,
  including module globals.
- **Selective game save:** explicit roots, exclusions, resource policies and
  task policies.

Durable application data and whole-runtime captures are separate capabilities
over a shared codec (native plan, "Snapshots"). `main`'s `serde.StoreSnapshot`
with `serde.Migration` is the existing durable-data surface; **Inferred:** the
selective game save builds on it rather than adding a parallel registry.

A selective save is never described as a complete rewind checkpoint.
Excluding something retained state still references needs an explicit
replacement, a stable external reference, or a failure. Report exclusions and
unresolved dependencies.

A whole-game checkpoint includes the module-level counters behind context keys
and event definitions. Restoring only an ECS world does not reset them.

#### Policies and lifecycle

Nupp descriptors declare durable names, schema versions, custom metadata,
named sections, migrations and restore hooks. A type's durable name is its
module path and declared name unless a descriptor renames it. What a field
saves follows from its type's policy, so descriptors declare no transient
fields. A field override is an exception the `snapshot-field-override` lint
reports. Provide:

- Capture-selection and metadata callbacks.
- Restore phases: start, resource preparation, after relocation, validation,
  complete.
- Structured reports of excluded, regenerated, migrated and rejected state.
- In-place graph restore where identity must stay stable (the frozen VM's
  `loadInto`).
- Pluggable Nupp readers, writers and outer framing (compression, application
  envelopes). The inner graph format keeps its validation and reference rules.

**The frozen view for durable saves is a scratch heap.** A durable save
checkpoints the game, loads the checkpoint into a scratch heap, runs selection,
callbacks, metadata hooks and migrations there, then graph-saves the result.
Callbacks run on an ordinary heap that is discarded afterwards, so they cannot
change the running game. The cost is one restore per durable save; measure it
in the core. Restore hooks may change the unpublished candidate.

History checkpoints skip application save transformations by default; they
keep execution exact. Durable saves select those transformations explicitly.

#### Resources

Operating-system resources are not captured. Each kind has a restore policy
(native plan, "Snapshots"):

| Resource | Restore |
|---|---|
| File | Reopened by path and positioned at the recorded offset |
| Network: listeners, connections, in-flight HTTP and TLS | Not restored. A capture drains requests in flight first, as [pending operations](#pending-operations) describe; whatever remains fails with a precise error naming the restore |
| Child process | Fails cleanly, or is spawned again where policy says it is safe |
| Timer | Re-armed from its deadline under the restored scheduler time |

On top of that, this plan requires:

- Each resource type's [restore policy](#restore-policies): `capture` (a
  serializable descriptor), `prepare` (reconstruct privately or stage a
  binding; may park in the supervisor), candidate validation with automatic
  abort and disposal, and runtime-managed publication.
- Read-only asset files reopen through a stable asset identity, check the
  expected content, and restore position. Writable files need explicit
  verification, branching or external-storage policy; reopening never
  truncates them.
- GPU resources rebuild from asset IDs or saved source data, as their
  provider recorded them at creation; derived caches regenerate. A resource
  with no source follows [values without a source](#values-without-a-source).
- Foreign state with its own snapshot calls, such as Tecs's Rapier physics,
  registers as a resource. Anything else fails with an actionable resource
  report unless a provider supplies a strategy.
- Live device streams (an audio device, for example) are never silently
  checkpointable (workers-and-channels WC-C4).

External preparation must be reversible or isolated. Decline transactional
replacement when a provider cannot meet that.

#### Capturability

Whether a value can be captured is a property of its type, which the checker
infers as it infers effects. Records, tables, closures, coroutines, suspended
tasks, `cdef` values with a known layout and `table.Array` storage are
capturable with no code. A type that reaches outside the heap is capturable
when a [restore policy](#restore-policies) covers it.

A capture whose roots can reach a type no policy covers is a compile error at
the field path, such as
`world.players[*].conn: Socket has no restore policy`. The diagnostic
names the type and the package that would own its policy. A value reached
only through `any` or `unknown` is checked when it is captured instead, and
the save-time report names the same path. Neither refusal copies anything
silently.

#### Restore policies

A restore policy is a declaration about a type. It never appears on the type:
the type declares no snapshot methods, interface or fields. Serialization
already keeps codecs off types through
[bindings](../../../../docs/learn/runtime/data/serde.md), and policies follow
the same rule.

```nupp
-- src/io/files/restore.nupp
local snapshot = require("nupp.snapshot")
local files = require("io.files")

record FileState
    path: string
    mode: "r" | "w" | "a" | "r+"
    offset: integer
    identity: files.Identity
    buffered: string
end

export const policy = snapshot.policy<files.File, FileState>({
    capture = function(f: files.File): FileState
        return {path = files.pathof(f), mode = files.modeof(f), offset = f:seek(),
            identity = files.identityof(f), buffered = files.pendingof(f)}
    end,
    prepare = function(d: FileState, ctx: snapshot.RestoreContext): files.File
        -- reopen without truncating, check identity, seek, restore the buffer
    end,
    discard = function(f: files.File)
        f:close()
    end,
})
```

- **Resolved statically.** The checker finds the policy for a type by its
  identity when it checks a capture. No registry exists at run time. A policy
  is the initializer of an exported module constant, so the project index
  knows every module that may declare one.
- **One policy per type, in the type's own package.** A `cdef` handle's policy
  lives in the package that binds it. Another package cannot supply or
  replace it, so two libraries never disagree about one type.
- **The descriptor is ordinary data.** It is captured like any other value,
  so a policy writes no encoding.
- **Order follows the graph.** A resource referenced from another's descriptor
  is prepared first and discarded last.
- **The standard library pays once.** Files, timers, processes, sockets, GPU
  objects and the SQLite binding ship their policies, so a user type holding
  any of them needs nothing.

Tecs world, handler and physics state map onto policies as
[Tecs integration](#tecs-integration-and-deletion) describes.

#### Values without a source

A provider records each resource's origin when it creates it, in its own
table keyed by the handle. `gpu.upload(device, asset)` records the asset
and its hash; a buffer filled from a bytes value records that value. Restore
rebuilds from the origin. A value whose contents have no recorded origin
takes one of these strategies:

| Strategy | When | Cost |
| --- | --- | --- |
| Rebuild | An asset, a file, or data the program still holds | Restore time |
| Recompute | The contents follow from captured state | Restore time; the recipe is a captured closure |
| Copy | Device or foreign state with no recipe | Capture pause and snapshot size |
| Fail on use | Pretending would be wrong: sockets, streams | None; the error names the restore |
| Refuse | Nothing above applies | A compile error, or a save-time report through `any` |

The provider chooses each type's default. A program chooses otherwise for one
value, where it creates it, without a snapshot option on the creating API:

```nupp
local particles = gpu.buffer(device, {size = n * 32, usage = {"storage"}})
nupp.snapshot.recompute(particles, function(buf)
    particleInit:dispatch(buf, seed)
end)
```

`nupp.snapshot.readback(value)` and `nupp.snapshot.lose(value)` choose the
other strategies. A storage buffer defaults to readback, which is correct and
which the capture pause gate measures. Recompute recipes run after every
resource is prepared, so a recipe may read other restored resources.
Generated content takes a recipe the same way: a chunk rebuilt from its seed
saves the seed and the player's edits.

#### Foreign data

- `cdef` values, arrays and `table.Array` storage have known layouts and are
  captured as bytes.
- Owned native allocations are copied by their layouts from the `types`
  queries. A typed pointer field into another owned allocation is remapped
  through the capture's identity table.
- An untyped pointer, an integer holding an address, or an opaque handle
  is refused unless its binding package declares a policy. The SQLite policy
  uses `sqlite3_serialize`; Rapier uses its own snapshot calls.

#### Pending operations

The event loop knows every external operation in flight, because every
completion crosses it. A capture drains them within a deadline:

```nupp
local image, report = nupp.snapshot.capture(game, {
    drain = 2.0,
    ontimeout = "abort",
})
if not image then
    print(report)
end
```

The drain starts at the game's [capture point](#capture-points), where the calling
task stays parked. The other tasks run on until they wait. A task between two
writes is therefore never stopped by a request the game hasn't reached yet.

At the start of a drain, park new atomic sections and new external operations
until capture succeeds or aborts. Tasks already inside `nupp.snapshot.atomic`
may finish the section, including its remaining operations and nested calls.
Otherwise a drain between two writes would park the second write while
waiting for the section to return.

If a section or local file operation is still running at the deadline,
abort capture in either timeout mode and release the parked tasks.
The network timeout choice applies only once those prerequisites hold.

| Operation | During the drain | At the deadline |
| --- | --- | --- |
| Local file and disk operations | Always awaited | Abort capture if still pending |
| Network requests: HTTP, uploads, DNS, message sends | Awaited | `"abort"` (the default) captures nothing and reports each pending request with where it started. `"capture"` takes the snapshot, and after restore each awaiting caller fails with "interrupted by restore" |
| Streams: socket reads, device streams | Not awaited | Fail on next use |

The runtime never resumes, retries or resends a network operation. Only
the caller knows whether a request is safe to repeat, so it retries on the
error if it wants to. For a request with external effects, the error means
its outcome is unknown, and says so.

Only a supervised game keeps the list. A file operation, a child process's exit,
an HTTP request and a stream's unsent bytes are entered where they start. An HTTP
request leaves the list when its response is read to the end, fails or is
closed. A parked wait is classed by its name: the standard library's network
waits are requests or streams, and any other library's is awaited like a file,
because nothing says that it may be interrupted. A capture without a drain
refuses while a wait or an atomic section is in progress.

The game's own tasks do the draining: the host steps the game, whose clock stands
still, until nothing but streams is left. A game that waits only for its clock
ends the drain early, since stepping it can finish nothing.

`nupp.snapshot.atomic(fn)` delays a capture until `fn` returns, within the
drain deadline, so a capture never lands between the parts of a multi-step
write. It delays capture only and is not a lock.

History captures at tick boundaries never drain. Operations in flight stay
live outside the history. Rewinding before an operation started drops its
completion, under the rule that a retired generation's completions never
arrive.

#### Restore modes

A restore either **resumes** the captured game or **forks** a copy:

- **Resume** continues the same program: rewind, quick load, crash recovery.
  `math.Random` streams and every identity restore exactly, so replay holds.
- **Fork** creates another program from the image: test fixtures, start-up
  images, branches that run on. `math.Random` streams continue here too,
  since their seeds are the program's own. Providers of identities and
  secrets regenerate them on fork: cryptographic random bytes and UUIDs
  always come from the operating system, TLS session state is never saved,
  and a provider that holds an identity makes a new one in its `prepare`.
  A provider that cannot regenerate refuses the fork by raising there.

`mode` in a load's options picks one, `"resume"` by default. A game's `fork`
forks and its `prepareRestore` resumes. Every restored game continues
`math.random`'s sequence from the capture.

A restored game's `report()` says how far wall-clock time moved and which
host facts changed since the capture: platform, architecture, byte order,
pointer width, processor count, program arguments, and the environment
variables that name the host, the user, the search path, the locale and the
time zone. A checkpoint may travel, so it keeps checksums of arguments and
variables, never their text. CPU features are not compared, because no
restored value depends on them: compiled code is made again. Scheduler time still restores timers. State a program derives from
wall-clock time reads the clock again through its provider.

#### Encoding and size

Save size follows the reachable state that changed, not heap size. Free space
and garbage are never visited. A durable save is small because it stores
nothing derivable:

1. **Delta against start-up.** Module initialization is deterministic and
   restore does not rerun it, so the base of a save is the program's heap
   after start-up, which every copy of the same build can recreate. An
   object unchanged since start-up is referenced, not stored. The program names
   the point: `nupp.snapshot.base(world)` keeps the graph, and a save or load
   given that base uses it.
2. **Nothing derived.** Assets are identities and hashes, GPU contents rebuild
   from their origins, compiled code is excluded, and caches and weak
   entries are dropped.
3. **One schema per type.** The type table holds each durable type's name,
   fingerprint and field layout once. An object is a type index and its field
   values in declared order, without field names. Dynamic tables carry their
   keys, so typed saved state is smaller.
4. **Encoding by type.** Integers and references are variable-length, with
   references as local IDs. Strings are deduplicated through one table.
   Numeric arrays, `table.Array` and `cdef` arrays are contiguous columns,
   and integer columns are delta-encoded. A boolean is a byte, which
   compression removes.
5. **Outer compression** through `bytes.compress` in the outer framing.

The compact form is written from the graph a capture holds
(`nupp.runtime.compactsave`), so a capture kept in memory for rewind pays for
none of it, and a restore reads the same graph either way.

`nupp.snapshot.sizes` gives a save's sizes by root, type and field path, on
request, since `save` returns the bytes alone and `load` takes them. `nupp
snapshot inspect FILE` prints them, and a test can hold a save to a byte budget.
A durable type whose fingerprint changes without a migration fails the build:
the project records each durable type's fingerprint, and a change needs a
`serde.Migration` from the old one. A durable type is one a
`serde.document.storeregistry` registers under a literal name and version. The
record is `nupp.schemas` beside the manifest, one line for each version of each
name, and a project without that file is not checked. The checker reads it as a
tracked input (`nupp.compiler.check.durabletypes`).

**Decided:** the start-up base needs no object IDs. A save compares the two graphs
and matches objects by their place under the roots
(`nupp.runtime.basedsave`), so a wrong match costs bytes and never a wrong
restore. It still walks everything reachable: 0.5 s for 10,000 entities on an
older compiler, about what encoding the whole graph takes. 100 changed entities
of those save as 1.6 KB, against 93 KB. A save names its base by a digest, and a
load whose program made another base refuses it. A durable save has no base,
since a new build starts with other data. Deltas in memory still need stable
IDs ([incremental representation](#incremental-representation)).

#### Versioned durable saves

Two restore paths:

- **Exact checkpoint:** restore the recorded code identity and execution state.
- **Upgrade:** boot the new game build in an unpublished candidate, migrate the
  saved data, and rebuild its running tasks explicitly.

Run ordered migrations over a detached graph that exposes durable names,
versions, fields and object IDs while keeping aliases and cycles. Validate the
result against the destination schemas before publication.

**Task migration needs a task name, and the save refuses what it cannot
name.** Upgrade decisions are keyed by task name; scopes, `spawn`, `work` and
`worker` take an optional `name`. A save marked
upgradeable that holds an unnamed suspended task fails at save time. For each
named task the decision is one of: restart at a named entry with migrated
arguments, resume through a declared migration entry, cancel, or reject the
save. Never infer a mapping between old and new code offsets.

The container holds application, schema and code identities, custom metadata,
named sections, lengths and integrity checks. Legacy Tecs sequence state and
other versions are rejected clearly.

### 4. Incremental history and time-travel debugging

#### Iteration order: decided

Table iteration order no longer depends on addresses. The
[runtime contracts](nupp-runtime-contracts.md#design) decided it on
2026-10-14, and `core-design-tables-and-objects` specifies it: the hash part
is an insertion-ordered dense entry array with an index of entry positions,
and a restore rebuilds placement from relocated keys while keeping entry
order. Cover it with the acceptance test below.

#### Measure before building deltas

The first deliverable (section 2) measures full captures at 60 Hz on the real
game fixture, with scripts, globals and resource hooks, and reports p50, p99
and max. The delta representation is sized to the gap that shows. Until then
deltas may buy only retained memory, not pause.

#### Incremental representation

Full keyframes plus forward deltas:

- **Stable snapshot object IDs,** independent of addresses and slot reuse.
  The runtime contracts decide it in 4.15. The core's object header,
  `nupp.runtime.vm.heap.Header` in `src/nupp/runtime/vm/heap.nupp`, is
  32 bytes (`kind`, `color`, `sizeClass`, `flags`, `epoch`, `size`, `aux`,
  `auxPtr`, `auxLen`) with no spare word. The choice is a header word (8 bytes
  per object and one store per allocation) or a side table that also records a
  serial so slot reuse cannot confuse it. Decide it in the runtime contracts,
  measured on the parser and checker workloads. Deltas and history from inputs
  wait on it.

  **Decided: slot address plus a per-slot reuse count**
  ([runtime contracts 4.15](nupp-runtime-contracts.md#4-collector)). Objects never move,
  so an address names one object for its whole life and only reuse can
  confuse it. A chunk is 256 KiB aligned to itself, so an address finds its
  chunk and slot index by masking. Each chunk gets a side array of one
  `uint32` reuse count per slot, and each large object page one count. An
  object's ID is its slot address and that count. The allocator increments
  the count when it hands out a freed slot, one store beside the header it
  already writes. The header stays 32 bytes.

  The side arrays exist only while history is enabled.
  A chunk allocated before that starts its counts at zero, which is correct
  because no earlier capture in this epoch named its objects. With history
  disabled, no counters are maintained.

  Keep a large allocation's count outside its mapping so release and remap
  at the same address cannot repeat an ID. Before a count wraps, signal
  rollover and start a fresh identity epoch. The next capture establishes a
  keyframe in that epoch before another delta can refer to its IDs. Never
  compare a reset count with IDs from a retained branch without its epoch. A capture writes IDs as local references in its own
  encoding. The full ID identifies objects across captures.

  The header-word alternative costs 8 bytes per object, 25% of the smallest
  object, and a store on every allocation whether history is on or not. On
  the parser and checker workloads it raised peak RSS 7.3% against 2.0%
  for the counts, with no measurable time difference for either.
- **IDs are per heap.** Every worker owns its heap, and heap boundaries pass
  serialized values, never references, so no ID crosses a heap. A coordinated
  checkpoint is one delta per heap, taken at one [capture
  point](#capture-points) and each on its own worker's thread, so capture work
  scales with workers. A heap is named by its worker's stable identity, which
  the supervisor assigns and restore keeps. Shared channel queues keep their
  identity through the checkpoint group's registry (runtime contracts 10.10).
- Record new, changed and deleted objects, changed roots, scheduler state and
  changed task frames.
- **Dirty tracking, cheapest first:**
  1. In a recording build only, every store marks its object on a
     [snapshot card](../../../todo/runtime/snapshot-cards.md), numeric slots and columns
     too, so nothing is compared and a value that returns to what a keyframe held
     is written again.
  2. Large byte buffers record 4 KiB dirty ranges.
  3. What no store says is asked at each capture: resources, coroutines that
     ran, and what the scheduler keeps for them.
  Interpreted and compiled execution must agree. The core's design has one
  compiled tier, built ahead of time or at run time by specializing the
  interpreter handlers on a function's bytecode; until
  `graph-retire-stitching` and `guest-aot` land, no running program holds
  compiled code. The randomized incremental-versus-full test
  below is the check on each.
- Immutable snapshot segments, so branches share history without sharing a
  mutable heap.
- A full keyframe every 60 captures by default, configurable.
- **History from inputs.** Between two keyframes a history segment may keep
  only what the event loop recorded: inputs, clock and entropy results,
  completions and channel deliveries. Seeking to a tick inside it replays
  from the nearest keyframe. Inputs cost bytes per tick where deltas cost
  kilobytes, and seeking costs replay time. A history object keeps deltas
  near the present for scrubbing and inputs further back, within the byte
  budget.
- **Keyframes off the game thread.** The first keyframe in an identity
  epoch walks the heap. A background thread builds each later keyframe in
  that epoch by applying the deltas to the preceding keyframe. It also
  encodes and compresses deltas. For a delta, the game thread writes only
  dirty objects, changed roots, task frames and scheduler state.
- **An object keeps its number.** The first capture to reach an object numbers
  it, and the number is its own until it is freed. Deltas refer to objects by
  number, so a change writes one object and not those that point at it. A
  keyframe numbers what the root reaches afresh, which makes it the checkpoint
  an ordinary capture would have written, and says each object's identity.
- **A failed capture forgets the numbers,** and the next is a keyframe. Keeping
  the marks would also need the numbers undone, for a case that is rare.
- An explicit history byte budget. Evict old history and rebase retained chains
  within it. Rebasing is a load and a save over immutable bytes, so it runs off
  the game thread. A capture that cannot fit after eviction is rejected and
  recorded as a hole; replay stops at a hole, and rewind to any retained
  checkpoint still works.

Writable native borrows mark changed ranges or dirty the whole borrowed
allocation. A checkpoint cannot cross an outstanding unmanaged mutable borrow.

Compiled code spills into its frame (native plan, "Memory, frames and the
bridge"), so a capture sees every live value of a parked task. Keep logical
allocation counters and scheduler identities; exclude machine code and caches.

#### Rewind and branches

A Nupp history object for capture, seek, branch, retention inspection and
disposal.

- Capture Tecs history at committed tick boundaries.
- Keep fixed, frame and presentation clocks distinct: the scheduler's restored
  time carries them, and Tecs's three clocks are game state on it.
- Restore through the same prepared-game transaction.
- Keep the original future until it is discarded or evicted.
- Replayed and speculative branches suppress irreversible external effects by
  default. Returning a branch to live play needs an explicit supervisor step.

Rewind restores managed state. Undoing published file, network or platform
effects needs a provider policy.

#### Replay and debugging

The rules below describe exact replay. For a debugger edit see
[patched replay](../patched-replay.md). Its branch can diverge in state
and output after activation and can never return to live play.

Every completion crosses one Nupp boundary, the event loop, so the loop records each completion. Replay feeds recorded
results instead of repeating effects. A different operation on replay is a
divergence, and an externally visible write is never repeated.

- Record external inputs, clock and entropy results, host completions, and
  channel deliveries from outside the game heap.
- **Workers are recorded services under replay.** Within one heap, task
  switches happen only at parks and `coroutine.checkpoint()`, so given recorded times and completion order the schedule
  repeats; replay must run with randomized scheduling off. Workers run on other
  threads, so replay records every message and result a worker delivers to the
  game, feeds those back, and does not run the worker. Worker internals are not
  steppable in this plan.
- Native services give deterministic behavior, recorded outputs and state, or
  declare replay unsupported.
- Check state hashes at recorded boundaries and stop at the first divergence. A
  state hash is a full traversal, the cost of a save, and runs only in replay
  and debugging.
- Resume from the nearest checkpoint and replay to a source statement
  boundary. Replay for stepping runs in the interpreter, which needs no debug
  boundaries in compiled code. A GPU map kernel, and any native call
  without internal boundaries, is a single step. A loop the vectorizer
  rewrote steps per statement, because replay runs interpreted.
- Use the image's source maps for stepping.
- Exact replay first requires matching code, target and floating-point
  behavior.

### 5. Tecs migration, delivery order, and acceptance

#### Tecs integration and deletion

Replace Tecs sequences (the sequence VM, program, cursor and sequence-snapshot
modules) with Nupp tasks and checkpointable closures. The core makes
coroutines tasks with heap frames, and whole-runtime checkpoints include
coroutines, so a running script survives a save without a second interpreter.

Keep useful game behavior behind a thin Tecs facade: fixed, frame and
presentation waits, signals, joins, ownership cancellation, budgets, tweens and
editor timeline authoring. Compile authored timelines to Nupp functions or task
combinators. Do not keep a second general scripting interpreter. Task names
replace sequence program names as the upgrade key.

Map Tecs's snapshot surface onto snapshot policies: `World.saveSnapshot`
options and custom data, snapshot handlers (`save`, `load`, `finish`),
component `snapshotSave`, random-stream state, and Rapier's snapshot calls as a
resource. Run load and finish handlers in the unpublished candidate, and save
handlers in the scratch heap of section 3.

Move foreign-backed columns to runtime-owned storage (one array, one C
storage, one view). Remove Tecs's own graph codec and
sequence-state format after their replacement tests pass. Keep stable public
names where useful; old save formats stay unsupported.

The Tecs port first has to run on the core: it is written against Rust host
services, and the core moves host I/O into Nupp. **Inferred:**
that port is tracked outside this plan. The `tecs-plans/tecs-nupp-rust-migration.md`
file named by the earlier version of this plan was not found.

#### Delivery order

This plan's steps follow the [native runtime tasks](../../../todo/runtime/nupp-native-runtime/nupp-native-runtime.md#tasks):

1. Supervision on the worker foundation: capture, transactional replacement and
   fork, shown from the CLI on the 10,000-entity fixture, with the 60 Hz
   full-capture measurement that sizes step 3.
2. The public snapshot surface: resource protocols,
   standard-provider restore, policy and lifecycle APIs, the scratch-heap
   durable save.
3. The stable object ID decision in the runtime contracts, then incremental
   history sized to the step 1 measurement, and tick-level branching rewind.
4. Event recording, single-heap deterministic replay with workers as recorded
   services, and reverse stepping in the interpreter.
5. Durable-save migrations; Tecs integration once Tecs runs on the core;
   deletion of Tecs sequences and Tecs's own serialization.

#### Acceptance tests

Port the frozen VM's persistence, snapshot, supervision, hot-patch and Tecs
snapshot tests to the core as the ledger requires, then add:

- Globals, context and event counters, random streams, closures, aliases,
  cycles, suspended locals, clocks, workers and queued messages return to the
  captured state, in the same process and in a fresh one.
- Restore failure at every preparation phase leaves the original game usable
  and releases candidate resources.
- Late completions and stale handles cannot reach a replacement game.
- A `pairs` loop over object-keyed and string-keyed tables visits the same
  order before and after a restore, in the same process and in a fresh one.
- Incremental restore matches an independent full snapshot after randomized
  mutation, allocation, deletion, collection, native writes, and typed and SIMD
  writes on every execution tier, including stores the reference barrier does
  not see.
- Reused addresses after collection never confuse stable object IDs.
- Branches diverge independently, keep valid history and obey the memory
  budget; a rejected capture leaves rewind working and replay stopped at the
  hole.
- File restore handles changed and missing assets and write policies; replay
  never repeats an external write and reports a divergent operation.
- Network resources fail precisely after restore; timers re-arm from their
  deadlines.
- A capture reaching a type without a policy fails to compile at its field
  path, and the same capture through `any` fails at save time with the same
  path. A user record holding files, timers and GPU buffers captures and
  restores with no snapshot code.
- A drain awaits a request in flight, aborts with a report naming it at the
  deadline, and under `"capture"` fails its caller with "interrupted by
  restore". No request is ever sent twice. A capture never lands inside
  `nupp.snapshot.atomic`.
- A fork reseeds cryptographic randomness and regenerates identities, and a
  resume restores both exactly. Both report the wall-clock jump.
- A recompute recipe, a readback buffer and a lost buffer each restore as
  chosen. A `prepare` with an external write fails to compile.
- A save of a world whose state is mostly unchanged since start-up stores
  only the changed objects, and its size report attributes every byte to a
  root, type and field path. A durable type whose fingerprint changes
  without a migration fails the build.
- Seeking inside an input-based history segment reaches the same state as a
  delta segment for the same ticks.
- Upgrade fixtures cover changed schemas, renamed fields, cycles, custom
  sections, every task migration decision, and the save-time refusal of an
  unnamed suspended task.
- Replay of a session with a worker reproduces the game heap exactly from the
  recorded worker messages without starting the worker.
- Tecs sequence tests (`tests/sequencetest.nupp`,
  `tests/sequencesnapshottest.nupp` on `nupp-migration`) pass as ordinary task
  code: waits, cancellation, timing, tweens and continuation after a snapshot.
- One running game shows Nupp-only save, recovery from a failed restore,
  successful replacement, rewind, branching and step-back debugging.
- In the performance phase: the three-archetype snapshot benchmark and the
  10,000-entity game with globals, suspended scripts and resource hooks report
  p50, p99 and max pause with keyframes, recording overhead, and retained
  memory against the budget, on interpreted execution and on compiled code
  built ahead of time and at run time.

## Implementation

This document provides design context. The owning spec tracks its implementation work.
