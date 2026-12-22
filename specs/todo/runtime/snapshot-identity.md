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

- [ ] `snapshot-object-ids` Decide stable snapshot object IDs
  - Door: one-way: the choice fixes the object header or adds a side table every allocation pays for.
  - The runtime contracts record the choice between a header word and a side table with a serial, measured on the parser and checker workloads. A test shows reused addresses after collection never confuse two objects.
