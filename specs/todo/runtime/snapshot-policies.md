---
category: Runtime
---

# Snapshot policies

A program captures and restores with no snapshot code. A user record that
holds files, timers and GPU buffers saves and loads as it is:

```nupp
record Level
    log: files.File
    mesh: gpu.Buffer
    spawn: Timer
    script: coroutine
end

local image = assert(nupp.snapshot.capture(game, {drain = 2.0}))
```

## Requirements

- Infer capturability from types. A capture that reaches a type no restore
  policy covers fails to compile at the field path. Through `any` it fails at
  save time with the same path.
- Declare each resource type's restore policy once, apart from the type, in
  the package that owns the type. Types carry no snapshot methods,
  interfaces or field annotations.
- Rebuild resources from the origins their providers record. Let a program
  choose recompute, readback or loss for one value without a snapshot option
  on the creating API.
- Drain external operations within a deadline. Never resume, retry or
  resend a network operation.
- Distinguish resuming a game from forking it. A fork regenerates secrets and
  identities.
- Keep durable saves proportional to the reachable state that changed, and
  say where every byte went.

## Design

The [snapshot design](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design)
holds the decisions: [capturability](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capturability),
[restore policies](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-policies),
[values without a source](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#values-without-a-source),
[foreign data](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#foreign-data),
[pending operations](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#pending-operations),
[restore modes](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-modes)
and [encoding and size](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#encoding-and-size).
This spec builds them on the snapshot coverage the
[native runtime plan](nupp-native-runtime/nupp-native-runtime.md#tasks)
extends in `graph-snapshots` and `event-loop-restore`. Bounded history and
rewind stay in that plan's `snapshot-history`.

Each policy, report and diagnostic lands with the generated reference and
the [library inventory](../../design/standard-library/nupp-library-inventory.md)
updated together. Self-hosted sources use a policy form only once the pinned
seed understands it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_snapshot_policy_model["snapshot-policy-model Check captures against restore policies"]
    snapshot_object_ids["snapshot-object-ids Decide stable snapshot object IDs"]
    snapshot_policy_declarations["snapshot-policy-declarations Resolve restore policies apart from their types"]
    snapshot_capturability["snapshot-capturability Refuse captures no policy covers"]
    snapshot_prepare_effects["snapshot-prepare-effects Hold preparation to reversible effects"]
  end
  subgraph phase_snapshot_provider_policies["snapshot-provider-policies Ship the standard library's policies"]
    snapshot_host_resources["snapshot-host-resources Move files, timers and processes onto policies"]
    snapshot_gpu_origins["snapshot-gpu-origins Rebuild GPU resources from recorded origins"]
    snapshot_foreign_data["snapshot-foreign-data Capture native data by layout"]
  end
  subgraph phase_snapshot_live_operations["snapshot-live-operations Drain operations and fork safely"]
    snapshot_drain["snapshot-drain Drain external operations within a deadline"]
    snapshot_restore_modes["snapshot-restore-modes Resume or fork a captured game"]
  end
  subgraph phase_snapshot_compact_saves["snapshot-compact-saves Keep durable saves small and accounted for"]
    snapshot_typed_encoding["snapshot-typed-encoding Encode saves by schema and type"]
    snapshot_startup_base["snapshot-startup-base Save only what changed since start-up"]
    snapshot_size_report["snapshot-size-report Report where a save's bytes go"]
  end
  snapshot_object_ids --> snapshot_policy_declarations
  snapshot_policy_declarations --> snapshot_capturability
  snapshot_capturability --> snapshot_prepare_effects
  snapshot_prepare_effects --> snapshot_host_resources
  snapshot_prepare_effects --> snapshot_gpu_origins
  snapshot_prepare_effects --> snapshot_foreign_data
  snapshot_host_resources --> snapshot_drain
  snapshot_gpu_origins --> snapshot_drain
  snapshot_foreign_data --> snapshot_drain
  snapshot_drain --> snapshot_restore_modes
  snapshot_restore_modes --> snapshot_typed_encoding
  snapshot_typed_encoding --> snapshot_startup_base
  snapshot_startup_base --> snapshot_size_report
```
<!-- /task-graph -->

## Tasks

- [ ] `snapshot-policy-model` Check captures against restore policies (**PHASE**)
  - [ ] `snapshot-object-ids` Decide stable snapshot object IDs
    - Door: one-way: the choice fixes the object header or adds a side table every allocation pays for.
    - The runtime contracts record the choice between a header word and a side table with a serial, measured on the parser and checker workloads. A test shows reused addresses after collection never confuse two objects.
  - [ ] `snapshot-policy-declarations` Resolve restore policies apart from their types
    - Door: one-way: `nupp.snapshot.policy` becomes the public form every resource provider writes.
    - The checker resolves a policy by type identity, refuses a second policy and a policy outside the type's package or binding package, and orders preparation by descriptor references. In-process tests cover a policy for a standard and a user type, both refusals, and a descriptor captured as ordinary data.
  - [ ] `snapshot-capturability` Refuse captures no policy covers
    - Door: one-way: captures that fail at run time today stop compiling.
    - A capture reaching an uncovered type reports its field path, type and owning package. The same capture through `any` fails at save time with the same path. The `snapshot-field-override` lint reports a field-level override. Plain records, closures, coroutines and known-layout `cdef` values need no code.
  - [ ] `snapshot-prepare-effects` Hold preparation to reversible effects
    - A policy whose `prepare` writes a file, sends a request or spawns a process fails its effect contract. Opening, reading and allocating pass. A host refers to a game by named roots, and a test shows a retired game's objects are unusable after publication.
- [ ] `snapshot-provider-policies` Ship the standard library's policies (**PARALLEL**) (**PHASE**)
  - [ ] `snapshot-host-resources` Move files, timers and processes onto policies
    - Files reopen without truncation and check identity, timers re-arm from their deadlines, and processes fail or respawn as their policy says, all through `nupp.snapshot.policy`. Existing graph snapshot coverage passes unchanged.
  - [ ] `snapshot-gpu-origins` Rebuild GPU resources from recorded origins
    - The GPU provider records an asset or source value per buffer, texture and shader at creation. `nupp.snapshot.recompute`, `readback` and `lose` choose per value. A storage buffer defaults to readback. Tests restore each origin and strategy, and a recipe reads another restored buffer.
  - [ ] `snapshot-foreign-data` Capture native data by layout
    - Owned allocations copy by layout and remap typed pointer fields. An untyped pointer or opaque handle is refused unless its binding declares a policy. The SQLite binding restores through `sqlite3_serialize`.
- [ ] `snapshot-live-operations` Drain operations and fork safely (**PHASE**)
  - [ ] `snapshot-drain` Drain external operations within a deadline
    - Door: one-way: `drain`, `ontimeout` and `nupp.snapshot.atomic` become public capture options.
    - New external operations park while a capture drains. Local file operations always complete. At the deadline `"abort"` captures nothing and reports each request with where it started, and `"capture"` fails each caller with "interrupted by restore" after a restore. No test observes a request sent twice. A capture waits for `nupp.snapshot.atomic` to return. History captures do not drain.
  - [ ] `snapshot-restore-modes` Resume or fork a captured game
    - A resume restores `math.Random` streams and identities exactly. A fork reseeds cryptographic randomness, drops TLS session state and regenerates identity generators, and a provider that cannot regenerate refuses it. Both report the wall-clock jump and changed host facts.
- [ ] `snapshot-compact-saves` Keep durable saves small and accounted for (**PHASE**)
  - [ ] `snapshot-typed-encoding` Encode saves by schema and type
    - Door: one-way: changes the one current save format.
    - Each durable type's schema appears once. Objects carry a type index and ordered values, integers and references are variable-length, strings share one table, numeric arrays are columns with delta-encoded integers, and the outer framing compresses through `bytes.compress`. A fixture shows the size against the current format.
  - [ ] `snapshot-startup-base` Save only what changed since start-up
    - A save references objects unchanged since start-up instead of storing them, and restores in a fresh process of the same build. A world mostly unchanged since start-up saves only its changed objects.
  - [ ] `snapshot-size-report` Report where a save's bytes go
    - Every capture returns sizes by root, type and field path, `nupp snapshot inspect FILE` prints them, and a test holds a fixture save to a byte budget. A durable type whose recorded fingerprint changes without a `serde.Migration` fails the build.
