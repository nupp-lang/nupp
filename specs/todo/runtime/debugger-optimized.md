---
category: Runtime
---

# Debug optimized code

A program built with [offline optimization](../compiler/optimizing-tier.md)
fails, pauses and is recorded like any other, and its code is the same whether
anyone may debug it or not. A report from it shows the same frames as one from
the interpreter. A variable that nothing reads again may be gone, and says so:

```text
state(at = "k7f2@1")
  0  apply  score.nupp:61
     points: integer = -14
     before: integer  gone, nothing reads it after line 58
  1  round  score.nupp:44   (inlined into frame 2's code)
```

This spec extends the [first release](debugger.md) to native builds, as
[ordinary code pays nothing](../../design/runtime/debugger-design.md#ordinary-code-pays-nothing)
requires.

## Requirements

- R1. Optimized code is the same bytes whether debugging was asked for or not.
  No check, spill, stored value or poll is added, and no register is kept, for
  a debugger.
- R2. A report from optimized code has every frame the program has, with
  inlined functions as frames of their own, at the instruction each was at.
- R3. A value shown is the one the interpreter would hold there. One the code
  does not have reads as `gone`, and is never guessed from another place.
- R4. Resume paused native code without switching execution modes.
- R5. Record logical live values so another supported host can replay
  the same program.

## Design

### Where a frame is whole

Compute liveness once from verified IR. For each call, raise or poll,
map logical values to registers, spills, constants or proven recipes.
Include inlined callers and cleanup state. A missing required value
fails verification. A dead variable reads as `gone`.

### A failure

Read each frame through its map before unwind reuses the storage.
Attribute each inlined call to its own source location. Report only
live data, even when a dead value happens to remain in a register.

### A stop

A pause uses an existing poll. Continue through a native resume entry.
A debug build can include additional statement stops selected at build
time. Breakpoints select available sites, including inlined copies.
Adding metadata alone leaves code and register allocation unchanged.

### Restorable stops and recordings

Serialize [logical state](../../design/runtime/portable-snapshots.md)
at a supported suspension point. An inspection-only location cannot
become a save by copying registers. Exact replay uses the recorded
revisions and observations. A native-only host can resume locally
without an interpreter.

For [patched replay](../../design/runtime/patched-replay.md), map an
inlined invocation to the physical caller that needs replacement.
Rewind before the affected caller if it still contains the old body.
Expose a common logical activation point across both profiles or refuse
the comparison. Inspect the first difference at a shared observation
point even if the edit removes the original instruction.

### Rejected alternatives

Generating replacement code at a breakpoint would require a runtime
compiler. Keeping dead values live for inspection would change retention.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_optimized_reports["optimized-reports Report a failure from optimized code"]
    optimized_liveness["optimized-liveness Take liveness from one table (R5)"]
    optimized_frames["optimized-frames Read frames through the code's own maps (R2, R3)"]
    optimized_code_unchanged["optimized-code-unchanged Hold optimized code to the bytes it has (R1)"]
  end
  subgraph phase_optimized_stops["optimized-stops Stop and record optimized code"]
    optimized_pause["optimized-pause Resume a native pause (R4)"]
    optimized_replay["optimized-replay Replay a recording made in optimized code (R5)"]
  end
  spec_optimizing_tier[["spec optimizing-tier"]]
  spec_debugger_live[["spec debugger-live"]]
  spec_debugger_history[["spec debugger-history"]]
  optimized_liveness --> optimized_frames
  optimized_frames --> optimized_code_unchanged
  optimized_code_unchanged --> optimized_pause
  optimized_pause --> optimized_replay
  spec_optimizing_tier --> optimized_liveness
  spec_debugger_live --> optimized_pause
  spec_debugger_history --> optimized_replay
```
<!-- /task-graph -->

## Tasks

- [ ] `optimized-reports` Report a failure from optimized code (**PHASE**)
  - [ ] `optimized-liveness` Take liveness from one table (R5)
    - Depends on spec: `optimizing-tier`
    - Unwind, snapshots, location maps and the report's writer read one table made from typed IR, and an in-process test finds each agrees with it at every safepoint of the conformance functions.
    - The table's size, and its cost in compile time, are recorded in the phase PR.
  - [ ] `optimized-frames` Read frames through the code's own maps (R2, R3)
    - Every uncaught-error case of `tests/core` run in optimized code reports the frames, instructions and values the interpreter reports, or `gone` where the table says the slot is dead.
    - A test poisons every register and slot that isn't live at each raise, and no report shows the poison.
    - A failure three inlined calls deep shows three frames, each at its own line.
  - [ ] `optimized-code-unchanged` Hold optimized code to the bytes it has (R1)
    - `debug-code-unchanged` compiles every conformance function and gate fixture in the release profile, with debugging asked for and not, and finds the same code, location maps and register assignments.
    - The phase PR records the same comparison between its merge base and its head.
- [ ] `optimized-stops` Stop and record optimized code (**PHASE**)
  - [ ] `optimized-pause` Resume a native pause (R4)
    - Depends on spec: `debugger-live`
    - A pause in an optimized loop stops at its next poll with every live variable, resumes natively without a linked interpreter and reaches the reference result.
    - A prebuilt breakpoint in a function inlined into two others stops in both. Removing it needs no code generation.
  - [ ] `optimized-replay` Replay a recording made in optimized code (R5)
    - Depends on spec: `debugger-history`
    - The frame and server fixtures recorded in optimized code replay in the interpreter to the same state at every snapshot, weak references among it.
    - Inline a patched call into two different callers and park one inside the affected region. Require an earlier boundary or refusal. A successful replay observes the edit through both callers, with no extra cleanup or stale entry.
