---
category: Runtime
---

# Stable snapshot identity

## Requirements

A new object must never inherit a collected object's snapshot identity when
the allocator reuses the address.

## Design

Both bounded history and saves relative to start-up need the same
[stable object IDs](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#design).
Decide the representation once in the
[runtime contracts](../../design/runtime/nupp-native-runtime/nupp-runtime-contracts.md#design)
before either consumer starts.

<!-- task-graph -->
```mermaid
graph TD
  snapshot_object_ids["snapshot-object-ids Decide stable snapshot object IDs"]
```
<!-- /task-graph -->

## Tasks

- [x] `snapshot-object-ids` Decide stable snapshot object IDs
  - Door: one-way: the choice fixes the object header or adds a per-slot count every reused allocation pays for.
  - The runtime contracts record the choice between a header word and the [proposed per-slot reuse counts](../../design/runtime/nupp-native-runtime/vm-snapshots-rewind-tecs.md#incremental-representation), measured on the parser and checker workloads with history off and on. Tests distinguish IDs across worker heaps, slot reuse after collection and large pages remapped at the same address. For the per-slot design, force a count near its limit and verify that rollover is signaled before any ID repeats.
