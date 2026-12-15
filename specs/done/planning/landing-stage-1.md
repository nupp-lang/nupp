---
category: Planning
---

# Landing stage 1

Retired. This spec was one task that waited on every stage 1 spec, and the
first tasks of stage 2 waited on it. Stages are now a priority, not a gate:
see the [landing order](../../todo/planning/rewrite-nupp.md#landing-order).

## Design

No task that has not landed waits on this spec. It stays under
`specs/done/` only because tasks that landed while it was a gate still name
it in a `Depends on spec:` bullet, and a landed task keeps its text.

## Tasks

- [x] `landing-stage-1-check` Retire the stage 1 gate (**PHASE**)
  - No open task has a `Depends on spec:` bullet naming `landing-stage-1`.
