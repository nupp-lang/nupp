---
category: Runtime
---

# Debug optimized code

A program running in the [optimizing tier](../compiler/optimizing-tier.md)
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

This spec extends the [first release](debugger.md) to that tier, as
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
- R4. A pause stops at a frame that can go on in another tier.
- R5. Every tier keeps the same variables at the same instruction, so a
  recording made in one replays in another.

## Design

### Where a frame is whole

Optimized code keeps a frame's values in registers and spill slots, and the
frame itself is out of date. It is written out in full in these places, all of
which exist for the program's own sake:

| Place | What is written out |
| --- | --- |
| A failed guard | Every slot live at the instruction, which then runs again in a lower tier |
| A raise | What landing needs: every slot live into a handler or a cleanup, and the instruction |
| A call and a safepoint | References the collector needs, by the safepoint's map |

[Leaving compiled code](../compiler/optimizing-tier.md#speculation-and-recovery)
defines the first. A debugger reads from these places and asks for no others.

### A failure

At a raise, the failing frame is written out as its exit map says. Each frame
beneath is at a call, whose safepoint map names where the values live across
the call are. The report's writer reads those maps, so it finds what the code
kept and nothing else.

What the code kept is what the program can still read: values live after the
instruction. A variable whose last use is past has no place. The debug rows say
where a variable is in the interpreter's slots. The one liveness table, taken
from the bytecode, says whether the slot is still live, so a slot that holds
an older value is never shown:

| The row says | The table says | Shown as |
| --- | --- | --- |
| A slot | Live, and the map has it | Its value |
| A slot | Live, and the map lacks it | `unavailable`, and a failed check in tests |
| A slot | Dead | `gone`, with the line of its last use |
| A constant | Either | The constant |

In the interpreter and in stitched code a dead slot still holds its value, and
the report shows it, marked as past its last use. Only optimized code loses
it, so an answer says which tier a frame was in.

An inlined call has a frame in the exit map, with its function and
instruction. The report gives it as a frame, and names the one whose code it
was in.

### A stop

A pause finds an optimized frame at its next poll. The frame is written out as
at a failed guard, and goes on in stitched code or the interpreter, where a
breakpoint and a step mean what they do there. A breakpoint set in a function
retires its optimized code, and that of every function it was inlined into, as
[invalidation](../compiler/optimizing-tier.md#tasks) does for any other
reason. The function is compiled again once it has no breakpoint.

### Restorable stops and recordings

An operation that fails before any effect raises in the interpreter's own
handler, reached through a failed guard, so
[restorable stops](debugger-copies.md#restorable-stops) need nothing more here.
A raise in optimized code past that point has a report alone.

A snapshot leaves out dead variables in every tier, by the table above. A
replay in the interpreter then agrees with a recording made in optimized code
about what each frame holds, which references keep an object alive, and when a
weak one is cleared.

### Rejected alternatives

- **A debug mode of the compiler.** The program being debugged wouldn't be the
  one that failed.
- **Keeping every variable alive to its scope's end.** It costs registers and
  spills in every loop, and keeps objects from the collector.
- **Recomputing a lost value from others.** The computation can be wrong in a
  way nothing checks, and R3 rules out a guess.
- **Stopping optimized code at any instruction.** It would need a map for each
  one, where guards and calls already have theirs.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_optimized_reports["optimized-reports Report a failure from optimized code"]
    optimized_liveness["optimized-liveness Take liveness from one table (R5)"]
    optimized_frames["optimized-frames Read frames through the code's own maps (R2, R3)"]
    optimized_code_unchanged["optimized-code-unchanged Hold optimized code to the bytes it has (R1)"]
  end
  subgraph phase_optimized_stops["optimized-stops Stop and record optimized code"]
    optimized_pause["optimized-pause Leave for another tier at a pause (R4)"]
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
    - The collector, snapshots, exit maps and the report's writer read one table made from the bytecode, and an in-process test finds each agrees with it at every safepoint of the conformance functions.
    - The table's size, and its cost in compile time, are recorded in the phase PR.
  - [ ] `optimized-frames` Read frames through the code's own maps (R2, R3)
    - Every uncaught-error case of `tests/core` run in optimized code reports the frames, instructions and values the interpreter reports, or `gone` where the table says the slot is dead.
    - A test poisons every register and slot that isn't live at each raise, and no report shows the poison.
    - A failure three inlined calls deep shows three frames, each at its own line.
  - [ ] `optimized-code-unchanged` Hold optimized code to the bytes it has (R1)
    - `debug-code-unchanged` compiles every conformance function and gate fixture in this tier too, with debugging asked for and not, and finds the same code, exit maps and register assignments.
    - The phase PR records the same comparison between its merge base and its head.
- [ ] `optimized-stops` Stop and record optimized code (**PHASE**)
  - [ ] `optimized-pause` Leave for another tier at a pause (R4)
    - Depends on spec: `debugger-live`
    - A pause in an optimized loop stops at its next poll with every live variable, goes on to the interpreter's result, and returns to optimized code later.
    - A breakpoint in a function inlined into two others stops in both, and removing it lets all three be optimized again.
  - [ ] `optimized-replay` Replay a recording made in optimized code (R5)
    - Depends on spec: `debugger-history`
    - The frame and server fixtures recorded in optimized code replay in the interpreter to the same state at every snapshot, weak references among it.
