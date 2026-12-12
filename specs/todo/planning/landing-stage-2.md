---
category: Planning
---

# Landing stage 2

Stage 2 of the [landing order](rewrite-nupp.md#landing-order) lands the
runtime contracts the compiler emits against. Stage 3's first tasks wait on
this spec's one task, so they start once all of stage 2 has landed.

## Design

The task waits on every task of the five stage 2 specs, and through them on
[stage 1](landing-stage-1.md). A first task of a stage 3 spec names this spec
in a `Depends on spec:` bullet, which gives it one blocked-by link to this
task. Naming the five specs on each first task instead would give each of
them 47 links.

The task's PR moves this file to `specs/done/planning/` and changes nothing
else.

## Tasks

- [ ] `landing-stage-2-check` Confirm that stage 2 has landed (**PHASE**)
  - Depends on spec: `nupp-native-runtime`
  - Depends on spec: `core-design-values`
  - Depends on spec: `core-design-frames-and-calls`
  - Depends on spec: `core-design-collector`
  - Depends on spec: `nupp-allocation-elimination`
  - Each spec named above is under `specs/done/` on `core-dev`, and its spec parent issue is closed.
