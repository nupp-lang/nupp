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

The one thing a program adds is where it can be captured: a call to a [capture
point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points),
such as at the end of each frame.

## Requirements

- Capture a program only at a point it calls, never in the middle of
  anything. Captures add nothing to the cost of an ordinary run.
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
- Require durable saves to cross processor, operating system, build profile
  and execution mode given compatible definitions and resource policies.

## Design

The [portable snapshot contract](../../design/runtime/portable-snapshots.md)
governs durable saves, including saves exported from local rewind history.
Keep page layouts and card numbers private. No restore requires a JIT or
the executor that produced the save.

A debugger branch preserves logical identities for comparison and uses
private resource stand-ins. It has no live credentials or authority.
A live game fork has separate identity and resource rules. See
[patched replay](../../design/runtime/portable-snapshots.md#patched-replay)
for the boundary between restoring a save and editing a copy.

`snapshot-dirty-tracking` and `snapshot-delta-capture` build on
[snapshot cards](snapshot-cards.md), which marks what each store changes.
They need no collector state.

The [runtime policy design](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design)
covers [capturability](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capturability),
[restore policies](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-policies),
[values without a source](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#values-without-a-source),
[foreign data](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#foreign-data),
[pending operations](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#pending-operations),
[restore modes](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-modes)
and [local encoding costs](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#encoding-and-size).
This spec builds them on the snapshot coverage the
[native runtime plan](nupp-native-runtime/nupp-native-runtime.md#tasks)
extends in `graph-snapshots` and `event-loop-restore`. Bounded history and
rewind stay in that plan's `snapshot-history`. Both plans depend on
[stable snapshot identity](../../done/runtime/snapshot-identity.md#design).

Each policy, report and diagnostic lands with the generated reference and
the [library inventory](../../design/standard-library/nupp-library-inventory.md)
updated together. Self-hosted sources use a policy form only once the pinned
seed understands it.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_snapshot_policy_model["snapshot-policy-model Check captures against restore policies"]
    snapshot_policy_declarations["snapshot-policy-declarations Resolve restore policies apart from their types"]
    snapshot_capturability["snapshot-capturability Refuse captures no policy covers"]
    snapshot_prepare_effects["snapshot-prepare-effects Hold preparation to reversible effects"]
  end
  subgraph phase_snapshot_deltas["snapshot-deltas Capture each frame as a delta"]
    snapshot_full_baseline["snapshot-full-baseline Measure full captures at 60 Hz"]
    snapshot_runtime_bindings["snapshot-runtime-bindings Keep the runtime's own state out of captures"]
    snapshot_dirty_tracking["snapshot-dirty-tracking Track changed objects for deltas"]
    snapshot_delta_capture["snapshot-delta-capture Capture deltas and build keyframes off the game thread"]
  end
  subgraph phase_snapshot_provider_policies["snapshot-provider-policies Ship the standard library's policies"]
    snapshot_host_resources["snapshot-host-resources Move files, timers and processes onto policies"]
    snapshot_gpu_origins["snapshot-gpu-origins Rebuild GPU resources from recorded origins"]
    snapshot_foreign_data["snapshot-foreign-data Capture native data by layout"]
    snapshot_c_structs["snapshot-c-structs Capture cdef struct values by layout"]
  end
  subgraph phase_snapshot_live_operations["snapshot-live-operations Drain operations and fork safely"]
    snapshot_drain["snapshot-drain Drain external operations within a deadline"]
    snapshot_restore_modes["snapshot-restore-modes Resume or fork a captured game"]
  end
  subgraph phase_snapshot_compact_saves["snapshot-compact-saves Keep durable saves small and accounted for"]
    snapshot_typed_encoding["snapshot-typed-encoding Encode saves by schema and type"]
    snapshot_startup_base["snapshot-startup-base Save only what changed since start-up"]
    snapshot_size_report["snapshot-size-report Report where a save's bytes go"]
    snapshot_schema_fingerprints["snapshot-schema-fingerprints Require a migration for a changed durable type"]
  end
  subgraph phase_snapshot_loaded_code["snapshot-loaded-code Save what code loaded at run time makes"]
    snapshot_chunk_types["snapshot-chunk-types Save records that loaded chunks declare whatever the collector has done"]
    snapshot_entry_types["snapshot-entry-types Restore types a program's first module declares without running it again"]
    snapshot_runtime_names["snapshot-runtime-names Name the same runtime functions whenever nupp.vm loads"]
  end
  subgraph phase_snapshot_coroutines["snapshot-coroutines Capture what a task's own coroutines wait for"]
    snapshot_coroutine_waits["snapshot-coroutine-waits Count the waits of a task's own coroutines"]
  end
  subgraph phase_snapshot_points["snapshot-points Capture only where a program says"]
    snapshot_capture_point["snapshot-capture-point Capture a game at its next capture point"]
    snapshot_run_on_deletion["snapshot-run-on-deletion Delete the run-on code and the change guards"]
    snapshot_zero_cost["snapshot-zero-cost Hold ordinary code to no cost for captures"]
  end
  subgraph phase_snapshot_portability["snapshot-portability Exchange durable saves across platforms"]
    snapshot_portable_wire["snapshot-portable-wire Encode logical identities and continuations"]
    snapshot_portable_history["snapshot-portable-history Export any retained checkpoint"]
    snapshot_same_results["snapshot-same-results Compute the same bits on every platform"]
    snapshot_portable_matrix["snapshot-portable-matrix Verify cross-host resumption"]
  end
  spec_snapshot_identity[["spec snapshot-identity"]]
  spec_snapshot_cards[["spec snapshot-cards"]]
  spec_native_code[["spec native-code"]]
  snapshot_policy_declarations --> snapshot_capturability
  snapshot_capturability --> snapshot_prepare_effects
  snapshot_prepare_effects --> snapshot_full_baseline
  snapshot_full_baseline --> snapshot_runtime_bindings
  snapshot_runtime_bindings --> snapshot_dirty_tracking
  snapshot_dirty_tracking --> snapshot_delta_capture
  snapshot_delta_capture --> snapshot_host_resources
  snapshot_delta_capture --> snapshot_gpu_origins
  snapshot_delta_capture --> snapshot_foreign_data
  snapshot_delta_capture --> snapshot_c_structs
  snapshot_host_resources --> snapshot_drain
  snapshot_gpu_origins --> snapshot_drain
  snapshot_foreign_data --> snapshot_drain
  snapshot_c_structs --> snapshot_drain
  snapshot_drain --> snapshot_restore_modes
  snapshot_restore_modes --> snapshot_typed_encoding
  snapshot_typed_encoding --> snapshot_startup_base
  snapshot_startup_base --> snapshot_size_report
  snapshot_size_report --> snapshot_schema_fingerprints
  snapshot_schema_fingerprints --> snapshot_chunk_types
  snapshot_schema_fingerprints --> snapshot_entry_types
  snapshot_schema_fingerprints --> snapshot_runtime_names
  snapshot_chunk_types --> snapshot_coroutine_waits
  snapshot_entry_types --> snapshot_coroutine_waits
  snapshot_runtime_names --> snapshot_coroutine_waits
  snapshot_coroutine_waits --> snapshot_capture_point
  snapshot_capture_point --> snapshot_run_on_deletion
  snapshot_run_on_deletion --> snapshot_zero_cost
  snapshot_zero_cost --> snapshot_portable_wire
  snapshot_portable_wire --> snapshot_portable_history
  snapshot_portable_history --> snapshot_same_results
  snapshot_same_results --> snapshot_portable_matrix
  spec_snapshot_identity --> snapshot_policy_declarations
  spec_snapshot_identity --> snapshot_dirty_tracking
  spec_snapshot_cards --> snapshot_dirty_tracking
  spec_native_code --> snapshot_portable_matrix
```
<!-- /task-graph -->

## Tasks

- [x] `snapshot-policy-model` Check captures against restore policies (**PHASE**)
  - [x] `snapshot-policy-declarations` Resolve restore policies apart from their types
    - Depends on spec: `snapshot-identity`
    - Door: one-way: providers write `nupp.snapshot.policy` with a public `nupp.snapshot.RestoreContext`.
    - The checker resolves a policy by type identity, refuses a second policy and a policy outside the type's package or binding package, and orders preparation by descriptor references. In-process tests cover a policy for a standard and a user type, both refusals, and a descriptor captured as ordinary data.
  - [x] `snapshot-capturability` Refuse captures no policy covers
    - Door: one-way: uncovered captures stop compiling and the checker adds the `snapshot-field-override` lint.
    - A capture reaching an uncovered type reports its field path, type and owning package. The same capture through `any` fails at save time with the same path. The `snapshot-field-override` lint reports a field-level override. Plain records, closures, coroutines and known-layout `cdef` values need no code.
  - [x] `snapshot-prepare-effects` Hold preparation to reversible effects
    - A policy whose `prepare` writes a file, sends a request or spawns a process fails its effect contract. A proven non-truncating reopen, reading and allocating pass. Opens in truncating or unknown modes and calls with unknown external effects fail. A host refers to a game by named roots, and a test shows a retired game's objects are unusable after publication.
- [ ] `snapshot-deltas` Capture each frame as a delta (**PHASE**)
  - [x] `snapshot-full-baseline` Measure full captures at 60 Hz
    - The 10,000-entity fixture with globals and suspended scripts reports p50, p99 and max pause and bytes per capture for full interpreted captures. The report sets the targets the following tasks are measured against. No running game holds compiled code until guest compilation lands, and files move onto policies in `snapshot-host-resources`, so the compiled tier and resource policies join the fixture then.
  - [x] `snapshot-runtime-bindings` Keep the runtime's own state out of captures
    - A game with dozens of suspended scripts, or with coroutines that call `os.getenv`, is refused a capture after some frames, because capture reaches the runtime's stdin. A supervised game with 200 suspended scripts that call `os.getenv` captures after each of 600 frames, and the baseline fixture runs with 200 scripts.
  - [ ] `snapshot-dirty-tracking` Track changed objects for deltas
    - Depends on spec: `snapshot-identity`
    - Depends on spec: `snapshot-cards`
    - In a recording build, stores mark changed objects on snapshot cards while history is enabled. An ordinary build refuses to record. A failed capture makes the next one a full one. Large buffers record 4 KiB dirty ranges, and the release path reports retired IDs. A randomized test shows typed, SIMD, native and reference writes all reach the delta in both native profiles and the interpreter.
  - [ ] `snapshot-delta-capture` Capture deltas and build keyframes off the game thread
    - Door: one-way: history segments become keyframes plus deltas.
    - A delta capture writes only dirty objects, changed roots, task frames and scheduler state on the game thread. Within an identity epoch, later keyframes are built on a background thread from the previous keyframe and its deltas, and are the bytes an ordinary capture would have been. A capture the native walk cannot record is a whole checkpoint, and the next one is a full one.
    - If the per-slot design wins, force rollover and verify that a new keyframe precedes the next delta. A retained branch and start-up base still resolve the old IDs.
    - A restore answers which saved identity each restored object had, so a debugger can match an object of a replay to the marks of its recording. An in-process test restores a chain and finds every object of the last capture under its own identity.
    - A numeric column changing from 0 to 1 and back to 0 between keyframes restores as 0. Both history representations must match independent full captures over the same ticks under the same byte budget. The second implementation to land runs the joint comparison.
    - A randomized test shows a restored delta chain equals an independent full capture after mutation, allocation, replacement and last release. Workers capture their own deltas at one capture point. The fixture reports its p99 and maximum pause with keyframes included, against eventual targets of 2 ms and 5 ms.
- [x] `snapshot-provider-policies` Ship the standard library's policies (**PARALLEL**) (**PHASE**)
  - [x] `snapshot-host-resources` Move files, timers and processes onto policies
    - Files reopen without truncation and check identity, timers re-arm from their deadlines, and processes fail or respawn as their policy says, all through `nupp.snapshot.policy`. An idle socket fails on first use after restore without reconnecting. A read-only reopen helper in another module passes the `prepare` check. The full-capture baseline fixture holds an open asset file. Existing graph snapshot coverage passes unchanged.
  - [x] `snapshot-gpu-origins` Rebuild GPU resources from recorded origins
    - Door: one-way: `nupp.snapshot.recompute`, `nupp.snapshot.readback` and `nupp.snapshot.lose` choose a public per-value policy.
    - The GPU provider records an asset or source value per buffer, texture and shader at creation. `nupp.snapshot.recompute`, `readback` and `lose` choose per value. A storage buffer defaults to readback. Tests restore each origin and strategy, and a recipe reads another restored buffer. No public texture type exists yet; the spec that adds one adds its policy.
  - [x] `snapshot-foreign-data` Capture native data by layout
    - Owned allocations copy by layout and remap typed pointer fields. An untyped pointer or opaque handle is refused unless its binding declares a policy. The SQLite binding restores through `sqlite3_serialize`.
  - [x] `snapshot-c-structs` Capture `cdef struct` values by layout
    - Compiling erases a `cdef struct`, so a save refuses one that isn't a field of a `struct`, though the checker admits it. Give its values their declaration at run time, as `struct` values have. A test saves and restores one through a typed field and through `any`.
- [x] `snapshot-live-operations` Drain operations and fork safely (**PHASE**)
  - [x] `snapshot-drain` Drain external operations within a deadline
    - Door: one-way: `nupp.snapshot.capture`, its `drain` and `ontimeout` options and `nupp.snapshot.atomic` become public.
    - New external operations outside an admitted atomic section park while a capture drains. Local file operations must finish before capture. At the deadline `"abort"` captures nothing and reports each request with where it started, and `"capture"` fails each caller with "interrupted by restore" after a restore. No test observes a request sent twice. A drain between two writes in `nupp.snapshot.atomic` lets the second write finish. If the section or a file operation misses the deadline, neither timeout mode takes a snapshot, and parked callers resume. History captures do not drain.
  - [x] `snapshot-restore-modes` Resume or fork a captured game
    - Door: one-way: resume and fork expose different identity and clock guarantees.
    - A resume restores `math.Random` streams and identities exactly. A fork draws cryptographic randomness and UUIDs afresh, carries no TLS session state and tells each restore policy to regenerate its identity, and a provider that cannot regenerate refuses it. Both report the wall-clock jump and changed host facts.
- [x] `snapshot-compact-saves` Keep durable saves small and accounted for (**PHASE**)
  - [x] `snapshot-typed-encoding` Encode saves by schema and type
    - Door: one-way: changes the one current save format.
    - Each durable type's schema appears once. Objects carry a type index and ordered values, integers and references are variable-length, strings share one table, numeric arrays are columns with delta-encoded integers, and the outer framing compresses through `bytes.compress`. A fixture shows the size against the current format.
  - [x] `snapshot-startup-base` Save only what changed since start-up
    - Door: one-way: expose `nupp.snapshot.base` and the `base` option of a save and a load.
    - A save references objects unchanged since start-up instead of storing them, and restores in a fresh process of the same build. A world mostly unchanged since start-up saves only its changed objects.
  - [x] `snapshot-size-report` Report where a save's bytes go
    - Door: one-way: expose `nupp.snapshot.SizeReport` and `nupp snapshot inspect FILE`.
    - `nupp.snapshot.sizes` gives a save's sizes by root, type and field path, `nupp snapshot inspect FILE` prints them, and a test holds a fixture save to a byte budget.
  - [x] `snapshot-schema-fingerprints` Require a migration for a changed durable type
    - Door: one-way: the project records each durable type's fingerprint in a file it commits.
    - A durable type whose recorded fingerprint changes without a `serde.Migration` fails the build.
- [ ] `snapshot-loaded-code` Save what code loaded at run time makes (**PARALLEL**) (**PHASE**)
  - [x] `snapshot-chunk-types` Save records that loaded chunks declare whatever the collector has done
    - Every chunk `load` compiles is checked as the module `nupp.chunk`, so the first record of each has the same declaration key. The runtime therefore holds their types weakly, and a save of such a record loads only while something else holds its type. Two chunks' types can also make a key ambiguous.
    - Give each chunk's declarations keys of their own, and hold their types as a program's are held without growing each time a program loads the same text. A test saves a record a chunk declared, drops the chunk, collects and loads the save. Another saves records two chunks declared at the same place, and a third loads one text many times in bounded memory.
  - [ ] `snapshot-entry-types` Restore types a program's first module declares without running it again
    - A game's instance loads the module that declares a type or a restore policy its checkpoint needs, from the program's image alone. For the program's first module that runs its body again, up to where it starts a game, which `nupp.vm.spawn` then refuses. What the body did before that, such as printing, happens twice.
    - Restore such a type without running the module, for example by saving the type itself with the values. A test starts a game holding a record its program's first module declares, and the module's output appears once.
  - [x] `snapshot-runtime-names` Name the same runtime functions whenever `nupp.vm` loads
    - A checkpoint names the runtime's functions and variables that it finds from the scheduler, as `nupp.vm` loads and again as a game's instance starts. A program that ran before it loaded `nupp.vm` can have put functions of its own in reach. The game's instance then answers with what it has, and the program saves the game again naming only that. A test puts a function in reach, loads `nupp.vm`, and starts, captures and forks a game.
    - Lua's loaders are named like the other libraries, and an instance loads their module when a save names one. The test's game keeps `load` in a variable across the capture.
- [ ] `snapshot-coroutines` Capture what a task's own coroutines wait for (**PARALLEL**) (**PHASE**)
  - [ ] `snapshot-coroutine-waits` Count the waits of a task's own coroutines
    - A wait made by a coroutine that a task created with `coroutine.create` is in no list a capture reads while the task waits for something else, so a capture can leave it out and the restored coroutine never wakes. List it, await it and interrupt it as a task's own wait is, and drop the warning from the guide. A test captures a game in which a task sleeps while a coroutine it resumed waits for a stream and for a request.
- [ ] `snapshot-points` Capture only where a program says (**PHASE**)
  - [ ] `snapshot-capture-point` Capture a game at its next capture point
    - Door: one-way: `nupp.snapshot.point()` becomes public.
    - Door: one-way: a game that calls no capture point can't be captured, where today any game can.
    - `capture`, `record` and a drain see the game only at a [capture point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points) or at its start. In-process tests stop a game's slices inside library functions and at loop polls, and find every capture made at the point.
    - A game with no point fails the capture at its deadline, the report says that none was reached, and the game runs on unchanged. A point called inside `nupp.snapshot.atomic` or a cleanup raises, and `@nosuspend` refuses it.
    - A task waiting where no save can resume it makes the capture try the next point, and the error at the deadline names the task. The baseline fixture, the guide and the examples call a point each frame.
  - [ ] `snapshot-run-on-deletion` Delete the run-on code and the change guards
    - Nothing steps a game to find a place it can be saved: `settled` and its list of passing refusals are gone from `nupp.runtime.provider.coregames`.
    - `nupp.runtime.operations` has no `change` or `changed`, and the scheduler and libraries change their lists without them. A randomized test captures games at their points while tasks start, wait, are cancelled and finish, and restores each.
  - [ ] `snapshot-zero-cost` Hold ordinary code to no cost for captures
    - An in-process test compiles the same functions in programs with and without a capture point elsewhere, and finds the same typed IR and native code. A `@nosuspend` function has no map for captures.
    - With no request waiting, a capture point runs one load and one branch.

- [ ] `snapshot-portability` Exchange durable saves across platforms (**PHASE**)
  - [ ] `snapshot-portable-wire` Encode logical identities and continuations
    - Door: one-way: the durable snapshot schema is a public compatibility boundary.
    - Verify fixed widths, numeric bits, field IDs, closures, interior views, repeated references, owner groups, pending results and cleanup. Two loads preserve internal sharing and isolate their mutations.
    - Reject malformed lengths, bad continuation types, missing code, unrepresentable fields and unavailable resources before publication. Unwind partial preparation without altering the running world.
    - Capture the [index builder](../../design/compiler/portable-ir-examples.md#continuations) after registration. Restore each outcome in a fresh world. Reject a missing source owner, forged initialized field, duplicate delivery or stale continuation. Compare cleanup and wait counts across targets.
  - [ ] `snapshot-portable-history` Export any retained checkpoint
    - Restore a keyframe and deltas on another architecture after page reuse and release of the original live owners. Reject a mismatched base. Compare each state and subsequent event with a full save.
    - Restore with type, field, function and continuation IDs renumbered in an equivalent artifact. Check shared references and resume through the destination's bindings with the original mapping gone. Reject a reused numeric ID bound to an incompatible definition.
  - [ ] `snapshot-same-results` Compute the same bits on every platform
    - Door: one-way: `tostring` of a table, function or coroutine prints a number in place of an address.
    - An object printed before a save prints the same number after it is restored in a fresh process on another platform. An object first printed after the restore gets the next number, and no number is used twice. The program's text holds no address, in errors and `string.format` too.
    - Each math function gives the same bits for a fixed list of arguments on arm64 and x86-64, on Windows, macOS and Linux, interpreted and native, and folded at compile time. The list has special values, arguments that are hard to round and large arguments of `sin` and `cos`. The runtime imports no math function from C's library.
    - Measure each math function's error and time against the platform's library and record both.
    - Reading and writing numbers as text gives the same bytes on every platform, over random bit patterns, NaN, infinity and every float conversion of `string.format`.
    - A recording that covers each row of the [list of differences](../../design/runtime/portable-snapshots.md#the-same-results-on-every-platform) replays exactly on another platform, or stops and names the row.
  - [ ] `snapshot-portable-matrix` Verify cross-host resumption
    - Depends on spec: `native-code`
    - Run the [matrix](../../design/runtime/portable-snapshots.md#acceptance-matrix) on real ARM64 and x86-64 hosts across operating systems. Include native-only packages, both directions with the interpreter, different build profiles, changed revisions with migration and a missing plugin. Verify cancellation and no repeated I/O. Check exact replay on the original semantic revision only. A migrated save starts its own history.
    - A new artifact with matching logical definitions can resume the original. Refuse a changed continuation without migration. An attempted patch cannot bypass that refusal. Transfer a save without events and verify that it makes no claim about later inputs.
