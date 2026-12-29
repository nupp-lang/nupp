---
category: Runtime
---

# Portable snapshots

A durable Nupp snapshot preserves logical state across supported operating
systems, processor architectures and execution modes. Restore requires
compatible program definitions and resource providers on the destination.

```text
macOS arm64, native       save paused task at read.complete
Linux x86-64, native      restore, run one tick, save again
restricted host, IR       restore, finish the task
```

The middle machine needs no interpreter. Each host supplies compatible
code for the recorded program. The example describes the acceptance test
for the target runtime. See [implementation steps](../../todo/runtime/snapshot-policies.md#tasks).

## What travels

Use a versioned wire format with bounded section lengths, feature flags
and integrity checks. The manifest identifies packages, modules, plugin
revisions, function instances and logical schemas. Compute identity from
target-independent definitions and their semantic inputs. A different
code address, build profile, register assignment or host word size cannot
invalidate a save. A target-specific source choice that changes the saved
semantics requires an explicit compatibility decision.

| State | Portable encoding | Destination action |
| --- | --- | --- |
| Scalars | Fixed widths, little-endian integers and IEEE float bits | Preserve signed zero and NaN payloads on storage |
| Aggregates | Schema, active variant, field IDs and logical element counts | Rebuild using destination layout and alignment |
| References | Stable object ID and optional field or element path | Resolve once per identity, including interior views |
| Closures | Function instance, environment and shared cell IDs | Bind the destination entry and reconnect captures |
| Owners | Region identity, membership, initialized portions and external claims | Allocate backing and rebuild independent counts |
| Tasks | Logical frames, handlers, waits, queues and pending cleanup | Reconstruct scheduler state and bind continuations |
| Resources | Policy ID, version and portable payload | Validate capabilities and prepare through the provider |

Preserve iteration order when observable, aliasing, weak state, cycles
within an owner, frozen values and live borrows. Recompute addresses,
padding, strides, reference counts and allocator metadata. A frozen
object uses its logical identity and content revision. A byte offset into
a native image has no meaning on another host. Preserve an offset into a
logical byte buffer only after bounds validation.

No raw pointers, descriptors, native stacks, PCs, instruction offsets,
register files, executable pages, machine code or native object dumps
belong in a durable save. Reject a value with no portable policy at its
field path. Check representability before allocating on a smaller target.

## Capturing a task

The [portable IR](../planning/rewrite-core/typed-bytecode.md#canonical-suspended-frame)
defines each suspension point and live-value schema before optimization.
A request stops workers at safe points. Let noninterruptible calls return
or fail at the capture deadline. Never save half of an ownership change.

1. Park the task at a named continuation. Include callers waiting for a
   result. Record whether an operation has committed so a resume cannot
   repeat a store, request or cleanup.
2. Materialize optimized values and inlined frames once per logical
   identity. Preserve partially initialized results and remaining drops.
3. Capture roots and their reachable state consistently, including channel
   contents and the order of pending events. A capture walk cannot
   participate in ordinary memory reclamation.
4. Publish the completed save atomically. A failed capture leaves dirty
   state pending and the live program usable.

A native resume entry accepts a validated logical frame. It places live
values in the locations chosen by that build. The optional interpreter
populates its own value array. Both return through the recorded caller
continuation. No path requires the original executor. See the
[worked continuation][example] for a pending caller result whose
source field is live while its tokens are still uninitialized.

[example]: ../compiler/portable-ir-examples.md#continuations

Module-local indices are meaningful only inside their own immutable
generation. Save logical identities and revisions. Rebind a saved type,
function, field or resume point to the destination's local ID once per
identity. Never persist a mapping address or require the old numbering.
See [IR identities](../planning/rewrite-core/typed-bytecode.md#image-format).

## Loading a save

Validate format, bounded sizes, IDs, schema versions, code identities,
imports and required capabilities before publishing state. Resolve code
from a trusted installed artifact or verified portable IR on an interpreter
host. Missing code is an error. Never compile native code during restore.

Build shells in isolation, fill values and references, check ownership and
borrow order, then reconstruct claims and weak handles. Validate result
destinations, resume types, handlers and cleanup lists. Prepare resources
before committing. On failure unwind prepared resources and temporary
owners. Leave the running world unchanged. On success publish once and
make runnable only the tasks that were ready.

Use explicit migrations for a changed schema or continuation. A migration
must account for every live value and pending operation. Otherwise reject
the save with the incompatible definition and revision. A stable function
name alone cannot prove compatibility. Legacy images and saves keep their
own readers for their supported lifetimes.

## External state

Save what a provider can recreate. A texture might carry pixels and a
portable format. A file might carry a logical asset ID, content digest
and cursor. Restore can bind a different local path to the same asset.
Drain pending I/O under a deadline. Never repeat a network operation.
Fail before publication when a provider or capability is unavailable.
See [resource policies](nupp-native-runtime/vm-snapshots-rewind-tecs.md#restore-policies).

## Rewind and replay

Local rewind may use dirty cards, private layouts and shared pages. Every
retained, capturable checkpoint must export through the portable encoder,
even after the live program moves on. A portable delta names its base
and logical changes by stable ID. Validate the base and retirements,
including reuse of storage. No destination needs the original page map.

Exact replay also requires the recorded semantic revisions, deterministic
operations and the same ordered inputs, including host observations.
Record nondeterministic inputs or declare replay unavailable. Compare
canonical state hashes and observable output after each tick. Exclude
addresses, physical layout and artifact keys from the comparison.
Include logical aliasing, task order and pending work.

### Patched replay

A debugger can restore the original program in an isolated copy and
verify its execution to a safe point. Then install compatible replacements
for future calls. From that point the copy has its own revision, state
and observation log. A mismatch with original state after activation is
evidence for comparison. A missing required input still stops the branch.

Never edit the original manifest, substitute a new function for a saved
continuation or weaken ordinary restore checks. A migrated save starts a
new history. A portable snapshot alone supplies no later inputs. See
[patched replay](patched-replay.md) for activation and comparison.

## Acceptance matrix

Test every supported source and destination pair. Include ARM64 to
x86-64 and back, different operating systems, different optimization
levels, native-only to native-only, native to interpreter, interpreter to
native and interpreter to interpreter. Add each new supported target to
the matrix before claiming support.

Exchange actual files across hosts. Capture at every suspension point in
the fixture, restore, continue, save again and return to the first host.
Compare with uninterrupted execution. Include nested calls, cancellation,
error exits, old document revisions, shared closures, weak aliases, cyclic
syntax, pending results and exactly-once cleanup. Exercise local history
export and a chain of deltas. Test bad IDs, an incompatible plugin, a
missing resource and failure halfway through preparation. Verify rollback
and that a native-only destination links no interpreter or JIT.
