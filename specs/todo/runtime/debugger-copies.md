---
category: Runtime
---

# Try a fix where a program failed

An agent evaluates an expression at a restorable stop or tries edits
from an earlier checkpoint. Each candidate runs in an isolated copy.

```text
eval(at = "game@120", expression = "player.health")
  40: integer

try(at = "game@140", before = "game@125+18", patches = [clamp, reorder],
    check = "player.health >= 0", verify = "native")
  clamp    tick 140 reached, check true, native matched
  reorder  failed again at combat.nupp:88, check unavailable
```

This spec builds [copies](../../design/runtime/debugger-design.md#copies) on
the [first release](debugger.md), whose runs, moments, disclosure levels and
server it extends.

## Requirements

- R1. A failure is restorable only when nothing the failing instruction does
  came before its error. A generated table decides that, never a person's
  list.
- R2. Resuming a restored failure raises the same error at the same place and
  runs each of its cleanups once. A copy never runs one that belongs to the
  original.
- R3. A copy changes nothing outside it, and reads nothing there but the
  project's own files. That covers files, the network, processes, devices and
  other programs, and holds while restoring, evaluating, replaying and cleaning
  up.
- R4. An answer from `eval` or `try` obeys the run's disclosure level, and an
  expression that reads a withheld value fails.
- R5. A copy that runs too long, or uses too much memory, ends, and its answer
  says so.
- R6. Code compiled for an ordinary program is the same bytes as before.
- R7. Select a safe activation point before the affected call. Verify
  the original prefix and replace compatible future calls atomically.
- R8. Compare isolated candidates against the same recorded inputs.
  Report missing evidence separately from a failed or successful check.
- R9. Verify candidates with native artifacts on compatible hosts
  without runtime code generation.

## Design

### Restorable stops

A failure report is taken after the failing instruction ran. That is enough to
read, and not to resume: `SetIdx` may have grown its table before it raised.
For each opcode, the generator of the runtime's handlers follows every path to
each raise and records whether a store, an allocation or a call came before
it. The table it writes, `runtime/core/raiseeffects.nupp`, has one row for each
raise of each opcode. Each execution mode follows the same raise rules, so one table
serves all of them, and a handler that changes regenerates it.

At a failure the runtime takes a snapshot as well as the report when all of
these hold:

- the raise's row says nothing came before it;
- no C function is on the stack;
- no error is already traveling and no cleanup has begun;
- no outside operation is pending. A failure can't wait for one to drain.

The snapshot keeps the failing frame at the instruction that raised. Resuming
it runs that instruction again, so it raises again unless something changed.
Otherwise the failure keeps its report, and `overview` says which condition
didn't hold, so an agent learns why `eval` is refused before it asks.

The snapshot goes to memory outside the heap, and from there to the run's
folder in slices. A policy's `capture` may make its descriptor on the heap, as
in any snapshot, and nothing else does. When one raises, when the heap is at
its limit, or when the snapshot is larger than the run may keep, the snapshot is
dropped and the report stays.

These snapshots are a debugging option, the only ones not taken at a
[capture point](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points).
They are off unless asked for: `run` takes them only with `restorable`, and
neither the server nor `nupp run --debug` sets it by default. Without it a
failure has its report alone, and `overview` says how to ask for the rest.

### The copy's process

Start a fresh process for each copy. Resolve the recorded semantic
revisions, schemas and resource policies independently of the original
machine. Check the integrity and compatibility of the local artifact
or verify the portable IR. A matching filename is insufficient. A
different executable digest is expected on another target.

1. Install restricted providers before reading any state, including
   during restore, candidate preparation and cleanup. Block live writes,
   devices, network and process creation. Close inherited handles and
   enter the platform sandbox where available.
2. Read only the declared project inputs for building an edit. During
   replay, even project reads, time, entropy and environment observations
   come from recorded providers. An unrecorded `eval` or rerun may read
   project files under the original restrictions. Keep the environment
   empty and use a private clock and entropy source there.
3. Restore through the [portable loader][restore].
   A missing definition, incompatible continuation or unavailable resource
   refuses the copy. Discard all partial state on failure.
4. Evaluate the expression or replay in isolation. Release only the
   copy's resources, even on error. No branch can publish live changes.

[restore]: ../../design/runtime/portable-snapshots.md#loading-a-save

A policy whose `prepare` needs the real thing, such as one that reopens a
file, gets the restricted answer. It either copes, as a read-only asset does,
or fails with the policy's name, and the copy is refused.

Both execution modes check foreign calls against
`runtime/provider/debugbindings.nupp` by library and symbol. Admit only
bindings implemented for debugging or known safe to repeat. Refuse a
call through an address read from memory. Reject an unsafe candidate
or a native artifact without the required provider checks.

### `eval`

The expression is compiled with the frame's variables in scope, by their debug
rows. A variable is a parameter of the compiled function, so the expression
reads what the row says and a variable that is `unavailable` is a compile
error that says so. It may call the program's functions. A frame number
chooses another frame, as in `state`.

`@unsafe` is refused by the checker, and `load` can't make a function that has
any. The value answers as `state` shows one, and what the expression printed
comes beside it.

### `try`

Expose `try` through the shared command, JSON and MCP schema. See
[patched replay](../../design/runtime/patched-replay.md) for the
algorithm. Each candidate is a named set of file edits against the
recorded project. The debugger never modifies the working tree.

| Input | Meaning | Default |
| --- | --- | --- |
| `at` | Failure or observation to investigate | Required |
| `patches` | One to eight independent candidates | Required |
| `before` | Earlier affected moment in this run | Automatic rewind |
| `until` | Logical completion to compare, such as a recorded tick | The boundary containing `at`, or program completion when applicable |
| `check` | Read-only expression at that boundary | Unchecked |
| `verify` | `native` requests a second run using prebuilt code | `none` |

Use `before` only with a recording. The moment must belong to the
same run and precede `at`. A branch can finish the interrupted tick
without a matching failure event. If the debugger cannot infer a common
boundary, require `until`. Never use an instruction count from the
original revision to locate a point in changed code.

Run at most two copies concurrently. Resolve the same target boundary
and input history for all candidates. Restrict `check` to names available
there. Withhold unavailable observations. Never turn an unavailable check
into a pass. The disclosure policy applies to differences, diagnostics,
checks and provider arguments. Reject access to withheld data. At
`structure` refuse expressions and keep values and output out of
comparisons.

Report `patched replay` or `rerun`, base and candidate revisions, rewind
and activation moments, whether the edit ran, last covered input,
boundary reached, first observed difference, effects, costs, outcome,
check and native verification separately. Output from a copy is data
for comparison. A provider refusal or timeout is an incomplete attempt.

A failure report can locate `at` without being resumable. With history,
restore an earlier checkpoint and replay to a legal reload point. Use
[hot reload](../../../docs/learn/projects/hot-reload.md#accepted-edits)
for compatible bodies on future calls. A changed type or incompatible
signature requires a separate migration or fresh run. Missing history
cannot silently select a later checkpoint. A fresh run has no verified
prefix.

### Limits

| | Limit |
| --- | --- |
| Time for one `eval` | 5 seconds |
| Time for each patch of a `try` | The run's own timeout |
| Memory of one copy | The snapshot's size and 512 MiB |
| Restorable failure snapshots a run keeps | 4, up to 1 GiB in all |

### Rejected alternatives

- **Evaluating in the failed process.** Its heap may be at its limit, and an
  expression can change what is being inspected.
- **`fork`.** It copies one thread of a process with several, isn't on
  Windows, and the copy holds the original's files and sockets.
- **Admitting a C function by its `@effects`.** The compiler records that
  declaration without proof.
- **Undoing the failing instruction's partial effects.** Each handler would
  need an undo that nothing else tests.
- **Changing a running frame's body for `try`.** The new body's slots and
  instructions needn't match the old frame's.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_copies_stops["copies-stops Snapshot a failure that can be resumed"]
    copies_raise_effects["copies-raise-effects Generate which raises come before any effect (R1, R6)"]
    copies_failure_snapshot["copies-failure-snapshot Take a snapshot at a clean failure (R1, R2)"]
    copies_resume_same["copies-resume-same Raise the same error on resuming (R2)"]
  end
  subgraph phase_copies_isolation["copies-isolation Keep a copy from reaching outside"]
    copies_providers["copies-providers Install restricted providers before the snapshot is read (R3)"]
    copies_bindings["copies-bindings Admit C functions by a list (R3)"]
    copies_limits["copies-limits End a copy that takes too much (R5)"]
  end
  subgraph phase_copies_operations["copies-operations Evaluate a restorable stop"]
    copies_eval["copies-eval Evaluate in a failed frame (R4)"]
  end
  subgraph phase_copies_patched_replay["copies-patched-replay Try edits against recorded inputs"]
    copies_try["copies-try Expose patched replay to people and agents (R3, R4, R8)"]
    copies_rewind["copies-rewind Find the activation point (R7)"]
    copies_compare["copies-compare Compare independent candidates (R2, R3, R5, R8)"]
    copies_native["copies-native Verify a candidate on a second host (R9)"]
    copies_measured["copies-measured Measure whether they help"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_snapshot_policies[["spec snapshot-policies"]]
  spec_debugger_history[["spec debugger-history"]]
  spec_native_code[["spec native-code"]]
  copies_raise_effects --> copies_failure_snapshot
  copies_failure_snapshot --> copies_resume_same
  copies_resume_same --> copies_providers
  copies_providers --> copies_bindings
  copies_bindings --> copies_limits
  copies_limits --> copies_eval
  copies_eval --> copies_try
  copies_try --> copies_rewind
  copies_rewind --> copies_compare
  copies_compare --> copies_native
  copies_native --> copies_measured
  spec_core_interpreter --> copies_failure_snapshot
  spec_snapshot_policies --> copies_providers
  spec_debugger_history --> copies_try
  spec_native_code --> copies_native
```
<!-- /task-graph -->

## Tasks

- [ ] `copies-stops` Snapshot a failure that can be resumed (**PHASE**)
  - [ ] `copies-raise-effects` Generate which raises come before any effect (R1, R6)
    - Every raise of every opcode has a row, the generated table is checked against the handlers in the author checks, and a handler with a store planted before its raise changes that row.
    - An in-process test makes each raise the table calls clean happen, over the conformance functions, and compares the heap and frames before the instruction and at the raise.
  - [ ] `copies-failure-snapshot` Take a snapshot at a clean failure (R1, R2)
    - Depends on spec: `core-interpreter`
    - A failure that meets every condition has a snapshot beside its report when the run asked for `restorable`, and one that breaks each condition in turn has a report alone that names the condition. A run that didn't ask takes no snapshot, and its report says how to ask.
    - Taking one runs only the restore policies' `capture`, whose descriptors are all it allocates on the program's heap. A `capture` that raises, and a heap at its limit, each leave the report and the error as they were.
  - [ ] `copies-resume-same` Raise the same error on resuming (R2)
    - Over the uncaught-error cases of `tests/core` that have snapshots, the resumed copy raises the same error at the same instruction, and its cleanups run once each in the original's order. The original's cleanups, counted in the original, run once too.
- [ ] `copies-isolation` Keep a copy from reaching outside (**PHASE**)
  - [ ] `copies-providers` Install restricted providers before the snapshot is read (R3)
    - Depends on spec: `snapshot-policies`
    - A copy of a program with an open file, a timer and a child process restores with none of the three touched outside, checked by watching the file, and the process table on each platform.
    - Hostile restore policies, cleanups and evaluated expressions that try to write a file, connect, start a process, read a file outside the project and read the environment each fail, on Linux, macOS and Windows.
  - [ ] `copies-bindings` Admit C functions by a list (R3)
    - A call of a binding off the list fails where the VM makes it, from the interpreter and from both native profiles, and so does a call through an address read from memory.
    - A test reads the list and finds each entry's reason and its test.
  - [ ] `copies-limits` End a copy that takes too much (R5)
    - An expression that never ends, one that allocates without end and a restore policy that never returns each end with an answer that says which limit it met, and leave no process on any platform.
- [ ] `copies-operations` Evaluate a restorable stop (**PHASE**)
  - [ ] `copies-eval` Evaluate in a failed frame (R4)
    - Door: one-way: adds `eval` to the MCP tools and `nupp debug`.
    - An expression reads locals, captures, struct fields and a `T?` that is nil, calls a function of the program, and changes a field that a second `eval` finds unchanged.
    - A withheld field read directly, through a function and through a copied reference fails. At `structure` the operation is refused.
- [ ] `copies-patched-replay` Try edits against recorded inputs (**PHASE**)
  - [ ] `copies-try` Expose patched replay to people and agents (R3, R4, R8)
    - Depends on spec: `debugger-history`
    - Door: one-way: adds `try` to the MCP tools and `nupp debug`.
    - Of three patches to a fixture, one passes the failure, one fails there again and one fails elsewhere, and each is told apart. A patch that changes a type is refused with the reload's message.
    - The CLI, JSON schema and MCP agree on every input, result and limit above. Reject a ninth candidate. Run at most two at a time. Distinguish a rerun from a replay. Keep withheld values out of the check, differences, errors and logs.
  - [ ] `copies-rewind` Find the activation point (R7)
    - Reproduce a failure at tick 140 caused by a write at 125. The function returned before the failure. Use the moment from `changed`, select checkpoint 120 over 130 and exercise the patched call. Repeat with a report-only failure, recursion, multiple writes, inlining and a parked caller.
    - Reproduce the failure in an unedited control. Compare its logical state at activation between checkpoints. If the failure cannot be reproduced, the result is inconclusive.
    - Check automatic search and an explicit earlier invocation. Reject a moment from another run. Report an evicted interval. Alter a prefix event and verify no replacement was published.
  - [ ] `copies-compare` Compare independent candidates (R2, R3, R5, R8)
    - A clamp changes health from -10 to 0 and passes the tick check. A candidate that skips the call, exits early, fails elsewhere, exhausts inputs, times out or fails the check cannot report success. Include an omitted and an unavailable check.
    - Change an output without a response and report the difference. A new request requiring an unrecorded result stops with the expected and requested operations. No attempt sends anything.
    - Attempt the edits in both orders. Check the original recording and other branches byte for byte for changes to their histories. Cancel during setup and during replay. All private claims drop once, pins release and the original remains replayable.
  - [ ] `copies-native` Verify a candidate on a second host (R9)
    - Depends on spec: `native-code`
    - Transfer an eligible recording from a native-only arm64 application to x86-64 and repeat in reverse. Verify the original prefix. Compare the edited IR branch with prebuilt development and release branches at the same tick. Neither native-only process links an interpreter or generates machine code.
    - Reject stale revisions and incompatible closures. Force a native mismatch, a missing artifact and a partial comparison. Distinguish each from a verified result. Report measured allocation deltas separately from logical results.
  - [ ] `copies-measured` Measure whether they help
    - The debugging tier of `evals/` runs with these operations and without them, and the record under `docs/evidence/` names each one that raised neither the fix rate nor lowered the cost, and what changes about it.
