---
category: Planning
---

# Landing stage 1

Stage 1 of the [landing order](rewrite-nupp.md#landing-order) lands the core
compiler and the work that cuts build and CI time. Stage 2's first tasks
wait on this spec's one task, so they start once all of stage 1 has landed.

## Design

The task waits on every task of the ten stage 1 specs. A first task of a
stage 2 spec names this spec in a `Depends on spec:` bullet, so it waits on
one spec instead of ten.

`native-scheduled-task-capture` in nupp-allocation-elimination, and
`scoped-storage-task-stacks` after it, have no gate, nor does
`values-raw-loader-lifetime` in core-design-values, as the
[landing order](rewrite-nupp.md#landing-order) says.

The task's PR moves this file to `specs/done/planning/` and changes nothing
else.

<!-- task-graph -->
```mermaid
graph TD
  subgraph phase_landing_stage_1_check["landing-stage-1-check Confirm that stage 1 has landed"]
    landing_stage_1_check["landing-stage-1-check Confirm that stage 1 has landed"]
  end
  spec_partial_evaluation_compiler[["spec partial-evaluation-compiler"]]
  spec_graph_stage[["spec graph-stage"]]
  spec_compiled_tiers[["spec compiled-tiers"]]
  spec_owned_backend_x86_64[["spec owned-backend-x86-64"]]
  spec_owned_runtime[["spec owned-runtime"]]
  spec_vectorization[["spec vectorization"]]
  spec_gpu_kernels[["spec gpu-kernels"]]
  spec_shared_incremental_compiler[["spec shared-incremental-compiler"]]
  spec_edge_keyed_compile_cache[["spec edge-keyed-compile-cache"]]
  spec_ci_reliability_and_speed[["spec ci-reliability-and-speed"]]
  spec_cheap_to_change[["spec cheap-to-change"]]
  spec_partial_evaluation_compiler --> landing_stage_1_check
  spec_graph_stage --> landing_stage_1_check
  spec_compiled_tiers --> landing_stage_1_check
  spec_owned_backend_x86_64 --> landing_stage_1_check
  spec_owned_runtime --> landing_stage_1_check
  spec_vectorization --> landing_stage_1_check
  spec_gpu_kernels --> landing_stage_1_check
  spec_shared_incremental_compiler --> landing_stage_1_check
  spec_edge_keyed_compile_cache --> landing_stage_1_check
  spec_ci_reliability_and_speed --> landing_stage_1_check
  spec_cheap_to_change --> landing_stage_1_check
```
<!-- /task-graph -->

## Tasks

- [ ] `landing-stage-1-check` Confirm that stage 1 has landed (**PHASE**)
  - Depends on spec: `partial-evaluation-compiler`
  - Depends on spec: `graph-stage`
  - Depends on spec: `compiled-tiers`
  - Depends on spec: `owned-backend-x86-64`
  - Depends on spec: `owned-runtime`
  - Depends on spec: `vectorization`
  - Depends on spec: `gpu-kernels`
  - Depends on spec: `shared-incremental-compiler`
  - Depends on spec: `edge-keyed-compile-cache`
  - Depends on spec: `ci-reliability-and-speed`
  - Depends on spec: `cheap-to-change`
  - Each spec named above is under `specs/done/` on `core-dev`.
