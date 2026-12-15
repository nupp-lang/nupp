---
category: Planning
---

# Landing stage 2

Stage 2 of the [landing order](rewrite-nupp.md#landing-order) lands the
runtime contracts the compiler emits against and the table memory
operations. Stage 3's first tasks wait on this spec's one task, so they start
once the six stage 2 specs have landed.

## Design

The task waits on every task of the six stage 2 specs, and through them on
[stage 1](landing-stage-1.md). A first task of a stage 3 spec names this spec
in a `Depends on spec:` bullet, so it waits on one spec instead of six.

`public-api-table-builder` and `public-api-reference` in nupp-api-on-main
have no gate, as the [landing order](rewrite-nupp.md#landing-order) says.

This task does not wait on workers-and-channels. Its `worker-core-channels`
phase has no gate, and its `worker-core-checkpoints` phase waits on this
spec.

The `geometry-baseline` phase of math-everyday-geometry lands in no stage,
and this task does not wait on it. That spec names this one on
`geometry-vectors`, the first task of its next phase, so its later phases
still wait on stage 2.

The task's PR moves this file to `specs/done/planning/` and changes nothing
else.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_landing_stage_2_check["landing-stage-2-check Confirm that stage 2 has landed"]
    landing_stage_2_check["landing-stage-2-check Confirm that stage 2 has landed"]
  end
  spec_nupp_native_runtime[["spec nupp-native-runtime"]]
  spec_core_design_values[["spec core-design-values"]]
  spec_core_design_frames_and_calls[["spec core-design-frames-and-calls"]]
  spec_core_design_collector[["spec core-design-collector"]]
  spec_nupp_allocation_elimination[["spec nupp-allocation-elimination"]]
  spec_nupp_table_memory[["spec nupp-table-memory"]]
  spec_nupp_native_runtime --> landing_stage_2_check
  spec_core_design_values --> landing_stage_2_check
  spec_core_design_frames_and_calls --> landing_stage_2_check
  spec_core_design_collector --> landing_stage_2_check
  spec_nupp_allocation_elimination --> landing_stage_2_check
  spec_nupp_table_memory --> landing_stage_2_check
```
<!-- /task-graph -->

## Tasks

- [ ] `landing-stage-2-check` Confirm that stage 2 has landed (**PHASE**)
  - Depends on spec: `nupp-native-runtime`
  - Depends on spec: `core-design-values`
  - Depends on spec: `core-design-frames-and-calls`
  - Depends on spec: `core-design-collector`
  - Depends on spec: `nupp-allocation-elimination`
  - Depends on spec: `nupp-table-memory`
  - Each spec named above is under `specs/done/` on `core-dev`.
