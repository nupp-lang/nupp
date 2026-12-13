---
repo: nupp
category: Runtime
---

# Nupp snapshots, runtime replacement, rewind, and Tecs migration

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
   safe point, and restore them in the same process or a fresh one. Module
   initializers do not run again.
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
| capture(game, options) | Capture the game and its workers at a safe point |
| prepare restore(snapshot, policy) | Return an affine, paused prepared game after reconstruction and validation |
| replace(game, prepared) | Consume the prepared game and publish it as the active game |
| fork(snapshot, options) | Create an independently runnable branch |
| close(prepared) | Discard a prepared game and release staged resources |
| self-capture(options) | Ask for a checkpoint from inside the running game |
| self-restore(snapshot, policy) | Ask for self-replacement; raise on failure, never return into the old game on success |

Self-capture parks the requesting task, and the supervisor captures at that
park. The park answers `{ id, restored = false }` in the original game and
`{ id, restored = true }` in any game restored from that checkpoint; restore
rewrites the parked task's result before resuming it. Snapshot bytes and
history stay outside the captured heap, so a capture never contains itself.

#### Transactional replacement

1. Quiesce the game and its workers. Drain or reject outstanding external
   operations by policy.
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

Nupp descriptors declare durable type and resource names, schema versions,
transient fields, custom metadata, named sections, migrations and restore
hooks. Provide:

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
| Network: listeners, connections, in-flight HTTP and TLS | Not restored; every pending or later operation fails with a precise error naming the restore |
| Child process | Fails cleanly, or is spawned again where policy says it is safe |
| Timer | Re-armed from its deadline under the restored scheduler time |

On top of that, this plan requires:

- A Nupp resource registration with `capture` (a serializable descriptor),
  `prepareRestore` (reconstruct privately or stage a binding; may park in the
  supervisor), candidate validation with automatic abort and disposal, and
  runtime-managed publication.
- Read-only asset files reopen through a stable asset identity, check the
  expected content, and restore position. Writable files need explicit
  verification, branching or external-storage policy; reopening never
  truncates them.
- GPU resources rebuild from asset IDs or saved source data; derived caches
  regenerate.
- Foreign state with its own snapshot calls, such as Tecs's Rapier physics,
  registers as a resource. Anything else fails with an actionable resource
  report unless a provider supplies a strategy.
- Live device streams (an audio device, for example) are never silently
  checkpointable (workers-and-channels WC-C4).

External preparation must be reversible or isolated. Decline transactional
replacement when a provider cannot meet that.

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
  This is still open: the runtime contracts leave "a serial for snapshot
  deltas" as a separate decision. The core's object header,
  `nupp.runtime.vm.heap.Header` in `src/nupp/runtime/vm/heap.nupp`, is
  32 bytes (`kind`, `color`, `sizeClass`, `flags`, `epoch`, `size`, `aux`,
  `auxPtr`, `auxLen`) with no spare word. The choice is a header word (8 bytes
  per object and one store per allocation) or a side table that also records a
  serial so slot reuse cannot confuse it. Decide it in the runtime contracts,
  measured on the parser and checker workloads.
- Record new, changed and deleted objects, changed roots, scheduler state and
  changed task frames.
- **Dirty tracking, cheapest first:**
  1. Small objects: a "changed since keyframe" mark. The header's `flags` byte
     has no free bit: all eight are used (`F_INTERNED`, `F_TOMBSTONE`,
     `F_SURVIVAL`, `F_OLD`, `F_TOUCHED`, `F_CARDS`, `F_FROZEN`, `F_LISTED`).
     **Inferred:** the generational barrier, which already records old objects
     that take a young child (`F_TOUCHED`, `Heap.remembered`) and card bits for
     large old tables, is the place to add it, but it sees
     only reference stores. Typed numeric slot writes need a measured store or
     must treat such records as always changed.
  2. Numeric columns and moderate storage: compare against the previous
     keyframe's bytes. The 10,000-entity column fixture is about 320 KB. Tecs
     archetypes already keep per-component dirty flags
     (`markComponentDirty` in `src/tecs/internal/archetype.nupp`);
     **Inferred:** they can be reported to the capture instead of
     rediscovered, if they survive until the capture.
  3. Large byte buffers: 4 KiB dirty ranges by page protection, which costs
     nothing per store.
  Interpreted and compiled execution must agree. The core's design has one
  compiled tier, built ahead of time or at run time by specializing the
  interpreter handlers on a function's bytecode; until
  `graph-retire-stitching` and `guest-aot` land, compiled code is stitched
  templates at run time only. The randomized incremental-versus-full test
  below is the check on each.
- Immutable snapshot segments, so branches share history without sharing a
  mutable heap.
- A full keyframe every 60 captures by default, configurable.
- An explicit history byte budget. Evict old history and rebase retained chains
  within it. Rebasing is a load and a save over immutable bytes, so it runs off
  the game thread. A capture that cannot fit after eviction is rejected and
  recorded as a hole; replay stops at a hole, and rewind to any retained
  checkpoint still works.

Writable native borrows mark changed ranges or dirty the whole borrowed
allocation. A checkpoint cannot cross an outstanding unmanaged mutable borrow.

Compiled code spills into its frame (native plan, "Memory, frames and the
bridge"), so a capture at a safe point sees every live value. Keep logical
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
