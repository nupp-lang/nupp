---
category: Runtime
---

# Say what last changed a value

An agent asks which line last changed a value, and what a few expressions were
each time a line ran. Both read a recording, so the program doesn't run again
in the agent's hands and nothing is stepped:

```text
changed(at = "k7f2@412", path = "state.score")
  k7f2@398+1207  score.nupp:61  10 -> -4
  in apply, called from round

trace(run = "k7f2", at = "score.nupp:61", show = ["points", "state.score"])
  k7f2@102+88     points = 5   state.score = 5
  k7f2@398+1207   points = -14 state.score = -4
```

This spec builds [history](../../design/runtime/debugger-design.md#history) on
the [first release](debugger.md).

## Requirements

- R1. Exact replay gives the original state at every snapshot,
  in both execution modes, or stops at the first place it can't and says so.
- R2. A replay repeats no outside effect.
- R3. `changed` names the store that last changed what it was asked about. It
  skips part of a recording only where the program provably didn't store
  there.
- R4. An operation says when a recording can't answer: the change is older
  than the recording, or beyond a call that wasn't recorded.
- R5. Recording is off unless asked for, and a program that isn't recorded
  runs the code it runs today.
- R6. Keep withheld data out of replies and exports. Protect local
  recording data with the process key.
- R7. Separate inputs from output comparisons and internal execution.
  Preserve an immutable recording across patched branches.
- R8. Support owner-authorized transfer of eligible recordings between
  compatible hosts. A local recording stays private by default.

## Design

### A recording

A recording identifies the original semantic revisions, source maps,
schemas, deterministic settings, provider contracts and logical worker
and resource identities. A checkpoint records its base and event cursor.
Record events in order with their logical boundaries and dependencies.

- Record environmental inputs, time, entropy, callbacks and worker
  deliveries. Link completions to the requests that caused them.
- Keep attempted outputs for comparison. Classify a pure output only
  when its provider guarantees no observable response or later dependency.
- Identify snapshots, tick boundaries, failures, pauses and code changes.
  A tick boundary is a
  [capture point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points)
  the program calls. State hashes are taken only with a snapshot there.
  An unavailable revision or unsupported observation marks a replay gap.
- Recompute ordinary internal state changes by executing the code. It has to
  give the [same results on every
  platform](../../design/runtime/portable-snapshots.md#the-same-results-on-every-platform).

Task switches aren't events. They happen at a park or a checkpoint, in an
order that follows from the events. The scheduler's random order is off while
recording, and its seed is recorded where a program asks for it.

`run` takes `record`, and `nupp run --record` does the same for a person. The
program is compiled with [store marks](snapshot-cards.md#when-stores-mark).
Snapshots are the deltas and keyframes
[`snapshot-delta-capture`](snapshot-policies.md#tasks) makes. The first is at
the program's start. After that one is taken at the first
[capture point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points)
the program calls 100 ms or more after the last. The recording never stops a
program anywhere else. A program that calls no capture point has only the
snapshot at its start, so every answer replays from there and takes longer the
later the moment is. When a replay of the whole run would pass the time limit
for one answer, `overview` says so up front and names `snapshot.point()` as the
fix.

A build without history support refuses `record` before starting.
Recording uses prebuilt marking entries or interpreter dispatch.
No compiler needs to be present in the application.

### What an outside operation gives

Record each provider call in causal order.

- Identify the provider, operation, arguments, occurrence and dependencies.
- Retain results or the error.
- Name each write by logical destination, bounds and values. Use byte
  ranges for byte buffers and portable schemas for typed data.
- Give each new handle an identity for the replay stand-in.
- Record callbacks and arguments in order with memory writes.

A provider declares these where it is bound. The wrapper that records them and
the one that replays them come from the one declaration, so they can't
disagree. A program's own C binding has none, and its first call ends exact
replay. The event says so, with the binding's name, and what comes before it
still replays.

Each worker has its own recording. Other workers appear as recorded
services. An edit inside a worker requires its own recording. A branch
cannot use a reply from another worker after changing the request.

### Replaying

Exact replay starts a [copy](debugger-copies.md#the-copys-process)
from an intact checkpoint. Check recorded revisions, settings and
provider versions first. Consume ordered events including worker
messages and host completions. Suppress real effects and reproduce
the recorded responses. Compare operations, arguments, output and
canonical state at the recorded boundaries. A missing, extra or
altered observation stops exact replay at the first mismatch.

At a failure, compare the replay with the failure's report: the position, the
frames and every value the report holds. A program with no snapshot but its
first still has its replay checked that way.

A native host can resume at a logical point. Instruction queries such
as `+N` count IR operations during direct interpretation of the recorded
revision. They require the optional interpreter on the debugger host.
Use common IR liveness, owner releases, weak observations and pending
cleanup in both modes. Compare logical state independently of addresses,
registers, allocation counters and physical reference counts.

### Patched branches

Pin the original checkpoint chain, code revisions and ordered events
while a branch reads them. Give each copy independent mutable state and
a cursor. Charge retained bases and private data to the applicable
budgets. Refuse an attempt that cannot retain its prefix. Release pins
on every exit. Keep every branch separate from the recorded run.

Follow exact replay to activation. Then apply the input rules in
[patched replay](../../design/runtime/patched-replay.md).
Compare outputs and state at common boundaries without requiring them
to equal the original. Validate a provider call and its dependencies
before applying any recorded result, callback, handle or buffer write.
A gap or unmatched request stops the branch. Report unused inputs and
the last boundary reached. Never run a real provider to fill a gap.

### `changed`

`changed` takes a path at a moment, or `object`, a path whose object's own
field is followed. A path is looked up again at each point in time:
`state.score` changes when `state` names another object.

The search goes back an interval at a time, an interval being what is between
two snapshots:

1. The path has a few dependencies: the variable, and the field of each
   object on the way.
2. An interval is skipped when none of its stores touched a dependency. The
   cards the interval's snapshot took prove it for objects. A variable's frame
   is always taken whole, so an interval in which the function that owns it
   ran is never skipped for it.
3. Any other interval is replayed once in the interpreter with a watch on the
   dependencies, and the last store that changed the value is the answer. With
   no change, the search goes on with the dependencies at the interval's start.
   A copy's objects have other addresses, so these are named by the identities
   the interval's first snapshot saved, which a restore keeps for each object.

A write is a reason to replay, never an answer. A card covers its neighbors,
and a buffer whose address C has seen counts as written in every interval. An
interval with no capture at its end, or with a full one, is always replayed.

A store of the value already there isn't a change, but is what `--stores`
lists. Comparing a snapshot with the next can't skip an interval, because a
value can go 0, 1, 0 in between.

The answer has the moment, the line, the values before and after, the frames
at the store and the dependency that changed. `state` takes its moment for
more. A search ends after 10 seconds with how far back it got and a moment to
go on from.

### `trace`

`trace` takes a line, or a function's entry, and up to 8 expressions. It
replays from the start or from `after`, and answers with the first 64 times the
line ran, and how to ask for more. An expression is evaluated as
[`eval`](debugger-copies.md#eval) evaluates one, and one that changes the
program, found by its marks, stops the trace with an error, because the rest
of the replay would be of another program.

### What a recording keeps

A recording counts toward its run's space. Replay may need withheld
fields. Encrypt local checkpoints, events and branch data with a key
held only by the recording process. On exit discard the key and local
recording. Keep only the permitted reports. Expire complete intervals
and their dependents together. Never leave a delta without its base.

A recording that is full and has no later snapshot to start from ends while
the program runs on. A failure after that still has its whole report. `overview`
says at which event the recording ended, and `changed` and `trace` answer the
same for a later moment instead of searching.

### Recording transfer

A portable save alone cannot reproduce later events. An owner can
explicitly authorize a bounded export for an approved debugger host.
A normal recording request or a call to `try` grants no export authority.
Keep the original disclosure ceiling. The recipient can narrow it.
Make the export while the owner still has the recording key. An
expired local recording cannot be recovered from a failure report.

Package a complete checkpoint, required deltas, events and dependencies
through the requested boundary, source identities, semantic manifest,
provider schemas, comparison hashes and coverage limits. Use logical
data throughout. Omit executable code and local handles. Resolve code
and matching sources separately on the receiving host.

Only recordings approved for transfer can leave the process. Refuse
withheld data, opaque values without an export policy, gaps and missing
bases. Never erase required values to make a recording transferable.
Treat all memory as sensitive even when field names look harmless.
Protect the bundle for its intended recipient with confidentiality and
integrity. Never export the local process key. Validate authority, size,
integrity, revisions and capabilities before restoring in an isolated
copy. No live connection or control permission travels with the bundle.

| | Limit |
| --- | --- |
| A recording on disk | 1 GiB, then the oldest snapshot and its events go. With no later snapshot to start from, the recording ends there |
| Time to replay for one answer | 10 seconds |

### Rejected alternatives

- **Recording each call's return value.** A read fills a buffer the program
  owns, and a replay without those bytes goes wrong later and silently.
- **A snapshot at any event, on a timer.** It captures a program in the middle
  of what it does. Only the program knows where it is between two steps.
- **Recording every store.** It costs a write to a log beside each store.
- **Hardware watchpoints.** There are four on most processors, they watch an
  address and not a path, and an object can move to another.
- **Calling a fresh run a replay.** Without recorded inputs the failure
  may never happen again.
- **Keeping recordings on by default.** Their cost isn't known. The last task
  measures it, and a person decides.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_history_recorded["history-recorded Record what a program was given"]
    history_provider_effects["history-provider-effects Declare every effect of a provider once (R1, R2)"]
    history_recording["history-recording Write events and snapshots in order (R1, R5)"]
    history_withheld["history-withheld Encrypt what a recording holds (R6)"]
  end
  subgraph phase_history_replayed["history-replayed Replay to the same state"]
    history_replay_matches["history-replay-matches Match the original at every snapshot (R1, R2)"]
    history_divergence["history-divergence Stop where a replay goes wrong (R1, R4)"]
  end
  subgraph phase_history_branches["history-branches Supply recordings for patched replay"]
    history_inputs["history-inputs Preserve ordered observations across branches (R2, R7)"]
    history_transfer["history-transfer Move authorized recordings (R6, R8)"]
  end
  subgraph phase_history_answers["history-answers Answer changed and trace"]
    history_changed["history-changed Find the store that changed a value (R3, R4)"]
    history_trace["history-trace Show expressions each time a line runs (R4)"]
  end
  subgraph phase_history_measured["history-measured Decide when recording is on"]
    history_measured["history-measured Decide when recording is on"]
  end
  spec_snapshot_cards[["spec snapshot-cards"]]
  spec_snapshot_policies[["spec snapshot-policies"]]
  spec_nupp_native_runtime[["spec nupp-native-runtime"]]
  history_provider_effects --> history_recording
  history_recording --> history_withheld
  history_withheld --> history_replay_matches
  history_replay_matches --> history_divergence
  history_divergence --> history_inputs
  history_inputs --> history_transfer
  history_transfer --> history_changed
  history_changed --> history_trace
  history_trace --> history_measured
  spec_snapshot_cards --> history_recording
  spec_snapshot_policies --> history_recording
  spec_nupp_native_runtime --> history_replay_matches
```
<!-- /task-graph -->

## Tasks

- [ ] `history-recorded` Record what a program was given (**PHASE**)
  - [ ] `history-provider-effects` Declare every effect of a provider once (R1, R2)
    - Each provider under `runtime/provider/` that reaches outside has a declaration, and an author check refuses one without.
    - For each, a test records a call that gives a result, one that fails and, where it has them, one that fills a buffer, makes a handle and calls back, and replays them to the same memory with the outside gone.
  - [ ] `history-recording` Write events and snapshots in order (R1, R5)
    - Depends on spec: `snapshot-cards`
    - Depends on spec: `snapshot-policies`
    - Door: one-way: adds `--record` to `nupp run` and `nupp test`, `record` to `run`, and the recording's format.
    - A recorded program's output, exit status and cleanup order are the ones it has unrecorded. An unrecorded one runs the bytes it ran at the phase PR's merge base.
    - Every snapshot after the first is at a capture point the program called. A program without one records and answers from its start alone.
    - A program without one whose replay would pass the time limit has an `overview` that says so and names `snapshot.point()`.
    - When its recording is full before it fails, the failure's report is whole, `overview` names the event at which the recording ended, and `changed` and `trace` answer that for a later moment without searching.
    - Past its size a recording drops its oldest snapshot, and a moment before the new start answers that it is gone.
  - [ ] `history-withheld` Encrypt what a recording holds (R6)
    - A test searches the folder of a recorded run for a redacted field's bytes, and finds none while the program runs or after. A second server answers that the recording ended with its process.
- [ ] `history-replayed` Replay to the same state (**PHASE**)
  - [ ] `history-replay-matches` Match the original at every snapshot (R1, R2)
    - Depends on spec: `nupp-native-runtime`
    - The conformance programs and the game and server fixtures replay to the same state at every snapshot, when recorded in the interpreter and in both native profiles on `main` by then.
    - A program that calls no capture point replays to the position, frames and values of its failure's report. A replay with a value altered on the way there stops at the failure and names the difference.
    - The last owner release, weak invalidation and pending cleanup agree at logical boundaries across hosts and profiles with different storage layouts. No collector event is required.
    - A test counts each outside effect across the program and three replays, and finds each once.
  - [ ] `history-divergence` Stop where a replay goes wrong (R1, R4)
    - A replay with one event altered, and one of a program that reads memory it never wrote through `@unsafe`, each stop at the first difference and name it.
    - A program's own C binding ends exact replay at its first call, and a moment before the call still answers.
- [ ] `history-branches` Supply recordings for patched replay (**PHASE**)
  - [ ] `history-inputs` Preserve ordered observations across branches (R2, R7)
    - Exercise an independent input, a pure notification, a socket write with a result, a worker response, a clock read and a callback that fills a buffer. Check logical IDs and ranges across both targets.
    - Withhold, reorder and change a request. Never consume a later response, reuse a cancelled handle or apply a partial write. A skipped independent output is a difference only after activation. The same change during exact replay stops it.
    - Force eviction while two branches read a shared delta chain. Check cursors, accounting, pin release on failure and independent cleanup.
  - [ ] `history-transfer` Move authorized recordings (R6, R8)
    - Door: one-way: the recording bundle carries portable state and events beyond the recording process.
    - Import an authorized fixture on a compatible host with different machine bytes. Verify every retained checkpoint and the disclosure ceiling. The original local key stays private and expires normally.
    - Refuse an unauthorized export, a withheld field, an opaque provider, a missing base, a wrong recipient and a modified bundle. No failed import runs code, invokes a provider or publishes state.
- [ ] `history-answers` Answer `changed` and `trace` (**PHASE**)
  - [ ] `history-changed` Find the store that changed a value (R3, R4)
    - Door: one-way: adds `changed` to the MCP tools and `nupp debug`.
    - Over random programs that store to fields, elements, captured variables and locals, the answer matches an interpreter that checks the value after every store. Cases include 0, 1, 0 in one interval, a path whose object is replaced, a value moved by `table.remove` and a store made by a native library function.
    - The test plants an index that skips an interval it shouldn't, and fails.
    - An answer past the recording's start and one past an unrecorded call each say so.
  - [ ] `history-trace` Show expressions each time a line runs (R4)
    - Door: one-way: adds `trace` to the MCP tools and `nupp debug`.
    - A line that runs 1,000 times answers in pages of 64 whose moments `state` takes, and an expression that changes the program is refused with where it did.
- [ ] `history-measured` Decide when recording is on (**PHASE**)
  - The frame and server fixtures run with recording off and on in each execution mode, and the record under `docs/evidence/` gives throughput, p99, p999, the longest frame and bytes per second for each.
  - The debugging tier of `evals/` runs with these operations and without them, and the record names each one that raised neither the fix rate nor lowered the cost.
  - (**MANUAL**) The project's owner decides from that record whether `nupp mcp` records the runs it starts by default.
