# Runtime target snapshots for retained compiler output

The [finished-spec review](https://github.com/nupp-lang/nupp/pull/897#issuecomment-7817742145)
found that replacing a runtime's facts file at the same path left the
compiler with its old dispatch and cache identity. A compiler operation
needs one view of its target from lookup through lowering and publication.
A later operation should read the file again.

## Requirements

- R1. An operation derives code using one target's capabilities. A later
  operation observes new facts at the same path.
- R2. Module chunks, selected guest code, and compiler pieces use the
  identity of the target used to derive them when reading and writing
  retained output.
- R3. Preserve the paired self-build target and the fallback when a runtime
  has no dispatch facts. Unchanged facts retain their identity and decoded
  dispatch.

## Design

Capture the target at the entry to a build or derivation. Keep the captured
facts with the operation's existing context so opcode admission and
retained output use the same data. Pass that target to any workers that
derive pieces for the operation. Decode and digest unchanged facts once
for that target. A fresh operation can read the same path again and reuse
the decoded facts when the contents match. The public interfaces and
serialized formats stay unchanged.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_coherent_runtime_targets["coherent-runtime-targets Keep runtime capabilities and cache identity together"]
    capture_target["capture-target Capture the runtime facts for an operation (R1, R3)"]
    key_retained_target["key-retained-target Use the captured target in retained consumers (R2)"]
  end
  capture_target --> key_retained_target
```
<!-- /task-graph -->

## Tasks

- [ ] `coherent-runtime-targets` Keep runtime capabilities and cache identity together (**PHASE**)
  - [x] `capture-target` Capture the runtime facts for an operation (R1, R3)
    - Compiler lowering and any workers it starts use the captured opcode set for that operation.
    - A test replaces facts with different bytes of the same length at the same path. The active operation retains its captured facts and the next operation observes the change. Cover paired mode, missing dispatch facts, and unchanged facts.
  - [ ] `key-retained-target` Use the captured target in retained consumers (R2)
    - Kept module chunks, selected guest code, and compiler pieces use their derivation target for lookup and publication.
    - Exercise the three consumers across two operations using different facts at one path. Verify each operation's keys and opcode decisions agree with its target, and unchanged facts still hit the caches.
    - Run the relevant cache and compiler suites and the pinned-seed fixpoint.
