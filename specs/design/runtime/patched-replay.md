---
repo: nupp
category: Runtime
---

# Patched replay

The debugger tries a source edit against the inputs that exposed a bug.
It checks the original execution up to a safe point, then runs the edit
in an isolated copy.

```text
changed(at = "game@140", path = "player.health")
  game@125+18  combat.nupp:42  applyDamage  40 -> -10

try(at = "game@140", before = "game@125+18", patches = [clamp],
    check = "player.health >= 0", verify = "native")
  base game@120  activated before applyDamage at tick 125
  first difference tick 125  player.health  -10 -> 0
  tick 140 reached  check true  native matched
```

Here checkpoint event 120 and failure event 140 happen to share their
tick numbers. Event 125 precedes the damage call. The game exposes
`player` at the end of the tick. The write happened in a call
that returned before the crash. Restoring tick 130 would already restore
the bad health. The copy starts from tick 120 and runs the original code
until the call. Replaying the edit leaves the original run untouched.

## Three operations

| Operation | Code | What must match |
| --- | --- | --- |
| Restore | Compatible definitions or explicit migration | Saved values, identities, owners and continuations |
| Exact replay | Recorded semantic revisions | Ordered observations, outputs and canonical state at recorded boundaries |
| Patched replay | Original revisions up to activation, then approved replacements | Exact prefix, then applicable recorded inputs and the requested checks |

Restore alone needs no event stream. A failure report alone cannot resume.
A restorable failure can reproduce that instruction. Neither supplies the
history preceding it. See [portable saves](portable-snapshots.md) for
restore and [history](../../todo/runtime/debugger-history.md#replaying)
for the exact replay rules.

## Choosing where to start

`at` identifies the failure or recorded observation to investigate.
`before` optionally names an earlier moment in the same run, such as
the write returned by `changed` or an invocation found by `trace`.
Locate the enclosing affected call in the original execution. A moment
inside a function never authorizes replacing that frame.

1. Check the edits against the run's source revision. Compute the functions
   that must change together, including specializations, inlined copies and
   callers that relied on a changed effect, ownership or suspension fact.
2. Find the outermost affected invocation containing the selected moment.
   Include recursive calls, logical inline frames and suspended callers.
   For a completed call, reconstruct its entry from earlier history.
   Use a replay search when the recording lacks a call index. If an
   explicit moment identifies no affected invocation, say so.
3. In automatic mode cover the earliest invocation that could have caused
   the observed state. If several prior calls could matter, cover them all
   or report the missing history. Never assume the last call caused the bug.
4. Pick the latest legal reload point before entry. Check every task the
   edit affects. Back up further if an active frame, callback or pending
   operation would still use a stale assumption. Restore the nearest
   retained checkpoint at or before that point. Record both positions.
5. Replay the original revision exactly to the boundary. Keep the base,
   revisions and events pinned from selection through comparison. A missing
   interval, altered event or failed comparison stops the attempt before
   activation. Report the earliest moment still covered.

### Checking the baseline

For a comparison, reproduce the unedited observation once using the
same recording. Verify the checkpoint and every available event and
state hash through the prefix. Compare logical state at activation
against this control run even between checkpoints. An unreproduced
failure is inconclusive. Use the control run to compare intermediate
values where both runs can observe them. An explicit `before` selects an
invocation to cover. Report the actual activation point and any earlier
calls that ran the old body. A scoped result may differ from a fresh run.

These comparisons read the isolated copies. They never capture or stop
the original program, which is captured only at its own
[capture points](nupp-native-runtime/vm-snapshots-rewind-tecs.md#capture-points).

A program that calls no capture point has one checkpoint, at its start.
Every attempt then replays the whole run up to activation. A failure late
in a long run can pass the time limit, and the result is inconclusive.
Say so and name `snapshot.point()` as the fix.

If a retained checkpoint already contains the bad write, use an earlier
one. When coverage cannot be established, report insufficient history.
With no recording, `try` can restart from the original entry, arguments
and available input under restricted providers. Label that result
`rerun`. Build the edited program before starting it. A rerun gives
no replay guarantee. Never substitute a rerun for a requested replay
when the required interval has expired.

## Installing a patch

Restore against the original semantic manifest. Resolve the original
code from trusted local artifacts or verified IR. Compile edits outside
the copy against that manifest. Load verified IR into a debugger with an
interpreter or prepare a compatible native artifact ahead of time.
Neither restore nor the running application invokes a native compiler.

| Change | Action |
| --- | --- |
| Body, control flow or local changes | Enter the replacement on a future call |
| Changed inlining or inferred contract | Rebuild and validate the affected callers as a unit |
| Incompatible active frame or captured environment | Rewind before its creation or refuse |
| Changed signatures, stored layouts, imports or module initialization | Refuse the body patch and identify the need for a migration or fresh run |

At a safe point, validate the entire replacement against the restored
world, including existing closures, dispatch entries, result destinations
and pending drops. Publish all bindings together or none. Preserve
unaffected suspended frames on their original definitions. Never translate
an instruction offset into an edited body. A declared save migration is
a separate restore operation and ends the claim of exact replay.

Share only immutable history between attempts. Each branch owns its
mutable state, event cursor, resource stand-ins and cleanup. Give its
moments a separate identity. Drop the copy on completion, cancellation
or error. A debugger branch can never become a live program.

## Following recorded inputs

After activation the branch can take different paths, change memory,
skip the failure and produce different outputs. Its own scheduler runs
deterministically. Compare observations at common logical boundaries,
such as a tick or input delivery. An instruction count or source line
in the original has no meaning in an edited body.

| Event | What the copy does |
| --- | --- |
| Independent input, clock, entropy or worker delivery | Consume the next compatible recorded input in order |
| Output with no response or other effect on the program | Capture the attempted output locally and compare it with the original |
| Request with a result, callback, handle or memory write | Match the request and reproduce all recorded observations together |
| Internal store, call, drop or task switch | Execute the candidate code and observe its own effects |

Match provider, operation, logical resource, request arguments and
occurrence in the recorded order. Respect causal dependencies, including
worker replies. A changed send cannot inherit the old reply. A skipped
notification with no response can be reported as missing output. A socket
write that returns a byte count needs a matching result. A provider must
declare which outputs can safely differ. Treat unclassified effects as
unsupported.

Never skip ahead to a convenient response, invent data, contact a live
service or overwrite branch state with a later baseline snapshot.
Stop at the first unmatched input, missing dependency or gap. Return
the expected and requested operations under the disclosure rules.
Report unused inputs and the last boundary reached on early exit.

## Judging a candidate

Keep the original failure and the candidate outcome separate. Use an
explicit observation boundary from the fixture or the recorded run,
such as completion of tick 140. If the failure interrupted a tick,
the branch can still finish it. A new external input beyond the recording
requires more evidence. Reaching a different line or exhausting input
cannot establish success.

For each edit return the original and candidate revisions, mode,
checkpoint, activation point, input coverage, first observed difference,
outcome, check result and native verification status. Include comparable
changes in visible values, attempted outputs, errors, allocation counts
and bytes when available. Label unmeasured costs and incomparable values.
A physical allocation difference alone does not imply a semantic mismatch.

Evaluate `check` as a read-only expression at the agreed boundary under
the run's disclosure and time limits. Report whether the affected call
actually ran. Distinguish an unchanged failure, a different failure,
a false check, an unreached boundary, a rejected patch, missing input,
a limit and a completed comparison. A positive result requires exercising
the edit, reaching the boundary without failure and satisfying every
requested check. Report an omitted check as unchecked. If native
verification was requested, report success only after a match. No
comparison proves correctness on other inputs.

## Native verification

When requested, repeat the experiment from the same base with prebuilt
native code and the same edit. Validate the original prefix again. Compare
the native branch with the candidate's observable state, inputs, outputs,
errors, cleanup and check at aligned boundaries. Keep the original run
as the baseline for the bug. The native candidate should agree with the
edited IR even where both differ from the baseline.

Return `matched`, `mismatch`, `unavailable` or `not requested`. An
unavailable artifact, missing resume entry or incomplete comparison
cannot earn `matched`. A native-only host can run a prebuilt branch
without the interpreter. Independent IR comparison requires a compatible
debugger host.

See [debugger copies](../../todo/runtime/debugger-copies.md#try) for
the operation and [recording transfer][transfer] for moving an eligible
recording between hosts.

[transfer]: ../../todo/runtime/debugger-history.md#recording-transfer
