---
category: Runtime
---

# Try a fix where a program failed

An agent evaluates an expression, or tries several patches, at the moment a
program failed. Each runs in a throwaway copy, so nothing it does reaches the
program, its files or the network:

```text
eval(at = "k7f2@1", expression = "state.score - limit")
  -4: integer

try(at = "k7f2@1", patches = [clamp, reorder])
  clamp    passed the failure, then ended: exit status 0
  reorder  failed again at score.nupp:88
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

`run` takes these snapshots only when asked with `restorable`, which the
server sets by default and a person's `nupp run --debug` doesn't.

### The copy's process

`eval` and `try` start a process from the same executable and image, named by
a digest in the run, and refuse when either has changed. It starts in this
order:

1. It installs restricted providers for files, the network, processes,
   devices, the clock and entropy. A read of a file in the project goes
   through, any other read and every write fail, and an environment variable
   reads as unset. Time and entropy continue from the snapshot's.
2. It takes away what it won't use: it closes inherited handles, and where the
   system has a sandbox for a process, enters it. The providers are what R3
   rests on, and the sandbox catches what they miss.
3. It reads the snapshot and runs the restore policies, under those providers.
4. It evaluates or resumes.

A policy whose `prepare` needs the real thing, such as one that reopens a
file, gets the restricted answer. It either copes, as a read-only asset does,
or fails with the policy's name, and the copy is refused.

A C function can be called when its binding is on the list of ones written or
known safe for debugging, checked where the VM makes the call. The list is
`runtime/provider/debugbindings.nupp`, by library and symbol: the runtime's own
pure ones at first. An address read from memory and called is refused.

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

A patch is a set of file edits. Each is applied through
[hot reload](../../../docs/learn/projects/hot-reload.md), so it changes the
bodies of functions and not types or a module's top level. One that changes
more is refused with the reload's own message.

A patched body runs from its next call. The frames on the stack run the old
one, and the failing one is on it, so `try` goes back to a moment before the
call of the outermost patched frame. In a run without a recording there is one
such moment, the start of the program, and `try` runs it again with the same
arguments and input, under the restricted providers. With
[history](debugger-history.md) it is the nearest snapshot before that call.

Up to 8 patches run, each in its own copy, two at a time. Each answers with
how it ended: it passed the failure's position and went on, failed there
again, failed elsewhere, or reached something the providers refuse. A
`check` expression, given with the patches, is evaluated at the end of each.

### Limits

| | Limit |
| --- | --- |
| Time for one `eval` | 5 seconds |
| Time for each patch of a `try` | The run's own timeout |
| Memory of one copy | The snapshot's size and 512 MiB |
| Snapshots a run keeps | 4, up to 1 GiB in all |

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
  subgraph phase_copies_operations["copies-operations Answer eval and try"]
    copies_eval["copies-eval Evaluate in a failed frame (R4)"]
    copies_try["copies-try Try patches from before the failure (R3, R4)"]
    copies_measured["copies-measured Measure whether they help"]
  end
  spec_core_interpreter[["spec core-interpreter"]]
  spec_snapshot_policies[["spec snapshot-policies"]]
  copies_raise_effects --> copies_failure_snapshot
  copies_failure_snapshot --> copies_resume_same
  copies_resume_same --> copies_providers
  copies_providers --> copies_bindings
  copies_bindings --> copies_limits
  copies_limits --> copies_eval
  copies_eval --> copies_try
  copies_try --> copies_measured
  spec_core_interpreter --> copies_failure_snapshot
  spec_snapshot_policies --> copies_providers
```
<!-- /task-graph -->

## Tasks

- [ ] `copies-stops` Snapshot a failure that can be resumed (**PHASE**)
  - [ ] `copies-raise-effects` Generate which raises come before any effect (R1, R6)
    - Every raise of every opcode has a row, the generated table is checked against the handlers in the author checks, and a handler with a store planted before its raise changes that row.
    - An in-process test makes each raise the table calls clean happen, over the conformance functions, and compares the heap and frames before the instruction and at the raise.
  - [ ] `copies-failure-snapshot` Take a snapshot at a clean failure (R1, R2)
    - Depends on spec: `core-interpreter`
    - A failure that meets every condition has a snapshot beside its report, and one that breaks each condition in turn has a report alone that names the condition.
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
- [ ] `copies-operations` Answer `eval` and `try` (**PHASE**)
  - [ ] `copies-eval` Evaluate in a failed frame (R4)
    - Door: one-way: adds `eval` to the MCP tools and `nupp debug`.
    - An expression reads locals, captures, struct fields and a `T?` that is nil, calls a function of the program, and changes a field that a second `eval` finds unchanged.
    - A withheld field read directly, through a function and through a copied reference fails. At `structure` the operation is refused.
  - [ ] `copies-try` Try patches from before the failure (R3, R4)
    - Door: one-way: adds `try` to the MCP tools and `nupp debug`.
    - Of three patches to a fixture, one passes the failure, one fails there again and one fails elsewhere, and each is told apart. A patch that changes a type is refused with the reload's message.
    - A patched program that would have sent a request answers that it was refused there.
  - [ ] `copies-measured` Measure whether they help
    - The debugging tier of `evals/` runs with these operations and without them, and the record under `docs/evidence/` names each one that raised neither the fix rate nor lowered the cost, and what changes about it.
