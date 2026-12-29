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

- R1. Replaying a recording gives the program's own state at every snapshot,
  in both execution modes, or stops at the first place it can't and says so.
- R2. A replay repeats no outside effect.
- R3. `changed` names the store that last changed what it was asked about. It
  skips part of a recording only where the program provably didn't store
  there.
- R4. An operation says when a recording can't answer: the change is older
  than the recording, or beyond a call that wasn't recorded.
- R5. Recording is off unless asked for, and a program that isn't recorded
  runs the code it runs today.
- R6. Withheld values reach no recording that outlives its run's process
  unencrypted, and no answer.

## Design

### A recording

A recording is a list of events in order, and a snapshot every so often. An
event has a number, which a moment names. Events are:

- what an outside operation gave the program;
- a message from another worker;
- a snapshot, a failure and a pause.

Task switches aren't events. They happen at a park or a checkpoint, in an
order that follows from the events. The scheduler's random order is off while
recording, and its seed is recorded where a program asks for it.

`run` takes `record`, and `nupp run --record` does the same for a person. The
program is compiled with [store marks](snapshot-cards.md#when-stores-mark).
Snapshots are the deltas and keyframes
[`snapshot-delta-capture`](snapshot-policies.md#tasks) makes. The first is at
the program's start. After that one is taken at the first event 100 ms of
running after the last, and not while a C function or a cleanup is on the
stack.

Some runtimes have no stores that mark: one built without clang, and any
runtime while it traces allocation sites. `record` is refused there before
the program starts, with that reason, and the program can still run without
it.

### What an outside operation gives

A result isn't all a call leaves behind. For each call to a provider, the
recording keeps:

- its results, or its error;
- every range of the program's memory it wrote, with the bytes;
- each handle it made, by an identity the replay gives a stand-in for;
- each callback it ran, in order with the memory writes, and what the callback
  was passed.

A provider declares these where it is bound. The wrapper that records them and
the one that replays them come from the one declaration, so they can't
disagree. A program's own C binding has none, and its first call ends exact
replay. The event says so, with the binding's name, and what comes before it
still replays.

Each worker has its own recording. To another worker's, its messages are
events.

### Replaying

A replay starts a [copy](debugger-copies.md#the-copys-process) at a snapshot
and feeds it events. An operation other than the one the recording has next,
or with other arguments, is a **divergence**: the replay stops there, and the
answer names both. At each snapshot the replay's state is compared with it, by
the hash the snapshot recorded.

`+N` in a moment counts the instructions the interpreter ran after the event.
Counting instructions costs too much to do while recording, so replay runs in
the interpreter and the count exists only there. That needs the interpreter
and both native profiles to agree on all a program can see. The differential
suites hold them to it, and the replay's comparison catches what they miss.

A collection can run at a different point in a replay. Weak references and
finalizers can see one, so a recording has the collection's place as an event
and a replay collects there and nowhere else. Both use one liveness table,
taken from verified IR, for what a frame still holds.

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

A recording is part of its run, and counts toward the run's space. It holds
the program's memory, so it can't leave out a withheld field the way a report
does: replay needs it. Snapshots and events are encrypted with a key that
lives in the server's process, or in the shell's for `nupp run --record`, and
isn't written. The recording ends with that process, and the run's reports
stay.

| | Limit |
| --- | --- |
| A recording on disk | 1 GiB, then the oldest snapshot and its events go |
| Time to replay for one answer | 10 seconds |

### Rejected alternatives

- **Recording each call's return value.** A read fills a buffer the program
  owns, and a replay without those bytes goes wrong later and silently.
- **Recording every store.** It costs a write to a log beside each store.
- **Hardware watchpoints.** There are four on most processors, they watch an
  address and not a path, and an object can move to another.
- **Running the program again without a recording.** The failure may not
  happen twice.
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
  history_divergence --> history_changed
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
    - Past its size a recording drops its oldest snapshot, and a moment before the new start answers that it is gone.
  - [ ] `history-withheld` Encrypt what a recording holds (R6)
    - A test searches the folder of a recorded run for a redacted field's bytes, and finds none while the program runs or after. A second server answers that the recording ended with its process.
- [ ] `history-replayed` Replay to the same state (**PHASE**)
  - [ ] `history-replay-matches` Match the original at every snapshot (R1, R2)
    - Depends on spec: `nupp-native-runtime`
    - The conformance programs and the game and server fixtures replay to the same state at every snapshot, when recorded in the interpreter and in both native profiles on `main` by then.
    - A collection, a weak reference it clears and a finalizer it runs happen at the same event in the replay.
    - A test counts each outside effect across the program and three replays, and finds each once.
  - [ ] `history-divergence` Stop where a replay goes wrong (R1, R4)
    - A replay with one event altered, and one of a program that reads memory it never wrote through `@unsafe`, each stop at the first difference and name it.
    - A program's own C binding ends exact replay at its first call, and a moment before the call still answers.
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
