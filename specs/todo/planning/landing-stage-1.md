---
category: Planning
---

# Landing stage 1

Stage 1 of the [landing order](rewrite-nupp.md#landing-order) lands the core
compiler and the work that cuts build and CI time. Stage 2's first tasks
wait on this spec's one task, so they start once all of stage 1 has landed.

## Design

The task waits on every task of the six stage 1 specs. A first task of a
stage 2 spec names this spec in a `Depends on spec:` bullet, which gives it
one blocked-by link to this task. Naming the six specs on each first task
instead would give each of them 14 links.

`native-scheduled-task-capture` in nupp-allocation-elimination, and
`scoped-storage-task-stacks` after it, have no gate, as the
[landing order](rewrite-nupp.md#landing-order) says.

The task's PR moves this file to `specs/done/planning/` and changes nothing
else.

## Tasks

- [ ] `landing-stage-1-check` Confirm that stage 1 has landed (**PHASE**)
  - Depends on spec: `partial-evaluation-compiler`
  - Depends on spec: `single-ir-cfg`
  - Depends on spec: `shared-incremental-compiler`
  - Depends on spec: `edge-keyed-compile-cache`
  - Depends on spec: `ci-reliability-and-speed`
  - Depends on spec: `cheap-to-change`
  - Each spec named above is under `specs/done/` on `core-dev`, and its spec parent issue is closed.
